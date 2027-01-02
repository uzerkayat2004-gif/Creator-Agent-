import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'browser_service.dart';
import 'sign_in_sites.dart';
import 'computer_use.dart';
import 'creator_toolkit.dart';
import 'footage_tool.dart';
import 'visual_tool.dart';
import 'change_evidence.dart';
import 'retry_policy.dart';
import '../engine/project_brief.dart';
import '../engine/phase1_contracts.dart';
import '../engine/run_store.dart';
import '../engine/account_broker.dart';
import '../engine/assignment_service.dart';
import '../engine/footage_analysis.dart' show FootageAnalysisStopped;
import '../engine/production/timeline_store.dart';
import '../engine/monid_client.dart';
import '../engine/research/research_contracts.dart';
import '../engine/research/research_service.dart';
import '../engine/capability_policy.dart';
import 'scope_guard.dart';
import 'tool_caller.dart';
import 'tool_catalog.g.dart';
import 'tool_spec.dart';
import '../engine/turn_policy.dart';
import '../engine/workspace_artifacts.dart';
import '../data/quality_gate.dart';
import '../data/secret_vault.dart';
import '../data/shared_folder.dart';
import '../data/memory_brief.dart';
import '../data/workspace.dart';
import '../data/workspace_contracts.dart';

typedef DelegateHandler = Future<Map<String, dynamic>> Function({
  required String fromThread,
  required String projectId,
  required int roleIndex,
  required String instruction,
  required bool waitForReply,
  String? itemId,
  String? revision,
  String? purpose,
  List<String>? constraints,
  String? requestId,
  int? deadlineSeconds,
});

/// The app's permission-checked tool host. Every AI provider uses the same
/// tools, role limits and project boundaries through [dispatch].
class CreatorBridgeServer {
  CreatorBridgeServer({
    required this.workspace,
    CreatorToolkit? toolkit,
    BrowserServiceClient? browser,
    ComputerUse? computer,
    this.allowDesktop,
    this.allowTools,
    this.limit,
    this.assignmentItem,
    this.answering,
    this.accountBroker,
    this.accountActor,
    this.assignments,
    this.monid,
    this.research,
    required String dataDir,
    this.onStatedGoal,
    this.onTimeline,
    this.onSave,
    this.onDelegate,
    this.projectActivity,
    this.runs,
  }) : computer = computer ?? ComputerUse(),
       _footage = FootageTool(
         toolkit?.dataDir ?? dataDir,
         runtime: toolkit?.footageRuntime,
       ),
       toolkit = toolkit ?? CreatorToolkit(dataDir: dataDir),
       browser =
           browser ??
           BrowserServiceClient(
             dataDir: dataDir,
             toolkit: toolkit ?? CreatorToolkit(dataDir: dataDir),
           );

  final Workspace workspace;
  final ContentItem? Function(String thread)? assignmentItem;
  /// The creator's message a chat is answering now, if there is one.
  final String? Function(String thread)? answering;
  final AccountBroker? accountBroker;
  final AccountActor? Function(String thread)? accountActor;
  final AssignmentService? assignments;
  final MonidClient? monid;

  /// Approved research providers. Without it the free helpers answer as before.
  ResearchService? research;
  final CreatorToolkit toolkit;
  final FootageTool _footage;
  final BrowserServiceClient browser;
  final ComputerUse computer;
  final bool Function(String thread)? allowDesktop;
  final bool Function(String thread)? allowTools;

  /// Why the reply in progress in this chat may not use a tool, or null.
  final String? Function(String thread, String tool, Map<String, dynamic> args)?
  limit;
  final Future<Map<String, dynamic>> Function(String thread, Map<String, dynamic> args)? onStatedGoal;
  final Future<Data> Function(String thread, Data args, bool Function() current)? onTimeline;
  final void Function()? onSave;
  final DelegateHandler? onDelegate;
  final Map<String, dynamic> Function(String projectId)? projectActivity;

  /// Where steps are recorded. Null only for callers without a saved run.
  final RunStore? runs;

  Future<void> stop() async {
    computer.stop();
    await browser.stop();
  }

  /// Validate local media paths before passing to FFmpeg/Whisper.
  bool _isAllowedMediaPath(String raw) {
    if (raw.trim().isEmpty) return false;
    final f = File(raw);
    if (!f.existsSync()) return false;
    final lower = raw.toLowerCase();
    return RegExp(
      r'\.(mp4|mov|m4v|mkv|webm|mp3|wav|m4a|png|jpg|jpeg|webp|srt)$',
    ).hasMatch(lower);
  }

  static const _pathKeys = {
    'path',
    'srtPath',
    'audioPath',
    'backgroundImage',
    'assetPath',
  };

  AccountGrant? _accountGrant(
    ToolCaller who,
    AccountOperation operation, {
    String? provider,
  }) {
    final broker = accountBroker;
    final projectId = who.projectId;
    if (broker == null ||
        projectId == null ||
        who.agentId != 'project-manager') {
      return null;
    }
    return broker.authorize(
      identity: IdentityKind.platformConnection,
      actor: accountActor?.call(who.thread) ?? AccountActor.workspaceManager,
      requestDeviceId: broker.deviceId,
      workspaceId: projectId,
      operation: operation,
      provider: provider,
    );
  }

  static const _accountDenied = {
    'ok': false,
    'error': 'No authorized platform connection for this assignment.',
  };

  static final _browserPath = RegExp(
    r'(?:^|[\\/])(?:shared-browser|browser-profiles|site-data)(?:[\\/]|$)',
    caseSensitive: false,
  );

  bool _referencesBrowserStorage(Object? value) {
    if (value is List) return value.any(_referencesBrowserStorage);
    if (value is! Map) return false;
    for (final entry in value.entries) {
      final item = entry.value;
      if (_referencesBrowserStorage(item)) return true;
      if (item is! String ||
          !{
            ..._pathKeys,
            'relativePath',
            'file',
            'folder',
          }.contains(entry.key)) {
        continue;
      }
      if (_browserPath.hasMatch(item)) return true;
      try {
        if (_browserPath.hasMatch(File(item).resolveSymbolicLinksSync())) {
          return true;
        }
      } on FileSystemException {
        // The tool validates missing paths.
      }
    }
    return false;
  }

  bool _browserFileAlias(String? projectId, Map<String, dynamic> args) {
    final relative = args['relativePath'];
    if (relative is! String) return false;
    try {
      final file = File(
        '${toolkit.outputDirFor(projectId).path}${Platform.pathSeparator}$relative',
      );
      return _browserPath.hasMatch(file.resolveSymbolicLinksSync());
    } on FileSystemException {
      return false;
    }
  }

  /// Checks every file reference in [value], however deeply nested.
  bool _pathsInside(String projectId, Object? value, {String? itemId}) {
    if (value is List) {
      return value.every((v) => _pathsInside(projectId, v, itemId: itemId));
    }
    if (value is! Map) return true;
    for (final MapEntry(:key, value: item) in value.entries) {
      if (!_pathKeys.contains(key)) {
        if (!_pathsInside(projectId, item, itemId: itemId)) return false;
        continue;
      }
      final raw = item?.toString() ?? '';
      if (raw.isEmpty) continue;
      if (raw.startsWith(r'\\') || raw.startsWith('//')) return false;
      if (itemId != null) {
        if (!WorkspaceContractCompat.isCanonicalItemPath(
              toolkit.workspaceOutputDir(projectId).path,
              itemId,
              raw,
            ) ||
            !File(raw).existsSync()) {
          return false;
        }
        continue;
      }
      String normal(String v) => Platform.isWindows ? v.toLowerCase() : v;
      try {
        final root =
            normal(toolkit.outputDirFor(projectId).resolveSymbolicLinksSync()) +
            Platform.pathSeparator;
        if (!normal(File(raw).resolveSymbolicLinksSync()).startsWith(root)) {
          return false;
        }
      } on FileSystemException {
        return false;
      }
    }
    return true;
  }

  CapabilityGrant? capabilityGrant(String sessionKey, String roleId) {
    try {
      final who = ToolCaller.resolve(workspace, {
        'sessionKey': sessionKey,
        'agentId': roleId,
      }, scoped: assignmentItem != null);
      return who == null ? null : _grantFor(who);
    } on FormatException {
      return CapabilityGrant(
        roleId: roleId,
        profile: WorkspaceProfile.general,
        stage: WorkflowStage.archived,
      );
    } on TypeError {
      return CapabilityGrant(
        roleId: roleId,
        profile: WorkspaceProfile.general,
        stage: WorkflowStage.archived,
      );
    }
  }

  /// What a role may do in a project right now, for research re-checks.
  Set<String> toolsFor(String roleId, String? projectId, String? itemId) {
    final project = workspace.find(projectId);
    if (project == null) return CapabilityPolicy.contractTools(roleId);
    final item = itemId == null ? null : workspace.contentItem(itemId);
    return _workspaceGrant(roleId, project, item).tools;
  }

  CapabilityGrant _grantFor(ToolCaller who, [Map<String, dynamic>? caller]) {
    final jobId = caller?['goalJob'];
    if (jobId != null) {
      final job = workspace.goals.where((g) => g['id'] == jobId).firstOrNull;
      final project = workspace.find(who.projectId);
      final item = workspace.contentItem('${job?['itemId']}');
      if (jobId != toolkit.activeJobId ||
          project == null ||
          item == null ||
          who.agentId != 'project-manager' ||
          job?['status'] != 'running' ||
          job?['actor'] != who.agentId ||
          job?['projectId'] != who.projectId ||
          item.workspaceId != who.projectId ||
          item.currentRevisionId != job?['baseVersion'] ||
          item.stage != job?['stage'] ||
          workspace.goalInputVersion(item) != job?['inputVersion'] ||
          (job?['legacyInputs'] == true &&
              workspace.productionVersion(project) != job?['legacyVersion'])) {
        return CapabilityGrant(
          roleId: who.agentId,
          workspaceId: who.projectId,
          profile: WorkspaceProfile.general,
          stage: WorkflowStage.archived,
        );
      }
      return _workspaceGrant(who.agentId, project, item);
    }
    final item = assignmentItem?.call(who.thread);
    final pid = who.projectId ?? item?.workspaceId;
    final project = workspace.find(pid);
    if (project == null && pid == null) {
      return CapabilityGrant(roleId: who.agentId);
    }
    if (project == null) {
      return CapabilityGrant(
        roleId: who.agentId,
        workspaceId: pid,
        profile: WorkspaceProfile.general,
        stage: WorkflowStage.archived,
      );
    }
    if (project['closed'] == true) {
      if (project['policy'] == null && project['workspacePolicy'] == null) {
        if ((workspace.data['migrationState'] as Map?)?['status'] ==
            'completed') {
          return _closedGrant(who.agentId, project);
        }
        return CapabilityGrant(
          roleId: who.agentId,
          workspaceId: pid,
          profile: WorkspaceProfile.general,
          stage: WorkflowStage.archived,
          tools: CapabilityPolicy.closedProjectReadTools(roleId: who.agentId),
        );
      }
      return _closedProjectGrant(who.agentId, project);
    }
    if (!_usesAssignmentPolicy(project)) {
      if ((workspace.data['migrationState'] as Map?)?['status'] ==
          'completed') {
        return CapabilityGrant(
          roleId: who.agentId,
          workspaceId: pid,
          profile: WorkspaceProfile.general,
          stage: WorkflowStage.archived,
        );
      }
      return CapabilityGrant(roleId: who.agentId, workspaceId: pid);
    }
    return _workspaceGrant(who.agentId, project, item);
  }

  static const _localProjectWriteTools = {
    'ca_delegate_to_role',
    'ca_state_goal',
    'ca_add_milestone',
    'ca_toggle_milestone',
    'ca_add_task',
    'ca_complete_task',
    'ca_reschedule_task',
    'ca_add_source',
    'ca_add_experiment',
    'ca_memory_save',
    'ca_request_approval',
    'ca_record_draft',
    'ca_revise_draft',
    'ca_write_project_file',
    'ca_copy_shared_file',
    'ca_visuals',
    'ca_set_shots',
    'ca_tts_generate',
    'ca_transcribe_audio',
    'ca_video_edit',
    'ca_timeline',
    'ca_assemble_timeline',
    'ca_render_hyperframes',
    'ca_scaffold_remotion',
    'ca_generate_cover',
    'ca_render_diagram',
    'ca_download_asset',
    'ca_analyze_footage',
    'ca_extract_frames',
  };

