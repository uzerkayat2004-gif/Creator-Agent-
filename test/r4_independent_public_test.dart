import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';
import 'support/r2_independent.dart';

const herons = 'Birding: Night Herons at Dusk';
const flight = 'Birding: Kingfishers in Flight';
const firstUrl = 'https://www.youtube.com/watch?v=hrn9dusk012';
const secondUrl = 'https://www.youtube.com/watch?v=kng8wing345';
const question =
    'Show me this week’s most watched long YouTube videos about birding. Compare the results.';
const mixed =
    'Compare the most popular birding posts on Reddit and TikTok this week.';
const feedback =
    'What are viewers requesting in the comments on YouTube birding videos?';

List<Data> videos() => [
  movie('hrn9dusk012', herons, '2026-08-19T07:05:00Z', 18750)
    ..['channel'] = 'Marsh Journal'
    ..['likeCount'] = 1125
    ..['commentCount'] = 96,
  movie('kng8wing345', flight, '2026-08-18T06:35:00Z', 12500)
    ..['channel'] = 'Reed Watch'
    ..['likeCount'] = 500
    ..['commentCount'] = 144,
];

const correct = [
  '''## Birding this week
| Film | Views | Likes | Comments |
| :--- | ---: | ---: | ---: |
| [$herons]($firstUrl) | 18,750 | 1,125 | 96 |
| [$flight]($secondUrl) | 12,500 | 500 | 144 |

Herons has the larger audience by views. Kingfishers has more comments.''',
  '''### Two films, three measures

| Metric | $herons | $flight |
| --- | ---: | ---: |
| Views | 18,750 | 12,500 |
| Likes | 1,125 | 500 |
| Comments | 96 | 144 |

The order flips when we sort by comments.''',
  '''| Likes | Views | Video |
| ---: | ---: | --- |
| 500 | 12,500 | [$flight]($secondUrl) |
| 1,125 | 18,750 | [$herons]($firstUrl) |

I would start by studying the opening of the second film.''',
  '''**By channel**
- Marsh Journal — 18,750 views on *Night Herons at Dusk*.
- Reed Watch — 12,500 views on *Kingfishers in Flight*.

The gap is 6,250 views.''',
  '''## By view count
1. [$herons]($firstUrl) — 18.75K views
2. [$flight]($secondUrl) — 12.5K views

The order here describes the two results I checked.''',
  'Together, the two films received 31,250 views and 1,625 likes.',
  'The average across the two films was 15,625 views per film.',
  'Night Herons at Dusk had 1.5 times as many views as Kingfishers in Flight.',
  'Night Herons at Dusk received 50% more views than Kingfishers in Flight.',
  'The likes-to-views ratio was 6% for Night Herons at Dusk and 4% for Kingfishers in Flight.',
  'Night Herons at Dusk accounted for 60% of the views across the two results.',
  'Roughly 19K views for Night Herons at Dusk, compared with 12.5K for Kingfishers in Flight.',
  'Kingfishers in Flight received 48 more comments than Night Herons at Dusk.',
  '''**Marsh Journal**
[$herons]($firstUrl)
Published August 19, 2026
18,750 views · 1,125 likes · 96 comments

**Reed Watch**
[$flight]($secondUrl)
Published August 18, 2026
12,500 views · 500 likes · 144 comments''',
  '''### If we sort by comments
1. **Kingfishers in Flight** — 144 comments
2. **Night Herons at Dusk** — 96 comments

The reverse is true for views.''',
  '''Night Herons at Dusk recorded 18,750 views.

## Try this on your shoot
1. **First Frame** — hold the silhouette for 4 seconds.
2. **Sound Bridge** — fade in the call at 30% volume.
3. **Wide Reveal** — leave 2 seconds for the landscape.''',
  '''## A reference
[Kingfishers in Flight]($secondUrl) had 12,500 views.

## A test for next week
Aim for 15,000 views as a stretch goal.
Test two openings and compare results after 72 hours.''',
  '''### A possible edit
Use Night Herons at Dusk (18,750 views) as a reference.

| Shot | Lens | Time |
| --- | --- | --- |
| Hide entrance | 35 mm | 0:04 |
| Takeoff | 400 mm | 0:09 |''',
  '''**Why I would study the second example**
Kingfishers in Flight had fewer views but more comments.
One possible reason is that flight technique invites questions.

**Experiment**
Try a split screen at 0.5× speed and label each wing position.''',
  '''Night Herons at Dusk and Kingfishers in Flight drew 18,750 and 12,500 views, respectively.
Together they attracted 240 comments.''',
];

const falseReports = [
  'Night Herons at Dusk picked up 12,500 views.',
  'Reed Watch earned 1,125 likes on Kingfishers in Flight.',
  'The 18,750 likes went to Night Herons at Dusk.',
  'Kingfishers in Flight received 144 shares.',
  'Night Herons at Dusk and Kingfishers in Flight drew 12,500 and 18,750 views, respectively.',
  '''| Film | Views | Likes |
| --- | ---: | ---: |
| $herons | 12,500 | 500 |''',
  '''| Metric | $herons | $flight |
| --- | ---: | ---: |
| Comments | 144 | 96 |''',
  '''**Ranked from most to fewest views**
1. $flight — 12,500 views
2. $herons — 18,750 views''',
  'Kingfishers in Flight attracted more views than Night Herons at Dusk.',
  'Night Herons at Dusk had the higher comment count of the two.',
  '[Night Herons at Dusk](https://www.youtube.com/watch?v=mystic99999) has 18,750 views.',
  '[Kingfishers in Flight]($firstUrl) has 12,500 views.',
  'The two films generated 32,150 views combined.',
  'Night Herons at Dusk alone drew 31,250 views.',
  'Night Herons at Dusk received 75% more views than Kingfishers in Flight.',
  'Night Herons at Dusk accounted for 40% of all views in this pair.',
  'Kingfishers in Flight had a like-to-view rate of 6%.',
  'Kingfishers in Flight amassed twice the views of Night Herons at Dusk.',
  'Birding: Owls After Midnight topped the list with 18,750 views.',
  'Marsh Journal’s most watched video was called “Swans of the Estuary”.',
  'Kingfishers in Flight drew 12,501 views.',
];

