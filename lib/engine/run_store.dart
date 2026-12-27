import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../data/workspace.dart' show contentHash, id;

/// What a run can be doing. See [RunStore.canMove] for the allowed changes.
enum RunState {
  waitingToSend,
  queued,
  running,
  waitingForDevice,
  waitingForInput,
  awaitingApproval,
  verifying,
  needsConfirmation,
  completed,
  failed,
  cancelled;

  bool get ended => this == completed || this == failed || this == cancelled;
}

enum StepState { running, done, failed, unknown }

/// How a step should proceed after [RunStore.beginStep].
sealed class StepStart {
  const StepStart(this.stepId);
  final String stepId;
}

/// Nothing like this ran before in the request: do the work.
class StepRun extends StepStart {
  const StepRun(super.stepId);
}

/// An earlier attempt already finished this exact step: use its result.
class StepReuse extends StepStart {
  const StepReuse(super.stepId, this.result);
  final Map<String, dynamic> result;
}

/// An earlier attempt was cut off, so the change may or may not have happened.
class StepUncertain extends StepStart {
  const StepUncertain(super.stepId, {this.underWay = false});

  /// The earlier attempt is still doing it right now, so its result is coming.
  final bool underWay;
}

/// A change whose outcome is not known yet: still under way, or cut off.
typedef OpenChange = ({String stepId, String run, String thread, String requestId, String tool, StepState state});

typedef RunInfo = ({
  String id,
  String requestId,
  String thread,
  RunState state,
  int attempt,
  String? error,
  bool uncertain,
});

/// The saved record of accepted requests, runs, steps and events.
///
/// It lives in its own tables, so saving the workspace can never undo a
/// finished step. Every change writes its event in the same transaction.
class RunStore {
  RunStore(this._db, {this.owner = 'local'}) {
    _db.execute('PRAGMA foreign_keys=ON');
    _migrate();
  }

  static const schemaVersion = 1;
  static const _maxResult = 16000;

  final Database _db;
  final String owner;

  void _migrate() {
    final version = _db.select('PRAGMA user_version').first.values.first as int;
    if (version > schemaVersion) {
      throw StateError('This data was saved by a newer version of Creator Agent.');
    }
    if (version == schemaVersion) return;
    _atomic(() {
      _db.execute('''
CREATE TABLE engine_requests(
  id TEXT NOT NULL, owner TEXT NOT NULL, device TEXT, thread TEXT NOT NULL, project TEXT,
  role TEXT NOT NULL, source TEXT NOT NULL, message_ref TEXT, submitted_at TEXT NOT NULL,
  PRIMARY KEY(owner, id))''');
      _db.execute('''
CREATE TABLE engine_runs(
  id TEXT PRIMARY KEY, owner TEXT NOT NULL, request_id TEXT NOT NULL, parent_id TEXT,
  thread TEXT NOT NULL, route TEXT, state TEXT NOT NULL, attempt INTEGER NOT NULL,
  error TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
  UNIQUE(owner, request_id, attempt),
  FOREIGN KEY(owner, request_id) REFERENCES engine_requests(owner, id))''');
      _db.execute('CREATE INDEX engine_runs_open ON engine_runs(owner, state)');
      _db.execute('''
CREATE TABLE engine_steps(
  id TEXT PRIMARY KEY, run_id TEXT NOT NULL REFERENCES engine_runs(id), effect_key TEXT NOT NULL,
  tool TEXT NOT NULL, changes INTEGER NOT NULL, state TEXT NOT NULL, result TEXT,
  started_at TEXT NOT NULL, ended_at TEXT, UNIQUE(run_id, effect_key))''');
      _db.execute('CREATE INDEX engine_steps_effect ON engine_steps(effect_key)');
      _db.execute('''
CREATE TABLE engine_events(
  run_id TEXT NOT NULL REFERENCES engine_runs(id), sequence INTEGER NOT NULL, id TEXT NOT NULL UNIQUE,
  kind TEXT NOT NULL, step_id TEXT, detail TEXT, at TEXT NOT NULL,
  PRIMARY KEY(run_id, sequence))''');
      _db.execute('PRAGMA user_version=$schemaVersion');
    });
  }

