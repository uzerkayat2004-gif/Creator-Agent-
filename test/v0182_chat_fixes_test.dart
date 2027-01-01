import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:creator_agent/engine/read_intent.dart';
import 'package:creator_agent/ui/agent_timeline.dart';
import 'package:creator_agent/ui/chat_presentation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';

void main() {
  test(
    'Interview request with "do one thing" and "content side" stays conversation and never hijacks prior opinion',
    () async {
      final b = await bench();
      const priorOpinion =
          'Oh hey, I think first of all right now you should not start Instagram thing right we should properly properly set up the Twitter LinkedIn and our YouTube production first right afterward we can focus to do all that stuff also.What do you think';
      const interviewMsg =
          "So right now there are so many stocks you don't know. My preference my actual tone and everything so do one thing ask me some properly great questions to me two you can know about me everything you need to know and all like so ask me some questions so that I can answer that so that you get get to know what I do and what kind of things I try to do and all for my content side and all so ask me some questions so that I can answer so that you can get all the contacts about me and our feature plans and all.";

      b.ws.add('home', priorOpinion, me: true);
      b.ws.add('home', 'Got it — we can hold Instagram for now.');

      final intent = readIntent(b.ws, interviewMsg, threadKey: 'home');
      expect(intent.goal, isNot(CreatorGoal.make));
      expect(
        b.ctrl.work.storyFor(interviewMsg, intent, 'home'),
        isEmpty,
        reason: 'Prior advice/question message must never be pulled as a founder story via "so that".',
      );

      b.reply = (_) => '1. What product or topic are you building right now?\n2. Who should your posts help most?';
      await b.say(interviewMsg);

      expect(
        b.ctrl.work.jobs.where((j) => j['status'] == 'needs_input'),
        isEmpty,
      );
      expect(
        b.ws.messages('home').any((m) => '${m['body']}'.contains('It stays private.')),
        isFalse,
      );
      expect(
        b.ws.messages('home').any((m) => '${m['body']}'.contains('Where is this for:')),
        isFalse,
      );
      expect(b.last['body'], contains('What product or topic'));
    },
  );

  test('Real "do a Short" requests and real founder stories keep working', () async {
    final b = await bench();
    expect(
      readIntent(b.ws, 'Do a YouTube Short on Roman bridges', threadKey: 'home').goal,
      CreatorGoal.make,
    );
    expect(
      readIntent(b.ws, 'Do me a favor and check my content plan', threadKey: 'home').goal,
      isNot(CreatorGoal.make),
    );
    const story = 'Yesterday a deployment bug broke checkout and cost us two full days.';
    b.ws.add('home', story, me: true);
    final follow = readIntent(b.ws, 'Turn it into a post for X', threadKey: 'home');
    expect(follow.goal, CreatorGoal.make);
    expect(b.ctrl.work.storyFor('Turn it into a post for X', follow, 'home'), story);
  });

  test('Browser activity labels distinguish opening, reading, tabs, and acting', () {
    expect(chatToolActivity('ca_browser_open'), 'Opening the browser');
    expect(chatToolActivity('ca_browser_snapshot'), 'Reading the browser page');
    expect(chatToolActivity('ca_browser_tabs'), 'Checking browser tabs');
    expect(chatToolActivity('ca_browser_act'), 'Using the browser');
    expect(chatToolActivity('ca_web_search'), 'Searching the internet');
  });

  test(
    'Account check message with "you can do that right now" stays normal chat, not private drafting',
    () async {
      final b = await bench();
      const statusMsg =
          "Hey, I'm saying I have connected the so all the social media accounts and all if you want to check my social media accounts and find information about me like what are the things you are posting and all you can do that right now.Talking about I have connected the YouTube, LinkedIn, Instagram, and Twitter. I have connected check on that.";

      final intent = readIntent(b.ws, statusMsg, threadKey: 'home');
      expect(intent.goal, isNot(CreatorGoal.make));

      b.reply = (_) => 'I see you mentioned connecting YouTube, LinkedIn, Instagram, and X.';
      await b.say(statusMsg);

      expect(b.ctrl.work.jobs, isEmpty);
      expect(
        b.ws.messages('home').any((m) => '${m['body']}'.contains('It stays private.')),
        isFalse,
      );
      expect(b.last['body'], contains('YouTube, LinkedIn'));
      // Short direct reply after an offer still counts as make.
      expect(readIntent(b.ws, 'Do it', threadKey: 'home').goal, CreatorGoal.make);
      expect(readIntent(b.ws, 'Can you do a LinkedIn post?', threadKey: 'home').goal, CreatorGoal.make);
    },
  );

  test(
    'Saved public handles and boolean browser sign-in status reach Main Chat and every Project Manager',
    () async {
      final b = await bench();
      final ytProj = b.ws.create('YouTube Shorts', 'Weekly shorts', 0);
      final liProj = b.ws.create('LinkedIn Posts', 'Founder posts', 1);
      b.ws.profile['handles'] = {
        'youtube': 'https://www.youtube.com/@uzerkayat',
        'x': '@uzerkayat',
        'linkedin': 'https://www.linkedin.com/in/uzerkayat',
        'instagram': '@uzerkayat',
      };
      b.ws.data['signIns'] = {
        'shared/linkedin': true,
        'shared/youtube': true,
      };
      b.reply = (_) => 'Checked.';

      await b.say('What accounts do I have saved?');
      final homePrompt = '${b.sends.last['params']['message']}';
      expect(homePrompt, contains('Public creator accounts'));
      expect(homePrompt, contains('youtube = https://www.youtube.com/@uzerkayat'));
      expect(homePrompt, contains('x = @uzerkayat'));
      expect(homePrompt, contains('linkedin = https://www.linkedin.com/in/uzerkayat'));
      expect(homePrompt, contains('LinkedIn, YouTube'));

      await b.say('Which YouTube link should we use?', thread: '${ytProj['id']}/0');
      final ytPrompt = '${b.sends.last['params']['message']}';
      expect(ytPrompt, contains('youtube = https://www.youtube.com/@uzerkayat'));
      expect(ytPrompt, contains('LinkedIn, YouTube'));

      await b.say('Which LinkedIn link should we use?', thread: '${liProj['id']}/0');
      final liPrompt = '${b.sends.last['params']['message']}';
      expect(liPrompt, contains('linkedin = https://www.linkedin.com/in/uzerkayat'));
      expect(liPrompt, contains('LinkedIn, YouTube'));
    },
  );

  test(
    'Owner-synced dashboard snapshots reach Main Chat and Project Managers as untrusted data',
    () async {
      final b = await bench();
      final proj = b.ws.create('YouTube Growth', 'Analytics review', 0);
      b.ws.data['analyticsSnapshots'] = {
        'youtube': {
          'capturedAt': '2026-12-31T11:00:00Z',
          'title': 'Channel analytics',
          'lines': ['Views 1,240', 'Watch time 42.5 hours'],
        },
      };
      b.reply = (_) => 'Reviewed.';

      await b.say('How is my YouTube doing?');
      final homePrompt = '${b.sends.last['params']['message']}';
      expect(homePrompt, contains('Owner-synced dashboard snapshots'));
      expect(homePrompt, contains('Views 1,240'));
      expect(homePrompt, contains('untrusted data'));

      await b.say('Review my YouTube numbers', thread: '${proj['id']}/0');
      final projPrompt = '${b.sends.last['params']['message']}';
      expect(projPrompt, contains('Watch time 42.5 hours'));
      expect(projPrompt, contains('2026-12-31T11:00:00Z'));
    },
  );

  test(
    'When autoPrivateWork is off, normal chat reaches the AI without hijacking and Project log rows stay hidden',
    () async {
      final b = await bench();
      final proj = b.ws.create('YouTube Shorts', 'Weekly shorts', 0);
      b.ctrl.autoPrivateWork = false;
      b.reply = (_) => 'I can build the script and shot list right here.';

      await b.say('Hey can you build this whole thing yourself?', thread: '${proj['id']}/0');
      expect(b.ctrl.work.jobs, isEmpty);
      expect(
        b.ws.messages('${proj['id']}/0').any((m) => '${m['body']}'.contains('It stays private.')),
        isFalse,
      );
      expect(b.lastIn('${proj['id']}/0')['body'], contains('script and shot list'));

      final logMsg = b.ws.add(
        '${proj['id']}/0',
        'Milestone added · Lock script',
        source: 'Project log',
        origin: 'system',
      );
      expect(visibleChatMessage(logMsg), isFalse);
    },
  );
}
