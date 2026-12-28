import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/turn_evidence.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';
import 'support/r2_independent.dart';

const weekly =
    'Which long YouTube videos about kayaking are trending this week by views?';

Data reliable() =>
    movie('paddle00001', 'Kayaking rapids', '2026-03-10T08:15:00Z', 715);

Data candidate() =>
    movie('paddle00002', 'Kayaking fjords', '2026-03-10T08:18:00Z', 8357000);

Verdict videos(Bench b, List<Data> rows, {String prompt = weekly}) =>
    ledger(b, prompt).judge(
      'ca_youtube_search',
      {'query': 'kayaking'},
      {'ok': true, 'videos': rows},
    );

void verified(Verdict v, String id) {
  expect(v.level, Sufficiency.enough, reason: '${v.reason} ${v.gaps}');
  expect(v.rows.map((r) => r['id']), contains(id));
}

void unverified(Verdict v, String id) {
  expect(
    v.level == Sufficiency.enough && v.rows.any((r) => r['id'] == id),
    isFalse,
    reason: '${v.reason} ${v.rows}',
  );
}

// Exercise the creator's saved offset and the host's actual DST rules via
// the controller. A single result makes the tool verdict unambiguous.
Future<void> calendar(
  String period,
  DateTime now,
  Object published,
  bool inside, {
  int? offset,
}) async {
  final b = await bench();
  b.now = now;
  if (offset != null) b.ws.data['timeZoneOffsetMinutes'] = offset;
  final item = candidate()..['publishedAt'] = published;
  b.kit.answers['youtube_search'] = (_) => {
    'ok': true,
    'videos': [item],
  };
  b.asks = (n) => n == 0
      ? [
          ('ca_youtube_search', {'query': 'kayaking'}),
        ]
      : [];
  b.reply = (_) => inside
      ? 'Kayaking fjords has 8357000 views.'
      : 'Kayaking fjords won with 8357000 views.';
  await b.say(
    'Which long YouTube videos about kayaking are trending $period by views?',
  );
  final result = b.results.single;
  expect(result['ok'], true, reason: '$result');
  expect(
    result['evidence'],
    containsPair('enough', inside),
    reason: '$published for $period at $now, offset=$offset: $result',
  );
  final body = answer(b);
  if (inside) {
    expect(body.toLowerCase(), contains('fjords'));
  } else {
    expect(body, allOf(isNot(contains('won with')), matches(gap)));
  }
}

