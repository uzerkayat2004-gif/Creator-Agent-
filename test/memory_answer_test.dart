import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/memory_workspace.dart';

/// What is said from the records, and what a role is told, as opposed to
/// which records a lookup finds (memory_retrieval_test.dart).
void main() {
  late Workspace ws;
  late AgentController ctrl;
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('creator-memory-');
    ws = Workspace(sqlite3.openInMemory());
    ctrl = AgentController(workspace: ws, dataDir: dir.path, autoStart: false);
  });
  tearDown(() {
    ctrl.dispose();
    ws.dispose();
    dir.deleteSync(recursive: true);
  });
  Data say(String key, String text, {bool me = true}) =>
      ws.add(key, text, me: me, origin: 'openclaw', state: me ? 'sent' : 'complete');
  Data told(String key, String text) {
    final m = say(key, text);
    ws.learnFromTurn(key, m);
    return m;
  }

  group('answers from the seeded workspace', () {
    late Seeded seed;
    setUp(() => seed = seedMemory(ws));
    String answer(String ask, {String where = 'home'}) =>
        ws.memoryAnswer(where == 'home' ? 'home' : seed.thread(where), ask, now: seedNow);

    test('the latest decision is given as current, with source and date', () {
      final a = answer('What time should I post?');
      expect(a, startsWith('Current · Post in the early morning at 8am'));
      expect(a, contains('2026-03-10'));
      expect(a, contains('Owner'));
      expect(a, contains('Morning posts got more replies'));
      expect(a, isNot(contains('7pm')));
    });

    test('a history question gives both versions and says which is earlier', () {
      final a = answer('What was the previous posting time?');
      expect(a, contains('Earlier · Post in the evening at 7pm'));
      expect(a, contains('2026-01-15 to 2026-03-10'));
      expect(a, contains('Current · Post in the early morning at 8am'));
    });

    test('a project rule is used inside the project and the general rule is marked as general', () {
      final a = answer('When do we post?', where: 'Roman Roads');
      expect(a.split('\n').first, startsWith('Current · Post at noon on Sundays'));
      expect(a, contains('General rule · Post in the early morning at 8am'));
      expect(answer('What time should I post?'), isNot(contains('noon on Sundays')));
    });

    test('nothing on record is said plainly, and private or forgotten words never appear', () {
      for (final ask in [
        'What did we decide about merchandise pricing?',
        'Who is my day job employer?',
        'What was my old agency?',
        'What do you remember about my health and surgery?',
      ]) {
        final a = answer(ask);
        expect(a, startsWith('Nothing on record'), reason: ask);
        final context = ws.recallContext('home', ask, now: seedNow);
        for (final secret in ['Halcyon', 'Brightline', 'wrist']) {
          expect('$a $context', isNot(contains(secret)), reason: ask);
        }
        expect(context, contains('no saved record'), reason: ask);
        expect(context, contains('do not guess'), reason: ask);
      }
    });

    test('an audience request is never given as the owner\'s decision', () {
      final a = answer('Did we decide to make a cave map for Deep Caves?');
      expect(a, contains('From your audience, not your decision'));
      expect(a, isNot(contains('Current · Viewers')));
      final line = ws
          .recallContext('home', 'Did we decide to make a cave map for Deep Caves?', now: seedNow)
          .split('\n')
          .firstWhere((l) => l.contains('map of the cave'));
      expect(jsonDecode(line)['from'], 'audience');
      expect(jsonDecode(line)['type'], 'Audience request');
    });

    test('a role\'s guess is given as unconfirmed', () {
      final a = answer('Is the time-lapse opening proven?', where: 'Night Sky');
      expect(a, startsWith('Suggested, not confirmed by you'));
      final r = ws.retrieveMemory(seed.thread('Night Sky'), 'Is the time-lapse opening proven?', now: seedNow);
      expect(jsonDecode(ws.memoryLine(r.hits.first))['from'], 'agent suggestion, unconfirmed');
      ws.confirmMemory(seed.ids['ns_timelapse']!);
      expect(answer('Is the time-lapse opening proven?', where: 'Night Sky'), startsWith('Current'));
    });

    test('an ended instruction is given as ended, a running one as for now', () {
      expect(answer('What did I say about uploads in early February?'), startsWith('Earlier · No uploads this week'));
      expect(answer('Am I uploading this week?'), isNot(contains('travelling')));
      expect(answer('Write a caption for the Night Sky short'), contains('For now · Until the end of June'));
    });

    test('a short follow-up keeps the subject of the exchange before it', () {
      say('home', 'Which soundtrack do we put under videos?');
      say('home', 'Royalty free lofi.', me: false);
      say('home', 'Why that one?');
      final r = ws.retrieveMemory('home', 'Why that one?', now: seedNow);
      expect(r.ids, contains(seed.ids['music']));
      expect(r.resolved, contains('soundtrack'));
      final cold = ws.retrieveMemory('home', 'Why that one?', now: seedNow, followUps: false);
      expect(cold.ids, isNot(contains(seed.ids['music'])));
    });

    test('"the second one" points at the second item of the last reply', () {
      final key = seed.thread('Roman Roads');
      say(key, 'Give me three episode ideas');
      say(key, 'Here are three:\n1. Milestones and distance\n2. How the Appian Way was begun\n3. Road tolls', me: false);
      say(key, 'Do the second one');
      final r = ws.retrieveMemory(key, 'Do the second one', now: seedNow);
      expect(r.resolved, 'How the Appian Way was begun');
      expect(r.ids, contains(seed.ids['rr_fact']));
    });

    test('two current rules that disagree lead to a question, not a pick', () {
      final at = DateTime(2026, 6, 27, 9);
      ws.remember(kind: 'preference', text: 'Sign off every video with See you on the road', topic: 'sign-off', at: at);
      ws.remember(kind: 'preference', text: 'Sign off every video with Lights out', topic: 'sign-off', at: at);
      final a = answer('How do I sign off a video?');
      expect(a, startsWith('Two current rules disagree'));
      expect(a, contains('Ask the creator which one applies'));
    });

    test('export leaves out private and forgotten items and counts them', () {
      final out = ws.exportMemory(at: seedNow);
      final json = jsonDecode(out) as Map;
      expect(out, isNot(contains('Halcyon')));
      expect(out, isNot(contains('Brightline')));
      expect(out, isNot(contains('wrist')));
      expect(json['privateItemsLeftOut'], 3);
      expect(json['forgottenItemsLeftOut'], 1);
      final time = (json['items'] as List).firstWhere((i) => i['id'] == seed.ids['time']);
      expect(time['replaces'], seed.ids['time_old']);
      expect(time['date'], '2026-03-10');
      expect(time['saidBy'], 'owner');
    });
  });

  group('what a provider is told', () {
    test('the prompt carries the current rule, its date and who said it, and not the replaced one', () {
      final old = ws.remember(kind: 'preference', text: 'Open every video with a cold joke');
      ws.correctMemory(old['id'], 'Open every video with a question', reason: 'Jokes fell flat');
      final prompt = ctrl.buildScopedPrompt('How do I open a video?', null, 0);
      expect(prompt, contains('Open every video with a question'));
      expect(prompt, isNot(contains('cold joke')));
      expect(prompt, contains('"from":"creator"'));
      expect(prompt, contains('"why":"Jokes fell flat"'));
      final asked = ctrl.buildScopedPrompt('How did I open a video previously?', null, 0);
      expect(asked, contains('cold joke'));
      expect(asked, contains('"applies":"no longer in force"'));
    });

    test('the same memory is sent whichever provider is selected', () {
      ws.remember(kind: 'preference', text: 'Thumbnails use a yellow border');
      String memoryPart(String prompt) => prompt.split('\n').where((l) => l.startsWith('{"scope"')).join('\n');
      final first = memoryPart(ctrl.buildScopedPrompt('What is the rule for thumbnails?', null, 0));
      ws.data['provider'] = ws.data['provider'] == 'codex' ? 'gemini' : 'codex';
      final second = memoryPart(ctrl.buildScopedPrompt('What is the rule for thumbnails?', null, 0));
      expect(first, contains('yellow border'));
      expect(second, first);
    });

    test('a project chat is not sent another project\'s rule, and Main chat needs the project named', () {
      final a = ws.create('Harbour Films', 'Series', 0), b = ws.create('Mountain Radio', 'Series', 0);
      ws.remember(kind: 'project_decision', text: 'Narration is recorded in mono', projectId: a['id']);
      expect(ctrl.buildScopedPrompt('How is narration recorded?', b, 0), isNot(contains('mono')));
      expect(ctrl.buildScopedPrompt('How is narration recorded?', a, 0), contains('mono'));
      expect(ctrl.buildScopedPrompt('How is narration recorded in Harbour Films?', null, 0), contains('mono'));
    });

    test('a rejected idea coming back in other words is flagged', () {
      ws.remember(kind: 'rejected_idea', text: 'A daily vlog from the kitchen', reason: 'Too much filming');
      final context = ws.recallContext('home', 'Let us plan a daily kitchen vlog');
      expect(context, contains('already turned this idea down'));
      expect(ws.recallContext('home', 'Let us plan a monthly garden update'), isNot(contains('turned this idea down')));
    });
  });

  group('what is learned from the creator\'s own messages', () {
    test('a negative rule, a rule for a week and a nickname are kept with their source message', () {
      final p = ws.create('Roman Roads', 'Series', 0);
      final never = told('home', 'Never use hashtags on LinkedIn');
      final week = told('home', 'For this week keep posts under 50 words');
      told('home', 'Call Roman Roads RR');
      final rule = ws.memoryItems.firstWhere((m) => m['text'] == 'Never use hashtags on LinkedIn');
      expect(ws.kindOf(rule), 'preference');
      expect(rule['channel'], 'LinkedIn');
      expect(rule['messageId'], never['id']);
      expect(ws.ownerConfirmed(rule), true);
      final temp = ws.memoryItems.firstWhere((m) => m['messageId'] == week['id']);
      expect(ws.kindOf(temp), 'temporary');
      final end = DateTime.parse(temp['expiresAt']);
      expect(end.weekday, DateTime.sunday);
      expect(ws.standingAt(temp, end.add(const Duration(days: 1))), 'expired');
      expect(ws.projectsNamed('what is next for RR'), {p['id']});
      expect(ws.memoryAnswer('home', 'Can I put hashtags on the LinkedIn post?'), contains('Never use hashtags'));
      final why = ws.explainMemory(rule['id']);
      expect(why['sourceAvailable'], true);
      expect(why['summary'], contains('You said this'));
    });

    test('a question, a one-off and an agent reply are not kept', () {
      told('home', 'Should I never use hashtags on LinkedIn?');
      told('home', 'Never mention the price, just this once');
      final reply = say('home', 'Always post at 9am', me: false);
      ws.learnFromTurn('home', reply);
      expect(ws.memoryItems, isEmpty);
    });
  });

  group('tool entry points', () {
    late CreatorBridgeServer host;
    late Data a, b;
    Map<String, dynamic> caller(Data p, String role) =>
        {'sessionKey': ws.sessionKeyFor('${p["id"]}/0'), 'agentId': role};
    setUp(() {
      host = CreatorBridgeServer(workspace: ws, dataDir: dir.path);
      a = ws.create('Harbour Films', 'Series', 0);
      b = ws.create('Mountain Radio', 'Series', 0);
    });

    test('what a role saves is its note, not the creator\'s decision, until the creator confirms', () async {
      final asFact = await host.dispatch('ca_memory_save', {
        'category': 'fact',
        'kind': 'profile_fact',
        'text': 'The creator wants a weekly podcast',
      }, caller(a, 'project-manager'));
      expect(asFact['ok'], false, reason: 'A role cannot file a record as a confirmed fact');
      expect(ws.memoryItems, isEmpty);
      final saved = await host.dispatch('ca_memory_save', {
        'category': 'fact',
        'text': 'The creator wants a weekly podcast',
      }, caller(a, 'project-manager'));
      expect(saved['ok'], true, reason: '$saved');
      final m = ws.memoryById(saved['memory']['id'])!;
      expect(ws.ownerConfirmed(m), false);
      expect(ws.kindOf(m), 'hypothesis', reason: 'A role cannot file its inference as a confirmed fact');
      expect(ws.memoryAnswer('${a["id"]}/0', 'Do I want a weekly podcast?'), startsWith('Suggested, not confirmed by you'));
      final found = await host.dispatch('ca_memory_search', {'query': 'weekly podcast'}, caller(a, 'project-manager'));
      expect((found['evidence'] as List).single['from'], 'agent suggestion, unconfirmed');
      ws.confirmMemory(m['id']);
      expect(ws.kindOf(m), 'profile_fact');
      expect(ws.memoryAnswer('${a["id"]}/0', 'Do I want a weekly podcast?'), startsWith('Current'));
    });

    test('an audience comment saved by a role stays an audience request', () async {
      final saved = await host.dispatch('ca_memory_save', {
        'category': 'lesson',
        'kind': 'audience_request',
        'channel': 'YouTube',
        'text': 'Commenters want longer harbour episodes',
      }, caller(a, 'project-manager'));
      expect(saved['ok'], true, reason: '$saved');
      final found = await host.dispatch('ca_memory_search', {'query': 'longer harbour episodes'}, caller(a, 'project-manager'));
      expect(found['ok'], true, reason: '$found');
      final line = (found['evidence'] as List).single;
      expect(line['id'], saved['memory']['id']);
      expect(line['from'], 'audience');
      expect(line['why'], contains('It is not your decision'));
    });

    test('a role can save a rule for one account; it stays its note and stays with that account', () async {
      final saved = await host.dispatch('ca_memory_save', {
        'category': 'preference',
        'kind': 'platform_voice',
        'channel': 'YouTube',
        'account': 'Lantern Shorts',
        'text': 'Shorts intros start on the punchline',
      }, caller(a, 'project-manager'));
      expect(saved['ok'], true, reason: '$saved');
      final m = ws.memoryById(saved['memory']['id'])!;
      expect(m['account'], 'Lantern Shorts');
      expect(m['channel'], 'YouTube');
      expect(ws.ownerConfirmed(m), false, reason: 'a role save is never the creator\'s decision');
      final other = await host.dispatch('ca_memory_save', {
        'category': 'preference',
        'kind': 'platform_voice',
        'channel': 'YouTube',
        'account': 'Lantern Hours',
        'text': 'Long video intros open with a question',
      }, caller(a, 'project-manager'));
      expect(other['ok'], true, reason: '$other');
      final found = await host.dispatch('ca_memory_search', {'query': 'How do intros go on Lantern Shorts?'}, caller(a, 'project-manager'));
      expect(found['ok'], true, reason: '$found');
      final lines = (found['evidence'] as List).cast<Map>();
      expect([for (final l in lines) l['id']], [m['id']]);
      expect(lines.single['from'], 'agent suggestion, unconfirmed');
      expect(lines.single['scope'], contains('Lantern Shorts'));
      // Without the field the same save is a channel rule, used for every account.
      final plain = await host.dispatch('ca_memory_save', {
        'category': 'preference',
        'kind': 'platform_voice',
        'channel': 'YouTube',
        'text': 'Intros never use stock footage',
      }, caller(a, 'project-manager'));
      expect(ws.memoryById(plain['memory']['id'])!.containsKey('account'), false);
      final refused = await host.dispatch('ca_memory_save', {
        'category': 'preference',
        'account': 'x' * 81,
        'text': 'Too long an account name',
      }, caller(a, 'project-manager'));
      expect(refused['ok'], false, reason: 'the contract bounds the field');
    });

    test('a role cannot replace the creator\'s rule, and search says when nothing is on record', () async {
      final mine = ws.remember(kind: 'project_decision', text: 'Harbour episodes are ten minutes', projectId: a['id']);
      final tried = await host.dispatch('ca_memory_save', {
        'category': 'decision',
        'text': 'Harbour episodes are thirty minutes',
        'supersedesId': mine['id'],
      }, caller(a, 'project-manager'));
      expect(tried['ok'], false);
      expect(mine['status'], 'active');
      final none = await host.dispatch('ca_memory_search', {'query': 'What did we decide about merchandise?'}, caller(a, 'project-manager'));
      expect(none['insufficient'], true);
      expect(none['evidence'], isEmpty);
    });

    test('a role in one project does not get another project\'s evidence', () async {
      ws.remember(kind: 'project_decision', text: 'Harbour narration is recorded in mono', projectId: a['id']);
      final other = await host.dispatch('ca_memory_search', {'query': 'narration recorded mono'}, caller(b, 'project-manager'));
      expect(other['evidence'], isEmpty);
      expect(other['items'], isEmpty);
      final own = await host.dispatch('ca_memory_search', {'query': 'narration recorded mono'}, caller(a, 'project-manager'));
      expect((own['evidence'] as List).single['note'], contains('mono'));
    });
  });

  group('manager controls', () {
    test('correct keeps history with dates; why this shows both', () {
      final old = ws.remember(kind: 'preference', text: 'Post at 7pm', at: DateTime(2026, 1, 15));
      final next = ws.correctMemory(old['id'], 'Post at 8am', reason: 'Mornings work better')!;
      final why = ws.explainMemory(next['id']);
      expect(why['standing'], 'current');
      expect([for (final v in why['history'] as List) v['text']], ['Post at 8am', 'Post at 7pm']);
      expect((why['history'] as List).last['standing'], 'history');
      expect(ws.explainMemory(old['id'])['summary'], contains('No longer used'));
    });

    test('temporary ends on the chosen day; project limit stops use elsewhere; private stops sending', () {
      final p = ws.create('Harbour Films', 'Series', 0), q = ws.create('Mountain Radio', 'Series', 0);
      final m = ws.remember(kind: 'preference', text: 'Subtitles are always burned in');
      final now = DateTime.now();
      String ask(String key, {DateTime? at}) => ws.memoryAnswer(key, 'Are subtitles burned in?', now: at);
      expect(ask('${q["id"]}/0'), contains('burned in'));
      ws.limitMemoryToProject(m['id'], p['id']);
      expect(ask('${q["id"]}/0'), startsWith('Nothing on record'));
      expect(ask('${p["id"]}/0'), contains('burned in'));
      ws.makeMemoryTemporary(m['id'], now.add(const Duration(days: 3)));
      expect(ask('${p["id"]}/0'), startsWith('For now'));
      expect(ask('${p["id"]}/0', at: now.add(const Duration(days: 4))), startsWith('Nothing on record'));
      ws.setMemoryPrivate(m['id']);
      expect(ask('${p["id"]}/0'), startsWith('Nothing on record'));
      expect(ws.exportMemory(), isNot(contains('burned in')));
    });

    test('forget removes the words from answers, export, the explanation and the prompt', () {
      final msg = told('home', 'Remember that my editor is called Juniper');
      final m = ws.memoryItems.single;
      expect(ctrl.buildScopedPrompt('Who is my editor?', null, 0), contains('Juniper'));
      ctrl.forgetMemory(m['id']);
      expect(ctrl.buildScopedPrompt('Who is my editor?', null, 0), isNot(contains('Juniper')));
      expect(ws.memoryAnswer('home', 'Who is my editor?'), startsWith('Nothing on record'));
      expect(jsonEncode(ws.explainMemory(m['id'])), isNot(contains('Juniper')));
      expect(ws.exportMemory(), isNot(contains('Juniper')));
      expect(ws.canRecall(msg), false);
    });

    for (final width in [390.0, 1200.0]) {
      testWidgets('the memory screen shows type, source, date and each control at $width', (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        ws.create('Harbour Films', 'Series', 0);
        final old = ws.remember(kind: 'platform_voice', channel: 'X', text: 'On X write with one joke');
        ws.correctMemory(old['id'], 'On X write plain lines', reason: 'Jokes fell flat');
        final guess = ws.saveMemory(category: 'fact', text: 'Probably films on weekends', source: 'analyst');
        await tester.pumpWidget(CreatorApp(ws, controller: ctrl));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Create or quick actions'));
        await tester.pumpAndSettle();
        final memory = find.textContaining('What I remember');
        await tester.ensureVisible(memory.first);
        await tester.tap(memory.first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manage memory'));
        await tester.pumpAndSettle();
        expect(find.text('Platform voice'), findsOneWidget);
        expect(find.text('Hypothesis'), findsOneWidget);
        expect(find.text('not confirmed by you'), findsOneWidget);
        expect(find.textContaining('You said this on'), findsOneWidget);
        expect(find.text('Export memory'), findsOneWidget);
        for (final tip in ['Why this.', 'Use until a date.', 'Use in one project only.', 'Correct.', 'Mark private.', 'Forget.', 'Confirm.']) {
          expect(
            find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith(tip)),
            findsWidgets,
            reason: tip,
          );
        }
        final confirm = find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith('Confirm.'));
        await tester.ensureVisible(confirm.first);
        await tester.tap(confirm.first);
        await tester.pumpAndSettle();
        expect(ws.ownerConfirmed(guess), true);
        expect(find.text('not confirmed by you'), findsNothing);
        final why = find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith('Why this.'));
        await tester.ensureVisible(why.last);
        await tester.tap(why.last);
        await tester.pumpAndSettle();
        expect(find.text('Current and history'), findsOneWidget);
        expect(find.textContaining('On X write with one joke'), findsWidgets);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets('the memory screen limits a rule to one account and lifts the limit at $width', (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        ws.trackRelease(
          title: 'Harbour tour', channel: 'YouTube', account: 'Lantern Shorts', format: 'Short',
          published: DateTime(2026, 6, 1), asOf: DateTime(2026, 6, 20));
        final rule = ws.remember(kind: 'platform_voice', channel: 'YouTube', text: 'End screens show two videos');
        final at = DateTime(2026, 6, 20);
        List<String> ask(String q) => ws.retrieveMemory('home', q, now: at, followUps: false).ids;
        await tester.pumpWidget(CreatorApp(ws, controller: ctrl));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Create or quick actions'));
        await tester.pumpAndSettle();
        final memory = find.textContaining('What I remember');
        await tester.ensureVisible(memory.first);
        await tester.tap(memory.first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manage memory'));
        await tester.pumpAndSettle();
        final control = find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith('Use for one account only.'));
        expect(control, findsOneWidget);
        await tester.ensureVisible(control);
        await tester.tap(control);
        await tester.pumpAndSettle();
        expect(find.text('Every account'), findsNothing, reason: 'nothing to lift yet');
        await tester.tap(find.text('Only for Lantern Shorts'));
        await tester.pumpAndSettle();
        expect(rule['account'], 'Lantern Shorts');
        expect(find.text('Lantern Shorts only'), findsOneWidget);
        expect(ask('What goes on end screens for Lantern Shorts?'), [rule['id']]);

        // Typing a second account moves the rule to it; the first account stops using it.
        await tester.ensureVisible(control);
        await tester.tap(control);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Another account…'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Account name'), 'Lantern Hours');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(rule['account'], 'Lantern Hours');
        expect(ask('What goes on end screens for Lantern Shorts?'), isNot(contains(rule['id'])));
        expect(ask('What goes on end screens for Lantern Hours?'), [rule['id']]);

        await tester.ensureVisible(control);
        await tester.tap(control);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Every account'));
        await tester.pumpAndSettle();
        expect(rule.containsKey('account'), false);
        expect(find.text('Lantern Hours only'), findsNothing);
        expect(ask('What goes on end screens for Lantern Shorts?'), [rule['id']], reason: 'positive control: the limit was what kept it out');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  });

  group('learning cycle and measuremen', () {
    final t0 = DateTime(2026, 3, 1, 12);
    Data post(String title, int dayOffset, int? views, {String format = 'Short', String channel = 'YouTube', bool imported = false, DateTime? asOf}) {
      final published = t0.add(Duration(days: dayOffset));
      final r = ws.trackRelease(
        title: title, channel: channel, account: 'Lantern Hours', format: format, published: published, asOf: asOf ?? DateTime(2026, 6, 1));
      if (views != null) {
        ws.observeRelease(r, observed: published.add(const Duration(days: 7)), count: views, asOf: asOf ?? DateTime(2026, 6, 1), imported: imported);
      }
      return r;
    }

    test('proposed, changed, produced, measured and next test are one record a later lookup finds', () {
      for (final (i, v) in [1000, 1200, 1100].indexed) {
        post('Earlier short $i', i * 7, v);
      }
      final c = ws.proposeWork(proposal: 'A three part harbour series', channel: 'YouTube', format: 'Short', at: t0);
      ws.ownerDecision(c['id'], decision: 'changed', change: 'Two parts, not three', reason: 'Less filming');
      final r = post('Harbour part one', 28, 600);
      ws.recordProduced(c['id'], produced: 'Two harbour shorts', releaseId: r['id'], cost: 6);
      ws.setNextTest(c['id'], 'Same topic with a different first line');
      final line = ws.cycleLine(c);
      expect(line, contains('Proposed: A three part harbour series'));
      expect(line, contains('You changed it: Two parts, not three (Less filming)'));
      expect(line, contains('Made: Two harbour shorts'));
      expect(line, contains('Cost: 6 hours'));
      expect(line, contains('600 views'));
      expect(line, contains('below median'));
      expect(line, contains('Next test: Same topic with a different first line'));
      expect(c['ownerFinal'], true);
      final found = ws.retrieveMemory('home', 'What happened with the harbour series?', now: DateTime(2026, 6, 1));
      expect(found.ids, contains('cycle:${c["id"]}'));
    });

    test('a post is compared only with the same channel, account, format and age', () {
      for (final (i, v) in [1000, 1200, 1100].indexed) {
        post('Short $i', i * 7, v);
      }
      post('Long one', 3, 90000, format: 'Long video');
      post('X thread', 4, 50000, channel: 'X');
      final r = post('New short', 28, 550);
      final note = ws.performanceNote(r, DateTime(2026, 4, 10));
      expect(note, contains('50.0% below median · 1100 views across 3 prior matches'));
      expect(note, contains('does not say why'));
      expect(ws.unsupportedCause(note), false, reason: 'no cause is named');
    });

    test('zero, not checked, imported, old and not due are different states', () {
      final at = DateTime(2026, 4, 20);
      final zero = post('Zero', 0, 0);
      final none = post('Unchecked', 1, null);
      final imported = post('Imported', 2, 40, imported: true);
      final fresh = post('Fresh', 49, null, asOf: at);
      expect(ws.measurementState(zero, '7d', DateTime(2026, 3, 20)), 'measured_zero');
      expect(ws.measurementState(none, '7d', at), 'missing');
      expect(ws.measurementState(imported, '7d', DateTime(2026, 3, 20)), 'imported');
      expect(ws.measurementState(zero, '7d', DateTime(2026, 6, 1)), 'stale');
      expect(ws.measurementState(fresh, '7d', at), 'pending');
      expect(ws.measurementLabel('measured_zero'), isNot(ws.measurementLabel('missing')));
      expect(ws.performanceNote(none, at), contains('No reading taken'));
    });

    test('a cause is only accepted with a like-for-like test behind it', () {
      expect(ws.unsupportedCause('The low views were because of the thumbnail'), true);
      expect(ws.unsupportedCause('The title killed the reach'), true);
      expect(ws.unsupportedCause('Views were 50% below the median of like posts'), false);
      expect(ws.unsupportedCause('In the A/B test the new thumbnail got more views because of the face'), false);
    });

    test('a rejected idea is recognised in other words, in its own scope only', () {
      final p = ws.create('Harbour Films', 'Series', 0);
      final c = ws.proposeWork(proposal: 'A weekly live stream on Fridays', channel: 'YouTube', format: 'Live', projectId: p['id']);
      ws.ownerDecision(c['id'], decision: 'rejected', reason: 'No time');
      expect(ws.rejectedBefore('Friday live streams every week', projectId: p['id']), isNotNull);
      expect(ws.rejectedBefore('Friday live streams every week'), isNull);
      expect(ws.rejectedBefore('A monthly newsletter', projectId: p['id']), isNull);
    });

    test('a returning format shows last cost, audience words and a cheaper try once', () {
      final c = ws.proposeWork(proposal: 'Full documentary on the harbour', channel: 'YouTube', format: 'Documentary');
      ws.ownerDecision(c['id'], decision: 'accepted');
      ws.recordProduced(c['id'], produced: 'A 40 minute documentary', cost: 60);
      ws.setNextTest(c['id'], 'a five minute documentary cut');
      ws.addFeedback(channel: 'YouTube', kind: 'complaint', text: 'The documentary was too slow in the middle');
      final note = ws.formatReturnNote('documentary', 'YouTube')!;
      expect(note, contains('Last time it cost 60 hours'));
      expect(note, contains('too slow in the middle'));
      expect(note, contains('A cheaper try: a five minute documentary cut'));
      expect(note, endsWith('Your call.'));
      expect(ws.formatReturnNote('documentary', 'YouTube'), isNull, reason: 'shown once');
      expect(ws.formatReturnNote('Podcast', 'YouTube'), isNull);
    });
  });
}
