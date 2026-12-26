import 'openclaw_test.dart' show FakeGatewaySocket, buildFakeClient;

import 'dart:io';

import 'package:creator_agent/main.dart';
import 'package:material_ui/material_ui.dart';

import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Workspace ws;
  late AgentController ctrl;
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('creator-continuity-');
    ws = Workspace(sqlite3.openInMemory());
    ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      autoStartRuntime: false,
    );
  });
  tearDown(() {
    ctrl.dispose();
    ws.dispose();
    dir.deleteSync(recursive: true);
  });
  void turn(String key, String text, {bool me = true}) {
    ws.add(
      key,
      text,
      me: me,
      origin: 'openclaw',
      state: me ? 'sent' : 'complete',
    );
  }

  test(
    'next provider request remembers the previous conversation after restart',
    () {
      turn('home', 'My history series is called Bronze Compass.');
      turn('home', 'The first episode can explore Roman roads.', me: false);
      ws.save();
      final reloaded = AgentController(
        workspace: Workspace(ws.db),
        dataDir: dir.path,
        autoStartRuntime: false,
      );
      final prompt = reloaded.buildScopedPrompt(
        'What was the name of my series?',
        null,
        0,
      );
      reloaded.dispose();
      expect(prompt, contains('Bronze Compass'));
      expect(prompt, contains('Roman roads'));
    },
  );
  test('relevant older decision beats unrelated recent memory', () {
    ws.saveMemory(category: 'decision', text: 'For cricket use the blue kit');
    for (var i = 0; i < 9; i++) {
      ws.saveMemory(category: 'lesson', text: 'Podcast sound check $i');
    }
    expect(
      ctrl.buildScopedPrompt('What did we decide about cricket?', null, 0),
      contains('blue kit'),
    );
  });

  test(
    'Correction retains history and forgetting suppresses original exchanges',
    () {
      for (final name in ['Copper Sky', 'Ivory Road']) {
        turn('home', 'My series is $name');
        ws.learnFromTurn('home', ws.messages('home').last);
        turn('home', 'I will use $name.', me: false);
      }
      expect(ws.memoryItems, hasLength(2));
      expect(ws.memoryItems.last['status'], 'historical');
      final prompt = ctrl.buildScopedPrompt(
        'Which series are we making?',
        null,
        0,
      );
      expect(prompt, contains('Ivory Road'));
      expect(prompt, isNot(contains('Copper Sky')));
      expect(
        ctrl.buildScopedPrompt('What was the previous series?', null, 0),
        contains('Copper Sky'),
      );
      ws.forgetMemory(ws.memoryItems.first['id']);
      expect(
        ctrl.buildScopedPrompt('Which series?', null, 0),
        isNot(contains('Ivory Road')),
      );
    },
  );
  test('Private local notes, protected messages, failed output and unrelated projects stay out', () {
    final a = ws.create('Roman roads', 'A short', 0),
        b = ws.create('Caves', 'A short', 0);
    final key = '${a["id"]}/1';
    ws.profile['private'] = 'secretseal';
    turn(key, 'Roads secretseal');
    ws.add(
      key,
      'Roads myPrivateNote',
      origin: 'local',
      me: true,
      state: 'local',
    );
    ws.add(key, 'Roads failedResponse', origin: 'openclaw', state: 'error');
    turn('${b["id"]}/1', 'Roads otherProject');
    turn('${a["id"]}/0', 'Roads thisProject');
    ws.saveMemory(
      category: 'decision',
      text: 'Roads privateMemory',
      isPrivate: true,
    );
    final prompt = ctrl.buildScopedPrompt('Roads', a, 1);
    expect(prompt, contains('thisProject'));
    for (final v in [
      'secretseal',
      'myPrivateNote',
      'failedResponse',
      'otherProject',
      'privateMemory',
    ]) {
      expect(prompt, isNot(contains(v)));
    }
    ws.data['chatRecall'] = false;
    expect(
      ctrl.buildScopedPrompt('Roads', a, 1),
      isNot(contains('thisProject')),
    );
  });
  test(
    'Sunday check-in runs once, catches up after restart and is local',
    () async {
      final t = DateTime(2026, 6, 7, 10);
      ws.data['offerDailyBrief'] = false;
      await ctrl.runChecks(t);
      expect(ws.messages('home'), isEmpty);
      ws.data['offerDailyBrief'] = true;
      await ctrl.runChecks(t.subtract(const Duration(hours: 2)));
      expect(ws.messages('home'), isEmpty);
      await ctrl.runChecks(t);
      expect(ws.messages('home').single['origin'], 'local');
      expect(Workspace(ws.db).checkIn(t), isFalse);
      await ctrl.runChecks(t.add(const Duration(days: 1)));
      expect(ws.messages('home'), hasLength(2));
    },
  );
  test(
    'A scheduled OpenClaw turn waits offline then delivers once with context',
    () async {
      final t = DateTime(2026, 6, 8, 10);
      final sock = FakeGatewaySocket();
      final client = buildFakeClient(sock);
      final bot = AgentController(
        workspace: ws,
        dataDir: dir.path,
        client: client,
        autoStartRuntime: false,
      );
      try {
        ws.data['activeOpenClawModel'] = 'antigravity-cli/example';
        turn('home', 'Coffee series idea');
        final job = bot.scheduleTurn(
          title: 'Report',
          prompt: 'Plan an episode',
          minute: 540,
          key: 'home',
          cadence: 'Every day',
          asOf: t.subtract(const Duration(hours: 2)),
        );
        await bot.runChecks(t);
        expect(job['status'], 'Waiting for OpenClaw');
        await client.connect();
        final handler = sock.onFrame!;
        sock.onFrame = (f) {
          if (f['method'] == 'chat.send') {
            sock.push({
              'type': 'res',
              'id': f['id'],
              'ok': true,
              'payload': {'runId': 'timer-run', 'status': 'started'},
            });
          } else {
            handler(f);
          }
        };
        await bot.runChecks(t);
        final req = sock.sent.where((v) => v['method'] == 'chat.send').single;
        expect(req['params']['message'], contains('Coffee series idea'));
        sock.push({
          'type': 'event',
          'event': 'chat',
          'payload': {
            'state': 'final',
            'runId': 'timer-run',
            'sessionKey': 'agent:creator-manager:main',
            'seq': 1,
            'message': {
              'role': 'assistant',
              'content': [
                {'type': 'text', 'text': 'Ready to record'},
              ],
            },
          },
        });
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await bot.runChecks(t);
        expect(ws.messages('home').last['body'], contains('Ready to record'));
        expect(job['status'], contains('Completed'));
        expect(
          sock.sent.where((v) => v['method'] == 'chat.send'),
          hasLength(1),
        );
        ws.data['activeOpenClawModel'] = 'other';
        await bot.runChecks(t.add(const Duration(days: 1)));
        expect(job['enabled'], isFalse);
      } finally {
        bot.dispose();
      }
    },
  );

  test('Deadline alert appears once per day and respects opt out', () async {
    final t = DateTime(2026, 8, 20, 10);
    ws.data['offerDailyBrief'] = false;
    ws.data['ideaPrompt'] = false;
    ws.task('Review the film', due: t);
    await ctrl.runChecks(t);
    await ctrl.runChecks(t);
    expect(ws.messages('home').single['body'], contains('Review the film'));
    expect(Workspace(ws.db).alertIfDue(t), isFalse);
    ws.data['localAlerts'] = false;
    await ctrl.runChecks(t.add(const Duration(days: 1)));
    expect(ws.messages('home'), hasLength(1));
  });
  for (final width in [390.0, 1200.0]) {
    testWidgets('Recall and check-in controls work at $width', (tester) async {
      tester.view.physicalSize = Size(width, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      turn('home', 'My series is Star trail');
      await tester.pumpWidget(CreatorApp(ws, controller: ctrl));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Create or quick actions'));
      await tester.pumpAndSettle();
      final memory = find.textContaining('What I remember');
      await tester.ensureVisible(memory.first);
      await tester.tap(memory.first);
      await tester.pumpAndSettle();
      expect(find.text('Manage memory'), findsOneWidget);
      await tester.tap(find.text('Check-ins'));
      await tester.pumpAndSettle();
      expect(find.text('Daily brief in Main Chat'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
