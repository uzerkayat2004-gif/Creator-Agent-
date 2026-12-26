part of 'workspace.dart';

/// Fixed user-facing project roster for this upgrade (R6, R24–R29).
/// Analyst and Social manager stay as internal capabilities behind the manager.
const productRoster = [0, 1, 4, 5, 6];

const roleAbout = [
  'I run this project’s plan, coordinate specialists, and bring decisions and blockers to you.',
  'I find credible evidence, audience signals, and angles we can make our own.',
  'I compare available metrics and suggest one measurable test.',
  'I develop distinct angles for X and LinkedIn using confirmed facts only.',
  'I turn your idea into a production plan and tell you exactly what I need from you.',
  'I assemble and revise cuts, check pacing and captions, and flag anything that needs your review.',
  'I design covers and visuals that fit your brand, your audience, and the platform.',
];

/// Status labels for Next / Later capabilities. These are not shipped claims.

const capabilityStatus = {
  'connectedAnalytics': 'next',
  'directPublishAdapters': 'next',
  'mobileContinuity': 'next',
  'productionAdapters': 'next',
  'liveVoice': 'planned-later',
  'voiceScreen': 'planned-later',
  'cloudComputers': 'planned-later',
  'hostedWorker': 'next',
  'streaming': 'local-first',
  'sponsorships': 'local-first',
  'collaborators': 'local-first',
};

const hardStopActions = {
  'delete_live',
  'delete_file',
  'sign_contract',
  'move_money',
  'new_paid_service',
  'change_access',
};

const externalActions = {
  'publish',
  'reply',
  'like',
  'change_live_title',
  'change_visibility',
  'outreach',
  'edit_shared_asset',
};

/// Product-contract behaviours that the acceptance tests can simulate.
extension ProductContract on Workspace {
  List<Data> get handoffs => rows('handoffs');
  List<Data> get captures => rows('captures');
  List<Data> get publicationSchedules => rows('publicationSchedules');
  List<Data> get performance => rows('performance');

  DateTime creatorLocal(DateTime instant) {
    final offset = data['timeZoneOffsetMinutes'];
    if (offset is int) {
      final shifted = instant.toUtc().add(Duration(minutes: offset));
      return DateTime(
        shifted.year,
        shifted.month,
        shifted.day,
        shifted.hour,
        shifted.minute,
        shifted.second,
      );
    }
    return instant.isUtc ? instant.toLocal() : instant;
  }

  /// R3: a greeting surfaces a relevant check-in and never a canned brief.
  String greetingCheckIn() {
    final focus = pendingFocus.trim();
    final name = (profile['name'] ?? '').toString().trim();
    final hello = name.isEmpty ? 'Hey.' : 'Hey $name.';
    if (focus.isEmpty) {
      return '$hello Ask about a project, a draft, or what needs a decision.';
    }
    return '$hello $focus';
  }

  void applyInterviewProfile(Map<String, dynamic> draft) {
    final next = Map<String, dynamic>.from(profile)..addAll(draft);
    next['provenance'] = {
      for (final key in draft.keys)
        if ((draft[key]?.toString() ?? '').trim().isNotEmpty) key: 'creator-confirmed',
    };
    data['profile'] = next;
    if ((draft['hours'] ?? '').toString().trim().isNotEmpty) {
      data['briefHoursNote'] = draft['hours'];
    }
  }

  /// R8: a LinkedIn tone change leaves X voice and history narration alone.
  void setChannelPreference(String channel, String field, String value) {
    final key = switch (channel) {
      'X' => 'xVoice',
      'LinkedIn' => 'linkedinTone',
      'YouTube' => 'historyNarration',
      _ => field,
    };
    profile[key] = value.trim();
    final provenance = Map<String, dynamic>.from(profile['provenance'] as Map? ?? {});
    provenance[key] = 'creator-confirmed';
    profile['provenance'] = provenance;
    saveMemory(
      category: 'preference',
      text: '$channel $field: ${value.trim()}',
      source: 'Owner',
      reason: 'Channel preference for $channel only',
    );
  }

  String channelVoice(String channel) {
    final specific = switch (channel) {
      'X' => profile['xVoice'],
      'LinkedIn' => profile['linkedinTone'],
      'YouTube' => profile['historyNarration'],
      _ => null,
    };
    final text = (specific ?? profile['voice'] ?? '').toString().trim();
    return text;
  }

  /// R9: availability stays separate from the private personal story.
  void setAvailability({
    required String publicReason,
    required DateTime until,
    String privateStory = '',
  }) {
    data['availability'] = {
      'publicReason': publicReason.trim(),
      'until': day(until),
      'updatedAt': now(),
    };
    if (privateStory.trim().isNotEmpty) {
      saveMemory(
        category: 'fact',
        text: privateStory.trim(),
        isPrivate: true,
        source: 'Owner',
        reason: 'Private availability story',
      );
    }
  }

