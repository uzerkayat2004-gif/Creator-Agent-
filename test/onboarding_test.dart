import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/ui/onboarding.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets('an in-progress interview does not auto-open on launch', (t) async {
    final ws = Workspace(sqlite3.openInMemory());
    ws.data['interview'] = {'name': 'Ari'};
    ws.data['interviewStep'] = 2;

    await t.pumpWidget(CreatorApp(ws, autoStart: true));
    await t.pump(const Duration(milliseconds: 250));

    expect(find.textContaining('Setup · Step'), findsNothing);

    await t.pumpWidget(const SizedBox());
    ws.dispose();
  });

  testWidgets('ACC-02 setup resumes after a restart and keeps every answer', (t) async {
    final db = sqlite3.openInMemory();
    var ws = Workspace(db);
    Future<void> open() async {
      await t.pumpWidget(MaterialApp(
        home: Scaffold(body: OnboardingDialog(key: UniqueKey(), workspace: ws, onSaved: () {})),
      ));
      await t.pumpAndSettle();
    }

    const answers = ['Ari', 'I make history Shorts', 'X, LinkedIn, YouTube', 'Curious adults', 'Two Shorts', 'IST, 09:00',
      'Find clients', 'Roman roads', 'Dry', 'Warm', 'Calm', 'Plain', 'Research', 'Zephyr'];
    const keys = ['name', 'professional', 'channels', 'audience', 'week', 'hours', 'founder', 'youtube', 'xVoice',
      'linkedinTone', 'historyNarration', 'voice', 'support', 'private'];
    await open();
    for (var i = 0; i < answers.length; i++) {
      await t.enterText(find.byType(TextField), answers[i]);
      if (i == 5) {
        // Closed halfway through an answer, then opened again from saved data.
        await t.pumpWidget(const SizedBox());
        ws = Workspace(db);
        await open();
        expect(find.text('IST, 09:00'), findsOneWidget);
        expect(find.textContaining('Step 6 of'), findsOneWidget);
      }
      await t.tap(find.text(i == answers.length - 1 ? 'Review summary' : 'Next'));
      await t.pumpAndSettle();
    }
    expect(find.text('Zephyr'), findsNothing, reason: 'Private words stay hidden in the summary');
    await t.tap(find.text('Save profile'));
    await t.pumpAndSettle();
    for (var i = 0; i < keys.length; i++) {
      expect('${ws.profile[keys[i]]}', contains(answers[i]), reason: keys[i]);
    }
    expect(ws.data['interview'], isNull);
    await t.pumpWidget(const SizedBox());
    ws.dispose();
  });
}
