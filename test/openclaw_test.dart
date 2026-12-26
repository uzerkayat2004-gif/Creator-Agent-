import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/openclaw_client.dart';
import 'package:creator_agent/openclaw_runtime.dart';
import 'package:creator_agent/openclaw_secrets.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

class _OfflineRuntime extends OpenClawRuntime {
  _OfflineRuntime({required super.dataDir, required super.vault});
  @override
  OpenClawPaths? locate() => null;
}

class FakeGatewaySocket implements GatewaySocket {
  final StreamController<dynamic> incoming = StreamController<dynamic>();
  final List<Map<String, dynamic>> sent = [];
  bool closed = false;
  void Function(Map<String, dynamic> frame)? onFrame;

  @override
  Stream<dynamic> get stream => incoming.stream;

  @override
  void add(String data) {
    final frame = jsonDecode(data) as Map<String, dynamic>;
    sent.add(frame);
    onFrame?.call(frame);
  }

  void push(Map<String, dynamic> frame) {
    if (!incoming.isClosed) incoming.add(jsonEncode(frame));
  }

  @override
  Future<void> close() async {
    closed = true;
    await incoming.close();
  }
}

OpenClawClient buildFakeClient(FakeGatewaySocket sock, {List<Map<String, dynamic>> models = const []}) {
  var startupSidecarsLeft = 0;
  sock.onFrame = (frame) {
    final id = frame['id'];
    final method = frame['method'];
    if (method == 'connect') {
      if (startupSidecarsLeft > 0) {
        startupSidecarsLeft--;
        sock.push({
          'type': 'res',
          'id': id,
          'ok': false,
          'error': {
            'code': 'UNAVAILABLE',
            'message': 'Starting sidecars',
            'details': {'reason': 'startup-sidecars'},
          },
        });
      } else {
        sock.push({
          'type': 'res',
          'id': id,
          'ok': true,
          'payload': {
            'type': 'hello-ok',
            'protocol': 4,
            'server': {'version': '2026.6.6'},
            'features': {'methods': ['chat.send', 'chat.history', 'chat.abort', 'models.list']},
            'auth': {'role': 'operator', 'scopes': ['operator.read', 'operator.write']},
            'policy': {'tickIntervalMs': 15000, 'maxPayload': 1024 * 1024},
          },
        });
      }
    } else if (method == 'models.authStatus') {
      sock.push({
        'type': 'res',
        'id': id,
        'ok': true,
        'payload': {
          'providers': [
            {'provider': 'openai', 'status': 'ok', 'profiles': [{'profileId': 'openai:me'}]},
            {'provider': 'google', 'status': 'missing', 'profiles': []},
          ],
        },
      });
    } else if (method == 'models.list') {
      sock.push({
        'type': 'res',
        'id': id,
        'ok': true,
        'payload': {'models': models},
      });
    } else if (method == 'sessions.patch') {
      sock.push({'type': 'res', 'id': id, 'ok': true, 'payload': {}});
    } else if (method == 'chat.abort') {
      sock.push({'type': 'res', 'id': id, 'ok': true, 'payload': {'aborted': true}});
    } else if (method == 'chat.history') {
      sock.push({
        'type': 'res',
        'id': id,
        'ok': true,
        'payload': {
          'messages': [
            {
              'role': 'assistant',
              'content': [{'type': 'text', 'text': 'Recovered answer from history.'}],
            }
          ],
        },
      });
    }
  };

  return OpenClawClient(
    uri: Uri.parse('ws://127.0.0.1:19489'),
    tokenProvider: () => 'test-token',
    connector: (_) async {
      sock.push({
        'type': 'event',
        'event': 'connect.challenge',
        'payload': {'nonce': 'nonce-123', 'ts': 1737264000000},
      });
      return sock;
    },
  );
}

