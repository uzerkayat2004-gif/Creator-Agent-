import 'dart:convert';

import '../data/workspace_contracts.dart';
import '../tools/tool_catalog.g.dart';

enum WorkspaceProfile {
  historyShorts,
  founderPresence,
  longVideo,
  reels,
  launchCampaign,
  researchReview,
  general,
  liveStream,
  sponsor,
}

enum WorkflowStage {
  intake,
  researchOnly,
  planning,
  production,
  review,
  insights,
  archived,
}

class CapabilityGrant {
  CapabilityGrant({
    required this.roleId,
    this.workspaceId,
    this.profile,
    this.stage,
    this.generation = 0,
    this.itemId,
    this.revisionId,
    Set<String>? tools,
    Set<String> retiredRoles = const {},
  }) : tools = Set.unmodifiable(
         tools ??
             (profile == null || stage == null
                 ? CapabilityPolicy.contractTools(roleId)
                 : CapabilityPolicy.allowedTools(
                     roleId: roleId,
                     profile: profile,
                     stage: stage,
                     retiredRoles: retiredRoles,
                   )),
       );

  final String roleId;
  final String? workspaceId;
  final WorkspaceProfile? profile;
  final WorkflowStage? stage;
  final int generation;
  final String? itemId;
  final String? revisionId;
  final Set<String> tools;
  bool get scoped => profile != null;

  String get stamp => jsonEncode([
    workspaceId,
    roleId,
    profile?.name,
    stage?.name,
    generation,
    itemId,
    revisionId,
    tools.toList(),
  ]);

  factory CapabilityGrant.forWorkspace({
    required String roleId,
    required WorkspacePolicy policy,
    ContentItem? item,
    bool archived = false,
    Set<String> retiredRoles = const {},
  }) => CapabilityGrant(
    roleId: roleId,
    workspaceId: policy.workspaceId,
    profile: CapabilityPolicy.profileFor(policy, item),
    stage: archived || item != null && item.workspaceId != policy.workspaceId
        ? WorkflowStage.archived
        : CapabilityPolicy.stageFor(item),
    generation: policy.policyVersion,
    itemId: item?.id,
    revisionId: item?.currentRevisionId,
    retiredRoles: retiredRoles,
  );
}

abstract final class CapabilityPolicy {
  /// A video item in a founder project needs the video tools of its own
  /// format; written items there keep the writing profile.
  static WorkspaceProfile profileFor(WorkspacePolicy policy, [ContentItem? item]) =>
      switch (policy.kind) {
        'Founder story' when item?.format == 'YouTube Short' =>
          WorkspaceProfile.general,
        'Founder story' when item?.format == 'Long video' =>
          WorkspaceProfile.longVideo,
        'YouTube Short' => WorkspaceProfile.historyShorts,
        'Reels / TikTok' => WorkspaceProfile.reels,
        'Long video' => WorkspaceProfile.longVideo,
        'Founder story' => WorkspaceProfile.founderPresence,
        'Channel review' => WorkspaceProfile.researchReview,
        'Live stream' => WorkspaceProfile.liveStream,
        'Daily content' => WorkspaceProfile.launchCampaign,
        final kind =>
          WorkspaceProfile.values.where((p) => p.name == kind).firstOrNull ??
              WorkspaceProfile.general,
      };

  static WorkflowStage stageFor(ContentItem? item) {
    if (item == null) return WorkflowStage.intake;
    if (item.archived || item.stage == 'archived') {
      return WorkflowStage.archived;
    }
    if (item.stopPoint == 'research_only' || item.stage == 'research_only') {
      return WorkflowStage.researchOnly;
    }
    if (item.stage == 'draft') return WorkflowStage.intake;
    final stage = WorkflowStage.values
        .where((s) => s.name == item.stage)
        .firstOrNull;
    if (item.stopPoint == 'outline_only' && stage == WorkflowStage.production) {
      return WorkflowStage.planning;
    }
    return stage ?? WorkflowStage.archived;
  }

  static Set<String> contractTools(String roleId) => {
    for (final tool in toolCatalog.values)
      if (tool.roles.contains(roleId)) tool.id,
  };

  static Set<String> closedProjectReadTools({
    required String roleId,
    Set<String> retiredRoles = const {},
  }) {
    if (retiredRoles.contains(roleId)) return {};
    final allowed = contractTools(roleId).intersection(_closedProjectReads);
    return roleId == 'researcher'
        ? allowed.intersection({'ca_list_tools'})
        : allowed;
  }

  static const _closedProjectReads = {
    'ca_list_tools',
    'ca_list_projects',
    'ca_find_project',
    'ca_list_tasks',
    'ca_read_project_thread',
    'ca_get_brief',
    'ca_list_recent_drafts',
    'ca_read_pdf',
  };

  static Set<String> allowedTools({
    required String roleId,
    required WorkspaceProfile profile,
    required WorkflowStage stage,
    Set<String> retiredRoles = const {},
  }) {
    if (retiredRoles.contains(roleId)) return {};
    final allowed = contractTools(roleId)
        .intersection(_profileTools(profile))
        .intersection(_stageTools(stage));
    if (roleId == 'project-manager' && stage != WorkflowStage.archived) {
      allowed.add('ca_delegate_to_role');
    }
    return roleId == 'researcher'
        ? allowed.intersection({
            ..._publicResearch,
            'ca_list_tools',
            'ca_propose_sources',
          })
        : allowed;
  }

