import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

void main() {
  testWidgets('A stopped reply shows its change note when available', (tester) async {
    final dir = Directory.systemTemp.createTempSync('change-note-');
    final ws = Workspace(sqlite3.openInMemory())..chatMode = chatModeDirect;
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      engine: buildFakeEngine(FakeLink()),
      autoStart: false,
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    const note = '"ca_write_project_file" may or may not have happened. Check it before you retry.';
    ws.add('home', 'First request', me: true);
    ws.add('home', 'First stopped reply', source: 'Creator manager', state: 'aborted')
      ..['changeState'] = 'unknown'
      ..['changeNote'] = note;
    ws.add('home', 'Second request', me: true);
    ws.add('home', 'Second stopped reply', source: 'Creator manager', state: 'aborted');

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpWidget(CreatorApp(ws, controller: ctrl));
    await tester.pumpAndSettle();

    expect(find.text('Stopped'), findsNWidgets(2));
    expect(find.text(note), findsOneWidget);
    expect(find.text('First stopped reply'), findsOneWidget);
    expect(find.text('Second stopped reply'), findsOneWidget);
  });
}
