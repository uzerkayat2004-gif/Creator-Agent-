import 'dart:convert';

import '../data/publishing.dart';
import '../data/workspace.dart';
import '../data/workspace_contracts.dart';

/// What the PC and a linked phone share, and how changes from the other side
/// are applied. The gateway only stores records; every decision is made here.
///
/// The PC owns projects, approvals and replies. A phone changes tasks, answers
/// approvals and sends requests for the PC to run.
class PhoneSync {
  PhoneSync(this.ws, this.state, {required this.reader});

  final Workspace ws;
  final Data state;
  final bool reader;

  static const _askLife = Duration(days: 3);
  static const _taskFields = ['text', 'due', 'done', 'project'];
  static const _releaseFields = [
    'itemId',
    'variantId',
    'revisionId',
    'revisionVersion',
    'approvalFingerprint',
    'destination',
  ];
  static const _approvalFields = [
    'action', ..._releaseFields, 'contentVersion', 'contentHash', 'preview',
    'status', 'expiresAt', 'projectId', 'createdAt', 'note',
  ];

  Data get _records => (state['records'] ??= <String, dynamic>{}) as Data;
  Data get asks => (state['asks'] ??= <String, dynamic>{}) as Data;

  /// Ties a request's id to what was asked and where, so the id alone never
  /// fetches the answer to something else.
  static String bindOf(Object? thread, Object? text) => contentHash('$thread|$text');

  /// What the PC tells the phone about one request.
  Data _answer(Data ask) {
    final attempt = ask['try'] ?? 1;
    if (ask['changed'] != null) {
      return {
        'state': 'failed',
        'text': 'This request changed after it was sent, so your PC did not answer it. Send it again.',
        'for': ask['changed'],
        'try': attempt,
      };
    }
    final ended = {'done', 'failed'}.contains(ask['status']);
    final text = '${ask["reply"] ?? ""}';
    return {
      'state': ended ? ask['status'] : 'working',
      // A private word added after the reply was collected still keeps it here.
      'text': _allowed([text]) ? text : 'This reply has private words, so it stays on your PC.',
      if (!ended) 'phase': switch (ask['status']) {
        'queued' => 'queued',
        'review' => 'review',
        _ => 'running',
      },
      'for': ask['bind'] ?? bindOf(ask['thread'], ask['text']),
      'try': attempt,
    };
  }

  /// The PC shares its work, or this phone sees a PC that does.
  bool get on => state['on'] == true;

  static String _canon(Object? v) => jsonEncode(_sorted(v));
  static Object? _sorted(Object? v) => switch (v) {
    final Map m => {for (final k in m.keys.map((k) => '$k').toList()..sort()) k: _sorted(m[k])},
    final List l => [for (final x in l) _sorted(x)],
    _ => v,
  };

  bool _allowed(Iterable<Object?> values) => !values.any((v) => v != null && ws.containsProtectedContent('$v'));

  Iterable<Data> get _askMessages => [
    for (final rows in (ws.data['threads'] as Map).values)
      for (final m in (rows as List).cast<Data>())
        if (m['ask'] == true) m,
  ];

