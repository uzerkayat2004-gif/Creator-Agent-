import 'dart:io';

import 'package:creator_agent/accounts.dart';
import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/connect.dart';
import 'package:creator_agent/openclaw_runtime.dart';
import 'package:creator_agent/openclaw_secrets.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

class _OfflineRuntime extends OpenClawRuntime {
  _OfflineRuntime({required super.dataDir, required super.vault});
  @override
  OpenClawPaths? locate() => null;
}

class _QuietBackend extends AccountBackend {
  const _QuietBackend();

  @override
  Future<Connection> status(Account account) async => Connection.missing;

  @override
  Future<List<String>> googleModels() async => const [];
}

void main() {
  testWidgets('Models dialog keeps providers and hides the local engine until Advanced', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1120, 930);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dir = Directory.systemTemp.createTempSync('ca-engine-ui-');
    final ws = Workspace(sqlite3.openInMemory());
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      runtime: _OfflineRuntime(
        dataDir: dir.path,
        vault: SecretVault('${dir.path}\\openclaw'),
      ),
      autoStartRuntime: false,
    );

    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ModelPanel(
              controller: ctrl,
              backend: const _QuietBackend(),
              onChanged: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 · OpenClaw Gateway'), findsNothing);
      expect(find.text('2 · ChatGPT / Codex'), findsOneWidget);
      expect(find.text('Google Antigravity'), findsOneWidget);
      expect(find.text('3 · Model Selection'), findsOneWidget);
      expect(find.text('Local engine'), findsNothing);
      expect(find.text('Restart'), findsNothing);
      expect(find.text('Copy logs'), findsNothing);

      await tester.ensureVisible(find.text('Advanced / Diagnostics'));
      await tester.tap(find.text('Advanced / Diagnostics'));
      await tester.pumpAndSettle();

      expect(find.text('Local engine'), findsOneWidget);
      expect(find.text('Restart'), findsOneWidget);
      expect(find.text('Copy logs'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  test('engine stays quiet until retries are exhausted', () {
    final dir = Directory.systemTemp.createTempSync('ca-engine-flag-');
    final ws = Workspace(sqlite3.openInMemory());
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      runtime: _OfflineRuntime(
        dataDir: dir.path,
        vault: SecretVault('${dir.path}\\openclaw'),
      ),
      autoStartRuntime: false,
    );
    expect(ctrl.engineDownAfterRetries, isFalse);
    ctrl.engineDownAfterRetries = true;
    expect(ctrl.engineDownAfterRetries, isTrue);
    ctrl.dispose();
    ws.dispose();
    dir.deleteSync(recursive: true);
  });
}
