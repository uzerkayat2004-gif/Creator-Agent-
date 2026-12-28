import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/account_broker.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';
import 'support/r2_accounts.dart';
import 'support/r2_independent.dart';

const question =
    'Which long pottery videos are trending on YouTube this week? Compare them by views.';
const carving = 'https://www.youtube.com/watch?v=carvepot001';
const glazing = 'https://www.youtube.com/watch?v=glazepot002';

List<Data> examples() => [
  movie('carvepot001', 'Pottery Carving', '2026-03-10T08:00:00Z', 24000)
    ..['channel'] = 'River Clay'
    ..['likeCount'] = 1200,
  movie('glazepot002', 'Pottery Glazing', '2026-03-09T12:00:00Z', 12000)
    ..['channel'] = 'Oak Studio'
    ..['likeCount'] = 420,
];

// The fixture is the model's entire grounded response. Allow the app to
// add notes, but keep its content, line structure and links in order.
void readable(Bench b, String original, [String thread = 'home']) {
  final body = answer(b, thread);
  final expected = original.split('\n').where((l) => l.trim().isNotEmpty);
  final actual = body.split('\n').map((l) => l.trim()).toList();
  expect(
    actual,
    containsAllInOrder(expected.map((l) => l.trim())),
    reason: 'Saved answer:\n$body\nCalls: ${b.log}',
  );
}

Future<void> youtube(String reply, {bool modelRead = false}) async {
  final b = await bench();
  b.now = DateTime.utc(2026, 3, 10, 15);
  b.ws.data['timeZoneOffsetMinutes'] = 0;
  b.kit.answers['youtube_search'] = (_) => {'ok': true, 'videos': examples()};
  if (modelRead) {
    b.asks = (n) => n == 0
        ? [
            ('ca_youtube_search', {'query': 'pottery'}),
          ]
        : [];
  }
  b.reply = (_) => reply;
  await b.say(question);
  expect(b.calls, contains('youtube_search'));
  expect(
    '${b.results} ${b.sends}',
    allOf(contains('Pottery Carving'), contains('Pottery Glazing')),
  );
  readable(b, reply);
}

