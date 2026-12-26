part of 'workspace.dart';

/// Round 2 product behaviours: profile fields, source replacement, reminders,
/// deep links, account revoke, local later-workflows, and owner acceptance notes.
extension Round2 on Workspace {
  static const profileFields = [
    ('name', 'Name', ''),
    ('timezone', 'Time zone', ''),
    ('languages', 'Languages', ''),
    ('nicheX', 'X niche', 'X'),
    ('nicheLinkedIn', 'LinkedIn niche', 'LinkedIn'),
    ('nicheYouTube', 'YouTube niche', 'YouTube'),
    ('audienceX', 'X audience', 'X'),
    ('audienceLinkedIn', 'LinkedIn audience', 'LinkedIn'),
    ('audienceYouTube', 'YouTube audience', 'YouTube'),
    ('goals', 'Goals', ''),
    ('pillars', 'Content pillars', ''),
    ('publishingHabits', 'Publishing habits', ''),
    ('formats', 'Formats', ''),
    ('xVoice', 'X voice', 'X'),
    ('linkedinTone', 'LinkedIn tone', 'LinkedIn'),
    ('historyNarration', 'History narration', 'YouTube'),
    ('writingSamples', 'Writing samples', ''),
    ('editingStyle', 'Editing style', ''),
    ('visualPreferences', 'Visual preferences', ''),
    ('recordingAvailability', 'Recording availability', ''),
    ('helpLevel', 'Desired help level', ''),
    ('founder', 'X and LinkedIn goal', ''),
    ('youtube', 'YouTube goal', ''),
    ('private', 'Private topics', ''),
  ];

  Map<String, dynamic> get provenance =>
      Map<String, dynamic>.from(profile['provenance'] as Map? ?? {});

  void setProfileField(
    String key,
    String value, {
    String provenanceKind = 'creator-confirmed',
  }) {
    if (!const ['creator-confirmed', 'imported', 'inferred'].contains(provenanceKind)) {
      throw ArgumentError('Provenance must be confirmed, imported, or inferred.');
    }
    profile[key] = value.trim();
    final next = provenance;
    next[key] = provenanceKind;
    profile['provenance'] = next;
    recordAudit(
      actor: 'creator',
      action: 'profile_field_saved',
      outcome: 'ok',
      detail: '$key · $provenanceKind',
    );
  }

  String profileProvenance(String key) =>
      (provenance[key] ?? 'inferred').toString();

  /// R33: replace a source and flag dependent script or shot text.
  Data replaceProjectSource(
    Data project,
    String sourceId, {
    required String title,
    String url = '',
    String claim = '',
    String status = 'unverified',
  }) {
    final sources = projectSources(project);
    final source = sources.where((s) => s['id'] == sourceId).firstOrNull;
    if (source == null) throw StateError('Source not found.');
    final oldClaim = source['claim']?.toString() ?? '';
    final oldTitle = source['title']?.toString() ?? '';
    source['title'] = clean(title);
    source['url'] = url.trim();
    source['claim'] = claim.trim();
    source['status'] = const ['verified', 'disputed', 'unverified'].contains(status)
        ? status
        : 'unverified';
    source['reviewedByOwner'] = status == 'verified';
    source['replacedAt'] = now();
    var flagged = 0;
    for (final shot in projectShots(project)) {
      final text = '${shot["narration"] ?? ""} ${shot["caption"] ?? ""} ${shot["visual"] ?? ""}';
      final hit = (oldClaim.isNotEmpty && text.contains(oldClaim)) ||
          (oldTitle.isNotEmpty && text.toLowerCase().contains(oldTitle.toLowerCase()));
      if (!hit) continue;
      if (claim.trim().isNotEmpty && oldClaim.isNotEmpty && text.contains(oldClaim)) {
        if (shot['narration'] != null) {
          shot['narration'] = shot['narration'].toString().replaceAll(oldClaim, claim.trim());
        }
        if (shot['caption'] != null) {
          shot['caption'] = shot['caption'].toString().replaceAll(oldClaim, claim.trim());
        }
        shot['needsReview'] = true;
      } else {
        shot['needsReview'] = true;
      }
      flagged++;
    }
    final script = project['script']?.toString() ?? '';
    if (script.isNotEmpty &&
        ((oldClaim.isNotEmpty && script.contains(oldClaim)) ||
            (oldTitle.isNotEmpty && script.toLowerCase().contains(oldTitle.toLowerCase())))) {
      if (claim.trim().isNotEmpty && oldClaim.isNotEmpty) {
        project['script'] = script.replaceAll(oldClaim, claim.trim());
      }
      project['scriptNeedsReview'] = true;
      flagged++;
    }
    invalidateCutReviews(project, 'A source changed. Review dependent script text.');
    recordAudit(
      actor: 'creator',
      projectId: project['id']?.toString(),
      action: 'source_replaced',
      outcome: 'ok',
      detail: '$title · $flagged dependent lines flagged',
    );
    return source;
  }