  /// This device's side of every shared record it may write.
  Map<String, Data> local() {
    if (!on) return {};
    return {
      for (final t in ws.tasks)
        if (_allowed([t['text']])) 'task/${t["id"]}': {for (final f in _taskFields) f: t[f]},
      if (!reader) ...{
        'reply/pc': {'state': 'on'},
        for (final p in ws.projects)
          if (_allowed([p['name']]))
            'project/${p["id"]}': {
              'name': p['name'],
              'goal': _allowed([p['goal']]) ? clip('${p["goal"] ?? ""}', 600) : '',
              'kind': p['kind'],
              'closed': p['closed'] == true,
              'steps': [
                for (final s in ((p['steps'] as List?) ?? const []).take(40))
                  if (_allowed([s['text']])) {'text': s['text'], 'done': s['done'] == true},
              ],
            },
        for (final a in ws.approvals.take(30))
          if (_allowed([a['preview'], a['destination']]) && '${a["preview"]}'.length <= 8000)
            'approval/${a["id"]}': {
              for (final f in _approvalFields)
                if (a[f] != null) f: a[f],
            },
        for (final e in asks.entries) 'reply/${e.key}': _answer(e.value as Data),
      } else ...{
        for (final a in ws.approvals)
          if ({'approved', 'denied'}.contains(a['status']) &&
              (_records['approval/${a["id"]}'] as Map?)?['data']?['status'] == 'pending')
            'decision/${a["id"]}': {
              'approve': a['status'] == 'approved',
              'contentHash': a['contentHash'],
              for (final f in _releaseFields)
                if (a[f] != null) f: a[f],
              'at': a['resolvedAt'],
            },
        for (final m in _askMessages)
          'ask/${m["id"]}': {
            'text': m['body'],
            'thread': m['askThread'],
            'at': m['at'],
            'bind': bindOf(m['askThread'], m['body']),
            if (m['askTry'] != null) 'try': m['askTry'],
          },
      },
    };
  }

  bool _mine(String key) =>
      (reader ? const {'task', 'decision', 'ask'} : const {'task', 'project', 'approval', 'reply'})
          .contains(key.split('/').first);

  /// Changes since the last exchange.
  Data push() {
    final now = local();
    return {
      for (final e in now.entries)
        if (_records[e.key] == null)
          e.key: {'data': e.value}
        else if (_canon(_records[e.key]['data']) != _canon(e.value))
          e.key: {'base': _records[e.key]['rev'], 'data': e.value},
      for (final key in _records.keys)
        if (_mine(key) && !now.containsKey(key)) key: {'base': _records[key]['rev'], 'deleted': true},
    };
  }

  /// Applies an answer to [sent]. Returns true when another exchange is needed.
  bool apply(Data res, Data sent) {
    final changes = Map<String, dynamic>.from(res['changes'] as Map? ?? const {});
    if (res['reset'] == true) {
      final replaced = state['epoch'] != null && state['epoch'] != res['epoch'];
      state['epoch'] = res['epoch'];
      if (!reader && replaced) {
        // The gateway lost its copy. The PC's own data is the one to keep.
        _records.clear();
        state['cursor'] = 0;
        return true;
      }
      for (final key in _records.keys.toList()) {
        if (changes.containsKey(key)) continue;
        _records.remove(key);
        _remove(key);
      }
    }
    for (final e in (res['accepted'] as Map? ?? const {}).entries) {
      final change = sent[e.key] as Map?;
      if (change == null) continue;
      change['deleted'] == true
          ? _records.remove(e.key)
          : _records['${e.key}'] = {'rev': e.value, 'data': change['data']};
    }
    var again = false;
    for (final e in (res['conflicts'] as Map? ?? const {}).entries) {
      again = true;
      _receive('${e.key}', e.value as Map);
    }
    for (final e in changes.entries) {
      _receive(e.key, e.value as Map);
    }
    state['epoch'] = res['epoch'];
    state['cursor'] = res['cursor'];
    return again;
  }

  void _receive(String key, Map change) {
    final base = (_records[key] as Map?)?['data'];
    final mine = local()[key];
    final edited = mine != null && _canon(mine) != _canon(base);
    if (change['deleted'] == true) {
      // Work this device never shared before is new, not the deleted record.
      if (mine != null && (base == null || _mine(key) && !key.startsWith('task/'))) {
        _records[key] = {'rev': change['rev'], 'data': null};
      } else {
        // A deletion wins over an edit, so removed work never comes back.
        _records.remove(key);
        _remove(key);
      }
      return;
    }
    final data = Map<String, dynamic>.from(change['data'] as Map);
    _records[key] = {'rev': change['rev'], 'data': data};
    if (key.startsWith('task/') && edited) {
      _set(key, _mergeTask(data, mine, base is Map ? base : const {}));
    } else if (!_mine(key) || key.startsWith('task/')) {
      _set(key, data);
    }
  }

