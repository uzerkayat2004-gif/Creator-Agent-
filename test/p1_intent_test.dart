import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:creator_agent/engine/read_intent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const G = CreatorGoal.values;

/// Written while the reader was being built.
const worked = <String, CreatorGoal>{
  'Make a 30-second Short about Roman bridges': CreatorGoal.make,
  'It took two days to find a build error. Keep the customer private. Make a short tweet.': CreatorGoal.make,
  'The launch slipped again and support was a mess, can we make this into a video?': CreatorGoal.make,
  'Turn this into content': CreatorGoal.make,
  'mkae a vidoe about our onboarding': CreatorGoal.make,
  "Don't make it yet": CreatorGoal.discussion,
  "I'm just venting, keep it private": CreatorGoal.conversation,
  'Save this idea for later, do not make anything': CreatorGoal.saveOnly,
  'Okay, set this up.': CreatorGoal.setup,
  'Make this paragraph warmer': CreatorGoal.revise,
  'Shorten scene two by two seconds': CreatorGoal.revise,
  'What long videos have taken off in our niche this week?': CreatorGoal.currentResearch,
  'What are people complaining about under these videos?': CreatorGoal.currentResearch,
  'Check whether this Roman history story is true': CreatorGoal.currentResearch,
  'What Reels should I try?': CreatorGoal.ideaOnly,
  'How are our videos doing?': CreatorGoal.status,
  'stop': CreatorGoal.cancel,
  'Pause that for now': CreatorGoal.pause,
  'Carry on where you left off': CreatorGoal.resume,
  'Give me five angles for a post about pricing': CreatorGoal.ideaOnly,
  'I posted a video yesterday and it felt good': CreatorGoal.conversation,
  'How do I make a good hook?': CreatorGoal.discussion,
  'Make another one': CreatorGoal.make,
  'Revise the first': CreatorGoal.revise,
};

/// Written after the reader was finished. The first run read 29 of 35 right;
/// the six misses led to general fixes (gerunds, wishes, "when" clauses).
const unseen = <String, CreatorGoal>{
  'Put together a clip on how aqueducts carried water': CreatorGoal.make,
  'could you whip up something for linkedin on the refund story, a post i mean': CreatorGoal.make,
  "I'd love a carousel explaining our pricing change": CreatorGoal.make,
  'prodcue a 45 sec vertical video about viking ships': CreatorGoal.make,
  'our server died on demo day, so now write that up as a thread': CreatorGoal.make,
  'Hold off on producing anything, I want to think it through': CreatorGoal.discussion,
  "let's not film this one, what do you reckon?": CreatorGoal.discussion,
  'When should I make a video about this?': CreatorGoal.discussion,
  'My cofounder says make a video every day, is he right?': CreatorGoal.discussion,
  'When I make videos I always freeze on camera': CreatorGoal.conversation,
  'We made a short last week and nobody watched': CreatorGoal.conversation,
  'Honestly today was awful, a client yelled at me. Not for content.': CreatorGoal.conversation,
  'Need to vent for a second. The investor call was a disaster.': CreatorGoal.conversation,
  'Jot this angle down, nothing else please': CreatorGoal.saveOnly,
  'park that idea, we can come back to it': CreatorGoal.saveOnly,
  'just save it, no production': CreatorGoal.saveOnly,
  "Great, let's get this project going": CreatorGoal.setup,
  'spin up a workspace for this please': CreatorGoal.setup,
  'yes please create the project': CreatorGoal.setup,
  'Which history channels are blowing up lately?': CreatorGoal.currentResearch,
  "what's landing on tiktok for small founders these days": CreatorGoal.currentResearch,
  'Did the Romans really use concrete underwater?': CreatorGoal.currentResearch,
  'dig into what viewers say about faceless channels': CreatorGoal.currentResearch,
  'reserch the best performing cooking shorts': CreatorGoal.currentResearch,
  'the intro drags, tighten it': CreatorGoal.revise,
  'Make it less salesy': CreatorGoal.revise,
  'swap the second shot for the office clip': CreatorGoal.revise,
  'any thoughts on topics for next week?': CreatorGoal.ideaOnly,
  'throw me some hooks for the bridge story': CreatorGoal.ideaOnly,
  'is the bridge video done yet?': CreatorGoal.status,
  'where are we with the carousel?': CreatorGoal.status,
  'never mind, scrap that': CreatorGoal.cancel,
  'hold on a sec': CreatorGoal.pause,
  'ok pick up where we stopped': CreatorGoal.resume,
  'Thanks, that helped a lot': CreatorGoal.conversation,
};

