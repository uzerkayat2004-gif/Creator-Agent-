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

  /// Everything new since the last phone notice, as one notice. Nothing is
  /// returned or marked as told during quiet hours, so it arrives afterwards.
  Notice? noticeDue(DateTime time) {
    if (!localAlerts || inQuietHours(time)) return null;
    final first = data['noticed'] == null;
    final noticed = (data['noticed'] ??= <String, dynamic>{}) as Map;
    final home = messages('home');
    final waiting = attention(time);
    final keys = [for (final a in waiting) '${a.key}@${a.seen}'];
    final told = ((noticed['keys'] as List?) ?? const []).toSet();
    final fresh = [for (final a in waiting) if (!told.contains('${a.key}@${a.seen}')) a];
    final from = home.lastIndexWhere((m) => m['id'] == noticed['last']) + 1;
    final replies = first || from == 0 && noticed['last'] != null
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
    noticed['keys'] = keys;
    noticed['last'] = home.lastOrNull?['id'];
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
