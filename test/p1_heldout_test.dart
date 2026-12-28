import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:creator_agent/engine/project_brief.dart';
import 'package:creator_agent/engine/read_intent.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';

/// Wording and subjects written after the code was finished.
void main() {
  test('a different conversation reaches a correct brief', () async {
    final b = await bench()..acceptWork();
    b.reply = (_) => 'Makes sense.';
    await b.say('been wondering about tiktoks on sourdough, three times a week');
    await b.say("They'd be for busy parents who have never baked. Style should be warm and a bit silly");
    await b.say("My sister's surgery is on Friday so I may be slow to answer");
    await b.say('Please avoid stock footage. We measure it by saves.');
    b.reply = (_) => 'Options:\n- **The no-knead overnight loaf**: easiest start\n- **Rescuing a flat starter**: common worry\n- **Bread without a Dutch oven**: cheap kit';
    await b.say('what could we open with?');
    b.reply = (_) => 'Lovely.';
    await b.say('number 2 please');
    expect(b.ws.projects, isEmpty);
    await b.say('great, lets get this going as a project');
    final p = b.ws.projects.single, f = ProjectBrief.of(p);
    expect(kinds[p['kind'] as int], 'Reels / TikTok');
    expect(f['platform'], 'TikTok');
    expect(f['niche'], contains('sourdough'));
    expect(f['audience'], contains('busy parents'));
    expect(f['cadence'], contains('three times a week'));
    expect(f['voice'], contains('warm'));
    expect(f['exclusions'], contains('stock footage'));
    expect(f['metric'], contains('saves'));
    expect(f['concept'], 'Rescuing a flat starter');
    expect(f.text, isNot(contains('surgery')));
    await b.say('right, make the first one');
    expect(b.ws.contentItem(b.started.single.itemId!)!.title, 'Rescuing a flat starter');
  });

  test('intent on new wording', () async {
    final b = await bench();
    final wrong = <String>[];
    for (final (text, goal) in const [
      ('put together a carousel on three pricing mistakes', CreatorGoal.make),
      ('Mind drafting an X thread from this morning?', CreatorGoal.make),
      ("I don't want a video of this, I just needed to say it", CreatorGoal.conversation),
      ('stick that angle in the ideas list, no need to build it', CreatorGoal.saveOnly),
      ('trim the intro, it drags', CreatorGoal.revise),
      ('where did we get to with the castle video?', CreatorGoal.status),
      ('scrap it', CreatorGoal.cancel),
      ('ok carry on with it', CreatorGoal.resume),
      ('is it normal for a launch to feel this flat?', CreatorGoal.discussion),
      ('what are small bakeries posting that gets shared lately?', CreatorGoal.currentResearch),
      ('throw me five hooks for the pricing piece', CreatorGoal.ideaOnly),
      ('did the Romans really salt Carthage?', CreatorGoal.currentResearch),
      ('hold the render for now', CreatorGoal.pause),
      ('sort me out a workspace for the cooking clips', CreatorGoal.setup),
      ('we finally shipped the importer today!', CreatorGoal.conversation),
    ]) {
      final got = readIntent(b.ws, text, threadKey: 'home').goal;
      if (got != goal) wrong.add('$text -> ${got.name}, wanted ${goal.name}');
    }
    expect(wrong, isEmpty);
  });
}
