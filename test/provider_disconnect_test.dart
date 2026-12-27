import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:sqlite3/sqlite3.dart';

const google = 'antigravity-cli/gemini-helium-high';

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

/// The app's own chat path, with the real engine and stand-in provider
/// programs: what a disconnect and a correction do to the chat on this device.
void main() {
  late Directory dir;
  late String log;
  late Workspace ws;
  late CreatorEngine engine;
  late AgentController ctrl;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ca-disconnect-');
    log = '${dir.path}/provider.log';
    ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeDirect;
    ws.data['activeOpenClawModel'] = google;
    engine = CreatorEngine(dataDir: dir.path, backend: _FakePrograms(log));
    ctrl = AgentController(workspace: ws, dataDir: dir.path, engine: engine, autoStart: false);
    await engine.start();
  });

  tearDown(() async {
    await engine.stop();
    ctrl.dispose();
    ws.dispose();
    for (var tries = 0; ; tries++) {
      try {
        dir.deleteSync(recursive: true);
        break;
      } on FileSystemException {
        if (tries == 20) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });

  List<Map> starts() => [
    for (final line in File(log).readAsLinesSync())
      if ((jsonDecode(line) as Map)['kind'] == 'start') jsonDecode(line) as Map,
  ];
  bool resumed(Map start) => (start['args'] as List).contains('--conversation');

  Future<void> say(String text) async {
    final result = await ctrl.sendMessage(rawText: text, threadKey: 'home', forceAi: true);
    expect(result.outcome, SendOutcome.sentToAi);
    for (var i = 0; i < 200 && ctrl.isBusy('home'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(ctrl.isBusy('home'), isFalse);
  }

  List<String> history() => [for (final m in ws.messages('home')) '${m['body']}'];

  test('Signing out and changing account keeps the chat on this device and starts fresh with the provider', () async {
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    await say('What are the main causes of rain?');
    await say('And of snow?');
    expect(resumed(starts().last), isFalse, reason: 'one open program served both');
    expect(starts(), hasLength(1));
    final before = history();
    expect(before, containsAll(['What are the main causes of rain?', 'Reply 1', 'And of snow?', 'Reply 2']));

    await engine.accountSeen(Account.google, Connection.signedOut);
    expect(history(), before, reason: 'a disconnect removes nothing from the chat');
    expect(engine.remembers(ws.sessionKeyFor('home'), google), isFalse);

    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'b');
    await say('And of hail?');
    expect(history(), containsAll([...before, 'And of hail?']));
    expect(starts(), hasLength(2));
    expect(resumed(starts().last), isFalse, reason: 'account B does not get account A\'s conversation');
  });

  test('Hiding an exchange ends the provider conversation before the next message', () async {
    await say('My launch code word is OliveRiver82.');
    await say('What are the main causes of rain?');
    expect(starts(), hasLength(1), reason: 'positive control: the chat continues in one program');

    final told = ws.messages('home').firstWhere((m) => '${m['body']}'.contains('OliveRiver82'));
    ws.hideExchange('home', told['id']);
    await say('And of snow?');
    expect(starts(), hasLength(2));
    expect(resumed(starts().last), isFalse, reason: 'the provider chat that saw the hidden text is not continued');
    final prompts = [
      for (final line in File(log).readAsLinesSync())
        if ((jsonDecode(line) as Map)['kind'] == 'prompt') '${(jsonDecode(line) as Map)['text']}',
    ];
    expect(prompts.last, isNot(contains('OliveRiver82')));
  });
}
