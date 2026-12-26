import 'package:creator_agent/main.dart';
import 'package:creator_agent/data/proactive.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:creator_agent/ui/channel_panel.dart';
import 'package:sqlite3/sqlite3.dart';

/// Requirements checked by pressing the real buttons.
void main() {
  late Workspace ws;
  late dynamic desk;

  Future<void> open(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 800);
    addTearDown(t.view.reset);
    ws.profile['name'] = 'Uzer';
    await t.pumpWidget(CreatorApp(ws));
    await t.pumpAndSettle();
    desk = t.state(find.byType(Desk));
  }

  Future<void> press(WidgetTester t, Finder what) async {
    await t.ensureVisible(what);
    await t.tap(what);
    await t.pumpAndSettle();
  }

  Future<void> menu(WidgetTester t, String name) async {
    await press(t, find.byTooltip('Create or quick actions'));
    await press(t, find.text(name).last);
  }

  Future<void> today(WidgetTester t, String name) async {
    await press(t, find.byTooltip('Today summary'));
    await press(t, find.text(name).last);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    ws.dispose();
  }

  setUp(() => ws = Workspace(sqlite3.openInMemory()));

  testWidgets('RES-05 adapt, save and dismiss an idea', (t) async {
    await open(t);
    final idea = ws.addIdea(title: 'Why bridges hum', reason: 'Two viewers asked');
    Finder button(String name) => find.descendant(
      of: find.ancestor(of: find.text('Why bridges hum'), matching: find.byType(Column)).first,
      matching: find.widgetWithText(TextButton, name),
    );
    await menu(t, 'Ideas');
    await press(t, button('Save'));
    expect(idea['status'], 'saved');
    idea['status'] = 'open';
    Navigator.of(t.element(find.text('Ideas').last)).pop();
    await t.pumpAndSettle();
    await menu(t, 'Ideas');
    await press(t, button('Dismiss'));
    expect(find.text('Why bridges hum'), findsNothing);
    idea['status'] = 'open';
    Navigator.of(t.element(find.text('Ideas').last)).pop();
    await t.pumpAndSettle();
    await menu(t, 'Ideas');
    await press(t, button('Adapt'));
    expect(desk.input.text, contains('Why bridges hum'));
    expect(ws.projects, isEmpty);
    await close(t);
  });

  testWidgets('PUB-05 a reply draft claims work only when a task exists', (t) async {
    await open(t);
    final f = ws.addFeedback(channel: 'YouTube', kind: 'complaint', text: 'No sound at 0:31');
    Future<void> draft() async {
      await today(t, 'Channel review');
      await press(t, find.textContaining('Feedback').first);
      await press(t, find.text('Draft a reply'));
    }

    await draft();
    expect(desk.input.text, contains('Do not say that I am working on it'));
    ws.taskFromFeedback(f);
    await draft();
    expect(desk.input.text, contains('you may say I am looking into it'));
    expect(ws.messages('home').where((m) => m['me'] == true), isEmpty, reason: 'Nothing is sent by the button');
    await close(t);
  });

  testWidgets('PRJ-05 a waiting approval must be decided before archiving', (t) async {
    await open(t);
    final p = ws.create('Bridge film', 'Facts', 0);
    final a = ws.createApproval(action: 'publish', destination: 'YouTube', preview: 'Cut 1', contentVersion: 'v1', projectId: '${p['id']}');
    desk.enter(p);
    await t.pumpAndSettle();
    await press(t, find.textContaining('Bridge film · ').last);
    await press(t, find.text('Archive project'));
    expect(find.text('Archive project?'), findsNothing);
    expect(find.textContaining('Decide the 1 waiting approval'), findsOneWidget);
    expect(p['closed'], isNot(true));
    expect(a['status'], 'pending');
    a['status'] = 'rejected';
    await press(t, find.textContaining('Bridge film · ').last);
    await press(t, find.text('Archive project'));
    await press(t, find.widgetWithText(FilledButton, 'Archive'));
    expect(p['closed'], isTrue);
    await close(t);
  });

  testWidgets('TXT-04 restoring an older X draft adds a version and leaves LinkedIn alone', (t) async {
    await open(t);
    final post = ws.draftFounderPair(story: 'I cut setup from eight steps to three.');
    ws.reviseDraftChannel(post, 'X', 'Eight steps became three.');
    final linkedin = [...post['LinkedIn'] as List];
    await today(t, 'Private drafts');
    await press(t, find.text('I cut setup from eight steps to three.').last);
    await press(t, find.text('Restore 1'));
    expect(post['X'], hasLength(2), reason: 'Nothing changes until it is saved');
    await press(t, find.text('Save X revision'));
    expect(post['X'], ['I cut setup from eight steps to three.', 'Eight steps became three.', 'I cut setup from eight steps to three.']);
    expect(post['LinkedIn'], linkedin);
    await close(t);
  });

  testWidgets('REL-02 a posting rule is made, checked and paused from the menu', (t) async {
    final p = ws.create('Build notes', 'Public notes', 0);
    ws.post('Cut setup to three steps.', 'Cut setup to three steps.', 'linked text', 'You', 'home', projectId: '${p['id']}');
    await open(t);
    await menu(t, 'Posting rules');
    await press(t, find.text('Add a rule'));
    await press(t, find.text('Save rule'));
    expect(find.text('Choose at least one project.'), findsOneWidget);
    await press(t, find.widgetWithText(FilterChip, 'Build notes'));
    await press(t, find.text('Save rule'));
    expect(find.textContaining('at most 1 a day'), findsOneWidget);
    await press(t, find.text('Check it against my drafts'));
    expect(find.text('Covered by this rule'), findsOneWidget);
    await press(t, find.byTooltip('Close').last);
    await press(t, find.byType(Switch));
    expect(ws.postingRules.single['paused'], isTrue);
    await close(t);
  });

  testWidgets('REL-05 a wrong post is reported from its card', (t) async {
    ws.trackRelease(title: 'Bridge short', channel: 'X', account: 'me', format: 'Text', published: DateTime.now().subtract(const Duration(hours: 2)));
    await open(t);
    await today(t, 'Channel review');
    await press(t, find.text('Posts'));
    await press(t, find.text('Report a problem'));
    await t.enterText(find.widgetWithText(TextFormField, 'What is wrong? (wrong file, wrong claim…)'), 'Wrong file');
    await t.pumpAndSettle();
    await press(t, find.text('Report and hold'));
    expect(find.text('Problem with a post'), findsOneWidget);
    await press(t, find.text('Add a task'));
    expect(ws.tasks.single['text'], contains('Bridge short'));
    await press(t, find.text('It is fixed'));
    expect(ws.openIncidents, isEmpty);
    await close(t);
  });

  testWidgets('SEC-05 the history can be searched and shows who, result and cost', (t) async {
    ws.recordAudit(actor: 'researcher', action: 'ai_reply', destination: 'Google', outcome: 'ok', cost: 'Uses your Google plan.');
    ws.recordAudit(actor: 'creator', action: 'task_added', outcome: 'ok', detail: 'Buy a lens');
    await open(t);
    await press(t, find.text('Activity').first);
    await t.enterText(find.byKey(const Key('find-action')), 'researcher google');
    await t.pumpAndSettle();
    expect(find.textContaining('Buy a lens'), findsNothing);
    await press(t, find.textContaining('Replied').last);
    expect(find.textContaining('Cost: Uses your Google plan.'), findsOneWidget);
    await close(t);
  });

  testWidgets('BRF-05 the review days are chosen from the day settings', (t) async {
    await open(t);
    await press(t, find.text('Check-ins').evaluate().isEmpty ? find.text('Up next') : find.text('Check-ins'));
    await press(t, find.byKey(const Key('weekly-day')));
    await press(t, find.text('Wednesday').last);
    expect(ws.weeklyDay, 3);
    await close(t);
  });

  testWidgets('PUB-02 a screenshot number is saved only after its day and channel are chosen', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 900);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChannelReviewPanel(
          workspace: ws,
          onChanged: () {},
          onPostSummary: (_) {},
          initialTab: 1,
          pickPicture: () async => 'stats.png',
          readPicture: (_) async => 'Views 12,480\nComments 340',
        ),
      ),
    ));
    await press(t, find.text('Choose a screenshot'));
    FilledButton save() => t.widget(find.widgetWithText(FilledButton, 'Save number'));
    await press(t, find.text('12480'));
    expect(save().onPressed, isNull);
    await press(t, find.widgetWithText(ChoiceChip, 'YouTube views'));
    expect(save().onPressed, isNull, reason: 'an undated screenshot is not saved');
    await press(t, find.text('Which day is it for?'));
    await press(t, find.text('OK'));
    await press(t, find.text('Save number'));
    expect(ws.rows('metrics').single, containsPair('count', 12480));
    await close(t);
  });
}
