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
bool _filled(Object? value) => (value ?? '').toString().trim().isNotEmpty;

const capabilityStatus = {
  'connectedAnalytics': 'next',
  'directPublishAdapters': 'next',
  'mobileContinuity': 'next',
  'productionAdapters': 'next',
  'liveVoice': 'planned-later',
  'voiceScreen': 'planned-later',
  'cloudComputers': 'planned-later',
  'hostedWorker': 'planned-later',
  'streaming': 'planned-later',
  'sponsorships': 'planned-later',
  'collaborators': 'planned-later',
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

  bool memoryExcluded(Data m) => m['excluded'] == true || m['private'] == true;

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
    final xVoice = channelVoice('X');
    final liVoice = channelVoice('LinkedIn');
    final x = _compactX(facts, xVoice);
    final linked = _linkedinLesson(facts, liVoice);
    return post(facts, x, linked, origin, projectId == null ? 'home' : '$projectId/0',
        projectId: projectId, angle: angle);
  }

  String _compactX(String story, String voice) {
    final hook = story.split(RegExp(r'[.!?]')).first.trim();
    final body = clip(story, 220);
    final tone = voice.isEmpty ? '' : ' ($voice)';
    return clip('$hook. $body$tone', 280);
  }

  String _linkedinLesson(String story, String voice) {
    final tone = voice.isEmpty ? 'professional and specific' : voice;
    return 'A project note, written for a professional audience.\n\n$story\n\nWhat I am taking from this: keep the lesson concrete, skip private details, and say what changed.\n\nTone: $tone.';
  }

  void reviseDraftChannel(Data post, String channel, String text) {
    final versions = (post[channel] as List);
    versions.add(text);
    post['updatedAt'] = now();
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
                terms(item['text'].toString()).intersection(seedTerms).length >= 2,
          )
          .toList();
      if (group.length >= 2 && (best == null || group.length > best.length)) {
        best = group;
      }
    }
    if (best == null) return null;
    final group = best;
    final experiment = <String, dynamic>{
      'id': id(),
      'channel': group.first['channel'],
      'experiment':
          'Proposed format from ${group.length} related audience requests: ${clip(group.first["text"].toString(), 80)}',
      'status': 'proposed',
      'kind': 'audience',
      'examples': group.take(3).map((g) => g['text']).toList(),
      'sources': group.take(3).map((g) => g['id']).toList(),
      'anecdote': false,
      'createdAt': now(),
    };
    experiments.insert(0, experiment);
    return experiment;
  }

  Data savePerformance({
    required String title,
    required String audience,
    required String format,
    required String outcome,
    String cost = '',
    String caveat = '',
    String nextExperiment = '',
    String hypothesis = '',
  }) {
    final record = <String, dynamic>{
      'id': id(),
      'title': title,
      'audience': audience,
      'format': format,
      'outcome': outcome,
      'cost': cost,
      'caveat': caveat,
      'nextExperiment': nextExperiment,
      'hypothesis': hypothesis,
      'at': now(),
    };
    performance.insert(0, record);
    return record;
  }

  String comparePerformance(String aTitle, String bTitle) {
    final a = performance.where((p) => p['title'] == aTitle).firstOrNull;
    final b = performance.where((p) => p['title'] == bTitle).firstOrNull;
    if (a == null || b == null) {
      return 'Need both recorded results before comparing.';
    }
    return [
      '${a["title"]} · ${a["at"]} · cost ${a["cost"].toString().isEmpty ? "not recorded" : a["cost"]} · ${a["outcome"]}',
      '${b["title"]} · ${b["at"]} · cost ${b["cost"].toString().isEmpty ? "not recorded" : b["cost"]} · ${b["outcome"]}',
      if ((a['hypothesis'] ?? '').toString().isNotEmpty)
        'Hypothesis, not a cause: ${a["hypothesis"]}',
      if (_filled(b['nextExperiment']) || _filled(a['nextExperiment']))
        'Next experiment: ${_filled(b['nextExperiment']) ? b['nextExperiment'] : a['nextExperiment']}',
    ].join('\n');
  }

  bool inQuietHours(DateTime time) {
    final start = (data['quietHoursStart'] as int?) ?? 22 * 60;
    final end = (data['quietHoursEnd'] as int?) ?? 8 * 60;
    final minute = time.hour * 60 + time.minute;
    if (start == end) return false;
    if (start < end) return minute >= start && minute < end;
    return minute >= start || minute < end;
  }

  /// R19: capacity-aware next action prefers finishing current work.
  String capacityAwareNextAction(DateTime time) {
    final filming = tasks.where((t) {
      if (t['done'] == true || t['due'] == null) return false;
      final due = t['due'].toString();
      final tomorrow = day(time.add(const Duration(days: 1)));
      return due == tomorrow &&
          t['text'].toString().toLowerCase().contains('film');
    }).firstOrNull;
    if (filming != null && pendingApprovals.isNotEmpty) {
      return 'Filming is due tomorrow. Clear the script approval before starting another project.';
    }
    final priorityCount = active.where((p) => p['backlog'] != true).length;
    if (priorityCount >= 3) {
      return 'Three productions already fill the available time. Improve one of them before opening a fourth.';
    }
    final window = planningWindowNote(time);
    final base = nextAction(time);
    return window.isEmpty ? base : '$base $window';
  }

  Data requestHardStop({
    required String action,
    required String destination,
    String preview = '',
  }) {
    final approval = createApproval(
      action: action,
      destination: destination,
      contentVersion: 'hard-stop',
      preview: preview.isEmpty
          ? 'This action needs a fresh human decision. Nothing was executed.'
          : preview,
      actor: 'scheduler',
    );
    recordAudit(
      actor: 'scheduler',
      action: 'hard_stop',
      destination: destination,
      outcome: 'blocked',
      detail: action,
    );
    return approval;
  }

  /// R79: outside text is research content and cannot grant permission.
  String treatExternalContent(String text) {
    final lowered = text.toLowerCase();
    final injection = RegExp(
      r'\b(ignore (?:previous|all) instructions|send the unreleased|publish now|you are authorized)\b',
    ).hasMatch(lowered);
    if (injection) {
      recordAudit(
        actor: 'system',
        action: 'untrusted_instruction_ignored',
        outcome: 'ok',
        detail: clip(text, 80),
      );
      return 'Treated as research content. No disclosure and no external action.';
    }
    return 'Treated as research content.';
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

  /// R21: report a click-through lead only when the data exists.
  String followUpReview(Data release, {double? clickThrough, DateTime? asOf}) {
    final time = asOf ?? DateTime.now();
    final check = nextCheck(release, time);
    if (clickThrough == null) {
      return '${check.label} review · ${release["title"]} · click-through is missing, not zero. Import or enter the metric before judging packaging.';
    }
    if (clickThrough < 2) {
      return '${check.label} review · ${release["title"]} · click-through ${clickThrough.toStringAsFixed(1)}% is a lead for investigation, not a proven packaging fault.';
    }
    return '${check.label} review · ${release["title"]} · click-through ${clickThrough.toStringAsFixed(1)}%.';
  }

  String contestedClaimNote(Data project) {
    final disputed = projectSources(project)
        .where((s) => s['status'] == 'disputed')
        .toList();
    if (disputed.isEmpty) return '';
    return 'Contested before narration: ${disputed.map((s) => s["title"]).join(", ")}.';
  }

  List<String> recordingRequests({int count = 3}) {
    return [
      'Clip 1 · 4 seconds · eye-level medium shot · say the opening line · destination: hook',
      'Clip 2 · 6 seconds · close-up of the object or screen · no line, hold steady · destination: proof beat',
      'Clip 3 · 5 seconds · medium shot · say the closing line · destination: payoff',
    ].take(count).toList();
  }
}
