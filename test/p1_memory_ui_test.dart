import 'package:creator_agent/data/founder_checkin.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

/// The drafts, memory and check-in screens by pressing the real buttons.
void main() {
  late Workspace ws;

  Future<void> open(WidgetTester t, [Size size = const Size(1280, 800)]) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    ws.profile['name'] = 'Uzer';
    await t.pumpWidget(CreatorApp(ws));
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, Finder what) async {
    await t.ensureVisible(what);
    await t.pumpAndSettle();
    await t.tap(what);
    await t.pumpAndSettle();
  }

  Future<void> memory(WidgetTester t) async {
    await t.enterText(find.byType(TextField).last, '/memory');
    await press(t, find.byTooltip('Send message'));
  }

  Future<void> close(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    ws.dispose();
  }

  setUp(() => ws = Workspace(sqlite3.openInMemory()));

  for (final size in [const Size(1280, 800), const Size(360, 760)]) {
    testWidgets('one LinkedIn draft opens, saves and is kept $size', (t) async {
      final p = ws.saveDrafts(source: 'I cut setup to three steps.', drafts: {'LinkedIn': 'Three steps now.'}, origin: 'creator-manager', key: 'home');
      await open(t, size);
      await press(t, find.byTooltip('Edit drafts').last);
      expect(find.text('Edit LinkedIn'), findsOneWidget);
      expect(find.text('Edit X'), findsNothing);
      await t.enterText(find.byType(TextFormField).last, 'Setup is three steps.');
      await t.pumpAndSettle();
      await press(t, find.text('Save LinkedIn revision'));
      await press(t, find.text('Keep'));
      expect(p['LinkedIn'], ['Three steps now.', 'Setup is three steps.']);
      expect(ws.draftReview(p, 'LinkedIn'), 'approved');
      expect(find.textContaining('Kept · not posted'), findsOneWidget);
      expect(ws.approvals, isEmpty);
      await press(t, find.text('Correct the story'));
      await t.enterText(find.byType(TextFormField).last, 'I cut setup to four steps.');
      await press(t, find.text('Save story'));
      expect(p['source'], 'I cut setup to four steps.');
      await press(t, find.text('I posted this'));
      expect(find.text('You said you posted this'), findsOneWidget);
      expect(ws.rows('publications'), isEmpty);
      await close(t);
    });
  }

  testWidgets('the studio makes only the chosen version', (t) async {
    await open(t);
    await press(t, find.text('Draft a post').last);
    await t.enterText(find.byType(TextFormField).first, 'I made the first build.');
    await t.pumpAndSettle();
    await press(t, find.widgetWithText(FilterChip, 'LinkedIn'));
    await press(t, find.text('Make local drafts'));
    expect(FounderDrafts.draftChannels(ws.rows('posts').single), ['X']);
    await close(t);
  });

  testWidgets('a learned preference shows its evidence and can be paused', (t) async {
    for (final (i, s) in const [
      'Our release broke and I lost two days to a build error. Make a faceless video.',
      'Payments stopped working and we lost Tuesday restoring invoices. Make a faceless video.',
      'A supplier contract fell through and I had to rebuild the pricing page alone. Make a faceless video.',
    ].indexed) {
      ws.readClock = () => DateTime(2026, 3, 1 + i);
      ws.learnFromTurn('home', ws.add('home', s, me: true, origin: 'openclaw', state: 'sent'));
    }
    await open(t);
    await memory(t);
    expect(find.text('learned from 3 stories'), findsWidgets);
    expect(find.text('Learn from earlier chats'), findsOneWidget);
    await press(t, find.byTooltip('Pause. Kept, but not used until you resume it').first);
    expect(ws.memoryItems.where((m) => m['paused'] == true), hasLength(1));
    expect(find.text('paused'), findsOneWidget);
    await close(t);
  });

  testWidgets('the check-in is off, then set, paused and resumed', (t) async {
    await open(t);
    await memory(t);
    await press(t, find.text('Check-ins'));
    expect(find.textContaining('Ask at'), findsNothing);
    await press(t, find.text('Founder check-in'));
    expect(ws.eveningPrompt, isTrue);
    await press(t, find.text('Weekly'));
    expect(ws.checkInEvery, 7);
    await press(t, find.text('Pause').last);
    expect(ws.heldReason('evening', DateTime.now(), quiet: false), 'Paused by you');
    await press(t, find.text('Resume').last);
    expect(ws.heldReason('evening', DateTime.now(), quiet: false), isNull);
    expect(ws.privateDraftRule, isFalse);
    await close(t);
  });

  testWidgets('the creator corrects a message from the chat', (t) async {
    final m = ws.add('home', 'Our importer crashed and I lost the evening. Make a carousel for X.', me: true, origin: 'openclaw', state: 'sent');
    ws.learnFromTurn('home', m);
    await open(t);
    await press(t, find.byTooltip('Correct this message').first);
    expect(find.textContaining('What was learned from the old words is replaced'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).last, 'Our importer crashed and I lost the evening. Make a faceless video for X.');
    await t.pump();
    await press(t, find.text('Save correction'));
    expect('${ws.creatorChoices.single['picks']}', contains('faceless'));
    expect('${ws.creatorChoices.single['picks']}', isNot(contains('carousel')));
    expect(find.textContaining('faceless video', findRichText: true), findsWidgets);
    await close(t);
  });

  testWidgets('the check-in topic is chosen, shown and turned off', (t) async {
    final p = ws.create('Setup stories', 'Short product stories', 0);
    ws.setResearcherEnabled(p, true);
    ws.data['ideaPrompt'] = true;
    await open(t);
    await memory(t);
    await press(t, find.text('Check-ins'));
    await press(t, find.text('Look up one topic if I do not answer'));
    await t.enterText(find.byType(TextFormField).last, 'faster product setup');
    await t.pump();
    await press(t, find.text('Allow this look-up'));
    expect(ws.checkInResearch!['topic'], 'faster product setup');
    expect(find.textContaining('faster product setup'), findsWidgets);
    await press(t, find.text('Look up one topic if I do not answer'));
    expect(ws.checkInResearch, isNull);
    await close(t);
  });
}
