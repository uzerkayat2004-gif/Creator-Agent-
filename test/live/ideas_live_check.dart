import 'dart:io';

import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

/// Explicit opt-in only. One synthetic user turn per invocation, real plan quota.
/// Keep model text, engine logs, IDs and account details out of the report.
void main() {
  final provider = Platform.environment['CREATOR_IDEAS_LIVE'];
  test(
    'One live suggestion with an isolated chat',
    () async {
      final account = Account.values.byName(provider!);
      final dir = Directory.systemTemp.createTempSync('ca5-synthetic-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final ws = Workspace.disk(dir.path)..chatMode = chatModeDirect;
      ws.data['offerDailyBrief'] = false;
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
          rawText: 'What are the best thing like what are the best content we can produce today?',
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
        final last = ws.messages('home').last;
        expect(last['state'], 'complete');
        expect(ws.rows('publications'), isEmpty);
        expect(tools, isNotEmpty);
        stdout.writeln(last['body']);
      } finally {
        await engine.stop();
        app.dispose();
        ws.save();
        ws.dispose();
      }
    },
    skip: provider != 'google',
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
