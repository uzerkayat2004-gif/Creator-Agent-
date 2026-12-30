import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/engine/creator_ops.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

/// Scripted stand-ins for the Google and ChatGPT programs. No account is used.
class _FakePrograms extends AccountBackend {
  const _FakePrograms(this.log);
  final String log;

  @override
  File? locate(Account account) => File('provider');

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
  test('Main Chat founder story through release review and restart', () async {
    var at = DateTime(2026, 12, 1, 12);
    final dir = Directory.systemTemp.createTempSync('first-proof-');
    late Workspace ws;
    late AgentController app;

    Future<void> open(String model) async {
      ws = Workspace.disk(dir.path);
      ws.chatMode = chatModeDirect;
      ws.data['activeOpenClawModel'] = model;
      app = AgentController(
        workspace: ws,
        dataDir: dir.path,
        engine: CreatorEngine(
          dataDir: dir.path,
          backend: _FakePrograms('${dir.path}/provider.log'),
        ),
        autoStart: false,
      );
      app.timeNow = () => at;
      await app.startEngine();
    }

    Future<void> close() async {
      await app.engine.stop();
      app.dispose();
      ws.save();
      ws.dispose();
    }

    Future<Data> ask(String text) async {
      final sent = await app.sendMessage(
        rawText: text,
        threadKey: 'home',
        forceAi: true,
      );
      expect(sent.outcome, SendOutcome.sentToAi, reason: sent.message);
      for (var i = 0; i < 200 && app.activeRunFor('home') != null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      return ws
          .messages('home')
          .lastWhere(
            (m) => m['me'] != true && m['source'] == 'Creator manager',
          );
    }

    addTearDown(() async {
      await close();
      dir.deleteSync(recursive: true);
    });
    const google = 'antigravity-cli/gemini-helium-high';
    await open(google);
    final drafted = await ask(
      'I cut setup from eight steps to three. Keep the client private. Draft X and LinkedIn.',
    );
    expect(drafted['body'], 'Saved two private drafts.');

    final post = ws.rows('posts').single;
    expect(FounderDrafts.draftChannels(post), containsAll(['X', 'LinkedIn']));
    ws.reviewDraft(post, 'X', keep: true);
    final desk = app.releaseDesk;
    final x = desk.prepare(
      post,
      'X',
      account: 'demo',
      at: desk.resolve('tomorrow at 8 pm'),
    );
    desk.decide(x, 'approve');
    await app.sendMessage(rawText: 'release status', threadKey: 'home');
    expect(
      ws
          .messages('home')
          .any((m) => m['body'].toString().contains('scheduled')),
      isTrue,
    );
    expect(ws.draftReview(post, 'LinkedIn'), isNot('approved'));
    await close();
    at = DateTime(2026, 12, 2, 20);
    await open(google);
    await app.runChecks();
    final o = app.releaseDesk;
    final job = o.jobs.single;
    expect(job['state'], 'rehearsed', reason: job['reason']);
    at = at.add(const Duration(days: 1));
    o.measure(job, {'views': 10, 'comments': 2});
    o.triage(job, 'Please shorten the intro.');
    o.learn(job, o.suggestion(job));
    expect(
      o.nextDecision('general', 'demo', 'x', mode: 'rehearsal'),
      isNotNull,
    );
    expect(o.nextDecision('general', 'demo', 'x'), isNull);
    expect(ws.releases, isEmpty);
    final folder = Platform.environment['PHASE4_EVIDENCE'];
    if (folder != null) {
      final file = File('$folder/story.json')..createSync(recursive: true);
      file.writeAsStringSync(
        const JsonEncoder.withIndent('  ')
            .convert({'synthetic': true, 'job': job, 'decisions': o.decisions}),
      );
    }
  });
}
