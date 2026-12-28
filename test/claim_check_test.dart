import 'package:creator_agent/engine/claim_check.dart';
import 'package:creator_agent/engine/claim_figures.dart';
import 'package:flutter_test/flutter_test.dart';

ClaimFact post(String title, String maker, String id, Map<String, List<num>> measures, {String on = 'youtube'}) =>
    ClaimFact(names: [title, maker], url: on == 'reddit' ? 'https://www.reddit.com/r/bread/comments/$id/x/' : 'https://www.youtube.com/watch?v=$id', group: on, measures: measures);

final loaf = post('Sourdough scoring in slow motion', 'Crumb Lab', 'loafloaf001', {'views': [1234567], 'likes': [45210], 'comments': [812]});
final rye = post('Dark rye without a mixer', 'Oven Notes', 'ryeryerye02', {'views': [310400], 'likes': [9120]});
final roll = post('Milk rolls for beginners', 'Baker Jo', 'rollrolls03', {'views': [88200], 'likes': [4100]});
final thread = post('My first open crumb', 'r/bread', 'abc123', {'score': [2140], 'comments': [96]}, on: 'reddit');

ClaimRules rules(List<ClaimFact> facts, {List<String> on = const ['youtube'], bool comments = false, bool own = false, String known = ''}) => ClaimRules(
  checked: true, platforms: on, confirmed: on.toSet(), facts: facts, comments: comments, ownResults: own, known: known,
  names: [for (final f in facts) f.names.join(' ')],
);

void main() {
  group('supported answers are kept', () {
    for (final (i, text) in [
      'Sourdough scoring in slow motion has 1.2M views and 45K likes, and Dark rye without a mixer has 310K views.',
      '1.2 million views for Sourdough scoring in slow motion and 310,400 for Dark rye without a mixer.',
      'Over 1.2 million people watched the scoring video. Crumb Lab made it.',
      'Sourdough scoring in slow motion got about four times as many views as Dark rye without a mixer.',
      'The three videos total 1,633,167 views, an average of 544,389 views each.',
      'The top two together reached 1.54M views.',
      'Sourdough scoring in slow motion holds 76% of the views across these three.',
      'Its like rate is 3.7%, against 2.9% for Dark rye without a mixer.',
      'Milk rolls for beginners trails Dark rye without a mixer on views.',
      'Dark rye without a mixer is ahead of Milk rolls for beginners.',
      '| | Sourdough scoring in slow motion | Dark rye without a mixer |\n| --- | --- | --- |\n| Views | 1,234,567 | 310,400 |\n| Likes | 45,210 | 9,120 |',
      '| Video | Published | Length | Views | Likes per 100 views |\n| --- | --- | --- | --- | --- |\n| Dark rye without a mixer | 9 March 2026 | 12:40 | 310.4K | 2.9 |',
      '## Next steps\n1. **Cold Open** on the score line.\n2. **Hold The Shot** for 3 seconds.\n3. Post 2 versions and compare after 48 hours.',
      'Set the playback speed to 50% and crop 20% off the top.',
      'If a video gets 1,000 views in the first hour, reply to every comment.',
      'Milk rolls for beginners is not the most viewed, but it is the closest to your style.',
      'Why it works: the payoff comes first. A 5-second hook beats a slow intro.',
      '```\nHOOK: 3 seconds\nIf this gets 1,000 likes I will bake it live.\n```',
      'In the first place, show the crust. The first place to look is the title.',
      'Dough at 70% hydration is easier to shape, and 2% salt is usual.',
    ].indexed) {
      test('$i ${text.split('\n').first}', () => expect(checkClaims(text, rules([loaf, rye, roll])).body, text));
    }
    test('separate measures on two platforms', () {
      const text = '### YouTube\n- Sourdough scoring in slow motion: 1.2M views\n\n### Reddit\n- My first open crumb: 2,140 upvotes and 96 comments\n\nViews and upvotes are not comparable, so there is no overall winner.';
      expect(checkClaims(text, rules([loaf, thread], on: ['youtube', 'reddit'])).body, text);
    });
    test('comments said in other words', () {
      final facts = [for (final t in ["I can't hear you over the mixer", 'what flour is this?', 'please slow down at the folding part']) ClaimFact(names: const [''], url: 'https://www.youtube.com/watch?v=c&lc=${t.length}', text: t)];
      final r = ClaimRules(checked: true, platforms: const ['youtube'], confirmed: const {'youtube'}, comments: true, facts: facts, names: const ["I can't hear you over the mixer", 'what flour is this?', 'please slow down at the folding part']);
      const text = 'I read 3 comments. People ask for clearer audio. Some want the flour named, and one viewer wants a slower pace.';
      expect(checkClaims(text, r).body, text);
      expect(checkClaims('$text Many viewers want a gluten-free recipe.', r).body, text);
    });
    test('own figures and their change', () {
      const own = ClaimFact(names: ['YouTube'], measures: {'views': [1400, 700, 200]});
      const text = 'YouTube had 1,400 views, up from 700 views. That is a 100% rise, or 200 views a day.';
      expect(checkClaims(text, rules([own], own: true)).body, text);
      expect(checkClaims('YouTube had 1,400 likes.', rules([own], own: true)).withheld, isNotEmpty);
    });
  });

  group('unsupported claims are left out', () {
    for (final (i, text) in [
      'Dark rye without a mixer has 1.2M views.',
      'Dark rye without a mixer has 310,400 likes.',
      'Sourdough scoring in slow motion has 310K views, and Dark rye without a mixer has 1.2M.',
      'Milk rolls for beginners won the week.',
      'Milk rolls for beginners beat Dark rye without a mixer.',
      'Milk rolls for beginners has twice as many views as Dark rye without a mixer.',
      'Milk rolls for beginners — 5,310,000',
      'Milk rolls for beginners hit half a million views.',
      'Dark rye without a mixer reached three hundred and ninety thousand views.',
      'The three videos total 9 million views.',
      'Watch it here: https://youtu.be/notreal0001',
      'The crown goes to a pretzel video.',
      '| Views | Likes |\n| --- | --- |\n| 7,700,000 | 9,120 |',
      '| | Dark rye without a mixer |\n| --- | --- |\n| Views | 1,234,567 |',
      '- Sourdough scoring in slow motion: 1,934,000 views',
      'Milk rolls for beginners has 88,201 views.',
    ].indexed) {
      test('$i ${text.split('\n').first}', () {
        final out = checkClaims('$text\nShow the crust first.', rules([loaf, rye, roll]));
        expect(out.withheld, isNotEmpty);
        expect(out.body, contains('Show the crust first.'));
      });
    }
    for (final text in ['Reddit takes the crown this week.', 'YouTube came out ahead.', 'The win goes to YouTube.', 'YouTube is the best platform, ahead of Reddit.']) {
      test('across platforms: $text', () => expect(checkClaims(text, rules([loaf, thread], on: ['youtube', 'reddit'])).crossPlatformWinner, isTrue));
    }
  });
}
