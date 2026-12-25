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

const googleLink =
    'https://accounts.google.com/o/oauth2/auth?redirect_uri=https%3A%2F%2Fantigravity.google%2Foauth-callback&state=local_fixture&code_challenge=fixture&code_challenge_method=S256&response_type=code';
const callback =
    'https://antigravity.google/oauth-callback?state=local_fixture&code=example%2Fcode';

class FixtureBackend extends AccountBackend {
  const FixtureBackend({this.signedIn = true});
  @override
  Future<List<String>> googleModels() async => [
    'gemini-helium-low',
    'gemini-helium-high',
  ];
  final bool signedIn;

  @override
  Future<Connection> status(Account account) async =>
      signedIn ? Connection.signedIn : Connection.signedOut;
}

void main() {
  test('Only the official login and the current callback are accepted', () {
    final url = Uri.parse(googleLink);
    expect(allowedLogin(Account.google, url), true);
    expect(
      allowedLogin(
        Account.google,
        url.replace(host: 'accounts.google.com.example.com'),
      ),
      false,
    );
    expect(
      allowedLogin(
        Account.codex,
        Uri.parse('https://auth.openai.com/codex/device?extra=1'),
      ),
      false,
    );
    expect(googleCode(callback, url), 'example/code');
    expect(
      googleCode(callback.replaceFirst('local_fixture', 'wrong'), url),
      null,
    );
    expect(
      googleCode(
        callback.replaceFirst('antigravity.google', 'example.com'),
        url,
      ),
      null,
    );
    expect(googleCode('example\ncode', url), null);
  });

  testWidgets(
    'ModelPanel clearly separates Gateway, auth, model availability, and last request',
    (tester) async {
      tester.view.physicalSize = const Size(1120, 930);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dir = Directory.systemTemp.createTempSync('ca-models-ui-');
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
                backend: const FixtureBackend(),
                onChanged: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('1 · OpenClaw Gateway'), findsNothing);
        expect(find.text('Models & OpenClaw Gateway'), findsNothing);
        expect(find.text('Advanced / Diagnostics'), findsOneWidget);
        expect(find.text('2 · ChatGPT / Codex'), findsOneWidget);
        expect(find.text('3 · Model Selection'), findsOneWidget);
        expect(find.text('4 · Last Successful Request'), findsOneWidget);
        expect(find.text('Review every message'), findsOneWidget);
        expect(find.text('Send directly on Enter'), findsOneWidget);
        expect(find.text('Google Antigravity'), findsOneWidget);
        final picker = find.byType(DropdownButtonFormField<String>);
        await tester.ensureVisible(picker);
        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.text('gemini-helium-low').last);
        await tester.pumpAndSettle();
        expect(ctrl.activeModel, 'antigravity-cli/gemini-helium-low');
        final off = find.text('Stop using Google');
        await tester.ensureVisible(off);
        await tester.tap(off);
        await tester.pumpAndSettle();
        expect(ctrl.activeModel, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        ctrl.dispose();
        ws.dispose();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
