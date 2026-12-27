import 'dart:convert';

import '../data/workspace.dart';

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

  Data get _records => (state['records'] ??= <String, dynamic>{}) as Data;
  Data get asks => (state['asks'] ??= <String, dynamic>{}) as Data;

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
              for (final f in const [
                'action', 'destination', 'contentVersion', 'contentHash', 'preview', //
                'status', 'expiresAt', 'projectId', 'createdAt', 'note',
              ])
                if (a[f] != null) f: a[f],
            },
        for (final e in asks.entries)
          'reply/${e.key}': {
            'state': {'done', 'failed'}.contains(e.value['status']) ? e.value['status'] : 'working',
            'text': e.value['reply'] ?? '',
          },
      } else ...{
        for (final a in ws.approvals)
          if ({'approved', 'denied'}.contains(a['status']) &&
              (_records['approval/${a["id"]}'] as Map?)?['data']?['status'] == 'pending')
            'decision/${a["id"]}': {
              'approve': a['status'] == 'approved',
              'contentHash': a['contentHash'],
              'at': a['resolvedAt'],
            },
        for (final m in _askMessages)
          'ask/${m["id"]}': {'text': m['body'], 'thread': m['askThread'], 'at': m['at']},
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
        upsert(ws.projects, () => {'team': [0, 1, 4, 5, 6], 'at': now(), 'backlog': false});
      case 'approval' when reader:
        upsert(ws.approvals, () => {'requestedBy': 'agent'});
      case 'reply' when reader:
        _reply(rowId, data);
      case 'decision' when !reader:
        _decide(rowId, data);
      case 'ask' when !reader:
        asks.putIfAbsent(rowId, () => <String, dynamic>{
          'text': '${data["text"]}',
          'thread': '${data["thread"]}',
          'at': '${data["at"]}',
          'status': 'queued',
        });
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

  void _reply(String askId, Data data) {
    if (askId == 'pc') {
      state['on'] = true;
      return;
    }
    final asked = _askMessages.where((m) => m['id'] == askId).firstOrNull;
    if (asked == null) return;
    if (data['state'] == 'working') {
      asked['state'] = 'sent';
      return;
    }
    asked.remove('ask');
    asked['state'] = 'complete';
    ws.add(
      '${asked["askThread"]}',
      '${data["text"]}',
      source: 'From your PC',
      origin: 'local',
      state: data['state'] == 'done' ? 'complete' : 'error',
    );
  }

  /// Applies a phone's answer only to the exact version the phone showed.
  void _decide(String approvalId, Data data) {
    final a = ws.approvals.where((x) => x['id'] == approvalId).firstOrNull;
    final same = a != null && a['status'] == 'pending' && a['contentHash'] == data['contentHash'];
    if (same && ws.resolveApproval(approvalId, approve: data['approve'] == true, note: 'Answered on your phone')) return;
    if (a?['note'] == 'Answered on your phone') return;
    ws.recordAudit(
      actor: 'creator',
      action: 'phone_approval_refused',
      outcome: 'blocked',
      detail: '${a?["action"] ?? "approval"} · changed, expired or already answered',
    );
    ws.add(
      'home',
      'Your phone answered an approval that had changed, expired or already been answered. Nothing was approved. Check Activity for the current version.',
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

  /// Copies a finished reply back for the phone.
  void collectReply(Data ask) {
    final after = ws.messages('${ask["thread"]}').skip(ask['from'] as int).where((m) => m['me'] != true).toList();
    final ok = after.isNotEmpty && {null, 'complete', 'recovered', 'local'}.contains(after.last['state']);
    final text = after.map((m) => '${m["body"]}').join('\n\n').trim();
    ask['status'] = ok && text.isNotEmpty ? 'done' : 'failed';
    ask['reply'] = !ok || text.isEmpty
        ? 'This reply did not finish. Open the chat on your PC to try again.'
        : _allowed([text])
        ? clip(text, 12000)
        : 'This reply has private words, so it stays on your PC.';
  }
}
