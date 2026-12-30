import 'dart:async';
import 'dart:io';

import 'package:creator_agent/data/founder_checkin.dart';
import 'package:creator_agent/data/memory_brief.dart';
import 'package:creator_agent/data/memory_meaning.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:creator_agent/platform/voice_call.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;

import 'fake_engine.dart';

class _Search extends CreatorToolkit {
  _Search(String dir) : super(dataDir: dir);
  final asked = <String>[];
  @override
  Future<Map<String, dynamic>> invoke(String action, Map<String, dynamic> args, {String? projectId, Duration? timeout, bool Function()? stop}) async {
    asked.add('$action ${args['query']} $projectId');
    return {'ok': true, 'videos': [{'id': 'abcdefghij1', 'title': 'Setup in three steps', 'url': 'https://www.youtube.com/watch?v=abcdefghij1'}]};
  }
}

/// Learning, memory controls and the founder check-in through the real
/// controller and database file. The AI is a stand-in that answers "Done."
void main() {
  late Directory dir;
  late Workspace ws;
  late AgentController bot;
  late FakeLink link;
  late DateTime at;
  late _Search search;
  Future<void> Function()? duringReply;
  final mon = DateTime(2026, 6, 8);

  Future<void> open() async {
    ws = Workspace.disk(dir.path);
    ws.data['activeOpenClawModel'] = 'antigravity-cli/example';
    ws.chatMode = chatModeDirect;
    link = FakeLink();
    final engine = FakeEngine(link);
    bot = AgentController(workspace: ws, dataDir: dir.path, engine: engine, toolkit: search = _Search(dir.path), autoStart: false)..timeNow = () => at;
    link.onFrame = (f) {
      if (f['method'] != 'chat.send') return;
      link.push({'type': 'res', 'id': f['id'], 'ok': true, 'payload': {'runId': 'run-${f['id']}', 'status': 'started'}});
      Timer(const Duration(milliseconds: 2), () async {
        await duringReply?.call();
        link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': 'run-${f['id']}',
          'sessionKey': f['params']['sessionKey'],
          'seq': 1,
          'state': 'final',
          'message': {'role': 'assistant', 'content': [{'type': 'text', 'text': 'Done.'}]},
        },
      });
      });
    };
    await engine.connect();
  }

  void close() {
    ws.save();
    bot.dispose();
    ws.dispose();
  }

  Future<void> reopen() async {
    close();
    await open();
  }

  setUp(() async {
    at = mon.add(const Duration(hours: 10));
    dir = (Directory('build')..createSync()).createTempSync('routes-');
    await open();
    ws.data['offerDailyBrief'] = false;
    ws.data['localAlerts'] = false;
  });
  tearDown(() {
    close();
    dir.deleteSync(recursive: true);
  });

  Future<SendResult> tell(String text, {bool forceAi = true, bool pair = false, String key = 'home'}) async {
    at = at.add(const Duration(minutes: 1));
    final before = ws.messages(key).length;
    final r = await bot.sendMessage(rawText: text, threadKey: key, forceAi: forceAi, isPairDraft: pair, deviceOnly: true);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    for (final m in ws.messages(key).skip(before)) {
      m['at'] = at.toIso8601String();
    }
    return r;
  }

  String said() => '${ws.messages('home').last['body']}';
  WorkingBrief brief(String text) => resolveBrief(ws, text, const CreatorIntent(goal: CreatorGoal.make), now: at);
  const fresh = 'The launch ate my weekend because the signup emails never arrived. Turn it into content.';

  Future<void> learnThree() async {
    for (final s in const [
      'Our release broke and I lost two days to a build error. Make a faceless video for X and LinkedIn.',
      'Payments stopped working and we lost Tuesday restoring invoices. Make a faceless video for X and LinkedIn.',
      'A supplier contract fell through and I had to rebuild the pricing page alone. Make a faceless video for X and LinkedIn.',
    ]) {
      await tell(s);
      at = at.add(const Duration(days: 3));
    }
  }

  group('Every route learns the same way', () {
    const long = 'Our release broke on Friday and I spent two days hunting a build error in a config file. '
        'The tests skipped that folder, so nobody had noticed it for weeks and we only saw it when a build stopped. '
        'I felt stupid, the team laughed, and we wrote a check for next time that took ten minutes in the end. '
        'Does anyone care about this? I read https://example.com/make-a-carousel about it and it was fine. '
        'Can we make this into a faceless video for LinkedIn?';

    test('an AI reply: a long story ending in a question, with a link', () async {
      expect(long.length, greaterThan(380));
      await tell(long);
      final picks = ws.creatorChoices.single['picks'].toString();
      expect(picks, allOf(contains('short_video'), contains('faceless'), contains('linkedin'), isNot(contains('carousel'))));
    });
    test('a draft pair', () async {
      await tell('Story:\nOur release broke and I lost two days to a build error.\n\nLesson:\nI never want hashtags.\n\nWrite genuinely distinct X (<=280 chars) and LinkedIn drafts using only these facts.', pair: true);
      expect(ws.creatorStories, hasLength(1));
      expect('${ws.memoryItems.map((m) => m['text'])}', contains('hashtags'));
    });
    test('a message answered on this device', () async {
      final r = await tell('/task Check the footage. Always use plain captions in my videos.', forceAi: false);
      expect(r.outcome, SendOutcome.handledLocally, reason: r.message);
      expect(link.sent.where((f) => f['method'] == 'chat.send'), isEmpty);
      expect('${ws.memoryItems.map((m) => m['text'])}', contains('plain captions'));
    });
    test('a finished call transcript', () async {
      await CallManager.ask(ctrl: bot, thread: 'home', project: null, role: 0, request: long);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect('${ws.creatorChoices.single['picks']}', contains('faceless'));
    });
    test('the owner keeps, edits and exports a draft', () {
      final p = ws.saveDrafts(
        source: 'Our release broke and I lost two days to a build error.',
        drafts: {'LinkedIn': 'We lost two days to a build error. #startup #buildinpublic 🚀'},
        origin: 'creator-manager',
        key: 'home',
      );
      expect(ws.creatorChoices, isEmpty, reason: 'What an agent writes is not a choice');
      ws.editDraft(p, 'LinkedIn', 'We lost two days to a build error.');
      ws.reviewDraft(p, 'LinkedIn', keep: true);
      ws.exportDrafts(p, '${dir.path}/out');
      expect('${ws.creatorChoices}', allOf(contains('hashtags'), contains('emoji'), contains('approved'), contains('exported')));
      expect({for (final c in ws.creatorChoices) c['storyId']}, hasLength(1), reason: 'One story, however often it is touched');
      expect(ws.memoryItems.where((m) => m['inferred'] == true), isEmpty);
    });
  });

  test('other voices, links and questions are not preferences', () async {
    for (final s in const [
      'My cofounder said "always use carousels for everything".',
      'A viewer commented: please always make long videos.',
      'Do people prefer carousels?',
      'https://example.com/always-use-carousels',
      'Always use carousels, off the record.',
    ]) {
      final m = ws.add('home', s, me: true, origin: 'openclaw', state: 'sent');
      ws.learnFromTurn('home', m);
    }
    expect(ws.memoryItems.where((m) => m['status'] == 'active' && ws.choicesOf(m).isNotEmpty), isEmpty);
    expect(ws.creatorChoices, isEmpty);
  });

  test('wording not used while building: setbacks are recognized, look-alikes are not', () {
    for (final s in const [
      'Our database melted and I spent my birthday restoring it.',
      'I had to throw away a month of work after the partner pulled out.',
      'The demo died in front of investors and I went home early.',
      'A typo in one setting took our shop offline all morning.',
      'We missed the deadline because the supplier forgot our order.',
    ]) {
      expect(storyClassOf(s), 'founder_setback', reason: s);
    }
    for (final s in const [
      'Roman bridges survived floods for two days in 109 AD.',
      'The empire lost its bridges after a siege.',
      'I had soup for lunch and it was fine.',
      'What failed launches teach us about history?',
    ]) {
      expect(storyClassOf(s), isNot('founder_setback'), reason: s);
    }
  });

  test('a story whose kind is unclear gets the pattern as a suggestion only', () async {
    await learnThree();
    await tell('Whenever I share a founder setback here, prepare my usual private package.');
    const unclear = 'The printer sent us 400 boxes with the old logo. Turn it into content.';
    final b = brief(unclear);
    expect(b.choices, isEmpty);
    expect(b.startsWithoutAsking, isFalse);
    expect(b.suggestions.map((c) => c.value), contains('short_video'));
    final sent = briefContext(ws, 'home', unclear);
    expect(sent, allOf(contains('founder setbacks'), contains('only if this story is clearly the same kind')));
    expect(brief('Roman bridges survived floods for two thousand years. Turn it into content.').suggestions, isEmpty);
  });

  test('earlier chats are read once, can be refused, and skip hidden ones', () async {
    void old(String s, int d, {bool hidden = false}) => ws.add('home', s, me: true, origin: 'openclaw', state: 'sent')
      ..['at'] = DateTime(2026, 1, d).toIso8601String()
      ..['learnChecked'] = true
      ..addAll({if (hidden) 'hidden': true});
    old('Our release broke and I lost two days to a build error. Make a faceless video for X.', 1);
    old('Payments stopped working and we lost Tuesday restoring invoices. Make a faceless video for X.', 2);
    ws.data.remove('earlierLearned');
    ws.data['learnFromEarlier'] = false;
    expect(ws.learnFromHistory(), 0);
    ws.data['learnFromEarlier'] = true;
    ws.learnFromHistory();
    expect(ws.creatorChoices, hasLength(2));
    await reopen();
    expect(ws.learnFromHistory(), 0);
    expect(ws.creatorChoices, hasLength(2));
    expect(link.sent.where((f) => f['method'] == 'chat.send'), isEmpty);
  });

  test('the brief reaches the AI request without the old stories', () async {
    await learnThree();
    await reopen();
    ws.data['activeOpenClawModel'] = 'antigravity-cli/another';
    at = at.add(const Duration(days: 30));
    await tell(fresh);
    final sent = '${link.sent.lastWhere((f) => f['method'] == 'chat.send')['params']['message']}';
    expect(sent, contains('How the creator wants this kind of work made'));
    expect(sent, contains('never permission to publish'));
    await tell('Why did you choose this?');
    expect(said(), contains('3 separate founder setbacks'));
    ws.data['chatRecall'] = false;
    await tell('Our API key expired and I lost an evening. Turn it into content.');
    expect('${link.sent.lastWhere((f) => f['method'] == 'chat.send')['params']['message']}', isNot(contains('How the creator wants')));
  });

  test('the model reads the story in the same reply, tied to that message', () async {
    await learnThree();
    const text = 'El mensajero perdió nuestras muestras antes de la feria y tuvimos que improvisar. Convierte esto en contenido.';
    Map<String, dynamic>? got;
    duringReply = () async => got = await bot.bridge!.dispatch('ca_memory_save', {'reading': {'kind': 'founder_setback'}}, {'sessionKey': ws.sessionKeyFor('home'), 'agentId': 'creator-manager'});
    await tell(text);
    duringReply = null;
    final sent = link.sent.where((f) => f['method'] == 'chat.send').toList();
    expect(sent, hasLength(4), reason: 'No extra request');
    expect('${sent.last['params']['message']}', contains('founder_setback'));
    expect(got!['reading']['used'], isTrue, reason: '$got');
    expect('${got!['theirUsualWay']}', contains('faceless'));
    final m = ws.messages('home').lastWhere((m) => m['body'] == text);
    expect(ws.storyOfMessage('${m['id']}')!['class'], 'founder_setback');
    expect(brief(text).valuesOf('presence'), ['faceless']);
    // Between replies there is no message to read.
    final late = await bot.bridge!.dispatch('ca_memory_save', {'reading': {'kind': 'founder_win'}}, {'sessionKey': ws.sessionKeyFor('home'), 'agentId': 'creator-manager'});
    expect(late['reading']['used'], isFalse);
    expect(ws.approvals, isEmpty);
  });

  test('memory controls in ordinary words', () async {
    await learnThree();
    final asks = link.sent.where((f) => f['method'] == 'chat.send').length;
    await tell('What have you learned about my style?');
    expect(said(), contains('worked out from 3 stories'));
    await tell('Pause my faceless preference');
    expect(brief(fresh).valuesOf('presence'), isEmpty);
    await tell('Resume the faceless preference');
    expect(brief(fresh).valuesOf('presence'), ['faceless']);
    await tell('Explain the faceless preference');
    expect(said(), contains('3 separate'));
    await tell('Confirm the faceless preference');
    expect(brief(fresh).choices.firstWhere((c) => c.dimension == 'presence').source, ChoiceSource.explicitRule);
    await tell('Limit the faceless rule to @founder');
    expect(brief(fresh).valuesOf('presence'), isEmpty);
    expect(resolveBrief(ws, fresh, const CreatorIntent(goal: CreatorGoal.make), accountId: '@founder', now: at).valuesOf('presence'), ['faceless']);
    await tell('Forget the short video preference');
    await reopen();
    expect(brief(fresh).valuesOf('format'), isEmpty);
    await tell('Forget the podcast preference');
    expect(said(), contains('no saved preference'));
    await tell('Stop learning from my choices');
    expect(ws.learnEnabled, isFalse);
    expect(ws.recallEnabled, isTrue);
    await tell('Turn off memory');
    expect(ws.recallEnabled, isFalse);
    expect(link.sent.where((f) => f['method'] == 'chat.send'), isEmpty, reason: 'No AI is needed after the reopen');
    expect(asks, 3);
  });

  group('Founder check-in', () {
    Future<void> check(DateTime t) async {
      at = t;
      await bot.runChecks(t);
    }

    int asked() => ws.messages('home').where((m) => '${m['body']}'.contains('Say skip or pause')).length;
    DateTime day(int d, int h, [int m = 1]) => DateTime(2026, 6, 8 + d, h, m);

    test('off until chosen; own time, once a day, survives a reopen', () async {
      await check(day(0, 18));
      expect(asked(), 0);
      ws.setCheckIn(on: true, time: 11 * 60 + 30);
      await check(day(1, 11, 0));
      expect(asked(), 0);
      await check(day(1, 11, 31));
      await check(day(1, 15));
      await reopen();
      await check(day(1, 20));
      expect(asked(), 1);
    });
    test('skip, pause and resume by chat', () async {
      ws.setCheckIn(on: true);
      await check(day(0, 17));
      await tell('skip');
      expect(said(), startsWith('Skipped'));
      await tell('Our app broke and I lost a day.');
      await check(day(1, 17));
      expect(asked(), 1);
      await check(day(2, 17));
      expect(asked(), 2);
      await tell('pause');
      await check(day(3, 17));
      expect(asked(), 2);
      await tell('Resume the check-in at 18:30');
      expect(ws.checkInTime, 18 * 60 + 30);
      await check(day(4, 18, 0));
      expect(asked(), 2);
      await check(day(4, 18, 31));
      expect(asked(), 3);
      await tell('Turn off the check-in');
      await check(day(5, 19));
      expect(asked(), 3);
    });
    test('quiet hours, frequency and unanswered questions', () async {
      ws.setCheckIn(on: true, every: 3);
      ws.data['quietHoursStart'] = 16 * 60;
      ws.data['quietHoursEnd'] = 19 * 60;
      await check(day(0, 17));
      expect(asked(), 0);
      await check(day(0, 19));
      expect(asked(), 1);
      await tell('Our app broke and I lost a day.');
      await check(day(1, 19));
      await check(day(2, 19));
      expect(asked(), 1);
      await check(day(3, 19));
      expect(asked(), 2);
      ws.setCheckIn(every: 1);
      await check(day(4, 19));
      expect(asked(), 2, reason: 'The last question has no answer yet');
    });
    test('a full desk is left alone', () async {
      ws.setCheckIn(on: true);
      for (var i = 0; i < 5; i++) {
        ws.approvals.add({'id': 'a$i', 'status': 'pending'});
      }
      await check(day(0, 17));
      expect(asked(), 0);
    });
    test('silence drafts only a cleared story, only with the rule, never twice', () async {
      ws.captureStory(story: 'I quietly lost our biggest customer.');
      ws.setCheckIn(on: true);
      await check(day(0, 17));
      await check(day(0, 20));
      expect(ws.rows('posts'), isEmpty);
      ws.setCheckIn(draftWhenQuiet: true);
      await tell('Our app broke and I lost a day.');
      await check(day(1, 17));
      await check(day(1, 20));
      expect(ws.rows('posts'), isEmpty, reason: 'A private story is not used');
      await tell('Hello');
      ws.captureStory(story: 'I cut setup from eight steps to three.', privacy: 'public');
      ws.captures.first['createdAt'] = day(1, 21).toIso8601String();
      await check(day(2, 17));
      await check(day(2, 18));
      expect(ws.rows('posts'), isEmpty, reason: 'There is still time to answer');
      await check(day(2, 20));
      expect(ws.rows('posts').single['X'], ['I cut setup from eight steps to three.']);
      await tell('Hello again');
      await check(day(3, 17));
      await check(day(3, 20));
      expect(ws.rows('posts'), hasLength(1));
      expect(ws.approvals, isEmpty);
      expect(ws.rows('releaseIntents'), isEmpty);
    });
    test('silence looks up one allowed topic for free, privately and once', () async {
      final p = ws.create('Setup stories', 'Short product stories', 0);
      ws.setResearcherEnabled(p, true);
      ws.setCheckIn(on: true);
      await check(day(0, 17));
      await check(day(0, 20));
      expect(search.asked, isEmpty, reason: 'Not allowed yet');
      await tell('Hello');
      bot.setCheckInResearch(projectId: '${p['id']}', topic: 'faster product setup');
      await check(day(1, 12));
      expect(search.asked, isEmpty, reason: 'It never runs on its own');
      await check(day(1, 17));
      await check(day(1, 18));
      expect(search.asked, isEmpty, reason: 'There is still time to answer');
      await check(day(1, 20));
      await check(day(1, 21));
      expect(search.asked, ['youtube_search faster product setup ${p['id']}']);
      expect(ws.checkInResearch!['newResultCount'], 1);
      expect(ws.rows('posts'), isEmpty, reason: 'Drafting has its own switch');
      expect(ws.approvals, isEmpty);
      await tell('Hello again');
      await check(day(2, 17));
      await tell('Nothing today');
      await check(day(2, 20));
      expect(search.asked, hasLength(1), reason: 'An answer means no search');
      await reopen();
      expect(ws.checkInResearch, isNotNull);
      bot.setCheckInResearch();
      await check(day(3, 17));
      await check(day(3, 20));
      expect(search.asked, isEmpty);
      expect(() => bot.setCheckInResearch(projectId: 'none', topic: 'x'), throwsFormatException);
    });
    test('skip this week', () async {
      ws.setCheckIn(on: true);
      await check(day(0, 17));
      await tell('Skip this week');
      expect(said(), contains('Skipped for this week'));
      await tell('Our app broke and I lost a day.');
      for (var d = 1; d < 7; d++) {
        await check(day(d, 17));
      }
      expect(asked(), 1);
      await check(day(7, 17));
      expect(asked(), 2);
    });
  });
}
