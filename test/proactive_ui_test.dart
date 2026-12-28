import 'dart:async';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/ui/activity_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

void main() {
  late Directory dir;
  late Workspace ws;
  late AgentController bot;
  late FakeLink link;
  late FakeEngine engine;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('proactive-ui-');
    ws = Workspace(sqlite3.openInMemory());
    ws.data['activeOpenClawModel'] = 'antigravity-cli/example';
    link = FakeLink();
    engine = FakeEngine(link);
    bot = AgentController(
      workspace: ws,
      dataDir: dir.path,
      engine: engine,
      autoStart: false,
    );
    await engine.connect();
    ws.data['offerDailyBrief'] = false;
    ws.data['localAlerts'] = false;
  });

  tearDown(() {
    bot.dispose();
    ws.dispose();
    dir.deleteSync(recursive: true);
  });

  void configureView(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget activityApp() => MaterialApp(
    theme: ThemeData.light(useMaterial3: true),
    home: Scaffold(
      body: ActivityPanel(
        workspace: ws,
        controller: bot,
        onOpenThread: (_) {},
        onOpenTools: () {},
        onOpenModels: () {},
        onOpenApprovals: () {},
        onChanged: () {},
      ),
    ),
  );

  Data addMissedReport() {
    final project = ws.create('Report project', 'Plan the report', 0);
    ws.startBrief(project, 'Report');
    return bot.scheduleTurn(
      title: 'Report',
      prompt: 'Plan Report',
      minute: 540,
      key: '${project['id']}/0',
      cadence: 'Every day',
      asOf: DateTime(2026, 6, 7, 12),
    );
  }

  Future<void> missReport(Data schedule) async {
    await bot.runChecks(DateTime(2026, 6, 8, 15));
    expect(schedule['decision'], 'missed');
  }

  testWidgets('Activity lists automations and shows a schedule last result', (
    tester,
  ) async {
    configureView(tester, const Size(1100, 900));
    final schedule = addMissedReport();
    expect(
      bot.addRoutine(
        name: 'Evening routine',
        cronExpr: '0 17 * * *',
        timeZone: 'local',
        prompt: 'Review recent work',
      ),
      isNull,
    );

    await tester.pumpWidget(activityApp());
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Automations'));
    await tester.tap(find.text('Automations'));
    await tester.pumpAndSettle();

    expect(find.text('Morning check-in'), findsOneWidget);
    expect(find.text('Evening prompt'), findsOneWidget);
    expect(find.text('Report'), findsOneWidget);
    expect(find.text('Evening routine'), findsOneWidget);

    await missReport(schedule);
    final lastRun = ws.lastRun('schedule:${schedule['id']}')!;
    expect(lastRun['changed'], 'Nothing was sent.');

    await tester.pumpWidget(activityApp());
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Automations'));
    await tester.tap(find.text('Automations'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Report'));
    await tester.tap(find.text('Report'));
    await tester.pumpAndSettle();
    expect(find.text('Changed · ${lastRun['changed']}'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Needs-you decision can be skipped', (tester) async {
    configureView(tester, const Size(1100, 900));
    final schedule = addMissedReport();
    await missReport(schedule);

    await tester.pumpWidget(activityApp());
    await tester.pumpAndSettle();
    expect(find.textContaining('was missed'), findsOneWidget);

    await tester.ensureVisible(find.widgetWithText(TextButton, 'Skip'));
    await tester.tap(find.widgetWithText(TextButton, 'Skip'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(activityApp());
    await tester.pumpAndSettle();

    expect(find.textContaining('was missed'), findsNothing);
    expect(bot.schedules.single['status'], 'Skipped by you');
    expect(link.sent.where((f) => f['method'] == 'chat.send'), isEmpty);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Needs-you decision can run now exactly once', (tester) async {
    configureView(tester, const Size(1100, 900));
    final schedule = addMissedReport();
    await missReport(schedule);

    link.onFrame = (frame) {
      if (frame['method'] != 'chat.send') return;
      final id = frame['id'];
      final params = frame['params'] as Map;
      link.push({
        'type': 'res',
        'id': id,
        'ok': true,
        'payload': {'runId': 'run-$id', 'status': 'started'},
      });
      Timer(
        const Duration(milliseconds: 2),
        () => link.push({
          'type': 'event',
          'event': 'chat',
          'payload': {
            'runId': 'run-$id',
            'sessionKey': params['sessionKey'],
            'seq': 1,
            'state': 'final',
            'message': {
              'role': 'assistant',
              'content': [
                {'type': 'text', 'text': 'Done.'},
              ],
            },
          },
        }),
      );
    };

    await tester.pumpWidget(activityApp());
    await tester.pumpAndSettle();
    expect(find.textContaining('was missed'), findsOneWidget);

    await tester.ensureVisible(find.widgetWithText(TextButton, 'Run now'));
    await tester.tap(find.widgetWithText(TextButton, 'Run now'));
    await tester.pumpAndSettle();

    expect(link.sent.where((f) => f['method'] == 'chat.send'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Pause all work toggles to resume scheduled work', (
    tester,
  ) async {
    configureView(tester, const Size(1100, 900));
    await tester.pumpWidget(activityApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pause all work'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(activityApp());
    await tester.pumpAndSettle();
    expect(bot.allPaused, isTrue);
    expect(find.text('Resume scheduled work'), findsOneWidget);

    await tester.tap(find.text('Resume scheduled work'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(activityApp());
    await tester.pumpAndSettle();
    expect(bot.allPaused, isFalse);
    expect(find.text('Pause all work'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Today sidebar does not duplicate manager guidance', (
    tester,
  ) async {
    configureView(tester, const Size(1280, 900));
    ws.task('Send the sponsor script', due: DateTime.now());
    ws.task('Tidy the desk');
    final step = ws.rankedSteps(DateTime.now()).first;
    expect(step.say, 'Finish “Send the sponsor script”. It is due today.');
    expect(step.why.first, 'The deadline is today.');

    await tester.pumpWidget(CreatorApp(ws, controller: bot));
    await tester.pumpAndSettle();

    expect(find.text(step.say), findsNothing);
    expect(find.text('Why · ${step.why.first}'), findsNothing);
    expect(find.text('Your work'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });
}
