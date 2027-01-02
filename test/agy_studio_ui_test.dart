import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/ui/agy_studio_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

class _FakeAgyBackend extends AccountBackend {
  _FakeAgyBackend(this.statusToReturn);

  AntigravityStatus statusToReturn;
  final List<bool> forceCalls = [];

  @override
  Future<AntigravityStatus> inspectAntigravity({bool force = false}) async {
    forceCalls.add(force);
    return statusToReturn;
  }
}

AntigravityStatus _readyStatus({
  List<String> mcpServers = const ['creator', 'zapier', 'mobbin'],
  int pluginCount = 5,
  int enabledPluginCount = 3,
  String? error,
}) =>
    AntigravityStatus(
      installed: true,
      executablePath: r'C:\Users\Test\AppData\Local\CreatorAgent\runtime\agy.exe',
      version: '1.6.7',
      signedIn: true,
      supportsSettings: true,
      pluginCount: pluginCount,
      enabledPluginCount: enabledPluginCount,
      mcpServers: mcpServers,
      error: error,
    );

void main() {
  Future<({Directory dir, Workspace ws, AgentController ctrl, _FakeAgyBackend backend})>
  setupCard(AntigravityStatus status) async {
    final dir = Directory.systemTemp.createTempSync('ca-agy-ui-');
    final ws = Workspace(sqlite3.openInMemory());
    final backend = _FakeAgyBackend(status);
    final engine = CreatorEngine(dataDir: dir.path, backend: backend);
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      engine: engine,
      autoStart: false,
    );
    return (dir: dir, ws: ws, ctrl: ctrl, backend: backend);
  }

  Future<void> teardownCard(
    WidgetTester tester,
    ({Directory dir, Workspace ws, AgentController ctrl, _FakeAgyBackend backend}) h,
  ) async {
    await tester.pumpWidget(const SizedBox());
    h.ctrl.dispose();
    h.ws.dispose();
    if (h.dir.existsSync()) h.dir.deleteSync(recursive: true);
  }

  Widget wrapCard(
    AgentController ctrl, {
    required VoidCallback onOpenGoogleSignIn,
    VoidCallback? onChanged,
  }) =>
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: AgyStudioCard(
              controller: ctrl,
              onOpenGoogleSignIn: onOpenGoogleSignIn,
              onChanged: onChanged,
            ),
          ),
        ),
      );

  void useDesktopViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('renders Ready badge, plugin count, sanitized MCP names, and Manage account', (tester) async {
    useDesktopViewport(tester);
    final h = await setupCard(
      _readyStatus(
        mcpServers: const [
          'creator',
          'zapier',
          'https://secret.example.com/mcp',
          'user@example.com',
          'server=tok_123',
          'hdr:value',
          'my_bearer_helper',
          'api_token_srv',
          'secret_vault',
          'a_name_that_is_definitely_longer_than_forty_characters_long',
        ],
      ),
    );
    var signInTapped = 0;
    try {
      await tester.pumpWidget(wrapCard(h.ctrl, onOpenGoogleSignIn: () => signInTapped++));
      await tester.pumpAndSettle();

      expect(find.text('Ready'), findsOneWidget);
      expect(find.text('3 enabled of 5'), findsOneWidget);
      expect(find.text('creator'), findsOneWidget);
      expect(find.text('zapier'), findsOneWidget);
      expect(find.text('Manage account'), findsOneWidget);
      expect(find.text('Sign in to Antigravity'), findsNothing);

      // No URLs, emails, tokens, or dirty server names may render.
      expect(find.textContaining('secret.example.com'), findsNothing);
      expect(find.textContaining('user@example.com'), findsNothing);
      expect(find.textContaining('tok_123'), findsNothing);
      expect(find.textContaining('hdr:value'), findsNothing);
      expect(find.textContaining('bearer'), findsNothing);
      expect(find.textContaining('api_token'), findsNothing);
      expect(find.textContaining('secret_vault'), findsNothing);
      expect(find.textContaining('longer_than_forty'), findsNothing);

      await tester.tap(find.text('Manage account'));
      expect(signInTapped, 1);
      expect(tester.takeException(), isNull);
    } finally {
      await teardownCard(tester, h);
    }
  });

  testWidgets('renders Sign in needed, Not installed, Update needed, and Off badges cleanly', (tester) async {
    useDesktopViewport(tester);

    // Sign in needed + error redaction
    final h1 = await setupCard(
      const AntigravityStatus(
        installed: true,
        executablePath: r'C:\Users\Test\AppData\Local\CreatorAgent\runtime\agy.exe',
        version: '1.6.7',
        signedIn: false,
        supportsSettings: true,
        pluginCount: 2,
        enabledPluginCount: 1,
        error: 'Auth failed for alice@example.com at https://auth.example.com Bearer sk_live_secret_token_999999999999',
      ),
    );
    var signInTapped = 0;
    try {
      await tester.pumpWidget(wrapCard(h1.ctrl, onOpenGoogleSignIn: () => signInTapped++));
      await tester.pumpAndSettle();

      expect(find.text('Sign in needed'), findsOneWidget);
      expect(find.text('Sign in to Antigravity'), findsOneWidget);
      expect(find.textContaining('alice@example.com'), findsNothing);
      expect(find.textContaining('https://auth.example.com'), findsNothing);
      expect(find.textContaining('sk_live_secret_token'), findsNothing);
      await tester.tap(find.text('Sign in to Antigravity'));
      expect(signInTapped, 1);

      // Not installed
      h1.backend.statusToReturn = const AntigravityStatus(
        installed: false,
        signedIn: false,
        supportsSettings: false,
        pluginCount: 0,
        enabledPluginCount: 0,
      );
      await tester.tap(find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('Not installed'), findsNWidgets(2));
      expect(h1.backend.forceCalls.last, isTrue);

      // Update needed
      h1.backend.statusToReturn = const AntigravityStatus(
        installed: true,
        executablePath: r'C:\Users\Test\AppData\Local\CreatorAgent\runtime\agy.exe',
        version: '1.4.2',
        signedIn: true,
        supportsSettings: false,
        pluginCount: 0,
        enabledPluginCount: 0,
      );
      await tester.tap(find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('Update needed'), findsOneWidget);

      // Off (via main toggle)
      final mainSwitch = find.widgetWithText(SwitchListTile, 'Full Antigravity CLI for projects');
      await tester.tap(mainSwitch);
      await tester.pumpAndSettle();
      expect(find.text('Off'), findsOneWidget);
      expect(h1.ctrl.agyStudioEnabled, isFalse);
      expect(tester.takeException(), isNull);
    } finally {
      await teardownCard(tester, h1);
    }
  });

  testWidgets('toggles persist via setAgyStudio, disable sub-switches when off, and Refresh forces probe', (tester) async {
    useDesktopViewport(tester);
    final h = await setupCard(_readyStatus());
    var changes = 0;
    try {
      await tester.pumpWidget(
        wrapCard(
          h.ctrl,
          onOpenGoogleSignIn: () {},
          onChanged: () => changes++,
        ),
      );
      await tester.pumpAndSettle();

      // Initial non-forced probe
      expect(h.backend.forceCalls, [false]);

      final mainFinder = find.widgetWithText(SwitchListTile, 'Full Antigravity CLI for projects');
      final mcpFinder = find.widgetWithText(SwitchListTile, 'Use connected Antigravity MCP servers & plugins');
      final sandboxFinder = find.widgetWithText(SwitchListTile, 'Windows sandbox');

      // Initially enabled: both sub-switches active
      expect(tester.widget<SwitchListTile>(mcpFinder).onChanged, isNotNull);
      expect(tester.widget<SwitchListTile>(sandboxFinder).onChanged, isNotNull);

      // Toggle MCP off & sandbox on
      await tester.tap(mcpFinder);
      await tester.pumpAndSettle();
      await tester.tap(sandboxFinder);
      await tester.pumpAndSettle();
      expect(h.ctrl.agyStudioAllowMcp, isFalse);
      expect(h.ctrl.agyStudioSandbox, isTrue);
      expect(h.ws.data['agyStudio'], {
        'enabled': true,
        'sandbox': true,
        'allowMcp': false,
      });
      expect(changes, 2);

      // Turn main switch off -> sub-switches disabled
      await tester.tap(mainFinder);
      await tester.pumpAndSettle();
      expect(h.ctrl.agyStudioEnabled, isFalse);
      expect(find.text('Off'), findsOneWidget);
      expect(tester.widget<SwitchListTile>(mcpFinder).onChanged, isNull);
      expect(tester.widget<SwitchListTile>(sandboxFinder).onChanged, isNull);

      // Refresh forces re-inspection
      await tester.tap(find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(h.backend.forceCalls.last, isTrue);
      expect(tester.takeException(), isNull);
    } finally {
      await teardownCard(tester, h);
    }
  });

  testWidgets('caps visible MCP chips at 10 with +N more chip', (tester) async {
    useDesktopViewport(tester);
    final h = await setupCard(
      _readyStatus(mcpServers: [for (var i = 1; i <= 13; i++) 'srv$i']),
    );
    try {
      await tester.pumpWidget(wrapCard(h.ctrl, onOpenGoogleSignIn: () {}));
      await tester.pumpAndSettle();

      expect(find.text('srv1'), findsOneWidget);
      expect(find.text('srv10'), findsOneWidget);
      expect(find.text('srv11'), findsNothing);
      expect(find.text('+3 more'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await teardownCard(tester, h);
    }
  });
}