  String planningWindowNote([DateTime? when]) {
    final availability = data['availability'];
    if (availability is! Map) return '';
    final until = availability['until']?.toString() ?? '';
    final reason = availability['publicReason']?.toString() ?? '';
    if (until.isEmpty) return '';
    final today = day(when ?? DateTime.now());
    if (until.compareTo(today) < 0) return '';
    return 'Planning window is limited until $until${reason.isEmpty ? "" : " · $reason"}.';
  }


  void excludeMemory(String memoryId) {
    final m = memoryItems.where((x) => x['id'] == memoryId).firstOrNull;
    if (m == null) return;
    m['excluded'] = true;
    m['updatedAt'] = now();
    recordAudit(
      actor: 'creator',
      action: 'memory_excluded',
      outcome: 'ok',
      detail: memoryId,
    );
  }

  void markMemoryPrivate(String memoryId, {bool private = true}) {
    final m = memoryItems.where((x) => x['id'] == memoryId).firstOrNull;
    if (m == null) return;
    m['private'] = private;
    m['updatedAt'] = now();
  }

  /// R11: a one-off request is not a standing preference.
  bool isOneOffRequest(String text) {
    return RegExp(
      r'\b(just this once|for this (?:email|draft|post|message)|one[- ]off|only this time|today only)\b',
      caseSensitive: false,
    ).hasMatch(text);
  }

  Data recordHandoff({
    required String projectId,
    required String fromThread,
    required int role,
    required String instruction,
    String? due,
    List<String> sources = const [],
    List<String> artifactVersions = const [],
  }) {
    final project = find(projectId);
    final record = <String, dynamic>{
      'id': id(),
      'projectId': projectId,
      'requestId': id(),
      'fromThread': fromThread,
      'role': role,
      'scope': instruction,
      'sources': sources,
      'artifactVersions': artifactVersions,
      'briefVersion': project == null ? '' : productionVersion(project),
      'due': due,
      'status': 'queued',
      'result': null,
      'blockers': <String>[],
      'pendingDecision': null,
      'createdAt': now(),
    };
    handoffs.insert(0, record);
    save();
    return record;
  }

  /// R30: a brief change during a run marks affected handoffs stale.
  List<Data> reconcileHandoffs(String projectId) {
    final project = find(projectId);
    if (project == null) return [];
    final current = productionVersion(project);
    final stale = <Data>[];
    for (final handoff in handoffs.where((h) => h['projectId'] == projectId)) {
      if (handoff['briefVersion'] != current &&
          handoff['status'] != 'cancelled' &&
          handoff['status'] != 'reconciled') {
        handoff['status'] = 'stale';
        handoff['blockers'] = [
          'Project brief or sources changed during this run. Reconcile affected outputs.',
        ];
        stale.add(handoff);
      }
    }
    if (stale.isNotEmpty) {
      add(
        '$projectId/0',
        'Stale inputs: ${stale.length} specialist handoff${stale.length == 1 ? "" : "s"} used an older brief. Reconcile before using those outputs.',
        source: 'Project manager',
        origin: 'local',
        state: 'local',
      );
    }
    return stale;
  }

  Data captureStory({
    required String story,
    String audience = '',
    String privacy = 'private',
    String? projectId,
  }) {
    final record = <String, dynamic>{
      'id': id(),
      'story': story.trim(),
      'audience': audience.trim(),
      'privacy': privacy,
      'projectId': ?projectId,
      'approvedDetails': <String>[],
      'createdAt': now(),
    };
    captures.insert(0, record);
    add(
      projectId == null ? 'home' : '$projectId/0',
      'Saved privately: ${clip(story, 180)}',
      source: 'Capture',
      origin: 'local',
      state: 'local',
    );
    return record;
  }

  /// Distinct private X and LinkedIn drafts from one approved story (R39, R40, R64).
  Data draftFounderPair({
    required String story,
    String origin = 'Founder workflow',
    String? projectId,
    String? angle,
  }) {
    final facts = story.trim();
    final x = _compactX(facts);
    final linked = _linkedinStory(facts);
    return post(facts, x, linked, origin, projectId == null ? 'home' : '$projectId/0',
        projectId: projectId, angle: angle);
  }

  /// Without an AI the app only rearranges the creator's own words. It adds no
  /// lesson, feeling or tone they did not give.
  String _compactX(String story) => clip(_sentences(story).first, 280);

  String _linkedinStory(String story) => _sentences(story).join('\n\n');

