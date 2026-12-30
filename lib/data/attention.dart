part of 'workspace.dart';

/// One thing that waits for the creator. It is worked out from the current
/// state each time, so finishing or fixing it clears it everywhere.
typedef Attention = ({String key, String title, String link, String seen});
typedef Notice = ({String title, String body, String link});

extension AttentionList on Workspace {
  /// Days to wait after the last milestone before suggesting to archive.
  /// Zero means never.
  int get closeAfterDays => (data['closeAfterDays'] as int?) ?? 3;

  bool looksFinished(Data p, DateTime time) {
    final steps = (p['steps'] as List?) ?? const [];
    if (closeAfterDays == 0 || p['closed'] == true || steps.isEmpty) return false;
    if (steps.any((s) => s['done'] != true)) return false;
    if (tasks.any((t) => t['project'] == p['id'] && t['done'] != true)) return false;
    // Nothing may still be waiting: a decision, a scheduled release or a request.
    if (approvals.any((a) => a['projectId'] == p['id'] && a['status'] == 'pending')) return false;
    if (publicationSchedules.any((s) => s['projectId'] == p['id'] && s['status'] == 'scheduled locally')) return false;
    if (openInputs('${p["id"]}').isNotEmpty) return false;
    DateTime? last;
    for (final s in steps) {
      final at = DateTime.tryParse('${s['doneAt'] ?? s['at']}');
      if (at != null && (last == null || at.isAfter(last))) last = at;
    }
    return last != null && !time.isBefore(last.add(Duration(days: closeAfterDays)));
  }

  Map get _snoozed => (data['snoozed'] ??= <String, dynamic>{}) as Map;

  void snooze(String key, DateTime until) {
    _snoozed[key] = until.toIso8601String();
    // It counts as new again when the snooze ends.
    (data['alertDays'] as Map?)?.remove(key);
    ((data['noticed'] as Map?)?['keys'] as List?)?.removeWhere((k) => '$k'.startsWith('$key@'));
    save();
  }

  List<Attention> attention(DateTime time, {bool includeSnoozed = false}) {
    final today = day(time);
    final found = <Attention>[
      for (final a in pendingApprovals)
        (
          key: 'approval-${a["id"]}',
          title: 'Decide · ${a["action"]} · ${a["destination"]}',
          link: 'approval:${a["id"]}',
          seen: '',
        ),
    ];
    final projectsSeen = <String>{};
    for (final g in goals) {
      final p = find(g['projectId']);
      // Only the latest goal of a project counts, however often it stopped.
      if (p == null || p['closed'] == true || !projectsSeen.add('${p["id"]}')) continue;
      if (!const {'needs_input', 'failed'}.contains(g['status']) || g['reason'] == null) continue;
      if (g['stoppedAt'] != null && g['stoppedAt'] != productionVersion(p)) continue;
      found.add((
        key: 'goal-${p["id"]}',
        title: '${p["name"]} · ${clip('${g["reason"]}', 140)}',
        link: 'project:${p["id"]}',
        seen: contentHash('${g["reason"]}'),
      ));
    }
    for (final r in openInputs()) {
      found.add((
        key: 'input-${r["id"]}',
        title: '${find(r["projectId"])?["name"]} needs · ${clip(inputLine(r), 150)}',
        link: 'project:${r["projectId"]}',
        seen: '',
      ));
    }
    found.addAll(_decisions());
    for (final t in tasks) {
      final due = t['due']?.toString();
      if (t['done'] == true || due == null || due.compareTo(today) > 0) continue;
      if (t['project'] != null && find(t['project'])?['closed'] == true) continue;
      found.add((
        key: 'task-${t["id"]}',
        title: '${due == today ? "Due today" : "Overdue"} · ${clip('${t["text"]}', 110)}',
        link: 'tasks',
        seen: today,
      ));
    }
    for (final i in openIncidents) {
      found.add((
        key: 'incident-${i["id"]}',
        title: 'Problem with a post · ${i["channel"] ?? i["provider"]} · ${clip('${i["title"] ?? i["detail"]}', 74)}',
        link: 'incident:${i["id"]}',
        seen: '',
      ));
    }
    for (final p in active.where((p) => looksFinished(p, time))) {
      found.add((
        key: 'finished-${p["id"]}',
        title: 'All milestones are done · Archive ${p["name"]}?',
        link: 'finished:${p["id"]}',
        seen: '',
      ));
    }
    for (final post in dueChecks(time)) {
      final window = nextCheck(post, time).label;
      found.add((
        key: 'post-${post["id"]}-$window',
        title: '$window review · ${post["channel"]} · ${clip('${post["title"]}', 74)}',
        link: 'post:${post["id"]}',
        seen: '',
      ));
    }
    if (includeSnoozed) return found;
    return found.where((a) {
      final until = DateTime.tryParse('${_snoozed[a.key]}');
      return until == null || !until.isAfter(time);
    }).toList();
  }

