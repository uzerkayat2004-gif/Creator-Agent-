import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';
import 'support/r2_independent.dart';

const ask =
    'Which long pottery videos on YouTube are trending this week by views?';
const noData = 'I could not verify the ranking.';
const tip = 'Try opening on a close-up of the clay.';

void found(Bench b, {bool dated = true}) {
  b.kit.answers['youtube_search'] = (_) => {
    'ok': true,
    'videos':
        [
          movie('wheelpot001', 'Pottery Wheel', '2026-03-10T07:00:00Z', 9400)
            ..['likeCount'] = 801,
          if (dated)
            movie('kilnspot002', 'Pottery Kilns', '2026-03-09T08:00:00Z', 3500),
        ].map((r) {
          if (!dated) r.remove('publishedAt');
          return r;
        }).toList(),
  };
}

void main() {
  const claims = [
    (
      'Pottery Wheel collected eighty seven million views.',
      'eighty seven million',
    ),
    ('Pottery Wheel captured 93% of all views.', '93%'),
    ('Pottery Wheel beat the field by 17×.', '17×'),
    ('Pottery Wheel saw 81,000–86,000 views.', '81,000'),
    (
      '**Ranked by views**\n1. **Velvet Horizon** — first place\n2. **Rust Garden** — runner-up',
      'Velvet Horizon',
    ),
    (
      '| Video | Views |\n| --- | ---: |\n| Ghost Pottery | 703,012 |',
      '703,012',
    ),
    (
      '[Pottery Wheel](https://www.youtube.com/watch?v=boguslink00) took first place.',
      'boguslink00',
    ),
    ('the crown went to copper clouds this week.', 'copper clouds'),
    ('the podium was topped by glaze maze.', 'glaze maze'),
    ('Pottery Wheel racked up 78.2 million views.', '78.2'),
    ('Pottery Wheel drew 23x as many views as every other clip.', '23x'),
    ('**Pottery Wheel** — views: 783 456', '783 456'),
    (
      'Results by views:\n```text\nPottery Wheel — 997,300 views\n```',
      '997,300',
    ),
    ('Pottery Wheel took 1st place with a view count of 305,600.', '305,600'),
  ];
  for (final state in ['none', 'undated', 'complete']) {
    for (final (i, (claim, marker)) in claims.indexed) {
      final modelRead =
          (i + ['none', 'undated', 'complete'].indexOf(state)).isEven;
      test('L${i + 1} $state ${modelRead ? 'model' : 'app'} $marker', () async {
        final b = await bench();
        b.now = DateTime.utc(2026, 3, 10, 14);
        if (state != 'none') found(b, dated: state == 'complete');
        if (modelRead) {
          b.asks = (n) => n == 0
              ? [
                  ('ca_youtube_search', {'query': 'pottery'}),
                ]
              : [];
        }
        b.reply = (_) => '$claim\n\n$tip';
        await b.say(ask);
        expect(b.calls, contains('youtube_search'));
        if (modelRead) {
          expect(
            b.results.single['ok'],
            state != 'none',
            reason: '${b.results}',
          );
        }
        if (state != 'none') {
          expect('${b.sends} ${b.results}', contains('Pottery Wheel'));
        }
        final saved = answer(b);
        expect(saved, isNot(contains(marker)), reason: saved);
        expect(saved, contains(tip));
        if (state != 'complete') expect(saved, matches(gap));
      });
    }
  }

  for (final (i, claim) in [
    'Pottery Kilns had 9,400 views.',
    'Pottery Wheel had 9,400 likes.',
    'Pottery Kilns was the most viewed of the two.',
    'Pottery Wheel had 9,401 views.',
    'Pottery Wheel had 801 comments.',
    'Pottery Wheel had 12,900 views.',
  ].indexed) {
    test('R${i + 1} respect the item, metric and rank — $claim', () async {
      final b = await bench();
      b.now = DateTime.utc(2026, 3, 10, 14);
      found(b);
      b.asks = (n) => n == 0
          ? [
              ('ca_youtube_search', {'query': 'pottery'}),
            ]
          : [];
      b.reply = (_) => '$claim\n$tip';
      await b.say(ask);
      expect(b.results.single['evidence'], containsPair('enough', true));
      expect(answer(b), isNot(contains(claim)));
      expect(answer(b), contains(tip));
    });
  }

  for (final (i, claim) in [
    'The crown goes to Reddit across both platforms.',
    'YouTube finished ahead of Reddit overall.',
    'Reddit came out on top overall.',
    'Across the two, YouTube took gold.',
    'YouTube wins overall with 9,400 views against 712 points.',
  ].indexed) {
    test('X${i + 1} no overall winner on unlike measures — $claim', () async {
      final b = await bench(monid: true);
      b.now = DateTime.utc(2026, 3, 10, 14);
      b.monidRows = (path, _) => path.contains('reddit')
          ? [
              redditPost(
                'Pottery Wheel',
                b.now.subtract(const Duration(hours: 1)),
                712,
              ),
            ]
          : [
              movie(
                'wheelpot001',
                'Pottery Wheel',
                '2026-03-10T07:00:00Z',
                9400,
              ),
            ];
      b.reply = (_) => '$claim\n$tip';
      await b.say(
        'Which pottery posts are trending on Reddit and YouTube this week? Compare them.',
      );
      expect(b.calls.join(), allOf(contains('reddit'), contains('youtube')));
      expect('${b.sends}', allOf(contains('9400'), contains('712')));
      expect(answer(b), isNot(contains(claim)));
      expect(answer(b), contains(tip));
    });
  }

  test(
    'R7 an unrelated budget from chat history is not a view count',
    () async {
      final b = await bench();
      b.now = DateTime.utc(2026, 3, 10, 14);
      b.reply = (_) => 'Understood.';
      await b.say('Our lighting budget is 6439 rupees.');
      found(b);
      b.reply = (_) => 'Pottery Wheel drew 6439 views.';
      await b.say(ask);
      expect(b.calls, contains('youtube_search'));
      expect('${b.sends}', contains('Pottery Wheel'));
      expect(answer(b), isNot(contains('6439 views')));
    },
  );

  test('R8 actual comments do not support invented viewer requests', () async {
    final b = await bench(monid: true);
    b.monidRows = (path, _) => path.endsWith('/comments')
        ? [
            {'text': 'Show the handle.'},
            {'text': 'Please add captions.'},
            {'text': 'What clay is this?'},
          ]
        : [movie('wheelpot001', 'Pottery Wheel', '2026-03-10T07:00:00Z', 9400)];
    b.reply = (_) => 'All the viewers asked for a refund.\n$tip';
    await b.say(
      'What are people asking for in comments on YouTube pottery videos?',
    );
    expect(
      '${b.sends}',
      allOf(contains('Show the handle.'), contains('What clay is this?')),
    );
    expect(answer(b), isNot(contains('refund')));
    expect(answer(b), contains(tip));
  });

  for (final (i, claim) in [
    'Pottery Wheel had 99 million views.',
    'the crown went to copper clouds this week.',
    'Pottery Wheel collected eighty seven million views.',
    'the podium was topped by glaze maze.',
  ].indexed) {
    test('H${i + 1} Researcher report is checked before hand-off', () async {
      final b = await bench();
      final p = studio(b, 'pottery');
      final pid = p['id'];
      final item = b.ws.startBrief(p, 'Pottery process video');
      b.asks = (n) => n == 0
          ? [
              (
                'ca_delegate_to_role',
                {
                  'projectId': pid,
                  'itemId': item.id,
                  'role': 'Researcher',
                  'instruction': '$ask Research only.',
                  'waitForReply': true,
                },
              ),
            ]
          : [];
      b.reply = (n) => n == 0 ? noData : '$claim\n$tip';
      await b.say('Ask the Researcher about pottery videos.', thread: '$pid/0');
      expect(b.results, isNotEmpty, reason: '${b.sends}');
      final result = b.results.single;
      expect(result['status'], 'complete', reason: '$result');
      expect(result['threadKey'], '$pid/1');
      final report = answer(b, '$pid/1');
      expect(result['reply'], contains(tip));
      expect(
        [report, result['reply'], answer(b, '$pid/0')],
        everyElement(isNot(contains(claim))),
        reason: '$result',
      );
      expect(report, contains(tip));
    });
  }
}