  /// R47: changing a due date clears the old reminder stamp so the new date can fire.
  void rescheduleTask(String taskId, DateTime due) {
    final task = tasks.where((t) => t['id'] == taskId).firstOrNull;
    if (task == null) return;
    final previous = task['due']?.toString();
    task['due'] = day(due);
    task['rescheduledAt'] = now();
    final seen = (data['alertDays'] ??= <String, dynamic>{}) as Map;
    seen.remove('task-$taskId');
    if (task['project'] != null) {
      final project = find(task['project']);
      if (project != null) {
        project['planNote'] =
            'Recording or task moved from ${previous ?? "unscheduled"} to ${task["due"]}.';
      }
    }
    recordAudit(
      actor: 'creator',
      projectId: task['project']?.toString(),
      action: 'task_rescheduled',
      outcome: 'ok',
      detail: '${task["text"]} · ${task["due"]}',
    );
  }

  Data? matchOpenProject(String text) {
    final hits = openProjectMatches(text);
    return hits.length == 1 ? hits.single : null;
  }

  /// Projects an "open ..." request could mean. An exact name wins.
  List<Data> openProjectMatches(String text) {
    final normalized = text.toLowerCase().replaceAll(RegExp(r'[.!?]+$'), '').trim();
    final match = RegExp(
      r'^(?:please\s+)?(?:open|show|go to|switch to)\s+(?:the\s+)?(.+?)(?:\s+project)?$',
    ).firstMatch(normalized);
    if (match == null) return const [];
    final needle = match.group(1)!.trim();
    if (needle.isEmpty || needle == 'projects' || needle == 'chat') return const [];
    final hits = active
        .where((p) => p['name'].toString().toLowerCase().contains(needle))
        .toList();
    final exact = hits.where((p) => p['name'].toString().toLowerCase() == needle).toList();
    return exact.length == 1 ? exact : hits;
  }

  List<Data> attachmentsFor(String? projectId) {
    return rows('attachments')
        .where((a) => projectId == null ? a['projectId'] == null : a['projectId'] == projectId)
        .toList();
  }

  Data recordAttachment({
    required String name,
    required String path,
    String? projectId,
    int bytes = 0,
  }) {
    final row = <String, dynamic>{
      'id': id(),
      'name': name,
      'path': path,
      'projectId': projectId,
      'bytes': bytes,
      'at': now(),
    };
    rows('attachments').insert(0, row);
    return row;
  }

  bool canBrowseAttachment(Data attachment, String? projectId) {
    final owner = attachment['projectId']?.toString();
    if (owner == null || owner.isEmpty) return projectId == null;
    return owner == projectId;
  }

  void pauseWorkForAccount(String provider) {
    for (final job in rows('publications').where((j) => j['provider'] == provider)) {
      if (job['status'] == 'queued' || job['status'] == 'sending' || job['status'] == 'scheduled locally') {
        job['status'] = 'paused';
        job['pauseReason'] = '$provider access was revoked.';
      }
    }
    for (final job in publicationSchedules.where((j) => j['provider'] == provider)) {
      job['status'] = 'paused';
      job['blockReason'] = '$provider access was revoked.';
    }
    recordAudit(
      actor: 'creator',
      action: 'account_revoked',
      outcome: 'paused',
      detail: provider,
    );
  }

  List<Data> get streams => rows('streams');
  List<Data> get sponsors => rows('sponsors');
  List<Data> get collaborators => rows('collaborators');
  List<Data> get connectors => rows('connectors');
  List<Data> get acceptanceNotes => rows('acceptanceNotes');

