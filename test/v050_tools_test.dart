import 'dart:async';
import 'dart:io';

import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/engine/role_capabilities.dart';
import 'package:creator_agent/ui/tools_panel.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

void main() {

  test('CreatorBridgeServer enforces strict per-role tool allowlists and cross-thread reads', () async {
    final dir = Directory.systemTemp.createTempSync('ca-v050-bridge-');
    final ws = Workspace(sqlite3.openInMemory());
    final p = ws.create('YouTube Shorts Test', 'Build a viral Short', 0);
    final item = ws.createContentItem(workspaceId: p['id'] as String, title: 'Hooks');
    ws.updateContentItem(item.copyWith(stage: 'researchOnly'));
    ws.add('${p["id"]}/1', 'Verified source note', source: 'Researcher');
    final bridge = CreatorBridgeServer(
      workspace: ws,
      dataDir: dir.path,
      assignmentItem: (thread) => thread == '${p["id"]}/0' ? ws.contentItem(item.id) : null,
    );
    try {
      // A research-only manager cannot create projects or render videos.
      final manager = {'sessionKey': ws.sessionKeyFor('${p["id"]}/0'), 'agentId': 'project-manager'};
      final resDenyCreate = await bridge.dispatch(
        'ca_create_project',
        {'name': 'Sneaky'},
        manager,
      );
      expect(resDenyCreate['ok'], false);
      expect(resDenyCreate['error'].toString(), contains('permission'));

      final resDenyRender = await bridge.dispatch(
        'ca_render_hyperframes',
        {'projectId': p['id']},
        manager,
      );
      expect(resDenyRender['ok'], false);
      expect(resDenyRender['error'], contains('permission'));

      // The manager can add a source in its own project.
      final resAddSource = await bridge.dispatch(
        'ca_add_source',
        {'title': 'YouTube Study', 'url': 'https://example.com', 'status': 'verified'},
        manager,
      );
      expect(resAddSource['ok'], true, reason: '$resAddSource');
      expect(ws.projectSources(p).length, 1);

      // Main Chat (creator-manager) CAN read specialist threads across projects.
      final threadRead = await bridge.dispatch(
        'ca_read_project_thread',
        {'projectId': p['id'], 'role': 'Researcher'},
        {'sessionKey': 'agent:creator-manager:main', 'agentId': 'creator-manager'},
      );
      expect(threadRead['ok'], true);
      expect((threadRead['messages'] as List).last['body'], contains('Verified source note'));

      // The archived designer session cannot generate TTS narration.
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

  test('Live stream and Daily content infer correctly and start with a manager', () {
    expect(Workspace.infer('Plan my Friday live stream on OBS'), 4);
    expect(kinds[4], 'Live stream');
    expect(teams[4], [0]);

    expect(Workspace.infer('Build a daily content pipeline automation'), 5);
    expect(kinds[5], 'Daily content');
    expect(teams[5], [0]);
  });

  test('a new conversation starts with the role briefing', () {
    final briefing = roleBriefing('researcher');
    expect(briefing, contains('Researcher'));
    expect(briefing, contains('ca_request_approval'));
    expect(briefing, isNot(contains('```')));
  });

  test('AgentController never runs a tool written in reply text, and marks stale delegations interrupted', () async {
    final sock = FakeLink();
    final client = buildFakeEngine(sock);
    final dir = Directory.systemTemp.createTempSync('ca-v050-react-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeDirect;
    ws.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-high';
    final p = ws.create('Shorts Lab', 'Research hooks', 0);
    ws.startBrief(p, 'Research hooks');
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      engine: client,
      autoStart: false,
    );
    try {
      await client.connect();
      var sendCount = 0;
      sock.onFrame = (frame) {
        if (frame['method'] == 'chat.send') {
          sendCount++;
          final runId = 'r-$sendCount';
          final sKey = frame['params']['sessionKey'];
          sock.push({'type': 'res', 'id': frame['id'], 'ok': true, 'payload': {'runId': runId, 'status': 'started'}});
          scheduleMicrotask(() {
            final text = switch (sendCount) {
              1 => '```creator-tool\n[{"tool":"ca_add_source","args":{"title":"Hook Study"}}]\n```\n'
                  '```creator-action\n{"type":"add_source","title":"Hook Study"}\n```',
              _ => 'Unexpected second turn',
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
        }
      };

      await ctrl.sendMessage(
        rawText: 'Save that Hook Study source.',
        threadKey: '${p["id"]}/1',
        project: p,
        roleIdx: 1,
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(sendCount, 1);
      expect(ws.projectSources(p), isEmpty);
      final lastMsg = ws.messages('${p["id"]}/1').last;
      expect(lastMsg['state'], 'complete');
      expect(lastMsg['actionSummary'], isNull);

      // Startup reconciliation marks stale running delegations as interrupted.
      ws.delegations.add({
        'id': 'stale-1',
        'projectId': p['id'],
        'role': 1,
        'instruction': 'Old task',
        'status': 'running',
      });
      final sock2 = FakeLink();
      final client2 = buildFakeEngine(sock2);
      final ctrl2 = AgentController(
        workspace: ws,
        dataDir: dir.path,
        engine: client2,
        autoStart: false,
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
      autoStart: false,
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