/// A second set, written after those fixes. Its first run read 26 of 30 right.
const unseenAgain = <String, CreatorGoal>{
  'Fancy doing a quick reel on how we test the app?': CreatorGoal.make,
  'please draft an article about hiring slowly': CreatorGoal.make,
  'two posts about the outage, one for x one for linkedin please': CreatorGoal.make,
  'I need a video explaining refunds by tonight': CreatorGoal.make,
  'convert that rant about invoices into a linkedin post': CreatorGoal.make,
  'genrate a thumbnail for the roads episode': CreatorGoal.make,
  "I wouldn't make a video of that": CreatorGoal.discussion,
  'no need to create anything, just talk me through it': CreatorGoal.discussion,
  'Is it worth making videos every day?': CreatorGoal.discussion,
  'she told me to write a book once': CreatorGoal.conversation,
  'My launch tweet got three likes lol': CreatorGoal.conversation,
  'Between you and me, I am thinking of quitting': CreatorGoal.conversation,
  'keep that thought for later': CreatorGoal.saveOnly,
  'note that idea down but do not produce it': CreatorGoal.saveOnly,
  'ok make it a project': CreatorGoal.setup,
  'Can you open a new workspace for the cooking series?': CreatorGoal.setup,
  'what sort of documentaries are popular right now': CreatorGoal.currentResearch,
  'find out what beginner founders keep asking about on reddit': CreatorGoal.currentResearch,
  'is it accurate that Vikings wore horned helmets?': CreatorGoal.currentResearch,
  'compare what the top productivity creators posted this month': CreatorGoal.currentResearch,
  'can you punch up the opening line, change it to a question': CreatorGoal.revise,
  'too formal, loosen it up': CreatorGoal.revise,
  'remove the last scene': CreatorGoal.revise,
  'got any concepts for a founder series?': CreatorGoal.ideaOnly,
  'suggest three topics about bread': CreatorGoal.ideaOnly,
  'whats the progress on the reel': CreatorGoal.status,
  'cancel the bridge job': CreatorGoal.cancel,
  "don't stop, keep going": CreatorGoal.resume,
  'lets pause here': CreatorGoal.pause,
  'my voice sounds terrible in recordings': CreatorGoal.conversation,
};

/// A third set. Its first run read 19 of 20 right (a dropped double letter).
const heldOut = <String, CreatorGoal>{
  'write me something short for linkedin about the hiring mistake': CreatorGoal.make,
  'the demo crashed twice today, please turn it into a clip for instagram': CreatorGoal.make,
  'Another reel like the last one please': CreatorGoal.make,
  'lets do the aqueduct video now': CreatorGoal.make,
  'I am not ready to make this one yet': CreatorGoal.discussion,
  'Would a podcast even work for us?': CreatorGoal.discussion,
  'A customer cried on the phone today. Please do not share that anywhere.': CreatorGoal.conversation,
  'Had a great lunch with the team': CreatorGoal.conversation,
  'log this idea, I will decide on Monday': CreatorGoal.saveOnly,
  'alright, get the workspace set up': CreatorGoal.setup,
  'what hooks are working for finance creators at the moment?': CreatorGoal.currentResearch,
  'check if the story about Nero playing the fiddle is real': CreatorGoal.currentResearch,
  'lok up recent news on creator taxes': CreatorGoal.currentResearch,
  'trim the ending by three seconds': CreatorGoal.revise,
  'warmer please': CreatorGoal.revise,
  'help me think of angles for the launch': CreatorGoal.ideaOnly,
  'hows the thumbnail coming along': CreatorGoal.status,
  'forget it': CreatorGoal.cancel,
  'continue please': CreatorGoal.resume,
  'pause everything': CreatorGoal.pause,
};

void main() {
  late Workspace ws;
  setUp(() => ws = Workspace(sqlite3.openInMemory()));
  tearDown(() => ws.dispose());
  CreatorIntent read(String s, [String thread = 'home']) => readIntent(ws, s, threadKey: thread);

  void table(String name, Map<String, CreatorGoal> cases) => test(name, () {
    final wrong = [
      for (final e in cases.entries)
        if (read(e.key).goal != e.value) '"${e.key}" read as ${read(e.key).goal.name}, meant ${e.value.name}',
    ];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });
  table('goals: worked examples', worked);
  table('goals: unseen wordings', unseen);
  table('goals: second unseen set', unseenAgain);
  table('goals: held out set', heldOut);
}
