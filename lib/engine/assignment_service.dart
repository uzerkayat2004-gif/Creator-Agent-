import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../data/workspace.dart';
import '../data/workspace_contracts.dart';
import '../tools/tool_caller.dart';
import 'capability_policy.dart';
import 'public_links.dart';

const assignmentSchemaVersion = 1;

final class AssignmentRequest {
  const AssignmentRequest(this.record);

  final Data record;

  String get id => record['id'].toString();
  String get requestId => record['requestId'].toString();
  String get originThread => record['fromThread'].toString();
  String get targetThread => record['toThread'].toString();
  String get projectId => record['projectId'].toString();
  String get itemId => record['itemId'].toString();
  String? get revisionId => record['revisionId'] as String?;
  int get targetRole => record['role'] as int;
  int get policyGeneration => record['policyGeneration'] as int;
  String get status => record['status'].toString();
}

final class AssignmentService {
  AssignmentService(this.workspace);

  final Workspace workspace;

  String _timestamp() => DateTime.now().toUtc().toIso8601String();

  String _researchItemTitle(String source) {
    final firstSentence = source.trim().split(RegExp(r'[.!?\n]')).first;
    final about = RegExp(
      r'\babout\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(firstSentence);
    var topic = about?.group(1) ?? firstSentence;
    topic = topic
        .replaceAll(
          RegExp(
            r'\b(use monid|monid|find|search|research|recent|latest|trending|youtube|you\.?tube|shorts?|tiktok|reddit|public|evidence|sources?)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (topic.isEmpty) topic = 'Public evidence';
    return clip('$topic Shorts research', 60);
  }

  void recoverInterrupted() {
    var changed = false;
    for (final record in workspace.delegations) {
      if (record['schemaVersion'] != assignmentSchemaVersion ||
          !const ['queued', 'running', 'waiting'].contains(record['status'])) {
        continue;
      }
      record['status'] = 'interrupted';
      record['reason'] = 'The app closed before this assignment completed.';
      record['updatedAt'] = _timestamp();
      changed = true;
    }
    if (changed) workspace.save();
  }

  AssignmentRequest? byRequestId(String requestId, {String? targetThread}) {
    final record = workspace.delegations.where((entry) {
      return entry['requestId'] == requestId &&
          (targetThread == null || entry['toThread'] == targetThread);
    }).firstOrNull;
    return record == null ? null : AssignmentRequest(record);
  }

  AssignmentRequest? byId(String id) {
    final record = workspace.delegations
        .where((entry) => entry['id'] == id)
        .firstOrNull;
    return record == null ? null : AssignmentRequest(record);
  }

  AssignmentRequest? forChildRun(String thread, String requestId) =>
      byRequestId(requestId, targetThread: thread);

  AssignmentRequest? byRunId(String runId) {
    final record = workspace.delegations
        .where((entry) => entry['childRunId'] == runId)
        .firstOrNull;
    return record == null ? null : AssignmentRequest(record);
  }

  ({AssignmentRequest? request, String? error}) queue({
    required String sessionKey,
    required String projectId,
    required int targetRole,
    required String instruction,
    required String requestId,
    String? itemId,
    String? revision,
    String? purpose,
    List<String> constraints = const [],
    int? deadlineSeconds,
    String? originRunId,
    String? parentJobId,
    int depth = 0,
    String ownerConstraints = '',
    bool readOnlyStatus = false,
  }) {
    if (requestId.trim().isEmpty ||
        requestId.length > 256 ||
        !RegExp(r'^[A-Za-z0-9._:-]+$').hasMatch(requestId)) {
      return (request: null, error: 'The assignment request ID is invalid.');
    }
    final caller = ToolCaller.resolve(workspace, {
      'sessionKey': sessionKey,
    }, scoped: true);
    if (caller == null) {
      return (
        request: null,
        error: 'The requesting chat could not be verified.',
      );
    }
    final project = workspace.find(projectId);
    if (project == null || project['closed'] == true) {
      return (request: null, error: 'Choose an active project.');
    }
    final migrationStatus =
        (workspace.data['migrationState'] as Map?)?['status']?.toString();
    final legacyProject =
        project['policy'] == null &&
        project['workspacePolicy'] == null &&
        migrationStatus != 'completed';
    final allowedEdge = switch ((caller.thread, caller.role, targetRole)) {
      ('home', 0, 0) => true,
      ('home', 0, _) when legacyProject => true,
      (_, 0, 1) when caller.projectId == projectId => true,
      (_, 0, _) when caller.projectId == projectId && legacyProject => true,
      _ => false,
    };
    if (!allowedEdge) {
      return (
        request: null,
        error: caller.thread == 'home'
            ? 'Main Chat must send work through this project’s manager.'
            : 'Only a project manager may assign work to its Researcher.',
      );
    }
    if (!effectiveProjectRoles(
      workspace,
      project,
    ).activeRoles.contains(targetRole)) {
      return (
        request: null,
        error: 'That role is not enabled for this project.',
      );
    }
    if (depth > 2) {
      return (request: null, error: 'The assignment depth limit was reached.');
    }
    if (instruction.trim().isEmpty ||
        workspace.containsProtectedContent(instruction) ||
        workspace.carriesForgotten(instruction)) {
      return (
        request: null,
        error: 'The instruction is empty, private, or removed.',
      );
    }
    if ((purpose?.length ?? 0) > 1000 ||
        purpose != null &&
            (workspace.containsProtectedContent(purpose) ||
                workspace.carriesForgotten(purpose))) {
      return (
        request: null,
        error: 'The assignment purpose is private or removed.',
      );
    }
    final purposeText = purpose?.trim().isNotEmpty == true
        ? purpose!.trim()
        : instruction.trim();
    final isReadOnlyStatus =
        readOnlyStatus &&
        caller.thread == 'home' &&
        caller.role == 0 &&
        targetRole == 0;
    final existing = byRequestId(requestId);
    if (existing != null) {
      final existingReadOnly = existing.record['readOnlyStatus'] == true;
      final existingItem = existing.itemId.isEmpty
          ? null
          : workspace.contentItem(existing.itemId);
      final sameRequest =
          existing.projectId == projectId &&
          existing.targetThread == '$projectId/$targetRole' &&
          existing.originThread == caller.thread &&
          existingReadOnly == isReadOnlyStatus &&
          existing.record['instruction'] == instruction.trim() &&
          existing.record['purpose'] == purposeText &&
          jsonEncode(existing.record['constraints'] ?? const []) ==
              jsonEncode(constraints) &&
          (itemId == null || existing.itemId == itemId) &&
          (revision == null || existing.revisionId == revision);
      if (!sameRequest) {
        return (
          request: null,
          error: 'That request ID is already used by another assignment.',
        );
      }
      final allowsEmptyItem =
          existingReadOnly &&
          existing.originThread == 'home' &&
          existing.targetRole == 0 &&
          existing.itemId.isEmpty &&
          existing.revisionId == null;
      if (!allowsEmptyItem &&
          (existingItem == null ||
              existingItem.archived ||
              existingItem.workspaceId != projectId)) {
        return (
          request: null,
          error: 'Choose the exact active item in this project.',
        );
      }
      return (request: existing, error: null);
    }

    ContentItem? item;
    if (itemId != null) {
      item = workspace.contentItem(itemId);
    } else {
      item = workspace.itemForThread(caller.thread);
      if (item == null && !isReadOnlyStatus) {
        final activeItems = workspace.itemsForWorkspace(projectId);
        if (activeItems.length == 1) {
          item = activeItems.single;
          workspace.focusContent(projectId, item.id);
        } else if (activeItems.length > 1) {
          return (
            request: null,
            error:
                'Which item should I use: ${clip(activeItems[0].title, 60)}, ${clip(activeItems[1].title, 60)}?',
          );
        } else {
          item = workspace.startBrief(
            project,
            _researchItemTitle(purposeText),
            stop: 'research_only',
          );
        }
      }
    }
    if ((!isReadOnlyStatus || itemId != null) &&
        (item == null || item.archived || item.workspaceId != projectId)) {
      return (
        request: null,
        error: 'Choose the exact active item in this project.',
      );
    }
    if (revision != null &&
        (item == null || revision != item.currentRevisionId)) {
      return (
        request: null,
        error: 'The assigned revision is no longer current.',
      );
    }
    if (deadlineSeconds != null &&
        (deadlineSeconds < 10 || deadlineSeconds > 210)) {
      return (request: null, error: 'The assignment deadline is out of range.');
    }
    if (constraints.length > 12 ||
        constraints.any(
          (constraint) =>
              constraint.trim().isEmpty ||
              constraint.length > 1000 ||
              workspace.containsProtectedContent(constraint) ||
              workspace.carriesForgotten(constraint),
        )) {
      return (
        request: null,
        error: 'An assignment constraint is private or removed.',
      );
    }
    final assignedItemId = item?.id ?? '';
    final assignedRevisionId = revision ?? item?.currentRevisionId;
    final policy = WorkspacePolicy.fromLegacyProject(project);
    final contentHash = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              projectId,
              assignedItemId,
              assignedRevisionId,
              instruction.trim().replaceAll(RegExp(r'\s+'), ' '),
              purpose?.trim() ?? '',
              constraints,
              if (isReadOnlyStatus) 'readOnlyStatus',
            ]),
          ),
        )
        .toString();
    final now = _timestamp();
    final record = <String, dynamic>{
      'schemaVersion': assignmentSchemaVersion,
      'id': id(),
      'requestId': requestId,
      'parentJobId': parentJobId,
      'originRunId': originRunId,
      'childRunId': null,
      'reportId': null,
      'fromThread': caller.thread,
      'toThread': '$projectId/$targetRole',
      'projectId': projectId,
      'role': targetRole,
      'itemId': assignedItemId,
      'revisionId': assignedRevisionId,
      if (isReadOnlyStatus) 'readOnlyStatus': true,
      'readOnlyScope': isReadOnlyStatus
          ? 'project:$projectId:status'
          : (assignedRevisionId == null ? 'item:$assignedItemId:current' : null),
      'instruction': instruction.trim(),
      'purpose': purpose?.trim().isNotEmpty == true
          ? purpose!.trim()
          : instruction.trim(),
      'constraints': List<String>.unmodifiable(constraints),
      'allowedTools': targetRole == 1
          ? [
              'ca_list_tools',
              'ca_web_search',
              'ca_web_fetch',
              'ca_youtube_search',
              'ca_youtube_channel',
              'ca_youtube_transcript',
              'ca_social_search',
              'ca_social_post',
              'ca_social_comments',
              'ca_social_channel',
              'ca_social_channel_posts',
              'ca_social_transcript',
              'ca_reddit_search',
              'ca_x_search',
              'ca_feed_fetch',
              'ca_media_search',
              'ca_github_activity',
              'ca_propose_sources',
            ]
          : isReadOnlyStatus
          ? [
              'ca_list_tools',
              'ca_list_projects',
              'ca_find_project',
              'ca_read_project_thread',
              'ca_list_tasks',
              'ca_list_approvals',
              'ca_list_project_files',
              'ca_memory_search',
              'ca_get_brief',
              'ca_list_recent_drafts',
            ]
          : (CapabilityPolicy.contractTools('project-manager').toList()
              ..sort()),
      'allowedData': targetRole == 1
          ? ['public_web_evidence', 'item_objective']
          : isReadOnlyStatus
          ? ['project_status', 'project_brief']
          : ['project_brief', 'assigned_item'],
      'ownerConstraints': [
        ownerConstraints,
        ...constraints,
      ].where((text) => text.trim().isNotEmpty).join('\n'),
      'deadline': DateTime.now()
          .add(Duration(seconds: deadlineSeconds ?? 120))
          .toUtc()
          .toIso8601String(),
      'budget': targetRole == 1 ? 12 : 20,
      'cancellationToken': id(),
      'policyGeneration': policy.policyVersion,
      'depth': depth,
      'contentHash': contentHash,
      'sources': <Data>[],
      'dispatchStarted': false,
      'status': 'queued',
      'createdAt': now,
      'updatedAt': now,
    };
    workspace.delegations.insert(0, record);
    if (!isReadOnlyStatus) {
      workspace.task(
        '${roles[targetRole]}: ${clip(instruction, 90)}',
        project: projectId,
      );
    }
    workspace.save();
    return (request: AssignmentRequest(record), error: null);
  }

  ({AssignmentRequest? request, String? error}) directResearch({
    required String sessionKey,
    required String projectId,
    required String requestId,
    required String instruction,
    String? itemId,
    String? revision,
    String ownerConstraints = '',
  }) {
    final caller = ToolCaller.resolve(workspace, {
      'sessionKey': sessionKey,
    }, scoped: true);
    final thread = '$projectId/1';
    if (caller == null || caller.thread != thread || caller.role != 1) {
      return (
        request: null,
        error: 'The Researcher chat could not be verified.',
      );
    }
    final project = workspace.find(projectId);
    final itemKey = itemId ?? workspace.itemForThread(thread)?.id;
    final item = itemKey == null ? null : workspace.contentItem(itemKey);
    if (project == null ||
        project['closed'] == true ||
        !effectiveProjectRoles(workspace, project).activeRoles.contains(1) ||
        item == null ||
        item.archived ||
        item.workspaceId != projectId ||
        revision != null && revision != item.currentRevisionId) {
      return (
        request: null,
        error: 'Choose an enabled Researcher and an active item.',
      );
    }
    if (instruction.trim().isEmpty ||
        workspace.containsProtectedContent(instruction) ||
        workspace.carriesForgotten(instruction)) {
      return (
        request: null,
        error: 'The instruction is empty, private, or removed.',
      );
    }
    final policy = WorkspacePolicy.fromLegacyProject(project);
    final record = <String, dynamic>{
      'schemaVersion': assignmentSchemaVersion,
      'id': id(),
      'requestId': requestId,
      'parentJobId': null,
      'originRunId': null,
      'childRunId': null,
      'reportId': null,
      'fromThread': thread,
      'toThread': thread,
      'projectId': projectId,
      'role': 1,
      'itemId': item.id,
      'revisionId': revision ?? item.currentRevisionId,
      'readOnlyScope': (revision ?? item.currentRevisionId) == null
          ? 'item:${item.id}:current'
          : null,
      'instruction': instruction.trim(),
      'purpose': instruction.trim(),
      'allowedTools': [
        'ca_list_tools',
        'ca_web_search',
        'ca_web_fetch',
        'ca_youtube_search',
        'ca_youtube_channel',
        'ca_youtube_transcript',
        'ca_reddit_search',
        'ca_x_search',
        'ca_feed_fetch',
        'ca_media_search',
        'ca_github_activity',
        'ca_propose_sources',
      ],
      'allowedData': ['public_web_evidence', 'item_objective'],
      'ownerConstraints': ownerConstraints,
      'deadline': DateTime.now()
          .add(const Duration(minutes: 2))
          .toUtc()
          .toIso8601String(),
      'budget': 12,
      'cancellationToken': id(),
      'policyGeneration': policy.policyVersion,
      'depth': 0,
      'contentHash': sha256
          .convert(
            utf8.encode(instruction.trim().replaceAll(RegExp(r'\s+'), ' ')),
          )
          .toString(),
      'sources': <Data>[],
      'dispatchStarted': true,
      'direct': true,
      'status': 'running',
      'createdAt': _timestamp(),
      'updatedAt': _timestamp(),
    };
    workspace.delegations.insert(0, record);
    workspace.save();
    return (request: AssignmentRequest(record), error: null);
  }

  String? validate(
    AssignmentRequest request, {
    required String sessionKey,
    bool requireActive = true,
  }) {
    final caller = ToolCaller.resolve(workspace, {
      'sessionKey': sessionKey,
    }, scoped: true);
    if (caller == null || caller.thread != request.targetThread) {
      return 'The assignment chat could not be verified.';
    }
    return validateScope(request, requireActive: requireActive);
  }

  String? authorizeTool(
    AssignmentRequest request, {
    required String sessionKey,
    required String tool,
  }) {
    final error = validate(request, sessionKey: sessionKey);
    if (error != null) return error;
    if (request.targetRole == 1 &&
        !(request.record['allowedTools'] as List? ?? const []).contains(tool)) {
      return 'This Researcher assignment does not allow $tool.';
    }
    final budget = request.record['budget'] as int? ?? 0;
    final used = request.record['toolCalls'] as int? ?? 0;
    if (used >= budget) return 'The assignment tool budget was reached.';
    final deadline = DateTime.tryParse(
      request.record['deadline']?.toString() ?? '',
    );
    final now = DateTime.tryParse(_timestamp());
    if (deadline != null && now != null && !now.isBefore(deadline)) {
      return 'The assignment deadline expired.';
    }
    request.record['toolCalls'] = used + 1;
    request.record['budgetRemaining'] = budget - used - 1;
    workspace.save();
    return null;
  }

  String? validateScope(
    AssignmentRequest request, {
    bool requireActive = true,
  }) {
    if (requireActive &&
        !const ['queued', 'running', 'waiting'].contains(request.status)) {
      return 'This assignment is no longer active.';
    }
    final project = workspace.find(request.projectId);
    if (project == null || project['closed'] == true) {
      return 'The assigned project is no longer active.';
    }
    final policy = WorkspacePolicy.fromLegacyProject(project);
    if (policy.policyVersion != request.policyGeneration ||
        !effectiveProjectRoles(
          workspace,
          project,
        ).activeRoles.contains(request.targetRole)) {
      return 'The assignment policy changed. Nothing was copied back.';
    }
    final origin = request.originThread.split('/');
    final directResearch =
        request.record['direct'] == true &&
        request.originThread == request.targetThread &&
        request.targetRole == 1 &&
        origin.length == 2 &&
        origin.first == request.projectId &&
        origin.last == '1';
    final legacyProject =
        project['policy'] == null &&
        project['workspacePolicy'] == null &&
        (workspace.data['migrationState'] as Map?)?['status'] != 'completed';
    final validEdge =
        directResearch ||
        (request.originThread == 'home' &&
            (request.targetRole == 0 || legacyProject)) ||
        (origin.length == 2 &&
            origin.first == request.projectId &&
            origin.last == '0' &&
            (request.targetRole == 1 || legacyProject));
    if (!validEdge ||
        request.targetThread != '${request.projectId}/${request.targetRole}') {
      return 'The assignment scope changed. Nothing was copied back.';
    }
    final isReadOnlyStatus =
        request.record['readOnlyStatus'] == true &&
        request.originThread == 'home' &&
        request.targetRole == 0 &&
        request.itemId.isEmpty &&
        request.revisionId == null;
    if (!isReadOnlyStatus) {
      final item = workspace.contentItem(request.itemId);
      if (item == null ||
          item.archived ||
          item.workspaceId != request.projectId ||
          item.currentRevisionId != request.revisionId) {
        return 'The assigned item or revision changed. Nothing was copied back.';
      }
    }
    return null;
  }

  bool cancel(
    AssignmentRequest request, {
    String reason = 'Cancelled by the creator.',
  }) {
    if (const [
      'complete',
      'failed',
      'cancelled',
      'stale',
      'interrupted',
    ].contains(request.status)) {
      return false;
    }
    request.record
      ..['status'] = 'cancelled'
      ..['reason'] = reason
      ..['updatedAt'] = _timestamp()
      ..['cancellationToken'] = id();
    workspace.save();
    return true;
  }

  bool complete(
    AssignmentRequest request, {
    required bool success,
    required String? childRunId,
    required Data? reply,
  }) {
    final record = request.record;
    if (record['reportId'] != null ||
        const [
          'complete',
          'failed',
          'cancelled',
          'interrupted',
          'stale',
        ].contains(request.status)) {
      return false;
    }
    if (record['childRunId'] != null &&
        childRunId != null &&
        record['childRunId'] != childRunId) {
      return false;
    }
    final invalid = validateScope(request);
    if (invalid != null) {
      record['status'] = invalid.contains('changed') ? 'stale' : 'cancelled';
      record['reason'] = invalid;
      record['updatedAt'] = _timestamp();
      workspace.save();
      return false;
    }
    final text = reply?['body']?.toString().trim() ?? '';
    final usable =
        success &&
        reply?['state'] == 'complete' &&
        text.isNotEmpty &&
        reply?['noRecall'] != true &&
        !workspace.containsProtectedContent(text) &&
        !workspace.carriesForgotten(text);
    record['childRunId'] = childRunId;
    record['status'] = usable ? 'complete' : 'failed';
    record['summary'] = clip(text, 800);
    record['updatedAt'] = _timestamp();
    record['completedAt'] = _timestamp();
    final steps = [...?(reply?['steps'] as List?)];
    final unproven = [...?(reply?['unproven'] as List?)];
    final receipts = (record['receipts'] as List? ?? const [])
        .whereType<Data>()
        .toList();
    for (final step in steps.whereType<Map>()) {
      if (receipts.any((receipt) => receipt['tool'] == step['tool'])) continue;
      receipts.add({
        'tool': step['tool'],
        'status': step['refused'] == true ? 'not run' : step['status'],
        'runId': childRunId,
      });
    }
    record['receipts'] = receipts;
    if (reply?['id'] != null) {
      record['assistantMessageId'] = reply!['id'];
    }
    record['confirmation'] = unproven.isEmpty ? 'confirmed' : 'unconfirmed';
    if (usable && request.targetRole == 1 && request.record['direct'] != true) {
      _importSources(request);
    }
    final source = request.targetRole == 0
        ? 'Project manager report'
        : '${roles[request.targetRole]} report';
    final report = <String, dynamic>{
      'schemaVersion': assignmentSchemaVersion,
      'requestId': request.requestId,
      'assignmentId': request.id,
      'projectId': request.projectId,
      'itemId': request.itemId,
      'revisionId': request.revisionId,
      'status': record['status'],
      'confirmation': record['confirmation'],
      'sources': List<Data>.from((record['sources'] as List).cast<Data>()),
      'receipts': List<Data>.from((record['receipts'] as List).cast<Data>()),
    };
    if (request.record['direct'] == true) {
      if (reply != null) {
        reply['assignmentReport'] = report;
        record['reportId'] = reply['id'];
      }
      workspace.save();
      return usable;
    }
    final message = workspace.add(
      request.originThread,
      usable
          ? '${roles[request.targetRole]} report:\n\n${clip(text, 2400)}'
          : '${roles[request.targetRole]} could not complete this assignment.\n${clip(text, 500)}',
      source: source,
      project: request.projectId,
      delegationId: request.id,
      specialistThread: request.targetThread,
      actionSummary: reply?['actionSummary']?.toString(),
      origin: usable ? 'openclaw' : 'system',
      state: usable ? 'complete' : 'error',
    );
    message['report'] = report;
    record['reportId'] = message['id'];
    final handoff = workspace.handoffs
        .where(
          (entry) =>
              entry['projectId'] == request.projectId &&
              entry['role'] == request.targetRole,
        )
        .firstOrNull;
    if (handoff != null) {
      handoff['status'] = record['status'];
      handoff['result'] = clip(text, 800);
    }
    workspace.reconcileHandoffs(request.projectId);
    workspace.save();
    return usable;
  }

  String? proposeSources(
    AssignmentRequest request, {
    required String sessionKey,
    required List sources,
  }) {
    final error = validate(request, sessionKey: sessionKey);
    if (error != null) return error;
    if (request.targetRole != 1) {
      return 'Only the assigned Researcher may propose sources.';
    }
    if (sources.isEmpty || sources.length > 8) {
      return 'Provide between one and eight candidate sources.';
    }
    final proposals = <Data>[];
    for (final value in sources) {
      if (value is! Map) return 'A source proposal was malformed.';
      final title = value['title']?.toString().trim() ?? '';
      final link = normalizePublicLink(value['url']?.toString() ?? '');
      final url = link?.canonicalUrl;
      final summary = value['summary']?.toString().trim() ?? '';
      final claim = value['supportedClaim']?.toString().trim() ?? '';
      final provider = value['provider']?.toString().trim() ?? '';
      final confidence = value['confidence']?.toString().trim() ?? '';
      final limits = value['limits']?.toString().trim() ?? '';
      if (title.isEmpty ||
          title.length > 200 ||
          link == null ||
          !link.eligible ||
          url == null ||
          summary.isEmpty ||
          summary.length > 4000 ||
          claim.isEmpty ||
          claim.length > 1000 ||
          provider.isEmpty ||
          provider.length > 80 ||
          !const ['low', 'medium', 'high'].contains(confidence) ||
          limits.length > 1000) {
        return link?.rejectionReason ??
            'A source proposal is missing a required public-evidence field.';
      }
      proposals.add({
        'id': id(),
        'assignmentId': request.id,
        'itemId': request.itemId,
        'revisionId': request.revisionId,
        'title': title,
        'url': url,
        'canonicalUrl': url,
        if (link.platform != null) 'platform': link.platform,
        if (link.id != null) 'platformId': link.id,
        'summary': summary,
        'supportedClaim': claim,
        'provider': provider,
        'publishedAt': value['publishedAt'],
        'observedAt': value['observedAt'] ?? _timestamp(),
        'confidence': confidence,
        'limits': limits,
        'status': 'unverified',
      });
    }
    final saved = request.record['sources'] as List;
    final existing = saved.cast<Data>();
    for (final proposal in proposals) {
      if (!existing.any(
        (source) =>
            _sameContent(source, proposal) &&
            source['itemId'] == request.itemId &&
            source['revisionId'] == request.revisionId,
      )) {
        existing.add(proposal);
      }
    }
    final receipts = (request.record['receipts'] as List? ?? const [])
        .whereType<Data>();
    if (!receipts.any((receipt) => receipt['tool'] == 'ca_propose_sources')) {
      request.record['receipts'] = [
        ...receipts,
        {
          'tool': 'ca_propose_sources',
          'status': 'done',
          'requestId': request.requestId,
        },
      ];
    }
    request.record['updatedAt'] = _timestamp();
    workspace.save();
    return null;
  }

  String? importSources(
    AssignmentRequest request, {
    required String sessionKey,
  }) {
    final caller = ToolCaller.resolve(workspace, {
      'sessionKey': sessionKey,
    }, scoped: true);
    if (caller == null ||
        caller.projectId != request.projectId ||
        caller.role != 0) {
      return 'Only this project’s manager may import candidate sources.';
    }
    final error = validateScope(request, requireActive: false);
    if (error != null &&
        !error.startsWith('This assignment is no longer active.')) {
      return error;
    }
    if (const [
      'cancelled',
      'interrupted',
      'stale',
      'failed',
    ].contains(request.status)) {
      return 'This assignment cannot be imported.';
    }
    _importSources(request);
    return null;
  }

  String? saveDirectSources(String assignmentId) {
    final request = byId(assignmentId);
    if (request == null || request.record['direct'] != true) {
      return 'This Researcher proposal is no longer available.';
    }
    if (request.status != 'complete' || request.record['reportId'] == null) {
      return 'Wait for the Researcher reply before saving sources.';
    }
    final error = validateScope(request, requireActive: false);
    if (error != null) return error;
    _importSources(request);
    return null;
  }

  void _importSources(AssignmentRequest request) {
    final item = workspace.contentItem(request.itemId);
    if (item == null ||
        item.workspaceId != request.projectId ||
        item.currentRevisionId != request.revisionId) {
      return;
    }
    final refs = item.sourceRefs
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    for (final source in (request.record['sources'] as List).cast<Data>()) {
      if (source['itemId'] != item.id ||
          source['revisionId'] != item.currentRevisionId ||
          refs.any((row) => _sameContent(row, source))) {
        continue;
      }
      refs.insert(0, {
        ...source,
        'claim': source['supportedClaim'],
        'note': source['summary'],
      });
    }
    workspace.updateContentItem(item.copyWith(sourceRefs: refs));
  }

  static bool _sameContent(Data left, Data right) {
    final leftPlatformId = left['platformId'];
    final rightPlatformId = right['platformId'];
    if (leftPlatformId != null && rightPlatformId != null) {
      return left['platform'] == right['platform'] &&
          leftPlatformId == rightPlatformId;
    }
    final leftUrl = normalizePublicLink(
      (left['canonicalUrl'] ?? left['url'] ?? '').toString(),
    )?.canonicalUrl;
    final rightUrl = normalizePublicLink(
      (right['canonicalUrl'] ?? right['url'] ?? '').toString(),
    )?.canonicalUrl;
    return leftUrl != null && leftUrl == rightUrl;
  }
}
