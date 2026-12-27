import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/ui/connect.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/engine/model_record.dart';
import 'package:creator_agent/tools/tool_server.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;

const google = 'antigravity-cli/gemini-helium-high';
const home = CreatorEngine.homeSession;

class _FakePrograms extends AccountBackend {
  const _FakePrograms(this.log, {this.installed = true});
  final String log;
  final bool installed;

  @override
  File? locate(Account account) => installed ? File('provider') : null;

  @override
  Future<Process> start(
    Account account,
    List<String> args, {
    String? directory,
    Map<String, String> extra = const {},
  }) => Process.start(
    Platform.isWindows ? 'python' : 'python3',
    ['${Directory.current.path}/test/fake_provider.py', ...args],
    workingDirectory: directory,
    environment: {'FAKE_PROVIDER_LOG': log, ...extra},
  );
}

void main() {
  late Directory dir;
  late String log;
  late CreatorEngine engine;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ca-engine-');
    log = '${dir.path}/provider.log';
    engine = CreatorEngine(dataDir: dir.path, backend: _FakePrograms(log));
    await engine.start();
  });

  tearDown(() async {
    await engine.stop();
    engine.dispose();
    // Windows keeps a stopped program's folder locked for a moment.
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

  List<Map> records(String kind) => File(log).existsSync()
      ? [
          for (final line in File(log).readAsLinesSync())
            if ((jsonDecode(line) as Map)['kind'] == kind) jsonDecode(line) as Map,
        ]
      : [];

  Future<List<EngineChatEvent>> ask(String text, {String model = google, CreatorEngine? on}) async {
    final e = on ?? engine;
    final events = <EngineChatEvent>[];
    final done = Completer<void>();
    final sub = e.chatEvents.listen((event) {
      events.add(event);
      if (event.state != 'delta' && !done.isCompleted) done.complete();
    });
    await e.chatSend(sessionKey: home, agentId: 'creator-manager', message: text, model: model);
    await done.future.timeout(const Duration(seconds: 20));
    await sub.cancel();
    return events;
  }

  test('it is ready at once, with no program started', () {
    expect(engine.isReady, isTrue);
    expect(records('start'), isEmpty);
  });

  test('without a provider it asks for setup instead of failing later', () async {
    final bare = CreatorEngine(dataDir: dir.path, backend: _FakePrograms(log, installed: false));
    await bare.start();
    expect(bare.phase, EnginePhase.missing);
    await expectLater(
      bare.chatSend(sessionKey: home, agentId: 'creator-manager', message: 'hi', model: google),
      throwsA(isA<EngineException>()),
    );
    bare.dispose();
  });

  test('one open program answers every message, and only the last step is the reply', () async {
    final first = await ask('one');
    expect(first.last.state, 'final');
    expect(first.last.messageText, 'Reply 1');
    expect(first.where((e) => e.state == 'delta').last.deltaText, startsWith('Reply'));
    expect((await ask('two')).last.messageText, 'Reply 2');

    expect(records('start'), hasLength(1));
    final prompts = records('prompt').map((r) => r['text'] as String).toList();
    expect(prompts.first, contains('[Creator Agent · Creator manager]'));
    expect(prompts.last, 'two');
  });

  test('warming opens the program so the message does not have to', () async {
    await engine.warm(sessionKey: home, agentId: 'creator-manager', model: google);
    await ask('hello');
    expect(records('start'), hasLength(1));
  });

  test('a restarted app continues the same conversation', () async {
    await ask('one');
    await engine.stop();
    final next = CreatorEngine(dataDir: dir.path, backend: _FakePrograms(log));
    await next.start();
    expect(next.remembers(home, google), isTrue);
    await ask('again', on: next);
    expect(records('start').last['args'], containsAllInOrder(['--conversation', 'google-chat-1']));
    await next.stop();
    next.dispose();
  });

  test('a model is only trusted for what it has really done here', () async {
    ModelProof proof(String m) => engine.records.proof(m);
    expect(proof(google), ModelProof.untried);
    await ask('hello');
    expect(proof(google), ModelProof.answered);
    expect(proof('${googlePrefix}other-model'), ModelProof.untried);
    await ask('quota');
    expect(proof(google), ModelProof.limited);
    await ask('signed out', model: openAiDefaultModel);
    expect(proof(openAiDefaultModel), ModelProof.signedOut);
    await ask('again');
    final reopened = ModelRecords(File('${engine.rootDir}/models.json'));
    expect(reopened.proof(google), ModelProof.answered);
    expect(reopened.lastReply(google), isNotNull);
    expect(modelProofText(reopened, google), contains('sends your messages to Google'));
  });

  test('forgetting drops the provider conversation', () async {
    await ask('one');
    expect(engine.remembers(home, google), isTrue);
    await engine.forgetConversations();
    expect(engine.remembers(home, google), isFalse);
    await ask('two');
    expect(records('start').last['args'], isNot(contains('--conversation')));
  });

  test('a reply that never ends is stopped, however busy it looks', () async {
    final strict = CreatorEngine(
      dataDir: dir.path,
      backend: _FakePrograms(log),
      turnLimit: const Duration(seconds: 2),
    );
    await strict.start();
    final events = await ask('babble', on: strict);
    expect(events.length, greaterThan(3));
    expect(events.last.errorMessage, contains('stopped responding'));
    await strict.stop();
    strict.dispose();
  });

  test('stopping a reply frees the chat for the next message', () async {
    await engine.chatSend(sessionKey: home, agentId: 'creator-manager', message: 'wait', model: google);
    await expectLater(
      engine.chatSend(sessionKey: home, agentId: 'creator-manager', message: 'x', model: google),
      throwsA(isA<EngineException>()),
    );
    await engine.chatAbort(home);
    expect((await ask('next')).last.state, 'final');
  });

  test('a crash and a used-up plan give a clear error, and the next message works', () async {
    expect((await ask('crash')).last.state, 'error');
    expect((await ask('quota')).last.errorMessage, contains('plan limit'));
    expect((await ask('fine')).last.state, 'final');
  });

  test('a conversation the provider dropped is forgotten so a retry starts fresh', () async {
    // A chat saved the usual way, whose conversation the provider then lost.
    expect((await ask('hello')).last.state, 'final');
    await engine.stop();
    final saved = File('${dir.path}/engine/sessions.json');
    final all = jsonDecode(saved.readAsStringSync()) as Map;
    (all[home] as Map)['google'] = 'lost-conversation';
    saved.writeAsStringSync(jsonEncode(all));
    final next = CreatorEngine(dataDir: dir.path, backend: _FakePrograms(log));
    await next.start();
    final failed = await ask('hello', on: next);
    expect(failed.last.errorMessage, contains('could not be reopened'));
    expect(next.remembers(home, google), isFalse);
    expect((await ask('hello', on: next)).last.state, 'final');
    await next.stop();
    next.dispose();
  });

  test('ChatGPT replies, resumes its thread and reports a missing sign-in', () async {
    expect((await ask('hi', model: openAiDefaultModel)).last.messageText, 'Hello from ChatGPT');
    await ask('more', model: openAiDefaultModel);
    expect(records('start').last['args'], containsAllInOrder(['resume', 'codex-thread-1', '-']));
    final out = await ask('signed out', model: openAiDefaultModel);
    expect(out.last.errorMessage, contains('signed out'));
  });

  test('providers never get shell, file or network permissions', () {
    final args = CreatorEngine.googleArguments(google);
    final denied = jsonDecode(args[args.indexOf('--settings') + 1])['permissions']['deny'];
    expect(denied, containsAll(['command(*)', 'read_file(*)', 'write_file(*)', 'mcp(*)']));
    expect(args, isNot(contains('--effort')));
    expect(
      CreatorEngine.codexArguments('openai/gpt-5.5', '/tmp', effort: 'low'),
      containsAllInOrder(['-s', 'read-only', '--disable', 'shell_tool', '-m', 'gpt-5.5']),
    );
    expect(() => CreatorEngine.googleArguments('antigravity-cli/--mode'), throwsA(isA<EngineException>()));
    expect(() => CreatorEngine.codexArguments('openai/-c', '/tmp'), throwsA(isA<EngineException>()));
  });

  test('both providers use the app tools as their own chat, and the key dies with it', () async {
    final ran = <(String, String)>[];
    final server = ToolServer((session, tool, args) async {
      ran.add((session, tool));
      return {'ok': true, 'tasks': ['Film the intro']};
    });
    await server.start();
    addTearDown(server.stop);
    engine.tools = server;
    expect((await ask('use tool ca_list_tasks')).last.messageText, contains('Film the intro'));
    expect((await ask('use tool ca_list_tasks', model: 'openai/default')).last.messageText, contains('Film the intro'));
    expect(ran, [(home, 'ca_list_tasks'), (home, 'ca_list_tasks')]);
    // Back on Google after ChatGPT, the tools still answer.
    expect((await ask('use tool ca_list_tasks')).last.messageText, contains('Film the intro'));

    final settings = jsonDecode(
      CreatorEngine.googleArguments(google, tools: true)[4],
    )['permissions'] as Map;
    expect(settings['allow'], ['mcp(creator/*)']);
    expect(settings['deny'], containsAll(['command(*)', 'write_file(*)']));
  });

  test('routine schedules match the right minutes', () {
    final weekdays = CronTime.parse('30 9 * * 1-5')!;
    expect(weekdays.matches(DateTime(2026, 12, 25, 9, 30)), isTrue);
    expect(weekdays.matches(DateTime(2026, 12, 26, 9, 30)), isFalse);
    expect(weekdays.matches(DateTime(2026, 12, 25, 9, 31)), isFalse);
    expect(CronTime.parse('*/15 * * * *')!.matches(DateTime(2026, 1, 1, 4, 45)), isTrue);
    expect(CronTime.parse('0 9 * * 7')!.matches(DateTime(2026, 12, 27, 9)), isTrue);
    for (final bad in ['', '61 * * * *', '* * * *', 'a b c d e', '*/0 * * * *']) {
      expect(CronTime.parse(bad), isNull, reason: bad);
    }
  });
}
