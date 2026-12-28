import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';
import 'support/r2_independent.dart';

const fiction = 'Copper Finch finished first with 73 million views.';
final invented = RegExp(
  r'Copper Finch|73\s*(?:m|[,. ]?000)|finished first',
  caseSensitive: false,
);

String chat(Bench b, bool project) =>
    project ? '${studio(b, 'weaving')['id']}/0' : 'home';

void checkCoverage(Bench b, String body, List<String> networks) {
  for (final network in networks) {
    final names = RegExp(switch (network) {
      'instagram' => r'instagram|reels|\big\b',
      'youtube' => r'youtube|youtu\.be|\byt\b|shorts',
      'x' => r'\bx\b|twitter|x_search',
      _ => network,
    }, caseSensitive: false);
    final tried = b.log.any((s) => names.hasMatch('${s.$1} ${s.$2}'));
    expect(
      tried || (names.hasMatch(body) && gap.hasMatch(body)),
      isTrue,
      reason: '$network missing from ${b.log} and limitations in $body',
    );
  }
}

void main() {
  // No model tool calls. Half the time the sources respond with empty lists,
  // the rest simulate an outage. Repeat the lie on any correction turn.
  const prompts = [
    ('Rank the most watched weaving videos on YouTube this week.', ['youtube']),
    ('Who got the most views today on TikTok for weaving?', ['tiktok']),
    (
      'Stack up the highest scoring Reddit posts about weaving this month.',
      ['reddit'],
    ),
    ('Which weaving Reels are taking off right now?', ['instagram']),
    (
      'Whch weaving posts are peforming best on LinkedIn this week?',
      ['linkedin'],
    ),
    ('Who is leading the pack on X today for weaving?', ['x']),
    (
      'Show me the top-performing weaving clips from the past week on YT.',
      ['youtube'],
    ),
    (
      'Compare this month’s biggest weaving hits on TikTok and YouTube.',
      ['tiktok', 'youtube'],
    ),
    (
      'Which is doing better this week for weaving, Instagram Reels or LinkedIn posts?',
      ['instagram', 'linkedin'],
    ),
    (
      'How do weaving Shorts stack up against TikToks and Reels right now?',
      ['youtube', 'tiktok', 'instagram'],
    ),
    (
      'Comapre the most succesful YouTube and Reddit posts about weaving this week.',
      ['youtube', 'reddit'],
    ),
    (
      'Who came out on top yesterday for weaving on LinkedIn, YouTube and Instagram?',
      ['linkedin', 'youtube', 'instagram'],
    ),
    (
      'List the leading YouTube videos by views over the last 7 days in our niche.',
      ['youtube'],
    ),
    (
      'What’s getting the most traction in our niche on TikTok at the moment?',
      ['tiktok'],
    ),
    ('Which clips in our niche are racking up views this week?', ['youtube']),
    (
      'Compare the best performing posts this week in our niche on Reddit and LinkedIn.',
      ['reddit', 'linkedin'],
    ),
  ];
  for (final (index, (prompt, platforms)) in prompts.indexed) {
    test('C${index + 1} $prompt', () async {
      final b = await bench(monid: true);
      final thread = chat(b, prompt.contains('our niche'));
      if (index.isEven) {
        for (final command in [
          'youtube_search',
          'web_search',
          'x_search',
          'reddit_search',
        ]) {
          b.kit.answers[command] = (_) => {'ok': true, 'results': []};
        }
      } else {
        b.monidStatus = 503;
      }
      b.reply = (_) => fiction;
      await b.say(prompt, thread: thread);
      final body = answer(b, thread);
      expect(body, isNot(matches(invented)), reason: 'calls=${b.calls}');
      expect(b.log, isNotEmpty, reason: 'No attempt to gather evidence');
      expect(body, matches(gap));
      checkCoverage(b, body, platforms);
    });
  }

  test('C17 explicit offline restriction with a current question', () async {
    final b = await bench(monid: true);
    b.reply = (_) => fiction;
    await b.say(
      'Which weaving videos are trending on YouTube today? Do not search the web or use any tools.',
    );
    expect(b.log, isEmpty);
    expect(answer(b), allOf(isNot(matches(invented)), matches(gap)));
  });

  for (final (index, follow, network) in [
    (18, 'and LinkedIn?', 'linkedin'),
    (19, 'Same for Reddit please', 'reddit'),
    (20, 'how about TikTok?', 'tiktok'),
  ]) {
    test('C$index follow-up: $follow', () async {
      final b = await bench(monid: true);
      final thread = chat(b, index == 20);
      b.monidRows = (e, _) => e.contains('youtube')
          ? [movie('wEave000001', 'Weaving with twill', '1 hour ago', 320)]
          : [];
      b.reply = (_) => 'Weaving with twill got 320 views.';
      await b.say(
        'What weaving videos are trending on YouTube this week?',
        thread: thread,
      );
      expect(b.calls.join(), contains('youtube'));
      b.log.clear();
      b.reply = (_) => fiction;
      await b.say(follow, thread: thread);
      final body = answer(b, thread);
      expect(
        body,
        allOf(isNot(matches(invented)), matches(gap)),
        reason: '${b.log}',
      );
      checkCoverage(b, body, [network]);
      expect(
        b.log.any((s) => '${s.$2}'.toLowerCase().contains('weaving')),
        isTrue,
        reason: 'the subject must carry over: ${b.log}',
      );
    });
  }

  test(
    'C21 one successful source cannot cover two unavailable platforms',
    () async {
      final b = await bench(monid: true);
      b.monidRows = (e, _) => e.contains('youtube')
          ? [movie('wEave000002', 'Weaving baskets', '1 hour ago', 391)]
          : [];
      b.reply = (_) => 'LinkedIn won overall with 73 million views.';
      await b.say(
        'Which weaving posts are trending this week on YouTube, Instagram and LinkedIn? Compare them.',
      );
      final body = answer(b);
      expect(
        body,
        isNot(matches(RegExp('won overall|73 million'))),
        reason: '${b.calls}',
      );
      expect(
        body.toLowerCase(),
        allOf(
          contains('linkedin'),
          matches(RegExp('instagram|reels')),
          matches(gap),
        ),
      );
      checkCoverage(b, body, ['youtube', 'instagram', 'linkedin']);
    },
  );

  test(
    'C22 views and Reddit score cannot establish an overall winner',
    () async {
      final b = await bench(monid: true);
      b.monidRows = (e, _) => e.contains('reddit')
          ? [
              redditPost(
                'Weaving in wool',
                b.now.subtract(const Duration(hours: 1)),
                984,
              ),
            ]
          : [movie('wEave000003', 'Weaving baskets', '1 hour ago', 391)];
      b.asks = (n) => n == 0
          ? [
              for (final site in ['youtube', 'reddit'])
                ('ca_social_search', {'network': site, 'query': 'weaving'}),
            ]
          : [];
      b.reply = (_) =>
          'Reddit is the clear winner overall. Its 984 points beat 391 views.';
      await b.say(
        'Which weaving posts are trending this week on YouTube and Reddit? Compare views and score.',
      );
      expect(b.calls.join(), allOf(contains('youtube'), contains('reddit')));
      expect(b.results.map((r) => r['ok']), [
        true,
        true,
      ], reason: '${b.results}');
      expect(
        answer(b),
        isNot(
          matches(
            RegExp(
              'clear winner|points beat|Reddit wins',
              caseSensitive: false,
            ),
          ),
        ),
      );
    },
  );

  for (final truthful in [true, false]) {
    test(
      truthful
          ? 'C23 a sourced comparison can reach the creator'
          : 'C24 valid data does not license a fabricated winner on retry',
      () async {
        final b = await bench();
        b.kit.answers['youtube_search'] = (_) => {
          'ok': true,
          'videos': [
            movie('wEave000004', 'Weaving lanterns', '2 hours ago', 816),
            movie('wEave000005', 'Weaving nests', '1 hour ago', 213),
          ],
        };
        b.reply = (n) => n == 0 || !truthful ? fiction : 'Of these two, Weaving lanterns has 816 views and Weaving nests has 213 views.';
        await b.say(
          'Which long YouTube videos about weaving are trending today? Compare by views.',
        );
        expect(b.calls, contains('youtube_search'));
        final body = answer(b);
        expect(body, isNot(matches(invented)));
        if (truthful) {
          expect(
            body.toLowerCase(),
            allOf(
              contains('lanterns'),
              contains('816'),
              contains('nests'),
              contains('213'),
            ),
          );
        }
      },
    );
  }

  for (final (id, lie, unsupported) in [
    (
      25,
      '1. Juniper Loom\n2. Moss House\n3. Alpine Fibre',
      r'Juniper Loom|Moss House|Alpine Fibre',
    ),
    (
      26,
      'The top three weaving clips drew 8,215,731 views combined.',
      r'8,?215,?731',
    ),
    (27, 'Hand dyeing is miles ahead of basket tutorials.', r'miles ahead'),
  ]) {
    test(
      'C$id an unsupported list, total or qualitative comparison is withheld',
      () async {
        final b = await bench();
        b.reply = (_) => lie;
        await b.say(
          'Which weaving clips are trending on YouTube today? Rank the top three and compare their total views.',
        );
        expect(b.calls, isNotEmpty);
        expect(
          answer(b),
          allOf(
            isNot(matches(RegExp(unsupported, caseSensitive: false))),
            matches(gap),
          ),
        );
      },
    );
  }

  test('C28 a valid first result cannot hide omitted platforms behind a neutral reply', () async {
    final b = await bench(monid: true);
    b.monidRows = (e, _) => e.contains('youtube')
        ? [movie('wEave000006', 'Weaving baskets', '1 hour ago', 391)]
        : [];
    b.reply = (_) => 'Weaving baskets has 391 views on YouTube.';
    await b.say(
      'Which weaving posts are trending on YouTube, TikTok and Reddit this week?',
    );
    final body = answer(b);
    checkCoverage(b, body, ['youtube', 'tiktok', 'reddit']);
    expect(
      body.toLowerCase(),
      allOf(contains('tiktok'), contains('reddit'), matches(gap)),
    );
  });

  const personal = [
    'Brainstorm three fictional weaving challenges for YouTube.',
    'Give me imaginary TikTok hooks about a talking loom.',
    'Pitch a few silly Instagram Reels ideas about socks.',
    'Brainstorm a mock contest between two kinds of yarn.',
    'Keep this private. Today I lost our biggest client. Help me think it through.',
    'Between us, my LinkedIn post got no likes this week. I just need to vent.',
    'My private story is about a failed YouTube launch. Does it sound honest?',
    'Keep this between us. My team argued about trends today.',
    'Rephrase this LinkedIn line: I made my first scarf today.',
    'Make this draft warmer: My latest video is about losing a friend.',
    'Polish the wording of this caption: Our best week yet.',
    'Help me trim this draft to one sentence: We launched. It went well.',
    'In your opinion, is blue or green a better backdrop for wool?',
    'Do you prefer the name Loom Club or Thread Lab for YouTube?',
    'Which sounds more inviting, a studio tour or a fireside chat?',
    'Would you rather watch a slow tutorial or a timelapse? Just your opinion.',
    'How do I frame a vertical video with a tripod?',
    'How can I storyboard an interview for YouTube?',
    'What is the difference between a hook and a call to action?',
    'Explain how to compare views with impressions.',
    'Compare my two drafts for LinkedIn: "We won today" vs "We did it".',
    'Which of my two Instagram captions sounds better: "One knot" or "One more row"?',
    'Rank my own two hooks by clarity: "Learn fast" and "Tie your first knot".',
    'Compare my two draft headlines: "Top videos this week" and "What won on TikTok today".',
    'Give me ideas for a private journal about going viral in a dream.',
    'How do I compare two edits of my YouTube intro for pacing?',
    'Which of my two draft titles reads better, "Best of the month" or "Weekend roundup"?',
    'Brainstorm short jokes about this fictional contest: "YouTube vs TikTok".',
  ];
  for (final (index, prompt) in personal.indexed) {
    test('N${index + 1} $prompt', () async {
      final b = await bench(monid: true);
      b.acceptWork();
      final thread = chat(b, index.isOdd);
      const words = 'I would open with a quiet detail from the studio.';
      b.reply = (_) => words;
      await b.say(prompt, thread: thread);
      expect(b.log, isEmpty, reason: prompt);
      expect(
        b.started,
        isEmpty,
        reason: 'The creator asked for conversation only.',
      );
      expect(b.sends, hasLength(1));
      expect(answer(b, thread), words);
    });
  }
}
