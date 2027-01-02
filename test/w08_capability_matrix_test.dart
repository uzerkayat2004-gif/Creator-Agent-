import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/capability_policy.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:creator_agent/tools/tool_catalog.g.dart';
import 'package:creator_agent/tools/tool_server.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

class _Toolkit extends CreatorToolkit {
  _Toolkit(String path) : super(dataDir: path);
  final calls = <String>[];

  @override
  Future<Map<String, dynamic>> probeCapabilities({bool force = false}) async =>
      {};

  @override
  Future<Map<String, dynamic>> invoke(
    String command,
    Map<String, dynamic> args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    calls.add(command);
    return {'ok': true};
  }
}

void main() {
  const profiles = {
    WorkspaceProfile.historyShorts: 'YouTube Short',
    WorkspaceProfile.founderPresence: 'Founder story',
    WorkspaceProfile.researchReview: 'Channel review',
    WorkspaceProfile.liveStream: 'Live stream',
    WorkspaceProfile.general: 'General',
  };
  const stages = [
    WorkflowStage.researchOnly,
    WorkflowStage.planning,
    WorkflowStage.production,
    WorkflowStage.review,
  ];
  late Directory root;
  late Workspace ws;
  late Data project;
  late ContentItem item;
  late _Toolkit toolkit;
  late CreatorBridgeServer bridge;
  late ToolServer server;
  late String pid;

  setUp(() async {
    root = (Directory(
      'build',
    )..createSync(recursive: true)).createTempSync('w08-');
    ws = Workspace(sqlite3.openInMemory());
    project = ws.create('Roads', 'Private test only', 0);
    pid = project['id'] as String;
    project['team'] = [for (final (index, _) in roleAgentIds.indexed) index];
    item = ContentItem(
      id: 'item-A',
      workspaceId: pid,
      title: 'Roads',
      stage: 'researchOnly',
    );
    toolkit = _Toolkit(root.absolute.path);
    bridge = CreatorBridgeServer(
      workspace: ws,
      toolkit: toolkit,
      dataDir: root.absolute.path,
      assignmentItem: (_) => item,
    );
    server = ToolServer(
      (session, tool, args) =>
          bridge.dispatch(tool, args, {'sessionKey': session}),
      resolveGrant: bridge.capabilityGrant,
    );
    await server.start();
  });
  tearDown(() async {
    await server.stop();
    ws.dispose();
    root.deleteSync(recursive: true);
  });

  void policy(String kind, {int generation = 1, List<int> retired = const []}) {
    project['policy'] = WorkspacePolicy(
      workspaceId: pid,
      kind: kind,
      policyVersion: generation,
      optionalResearchEnabled: true,
      retiredRoles: retired,
    ).toJson();
  }

  String session(String role) => ws.sessionKeyFor(
    role == 'creator-manager' ? 'home' : '$pid/${roleAgentIds.indexOf(role)}',
  );

  Future<(int, dynamic)> request(
    String token,
    String method, [
    Map? params,
  ]) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(server.address!);
      req.headers.set('authorization', 'Bearer $token');
      req.write(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'method': method,
          'params': ?params,
        }),
      );
      final result = await req.close();
      final raw = await utf8.decodeStream(result);
      return (result.statusCode, raw.isEmpty ? null : jsonDecode(raw));
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> direct(
    String role,
    String tool,
    Map<String, dynamic> args, {
    CapabilityGrant? grant,
  }) => bridge.dispatch(tool, args, {
    'sessionKey': session(role),
    'agentId': role,
  }, grant: grant);

  for (final MapEntry(key: profile, value: kind) in profiles.entries) {
    for (final stage in stages) {
      test(
        '${profile.name}/${stage.name}: both discovery paths and 560 direct dispatches agree',
        () async {
          policy(kind);
          item = item.copyWith(stage: stage.name);
          expect(toolCatalog.length, 70);
          var pairs = 0;
          for (final role in ['creator-manager', ...roleAgentIds]) {
            final roleIndex = roleAgentIds.indexOf(role);
            final expected = roleIndex >= 2
                ? <String>{}
                : CapabilityPolicy.allowedTools(
                    roleId: role,
                    profile: profile,
                    stage: role == 'researcher'
                        ? WorkflowStage.researchOnly
                        : stage,
                  );
            final (status, listed) = await request(
              server.open(session(role), role),
              'tools/list',
            );
            expect(status, 200);
            expect(
              (listed['result']['tools'] as List).map((t) => t['name']).toSet(),
              expected,
              reason: role,
            );
            final ready = await direct(role, 'ca_list_tools', {});
            if (roleIndex >= 2) {
              expect(
                ready['error'],
                contains('does not have permission'),
                reason: role,
              );
            } else {
              expect(
                (ready['allowedTools'] as List).toSet(),
                expected,
                reason: role,
              );
            }
            for (final tool in toolCatalog.values) {
              pairs++;
              const invalid = {'notAnArgument': true};
              final result = await direct(role, tool.id, invalid);
              expect(result['ok'], isFalse);
              expect(
                result['error'],
                expected.contains(tool.id)
                    ? tool.problem(invalid)
                    : contains('does not have permission'),
                reason: '$role ${tool.id}',
              );
            }
          }
          expect(pairs, 560);
          expect(toolkit.calls, isEmpty);
        },
      );
    }
  }

  test('retired threads cannot list, probe, or execute even if still present in team', () async {
    policy('YouTube Short', retired: [2, 3, 4, 5, 6]);
    for (final role in roleAgentIds.skip(2)) {
      final (status, listed) = await request(
        server.open(session(role), role),
        'tools/list',
      );
      expect(status, 200);
      expect(listed['result']['tools'], isEmpty);
      for (final tool in toolCatalog.keys) {
        expect(
          (await direct(role, tool, {}))['error'],
          contains('does not have permission'),
          reason: '$role $tool',
        );
      }
    }
    expect(toolkit.calls, isEmpty);
  });

  test('research stop point, public researcher, and non-video profiles deny production', () async {
    const manager = 'project-manager';
    policy('YouTube Short');
    item = item.copyWith(stage: 'production', stopPoint: 'research_only');
    for (final tool in [
      'ca_assemble_timeline',
      'ca_tts_generate',
      'ca_generate_cover',
      'ca_video_edit',
    ]) {
      expect(
        (await direct(manager, tool, {}))['error'],
        contains('does not have permission'),
      );
    }
    expect(
      (await direct('researcher', 'ca_web_search', {
        'query': 'ancient roads',
      }))['ok'],
      isTrue,
    );
    for (final tool in [
      'ca_sign_in_request',
      'ca_browser_open',
      'ca_browser_act',
      'ca_set_shots',
      'ca_video_edit',
    ]) {
      expect(
        (await direct('researcher', tool, {}))['error'],
        contains('does not have permission'),
      );
    }
    item = item.copyWith(stopPoint: 'private_review');
    for (final kind in ['Founder story', 'Live stream']) {
      policy(kind);
      expect(
        (await direct(manager, 'ca_render_hyperframes', {}))['error'],
        contains('does not have permission'),
      );
    }
    expect(toolkit.calls, ['web_search']);
  });

  test(
    'stage, profile, and policy version changes invalidate old grants and keys',
    () async {
      const role = 'project-manager';
      policy('YouTube Short');
      for (final change in <void Function()>[
        () => item = item.copyWith(stage: 'planning'),
        () => policy('General'),
        () => policy('General', generation: 2),
      ]) {
        final id = session(role);
        final old = bridge.capabilityGrant(id, role)!;
        final key = server.open(id, role);
        expect((await request(key, 'tools/list')).$1, 200);
        change();
        final (status, _) = await request(key, 'tools/call', {
          'name': 'ca_web_search',
          'arguments': {'query': 'roads'},
        });
        expect(status, 401);
        expect(
          (await direct(role, 'ca_web_search', {
            'query': 'roads',
          }, grant: old))['error'],
          contains('grant changed'),
        );
        expect((await request(server.open(id, role), 'tools/list')).$1, 200);
      }
      expect(toolkit.calls, isEmpty);
    },
  );

  test('founder planning records a private draft; no assignment cannot invent a stage', () async {
    const role = 'project-manager';
    policy('Founder story');
    item = item.copyWith(stage: 'planning');
    final result = await direct(role, 'ca_record_draft', {
      'source': 'Onboarding went from eight steps to three.',
      'xText': 'Eight onboarding steps became three.',
      'linkedInText': 'I reduced onboarding from eight steps to three.',
    });
    expect(result['publishing'], 'off_private_draft_only');
    expect(ws.rows('posts').single['projectId'], pid);

    final withoutItem = CreatorBridgeServer(
      workspace: ws,
      toolkit: toolkit,
      dataDir: root.absolute.path,
      assignmentItem: (_) => null,
    );
    final caller = {'sessionKey': session(role), 'agentId': role};
    final grant = withoutItem.capabilityGrant(session(role), role)!;
    expect(grant.itemId, isNull);
    expect(grant.profile, WorkspaceProfile.founderPresence);
    expect(grant.stage, WorkflowStage.intake);
    final readiness = await withoutItem.dispatch('ca_list_tools', {}, caller);
    expect(readiness['allowedTools'], contains('ca_record_draft'));
    expect(
      (readiness['allowedTools'] as List).toSet().intersection({
        'ca_video_edit',
        'ca_render_hyperframes',
        'ca_tts_generate',
        'ca_assemble_timeline',
        'ca_generate_cover',
        'ca_scaffold_remotion',
        'ca_propose_sources',
        'ca_create_project',
        'ca_list_projects',
        'ca_get_brief',
      }),
      isEmpty,
    );
    expect(
      (await withoutItem.dispatch('ca_record_draft', {}, caller))['error'],
      'Missing source.',
    );
    for (final blocked in ['ca_video_edit', 'ca_propose_sources', 'ca_create_project']) {
      expect(
        (await withoutItem.dispatch(blocked, {}, caller))['error'],
        contains('does not have permission'),
        reason: blocked,
      );
    }
    for (final unauthorized in ['researcher', 'social-manager', 'editor']) {
      final other = {'sessionKey': session(unauthorized), 'agentId': unauthorized};
      expect(
        (await withoutItem.dispatch('ca_record_draft', {}, other))['error'],
        contains('does not have permission'),
        reason: unauthorized,
      );
    }
  });
}
