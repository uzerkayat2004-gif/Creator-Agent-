import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/monid_client.dart';
import 'package:creator_agent/engine/research/research_contracts.dart';
import 'package:creator_agent/engine/research/treg_client.dart';
import 'package:creator_agent/engine/watch_results.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

/// Stands in for the Python helper and answers in its recorded shapes.
class _Tools extends CreatorToolkit {
  _Tools(String root) : super(dataDir: root);

  final calls = <(String, Data)>[];
  Data Function(String tool, Data args) answer = (_, _) => videos([]);

  static Data videos(List<Data> rows) => {
    'ok': true,
    'untrusted': true,
    'query': 'x',
    'videos': rows,
  };

  @override
  Future<Data> invoke(
    String tool,
    Data args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    calls.add((tool, args));
    return answer(tool, args);
  }
}

Data video(String id, {String channel = 'Ancient Rome Live', String? on}) => {
  'id': id,
  'title': 'Video $id',
  'channel': channel,
  'viewCount': 12,
  'durationSec': 521,
  'url': 'https://www.youtube.com/watch?v=$id',
  'uploadDate': on,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Workspace ws;
  late AgentController app;
  late _Tools tools;
  late DateTime clock;
  late Data project;
  final link = FakeLink();

  AgentController open({MonidTransport? transport, TregTransport? treg}) => AgentController(
    workspace: ws,
    dataDir: root.path,
    engine: buildFakeEngine(link),
    toolkit: tools,
    clock: () => clock,
    autoStart: false,
    monidTransport: transport,
    tregTransport: treg,
  )..timeNow = () => clock;

  setUp(() {
    root = (Directory('build')..createSync()).createTempSync('watch-').absolute;
    ws = Workspace(sqlite3.open('${root.path}/w.sqlite'));
    clock = DateTime(2026, 12, 1, 1);
    tools = _Tools(root.path);
    app = open();
    project = ws.create('History studio', 'Roman bridges', 0);
    ws.setResearcherEnabled(project, true);
  });

  tearDown(() {
    app.dispose();
    ws.dispose();
    root.deleteSync(recursive: true);
  });

  void restart({MonidTransport? transport, TregTransport? treg}) {
    ws.save();
    app.dispose();
    ws.dispose();
    ws = Workspace(sqlite3.open('${root.path}/w.sqlite'));
    app = open(transport: transport, treg: treg);
    project = ws.find(project['id'] as String)!;
  }

  Data watch({
    String topic = 'Roman bridges',
    List<String> channels = const [],
    String cadence = 'daily',
    int minute = 180,
    String delivery = 'brief',
    int budget = 4,
    bool monidOnly = false,
    String? accountId,
    ResearchPlatform platform = ResearchPlatform.youtube,
  }) => app.createMonitor(
    projectId: project['id'] as String,
    topic: topic,
    channels: channels,
    cadence: cadence,
    minute: minute,
    delivery: delivery,
    callBudget: budget,
    monidOnly: monidOnly,
    accountId: accountId,
    platform: platform,
  );

  Future<void> at(DateTime time) {
    clock = time;
    return app.runChecks();
  }

  List<Data> pending() =>
      ((ws.data['pendingMonitorBriefs'] as List?) ?? const []).cast<Data>();

  Data turn(String prompt, {int minute = 180}) {
    ws.data['activeOpenClawModel'] = 'openai/model';
    return app.scheduleTurn(
      title: prompt,
      prompt: prompt,
      minute: minute,
      key: 'home',
      cadence: 'Every day',
      asOf: clock,
    );
  }

  group('recorded results', () {
    test('the native shape counts videos and a general page is not YouTube', () {
      final now = DateTime(2026, 12, 1);
      final good = VideoLookup.direct(
        _Tools.videos([video('o-ncxDpuAE8', on: '20221125')]),
        now,
      );
      expect(good.status, LookupStatus.ok);
      expect(good.videos.single.publishedAt, DateTime.parse('20221125'));
      expect(good.videos.single.durationSec, 521);
      expect(
        VideoLookup.direct(_Tools.videos([]), now).status,
        LookupStatus.empty,
      );
      final page = {
        'ok': true,
        'incomplete': true,
        'source': 'wikipedia_fallback',
        'videos': <Data>[],
        'results': [
          {'title': 'Roman bridge', 'url': 'https://en.wikipedia.org/wiki/X'},
        ],
      };
      expect(VideoLookup.direct(page, now).status, LookupStatus.unavailable);
      expect(
        VideoLookup.direct({...page}..remove('videos'), now).status,
        LookupStatus.unavailable,
      );
      expect(
        VideoLookup.direct({'ok': true, 'videos': 'none'}, now).status,
        LookupStatus.malformed,
      );
      expect(
        VideoLookup.direct(
          _Tools.videos([
            {'id': 'abcdefghijk', 'url': 'https://example.com/a'},
          ]),
          now,
        ).status,
        LookupStatus.malformed,
      );
      expect(
        VideoLookup.direct(
          _Tools.videos([
            video('o-ncxDpuAE8'),
            {'title': 'No id'},
          ]),
          now,
        ).status,
        LookupStatus.partial,
      );
      expect(
        VideoLookup.direct({'ok': false, 'error': 'HTTP 429'}, now).status,
        LookupStatus.rateLimited,
      );
      expect(
        VideoLookup.direct({'ok': false, 'error': 'Sign in'}, now).status,
        LookupStatus.denied,
      );
      expect(
        VideoLookup.direct({
          ..._Tools.videos([video('o-ncxDpuAE8')]),
          'fetchedAt': '2026-11-20T00:00:00Z',
        }, now).status,
        LookupStatus.stale,
      );
    });

    test('the real Monid response is read through its nested videos', () {
      final recorded =
          jsonDecode(
                File(
                  'test/fixtures/monid/real_run_youtube_search.json',
                ).readAsStringSync(),
              )
              as Map;
      final output = recorded['output'] as Map;
      final now = DateTime(2026, 12, 28, 12);
      final result = VideoLookup.monid(
        MonidResult(MonidOutcome.ok, data: {'untrustedData': output}),
        now,
      );
      expect(result.status, LookupStatus.ok);
      expect(result.videos, hasLength((output['videos'] as List).length));
      final first = result.videos.first;
      expect(first.id, 'o-ncxDpuAE8');
      expect(first.channel, 'Ancient Rome Live');
      expect(first.channelHandle, 'AncientRomeLive');
      expect(first.publishedAt, DateTime.parse('2022-11-25T10:10:23.000Z'));
      expect(first.views, 36285);
      expect(
        VideoLookup.monid(
          MonidResult(
            MonidOutcome.ok,
            data: {'untrustedData': output},
            retrievedAt: now.subtract(const Duration(days: 2)),
          ),
          now,
        ).status,
        LookupStatus.stale,
      );
    });
  });

  test('one new video is reported once and the same one never again', () async {
    tools.answer = (_, _) => _Tools.videos([video('aaaaaaaaaaa')]);
    final monitor = watch();
    await at(DateTime(2026, 12, 1, 2, 59));
    expect(tools.calls, isEmpty);
    await at(DateTime(2026, 12, 1, 3, 0));
    expect(monitor['newResultCount'], 1);
    expect(monitor['lastOutcome'], 'ok');
    expect(pending(), hasLength(1));
    await at(DateTime(2026, 12, 1, 3, 1));
    expect(tools.calls, hasLength(1), reason: 'Once a day.');
    await at(DateTime(2026, 12, 2, 3));
    expect(tools.calls, hasLength(2));
    expect(monitor['newResultCount'], 0);
    expect(monitor['lastResultCount'], 1);
    expect(pending(), hasLength(1));
    expect(monitor['enabled'], isTrue);
  });

  for (final monitorFirst in [true, false]) {
    test(
      'mixed jobs run in either order around broken rows (monitor first: $monitorFirst)',
      () async {
        await app.engine.start();
        link.onFrame = (f) {
          if (f['method'] == 'chat.send') {
            link.push({
              'type': 'res',
              'id': f['id'],
              'ok': true,
              'payload': {'runId': 'r', 'status': 'started'},
            });
          }
        };
        link.sent.clear();
        tools.answer = (_, args) {
          if ('${args['query']}'.contains('Broken')) throw StateError('boom');
          return _Tools.videos([video('aaaaaaaaaaa')]);
        };
        ws.task('Reply to the editor', due: DateTime(2026, 12, 1));
        late Data monitor, chat;
        if (monitorFirst) {
          monitor = watch();
          chat = turn('Plan the week');
        } else {
          chat = turn('Plan the week');
          monitor = watch();
        }
        final broken = watch(topic: 'Broken');
        final disabled = watch(topic: 'Off');
        app.stopMonitor(disabled);
        final noThread = <String, dynamic>{
          'id': 'bad',
          'enabled': true,
          'minute': 180,
          'cadence': 'Every day',
          'status': 'Scheduled',
        };
        final noScope = <String, dynamic>{
          'id': 'bad-watch',
          'kind': 'monitor',
          'enabled': true,
          'projectId': project['id'],
          'policyGeneration': project['policy']['policyVersion'],
          'channels': 'not a list',
          'status': 'Scheduled',
        };
        app.schedules
          ..insert(0, noThread)
          ..insert(0, noScope);

        await at(DateTime(2026, 12, 1, 9));
        expect(monitor['enabled'], isTrue, reason: '${monitor['status']}');
        expect(monitor['newResultCount'], 1);
        expect(chat['status'], startsWith('Missed'));
        expect(noThread['enabled'], isFalse);
        expect(noThread['status'], contains('incomplete'));
        expect(noScope['enabled'], isFalse);
        expect(disabled['enabled'], isFalse);
        expect(disabled['status'], 'Stopped');
        expect(broken['status'], contains('trying again'));
        expect(
          ws.messages('home').map((m) => '${m['body']}').join('\n'),
          contains('Reply to the editor'),
          reason: 'The reminder was still given.',
        );

        await at(DateTime(2026, 12, 2, 3));
        expect(chat['status'], startsWith('Running'));
        expect(
          link.sent.where((f) => f['method'] == 'chat.send'),
          hasLength(1),
        );
        expect(monitor['newResultCount'], 0);
      },
    );
  }

  test('changing the model never pauses a watch, and old damage is undone', () async {
    final monitor = watch();
    final byApp = watch(topic: 'Roman roads')
      ..addAll({
        'enabled': false,
        'decision': 'account',
        'status': 'Paused · model or privacy changed',
      });
    final byCreator = watch(topic: 'Aqueducts');
    app.stopMonitor(byCreator);
    turn('Plan the week');
    ws.data['activeOpenClawModel'] = 'google/other';
    app.reconcile(DateTime(2026, 12, 1, 2), 'startup');
    expect(monitor['enabled'], isTrue);
    expect(monitor.containsKey('decision'), isFalse);
    expect(byApp['enabled'], isTrue);
    expect(byCreator['enabled'], isFalse);
    expect(app.schedules.first['kind'], isNot('monitor'));
    expect(app.schedules.first['enabled'], isFalse, reason: 'The chat turn has a model.');
  });

  test('a temporary failure is retried with a limit and survives a restart', () async {
    var fail = true;
    tools.answer = (_, _) => fail
        ? {'ok': false, 'error': r'Traceback C:\Users\me\secret.py'}
        : _Tools.videos([video('aaaaaaaaaaa')]);
    watch();
    await at(DateTime(2026, 12, 1, 3));
    var monitor = app.monitorsFor().single;
    expect(monitor['lastSuccessfulCheck'], isNull);
    expect(monitor['lastAttemptAt'], isNotNull);
    expect(monitor['status'], isNot(contains('secret.py')));
    await at(DateTime(2026, 12, 1, 3, 4));
    expect(tools.calls, hasLength(1), reason: 'Waits before trying again.');
    restart();
    fail = false;
    await at(DateTime(2026, 12, 1, 3, 6));
    monitor = app.monitorsFor().single;
    expect(monitor['newResultCount'], 1);
    expect(monitor['status'], 'Checked');
    expect(
      (monitor['history'] as List).map((h) => h['outcome']),
      ['ok', 'retrying'],
    );
    expect(pending(), hasLength(1));

    fail = true;
    tools.calls.clear();
    for (var minute = 0; minute < 300; minute += 10) {
      await at(DateTime(2026, 12, 2, 3).add(Duration(minutes: minute)));
    }
    expect(tools.calls, hasLength(3));
    expect(monitor['lastOutcome'], 'unavailable');
    expect(monitor['status'], startsWith('Not checked'));
    fail = false;
    await at(DateTime(2026, 12, 3, 3));
    expect(monitor['status'], 'Checked');
  });

  test('closing the app part-way repeats the check once and reports it once', () async {
    tools.answer = (_, _) => _Tools.videos([video('aaaaaaaaaaa')]);
    final monitor = watch();
    clock = DateTime(2026, 12, 1, 3);
    monitor
      ..['status'] = 'Checking'
      ..['run'] = {
        'slot': '2026-12-01',
        'attempts': 1,
        'calls': 1,
        'done': <String>[],
        'found': <Data>[],
        'count': 0,
      };
    ws.save();
    restart();
    await app.runChecks();
    await app.runChecks();
    expect(tools.calls, hasLength(1));
    expect(pending(), hasLength(1));
    restart();
    await at(DateTime(2026, 12, 1, 5));
    expect(tools.calls, hasLength(1));
    expect(pending(), hasLength(1));
  });

  test('a finished lookup is not repeated when only another one failed', () async {
    var down = true;
    tools.answer = (_, args) => '${args['handle']}' == '@two' && down
        ? {'ok': false, 'error': 'timeout'}
        : _Tools.videos([video('${args['handle']}'.padRight(11, 'x').replaceAll('@', '-'))]);
    final monitor = watch(topic: '', channels: ['@one', '@two']);
    await at(DateTime(2026, 12, 1, 3));
    expect(pending(), isEmpty, reason: 'One report when the check ends.');
    down = false;
    await at(DateTime(2026, 12, 1, 3, 10));
    expect(
      tools.calls.map((c) => c.$2['handle']),
      ['@one', '@two', '@two'],
    );
    expect(tools.calls.first.$1, 'youtube_channel');
    expect(monitor['newResultCount'], 2);
    expect(pending(), hasLength(1));
  });

  test('a name search keeps only that creator', () async {
    tools.answer = (_, _) => _Tools.videos([
      video('aaaaaaaaaaa', channel: 'Toldinstone'),
      video('bbbbbbbbbbb', channel: 'Fans of toldinstone'),
    ]);
    final monitor = watch(topic: '', channels: ['toldinstone']);
    await at(DateTime(2026, 12, 1, 3));
    expect(monitor['lastSeenIds'], ['aaaaaaaaaaa']);
  });

  test('pause, closed project and lost permission stop work with a reason', () async {
    final a = watch(), b = watch(topic: 'Roads');
    app.stopMonitor(b);
    await app.pauseAll();
    await at(DateTime(2026, 12, 1, 3));
    expect(tools.calls, isEmpty);
    clock = DateTime(2026, 12, 1, 4);
    app.resumeAll();
    expect(a['enabled'], isTrue);
    expect(b['enabled'], isFalse, reason: 'It was stopped before.');
    await app.runChecks();
    expect(tools.calls, isEmpty, reason: 'The paused time is skipped.');
    await at(DateTime(2026, 12, 2, 3));
    expect(tools.calls, hasLength(1));

    app.pauseMonitor(a);
    await at(DateTime(2026, 12, 3, 3));
    expect(tools.calls, hasLength(1));
    expect(app.resumeMonitor(a), isNull);

    project['closed'] = true;
    await at(DateTime(2026, 12, 4, 3));
    expect(tools.calls, hasLength(1));
    expect(a['reason'], 'The project is closed.');
    project['closed'] = false;
    expect(app.resumeMonitor(a), isNull);
    ws.setResearcherEnabled(project, false);
    await at(DateTime(2026, 12, 5, 3));
    expect(tools.calls, hasLength(1));
    expect(a['enabled'], isFalse);
    expect(a['reason'], contains('permission'));
  });

  test('a revoked account stops its watch before the next lookup', () async {
    ws.rows('accounts').add({
      'provider': 'youtube',
      'status': 'connected',
      'canRead': true,
    });
    final monitor = watch(accountId: 'youtube');
    await at(DateTime(2026, 12, 1, 3));
    expect(tools.calls, hasLength(1));
    ws.rows('accounts').single['status'] = 'disconnected';
    await at(DateTime(2026, 12, 2, 3));
    expect(tools.calls, hasLength(1));
    expect(monitor['enabled'], isFalse);
    expect(monitor['reason'], contains('account'));
  });

  test('days follow the creator across midnight and time zones', () async {
    ws.data['timeZoneOffsetMinutes'] = 330;
    clock = DateTime.utc(2026, 12, 1, 6);
    final monitor = watch(minute: 23 * 60 + 30);
    Future<void> utc(int d, int h, int m) => at(DateTime.utc(2026, 12, d, h, m));
    await utc(1, 17, 59);
    expect(tools.calls, isEmpty);
    await utc(1, 18, 0);
    expect(tools.calls, hasLength(1));
    expect(monitor['lastRunDay'], '2026-12-01');
    await utc(1, 18, 45); // 00:15 the next day
    expect(tools.calls, hasLength(1));
    ws.data['timeZoneOffsetMinutes'] = -480; // travelling west
    await utc(2, 7, 45); // 23:45 on 1 December again
    expect(tools.calls, hasLength(1), reason: 'That day was already checked.');
    await utc(3, 7, 45);
    expect(tools.calls, hasLength(2));
  });

  test('a missed time is caught up once, weekly watches included', () async {
    final daily = watch();
    final weekly = watch(topic: 'Roads', cadence: 'weekly'); // a Tuesday
    await at(DateTime(2026, 12, 5, 11));
    expect(daily['lastRunDay'], '2026-12-05');
    expect(weekly['lastRunDay'], '2026-12-01');
    expect(tools.calls, hasLength(2));
    await at(DateTime(2026, 12, 5, 12));
    expect(tools.calls, hasLength(2));
    await at(DateTime(2026, 12, 8, 3));
    expect(weekly['lastRunDay'], '2026-12-08');
    expect(tools.calls, hasLength(4));
  });

  test('a new watch waits for the time it promised', () async {
    clock = DateTime(2026, 12, 1, 12);
    final monitor = watch(minute: 180);
    expect(monitor['nextRun'], startsWith('2026-12-02T03:00'));
    await app.runChecks();
    expect(tools.calls, isEmpty);
    await at(DateTime(2026, 12, 2, 3));
    expect(tools.calls, hasLength(1));
  });

  test('quiet hours hold the notice, not the research, and tell once', () async {
    tools.answer = (_, _) =>
        _Tools.videos([video('aaaaaaaaaaa', on: '2026-12-01T01:30:00')]);
    final monitor = watch(delivery: 'notify');
    List<Data> notices() => ws
        .messages('home')
        .where((m) => m['source'] == 'Topic monitor')
        .toList();
    await at(DateTime(2026, 12, 1, 3));
    expect(monitor['newResultCount'], 1);
    expect(notices(), isEmpty);
    restart();
    await at(DateTime(2026, 12, 1, 7, 1));
    expect(notices(), hasLength(1));
    await at(DateTime(2026, 12, 1, 7, 2));
    expect(notices(), hasLength(1));
    expect(pending(), isEmpty);
  });

  group('non-YouTube research', () {
    final queries = <Object?>[];
    late List<Object> rows;
    late int status;

    Future<TregReply> transport(
      String method,
      Uri uri,
      Map<String, String> headers,
      Object? body, {
      required bool followRedirects,
    }) async {
      expect(uri.path, '/call/treg.x.search.posts:free');
      expect(followRedirects, isFalse);
      queries.add(body);
      if (status == 429) return const TregReply(429, '{}', {'retry-after': '900'});
      return TregReply(200, jsonEncode({
        'output': {'posts': rows, 'next_cursor': 'not-within-watch-budget'},
      }), {'x-treg-cost-micro': '0'});
    }

    setUp(() {
      queries.clear();
      status = 200;
      rows = [];
      restart(treg: transport);
      app.treg.connect('treg_fixture_watch');
    });

    testWidgets('Run now refreshes a disconnected watch in the open Calendar', (
      t,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      t.view.physicalSize = const Size(1280, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      app.treg.remove();
      final monitor = watch(platform: ResearchPlatform.x, budget: 1);
      await (app.engine as FakeEngine).connect();
      await t.pumpWidget(CreatorApp(ws, controller: app));

      Future<void> tap(Finder target) async {
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await t.pumpAndSettle();
      await tap(find.widgetWithText(TextButton, 'Projects'));
      await tap(find.text('History studio').first);
      final sidebar = find.byKey(const ValueKey('workspace-sidebar'));
      await tap(find.descendant(of: sidebar, matching: find.text('Schedule')));
      final card = find.ancestor(
        of: find.text('Monitor · Roman bridges'),
        matching: find.byType(Card),
      );
      Finder statusText(String text) =>
          find.descendant(of: card, matching: find.textContaining(text));
      final runNow = find.descendant(of: card, matching: find.text('Run now'));
      const nextAction = 'Connect Treg Free in Settings.';

      expect(statusText('Status: Scheduled'), findsOneWidget);
      expect(statusText(nextAction), findsNothing);
      await tap(runNow);
      expect(
        statusText('Status: Not checked · Treg Free is not connected.'),
        findsOneWidget,
      );
      expect(statusText(nextAction), findsOneWidget);
      expect(monitor['lastOutcome'], 'denied');
      expect(monitor['nextAction'], nextAction);
      expect((monitor['history'] as List).single['nextAction'], nextAction);
      expect(queries, isEmpty);

      app.treg.connect('treg_fixture_watch');
      clock = clock.add(const Duration(seconds: 1));
      await tap(runNow);
      expect(statusText('Status: Checked'), findsOneWidget);
      expect(statusText(nextAction), findsNothing);
      expect(monitor['lastOutcome'], 'empty');
      expect(monitor['nextAction'], isNull);
      expect(queries, hasLength(1));
      final lastSuccess = monitor['lastSuccessfulCheck'];
      status = 429;
      clock = clock.add(const Duration(days: 1));
      await tap(runNow);
      expect(statusText('Status: Not checked'), findsOneWidget);
      expect(statusText('Status: Checked'), findsNothing);
      expect(monitor['lastOutcome'], 'rateLimited');
      expect(monitor['lastSuccessfulCheck'], lastSuccess);
      expect(queries, hasLength(2));
      expect(monitor['history'], hasLength(3));
      expect(tools.calls, isEmpty);
      await t.pumpWidget(const SizedBox.shrink());
    });

    test('an X watch respects consent and delivers typed results only once', () async {
      final monitor = watch(platform: ResearchPlatform.x, budget: 1);
      await at(DateTime(2026, 12, 1, 3));
      expect(queries, isEmpty);
      expect(monitor['lastOutcome'], 'denied');
      expect(monitor['platform'], 'x');
      expect(pending(), isEmpty);

      app.treg.setScheduledEnabled(true);
      const post = {
        'id': '12345',
        'url': 'https://x.com/creator/status/12345',
        'title': 'Roman bridges',
        'text': 'New public post',
      };
      rows = [post, post, {'unexpected': 'not a finding'}];
      final observed = DateTime(2026, 12, 2, 3);
      await at(observed);
      expect(queries, [{'q': 'Roman bridges'}]);
      expect(monitor['lastOutcome'], 'partial');
      expect(monitor['coverage'], 'Treg Free · X');
      expect(monitor['lastUnidentifiedResultCount'], 1);
      expect((monitor['history'] as List).first['unidentified'], 1);
      expect(monitor['lastSeenIds'], ['x:12345']);
      final brief = pending().single;
      expect(brief['summary'], contains('on X. 1 returned row was unidentified.'));
      expect((brief['items'] as List).single, {
        'provider': 'Treg Free',
        'platform': 'x',
        'kind': 'post',
        'id': 'x:12345',
        'canonicalId': '12345',
        'url': 'https://x.com/creator/status/12345',
        'retrievedAt': observed.toIso8601String(),
        'observedAt': observed.toIso8601String(),
        'title': 'Roman bridges',
        'excerpt': 'New public post',
      });

      await at(DateTime(2026, 12, 3, 3));
      expect(queries, hasLength(2));
      expect(monitor['newResultCount'], 0);
      expect(pending(), hasLength(1));
      expect(tools.calls, isEmpty);
    });

    test('an empty or unidentified X answer is not a YouTube fallback', () async {
      app.treg.setScheduledEnabled(true);
      final monitor = watch(platform: ResearchPlatform.x);
      await at(DateTime(2026, 12, 1, 3));
      expect(monitor['lastOutcome'], 'empty');
      rows = [{'unexpected': 'not a finding'}];
      await at(DateTime(2026, 12, 2, 3));
      expect(monitor['status'], contains('trying again'));
      expect((monitor['history'] as List).first['unidentified'], 1);
      expect(tools.calls, isEmpty);
      expect(pending(), isEmpty);
    });

    test('a typed rate limit keeps the watch retry delay and never switches', () async {
      app.treg.setScheduledEnabled(true);
      status = 429;
      final monitor = watch(platform: ResearchPlatform.x);
      await at(DateTime(2026, 12, 1, 3));
      expect((monitor['run'] as Map)['retryAt'], DateTime(2026, 12, 1, 3, 15).toIso8601String());
      await at(DateTime(2026, 12, 1, 3, 14));
      expect(queries, hasLength(1));
      expect(tools.calls, isEmpty);
    });
  });

  group('Monid first', () {
    final contracts =
        jsonDecode(
              File(
                'assets/research/monid-free-contracts.json',
              ).readAsStringSync(),
            )
            as Object;
    Map contract(String endpoint) {
      Map? found;
      void walk(Object? value) {
        if (value is Map) {
          if (value['endpoint'] == endpoint && value['input'] is Map) {
            found = value;
          }
          value.values.forEach(walk);
        } else if (value is List) {
          value.forEach(walk);
        }
      }

      walk(contracts);
      return found!;
    }

    final requests = <String>[];
    var status = 200;
    String? runBody;
    Future<(int, String)> transport(
      String method,
      Uri uri,
      Map<String, String> headers,
      Object? body, {
      required bool followRedirects,
    }) async {
      final asked = body is Map ? body : jsonDecode('${body ?? '{}'}') as Map;
      if (uri.path == '/v1/inspect') {
        return (200, jsonEncode(contract('${asked['endpoint']}')));
      }
      requests.add('${asked['endpoint']} ${jsonEncode(asked['input'])}');
      return (
        status,
        status == 200
            ? runBody ?? File(
                'test/fixtures/monid/real_run_youtube_search.json',
              ).readAsStringSync()
            : jsonEncode({'retryAfter': 900}),
      );
    }

    setUp(() {
      requests.clear();
      status = 200;
      runBody = null;
      restart(transport: transport);
      app.vault.write(MonidClient.keyName, 'test-key');
      app.monid.setScheduledEnabled(true);
    });

    test('the recorded response counts and direct lookup is not needed', () async {
      final monitor = watch();
      await at(DateTime(2026, 12, 1, 3));
      expect(requests.single, contains('"body":{"query":"Roman bridges"'));
      expect(tools.calls, isEmpty);
      expect(monitor['newResultCount'], greaterThan(0));
      expect(monitor['coverage'], 'Monid free YouTube search');
    });

    test('typed watch evidence reaches the brief with its original fields', () async {
      const id = 'typedVideo1';
      runBody = jsonEncode({
        'status': 'COMPLETED',
        'providerResponse': {'httpStatus': 200},
        'output': {
          'results': [
            {
              'video_id': id,
              'title': 'Typed public video',
              'channel': {'name': 'Artist History', 'handle': '@RomanStudio'},
              'duration_seconds': 42,
            },
            {'video_id': id, 'title': 'Duplicate'},
            {'video_id': 'otherVideo1', 'channel': 'Other channel'},
          ],
        },
      });
      final monitor = watch(topic: '', channels: ['RomanStudio'], monidOnly: true);
      final firstCheck = DateTime(2026, 12, 1, 3);
      await at(firstCheck);
      expect(requests.single, startsWith('/free/youtube/search '));
      expect(monitor['lastOutcome'], 'ok');
      expect(monitor['lastSeenIds'], [id]);
      expect((pending().single['items'] as List).single, {
        'provider': 'Monid',
        'platform': 'youtube',
        'id': id,
        'url': 'https://www.youtube.com/watch?v=$id',
        'retrievedAt': firstCheck.toIso8601String(),
        'title': 'Typed public video',
        'channel': 'Artist History',
        'durationSec': 42,
      });
      expect(tools.calls, isEmpty);

      clock = firstCheck.add(const Duration(minutes: 1));
      await app.runMonitorNow(monitor);
      expect(requests, hasLength(1), reason: 'The provider result was cached.');
      expect(monitor['newResultCount'], 0);
      expect(pending(), hasLength(1));
    });

    test('a channel watch uses typed uploads but never without consent', () async {
      runBody = jsonEncode({
        'status': 'COMPLETED',
        'providerResponse': {'httpStatus': 200},
        'output': {'videos': []},
      });
      final monitor = watch(topic: '', channels: ['@RomanStudio'], monidOnly: true);
      app.monid.setScheduledEnabled(false);
      await at(DateTime(2026, 12, 1, 3));
      expect(requests, isEmpty);
      expect(monitor['lastOutcome'], 'denied');

      app.monid.setScheduledEnabled(true);
      await at(DateTime(2026, 12, 2, 3));
      expect(requests.single, startsWith('/free/youtube/channel-videos '));
      expect(requests.single, contains('"channel":"@RomanStudio"'));
      expect(monitor['lastOutcome'], 'empty');
      expect(tools.calls, isEmpty);
      expect(pending(), isEmpty);
    });

    test('a rate limit falls back to the direct lookup within the budget', () async {
      status = 429;
      tools.answer = (_, _) => _Tools.videos([video('aaaaaaaaaaa')]);
      final monitor = watch();
      await at(DateTime(2026, 12, 1, 3));
      expect(tools.calls, hasLength(1));
      expect(monitor['newResultCount'], 1);
      expect(monitor['coverage'], 'Direct YouTube search');
      final tight = watch(topic: 'Roads', budget: 1);
      clock = DateTime(2026, 12, 2, 3);
      await app.runMonitorNow(tight);
      expect(tools.calls, hasLength(1), reason: 'One call was allowed.');
    });

    test('an only-Monid watch honors the wait and never switches', () async {
      status = 429;
      final monitor = watch(monidOnly: true);
      await at(DateTime(2026, 12, 1, 3));
      await at(DateTime(2026, 12, 1, 3, 14));
      expect(requests, hasLength(1));
      await at(DateTime(2026, 12, 1, 3, 15));
      expect(requests, hasLength(2));
      expect(tools.calls, isEmpty);
      app.vault.delete(MonidClient.keyName);
      await at(DateTime(2026, 12, 2, 3));
      expect(tools.calls, isEmpty);
      expect(monitor['lastOutcome'], 'denied');
      expect(monitor['nextAction'], 'Check Monid in Settings.');
    });
  });
}
