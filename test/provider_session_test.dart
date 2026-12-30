import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;

const google = 'antigravity-cli/gemini-helium-high';
const chatGpt = 'openai/default';
const home = CreatorEngine.homeSession;
const project = 'agent:researcher:p1';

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

/// Whether a chat resumes with its provider across account, privacy and
/// restart changes. The provider programs are local stand-ins.
void main() {
  late Directory dir;
  late String log;
  late CreatorEngine engine;

  CreatorEngine open() => CreatorEngine(dataDir: dir.path, backend: _FakePrograms(log));

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ca-session-');
    log = '${dir.path}/provider.log';
    engine = open();
    await engine.start();
  });

  tearDown(() async {
    await engine.stop();
    engine.dispose();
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
  bool resumed(Map start) {
    final args = (start['args'] as List).join(' ');
    return args.contains('--conversation') || args.contains('resume');
  }

  Future<void> ask(String text, {String model = google, String session = home, CreatorEngine? on}) async {
    final e = on ?? engine;
    final done = Completer<void>();
    final sub = e.chatEvents.where((x) => x.sessionKey == session).listen((event) {
      if (event.state != 'delta' && !done.isCompleted) done.complete();
    });
    await e.chatSend(sessionKey: session, agentId: session == home ? 'creator-manager' : 'researcher', message: text, model: model);
    await done.future.timeout(const Duration(seconds: 20));
    await sub.cancel();
  }

  test('The same account keeps its chat across checks', () async {
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    await ask('one');
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    expect(engine.remembers(home, google), isTrue);
    await ask('two');
    expect(starts(), hasLength(1), reason: 'the open program was kept');
  });

  test('A to B to A never resumes a chat under another account', () async {
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    await ask('for A');
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'b');
    expect(engine.remembers(home, google), isFalse);
    await ask('for B');
    expect(resumed(starts().last), isFalse);
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    expect(engine.remembers(home, google), isFalse, reason: "B's chat is not handed back to A");
    await ask('for A again');
    expect(resumed(starts().last), isFalse);
    expect(starts(), hasLength(3));
  });

  test('Signing out ends the resume, and signing in again starts fresh', () async {
    await engine.accountSeen(Account.codex, Connection.signedIn);
    await ask('one', model: chatGpt);
    expect(engine.remembers(home, chatGpt), isTrue);
    await engine.accountSeen(Account.codex, Connection.signedOut);
    expect(engine.remembers(home, chatGpt), isFalse);
    await engine.accountSeen(Account.codex, Connection.signedIn);
    await ask('two', model: chatGpt);
    expect(resumed(starts().last), isFalse);
  });

  test('A sign-in started in the app ends the resume even with no address to compare', () async {
    await engine.accountSeen(Account.codex, Connection.signedIn);
    await ask('one', model: chatGpt);
    accountSignIns.add(Account.codex);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(engine.remembers(home, chatGpt), isFalse);
    await engine.accountSeen(Account.codex, Connection.signedIn);
    expect(engine.remembers(home, chatGpt), isFalse);
  });

  test('A failed check changes nothing', () async {
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    await ask('one');
    await engine.accountSeen(Account.google, Connection.failed);
    await engine.accountSeen(Account.google, Connection.checking);
    expect(engine.remembers(home, google), isTrue);
  });

  test('Changing one provider leaves the other and its chats alone', () async {
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    await engine.accountSeen(Account.codex, Connection.signedIn);
    await ask('one');
    await ask('one', model: chatGpt, session: project);
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'b');
    expect(engine.remembers(home, google), isFalse);
    expect(engine.remembers(project, chatGpt), isTrue);
  });

  test('A privacy change ends the resume in every chat, warm or after a restart', () async {
    engine.privacyStamp = 'v1';
    await ask('one');
    await ask('one', session: project);
    engine.privacyStamp = 'v2';
    expect(engine.remembers(home, google), isFalse);
    await ask('two');
    expect(resumed(starts().last), isFalse, reason: 'the open program was replaced');

    await engine.stop();
    final next = open();
    await next.start();
    next.privacyStamp = 'v2';
    expect(next.remembers(home, google), isTrue);
    expect(next.remembers(project, google), isFalse, reason: 'saved under v1');
    next.privacyStamp = 'v3';
    expect(next.remembers(home, google), isFalse);
    await next.stop();
    next.dispose();
  });

  test('The account is remembered across a restart', () async {
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    await ask('one');
    await engine.stop();
    final next = open();
    await next.start();
    await next.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    expect(next.remembers(home, google), isTrue);
    await next.accountSeen(Account.google, Connection.signedIn, identity: 'b');
    expect(next.remembers(home, google), isFalse);
    await next.stop();
    next.dispose();
  });

  test('A chat saved by an older version, with no account on record, starts fresh', () async {
    await engine.stop();
    Directory(engine.rootDir).createSync(recursive: true);
    File('${engine.rootDir}/sessions.json').writeAsStringSync(jsonEncode({home: {'google': 'google-chat-9'}}));
    final next = open();
    await next.start();
    expect(next.remembers(home, google), isFalse);
    await next.stop();
    next.dispose();
  });

  test('Unreadable saved links start every chat fresh', () async {
    await ask('one');
    await engine.stop();
    File('${engine.rootDir}/sessions.json').writeAsStringSync('{broken');
    final next = open();
    await next.start();
    expect(next.remembers(home, google), isFalse);
    await ask('two', on: next);
    expect(resumed(starts().last), isFalse);
    await next.stop();
    next.dispose();
  });

  test('The saved file holds a fingerprint, never the address', () async {
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'fingerprint1');
    await ask('one');
    final saved = File('${engine.rootDir}/sessions.json').readAsStringSync();
    expect(saved, isNot(contains('@')));
    expect(saved, contains('fingerprint1'));
  });
}
