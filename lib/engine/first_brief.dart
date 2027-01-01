part of 'agent_controller.dart';

const _briefLookups = 2;

/// Projects looked up in one morning. The others wait their turn.
const _briefProjectsADay = 2;
// Only a same-local-day check can be reused during recovery.
bool _checkedToday(Workspace ws, DateTime seen, DateTime instant) =>
    day(ws.creatorLocal(seen)) == day(ws.creatorLocal(instant));

/// One lookup of a morning: a project's topic on one of its platforms.
typedef BriefCheck = ({String project, String platform});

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
    if (!workspace.checkIn(instant, onFirstMessage: true, prepareOnly: true)) return;
    final msg = workspace.messages('home').lastWhere((m) => m['source'] == 'Morning brief');
    final standard = workspace.brief(time);
    final body = '${msg['body']}';
    msg['reviews'] = body.startsWith(standard) ? body.substring(standard.length).trim() : '';
    msg['noRecall'] = true;
    msg['briefPending'] = true;
    msg['body'] = 'Still checking';
    workspace.data.remove('dailyReport');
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
      changed: 'Started reviewing production for the daily brief.',
      remains: step?.say ?? '',
      owner: step == null ? '' : step.why.join(' '),
    );
    unawaited(_refreshBrief(msg, instant, since, TurnLimits.parse(said)));
  }

  /// Reuse a check in flight instead of racing it with an instant template.
  /// A later explicit /brief updates the local production snapshot as well.
  void _requestedBrief(String text) {
    final instant = timeNow();
    final today = day(workspace.creatorLocal(instant));
    final delivery = workspace.data['briefDelivery'];
    if (delivery is Map && delivery['state'] == 'preparing' && delivery['day'] == today) {
      delivery['requested'] = true;
      return;
    }
    final msg = workspace.add('home', 'Still checking', source: 'Morning brief', origin: 'local', state: 'local');
    msg['noRecall'] = true;
    msg['briefPending'] = true;
    final since = DateTime.tryParse('${workspace.data['lastBriefAt']}');
    workspace.data['briefDelivery'] = {
      'day': today, 'state': 'preparing', 'messageId': msg['id'], 'requested': true,
      'since': ?since?.toIso8601String(),
    };
    unawaited(_refreshBrief(msg, instant, since, TurnLimits.parse(text)));
  }

  Future<void> _refreshBrief(Data msg, DateTime instant, DateTime? since, TurnLimits limits) async {
    final time = workspace.creatorLocal(instant);
    final today = day(time);
    _briefing = today;
    try {
      await _reviewProduction(msg, instant, since, limits);
    } finally {
      if (_briefing == today) {
        _briefing = null;
        if (!_disposed) _goalChanged();
      }
    }
  }

  Future<void> _reviewProduction(Data msg, DateTime instant, DateTime? since, TurnLimits limits) async {
    final time = workspace.creatorLocal(instant);
    final today = day(time);
    final wanted = limits.noWeb || limits.noTools || limits.offlineOnly || limits.privateTalk || limits.saveOnly
        ? const <BriefCheck>[]
        : _briefChecks(instant, limits);
    final all = _briefProjects();
    final notes = <String>[];
    // The pending record is durable, but not a chat response.
    msg['briefPending'] = true;
    workspace.save();
    try {
      for (final c in wanted) {
        if (_disposed || allPaused) return;
        // Closed, switched off or changed while the others were checked.
        final p = _briefProjects().where((p) => p['id'] == c.project).firstOrNull;
        if (p == null || !ProjectBrief.of(p).platforms.contains(c.platform)) continue;
        notes.add(await _publicUpdate(p, c.platform, instant, limits));
      }
    } on Object {
      notes.add('- Some public sources could not be checked.');
    }
    // Give the normal send path time to register its reply, even offline.
    await Future<void>.delayed(Duration.zero);
    if (_disposed || allPaused) return;
    final delivery = workspace.data['briefDelivery'];
    if (delivery is! Map || delivery['messageId'] != msg['id'] || delivery['day'] != today) return;
    if (wanted.isEmpty && (limits.noWeb || limits.offlineOnly || limits.noTools)) {
      notes.add('- Public sources were left out, as you asked.');
    } else if (wanted.isNotEmpty) {
      final rest = _waiting(all, wanted);
      if (rest != null) notes.add(rest);
    } else if (all.isEmpty) {
      notes.add('- No project has a topic and platform I can check in public.');
    }
    // Wait for the first question to settle before taking the final snapshot.
    // A slow model must not block other chats or repeat the lookups.
    final active = _activeRuns['home'];
    if (active != null) {
      final settled = Completer<void>();
      void check() {
        if (!settled.isCompleted && _activeRuns['home'] != active) settled.complete();
      }
      addListener(check);
      try {
        await settled.future.timeout(const Duration(minutes: 5), onTimeout: () {});
      } finally {
        removeListener(check);
      }
    }
    if (_disposed || allPaused || workspace.data['briefDelivery'] != delivery ||
        workspace.findMessageById('home', '${msg['id']}') != msg) {
      return;
    }
    if (!workspace.dailyEnabled || phoneLink.isReader) {
      workspace.messages('home').remove(msg);
      delivery['state'] = 'skipped';
    } else {
      final body = _briefBody(time, since, notes, '${msg['reviews'] ?? ''}');
      msg['body'] = body;
      msg.remove('reviews');
      msg.remove('briefPending');
      if (delivery['requested'] != true && workspace.active.isEmpty && workspace.tasks.isEmpty &&
          workspace.goals.isEmpty && workspace.pendingApprovals.isEmpty &&
          workspace.rows('posts').isEmpty && workspace.rows('metrics').isEmpty &&
          workspace.artifacts.isEmpty && notes.length <= 1 &&
          releaseDesk.notices.isEmpty && !body.contains('## Weekly review') && !body.contains('## Monthly review')) {
        msg['briefEmpty'] = true;
      } else {
        msg['at'] = now();
        final history = workspace.messages('home');
        history.remove(msg);
        history.add(msg);
      }
      workspace.data['dailyReport'] = {'day': today, 'body': body};
      delivery['state'] = 'delivered';
    }
    workspace.save();
    _goalChanged();
  }

  /// Projects whose public topic may be checked: active, with research on and
  /// a platform and subject in their brief.
  List<Data> _briefProjects() => bridge == null
      ? const []
      : [
          for (final p in workspace.active)
            if (p['backlog'] != true && effectiveProjectRoles(workspace, p).activeRoles.contains(1))
              if (ProjectBrief.of(p) case final b when b.platforms.isNotEmpty && b.topicForSearch.isNotEmpty) p,
        ];

  Map<String, dynamic> _briefRecord(String pid) {
    final all = (workspace.data['briefEvidence'] ??= <String, dynamic>{}) as Map;
    final saved = all[pid];
    if (saved is Map<String, dynamic> && saved['platforms'] is Map) return saved;
    final fresh = <String, dynamic>{'platforms': <String, dynamic>{}};
    // A result saved before platforms were tracked was for the first one.
    if (saved is Map && saved['at'] != null) {
      final p = workspace.find(pid), brief = p == null ? null : ProjectBrief.of(p);
      final first = brief?.platforms.firstOrNull;
      if (first != null && saved['key'] == contentHash('${brief!.topicForSearch}|${brief.platforms.join()}')) {
        fresh['platforms'] = <String, dynamic>{
          first: <String, dynamic>{'at': saved['at'], 'seen': saved['at'], 'tried': saved['at'], 'rows': saved['rows'], 'topic': brief.topicForSearch},
        };
      }
    }
    all[pid] = fresh;
    return fresh;
  }

  Map<String, dynamic> _briefPlatform(String pid, String platform) =>
      ((_briefRecord(pid)['platforms'] as Map)[platform] ??= <String, dynamic>{}) as Map<String, dynamic>;

  /// When a check ran. One dated later than now, after the clock was changed,
  /// says nothing about how fresh its result is.
  static DateTime? _pastCheck(Object? saved, DateTime now) {
    final at = DateTime.tryParse('$saved');
    return at == null || at.isAfter(now.add(const Duration(minutes: 5))) ? null : at;
  }

  /// Which project and platform to look up this morning. Whichever has waited
  /// longest goes first, so each gets its turn and one that keeps failing
  /// cannot hold up the rest. The choice is saved with the brief, so an
  /// interrupted one goes on with it and does not start more.
  List<BriefCheck> _briefChecks(DateTime instant, TurnLimits limits) {
    final projects = _briefProjects();
    final delivery = workspace.data['briefDelivery'];
    if (delivery is Map && delivery['checks'] is List) {
      return [
        for (final c in (delivery['checks'] as List).whereType<Map>())
          if (projects.any((p) => p['id'] == c['project'])) (project: '${c['project']}', platform: '${c['platform']}'),
      ];
    }
    final kept = workspace.data['briefEvidence'];
    if (kept is Map) kept.removeWhere((pid, _) => workspace.find('$pid') == null);
    DateTime? at(Data p, String platform, String field) {
      final seen = _briefPlatform('${p['id']}', platform);
      if (field == 'at' && !_sameAccess(seen, platform, limits)) return null;
      return seen['topic'] == ProjectBrief.of(p).topicForSearch ? _pastCheck(seen[field], instant) : null;
    }

    final never = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    int older(DateTime? a, DateTime? b) => (a ?? never).compareTo(b ?? never);
    final turns = [
      for (final (i, p) in projects.indexed)
        () {
          final all = ProjectBrief.of(p).platforms;
          final byTurn = [for (final (k, x) in all.indexed) (platform: x, order: k, tried: at(p, x, 'tried'), worked: at(p, x, 'at'), seen: at(p, x, 'seen'))]
            ..sort((a, b) {
              final turn = older(a.tried, b.tried);
              if (turn != 0) return turn;
              final worked = older(a.seen, b.seen);
              return worked != 0 ? worked : a.order.compareTo(b.order);
            });
          final last = [for (final x in byTurn) ?x.tried].fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
          final worked = [for (final x in byTurn) ?x.seen].fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
          // Evidence from the last few hours is shown again without a lookup.
          final fresh = byTurn.where((x) => x.worked != null && _checkedToday(workspace, x.worked!, instant)).lastOrNull;
          return (order: i, project: '${p['id']}', platform: fresh?.platform ?? byTurn.first.platform, fresh: fresh != null, tried: last, worked: worked);
        }(),
    ]..sort((a, b) {
        final turn = older(a.tried, b.tried);
        if (turn != 0) return turn;
        final worked = older(a.worked, b.worked);
        return worked != 0 ? worked : a.order.compareTo(b.order);
      });
    final due = turns.where((t) => !t.fresh).take(_briefProjectsADay);
    final picked = [
      for (final t in [...due, ...turns.where((t) => t.fresh).take(_briefProjectsADay)]) (project: t.project, platform: t.platform),
    ];
    if (delivery is Map) {
      delivery['checks'] = [for (final c in picked) {'project': c.project, 'platform': c.platform}];
      workspace.save();
    }
    return picked;
  }

  /// Names what was not looked up today and how old its last check is.
  String? _waiting(List<Data> projects, List<BriefCheck> wanted) {
    String since(DateTime? at) => at == null ? 'not checked yet' : 'last checked ${day(workspace.creatorLocal(at))}';
    final rest = <String>[];
    for (final p in projects) {
      final pid = '${p['id']}', topic = ProjectBrief.of(p).topicForSearch;
      final today = wanted.where((c) => c.project == pid).map((c) => c.platform).toSet();
      for (final x in ProjectBrief.of(p).platforms) {
        if (today.contains(x)) continue;
        final seen = _briefPlatform(pid, x);
        final at = seen['topic'] == topic ? DateTime.tryParse('${seen['seen']}') : null;
        rest.add('${clip('${p['name']}', 40)} on ${platformNames[x] ?? x} (${since(at)})');
      }
    }
    if (rest.isEmpty) return null;
    final more = rest.length - 6;
    return '- Not checked today, because I look up $_briefProjectsADay projects a morning in turn: ${rest.take(6).join(', ')}${more > 0 ? ' and $more more' : ''}.';
  }

  String _briefAccess(String platform, TurnLimits limits) => jsonEncode([
      if (const {'youtube', 'reddit', 'tiktok'}.contains(platform))
        ...[monid.ready && monid.scheduledEnabled, monid.disabled]
      else
        ...[treg.generation, treg.ready && treg.scheduledEnabled, treg.paused != null],
      limits.onlySources.toList()..sort(),
      limits.excludedProviders.toList()..sort(),
    ]);

  bool _sameAccess(Data last, String platform, TurnLimits limits) =>
      last['access'] == _briefAccess(platform, limits) ||
      // Phase 1 stored public examples without a provider generation.
      last['access'] == null && platform == 'youtube' && !monid.disabled &&
          limits.onlySources.isEmpty && limits.excludedProviders.isEmpty;

  Future<String> _publicUpdate(Data project, String platform, DateTime time, TurnLimits limits) async {
    final pid = '${project['id']}', name = clip('${project['name']}', 50);
    final brief = ProjectBrief.of(project), topic = brief.topicForSearch;
    final last = _briefPlatform(pid, platform), where = platformNames[platform] ?? platform;
    final access = _briefAccess(platform, limits);
    final same = last['topic'] == topic && _sameAccess(last, platform, limits);
    final lastAt = same ? _pastCheck(last['at'], time) : null;
    String line(List rows, DateTime at, String gap) {
      final top = [
        for (final r in rows.whereType<Map>().take(3))
          if ('${r['url'] ?? ''}'.startsWith('http')) '[${clip('${r['title'] ?? 'Example'}'.replaceAll(RegExp(r'[\[\]\n]'), ' '), 70)}](${r['url']})',
      ];
      final seen = workspace.creatorLocal(at);
      final when = '${day(seen)} ${seen.hour.toString().padLeft(2, '0')}:${seen.minute.toString().padLeft(2, '0')}';
      return '- **$name** · $where posts on $topic, checked $when: ${top.join(', ')}.${gap.isEmpty ? '' : ' $gap'}';
    }

    if (lastAt != null && last['rows'] is List && (last['rows'] as List).isNotEmpty && _checkedToday(workspace, lastAt, time)) {
      return line(last['rows'] as List, lastAt, '${last['gap'] ?? ''}');
    }
    // The turn is used up before the lookup starts, so a crash cannot make one
    // project go first every morning.
    if (!same) last.clear();
    last
      ..['topic'] = topic
      ..['access'] = access
      ..['tried'] = time.toUtc().toIso8601String();
    workspace.save();
    const answered = {'empty', 'stale', 'unrelated', 'duplicate', 'wrong_format'};
    final wide = brief['format'].toLowerCase().contains('long') && platform == 'youtube' ? 'long videos' : 'posts';
    final ask = 'What $wide about $topic are working on $where in the last seven days?';
    final thread = '$pid/0';
    final ledger = EvidenceLedger(
      planEvidence(
        ask,
        readIntent(workspace, ask, threadKey: thread),
        routeForThread(thread).agentId,
        monidReady: monid.ready && monid.scheduledEnabled,
        monidPaused: monid.disabled,
        tregReady: treg.ready && treg.scheduledEnabled,
        tregPaused: treg.paused != null,
        scheduledOff: {
          if (monid.ready && !monid.scheduledEnabled) ResearchProvider.monidFree,
          if (treg.ready && !treg.scheduledEnabled) ResearchProvider.tregFree,
        },
        limits: limits,
        projectNetworks: [platform],
        now: time,
        toLocal: workspace.creatorLocal,
      ),
      clock: () => time,
      toLocal: workspace.creatorLocal,
    );
    for (var i = 0; i < _briefLookups && ledger.level != Sufficiency.enough; i++) {
      final step = ledger.next();
      if (step == null || _disposed || allPaused) break;
      Map<String, dynamic> res;
      try {
        res = await _runSaved(thread, step.tool, step.args, 'brief').timeout(const Duration(seconds: 60));
      } on Object {
        res = {'ok': false, 'error': 'No answer in time.'};
      }
      if (_disposed || allPaused || !_briefProjects().contains(project) ||
          ProjectBrief.of(project).topicForSearch != topic ||
          !ProjectBrief.of(project).platforms.contains(platform) ||
          access != _briefAccess(platform, limits)) {
        return '- **$name** · $where was not refreshed because the project or source access changed.';
      }
      ledger.record(step.tool, step.args, res);
    }
    if (ledger.trace.any((t) => t['found'] != 0 || answered.contains(t['outcome']))) last['seen'] = time.toUtc().toIso8601String();
    final rows = [
      for (final r in ledger.best(5))
        {'title': clip('${r['title'] ?? r['text'] ?? ''}', 120), 'url': '${r['url'] ?? r['permalink'] ?? r['link'] ?? ''}'},
    ];
    if (rows.isNotEmpty) {
      final gap = ledger.limitation();
      last
        ..['at'] = time.toUtc().toIso8601String()
        ..['rows'] = rows
        ..['gap'] = gap;
      return line(rows, time, gap);
    }
    final older = lastAt != null ? ' The last check that worked was ${day(workspace.creatorLocal(lastAt))}.' : '';
    final status = switch (ledger.lastReason) {
      final why when answered.contains(why) => '- **$name** · checked $where and found nothing new and relevant.$older',
      'rate_limited' => '- **$name** · the public source is limiting requests, so this was not refreshed.$older',
      _ => '- **$name** · public sources could not be reached, so this was not refreshed.$older',
    };
    return '$status ${ledger.sourceNotice}'.trimRight();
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
      if (!phoneLink.isReader) ...releaseDesk.notices.take(3),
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
    // Inspect the live workspace after lookups, including work that spans days.
    final production = <String>[];
    final active = ws.active.where((p) => p['backlog'] != true).toList();
    for (final project in active) {
      final id = '${project['id']}';
      final pieces = ws.itemsForWorkspace(id).where((v) => !v.archived).toList()
        ..sort((a,b) => b.updatedAt.compareTo(a.updatedAt));
      final sources = ws.projectSources(project).length;
      final shots = (project['shots'] as List? ?? const []).length;
      final detail = <String>[
        Workspace.status(project),
        if (pieces.isNotEmpty) '${clip(pieces.first.title, 70)} (${pieces.first.stage.replaceAll('_', ' ')})',
        if (sources > 0) '$sources saved source${sources == 1 ? '' : 's'}',
        if (shots > 0) '$shots planned shot${shots == 1 ? '' : 's'}',
      ];
      production.add('- **${clip('${project['name']}', 60)}** · ${detail.join(' · ')}');
    }
    final drafts = ws.rows('posts').where((p) => p['published'] != true &&
        !const {'published', 'deleted', 'archived'}.contains(p['status'])).toList();
    if (drafts.isNotEmpty) {
      final destinations = drafts.expand((p) => FounderDrafts.draftChannels(p)).toSet();
      production.add('- ${drafts.length} saved draft${drafts.length == 1 ? '' : 's'}${destinations.isEmpty ? '' : ' for ${destinations.join(' and ')}'}. Review before posting.');
    }
    for (final t in ws.tasks.where((t) => t['done'] != true &&
        (t['due'] == null || '${t['due']}'.compareTo(today) > 0)).take(3)) {
      production.add('- Open task · ${clip('${t['text']}', 100)}${t['due'] == null ? '' : ' (due ${t['due']})'}');
    }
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
    if (production.isNotEmpty) out.add('\n### Production\n${production.join('\n')}');
    if (results.isNotEmpty || needs.isNotEmpty) out.add('\n### Results\n${results.isEmpty ? 'No results are saved yet, so I cannot say how your posts are doing.' : results.join('\n')}');
    if (public.isNotEmpty) out.add('\n### Public updates\n${public.join('\n')}');
    if (production.isEmpty && needs.isEmpty && changed.isEmpty && running.isEmpty && due.isEmpty) out.add('\nNothing changed in your own work since your last brief.');
    final step = ws.rankedSteps(at).firstOrNull;
    if (step != null) out.add('\n### Next\n${step.say}${step.why.isEmpty ? '' : ' ${step.why.join(' ')}'}');
    final idle = step == null ? ws.active.where((p) => p['backlog'] != true && ws.itemsForWorkspace('${p['id']}').isEmpty).firstOrNull : null;
    if (idle != null) {
      final concept = ProjectBrief.of(idle)['concept'];
      out.add('\n### Next\n${idle['name']} has no piece started. ${concept.isEmpty ? ws.projectSources(idle).isNotEmpty ? 'Choose one saved source and turn its strongest point into a hook and a shot list.' : 'Choose one viewer question and draft the opening before recording.' : 'Ask me to make “$concept” in ${idle['name']} and I will start it.'}');
    }
    if (reviews.isNotEmpty) {
      final useful = reviews.split(RegExp(r'\n(?=## )')).where((section) =>
          !(section.contains('No posts logged in this period.') &&
            section.contains('No data recorded in this period.')));
      for (final review in useful) {
        out.add('\n$review');
      }
    }
    return out.join('\n');
  }
}
