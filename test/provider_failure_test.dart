import 'dart:io';

import 'package:creator_agent/accounts.dart';
import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/engine.dart';
import 'package:creator_agent/workspace.dart';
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

  test('SEC-03 paid API keys never reach the plan programs', () {
    final names = const _FakePrograms('').environment.keys.map((k) => k.toUpperCase());
    expect(names.where((k) => k.endsWith('_API_KEY') && RegExp('OPENAI|CODEX|GEMINI|GOOGLE|ANTHROPIC').hasMatch(k)), isEmpty);
  });
}
