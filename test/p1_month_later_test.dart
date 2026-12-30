import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/memory_brief.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:flutter_test/flutter_test.dart';

/// The month-later table of checkpoint 2A, on a real database file that is
/// closed and opened again, with every date supplied by the test.
void main() {
  late Directory dir;
  late Workspace ws;
  final start = DateTime(2026, 3, 2, 10);
  DateTime onDay(int n) => start.add(Duration(days: n - 1));

  void say(String text, DateTime at, {String key = 'home', String? messageId}) {
    ws.readClock = () => at;
    final m = ws.add(key, text, me: true, origin: 'openclaw', state: 'sent', clientMessageId: messageId)..['at'] = at.toIso8601String();
    ws.learnFromTurn(key, m);
  }

  void reopen() {
    ws.save();
    ws.dispose();
    ws = Workspace.disk(dir.path);
  }

  WorkingBrief brief(String text, {DateTime? at, CreatorGoal goal = CreatorGoal.make, String? project, String? account, bool private = false}) =>
      resolveBrief(ws, text, CreatorIntent(goal: goal, private: private), projectId: project, accountId: account, now: at ?? onDay(39));

  const first = 'So here is what happened. Our release broke on Friday and I spent two days hunting a build error that Acme Corp reported. '
      'The fix was one missing line in a config file and nobody had noticed it because the tests skipped that folder entirely. '
      'I felt stupid but the team laughed about it and we wrote a check for next time, which took ten minutes in the end. '
      'Do you think anyone cares about this stuff? I read https://example.com/build-tips about it. '
      'Anyway, make a faceless short video from this, plus posts for X and LinkedIn.';
  const second = 'Payments stopped working overnight and we lost a whole Tuesday restoring the invoices. '
      'Turn it into a faceless video with X and LinkedIn versions.';
  const third = 'A supplier contract fell through a week before the launch and I had to rebuild the pricing page alone. '
      'Make a 30 second faceless video with plain captions and post versions for X and LinkedIn.';
  const fresh = 'The launch ate my weekend because the signup emails never arrived. Turn it into content.';

  setUp(() {
    dir = (Directory('build')..createSync()).createTempSync('month-');
    ws = Workspace.disk(dir.path);
  });
  tearDown(() {
    ws.dispose();
    dir.deleteSync(recursive: true);
  });

  void learnThree() {
    say(first, onDay(1));
    say(second, onDay(5));
    say(third, onDay(9));
  }

  test('days 1, 5 and 9: three separate stories make a pattern, not two', () {
    say(first, onDay(1));
    expect(first.length, greaterThan(380));
    expect(ws.creatorChoices, hasLength(1));
    say(second, onDay(5));
    var b = brief(fresh, at: onDay(6));
    expect(b.valuesOf('format'), isEmpty);
    expect(b.suggestions.map((c) => c.value), containsAll(['short_video', 'faceless', 'x', 'linkedin']));
    say(third, onDay(9));
    b = brief(fresh, at: onDay(10));
    expect(b.valuesOf('format'), ['short_video']);
    expect(b.valuesOf('presence'), ['faceless']);
    expect(b.valuesOf('destination'), unorderedEquals(['x', 'linkedin']));
    expect(b.valuesOf('duration'), isEmpty, reason: 'Chosen once only');
  });

  test('replaying one story three times never makes a pattern', () {
    for (var i = 0; i < 3; i++) {
      say(first, onDay(1 + i), messageId: 'same');
    }
    say('$first Make the captions plain.', onDay(4));
    say('Our release broke and I spent two days hunting a build error Acme Corp reported. Make a faceless video for X and LinkedIn.', onDay(5));
    expect(ws.creatorStories, hasLength(1));
    final b = brief(fresh, at: onDay(10));
    expect(b.choices, isEmpty);
    expect(b.suggestions, isEmpty);
  });

  test('day 39: after a reopen and unrelated messages the pattern is used without leaking', () {
    learnThree();
    for (var i = 0; i < 60; i++) {
      say('Unrelated note number $i about lunch and the weather.', onDay(12));
    }
    reopen();
    ws.data['activeOpenClawModel'] = 'another/model';
    final b = brief(fresh);
    expect(b.valuesOf('format'), ['short_video']);
    expect(b.valuesOf('destination'), unorderedEquals(['x', 'linkedin']));
    expect(b.question, isNull);
    expect(b.explanation, contains('3 separate founder setbacks'));
    final sent = briefContext(ws, 'home', fresh);
    for (final old in ['Acme', 'invoices', 'supplier', 'Tuesday', 'config']) {
      expect(sent, isNot(contains(old)));
    }
    expect(jsonEncode(ws.creatorChoices), isNot(contains('Acme')));
    expect(jsonEncode(ws.creatorStories), isNot(contains('Acme')));
  });

  test('day 39 variations: the preparation rule, a private talk and the same story again', () {
    learnThree();
    expect(brief(fresh, goal: CreatorGoal.conversation).startsWithoutAsking, isFalse);
    say('Whenever I share a founder setback here, prepare my usual private package.', onDay(10));
    reopen();
    const told = 'The launch ate my weekend because the signup emails never arrived.';
    expect(brief(told, goal: CreatorGoal.conversation).startsWithoutAsking, isTrue);
    expect(brief('$told Just venting, keep it private.', goal: CreatorGoal.conversation).startsWithoutAsking, isFalse);
    expect(brief(told, goal: CreatorGoal.conversation, private: true).startsWithoutAsking, isFalse);
    expect(brief('Roman bridges survived floods for two thousand years.', goal: CreatorGoal.conversation).startsWithoutAsking, isFalse);
    final story = ws.knownStory(second)!;
    ws.linkStory(story, ws.post(second, 'Payments stopped.', 'Payments stopped overnight.', 'test', 'home'));
    final again = brief(second, goal: CreatorGoal.conversation);
    expect(again.existingWorkId, isNotNull);
    expect(again.startsWithoutAsking, isFalse);
    expect(again.explanation, contains('fresh angle'));
  });

  test('day 40 onward: one-off exception, new rule and history', () {
    learnThree();
    say('$fresh Text only today.', onDay(40));
    expect(brief('$fresh Text only today.', at: onDay(40)).valuesOf('format'), ['text']);
    const next = 'The staging server crashed and I lost my Sunday to backups. Turn it into content.';
    expect(brief(next, at: onDay(41)).valuesOf('format'), ['short_video']);
    say('Use carousels for founder setbacks from now on.', onDay(42));
    reopen();
    final b = brief(next, at: onDay(43));
    expect(b.valuesOf('format'), ['carousel']);
    expect(b.valuesOf('presence'), isEmpty, reason: 'A carousel has no camera');
    expect(b.valuesOf('destination'), unorderedEquals(['x', 'linkedin']));
    final past = ws.retrieveMemory('home', 'What did we do last month?', now: DateTime(2026, 4, 15));
    expect(past.hits.map((h) => '${h.row['text']}').join(), contains('short video'));
    expect('${past.hits.first.row['evidence']}', contains('2026-03-02'));
  });

  test('isolation: a project or account rule stays there', () {
    final a = ws.create('Alpha', 'g', 1)['id'] as String, b = ws.create('Beta', 'g', 1)['id'] as String;
    say('From now on use carousels for founder setbacks.', onDay(1), key: '$a/0');
    expect(brief(fresh, project: a).valuesOf('format'), ['carousel']);
    expect(brief(fresh, project: b).valuesOf('format'), isEmpty);
    expect(brief(fresh).valuesOf('format'), isEmpty);
    say('Always write founder setbacks in a casual tone.', onDay(2));
    ws.limitMemoryToAccount(ws.memoryItems.first['id'] as String, '@founder');
    expect(brief(fresh, account: '@founder').valuesOf('tone'), ['casual']);
    expect(brief(fresh, account: '@company').valuesOf('tone'), isEmpty);
    expect(brief(fresh).valuesOf('tone'), isEmpty);
  });

  test('deletion: a forgotten pattern stays gone after a restart and a rebuild', () {
    learnThree();
    say('Never use hashtags.', onDay(10));
    final used = brief(fresh);
    ws.rows('goals').add({'id': 'g', 'brief': [for (final c in used.choices) c.recordId]});
    final video = ws.memoryItems.firstWhere((m) => m['inferred'] == true && '${m['text']}'.contains('short video'));
    ws.forgetMemory('${video['id']}');
    expect(briefStillStands(ws, used, now: onDay(39)), isFalse);
    expect(ws.rows('goals').first['needsRecheck'], isTrue);
    reopen();
    ws.data.remove('earlierLearned');
    ws.learnFromHistory();
    ws.rebuildLearned(at: onDay(39));
    final b = brief(fresh);
    expect(b.valuesOf('format'), isEmpty);
    expect(briefContext(ws, 'home', fresh), isNot(contains('short_video')));
    expect(b.valuesOf('hashtags'), ['none'], reason: 'Independent rules stay');
    expect(b.valuesOf('destination'), unorderedEquals(['x', 'linkedin']));
  });

  test('recall off and learning off are separate', () {
    learnThree();
    ws.data['chatRecall'] = false;
    expect(brief('$fresh Make it a thread.').choices.map((c) => c.source).toSet(), {ChoiceSource.currentRequest});
    ws.data['chatRecall'] = true;
    ws.data['learnPreferences'] = false;
    final n = ws.creatorChoices.length;
    say('Our app crashed again and I lost a day. Make a carousel.', onDay(12));
    expect(ws.creatorChoices, hasLength(n));
    expect(brief(fresh).valuesOf('format'), ['short_video']);
  });
}
