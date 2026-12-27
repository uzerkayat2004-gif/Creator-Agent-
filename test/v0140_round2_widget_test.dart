import 'package:creator_agent/main.dart';
import 'package:creator_agent/data/proactive.dart';
import 'package:creator_agent/ui/smooth_scroll.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  Future<void> pumpApp(WidgetTester t, Workspace w, {double scale = 1}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 800);
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(CreatorApp(w));
    await t.pumpAndSettle();
  }

  testWidgets('R8 Settings no longer exposes profile fields', (t) async {
    final w = Workspace(sqlite3.openInMemory());
    w.profile['name'] = 'Uzer';
    await pumpApp(t, w);
    await t.tap(find.byTooltip('Settings'));
    await t.pumpAndSettle();
    expect(find.text('Profile fields'), findsNothing);
    expect(find.text('Creator profile'), findsNothing);
    await t.pumpWidget(const SizedBox());
    w.dispose();
  });

  testWidgets('HUB-01 a half-written message waits in the chat where it was typed', (t) async {
    final w = Workspace(sqlite3.openInMemory());
    w.profile['name'] = 'Uzer';
    w.create('Bridge film', 'Facts', 0);
    for (var i = 0; i < 30; i++) {
      w.add('home', 'Note $i. ${'Some words to fill the line. ' * 6}', me: i.isEven);
    }
    await pumpApp(t, w);
    final state = t.state(find.byType(Desk)) as dynamic;
    final box = find.byType(TextField).last;
    await t.enterText(box, 'Half a thought about');
    ScrollController chat() => t
        .widgetList<Scrollable>(find.byType(Scrollable))
        .map((x) => x.controller)
        .whereType<SmoothScrollController>()
        .firstWhere((c) => c.hasClients && c.position.maxScrollExtent > 1000);
    chat().jumpTo(300);
    await t.pumpAndSettle();
    state.enter(w.projects.first, role: 1);
    await t.pumpAndSettle();
    expect(find.text('Half a thought about'), findsNothing);
    state.go(Scene.chat);
    await t.pumpAndSettle();
    expect(find.text('Half a thought about'), findsOneWidget);
    expect(chat().offset, closeTo(300, 1));
    await t.pumpWidget(const SizedBox());
    w.dispose();
  });

  testWidgets('R12 quick actions do not expose What I remember', (t) async {
    final w = Workspace(sqlite3.openInMemory());
    w.profile['name'] = 'Uzer';
    final saved = w.saveMemory(
      category: 'decision',
      text: 'Old cricket stream ran at night.',
      reason: 'Planning surfaced the cricket stream.',
    );
    await pumpApp(t, w);
    await t.tap(find.byTooltip('Create or quick actions'));
    await t.pumpAndSettle();
    expect(find.textContaining('What I remember'), findsNothing);
    w.saveMemory(
      category: 'decision',
      text: 'Cricket streams now start in the morning.',
      supersedesId: saved['id'].toString(),
    );
    w.save();
    expect(w.searchMemory(query: 'cricket').single['text'], contains('morning'));
    await t.pumpWidget(const SizedBox());
    w.dispose();
  });

  testWidgets('R31 R55 open the same project from chat, list, and search', (t) async {
    final w = Workspace(sqlite3.openInMemory());
    w.profile['name'] = 'Uzer';
    final project = w.create('Football notes', 'Kit history', 0);
    await pumpApp(t, w);
    await t.enterText(find.byType(TextField).last, 'open the football project');
    await t.tap(find.byTooltip('Send message'));
    await t.pumpAndSettle();
    expect(find.text('Football notes'), findsWidgets);

    await t.tap(find.byTooltip('Back to chat'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(TextButton, 'Projects'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'Football');
    await t.pumpAndSettle();
    await t.tap(find.text('Football notes').last);
    await t.pumpAndSettle();
    expect(w.active.single['id'], project['id']);

    expect(find.widgetWithText(TextButton, 'Activity'), findsNothing);
    final state = t.state(find.byType(Desk)) as dynamic;
    state.go(Scene.activity);
    await t.pumpAndSettle();
    expect(find.widgetWithText(TextButton, 'Chat'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    w.dispose();
  });

  testWidgets('R32 rejecting a repetitive idea is visible', (t) async {
    final w = Workspace(sqlite3.openInMemory());
    w.profile['name'] = 'Uzer';
    w.post('Launch the football kit history short this week', 'x', 'li', 'local', 'home');
    w.addIdea(
      title: 'Launch the football kit history short this week',
      reason: 'Same launch angle as the last post.',
    );
    await pumpApp(t, w);
    await t.tap(find.byTooltip('Create or quick actions'));
    await t.pumpAndSettle();
    expect(find.text('Ideas'), findsNothing);
    final verdict = w.evaluateIdeaAngle('Launch the football kit history short this week');
    expect(verdict['rejected'], true);
    await t.pumpWidget(const SizedBox());
    w.dispose();
  });

  testWidgets('R60 quick actions omit Channel review', (t) async {
    final w = Workspace(sqlite3.openInMemory());
    w.profile['name'] = 'Uzer';
    w.data['quietHoursStart'] = 0;
    w.data['quietHoursEnd'] = 0;
    await pumpApp(t, w);
    await t.tap(find.byTooltip('Create or quick actions'));
    await t.pumpAndSettle();
    expect(find.text('Channel review'), findsNothing);
    await t.pumpWidget(const SizedBox());
    w.dispose();
  });

  testWidgets('R62 keyboard and large text can approve a sample item', (t) async {
    final w = Workspace(sqlite3.openInMemory());
    w.profile['name'] = 'Uzer';
    w.createApproval(
      action: 'publish',
      destination: 'YouTube',
      contentVersion: 'v1',
      preview: 'Private Roman roads cut',
    );
    await pumpApp(t, w, scale: 1.8);
    final review = find.text('Review approvals');
    await t.ensureVisible(review);
    await t.pumpAndSettle();
    await t.tap(review);
    await t.pumpAndSettle();
    expect(find.text('Approvals & decisions'), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('Approve publish')), findsWidgets);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    final approve = find.text('Approve');
    await t.ensureVisible(approve);
    await t.tap(approve);
    await t.pumpAndSettle();
    expect(w.approvals.single['status'], 'approved');
    await t.pumpWidget(const SizedBox());
    w.dispose();
  });

  testWidgets('R53 quick capture saves a private note', (t) async {
    final w = Workspace(sqlite3.openInMemory());
    w.profile['name'] = 'Uzer';
    await pumpApp(t, w);
    await t.tap(find.byTooltip('Create or quick actions'));
    await t.pumpAndSettle();
    await t.tap(find.text('Quick capture'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Saved a snag from the Android build.');
    await t.tap(find.text('Save privately'));
    await t.pumpAndSettle();
    expect(w.captures.single['story'], contains('Android build'));
    expect(w.messages('home').last['body'], contains('Saved privately'));
    await t.pumpWidget(const SizedBox());
    w.dispose();
  });
}