  /// Removes the saved run history, including tool results, for one project or
  /// for everything.
  void erase([String? project]) => _atomic(() {
    final runs = project == null
        ? 'SELECT id FROM engine_runs'
        : "SELECT id FROM engine_runs WHERE thread LIKE ? || '/%'";
    final args = [?project];
    _db.execute('DELETE FROM engine_events WHERE run_id IN ($runs)', args);
    _db.execute('DELETE FROM engine_steps WHERE run_id IN ($runs)', args);
    _db.execute('DELETE FROM engine_runs WHERE id IN ($runs)', args);
    _db.execute(
      'DELETE FROM engine_requests WHERE NOT EXISTS (SELECT 1 FROM engine_runs r '
      'WHERE r.owner=engine_requests.owner AND r.request_id=engine_requests.id)',
    );
  });

  /// Removes the saved runs of one chat.
  void eraseThread(String thread) => _atomic(() {
    const runs = 'SELECT id FROM engine_runs WHERE thread=?';
    _db.execute('DELETE FROM engine_events WHERE run_id IN ($runs)', [thread]);
    _db.execute('DELETE FROM engine_steps WHERE run_id IN ($runs)', [thread]);
    _db.execute('DELETE FROM engine_runs WHERE thread=?', [thread]);
    _db.execute(
      'DELETE FROM engine_requests WHERE NOT EXISTS (SELECT 1 FROM engine_runs r '
      'WHERE r.owner=engine_requests.owner AND r.request_id=engine_requests.id)',
    );
  });

  /// Blanks every saved tool result, event detail and error that [carries]
  /// words the creator removed. A blanked step can no longer be replayed.
  int scrub(bool Function(Object? text) carries) => _atomic(() {
    var n = 0;
    for (final (table, key, column) in const [
      ('engine_steps', 'id', 'result'),
      ('engine_events', 'id', 'detail'),
      ('engine_runs', 'id', 'error'),
    ]) {
      for (final row in _db.select('SELECT $key k, $column v FROM $table WHERE $column IS NOT NULL')) {
        if (!carries(row['v'])) continue;
        _db.execute('UPDATE $table SET $column=? WHERE $key=?', [
          column == 'result' ? '{"ok":false,"removed":true,"error":"Removed by owner."}' : 'Removed by owner.',
          row['k'],
        ]);
        n++;
      }
    }
    return n;
  });

