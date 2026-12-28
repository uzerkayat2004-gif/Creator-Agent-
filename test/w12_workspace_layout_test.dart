import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/tools/browser_service.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

class _WorkspaceBrowser extends BrowserServiceClient {
  _WorkspaceBrowser({required super.dataDir});

  @override
  Future<Map<String, dynamic>> call(
    Map<String, dynamic> payload, {
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) async => {
    'ok': true,
    'awake': true,
    'visible': false,
    'imageBase64': '',
    'url': 'https://example.invalid/source',
    'lastAction': 'Checked a source in the browser',
  };
}

void main() {
  for (final desktop in [true, false]) {
    testWidgets(
      desktop
          ? 'W12 Windows 1280x720 workspace'
          : 'W12 Android 360px at 125% text',
      (t) async {
        final size = desktop ? const Size(1280, 720) : const Size(360, 800);
        final screenshotKey = GlobalKey();
        debugDefaultTargetPlatformOverride = desktop
            ? TargetPlatform.windows
            : TargetPlatform.android;
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final root = (Directory(
          'build',
        )..createSync()).createTempSync('w12-').absolute;
        final ws = Workspace(sqlite3.openInMemory());
        final link = FakeLink();
        final engine = buildFakeEngine(link);
        final ctrl = AgentController(
          workspace: ws,
          dataDir: root.path,
          engine: engine,
          autoStart: false,
        );
        ctrl.bridge = CreatorBridgeServer(
          workspace: ws,
          dataDir: root.path,
          browser: _WorkspaceBrowser(dataDir: root.path),
        );
        addTearDown(() async {
          await t.pumpWidget(const SizedBox.shrink());
          ctrl.dispose();
          ws.dispose();
          root.deleteSync(recursive: true);
        });
        await engine.connect();
        final p = ws.create('History studio', 'Explain an aqueduct', 0);
        final pid = p['id'] as String;
        final thread = '$pid/0';
        final previousItem = ws.createContentItem(
          workspaceId: pid,
          title: 'Old cover concept',
        );
        ws.updateContentItem(
          previousItem.copyWith(
            sourceRefs: [
              {'title': 'Earlier public reference'},
            ],
          ),
        );
        ws.add(
          '$pid/5',
          'Original editor notes',
          source: 'Editor',
          origin: 'local',
        );
        final item = ws.createContentItem(
          workspaceId: pid,
          title: 'Aqueduct cut',
          deadline: '2026-07-30',
        );
        ws.updateContentItem(
          item.copyWith(
            sourceRefs: [
              {'title': 'Verified stonework source'},
            ],
            shots: [
              {'visual': 'Pan across the arches'},
            ],
          ),
        );
        final variant = ws.ensureVariant(item.id, 'Private review');
        final revision = ws.commitRevision(
          itemId: item.id,
          variantId: variant.id,
          content: {},
          changeNotes: 'Checked source boundaries',
          approvalState: PublicationState.privateReview,
        );
        ws
            .rows('releaseIntents')
            .add(
              ReleaseIntent(
                id: 'release',
                ownerId: 'fixture',
                workspaceId: pid,
                itemId: item.id,
                variantId: variant.id,
                revisionId: revision.id,
                revisionVersion: 1,
                destination: 'YouTube',
                operation: 'review',
                approvalFingerprint: 'fixture',
                effectKey: 'fixture',
                state: PublicationState.privateReview,
                visibility: 'private',
              ).toJson(),
            );
        ws
            .rows('researchRecords')
            .add(
              ResearchRecord(
                id: 'research',
                workspaceId: pid,
                itemId: item.id,
                revisionId: revision.id,
                question: 'Which era built the arches?',
                observations: ['Two written sources agree.'],
              ).toJson(),
            );
        ws.createGoal(
            projectId: pid,
            title: 'Prepare cut 2',
            steps: [
              {'title': 'Verifying sources', 'status': 'done'},
              {'title': 'Rendering cut 2', 'status': 'error'},
            ],
          )
          ..['itemId'] = item.id
          ..['status'] = 'needs_input'
          ..['reason'] = 'Select an approved image for scene 2.';
        ws.focusContent(pid, item.id);
        ws.delegations.add({
          'id': 'screenshot-handoff',
          'requestId': 'screenshot-handoff-request',
          'projectId': pid,
          'itemId': item.id,
          'fromThread': thread,
          'toThread': '$pid/1',
          'role': 1,
          'status': 'waiting',
          'updatedAt': '2026-07-29T12:00:00Z',
          'reason': 'Two public sources need manager review.',
          'sources': [
            {'title': 'Public archive A'},
            {'title': 'Public archive B'},
          ],
        });
        ws.chatMode = chatModeReview;
        link.onFrame = (frame) {
          if (frame['method'] != 'chat.send') return;
          link.push({
            'type': 'res',
            'id': frame['id'],
            'ok': true,
            'payload': {'runId': 'greeting', 'status': 'started'},
          });
          link.push({
            'type': 'event',
            'event': 'chat',
            'payload': {
              'runId': 'greeting',
              'sessionKey': frame['params']['sessionKey'],
              'seq': 1,
              'state': 'final',
              'message': {
                'role': 'assistant',
                'content': [
                  {'type': 'text', 'text': 'Hello from the workspace manager.'},
                ],
              },
            },
          });
        };
        await t.pumpWidget(
          MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(desktop ? 1 : 1.25),
            ),
            child: RepaintBoundary(
              key: screenshotKey,
              child: CreatorApp(ws, controller: ctrl),
            ),
          ),
        );
        Future<void> settle() async {
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
        }

        Future<void> tap(Finder found) async {
          await t.ensureVisible(found);
          await t.pump();
          expect(found.hitTestable(), findsOneWidget, reason: found.toString());
          await t.tap(found);
          await settle();
        }

        Future<void> close() => tap(find.byTooltip('Close').last);
        final shotsDir = Platform.environment['CA_SHOTS_DIR'];
        Future<void> capture(String name) async {
          if (shotsDir == null) return;
          await expectLater(
            find.byKey(screenshotKey),
            matchesGoldenFile('$shotsDir/$name.png'),
          );
        }

        await settle();
        expect(find.widgetWithText(TextButton, 'Chat'), findsOneWidget);
        await tap(find.widgetWithText(TextButton, 'Projects'));
        await tap(find.text('History studio').first);
        if (!desktop) {
          await tap(find.byTooltip('Work details'));
          await settle();
        }
        if (desktop) {
          expect(find.text('Items'), findsOneWidget);
          expect(
            find.text('2 sources · 2 need checking · 0 disputed'),
            findsNWidgets(2),
          );
          await capture('project-page-1280x720');
          await tap(find.text('Plan').first);
          expect(find.text('Delegations (1)'), findsOneWidget);
          expect(find.text('waiting'), findsOneWidget);
          expect(find.text('2 evidence proposals'), findsOneWidget);
          expect(find.widgetWithText(TextButton, 'Review'), findsOneWidget);
          expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget);
          await capture('project-page-1280x720-handoff');
          await tap(find.widgetWithText(TextButton, 'Review'));
          expect(find.text('Saved research'), findsOneWidget);
          await close();
          await tap(find.widgetWithText(TextButton, 'Cancel'));
          expect(ws.delegations.single['status'], 'cancelled');
        } else {
          expect(
            find.text('2 sources · 2 need checking · 0 disputed'),
            findsNWidgets(2),
          );
          await capture('project-page-360px');
          await tap(find.text('Plan').first);
          expect(find.text('Delegations (1)'), findsOneWidget);
          expect(find.text('2 evidence proposals'), findsOneWidget);
          await capture('project-page-360px-handoff');
          await tap(find.byTooltip('Close details'));
          await tap(
            find.byKey(const ValueKey('workspace-sidebar-open-button')),
          );
          await settle();
          expect(find.text('Items'), findsOneWidget);
          await capture('project-page-360px-items');
        }
        expect(find.byKey(PageStorageKey(thread)), findsOneWidget);
        expect(
          find.byKey(const ValueKey('workspace-chat-column')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('workspace-chat-header')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('workspace-model-chip')),
          findsNothing,
        );
        expect(find.text('Chats'), findsOneWidget);
        expect(find.byKey(ValueKey('workspace-thread-$pid-0')), findsOneWidget);
        expect(find.byKey(ValueKey('workspace-thread-$pid-1')), findsOneWidget);
        for (final role in [2, 3, 4, 5, 6]) {
          expect(
            find.byKey(ValueKey('workspace-thread-$pid-$role')),
            findsNothing,
          );
        }
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('workspace-chats')),
            matching: find.text('Project manager'),
          ),
          findsOneWidget,
        );
        expect(
          MediaQuery.textScalerOf(t.element(find.byKey(PageStorageKey(thread))))
              .scale(20),
          desktop ? 20 : 25,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('workspace-chat-column')),
            matching: find.text('Editor'),
          ),
          findsNothing,
        );
        if (!desktop) {
          await tap(find.byKey(ValueKey('workspace-thread-$pid-0')));
        }
        await t.enterText(find.byType(TextField).last, 'hello');
        await tap(find.byTooltip('Send message'));
        expect(find.text('Send to your AI?'), findsOneWidget);
        expect(link.sent.where((f) => f['method'] == 'chat.send'), isEmpty);
        if (desktop) {
          await tap(find.widgetWithText(FilledButton, 'Send message'));
          expect(
            ws.messages(thread).last['body'],
            'Hello from the workspace manager.',
          );
        } else {
          await close();
          expect(link.sent.where((f) => f['method'] == 'chat.send'), isEmpty);
        }

        if (!desktop) {
          await tap(
            find.byKey(const ValueKey('workspace-sidebar-open-button')),
          );
        }
        final sidebar = find.byKey(const ValueKey('workspace-sidebar'));
        final sourcesLabel = find.descendant(
          of: sidebar,
          matching: find.text('Sources & Insights'),
        );
        expect(sourcesLabel, findsOneWidget);
        final sourceParagraph = t.renderObject<RenderParagraph>(sourcesLabel);
        expect(
          sourceParagraph.didExceedMaxLines,
          isFalse,
          reason:
              'Sources & Insights was truncated at ${size.width}px '
              '(paragraph width ${sourceParagraph.size.width}px).',
        );
        await tap(
          find.descendant(
            of: sidebar,
            matching: find.text('Aqueduct cut').first,
          ),
        );
        expect(find.textContaining('Deadline: 2026-07-30'), findsOneWidget);
        await close();
        if (desktop) {
          await tap(find.byTooltip('Work details'));
          await tap(find.text('Plan').first);
          expect(
            find.descendant(
              of: sidebar,
              matching: find.text('Old cover concept'),
            ),
            findsOneWidget,
          );
          await tap(
            find.descendant(
              of: sidebar,
              matching: find.text('Sources & Insights'),
            ),
          );
          await tap(find.text('Which era built the arches?'));
          expect(find.text('Two written sources agree.'), findsOneWidget);
          await t.enterText(
            find.widgetWithText(TextFormField, 'Research question'),
            'What dates are supported?',
          );
          await tap(find.text('Draft in manager chat'));
          expect(find.text('What dates are supported?'), findsOneWidget);
          await tap(
            find.descendant(of: sidebar, matching: find.text('Schedule')),
          );
          expect(find.text('Deadline · 2026-07-30'), findsOneWidget);
          await close();
          await tap(find.text('Files').first);
          expect(find.text('Files'), findsOneWidget);
          expect(
            find.descendant(of: sidebar, matching: find.text('Files')),
            findsNothing,
          );
          await tap(find.byTooltip('Project settings'));
          expect(find.text('Project settings'), findsOneWidget);
          await close();
          await tap(find.byTooltip('Project manager browser'));
          expect(find.byKey(const ValueKey('browser-side')), findsOneWidget);
          expect(
            find.textContaining('Checked a source in the browser'),
            findsOneWidget,
          );
          await tap(find.byTooltip('Close browser'));
          expect(find.byKey(const ValueKey('browser-side')), findsNothing);
        }
        if (!desktop) {
          await tap(
            find.byKey(const ValueKey('workspace-sidebar-open-button')),
          );
        }
        await tap(
          find.descendant(
            of: sidebar,
            matching: find.text('Aqueduct cut').last,
          ),
        );
        expect(find.text('Versions & previews'), findsOneWidget);
        await tap(find.text('Version 1 · Current'));
        expect(find.text('Checked source boundaries'), findsOneWidget);
        final review = find.text('Review & approvals');
        await t.ensureVisible(review);
        await settle();
        expect(review.hitTestable(), findsOneWidget);
        expect(find.text('Private review · v1 · private'), findsOneWidget);
        await close();
        if (!desktop) {
          await tap(
            find.byKey(const ValueKey('workspace-sidebar-open-button')),
          );
        }
        expect(
          find.byKey(const ValueKey('active-workspace-item')),
          findsOneWidget,
        );
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
