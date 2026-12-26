import 'dart:convert';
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
  test('MOD-04 a used-up plan offers waiting or another plan, and never switches by itself', () async {
    const google = 'antigravity-cli/gemini-helium-high';
    final dir = Directory.systemTemp.createTempSync('failure-');
    final ws = Workspace.disk(dir.path)
      ..chatMode = chatModeDirect
      ..data['activeOpenClawModel'] = google;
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
    await app.startEngine();
    Future<void> settle() async {
      for (var i = 0; i < 200 && app.isBusy('home'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }

    int prompts() => File('${dir.path}/provider.log').readAsLinesSync().where((l) => l.contains('"prompt"')).length;

    ws.add('home', 'Earlier note', me: true, state: 'sent');
    await app.sendMessage(rawText: 'Review my quota plan', threadKey: 'home', forceAi: true);
    await settle();
    final asked = ws.messages('home').lastWhere((m) => m['me'] == true)['id'].toString();
    expect(ws.messages('home').last['state'], 'error');
    expect(ws.messages('home').last['errorDetail'], contains('plan limit'));
    expect(app.activeModel, google);
    expect(prompts(), 1);

    expect(app.otherModel, isNull, reason: 'no other plan is signed in');
    app.authStatus = const AccountStatus(openAi: Connection.signedIn, google: Connection.signedIn);
    expect(app.otherModel!.name, 'ChatGPT');
    expect(app.activeModel, google);

    final at = DateTime(2030, 5, 2, 12);
    app.retryLater('home', asked, at: at);
    await app.runWaitingRetries(at.subtract(const Duration(minutes: 1)));
    expect(prompts(), 1);
    await app.runWaitingRetries(at);
    await settle();
    expect(prompts(), 2);
    expect(app.retryTime('home', asked), isNull, reason: 'one retry only');
    await app.runWaitingRetries(at.add(const Duration(hours: 1)));
    expect(prompts(), 2);

    app.retryLater('home', asked, at: at);
    app.cancelRetry('home');
    await app.runWaitingRetries(at);
    expect(prompts(), 2);
    expect(ws.messages('home').where((m) => m['me'] == true), hasLength(2));
    expect(ws.messages('home').first['body'], 'Earlier note');
  });

  test('MOD-02 another model answers one message or checks one reply, and the usual one stays', () async {
    final dir = Directory.systemTemp.createTempSync('review-');
    final ws = Workspace.disk(dir.path);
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
    const google = 'antigravity-cli/gemini-helium-high';
    ws.data['activeOpenClawModel'] = google;
    await app.startEngine();
    app.authStatus = const AccountStatus(openAi: Connection.signedIn, google: Connection.signedIn);
    List<String> prompts() => [
      for (final l in File('${dir.path}/provider.log').readAsLinesSync())
        if (jsonDecode(l) case {'kind': 'prompt', 'text': final String text}) text,
    ];
    Future<void> say(String text, [String? model]) async {
      await app.sendMessage(rawText: text, threadKey: 'home', forceAi: true, model: model);
      for (var i = 0; i < 200 && app.isBusy('home'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }

    await say('Remember the blue plan');
    await say('Name the green plan', app.otherModel!.model);
    expect(app.activeModel, google);
    expect('${ws.messages('home').last['route']}', startsWith('openai/'));
    await say('Which plans did I mention');
    expect('${ws.messages('home').last['route']}', google);
    expect(prompts().last, contains('Name the green plan'), reason: 'the usual model missed that message');

    final reply = ws.add('home', 'We cut setup from eight steps to three.', state: 'complete', origin: 'openclaw');
    expect(await app.secondOpinion('home', '${reply['id']}'), isNull);
    expect(prompts().last, contains('eight steps to three'));
    expect(prompts().last, isNot(contains('blue plan')));
    expect(ws.messages('home').last['source'], 'Second opinion · ChatGPT');
    expect(app.activeModel, google);
    expect(File('${dir.path}/provider.log').readAsLinesSync().lastWhere((l) => l.contains('"start"')),
        isNot(contains('mcp_servers')), reason: 'a reviewer gets no tools');

    ws.profile['private'] = 'Northwind';
    final secret = ws.add('home', 'Northwind signed today.', state: 'complete', origin: 'openclaw');
    final before = prompts().length;
    expect(await app.secondOpinion('home', '${secret['id']}'), contains('Nothing was sent'));
    expect(prompts().length, before);
  });

  test('JOB-05 pausing stops scheduled work, and missed work is skipped on resume', () async {
    final dir = Directory.systemTemp.createTempSync('pause-');
    final ws = Workspace.disk(dir.path);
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
    ws.add('home', 'Finished work', me: false, state: 'complete');
    final time = DateTime(2030, 5, 2, 12);
    Map<String, dynamic> job(String cadence, String first) => {
      'id': cadence, 'thread': 'home', 'prompt': 'Check in', 'cadence': cadence, 'enabled': true,
      'minute': 9 * 60, 'firstDay': first, 'model': app.activeModel,
    };
    app.schedules
      ..add(job('Every day', '2030-05-01'))
      ..add(job('Once', '2030-05-01'));
    await app.pauseAll();
    await app.runChecks(time);
    expect(app.schedules.every((j) => j['lastDay'] == null), isTrue);
    app.resumeAll(time);
    expect(app.schedules.any((j) => app.dueTurn(j, time)), isFalse);
    expect(app.schedules.last['enabled'], isFalse);
    expect(app.dueTurn(app.schedules.first, time.add(const Duration(days: 1))), isTrue);
    expect(ws.messages('home').any((m) => m['body'] == 'Finished work'), isTrue);
  });

  test('SEC-03 paid API keys never reach the plan programs', () {
    final names = const _FakePrograms('').environment.keys.map((k) => k.toUpperCase());
    expect(names.where((k) => k.endsWith('_API_KEY') && RegExp('OPENAI|CODEX|GEMINI|GOOGLE|ANTHROPIC').hasMatch(k)), isEmpty);
  });
}
