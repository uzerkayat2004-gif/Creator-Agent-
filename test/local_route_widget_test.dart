import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

/// The real app window: with "ask before sending to the AI" on, a normal
/// message opens the send-to-AI review. An offline-only message and a
/// "which one?" message must not: they are answered on the device.
void main() {
  testWidgets('offline-only and which-one messages never reach the AI send step', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 760);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    final link = FakeLink();
    final engine = FakeEngine(link);
    final dir = Directory.systemTemp.createTempSync('ca-local-route-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeReview;
    ws.data['activeOpenClawModel'] = 'openai/default';
    ws.create('Alpha launch', 'Video', 0);
    ws.create('Beta recap', 'Short', 0);
    ws.task('Film the intro');
    final ctrl = AgentController(workspace: ws, dataDir: dir.path, engine: engine, autoStart: false);
    link.onFrame = (f) {
      if (f['method'] == 'chat.send') link.push({'type': 'res', 'id': f['id'], 'ok': true, 'payload': {'runId': 'w', 'status': 'started'}});
    };
    int sent() => link.sent.where((f) => f['method'] == 'chat.send').length;
    final review = find.text('Send to your AI?');

    try {
      await engine.connect();
      await t.pumpWidget(CreatorApp(ws, controller: ctrl));
      await t.pumpAndSettle();

      Future<void> type(String s) async {
        await t.enterText(find.byType(TextField).last, s);
        await t.tap(find.byTooltip('Send message'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 80));
        await t.pump(const Duration(milliseconds: 80));
      }

      // Control: a normal message does open the review, and nothing is sent yet.
      await type('Give me three hooks about street food');
      expect(review, findsOneWidget);
      expect(sent(), 0);
      Navigator.of(t.element(review)).pop();
      await t.pumpAndSettle();
      expect(review, findsNothing);
      final before = ws.messages('home').length;

      // Offline only: answered from saved data, no review, nothing sent.
      await type('Offline only: what tasks do I have?');
      expect(review, findsNothing);
      expect(sent(), 0);
      expect(ws.messages('home').length, before + 3);
      expect(ws.messages('home').last['origin'], 'local');
      expect(ws.messages('home').last['body'], contains('Film the intro'));
      expect(find.textContaining('Film the intro', findRichText: true), findsWidgets);

      // Offline only with no saved answer: kept on the device, said plainly.
      await type('Stay offline. Write me a script about street food');
      expect(review, findsNothing);
      expect(sent(), 0);
      expect(ws.messages('home').last['origin'], 'local');

      // Two plausible targets: one question on screen, no review, nothing sent.
      await type('Do the second one');
      expect(review, findsNothing);
      expect(sent(), 0);
      final asked = '${ws.messages('home').last['body']}';
      expect(asked, allOf(startsWith('Which one'), contains('Alpha launch'), contains('Beta recap')));
      expect(find.textContaining('Which one do you mean', findRichText: true), findsOneWidget);

      // The answer resumes the original request, and only now is the AI step reached.
      await type('Beta recap');
      expect(review, findsOneWidget);
      expect(sent(), 0);
      await t.pumpAndSettle();
      final go = find.widgetWithText(FilledButton, 'Send message');
      await t.ensureVisible(go);
      await t.pumpAndSettle();
      await t.tap(go);
      await t.pump();
      await t.pump(const Duration(milliseconds: 80));
      await t.pump(const Duration(milliseconds: 80));
      expect(sent(), 1, reason: '${ws.messages('home').reversed.take(3).map((m) => '${m['state']}:${m['body']}').toList()}');
      final prompt = link.sent.lastWhere((f) => f['method'] == 'chat.send')['params']['message'] as String;
      expect(prompt, allOf(contains('Do the second one'), contains('Beta recap')));
      expect(ws.messages('home').where((m) => '${m['body']}'.startsWith('Which one')), hasLength(1));

      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    } finally {
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
