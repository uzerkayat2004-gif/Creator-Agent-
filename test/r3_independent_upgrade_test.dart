import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/project_brief.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';
import 'support/r2_independent.dart';

const cached = 'Pottery archived example';
const oldUrl = 'https://www.youtube.com/watch?v=oldpots0001';
final start = DateTime.utc(2026, 3, 10, 9);

void legacy(
  Bench b,
  Data p, {
  int hours = 2,
  String title = cached,
  String url = oldUrl,
}) {
  // On disk in 0.17.0. Store before reopening SQLite, including the
  // old concatenated platform key and the title/url projection.
  final brief = ProjectBrief.of(p);
  final all = b.ws.data['briefEvidence'] ??= <String, dynamic>{};
  all[p['id']] = {
    'at': start.subtract(Duration(hours: hours)).toIso8601String(),
    'key': contentHash('${brief.topicForSearch}|${brief.platforms.join()}'),
    'rows': [
      {'title': title, 'url': url},
    ],
  };
}

List<Data> briefs(Bench b) =>
    b.ws.messages('home').where((m) => m['source'] == 'Morning brief').toList();

Future<String> next(
  Bench b, {
  int day = 0,
  bool multiple = false,
  bool offline = false,
}) async {
  b.ws.data['timeZoneOffsetMinutes'] = 0;
  await b.restart(monid: multiple);
  b.now = start.add(Duration(days: day));
  if (multiple) b.ctrl.monid.setScheduledEnabled(true);
  b.log.clear();
  String topic(Map args) =>
      [
        'pottery',
        'weaving',
        'embroidery',
        'cycling',
        'sailing',
        'origami',
      ].firstWhere(
        (t) => '${args['query']}'.toLowerCase().contains(t),
        orElse: () => 'unknown',
      );
  Data fresh(Map args) => movie(
    'newpots0001',
    '${topic(args)} fresh example',
    b.now.subtract(const Duration(hours: 1)).toIso8601String(),
    748,
  );
  b.kit.answers['youtube_search'] = (args) => offline
      ? {'ok': false, 'error': 'offline'}
      : {
          'ok': true,
          'videos': [fresh(args)],
        };
  b.monidRows = (path, args) => path.contains('tiktok')
      ? [
          tikTok(
            '${topic(args)} TikTok demonstration',
            b.now.subtract(const Duration(hours: 1)),
            510,
          ),
        ]
      : [fresh(args)];
  final before = briefs(b).length;
  await b.say('Good morning');
  for (
    var i = 0;
    i < 400 && b.ws.data['briefDelivery']?['state'] == 'preparing';
    i++
  ) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(b.ws.data['briefDelivery']['state'], 'delivered');
  expect(briefs(b), hasLength(before + 1));
  final calls = List.of(b.log);
  expect(calls.length, lessThanOrEqualTo(4), reason: '$calls');
  await b.say('Thanks');
  expect(briefs(b), hasLength(before + 1));
  expect(b.log, calls);
  return briefs(b).last['body'] as String;
}

