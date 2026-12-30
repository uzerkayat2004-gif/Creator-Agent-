import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// Two accounts on one channel keep their own rules.
void main() {
  late Workspace ws;
  late Data main_, shorts, channelRule, xRule;
  final now = DateTime(2026, 6, 20, 10);
  final earlier = DateTime(2026, 3, 1);
  setUp(() {
    ws = Workspace(sqlite3.openInMemory());
    channelRule = ws.remember(
      kind: 'platform_voice', text: 'YouTube intros name the topic in the first sentence', channel: 'YouTube', topic: 'intro', at: earlier);
    main_ = ws.remember(
      kind: 'platform_voice', text: 'Intros open with a cold question, no greeting', channel: 'YouTube', account: 'Lantern Hours', topic: 'intro', at: earlier);
    shorts = ws.remember(
      kind: 'platform_voice', text: 'Intros start on the punchline within two seconds', channel: 'YouTube', account: 'Lantern Shorts', topic: 'intro', at: earlier);
    xRule = ws.remember(kind: 'platform_voice', text: 'Intros on X are one dry line', channel: 'X', topic: 'intro', at: earlier);
  });
  tearDown(() => ws.dispose());
  List<String> ids(String q, {String key = 'home', String? account}) =>
      ws.retrieveMemory(key, q, now: now, account: account).ids;

  test('naming an account gives its rule first and never the other account\'s', () {
    final a = ws.retrieveMemory('home', 'How do intros work on Lantern Hours?', now: now);
    expect(a.ids.first, main_['id']);
    expect(a.ids, isNot(contains(shorts['id'])));
    expect(a.ids, isNot(contains(xRule['id'])), reason: 'the account is on YouTube');
    final general = a.hits.where((h) => h.id == channelRule['id']).single;
    expect(general.standing, 'overridden', reason: 'the channel rule is the fallback, marked as such');

    final b = ids('How do intros work on Lantern Shorts?');
    expect(b.first, shorts['id']);
    expect(b, isNot(contains(main_['id'])));
  });

  test('the account can be given by the caller instead of in the words', () {
    final b = ids('How should the intro go?', account: 'Lantern Shorts');
    expect(b.first, shorts['id']);
    expect(b, isNot(contains(main_['id'])));
  });

  test('with no account named both are given, each with its account, and no rule is picked', () {
    final found = ws.retrieveMemory('home', 'How do YouTube intros go?', now: now);
    expect(found.ids, containsAll([main_['id'], shorts['id']]));
    expect(found.question, isNull, reason: 'two accounts with different rules do not disagree');
    final lines = {for (final h in found.hits) h.id: ws.memoryLine(h)};
    expect(lines[main_['id']], contains('Lantern Hours'));
    expect(lines[shorts['id']], contains('Lantern Shorts'));
    final answer = ws.memoryAnswer('home', 'How do YouTube intros go?', now: now);
    expect(answer, contains('Lantern Hours'));
    expect(answer, contains('Lantern Shorts'));
  });

  test('an account with no rule of its own falls back to the channel rule', () {
    ws.trackRelease(
      title: 'Clips reel', channel: 'YouTube', account: 'Lantern Clips', format: 'Short', published: DateTime(2026, 6, 1), asOf: now);
    expect(ws.knownAccounts.keys, contains('lantern clips'));
    final c = ids('How do intros work on Lantern Clips?');
    expect(c, [channelRule['id']]);
  });

  test('order of authority: for now, then project, then account, then channel', () {
    final p = ws.create('Roman Roads', 'Series', 0);
    final key = '${p["id"]}/0';
    final projectRule = ws.remember(
      kind: 'project_decision', text: 'Intros for this series begin with a map', projectId: p['id'], topic: 'intro', at: earlier);
    var found = ws.retrieveMemory(key, 'How should the intro go?', now: now, account: 'Lantern Hours');
    expect(found.ids.first, projectRule['id']);
    expect(found.hits.where((h) => h.id == main_['id']).single.standing, 'overridden');
    expect(found.ids, isNot(contains(shorts['id'])));

    final forNow = ws.remember(
      kind: 'temporary', text: 'This week intros skip the question and show the trailer', channel: 'YouTube', account: 'Lantern Hours',
      topic: 'intro', at: DateTime(2026, 6, 18), until: DateTime(2026, 6, 25));
    found = ws.retrieveMemory(key, 'How should the intro go?', now: now, account: 'Lantern Hours');
    expect(found.ids.first, forNow['id']);
    expect(found.hits.first.standing, 'temporary');
    found = ws.retrieveMemory(key, 'How should the intro go?', now: DateTime(2026, 7, 1), account: 'Lantern Hours');
    expect(found.ids, isNot(contains(forNow['id'])));
    expect(found.ids.first, projectRule['id']);
  });

  test('the latest rule of an account replaces only that account\'s rule', () {
    final newer = ws.remember(
      kind: 'platform_voice', text: 'Intros open with the result, then the question', supersedesId: main_['id'].toString(), at: DateTime(2026, 6, 10));
    expect(newer['account'], 'Lantern Hours', reason: 'a correction keeps the scope of what it corrects');
    final a = ids('How do intros work on Lantern Hours?');
    expect(a.first, newer['id']);
    expect(a, isNot(contains(main_['id'])));
    expect(ids('How do intros work on Lantern Shorts?').first, shorts['id']);
    final history = ids('What was the intro rule on Lantern Hours before?');
    expect(history, containsAll([newer['id'], main_['id']]));
    expect(history, isNot(contains(shorts['id'])));
  });

  test('manager control: limiting a rule to an account, and lifting it', () {
    final rule = ws.remember(kind: 'preference', text: 'End screens show two videos', channel: 'YouTube', at: earlier);
    expect(ids('What goes on the end screens for Lantern Shorts?'), contains(rule['id']));
    ws.limitMemoryToAccount(rule['id'].toString(), 'Lantern Hours');
    expect(ids('What goes on the end screens for Lantern Shorts?'), isNot(contains(rule['id'])));
    expect(ids('What goes on the end screens for Lantern Hours?'), contains(rule['id']));
    expect(ws.explainMemory(rule['id'].toString())['summary'], contains('Lantern Hours'));
    ws.limitMemoryToAccount(rule['id'].toString(), '');
    expect(ids('What goes on the end screens for Lantern Shorts?'), contains(rule['id']), reason: 'positive control');
  });

  test('a private or forgotten account rule stays out even when its account is named', () {
    ws.setMemoryPrivate(main_['id'].toString());
    ws.forgetMemory(shorts['id'].toString());
    expect(ids('How do intros work on Lantern Hours?'), [channelRule['id']]);
    expect(ws.memoryAnswer('home', 'How do intros work on Lantern Hours?', now: now), isNot(contains('cold question')));
    expect(ws.memoryAnswer('home', 'How do YouTube intros go?', now: now), isNot(contains('punchline')));
  });
}