  bool _usesAssignmentPolicy(Data project) =>
      project['workspacePolicy'] != null ||
      (assignmentItem != null &&
          (project['policy'] != null ||
              (workspace.data['migrationState'] as Map?)?['status'] ==
                  'completed'));

  CapabilityGrant _workspaceGrant(
    String roleId,
    Data project,
    ContentItem? item,
  ) {
    try {
      if ((project['policy'] ?? project['workspacePolicy']) is! Map) {
        throw const FormatException('Missing scope');
      }
      final policy = WorkspacePolicy.fromLegacyProject(project);
      // An optional research chat has its own read-only stage, even when
      // the manager is at intake or reviewing a cut. Never inherit account tools.
      if (roleId == 'researcher' &&
          assignmentItem != null &&
          effectiveProjectRoles(workspace, project).activeRoles.contains(1) &&
          (item == null ||
              !item.archived && item.workspaceId == policy.workspaceId)) {
        return CapabilityGrant(
          roleId: roleId,
          workspaceId: policy.workspaceId,
          profile: CapabilityPolicy.profileFor(policy),
          stage: WorkflowStage.researchOnly,
          generation: policy.policyVersion,
          itemId: item?.id,
          revisionId: item?.currentRevisionId,
        );
      }
      return CapabilityGrant.forWorkspace(
        roleId: roleId,
        policy: policy,
        item: item,
        archived: project['closed'] == true,
        retiredRoles: {
          for (final (index, role) in roleAgentIds.indexed)
            if (policy.retiredRoles.contains(index) ||
                index == 1 && !policy.optionalResearchEnabled)
              role,
        },
      );
    } on FormatException {
      return _closedGrant(roleId, project);
    } on TypeError {
      return _closedGrant(roleId, project);
    }
  }

  CapabilityGrant _closedGrant(String roleId, Data project) => CapabilityGrant(
    roleId: roleId,
    workspaceId: project['id']?.toString(),
    profile: WorkspaceProfile.general,
    stage: WorkflowStage.archived,
  );

  CapabilityGrant _closedProjectGrant(String roleId, Data project) {
    try {
      final policy = WorkspacePolicy.fromLegacyProject(project);
      final retiredRoles = {
        for (final (index, role) in roleAgentIds.indexed)
          if (policy.retiredRoles.contains(index) ||
              index == 1 && !policy.optionalResearchEnabled)
            role,
      };
      return CapabilityGrant(
        roleId: roleId,
        workspaceId: policy.workspaceId,
        profile: CapabilityPolicy.profileFor(policy),
        stage: WorkflowStage.archived,
        generation: policy.policyVersion,
        tools: CapabilityPolicy.closedProjectReadTools(
          roleId: roleId,
          retiredRoles: retiredRoles,
        ),
      );
    } on FormatException {
      return _closedGrant(roleId, project);
    } on TypeError {
      return _closedGrant(roleId, project);
    }
  }

  /// Checks the caller, role, arguments and project before anything runs.
  ({ToolCaller? who, Map<String, dynamic>? refusal}) _gate(
    String tool,
    Map<String, dynamic> args,
    Map<String, dynamic> caller, {
    CapabilityGrant? grant,
  }) {
    ToolCaller? resolved;
    try {
      resolved = ToolCaller.resolve(
        workspace,
        caller,
        scoped: assignmentItem != null,
      );
    } on FormatException {
      return (
        who: null,
        refusal: {'ok': false, 'error': 'The project policy is invalid.'},
      );
    } on TypeError {
      return (
        who: null,
        refusal: {'ok': false, 'error': 'The project policy is invalid.'},
      );
    }
    if (resolved == null) {
      final thread = workspace.threadKeyForSession(
        caller['sessionKey']?.toString() ?? '',
      );
      final parts = thread?.split('/') ?? const [];
      final role = parts.length == 2 ? int.tryParse(parts.last) : null;
      final project = parts.length == 2 ? workspace.find(parts.first) : null;
      final expectedAgent =
          role != null && role >= 0 && role < roleAgentIds.length
          ? roleAgentIds[role]
          : null;
      if (project != null &&
          expectedAgent != null &&
          (caller['agentId'] == null || caller['agentId'] == expectedAgent) &&
          !effectiveProjectRoles(
            workspace,
            project,
          ).activeRoles.contains(role)) {
        workspace.recordAudit(
          actor: expectedAgent,
          projectId: project['id']?.toString(),
          action: 'tool_denied',
          outcome: 'denied',
          detail: 'Inactive role attempted $tool',
        );
        return (
          who: null,
          refusal: {
            'ok': false,
            'error':
                'Role "$expectedAgent" does not have permission for "$tool".',
          },
        );
      }
      workspace.recordAudit(
        actor: 'unknown',
        action: 'tool_denied',
        outcome: 'denied',
        detail: 'Unverified caller for $tool',
      );
      return (
        who: null,
        refusal: {
          'ok': false,
          'error': 'This chat could not be verified, so no tool was run.',
        },
      );
    }
    final current = _grantFor(resolved, caller);
    final assignmentId = caller['assignmentId'];
    if (assignmentId is String && assignments != null) {
      final request = assignments!.byId(assignmentId);
      final error = request == null
          ? 'The assignment record is missing.'
          : assignments!.validate(
              request,
              sessionKey: caller['sessionKey'].toString(),
            );
      if (error != null) {
        return (
          who: resolved,
          refusal: {'ok': false, 'stop': true, 'error': error},
        );
      }
    }
    final who = resolved.isManager && current.workspaceId != null
        ? resolved.inWorkspace(current.workspaceId!)
        : resolved;
    ({ToolCaller? who, Map<String, dynamic>? refusal}) refuse(
      String why,
      String detail,
    ) {
      workspace.recordAudit(
        actor: who.agentId,
        projectId: who.projectId,
        action: 'tool_denied',
        outcome: 'denied',
        detail: detail,
      );
      return (who: who, refusal: {'ok': false, 'error': why});
    }

    if (allowTools?.call(who.thread) == false) {
      return (
        who: who,
        refusal: ComputerUse.blocked('Tools are disabled for this turn.'),
      );
    }
    final spec = toolCatalog[tool];
    if (spec == null) {
      return refuse('Unknown tool: $tool', 'Unknown tool $tool');
    }
    final requestedProject = args['projectId']?.toString().trim() ?? '';
    if (!who.isManager &&
        requestedProject.isNotEmpty &&
        requestedProject != who.projectId) {
      return refuse(
        'Access denied outside project scope.',
        'Project scope mismatch for $tool',
      );
    }
    final archiveTarget = ScopeGuard(
      workspace,
      dataDir: toolkit.dataDir,
    ).target(who, tool, args);
    if (archiveTarget.project?['closed'] == true &&
        !CapabilityPolicy.closedProjectReadTools(roleId: who.agentId)
            .contains(tool)) {
      return refuse(
        'This archived project only permits local history reads.',
        'Archived project for $tool',
      );
    }
    if (spec.writes && archiveTarget.project?['closed'] == true) {
      return refuse(
        'This project is archived. Reopen it before changing it.',
        'Archived project for $tool',
      );
    }
    if (grant != null && grant.stamp != current.stamp) {
      return refuse(
        'The capability grant changed. Start a new assignment.',
        'Stale grant for $tool',
      );
    }
    if (!current.tools.contains(tool)) {
      return refuse(
        'Role "${who.agentId}" does not have permission for "$tool".',
        '${who.agentId} cannot invoke $tool',
      );
    }
    if (_referencesBrowserStorage(args)) {
      return refuse(
        'Browser profile storage is private.',
        'Private browser storage requested',
      );
    }
    if (tool.startsWith('ca_computer_') &&
        (browser.shared || who.agentId == 'researcher')) {
      return refuse(
        'Desktop tools cannot access a private browser session.',
        'Private browser desktop fallback denied',
      );
    }
    final problem = spec.problem(args);
    if (problem != null) return refuse(problem, 'Invalid arguments for $tool');
    final limited = limit?.call(who.thread, tool, args);
    if (limited != null) {
      final out = refuse(limited, 'Limit for this reply refused $tool');
      return (who: who, refusal: {...out.refusal!, 'refused': true});
    }
    if (workspace.containsProtectedContent(jsonEncode(args))) {
      return refuse(
        'A private word or possible secret blocked this tool call.',
        'Private content in $tool',
      );
    }
    final project = args['projectId']?.toString().trim() ?? '';
    if (!who.isManager && project.isNotEmpty && project != who.projectId) {
      return refuse(
        'Access denied outside project scope.',
        'Project scope mismatch for $tool',
      );
    }
    // An archived project is read-only until the creator reopens it.
    // The stored project decides, whether the call names it by id or by name.
    final aim = ScopeGuard(
      workspace,
      dataDir: toolkit.dataDir,
    ).target(who, tool, args);
    if (_browserFileAlias(
      aim.project?['id']?.toString() ?? who.projectId,
      args,
    )) {
      return refuse(
        'Browser profile storage is private.',
        'Private browser storage requested',
      );
    }
    if (who.isManager &&
        aim.project != null &&
        _usesAssignmentPolicy(aim.project!) &&
        spec.writes &&
        !_localProjectWriteTools.contains(tool)) {
      return refuse(
        'Use a workspace assignment for changes.',
        'Missing workspace assignment for $tool',
      );
    }
    if (spec.writes && aim.project?['closed'] == true) {
      return refuse(
        'This project is archived. Reopen it before changing it.',
        'Archived project for $tool',
      );
    }
    // A project id that names nothing never falls back to another place.
    if ('${args['projectId'] ?? ''}'.trim().isNotEmpty && aim.project == null) {
      return refuse('Project not found.', 'Unknown project for $tool');
    }
    // Local inputs for a project specialist must resolve within its own folder.
    if (!who.isManager &&
        tool != 'ca_analyze_footage' &&
        !_pathsInside(
          who.projectId!,
          args,
          itemId: caller['goalJob'] == null ? null : current.itemId,
        )) {
      return refuse(
        'Add this file to the current project folder in Files first.',
        'File outside the project for $tool',
      );
    }
    return (who: who, refusal: null);
  }