  /// One unresolved decision per cause, however many jobs share the cause.
  List<Attention> _decisions() {
    final jobs = [...creatorSchedules, ...routines];
    List<Data> of(String cause) => jobs.where((j) => j['decision'] == cause).toList();
    String count(List<Data> list, String one, String many) => list.length == 1 ? '“${list.single["name"]}” $one' : '${list.length} $many';
    final out = <Attention>[];
    void add(String cause, String Function(List<Data>) title) {
      final list = of(cause);
      if (list.isEmpty) return;
      out.add((
        key: 'decision-$cause',
        title: title(list),
        link: 'decision:$cause',
        seen: contentHash(list.map((j) => '${j["id"]}${j["lastAt"] ?? j["missedDay"] ?? ""}').join(',')),
      ));
    }

    add('interrupted', (l) => 'Decide · ${count(l, "stopped part-way", "scheduled turns stopped part-way")} · check the chat before running again');
    add('missed', (l) => 'Decide · ${count(l, "was missed", "scheduled turns were missed")} while the app or your AI was unavailable · run now or skip');
    add('account', (l) => 'Decide · ${count(l, "is paused", "automations are paused")} because the model or account changed');
    return out;
  }

  /// The jobs behind one decision.
  List<Data> decisionJobs(String cause) =>
      [...creatorSchedules, ...routines].where((j) => j['decision'] == cause).toList();

  /// Everything new since the last phone notice, as one notice. Nothing is
  /// returned or marked as told during quiet hours, so it arrives afterwards.
  Notice? noticeDue(DateTime time) {
    if (!localAlerts || inQuietHours(time)) return null;
    final first = data['noticed'] == null;
    final noticed = (data['noticed'] ??= <String, dynamic>{}) as Map;
    final home = messages('home');
    // While all work is paused only a problem with a post is reported. The
    // rest stays unmarked, so it is told after the creator resumes.
    final waiting = paused ? attention(time).where((a) => a.key.startsWith('incident-')).toList() : attention(time);
    final told = ((noticed['keys'] as List?) ?? const []).toSet();
    final keys = [if (paused) ...told, for (final a in waiting) '${a.key}@${a.seen}'];
    final fresh = [for (final a in waiting) if (!told.contains('${a.key}@${a.seen}')) a];
    final from = home.lastIndexWhere((m) => m['id'] == noticed['last']) + 1;
    final replies = paused || first || from == 0 && noticed['last'] != null
        ? const <Data>[]
        : home
              .skip(from)
              .where(
                (m) =>
                    m['me'] != true &&
                    !const {'sending', 'streaming'}.contains(m['state']) &&
                    !'${m["body"]}'.startsWith('Needs your attention'),
              )
              .toList();
    noticed['keys'] = keys.toSet().toList();
    if (!paused) noticed['last'] = home.lastOrNull?['id'];
    if (fresh.isEmpty && replies.isEmpty) return null;
    save();
    String line(Data m) => clip(clean('${m["body"]}'), 160);
    if (fresh.length + replies.length == 1) {
      return fresh.isEmpty
          ? (title: '${replies.single["source"] ?? "Creator Agent"}', body: line(replies.single), link: 'chat')
          : (title: 'Needs your attention', body: fresh.single.title, link: fresh.single.link);
    }
    return (
      title: fresh.isEmpty ? '${replies.length} new messages' : '${fresh.length + replies.length} updates',
      body: [...fresh.map((a) => a.title), ...replies.map(line)].take(5).join('\n'),
      link: fresh.isEmpty ? 'chat' : 'activity',
    );
  }
}
