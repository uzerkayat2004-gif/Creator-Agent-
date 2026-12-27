import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/tools/browser_service.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:flutter/foundation.dart';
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
        p['previousWork'] = [
          {
            'kind': 'artifact',
            'label': 'Old cover concept',
            'privacy': 'private',
          },
        ];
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
            child: CreatorApp(ws, controller: ctrl),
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
        Future<void> view(String label) async {
          expect(
            find.byType(Dialog),
            findsNothing,
            reason: 'Before opening $label',
          );
          await tap(find.byTooltip('Workspace views'));
          await tap(find.text(label).last);
        }

        await settle();
        expect(find.widgetWithText(TextButton, 'Chat'), findsOneWidget);
        await tap(find.widgetWithText(TextButton, 'Projects'));
        await tap(find.text('History studio').first);
        expect(find.byKey(PageStorageKey(thread)), findsOneWidget);
        expect(
          MediaQuery.textScalerOf(t.element(find.byKey(PageStorageKey(thread))))
              .scale(20),
          desktop ? 20 : 25,
        );
        expect(find.text('Editor'), findsNothing);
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

        await tap(find.text('Content'));
        expect(find.textContaining('Deadline: 2026-07-30'), findsOneWidget);
        if (desktop) {
          await tap(find.text('Previous work'));
          expect(find.text('Old cover concept'), findsOneWidget);
          await tap(find.text('Editor'));
          expect(find.text('Original editor notes'), findsOneWidget);
          await tap(find.text('Continue with manager'));
          expect(ws.messages(thread).last['fromHistory'], '$pid/5');
          await tap(find.text('Research & Insights'));
          await tap(find.text('Which era built the arches?'));
          expect(find.text('Two written sources agree.'), findsOneWidget);
          await t.enterText(
            find.widgetWithText(TextFormField, 'Research question'),
            'What dates are supported?',
          );
          await tap(find.text('Draft in manager chat'));
          expect(find.text('What dates are supported?'), findsOneWidget);
          for (final entry in {
            'Calendar': 'Deadline · 2026-07-30',
            'Files': 'Reusable workspace assets',
            'Settings': 'Project settings',
          }.entries) {
            await view(entry.key);
            expect(find.text(entry.value), findsOneWidget);
            await close();
          }
          await view('Models');
          expect(find.byTooltip('Close'), findsWidgets);
          await close();
          await tap(find.byTooltip('Project manager browser'));
          expect(find.byKey(const ValueKey('browser-side')), findsOneWidget);
          expect(
            find.textContaining('Checked a source in the browser'),
            findsOneWidget,
          );
          await tap(find.byTooltip('Close browser'));
          expect(find.byKey(const ValueKey('browser-side')), findsNothing);
          await tap(find.text('Content'));
        }
        await tap(find.text('Aqueduct cut'));
        expect(find.text('Versions & previews'), findsOneWidget);
        await tap(find.text('Version 1 · Current'));
        expect(find.text('Checked source boundaries'), findsOneWidget);
        final review = find.text('Review & approvals');
        await t.ensureVisible(review);
        await settle();
        expect(review.hitTestable(), findsOneWidget);
        expect(find.text('Private review · v1 · private'), findsOneWidget);
        await close();
        expect(
          find.byKey(const ValueKey('active-workspace-item')),
          findsOneWidget,
        );
        await view('Activity');
        expect(find.text('Live activity'), findsOneWidget);
        final scroll = find.descendant(
          of: find.byKey(const ValueKey('activity-list')),
          matching: find.byType(Scrollable),
        );
        await t.scrollUntilVisible(
          find.text('Pause all work'),
          230,
          scrollable: scroll,
        );
        await tap(find.text('Pause all work'));
        expect(ctrl.allPaused, isTrue);
        final blocker = find.text('Select an approved image for scene 2.');
        await t.scrollUntilVisible(blocker.first, 180, scrollable: scroll);
        await tap(blocker.first);
        expect(find.text('Versions & previews'), findsOneWidget);
        await close();
        expect(
          find.byKey(const ValueKey('active-workspace-item')),
          findsOneWidget,
        );
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
