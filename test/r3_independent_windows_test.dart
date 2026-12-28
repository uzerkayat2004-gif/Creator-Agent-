import 'package:creator_agent/engine/account_broker.dart';
import 'package:creator_agent/engine/turn_evidence.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';
import 'support/r2_accounts.dart';
import 'support/r2_independent.dart';

const stats = 'How are our YouTube videos performing over the last 7 days?';
const args = {'channel': 'YouTube', 'days': 7};

void main() {
  // Local time is January 5, 2026, Monday at 00:30 in Kathmandu.
  // A date in the gap between two named periods belongs to neither.
  for (final (i, (period, stamp, inside)) in <(String, Object, bool)>[
    ('last year', '2025-12-31T18:14:59Z', true),
    ('last year', '2025-12-31T18:15:00Z', false),
    ('this year', '2025-12-31T18:15:00Z', true),
    ('last month', '2025-12-01', true),
    ('last month', '2026-01-01', false),
    ('yesterday', '2026-01-04T18:15:00Z', false),
    ('yesterday', '2026-01-04T18:14:59Z', true),
    ('this week', '2026-01-04T13:15:00-05:00', true),
    ('this week', '2026-01-04T13:14:59-05:00', false),
    ('this week', '2026-01-05T00:01:00', true),
    ('today', '2026-01-04T18:17:00Z', true),
    ('today', '2026-01-04T18:14:59Z', false),
    ('today', '2026-01-04T19:00:00Z', false),
    ('today', '2025-13-05T00:01:00', false),
    ('today', '2026-01-04T24:05:00', false),
    ('today', '2026-01-05T00:01:65', false),
    ('in the last 24 hours', '2026-01-03T18:45:01Z', true),
    ('in the last 24 hours', '2026-01-03T18:44:59Z', false),
    ('in the last two hours', '90 minutes ago', true),
    ('in the last two hours', '3h', false),
    ('last month and today', '2026-01-03T12:00:00Z', false),
    ('last month and today', '2025-12-20T12:00:00Z', true),
    ('last month and today', '2026-01-04T18:20:00Z', true),
    ('today', DateTime.utc(2026, 1, 4, 18, 22).millisecondsSinceEpoch, true),
    ('today', 999999999999999999, false),
  ].indexed) {
    test('D${i + 1} $period / $stamp / in range = $inside', () async {
      final b = await bench();
      b.now = DateTime.utc(2026, 1, 4, 18, 45);
      b.ws.data['timeZoneOffsetMinutes'] = 345;
      b.kit.answers['youtube_search'] = (_) => {
        'ok': true,
        'videos': [movie('teacups0001', 'Pottery Cups', stamp, 72341)],
      };
      b.asks = (n) => n == 0
          ? [
              ('ca_youtube_search', {'query': 'pottery'}),
            ]
          : [];
      b.reply = (_) => 'Pottery Cups had 72,341 views.';
      await b.say(
        'Which long YouTube videos about pottery were trending $period by views?',
      );
      final r = b.results.single;
      expect(
        r['evidence'],
        containsPair('enough', inside),
        reason: '$r\n${answer(b)}',
      );
      expect(answer(b).contains('72,341'), inside, reason: answer(b));
    });
  }

  for (final (i, label) in [
    'seconds are not views',
    'impressions are not views',
    'a future observation cannot support a count today',
    'two observations of one item are not two different items',
    'a missing count is not a recorded zero',
    'a larger model-requested window cannot authorize stale claims',
  ].indexed) {
    test('A${i + 1} $label', () async {
      final a = await accounts();
      final b = a.b;
      final claim = switch (i) {
        3 => 'Two separate videos received 750 views in total.',
        4 => 'The second video received 0 views.',
        _ => 'We recorded 4937 views over the last 7 days.',
      };
      a.rows.addAll(switch (i) {
        0 => [a.sample(4937, unit: MetricUnit.seconds)],
        1 => [a.sample(4937, unit: MetricUnit.impressions)],
        2 => [a.sample(4937, observedDaysAgo: -1)],
        3 => [a.sample(300, age: 4, observedDaysAgo: 2), a.sample(450, age: 4)],
        4 => [a.sample(521), a.sample(null, item: 'missing')],
        _ => [a.sample(4937, age: 25, observedDaysAgo: 21)],
      });
      b.asks = (n) => n == 0
          ? [
              ('ca_get_metrics', {...args, if (i == 5) 'days': 30}),
            ]
          : [];
      b.reply = (_) => claim;
      await b.say(stats, thread: a.thread);
      expect(b.results, isNotEmpty);
      expect(b.log, isEmpty);
      expect(a.reads.every((r) => r.$1 == 'chosen'), isTrue);
      if (i != 5) expect(a.reads, isNotEmpty);
      expect(
        answer(b, a.thread),
        isNot(contains(claim)),
        reason: '${b.results}',
      );
    });
  }

  // The typed broker cannot create malformed channel summaries. Use the
  // same public evidence boundary exercised in the original review.
  for (final (i, (label, channel)) in <(String, Map<String, dynamic>)>[
    ('non-string last day', {'lastRecordedDay': 20260309}),
    ('unknown unit', {'unit': 'marbles'}),
    (
      'structured unit',
      {
        'unit': ['views'],
      },
    ),
    ('explicit missing flag', {'missingData': true}),
    ('stale last recorded day', {'lastRecordedDay': '2024-01-01'}),
  ].indexed) {
    test('A${i + 7} $label cannot certify a current channel total', () async {
      final b = await bench();
      final result = {
        'ok': true,
        'review': {
          'windowDays': 7,
          'channels': {
            'YouTube': {
              'total': 4321,
              'unit': 'views',
              'recordedDays': 1,
              'missingDays': 6,
              ...channel,
            },
          },
        },
      };
      final v = ledger(b, stats).judge('ca_get_metrics', args, result);
      expect(
        v.level == Sufficiency.enough && v.reason == 'enough',
        isFalse,
        reason: '$result yielded ${v.level} ${v.reason} ${v.gaps}',
      );
    });
  }
}
