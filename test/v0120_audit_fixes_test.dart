import 'package:creator_agent/project_outputs.dart';
import 'dart:io';

import 'package:creator_agent/activity_panel.dart';
import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/channel_panel.dart';
import 'package:creator_agent/design.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/shorts_panel.dart';
import 'package:creator_agent/tools_panel.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'openclaw_test.dart' show FakeGatewaySocket, buildFakeClient;

void main() {
  testWidgets(
    'ShortsProductionPanel opens on Sources tab via initialTab, deletes source, and disables empty Save',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1024, 760);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      final ws = Workspace(sqlite3.openInMemory());
      final p = ws.create('Shorts Lab', 'Explain elevators', 0);
      ws.addProjectSource(
        p,
        title: 'Elevator Brake Patent',
        url: 'https://example.com/patent',
        claim: 'Elisha Otis demonstrated the safety brake in 1854.',
      );

      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: Scaffold(
            body: ShortsProductionPanel(
              workspace: ws,
              project: p,
              initialTab: 1,
              onChanged: () {},
              onAssembleVideo: () {},
              onAskProducer: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      expect(find.text('Elevator Brake Patent'), findsOneWidget);
      expect(find.text('https://example.com/patent'), findsOneWidget);

      // Add source dialog keeps Save disabled until a title is entered.
      await t.ensureVisible(find.text('Add source'));
      await t.tap(find.text('Add source'));
      await t.pumpAndSettle();
      final saveBtnBefore = t.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save'),
      );
      expect(saveBtnBefore.onPressed, isNull);
      await t.enterText(find.byType(TextField).first, 'ASME Safety Note');
      await t.pump();
      final saveBtnAfter = t.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save'),
      );
      expect(saveBtnAfter.onPressed, isNotNull);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();

      // Remove source deletes it cleanly.
      await t.tap(find.byTooltip('Remove source'));
      await t.pumpAndSettle();
      expect(ws.projectSources(p), isEmpty);
      expect(find.text('Elevator Brake Patent'), findsNothing);
      expect(t.takeException(), isNull);

      await t.pumpWidget(const SizedBox());
      ws.dispose();
    },
  );

  testWidgets(
    'ChannelReviewPanel gives inline validation on negative entry, amber 0-row CSV warning, and disables empty feedback Save',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1024, 780);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      final ws = Workspace(sqlite3.openInMemory());
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: Scaffold(
            body: ChannelReviewPanel(
              workspace: ws,
              onChanged: () {},
              onPostSummary: (_) {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      // Negative manual entry displays inline error instead of silently ignoring.
      final firstField = find.byType(TextField).first;
      await t.ensureVisible(firstField);
      await t.enterText(firstField, '-5');
      await t.ensureVisible(find.text('Save day results'));
      await t.tap(find.text('Save day results'));
      await t.pumpAndSettle();
      expect(
        find.textContaining('non-negative whole number'),
        findsOneWidget,
      );

      // Valid entry saves and displays confirmation.
      await t.ensureVisible(firstField);
      await t.enterText(firstField, '120');
      await t.ensureVisible(find.text('Save day results'));
      await t.tap(find.text('Save day results'));
      await t.pumpAndSettle();
      expect(find.textContaining('Saved 1 channel entry'), findsOneWidget);

      // CSV import with zero valid lines reports warning.
      await t.tap(find.widgetWithText(ChoiceChip, 'CSV Import'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'not,a,valid,row');
      await t.ensureVisible(find.text('Import CSV rows'));
      await t.tap(find.text('Import CSV rows'));
      await t.pumpAndSettle();
      expect(find.textContaining('No valid CSV rows found'), findsOneWidget);

      // Feedback dialog disables Save when quote is empty, enables when typed.
      await t.tap(find.widgetWithText(ChoiceChip, 'Feedback (0)'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Add feedback'));
      await t.tap(find.text('Add feedback'));
      await t.pumpAndSettle();
      expect(
        t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save')).onPressed,
        isNull,
      );
      await t.enterText(find.byType(TextField).last, 'Viewers asked for part 2');
      await t.pump();
      expect(
        t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save')).onPressed,
        isNotNull,
      );
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();

      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      ws.dispose();
    },
  );

  testWidgets(
    'ToolsHealthDialog opens and cancels custom MCP dialog repeatedly without controller leaks',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1100, 780);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      final dir = Directory.systemTemp.createTempSync('ca-v0120-mcp-');
      final ws = Workspace(sqlite3.openInMemory());
      final sock = FakeGatewaySocket();
      final client = buildFakeClient(sock);
      final ctrl = AgentController(
        workspace: ws,
        dataDir: dir.path,
        client: client,
        autoStartRuntime: false,
      );
      try {
        final previousDirectory = Directory.current;
        try {
          Directory.current = dir;
          await t.pumpWidget(
            MaterialApp(
              theme: ThemeData.light(useMaterial3: true),
              home: Scaffold(
                body: ToolsHealthDialog(
                  controller: ctrl,
                  activeAgentId: 'researcher',
                  initialTab: 1,
                ),
              ),
            ),
          );
        } finally {
          Directory.current = previousDirectory;
        }
        await t.pumpAndSettle();

        for (var i = 0; i < 2; i++) {
          await t.tap(find.text('Add custom MCP'));
          await t.pumpAndSettle();
          await t.enterText(find.byType(TextField).first, 'notes-mcp-$i');
          await t.tap(find.text('Cancel'));
          await t.pumpAndSettle();
        }
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox());
        ctrl.dispose();
        ws.dispose();
        try {
          dir.deleteSync(recursive: true);
        } on PathAccessException {
          // Windows indexer or async file close may briefly retain temp dir handle.
        }
      }
    },
  );

  testWidgets('ActivityPanel humanizes audit log tool names', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1100, 760);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    final dir = Directory.systemTemp.createTempSync('ca-v0120-act-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.rows('audit').add({
      'at': now(),
      'actor': 'Researcher',
      'action': 'ca_youtube_search',
      'outcome': 'ok',
      'detail': '6 results',
    });
    final sock = FakeGatewaySocket();
    final client = buildFakeClient(sock);
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      client: client,
      autoStartRuntime: false,
    );
    try {
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: Scaffold(
            body: ActivityPanel(
              workspace: ws,
              controller: ctrl,
              onOpenThread: (_) {},
              onOpenTools: () {},
              onOpenModels: () {},
              onOpenApprovals: () {},
              onChanged: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('Searched YouTube · Researcher'), findsOneWidget);
      expect(find.textContaining('ca_youtube_search'), findsNothing);
      expect(t.takeException(), isNull);
    } finally {
      await t.pumpWidget(const SizedBox());
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  for (final size in [const Size(1280, 720), const Size(360, 760)]) {
    testWidgets(
      'Project Studio 0.12.0 fixes: Tools & MCP label, light file preview, saved sources card, Retry button at $size',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        t.platformDispatcher.textScaleFactorTestValue = size.width < 500 ? 1.25 : 1.0;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);

        final dir = Directory.systemTemp.createTempSync('ca-v0120-studio-');
        final ws = Workspace(sqlite3.openInMemory());
        final p = ws.create('Shorts Studio Test', 'Test 0.12.0 polish', 0);
        final pid = p['id'].toString();
        final tk = '$pid/0';
        ws.addProjectSource(
          p,
          title: 'How Escalators Work',
          url: 'https://www.youtube.com/shorts/abc123',
          claim: 'Looping step chain mechanism',
        );
        ws.messages(tk).addAll([
          {
            'id': 'u1',
            'me': true,
            'body': 'Plan milestones for this Short',
            'at': now(),
          },
          {
            'id': 'a1',
            'me': false,
            'body': 'Gateway dropped mid-turn.',
            'state': 'error',
            'at': now(),
          },
        ]);

        // Create a real project output file inside the app's Outputs dir for preview check.
        final outDir = Directory(
          '${dir.path}${Platform.pathSeparator}Outputs${Platform.pathSeparator}$pid',
        )..createSync(recursive: true);
        File('${outDir.path}${Platform.pathSeparator}notes.txt')
            .writeAsStringSync('Light background readable script text.');

        final sock = FakeGatewaySocket();
        final client = buildFakeClient(sock);
        final ctrl = AgentController(
          workspace: ws,
          dataDir: dir.path,
          client: client,
          autoStartRuntime: false,
        );
        try {
          // Read real fixture IO outside Flutter's fake-clock widget phase.
          final files = await t.runAsync(() => readProjectFiles(outDir));
          expect(files!.single.path, endsWith('notes.txt'));
          await t.pumpWidget(CreatorApp(
            ws,
            controller: ctrl,
            autoStart: false,
            fileReader: (_) async => files,
          ));
          await t.pumpAndSettle();

          await t.tap(find.widgetWithText(TextButton, 'Projects'));
          await t.pumpAndSettle();
          await t.tap(find.text('Shorts Studio Test').first);
          await t.pumpAndSettle();

          if (size.width < 980 && find.text('Project manager').evaluate().isNotEmpty) {
            await t.tap(find.text('Project manager').first);
            await t.pumpAndSettle();
          }

          expect(find.text('Retry'), findsOneWidget);
          expect(find.text('Check Models'), findsOneWidget);

          if (size.width >= 980) {
            expect(find.text('Tools & MCP'), findsOneWidget);
            expect(find.text('Built-in tools'), findsNothing);
            expect(find.text('Production library ready'), findsOneWidget);
            expect(find.text('1 source'), findsOneWidget);
            expect(find.text('Plan milestones & delegate'), findsOneWidget);
            expect(find.textContaining('Auto'), findsWidgets);

            // Plan tab renders clickable source artifact instead of dead row.
            final planChip = find.widgetWithText(ChoiceChip, 'Plan');
            await t.ensureVisible(planChip);
            await t.pumpAndSettle();
            await t.tap(planChip);
            await t.pumpAndSettle();
            final inspectorList = find.descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            );
            final targetScrollable = inspectorList.evaluate().isNotEmpty
                ? inspectorList.first
                : find.byType(Scrollable).last;
            await t.scrollUntilVisible(
              find.textContaining('How Escalators Work'),
              180,
              scrollable: targetScrollable,
            );
            expect(find.textContaining('How Escalators Work'), findsWidgets);
            expect(find.textContaining('Open link'), findsOneWidget);

            // Files tab renders Refresh and readable light preview with Copy button.
            final filesChip = find.widgetWithText(ChoiceChip, 'Files');
            await t.scrollUntilVisible(
              filesChip,
              -180,
              scrollable: targetScrollable,
            );
            await t.ensureVisible(filesChip);
            await t.pumpAndSettle();
            await t.tap(filesChip);
            await t.pumpAndSettle();
            expect(find.text('Refresh'), findsOneWidget);
            await t.tap(find.textContaining('notes.txt'));
            await t.pumpAndSettle();
            expect(find.text('Copy'), findsOneWidget);
            final previewContainer = t.widgetList<Container>(find.byType(Container)).where((c) {
              final d = c.decoration;
              return d is BoxDecoration && d.color == studioCard;
            });
            expect(previewContainer, isNotEmpty);
            final darkBg = t.widgetList<Container>(find.byType(Container)).where((c) {
              final d = c.decoration;
              return d is BoxDecoration && d.color == const Color(0xFF101420);
            });
            expect(darkBg, isEmpty);
          }

          expect(t.takeException(), isNull);
        } finally {
          await t.pumpWidget(const SizedBox());
          ctrl.dispose();
          ws.dispose();
          try {
          dir.deleteSync(recursive: true);
        } on PathAccessException {
          // Windows indexer or async file close may briefly retain temp dir handle.
        }
        }
      },
    );
  }
}
