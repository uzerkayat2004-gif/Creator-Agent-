part of 'agent_controller.dart';

const _briefLookups = 2;
const _briefFresh = Duration(hours: 12);

/// The brief that comes with the creator's first Main Chat message of the day.
/// It is claimed and saved first, so a crash or a second message cannot repeat
/// it, then completed in place once the public checks return.
extension FirstBrief on AgentController {
  ///
  /// [instant] is the real time; days and hours shown use the creator's zone.
  void _prepareFirstBrief(DateTime instant, String said) {
    final time = workspace.creatorLocal(instant);
    final today = day(time);
    final shown = '${workspace.data['dailyBriefShownDate'] ?? ''}';
    final delivery = workspace.data['briefDelivery'];
    if (shown == today && delivery is Map && delivery['day'] == today && delivery['state'] == 'preparing' && _briefing != today) {
      // Cut off while it was being prepared: finish the same message.
      final msg = workspace.findMessageById('home', '${delivery['messageId']}');
      if (msg != null) unawaited(_refreshBrief(msg, instant, DateTime.tryParse('${delivery['since']}'), TurnLimits.parse(said)));
      return;
    }
    if (shown.compareTo(today) >= 0 || !workspace.dailyEnabled) return;
    if (RegExp(r"\b(?:skip|no|without|don't (?:need|want)|not) (?:[\w']+ ){0,3}brief\b", caseSensitive: false).hasMatch(normalizeCreatorText(said))) {
      workspace.data['dailyBriefShownDate'] = today;
      workspace.data['briefDelivery'] = {'day': today, 'state': 'skipped'};
      workspace.save();
      return;
    }
    final since = DateTime.tryParse('${workspace.data['lastBriefAt']}');
    if (!workspace.checkIn(instant, onFirstMessage: true)) return;
    final msg = workspace.messages('home').lastWhere((m) => m['source'] == 'Morning brief');
    final standard = workspace.brief(time);
    final body = '${msg['body']}';
    msg['reviews'] = body.startsWith(standard) ? body.substring(standard.length).trim() : '';
    msg['noRecall'] = true;
    workspace.data['briefDelivery'] = {
      'day': today,
      'state': 'preparing',
      'messageId': msg['id'],
      'since': ?since?.toIso8601String(),
    };
    final step = workspace.rankedSteps(time).firstOrNull;
    workspace.logAutomation(
      'morning',
      occurrence: today,
      at: time,
      trigger: 'The first home message of the day.',
      checked: 'Projects, jobs, approvals, deadlines and saved results on this device, then public sources for your projects.',
      changed: 'Added one report to Main chat.',
      remains: step?.say ?? '',
      owner: step == null ? '' : step.why.join(' '),
    );
    unawaited(_refreshBrief(msg, instant, since, TurnLimits.parse(said)));
  }

  Future<void> _refreshBrief(Data msg, DateTime instant, DateTime? since, TurnLimits limits) async {
    final time = workspace.creatorLocal(instant);
    final today = day(time);
    _briefing = today;
    final wanted = limits.noWeb || limits.noTools || limits.offlineOnly || limits.privateTalk || limits.saveOnly
        ? const <Data>[]
        : _briefProjects();
    final notes = <String>[];
    void write({required bool done}) {
      msg['body'] = _briefBody(time, since, [
        ...notes,
        if (!done) '- Still checking public sources. This brief updates itself.',
        if (done && wanted.isEmpty && (limits.noWeb || limits.offlineOnly || limits.noTools)) '- Public sources were left out, as you asked.',
        if (done && wanted.isEmpty && _briefProjects().isEmpty) '- No project has a topic and platform I can check in public.',
      ], '${msg['reviews'] ?? ''}');
      (workspace.data['dailyReport'] as Map?)?['body'] = msg['body'];
      if (done) {
        final d = workspace.data['briefDelivery'];
        if (d is Map && d['day'] == today) d['state'] = 'delivered';
      }
      workspace.save();
      _goalChanged();
    }

    write(done: wanted.isEmpty);
    try {
      for (final p in wanted) {
        if (_disposed || allPaused) return;
        notes.add(await _publicUpdate(p, instant));
      }
    } on Object {
      notes.add('- Some public sources could not be checked.');
    }
    if (_disposed) return;
    if (wanted.isNotEmpty) write(done: true);
    _briefing = null;
  }