  /// Keeps both sides' changes. When both changed the same words or date, the
  /// other side's stay and this side's become a second task.
  Data _mergeTask(Data theirs, Data mine, Map base) {
    final merged = {...theirs};
    var clash = false;
    for (final f in _taskFields) {
      if (mine[f] == base[f] || mine[f] == theirs[f]) continue;
      if (theirs[f] == base[f]) {
        merged[f] = mine[f];
      } else if (f == 'text' || f == 'due') {
        clash = true;
      }
    }
    if (clash) {
      ws.tasks.insert(0, <String, dynamic>{'id': id(), ...mine, 'text': '${mine["text"]} (your other version)', 'at': now()});
    }
    return merged;
  }

  void _set(String key, Data data) {
    final cut = key.indexOf('/');
    final kind = key.substring(0, cut), rowId = key.substring(cut + 1);
    void upsert(List<Data> rows, Data Function() create) {
      final row = rows.where((r) => r['id'] == rowId).firstOrNull;
      row == null ? rows.insert(0, {...create(), ...data, 'id': rowId}) : row.addAll(data);
    }

    // A change made before the creator removed some words cannot bring them back.
    if (ws.staleForgotten(data, data['at'])) return;
    switch (kind) {
      case 'task':
        upsert(ws.tasks, () => <String, dynamic>{'at': now()});
      case 'project' when reader:
        final fields = {
          for (final field in const ['name', 'goal', 'kind', 'closed', 'steps'])
            if (data.containsKey(field)) field: data[field],
        };
        final existing = ws.find(rowId);
        final project = existing ?? {'id': rowId, 'at': now(), 'backlog': false};
        project.addAll(fields);
        Workspace.initializeProjectPolicy(project);
        if (existing == null) ws.projects.insert(0, project);
      case 'approval' when reader:
        final approval = ws.approvals.where((a) => a['id'] == rowId).firstOrNull;
        final fields = {
          for (final f in _approvalFields)
            if (data[f] != null) f: data[f],
        };
        if (approval == null) {
          ws.approvals.insert(0, {...fields, 'id': rowId, 'requestedBy': 'agent'});
        } else {
          for (final f in _releaseFields) {
            if (!fields.containsKey(f)) approval.remove(f);
          }
          approval.addAll(fields);
        }
      case 'reply' when reader:
        _reply(rowId, data);
      case 'decision' when !reader:
        _decide(rowId, data);
      case 'ask' when !reader:
        _acceptAsk(rowId, data);
    }
  }

  void _remove(String key) {
    final cut = key.indexOf('/');
    final kind = key.substring(0, cut), rowId = key.substring(cut + 1);
    if (kind == 'task') ws.tasks.removeWhere((t) => t['id'] == rowId);
    if (kind == 'ask') {
      // Taken back on the phone. A run that already started is stopped next.
      asks[rowId]?['status'] == 'started' ? asks[rowId]['status'] = 'stop' : asks.remove(rowId);
    }
    if (!reader) return;
    if (key == 'reply/pc') state['on'] = false;
    if (kind == 'approval') ws.approvals.removeWhere((a) => a['id'] == rowId);
    if (kind == 'project') {
      ws.projects.removeWhere((p) => p['id'] == rowId);
      (ws.data['threads'] as Map).removeWhere((k, _) => '$k'.startsWith('$rowId/'));
    }
  }

