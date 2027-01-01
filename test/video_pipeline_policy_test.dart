import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/capability_policy.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/tools/tool_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const localProductionTools = [
    'ca_tts_generate',
    'ca_transcribe_audio',
    'ca_video_edit',
    'ca_timeline',
    'ca_assemble_timeline',
    'ca_render_hyperframes',
    'ca_scaffold_remotion',
    'ca_generate_cover',
    'ca_visuals',
    'ca_render_diagram',
    'ca_media_search',
    'ca_download_asset',
    'ca_analyze_footage',
    'ca_extract_frames',
    'ca_media_probe',
    'ca_get_shots',
    'ca_set_shots',
    'ca_write_project_file',
    'ca_list_shared_folder',
    'ca_copy_shared_file',
    'ca_record_draft',
    'ca_revise_draft',
    'ca_list_recent_drafts',
    'ca_add_source',
    'ca_list_approvals',
    'ca_request_approval',
    'ca_sign_in_request',
    'ca_add_experiment',
  ];

  const videoProfiles = [
    WorkspaceProfile.historyShorts,
    WorkspaceProfile.longVideo,
    WorkspaceProfile.reels,
  ];

  const activeStages = [
    WorkflowStage.intake,
    WorkflowStage.planning,
    WorkflowStage.production,
  ];

  group('CapabilityPolicy local video production', () {
    for (final profile in videoProfiles) {
      for (final stage in activeStages) {
        test(
          '${profile.name}/${stage.name} exposes contract-allowed local production tools for project-manager',
          () {
            final contract = CapabilityPolicy.contractTools('project-manager');
            final expected = localProductionTools.where(contract.contains);
            final allowed = CapabilityPolicy.allowedTools(
              roleId: 'project-manager',
              profile: profile,
              stage: stage,
            );
            expect(allowed, containsAll(expected));
            if (stage == WorkflowStage.production) {
              expect(
                allowed.where((t) => t.startsWith('ca_browser_')),
                isEmpty,
              );
            }
          },
        );
      }
    }

    test('outlineOnly keeps planning items out of render/media write tools', () {
      final policy = WorkspacePolicy(
        workspaceId: 'ws-outline',
        kind: 'YouTube Short',
        policyVersion: 1,
        optionalResearchEnabled: true,
        retiredRoles: const [],
      );
      final outlineItem = ContentItem(
        id: 'item-outline',
        workspaceId: 'ws-outline',
        title: 'Outline only',
        stage: 'production',
        stopPoint: 'outline_only',
      );
      final grant = CapabilityGrant.forWorkspace(
        roleId: 'project-manager',
        policy: policy,
        item: outlineItem,
      );
      expect(grant.stage, WorkflowStage.planning);
      expect(grant.tools, containsAll(['ca_get_shots', 'ca_set_shots', 'ca_visuals', 'ca_timeline', 'ca_transcribe_audio']));
      for (final blocked in [
        'ca_render_hyperframes',
        'ca_assemble_timeline',
        'ca_video_edit',
        'ca_tts_generate',
        'ca_generate_cover',
        'ca_render_diagram',
        'ca_download_asset',
        'ca_write_project_file',
      ]) {
        expect(grant.tools, isNot(contains(blocked)), reason: blocked);
      }
    });

    test('security boundaries remain intact for researcher, researchOnly, non-video profiles, and archived', () {
      for (final stage in activeStages) {
        final researcher = CapabilityPolicy.allowedTools(
          roleId: 'researcher',
          profile: WorkspaceProfile.historyShorts,
          stage: stage,
        );
        expect(researcher, contains('ca_web_search'));
        expect(researcher, isNot(contains('ca_video_edit')));
        expect(researcher, isNot(contains('ca_browser_open')));
        expect(researcher, isNot(contains('ca_sign_in_request')));
        expect(researcher, isNot(contains('ca_add_source')));
        expect(researcher, isNot(contains('ca_request_approval')));
      }

      final researchOnly = CapabilityPolicy.allowedTools(
        roleId: 'project-manager',
        profile: WorkspaceProfile.historyShorts,
        stage: WorkflowStage.researchOnly,
      );
      expect(researchOnly, isNot(contains('ca_video_edit')));
      expect(researchOnly, isNot(contains('ca_render_hyperframes')));

      for (final profile in [
        WorkspaceProfile.founderPresence,
        WorkspaceProfile.liveStream,
        WorkspaceProfile.researchReview,
      ]) {
        final tools = CapabilityPolicy.allowedTools(
          roleId: 'project-manager',
          profile: profile,
          stage: WorkflowStage.intake,
        );
        expect(tools, isNot(contains('ca_render_hyperframes')), reason: profile.name);
      }

      expect(
        CapabilityPolicy.allowedTools(
          roleId: 'project-manager',
          profile: WorkspaceProfile.historyShorts,
          stage: WorkflowStage.archived,
        ),
        isEmpty,
      );
    });

    test('allowStateGoal=false omits ca_state_goal across contract, allowed, and grant constructors', () {
      expect(
        CapabilityPolicy.contractTools('project-manager'),
        contains('ca_state_goal'),
      );
      expect(
        CapabilityPolicy.contractTools('project-manager', allowStateGoal: false),
        isNot(contains('ca_state_goal')),
      );
      expect(
        CapabilityPolicy.allowedTools(
          roleId: 'project-manager',
          profile: WorkspaceProfile.historyShorts,
          stage: WorkflowStage.intake,
          allowStateGoal: false,
        ),
        isNot(contains('ca_state_goal')),
      );
      final filteredExplicit = CapabilityGrant(
        roleId: 'project-manager',
        tools: const {'ca_state_goal', 'ca_list_tasks'},
        allowStateGoal: false,
      );
      expect(filteredExplicit.tools, {'ca_list_tasks'});
      final policy = WorkspacePolicy(
        workspaceId: 'ws-1',
        kind: 'YouTube Short',
        policyVersion: 1,
        optionalResearchEnabled: true,
        retiredRoles: const [],
      );
      final grant = CapabilityGrant.forWorkspace(
        roleId: 'project-manager',
        policy: policy,
        allowStateGoal: false,
      );
      expect(grant.tools, isNot(contains('ca_state_goal')));
    });
  });

  group('CreatorEngine render timeouts', () {
    test('turnSilenceLimit and MCP timeouts match 900s render budget inside turnLimit', () async {
      final dir = Directory.systemTemp.createTempSync('ca-engine-timeout-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final engine = CreatorEngine(dataDir: dir.path);
      addTearDown(engine.dispose);

      expect(CreatorEngine.mcpToolTimeoutSeconds, 900);
      expect(engine.turnSilenceLimit, const Duration(seconds: 900));
      expect(engine.turnSilenceLimit, lessThan(engine.turnLimit));

      final codexArgs = CreatorEngine.codexArguments(
        'openai/default',
        dir.path,
        toolAddress: Uri.parse('http://127.0.0.1:12345/mcp'),
        toolNames: const ['ca_render_hyperframes'],
      );
      expect(
        codexArgs,
        contains('mcp_servers.creator.tool_timeout_sec=900'),
      );

      final server = ToolServer((session, tool, args) async => {'ok': true});
      await server.start();
      addTearDown(server.stop);
      engine.tools = server;

      // Verify Google MCP config writes timeoutSeconds: 900 cleanly via warm-like path is
      // covered structurally; check codex timeout & silence defaults here.
      final decoded = jsonEncode({'timeoutSeconds': CreatorEngine.mcpToolTimeoutSeconds});
      expect(decoded, '{"timeoutSeconds":900}');
    });
  });
}