  /// Projects whose public topic may be checked: active, with research on and
  /// a platform and subject in their brief.
  List<Data> _briefProjects() => bridge == null
      ? const []
      : [
          for (final p in workspace.active)
            if (p['backlog'] != true && effectiveProjectRoles(workspace, p).activeRoles.contains(1))
              if (ProjectBrief.of(p) case final b when b.platforms.isNotEmpty && b.topicForSearch.isNotEmpty) p,
        ].take(2).toList();

  Future<String> _publicUpdate(Data project, DateTime time) async {
    final pid = '${project['id']}', name = clip('${project['name']}', 50);
    final kept = (workspace.data['briefEvidence'] ??= <String, dynamic>{}) as Map;
    final brief = ProjectBrief.of(project);
    final key = contentHash('${brief.topicForSearch}|${brief.platforms.join()}');
    final last = kept[pid];
    final lastAt = last is Map ? DateTime.tryParse('${last['at']}') : null;
    String line(List rows, DateTime at, String gap) {
      final top = [
        for (final r in rows.whereType<Map>().take(3))
          if ('${r['url'] ?? ''}'.startsWith('http')) '[${clip('${r['title'] ?? 'Example'}'.replaceAll(RegExp(r'[\[\]\n]'), ' '), 70)}](${r['url']})',
      ];
      final seen = workspace.creatorLocal(at);
      final when = '${day(seen)} ${seen.hour.toString().padLeft(2, '0')}:${seen.minute.toString().padLeft(2, '0')}';
      return '- **$name** · public posts on ${brief.topicForSearch}, checked $when: ${top.join(', ')}.${gap.isEmpty ? '' : ' $gap'}';
    }

    if (last is Map && last['key'] == key && lastAt != null && time.difference(lastAt).abs() < _briefFresh) {
      return line(last['rows'] as List, lastAt, '');
    }
    final wide = brief['format'].toLowerCase().contains('long') ? 'long videos' : 'posts';
    final ask = 'What $wide about ${brief.topicForSearch} are working this week on ${brief.platforms.first}?';
    final ledger = EvidenceLedger(
      planEvidence(
        ask,
        readIntent(workspace, ask, threadKey: 'home'),
        'creator-manager',
        monidReady: monid.ready,
        projectNetworks: brief.platforms,
      ),
      clock: () => time,
    );
    for (var i = 0; i < _briefLookups && ledger.level != Sufficiency.enough; i++) {
      final step = ledger.next();
      if (step == null || _disposed || allPaused) break;
      Map<String, dynamic> res;
      try {
        res = await _runSaved('home', step.tool, step.args, 'brief').timeout(const Duration(seconds: 25));
      } on Object {
        res = {'ok': false, 'error': 'No answer in time.'};
      }
      ledger.record(step.tool, step.args, res);
    }
    final rows = [
      for (final r in ledger.rows.take(5))
        {'title': clip('${r['title'] ?? r['text'] ?? ''}', 120), 'url': '${r['url'] ?? r['permalink'] ?? r['link'] ?? ''}'},
    ];
    if (rows.isNotEmpty) {
      kept[pid] = {'at': time.toUtc().toIso8601String(), 'key': key, 'rows': rows};
      return line(rows, time, ledger.limitation());
    }
    final older = last is Map && last['key'] == key && lastAt != null ? ' The last check that worked was ${day(workspace.creatorLocal(lastAt))}.' : '';
    return switch (ledger.lastReason) {
      'empty' || 'stale' || 'unrelated' || 'duplicate' || 'wrong_format' => '- **$name** · checked public sources and found nothing new and relevant.$older',
      'rate_limited' => '- **$name** · the public source is limiting requests, so this was not refreshed.$older',
      _ => '- **$name** · public sources could not be reached, so this was not refreshed.$older',
    };
  }