  /// The only way to run a tool. Passing the caller's saved run records the step
  /// first, so a retry reuses finished changes instead of repeating them.
  Future<Map<String, dynamic>> dispatch(
    String tool,
    Map<String, dynamic> args,
    Map<String, dynamic> caller, {
    CapabilityGrant? grant,
  }) async {
    args = _normalizeRoleArgs(tool, args);
    final (:who, :refusal) = _gate(tool, args, caller, grant: grant);
    if (refusal != null) return refusal;
    final accepted = _grantFor(who!, caller);
    final store = runs, run = caller['run'];
    if (store == null || run is! String) {
      return _checked(
        tool,
        args,
        await _run(tool, args, caller, who, accepted),
        who,
      );
    }

    if (store.find(run)?.thread != who.thread) {
      return {
        'ok': false,
        'stop': true,
        'error': 'This run belongs to another chat.',
      };
    }
    final spec = toolCatalog[tool]!;
    final policy = retryPolicyFor(tool);
    StepStart step;
    try {
      step = store.beginStep(
        run: run,
        tool: tool,
        args: args,
        changes: spec.changes,
        reuse: policy == RetryPolicy.reuseResult,
      );
    } on StateError {
      return {'ok': false, 'stop': true, 'error': 'This run was stopped.'};
    }
    // A saved "done" is not proof that the file it made is still there.
    if (step case StepReuse(:final result)) {
      final gone = missingArtifact(result);
      if (policy == RetryPolicy.reuseResult &&
          (gone != null || artifactPaths(result).isEmpty)) {
        store.redoStep(step.stepId);
        step = StepRun(step.stepId);
      } else if (gone != null) {
        return {
          'ok': false,
          'alreadyDone': true,
          'error':
              'This finished earlier, but its file is no longer there. Tell the creator. '
              'It is not made again unless they ask for it.',
        };
      }
    }
    switch (step) {
      case StepReuse(:final result):
        return {...result, 'alreadyDone': true};
      case StepUncertain(:final underWay):
        if (underWay) {
          return {
            'ok': false,
            'outcomeUnknown': true,
            'checking': true,
            'error':
                'Checking previous result: the stopped attempt is still doing this. Do not do it again. '
                'Tell the creator to retry in a moment.',
          };
        }
        store.note(run, 'uncertain_reported', tool);
        return {
          'ok': false,
          'outcomeUnknown': true,
          'error':
              'This was interrupted earlier and may already have happened. Tell the creator to check it. '
              'It runs again only if the creator retries after checking.',
        };
      case StepRun():
        final intent = changeIntent(
          tool,
          args,
          workspace: workspace,
          toolkit: toolkit,
          scopedProjectId: who.projectId,
        );
        if (intent != null) store.saveIntent(step.stepId, intent);
        var result = <String, dynamic>{
          'ok': false,
          'outcomeUnknown': spec.changes,
          'error': 'Tool interrupted. Check its state before retrying.',
        };
        // Saved by the tool's own save together with its change, so a restart
        // can tell a saved change from one that never happened.
        final marks = savedWithWorkspace.contains(tool)
            ? workspace.data.putIfAbsent(
                openStepsKey,
                () => <String, dynamic>{},
              ) as Map
            : null;
        marks?[step.stepId] = tool;
        try {
          return result = await _checked(
            tool,
            args,
            await _run(tool, args, caller, who, accepted),
            who,
          );
        } finally {
          marks?.remove(step.stepId);
          final screen =
              spec.effect == ToolEffect.browser ||
              spec.effect == ToolEffect.desktop;
          store.endStep(
            step.stepId,
            result,
            keep:
                !screen && !(tool == 'ca_get_metrics' && accountBroker != null),
          );
        }
    }
  }

  /// A step is done only when the saved record or file agrees with its report.
  Future<Map<String, dynamic>> _checked(
    String tool,
    Map<String, dynamic> args,
    Map<String, dynamic> result,
    ToolCaller who,
  ) async {
    final checked = await _verify(tool, args, result, who);
    if (checked['unverified'] == true) {
      // Nothing that failed its check stays listed as a project file.
      final reported = {
        for (final v in result.values)
          if (v is String && v.isNotEmpty) v,
      };
      final before = workspace.artifacts.length;
      workspace.artifacts.removeWhere((a) => reported.contains(a['path']));
      if (workspace.artifacts.length != before) workspace.save();
      workspace.recordAudit(
        actor: who.agentId,
        projectId: who.projectId,
        action: tool,
        outcome: 'unverified',
        detail: '${checked['error']}',
      );
    }
    return checked;
  }

  Future<Map<String, dynamic>> _verify(
    String tool,
    Map<String, dynamic> args,
    Map<String, dynamic> result,
    ToolCaller who,
  ) => verifySaved(
    tool,
    {
      ...args,
      if (args['projectId'] == null && who.projectId != null)
        'projectId': who.projectId,
    },
    result,
    posts: workspace.rows('posts'),
    sources: (pid) {
      final p = workspace.find(pid);
      return p == null
          ? const []
          : workspace
                .projectEvidence(p)
                .map((record) => record.toJson())
                .toList();
    },
    probe: (path) => toolkit.invoke(
      'media_probe',
      {'path': path},
      projectId: who.projectId,
      timeout: const Duration(seconds: 30),
    ),
  );

  int _researchCalls = 0;

  Future<Map<String, dynamic>> _researched(
    String tool,
    Map<String, dynamic> args,
    Map<String, dynamic> caller,
    ToolCaller who,
    CapabilityGrant grant, {
    Future<Map<String, dynamic>> Function()? legacy,
  }) async {
    final service = research;
    if (service == null) {
      return legacy == null
          ? {'ok': false, 'error': 'This research provider is unavailable.'}
          : legacy();
    }
    final assignment = caller['assignmentId'] is String
        ? assignments?.byId(caller['assignmentId'] as String)
        : null;
    final item = workspace.contentItem(
      assignment?.record['itemId']?.toString() ??
          assignmentItem?.call(who.thread)?.id ??
          '',
    );
    final inProject = item != null && item.workspaceId == who.projectId;
    final request =
        caller['requestId'] ??
        '${DateTime.now().microsecondsSinceEpoch}-${_researchCalls++}';
    final result = await service.call(
      tool,
      args,
      caller: ResearchCaller(
        roleId: who.agentId,
        threadKey: who.thread,
        projectId: who.projectId,
      ),
      operationId: '${who.thread}:$request:$tool:${jsonEncode(args)}',
      itemId: inProject && !item.archived ? item.id : null,
      automated: caller['automated'] == true,
      legacy: legacy,
    );
    // Asked again after the wait, like every other toolkit read.
    final refused = _gate(tool, args, caller, grant: grant).refusal;
    return refused == null ? result : {...refused, 'ok': false};
  }

