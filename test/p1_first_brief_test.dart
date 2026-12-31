import 'dart:async';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';

/// The brief that comes with the first Main Chat message of the day, by the
/// test's clock. Public sources are scripted.
void main() {
  List<Data> briefs(Bench b) => [for (final m in b.ws.messages('home')) if (m['source'] == 'Morning brief') m];
  Future<void> ready(Bench b) async {
    for (var i = 0; i < 300 && (b.ws.data['briefDelivery'] as Map?)?['state'] == 'preparing'; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Data project(Bench b, {String topic = 'pottery wheel', String extra = ''}) {
    final p = b.ws.create('Pottery Reels', 'Platform: YouTube\nFormat: Long video\nNiche: $topic\nGoal: beat the Hartwell offer$extra', kinds.indexOf('Long video'));
    b.kit.answers['youtube_search'] = (_) => {'ok': true, 'results': [
      {'id': 'abcdefghijk', 'title': 'Pottery wheel basics', 'url': 'https://www.youtube.com/watch?v=abcdefghijk', 'duration': 900, 'published': '2 days ago', 'viewCount': 5000, 'channel': 'Clay'},
    ]};
    return p;
  }

  for (final (h, m) in [(6, 30), (17, 0), (0, 5)]) {
    test('a first message at $h:$m brings a refreshed brief, once', () async {
      final b = await bench(brief: true);
      project(b);
      b.now = DateTime(2026, 3, 10, h, m);
      await b.say('hey');
      await ready(b);
      expect(briefs(b), hasLength(1));
      expect(briefs(b).single['body'], allOf(contains('Pottery wheel basics'), contains('checked 2026-03-10'), contains('### Next')));
      final asked = b.log.where((c) => c.$1 == 'youtube_search').toList();
      expect(asked, hasLength(1));
      expect('${asked.single.$2}', allOf(contains('pottery'), isNot(contains('Hartwell'))), reason: 'only the topic leaves the device');
      await b.say('and what now?');
      await ready(b);
      expect(briefs(b), hasLength(1));
    });
  }

  test('nothing at 09:00 when the creator has not written, nor on opening', () async {
    final b = await bench(brief: true);
    project(b);
    b.now = DateTime(2026, 3, 10, 9);
    await b.ctrl.runChecks();
    await b.restart();
    await b.ctrl.runChecks();
    expect(briefs(b), isEmpty);
    expect(b.log.where((c) => c.$1 == 'youtube_search'), isEmpty);
  });

  test('project messages, automated turns and retries do not bring it', () async {
    final b = await bench(brief: true);
    final p = project(b);
    await b.say('How is it going here?', thread: '${p['id']}/0');
    await b.ctrl.sendMessage(rawText: 'Scheduled check', threadKey: 'home', automated: true, forceAi: true);
    await b.settle();
    expect(briefs(b), isEmpty);
    await b.say('hello', id: 'm1');
    expect(briefs(b), hasLength(1));
  });

  test('two messages at once, and a restart, make one brief', () async {
    final b = await bench(brief: true);
    project(b);
    await Future.wait([b.say('hey'), b.say('/note buy clay')]);
    await ready(b);
    expect(briefs(b), hasLength(1));
    await b.restart();
    await b.say('hello again');
    expect(briefs(b), hasLength(1));
    b.now = b.now.add(const Duration(days: 1));
    await b.say('morning');
    expect(briefs(b), hasLength(2));
  });

  test('a crash while it is prepared finishes the same message later', () async {
    final b = await bench(brief: true);
    project(b);
    b.kit.gate = Completer();
    await b.say('hey');
    expect(briefs(b).single['body'], contains('Still checking'));
    final id = briefs(b).single['id'];
    await b.restart();
    b.ws.data['offerDailyBrief'] = true;
    project(b);
    await b.say('back again');
    await ready(b);
    expect(briefs(b).single['id'], id);
    expect(briefs(b).single['body'], isNot(contains('Still checking')));
  });

  test('local midnight and a changed timezone never repeat a day', () async {
    final b = await bench(brief: true);
    b.now = DateTime(2026, 3, 10, 23, 58);
    await b.say('late');
    b.now = DateTime(2026, 3, 11, 0, 2);
    await b.say('early');
    expect(briefs(b), hasLength(2));
    b.now = DateTime(2026, 3, 10, 22);
    await b.say('flew west');
    expect(briefs(b), hasLength(2));
  });

  test('sending the same message again never brings a second brief', () async {
    final b = await bench(brief: true);
    project(b);
    await b.say('hello', id: 'm1');
    await ready(b);
    final body = briefs(b).single['body'];
    await b.say('hello', id: 'm1');
    await b.restart();
    await b.say('hello', id: 'm1');
    await ready(b);
    expect(briefs(b).single['body'], body);
    expect(b.log.where((c) => c.$1 == 'youtube_search'), hasLength(1));
  });

  test('the timezone setting decides the day and the times shown', () async {
    final b = await bench(brief: true);
    project(b);
    b.now = DateTime.utc(2026, 3, 11, 2, 30);
    b.ws.data['timeZoneOffsetMinutes'] = -420;
    await b.say('evening');
    await ready(b);
    expect(b.ws.data['dailyBriefShownDate'], '2026-03-10');
    expect(briefs(b).single['body'], contains('checked 2026-03-10 19:30'));
    // Changed to Tokyo, where it is already the 11th: a new day, one brief.
    b.now = b.now.add(const Duration(minutes: 10));
    b.ws.data['timeZoneOffsetMinutes'] = 540;
    await b.say('landed');
    await b.say('hello');
    await ready(b);
    expect(briefs(b), hasLength(2));
    expect(briefs(b).last['body'], contains('checked 2026-03-11 11:30'), reason: 'ten-minute-old evidence is reused');
    expect(b.log.where((c) => c.$1 == 'youtube_search'), hasLength(1));
    // Back west, where it is the 10th again.
    b.ws.data['timeZoneOffsetMinutes'] = -420;
    await b.say('home again');
    expect(briefs(b), hasLength(2));
  });

  test('a second device that only reads never makes its own brief', () async {
    final b = await bench(brief: true);
    project(b);
    b.ws.data['phoneLink'] = <String, dynamic>{'reader': true, 'shared': <String, dynamic>{'on': true}};
    await b.say('hey');
    expect(briefs(b), isEmpty);
    expect(b.ws.data['dailyBriefShownDate'], isEmpty);
    expect(b.log, isEmpty);
    b.ws.data.remove('phoneLink');
    await b.say('hey from the main one');
    expect(briefs(b), hasLength(1));
  });

  test('work asked for in the first message starts at once and only once, before slow sources', () async {
    final b = await bench(brief: true)..acceptWork();
    project(b);
    b.kit.gate = Completer();
    await b.say('make a Short about glazing mistakes for YouTube', id: 'work-1');
    expect(b.started, hasLength(1));
    expect(briefs(b).single['body'], contains('Still checking'));
    b.kit.gate!.complete();
    b.kit.gate = null;
    await ready(b);
    expect(b.started, hasLength(1));
    expect(briefs(b).single['body'], contains('Pottery wheel basics'));
  });

  test('offline sources are named as not refreshed, then reused while fresh', () async {
    final b = await bench(brief: true);
    project(b);
    final works = b.kit.answers.remove('youtube_search')!;
    await b.say('hey');
    await ready(b);
    expect(briefs(b).last['body'], contains('could not be reached'));
    b.kit.answers['youtube_search'] = works;
    b.now = DateTime(2026, 3, 11, 0, 1);
    await b.say('hey');
    await ready(b);
    expect(briefs(b).last['body'], contains('Pottery wheel basics'));
    b.log.clear();
    b.now = DateTime(2026, 3, 11, 23, 59);
    await b.say('hey');
    expect(b.log, isEmpty);
  });

  test('a fresh day reviews public evidence again even after a late evening brief', () async {
    final b = await bench(brief: true);
    project(b);
    b.now = DateTime(2026, 3, 10, 22);
    await b.say('hey');
    await ready(b);
    b.log.clear();
    b.now = DateTime(2026, 3, 11, 6);
    await b.say('hey');
    await ready(b);
    expect(b.log.where((c) => c.$1 == 'youtube_search'), hasLength(1));
    expect(briefs(b).last['body'], contains('checked 2026-03-11 06:00'));
  });

  test('old numbers are dated and called old; none are invented', () async {
    final b = await bench(brief: true);
    b.ws.recordMetric(channel: 'YouTube', on: DateTime(2026, 2, 20), count: 803, source: 'manual');
    await b.say('hey');
    expect(briefs(b).single['body'], allOf(contains('803 recorded 2026-02-20'), contains('not a current figure')));
    expect(briefs(b).single['body'], contains('No project has a topic'));
  });

  test('switched off, paused or skipped today: none', () async {
    final off = await bench();
    await off.say('hey');
    expect(briefs(off), isEmpty);
    final skip = await bench(brief: true);
    project(skip);
    await skip.say("hey, skip today's brief please");
    await skip.say('what should I film?');
    expect(briefs(skip), isEmpty);
    expect(skip.log.where((c) => c.$1 == 'youtube_search'), isEmpty);
    skip.now = skip.now.add(const Duration(days: 1));
    await skip.say('hey');
    expect(briefs(skip), hasLength(1));
    final paused = await bench(brief: true);
    await paused.ctrl.pauseAll();
    await paused.say('hey');
    expect(briefs(paused), isEmpty);
  });

  test('"do not search the web" keeps the brief on this device', () async {
    final b = await bench(brief: true);
    project(b);
    await b.say('hey, do not search the web today');
    await ready(b);
    expect(b.log.where((c) => c.$1.contains('search')), isEmpty);
    expect(briefs(b).single['body'], contains('left out, as you asked'));
  });

  test('what needs the creator comes first', () async {
    final b = await bench(brief: true);
    final p = project(b);
    b.ws.goals.insert(0, {'id': 'g1', 'workspaceId': p['id'], 'title': 'Glaze video', 'status': 'needs_input', 'reason': 'The recording is missing.', 'updatedAt': b.now.toIso8601String()});
    await b.say('hey');
    await ready(b);
    final body = '${briefs(b).single['body']}';
    expect(body.indexOf('### Needs you'), lessThan(body.indexOf('### Results')));
    expect(body, contains('The recording is missing.'));
  });
}
