import 'dart:io';

import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakePrograms extends AccountBackend {
  const _FakePrograms(this.log);
  final String log;

  @override
  File? locate(Account account) => File('provider');

  @override
  Future<Process> start(Account account, List<String> args, {String? directory, Map<String, String> extra = const {}}) =>
      Process.start(
        Platform.isWindows ? 'python' : 'python3',
        ['${Directory.current.path}/test/fake_provider.py', ...args],
        workingDirectory: directory,
        environment: {'FAKE_PROVIDER_LOG': log, ...extra},
      );
}

void main() {
  test('JOB-03 the PC runs a phone request once, and a cut-off one is not run again', () async {
    final dir = Directory.systemTemp.createTempSync('phone-ask-');
    final ws = Workspace.disk(dir.path)
      ..chatMode = chatModeDirect
      ..data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-high';
    final app = AgentController(
      workspace: ws,
      dataDir: dir.path,
      engine: CreatorEngine(dataDir: dir.path, backend: _FakePrograms('${dir.path}/provider.log')),
      autoStart: false,
    );
    addTearDown(() async {
      await app.engine.stop();
      app.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    });
    // A linked phone keeps the id its caller follows, so a call can read the reply aloud.
    ws.data['phoneLink'] = <String, dynamic>{'reader': true, 'shared': <String, dynamic>{'on': true}};
    await app.sendMessage(rawText: 'Plan my week', threadKey: 'home', messageId: 'spoken-1', forceAi: true);
    expect(ws.findMessageById('home', 'spoken-1')?['ask'], isTrue);
    ws.data['phoneLink'] = <String, dynamic>{'shared': <String, dynamic>{'on': true}};
    ws.messages('home').clear();
    await app.startEngine();
    final asks = app.phoneLink.shared.asks;
    asks['one'] = <String, dynamic>{
      'text': 'I cut setup from eight steps to three. Draft X and LinkedIn.',
      'thread': 'home', 'at': now(), 'status': 'queued',
    };
    for (var i = 0; i < 100 && asks['one']['status'] != 'done'; i++) {
      await app.runPhoneAsks();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(asks['one']['status'], 'done');
    expect(asks['one']['reply'], isNotEmpty);
    await app.runPhoneAsks();
    expect(ws.messages('home').where((m) => m['me'] == true), hasLength(1));

    asks['two'] = <String, dynamic>{
      'text': 'Again', 'thread': 'home', 'at': now(), 'status': 'started', 'from': ws.messages('home').length,
    };
    await app.runPhoneAsks();
    expect(asks['two']['status'], 'failed');
    expect(ws.messages('home').where((m) => m['me'] == true), hasLength(1));
  });
}