  Future<Map<String, dynamic>> _run(
    String tool,
    Map<String, dynamic> args,
    Map<String, dynamic> caller,
    ToolCaller who,
    CapabilityGrant grant,
  ) async {
    // Every wait on the toolkit or browser ends with the gate asked again, so
    // a project archived or a role removed meanwhile records nothing.
    final toolkit = RecheckedToolkit(
      this.toolkit,
      () => _gate(tool, args, caller, grant: grant).refusal,
    );
    final browser = RecheckedBrowser(
      this.browser,
      () => _gate(tool, args, caller, grant: grant).refusal,
    );
    Map<String, dynamic> browserRequest(Map<String, dynamic> args) =>
        this.browser.browserRequest({
          ...args,
          'fromAgent': true,
          'actor_role': who.agentId,
        });
    Map<String, dynamic> browserResult(
      Map<String, dynamic> result,
      String pid,
    ) => {
      ...result,
      'projectId': pid,
      'role': who.agentId,
      if (accountBroker != null || who.agentId == 'researcher')
        'anonymous': true,
    };
    final guard = ScopeGuard(workspace);
    final callerThread = who.thread;
    String? ownMessage() => answering != null
        ? answering!(callerThread)
        : workspace.messages(callerThread).where((m) => m['me'] == true && m['automated'] != true).lastOrNull?['id']?.toString();
    // The model's reading of the message it answers, and the way this creator
    // usually makes that kind of thing.
    Map<String, dynamic> readingFor(Map<String, dynamic> args) {
      if (args['reading'] == null) return const {};
      final messageId = ownMessage();
      final read = workspace.takeReading(callerThread, messageId, args['reading']);
      if (read['used'] != true) return {'reading': read};
      final said = workspace.findMessageById(callerThread, messageId!);
      final brief = resolveBrief(workspace, said == null ? '' : workspace.wordsOf(said), const CreatorIntent(goal: CreatorGoal.make), projectId: args['projectId']?.toString() ?? who.projectId);
      final usual = [
        for (final c in brief.choices)
          if (c.source == ChoiceSource.learned || c.source == ChoiceSource.explicitRule)
            {'choice': c.dimension, 'value': c.value, 'only_for': ?c.destination, 'from': c.source == ChoiceSource.learned ? 'usual choice' : 'creator rule'},
      ];
      return {
        'reading': read,
        if (usual.isNotEmpty) 'theirUsualWay': usual,
        if (usual.isNotEmpty) 'note': 'Follow this where the creator did not ask for something else now. It is style only, never permission to start, publish or spend.',
      };
    }
    final callerRoleIdx = who.role;
    final inferredAgentId = who.agentId;
    final isGlobalManager = who.isManager;
    final scopedProjectId = who.projectId;
    final goalJob = caller['goalJob'] != null;
    final requestedId = args['projectId']?.toString().trim() ?? '';
    bool canAccessProject(String projectId) =>
        isGlobalManager || scopedProjectId == projectId;

    Data? resolveProjectArg() {
      final pid = args['projectId']?.toString().trim() ?? scopedProjectId ?? '';
      if (pid.isNotEmpty) {
        final byId = workspace.find(pid);
        if (byId != null) return byId;
      }
      final name =
          args['projectName']?.toString().trim().toLowerCase() ??
          args['name']?.toString().trim().toLowerCase() ??
          '';
      if (name.isNotEmpty) {
        return workspace.projects
            .where(
              (x) =>
                  canAccessProject(x['id'].toString()) &&
                  x['name'].toString().toLowerCase() == name,
            )
            .firstOrNull;
      }
      return null;
    }

    // A task with no project belongs to Main Chat. A project role gets the
    // same answer for another project's task as for one that does not exist.
    Data? taskFor(Object? id) => guard.visible(who, workspace.tasks, id);

    Map<String, dynamic>? archived(Object? projectId) =>
        workspace.find('$projectId')?['closed'] == true
        ? {
            'ok': false,
            'error': 'This project is archived. Reopen it before changing it.',
          }
        : null;

    switch (tool) {
      case 'ca_list_tools':
        final probe = await toolkit.probeCapabilities();
        if (_gate(tool, args, caller, grant: grant).refusal case final no?) {
          return no;
        }
        final allowed = grant.tools.toList();
        return {
          'ok': true,
          'agentId': inferredAgentId,
          'allowedTools': allowed,
          'capabilities': {...probe, 'windowsComputer': computer.available},
        };

      case 'ca_list_projects':
        final includeArchived = args['includeArchived'] == true;
        final query = (args['query']?.toString() ?? '').toLowerCase();
        final list = workspace.projects
            .where((p) {
              if (!includeArchived && p['closed'] == true) return false;
              if (!canAccessProject(p['id'].toString())) return false;
              if (query.isNotEmpty &&
                  !p['name'].toString().toLowerCase().contains(query)) {
                return false;
              }
              return true;
            })
            .map(_projectSummary)
            .toList();
        return {'ok': true, 'projects': list};

      case 'ca_find_project':
        final p = resolveProjectArg();
        if (p == null) return {'ok': false, 'error': 'Project not found.'};
        if (!canAccessProject(p['id'].toString())) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        return {
          'ok': true,
          'project': {
            ..._projectSummary(p),
            'goal': p['goal'],
            'steps': p['steps'],
            'sources': workspace
                .projectEvidence(p)
                .map((record) => record.toJson())
                .toList(),
            'shots': workspace.projectShots(p),
            'covers': workspace.projectCovers(p),
            'team': effectiveProjectRoles(
              workspace,
              p,
            ).activeRoles.map((i) => roles[i]).toList(),
            'artifacts': _rankProjectArtifacts(
              workspace.artifacts.where((a) => a['projectId'] == p['id']),
              rootDir: toolkit.outputDirFor(p['id'].toString()).path,
            ).take(12).toList(),
          },
        };

      case 'ca_read_project_thread':
        final p = resolveProjectArg();
        if (p == null) return {'ok': false, 'error': 'Project not found.'};
        if (!canAccessProject(p['id'].toString())) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final roleName = args['role']?.toString() ?? '';
        final roleIdx = _resolveRoleIndex(roleName);
        if (roleIdx < 0) {
          return {'ok': false, 'error': 'Unknown role: $roleName'};
        }
        final canonicalRole = roles[roleIdx];
        final limit = (args['limit'] is num)
            ? (args['limit'] as num).toInt().clamp(1, 20)
            : 10;
        final tk = '${p["id"]}/$roleIdx';
        final activity = projectActivity?.call(p['id'].toString());
        final msgs = workspace
            .messages(tk)
            .where((m) {
              if (!workspace.recallEnabled || m['noRecall'] == true) {
                return false;
              }
              final body = m['body']?.toString() ?? '';
              final err = m['errorDetail']?.toString() ?? '';
              final combined = err.isEmpty ? body : '$body\n$err';
              if (combined.trim().isEmpty) {
                return m['state'] == 'streaming' || m['state'] == 'sending';
              }
              if (workspace.containsProtectedContent(combined) ||
                  workspace.carriesForgotten(combined)) {
                return false;
              }
              if (workspace.canRecall(m)) return true;
              final origin = m['origin']?.toString() ?? '';
              if (origin == 'local' &&
                  m['state'] == 'local' &&
                  m['source'] == null) {
                return false;
              }
              if (origin == 'system' && m['delegationId'] == null) {
                return false;
              }
              if (RegExp(
                r'creator-(?:action|tool)|^\s*(?:/note\b|private note\b|do not remember\b|don.t remember\b|off the record\b)',
                caseSensitive: false,
              ).hasMatch(body)) {
                return false;
              }
              final state = m['state']?.toString();
              final isAllowedState =
                  state == null ||
                  const {
                    'sent',
                    'sending',
                    'streaming',
                    'complete',
                    'recovered',
                    'error',
                    'aborted',
                  }.contains(state);
              if (!isAllowedState) return false;
              if (origin == 'openclaw' ||
                  origin == 'local' ||
                  origin == 'system') {
                return true;
              }
              return m['me'] == false &&
                  origin.isEmpty &&
                  (m['source'] == roleName || m['source'] == canonicalRole) &&
                  state == null;
            })
            .toList();
        final slice = msgs.length <= limit
            ? msgs
            : msgs.sublist(msgs.length - limit);
        return {
          'ok': true,
          'project': p['name'],
          'role': canonicalRole,
          'threadKey': tk,
          'activity': ?activity,
          'messages': slice.map((m) {
            final rawPaths = <String>[
              if (m['artifactPaths'] is List)
                for (final entry in m['artifactPaths'] as List)
                  if (entry is String && entry.trim().isNotEmpty) entry.trim(),
              if (m['artifactPath'] is String &&
                  (m['artifactPath'] as String).trim().isNotEmpty)
                (m['artifactPath'] as String).trim(),
            ];
            final safePaths = <String>[];
            for (final raw in rawPaths) {
              if (workspace.containsProtectedContent(raw) ||
                  workspace.carriesForgotten(raw)) {
                continue;
              }
              final redacted = SecretVault.redact(raw);
              if (redacted.isNotEmpty) safePaths.add(redacted);
            }
            final partitioned = partitionArtifactsForDisplay(safePaths);
            final primaryPaths = partitioned.inline.take(6).toList();
            final primaryPath = primaryPaths.firstOrNull;
            return {
              'from': m['me'] == true
                  ? 'Owner/Caller'
                  : (m['source'] ?? canonicalRole),
              'state': m['state'],
              'at': m['at'],
              'origin': ?m['origin'],
              'automated': m['automated'] == true,
              'body': clip(SecretVault.redact(m['body'].toString()), 600),
              'artifactPath': ?primaryPath,
              if (primaryPaths.isNotEmpty) 'artifactPaths': primaryPaths,
              if (partitioned.supporting.isNotEmpty)
                'supportingArtifactCount': partitioned.supporting.length,
              if (m['errorDetail'] is String &&
                  (m['errorDetail'] as String).trim().isNotEmpty &&
                  !workspace.containsProtectedContent(m['errorDetail']) &&
                  !workspace.carriesForgotten(m['errorDetail'].toString()))
                'errorDetail': clip(
                  SecretVault.redact(m['errorDetail'].toString()),
                  300,
                ),
            };
          }).toList(),
        };

      case 'ca_create_project':
        final name = clean(args['name']?.toString() ?? '');
        if (name.isEmpty) {
          return {'ok': false, 'error': 'Project name is required.'};
        }
        final goal = (args['goal']?.toString() ?? '').trim();
        final kindStr = args['kind']?.toString();
        final made = setUpProject(
          workspace,
          name: name,
          goal: goal,
          kind: kindStr != null && kinds.contains(kindStr)
              ? kinds.indexOf(kindStr)
              : null,
        );
        return {
          'ok': true,
          'created': made.created,
          'project': _projectSummary(made.project),
        };

      case 'ca_state_goal':
        final act = onStatedGoal;
        return act == null
            ? {'ok': false, 'error': 'This cannot be started here.'}
            : await act(callerThread, args);

      case 'ca_add_milestone':
        final p = resolveProjectArg();
        final title = args['title']?.toString() ?? '';
        if (p == null) return {'ok': false, 'error': 'Project not found.'};
        if (!canAccessProject(p['id'].toString())) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final step = workspace.step(p, title);
        if (step == null) {
          return {'ok': false, 'error': 'Milestone title required.'};
        }
        workspace.save();
        return {'ok': true, 'milestone': step, 'status': Workspace.status(p)};

      case 'ca_toggle_milestone':
        final p = resolveProjectArg();
        final mid = args['milestoneId']?.toString() ?? '';
        if (p == null) return {'ok': false, 'error': 'Project not found.'};
        if (!canAccessProject(p['id'].toString())) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final m = (p['steps'] as List)
            .cast<Data>()
            .where((s) => s['id'] == mid)
            .firstOrNull;
        if (m == null) return {'ok': false, 'error': 'Milestone not found.'};
        workspace.flip(
          p,
          m,
          value: args['done'] is bool ? args['done'] as bool : null,
        );
        workspace.save();
        return {'ok': true, 'milestone': m, 'progress': Workspace.progress(p)};

      case 'ca_list_tasks':
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        final includeDone = args['includeDone'] == true;
        final list = workspace.tasks
            .where((t) {
              if (!includeDone && t['done'] == true) return false;
              if (!isGlobalManager && t['project'] != scopedProjectId) {
                return false;
              }
              if (pid != null && pid.isNotEmpty && t['project'] != pid) {
                return false;
              }
              return true;
            })
            .map((t) => {...t, 'scope': guard.marker(ScopeGuard.projectOf(t))})
            .toList();
        return {'ok': true, 'tasks': list};

      case 'ca_add_task':
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        DateTime? due;
        final dueRaw = args['due']?.toString();
        if (dueRaw != null && dueRaw.isNotEmpty) {
          due = DateTime.tryParse(dueRaw);
        }
        final t = workspace.task(
          args['text']?.toString() ?? '',
          project: pid,
          due: due,
        );
        if (t == null) return {'ok': false, 'error': 'Task text required.'};
        workspace.save();
        return {'ok': true, 'task': t};

      case 'ca_complete_task':
        final t = taskFor(args['taskId']);
        if (t == null) return {'ok': false, 'error': 'Task not found.'};
        if (archived(t['project']) case final no?) return no;
        t['done'] = args['done'] is bool ? args['done'] as bool : true;
        workspace.save();
        return {'ok': true, 'task': t};

      case 'ca_reschedule_task':
        final moved = taskFor(args['taskId']);
        final to = DateTime.tryParse('${args['due']}');
        if (moved == null) return {'ok': false, 'error': 'Task not found.'};
        if (archived(moved['project']) case final no?) return no;
        if (to == null || day(to) != args['due']) {
          return {'ok': false, 'error': 'That date does not exist.'};
        }
        workspace.rescheduleTask('${moved['id']}', to);
        workspace.save();
        return {'ok': true, 'task': moved};

      case 'ca_get_brief':
        final dateStr = args['date']?.toString();
        final when = dateStr != null ? DateTime.tryParse(dateStr) : null;
        if (!isGlobalManager) {
          return {
            'ok': false,
            'error':
                'The brief covers every project, so only Main Chat reads it.',
          };
        }
        return {'ok': true, 'brief': workspace.brief(when)};

      case 'ca_get_metrics':
        final ch = args['channel']?.toString();
        final days = (args['days'] is num)
            ? (args['days'] as num).toInt().clamp(1, 90)
            : 7;
        if (accountBroker != null &&
            (!isGlobalManager || !accountBroker!.localRecordsOnly)) {
          final broker = accountBroker!;
          final service = research;
          if (broker.localRecordsOnly && service?.ownerRecords != null) {
            if ((accountActor?.call(who.thread) ?? AccountActor.workspaceManager) !=
                AccountActor.workspaceManager) {
              return _accountDenied;
            }
            return service!.projectMetrics(
              ResearchCaller(roleId: who.agentId, threadKey: who.thread, projectId: who.projectId),
              ch, days, itemId: assignmentItem?.call(who.thread)?.id,
            );
          }
          final access = _accountGrant(
            who,
            AccountOperation.analytics,
            provider: ch?.toLowerCase(),
          );
          if (access == null) return _accountDenied;
          final summary = broker.projectMetricsForResearch(access, days: days);
          return summary == null
              ? {
                  'ok': false,
                  'error': 'No approved metrics summary is available.',
                }
              : {
                  'ok': true,
                  'review': summary,
                  if (summary.isNotEmpty) 'windowDays': days,
                  if (broker.localRecordsOnly) 'source': 'Saved channel totals on this device, not live platform analytics.',
                };
        }
        return {
          'ok': true,
          'review': workspace.channelReview(channel: ch, windowDays: days),
          if (isGlobalManager)
            'manualPostObservations': workspace.evidenceSummary(
              channel: ch,
              from: DateTime.now().subtract(Duration(days: days)),
            ),
        };

      case 'ca_record_draft':
        final source = (args['source']?.toString() ?? '').trim();
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        final plan = workspace.plannedDrafts(args, callerThread);
        if (source.isEmpty || plan.texts.isEmpty) {
          return {
            'ok': false,
            'error': 'source and at least one draft are required.',
          };
        }
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        // Compare with the drafts this chat may read. A match elsewhere is a
        // warning without the other project's words.
        final angle = args['angle']?.toString();
        final repeat =
            QualityGate.draftNovelty(
              workspace,
              source,
              angle: angle,
              where: (x) => guard.seesRecord(who, x),
            ) ??
            (QualityGate.draftNovelty(
                      workspace,
                      source,
                      angle: angle,
                      where: (x) => !guard.seesRecord(who, x),
                    ) ==
                    null
                ? null
                : 'A similar idea was drafted outside this project recently.');
        final key = callerThread;
        final read = readingFor(args);
        final earlier = workspace.earlierAngles(source, projectId: pid);
        final post = workspace.saveDrafts(
          source: source,
          drafts: plan.texts,
          parts: plan.parts,
          format: args['format']?.toString(),
          origin: inferredAgentId,
          key: key,
          projectId: pid,
          angle: args['angle']?.toString(),
          messageId: ownMessage(),
        );
        workspace.save();
        return {
          'ok': true,
          'postId': post['id'],
          ...read,
          'similarRecentAngle': repeat,
          ...workspace.draftReport(post, plan.dropped),
          if (earlier.isNotEmpty) 'earlierAngles': earlier,
          'publishing': 'off_private_draft_only',
        };

      case 'ca_revise_draft':
        final channel = FounderDrafts.draftLabel('${args['channel']}');
        var text = '${args['text'] ?? ''}'.trim();
        final post = workspace
            .rows('posts')
            .where((p) => p['id'] == args['postId'])
            .firstOrNull;
        if (post == null ||
            !isGlobalManager && post['projectId'] != scopedProjectId) {
          return {'ok': false, 'error': 'Draft not found.'};
        }
        if (archived(post['projectId']) case final no?) return no;
        final noted = workspace.noteOnDraft(post, channel, args, callerThread);
        if (noted['ok'] == false) return noted;
        final read = readingFor(args);
        final back = (args['restoreVersion'] as num?)?.toInt();
        if (back != null) {
          final had = post[channel] as List? ?? const [];
          if (back < 1 || back >= had.length) {
            return {'ok': false, 'error': 'There is no earlier version $back of the $channel draft.', 'versions': had.length};
          }
          text = '${had[back - 1]}';
        }
        if (args['account'] != null) {
          final brief = resolveBrief(workspace, '${post['source']}', const CreatorIntent(goal: CreatorGoal.revise), projectId: post['projectId']?.toString(), accountId: '${args['account']}');
          noted['thisAccountsStyle'] = [
            for (final c in brief.choices)
              if (c.recordId != null && workspace.accountOf(workspace.memoryById(c.recordId!) ?? const {}) != null)
                {'choice': c.dimension, 'value': c.value, 'only_for': ?c.destination},
          ];
        }
        if (text.isEmpty && noted.isNotEmpty) return {...noted, ...read};
        if (text.isEmpty || channel == 'X' && text.length > 1000) {
          return {
            'ok': false,
            'error': 'Draft text is empty or too long for $channel.',
          };
        }
        if (!FounderDrafts.draftChannels(post).contains(channel)) {
          if (args['baseVersion'] != 0) {
            return {'ok': false, 'error': 'There is no $channel version. Pass baseVersion 0 to add one.'};
          }
          workspace.addDraftVersion(post, channel, text);
          workspace.save();
          return {'ok': true, 'postId': post['id'], 'channel': channel, 'version': 1, 'publishing': 'off_private_draft_only'};
        }
        final versions = post[channel] as List;
        if (args['baseVersion'] != versions.length) {
          return {
            'ok': false,
            'error': 'This draft changed since you read it. Work from the current version.',
            'currentVersion': versions.length,
            'currentText': versions.last,
          };
        }
        workspace.reviseDraftChannel(post, channel, text);
        final reason = clean(args['reason']?.toString() ?? '');
        // Who made each version, so "the editor's version" can be found.
        (post['revisions'] ??= <Data>[]).add(<String, dynamic>{
          'channel': channel,
          'version': versions.length,
          if (reason.isNotEmpty) 'reason': reason,
          'by': inferredAgentId,
          'at': now(),
        });
        workspace.save();
        return {
          'ok': true,
          'postId': post['id'],
          'channel': channel,
          'version': versions.length,
          'restored': ?back,
          ...read,
          'publishing': 'off_private_draft_only',
        };

      case 'ca_list_recent_drafts':
        if (args['postId'] != null) {
          final post = workspace
              .rows('posts')
              .where((p) => p['id'] == args['postId'])
              .firstOrNull;
          if (post == null ||
              !isGlobalManager && post['projectId'] != scopedProjectId) {
            return {'ok': false, 'error': 'Draft not found.'};
          }
          return {
            'ok': true,
            'draft': {
              for (final k in [
                'id',
                'at',
                'source',
                'angle',
                ...FounderDrafts.draftChannels(post),
                'versions',
                'exclusions',
                'editNotes',
                'revisions',
              ])
                if (post[k] != null) k: post[k],
            },
          };
        }
        final limit = (args['limit'] is num)
            ? (args['limit'] as num).toInt().clamp(1, 30)
            : 10;
        final posts = workspace
            .rows('posts')
            .where((p) {
              if (isGlobalManager) return true;
              return p['projectId'] == scopedProjectId;
            })
            .take(limit)
            .map(
              (p) => {
                'id': p['id'],
                'projectId': p['projectId'],
                'scope': guard.marker(ScopeGuard.projectOf(p)),
                'at': p['at'],
                'source': clip(p['source'].toString(), 200),
                'origin': p['origin'],
                'angle': p['angle'],
                if (p['X'] is List) 'xVersions': (p['X'] as List).length,
                if (p['LinkedIn'] is List) 'linkedInVersions': (p['LinkedIn'] as List).length,
                if (p['X'] is List) 'x': clip(FounderDrafts.draftOf(p, 'X'), 300),
                if (p['LinkedIn'] is List) 'linkedIn': clip(FounderDrafts.draftOf(p, 'LinkedIn'), 300),
                'versions': {
                  for (final c in FounderDrafts.draftChannels(p))
                    c: {'version': (p[c] as List).length, 'status': workspace.draftStatus(p, c), if (c != 'X' && c != 'LinkedIn') 'text': clip(FounderDrafts.draftOf(p, c), 300)},
                },
              },
            )
            .toList();
        return {'ok': true, 'drafts': posts};

      case 'ca_memory_search':
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final items = workspace.searchMemory(
          query: args['query']?.toString() ?? '',
          projectId: isGlobalManager ? pid : scopedProjectId,
          includeHistorical: args['includeHistorical'] == true,
          includePrivate: false,
        );
        final query = args['query']?.toString().trim() ?? '';
        final searchKey = pid == null ? 'home' : '$pid/0';
        return {
          'ok': true,
          'items': items
              .where((m) => !workspace.containsProtectedContent(m['text']))
              .take(20)
              .map(
                (m) => {
                  ...m,
                  if (m['scope'] != null) 'memoryScope': m['scope'],
                  'scope': guard.marker(ScopeGuard.projectOf(m)),
                },
              )
              .toList(),
          if (query.isNotEmpty && (isGlobalManager || scopedProjectId != null))
            'conversationMatches': workspace.recall(
              searchKey,
              query,
              searchOnly: true,
              limit: 6,
            ),
          if (query.isNotEmpty && (isGlobalManager || scopedProjectId != null))
            ...workspace.memoryEvidence(
              isGlobalManager ? searchKey : '$scopedProjectId/0',
              query,
            ),
        };

      case 'ca_memory_save':
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final read = readingFor(args);
        if ((args['text']?.toString() ?? '').trim().isEmpty) {
          return read.isEmpty
              ? {'ok': false, 'error': 'text is required.'}
              : {'ok': true, ...read};
        }
        if (workspace.isOneOffRequest(args['text']?.toString() ?? '')) {
          return {
            'ok': false,
            'error': 'This applies once, so it is not saved as a lasting preference.',
          };
        }
        final oldId = args['supersedesId']?.toString();
        if (oldId != null &&
            oldId.isNotEmpty &&
            !workspace.memoryItems.any(
              (m) =>
                  m['id'] == oldId &&
                  m['projectId'] == pid &&
                  m['status'] == 'active' &&
                  m['private'] != true &&
                  m['source'] == inferredAgentId,
            )) {
          return {
            'ok': false,
            'error': 'Ask the creator to correct this memory.',
          };
        }
        final rec = workspace.saveMemory(
          category: args['category']?.toString() ?? 'decision',
          text: args['text']?.toString() ?? '',
          source: inferredAgentId,
          projectId: isGlobalManager ? pid : scopedProjectId,
          isPrivate: args['isPrivate'] == true,
          supersedesId: args['supersedesId']?.toString(),
          expiresAt: args['expiresAt']?.toString(),
          reason: args['reason']?.toString(),
        );
        workspace.tagAgentMemory(
          rec,
          kind: args['kind']?.toString(),
          channel: args['channel']?.toString(),
          account: args['account']?.toString(),
        );
        workspace.save();
        return {
          'ok': true,
          ...read,
          'memory': rec,
          'note': 'Saved as your note. It is not the creator\'s decision until the creator confirms it.',
        };

      case 'ca_list_approvals':
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        final onlyPending = args['onlyPending'] == true;
        final list = workspace.approvals
            .where((a) {
              if (onlyPending && a['status'] != 'pending') return false;
              if (!isGlobalManager && a['projectId'] != scopedProjectId) {
                return false;
              }
              if (pid != null && pid.isNotEmpty && a['projectId'] != pid) {
                return false;
              }
              return true;
            })
            .map((a) => {...a, 'scope': guard.marker(ScopeGuard.projectOf(a))})
            .toList();
        return {'ok': true, 'approvals': list};

      case 'ca_request_approval':
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final rec = workspace.createApproval(
          action: args['action']?.toString() ?? 'publish',
          destination: args['destination']?.toString() ?? '',
          contentVersion: args['contentVersion']?.toString() ?? 'v1',
          preview: args['preview']?.toString() ?? '',
          projectId: pid,
          actor: inferredAgentId,
        );
        workspace.save();
        return {
          'ok': true,
          'approval': rec,
          'note':
              'Stopped for human approval. Do NOT claim this action succeeded.',
        };

      case 'ca_delegate_to_role':
        if (!isGlobalManager && callerRoleIdx != 0) {
          return {
            'ok': false,
            'error': 'Only the Creator manager or Project manager may delegate to specialists (loop prevention).',
          };
        }
        final p = resolveProjectArg();
        if (p == null) return {'ok': false, 'error': 'Project not found.'};
        final pid = p['id'].toString();
        if (!canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final roleName = args['role']?.toString() ?? '';
        final roleIdx = _resolveRoleIndex(roleName);
        if (roleIdx < 0) {
          return {'ok': false, 'error': 'Unknown role: $roleName'};
        }
        final instruction = (args['instruction']?.toString() ?? '').trim();
        if (instruction.isEmpty) {
          return {'ok': false, 'error': 'Delegation instruction is required.'};
        }
        if (onDelegate == null) {
          return {'ok': false, 'error': 'Delegation runner is unavailable.'};
        }
        if (!effectiveProjectRoles(
          workspace,
          p,
        ).activeRoles.contains(roleIdx)) {
          return {
            'ok': false,
            'error': 'That role is not assigned to this workspace.',
          };
        }
        return onDelegate!(
          fromThread: callerThread,
          projectId: pid,
          roleIndex: roleIdx,
          instruction: instruction,
          waitForReply: args['waitForReply'] != false,
          itemId: args['itemId']?.toString(),
          revision: args['revision']?.toString(),
          purpose: args['purpose']?.toString(),
          constraints: args['constraints'] is List
              ? (args['constraints'] as List).map((e) => '$e').toList()
              : null,
          requestId: args['requestId']?.toString(),
          deadlineSeconds: args['deadlineSeconds'] is num
              ? (args['deadlineSeconds'] as num).toInt()
              : null,
        );

      case 'ca_propose_sources':
        final assignmentId = caller['assignmentId']?.toString();
        final request = assignmentId == null
            ? null
            : assignments?.byId(assignmentId);
        if (request == null || caller['sessionKey'] is! String) {
          return {
            'ok': false,
            'error':
                'Source proposals require an active Researcher assignment.',
          };
        }
        final sources = args['sources'];
        if (sources is! List) {
          return {'ok': false, 'error': 'Source proposals must be a list.'};
        }
        final error = assignments!.proposeSources(
          request,
          sessionKey: caller['sessionKey'] as String,
          sources: sources,
        );
        return error == null
            ? {
                'ok': true,
                'sources': List<Data>.from(
                  (request.record['sources'] as List).cast<Data>(),
                ),
              }
            : {'ok': false, 'error': error};

      // --- Real Research, Scraping & Social Intelligence Tools ---
      case 'ca_web_search':
        return _auditAndReturn(
          inferredAgentId,
          scopedProjectId,
          tool,
          await toolkit.invoke(
            'web_search',
            args,
            projectId: scopedProjectId,
            timeout: const Duration(seconds: 30),
          ),
        );
      case 'ca_web_fetch':
        final result = await toolkit.invoke(
          'web_fetch',
          args,
          projectId: scopedProjectId,
          timeout: const Duration(seconds: 40),
        );
        final text = result['text']?.toString().trim() ?? '';
        // A successfully fetched JavaScript shell has no useful answer. Use
        // the existing isolated profile once. Never retry a denied request.
        if (result['ok'] == true &&
            result['engine'] == 'urllib' &&
            result['status'] == 200 &&
            (text.isEmpty ||
                (text.length < 600 &&
                    RegExp(
                      r'enable javascript|requires javascript|javascript is disabled',
                      caseSensitive: false,
                    ).hasMatch(text))) &&
            grant.tools.contains('ca_browser_open') &&
            _gate(tool, args, caller, grant: grant).refusal == null) {
          final rendered = await dispatch(
            'ca_browser_open',
            {
              'url': args['url'],
              if (requestedId.isNotEmpty) 'projectId': requestedId,
            },
            caller,
            grant: grant,
          );
          return _auditAndReturn(inferredAgentId, scopedProjectId, tool, {
            ...rendered,
            'fallback': 'ca_browser_open',
            'reason': 'Static page required rendering.',
          });
        }
        return _auditAndReturn(inferredAgentId, scopedProjectId, tool, result);
      case 'ca_youtube_search':
        return _auditAndReturn(
          inferredAgentId,
          scopedProjectId,
          tool,
          await _researched(
            tool,
            args,
            caller,
            who,
            grant,
            legacy: () => toolkit.invoke(
              'youtube_search',
              args,
              projectId: scopedProjectId,
              timeout: const Duration(seconds: 45),
            ),
          ),
        );
      case 'ca_youtube_channel':
        return _auditAndReturn(
          inferredAgentId,
          scopedProjectId,
          tool,
          await _researched(
            tool,
            args,
            caller,
            who,
            grant,
            legacy: () => toolkit.invoke(
              'youtube_channel',
              args,
              projectId: scopedProjectId,
              timeout: const Duration(seconds: 50),
            ),
          ),
        );
      case 'ca_youtube_transcript':
        return _auditAndReturn(
          inferredAgentId,
          scopedProjectId,
          tool,
          await _researched(
            tool,
            args,
            caller,
            who,
            grant,
            legacy: () => toolkit.invoke(
              'youtube_transcript',
              args,
              projectId: scopedProjectId,
              timeout: const Duration(seconds: 55),
            ),
          ),
        );
      case 'ca_x_search':
        return _auditAndReturn(
          inferredAgentId,
          scopedProjectId,
          tool,
          await _researched(
            tool,
            args,
            caller,
            who,
            grant,
            legacy: () => toolkit.invoke(
              'x_search',
              args,
              projectId: scopedProjectId,
              timeout: const Duration(seconds: 30),
            ),
          ),
        );
      case 'ca_reddit_search':
        return _auditAndReturn(
          inferredAgentId,
          scopedProjectId,
          tool,
          await _researched(
            tool,
            args,
            caller,
            who,
            grant,
            legacy: () => toolkit.invoke(
              'reddit_search',
              args,
              projectId: scopedProjectId,
              timeout: const Duration(seconds: 30),
            ),
          ),
        );
      case 'ca_feed_fetch':
        return _auditAndReturn(
          inferredAgentId,
          scopedProjectId,
          tool,
          await toolkit.invoke(
            'feed_fetch',
            args,
            projectId: scopedProjectId,
            timeout: const Duration(seconds: 30),
          ),
        );
      case 'ca_social_search':
      case 'ca_social_post':
      case 'ca_social_comments':
      case 'ca_social_channel':
      case 'ca_social_channel_posts':
      case 'ca_social_transcript':
        if (research?.handles(tool, args) == true) {
          return _auditAndReturn(
            inferredAgentId,
            scopedProjectId,
            tool,
            await _researched(tool, args, caller, who, grant),
          );
        }
        final monidClient = monid;
        if (monidClient == null) {
          return {'ok': false, 'error': 'Monid research is unavailable.'};
        }
        final network = args['network']?.toString() ?? '';
        final operation = switch (tool) {
          'ca_social_search' => 'search',
          'ca_social_post' => network == 'reddit' ? 'post' : 'video',
          'ca_social_comments' => 'comments',
          'ca_social_channel' => network == 'reddit' ? 'user' : 'profile',
          'ca_social_channel_posts' =>
            network == 'reddit'
                ? 'subreddit-posts'
                : network == 'tiktok'
                ? 'videos'
                : 'channel-videos',
          _ => 'transcript',
        };
        final endpoint = network == 'youtube' && tool == 'ca_social_channel'
            ? '/free/youtube/channel'
            : '/free/$network/$operation';
        if (network == 'reddit' && tool == 'ca_social_channel') {
          final handle = args['handle']?.toString() ?? '';
          final recent = workspace.messages(callerThread).reversed.take(8);
          if (!recent.any(
            (message) => '${message['body'] ?? ''}'.toLowerCase().contains(
              handle.toLowerCase(),
            ),
          )) {
            return {
              'ok': false,
              'error': 'Reddit profile lookup requires a creator explicitly named in this request.',
            };
          }
        }
        final idField = network == 'reddit' ? 'post' : 'video';
        final channelField = network == 'youtube' ? 'channel' : 'handle';
        final input = <String, dynamic>{
          if (tool == 'ca_social_search') 'query': args['query'],
          if (tool == 'ca_social_post' ||
              tool == 'ca_social_comments' ||
              tool == 'ca_social_transcript')
            idField: args['id'],
          if (tool == 'ca_social_channel') 'handle': args['handle'],
          if (tool == 'ca_social_channel_posts')
            (network == 'reddit' ? 'subreddit' : channelField): args['handle'],
          if (tool == 'ca_social_channel' && network == 'youtube')
            'channel': args['handle'],
          if (args['limit'] != null) 'limit': args['limit'],
          if (network != 'youtube' && args['postedWithin'] != null)
            'postedWithin': args['postedWithin'],
          if ((network == 'reddit' || network == 'tiktok') &&
              args['sort'] != null)
            (network == 'tiktok' ? 'sortBy' : 'sort'): args['sort'],
          if (network == 'youtube' && args['language'] != null)
            'language': args['language'],
        };
        final assignment = caller['assignmentId'] is String
            ? assignments?.byId(caller['assignmentId'] as String)
            : null;
        final itemId =
            assignment?.record['itemId']?.toString() ??
            assignmentItem?.call(callerThread)?.id;
        final result = await monidClient.lookup(
          endpoint,
          input,
          requestId: caller['requestId']?.toString(),
          workspaceId: scopedProjectId,
          itemId: itemId,
          revisionId: assignment?.record['revisionId']?.toString(),
          reportId: assignment?.record['id']?.toString(),
          allowScheduled: caller['automated'] == true,
          background: caller['automated'] == true,
          useMonidOnly: true,
        );
        return _auditAndReturn(inferredAgentId, scopedProjectId, tool, {
          'ok':
              result.outcome == MonidOutcome.ok ||
              result.outcome == MonidOutcome.empty,
          'outcome': result.outcome.name,
          if (result.reason != null) 'reason': result.reason,
          if (result.runId != null) 'runId': result.runId,
          if (result.data != null) 'data': result.data,
          if (tool == 'ca_social_comments' && result.data != null)
            'feedbackGroups': ResearchService.feedbackSummary(
              network,
              result.data,
              now: DateTime.now(),
            ),
        });

      // --- Project Sources, Shots & Experiments ---
      case 'ca_add_source':
        final p = resolveProjectArg();
        final title = clean(args['title']?.toString() ?? '');
        if (p == null ||
            !canAccessProject(p['id'].toString()) ||
            title.isEmpty) {
          return {
            'ok': false,
            'error': 'Project and source title are required.',
          };
        }
        final src = workspace.addProjectSource(
          p,
          title: title,
          url: args['url']?.toString() ?? '',
          claim: args['claim']?.toString() ?? '',
          status: args['status'] == 'disputed' ? 'disputed' : 'unverified',
          note: args['note']?.toString() ?? '',
        );
        workspace.save();
        return {'ok': true, 'source': src};

      case 'ca_get_shots':
        final p = resolveProjectArg();
        if (p == null || !canAccessProject(p['id'].toString())) {
          return {'ok': false, 'error': 'Project not found or outside scope.'};
        }
        return {
          'ok': true,
          'project': p['name'],
          'shots': workspace.projectShots(p),
        };

      case 'ca_set_shots':
        final p = resolveProjectArg();
        final rawShots = args['shots'];
        if (p == null ||
            !canAccessProject(p['id'].toString()) ||
            rawShots is! List) {
          return {'ok': false, 'error': 'Project and shots[] are required.'};
        }
        final parsed = <Data>[];
        for (int i = 0; i < rawShots.length; i++) {
          final item = rawShots[i];
          if (item is! Map) return {'ok': false, 'error': 'Check scene ${i + 1}.'};
          final seconds = item['durationSec'] ?? 5;
          if (seconds is! num || !seconds.isFinite || seconds < 1 / 30 || seconds > 3600) {
            return {'ok': false, 'error': 'Scene ${i + 1} needs a duration of one frame to one hour.'};
          }
          parsed.add({
            'id': id(),
            'order': i + 1,
            'durationSec': seconds,
            'visual': clean(item['visual']?.toString() ?? ''),
            'narration': clean(item['narration']?.toString() ?? ''),
            'caption': clean(item['caption']?.toString() ?? ''),
            'assetStatus':
                const [
                  'ready',
                  'needed',
                  'optional',
                ].contains(item['assetStatus']?.toString())
                ? item['assetStatus'].toString()
                : 'needed',
          });
        }
        if (parsed.isEmpty) {
          return {'ok': false, 'error': 'At least one valid shot is required.'};
        }
        workspace.replaceProjectShots(
          p,
          parsed,
          by: isGlobalManager
              ? 'Creator manager'
              : roles[callerRoleIdx % roles.length],
        );
        workspace.save();
        return {'ok': true, 'shotsCount': parsed.length, 'shots': parsed};

      case 'ca_add_experiment':
        final ch = args['channel']?.toString() ?? 'YouTube';
        final exp = clean(args['experiment']?.toString() ?? '');
        if (!channels.contains(ch) || exp.isEmpty) {
          return {
            'ok': false,
            'error': 'Valid channel and experiment text required.',
          };
        }
        final rec = workspace.addExperiment(
          channel: ch,
          observation: clean(args['observation']?.toString() ?? ''),
          hypothesis: clean(args['hypothesis']?.toString() ?? ''),
          experiment: exp,
          successSignal: args['successSignal']?.toString() ?? '',
        );
        workspace.save();
        return {'ok': true, 'experiment': rec};

      // --- Producer, Editor & Designer Media Tools ---
      case 'ca_tts_generate':
        if (workspace.containsProtectedContent(
          args['text']?.toString() ?? '',
        )) {
          return {
            'ok': false,
            'error': 'Remove private details before generating speech.',
          };
        }
        final p = resolveProjectArg();
        final voice = workspace.data['voice'] is Map
            ? Map<String, dynamic>.from(workspace.data['voice'] as Map)
            : <String, dynamic>{};
        final elevenLabsConfigured =
            this.toolkit.elevenLabsKey?.call()?.trim().isNotEmpty == true;
        final ttsArgs = <String, dynamic>{
          ...args,
          if (elevenLabsConfigured && voice['voiceId'] is String)
            'elVoiceId': voice['voiceId'],
          if (elevenLabsConfigured && voice['voiceName'] is String)
            'elVoiceName': voice['voiceName'],
          if (elevenLabsConfigured)
            'elModel': voice['model'] ?? 'eleven_multilingual_v2',
        };
        final res = await toolkit.invoke(
          'tts_generate',
          ttsArgs,
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: const Duration(seconds: 75),
        );
        if (res['engine'] == 'elevenlabs') {
          res['voice'] = voice['voiceName'] ?? res['voice'];
        }
        if (!goalJob && res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 4,
            kind: 'audio',
            title: 'Voiceover (${res["durationSec"] ?? "?"}s)',
            path: res['path'].toString(),
            summary: res['engine'] == 'elevenlabs'
                ? 'ElevenLabs · ${res["voice"] ?? "voice"}'
                : '${res["engine"] ?? "Speech"} · ${res["voice"] ?? "default voice"}',
          );
          workspace.save();
        }
        return _auditAndReturn(
          inferredAgentId,
          p?['id']?.toString() ?? scopedProjectId,
          tool,
          res,
        );

      case 'ca_transcribe_audio':
        final path = args['path']?.toString() ?? '';
        if (!_isAllowedMediaPath(path)) {
          return {
            'ok': false,
            'error': 'Provide an existing local audio/video file.',
          };
        }
        final p = resolveProjectArg();
        final res = await toolkit.invoke(
          'transcribe_audio',
          args,
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: const Duration(seconds: 150),
        );
        if (!goalJob &&
            res['ok'] == true &&
            p != null &&
            res['srtPath'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 5,
            kind: 'captions',
            title: 'SRT Captions (${res["language"] ?? "auto"})',
            path: res['srtPath'].toString(),
            summary: 'faster-whisper local transcription',
          );
          workspace.save();
        }
        return _auditAndReturn(
          inferredAgentId,
          p?['id']?.toString() ?? scopedProjectId,
          tool,
          res,
        );

      case 'ca_visuals':
        return VisualTool(
          workspace,
          this.toolkit,
          scopedProjectId ?? (requestedId.isEmpty ? null : requestedId),
          grant.itemId,
          () => _gate(tool, args, caller, grant: grant).refusal == null,
        ).run(args);
      case 'ca_timeline':
        final itemId = args['itemId'] as String;
        final targetProjectId = requestedId.isEmpty
            ? (scopedProjectId ?? '')
            : requestedId;
        bool active() {
          final item = workspace.contentItem(itemId);
          final project = targetProjectId.isEmpty
              ? null
              : workspace.find(targetProjectId);
          final allowedCaller = who.isManager
              ? project != null && project['closed'] != true
              : who.agentId == 'project-manager' &&
                  scopedProjectId != null &&
                  targetProjectId == scopedProjectId;
          return allowedCaller &&
              item != null &&
              item.workspaceId == targetProjectId &&
              !item.archived &&
              (grant.itemId == null || grant.itemId == itemId) &&
              _gate(tool, args, caller, grant: grant).refusal == null;
        }
        if (!active()) return {'ok': false, 'error': 'Choose the active item in this project.'};
        if (args['action'] == 'read') {
          try {
            final store = TimelineStore(toolkit.outputDirFor(targetProjectId));
            final t = store.load(itemId);
            return {
              'ok': true, 'version': t?.version, 'pinned': store.pinned(itemId),
              if (t != null) ...{
                'frames': t.frames, 'rate': t.rate, 'variants': t.variants.keys.toList(),
                'assets': [for (final a in t.assets) a.id],
                'clips': [for (final c in t.clips) {'id': c.id, 'trackId': c.trackId, 'assetId': c.assetId, 'start': c.start, 'end': c.end}],
                'captions': [for (final c in t.captions) {'id': c.id, 'start': c.start, 'end': c.end}],
              },
            };
          } catch (_) {
            return {'ok': false, 'error': 'Check this item’s saved version.'};
          }
        }
        if (onTimeline == null) return {'ok': false, 'error': 'Open this item in the editor.'};
        final timelineArgs = requestedId.isEmpty
            ? {...args, 'projectId': targetProjectId}
            : args;
        return onTimeline!(who.thread, timelineArgs, active);
      case 'ca_analyze_footage':
        final itemId = args['itemId'] as String;
        final targetProjectId = requestedId.isEmpty
            ? (scopedProjectId ?? '')
            : requestedId;
        bool activeItem() {
          final item = workspace.contentItem(itemId);
          final project = targetProjectId.isEmpty
              ? null
              : workspace.find(targetProjectId);
          final allowedCaller = who.isManager
              ? project != null && project['closed'] != true
              : scopedProjectId != null && targetProjectId == scopedProjectId;
          return allowedCaller &&
              item != null &&
              item.workspaceId == targetProjectId &&
              !item.archived &&
              (grant.itemId == null || grant.itemId == itemId);
        }
        if (!activeItem()) {
          return {'ok': false, 'error': 'Use an active item in the current project.'};
        }
        try {
          return await _footage.run(
            args,
            projectId: targetProjectId,
            itemId: itemId,
            restrictToItem: goalJob,
            checkScope: () {
              if (!activeItem() || _gate(tool, args, caller, grant: grant).refusal != null) {
                throw const FootageAnalysisStopped();
              }
            },
          );
        } on FootageAnalysisStopped {
          return {'ok': false, 'stop': true, 'error': 'Footage analysis stopped; the active scope changed.'};
        } on ArgumentError catch (error) {
          return {'ok': false, 'error': error.message};
        } on StateError catch (error) {
          return {'ok': false, 'error': error.message};
        } on FileSystemException {
          return {'ok': false, 'error': 'Could not read the project files or write the edit plan.'};
        }
      case 'ca_media_probe':
        final path = args['path']?.toString() ?? '';
        if (!_isAllowedMediaPath(path)) {
          return {
            'ok': false,
            'error': 'Provide an existing local media file.',
          };
        }
        return await toolkit.invoke(
          'media_probe',
          args,
          projectId: scopedProjectId,
          timeout: const Duration(seconds: 30),
        );

      case 'ca_extract_frames':
        final path = args['path']?.toString() ?? '';
        if (!_isAllowedMediaPath(path)) {
          return {
            'ok': false,
            'error': 'Provide an existing local video file.',
          };
        }
        final p = resolveProjectArg();
        final res = await toolkit.invoke(
          'extract_frames',
          args,
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: const Duration(seconds: 60),
        );
        if (res['ok'] == true &&
            p != null &&
            res['frames'] is List &&
            (res['frames'] as List).isNotEmpty) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 5,
            kind: 'frames',
            title: '${(res["frames"] as List).length} review keyframes',
            path: ((res['frames'] as List).first as Map)['path']?.toString(),
            summary: 'FFmpeg extracted frames',
          );
          workspace.save();
        }
        return _auditAndReturn(
          inferredAgentId,
          p?['id']?.toString() ?? scopedProjectId,
          tool,
          res,
        );