  List<String> _sentences(String story) => story
      .split(RegExp(r'(?<=[.!?])\s+|\n+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  void reviseDraftChannel(Data post, String channel, String text) {
    final versions = (post[channel] as List);
    final previous = versions.last.toString();
    versions.add(text);
    post['updatedAt'] = now();
    // An approval covers the exact text the owner saw.
    for (final a in approvals) {
      if (a['preview'] == previous && (a['status'] == 'pending' || a['status'] == 'approved')) {
        a['status'] = 'superseded';
        a['note'] = 'The $channel draft changed';
        a['resolvedAt'] = now();
      }
    }
  }

  /// R17: cluster repeated audience requests into one labeled experiment.
  Data? clusterAudienceSignals() {
    final open = feedbackItems.where((f) => f['status'] == 'open').toList();
    if (open.length < 2) return null;
    List<Data>? best;
    for (final seed in open) {
      final seedTerms = terms(seed['text'].toString());
      final group = open
          .where(
            (item) =>
                item['channel'] == seed['channel'] &&
                terms(item['text'].toString()).intersection(seedTerms).length >= 2,
          )
          .toList();
      if (group.length >= 2 && (best == null || group.length > best.length)) {
        best = group;
      }
    }
    if (best == null) return null;
    final group = best;
    final ids = {for (final g in group) '${g["id"]}'};
    final known = experiments
        .where((e) =>
            e['kind'] == 'audience' &&
            ((e['sources'] as List?) ?? const []).toSet().containsAll(ids))
        .firstOrNull;
    if (known != null) return known;
    final viewers = {for (final g in group) ?g['viewer']}.length;
    final unnamed = group.where((g) => g['viewer'] == null).length;
    // One person asking twice is not audience demand.
    if (viewers == 1 && unnamed == 0) return null;
    final who = [
      if (viewers > 0) '$viewers named viewer${viewers == 1 ? "" : "s"}',
      if (unnamed > 0) '$unnamed without a name, who may be the same person',
    ].join(' and ');
    final dates = [for (final g in group) ?g['date']?.toString()]..sort();
    final experiment = <String, dynamic>{
      'id': id(),
      'channel': group.first['channel'],
      'experiment':
          'Proposed format from ${group.length} related audience requests: ${clip(group.first["text"].toString(), 80)}',
      'observation':
          '${group.length} comments: $who${dates.isEmpty ? "" : ", logged ${dates.first == dates.last ? dates.first : "${dates.first} to ${dates.last}"}"}.\n'
          '${group.take(3).map((g) => '"${clip(g["text"].toString(), 120)}"').join("\n")}',
      'status': 'proposed',
      'kind': 'audience',
      'viewers': viewers,
      'examples': group.take(3).map((g) => g['text']).toList(),
      'sources': ids.toList(),
      'anecdote': false,
      'createdAt': now(),
    };
    experiments.insert(0, experiment);
    return experiment;
  }

  bool inQuietHours(DateTime time) {
    final start = (data['quietHoursStart'] as int?) ?? 22 * 60;
    final end = (data['quietHoursEnd'] as int?) ?? 8 * 60;
    final minute = time.hour * 60 + time.minute;
    if (start == end) return false;
    if (start < end) return minute >= start && minute < end;
    return minute >= start || minute < end;
  }

  void flagCutUnready(Data project, String reason) {
    project['cutReady'] = false;
    project['unreadyReason'] = reason;
    invalidateCutReviews(project, reason);
    for (final approval in pendingApprovals.where((a) => a['projectId'] == project['id'])) {
      approval['status'] = 'superseded';
      approval['note'] = reason;
      approval['resolvedAt'] = now();
    }
    for (final job in publicationSchedules.where((s) => s['projectId'] == project['id'])) {
      job['status'] = 'blocked';
      job['blockReason'] = reason;
    }
    add(
      'home',
      'Release held · ${project["name"]} · $reason',
      source: 'Editor',
      origin: 'local',
      state: 'local',
    );
  }

  bool publishBlocked(Data project) =>
      project['cutReady'] == false || project['closed'] == true;

  void pauseForQuota(String reason) {
    data['quotaPaused'] = true;
    data['quotaPauseReason'] = reason;
    recordAudit(
      actor: 'system',
      action: 'quota_paused',
      outcome: 'paused',
      detail: reason,
    );
  }

  Data schedulePublication({
    required String approvalId,
    required String provider,
    required String destination,
    required String contentVersion,
    required DateTime when,
    String timeZone = 'local',
    String? projectId,
    String recurrence = 'once',
  }) {
    final record = <String, dynamic>{
      'id': id(),
      'approvalId': approvalId,
      'provider': provider,
      'destination': destination,
      'contentVersion': contentVersion,
      'when': when.toIso8601String(),
      'timeZone': timeZone,
      'projectId': ?projectId,
      'recurrence': recurrence,
      'status': 'scheduled locally',
      'createdAt': now(),
    };
    publicationSchedules.insert(0, record);
    save();
    return record;
  }

  void invalidateApprovalsForVersion(String projectId, String reason) {
    for (final approval in approvals.where(
      (a) => a['projectId'] == projectId && (a['status'] == 'pending' || a['status'] == 'approved'),
    )) {
      approval['status'] = 'superseded';
      approval['note'] = reason;
      approval['resolvedAt'] = now();
    }
    for (final job in publicationSchedules.where((s) => s['projectId'] == projectId)) {
      job['status'] = 'awaiting approval';
    }
  }

  List<String> recordingRequests({int count = 3}) {
    return [
      'Clip 1 · 4 seconds · eye-level medium shot · say the opening line · destination: hook',
      'Clip 2 · 6 seconds · close-up of the object or screen · no line, hold steady · destination: proof beat',
      'Clip 3 · 5 seconds · medium shot · say the closing line · destination: payoff',
    ].take(count).toList();
  }
}
