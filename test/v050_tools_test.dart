import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/action_protocol.dart';
import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/creator_bridge.dart';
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
  test('parseCreatorTools parses arrays, skips malformed blocks, and strips prose', () {
    const raw = '''
Checking YouTube now.

```creator-tool
[{"tool":"ca_youtube_search","args":{"query":"shorts hooks","shortsOnly":true}},{"tool":"ca_web_search","args":{"query":"retention hooks"}}]
```

```creator-tool
{broken
```
''';
    final parsed = parseCreatorTools(raw);
    expect(parsed.visibleText, 'Checking YouTube now.');
    expect(parsed.calls.length, 2);
    expect(parsed.calls[0].tool, 'ca_youtube_search');
    expect(parsed.calls[1].args['query'], 'retention hooks');
  });

  test('CreatorBridgeServer enforces strict per-role tool allowlists and cross-thread reads', () async {
    final dir = Directory.systemTemp.createTempSync('ca-v050-bridge-');
    final ws = Workspace(sqlite3.openInMemory());
    final p = ws.create('YouTube Shorts Test', 'Build a viral Short', 0);
    ws.add('${p["id"]}/1', 'Verified source note', source: 'Researcher');
    final bridge = CreatorBridgeServer(
      workspace: ws,
      token: 'tok',
      portFile: File('${dir.path}\\bridge.port'),
      dataDir: dir.path,
    );
    try {
      // Researcher cannot create projects, delegate, or render videos.
      final resDenyCreate = await bridge.dispatch(
        'ca_create_project',
        {'name': 'Sneaky'},
        {'sessionKey': ws.sessionKeyFor('${p["id"]}/1'), 'agentId': 'researcher'},
      );
      expect(resDenyCreate['ok'], false);
      expect(resDenyCreate['error'].toString(), contains('permission'));

      final resDenyRender = await bridge.dispatch(
        'ca_render_hyperframes',
        {'projectId': p['id']},
        {'sessionKey': ws.sessionKeyFor('${p["id"]}/1'), 'agentId': 'researcher'},
      );
      expect(resDenyRender['ok'], false);

      // Researcher CAN add a source in its own project.
      final resAddSource = await bridge.dispatch(
        'ca_add_source',
        {'title': 'YouTube Study', 'url': 'https://example.com', 'status': 'verified'},
        {'sessionKey': ws.sessionKeyFor('${p["id"]}/1'), 'agentId': 'researcher'},
      );
      expect(resAddSource['ok'], true);
      expect(ws.projectSources(p).length, 1);

      // Main Chat (creator-manager) CAN read specialist threads across projects.
      final threadRead = await bridge.dispatch(
        'ca_read_project_thread',
        {'projectId': p['id'], 'role': 'Researcher'},
        {'sessionKey': 'agent:creator-manager:main', 'agentId': 'creator-manager'},
      );
      expect(threadRead['ok'], true);
      expect((threadRead['messages'] as List).last['body'], contains('Verified source note'));

      // Designer cannot generate TTS narration.
      final desDeny = await bridge.dispatch(
        'ca_tts_generate',
        {'text': 'hello'},
        {'sessionKey': ws.sessionKeyFor('${p["id"]}/6'), 'agentId': 'designer'},
      );
      expect(desDeny['ok'], false);
    } finally {
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  test('Live stream and Daily content project kinds infer properly with full specialist teams', () {
    expect(Workspace.infer('Plan my Friday live stream on OBS'), 4);
    expect(kinds[4], 'Live stream');
    expect(teams[4], [0, 1, 4, 5, 6]);

    expect(Workspace.infer('Build a daily content pipeline automation'), 5);
    expect(kinds[5], 'Daily content');
    expect(teams[5], [0, 1, 4, 5, 6]);
  });

  test('OpenClawRuntime.ensureConfig enables web plugins, agentToAgent, per-agent tools, and SKILL.md playbooks', () {
    final dir = Directory.systemTemp.createTempSync('ca-v050-oc-');
    try {
      final vault = SecretVault('${dir.path}\\openclaw');
      final rt = OpenClawRuntime(dataDir: dir.path, vault: vault, port: 19499);
      rt.ensureConfig(const OpenClawPaths(
        nodeExe: r'C:\node.exe',
        openclawMjs: r'D:\openclaw.mjs',
        pluginDir: r'C:\plugin',
      ));
      final cfg = jsonDecode(File(rt.configPath).readAsStringSync()) as Map<String, dynamic>;
      final pluginsAllow = (cfg['plugins']['allow'] as List).cast<String>();
      expect(pluginsAllow, containsAll(['creator-agent', 'duckduckgo', 'parallel', 'web-readability', 'memory-core']));
      expect(cfg['tools']['web']['search']['enabled'], true);
      expect(cfg['tools']['web']['fetch']['readability'], true);
      expect(cfg['tools']['agentToAgent']['enabled'], true);
      expect(cfg['tools']['loopDetection']['enabled'], true);

      final agents = (cfg['agents']['list'] as List).cast<Map>();
      final researcher = agents.firstWhere((a) => a['id'] == 'researcher');
      final rAllow = (researcher['tools']['allow'] as List).cast<String>();
      expect(rAllow, containsAll(['ca_youtube_search', 'ca_web_search', 'ca_add_source', 'web_search']));
      expect(rAllow, isNot(contains('ca_render_hyperframes')));
      expect((researcher['tools']['deny'] as List), contains('exec'));

      final skillFile = File(
        '${rt.workspaceDir}${Platform.pathSeparator}researcher${Platform.pathSeparator}skills${Platform.pathSeparator}youtube-shorts-research${Platform.pathSeparator}SKILL.md',
      );
      expect(skillFile.existsSync(), true);
      final agentsMd = File(
        '${rt.workspaceDir}${Platform.pathSeparator}researcher${Platform.pathSeparator}AGENTS.md',
      ).readAsStringSync();
      expect(agentsMd, contains(creatorContractVersion));
      expect(agentsMd, contains('ca_youtube_search'));
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('AgentController runs creator-tool ReAct loop and closes delegation with specialist report back', () async {
    final sock = FakeGatewaySocket();
    final client = buildFakeClient(sock);
    final dir = Directory.systemTemp.createTempSync('ca-v050-react-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeDirect;
    ws.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-high';
    final p = ws.create('Shorts Lab', 'Research hooks', 0);
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      client: client,
      autoStartRuntime: false,
    );
    try {
      await client.connect();
      var sendCount = 0;
      final prev = sock.onFrame!;
      sock.onFrame = (frame) {
        if (frame['method'] == 'chat.send') {
          sendCount++;
          final runId = 'r-$sendCount';
          final sKey = frame['params']['sessionKey'];
          sock.push({'type': 'res', 'id': frame['id'], 'ok': true, 'payload': {'runId': runId, 'status': 'started'}});
          scheduleMicrotask(() {
            final text = switch (sendCount) {
              1 => '```creator-tool\n[{"tool":"ca_add_source","args":{"title":"Hook Study","url":"https://example.com/hooks","status":"verified"}}]\n```',
              _ => 'Saved Hook Study (https://example.com/hooks) to the project sources.',
            };
            sock.push({
              'type': 'event',
              'event': 'chat',
              'payload': {
                'runId': runId,
                'sessionKey': sKey,
                'seq': 1,
                'state': 'final',
                'message': {'role': 'assistant', 'content': [{'type': 'text', 'text': text}]},
              },
            });
          });
        } else {
          prev(frame);
        }
      };

      await ctrl.sendMessage(
        rawText: 'Save that Hook Study source.',
        threadKey: '${p["id"]}/1',
        project: p,
        roleIdx: 1,
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(sendCount, 2);
      expect(ws.projectSources(p).single['title'], 'Hook Study');
      final lastMsg = ws.messages('${p["id"]}/1').last;
      expect(lastMsg['state'], 'complete');
      expect(lastMsg['body'], contains('Saved Hook Study'));
      expect(lastMsg['body'], isNot(contains('creator-tool')));
      expect(lastMsg['actionSummary'], contains('ca_add_source'));

      // Startup reconciliation marks stale running delegations as interrupted.
      ws.delegations.add({
        'id': 'stale-1',
        'projectId': p['id'],
        'role': 1,
        'instruction': 'Old task',
        'status': 'running',
      });
      final sock2 = FakeGatewaySocket();
      final client2 = buildFakeClient(sock2);
      final prev2 = sock2.onFrame!;
      sock2.onFrame = (frame) {
        if (frame['method'] == 'cron.list') {
          sock2.push({'type': 'res', 'id': frame['id'], 'ok': true, 'payload': {'jobs': []}});
        } else {
          prev2(frame);
        }
      };
      final ctrl2 = AgentController(
        workspace: ws,
        dataDir: dir.path,
        client: client2,
        autoStartRuntime: false,
      );
      await ctrl2.start();
      expect(ws.delegations.firstWhere((d) => d['id'] == 'stale-1')['status'], 'interrupted');
      ctrl2.dispose();
    } finally {
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('ToolsHealthDialog renders cleanly at 360px (125% text)', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 760);
    t.platformDispatcher.textScaleFactorTestValue = 1.25;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('ca-v050-ui-');
    final previousDirectory = Directory.current;
    Directory.current = dir;
    final ws = Workspace(sqlite3.openInMemory());
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      autoStartRuntime: false,
    );
    await t.pumpWidget(MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: ToolsHealthDialog(controller: ctrl, activeAgentId: 'researcher'),
      ),
    ));
    await t.pump(const Duration(seconds: 2));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(milliseconds: 50));
    ctrl.dispose();
    ws.dispose();
    Directory.current = previousDirectory;
    dir.deleteSync(recursive: true);
  });
}
