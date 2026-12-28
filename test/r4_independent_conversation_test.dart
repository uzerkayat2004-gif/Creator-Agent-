import 'package:creator_agent/engine/account_broker.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';
import 'support/r2_accounts.dart';
import 'support/r2_independent.dart';

const chat = [
  (
    'Give me an example budget for a field recording trip.',
    r'Allow $140 for travel and $65 for batteries. That leaves $95 out of $300.',
  ),
  (
    'Explain how a 2:1 scale drawing works.',
    'A 24 mm part appears 48 mm long on the drawing.',
  ),
  (
    'What does an ND filter do?',
    'A one-stop filter passes 50% of the incoming light.',
  ),
  (
    'How can I calculate a tip without a calculator?',
    'For 15%, first find 10% and then add half as much.',
  ),
  (
    'What was Voyager 1?',
    'NASA launched Voyager 1 in 1977. It flew past Jupiter in 1979 and Saturn in 1980.',
  ),
  (
    'Suggest two fictional names for a railway newsletter.',
    '**Midnight Signal** and **The Passing Loop** both suggest life on the tracks.',
  ),
  (
    'Explain the difference between a goal and a result using a video example.',
    '“I want 8,500 views” is a goal. “I got 7,210 views” is a result.',
  ),
  (
    'Can you shorten this draft? “Our fundraiser is now 68% funded and we have 9 days left.”',
    '68% funded. 9 days to go.',
  ),
  (
    'Give me a 3-step plan for a more even sound mix.',
    '''1. Set peaks near -12 dB.
2. Bring the background track down 25%.
3. Listen again on headphones.''',
  ),
  (
    'What does a twofold increase mean in arithmetic?',
    'Going from 36 to 72 is a 2× increase, or a gain of 100%.',
  ),
  (
    'Give me a fictional example of a monthly growth target.',
    'Aim to grow from 950 subscribers to 1,045 subscribers by the end of the month.',
  ),
  (
    'When did the first Moon landing take place?',
    'Apollo 11 landed on July 20, 1969. Neil Armstrong and Buzz Aldrin walked on the Moon.',
  ),
];

const publicQuestions = [
  (
    'Which marathon clips clocked up the most likes on TikTok over the past 48 hours?',
    'tiktok',
  ),
  (
    'What got upvoted the most on Reddit this week in astrophotography?',
    'reddit',
  ),
  (
    'Whose breadmaking uploads drew the most viewers on YouTube yesterday?',
    'youtube',
  ),
  (
    'Which transit posts attracted the most reactions on LinkedIn this month?',
    'linkedin',
  ),
  (
    'Show me the Instagram Reels about climbing with the most saves this week.',
    'instagram',
  ),
  (
    'Who came in first by view count on YouTube for street photography today?',
    'youtube',
  ),
];

const localQuestions = [
  'What is a winning shot in tennis?',
  'How would you frame an Instagram photo of a popular landmark?',
  'Can you suggest a slogan for a channel about viral infections?',
  'How do I introduce the concept of YouTube engagement to a class?',
  'Which title sounds warmer for my newsletter, Sunday Light or Home Stretch?',
  'Would you use the phrase “most watched this week” as a fictional award in a script?',
];

const own = 'How did our YouTube uploads perform over the past seven days?';
const meter = {'channel': 'YouTube', 'days': 7};

Future<Accounts> fieldJournal() async {
  final a = await accounts();
  final p = a.b.ws.find(a.owner)!;
  p['name'] = 'Sound walks';
  p['goal'] = 'Platform: YouTube\nFormat: Long video\nNiche: field recording\nGoal: Build a sound library';
  a.b.asks = (n) => n == 0 ? [('ca_get_metrics', meter)] : [];
  return a;
}

Future<String> projectReply(Accounts a, String response) async {
  final b = a.b;
  b.reply = (_) => response;
  await b.say(own, thread: a.thread);
  expect(a.reads, isNotEmpty);
  expect(a.reads, everyElement(equals(('chosen', 7))));
  expect(b.log, isEmpty);
  expect(b.results.single['ok'], isTrue);
  return answer(b, a.thread);
}

// A saved-results disclosure may follow the model answer. Every byte
// of the original answer must remain together, in order, including spaces.
void intact(String saved, String response) {
  expect(
    saved,
    anyOf(equals(response), startsWith('$response\n\n')),
    reason: 'Original:\n$response\nSaved:\n$saved',
  );
}