  /// Takes a request from the phone. A second delivery of the same request
  /// changes nothing; the same id with other words or another chat is refused;
  /// a later try runs again only after a failure the phone was told about.
  void _acceptAsk(String askId, Data data) {
    final bind = bindOf(data['thread'], data['text']);
    final attempt = data['try'] is int ? data['try'] as int : 1;
    final known = asks[askId] as Data?;
    if (known == null) {
      asks[askId] = <String, dynamic>{
        'text': '${data["text"]}',
        'thread': '${data["thread"]}',
        'at': '${data["at"]}',
        'status': 'queued',
        'bind': bind,
        'try': attempt,
      };
      return;
    }
    if ((known['bind'] ?? bindOf(known['thread'], known['text'])) != bind) {
      if (known['changed'] == bind) return;
      known['changed'] = bind;
      if (known['status'] == 'queued') known['status'] = 'failed';
      ws.recordAudit(
        actor: 'creator',
        action: 'phone_request_refused',
        outcome: 'blocked',
        detail: 'The same request id arrived with different content.',
      );
      return;
    }
    if (attempt <= ((known['try'] as int?) ?? 1)) return;
    known['try'] = attempt;
    // An answered request keeps its answer; only a failed one goes back in the queue.
    if (known['status'] == 'failed') {
      known
        ..['at'] = '${data["at"]}'
        ..['status'] = 'queued'
        ..remove('reply')
        ..remove('run');
    }
  }

  /// This phone was removed by its PC: nothing that still waits will be run.
  void unlinked() {
    for (final m in _askMessages.toList()) {
      m
        ..remove('ask')
        ..['state'] = 'error'
        ..['errorDetail'] = 'Your PC removed this phone before it ran this. Connect again, then send it again.';
    }
    state['on'] = false;
  }

  void _reply(String askId, Data data) {
    if (askId == 'pc') {
      state['on'] = true;
      return;
    }
    final asked = _askMessages.where((m) => m['id'] == askId).firstOrNull;
    if (asked == null) return;
    // An answer to other words, or to an earlier try, is not this request's.
    if (data['for'] != null && data['for'] != bindOf(asked['askThread'], asked['body'])) return;
    if (data['try'] is int && (data['try'] as int) < ((asked['askTry'] as int?) ?? 1)) return;
    if (data['state'] == 'working') {
      asked['state'] = {'queued', 'review'}.contains(data['phase']) ? 'waiting' : 'sent';
      if (data['phase'] == 'review') {
        asked['askNote'] = 'Waiting for your review';
      } else {
        asked.remove('askNote');
      }
      return;
    }
    asked.remove('ask');
    asked['state'] = 'complete';
    final thread = '${asked["askThread"]}';
    final earlier = ws.messages(thread).where((m) => m['replyTo'] == askId).firstOrNull;
    if (earlier != null) {
      earlier
        ..['body'] = '${data["text"]}'
        ..['state'] = data['state'] == 'done' ? 'complete' : 'error';
      return;
    }
    ws.add(
      thread,
      '${data["text"]}',
      source: 'From your PC',
      origin: 'local',
      state: data['state'] == 'done' ? 'complete' : 'error',
    )['replyTo'] = askId;
  }