  T _atomic<T>(T Function() work) {
    if (!_db.autocommit) return work();
    _db.execute('BEGIN IMMEDIATE');
    try {
      final out = work();
      _db.execute('COMMIT');
      return out;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  static String _now() => DateTime.now().toUtc().toIso8601String();

  void _event(String runId, String kind, {String? step, String? detail}) => _db.execute(
    'INSERT INTO engine_events(run_id, sequence, id, kind, step_id, detail, at) '
    'SELECT ?, COALESCE(MAX(sequence), 0) + 1, ?, ?, ?, ?, ? FROM engine_events WHERE run_id=?',
    [runId, id(), kind, step, detail, _now(), runId],
  );

  /// Saves a request and its first run before any work starts. Sending the same
  /// request again returns the open or finished run; only a failed or stopped
  /// one gets a new attempt.
  RunInfo accept({
    required String requestId,
    required String thread,
    required String role,
    required String source,
    String? project,
    String? device,
    String? messageRef,
    String? parentRun,
    String? route,
  }) => _atomic(() {
    final last = latest(requestId);
    if (last != null && last.thread != thread) throw StateError('Request belongs to another chat.');
    if (last != null && last.state != RunState.failed && last.state != RunState.cancelled) return last;
    final at = _now();
    if (last == null) {
      _db.execute(
        'INSERT INTO engine_requests(id, owner, device, thread, project, role, source, message_ref, submitted_at) '
        'VALUES(?,?,?,?,?,?,?,?,?)',
        [requestId, owner, device, thread, project, role, source, messageRef, at],
      );
    }
    final run = id();
    _db.execute(
      'INSERT INTO engine_runs(id, owner, request_id, parent_id, thread, route, state, attempt, created_at, updated_at) '
      'VALUES(?,?,?,?,?,?,?,?,?,?)',
      [run, owner, requestId, parentRun, thread, route, RunState.queued.name, (last?.attempt ?? 0) + 1, at, at],
    );
    _event(run, 'accepted');
    return find(run)!;
  });

  static RunInfo _info(Row r) => (
    id: r['id'] as String,
    requestId: r['request_id'] as String,
    thread: r['thread'] as String,
    state: RunState.values.byName(r['state'] as String),
    attempt: r['attempt'] as int,
    error: r['error'] as String?,
    uncertain: r['uncertain'] == 1,
  );

  static const _select =
      "SELECT r.*, EXISTS(SELECT 1 FROM engine_steps s WHERE s.run_id=r.id AND s.state='unknown') uncertain "
      'FROM engine_runs r WHERE r.owner=? AND ';

  RunInfo? find(String run) {
    final rows = _db.select('$_select r.id=?', [owner, run]);
    return rows.isEmpty ? null : _info(rows.first);
  }

  /// Adds a fact about a run to its history.
  void note(String run, String kind, String detail) => _atomic(() => _event(run, kind, detail: detail));

  /// Saves local evidence to check if a change finished before its result.
  void saveIntent(String step, Map<String, dynamic> intent) => _atomic(() {
    final rows = _db.select('SELECT run_id FROM engine_steps WHERE id=?', [step]);
    if (rows.isEmpty) throw StateError('Cannot save intent for an unknown step.');
    _event(rows.first['run_id'] as String, 'step_intent', step: step, detail: jsonEncode(intent));
  });

  /// The latest local evidence saved for [step], if any.
  Map<String, dynamic>? intentOf(String step) {
    final rows = _db.select(
      "SELECT detail FROM engine_events WHERE kind='step_intent' AND step_id=? ORDER BY sequence DESC LIMIT 1",
      [step],
    );
    if (rows.isEmpty || rows.first['detail'] == null) return null;
    return Map<String, dynamic>.from(jsonDecode(rows.first['detail'] as String) as Map);
  }

  /// How many hand-offs led to this run.
  int depth(String run) => _db.select(
    'WITH RECURSIVE up(id, parent_id, n) AS ('
    'SELECT id, parent_id, 0 FROM engine_runs WHERE id=? AND owner=? UNION ALL '
    'SELECT r.id, r.parent_id, n+1 FROM engine_runs r JOIN up ON r.id=up.parent_id WHERE n<10) '
    'SELECT COALESCE(MAX(n), 0) n FROM up',
    [run, owner],
  ).first['n'] as int;

  RunInfo? latest(String requestId) {
    final rows = _db.select('$_select r.request_id=? ORDER BY r.attempt DESC LIMIT 1', [owner, requestId]);
    return rows.isEmpty ? null : _info(rows.first);
  }

  static bool canMove(RunState from, RunState to) {
    if (from == to || from.ended) return false;
    if (to.ended) return from != RunState.needsConfirmation || to != RunState.cancelled;
    return switch (from) {
      RunState.waitingToSend => to == RunState.queued,
      RunState.verifying => to == RunState.running || to == RunState.needsConfirmation,
      RunState.running => to != RunState.waitingToSend && to != RunState.queued,
      RunState.needsConfirmation => to == RunState.verifying,
      _ => to == RunState.running || to == RunState.needsConfirmation,
    };
  }

  /// Moves a run on. A change that is not allowed, such as reviving a stopped
  /// run with a late reply, is ignored and returns false.
  bool move(String run, RunState to, {String? error}) => _atomic(() {
    final now = find(run);
    if (now == null || !canMove(now.state, to)) return false;
    _db.execute(
      'UPDATE engine_runs SET state=?, error=?, updated_at=? WHERE id=? AND owner=?',
      [to.name, error, _now(), run, owner],
    );
    _event(run, to.name, detail: error);
    // Ending the conversation does not end a change that is still under way.
    if (to.ended) {
      for (final open in openChanges(run)) {
        _event(run, 'change_outstanding', step: open.stepId, detail: open.tool);
      }
    }
    return true;
  });

  /// Records a tool step before it runs. The key joins the request, tool,
  /// arguments and how many times this run already asked for the same thing, so
  /// a retry finds the earlier step but a deliberate repeat is a new one.
  StepStart beginStep({
    required String run,
    required String tool,
    required Map args,
    required bool changes,
    bool reuse = false,
  }) => _atomic(() {
    final info = find(run);
    if (info == null || info.state != RunState.running) throw StateError('This run is not active.');
    final base = '${info.requestId}|$tool|${contentHash(jsonEncode(_sorted(args)))}';
    final count = _db.select(
      "SELECT COUNT(*) n FROM engine_steps WHERE run_id=? AND effect_key LIKE ? ESCAPE '\\'",
      [run, '${base.replaceAll(r'\', r'\\').replaceAll('_', r'\_').replaceAll('%', r'\%')}|%'],
    ).first['n'] as int;
    final key = '$base|${count + 1}';
    // A change is held while its outcome is unknown. Work that only costs time
    // or quota ([reuse]) is taken from a finished attempt and otherwise redone.
    final earlier = changes
        ? _db.select(
            'SELECT s.state, s.result FROM engine_steps s JOIN engine_runs r ON r.id=s.run_id '
            "WHERE r.owner=? AND s.effect_key=? AND (s.state IN ('done','unknown') OR s.state='running' AND s.run_id<>?) "
            // A known result outranks a copy that was only waiting for it.
            "ORDER BY s.state='done' DESC, r.attempt DESC LIMIT 1",
            [owner, key, run],
          )
        : reuse
        ? _db.select(
            'SELECT s.state, s.result FROM engine_steps s JOIN engine_runs r ON r.id=s.run_id '
            "WHERE r.owner=? AND s.effect_key=? AND s.state='done' AND s.result IS NOT NULL AND s.run_id<>? "
            'ORDER BY r.attempt DESC LIMIT 1',
            [owner, key, run],
          )
        : const [];
    final step = id();
    // The same change still in flight in a stopped attempt has no known
    // outcome yet, so it is not started a second time.
    final found = earlier.isEmpty ? StepState.running : StepState.values.byName(earlier.first['state'] as String);
    final state = earlier.isNotEmpty && found == StepState.running ? StepState.unknown : found;
    final saved = earlier.isEmpty ? null : earlier.first['result'] as String?;
    _db.execute(
      'INSERT INTO engine_steps(id, run_id, effect_key, tool, changes, state, result, started_at, ended_at) '
      'VALUES(?,?,?,?,?,?,?,?,?)',
      [step, run, key, tool, changes ? 1 : 0, state.name, saved, _now(), state == StepState.running ? null : _now()],
    );
    _event(run, state == StepState.running ? 'step_started' : 'step_reused', step: step, detail: tool);
    return switch (state) {
      StepState.done => StepReuse(step, saved == null ? {'ok': true} : jsonDecode(saved) as Map<String, dynamic>),
      StepState.unknown => StepUncertain(step, underWay: found == StepState.running),
      _ => StepRun(step),
    };
  });

  static Object? _sorted(Object? v) => switch (v) {
    final Map m => {for (final k in m.keys.map((k) => '$k').toList()..sort()) k: _sorted(m[k])},
    final List l => [for (final x in l) _sorted(x)],
    _ => v,
  };

  /// Saves how a step ended and returns that, or null when the step was
  /// already settled. A result that arrives after its chat was stopped still
  /// counts: it also settles the copies later attempts made while waiting.
  /// [keep] is false for results that hold private or screen content.
  StepState? endStep(String step, Map<String, dynamic> result, {bool keep = true}) => _atomic(() {
    final rows = _db.select('SELECT run_id, tool, state, effect_key FROM engine_steps WHERE id=?', [step]);
    if (rows.isEmpty || rows.first['state'] != StepState.running.name) return null;
    final state = result['outcomeUnknown'] == true
        ? StepState.unknown
        : result['ok'] == true ? StepState.done : StepState.failed;
    final text = keep ? jsonEncode(result) : null;
    final saved = text != null && text.length <= _maxResult ? text : null;
    final run = rows.first['run_id'] as String, tool = rows.first['tool'] as String;
    _db.execute('UPDATE engine_steps SET state=?, result=?, ended_at=? WHERE id=?', [state.name, saved, _now(), step]);
    _event(run, 'step_${state.name}', step: step, detail: tool);
    if (state != StepState.unknown) {
      final waiting = _db.select(
        'SELECT s.id, s.run_id FROM engine_steps s JOIN engine_runs r ON r.id=s.run_id '
        "WHERE r.owner=? AND s.effect_key=? AND s.state='unknown' AND s.id<>?",
        [owner, rows.first['effect_key'], step],
      );
      for (final w in waiting) {
        _db.execute('UPDATE engine_steps SET state=?, result=?, ended_at=? WHERE id=?', [state.name, saved, _now(), w['id']]);
        _event(w['run_id'] as String, 'step_settled', step: w['id'] as String, detail: '$tool ${state.name}');
      }
    }
    return state;
  });

  /// Runs a reused step again because what it produced is no longer there.
  void redoStep(String step) => _atomic(() {
    final rows = _db.select('SELECT run_id, tool FROM engine_steps WHERE id=?', [step]);
    if (rows.isEmpty) return;
    _db.execute("UPDATE engine_steps SET state='running', result=NULL, ended_at=NULL WHERE id=?", [step]);
    _event(rows.first['run_id'] as String, 'step_redone', step: step, detail: rows.first['tool'] as String);
  });

  static OpenChange _open(Row r) => (
    stepId: r['id'] as String,
    run: r['run_id'] as String,
    thread: r['thread'] as String,
    requestId: r['request_id'] as String,
    tool: r['tool'] as String,
    state: StepState.values.byName(r['state'] as String),
  );

  /// The changes of one run whose outcome is still not known. Stopping or
  /// failing the run does not answer this, so it is asked separately.
  List<OpenChange> openChanges(String run) => [
    for (final r in _db.select(
      'SELECT s.id, s.run_id, s.tool, s.state, r.thread, r.request_id FROM engine_steps s '
      "JOIN engine_runs r ON r.id=s.run_id WHERE r.owner=? AND s.run_id=? AND s.changes=1 "
      "AND s.state IN ('running','unknown') ORDER BY s.started_at",
      [owner, run],
    ))
      _open(r),
  ];

  /// Runs handed on by [run] that have not ended.
  List<RunInfo> openChildren(String run) => _db
      .select("$_select r.parent_id=? AND r.state NOT IN ('completed','failed','cancelled')", [owner, run])
      .map(_info)
      .toList();

  /// True once the creator was told this attempt met a change with an unknown
  /// outcome. Only then can a retry count as an informed choice to repeat it.
  bool toldUncertain(String run) {
    final info = find(run);
    if (info == null) return false;
    if (info.state == RunState.needsConfirmation) return true;
    return info.uncertain &&
        _db.select("SELECT 1 FROM engine_events WHERE run_id=? AND kind='uncertain_reported' LIMIT 1", [run]).isNotEmpty;
  }

  /// The creator checked an uncertain change and wants it done again. Clears it
  /// in every attempt of the same request, so the next attempt runs it once.
  void allowRepeat(String run) => _atomic(() {
    final info = find(run);
    if (info == null || !toldUncertain(run)) return;
    _db.execute(
      "UPDATE engine_steps SET state='failed' WHERE state='unknown' AND run_id IN "
      '(SELECT id FROM engine_runs WHERE owner=? AND request_id=?)',
      [owner, info.requestId],
    );
    _event(run, 'repeat_allowed');
    move(run, RunState.failed, error: 'The creator chose to run it again.');
  });

  /// What the last [recover] decided for each change it found cut off.
  List<OpenChange> settled = const [];

  /// Closes runs left open by a crash or shutdown and returns them. A run that
  /// was in the middle of a change needs the creator to check it first, unless
  /// [evidence] can tell: true when the change was saved, false when it was
  /// not, null when nothing proves either.
  List<RunInfo> recover({bool? Function(String stepId, String tool)? evidence}) => _atomic(() {
    final found = <OpenChange>[];
    // Decides one cut-off step and reports whether its outcome stays unknown.
    bool close(Row s, {required bool note}) {
      final changed = s['changes'] == 1;
      final known = changed ? evidence?.call(s['id'] as String, s['tool'] as String) : false;
      final state = known == null ? StepState.unknown : known ? StepState.done : StepState.failed;
      _db.execute('UPDATE engine_steps SET state=?, result=?, ended_at=? WHERE id=?', [
        state.name,
        state == StepState.done ? jsonEncode(recoveredResult) : null,
        _now(),
        s['id'],
      ]);
      if (changed) {
        found.add(_open(s).withState(state));
        if (note || known != null) {
          _event(s['run_id'] as String, 'step_${state.name}', step: s['id'] as String, detail: 'after restart');
        }
      }
      return state == StepState.unknown;
    }

    const cutSteps =
        'SELECT s.id, s.run_id, s.tool, s.state, s.changes, r.thread, r.request_id FROM engine_steps s '
        "JOIN engine_runs r ON r.id=s.run_id WHERE r.owner=? AND s.state='running'";
    final open = _db.select(
      "$_select r.state IN ('queued','running','waitingForInput','verifying')",
      [owner],
    ).map(_info).toList();
    for (final run in open) {
      var uncertain = run.uncertain;
      for (final s in _db.select('$cutSteps AND s.run_id=?', [owner, run.id])) {
        if (close(s, note: false)) uncertain = true;
      }
      final to = uncertain ? RunState.needsConfirmation : RunState.failed;
      _db.execute('UPDATE engine_runs SET state=?, error=?, updated_at=? WHERE id=?', [
        to.name,
        'Creator Agent closed before this finished.',
        _now(),
        run.id,
      ]);
      _event(run.id, 'recovered', detail: to.name);
    }
    // Stopping a chat does not settle a change that was already under way.
    // Its step stays unknown, so a new attempt checks instead of repeating it.
    for (final s in _db.select(cutSteps, [owner])) {
      close(s, note: true);
    }
    settled = found;
    return [for (final run in open) find(run.id)!];
  });

  /// What a retry is told about a change that evidence showed was saved, when
  /// the app closed before its own result could be recorded.
  static const recoveredResult = <String, dynamic>{
    'ok': true,
    'recovered': true,
    'note': 'This was saved just before Creator Agent closed. Its details were not kept, so read the current '
        'state instead of doing it again.',
  };

  /// Events after [cursor], in order, so a reader can catch up without gaps.
  List<({int sequence, String kind, String? stepId, String? detail})> events(String run, {int cursor = 0}) => [
    for (final r in _db.select(
      'SELECT e.sequence, e.kind, e.step_id, e.detail FROM engine_events e JOIN engine_runs r ON r.id=e.run_id '
      'WHERE r.owner=? AND e.run_id=? AND e.sequence>? ORDER BY e.sequence',
      [owner, run, cursor],
    ))
      (
        sequence: r['sequence'] as int,
        kind: r['kind'] as String,
        stepId: r['step_id'] as String?,
        detail: r['detail'] as String?,
      ),
  ];
}

extension on OpenChange {
  OpenChange withState(StepState to) =>
      (stepId: stepId, run: run, thread: thread, requestId: requestId, tool: tool, state: to);
}
