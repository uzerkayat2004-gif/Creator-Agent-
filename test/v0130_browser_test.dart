import 'dart:io';
import 'dart:async';
import 'package:flutter/gestures.dart' show PointerScrollEvent;

import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/agent_timeline.dart';
import 'package:creator_agent/browser_panel.dart';
import 'package:creator_agent/browser_service.dart';
import 'package:creator_agent/creator_bridge.dart';
import 'package:creator_agent/design.dart';
import 'package:creator_agent/main.dart' show CreatorApp;
import 'package:creator_agent/role_capabilities.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'openclaw_test.dart' show FakeGatewaySocket, buildFakeClient;

class _StubBrowserClient extends BrowserServiceClient {
  _StubBrowserClient({required super.dataDir});
  final List<Map<String, dynamic>> calls = [];
  final firstScroll = Completer<void>();
  bool preview = false;

  @override
  Future<Map<String, dynamic>> call(
    Map<String, dynamic> payload, {
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    calls.add(Map<String, dynamic>.from(payload));
    if (preview) {
      if (payload['action'] == 'scroll') await firstScroll.future;
      return {
        'ok': true, 'awake':true, 'url':'https://example.org/',
        'frameWidth':680, 'frameHeight':600, 'frameId':'one',
        'imageBase64':'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        'tabs':[{'index':0,'title':'Example','active':true}],
      };
    }
    return {
      'ok': true,
      'awake': false,
      'hasSavedProfile': true,
      'visible': false,
      'pausedByUser': false,
      'awakeCount': 0,
      'maxActive': 2,
      'url': payload['url'] ?? '',
      'title': '',
      'tabs': const <Map<String, dynamic>>[],
      'lastAction': 'Sleeping (lazy launch)',
      'needsUser': false,
      'blockerReason': '',
      'consoleErrors': const <String>[],
    };
  }
}

// Widget tests stub HTTP globally. Use the real loopback client in this test only.
class _LoopbackHttp extends HttpOverrides {}

void main() {
  testWidgets('Live pane sizes the page and coalesces scrolling during a slow frame', (t) async {
    final client = _StubBrowserClient(dataDir:Directory.systemTemp.path)..preview=true;
    addTearDown(client.dispose);
    await t.pumpWidget(MaterialApp(home:Scaffold(body:SizedBox(
      width:600,
      child:AgentBrowserPanel(browser:client,projectId:'p',roleAgentId:'producer',
        roleName:'Producer',accentColor:mint,isAgentBusy:false),
    ))));
    await t.pumpAndSettle();
    final frame=find.byType(Image);
    expect(frame,findsOneWidget);
    expect(find.byTooltip('Inspect page'),findsOneWidget);
    Future<void> wheel(double dy) async {
      await t.sendEventToBinding(PointerScrollEvent(position:t.getCenter(frame),scrollDelta:Offset(0,dy)));
      await t.pump(const Duration(milliseconds:24));
    }
    final scrolls=client.calls.where((e)=>e['action']=='scroll');
    await wheel(15);
    await wheel(40);
    await wheel(35);
    expect(scrolls,hasLength(1));
    expect(scrolls.first['amount'],15);
    expect(scrolls.first['paneWidth'],600);
    expect(scrolls.first['pane'],true);
    client.firstScroll.complete();
    await t.pumpAndSettle();
    expect(scrolls,hasLength(2));
    expect(scrolls.last['amount'],75);
    await t.tap(find.byTooltip('Inspect page'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Refresh inspection'),findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Main Chat opens web links in the sidebar and keeps the browser when expanded', (t) async {
    final dir = Directory.systemTemp.createTempSync('ca-sidebar-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ws = Workspace(sqlite3.openInMemory());
    final stub = _StubBrowserClient(dataDir: dir.path);
    final ctrl = AgentController(workspace: ws,dataDir: dir.path,
      client: buildFakeClient(FakeGatewaySocket()),autoStartRuntime:false);
    ctrl.bridge = CreatorBridgeServer(workspace:ws,token:'test-sidebar',
      portFile: File('unused.port'),dataDir:dir.path,browser:stub);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280,800);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    ws.add('home','[Read the article](https://example.com/news)');
    await t.pumpWidget(CreatorApp(ws,controller:ctrl));
    await t.pumpAndSettle();
    final link = find.textContaining('Read the article',findRichText:true);
    expect(link, findsWidgets);
    await t.tapAt(t.getTopLeft(link.first) + const Offset(15,10));
    await t.pumpAndSettle();
    expect(find.byType(AgentBrowserPanel),findsOneWidget);
    final opened=stub.calls.singleWhere((c)=>c['action']=='open');
    expect(opened['url'],'https://example.com/news');
    expect(opened['projectId'],'home');
    expect(opened['role'],'creator-manager');
    await t.tap(find.byTooltip('Expand browser'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Restore sidebar'));
    await t.pumpAndSettle();
    expect(stub.calls.where((c)=>c['action']=='open'),hasLength(1));
    final address=find.descendant(of:find.byType(AgentBrowserPanel),matching:find.byType(TextField));
    await t.enterText(address,'example.org');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await t.pumpAndSettle();
    expect(stub.calls.where((c)=>c['action']=='open').last['url'],'https://example.org');
    for (final width in [920.0,390.0]) {
      t.view.physicalSize=Size(width,760);
      await t.pumpAndSettle();
      expect(t.takeException(),isNull);
    }
    await t.tap(find.byTooltip('Close browser'));
    await t.pumpAndSettle();
    expect(find.byType(AgentBrowserPanel),findsNothing);
    await t.pumpWidget(const SizedBox());
    ctrl.dispose();
  },skip:!Platform.isWindows);

  test('Windows client restores pause across daemon restarts without starting Chrome',
      () => HttpOverrides.runWithHttpOverrides(() async {
    final dir = Directory.systemTemp.createTempSync('ca-browser-lifecycle-');
    final client = BrowserServiceClient(dataDir: dir.path);
    const target = {'projectId': 'test-project', 'role': 'editor'};
    try {
      final paused = await client.call({...target, 'action': 'set_paused', 'paused': true});
      expect(paused['pausedByUser'], true, reason: paused['error']?.toString());
      await client.stop();
      expect(client.isRunning, false);
      final cold = await client.call({...target, 'action': 'status'}, allowLazyStart: false);
      expect(cold['pausedByUser'], true);
      expect(client.isRunning, false);
      final blocked = await client.call({...target, 'action': 'snapshot', 'fromAgent': true});
      expect(blocked['pausedByUser'], true);
      expect(blocked['ok'], false);
      expect(client.shared, isTrue);
      final other = await client.call({'projectId': 'other', 'role': 'producer', 'action': 'status'}, allowLazyStart:false);
      expect(other['pausedByUser'], true);
      final denied = await client.call({...target, 'action': 'reset_profile'});
      expect(denied['ok'], false);
      expect((await client.call({...target, 'action': 'status'}))['pausedByUser'], true);
      await client.useShared(false);
      expect(BrowserServiceClient(dataDir:dir.path).shared, isFalse);
      expect((await client.call({...target, 'action': 'status'}))['pausedByUser'], false);
      await client.useShared(true);
      expect(BrowserServiceClient(dataDir:dir.path).shared, isTrue);
      final cleared = await client.call({...target, 'action': 'reset_profile','confirmSharedReset':true});
      expect(cleared['hasSavedProfile'], false);
      expect(cleared['pausedByUser'], false);
    } finally {
      await client.stop();
      dir.deleteSync(recursive: true);
    }
  }, _LoopbackHttp()), timeout: const Timeout(Duration(minutes: 2)),
    skip: !Platform.isWindows || Platform.environment['CA_BROWSER_INTEGRATION'] != '1');

  test('All 8 roles have isolated per-project browser tools and humanized labels', () {
    const tools = [
      'ca_browser_open',
      'ca_browser_snapshot',
      'ca_browser_act',
      'ca_browser_tabs',
    ];
    for (final aid in ['creator-manager', ...roleAgentIds]) {
      for (final tool in tools) {
        expect(
          canRoleUseTool(aid, tool),
          isTrue,
          reason: '$aid should have access to $tool',
        );
      }
    }
    expect(humanizeToolName('ca_browser_open'), 'Opened page in browser');
    expect(humanizeToolName('ca_browser_open', status: 'running'), 'Opening page in browser');
    expect(humanizeToolName('ca_browser_act'), 'Used agent browser');
    expect(humanizeToolName('ca_browser_tabs'), 'Checked browser tabs');
  });

  test('CreatorBridgeServer isolates project/role browser profiles and blocks spoofed admin actions', () async {
    final dir = Directory.systemTemp.createTempSync('ca-v0130-bridge-');
    final ws = Workspace(sqlite3.openInMemory());
    final pA = ws.create('Project Alpha', 'Shorts A', 0);
    final pB = ws.create('Project Beta', 'Shorts B', 0);
    final pidA = pA['id'].toString();
    final pidB = pB['id'].toString();
    final stub = _StubBrowserClient(dataDir: dir.path);
    final bridge = CreatorBridgeServer(
      workspace: ws,
      token: 'tok-test',
      portFile: File('${dir.path}\\openclaw\\bridge.port'),
      dataDir: dir.path,
      browser: stub,
    );
    try {
      final researcherA = {
        'sessionKey': ws.sessionKeyFor('$pidA/1'),
        'agentId': 'researcher',
      };
      final producerB = {
        'sessionKey': ws.sessionKeyFor('$pidB/4'),
        'agentId': 'producer',
      };

      // Cross-project spoof rejected.
      final denied = await bridge.dispatch(
        'ca_browser_open',
        {'projectId': pidB, 'url': 'https://example.com'},
        researcherA,
      );
      expect(denied['ok'], isFalse);

      // Admin actions rejected from agents.
      for (final bad in ['reset_profile', 'set_paused', 'pop_out', 'dock', 'sleep_all']) {
        final r = await bridge.dispatch('ca_browser_act', {'action': bad}, researcherA);
        expect(r['ok'], isFalse, reason: '$bad must be blocked for agents');
      }

      // Attempts to spoof role/fromAgent are overwritten by bridge!
      final okA = await bridge.dispatch(
        'ca_browser_act',
        {'action': 'click', 'ref': 'e1', 'role': 'designer', 'fromAgent': false},
        researcherA,
      );
      expect(okA['ok'], isTrue);
      expect(stub.calls.last['projectId'], pidA);
      expect(stub.calls.last['role'], 'researcher');
      expect(stub.calls.last['fromAgent'], isTrue);

      final okB = await bridge.dispatch(
        'ca_browser_open',
        {'url': 'https://example.com'},
        producerB,
      );
      expect(okB['ok'], isTrue);
      expect(stub.calls.last['projectId'], pidB);
      expect(stub.calls.last['role'], 'producer');
      expect(stub.calls.last['fromAgent'], isTrue);
    } finally {
      await bridge.stop();
      ws.dispose();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('Autonomous browser rules activate on URLs/site tasks even on follow-up turns, and run 4+ rounds', () async {
    final sock = FakeGatewaySocket();
    final client = buildFakeClient(sock);
    final dir = Directory.systemTemp.createTempSync('ca-v0131-auto-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeDirect;
    ws.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-high';
    final p = ws.create('Shorts Research', 'Find evergreen hooks', 0);
    final pid = p['id'].toString();
    final stub = _StubBrowserClient(dataDir: dir.path);
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      client: client,
      autoStartRuntime: false,
    );
    ctrl.bridge = CreatorBridgeServer(
      workspace: ws,
      token: 'tok-auto',
      portFile: File('${dir.path}\\openclaw\\bridge.port'),
      dataDir: dir.path,
      browser: stub,
    );
    try {
      // Casual follow-up stays slim.
      final casual = ctrl.buildScopedPrompt('thanks!', p, 1, isFollowUp: true);
      expect(casual, isNot(contains('Autonomous browser use')));

      // Follow-up containing a URL or site check automatically includes browser tool rules!
      final urlFollow = ctrl.buildScopedPrompt(
        'what is shown on https://example.com right now?',
        p,
        1,
        isFollowUp: true,
      );
      expect(urlFollow, contains('Autonomous browser use'));
      expect(urlFollow, contains('ca_browser_open'));
      expect(urlFollow, contains('ca_browser_act'));

      // Verify a 4-round browser workflow completes without hitting the old 3-round cutoff!
      await client.connect();
      var turn = 0;
      final sent = <String>[];
      final replies = [
        '```creator-tool\n[{"tool":"ca_browser_open","args":{"url":"https://example.com"}}]\n```',
        '```creator-tool\n[{"tool":"ca_browser_act","args":{"action":"click","ref":"e1"}}]\n```',
        '```creator-tool\n[{"tool":"ca_browser_act","args":{"action":"back"}}]\n```',
        '```creator-tool\n[{"tool":"ca_browser_tabs","args":{}}]\n```',
        'Done! Checked the page, clicked the link, returned, and listed open tabs.',
        'The page is open.',
      ];
      final prev = sock.onFrame!;
      sock.onFrame = (frame) {
        if (frame['method'] == 'sessions.patch') {
          sock.push({'type': 'res', 'id': frame['id'], 'ok': true, 'payload': {'ok': true}});
        } else if (frame['method'] == 'chat.send') {
          sent.add(frame['params']['message'].toString());
          final sKey = frame['params']['sessionKey'];
          final runId = 'auto-r-$turn';
          final text = replies[turn++];
          sock.push({'type': 'res', 'id': frame['id'], 'ok': true, 'payload': {'runId': runId, 'status': 'started'}});
          Future.microtask(() => sock.push({
            'type': 'event',
            'event': 'chat',
            'payload': {
              'runId': runId,
              'sessionKey': sKey,
              'seq': 1,
              'state': 'final',
              'message': {'role': 'assistant', 'content': [{'type': 'text', 'text': text}]},
            },
          }));
        } else {
          prev(frame);
        }
      };

      await ctrl.sendMessage(
        rawText: 'check what is on https://example.com',
        threadKey: '$pid/1',
        project: p,
        roleIdx: 1,
        forceAi: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(stub.calls.length, 4, reason: 'Expected all 4 sequential browser rounds to execute');
      expect(stub.calls.map((c) => c['action']).toList(), ['open', 'click', 'back', 'tabs']);
      final lastMsg = ws.messages('$pid/1').last;
      expect(lastMsg['state'], 'complete');
      expect(lastMsg['body'], contains('Done! Checked the page'));
      await ctrl.sendMessage(rawText:'Open https://example.com/sample',
        threadKey:'$pid/1', project:p, roleIdx:1, forceAi:true);
      await Future<void>.delayed(const Duration(milliseconds:200));
      expect(stub.calls.last['url'],'https://example.com/sample');
      expect(stub.calls.last['role'],'researcher');
      expect(sent.last, contains('Already executed: ca_browser_open'));
      expect(stub.calls.length,5);
    } finally {
      ctrl.dispose();
      ws.dispose();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  for (final size in [const Size(1280, 720), const Size(360, 760)]) {
    testWidgets('AgentBrowserPanel renders cleanly at $size (125% text scale)', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      t.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      final dir = Directory.systemTemp.createTempSync('ca-v0130-ui-');
      final stub = _StubBrowserClient(dataDir: dir.path);
      try {
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(useMaterial3: true),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: SizedBox(
                  width: size.width < 500 ? 316 : 300,
                  child: AgentBrowserPanel(
                    browser: stub,
                    projectId: 'proj-alpha',
                    roleAgentId: 'researcher',
                    roleName: 'Researcher',
                    accentColor: iris,
                    isAgentBusy: false,
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Researcher browser'), findsOneWidget);
        expect(find.text('Sleeping'), findsOneWidget);
        expect(find.text('Pop out window'), findsNothing);
        await t.tap(find.byTooltip('Browser settings'));
        await t.pumpAndSettle();
        expect(find.text('0/2 awake'), findsOneWidget);
        expect(find.text('Pop out window'), findsOneWidget);
        expect(find.text('Take control'), findsOneWidget);
        expect(find.text('Shared sign-ins'), findsOneWidget);
        await t.tap(find.byTooltip('Browser settings'));
        await t.pumpAndSettle();
        final resume = find.text('Resume session');
        expect(resume, findsOneWidget);
        await t.ensureVisible(resume);
        await t.tap(resume);
        await t.pumpAndSettle();
        expect(stub.calls.last['action'], 'snapshot');
        expect(stub.calls.last['role'], 'researcher');
        expect(stub.calls.last['projectId'], 'proj-alpha');
        expect(stub.calls.last.containsKey('url'), isFalse);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox());
        stub.dispose();
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      }
    });
  }
}
