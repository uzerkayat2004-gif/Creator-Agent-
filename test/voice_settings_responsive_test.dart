import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/secret_vault.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/elevenlabs.dart';
import 'package:creator_agent/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

Future<HttpServer> _fakeElevenLabsServer(
  WidgetTester tester,
  List<String> paths, {
  Completer<void>? requests,
}) async {
  final server = await tester.runAsync(() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      paths.add(request.uri.path);
      request.response.headers.contentType = ContentType.json;
      late String body;
      if (request.uri.path == '/v2/voices') {
        body = jsonEncode({
          'voices': [
            {
              'voice_id': 'v1',
              'name': 'Voice One',
              'labels': {'accent': 'American'},
            },
          ],
        });
      } else if (request.uri.path == '/v1/user/subscription') {
        request.response.statusCode = HttpStatus.forbidden;
        body = jsonEncode({
          'detail': {
            'status': 'missing_permissions',
            'message': 'missing the permission user_read',
          },
        });
      } else {
        body = '{}';
      }
      final bodyBytes = utf8.encode(body);
      request.response.contentLength = bodyBytes.length;
      request.response.add(bodyBytes);
      unawaited(request.response.close());
      if (paths.length >= 2 && requests != null && !requests.isCompleted) {
        requests.complete();
      }
    });
    return server;
  });
  return server!;
}

Future<void> _openVoiceSettings(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Settings (Ctrl+,)'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('VOICE'));
  await tester.tap(find.text('ElevenLabs').first);
  await tester.pumpAndSettle();
}

Future<void> _waitForServerRequests(
  WidgetTester tester,
  Future<void> requests,
) async {
  await tester.runAsync(() => requests.timeout(const Duration(seconds: 10)));
  await tester.pumpAndSettle();
}

Future<void> _waitForSavedKey(
  WidgetTester tester,
  AgentController ctrl,
  String key,
) async {
  await tester.runAsync(() async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (ctrl.vault.read(ElevenLabs.keyName) != key) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('ElevenLabs key was not saved.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });
  await tester.pumpAndSettle();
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

  testWidgets('a key with no User read access is saved with voices and note', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final paths = <String>[];
    final requests = Completer<void>();
    final server = await _fakeElevenLabsServer(
      tester,
      paths,
      requests: requests,
    );
    final dir = Directory.systemTemp.createTempSync('voice-settings-key-');
    final ws = Workspace(sqlite3.openInMemory());
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      autoStart: false,
      elevenLabsBaseUrl: 'http://${server.address.address}:${server.port}',
    );
    try {
      await tester.pumpWidget(CreatorApp(ws, controller: ctrl));
      await tester.pumpAndSettle();
      await _openVoiceSettings(tester);
      await tester.runAsync(() => tester.tap(find.text('Add ElevenLabs key')));
      await tester.pumpAndSettle();
      const key = 'sk_AAA-BBB_CCCDDDEEEFFF123456';
      await tester.enterText(find.byType(TextField).last, key);
      await tester.pump();
      await tester.runAsync(() => tester.tap(find.text('Validate key')));
      await tester.pumpAndSettle();
      await _waitForServerRequests(tester, requests.future);
      await _waitForSavedKey(tester, ctrl, key);

      expect(ctrl.vault.read(ElevenLabs.keyName), key);
      expect(find.text('Voice One'), findsOneWidget);
      expect(
        find.text(
          'Credits are hidden because the key has no User read access.',
        ),
        findsOneWidget,
      );
      expect(paths, ['/v2/voices', '/v1/user/subscription']);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
      await server.close(force: true);
    }
  });

  testWidgets('offline settings keep the saved key and show the error', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final paths = <String>[];
    final server = await _fakeElevenLabsServer(tester, paths);
    final baseUrl = 'http://${server.address.address}:${server.port}';
    await server.close(force: true);
    final dir = Directory.systemTemp.createTempSync('voice-settings-offline-');
    final ws = Workspace(sqlite3.openInMemory());
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      autoStart: false,
      elevenLabsBaseUrl: baseUrl,
    );
    const key = 'sk_AAAAAAAAAAAAAAAAAAAAAAAA';
    try {
      ctrl.vault.write(ElevenLabs.keyName, key);
      await SecretVault.settled;
      await tester.pumpWidget(CreatorApp(ws, controller: ctrl));
      await tester.pumpAndSettle();
      await _openVoiceSettings(tester);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();

      expect(ctrl.vault.read(ElevenLabs.keyName), key);
      expect(find.text('ElevenLabs could not be reached.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('malformed dialog input shows its format error', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final paths = <String>[];
    final server = await _fakeElevenLabsServer(tester, paths);
    final dir = Directory.systemTemp.createTempSync('voice-settings-invalid-');
    final ws = Workspace(sqlite3.openInMemory());
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      autoStart: false,
      elevenLabsBaseUrl: 'http://${server.address.address}:${server.port}',
    );
    try {
      await tester.pumpWidget(CreatorApp(ws, controller: ctrl));
      await tester.pumpAndSettle();
      await _openVoiceSettings(tester);
      await tester.tap(find.text('Add ElevenLabs key'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'not-an-api-key');
      await tester.tap(find.text('Validate key'));
      await tester.pumpAndSettle();

      expect(
        find.text('Paste the ElevenLabs API key that starts with sk_.'),
        findsOneWidget,
      );
      expect(find.text('ElevenLabs could not be reached.'), findsNothing);
      expect(ctrl.vault.read(ElevenLabs.keyName), isNull);
      expect(paths, isEmpty);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
      await server.close(force: true);
    }
  });
}
