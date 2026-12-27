import 'dart:async';
import 'dart:io';

import 'package:creator_agent/ui/browser_panel.dart';
import 'package:creator_agent/tools/browser_service.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/ui/rich_text.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

class _PendingBrowser extends BrowserServiceClient {
  _PendingBrowser() : super(dataDir: Directory.systemTemp.path);
  final requests = <Map<String, dynamic>>[];
  final replies = <Completer<Map<String, dynamic>>>[];

  @override
  Future<Map<String, dynamic>> call(
    Map<String, dynamic> payload, {
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) {
    requests.add(payload);
    final c = Completer<Map<String, dynamic>>();
    replies.add(c);
    return c.future;
  }
}

void main() {
  testWidgets(
    'Projects stay lazy, historical search leaves manager scroll intact, and Activity remains reachable',
    (t) async {
      t.view.physicalSize = const Size(1440, 880);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final ws = Workspace(sqlite3.openInMemory());
      for (var i = 0; i < 70; i++) {
        ws.create('Archived notebook fixture $i', 'Plan a Short', 0);
      }
      final p = ws.create('Workshop video', 'Plan a Short', 0);
      final manager = '${p['id']}/0';
      final researcher = '${p['id']}/1';
      for (var i = 0; i < 55; i++) {
        ws.add(
          manager,
          'Manager rehearsal note $i. Each clip needs its own checked source and timing.',
        );
        ws.add(
          researcher,
          'Research note $i. Keep this evidence in the Researcher thread.',
        );
      }
      ws.recordAudit(
        actor: 'researcher',
        projectId: p['id'],
        action: 'ca_youtube_search',
        outcome: 'ok',
      );
      await t.pumpWidget(CreatorApp(ws));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(TextButton, 'Projects'));
      await t.pumpAndSettle();
      final projects = t.widget<ListView>(
        find.byKey(const PageStorageKey('projects-list')),
      );
      expect(projects.childrenDelegate, isA<SliverChildBuilderDelegate>());
      expect(projects.childrenDelegate.estimatedChildCount, 72);
      expect(find.text('Archived notebook fixture 0'), findsNothing);
      await t.tap(find.text('Workshop video').first);
      await t.pumpAndSettle();
      final managerList = () =>
          t.widget<ListView>(find.byKey(PageStorageKey(manager))).controller!;
      managerList().jumpTo(500);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Close details'));
      await t.pumpAndSettle();
      await t.tap(find.text('Content'));
      await t.pumpAndSettle();
      await t.tap(find.text('Previous work'));
      await t.pumpAndSettle();
      await t.tap(find.text('Researcher'));
      await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextFormField, 'Search this history'), 'Research note 42.');
      await t.pumpAndSettle();
      expect(find.text('Research note 42. Keep this evidence in the Researcher thread.'), findsOneWidget);
      expect(find.text('Research note 41. Keep this evidence in the Researcher thread.'), findsNothing);
      await t.tap(find.byTooltip('Close').last);
      await t.pumpAndSettle();
      expect(managerList().offset, closeTo(500, 1));
      await t.tap(find.byTooltip('Workspace views'));
      await t.pumpAndSettle();
      await t.tap(find.text('Main chat').first);
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(TextButton, 'Activity'));
      await t.pumpAndSettle();
      expect(find.text('Live activity'), findsOneWidget);
      expect(find.text('Running now'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      ws.dispose();
    },
  );

  testWidgets('Display cache stays bounded across long histories', (t) async {
    final cache = MainChatMarkdownCache();
    for (var i = 0; i < 90; i++) {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RichMessageBody(
              '**Message $i**',
              color: Colors.black,
              parseCache: cache,
            ),
          ),
        ),
      );
    }
    expect(cache.entryCount, 72);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Browser polling does not overlap or apply the previous specialist result',
    (t) async {
      if (!Platform.isWindows) return;
      final client = _PendingBrowser();
      Widget panel(String role) => MaterialApp(
        home: Scaffold(
          body: AgentBrowserPanel(
            browser: client,
            projectId: 'private-fixture',
            roleAgentId: role,
            roleName: role,
            accentColor: Colors.green,
            isAgentBusy: true,
          ),
        ),
      );
      await t.pumpWidget(panel('first'));
      expect(client.requests, hasLength(1));
      await t.pump(const Duration(milliseconds: 2500));
      expect(client.requests, hasLength(1));
      await t.pumpWidget(panel('second'));
      expect(client.requests, hasLength(2));
      client.replies[1].complete({
        'ok': true,
        'awake': true,
        'url': 'https://example.com',
        'lastAction': 'Second specialist ready',
      });
      await t.pump();
      client.replies[0].complete({
        'ok': true,
        'lastAction': 'Old specialist result',
      });
      await t.pump();
      expect(find.text('Old specialist result'), findsNothing);
      expect(find.textContaining('Second specialist ready'), findsWidgets);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
