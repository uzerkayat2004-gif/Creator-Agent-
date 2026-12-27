import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/engine/model_record.dart';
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
  test('Two private drafts, one shortened, survive a restart and a model switch', () async {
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
        engine: CreatorEngine(dataDir: dir.path, backend: _FakePrograms('${dir.path}/provider.log')),
        autoStart: false,
      );
      await app.startEngine();
    }

    Future<void> close() async {
      await app.engine.stop();
      app.dispose();
      ws.save();
      ws.dispose();
    }

    Future<Data> ask(String text) async {
      final sent = await app.sendMessage(rawText: text, threadKey: 'home', forceAi: true);
      expect(sent.outcome, SendOutcome.sentToAi, reason: sent.message);
      for (var i = 0; i < 200 && app.activeRunFor('home') != null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      return ws.messages('home').lastWhere((m) => m['me'] != true && m['source'] == 'Creator manager');
    }

    const google = 'antigravity-cli/gemini-helium-high';
    await open(google);
    final drafted = await ask('I cut setup from eight steps to three. Keep the client private. Draft X and LinkedIn.');
    expect(drafted['body'], 'Saved two private drafts.');
    expect(drafted['skills'], ['privacy filtering', 'promotion novelty']);
    final linkedIn = List.of(ws.rows('posts').single['LinkedIn'] as List);
    final firstX = (ws.rows('posts').single['X'] as List).single;
    expect((await ask('Shorten only X.'))['body'], 'Shortened X only.');
    await close();

    await open(google);
    final why = (await ask('Why do those openings differ?'))['body'].toString();
    expect(why, contains('X opens on the number, LinkedIn on the decision'));
    await close();

    await open('openai/default');
    final after = (await ask('Why do those openings differ?'))['body'].toString();
    expect(after, allOf(contains('X was: $firstX'), contains('X is now: Eight setup steps. Now three.')));
    expect(after, contains('LinkedIn versions: 1'));

    expect(app.engine.records.proof(google), ModelProof.usedTools);
    expect(app.engine.records.proof('openai/default'), ModelProof.usedTools);
    final post = ws.rows('posts').single;
    expect(post['X'], [firstX, 'Eight setup steps. Now three.']);
    expect(post['LinkedIn'], linkedIn);
    expect(ws.approvals, isEmpty, reason: 'nothing was queued to publish');
    final replies = ws.auditLog.where((a) => a['action'] == 'ai_reply').toList();
    expect(replies.map((a) => a['destination']).toSet(), {'Google', 'ChatGPT'});
    expect(replies.every((a) => '${a['cost']}'.contains('plan')), isTrue);
    final tools = [
      for (final m in ws.messages('home'))
        for (final step in (m['steps'] as List? ?? const [])) step['tool'],
    ];
    expect(tools.where((t) => t == 'ca_record_draft'), hasLength(1));
    expect(tools.toSet(), {'ca_record_draft', 'ca_list_recent_drafts', 'ca_revise_draft'}, reason: 'no search or browsing');
    final started = [
      for (final line in File('${dir.path}/provider.log').readAsLinesSync())
        if ((jsonDecode(line) as Map)['kind'] == 'start') jsonDecode(line)['args'] as List,
    ];
    expect(started.any((a) => a.contains('exec')) && started.any((a) => !a.contains('exec')), isTrue);
    await close();
    dir.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 1)));
}
