import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/monid_client.dart';
import 'package:creator_agent/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'disconnected research settings stay under Accounts and show no switches',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final directory = Directory.systemTemp.createTempSync('monid-settings-');
      final workspace = Workspace(sqlite3.openInMemory());
      final controller = AgentController(
        workspace: workspace,
        dataDir: directory.path,
        autoStart: false,
      );
      try {
        await tester.pumpWidget(CreatorApp(workspace, controller: controller));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();

        final accounts = find.text('ACCOUNTS');
        final voice = find.text('Voice');
        final researchSources = find.text('Research sources');
        expect(accounts, findsOneWidget);
        expect(voice, findsOneWidget);
        expect(researchSources, findsOneWidget);
        expect(find.text('Monid public research'), findsNothing);
        expect(find.text('Enable Monid for manual research'), findsNothing);
        expect(
          tester.getTopLeft(accounts).dy,
          lessThan(tester.getTopLeft(voice).dy),
        );
        expect(
          tester.getTopLeft(voice).dy,
          lessThan(tester.getTopLeft(researchSources).dy),
        );
        expect(find.text('Monid · Not connected'), findsOneWidget);

        await tester.ensureVisible(researchSources);
        await tester.tap(researchSources);
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Monid adds public YouTube, TikTok and Reddit lookups. It uses public research and free lookups only.',
          ),
          findsOneWidget,
        );
        expect(find.text('Not connected'), findsOneWidget);
        expect(find.text('Add key'), findsOneWidget);
        expect(find.byType(SwitchListTile), findsNothing);
        expect(find.byType(Switch), findsNothing);
        expect(find.text('Check connection'), findsNothing);
        expect(find.text('Replace key'), findsNothing);
        expect(find.text('Disconnect'), findsNothing);

        await tester.tap(find.text('Add key'));
        await tester.pumpAndSettle();
        final keyField = tester.widget<TextField>(
          find.byKey(const ValueKey('monid-api-key-input')),
        );
        expect(keyField.obscureText, isTrue);
        expect(find.text('Check and save'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
        workspace.dispose();
        directory.deleteSync(recursive: true);
      }
    },
  );

  testWidgets('connected research settings expose the two safe controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final directory = Directory.systemTemp.createTempSync(
      'monid-connected-settings-',
    );
    final workspace = Workspace(sqlite3.openInMemory());
    final controller = AgentController(
      workspace: workspace,
      dataDir: directory.path,
      autoStart: false,
    );
    controller.vault.write(
      MonidClient.keyName,
      'monid_test_SYNTHETIC_CONNECTED',
    );
    try {
      await tester.pumpWidget(CreatorApp(workspace, controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Research sources'));
      await tester.pumpAndSettle();

      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('Check connection'), findsOneWidget);
      expect(find.text('Replace key'), findsOneWidget);
      expect(find.text('Disconnect'), findsOneWidget);
      final manual = tester.widget<SwitchListTile>(
        find.widgetWithText(
          SwitchListTile,
          'Use Monid when I ask for research',
        ),
      );
      final scheduled = tester.widget<SwitchListTile>(
        find.widgetWithText(
          SwitchListTile,
          'Allow scheduled checks to use Monid',
        ),
      );
      expect(manual.value, isTrue);
      expect(scheduled.value, isFalse);
      expect(
        find.text('Manual research always stays available'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      workspace.dispose();
      directory.deleteSync(recursive: true);
    }
  });
}