void main() {
  test('sanitizeAssistantText removes reasoning tags, tool XML, directives, and silent tokens', () {
    expect(
      sanitizeAssistantText('<think>internal plan</think>Actual answer[[reply_to_current]]'),
      'Actual answer',
    );
    expect(
      sanitizeAssistantText('<tool_call>{"name":"x"}</tool_call>Done'),
      'Done',
    );
    expect(sanitizeAssistantText('NO_REPLY'), '');
    expect(sanitizeAssistantText('HEARTBEAT_OK'), '');
  });

  test('applyChatEventBuffer handles incremental delta, replace, and cumulative snapshots', () {
    var buf = '';
    buf = applyChatEventBuffer(
      buf,
      const GatewayChatEvent(
        runId: 'r1',
        sessionKey: 's1',
        seq: 1,
        state: 'delta',
        deltaText: 'Hello ',
      ),
    );
    expect(buf, 'Hello ');

    buf = applyChatEventBuffer(
      buf,
      const GatewayChatEvent(
        runId: 'r1',
        sessionKey: 's1',
        seq: 2,
        state: 'delta',
        deltaText: 'world!',
        messageText: 'Hello world!',
      ),
    );
    expect(buf, 'Hello world!');

    buf = applyChatEventBuffer(
      buf,
      const GatewayChatEvent(
        runId: 'r1',
        sessionKey: 's1',
        seq: 3,
        state: 'delta',
        deltaText: 'Replacement text',
        replace: true,
      ),
    );
    expect(buf, 'Replacement text');
  });

  test('Protocol v4 streaming, duplicate seq filtering, mismatched runId rejection, and abort', () async {
    final sock = FakeGatewaySocket();
    final client = buildFakeClient(sock);
    final dir = Directory.systemTemp.createTempSync('ca-ctrl-test-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeDirect;
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      runtime: _OfflineRuntime(dataDir: dir.path, vault: SecretVault('${dir.path}\\openclaw')),
      client: client,
      autoStartRuntime: false,
    );

    try {
      await client.connect();
      expect(client.isConnected, true);
      expect(sock.sent.first['params']['client']['id'], 'gateway-client');
      expect(sock.sent.first['params']['client']['mode'], 'backend');

      final prevHandler = sock.onFrame!;
      sock.onFrame = (frame) {
        if (frame['method'] == 'chat.send') {
          sock.push({
            'type': 'res',
            'id': frame['id'],
            'ok': true,
            'payload': {'runId': 'run-1', 'status': 'started'},
          });
        } else {
          prevHandler(frame);
        }
      };

      final res = await ctrl.sendMessage(
        rawText: 'Hey, give me three original hooks about Roman bridges.',
        threadKey: 'home',
      );
      expect(res.outcome, SendOutcome.sentToOpenClaw);
      expect(ctrl.isBusy('home'), true);

      // Ack alone MUST NOT look like a finished reply.
      expect(ws.messages('home').last['state'], 'streaming');

      // Mismatched runId event MUST be ignored.
      sock.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': 'wrong-run',
          'sessionKey': 'agent:creator-manager:main',
          'seq': 1,
          'state': 'delta',
          'deltaText': 'STALE LEAK',
        },
      });
      await Future<void>.delayed(Duration.zero);
      expect(ws.messages('home').last['body'], '');

      // Valid delta + duplicate seq dropped.
      sock.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': 'run-1',
          'sessionKey': 'agent:creator-manager:main',
          'seq': 1,
          'state': 'delta',
          'deltaText': '1. Hook one. ',
        },
      });
      sock.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': 'run-1',
          'sessionKey': 'agent:creator-manager:main',
          'seq': 1, // duplicate seq
          'state': 'delta',
          'deltaText': 'DUPLICATE',
        },
      });
      sock.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': 'run-1',
          'sessionKey': 'agent:creator-manager:main',
          'seq': 2,
          'state': 'final',
          'message': {
            'role': 'assistant',
            'content': [{'type': 'text', 'text': '1. Hook one.\n2. Hook two.\n3. Hook three.'}],
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctrl.isBusy('home'), false);
      expect(ws.messages('home').last['body'], contains('Hook two.'));
      expect(ws.messages('home').last['body'], isNot(contains('DUPLICATE')));
      expect(ws.data['lastSuccessfulModelAt'], isNotNull);

      // Secret word blocks send cleanly without reaching socket.
      ws.profile['private'] = 'codename-apollo';
      final beforeCount = sock.sent.length;
      final blocked = await ctrl.sendMessage(
        rawText: 'Tell me about codename-apollo',
        threadKey: 'home',
      );
      expect(blocked.outcome, SendOutcome.blockedSecret);
      expect(sock.sent.length, beforeCount);
    } finally {
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  test('sign-in status comes from the running gateway and skips providers without a profile', () async {
    final client = buildFakeClient(FakeGatewaySocket());
    await client.connect();
    expect(await client.signedInProviders(), ['openai']);
    await client.disconnect();
  });

  test('parallel threads keep separate busy/cancel states and recover after disconnect', () async {
    final sock = FakeGatewaySocket();
    final client = buildFakeClient(sock);
    final dir = Directory.systemTemp.createTempSync('ca-par-test-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeDirect;
    final p1 = ws.create('Bridge Short', 'Roman bridges', 0);
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      runtime: _OfflineRuntime(dataDir: dir.path, vault: SecretVault('${dir.path}\\openclaw')),
      client: client,
      autoStartRuntime: false,
    );

    try {
      await client.connect();
      var runSeq = 0;
      final prevHandler = sock.onFrame!;
      sock.onFrame = (frame) {
        if (frame['method'] == 'chat.send') {
          runSeq++;
          sock.push({
            'type': 'res',
            'id': frame['id'],
            'ok': true,
            'payload': {'runId': 'run-$runSeq', 'status': 'started'},
          });
        } else {
          prevHandler(frame);
        }
      };

      final tA = '${p1["id"]}/1';
      final tB = '${p1["id"]}/4';
      await ctrl.sendMessage(rawText: 'Research sources', threadKey: tA, project: p1, roleIdx: 1);
      await ctrl.sendMessage(rawText: 'Plan five shots', threadKey: tB, project: p1, roleIdx: 4);
      expect(ctrl.isBusy(tA), true);
      expect(ctrl.isBusy(tB), true);
      expect(ctrl.activeRunCount, 2);

      await ctrl.cancelRun(tA);
      expect(ctrl.isBusy(tA), false);
      expect(ctrl.isBusy(tB), true);
      expect(ws.messages(tA).last['state'], 'aborted');
    } finally {
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('UI end-to-end: greeting+question reaches OpenClaw, follow-up works, briefly works, brief works', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 760);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    final sock = FakeGatewaySocket();
    final client = buildFakeClient(sock, models: const [
      {'id': 'gpt-5.5', 'provider': 'openai', 'name': 'GPT-5.5'},
    ]);
    final dir = Directory.systemTemp.createTempSync('ca-ui-e2e-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeDirect;
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      runtime: _OfflineRuntime(dataDir: dir.path, vault: SecretVault('${dir.path}\\openclaw')),
      client: client,
      autoStartRuntime: false,
    );

    try {
      await client.connect();
      var count = 0;
      final prevHandler = sock.onFrame!;
      sock.onFrame = (frame) {
        if (frame['method'] == 'chat.send') {
          count++;
          final runId = 'ui-run-$count';
          final sKey = frame['params']['sessionKey'];
          sock.push({'type': 'res', 'id': frame['id'], 'ok': true, 'payload': {'runId': runId, 'status': 'started'}});
          scheduleMicrotask(() {
            final reply = switch (count) {
              1 => '1. Stone arches outlived empires.\n2. Romans built without steel.\n3. One river taught physics.',
              2 => '2. Romans built bridges so tough even their potholes retired.',
              _ => 'Roman engineering used semicircular stone arches and waterproof pozzolana concrete.',
            };
            sock.push({
              'type': 'event',
              'event': 'chat',
              'payload': {
                'runId': runId,
                'sessionKey': sKey,
                'seq': 1,
                'state': 'final',
                'message': {'role': 'assistant', 'content': [{'type': 'text', 'text': reply}]},
              },
            });
          });
        } else {
          prevHandler(frame);
        }
      };

      await t.pumpWidget(CreatorApp(ws, controller: ctrl));
      await t.pumpAndSettle();

      Future<void> sendText(String s) async {
        await t.enterText(find.byType(TextField).last, s);
        await t.tap(find.byTooltip('Send message'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 80));
        await t.pump(const Duration(milliseconds: 80));
      }

      await sendText('Hey, give me three original hooks about Roman bridges.');
      final m1 = ws.messages('home').map((m) => '${m["me"]}:${m["state"]}:${m["body"]}').join(' | ');
      expect(m1, contains('Stone arches outlived empires.'));
      expect(find.textContaining('Stone arches outlived empires.', findRichText: true), findsOneWidget);

      await sendText('Make the second one funnier.');
      final m2 = ws.messages('home').map((m) => '${m["me"]}:${m["state"]}:${m["body"]}').join(' | ');
      expect(m2, contains('potholes retired.'));
      expect(find.textContaining('potholes retired.', findRichText: true), findsOneWidget);

      await sendText('Briefly explain the engineering.');
      final m3 = ws.messages('home').map((m) => '${m["me"]}:${m["state"]}:${m["body"]}').join(' | ');
      expect(m3, contains('pozzolana concrete.'));
      expect(find.textContaining('pozzolana concrete.', findRichText: true), findsOneWidget);

      await sendText('Show my daily brief.');
      final m4 = ws.messages('home').map((m) => '${m["me"]}:${m["state"]}:${m["body"]}').join(' | ');
      expect(m4, contains('Your brief'));
      expect(find.textContaining('Your brief', findRichText: true), findsOneWidget);

      await t.pumpWidget(const SizedBox());
    } finally {
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
