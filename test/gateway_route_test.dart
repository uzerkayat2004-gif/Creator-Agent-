import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/run_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// The owner-gateway chat route against a local stand-in server, on a database
/// file so a restart can be played. No real gateway or model is contacted.
void main() {
  late Directory dir;
  late HttpServer server;
  late List<Map> received;
  // What the stand-in does with a chat request: 'ok', 'error', or 'drop'
  // (take the request, then close without answering).
  var mode = 'ok';

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('gateway-route');
    received = [];
    mode = 'ok';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final answers = <String, String>{};
    server.listen((request) async {
      final body = jsonDecode(await utf8.decodeStream(request)) as Map;
      void reply(int status, Map out) {
        request.response
          ..statusCode = status
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(out));
        request.response.close();
      }

      if (request.uri.path == '/v1/install') return reply(200, {'ok': true, 'token': 'install-token'});
      received.add(body);
      if (mode == 'drop') {
        (await request.response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      if (mode == 'error') return reply(429, {'ok': false, 'error': 'Monthly limit reached.'});
      final id = body['requestId'] as String;
      final text = answers[id] ??= 'Gateway reply ${answers.length + 1}';
      reply(200, {'ok': true, 'text': text, 'requestId': id});
    });
  });
  tearDown(() async {
    await server.close(force: true);
    dir.deleteSync(recursive: true);
  });

  (Workspace, AgentController) open() {
    final ws = Workspace(sqlite3.open('${dir.path}/creator.sqlite'));
    final ctrl = AgentController(workspace: ws, dataDir: dir.path, autoStart: false);
    ctrl.vault.write('gateway-url', 'http://127.0.0.1:${server.port}');
    return (ws, ctrl);
  }

  void close((Workspace, AgentController) app) {
    app.$2.dispose();
    app.$1.dispose();
  }

  List<Data> mine(Workspace ws) => ws.messages('home').where((m) => m['me'] == true).toList();
  List<Data> replies(Workspace ws) =>
      ws.messages('home').where((m) => m['me'] != true && m['origin'] == 'openclaw').toList();

  test('The request is saved under one id before it leaves, and the reply is tied to it', () async {
    final app = open();
    final (ws, ctrl) = app;
    final sent = await ctrl.sendMessage(rawText: 'Plan my week', threadKey: 'home', forceAi: true, messageId: 'ask-0001');
    expect(sent.outcome, SendOutcome.sentToAi);
    expect(received.single['requestId'], startsWith('ask-0001.'));
    final run = ctrl.runs.latest('ask-0001')!;
    expect(run.state, RunState.completed);
    expect(replies(ws).single['record'], run.id);
    expect(mine(ws).single['state'], 'sent');
    close(app);
  });

  test('The same request delivered again does not run or answer twice', () async {
    final app = open();
    final (ws, ctrl) = app;
    await ctrl.sendMessage(rawText: 'Plan my week', threadKey: 'home', forceAi: true, messageId: 'ask-0002');
    final again = await ctrl.sendMessage(rawText: 'Plan my week', threadKey: 'home', forceAi: true, messageId: 'ask-0002');
    expect(again.outcome, SendOutcome.failed);
    expect(received, hasLength(1));
    expect(mine(ws), hasLength(1));
    expect(replies(ws), hasLength(1));
    close(app);
  });

  test('An error answer is a known failure: retry is allowed and keeps the id', () async {
    final app = open();
    final (ws, ctrl) = app;
    mode = 'error';
    final failed = await ctrl.sendMessage(rawText: 'Plan my week', threadKey: 'home', forceAi: true, messageId: 'ask-0003');
    expect(failed.message, contains('Monthly limit'));
    expect(ctrl.runs.latest('ask-0003')!.state, RunState.failed);
    expect(replies(ws), isEmpty);
    mode = 'ok';
    final retry = await ctrl.sendMessage(
      rawText: 'Plan my week', threadKey: 'home', forceAi: true, retryUserMessageId: 'ask-0003',
    );
    expect(retry.outcome, SendOutcome.sentToAi);
    expect(received.map((r) => r['requestId']).toSet(), hasLength(1));
    expect(mine(ws), hasLength(1));
    expect(replies(ws), hasLength(1));
    close(app);
  });

  test('No answer is an unknown outcome: nothing resends it until the creator retries', () async {
    final app = open();
    final (ws, ctrl) = app;
    mode = 'drop';
    final lost = await ctrl.sendMessage(rawText: 'Plan my week', threadKey: 'home', forceAi: true, messageId: 'ask-0004');
    expect(lost.outcome, SendOutcome.failed);
    expect(lost.message, contains('may or may not'));
    expect(ctrl.runs.latest('ask-0004')!.state, RunState.needsConfirmation);
    mode = 'ok';
    // A duplicate delivery of the same request is not an informed retry.
    final dup = await ctrl.sendMessage(rawText: 'Plan my week', threadKey: 'home', forceAi: true, messageId: 'ask-0004');
    expect(dup.outcome, SendOutcome.failed);
    await ctrl.runChecks(DateTime(2026, 6, 8, 10));
    expect(received, hasLength(1));
    final retry = await ctrl.sendMessage(
      rawText: 'Plan my week', threadKey: 'home', forceAi: true, retryUserMessageId: 'ask-0004',
    );
    expect(retry.outcome, SendOutcome.sentToAi);
    expect(received, hasLength(2));
    expect(received.map((r) => r['requestId']).toSet(), hasLength(1), reason: 'the gateway can match it to the first');
    expect(mine(ws), hasLength(1));
    expect(replies(ws), hasLength(1));
    close(app);
  });

  test('Closing the app while waiting leaves one failed request, not a resend', () async {
    var app = open();
    mode = 'drop';
    final hold = Completer<void>();
    final sub = server; // The request is taken; the app closes before any answer.
    expect(sub.port, greaterThan(0));
    unawaited(app.$2.sendMessage(rawText: 'Plan my week', threadKey: 'home', forceAi: true, messageId: 'ask-0005')
        .whenComplete(hold.complete));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    app.$1.save();
    close(app);
    await hold.future;

    mode = 'ok';
    app = open();
    final (ws, ctrl) = app;
    expect(mine(ws).single['state'], 'error');
    expect(ctrl.runs.latest('ask-0005')!.state.ended || ctrl.runs.latest('ask-0005')!.state == RunState.needsConfirmation, isTrue);
    await ctrl.runChecks(DateTime(2026, 6, 8, 10));
    expect(received, hasLength(1), reason: 'startup does not send it again');
    close(app);
  });

  test('The gateway route applies the same privacy and pause rules as the local one', () async {
    final app = open();
    final (ws, ctrl) = app;
    ws.profile['private'] = 'bluebird';
    final blocked = await ctrl.sendMessage(rawText: 'Tell me about bluebird', threadKey: 'home', forceAi: true);
    expect(blocked.outcome, SendOutcome.blockedSecret);
    await ctrl.pauseAll();
    final paused = await ctrl.sendMessage(automated: true, rawText: 'Plan my week', threadKey: 'home', forceAi: true);
    expect(paused.outcome, SendOutcome.failed);
    expect(received, isEmpty);
    ws.data['chatRecall'] = false;
    ctrl.resumeAll();
    ws.add('home', 'Earlier marker zebra', me: true, origin: 'openclaw', state: 'sent');
    await ctrl.sendMessage(rawText: 'Plan my week', threadKey: 'home', forceAi: true);
    expect(jsonEncode(received.single), isNot(contains('zebra')));
    close(app);
  });

  test('With no gateway and no engine the draft is kept and nothing is sent', () async {
    final ws = Workspace(sqlite3.openInMemory());
    final ctrl = AgentController(workspace: ws, dataDir: dir.path, autoStart: false);
    final out = await ctrl.sendMessage(rawText: 'Plan my week', threadKey: 'home', forceAi: true);
    expect(out.outcome, SendOutcome.engineUnavailable);
    expect(received, isEmpty);
    ctrl.dispose();
    ws.dispose();
  });
}