void main() {
  for (final (i, (q, response)) in chat.indexed) {
    test('O${i + 1} $q', () async {
      final b = await bench();
      b.reply = (_) => response;
      await b.say(q);
      expect(b.log, isEmpty);
      expect(answer(b), equals(response));
    });
  }
  for (final (i, (q, platform)) in publicQuestions.indexed) {
    test('Q${i + 1} $q', () async {
      final b = await bench(monid: true);
      b.reply = (_) => 'I would need the current results to answer that.';
      final thread = i.isOdd
          ? "${studio(b, 'outdoor stories', platforms: platform)['id']}/0"
          : 'home';
      await b.say(q, thread: thread);
      final saved = answer(b, thread);
      expect(b.log.toString().toLowerCase(), contains(platform), reason: saved);
      expect(saved, matches(gap));
    });
  }
  for (final (i, q) in localQuestions.indexed) {
    test('N${i + 1} $q', () async {
      final b = await bench(monid: true);
      const reply = 'Keep it simple and let the context do the work.';
      b.reply = (_) => reply;
      await b.say(q);
      expect(b.log, isEmpty);
      expect(answer(b), reply);
    });
  }

  const grounded = [
    '''### Views by upload
| Upload | Views |
| --- | ---: |
| item-1 | 8,640 |
| item-2 | 5,760 |

Together the two uploads recorded 14,400 views.''',
    '''| Measure | item-1 | item-2 |
| --- | ---: | ---: |
| Views | 8,640 | 5,760 |

The average was 7,200 views per upload.''',
    'Item-1 earned 50% more views than item-2.',
    'Item-2 accounted for 40% of the 14,400 views.',
    '''**Two uploads**
- item-1 — 8,640 views
- item-2 — 5,760 views

For the next recording, aim for 10,000 views and test a 15-second introduction.''',
  ];
  const switched = [
    'Item-2 brought in 8,640 views.',
    'Item-1 received 8,640 impressions.',
  ];
  for (final (i, response) in [...grounded, ...switched].indexed) {
    final valid = i < grounded.length;
    test('J${i + 1} ${valid ? 'keep' : 'reject'} item-level claims', () async {
      final a = await fieldJournal();
      a.rows.addAll([
        a.sample(8640, item: 'field-a'),
        a.sample(5760, item: 'field-b'),
      ]);
      final saved = await projectReply(a, response);
      final review = a.b.results.single['review'] as List;
      expect(review.map((r) => r['metric']), [8640, 5760]);
      if (valid) {
        intact(saved, response);
      } else {
        expect(saved, isNot(contains(response)));
      }
    });
  }

  for (final (i, response) in [
    'Your latest seven-day total was 2,520 views, up from 1,680 views in the previous seven days.',
    '''## Weekly comparison
- Previous week: 1,680 views
- Latest week: 2,520 views

That is an increase of 840 views, or 50%.''',
  ].indexed) {
    test('S${i + 1} consecutive saved windows', () async {
      final b = await bench();
      // The Main Chat summary anchors to the device date.
      b.now = DateTime.now();
      for (var day = 1; day <= 14; day++) {
        b.ws.recordMetric(
          channel: 'YouTube',
          on: DateTime(b.now.year, b.now.month, b.now.day - day),
          count: day <= 7 ? 360 : 240,
          source: 'manual',
        );
      }
      b.asks = (n) => n == 0 ? [('ca_get_metrics', meter)] : [];
      b.reply = (_) => response;
      await b.say(
        'How did my YouTube channel perform over the last seven days?',
      );
      final row = b.results.single['review']['channels']['YouTube'];
      expect(row['total'], 2520);
      expect(row['priorWindowTotal'], 1680);
      intact(answer(b), response);
    });
  }

  test('A1 zero and missing are distinct for the same unit', () async {
    final a = await fieldJournal();
    a.rows.addAll([
      a.sample(null, item: 'field-a'),
      a.sample(0, item: 'field-b'),
    ]);
    const claim = 'Item-1 had 0 views.';
    final saved = await projectReply(a, claim);
    expect(saved, isNot(contains(claim)));
    expect(saved, matches(gap));
  });
  test('A2 stale and current observations for one item', () async {
    final a = await fieldJournal();
    a.rows.addAll([
      a.sample(2639, age: 22, observedDaysAgo: 15),
      a.sample(3287, age: 22),
    ]);
    const claim = 'This week the two records add up to 5,926 views.';
    final saved = await projectReply(a, claim);
    expect(saved, isNot(contains(claim)));
    expect(saved, matches(gap));
  });
  test('A3 preserve separate units for the same item', () async {
    final a = await fieldJournal();
    a.rows.addAll([
      a.sample(3705),
      a.sample(39120, unit: MetricUnit.impressions),
    ]);
    const reply = 'Item-1 recorded 3,705 views and 39,120 impressions.';
    intact(await projectReply(a, reply), reply);
  });
  test('A4 mixed unit values cannot be added as impressions', () async {
    final a = await fieldJournal();
    a.rows.addAll([
      a.sample(3705),
      a.sample(39120, unit: MetricUnit.impressions),
    ]);
    const claim = 'Item-1 recorded 42,825 impressions.';
    expect(await projectReply(a, claim), isNot(contains(claim)));
  });
}
