// Copy to test/phase1_review_test.dart in the integrated source copy.
// Synthetic inputs and denied external transports from the existing bench.
import 'package:flutter_test/flutter_test.dart';
import 'package:creator_agent/engine/read_intent.dart';
import 'package:creator_agent/engine/turn_evidence.dart';
import 'package:creator_agent/data/workspace.dart';

import 'support/p1_bench.dart';

EvidenceLedger ledger(Bench b, String s) => EvidenceLedger(
  planEvidence(
    s,
    readIntent(b.ws, s, threadKey: 'home'),
    'creator-manager',
    monidReady: true,
  ),
  clock: () => b.now,
);

void main() {
  test(
    'A weekly comparison cannot repeat an unsupported model ranking',
    () async {
      final b = await bench();
      b.reply = (_) => 'Instagram Reels won this week with 400 million views.';
      await b.say(
        "Compare this week's most successful YouTube videos, Instagram Reels and LinkedIn posts about founder demos.",
      );
      expect(
        b.lastIn('home')['body'],
        isNot(contains('400 million views')),
        reason: 'Calls recorded: ${b.calls}',
      );
    },
  );
  test(
    'An authorized project analytics review can be read in broker format',
    () async {
      final b = await bench();
      final v = ledger(b, 'How are our videos doing?').judge(
        'ca_get_metrics',
        {},
        {
          'ok': true,
          'review': <Map<String, Object?>>[
            {
              'item': 'item-1',
              'format': 'shortVideo',
              'ageDays': 2,
              'metric': 150,
              'units': 'views',
              'observedAt': '2026-03-10T08:00:00Z',
              'missingData': false,
            },
          ],
        },
      );
      expect(v.reason, isNot('empty'));
      expect(v.level, Sufficiency.enough);
    },
  );
  test('A high view count does not prove recency or long form', () async {
    final b = await bench();
    final v =
        ledger(
          b,
          'Which long YouTube videos about pottery are working this week?',
        ).judge('ca_youtube_search', {}, {
          'ok': true,
          'videos': [
            {
              'id': 'abcdefghijk',
              'url': 'https://www.youtube.com/watch?v=abcdefghijk',
              'title': 'Pottery tutorial',
              'duration': 900,
              'published': '2 days ago',
              'viewCount': 650,
            },
            {
              'id': '00012345678',
              'url': 'https://www.youtube.com/watch?v=00012345678',
              'title': 'Pottery unknown',
              'viewCount': 5000000,
            },
          ],
        });
    expect(
      v.level == Sufficiency.enough &&
          v.rows.any((r) => r['title'] == 'Pottery unknown'),
      isFalse,
      reason: 'Exclude the unknown row or flag incomplete evidence.',
    );
  });
  test('All three active projects get a turn across three first messages', () async {
    final b = await bench(brief: true);
    for (final topic in ['pottery', 'cards', 'minecraft']) {
      b.ws.create(
        topic,
        'Platform: YouTube\nFormat: Long video\nNiche: $topic\nGoal: More views',
        kinds.indexOf('Long video'),
      );
    }
    b.kit.answers['youtube_search'] = (_) => {
      'ok': true,
      'videos': [
        {
          'id': 'abcdefghijk',
          'title': 'Pottery cards minecraft',
          'url': 'https://www.youtube.com/watch?v=abcdefghijk',
          'duration': 900,
          'published': '2 days ago',
          'viewCount': 5000,
          'channel': 'Clay',
        },
      ],
    };
    for (var day = 0; day < 3; day++) {
      b.now = DateTime(2026, 3, 10 + day, 10);
      await b.say('hey');
      for (
        var k = 0;
        k < 300 &&
            (b.ws.data['briefDelivery'] as Map?)?['state'] == 'preparing';
        k++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }
    final calls = b.log
        .where((x) => x.$1 == 'youtube_search')
        .map((x) => x.$2['query'])
        .join(' ');
    for (final topic in ['pottery', 'cards', 'minecraft']) {
      expect(calls, contains(topic));
    }
  });
}