  String _briefBody(DateTime at, DateTime? since, List<String> public, String reviews) {
    final ws = workspace, today = day(at), out = <String>['# Your brief · ${dateLabel(at)}'];
    bool recent(Object? v) {
      final t = DateTime.tryParse('$v');
      return t != null && (since == null ? t.isAfter(at.subtract(const Duration(days: 1))) : t.isAfter(since));
    }

    String at_(Data g) => '${g['finishedAt'] ?? g['updatedAt'] ?? g['createdAt'] ?? g['at'] ?? ''}';
    String where(Object? pid) => switch (ws.find('$pid')) { final Data p => ' in ${p['name']}', _ => '' };
    final goals = [for (final g in ws.goals) if (ws.find('${g['workspaceId']}')?['closed'] != true) g];
    String title(Data g) => '“${clip('${g['title'] ?? 'Private work'}', 70)}”${where(g['workspaceId'])}';

    final needs = <String>[
      for (final a in ws.pendingApprovals.take(3)) '- Approve or decline: ${clip('${a['summary'] ?? a['title'] ?? a['action'] ?? 'a waiting request'}', 110)}',
      for (final g in goals.where((g) => const {'needs_input', 'failed', 'interrupted'}.contains(g['status'])).take(3))
        '- ${title(g)} ${g['status'] == 'needs_input' ? 'needs you' : 'stopped'}${'${g['reason'] ?? ''}'.isEmpty ? '' : ': ${clip('${g['reason']}', 130)}'}',
    ];
    final changed = <String>[
      for (final g in goals.where((g) => const {'complete', 'completed', 'awaiting_review', 'done'}.contains(g['status']) && recent(at_(g))).take(3))
        '- ${title(g)} is ${g['status'] == 'awaiting_review' ? 'ready for your review' : 'finished'}.',
      for (final p in ws.rows('posts').where((p) => recent(p['at'] ?? p['createdAt'])).take(2)) '- New private draft: “${clip('${p['source'] ?? ''}', 80)}”',
      for (final f in ws.artifacts.where((a) => recent(a['at'] ?? a['createdAt'])).take(2)) '- New file: ${clip('${f['title'] ?? f['kind'] ?? 'saved output'}', 80)}${where(f['projectId'])}',
    ];
    final running = [for (final g in goals.where((g) => const {'running', 'queued'}.contains(g['status'])).take(3)) '- ${title(g)} is still in progress.'];
    final due = [
      for (final t in ws.tasks.where((t) => t['done'] != true && t['due'] != null && '${t['due']}'.compareTo(today) <= 0).take(3)) '- ${t['text']} · ${t['due'] == today ? 'due today' : 'overdue since ${t['due']}'}',
    ];
    final results = <String>[];
    for (final c in channels) {
      final mine = [for (final r in ws.rows('metrics')) if (r['channel'] == c && r['count'] != null) r]..sort((a, b) => '${b['day']}'.compareTo('${a['day']}'));
      if (mine.isEmpty) continue;
      final d = DateTime.tryParse('${mine.first['day']}');
      final age = d == null ? null : DateTime(at.year, at.month, at.day).difference(d).inDays;
      results.add('- $c · ${mine.first['count']} recorded ${mine.first['day']}${age != null && age > 2 ? ', $age days old, so not a current figure' : ''}');
    }
    if (needs.isNotEmpty) out.add('\n### Needs you\n${needs.join('\n')}');
    if (changed.isNotEmpty) out.add('\n### Since your last brief\n${changed.join('\n')}');
    if (running.isNotEmpty) out.add('\n### In progress\n${running.join('\n')}');
    if (due.isNotEmpty) out.add('\n### Deadlines\n${due.join('\n')}');
    out.add('\n### Results\n${results.isEmpty ? 'No results are saved yet, so I cannot say how your posts are doing.' : results.join('\n')}');
    if (public.isNotEmpty) out.add('\n### Public updates\n${public.join('\n')}');
    if (needs.isEmpty && changed.isEmpty && running.isEmpty && due.isEmpty) out.add('\nNothing changed in your own work since your last brief.');
    final step = ws.rankedSteps(at).firstOrNull;
    if (step != null) out.add('\n### Next\n${step.say}${step.why.isEmpty ? '' : ' ${step.why.join(' ')}'}');
    final idle = step == null ? ws.active.where((p) => p['backlog'] != true && ws.itemsForWorkspace('${p['id']}').isEmpty).firstOrNull : null;
    if (idle != null) {
      final concept = ProjectBrief.of(idle)['concept'];
      out.add('\n### Next\n${idle['name']} has no piece started. ${concept.isEmpty ? 'Tell me what the first one is about and I will start it.' : 'Ask me to make “$concept” in ${idle['name']} and I will start it.'}');
    }
    if (reviews.isNotEmpty) out.add('\n$reviews');
    return out.join('\n');
  }
}
