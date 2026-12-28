import 'dart:async';
import 'dart:io';

import 'package:creator_agent/data/proactive.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

/// The local manager with a clock the test controls, through the real
/// workspace file, controller and dispatch.
void main() {
  late Directory dir;
  late Workspace ws;
  late AgentController bot;
  late FakeLink link;
  late FakeEngine engine;

  void open({bool connect = true}) {
    ws = Workspace(sqlite3.open('${dir.path}/creator.sqlite'));
    ws.data['activeOpenClawModel'] = 'antigravity-cli/example';
    link = FakeLink();
    engine = FakeEngine(link);
    bot = AgentController(
      workspace: ws,
      dataDir: dir.path,
      engine: engine,
      autoStart: false,
    );
    // The AI accepts each turn and finishes it at once.
    link.onFrame = (f) {
      if (f['method'] != 'chat.send') return;
      link.push({
        'type': 'res',
        'id': f['id'],
        'ok': true,
        'payload': {'runId': 'run-${f['id']}', 'status': 'started'},
      });
      Timer(
        const Duration(milliseconds: 2),
        () => link.push({
          'type': 'event',
          'event': 'chat',
          'payload': {
            'runId': 'run-${f['id']}',
            'sessionKey': f['params']['sessionKey'],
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
  }

  void close() {
    ws.save();
    bot.dispose();
    ws.dispose();
  }

  Future<void> restart({bool connect = true}) async {
    close();
    open();
    if (connect) await engine.connect();
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('proactive');
    open();
    await engine.connect();
    // Each test turns on only what it examines.
    ws.data['offerDailyBrief'] = false;
    ws.data['localAlerts'] = false;
  });
  tearDown(() {
    close();
    dir.deleteSync(recursive: true);
  });

  // One pass of checks, then time for the AI to finish what it was sent.
  Future<void> check([DateTime? at]) async {
    await bot.runChecks(at);
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }

  Future<void> creatorMessage(
    DateTime at, {
    String threadKey = 'home',
    String text = 'Plan the next video',
    bool automated = false,
    Data? project,
  }) async {
    bot.timeNow = () => at;
    await bot.sendMessage(
      rawText: text,
      threadKey: threadKey,
      project: project,
      forceAi: true,
      automated: automated,
      deviceOnly: true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }

  List<Map<String, dynamic>> sends() =>
      link.sent.where((f) => f['method'] == 'chat.send').toList();
  List<Data> home([String source = '']) => ws
      .messages('home')
      .where(
        (m) => m['me'] != true && (source.isEmpty || m['source'] == source),
      )
      .toList();
  bool firstBrief(DateTime at) => ws.checkIn(at, onFirstMessage: true);
  // Each schedule has its own project chat, so one turn never waits on another.
  Data daily(
    String title, {
    int minute = 540,
    DateTime? asOf,
    String cadence = 'Every day',
  }) {
    final project = ws.create(title, 'Plan $title', 0);
    ws.startBrief(project, title);
    return bot.scheduleTurn(
      title: title,
      prompt: 'Plan $title',
      minute: minute,
      key: '${project['id']}/0',
      cadence: cadence,
      asOf: asOf ?? DateTime(2026, 6, 7, 12),
    );
  }
  // The app closed after the request was saved, before any answer.
  void cutOff(Data job) {
    job['status'] = 'Dispatching';
    job['occurrence'] = 'sched-${job['id']}-2026-06-08';
    job['lastDay'] = '2026-06-08';
    ws.add(
      '${job['thread']}',
      '${job['prompt']}',
      me: true,
      origin: 'local',
      state: 'sending',
      clientMessageId: job['occurrence'],
    );
  }

  List<Attention> decisions(DateTime t) =>
      ws.attention(t).where((a) => a.key.startsWith('decision-')).toList();

  final mon = DateTime(2026, 6, 8); // a Monday

  group('Clock and duplicate callbacks', () {
    test('scheduled checks do not post a morning brief', () async {
      ws.data['offerDailyBrief'] = true;
      await Future.wait([
        bot.runChecks(mon.add(const Duration(hours: 8, minutes: 59))),
        bot.runChecks(mon.add(const Duration(hours: 9))),
        bot.runChecks(mon.add(const Duration(hours: 9, seconds: 30))),
      ]);
      expect(home('Morning brief'), isEmpty);
      expect(ws.automationRuns.where((r) => r['automation'] == 'morning'), isEmpty);
    });

    test('the first home message posts one Morning brief before its reply', () async {
      ws.data['offerDailyBrief'] = true;
      ws.data['dailyMinute'] = 540;
      ws.data['quietHoursStart'] = 22;
      ws.data['quietHoursEnd'] = 7;
      final at = mon.add(const Duration(hours: 2));

      await creatorMessage(at);

      final briefs = home('Morning brief');
      expect(briefs, hasLength(1));
      expect('${briefs.single["body"]}', isNot(contains('Last brief run')));
      final messages = ws.messages('home');
      final briefIndex = messages.indexOf(briefs.single);
      expect(messages.first['me'], true);
      expect(briefIndex, greaterThan(0));
      expect(briefIndex, lessThan(messages.length - 1));
      expect(ws.lastRun('morning')?['trigger'], 'The first home message of the day.');

      await creatorMessage(at, text: 'Plan another video');
      expect(home('Morning brief'), hasLength(1));
    });

    test('automated and project-thread messages do not trigger a Morning brief', () async {
      ws.data['offerDailyBrief'] = true;
      final at = mon.add(const Duration(hours: 10));
      await creatorMessage(at, automated: true);
      final project = ws.create('Video project', 'Plan a video', 0);
      await creatorMessage(
        at,
        threadKey: '${project['id']}/0',
        project: project,
      );
      expect(home('Morning brief'), isEmpty);
    });

    test('Pause All suppresses the first-message brief', () async {
      ws.data['offerDailyBrief'] = true;
      final at = mon.add(const Duration(hours: 10));
      await bot.pauseAll();
      await creatorMessage(at);
      expect(home('Morning brief'), isEmpty);
    });

    test(
      'every automation states its contract and can be paused on its own',
      () {
        daily('Report');
        bot.addRoutine(
          name: 'Hourly',
          cronExpr: '0 * * * *',
          timeZone: 'local',
          prompt: 'Check',
        );
        final all = ws.automations();
        expect(
          all.map((a) => a.id),
          containsAll(['morning', 'evening', 'alerts', 'retry']),
        );
        expect(
          all.where(
            (a) => a.id.startsWith('schedule:') || a.id.startsWith('routine:'),
          ),
          hasLength(2),
        );
        for (final a in all) {
          expect(
            [
              a.name,
              a.purpose,
              a.trigger,
              a.scope,
              a.prerequisites,
              a.actions,
              a.budget,
              a.recurrence,
            ],
            everyElement(isNotEmpty),
            reason: a.id,
          );
        }
      },
    );
  });

  group('Opt-in, pause of one automation and quiet hours', () {
    test(
      'nothing is sent or said over a whole day unless it was turned on',
      () async {
        ws.profile['founder'] = 'Reach founders';
        ws.task('Film intro', due: DateTime(2026, 6, 8));
        for (var h = 0; h < 24; h++) {
          await check(mon.add(Duration(hours: h, minutes: 1)));
        }
        expect(home(), isEmpty);
        expect(sends(), isEmpty);
        // Positive control: the same day with each one turned on.
        ws.data['offerDailyBrief'] = true;
        ws.data['localAlerts'] = true;
        ws.data['ideaPrompt'] = true;
        await check(mon.add(const Duration(hours: 17, minutes: 30)));
        expect(home('Morning brief'), isEmpty, reason: 'runChecks does not post briefs');
        expect(
          home().where(
            (m) => '${m["body"]}'.startsWith('What is one real thing'),
          ),
          hasLength(1),
        );
        expect(
          home().where((m) => '${m["body"]}'.contains('Film intro')),
          isNotEmpty,
        );
      },
    );

    test('the morning automation remains opt-out-able without a timer post', () async {
      ws.data['offerDailyBrief'] = true;
      ws.data['ideaPrompt'] = true;
      ws.pauseAutomation('morning');
      await check(mon.add(const Duration(hours: 17, minutes: 5)));
      expect(home('Morning brief'), isEmpty);
      expect(home('Creator manager'), hasLength(1));
      ws.resumeAutomation('morning');
      ws.pauseAutomation(
        'morning',
        until: mon.add(const Duration(days: 1, hours: 12)),
      );
      await check(mon.add(const Duration(days: 1, hours: 9, minutes: 5)));
      expect(home('Morning brief'), isEmpty);
      await check(mon.add(const Duration(days: 1, hours: 12, minutes: 5)));
      expect(home('Morning brief'), isEmpty);
    });

    test(
      'one schedule paused by the owner does not run; the other does',
      () async {
        final a = daily('A'), b = daily('B');
        ws.pauseAutomation('schedule:${a["id"]}');
        await check(mon.add(const Duration(hours: 9, minutes: 1)));
        await check(mon.add(const Duration(hours: 9, minutes: 2)));
        expect(sends(), hasLength(1));
        expect(sends().single['params']['message'], contains('Plan B'));
        expect(b['lastDay'], '2026-06-08');
      },
    );

    test('quiet hours hold alerts while runChecks never posts the brief', () async {
      ws.data['offerDailyBrief'] = true;
      ws.data['localAlerts'] = true;
      ws.task('Film intro', due: DateTime(2026, 6, 8));
      await check(mon.add(const Duration(hours: 23)));
      await check(mon.add(const Duration(days: 1, hours: 3)));
      expect(home(), isEmpty);
      await check(mon.add(const Duration(days: 1, hours: 9, minutes: 1)));
      await check(mon.add(const Duration(days: 1, hours: 9, minutes: 2)));
      expect(home('Morning brief'), isEmpty);
      expect(home().length, 1);
    });
  });

  group('Restart', () {
    test('the evening prompt is not repeated after a restart the same day', () async {
      ws.data['offerDailyBrief'] = true;
      ws.data['ideaPrompt'] = true;
      await check(mon.add(const Duration(hours: 17, minutes: 1)));
      final before = home().length;
      expect(before, 1);
      await restart();
      await check(mon.add(const Duration(hours: 17, minutes: 40)));
      expect(home().length, before);
    });

    test('several turns cut off by a restart become one decision, told once, and none is sent again', () async {
      ws.data['localAlerts'] = true;
      daily('A');
      daily('B');
      bot.addRoutine(
        name: 'Hourly',
        cronExpr: '0 * * * *',
        timeZone: 'local',
        prompt: 'Check',
      );
      // The app closes while each request is out.
      bot.schedules.forEach(cutOff);
      ws.routines.single['lastStatus'] = 'sending';
      await restart();
      final t = mon.add(const Duration(hours: 9, minutes: 10));
      await check(t);
      await check(t.add(const Duration(minutes: 1)));
      expect(
        sends(),
        isEmpty,
        reason: 'nothing is sent again without the owner',
      );
      expect(decisions(t), hasLength(1));
      expect(
        decisions(t).single.title,
        contains('3 scheduled turns stopped part-way'),
      );
      expect(
        home().where((m) => '${m["body"]}'.contains('stopped part-way')),
        hasLength(1),
      );
      await bot.settleDecision('interrupted', run: false);
      expect(decisions(t), isEmpty);
      final run = ws.lastRun('reconcile')!;
      expect(run['trigger'], 'The app started.');
      expect(run['owner'], isNotEmpty);
    });
  });

  group('Missed schedules', () {
    test('three days away: no burst, one decision, and running it sends each turn once', () async {
      ws.data['localAlerts'] = true;
      ws.data['offerDailyBrief'] = true;
      daily('A');
      daily('B');
      daily('C', cadence: 'Once');
      await restart();
      final t = mon.add(const Duration(days: 3, hours: 15));
      await check(t);
      await check(t.add(const Duration(minutes: 1)));
      expect(sends(), isEmpty);
      expect(
        home('Morning brief'),
        isEmpty,
        reason: 'missed schedules do not create a timer-driven brief',
      );
      expect(decisions(t), hasLength(1));
      expect(
        decisions(t).single.title,
        contains('3 scheduled turns were missed'),
      );
      expect(
        bot.schedules.map((j) => j['status']),
        everyElement('Missed · run now or skip'),
      );
      expect(
        ws.lastRun('schedule:${bot.schedules.first["id"]}')!['outcome'],
        'missed',
      );
      await bot.settleDecision(
        'missed',
        run: true,
        at: t.add(const Duration(minutes: 2)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(sends(), hasLength(3));
      await check(t.add(const Duration(minutes: 3)));
      expect(sends(), hasLength(3));
      expect(decisions(t), isEmpty);
    });

    test(
      'skipping a missed turn sends nothing, and the next day runs on time',
      () async {
        daily('A');
        final t = mon.add(const Duration(hours: 15));
        await check(t);
        await bot.settleDecision('missed', run: false);
        await check(t.add(const Duration(minutes: 1)));
        expect(sends(), isEmpty);
        await check(mon.add(const Duration(days: 1, hours: 9)));
        expect(sends(), hasLength(1));
      },
    );

    test('a routine time that passed while the app was closed is noted and not run late', () async {
      bot.addRoutine(
        name: 'Morning',
        cronExpr: '0 9 * * *',
        timeZone: 'local',
        prompt: 'Check',
      );
      await check(mon.add(const Duration(hours: 8)));
      await restart();
      await check(mon.add(const Duration(hours: 11)));
      expect(sends(), isEmpty);
      expect(ws.routines.single['lastStatus'], 'missed · not run late');
      await check(mon.add(const Duration(days: 1, hours: 9)));
      expect(sends(), hasLength(1));
    });
  });

  group('Travel, the repeated hour and month rollover', () {
    test('flying west does not repeat the day that already ran', () async {
      ws.data['offerDailyBrief'] = true;
      ws.data['timeZoneOffsetMinutes'] = 120; // Berlin
      daily('Report', minute: 600, asOf: DateTime(2026, 6, 7, 12));
      bot.addRoutine(
        name: 'Ten',
        cronExpr: '0 10 * * *',
        timeZone: 'local',
        prompt: 'Check',
      );
      await check(DateTime.utc(2026, 6, 8, 8)); // 10:00 in Berlin
      expect(sends(), hasLength(2));
      expect(home('Morning brief'), isEmpty);
      ws.data['timeZoneOffsetMinutes'] = -420; // Los Angeles
      await check(DateTime.utc(2026, 6, 8, 17)); // 10:00 there, same date
      await check(DateTime.utc(2026, 6, 8, 17, 1));
      expect(sends(), hasLength(2));
      expect(home('Morning brief'), isEmpty);
      await check(DateTime.utc(2026, 6, 9, 17)); // the next local day
      expect(sends(), hasLength(4));
      expect(home('Morning brief'), isEmpty);
    });

    test('flying east past midnight runs the new day once', () async {
      ws.data['timeZoneOffsetMinutes'] = -420;
      daily('Report', minute: 600, asOf: DateTime(2026, 6, 7, 12));
      await check(DateTime.utc(2026, 6, 8, 17));
      expect(sends(), hasLength(1));
      ws.data['timeZoneOffsetMinutes'] = 540; // Tokyo: already 10:30 on the 9th
      await check(DateTime.utc(2026, 6, 9, 1, 30));
      await check(DateTime.utc(2026, 6, 9, 1, 31));
      expect(sends(), hasLength(2));
    });

    test(
      'the hour repeated when clocks go back runs each minute once',
      () async {
        ws.data['offerDailyBrief'] = true;
        ws.data['dailyMinute'] = 90;
        ws.data['quietHoursStart'] = 0; // no quiet hours
        ws.data['quietHoursEnd'] = 0;
        ws.data['timeZoneOffsetMinutes'] = -240; // New York, summer time
        bot.addRoutine(
          name: 'Half hours',
          cronExpr: '*/30 1 * * *',
          timeZone: 'local',
          prompt: 'Check',
        );
        daily('Report', minute: 90, asOf: DateTime(2026, 10, 30, 12));
        await check(DateTime.utc(2026, 11, 1, 5)); // 01:00
        await check(DateTime.utc(2026, 11, 1, 5, 30)); // 01:30
        expect(
          sends(),
          hasLength(3),
          reason: 'positive control: both half hours and the schedule ran',
        );
        ws.data['timeZoneOffsetMinutes'] = -300; // clocks went back
        await check(DateTime.utc(2026, 11, 1, 6)); // 01:00 again
        await check(DateTime.utc(2026, 11, 1, 6, 30)); // 01:30 again
        expect(sends(), hasLength(3));
        expect(home('Morning brief'), isEmpty);
        await check(DateTime.utc(2026, 11, 2, 6)); // 01:00 the next day
        expect(sends(), hasLength(4));
      },
    );

    test(
      'the hour skipped when clocks go forward is not made up later',
      () async {
        ws.data['timeZoneOffsetMinutes'] = -300;
        bot.addRoutine(
          name: 'Half past two',
          cronExpr: '30 2 * * *',
          timeZone: 'local',
          prompt: 'Check',
        );
        await check(DateTime.utc(2026, 3, 8, 6, 59)); // 01:59
        ws.data['timeZoneOffsetMinutes'] = -240;
        await check(DateTime.utc(2026, 3, 8, 7)); // 03:00
        await check(DateTime.utc(2026, 3, 8, 7, 30));
        expect(sends(), isEmpty);
      },
    );

    test('month end: the monthly and Sunday reviews come once, and daily work crosses the month', () async {
      ws.data['offerDailyBrief'] = true;
      daily('Report', asOf: DateTime(2027, 1, 29, 12));
      await check(DateTime(2027, 1, 30, 9, 1));
      expect(firstBrief(DateTime(2027, 1, 30, 9, 1)), isTrue);
      final first = home('Morning brief').length;
      // The app stays closed over Sunday the 31st and opens on Monday the 1st.
      await restart();
      await check(DateTime(2027, 2, 1, 9, 1));
      await check(DateTime(2027, 2, 1, 9, 2));
      expect(firstBrief(DateTime(2027, 2, 1, 9, 1)), isTrue);
      final reports = home('Morning brief');
      expect(reports.length, first + 1);
      final body = '${reports.last["body"]}';
      expect('Weekly review'.allMatches(body), hasLength(1), reason: body);
      expect('Monthly review'.allMatches(body), hasLength(1), reason: body);
      await check(DateTime(2027, 2, 2, 9, 1));
      await check(DateTime(2027, 2, 2, 9, 2));
      expect(firstBrief(DateTime(2027, 2, 2, 9, 1)), isTrue);
      final next = '${home('Morning brief').last["body"]}';
      expect(next, isNot(contains('Monthly review')));
      expect(next, isNot(contains('Weekly review')));
      expect(
        sends(),
        hasLength(2),
        reason: 'Feb 1 and Feb 2 since the restart, once each',
      );
      expect(
        ws.automationRuns.where(
          (r) =>
              r['automation'] == 'schedule:${bot.schedules.single["id"]}' &&
              r['outcome'] == 'done',
        ),
        hasLength(3),
        reason: 'Jan 30, Feb 1 and Feb 2 each finished once',
      );
    });
  });

  group('Offline, empty channel and stale numbers', () {
    test('offline: nothing is sent, the turn waits, and it runs once when the connection returns in time', () async {
      await restart(connect: false);
      daily('Report');
      bot.addRoutine(
        name: 'Nine',
        cronExpr: '0 9 * * *',
        timeZone: 'local',
        prompt: 'Check',
      );
      final t = mon.add(const Duration(hours: 9));
      await check(t);
      expect(sends(), isEmpty);
      expect(bot.schedules.single['status'], 'Waiting for your AI');
      expect(ws.routines.single['lastStatus'], 'skipped · AI offline');
      await engine.connect();
      await check(t.add(const Duration(minutes: 20)));
      await check(t.add(const Duration(minutes: 21)));
      expect(sends(), hasLength(1));
      expect(sends().single['params']['message'], contains('Plan Report'));
    });

    test('offline past the limit: the turn is not sent late; it becomes the one decision', () async {
      await restart(connect: false);
      daily('Report');
      await check(mon.add(const Duration(hours: 9)));
      await engine.connect();
      final t = mon.add(const Duration(hours: 13));
      await check(t);
      expect(sends(), isEmpty);
      expect(decisions(t).single.key, 'decision-missed');
    });

    test('the morning report works from saved records when offline', () async {
      await restart(connect: false);
      ws.data['offerDailyBrief'] = true;
      ws.recordMetric(
        channel: 'YouTube',
        on: mon.subtract(const Duration(days: 1)),
        count: 120,
        source: 'manual',
      );
      expect(firstBrief(mon.add(const Duration(hours: 9, minutes: 1))), isTrue);
      expect(
        '${home('Morning brief').single["body"]}',
        contains('120 views'),
      );
      expect(sends(), isEmpty);
    });

    test('an empty channel says so and claims nothing', () async {
      ws.data['offerDailyBrief'] = true;
      expect(firstBrief(mon.add(const Duration(hours: 9, minutes: 1))), isTrue);
      final body = '${home('Morning brief').single["body"]}';
      expect(body, contains('No data recorded yet'));
      expect(body, isNot(contains('vs previous day')));
      expect(body, contains('### Next action'));
      expect(
        ws.rows('ideas'),
        isEmpty,
        reason: 'a report does not invent ideas',
      );
    });

    test('a stale number is shown as stale and is not compared', () async {
      ws.data['offerDailyBrief'] = true;
      ws.recordMetric(
        channel: 'YouTube',
        on: mon.subtract(const Duration(days: 9)),
        count: 900,
        source: 'manual',
      );
      expect(firstBrief(mon.add(const Duration(hours: 9, minutes: 1))), isTrue);
      final body = '${home('Morning brief').single["body"]}';
      final yesterday = body.split('## Weekly review').first;
      expect(
        yesterday,
        contains('YouTube · No data for yesterday · last entry 2026-05-30'),
      );
      expect(yesterday, isNot(contains('900')));
      expect(
        body,
        contains('YouTube · 900 views (1/31 days recorded)'),
        reason: 'the May review counts it with its coverage',
      );
      expect(body, isNot(contains('vs previous day')));
    });

    test(
      'the brief asked for later the same day is the Morning brief',
      () async {
        ws.data['offerDailyBrief'] = true;
        expect(firstBrief(mon.add(const Duration(hours: 9, minutes: 1))), isTrue);
        final morning = '${home('Morning brief').single["body"]}';
        expect(
          morning,
          startsWith(ws.todayReport(mon.add(const Duration(hours: 15)))),
        );
        expect(
          ws.todayReport(mon.add(const Duration(days: 1, hours: 10))),
          contains('2026-06-08'),
          reason: 'the next day builds a new report about yesterday',
        );
      },
    );
  });

  group('Pause All', () {
    test('holds briefs, alerts, ideas, routines, retries and schedules; resuming replays none of them', () async {
      ws.data['offerDailyBrief'] = true;
      ws.data['localAlerts'] = true;
      ws.data['ideaPrompt'] = true;
      ws.task('Film intro', due: DateTime(2026, 6, 8));
      daily('Report');
      bot.addRoutine(
        name: 'Hourly',
        cronExpr: '0 * * * *',
        timeZone: 'local',
        prompt: 'Check',
      );
      final asked = ws.add(
        'home',
        'Plan the week',
        me: true,
        origin: 'local',
        state: 'failed',
        clientMessageId: 'm1',
      );
      bot.retryLater(
        'home',
        '${asked["id"]}',
        at: mon.add(const Duration(hours: 9)),
      );
      await bot.pauseAll();
      for (var h = 9; h <= 18; h++) {
        await check(mon.add(Duration(hours: h)));
      }
      expect(home(), isEmpty);
      expect(sends(), isEmpty);
      expect(
        (await bot.sendMessage(
          rawText: 'Do it',
          threadKey: 'home',
          forceAi: true,
          automated: true,
        )).outcome,
        SendOutcome.failed,
      );
      expect(sends(), isEmpty);
      final t = mon.add(const Duration(hours: 18, minutes: 5));
      bot.resumeAll(t);
      await check(t);
      await check(t.add(const Duration(minutes: 1)));
      expect(sends(), isEmpty, reason: 'no late schedule, routine or retry');
      expect(home('Morning brief'), isEmpty);
      expect(
        home().where(
          (m) => '${m["body"]}'.startsWith('What is one real thing'),
        ),
        isEmpty,
      );
      expect(bot.schedules.single['status'], 'Skipped while paused');
      expect(bot.retryTime('home', '${asked["id"]}'), isNull);
      // What still needs the owner is told once after resuming.
      expect(
        home().where((m) => '${m["body"]}'.contains('Film intro')),
        hasLength(1),
      );
      // Positive control: the next day everything runs again.
      await check(mon.add(const Duration(days: 1, hours: 9)));
      expect(sends(), hasLength(2));
      expect(home('Morning brief'), isEmpty);
    });

    test('pressed while a routine is being sent: the rest of the pass sends nothing', () async {
      bot.addRoutine(
        name: 'One',
        cronExpr: '0 9 * * *',
        timeZone: 'local',
        prompt: 'First',
      );
      bot.addRoutine(
        name: 'Two',
        cronExpr: '0 9 * * *',
        timeZone: 'local',
        prompt: 'Second',
      );
      daily('Report');
      var paused = false;
      final answer = link.onFrame!;
      link.onFrame = (f) {
        if (f['method'] == 'chat.send' && !paused) {
          paused = true;
          bot.pauseAll();
        }
        answer(f);
      };
      await check(mon.add(const Duration(hours: 9)));
      await check(mon.add(const Duration(hours: 9, minutes: 1)));
      expect(sends(), hasLength(1));
      expect(bot.busyThreads, isEmpty);
      expect(bot.schedules.single['status'], 'Scheduled');
    });

    test('the necessary exceptions still work: reconciling, cancelling and a problem with a post', () async {
      cutOff(daily('Report'));
      await bot.pauseAll();
      await restart();
      expect(bot.allPaused, isTrue, reason: 'the pause survives a restart');
      final t = mon.add(const Duration(hours: 9, minutes: 30));
      await check(t);
      expect(sends(), isEmpty);
      expect(bot.schedules.single['status'], 'Interrupted · check chat');
      expect(
        decisions(t),
        hasLength(1),
        reason: 'the owner can review it while paused',
      );
      await bot.settleDecision('interrupted', run: false);
      expect(decisions(t), isEmpty);
      // Routine notices wait; a post that went wrong is still reported.
      ws.data['localAlerts'] = true;
      ws.task('Film intro', due: DateTime(2026, 6, 8));
      final release = ws.trackRelease(
        title: 'Launch',
        channel: 'X',
        account: 'me',
        format: 'post',
        published: mon,
        asOf: t,
      );
      expect(ws.noticeDue(t), isNull);
      ws.reportWrongPost(release, detail: 'Wrong link');
      final notice = ws.noticeDue(t.add(const Duration(minutes: 1)));
      expect(notice, isNotNull);
      expect('${notice!.title} ${notice.body}', isNot(contains('Film intro')));
      bot.resumeAll(t.add(const Duration(minutes: 2)));
      expect(
        '${ws.noticeDue(t.add(const Duration(minutes: 3)))?.body}',
        contains('Film intro'),
      );
    });
  });

  group('Account change and retries', () {
    test('work approved under one account does not run under another until the owner allows it', () async {
      await engine.accountSeen(
        Account.google,
        Connection.signedIn,
        identity: 'a@example.test',
      );
      daily('A');
      daily('B');
      bot.addRoutine(
        name: 'Nine',
        cronExpr: '0 9 * * *',
        timeZone: 'local',
        prompt: 'Check',
      );
      await check(mon.add(const Duration(hours: 9)));
      expect(
        sends(),
        hasLength(3),
        reason: 'positive control under the first account',
      );
      await engine.accountSeen(
        Account.google,
        Connection.signedIn,
        identity: 'b@example.test',
      );
      final t = mon.add(const Duration(days: 1, hours: 9));
      await check(t);
      await check(t.add(const Duration(minutes: 1)));
      expect(sends(), hasLength(3));
      expect(decisions(t), hasLength(1));
      expect(
        decisions(t).single.title,
        contains(
          '3 automations are paused because the model or account changed',
        ),
      );
      await bot.settleDecision('account', run: true);
      expect(decisions(t), isEmpty);
      await check(mon.add(const Duration(days: 2, hours: 9)));
      expect(sends(), hasLength(6));
    });

    test(
      'a retry waiting for a limit is dropped when the account changed',
      () async {
        await engine.accountSeen(
          Account.google,
          Connection.signedIn,
          identity: 'a@example.test',
        );
        final asked = ws.add(
          'home',
          'Plan the week',
          me: true,
          origin: 'local',
          state: 'failed',
          clientMessageId: 'm1',
        );
        bot.retryLater(
          'home',
          '${asked["id"]}',
          at: mon.add(const Duration(hours: 9)),
        );
        await engine.accountSeen(
          Account.google,
          Connection.signedIn,
          identity: 'b@example.test',
        );
        await check(mon.add(const Duration(hours: 9, minutes: 1)));
        expect(sends(), isEmpty);
        expect(bot.retryTime('home', '${asked["id"]}'), isNull);
      },
    );

    test('a retry is sent once when its time comes', () async {
      final asked = ws.add(
        'home',
        'Plan the week',
        me: true,
        origin: 'local',
        state: 'failed',
        clientMessageId: 'm1',
      );
      bot.retryLater(
        'home',
        '${asked["id"]}',
        at: mon.add(const Duration(hours: 9)),
      );
      await check(mon.add(const Duration(hours: 8, minutes: 59)));
      expect(sends(), isEmpty);
      await check(mon.add(const Duration(hours: 9, minutes: 1)));
      await check(mon.add(const Duration(hours: 9, minutes: 2)));
      expect(sends(), hasLength(1));
      expect(ws.lastRun('retry')!['outcome'], 'done');
    });

    test(
      'a request that finished before its retry time is not sent again',
      () async {
        final sent = await bot.sendMessage(
          rawText: 'Plan the week',
          threadKey: 'home',
          forceAi: true,
        );
        expect(sent.outcome, SendOutcome.sentToAi);
        final asked = ws.messages('home').firstWhere((m) => m['me'] == true);
        bot.retryLater(
          'home',
          '${asked["id"]}',
          at: mon.add(const Duration(hours: 9)),
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(ws.messages('home').last['state'], 'complete');
        await check(mon.add(const Duration(hours: 9, minutes: 1)));
        await check(mon.add(const Duration(hours: 9, minutes: 2)));
        expect(sends(), hasLength(1));
        expect(bot.retryTime('home', '${asked["id"]}'), isNull);
        expect(ws.lastRun('retry')!['outcome'], 'skipped');
      },
    );
  });

  group('One missing asset', () {
    test('reported by several roles it is one request, told once, and closes when the clip is ready', () async {
      ws.data['localAlerts'] = true;
      final p = ws.create('Roads', 'Explain Roman roads', 0);
      p.remove('policy');
      p['team'] = [0, 1, 2, 3, 4, 5, 6];
      ws.data['migrationState'] = {'status': 'legacy'};
      Map<String, dynamic> shot(String visual, String status) => {
        'durationSec': 6,
        'visual': visual,
        'narration': 'Walk towards the camera',
        'caption': '',
        'assetStatus': status,
      };
      final host = CreatorBridgeServer(
        workspace: ws,
        toolkit: CreatorToolkit(dataDir: dir.path),
        dataDir: dir.path,
      );
      Future<Map<String, dynamic>> set(
        int role,
        String visual,
        String status,
      ) => host.dispatch(
        'ca_set_shots',
        {
          'projectId': p['id'],
          'shots': [shot(visual, status)],
        },
        {
          'sessionKey': ws.sessionKeyFor('${p["id"]}/$role'),
          'agentId': roleAgentIds[role],
        },
      );
      final r4 = await set(
        4,
        'Close-up of the paving stones at dawn',
        'needed',
      );
      expect(r4['ok'], isTrue, reason: '$r4');
      final r5 = await set(5, 'Paving stones close-up, dawn light', 'needed');
      expect(r5['ok'], isTrue, reason: '$r5');
      ws.requestInput(
        projectId: '${p["id"]}',
        what: 'the dawn close-up of paving stones',
        role: 'Designer',
      );
      final t = mon.add(const Duration(hours: 10));
      final open = ws
          .attention(t)
          .where((a) => a.key.startsWith('input-'))
          .toList();
      expect(open, hasLength(1));
      expect(ws.openInputs().single['roles'], [
        'Producer',
        'Editor',
        'Designer',
      ]);
      expect(
        open.single.title,
        allOf(
          contains('Roads needs'),
          contains('6s'),
          contains('Walk towards the camera'),
        ),
      );
      await check(t);
      await check(t.add(const Duration(minutes: 1)));
      await check(t.add(const Duration(hours: 2)));
      expect(
        home().where((m) => '${m["body"]}'.contains('Roads needs')),
        hasLength(1),
      );
      final step = ws.rankedSteps(t).first;
      expect(step.kind, 'blocker');
      expect(step.why.join(' '), contains('Producer and Editor and Designer'));
      // A different clip is a second request.
      ws.requestInput(
        projectId: '${p["id"]}',
        what: 'Map of the Appian Way',
        role: 'Editor',
      );
      expect(ws.openInputs(), hasLength(2));
      ws.resolveInput('${ws.openInputs().first["id"]}');
      final ready = await set(
        5,
        'Close-up of the paving stones at dawn',
        'ready',
      );
      expect(ready['ok'], isTrue, reason: '$ready');
      expect(ws.openInputs(), isEmpty);
      expect(ws.attention(t).where((a) => a.key.startsWith('input-')), isEmpty);
    });
  });

  group('What comes first, and why', () {
    test(
      'a blocker and a deadline come before any idea, whatever feedback says',
      () {
        final t = mon.add(const Duration(hours: 10));
        ws.addFeedback(
          channel: 'YouTube',
          kind: 'request',
          text: 'Please cover aqueducts',
        );
        ws.refreshIdeas(at: t);
        for (var i = 0; i < 6; i++) {
          ws.noteStepFeedback('audience', useful: true);
          ws.noteStepFeedback('idea:audience', useful: true);
        }
        expect(
          ws.rankedSteps(t).first.kind,
          'audience',
          reason: 'positive control: with nothing due, the request leads',
        );
        ws.task('Send the sponsor script', due: DateTime(2026, 6, 8));
        var steps = ws.rankedSteps(t);
        expect(steps.first.kind, 'deadline');
        expect(steps.first.why, contains('The deadline is today.'));
        final p = ws.create('Roads', 'Explain Roman roads', 0);
        ws.requestInput(
          projectId: '${p["id"]}',
          what: 'Map of the Appian Way',
          role: 'Editor',
        );
        steps = ws.rankedSteps(t);
        expect(steps.map((s) => s.kind).take(2), ['blocker', 'deadline']);
        expect(
          steps.indexWhere((s) => s.kind.startsWith('idea')),
          greaterThan(1),
        );
        expect(steps.every((s) => s.why.isNotEmpty), isTrue);
        expect(ws.nextAction(t), steps.first.say);
        // Feedback only reorders suggestions.
        final before = steps
            .where((s) => s.score < 60)
            .map((s) => s.kind)
            .toList();
        for (var i = 0; i < 6; i++) {
          ws.noteStepFeedback('audience', useful: false);
          ws.noteStepFeedback('audience', useful: false);
        }
        final after = ws.rankedSteps(t);
        expect(after.map((s) => s.kind).take(2), ['blocker', 'deadline']);
        expect(
          after.where((s) => s.score < 60).map((s) => s.kind).toList(),
          isNot(before),
        );
      },
    );

    test('a snoozed item is not offered as the next step', () {
      final t = mon.add(const Duration(hours: 10));
      final task = ws.task(
        'Send the sponsor script',
        due: DateTime(2026, 6, 8),
      )!;
      expect(ws.rankedSteps(t).first.key, 'task-${task["id"]}');
      ws.snooze('task-${task["id"]}', t.add(const Duration(hours: 2)));
      expect(
        ws.rankedSteps(t).where((s) => s.key == 'task-${task["id"]}'),
        isEmpty,
      );
      expect(
        ws.rankedSteps(t.add(const Duration(hours: 3))).first.key,
        'task-${task["id"]}',
      );
    });
  });

  group('Profile is guidance', () {
    test('the evening prompt asks for a real moment and offers an idea only with a record behind it', () async {
      ws.data['ideaPrompt'] = true;
      ws.profile['founder'] = 'Build long-term visibility with founders';
      ws.profile['youtube'] = 'Reach 10k subscribers';
      await check(mon.add(const Duration(hours: 17, minutes: 1)));
      var said = '${home('Creator manager').single["body"]}';
      expect(said, startsWith('What is one real thing from today'));
      expect(said, isNot(contains('visibility')));
      expect(ws.rows('posts'), isEmpty);
      expect(
        ws.lastRun('evening')!['checked'],
        contains('Profile goals were not used as an event'),
      );
      ws.addFeedback(
        channel: 'YouTube',
        kind: 'request',
        text: 'Please cover aqueducts',
      );
      await check(mon.add(const Duration(days: 1, hours: 17, minutes: 1)));
      said = '${home('Creator manager').last["body"]}';
      expect(said, contains('Answer a YouTube audience request'));
      expect(said, contains('Please cover aqueducts'));
      expect(ws.rows('posts'), isEmpty);
      expect(sends(), isEmpty);
    });

    test('a dismissed idea stays dismissed when reworded and returns when its cause changes', () {
      final p = ws.create('Roads', 'Explain Roman roads', 0);
      (p['steps'] as List).add({
        'id': 's1',
        'text': 'Script',
        'done': false,
        'at': mon.toIso8601String(),
      });
      ws.profile['founder'] = 'Build visibility with founders';
      ws.refreshIdeas(at: mon);
      final goal = ws.ideas.firstWhere((i) => i['kind'] == 'goal');
      final move = ws.ideas.firstWhere((i) => i['kind'] == 'next_move');
      ws.setIdeaStatus('${goal["id"]}', 'dismissed');
      ws.setIdeaStatus('${move["id"]}', 'dismissed');
      // The same suggestion would now be worded differently.
      ws.task('One more thing');
      ws.task('And another');
      ws.refreshIdeas(at: mon.add(const Duration(days: 1)));
      expect(
        ws.openIdeas.where(
          (i) => i['kind'] == 'goal' || i['kind'] == 'next_move',
        ),
        isEmpty,
      );
      ws.profile['founder'] = 'Hire the first engineer';
      ws.refreshIdeas(at: mon.add(const Duration(days: 2)));
      expect(ws.openIdeas.where((i) => i['kind'] == 'goal'), hasLength(1));
      expect(ws.openIdeas.where((i) => i['kind'] == 'next_move'), isEmpty);
    });

    test('ideas with a record behind them are listed before goal ideas', () {
      ws.profile['founder'] = 'Build visibility with founders';
      ws.addFeedback(
        channel: 'X',
        kind: 'question',
        text: 'How do you plan a week?',
      );
      ws.refreshIdeas(at: mon);
      expect(ws.openIdeas.first['kind'], 'audience');
      expect(ws.openIdeas.last['kind'], 'goal');
    });
  });

  group('Finished projects', () {
    test(
      'archiving is suggested only when no decision or request is still open',
      () {
        final t = mon.add(const Duration(hours: 10));
        final p = ws.create('Roads', 'Explain Roman roads', 0);
        (p['steps'] as List).add({
          'id': 's1',
          'text': 'Script',
          'done': true,
          'at': mon.subtract(const Duration(days: 5)).toIso8601String(),
        });
        expect(ws.looksFinished(p, t), isTrue, reason: 'positive control');
        ws.requestInput(
          projectId: '${p["id"]}',
          what: 'Map of the Appian Way',
          role: 'Editor',
        );
        expect(ws.looksFinished(p, t), isFalse);
        ws.resolveInput('${ws.openInputs().single["id"]}');
        expect(ws.looksFinished(p, t), isTrue);
      },
    );
  });
}
