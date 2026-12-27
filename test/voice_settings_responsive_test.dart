import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/elevenlabs.dart';
import 'package:creator_agent/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

ElevenLabsTransport _fakeElevenLabsTransport(
  List<String> paths, {
  bool Function()? isOffline,
}) {
  return (method, url, key, body) async {
    paths.add('${url.path}${url.hasQuery ? '?${url.query}' : ''}');
    if (isOffline?.call() ?? false) {
      throw SocketException('ElevenLabs is offline.');
    }
    late (int, String) response;
    if (url.path == '/v2/voices') {
      response = (
        HttpStatus.ok,
        jsonEncode({
          'voices': [
            {
              'voice_id': 'v1',
              'name': 'Voice One',
              'labels': {'accent': 'American'},
            },
          ],
        }),
      );
    } else if (url.path == '/v1/user/subscription') {
      response = (
        HttpStatus.forbidden,
        jsonEncode({
          'detail': {
            'status': 'missing_permissions',
            'message': 'missing the permission user_read',
          },
        }),
      );
    } else {
      response = (HttpStatus.notFound, '{}');
    }
    return response;
  };
}

Future<void> _openElevenLabsPanel(WidgetTester tester) async {
  await tester.ensureVisible(find.text('ElevenLabs'));
  await tester.tap(find.text('ElevenLabs').first);
  await tester.pumpAndSettle();
}

Future<void> _openVoiceSettings(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Settings (Ctrl+,)'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('VOICE'));
  await _openElevenLabsPanel(tester);
}

Future<void> _closeTopDialog(WidgetTester tester) async {
  final closeButton = find.byTooltip('Close');
  if (closeButton.evaluate().isNotEmpty) {
    await tester.tap(closeButton.first);
    await tester.pumpAndSettle();
  }
}

Future<void> _closeSettingsDialogs(WidgetTester tester) async {
  var count = find.byTooltip('Close').evaluate().length;
  while (count > 0) {
    await _closeTopDialog(tester);
    final nextCount = find.byTooltip('Close').evaluate().length;
    if (nextCount >= count) break;
    count = nextCount;
  }
}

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

  group('Voice settings with fake transport', () {
    testWidgets('validation, offline settings, and malformed input', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final paths = <String>[];
      var offline = false;
      final dir = Directory.systemTemp.createTempSync('voice-settings-key-');
      final ws = Workspace(sqlite3.openInMemory());
      final ctrl = AgentController(
        workspace: ws,
        dataDir: dir.path,
        autoStart: false,
        elevenLabsTransport: _fakeElevenLabsTransport(
          paths,
          isOffline: () => offline,
        ),
      );
      try {
        await tester.pumpWidget(CreatorApp(ws, controller: ctrl));
        await tester.pumpAndSettle();
        await _openVoiceSettings(tester);
        await tester.tap(find.text('Add ElevenLabs key'));
        await tester.pumpAndSettle();
        const key = 'sk_AAA-BBB_CCCDDDEEEFFF123456';
        await tester.enterText(find.byType(TextField).last, key);
        await tester.pump();
        await tester.tap(find.text('Validate key'));
        await tester.pumpAndSettle();

        expect(ctrl.vault.read(ElevenLabs.keyName), key);
        expect(find.text('Voice One · American'), findsOneWidget);
        expect(
          find.text(
            'Credits are hidden because the key has no User read access.',
          ),
          findsOneWidget,
        );
        expect(paths, ['/v2/voices?page_size=100', '/v1/user/subscription']);

        await _closeTopDialog(tester);
        offline = true;
        await _openVoiceSettings(tester);
        expect(ctrl.vault.read(ElevenLabs.keyName), key);
        expect(find.text('ElevenLabs could not be reached.'), findsOneWidget);

        await tester.tap(find.text('Remove key'));
        await tester.pumpAndSettle();
        expect(ctrl.vault.read(ElevenLabs.keyName), isNull);
        final requestsBeforeMalformedInput = paths.length;
        await tester.tap(find.text('Add ElevenLabs key'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'not-an-api-key');
        await tester.pump();
        await tester.tap(find.text('Validate key'));
        await tester.pumpAndSettle();

        expect(
          find.text('Paste the ElevenLabs API key that starts with sk_.'),
          findsOneWidget,
        );
        expect(find.text('ElevenLabs could not be reached.'), findsNothing);
        expect(ctrl.vault.read(ElevenLabs.keyName), isNull);
        expect(paths, hasLength(requestsBeforeMalformedInput));
        expect(tester.takeException(), isNull);
      } finally {
        await _closeSettingsDialogs(tester);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        ctrl.dispose();
        ws.dispose();
        dir.deleteSync(recursive: true);
      }
    });
  });
}