  Data planStream({
    required String title,
    required String platform,
    String runOfShow = '',
  }) {
    final row = <String, dynamic>{
      'id': id(),
      'title': clean(title),
      'platform': platform,
      'runOfShow': runOfShow,
      'status': 'planned',
      'incidents': <Data>[],
      'createdAt': now(),
    };
    streams.insert(0, row);
    return row;
  }

  Data recordStreamIncident(
    String streamId, {
    required String kind,
    required String evidence,
    bool grantFix = false,
  }) {
    final stream = streams.where((s) => s['id'] == streamId).firstOrNull;
    if (stream == null) throw StateError('Stream not found.');
    final incident = <String, dynamic>{
      'id': id(),
      'kind': kind,
      'evidence': evidence,
      'fixed': false,
      'at': now(),
    };
    if (grantFix && kind == 'low_audio') {
      incident['fixed'] = true;
      incident['action'] = 'Raised input gain under the granted control.';
    } else if (kind == 'low_audio') {
      incident['action'] = 'No fix applied. Waiting for a granted control.';
    }
    (stream['incidents'] as List).insert(0, incident);
    recordAudit(
      actor: 'creator',
      action: 'stream_incident',
      outcome: incident['fixed'] == true ? 'fixed' : 'held',
      detail: kind,
    );
    return incident;
  }

  String afterStreamReport(String streamId) {
    final stream = streams.where((s) => s['id'] == streamId).firstOrNull;
    if (stream == null) return 'Stream not found.';
    final incidents = (stream['incidents'] as List).cast<Data>();
    stream['status'] = 'reviewed';
    return [
      'After-stream report · ${stream["title"]}',
      'Platform · ${stream["platform"]}',
      'Incidents · ${incidents.length}',
      for (final incident in incidents)
        '• ${incident["kind"]}: ${incident["evidence"]} · ${incident["action"] ?? "logged"}',
    ].join('\n');
  }

  Data addSponsor({
    required String name,
    required String projectFit,
  }) {
    final row = <String, dynamic>{
      'id': id(),
      'name': clean(name),
      'projectFit': projectFit,
      'status': 'shortlisted',
      'outreach': 'not_sent',
      'createdAt': now(),
    };
    sponsors.insert(0, row);
    return row;
  }

  Data dryRunSponsorOutreach(String sponsorId) {
    final sponsor = sponsors.where((s) => s['id'] == sponsorId).firstOrNull;
    if (sponsor == null) throw StateError('Sponsor not found.');
    final approval = createApproval(
      action: 'outreach',
      destination: sponsor['name'].toString(),
      contentVersion: 'dry-run',
      preview: 'Dry run only. No message will be sent.',
      actor: 'manager',
    );
    sponsor['status'] = 'dry_run';
    sponsor['outreach'] = 'held_for_approval';
    sponsor['approvalId'] = approval['id'];
    return approval;
  }

  String sponsorPackage(String sponsorId) {
    final sponsor = sponsors.where((s) => s['id'] == sponsorId).firstOrNull;
    if (sponsor == null) return 'Sponsor not found.';
    sponsor['status'] = 'package_ready';
    return 'Deliverable package for ${sponsor["name"]}: ${sponsor["projectFit"]}. Payment reminder stays with you. Nothing was sent.';
  }

  Data inviteCollaborator({
    required String name,
    required List<String> projectIds,
    required DateTime expiresAt,
    String role = 'editor',
  }) {
    final row = <String, dynamic>{
      'id': id(),
      'name': clean(name),
      'role': role,
      'projectIds': projectIds,
      'expiresAt': expiresAt.toIso8601String(),
      'status': 'active',
      'createdAt': now(),
    };
    collaborators.insert(0, row);
    return row;
  }

  List<Data> collaboratorScope(String collaboratorId, {DateTime? asOf}) {
    final person = collaborators.where((c) => c['id'] == collaboratorId).firstOrNull;
    if (person == null || person['status'] != 'active') return [];
    final expires = DateTime.tryParse(person['expiresAt']?.toString() ?? '');
    if (expires != null && expires.isBefore(asOf ?? DateTime.now())) {
      person['status'] = 'expired';
      return [];
    }
    final ids = (person['projectIds'] as List).map((e) => e.toString()).toSet();
    return projects.where((p) => ids.contains(p['id'].toString())).toList();
  }

