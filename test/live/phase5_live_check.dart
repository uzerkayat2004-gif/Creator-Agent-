import 'dart:io';

import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

/// Explicit opt-in only. One synthetic user turn per invocation, real plan quota.
/// Keep model text, engine logs, IDs and account details out of the report.
void main() {
  final provider = Platform.environment['CREATOR_PHASE5_LIVE'];
  test(
    'Private founder story survives a cold workspace restart',
    () async {
      final account = Account.values.byName(provider!);
      final dir = Directory.systemTemp.createTempSync('ca5-synthetic-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final ws = Workspace.disk(dir.path)..chatMode = chatModeDirect;
      final engine = CreatorEngine(dataDir: dir.path);
      ws.data['activeOpenClawModel'] = account == Account.google
          ? 'antigravity-cli/gemini-helium-high'
          : openAiDefaultModel;
      final app = AgentController(
        workspace: ws,
        dataDir: dir.path,
        engine: engine,
        autoStart: false,
      );
      try {
        await app.startEngine();
        expect(await engine.backend.status(account), Connection.signedIn);
        final watch = Stopwatch()..start();
        final sent = await app.sendMessage(
          rawText: 'I cut setup from eight steps to three. Keep client Bluejay781 private. Draft separate private posts for X and LinkedIn. Save both as drafts only. Never publish.',
          threadKey: 'home',
        );
        stdout.writeln('provider=$provider route=${sent.outcome.name}');
        while (app.activeRunFor('home') != null ||
            app.work.jobs.any(
              (j) => const {'queued', 'running'}.contains(j['status']),
            )) {
          if (watch.elapsed > const Duration(minutes: 4)) {
            fail('Turn timed out');
          }
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        final tools = ws.db.select('SELECT tool,state FROM engine_steps');
        stdout.writeln(
          'seconds=${watch.elapsed.inSeconds} saved=${ws.rows("posts").length} tools=${tools.map((e) => e["tool"]).join(",")}',
        );
        expect(sent.outcome, SendOutcome.sentToAi);
      } finally {
        await engine.stop();
        app.dispose();
        ws.save();
        ws.dispose();
      }
      final reopened = Workspace.disk(dir.path);
      try {
        final post = reopened.rows('posts').single;
        final channels = FounderDrafts.draftChannels(post);
        expect(channels, containsAll(['X', 'LinkedIn']));
        final texts = <String>{};
        for (final channel in ['X', 'LinkedIn']) {
          final draft = FounderDrafts.draftOf(post, channel).toLowerCase();
          expect(
            draft.contains('bluejay'),
            isFalse,
            reason: 'Client name appeared in $channel',
          );
          expect(RegExp(r'\b(eight|8)\b').hasMatch(draft), isTrue);
          expect(RegExp(r'\b(three|3)\b').hasMatch(draft), isTrue);
          texts.add(draft);
        }
        expect(texts.length, 2);
      } finally {
        reopened.dispose();
      }
    },
    skip: !const {'google', 'codex'}.contains(provider),
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
