import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/platform/voice_call.dart';
import 'package:creator_agent/ui/call_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

class _UnavailableCall extends ChangeNotifier implements CallSession {
  _UnavailableCall(this.ctrl, this.note);

  @override
  final AgentController ctrl;
  @override
  final String note;
  @override
  CallPhase phase = CallPhase.unavailable;
  @override
  String heard = '';
  @override
  String voiceLabel = 'ElevenLabs voice';

  @override
  Future<void> start() async {}

  @override
  Future<void> end() async {}

  @override
  Future<void> stopSpeaking() async {}

  @override
  Future<void> toggleMute() async {}
}

void main() {
  testWidgets('failed call title is specific and End call always closes it', (
    tester,
  ) async {
    final workspace = Workspace(sqlite3.openInMemory());
    final ctrl = AgentController(
      workspace: workspace,
      dataDir: 'unused',
      autoStart: false,
    );
    try {
      for (final (note, title) in [
        ('The key is missing convai_write.', "Call couldn't start"),
        ('Microphone permission was denied.', 'No microphone'),
      ]) {
        final call = _UnavailableCall(ctrl, note);
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => CallScreen(call: call, onApprovals: () {}),
                  ),
                  child: const Text('Open call'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open call'));
        await tester.pumpAndSettle();

        expect(find.text(title), findsOneWidget);
        expect(find.text(note), findsOneWidget);
        await tester.tap(find.text('End call'));
        await tester.pumpAndSettle();

        expect(find.text(title), findsNothing);
        expect(find.text('Open call'), findsOneWidget);
      }
    } finally {
      await tester.pumpWidget(const SizedBox());
      ctrl.dispose();
      workspace.dispose();
    }
  });
}