  static const _lookup = {
    'ca_state_goal',
    'ca_list_tools',
    'ca_list_projects',
    'ca_find_project',
    'ca_list_tasks',
    'ca_read_project_thread',
    'ca_memory_search',
    'ca_get_brief',
    'ca_list_project_files',
    'ca_read_project_file',
    'ca_read_pdf',
  };
  static const _publicResearch = {
    'ca_web_search',
    'ca_web_fetch',
    'ca_youtube_search',
    'ca_youtube_channel',
    'ca_youtube_transcript',
    'ca_x_search',
    'ca_reddit_search',
    'ca_feed_fetch',
    'ca_social_search',
    'ca_social_post',
    'ca_social_comments',
    'ca_social_channel',
    'ca_social_channel_posts',
    'ca_social_transcript',
    'ca_media_search',
    'ca_github_activity',
  };
  static const _research = {
    ..._publicResearch,
    'ca_add_source',
    'ca_propose_sources',
  };
  static const _browser = {
    'ca_browser_open',
    'ca_browser_snapshot',
    'ca_browser_act',
    'ca_browser_tabs',
  };
  static const _tasks = {
    'ca_add_milestone',
    'ca_toggle_milestone',
    'ca_add_task',
    'ca_complete_task',
    'ca_reschedule_task',
    'ca_memory_save',
  };
  static const _drafts = {
    'ca_record_draft',
    'ca_revise_draft',
    'ca_list_recent_drafts',
  };
  static const _scenes = {'ca_get_shots', 'ca_set_shots'};
  static const _footage = 'ca_analyze_footage';
  static const _verify = {'ca_media_probe', 'ca_extract_frames', _footage};
  static const _media = {
    'ca_timeline',
    ..._verify,
    'ca_visuals',
    'ca_tts_generate',
    'ca_transcribe_audio',
    'ca_download_asset',
    'ca_assemble_timeline',
    'ca_video_edit',
    'ca_render_hyperframes',
    'ca_generate_cover',
    'ca_render_diagram',
    'ca_list_shared_folder',
    'ca_copy_shared_file',
    'ca_write_project_file',
  };
  static const _insights = {'ca_get_metrics', 'ca_add_experiment'};
  static const _account = {'ca_sign_in_request'};

  /// Reads that answer a creator's question at any point in the work.
  static final _questions = {
    ..._publicResearch.difference(const {'ca_media_search'}),
    'ca_get_metrics',
  };
  static const _reviews = {'ca_list_approvals', 'ca_request_approval'};
  static const _common = {
    ..._lookup,
    ..._research,
    ..._browser,
    ..._tasks,
    ..._account,
    ..._reviews,
  };

  static Set<String> _profileTools(
    WorkspaceProfile profile,
  ) => switch (profile) {
    WorkspaceProfile.historyShorts ||
    WorkspaceProfile.longVideo ||
    WorkspaceProfile.reels => {..._common, ..._scenes, ..._media, ..._insights},
    WorkspaceProfile.founderPresence => {..._common, ..._drafts, ..._insights, _footage, 'ca_visuals'},
    WorkspaceProfile.launchCampaign ||
    WorkspaceProfile.sponsor ||
    WorkspaceProfile.general => {
      ..._common,
      ..._drafts,
      ..._scenes,
      ..._media,
      ..._insights,
      'ca_create_project',
    },
    WorkspaceProfile.researchReview => {
      ..._lookup,
      ..._research,
      ..._browser,
      ..._tasks,
      ..._insights,
      ..._account,
    },
    WorkspaceProfile.liveStream => {
      ..._lookup,
      ..._research,
      ..._browser,
      ..._tasks,
      ..._scenes,
    },
  };

  static Set<String> _stageTools(WorkflowStage stage) => switch (stage) {
    WorkflowStage.intake => {
      ..._lookup,
      ..._questions,
      ..._tasks,
      ..._account,
      ..._browser,
      'ca_create_project',
    },
    WorkflowStage.researchOnly => {..._lookup, ..._research, ..._browser},
    WorkflowStage.planning => {
      'ca_visuals',
      'ca_timeline',
      ..._lookup,
      ..._questions,
      ..._research,
      ..._browser,
      ..._tasks,
      ..._scenes,
      ..._drafts,
      _footage,
      // Captions come from the recording being edited, on this device.
      'ca_transcribe_audio',
    },
    WorkflowStage.production => {
      ..._lookup,
      ..._questions,
      ..._tasks,
      ..._scenes,
      ..._drafts,
      ..._media,
    },
    WorkflowStage.review => {
      'ca_visuals',
      'ca_timeline',
      ..._lookup,
      ..._questions,
      ..._verify,
      ..._reviews,
      'ca_get_shots',
      'ca_list_recent_drafts',
    },
    WorkflowStage.insights => {
      ..._lookup,
      ..._research,
      ..._account,
      ..._insights,
    },
    WorkflowStage.archived => {},
  };
}
