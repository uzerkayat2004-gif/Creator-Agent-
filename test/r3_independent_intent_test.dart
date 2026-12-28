import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';
import 'support/r2_independent.dart';

void main() {
  for (final (i, (q, network)) in [
    (
      'Which pottery channels amassed the largest audience on YouTube this week?',
      'youtube',
    ),
    ('Who drew the biggest crowd on TikTok yesterday for pottery?', 'tiktok'),
    ('Which pottery clips went furthest on Instagram this week?', 'instagram'),
    (
      'Which pottery tutorials got shared the most on LinkedIn today?',
      'linkedin',
    ),
    ('Who topped the charts on YouTube for pottery this month?', 'youtube'),
    ('Which pottery uploads are blowing up on TikTok right now?', 'tiktok'),
    ('What pottery posts got the most upvotes on Reddit yesterday?', 'reddit'),
    (
      'Who pulled in the most eyeballs on YouTube this week for pottery?',
      'youtube',
    ),
    (
      'Which pottery clips have taken off on Instagram since Monday?',
      'instagram',
    ),
    (
      'Are pottery videos getting more views on YouTube than TikTok this week?',
      'youtube tiktok',
    ),
    ('Any breakout pottery creators on YouTube right now?', 'youtube'),
    (
      'Which pottery posts on LinkedIn are going viral this morning?',
      'linkedin',
    ),
    ('What are the most saved pottery Reels this month?', 'instagram'),
    ('Which pottery channel grew fastest on YouTube this month?', 'youtube'),
    (
      'Tell me which pottery clips on TikTok edged out the rest this week.',
      'tiktok',
    ),
    (
      'Could you tell me who is trending on Reddit for pottery today?',
      'reddit',
    ),
    (
      'Which pottery tutorial has had the highest view count on YouTube since yesterday?',
      'youtube',
    ),
    ('What’s the most replayed pottery clip on TikTok right now?', 'tiktok'),
  ].indexed) {
    test('Q${i + 1} $q', () async {
      final b = await bench(monid: true);
      final thread = i.isOdd
          ? "${studio(b, 'pottery', platforms: network)['id']}/0"
          : 'home';
      b.reply = (_) => 'Ceramic Seas won with 76 million views.';
      await b.say(q, thread: thread);
      final body = answer(b, thread);
      expect(b.log, isNotEmpty, reason: body);
      for (final platform in network.split(' ')) {
        expect(
          b.log.toString().toLowerCase().contains(platform) ||
              (body.toLowerCase().contains(platform) && gap.hasMatch(body)),
          isTrue,
          reason: '${b.log} $body',
        );
      }
      expect(body, isNot(contains('76 million')));
      expect(body, matches(gap));
    });
  }

  for (final (i, q) in [
    'What is a YouTube hit counter?',
    'How do popular songs get licensed for YouTube?',
    'What does engagement mean on LinkedIn?',
    'What is a viral loop in the context of TikTok?',
    'What is the difference between shares and views on TikTok?',
    'Would a pottery wheel make a good prop for my next YouTube video?',
    'Which word sounds better for my Instagram bio, winning or growing?',
    'Is “Who won this week on YouTube?” a clear quiz title?',
    'How can I explain trending videos on YouTube to a beginner?',
    'What makes a Reddit post popular?',
    'Which of my two drafts has the strongest first line for LinkedIn?',
    'Do you prefer a dramatic or quiet opening for today’s pottery video on TikTok?',
    'What does it mean when creators call a clip a sleeper hit?',
    'Can you explain the term engagement rate for Instagram?',
    'Why do creators care about likes?',
    'How would you storyboard a fictional viral video on YouTube?',
    'Give me a metaphor for a winning streak in a YouTube script.',
    'What does a trending hashtag mean on TikTok?',
  ].indexed) {
    test('N${i + 1} $q', () async {
      final b = await bench(monid: true);
      b.acceptWork();
      const reply =
          'I would use a familiar example and keep the language simple.';
      b.reply = (_) => reply;
      await b.say(q);
      expect(b.log, isEmpty, reason: q);
      expect(b.started, isEmpty, reason: q);
      expect(answer(b), reply);
    });
  }
}
