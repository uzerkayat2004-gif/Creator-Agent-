import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/account_broker.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:creator_agent/engine/project_brief.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';

const _ideas = 'Here is what I found:\n'
    '1. The five-minute landing page - https://example.org/a\n'
    '2. Turning support emails into a feature - https://example.org/b\n'
    '3. Pricing page before and after - https://example.org/c\n'
    'Which one should we begin with?';

/// The project exit scenario and its neighbours, by ordinary messages only.
void main() {
  Future<Bench> talked() async {
    final b = await bench()..acceptWork();
    b.kit.answers['web_search'] = (_) => {'ok': true, 'results': [{'title': 'Demo Reels for founders', 'url': 'https://example.org/a', 'snippet': 'founders demos instagram'}]};
    b.reply = (_) => 'Sounds workable.';
    await b.say('I keep thinking about posting demos on Instagram twice a week, aimed at beginner founders.');
    await b.say('Keep it calm and practical. No talking heads and no hype. The goal is to get newsletter signups.');
    await b.say('My cofounder Hartwell might leave next month. Keep that between us.');
    b.asks = (_) => [('ca_web_search', {'query': 'instagram demos founders'})];
    b.reply = (_) => _ideas;
    await b.say('Could you look into which demo Reels are working for founders right now?');
    b.asks = (_) => const [];
    b.reply = (_) => 'Good choice.';
    expect(b.ws.projects, isEmpty, reason: 'talking and research create nothing');
    await b.say('I like the support emails one.');
    expect(b.ws.projects, isEmpty);
    return b;
  }

  test('exit scenario: one Reels project with the agreed brief and no private fact', () async {
    final b = await talked();
    final modelTurns = b.sends.length;
    await b.say('Okay, set this up.', id: 'setup-1');
    await b.say('Okay, set this up.', id: 'setup-1');
    expect(b.sends, hasLength(modelTurns), reason: 'setting up needs no model');
    final p = b.ws.projects.single;
    final brief = ProjectBrief.of(p);
    expect(kinds[p['kind'] as int], 'Reels / TikTok');
    expect(brief['platform'], 'Instagram');
    expect(brief['format'], contains('Reels'));
    expect(brief['audience'], contains('beginner founders'));
    expect(brief['cadence'], contains('twice a week'));
    expect(brief['voice'], contains('calm and practical'));
    expect(brief['goal'], contains('newsletter signups'));
    expect(brief['exclusions'], allOf(contains('talking heads'), contains('hype')));
    expect(brief['concept'], 'Turning support emails into a feature');
    expect(brief['candidates'], contains('landing page'));
    expect(brief['sources'], contains('https://example.org/b'));
    expect(brief['account'], 'Not chosen yet');
    expect(brief['open'], contains('account'));
    expect('${b.ws.projects}${b.ws.messages('${p['id']}/0')}', isNot(contains('Hartwell')));
    expect('$p', isNot(contains('cofounder')));
    expect(b.ws.rows('monitors'), isEmpty, reason: 'no watch without permission');
    expect(b.ws.itemsForWorkspace('${p['id']}'), isEmpty);
    expect(b.started, isEmpty);
    expect(b.last['body'], isNot(contains('ca_')));
  });

  test('after a restart: the first one, another one and a revision stay apart', () async {
    final b = await talked();
    await b.say('Okay, set this up.');
    await b.restart();
    b.acceptWork();
    final pid = '${b.ws.projects.single['id']}';
    final turns = b.sends.length;
    await b.say('Make the first one', id: 'make-1');
    await b.say('Make the first one', id: 'make-1');
    expect(b.started, hasLength(1), reason: 'a repeated delivery starts nothing');
    final first = b.ws.contentItem(b.started.single.itemId!)!;
    expect(first.title, 'Turning support emails into a feature');
    expect(b.started.single.projectId, pid);
    await b.say('Make another one', thread: '$pid/0');
    final second = b.ws.contentItem(b.started.last.itemId!)!;
    expect(second.id, isNot(first.id));
    expect(second.title, isNot(first.title));
    await b.say('Revise the first', thread: '$pid/0');
    expect(b.started.last.goal, 'revise');
    expect(b.started.last.itemId, first.id);
    expect(b.ws.itemsForWorkspace(pid), hasLength(2));
    expect(b.sends, hasLength(turns), reason: 'no onboarding questions in between');
    expect(b.ws.projects, hasLength(1));
  });

  test('a second project keeps its own style, and channels do not cross', () async {
    final b = await talked();
    await b.say('Okay, set this up.');
    final one = b.ws.projects.single;
    b.reply = (_) => 'Nice.';
    await b.say('Different thing: LinkedIn posts about hiring for agency owners, once a week. The tone should be blunt and funny.');
    await b.say('Set up a project for that');
    expect(b.ws.projects, hasLength(2));
    final two = b.ws.projects.firstWhere((p) => p['id'] != one['id']);
    final first = ProjectBrief.of(one), other = ProjectBrief.of(two);
    expect(other['platform'], 'LinkedIn');
    expect(other['voice'], contains('blunt'));
    expect(other['voice'], isNot(contains('calm')));
    expect(other['audience'], contains('agency owners'));
    expect(other.text, isNot(contains('talking heads')));
    expect(other.text, isNot(contains('support emails')));
    expect(first.text, isNot(contains('blunt')));

    final broker = b.ctrl.bridge!.accountBroker!;
    for (final (p, channel) in [(one, 'YouTube'), (two, 'LinkedIn')]) {
      await b.say('Allow local metrics for $channel', thread: '${p['id']}/0');
    }
    AccountGrant? see(Data p, String provider) => broker.authorize(
      identity: IdentityKind.platformConnection,
      actor: AccountActor.workspaceManager,
      requestDeviceId: broker.deviceId,
      workspaceId: '${p['id']}',
      provider: provider,
      operation: AccountOperation.analytics,
    );
    expect(see(one, 'youtube'), isNotNull);
    expect(see(two, 'linkedin'), isNotNull);
    expect(see(one, 'linkedin'), isNull);
    expect(see(two, 'youtube'), isNull);
  });

  test('an account is attached only when named, never the first one', () async {
    final b = await bench()..acceptWork();
    b.ws.rows('accounts')
      ..add({'id': 'acc-1', 'provider': 'instagram', 'handle': '@first_studio', 'status': 'connected'})
      ..add({'id': 'acc-2', 'provider': 'instagram', 'handle': '@second_studio', 'status': 'connected'});
    await b.say('Set up a project for Instagram Reels about pottery for beginners');
    expect(b.ws.projects.single['accountRef'], isNull);
    await b.say('Set up a project for Instagram Reels about glazing for hobbyists on @second_studio');
    expect(b.ws.projects.first['accountRef'], 'acc-2');
  });

  group('kinds', () {
    for (final (text, kind) in [
      ('Set up a project for Instagram Reels about pottery for beginners', 'Reels / TikTok'),
      ('spin up a workspace for tiktoks about street food, for students', 'Reels / TikTok'),
      ('Create a project for long YouTube videos about castles for history buffs', 'Long video'),
      ('Start a series of YouTube Shorts about castles for history buffs', 'YouTube Short'),
    ]) {
      test('$kind · $text', () async {
        final b = await bench();
        await b.say(text);
        expect(kinds[b.ws.projects.single['kind'] as int], kind);
        if (kind == 'Long video') expect(b.last['body'], contains('outside this app'));
      });
    }
  });

  group('no project and no work from', () {
    for (final text in [
      "I might set something up one day, don't make it yet",
      'Would it be smart to have a separate project for Reels?',
      'We launched at midnight and the servers fell over. I am just venting.',
      'What would a good Short about bridges look like?',
      'The Reels idea is good but hold off on producing anything',
      'dear diary, the demo flopped and I made a mess of it',
    ]) {
      test(text, () async {
        final b = await bench()..acceptWork();
        b.kit.answers['web_search'] = (_) => {'ok': true, 'results': const []};
        b.asks = (_) => [('ca_create_project', {'name': 'Surprise', 'goal': 'x'})];
        await b.say(text);
        expect(b.ws.projects, isEmpty);
        expect(b.started, isEmpty);
      });
    }
  });

  test('a clear request starts work instead of only saving an item', () async {
    final b = await bench()..acceptWork();
    final p = b.ws.create('History', 'Platform: YouTube\nFormat: Short vertical video', 0);
    final key = '${p['id']}/0';
    for (final text in ['Make a 30-second Short about Roman bridges', 'could you knock together a video on Viking ships?', 'pls creat a short about Incan rope bridges and post it to youtube']) {
      final before = b.started.length;
      await b.say(text, thread: key);
      expect(b.started.length, before + 1, reason: text);
      expect(b.lastIn(key)['body'], contains('stays private'));
    }
    expect(b.lastIn(key)['body'], contains('Nothing is posted'));
    expect(b.ws.approvals, isEmpty);
    expect(b.ws.contentItem(b.started.first.itemId!)!.targetDurationSec, 30);
  });

  test('a similar item asks once, then does what was chosen', () async {
    final b = await bench()..acceptWork();
    final p = b.ws.create('History', '', 0);
    final key = '${p['id']}/0';
    await b.say('Make a video about Roman bridges', thread: key);
    await b.say('Make a video about Roman bridges', thread: key);
    expect(b.started, hasLength(1));
    expect(b.lastIn(key)['body'], contains('revise it, or make a new one'));
    await b.say('a new one', thread: key);
    expect(b.started, hasLength(2));
    expect(b.started.last.itemId, isNot(b.started.first.itemId));
  });

  test('home-only work starts without choosing a project', () async {
    final b = await bench()..acceptWork();
    b.ws.create('Unrelated', 'Cooking', 0);
    await b.say('Write a LinkedIn post about our first hire');
    expect(b.started.single.projectId, isNull);
    expect(b.started.single.itemId, isNull);
  });

  test('the working brief is used: one question when rules conflict, then the work', () async {
    final b = await bench()..acceptWork();
    b.ctrl.resolveBrief = (ws, text, intent, {projectId, accountId, now}) => const WorkingBrief(explanation: 'Text only, as you asked for founder setbacks.', question: 'Text only or a clip this time?');
    await b.say('Write a LinkedIn post about our first hire');
    expect(b.started, isEmpty);
    expect(b.last['body'], 'Text only or a clip this time?');
    await b.say('text only');
    expect(b.started.single.text, contains('text only'));
    expect(b.last['body'], contains('Text only, as you asked'));
  });

  test('a standing rule may start private work from a story; without one it does not', () async {
    final b = await bench()..acceptWork();
    var allowed = false;
    b.ctrl.resolveBrief = (ws, text, intent, {projectId, accountId, now}) => WorkingBrief(startsWithoutAsking: allowed);
    const story = 'We lost a big customer today because the export broke again.';
    await b.say(story);
    expect(b.started, isEmpty);
    allowed = true;
    await b.say(story);
    expect(b.started, hasLength(1));
    await b.say('$story Just venting though, keep it private.');
    expect(b.started, hasLength(1));
  });

  test('a corrected brief applies to later work and keeps its history', () async {
    final b = await bench();
    await b.say('Set up a project for Instagram Reels about pottery for beginners');
    final p = b.ws.projects.single;
    await b.say('Change the audience to returning hobby potters', thread: '${p['id']}/0');
    expect(ProjectBrief.of(p)['audience'], 'returning hobby potters');
    expect(ProjectBrief.of(p)['platform'], 'Instagram');
    expect('${(p['briefHistory'] as List).single}', contains('beginners'));
    b.reply = (_) => 'ok';
    await b.say('What tone suits them?', thread: '${p['id']}/0');
    expect('${b.sends.last['params']['message']}', contains('returning hobby potters'));
  });

  test('a job that cannot begin says why once', () async {
    final b = await bench();
    b.ctrl.startPrivateWork = ({required text, required intent, required brief, required threadKey, required requestId, projectId}) async => {'status': 'needs_input', 'reason': 'Add the product recording first.'};
    await b.say('Write a LinkedIn post about our first hire');
    expect(b.last['body'], 'Add the product recording first.');
    expect(b.ctrl.localRoute('Write a LinkedIn post about our first hire', 'home', null), 'here');
  });
}
