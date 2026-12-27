import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  for (final size in [const Size(1280, 720), const Size(360, 720)]) {
    testWidgets('Voice settings render at ${size.width} px', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = size.width < 500
          ? 1.25
          : 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final dir = Directory.systemTemp.createTempSync('voice-settings-ui-');
      final ws = Workspace(sqlite3.openInMemory());
      final ctrl = AgentController(
        workspace: ws,
        dataDir: dir.path,
        autoStart: false,
      );
      try {
        await tester.pumpWidget(CreatorApp(ws, controller: ctrl));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Settings (Ctrl+,)'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('VOICE'));
        expect(find.text('ElevenLabs'), findsOneWidget);
        expect(find.text('Not set up'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        ctrl.dispose();
        ws.dispose();
        dir.deleteSync(recursive: true);
      }
    });
  }
}
