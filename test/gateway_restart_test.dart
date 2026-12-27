import 'dart:async';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/run_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

final _hasNode = () {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}();

/// The real gateway program on this machine, with only its hosted model
/// replaced (test/fixtures/gateway_model_stub.mjs). The gateway is killed while
/// it holds a chat request and started again, so its memory of that request is
/// gone. The app's data is a file, so the app can be closed and opened again.
void main() {
  test('A chat answer lost in a gateway restart stays unknown, is never resent by itself, and a creator retry runs it once', () async {
    final dir = Directory.systemTemp.createTempSync('gateway-restart-');
    final log = File('${dir.path}/model.log')..writeAsStringSync('');
    final hold = File('${dir.path}/hold')..writeAsStringSync('');
    final probe = await ServerSocket.bind('127.0.0.1', 0);
    final port = probe.port;
    await probe.close();
    late Process node;
    Future<void> startGateway() async {
      node = await Process.start('node', [
        '--import', './test/fixtures/gateway_model_stub.mjs', 'gateway/src/server.mjs',
      ], environment: {
        'PORT': '$port', 'GATEWAY_DATA_DIR': '${dir.path}/gw', 'GATEWAY_WORKER': '0',
        'OPENAI_API_KEY': 'synthetic-key', 'STUB_MODEL_LOG': log.path, 'STUB_MODEL_HOLD': hold.path,
      });
      for (var i = 0; i < 60; i++) {
        try {
          (await Socket.connect('127.0.0.1', port)).destroy();
          return;
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
      fail('The gateway did not start.');
    }

    int modelCalls() => log.readAsLinesSync().where((l) => l.trim().isNotEmpty).length;
    (Workspace, AgentController) open() {
      final ws = Workspace(sqlite3.open('${dir.path}/creator.sqlite'));
      final ctrl = AgentController(workspace: ws, dataDir: dir.path, autoStart: false);
      ctrl.vault.write('gateway-url', 'http://127.0.0.1:$port');
      return (ws, ctrl);
    }

    void close((Workspace, AgentController) app) {
      app.$2.dispose();
      app.$1.dispose();
    }

    List<Data> mine(Workspace ws) => ws.messages('home').where((m) => m['me'] == true).toList();
    List<Data> replies(Workspace ws) =>
        ws.messages('home').where((m) => m['me'] != true && m['origin'] == 'openclaw').toList();

    await startGateway();
    addTearDown(() async {
      node.kill(ProcessSignal.sigkill);
      await node.exitCode;
      dir.deleteSync(recursive: true);
    });

    var app = open();
    final pending = app.$2.sendMessage(rawText: 'Plan my week', threadKey: 'home', forceAi: true, messageId: 'gw-restart-0001');
    for (var i = 0; i < 100 && modelCalls() == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(modelCalls(), 1, reason: 'the gateway passed the request to its model');
    node.kill(ProcessSignal.sigkill);
    await node.exitCode;
    final lost = await pending;
    expect(lost.outcome, SendOutcome.failed);
    expect(lost.message, contains('may or may not'));
    expect(app.$2.runs.latest('gw-restart-0001')!.state, RunState.needsConfirmation);

    // The gateway comes back without any memory of the request.
    hold.deleteSync();
    await startGateway();
    await app.$2.runChecks(DateTime(2026, 6, 8, 10));
    close(app);
    app = open();
    var (ws, ctrl) = app;
    await ctrl.runChecks(DateTime(2026, 6, 8, 10, 5));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(modelCalls(), 1, reason: 'neither the restart nor routine checks sent it again');
    expect(ctrl.runs.latest('gw-restart-0001')!.state, RunState.needsConfirmation);
    expect(mine(ws).single['state'], 'error');
    expect(replies(ws), isEmpty);

    // The same request delivered again is not an informed retry.
    final dup = await ctrl.sendMessage(rawText: 'Plan my week', threadKey: 'home', forceAi: true, messageId: 'gw-restart-0001');
    expect(dup.outcome, SendOutcome.failed);
    expect(modelCalls(), 1);

    // The creator retries: it runs once, under the same message.
    final retry = await ctrl.sendMessage(
      rawText: 'Plan my week', threadKey: 'home', forceAi: true, retryUserMessageId: 'gw-restart-0001',
    );
    expect(retry.outcome, SendOutcome.sentToAi);
    expect(modelCalls(), 2);
    expect(replies(ws).single['body'], contains('Plan my week'));
    expect(mine(ws), hasLength(1));
    expect(ctrl.runs.latest('gw-restart-0001')!.state, RunState.completed);

    // Retrying again after the answer sends nothing.
    final again = await ctrl.sendMessage(
      rawText: 'Plan my week', threadKey: 'home', forceAi: true, retryUserMessageId: 'gw-restart-0001',
    );
    expect(again.outcome, SendOutcome.failed);
    expect(modelCalls(), 2);
    expect(replies(ws), hasLength(1));
    close(app);
  }, skip: !_hasNode, timeout: const Timeout(Duration(minutes: 2)));
}
