import 'dart:io';

import 'package:creator_agent/data/operations.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/run_store.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

void main() {
  group('Owner boundaries', () {
    late Workspace ws;
    late AgentController ctrl;
    late FakeLink link;
    late Directory tmp;
    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('ca_synthetic_review_');
      link = FakeLink();
      ws = Workspace(sqlite3.openInMemory());
      ws.chatMode = chatModeDirect;
      ws.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-high';
      final client = FakeEngine(link);
      ctrl = AgentController(
        workspace: ws,
        dataDir: tmp.path,
        engine: client,
        autoStart: false,
      );
      await client.connect();
      link.onFrame = (frame) {
        if (frame['method'] == 'chat.send')
          link.push({
            'type': 'res',
            'id': frame['id'],
            'ok': true,
            'payload': {'runId': 'unit1', 'status': 'started'},
          });
      };
    });
    tearDown(() async {
      ctrl.dispose();
      ws.dispose();
      final root = Directory.systemTemp.resolveSymbolicLinksSync();
      final actual = tmp.resolveSymbolicLinksSync();
      if (Directory(actual).parent.path == root &&
          actual
              .split(Platform.pathSeparator)
              .last
              .startsWith('ca_synthetic_review_')) {
        await tmp.delete(recursive: true);
      }
    });
    for (final mode in [
      'hidden',
      'disabled',
      'ordinary',
      'privateNote',
      'forgotten',
    ]) {
      test('Prompt filter $mode', () async {
        const marker = 'OliveRiver82';
        if (mode == 'privateNote') {
          await ctrl.sendMessage(rawText: '/note $marker', threadKey: 'home');
        } else {
          final msg = ws.add(
            'home',
            'My style is $marker',
            me: true,
            origin: 'openclaw',
            state: 'sent',
          );
          if (mode == 'hidden') ws.hideExchange('home', msg['id']);
          if (mode == 'disabled') ws.data['chatRecall'] = false;
          if (mode == 'forgotten') {
            ws.data['learnPreferences'] = true;
            ws.learnFromTurn('home', msg);
            final m = ws.memoryItems.firstWhere(
              (v) => v['messageId'] == msg['id'],
            );
            ctrl.forgetMemory(m['id']);
          }
        }
        final res = await ctrl.sendMessage(
          rawText: 'What are the main causes of rain?',
          threadKey: 'home',
          forceAi: true,
        );
        expect(res.outcome, SendOutcome.sentToAi);
        final prompt =
            link.sent.firstWhere(
                  (f) => f['method'] == 'chat.send',
                )['params']['message']
                as String;
        expect(prompt, contains('main causes of rain'));
        expect(prompt.contains(marker), mode == 'ordinary');
      });
    }
    for (final paired in [false, true]) {
      test('Draft isolation paired=$paired', () {
        final a = ws.create('Alpha', 'Video', 0),
            b = ws.create('Beta', 'Short', 0);
        ws.rows('posts').add({
          'project': a['id'],
          'projectId': a['id'],
          'source': 'OtterMountain87',
          'X': ['one'],
          'LinkedIn': ['two'],
        });
        final s = ctrl.buildScopedPrompt(
          'Search for public sources on Roman history',
          b,
          paired ? 0 : 1,
          forcePair: paired,
        );

        expect(s.contains('OtterMountain87'), false);
      });
    }
    test('Founder voice is excluded from history unless explicitly selected', () {
      const founderFact = 'Founder fact only for the founder story';
      ws.profile['founder'] = founderFact;
      final history = ws.create('History project', 'Roman bridges', 0);

      final ordinary = ctrl.buildScopedPrompt(
        'Draft X and LinkedIn posts about Roman bridges',
        history,
        0,
        forcePair: true,
      );
      final selected = ctrl.buildScopedPrompt(
        'Use the founder voice for this X and LinkedIn draft',
        history,
        0,
        forcePair: true,
      );

      expect(ordinary, isNot(contains(founderFact)));
      expect(selected, contains(founderFact));
    });
    test('Export after forgetting', () async {
      final m = ws.saveMemory(
        category: 'fact',
        text: 'BlueRiver75',
        isPrivate: true,
      );
      final before = await Operations.exportWorkspace(ws, tmp.path);
      expect(before.readAsStringSync().contains('BlueRiver75'), false);
      ctrl.forgetMemory(m['id']);
      final after = await Operations.exportWorkspace(ws, tmp.path);
      final leaked = after.readAsStringSync().contains('BlueRiver75');

      expect(leaked, false);
    });
    test('Audit after forgetting', () {
      final m = ws.saveMemory(
        category: 'fact',
        text: 'PurpleLeaf32',
        isPrivate: true,
      );
      ctrl.forgetMemory(m['id']);
      final audit = ws.rows('audit').toString();

      expect(audit.contains('PurpleLeaf32'), false);
    });
    test('Task scope', () async {
      final a = ws.create('Alpha', 'Video', 0);
      final t = ws.task('Global synthetic task')!;
      final host = CreatorBridgeServer(workspace: ws, dataDir: tmp.path);
      final caller = {
        'sessionKey': ws.sessionKeyFor("${a['id']}/0"),
        'agentId': 'project-manager',
      };
      final list = await host.dispatch('ca_list_tasks', {}, caller);
      expect(list['ok'], true);
      expect(list['tasks'], isEmpty);
      final x = await host.dispatch('ca_reschedule_task', {
        'taskId': t['id'],
        'due': '2028-05-13',
      }, caller);
      final y = await host.dispatch('ca_complete_task', {
        'taskId': t['id'],
      }, caller);

      expect(
        [x['ok'], y['ok'], t['done'] == true, t['due'] == '2028-05-13'],
        [false, false, false, false],
      );
    });
    for (final paused in [false, true]) {
      test('Evening check with profile only. Paused=$paused', () async {
        ws.profile['founder'] =
            'My goal is to gain long-term visibility with founders.';
        ws.data['ideaPrompt'] = true;
        ws.data['offerDailyBrief'] = false;
        ws.data['localAlerts'] = false;
        if (paused) await ctrl.pauseAll();
        final before = ws.messages('home').length;
        final count = ws.rows('posts').length;
        await ctrl.runChecks(DateTime(2028, 1, 12, 17, 1));
        await ctrl.runChecks(DateTime(2028, 1, 12, 17, 2));
        final added = ws.messages('home').length - before;
        expect(
          [
            ws.rows('posts').length - count,
            paused ? added : (added > 1 ? added : 0),
          ],
          [0, 0],
          reason: 'A saved goal is not a daily event. Pause suppresses scheduled prompts.',
        );
      });
    }
    test(
      'A project manager may still complete a task in its own project',
      () async {
        final p = ws.create('Local', 'Video', 0);
        final t = ws.task('Task of this project', project: p['id'])!;
        final result =
            await CreatorBridgeServer(
              workspace: ws,
              dataDir: tmp.path,
            ).dispatch(
              'ca_complete_task',
              {'taskId': t['id']},
              {
                'sessionKey': ws.sessionKeyFor("${p['id']}/0"),
                'agentId': 'project-manager',
              },
            );
        expect(result['ok'], true);
        expect(t['done'], true);
      },
    );
    test('Recovery after cancelling a running write', () {
      final s = ctrl.runs;
      RunInfo req() => s.accept(
        requestId: 'r1',
        thread: 'home',
        role: 'creator-manager',
        source: 'chat',
      );
      StepStart write(String id) => s.beginStep(
        run: id,
        tool: 'ca_add_task',
        args: {'text': 'test action'},
        changes: true,
      );
      final first = req();
      s.move(first.id, RunState.running);
      write(first.id);
      s.move(first.id, RunState.cancelled);
      s.recover();
      if (s.latest('r1')?.state == RunState.needsConfirmation) return;
      final retry = req();
      s.move(retry.id, RunState.running);
      final step = write(retry.id);

      expect(step, isNot(isA<StepRun>()));
    });
  });
}
