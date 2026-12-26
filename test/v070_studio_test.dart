import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/activity_panel.dart';
import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/creator_bridge.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/mcp_manager.dart';
import 'package:creator_agent/openclaw_runtime.dart';
import 'package:creator_agent/openclaw_secrets.dart';
import 'package:creator_agent/role_capabilities.dart';
import 'package:creator_agent/tools_panel.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'openclaw_test.dart' show FakeGatewaySocket, buildFakeClient;

void main() {
  test('Updated contract assigns all 54 ca_* tools with strict role isolation', () {
    expect(creatorContractVersion, '0.14.2-tools.1');
    final allAssigned = roleToolAllowlist.values.expand((e) => e).toSet();
    expect(allAssigned.length, 54);
    for (final t in const [
      'ca_browser_open',
      'ca_browser_snapshot',
      'ca_browser_act',
      'ca_browser_tabs',
      'ca_media_search',
      'ca_download_asset',
      'ca_list_project_files',
      'ca_read_project_file',
      'ca_write_project_file',
      'ca_read_pdf',
      'ca_video_edit',
      'ca_render_diagram',
      'ca_github_activity',
      'ca_assemble_timeline',
    ]) {
      expect(allAssigned.contains(t), isTrue, reason: 'Missing assignment for $t');
      expect(toolSummaries.containsKey(t), isTrue, reason: 'Missing summary for $t');
    }
    expect(canRoleUseTool('editor', 'ca_video_edit'), isTrue);
    expect(canRoleUseTool('designer', 'ca_video_edit'), isFalse);
    expect(canRoleUseTool('designer', 'ca_github_activity'), isFalse);
    expect(canRoleUseTool('researcher', 'ca_browser_snapshot'), isTrue);
    expect(canRoleUseTool('analyst', 'ca_render_diagram'), isTrue);
  });

  test('CreatorBridgeServer handles 0.10.0 sandboxed file tools, rejections, and role denials', () async {
    final dir = Directory.systemTemp.createTempSync('ca-v070-bridge-');
    final ws = Workspace(sqlite3.openInMemory());
    final p = ws.create('Shorts Lab', 'Hooks study', 0);
    final pid = p['id'].toString();
    final bridge = CreatorBridgeServer(
      workspace: ws,
      token: 'tok-test',
      portFile: File('${dir.path}\\openclaw\\bridge.port'),
      dataDir: dir.path,
    );
    try {
      final researcherCaller = {
        'sessionKey': ws.sessionKeyFor('$pid/1'),
        'agentId': 'researcher',
      };
      final designerCaller = {
        'sessionKey': ws.sessionKeyFor('$pid/6'),
        'agentId': 'designer',
      };

      // Write, list, and read strictly inside Outputs/<pid>/.
      final writeRes = await bridge.dispatch(
        'ca_write_project_file',
        {'projectId': pid, 'relativePath': 'notes/hooks.md', 'content': '# Hook Ideas\n- Curiosity gap'},
        researcherCaller,
      );
      expect(writeRes['ok'], isTrue, reason: writeRes.toString());
      expect(File(writeRes['path'].toString()).existsSync(), isTrue);

      final listRes = await bridge.dispatch('ca_list_project_files', {'projectId': pid}, researcherCaller);
      expect(listRes['ok'], isTrue);
      expect((listRes['files'] as List).any((f) => f['relativePath'] == 'notes/hooks.md'), isTrue);

      final readRes = await bridge.dispatch(
        'ca_read_project_file',
        {'projectId': pid, 'relativePath': 'notes/hooks.md'},
        researcherCaller,
      );
      expect(readRes['ok'], isTrue);
      expect(readRes['text'], contains('Curiosity gap'));

      // Reject path traversal and disallowed executable extension.
      final escRes = await bridge.dispatch(
        'ca_write_project_file',
        {'projectId': pid, 'relativePath': '../escape.md', 'content': 'nope'},
        researcherCaller,
      );
      expect(escRes['ok'], isFalse);

      final exeRes = await bridge.dispatch(
        'ca_write_project_file',
        {'projectId': pid, 'relativePath': 'run.bat', 'content': 'echo hi'},
        researcherCaller,
      );
      expect(exeRes['ok'], isFalse);

      // Role denial enforced before touching Python.
      final deniedEdit = await bridge.dispatch(
        'ca_video_edit',
        {'operation': 'trim', 'path': 'fake.mp4'},
        designerCaller,
      );
      expect(deniedEdit['ok'], isFalse);
      expect(deniedEdit['error'].toString(), contains('does not have permission'));

      // Invalid PDF / media paths fail cleanly before invoking worker.
      final badPdf = await bridge.dispatch(
        'ca_read_pdf',
        {'path': '${dir.path}\\missing.pdf'},
        researcherCaller,
      );
      expect(badPdf['ok'], isFalse);

      final badVid = await bridge.dispatch(
        'ca_video_edit',
        {'operation': 'trim', 'path': '${dir.path}\\missing.mp4'},
        {'sessionKey': ws.sessionKeyFor('$pid/5'), 'agentId': 'editor'},
      );
      expect(badVid['ok'], isFalse);
    } finally {
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('McpManager persists servers, blocks inline secrets, and OpenClawRuntime preserves mcp.servers', () {
    final dir = Directory.systemTemp.createTempSync('ca-v070-mcp-');
    try {
      final vault = SecretVault('${dir.path}\\openclaw');
      final runtime = OpenClawRuntime(
        dataDir: dir.path,
        vault: vault,
        overridePaths: OpenClawPaths(
          nodeExe: 'C:\\Program Files\\nodejs\\node.exe',
          openclawMjs: 'D:\\npm-global\\node_modules\\openclaw\\openclaw.mjs',
          pluginDir: '${Directory.current.path}\\openclaw-plugin',
        ),
      );
      runtime.ensureConfig(runtime.overridePaths!);
      final mgr = McpManager(runtime: runtime);

      expect(
        () => mgr.upsertServer('bad name!', {'command': 'npx'}),
        throwsFormatException,
      );
      expect(
        () => mgr.upsertServer('leak', {'env': {'TOKEN': 'sk-1234567890abcdefghijklmn'}}),
        throwsFormatException,
      );

      final recipe = McpManager.recipes.firstWhere((r) => r.id == 'memory-graph');
      mgr.upsertServer(recipe.id, recipe.buildConfig(dir.path));
      expect(mgr.listServers().map((s) => s.name), contains('memory-graph'));

      var cfg = jsonDecode(File(runtime.configPath).readAsStringSync()) as Map;
      expect((cfg['tools']['allow'] as List), contains('bundle-mcp'));

      // Rewriting config via ensureConfig() MUST keep mcp.servers & bundle-mcp.
      runtime.ensureConfig(runtime.overridePaths!);
      cfg = jsonDecode(File(runtime.configPath).readAsStringSync()) as Map;
      expect(cfg['mcp']['servers']['memory-graph'], isNotNull);
      expect((cfg['tools']['allow'] as List), contains('bundle-mcp'));

      // Disabling removes bundle-mcp from tools.allow.
      mgr.setEnabled('memory-graph', false);
      cfg = jsonDecode(File(runtime.configPath).readAsStringSync()) as Map;
      expect((cfg['tools']['allow'] as List), isNot(contains('bundle-mcp')));

      mgr.removeServer('memory-graph');
      expect(mgr.listServers(), isEmpty);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  for (final size in [const Size(1280, 720), const Size(360, 760)]) {
    testWidgets('0.10.0 Activity tab, Tools & MCP Hub, and tabbed Studio pane render cleanly at $size', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      t.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      final dir = Directory.systemTemp.createTempSync('ca-v070-ui-');
      final ws = Workspace(sqlite3.openInMemory());
      ws.skyMode = 'dusk';
      ws.chatMode = chatModeDirect;
      final p = ws.create('Creator Short', 'Test Studio 0.7', 0);
      final pid = p['id'].toString();
      ws.createApproval(
        action: 'publish',
        destination: 'YouTube Shorts',
        contentVersion: 'v1',
        preview: 'Release draft preview',
        projectId: pid,
        actor: 'editor',
      );
      ws.recordAudit(actor: 'researcher', projectId: pid, action: 'ca_youtube_search', outcome: 'ok');
      final sock = FakeGatewaySocket();
      final client = buildFakeClient(sock);
      final ctrl = AgentController(
        workspace: ws,
        dataDir: dir.path,
        client: client,
        autoStartRuntime: false,
      );
      try {
        await client.connect();
        await t.pumpWidget(CreatorApp(ws, controller: ctrl));
        await t.pumpAndSettle();

        // Top bar has Chat | Projects | Activity cleanly with no overflow.
        expect(find.widgetWithText(TextButton, 'Chat'), findsOneWidget);
        expect(find.widgetWithText(TextButton, 'Projects'), findsOneWidget);
        expect(find.widgetWithText(TextButton, 'Activity'), findsOneWidget);
        await t.tap(find.widgetWithText(TextButton, 'Activity'));
        await t.pumpAndSettle();
        expect(find.byType(ActivityPanel), findsOneWidget);
        expect(find.text('Live activity'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.scrollUntilVisible(
          find.text('Waiting for your decision'),
          240,
          scrollable: find.byType(Scrollable).last,
        );
        expect(find.text('Waiting for your decision'), findsOneWidget);
        expect(t.takeException(), isNull);

        // Open project via Projects list and verify tabbed Preview | Steps | Files | Plan pane.
        await t.tap(find.widgetWithText(TextButton, 'Projects'));
        await t.pumpAndSettle();
        await t.tap(find.text('Creator Short').first);
        await t.pumpAndSettle();
        if (size.width < 770) {
          await t.tap(find.text('Project manager').first);
          await t.pumpAndSettle();
          await t.tap(find.byTooltip('Work details'));
          await t.pumpAndSettle();
        }
        for (final tabName in const ['Preview', 'Steps', 'Files', 'Plan']) {
          final chipFinder = find.widgetWithText(ChoiceChip, tabName);
          await t.ensureVisible(chipFinder);
          await t.pumpAndSettle();
          await t.tap(chipFinder);
          await t.pumpAndSettle();
          expect(t.takeException(), isNull, reason: 'Overflow in right-pane tab $tabName at $size');
        }

        // Open 3-tab Tools & MCP Hub directly and switch tabs.
        // Use the isolated workspace for script discovery. A widget test
        // must not run the host Python toolchain on the fake Flutter clock.
        final previousDirectory = Directory.current;
        try {
          Directory.current = dir;
          await t.pumpWidget(MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: Scaffold(
              body: ToolsHealthDialog(
                controller: ctrl,
                activeAgentId: 'creator-manager',
                initialTab: 1,
              ),
            ),
          ));
        } finally {
          Directory.current = previousDirectory;
        }
        await t.pumpAndSettle();
        expect(find.text('Built-in tools'), findsOneWidget);
        expect(find.text('Safe one-click OpenClaw MCP recipes'), findsNothing);
        final permTab = find.widgetWithText(ChoiceChip, 'Who can use what');
        await t.ensureVisible(permTab);
        await t.pumpAndSettle();
        await t.tap(permTab);
        await t.pumpAndSettle();
        expect(find.text('creator-manager'), findsOneWidget);
        expect(t.takeException(), isNull);

        // Unmount before async teardown.
        await t.pumpWidget(const SizedBox());
      } finally {
        ctrl.dispose();
        ws.dispose();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      }
    });
  }
}
