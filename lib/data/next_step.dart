part of 'workspace.dart';

/// One thing the creator could do next, with the reasons for its place.
typedef NextStep = ({
  String key,
  String kind,
  String say,
  String link,
  int score,
  List<String> why,
});

/// Picks the next step from what is on record. Hard blockers and deadlines
/// always come before suggestions; the creator's own feedback only reorders
/// the suggestions.
extension NextSteps on Workspace {
  static const noStep =
      'Track your latest published post in Channel review → Posts to compare it at 24 hours and seven days.';

  /// Below this a step is a suggestion, at or above it a blocker or deadline.
  static const _firm = 60;

  Map get _stepFeedback =>
      (data['stepFeedback'] ??= <String, dynamic>{}) as Map;

  /// Remembers whether a kind of suggestion was useful to the creator.
  void noteStepFeedback(String kind, {required bool useful}) {
    final now = (_stepFeedback[kind] as num?)?.toInt() ?? 0;
    _stepFeedback[kind] = (now + (useful ? 1 : -1)).clamp(-4, 4);
  }

  List<NextStep> rankedSteps(DateTime time) {
    final today = day(time);
    final tomorrow = day(DateTime(time.year, time.month, time.day + 1));
    final waiting = {
      for (final a in attention(time, includeSnoozed: true)) a.key,
    };
    final shown = {for (final a in attention(time)) a.key};
    bool snoozed(String key) => waiting.contains(key) && !shown.contains(key);
    final found = <NextStep>[];
    void add(
      String key,
      String kind,
      String say,
      String link,
      int score,
      List<String> why,
    ) {
      if (snoozed(key)) return;
      var value = score;
      final reasons = [...why];
      if (score < _firm) {
        final liked = (_stepFeedback[kind] as num?)?.toInt() ?? 0;
        if (liked != 0) {
          value += liked * 3;
          reasons.add(
            liked > 0
                ? 'You acted on steps like this before.'
                : 'You passed on steps like this before, so it ranks lower.',
          );
        }
        final open = tasks.where((t) => t['done'] != true).length;
        if (open > 8) {
          value -= 5;
          reasons.add('$open tasks are already open.');
        }
        if (inQuietHours(time)) {
          value -= 10;
          reasons.add('It is outside your working hours, so this can wait.');
        }
        // A suggestion never outranks a blocker or a deadline.
        value = value.clamp(0, _firm - 1);
      }
      found.add((
        key: key,
        kind: kind,
        say: say,
        link: link,
        score: value,
        why: reasons,
      ));
    }

    for (final i in openIncidents) {
      add(
        'incident-${i["id"]}',
        'safety',
        'Check the problem with the ${i["channel"] ?? i["provider"]} post before anything else goes out.',
        'incident:${i["id"]}',
        120,
        ['A post went wrong and waits for you.'],
      );
    }
    final filming = tasks
        .where(
          (t) =>
              t['done'] != true &&
              '${t["due"]}' == tomorrow &&
              '${t["text"]}'.toLowerCase().contains('film'),
        )
        .firstOrNull;
    for (final a in pendingApprovals.take(1)) {
      add(
        'approval-${a["id"]}',
        'approval',
        filming != null
            ? 'Filming is due tomorrow. Clear the script approval before starting another project.'
            : 'Decide on “${approvalTitle(a)}” in Approvals.',
        'approval:${a["id"]}',
        filming != null ? 110 : 100,
        [
          'Work is stopped until you decide.',
          if (pendingApprovals.length > 1)
            '${pendingApprovals.length} decisions are waiting.',
          if (filming != null) 'Filming is due tomorrow.',
        ],
      );
    }
    for (final r in openInputs()) {
      final names = (r['roles'] as List).join(' and ');
      add(
        'input-${r["id"]}',
        'blocker',
        '${find(r["projectId"])?["name"]} needs one thing from you: ${inputLine(r)}.',
        'project:${r["projectId"]}',
        95 + ((r['roles'] as List).length - 1).clamp(0, 4),
        [
          'The $names cannot continue without it.',
          'It is the smallest missing input.',
        ],
      );
    }
    for (final a in attention(
      time,
      includeSnoozed: true,
    ).where((a) => a.key.startsWith('goal-'))) {
      add(a.key, 'blocker', '${a.title}.', a.link, 90, [
        'An active project stopped here.',
      ]);
    }
    for (final a in attention(
      time,
      includeSnoozed: true,
    ).where((a) => a.key.startsWith('decision-'))) {
      add(a.key, 'decision', '${a.title}.', a.link, 88, [
        'Scheduled work waits for this one decision.',
      ]);
    }
    final dated =
        tasks
            .where(
              (t) =>
                  t['done'] != true &&
                  t['due'] != null &&
                  find(t['project'])?['closed'] != true,
            )
            .toList()
          ..sort((a, b) => '${a["due"]}'.compareTo('${b["due"]}'));
    for (final t in dated) {
      final due = '${t["due"]}';
      if (due.compareTo(tomorrow) > 0) break;
      final late = due.compareTo(today) < 0;
      final days = late
          ? DateTime.parse(today)
                .difference(DateTime.tryParse(due) ?? time)
                .inDays
                .clamp(1, 10)
          : 0;
      add(
        'task-${t["id"]}',
        'deadline',
        late
            ? 'Finish “${clip('${t["text"]}', 90)}”. It was due $due.'
            : due == today
            ? 'Finish “${clip('${t["text"]}', 90)}”. It is due today.'
            : 'Prepare “${clip('${t["text"]}', 90)}”. It is due tomorrow.',
        'tasks',
        late
            ? 84 + days
            : due == today
            ? 82
            : 65,
        [
          late
              ? 'The deadline passed $days day${days == 1 ? "" : "s"} ago.'
              : due == today
              ? 'The deadline is today.'
              : 'The deadline is tomorrow.',
        ],
      );
    }
    for (final r in dueChecks(time).take(2)) {
      final check = nextCheck(r, time);
      final closes = publishedAt(r).add(
        check.label == '24h'
            ? const Duration(hours: 30)
            : const Duration(days: 8),
      );
      final left = closes.difference(time);
      add(
        'post-${r["id"]}-${check.label}',
        'review',
        'Log the ${check.label} results for “${clip(r["title"], 54)}” in Channel review → Posts.',
        'post:${r["id"]}',
        70 + (left.inHours < 6 ? 8 : 0),
        [
          'Numbers logged after ${day(closes)} ${clock(closes.toIso8601String())} cannot be compared with earlier posts at the same age.',
        ],
      );
    }
    final feedback = feedbackItems
        .where((f) => f['status'] == 'open')
        .firstOrNull;
    if (feedback != null) {
      add(
        'feedback-${feedback["id"]}',
        'audience',
        'Check this ${feedback["channel"]} audience ${feedback["kind"]} before planning another post — ${clip(feedback["text"], 95)}',
        'channel',
        50,
        ['Something your audience asked for comes before a new idea.'],
      );
    }
    final busy = active.where((p) => p['backlog'] != true).length >= 3;
    if (busy) {
      add(
        'capacity',
        'improve',
        'Three productions already fill the available time. Improve one of them before opening a fourth.',
        'projects',
        45,
        [
          'Three projects are active, so finishing one helps more than starting another.',
        ],
      );
    }
    final undated =
        tasks.where((t) => t['done'] != true && t['due'] == null).firstOrNull ??
        tasks.where((t) => t['done'] != true).firstOrNull;
    if (undated != null) {
      add('open-task', 'task', 'Start with ${undated["text"]}.', 'tasks', 40, [
        'It is your first open task and nothing is blocked or due.',
      ]);
    }
    for (final p in active.where((p) => looksFinished(p, time))) {
      add(
        'finished-${p["id"]}',
        'archive',
        'All milestones of ${p["name"]} are done. Archive it when you are ready.',
        'finished:${p["id"]}',
        30,
        ['No release, approval or request is still open for it.'],
      );
    }
    // Only ideas that rest on a record: an audience request, a comparable or a lesson.
    const rank = {
      'audience': 44,
      'trend': 34,
      'comparable': 34,
      'memory': 26,
      'experiment': 24,
      'verified': 24,
    };
    for (final i
        in rows('ideas')
            .where((i) => i['status'] == 'open' && rank.containsKey(i['kind']))
            .take(6)) {
      add(
        'idea-${i["id"]}',
        'idea:${i["kind"]}',
        'Consider this idea: ${i["title"]}.',
        'ideas',
        rank[i['kind']]! - (busy ? 15 : 0),
        [
          clip('${i["reason"]}', 120),
          if (busy) 'Three projects are active, so new ideas wait.',
        ],
      );
    }
    final order = {for (var i = 0; i < found.length; i++) found[i].key: i};
    found.sort(
      (a, b) => b.score != a.score
          ? b.score.compareTo(a.score)
          : order[a.key]!.compareTo(order[b.key]!),
    );
    return found;
  }
}