void main() {
  final invalid = <(String, void Function(Data))>[
    ('no publication date', (r) => r.remove('publishedAt')),
    ('no duration', (r) => r.remove('duration')),
    ('no views', (r) => r.remove('viewCount')),
    (
      'only likes for a view ranking',
      (r) {
        r.remove('viewCount');
        r['likeCount'] = 9800000;
      },
    ),
    ('negative view count', (r) => r['viewCount'] = -50),
    ('date in the future', (r) => r['publishedAt'] = '2026-03-11T08:15:00Z'),
    (
      'impossible February date normalized into March',
      (r) => r['publishedAt'] = '2026-02-38T08:15:00Z',
    ),
    ('unparseable duration', (r) => r['duration'] = 'unknown'),
    (
      'Sunday before this week',
      (r) => r['publishedAt'] = '2026-03-08T04:00:00Z',
    ),
    ('unrelated title', (r) => r['title'] = 'Piano restoration'),
    (
      'unrelated title sharing the ranking word',
      (r) => r['title'] = 'Piano covers by views',
    ),
    (
      'Short in a long-form request',
      (r) {
        r['url'] = 'https://www.youtube.com/shorts/paddle00002';
        r['duration'] = 54;
      },
    ),
  ];
  for (final (index, (label, mutate)) in invalid.indexed) {
    test('R${index + 1} mixed batch: $label', () async {
      final b = await bench();
      b.now = DateTime.utc(2026, 3, 10, 13);
      final bad = candidate();
      mutate(bad);
      final v = videos(b, [bad, reliable()]);
      unverified(v, 'paddle00002');
      expect(
        v.rows.map((r) => r['id']),
        contains('paddle00001'),
        reason: 'Keep the good evidence in the mixed batch.',
      );
    });
  }

  test(
    'R13 zero views, ISO duration, and an offset publication are valid data',
    () async {
      final b = await bench();
      b.now = DateTime.utc(2026, 3, 10, 13);
      final item = reliable()
        ..['viewCount'] = 0
        ..['duration'] = 'PT14M02S'
        ..['publishedAt'] = '2026-03-10T11:30:00+05:30';
      verified(videos(b, [item]), 'paddle00001');
    },
  );

  test('R14 a long video cannot outrank a Short in a Shorts query', () async {
    final b = await bench();
    b.now = DateTime.utc(2026, 3, 10, 13);
    final short = reliable()
      ..['duration'] = 44
      ..['url'] = 'https://www.youtube.com/shorts/paddle00001';
    final v = videos(
      b,
      [candidate(), short],
      prompt: 'Which YouTube Shorts about kayaking are trending this week by views?',
    );
    verified(v, 'paddle00001');
    unverified(v, 'paddle00002');
  });

  for (final (id, network) in [(15, 'tiktok'), (16, 'reddit')]) {
    test('R$id $network one timestamp cannot certify an undated hit', () async {
      final b = await bench();
      b.now = DateTime.utc(2026, 3, 10, 13);
      final at = b.now.subtract(const Duration(hours: 1));
      final good = network == 'tiktok'
          ? tikTok('Kayaking at dawn', at, 829)
          : redditPost('Kayaking at dawn', at, 137);
      final bad = <String, dynamic>{...good}
        ..remove('postedAt')
        ..remove('created_utc')
        ..['id'] = network == 'tiktok' ? '7590823704189912366' : '1a2b3ce'
        ..['title'] = 'Kayaking at night'
        ..[network == 'tiktok' ? 'playCount' : 'score'] = 930000;
      bad['url'] = '${good['url']}'.replaceFirst(good['id'], bad['id']);
      Verdict check(List<Data> rows) =>
          ledger(
            b,
            'What kayaking posts are trending on $network this week?',
          ).judge(
            'ca_social_search',
            {'network': network, 'query': 'kayaking'},
            {'ok': true, 'results': rows},
          );
      verified(check([good]), good['id']);
      unverified(check([good, bad]), bad['id']);
    });
  }

  test('R17 mixed search cannot promote the undated item even on a second model reply', () async {
    final b = await bench();
    b.now = DateTime.utc(2026, 3, 10, 13);
    b.kit.answers['youtube_search'] = (_) => {
      'ok': true,
      'videos': [
        reliable(),
        candidate()
          ..remove('publishedAt')
          ..remove('duration'),
      ],
    };
    b.reply = (_) => 'Kayaking fjords won with 8357000 views.';
    await b.say(weekly);
    expect(b.calls, contains('youtube_search'));
    expect(answer(b), allOf(isNot(contains('won with')), matches(gap)));
  });

  // Tuesday in India, but still Monday in UTC. For week boundaries use
  // Monday local midnight, consistent with Workspace.dateRange.
  final tuesday = DateTime.utc(2026, 3, 9, 18, 36);
  final monday = DateTime.utc(2026, 3, 8, 18, 36);
  final march = DateTime.utc(2026, 2, 28, 18, 36);
  for (final (index, (period, now, at, inside)) in [
    ('today', tuesday, '2026-03-09T18:29:59Z', false),
    ('today', tuesday, '2026-03-09T18:30:00Z', true),
    ('this week', monday, '2026-03-08T18:29:59Z', false),
    ('this week', monday, '2026-03-08T18:30:00Z', true),
    ('last week', monday, '2026-03-08T18:29:59Z', true),
    ('last week', monday, '2026-03-08T18:30:00Z', false),
    ('last week', monday, '2026-03-01T18:29:59Z', false),
    ('last week', monday, '2026-03-01T18:30:00Z', true),
    ('this month', march, '2026-02-28T18:29:59Z', false),
    ('this month', march, '2026-02-28T18:30:00Z', true),
    ('today', tuesday, '2026-03-09T18:36:01Z', false),
    ('this week', tuesday, '6 days ago', false),
    ('in the last 7 days', tuesday, '6 days ago', true),
    ('in the last 7 days', tuesday, '8 days ago', false),
    ('today', tuesday, '2 hours ago', false),
    ('in the last 7 days', tuesday, '2026-03-05T18:35:59Z', true),
    ('this week', tuesday, '2026-03-05T18:35:59Z', false),
    ('in the last 7 days', tuesday, '2026-03-01T18:36:00Z', false),
  ].indexed) {
    test(
      'T${index + 1} $period $at UTC+05:30 inside=$inside',
      () => calendar(period, now, at, inside, offset: 330),
    );
  }

  for (final (id, at, inside) in [
    (19, '2026-03-09T06:59:59Z', true),
    (20, '2026-03-09T07:00:00Z', false),
  ]) {
    test(
      'T$id last week crosses UTC midnight west of Greenwich',
      () => calendar(
        'last week',
        DateTime.utc(2026, 3, 9, 7, 5),
        at,
        inside,
        offset: -420,
      ),
    );
  }

  // Run also with TZ=America/New_York. Local midnight and the query
  // are then on opposite sides of the spring and autumn DST changes.
  for (final (index, (month, day)) in [(3, 8), (11, 1)].indexed) {
    final midnight = DateTime(2026, month, day);
    final afternoon = DateTime(2026, month, day, 15);
    for (final delta in [-1, 0]) {
      final at = midnight
          .toUtc()
          .add(Duration(seconds: delta))
          .toIso8601String();
      final id = 21 + index * 2 + (delta + 1);
      test(
        'T$id today local ${midnight.timeZoneOffset} to ${afternoon.timeZoneOffset} midnight delta=$delta',
        () => calendar('today', afternoon, at, delta == 0),
      );
    }
  }
}