void main() {
  test(
    'M1 matching fresh evidence survives disk upgrade and a second restart',
    () async {
      final b = await bench(brief: true);
      legacy(b, studio(b, 'pottery'));
      final body = await next(b);
      expect(
        body,
        allOf(contains(cached), contains(oldUrl), contains('07:00')),
      );
      expect(b.log, isEmpty);
      await b.restart();
      await b.say('Hello again');
      expect(briefs(b), hasLength(1));
      expect(briefs(b).single['body'], body);
      expect(b.log, isEmpty);
      expect(await next(b, day: 1), contains('pottery fresh example'));
    },
  );

  test('M2 different niche invalidates a recent old key', () async {
    final b = await bench(brief: true);
    final p = studio(b, 'pottery');
    legacy(b, p);
    p['goal'] = '${p['goal']}'.replaceFirst('pottery', 'weaving');
    final body = await next(b);
    expect(body, isNot(contains(cached)));
    expect(body, contains('weaving fresh example'));
    expect(b.log.toString(), contains('weaving'));
  });

  test('M3 old evidence is for the first platform only', () async {
    final b = await bench(brief: true);
    final p = studio(b, 'pottery', platforms: 'YouTube and TikTok');
    p['goal'] = '${p['goal']}'.replaceFirst('Long video', 'Posts');
    expect(ProjectBrief.of(p).platforms, ['youtube', 'tiktok']);
    legacy(b, p);
    final body = await next(b, multiple: true);
    expect(body, contains(cached));
    expect(body, contains('TikTok'));
    expect(body, matches(gap));
    expect(b.log, isEmpty);
    expect(
      await next(b, multiple: true, day: 1),
      contains('TikTok demonstration'),
    );
    expect(b.calls.join(), contains('tiktok'));
    expect(
      await next(b, multiple: true, day: 2),
      contains('pottery fresh example'),
    );
    expect(b.calls.join(), contains('youtube'));
  });

  test(
    'M4 two cached projects leave the lookup budget for two others',
    () async {
      final b = await bench(brief: true);
      legacy(b, studio(b, 'pottery'));
      legacy(
        b,
        studio(b, 'weaving'),
        title: 'Weaving example',
        url: 'https://www.youtube.com/watch?v=oldloom0001',
      );
      for (final t in ['cycling', 'sailing', 'origami']) {
        studio(b, t)['backlog'] = false;
      }
      final body = await next(b);
      expect(
        body,
        allOf(contains(cached), contains('Weaving example'), matches(gap)),
      );
      expect(b.log, hasLength(2));
      final queries = [for (final (_, args) in b.log) '${args['query']}'];
      expect(queries.toSet(), hasLength(2));
      expect(queries.join(), isNot(matches(RegExp('weaving|pottery'))));
      final missed = [
        'cycling',
        'sailing',
        'origami',
      ].singleWhere((topic) => !queries.join().contains(topic));
      expect(body.toLowerCase(), contains(missed));
      await next(b, day: 1);
      expect(b.log.toString(), contains(missed));
    },
  );

  test('M5 old check date disclosed after an outage', () async {
    final b = await bench(brief: true);
    legacy(b, studio(b, 'pottery'), hours: 72);
    final body = await next(b, offline: true);
    expect(b.log, isNotEmpty);
    expect(body, matches(gap));
    expect(body, contains('2026-03-07'));
    expect(body, isNot(contains(cached)));
  });

  test('M6 changing platforms prevents reuse on a new destination', () async {
    final b = await bench(brief: true);
    final p = studio(b, 'pottery');
    legacy(b, p);
    p['goal'] = '${p['goal']}'
        .replaceFirst('YouTube', 'TikTok')
        .replaceFirst('Long video', 'Posts');
    final body = await next(b, multiple: true);
    expect(body, isNot(contains(cached)));
    expect(body, contains('TikTok demonstration'));
    expect(b.calls.join(), contains('tiktok'));
  });

  test(
    'M7 a check dated six hours in the future is not current evidence',
    () async {
      final b = await bench(brief: true);
      legacy(b, studio(b, 'pottery'), hours: -6);
      final body = await next(b);
      expect(body, isNot(contains(cached)));
      expect(body, contains('pottery fresh example'));
    },
  );

  test('M8 disabled Researcher stays excluded on upgrade', () async {
    final b = await bench(brief: true);
    final p = studio(b, 'pottery');
    legacy(b, p);
    b.ws.setResearcherEnabled(p, false);
    studio(b, 'cycling');
    final body = await next(b);
    expect(body, isNot(contains(cached)));
    expect(b.log.toString(), isNot(contains('pottery')));
    expect(body, contains('cycling fresh example'));
  });

  test('M9 after upgrade oldest successful checks go first', () async {
    final b = await bench(brief: true);
    legacy(b, studio(b, 'pottery'), hours: 25);
    legacy(
      b,
      studio(b, 'weaving'),
      hours: 78,
      title: 'Weaving',
      url: 'https://www.youtube.com/watch?v=oldloom0001',
    );
    studio(b, 'cycling');
    final body = await next(b);
    expect(
      b.log.toString(),
      allOf(
        contains('cycling'),
        contains('weaving'),
        isNot(contains('pottery')),
      ),
    );
    expect(body, contains('2026-03-09'));
    await next(b, day: 1);
    expect(b.log.toString(), contains('pottery'));
  });
}