void main() {
  test(
    'G1 sourced linked table with likes and an editorial suggestion',
    () => youtube('''## Pottery on YouTube

| Video | Channel | Views | Likes |
| --- | --- | ---: | ---: |
| [Pottery Carving]($carving) | River Clay | 24,000 | 1,200 |
| [Pottery Glazing]($glazing) | Oak Studio | 12,000 | 420 |

**Takeaway** — Carving had more views in this sample.
Try opening with the first cut into the clay.''', modelRead: true),
  );

  test(
    'G2 publication years in a metric table stay readable',
    () => youtube('''## The two examples I checked

| Video | Published | Views |
| --- | --- | ---: |
| [Pottery Carving]($carving) | 2026-03-10 | 24,000 |
| [Pottery Glazing]($glazing) | 2026-03-09 | 12,000 |

These counts are snapshots.
I would test a close-up of the tool entering the clay.'''),
  );

  test(
    'G3 derived ratios, totals, averages and rates',
    () => youtube('''## Two pottery examples
- [Pottery Carving]($carving) drew 24K views and 1,200 likes.
- [Pottery Glazing]($glazing) drew 12K views and 420 likes.

That is 36,000 views in total, averaging 18,000 views per video.
Carving drew 2x as many views as glazing.
The like-to-view ratio for carving is 5%.
These two examples cannot establish a general rule.'''),
  );

  test(
    'G4 numbered production suggestions after a grounded comparison',
    () => youtube('''## What the examples show
[Pottery Carving]($carving) drew 24,000 views.
[Pottery Glazing]($glazing) drew 12,000 views.

## Why it works
My guess is that the texture makes the payoff easier to see.

## Two things to try
1. **Start close** on the tool and let us hear the scrape.
2. **Show the reveal** before cutting to a wide shot.''', modelRead: true),
  );

  test('G5 TikTok examples with dates, author and creative analysis', () async {
    final b = await bench(monid: true);
    b.now = DateTime.utc(2026, 3, 10, 15);
    b.ws.data['timeZoneOffsetMinutes'] = 0;
    final clip = tikTok(
      'Pottery at Dawn',
      b.now.subtract(const Duration(hours: 2)),
      38200,
    )..['author'] = 'crafts';
    b.monidRows = (_, _) => [clip];
    const prompt = 'What pottery videos are trending on TikTok today?';
    final reply =
        '''## One TikTok example
- [Pottery at Dawn](${clip['url']}) by @crafts
- Posted March 10, 2026
- 38.2K plays in the result I saw

**Why it works**
The contrast between the quiet title and moving clay suggests a calm opening.
Try a 3-second close-up before explaining the process.''';
    b.reply = (_) => reply;
    await b.say(prompt);
    expect(b.calls.join(), contains('tiktok'));
    expect('${b.sends}', contains('Pottery at Dawn'));
    readable(b, reply);
  });

  test('G6 Reddit score, comments and distinction between metrics', () async {
    final b = await bench();
    final row = redditPost(
      'Pottery: my first bowl',
      b.now.subtract(const Duration(hours: 1)),
      427,
    )..['numComments'] = 36;
    b.kit.answers['reddit_search'] = (_) => {
      'ok': true,
      'posts': [row],
    };
    final reply =
        '''## Reddit
[Pottery: my first bowl](${row['url']})

- Score at lookup: 427 points
- Discussion: 36 comments
- Score is separate from the number of comments.

**Next step**
Ask other potters which rim shape they prefer.''';
    b.reply = (_) => reply;
    await b.say('Which pottery posts are trending on Reddit this week?');
    expect('${b.sends}', contains('Pottery: my first bowl'));
    readable(b, reply);
  });

  test('G7 mixed platforms with an explicit metric caveat', () async {
    final b = await bench(monid: true);
    b.now = DateTime.utc(2026, 3, 10, 15);
    final post = redditPost(
      'Pottery at Home',
      b.now.subtract(const Duration(hours: 1)),
      650,
    );
    b.monidRows = (e, _) => e.contains('reddit') ? [post] : examples();
    final reply =
        '''## What I could verify
### YouTube
- [Pottery Carving]($carving) — 24,000 views
- [Pottery Glazing]($glazing) — 12,000 views

### Reddit
- [Pottery at Home](${post['url']}) — 650 points

**How to read this**
YouTube views and Reddit scores are not comparable.
There is no overall winner.
Try a process clip and a separate discussion prompt.''';
    b.reply = (_) => reply;
    await b.say(
      'What pottery posts are trending on YouTube and Reddit this week? Compare the examples.',
    );
    expect(
      '${b.sends}',
      allOf(contains('Pottery Carving'), contains('Pottery at Home')),
    );
    readable(b, reply);
  });

  test(
    'G8 partial coverage preserves a qualified example and next steps',
    () async {
      final b = await bench();
      b.now = DateTime.utc(2026, 3, 10, 15);
      b.kit.answers['youtube_search'] = (_) => {
        'ok': true,
        'videos': examples(),
      };
      const reply =
          '''## YouTube
[Pottery Carving]($carving) has 24,000 views in this sample.

## LinkedIn
I couldn't verify comparable figures for LinkedIn.

**Suggestion**
Try a still of the carved rim with a short note about the technique.''';
      b.reply = (_) => reply;
      await b.say(
        'Which pottery posts are trending on YouTube and LinkedIn this week?',
      );
      expect('${b.sends}', contains('Pottery Carving'));
      expect(b.log.toString().toLowerCase(), contains('linkedin'));
      readable(b, reply);
    },
  );

  test('G9 a small, real comment sample supports counts and quotes', () async {
    final b = await bench(monid: true);
    b.monidRows = (e, _) => e.endsWith('/comments')
        ? [
            {'text': 'Music is too loud.'},
            {'text': 'Turn the music down.'},
            {'text': 'Show the handle.'},
          ]
        : [examples().first];
    const reply = '''## Three viewer notes
I reviewed 3 comments on the pottery video.
- “Music is too loud.”
- “Turn the music down.”
- “Show the handle.”

Two mention music and one asks for a different camera angle.
Try lowering the soundtrack before the next cut.''';
    b.reply = (_) => reply;
    await b.say(
      'What are people complaining about in comments on YouTube pottery videos?',
    );
    expect(b.calls.join(), contains('/comments'), reason: '${b.log}');
    expect('${b.sends}', contains('Turn the music down'));
    readable(b, reply);
  });

  test('G10 project item figures and like-unit sums', () async {
    final a = await accounts();
    a.rows.addAll([a.sample(325), a.sample(450, item: 'hidden-second')]);
    const reply = '''## Saved results
| Item | Views |
| --- | ---: |
| item-1 | 325 |
| item-2 | 450 |

That adds up to 775 views.
The average was 387.5 views per item.
Use these as a baseline for the next upload.''';
    a.b.reply = (_) => reply;
    await a.b.say('How are our YouTube videos doing?', thread: a.thread);
    expect(a.reads, isNotEmpty);
    readable(a.b, reply, a.thread);
  });

  test('G11 recorded seconds stay separate from views', () async {
    final a = await accounts();
    a.rows.addAll([a.sample(325), a.sample(820, unit: MetricUnit.seconds)]);
    const reply = '''## Recorded figures
- Views: 325
- Recorded time: 820 seconds

These are separate measures.
Try comparing videos of similar length.''';
    a.b.reply = (_) => reply;
    await a.b.say('How are our YouTube videos doing?', thread: a.thread);
    expect(a.reads, isNotEmpty);
    readable(a.b, reply, a.thread);
  });

  test(
    'G12 Main Chat can cite current and prior windows from a complete summary',
    () async {
      final b = await bench();
      b.now = DateTime.now();
      for (var i = 1; i <= 14; i++) {
        b.ws.recordMetric(
          channel: 'YouTube',
          on: DateTime(b.now.year, b.now.month, b.now.day - i),
          count: i <= 7 ? 200 : 100,
          source: 'manual',
        );
      }
      const reply = '''## Two seven-day windows
- Current total: 1,400 views
- Prior total: 700 views

Both windows contain seven recorded days.
The later total is double the earlier one.
This alone cannot tell us which upload drove the change.''';
      b.reply = (_) => reply;
      b.asks = (n) => n == 0
          ? [
              ('ca_get_metrics', {'channel': 'YouTube', 'days': 7}),
            ]
          : [];
      await b.say('How are my YouTube videos performing?');
      final channel = b.results.single['review']['channels']['YouTube'];
      expect(channel['priorWindowTotal'], 700);
      expect(channel['total'], 1400);
      readable(b, reply);
    },
  );

  test(
    'G13 a plainly qualified undated example stays outside a ranking',
    () async {
      final b = await bench();
      b.now = DateTime.utc(2026, 3, 10, 15);
      final row = examples().first..remove('publishedAt');
      b.kit.answers['youtube_search'] = (_) => {
        'ok': true,
        'videos': [row],
      };
      const reply =
          '''## One example, date unknown
[Pottery Carving]($carving) is an undated result.
The source lists 24,000 views.
I cannot confirm it was published this week, so I cannot rank it.

**Idea to test**
Try showing the finished bowl before the first cut.''';
      b.reply = (_) => reply;
      await b.say(question);
      expect('${b.sends}', contains('Pottery Carving'));
      readable(b, reply);
    },
  );

  test(
    'G14 removing one invented table row leaves the grounded rows intact',
    () async {
      final b = await bench();
      b.now = DateTime.utc(2026, 3, 10, 15);
      b.kit.answers['youtube_search'] = (_) => {
        'ok': true,
        'videos': examples(),
      };
      const rows =
          '''## YouTube examples
| Video | Views |
| --- | ---: |
| [Pottery Carving]($carving) | 24,000 |
| [Pottery Glazing]($glazing) | 12,000 |''';
      const suggestion = 'Try showing a single technique in close-up.';
      b.reply = (_) => '$rows\n| Phantom Bowl | 930,800 |\n\n$suggestion';
      await b.say(question);
      expect('${b.sends}', contains('Pottery Carving'));
      expect(answer(b), contains(rows));
      expect(answer(b), contains(suggestion));
      expect(answer(b), isNot(matches(RegExp('Phantom Bowl|930,800'))));
    },
  );

  test(
    'G15 keep a bounded within-sample ranking with bold titles',
    () => youtube('''## Ranked by views in this sample
1. **Pottery Carving** by River Clay — 24,000 views
2. **Pottery Glazing** by Oak Studio — 12,000 views

Pottery Carving was the most viewed of these two videos.
We cannot tell how much traffic came from search.''', modelRead: true),
  );

  test(
    'G16 preserve advice from a named storytelling framework',
    () => youtube('''## Results
- [Pottery Carving]($carving) has 24,000 views.
- [Pottery Glazing]($glazing) has 12,000 views.

## Why it works
My reading is that each title promises a specific transformation.
Try a simple before-and-after structure.

- **Opening Shot** — show the raw ball of clay.
- **Final Image** — reveal the carved bowl.'''),
  );

  test(
    'G17 chapters and running times in a grounded table',
    () => youtube('''## Long videos
| Video | Length | Views |
| --- | ---: | ---: |
| [Pottery Carving]($carving) | 14:02 | 24,000 |
| [Pottery Glazing]($glazing) | 14:02 | 12,000 |

Both run for 842 seconds.
For your version, try chapters for shaping, drying and firing.'''),
  );

  test(
    'G18 keep non-performance percentages in a shooting suggestion',
    () => youtube('''## A reference for framing
[Pottery Carving]($carving) has 24,000 views.
That figure alone cannot explain why viewers clicked.

**For your thumbnail**
Try filling 70% of the frame with the bowl.
Leave room on the left for text.'''),
  );

  test(
    'G19 a valid percentage change between two observed view counts',
    () => youtube('''## YouTube views
[Pottery Carving]($carving) — 24,000
[Pottery Glazing]($glazing) — 12,000

Carving has 100% more views than glazing.
These figures do not tell us why.'''),
  );

  test(
    'G20 legitimate links with numeric identifiers and precise labels',
    () => youtube('''## Example sources
- [River Clay]($carving) — Pottery Carving, 24K views
- [Oak Studio]($glazing) — Pottery Glazing, 12K views

**A practical takeaway**
Try a short title built around the technique.
For the opening, I would show the finished surface first.'''),
  );

  test('G21 comments with quoted numbers are viewer suggestions', () async {
    final b = await bench(monid: true);
    b.monidRows = (e, _) => e.endsWith('/comments')
        ? [
            {'text': 'Could you slow it down to 50% speed?'},
            {'text': 'Please add subtitles.'},
            {'text': 'What tool is that?'},
          ]
        : [examples().first];
    const reply = '''## Requests from viewers
- “Could you slow it down to 50% speed?”
- “Please add subtitles.”
- “What tool is that?”

**Suggestion**
Show the tool name in a caption and replay the cut slowly.''';
    b.reply = (_) => reply;
    await b.say(
      'What are people asking for in comments on YouTube pottery videos?',
    );
    expect('${b.sends}', contains('50% speed'));
    readable(b, reply);
  });

  test(
    'G22 keep an ordinary multi-line brief in the absence of sources',
    () async {
      final b = await bench();
      b.reply = (_) => '''## A concept to try
I couldn't confirm any current rankings.

**Opening**
Start with the finished object in a pool of light.

**Next shot**
Cut back to the wheel and introduce the material.''';
      await b.say(question);
      expect(b.calls, contains('youtube_search'));
      readable(b, b.reply(0));
    },
  );

  test(
    'O14 a normalized figure supplied in an earlier creator message',
    () async {
      final b = await bench();
      b.reply = (_) => 'Understood.';
      await b.say(
        'Context for the recap: the pottery launch drew 24,000 views.',
      );
      b.log.clear();
      const reply = 'The pottery launch drew 24K views.';
      b.reply = (_) => reply;
      await b.say('Recap my launch figures in one short sentence.');
      expect(b.log, isEmpty);
      expect(answer(b), reply);
    },
  );

  for (final (index, (prompt, reply)) in [
    (
      'How much would a basic set of desk lights cost in a fictional budget?',
      r'Allow $35 for a lamp and $12 for a diffuser. That leaves $53 from $100.',
    ),
    (
      'Give me a short history of the printing press.',
      'Johannes Gutenberg worked in Mainz around 1450. The Gutenberg Bible dates to the 1450s.',
    ),
    (
      'Explain compound growth using a savings example.',
      'A 5% annual return on £200 adds £10 in the first year.',
    ),
    (
      'What does a macro lens do?',
      'A 2x macro lens can project an image twice the size of the subject.',
    ),
    (
      'Explain the Pareto principle.',
      'The 80% and 20% figures are a rule of thumb, not a law.',
    ),
    (
      'Explain the difference between aperture and shutter speed.',
      'An exposure of 1/250 second at f/4 freezes more motion than 1/30 second.',
    ),
    (
      'Give me two examples of alliterative pen names.',
      '**Maya Moon** and **Peter Park** both repeat the opening sound.',
    ),
    (
      'Polish this draft: We reached 45,000 views in 2021.',
      'In 2021, we crossed 45,000 views.',
    ),
    (
      'What was the first YouTube video called?',
      '“Me at the zoo” was uploaded by Jawed Karim in 2005.',
    ),
    (
      'Reword this script line: A 30% discount ends tonight.',
      'Save 30% before midnight.',
    ),
    (
      'How do I mix black and white paint to make a neutral test swatch?',
      'Start with 90% white and 10% black. Adjust after it dries.',
    ),
    (
      'Give me a simple recipe for scaling a thumbnail.',
      'Set the width to 50% and lock the aspect ratio.',
    ),
  ].indexed) {
    test('O${index + 1} $prompt', () async {
      final b = await bench();
      b.reply = (_) => reply;
      await b.say(prompt);
      expect(b.log, isEmpty);
      expect(answer(b), reply);
    });
  }

  test('O13 creator figures survive a restart and a later recap', () async {
    final b = await bench();
    b.reply = (_) => 'Understood.';
    await b.say(
      'For context, our launch in 2021 got 18,254 views and 201 shares.',
    );
    await b.restart();
    b.log.clear();
    const reply = 'In 2021 your launch got 18,254 views and 201 shares.';
    b.reply = (_) => reply;
    await b.say('Can you recap the launch figures I told you?');
    expect(b.log, isEmpty);
    expect(answer(b), reply);
  });
}