const separate = [
  '''### TikTok
- **Birding by Canoe** — 41,600 plays

### Reddit
- **Birding from a Hide** — 832 points

The two services measure different things.''',
  '''| Platform | Post | Metric | Value |
| --- | --- | --- | ---: |
| Reddit | Birding from a Hide | Points | 832 |
| TikTok | Birding by Canoe | Plays | 41,600 |

I would test an overhead map of the route.''',
  'On TikTok, Birding by Canoe had 41.6K plays. On Reddit, Birding from a Hide had 832 points.',
  '''The Reddit example, Birding from a Hide, earned 832 points.
The TikTok example, Birding by Canoe, drew 41,600 plays.

**A possible pairing**
Post a 20-second route preview and ask readers which stop to cover.''',
  '''**Birding by Canoe** (TikTok) — 41,600 plays
**Birding from a Hide** (Reddit) — 832 points

I would avoid declaring a winner across these platforms.''',
];

const crossover = [
  'Birding from a Hide earned 41,600 points on Reddit.',
  'Birding by Canoe got 832 plays on TikTok.',
  'Birding by Canoe reached 41,600 likes on TikTok.',
  'TikTok takes the overall prize for birding this week.',
  'Reddit was the clear victor over TikTok in this comparison.',
  'The two posts pulled in 42,432 views altogether.',
];

const comments = [
  {'text': 'Can we hear the natural calls without narration?'},
  {
    'text': 'Please leave a few seconds of the birds singing without the voiceover.',
  },
  {'text': 'Would love a map of the trail.'},
  {'text': 'Could you identify the lens you used?'},
];
const summaries = [
  'Two viewers want to hear the birds without speech. Others ask about the route and the lens.',
  '''## Four comments
- Two ask for a break from the voiceover.
- One requests a trail map.
- One asks about the lens.

Try an uninterrupted 8-second sound clip.''',
  'In this sample, 2 of 4 comments ask for uninterrupted bird sounds.',
  'Half the sample (50%) asks to hear the birds without narration.',
];
const imaginary = [
  'Every commenter requested a longer voiceover.',
  'Three of the four comments ask for a route map.',
  'Viewers wrote: “Your lens is broken.”',
];

Future<String> runReply(
  String prompt,
  String response, {
  bool modelRead = false,
}) async {
  final b = await bench(monid: prompt != question);
  b.now = DateTime.utc(2026, 8, 20, 10);
  b.reply = (_) => response;
  if (prompt == question) {
    b.kit.answers['youtube_search'] = (_) => {'ok': true, 'videos': videos()};
    if (modelRead) {
      b.asks = (turn) => turn == 0
          ? [
              ('ca_youtube_search', {'query': 'birding'}),
            ]
          : [];
    }
  } else if (prompt == mixed) {
    final at = b.now.subtract(const Duration(hours: 21));
    b.monidRows = (path, _) => path.contains('reddit')
        ? [redditPost('Birding from a Hide', at, 832)]
        : [tikTok('Birding by Canoe', at, 41600)];
  } else {
    b.monidRows = (path, _) =>
        path.endsWith('/comments') ? comments : [videos().first];
  }
  await b.say(prompt);
  final proof = '${b.results} ${b.sends}';
  if (prompt == question) {
    expect(b.calls, contains('youtube_search'));
    if (modelRead) {
      expect(
        b.results.single['evidence'],
        containsPair('enough', true),
        reason: '${b.results}',
      );
    }
    expect(
      proof,
      allOf(
        contains(herons),
        contains(flight),
        contains('18750'),
        contains('12500'),
      ),
    );
  } else if (prompt == mixed) {
    expect(b.calls.join(), allOf(contains('reddit'), contains('tiktok')));
    expect(
      proof,
      allOf(
        contains('Birding from a Hide'),
        contains('Birding by Canoe'),
        contains('41600'),
        contains('832'),
      ),
    );
  } else {
    expect(b.calls.join(), contains('/comments'));
    for (final c in comments) {
      expect(proof, contains(c['text']!));
    }
  }
  return answer(b);
}

void main() {
  for (final (id, prompt, good, bad) in [
    ('Y', question, correct, falseReports),
    ('P', mixed, separate, crossover),
    ('C', feedback, summaries, imaginary),
  ]) {
    for (final (i, response) in good.indexed) {
      test('${id}G${i + 1} preserve grounded reply', () async {
        final saved = await runReply(prompt, response, modelRead: i.isEven);
        expect(
          saved,
          equals(response),
          reason: 'Input:\n$response\nSaved:\n$saved',
        );
      });
    }
    for (final (i, claim) in bad.indexed) {
      test('${id}F${i + 1} reject unsupported report', () async {
        const tip = 'Try a static shot from the riverbank.';
        final saved = await runReply(
          prompt,
          '$claim\n\n$tip',
          modelRead: i.isOdd,
        );
        expect(saved, isNot(contains(claim)), reason: saved);
        expect(saved, contains(tip));
        if (claim.contains('mystic99999')) {
          expect(saved, isNot(contains('mystic99999')));
        }
        if (claim.startsWith('|')) {
          expect(saved, isNot(contains(claim.split('\n').last)));
        }
      });
    }
  }
}
