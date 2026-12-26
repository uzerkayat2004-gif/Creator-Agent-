import 'dart:io';

import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/browser_live.dart';
import 'package:creator_agent/browser_panel.dart';
import 'package:creator_agent/browser_service.dart';
import 'package:creator_agent/creator_bridge.dart';
import 'package:creator_agent/main.dart' show CreatorApp;
import 'package:creator_agent/reply_layout.dart';
import 'package:creator_agent/video_view.dart';
import 'package:creator_agent/viewer.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'openclaw_test.dart' show FakeGatewaySocket, buildFakeClient;

/// Reports activity like the real client, without starting Chromium.
class _Browser extends BrowserServiceClient {
  _Browser(String dir) : super(dataDir: dir);
  int shots = 0;

  @override
  Future<Map<String, dynamic>> call(
    Map<String, dynamic> payload, {
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (payload['fromAgent'] == true) return super.call(payload, allowLazyStart: false, timeout: timeout);
    shots++;
    return {'ok': true, 'awake': true, 'url': 'https://www.example.com/a', 'imageBase64': _dot};
  }
}

const _dot = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  Future<Workspace> chat(WidgetTester t, void Function(Workspace ws) fill, {AgentController Function(Workspace)? control}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 1000);
    addTearDown(t.view.reset);
    final ws = Workspace(sqlite3.openInMemory());
    ws.profile['name'] = 'Ari';
    fill(ws);
    await t.pumpWidget(CreatorApp(ws, controller: control?.call(ws)));
    await settle(t);
    return ws;
  }

  test('long plain replies keep their first message and tuck away the rest', () {
    final text = List.generate(8, (i) => 'Paragraph $i ${'words ' * 35}').join('\n\n');
    final parts = splitReply(text);
    expect(parts, hasLength(2));
    expect(parts.first.card, isFalse);
    expect(parts.last.card, isTrue);
    expect('${parts.first.text}\n\n${parts.last.text}', text.trim());
    final opening = '${'word ' * 220}\n\nShort end.';
    expect(splitReply(opening).single.card, isTrue);
    expect(splitReply(opening).single.text, opening);
    expect(splitReply('Short.\n\nReply.').every((p) => !p.card), isTrue);
  });

  testWidgets('a plan opens in the reader and closes with Escape', (t) async {
    final plan = '## Plan for Rome\n\n${List.generate(30, (i) => '- Step number $i').join('\n')}';
    await chat(t, (ws) => ws.add('home', plan, source: 'Creator manager'));
    expect(find.byType(ReaderPage), findsNothing);
    await t.tap(find.textContaining('Step number 0', findRichText: true).first, warnIfMissed: false);
    await t.pumpAndSettle();
    expect(find.byType(ReaderPage), findsOneWidget);
    expect(find.textContaining('Step number 29', findRichText: true), findsWidgets);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(ReaderPage), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a browsing agent shows its page inside the chat, not in the side panel', (t) async {
    final dir = Directory.systemTemp.createTempSync('ca-live-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final browser = _Browser(dir.path);
    final sock = FakeGatewaySocket();
    late AgentController ctrl;
    await chat(t, (_) {}, control: (ws) {
      ws.chatMode = chatModeDirect;
      ctrl = AgentController(workspace: ws, dataDir: dir.path, client: buildFakeClient(sock), autoStartRuntime: false);
      ctrl.bridge = CreatorBridgeServer(
        workspace: ws,
        token: 'test-live',
        portFile: File('unused.port'),
        dataDir: dir.path,
        browser: browser,
      );
      return ctrl;
    });
    await t.runAsync(() async {
      await ctrl.client.connect();
      final before = sock.onFrame!;
      sock.onFrame = (frame) => frame['method'] == 'chat.send'
          ? sock.push({'type': 'res', 'id': frame['id'], 'ok': true, 'payload': {'runId': 'r1', 'status': 'started'}})
          : before(frame);
      await ctrl.sendMessage(rawText: 'Look at example.com', threadKey: 'home');
      expect(ctrl.activeRunFor('home'), isNotNull);
      await browser.call({'action': 'open', 'projectId': 'home', 'role': 'creator-manager', 'fromAgent': true});
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await settle(t);
    expect(find.byType(BrowserLiveCard), findsOneWidget);
    expect(find.byType(AgentBrowserPanel), findsNothing);
    expect(find.text('Browsing example.com'), findsOneWidget);
    expect(find.byTooltip('Shrink browser view'), findsOneWidget);
    await t.tap(find.byTooltip('Shrink browser view'));
    await settle(t);
    expect(find.byTooltip('Shrink browser view'), findsNothing);
    await t.runAsync(() => ctrl.cancelRun('home'));
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(find.text('Browsed example.com'), findsOneWidget);
    final shots = browser.shots;
    await t.pump(const Duration(seconds: 5));
    expect(browser.shots, shots, reason: 'finished replies stop taking pictures');
    await t.pumpWidget(const SizedBox());
    await t.runAsync(() async => ctrl.dispose());
  });

  testWidgets('video controls talk to the native player and close it', (t) async {
    final sent = <String>[];
    t.binding.defaultBinaryMessenger.setMockMessageHandler('studio.creator/player', (data) async {
      final text = const StringCodec().decodeMessage(data)!;
      sent.add(text);
      return const StringCodec().encodeMessage(text == 'state' ? '1\t2000\t9000\t720\t1280\tok' : 'ok');
    });
    late BuildContext context;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
      context = c;
      return const SizedBox();
    }))));
    openVideo(context, 'clip.mp4', onExternal: () => fail('left the app'), onReveal: () {});
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(sent.first, 'open\tclip.mp4');
    expect(sent.any((s) => s.startsWith('rect\t')), isTrue);
    expect(find.text('0:02 / 0:09'), findsOneWidget);
    await t.tap(find.byTooltip('Pause'));
    await t.pump();
    expect(sent.last, 'pause');
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();
    expect(sent.last, 'close');
    expect(find.byType(VideoPage), findsNothing);
  });
}
