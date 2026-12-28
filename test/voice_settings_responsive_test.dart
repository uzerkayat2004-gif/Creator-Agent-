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
  bool Function()? hasUserRead,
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
              'name': 'Voice One - Warm, conversational',
              'labels': {'accent': 'American'},
            },
          ],
        }),
      );
    } else if (url.path == '/v1/user/subscription') {
      response = hasUserRead?.call() == true
          ? (
              HttpStatus.ok,
              jsonEncode({
                'tier': 'creator',
                'character_count': 1000000,
                'character_limit': 1001234,
              }),
            )
          : (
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
  await tester.ensureVisible(find.text('Voice'));
  await tester.tap(find.text('Voice').first);
  await tester.pumpAndSettle();
}

Future<void> _openVoiceSettings(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Settings'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('PHONE'));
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
        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Voice'));
        expect(find.text('Voice'), findsOneWidget);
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
      var hasUserRead = false;
      final dir = Directory.systemTemp.createTempSync('voice-settings-key-');
      final ws = Workspace(sqlite3.openInMemory());
      final ctrl = AgentController(
        workspace: ws,
        dataDir: dir.path,
        autoStart: false,
        elevenLabsTransport: _fakeElevenLabsTransport(
          paths,
          isOffline: () => offline,
          hasUserRead: () => hasUserRead,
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
        expect(find.text('ElevenLabs connected'), findsOneWidget);
        expect(find.text("Credits aren't shown for this key."), findsOneWidget);
        expect(find.text('Voice One'), findsOneWidget);
        expect(find.text('Voiceover quality'), findsOneWidget);
        expect(find.text('Natural — Multilingual v2'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('elevenlabs-voice-picker')));
        await tester.pumpAndSettle();
        expect(
          find.text('Warm, conversational · American'),
          findsOneWidget,
        );
        await tester.tap(find.text('Voice One').last);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('elevenlabs-quality-picker')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Most expressive — v3'), findsOneWidget);
        expect(find.text('Fastest — Flash v2.5'), findsOneWidget);
        await tester.tap(find.text('Fastest — Flash v2.5'));
        await tester.pumpAndSettle();
        expect(
          (ws.data['voice'] as Map)['model'],
          'eleven_flash_v2_5',
        );
        expect(paths, ['/v2/voices?page_size=100', '/v1/user/subscription']);

        await _closeTopDialog(tester);
        offline = true;
        await _openVoiceSettings(tester);
        expect(ctrl.vault.read(ElevenLabs.keyName), key);
        expect(find.text('ElevenLabs could not be reached.'), findsOneWidget);
        expect(find.text('ElevenLabs connected'), findsOneWidget);
        expect(find.text("Credits aren't shown for this key."), findsOneWidget);

        await tester.tap(find.text('Remove key'));
        await tester.pumpAndSettle();
        expect(ctrl.vault.read(ElevenLabs.keyName), isNull);
        hasUserRead = true;
        offline = false;
        await tester.tap(find.text('Add ElevenLabs key'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, key);
        await tester.pump();
        await tester.tap(find.text('Validate key'));
        await tester.pumpAndSettle();
        expect(find.text('1,234 characters left this month'), findsOneWidget);
        await _closeTopDialog(tester);
        await _closeSettingsDialogs(tester);
        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();
        expect(find.text('1,234 characters left this month'), findsOneWidget);
        await _openElevenLabsPanel(tester);
        await tester.tap(find.text('Remove key'));
        await tester.pumpAndSettle();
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