      case 'ca_generate_cover':
        final p = resolveProjectArg();
        final res = await toolkit.invoke(
          'generate_cover',
          args,
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: const Duration(seconds: 40),
        );
        if (!goalJob && res['ok'] == true && p != null && res['path'] != null) {
          workspace.addProjectCover(
            p,
            title: args['title']?.toString() ?? 'Cover',
            hook:
                args['subtitle']?.toString() ??
                '${args["palette"] ?? "twilight"} cover',
            path: res['path'].toString(),
          );
          workspace.save();
        }
        return _auditAndReturn(
          inferredAgentId,
          p?['id']?.toString() ?? scopedProjectId,
          tool,
          res,
        );

      case 'ca_render_hyperframes':
        final p = resolveProjectArg();
        final shots =
            (args['shots'] is List && (args['shots'] as List).isNotEmpty)
            ? args['shots']
            : (p != null ? workspace.projectShots(p) : const []);
        if ((shots as List).isEmpty) {
          return {
            'ok': false,
            'error': 'No shots found. Add scene notes with visuals, timing, and narration.',
          };
        }
        final renderArgs = {
          ...args,
          'title': args['title'] ?? p?['name'] ?? 'Creator Short',
          'shots': shots,
        };
        final res = await toolkit.invoke(
          'render_hyperframes',
          renderArgs,
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: Duration(seconds: 420 + shots.whereType<Map>().fold<int>(
            0, (sum, shot) => sum + 8 * ((shot['durationSec'] as num?) ?? 4).ceil(),
          ).clamp(0, 14400).toInt()),
        );
        if (!goalJob && res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 5,
            kind: 'video',
            title: 'HyperFrames ${res["width"]}×${res["height"]} (${res["durationSec"]}s)',
            path: res['path'].toString(),
            summary: res['hasAudio'] == true
                ? 'With voiceover audio'
                : 'Visual cut (no narration audio attached)',
          );
          workspace.save();
        }
        return _auditAndReturn(
          inferredAgentId,
          p?['id']?.toString() ?? scopedProjectId,
          tool,
          res,
        );

      case 'ca_scaffold_remotion':
        final p = resolveProjectArg();
        final shots = p != null ? workspace.projectShots(p) : const [];
        final res = await toolkit.invoke(
          'scaffold_remotion',
          {
            'title': args['title'] ?? p?['name'] ?? 'Creator Short',
            'shots': shots,
          },
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: const Duration(seconds: 30),
        );
        if (res['ok'] == true && p != null && res['projectDir'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 5,
            kind: 'remotion',
            title: 'Remotion React project',
            path: res['projectDir'].toString(),
            summary: 'Editable React/Remotion source (${res["totalSeconds"]}s)',
          );
          workspace.save();
        }
        return _auditAndReturn(
          inferredAgentId,
          p?['id']?.toString() ?? scopedProjectId,
          tool,
          res,
        );

      case 'ca_assemble_timeline':
        final p = resolveProjectArg();
        final shots = p != null ? workspace.projectShots(p) : const [];
        final scenes =
            (args['scenes'] as List?) ??
            [
              for (final s in shots)
                {
                  'path': s['assetPath'] ?? s['path'],
                  'durationSec': s['durationSec'] ?? 4,
                },
            ];
        final res = await toolkit.invoke(
          'assemble_timeline',
          {
            'scenes': scenes,
            for (final field in ['width', 'height', 'fit', 'includeClipAudio'])
              if (args.containsKey(field)) field: args[field],
            'audioPath': args['audioPath'],
            'srtPath': args['srtPath'],
          },
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: Duration(seconds: 180 + scenes.whereType<Map>().fold<int>(
            0, (sum, scene) => sum + 8 * ((scene['durationSec'] as num?) ?? 4).ceil(),
          ).clamp(0, 14400).toInt()),
        );
        if (!goalJob && res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 5,
            kind: 'video',
            title: 'Assembled cut',
            path: res['path'].toString(),
            summary: res['ready'] == true
                ? '${res['width']}×${res['height']} with audio and captions'
                : 'Timeline assembled; quality gate still open',
          );
          workspace.save();
        }
        return _auditAndReturn(
          inferredAgentId,
          p?['id']?.toString() ?? scopedProjectId,
          tool,
          res,
        );

      // --- 0.13.0 Per-Project, Per-Agent Persistent Native Browser Tools ---
      case 'ca_computer_observe':
      case 'ca_computer_act':
        if (caller['agentId'] != inferredAgentId ||
            allowDesktop?.call(callerThread) != true ||
            requestedId.isNotEmpty) {
          return _auditAndReturn(
            inferredAgentId,
            scopedProjectId,
            tool,
            ComputerUse.blocked(
              'Computer use needs a direct owner request in the current thread.',
            ),
          );
        }
        final owner = scopedProjectId == null
            ? 'Main Chat'
            : '$inferredAgentId · project $scopedProjectId';
        final res = await computer.execute(
          callerThread,
          owner,
          tool,
          args,
          privateText: workspace.containsProtectedContent,
        );
        return _auditAndReturn(inferredAgentId, scopedProjectId, tool, res);

      case 'ca_browser_open':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId ?? 'home';
        final outDir = toolkit.outputDirFor(pid).path;
        final res = await browser.call(
          browserRequest({
            'action': 'open',
            'projectId': pid,
            'role': inferredAgentId,
            'url': args['url']?.toString() ?? '',
            'newTab': args['newTab'] == true,
            'fromAgent': true,
            'outputDir': outDir,
          }),
        );
        return _auditAndReturn(
          inferredAgentId,
          pid == 'home' ? null : pid,
          tool,
          browserResult(res, pid),
        );

      case 'ca_browser_snapshot':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId ?? 'home';
        final outDir = toolkit.outputDirFor(pid).path;
        final res = await browser.call(
          browserRequest({
            'action': 'snapshot',
            'projectId': pid,
            'role': inferredAgentId,
            if ((args['url']?.toString() ?? '').trim().isNotEmpty)
              'url': args['url'].toString().trim(),
            'screenshot': args['screenshot'] != false,
            'includeBase64': false,
            'fromAgent': true,
            'outputDir': outDir,
          }),
        );
        if (res['ok'] == true &&
            p != null &&
            res['path'] != null &&
            args['saveArtifact'] != false) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: callerRoleIdx,
            kind: 'snapshot',
            title:
                'Snapshot · ${clip(res["title"]?.toString() ?? res["url"]?.toString() ?? "Page", 42)}',
            path: res['path'].toString(),
            summary:
                res['url']?.toString() ?? 'Isolated agent browser snapshot',
          );
          workspace.save();
        }
        return _auditAndReturn(
          inferredAgentId,
          pid == 'home' ? null : pid,
          tool,
          browserResult(res, pid),
        );

      case 'ca_browser_act':
        const allowedAgentActions = {
          'click',
          'type',
          'press',
          'select',
          'hover',
          'scroll',
          'back',
          'forward',
          'reload',
          'wait',
          'new_tab',
          'switch_tab',
          'close_tab',
        };
        final requestedAction = (args['action']?.toString() ?? '')
            .trim()
            .toLowerCase();
        if (!allowedAgentActions.contains(requestedAction)) {
          return _auditAndReturn(inferredAgentId, scopedProjectId, tool, {
            'ok': false,
            'error':
                'Browser action "$requestedAction" is not allowed for agents.',
          });
        }
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId ?? 'home';
        final outDir = toolkit.outputDirFor(pid).path;
        final res = await browser.call(
          browserRequest({
            ...args,
            'action': requestedAction,
            'projectId': pid,
            'role': inferredAgentId,
            'fromAgent': true,
            'outputDir': outDir,
          }),
        );
        return _auditAndReturn(
          inferredAgentId,
          pid == 'home' ? null : pid,
          tool,
          browserResult(res, pid),
        );

      case 'ca_browser_tabs':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId ?? 'home';
        final res = await browser.call(
          browserRequest({
            'action': 'tabs',
            'projectId': pid,
            'role': inferredAgentId,
            'fromAgent': true,
          }),
          allowLazyStart: false,
        );
        return _auditAndReturn(
          inferredAgentId,
          pid == 'home' ? null : pid,
          tool,
          browserResult(res, pid),
        );

      case 'ca_sign_in_request':
        final site = args['site']?.toString() ?? '';
        final name = signInSites[site];
        if (name == null) return {'ok': false, 'error': 'Unknown site.'};
        if (accountBroker != null) {
          if (!accountBroker!.localRecordsOnly) {
            if (_accountGrant(who, AccountOperation.read, provider: site) ==
                null) {
              return _accountDenied;
            }
            return {
              'ok': false,
              'needsUser': true,
              'error': 'Verify or renew the platform connection in Accounts. Browser sign-in does not authorize this operation.',
            };
          }
          // `_localBroker` only guards saved local channel totals, not live
          // browser sign-ins. Fail closed for non-managers and remote/delegated
          // actors, and inspect only boolean `signIns` state without waking the
          // browser daemon or exposing cookies/tokens.
          if ((who.agentId != 'creator-manager' &&
                  who.agentId != 'project-manager') ||
              (accountActor?.call(who.thread) ??
                      AccountActor.workspaceManager) !=
                  AccountActor.workspaceManager) {
            return _accountDenied;
          }
          final pid = scopedProjectId ?? 'home';
          final target = {'projectId': pid, 'role': inferredAgentId};
          final signInKey = this.browser.shared
              ? 'shared/$site'
              : '$pid/$inferredAgentId/$site';
          final saved =
              (workspace.data['signIns'] as Map?)?[signInKey] == true;
          final Map<String, dynamic> res = saved
              ? {
                  'ok': true,
                  'signedIn': true,
                  'message':
                      'The creator already has a saved $name sign-in in Creator Agent\'s browser.',
                }
              : {
                  'ok': true,
                  'signedIn': false,
                  'needsUser': true,
                  'chatSignIn': true,
                  'signIn': {...target, 'site': site},
                  'message':
                      'A "Sign in to $name" button is now under your reply. Tell the creator in one short sentence to press it and sign in to the account they want. Do not ask for a password or code, and do not say they are signed in.',
                };
          return _auditAndReturn(inferredAgentId, scopedProjectId, tool, res);
        }
        final pid = scopedProjectId ?? 'home';
        final target = {'projectId': pid, 'role': inferredAgentId};
        final check = await browser.call({
          ...target,
          'action': 'signed_in',
          'site': site,
          'fromAgent': true,
        });
        final Map<String, dynamic> res = check['ok'] != true
            ? check
            : check['signedIn'] == true
            ? {
                'ok': true,
                'signedIn': true,
                'message':
                    'The creator is already signed in to $name in your browser. Continue with the work.',
              }
            : {
                'ok': true,
                'signedIn': false,
                'needsUser': true,
                'signIn': {...target, 'site': site},
                'message':
                    'A "Sign in to $name" button is now under your reply. Tell the creator in one short sentence to press it and sign in to the account they want. Do not ask for a password or code, and do not say they are signed in.',
              };
        return _auditAndReturn(inferredAgentId, scopedProjectId, tool, res);

      case 'ca_media_search':
        return _auditAndReturn(
          inferredAgentId,
          scopedProjectId,
          tool,
          await toolkit.invoke(
            'media_search',
            args,
            projectId: scopedProjectId,
            timeout: const Duration(seconds: 30),
          ),
        );

      case 'ca_download_asset':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId;
        final res = await toolkit.invoke(
          'download_asset',
          args,
          projectId: pid,
          timeout: const Duration(seconds: 45),
        );
        if (res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: callerRoleIdx,
            kind: 'asset',
            title: clip(args['fileName']?.toString() ?? 'Downloaded asset', 42),
            path: res['path'].toString(),
            summary: res['sourceUrl']?.toString() ?? 'Public asset download',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, pid, tool, res);

      case 'ca_list_shared_folder':
      case 'ca_copy_shared_file':
        final owner = args['projectId'] == null && scopedProjectId != null
            ? workspace.find(scopedProjectId)
            : resolveProjectArg();
        if (owner == null) {
          return {
            'ok': false,
            'error': 'Name the project whose shared folder to use.',
          };
        }
        if (!canAccessProject('${owner['id']}')) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final shared = SharedFolder(workspace, dataDir: toolkit.dataDir);
        final res = tool == 'ca_list_shared_folder'
            ? shared.list(owner, '${args['folder'] ?? ''}')
            : await shared.copy(
                owner,
                '${args['file']}',
                toolkit.outputDirFor('${owner['id']}'),
              );
        if (_gate(tool, args, caller, grant: grant).refusal case final no?) {
          return {...no, 'stop': true, 'lateResultDiscarded': true};
        }
        return _auditAndReturn(inferredAgentId, '${owner['id']}', tool, res);

      case 'ca_list_project_files':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        return await toolkit.invoke(
          'list_project_files',
          args,
          projectId: pid,
          timeout: const Duration(seconds: 35),
        );

      case 'ca_read_project_file':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        return await toolkit.invoke(
          'read_project_file',
          args,
          projectId: pid,
          timeout: const Duration(seconds: 35),
        );

      case 'ca_write_project_file':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final res = await toolkit.invoke(
          'write_project_file',
          args,
          projectId: pid,
          timeout: const Duration(seconds: 35),
        );
        if (res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: callerRoleIdx,
            kind: 'file',
            title: clip(args['relativePath']?.toString() ?? 'Project file', 48),
            path: res['path'].toString(),
            summary:
                'Saved inside project output folder (${res["bytes"] ?? 0} bytes)',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, pid, tool, res);

      case 'ca_read_pdf':
        final pdfPath = args['path']?.toString() ?? '';
        if (pdfPath.trim().isEmpty ||
            !pdfPath.toLowerCase().endsWith('.pdf') ||
            !File(pdfPath).existsSync()) {
          return {'ok': false, 'error': 'Provide an existing local .pdf file.'};
        }
        return _auditAndReturn(
          inferredAgentId,
          scopedProjectId,
          tool,
          await toolkit.invoke(
            'read_pdf',
            args,
            projectId: scopedProjectId,
            timeout: const Duration(seconds: 40),
          ),
        );

      case 'ca_video_edit':
        final mediaPath = args['path']?.toString() ?? '';
        if (!_isAllowedMediaPath(mediaPath)) {
          return {
            'ok': false,
            'error': 'Provide an existing local video/audio file.',
          };
        }
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId;
        final res = await toolkit.invoke(
          'video_edit',
          args,
          projectId: pid,
          timeout: const Duration(seconds: 180),
        );
        if (res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 5,
            kind: 'video',
            title: 'FFmpeg ${args["operation"] ?? "edit"}',
            path: res['path'].toString(),
            summary: 'Edited video (${res["bytes"] ?? 0} bytes)',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, pid, tool, res);

      case 'ca_render_diagram':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId;
        final res = await toolkit.invoke(
          'render_diagram',
          args,
          projectId: pid,
          timeout: const Duration(seconds: 45),
        );
        if (res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: callerRoleIdx,
            kind: 'diagram',
            title: clip(args['title']?.toString() ?? 'Diagram', 46),
            path: res['path'].toString(),
            summary:
                '${res["width"] ?? 1280}x${res["height"] ?? 720} visual PNG',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, pid, tool, res);

      case 'ca_github_activity':
        return _auditAndReturn(
          inferredAgentId,
          scopedProjectId,
          tool,
          await toolkit.invoke(
            'github_activity',
            args,
            projectId: scopedProjectId,
            timeout: const Duration(seconds: 30),
          ),
        );

      default:
        return {'ok': false, 'error': 'Unknown tool: $tool'};
    }
  }

  Map<String, dynamic> _auditAndReturn(
    String actor,
    String? projectId,
    String tool,
    Map<String, dynamic> res,
  ) {
    workspace.recordAudit(
      actor: actor,
      projectId: projectId,
      action: tool,
      outcome: res['ok'] == true ? 'ok' : 'error',
      detail: res['ok'] == true
          ? null
          : clip(res['error']?.toString() ?? 'failed', 180),
    );
    return res;
  }

  static Map<String, dynamic> _normalizeRoleArgs(
    String tool,
    Map<String, dynamic> args,
  ) {
    if (tool != 'ca_delegate_to_role' && tool != 'ca_read_project_thread') {
      return args;
    }
    final raw = args['role'];
    if (raw is! String) return args;
    final idx = _resolveRoleIndex(raw);
    if (idx < 0 || roles[idx] == raw) return args;
    return {...args, 'role': roles[idx]};
  }

  static int _resolveRoleIndex(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return -1;
    final exact = roles.indexOf(trimmed);
    if (exact >= 0) return exact;
    final slug = trimmed.toLowerCase().replaceAll(RegExp(r'[\s_]+'), '-');
    final byId = roleAgentIds.indexOf(slug);
    if (byId >= 0) return byId;
    final lower = trimmed.toLowerCase();
    return roles.indexWhere((r) => r.toLowerCase() == lower);
  }

  static int _artifactRank(Data artifact) {
    final raw = artifact['path'];
    if (raw is! String || raw.trim().isEmpty) return 5;
    final path = raw.trim();
    final slash = path.lastIndexOf(RegExp(r'[/\\]'));
    final name = slash >= 0 ? path.substring(slash + 1) : path;
    final dot = name.lastIndexOf('.');
    final ext = dot > 0 ? name.substring(dot).toLowerCase() : '';
    if (WorkspaceSnapshot.videoExtensions.contains(ext)) return 0;
    if (WorkspaceSnapshot.audioExtensions.contains(ext)) return 1;
    if (isCoverOrThumbImage(path)) return 2;
    if (WorkspaceSnapshot.imageExtensions.contains(ext)) return 3;
    if (WorkspaceSnapshot.captionExtensions.contains(ext)) return 4;
    return 5;
  }

  static List<Data> _rankProjectArtifacts(
    Iterable<Data> items, {
    required String rootDir,
  }) {
    final ranked = <({Data item, int rank, int index})>[];
    var idx = 0;
    for (final a in items) {
      final path = a['path'];
      if (path is String && isSupportingMediaPath(path, rootDir: rootDir)) {
        continue;
      }
      ranked.add((item: a, rank: _artifactRank(a), index: idx++));
    }
    ranked.sort((a, b) {
      final cmp = a.rank.compareTo(b.rank);
      return cmp != 0 ? cmp : a.index.compareTo(b.index);
    });
    return ranked.map((e) => e.item).toList();
  }

  Map<String, dynamic> _projectSummary(Data p) {
    final pid = p['id']?.toString() ?? '';
    final activity = pid.isEmpty ? null : projectActivity?.call(pid);
    return {
      'id': p['id'],
      'name': p['name'],
      'kind': kinds[p['kind'] as int],
      'closed': p['closed'] == true,
      'progress': Workspace.progress(p),
      'status': Workspace.status(p),
      'itemId': workspace.itemForThread('$pid/0')?.id,
      'itemRevisionId': workspace
          .itemForThread('$pid/0')
          ?.currentRevisionId,
      'activity': ?activity,
    };
  }
}