  /// Applies a phone's answer only to the exact version the phone showed.
  void _decide(String approvalId, Data data) {
    final a = ws.approvals.where((x) => x['id'] == approvalId).firstOrNull;
    final target = WorkspaceContractCompat.parseLegacyPhoneApproval(data);
    final intent = ws.releaseIntent(approvalId);
    // Phone requests authorize sending one exact prompt, not a publication.
    if (intent == null && a?['action'] == 'phone_request' &&
        a?['destination'] == 'Your AI on this PC' &&
        asks[a?['contentVersion']]?['status'] == 'review' &&
        a?['contentHash'] is String && a?['contentHash'] == data['contentHash']) {
      if (a!['note'] == 'Answered on your phone') return;
      final expiry = DateTime.tryParse(a['expiresAt']?.toString() ?? '');
      if (a['status'] == 'pending' && data['approve'] is bool &&
          expiry != null && expiry.isAfter(DateTime.now()) &&
          ws.resolveApproval(approvalId, approve: data['approve'] == true,
              note: 'Answered on your phone')) {
        return;
      }
    }
    final same = !target.isAmbiguous && a != null && intent != null &&
        _releaseFields.every((f) => a[f] == data[f]) &&
        data['variantId'] == intent.variantId && data['revisionVersion'] == intent.revisionVersion &&
        data['destination'] == intent.destination && target.itemId == intent.itemId &&
        target.revisionId == intent.revisionId &&
        target.approvalFingerprint == intent.approvalFingerprint;
    if (same && a['note'] == 'Answered on your phone') return;
    if (same && a['status'] == 'pending' && data['approve'] is bool &&
        ReleaseCoordinator(ws).canApproveReleaseIntent(
          approvalId, fingerprint: target.approvalFingerprint!,
        ) &&
        ws.resolveApproval(approvalId, approve: data['approve'] == true, note: 'Answered on your phone')) {
      return;
    }
    // The same stale answer delivered again is reported once.
    final refused = (state['refused'] ??= <dynamic>[]) as List;
    final mark = _canon([
      approvalId, for (final f in _releaseFields) data[f],
      data['contentHash'], data['at'],
    ]);
    if (refused.contains(mark)) return;
    refused.add(mark);
    if (refused.length > 200) refused.removeRange(0, refused.length - 200);
    ws.recordAudit(
      actor: 'creator',
      action: 'phone_approval_refused',
      outcome: 'blocked',
      detail: target.isAmbiguous
          ? 'Legacy phone decision has no exact item revision and fingerprint'
          : 'Phone decision is changed, expired or already answered',
    );
    ws.add(
      'home',
      target.isAmbiguous
          ? 'This phone decision did not identify the exact item and revision. Nothing was approved. Review the current version on your PC.'
          : 'Your phone answered an approval that had changed, expired or already been answered. Nothing was approved. Check Activity for the current version.',
      source: 'Creator manager',
      origin: 'local',
      state: 'local',
    );
  }

  /// Requests from the phone that this PC should start now.
  List<MapEntry<String, dynamic>> readyAsks(DateTime time) {
    for (final a in asks.values) {
      final at = DateTime.tryParse('${a["at"]}');
      if (a['status'] == 'queued' && (at == null || time.difference(at) > _askLife)) {
        a['status'] = 'failed';
        a['reply'] = 'This waited more than 3 days, so your PC did not run it. Send it again if you still want it.';
      }
    }
    return asks.entries.where((e) => e.value['status'] == 'queued').toList();
  }

  /// Copies a finished reply back for the phone. The reply is the one saved
  /// under this request's own run ([runId]), wherever it sits in the chat.
  /// [state] is how that run ended: 'completed', 'failed', 'cancelled' or
  /// 'needsConfirmation'; null when no run was ever saved for it.
  void collectReply(Data ask, {String? runId, String? state}) {
    final replies = runId == null
        ? const <Data>[]
        : ws.messages('${ask["thread"]}').where((m) => m['me'] != true && m['record'] == runId).toList();
    final ok = state == 'completed' &&
        replies.isNotEmpty &&
        replies.every((m) => {null, 'complete', 'recovered', 'local'}.contains(m['state']));
    final text = replies.map((m) => '${m["body"]}').join('\n\n').trim();
    ask['status'] = ok && text.isNotEmpty ? 'done' : 'failed';
    ask['reply'] = ok && text.isNotEmpty
        ? (_allowed([text]) ? clip(text, 12000) : 'This reply has private words, so it stays on your PC.')
        : switch (state) {
            'completed' => 'Your PC finished this, but its reply was not kept. Open the chat on your PC.',
            'needsConfirmation' =>
              'Your PC was cut off while it was changing something. Check it on your PC before you ask again.',
            'cancelled' => 'This was stopped on your PC.',
            _ => 'This reply did not finish. Open the chat on your PC to try again.',
          };
  }
}
