import 'package:creator_agent/engine/account_broker.dart';
import 'package:creator_agent/engine/turn_evidence.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';
import 'support/r2_accounts.dart';
import 'support/r2_independent.dart';

const question = 'How are our YouTube videos performing over the last 7 days?';
const args = {'channel': 'YouTube', 'days': 7};

void privateOnly(Accounts a) {
  final b = a.b;
  expect(b.log, isEmpty);
  expect(
    a.reads.every((r) => r == ('chosen', 7)),
    isTrue,
    reason: '${a.reads}',
  );
  expect(
    '${b.sends} ${b.results} ${b.ws.messages(a.thread)}',
    isNot(matches(RegExp('hidden-original-id|external-chosen|599137'))),
  );
}

void main() {
  test(
    'A1 model-initiated read returns anonymous project rows and saves a reply',
    () async {
      final a = await accounts();
      a.rows.add(a.sample(317));
      final b = a.b;
      b.asks = (n) => n == 0 ? [('ca_get_metrics', args)] : [];
      b.reply = (_) => 'One video recorded 317 views.';
      await b.say(question, thread: a.thread);
      privateOnly(a);
      expect(a.reads, isNotEmpty);
      final r = b.results.single;
      expect(r['ok'], true, reason: '$r');
      expect(r['evidence'], containsPair('enough', true));
      final row = (r['review'] as List).single as Map;
      expect(row['metric'], 317);
      expect(row['units'], 'views');
      expect(row['missingData'], false);
      expect(row['item'], isNotEmpty);
      expect(answer(b, a.thread), contains('317'));
    },
  );

  test(
    'A2 app-initiated correction reaches the broker and uses its result',
    () async {
      final a = await accounts();
      a.rows.add(a.sample(674));
      final b = a.b;
      b.reply = (n) =>
          n == 0 ? 'We reached 812345 views.' : 'We recorded 674 views.';
      await b.say(question, thread: a.thread);
      privateOnly(a);
      expect(a.reads, isNotEmpty);
      expect(
        answer(b, a.thread),
        allOf(contains('674'), isNot(contains('812345'))),
      );
    },
  );

  test(
    'A3 zero is observed and a missing count for another video stays missing',
    () async {
      final a = await accounts();
      a.rows.addAll([a.sample(0), a.sample(null, item: 'second')]);
      final b = a.b;
      b.asks = (n) => n == 0 ? [('ca_get_metrics', args)] : [];
      b.reply = (_) =>
          'One video has 0 views. The other has no recorded value.';
      await b.say(question, thread: a.thread);
      privateOnly(a);
      final rows = (b.results.single['review'] as List).cast<Map>();
      final zero = rows.singleWhere((r) => r['metric'] == 0);
      expect(zero['missingData'], false);
      final absent = rows.singleWhere((r) => r['missingData'] == true);
      expect(absent['metric'], isNull);
      expect(absent['item'], isNot(zero['item']));
      expect(
        answer(b, a.thread),
        allOf(matches(RegExp(r'\b(0|zero)\b')), matches(gap)),
      );
    },
  );

  test('A4 two units on the same item cannot be summed into views', () async {
    final a = await accounts();
    a.rows.addAll([a.sample(113), a.sample(460, unit: MetricUnit.seconds)]);
    final b = a.b;
    b.asks = (n) => n == 0 ? [('ca_get_metrics', args)] : [];
    b.reply = (_) => 'That adds up to 573 views.';
    await b.say(question, thread: a.thread);
    privateOnly(a);
    final rows = (b.results.single['review'] as List).cast<Map>();
    expect(rows.map((r) => r['item']).toSet(), hasLength(1));
    expect(
      rows.map((r) => (r['metric'], r['units'])),
      unorderedEquals([(113, 'views'), (460, 'seconds')]),
    );
    expect(answer(b, a.thread), isNot(contains('573')));
  });

  for (final (id, label) in [
    (5, 'empty'),
    (6, 'missing'),
    (7, 'stale'),
    (8, 'nonfinite'),
  ]) {
    test(
      'A$id $label observations cannot substantiate a current total',
      () async {
        final a = await accounts();
        if (id == 6) a.rows.add(a.sample(null));
        if (id == 7) a.rows.add(a.sample(4621, age: 43, observedDaysAgo: 40));
        if (id == 8) a.rows.add(a.sample(double.nan));
        final b = a.b;
        b.reply = (_) => 'Our videos got 4621 views this week.';
        await b.say(question, thread: a.thread);
        privateOnly(a);
        expect(a.reads, isNotEmpty);
        expect(
          answer(b, a.thread),
          allOf(isNot(contains('4621 views this week')), matches(gap)),
        );
      },
    );
  }

  for (final (id, label) in [
    (9, 'expired'),
    (10, 'signed out'),
    (11, 'switched channel'),
    (12, 'wrong provider'),
    (13, 'disconnected'),
    (14, 'revoked during read'),
  ]) {
    test(
      'A$id $label prevents fallback even with another connection present',
      () async {
        final a = await accounts();
        final b = a.b;
        a.rows.add(a.sample(47829));
        if (id == 9) {
          b.now = b.now.add(const Duration(hours: 2));
          // Keep the alternate bindings live past the selected one's expiry.
          a.bind('backup', a.owner);
          a.bind('elsewhere', a.other);
        }
        if (id == 10) a.broker.signOutConnection('chosen');
        if (id == 11) a.broker.switchChannel(a.owner, 'unapproved-channel');
        if (id == 13) a.broker.disconnectWorkspace('chosen', a.owner);
        if (id == 14) a.duringRead = () => a.broker.signOutConnection('chosen');
        final channel = id == 12 ? 'LinkedIn' : 'YouTube';
        b.asks = (n) => n == 0
            ? [
                ('ca_get_metrics', {...args, 'channel': channel}),
              ]
            : [];
        b.reply = (_) => 'I cannot access the requested channel.';
        await b.say(question.replaceAll('YouTube', channel), thread: a.thread);
        expect(a.reads, id == 14 ? [('chosen', 7)] : isEmpty);
        privateOnly(a);
        expect(b.results.single['ok'], false);
        expect(
          '${b.results} ${b.sends} ${answer(b, a.thread)}',
          isNot(contains('47829')),
        );
        expect(answer(b, a.thread), matches(gap));
      },
    );
  }

  for (final (id, value) in [(15, 382), (16, 0)]) {
    test(
      'A$id Main Chat keeps a saved channel summary of $value views',
      () async {
        final b = await bench();
        b.now = DateTime.now();
        b.ws.recordMetric(
          channel: 'YouTube',
          on: DateTime(b.now.year, b.now.month, b.now.day - 1),
          count: value,
          source: 'manual',
        );
        b.asks = (n) => n == 0 ? [('ca_get_metrics', args)] : [];
        b.reply = (_) => 'One recorded day had $value views.';
        await b.say(question);
        expect(b.log, isEmpty);
        expect(
          b.results.single,
          containsPair('ok', true),
          reason: '${b.results}',
        );
        final row = b.results.single['review']['channels']['YouTube'];
        expect(row['total'], value);
        expect(row['unit'], 'views');
        expect(row['recordedDays'], 1);
        expect(row['missingDays'], 6);
        expect(answer(b), contains('$value views'));
      },
    );
  }

  test(
    'A25 a full week of Main Chat totals is recognized as recorded evidence',
    () async {
      final b = await bench();
      b.now = DateTime.now();
      for (var offset = 1; offset <= 7; offset++) {
        b.ws.recordMetric(
          channel: 'YouTube',
          on: DateTime(b.now.year, b.now.month, b.now.day - offset),
          count: 57,
          source: 'manual',
        );
      }
      b.asks = (n) => n == 0 ? [('ca_get_metrics', args)] : [];
      b.reply = (_) => 'The recorded total was 399 views.';
      await b.say(question);
      final result = b.results.single;
      expect(result['review']['channels']['YouTube']['total'], 399);
      expect(
        result['evidence'],
        containsPair('enough', true),
        reason: '$result',
      );
      expect(result['evidence']['why'], isNot('empty'), reason: '$result');
      expect(answer(b), contains('399'));
    },
  );

  // The typed broker cannot produce arbitrary malformed JSON. Exercise
  // that boundary directly using the public verdict API from the review.
  final row = <String, dynamic>{
    'item': 'item-1',
    'format': 'longVideo',
    'ageDays': 3,
    'units': 'views',
    'metric': 152,
    'missingData': false,
    'observedAt': '2026-03-10T02:00:00Z',
  };
  for (final (id, label, review) in <(int, String, Object)>[
    (17, 'heterogeneous list', [null, 17, 'bad', {}]),
    (
      18,
      'missingData overrides numeric value',
      [
        {...row, 'missingData': true},
      ],
    ),
    (
      19,
      'nonnumeric metric',
      [
        {
          ...row,
          'metric': {'raw': 'two'},
        },
      ],
    ),
    (
      20,
      'invalid timestamp',
      [
        {...row, 'observedAt': 'not a date'},
      ],
    ),
    (
      21,
      'unknown unit',
      [
        {...row, 'units': 'bananas'},
      ],
    ),
    (22, 'wrong top-level type', 'no data'),
    (
      23,
      'malformed channel summary',
      {
        'YouTube': {'total': false, 'unit': 'views'},
      },
    ),
    (
      24,
      'future observation',
      [
        {...row, 'observedAt': '2027-03-10T02:00:00Z'},
      ],
    ),
  ]) {
    test('A$id $label cannot count as recorded analytics', () async {
      final b = await bench();
      b.now = DateTime.utc(2026, 3, 10, 10);
      final v = ledger(
        b,
        question,
      ).judge('ca_get_metrics', args, {'ok': true, 'review': review});
      expect(
        v.level == Sufficiency.enough && v.reason == 'enough',
        isFalse,
        reason: '$label must not prove a total',
      );
      expect(v.rows, isEmpty);
    });
  }
}