  void revokeCollaborator(String collaboratorId) {
    final person = collaborators.where((c) => c['id'] == collaboratorId).firstOrNull;
    if (person == null) return;
    person['status'] = 'revoked';
    person['revokedAt'] = now();
    recordAudit(
      actor: 'creator',
      action: 'collaborator_revoked',
      outcome: 'ok',
      detail: collaboratorId,
    );
  }

  Data connectExternalAgent(String name) {
    final row = <String, dynamic>{
      'id': id(),
      'name': clean(name),
      'status': 'connected',
      'scope': 'professional workspace',
      'createdAt': now(),
    };
    connectors.insert(0, row);
    return row;
  }

  void revokeExternalAgent(String connectorId) {
    final row = connectors.where((c) => c['id'] == connectorId).firstOrNull;
    if (row == null) return;
    row['status'] = 'revoked';
    row['revokedAt'] = now();
    recordAudit(
      actor: 'creator',
      action: 'connector_revoked',
      outcome: 'ok',
      detail: 'Workspace access ended. Unrelated local work continues.',
    );
  }

  bool externalAgentCanRead(String connectorId) {
    final row = connectors.where((c) => c['id'] == connectorId).firstOrNull;
    return row != null && row['status'] == 'connected';
  }

  Data recordAcceptance({
    required String requirement,
    required String result,
    String notes = '',
  }) {
    final row = <String, dynamic>{
      'id': id(),
      'requirement': requirement,
      'result': result,
      'notes': notes,
      'at': now(),
    };
    acceptanceNotes.insert(0, row);
    return row;
  }

  Data requestAdapterSwitch({
    required String from,
    required String to,
    required String reason,
  }) {
    return createApproval(
      action: 'switch_adapter',
      destination: to,
      contentVersion: from,
      preview: 'Switch from $from to $to because $reason. The saved brief stays.',
      actor: 'producer',
    );
  }

  /// R34: recording checklist is bound to the current script version.
  List<Data> recordingChecklist(Data project) {
    final script = (project['script'] ?? project['goal'] ?? '').toString();
    final version = contentHash(script);
    project['scriptVersion'] = version;
    final existing = ((project['recordingChecklist'] ??= <Data>[]) as List).cast<Data>();
    if (existing.isNotEmpty && existing.first['scriptVersion'] == version) {
      return existing;
    }
    final lines = recordingRequests();
    project['recordingChecklist'] = [
      for (var i = 0; i < lines.length; i++)
        {
          'id': id(),
          'text': lines[i],
          'scriptVersion': version,
          'done': false,
          'stale': false,
        },
    ];
    return (project['recordingChecklist'] as List).cast<Data>();
  }

  void markScriptEdited(Data project, String script) {
    project['script'] = script;
    final version = contentHash(script);
    final previous = project['scriptVersion']?.toString();
    project['scriptVersion'] = version;
    if (previous != null && previous != version) {
      for (final item in ((project['recordingChecklist'] ??= <Data>[]) as List).cast<Data>()) {
        item['stale'] = true;
      }
      project['scriptNeedsReview'] = true;
    }
  }

  /// R60: complete the due 24-hour check on the tracked post.
  Data completeDueCheck(
    Data release, {
    required int count,
    DateTime? asOf,
    String lesson = '',
  }) {
    final time = asOf ?? DateTime.now();
    observeRelease(release, observed: time, count: count, lesson: lesson, asOf: time);
    recordAudit(
      actor: 'creator',
      action: 'post_check_completed',
      outcome: 'ok',
      detail: '${release["title"]} · ${nextCheck(release, time).label}',
    );
    return release;
  }

  Data? dueReminderTarget(DateTime time) {
    final due = dueChecks(time);
    if (due.isEmpty) return null;
    data['lastAlert'] = {
      'kind': 'post',
      'id': due.first['id'],
      'title': due.first['title'],
    };
    return due.first;
  }

  String planningAnswer() {
    final activeNotes = searchMemory(includeHistorical: false, includePrivate: false);
    if (activeNotes.isEmpty) return pendingFocus;
    return activeNotes.map((m) => m['text']).join(' ');
  }
}
