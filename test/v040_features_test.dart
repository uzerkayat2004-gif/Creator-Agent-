import 'dart:io';

import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/ui/channel_panel.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/ui/onboarding.dart';
import 'package:creator_agent/ui/shorts_panel.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

void main() {
  test('The gate enforces project isolation, secret blocking and manager-only work', () async {
    final dir = Directory.systemTemp.createTempSync('ca-v040-gate-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.profile['private'] = 'topsecretword';
    final p1 = ws.create('Bridge Short', 'Roman bridges', 0);
    final p2 = ws.create('Founder Post', 'Lessons', 1);
    final bridge = CreatorBridgeServer(workspace: ws, dataDir: dir.path);
    Future<bool> run(String thread, String tool, Map<String, dynamic> args) async =>
        (await bridge.dispatch(tool, args, {'sessionKey': ws.sessionKeyFor(thread)}))['ok'] == true;
    try {
      expect(await run('home', 'ca_create_project', {'name': 'Arch Reel', 'goal': 'Roman arches'}), isTrue);
      expect(
        await run('home', 'ca_record_draft', {
          'source': 'Built v0.4 locally',
          'xText': 'Shipped v0.4 today.',
          'linkedInText': 'Today I shipped Creator Agent 0.4 locally.',
        }),
        isTrue,
      );
      expect(ws.active.length, 3);
      expect(ws.rows('posts').length, 1);

      final manager = '${p1["id"]}/0', researcher = '${p1["id"]}/1';
      expect(await run(researcher, 'ca_create_project', {'name': 'Forbidden'}), isFalse);
      expect(
        await run(researcher, 'ca_delegate_to_role', {'role': 'Editor', 'instruction': 'Loop'}),
        isFalse,
      );
      expect(await run(manager, 'ca_add_milestone', {'projectId': p2['id'], 'title': 'Cross project'}), isFalse);
      expect(await run(manager, 'ca_add_task', {'text': 'Leak topsecretword'}), isFalse);
      expect(await run('home', 'ca_web_search', {'query': 'who is topsecretword'}), isFalse);
      expect(ws.tasks, isEmpty);
    } finally {
      await bridge.stop();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  test('Workspace v0.4 helpers: CSV import dedup, periodic brief, feedback dedup, cover invalidation, theme & role persistence', () {
    final dir = Directory.systemTemp.createTempSync('ca-v040-ws-');
    try {
      var ws = Workspace.disk(dir.path);
      final imported = ws.importMetricsCsv(
        'date,channel,count\n'
        '2026-12-20,X,1200\n'
        '2026-12-20,X,1500\n' // replaces duplicate day+channel
        '2026-12-21,500\n' // uses defaultChannel
        'bad-row,YouTube,-5\n', // ignored
        defaultChannel: 'YouTube',
      );
      expect(imported, 3);
      expect(ws.rows('metrics').length, 2);
      expect(
        ws.rows('metrics').firstWhere((m) => m['channel'] == 'X')['count'],
        1500,
      );
      expect(
        ws.rows('metrics').firstWhere((m) => m['channel'] == 'YouTube')['count'],
        500,
      );

      final f1 = ws.addFeedback(channel: 'YouTube', kind: 'question', text: 'How long did it take?');
      final f2 = ws.addFeedback(channel: 'YouTube', kind: 'question', text: 'how long did it take? ');
      expect(f1['id'], f2['id']);
      expect(ws.feedbackItems.length, 1);

      ws.addExperiment(
        channel: 'X',
        observation: 'Short hooks got more replies',
        hypothesis: 'Under 10 words increases skimmability',
        experiment: 'Test 3 sub-10-word hooks',
      );
      final weekly = ws.periodicBrief(monthly: false, asOf: DateTime(2026, 12, 23));
      expect(weekly, contains('X · 1500 impressions (1/7 days recorded)'));
      expect(weekly, contains('LinkedIn · No data recorded'));
      expect(weekly, contains('Audience feedback (1 open)'));
      expect(weekly, contains('Experiments (1)'));

      final monthly = ws.periodicBrief(monthly: true, asOf: DateTime(2027, 1, 5));
      expect(monthly, contains('Monthly review · 2026-12'));
      expect(monthly, contains('X · 1500 impressions (1/31 days recorded)'));

      final p = ws.create('Cover Test', 'Test invalidation', 0);
      final c1 = ws.addProjectCover(p, title: 'Cover A', hook: 'Stone arches');
      final c2 = ws.addProjectCover(p, title: 'Cover B', hook: 'Zero steel');
      expect(c1['selected'], true);
      final appr = ws.createApproval(
        action: 'publish',
        destination: 'YouTube',
        contentVersion: 'v1',
        preview: 'Upload Cover A',
        projectId: p['id'].toString(),
      );
      expect(appr['status'], 'pending');
      ws.selectProjectCover(p, c2['id'].toString());
      expect(c1['selected'], false);
      expect(c2['selected'], true);
      expect(appr['status'], 'superseded');

      ws.isDayTheme = true;
      ws.setRoleNote(1, 'Prefer primary historical sources.');
      ws.setRoleModel(1, 'antigravity-cli/gemini-helium-low');
      ws.save();
      ws.dispose();

      ws = Workspace.disk(dir.path);
      expect(ws.isDayTheme, true);
      expect(ws.roleNoteFor(1), 'Prefer primary historical sources.');
      expect(ws.roleModelFor(1), 'antigravity-cli/gemini-helium-low');
      ws.dispose();
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('A provider can create a project and queue an approval, and the reply shows both', () async {
    final sock = FakeLink();
    final client = buildFakeEngine(sock);
    final dir = Directory.systemTemp.createTempSync('ca-v040-ctrl-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeDirect;
    ws.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-low';
    final ctrl = AgentController(workspace: ws, dataDir: dir.path, engine: client, autoStart: false);
    try {
      await client.connect();
      sock.onFrame = (frame) {
        if (frame['method'] == 'chat.send') {
          sock.push({
            'type': 'res',
            'id': frame['id'],
            'ok': true,
            'payload': {'runId': 'ag-act-1', 'status': 'started'},
          });
        }
      };
      await ctrl.sendMessage(
        rawText: 'Please set up a Roman bridge Short project and queue a publish approval for review.',
        threadKey: 'home',
      );
      final session = ws.sessionKeyFor('home');
      final results = await Future.wait([
        ctrl.runProviderTool(session, 'ca_create_project', {'name': 'Pantheon Short', 'goal': 'Dome concrete'}),
        ctrl.runProviderTool(session, 'ca_request_approval', {
          'action': 'publish',
          'destination': 'YouTube',
          'contentVersion': 'v1',
          'preview': 'Pantheon draft',
        }),
      ]);
      expect(results.map((r) => r['ok']), everyElement(isTrue));
      sock.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': 'ag-act-1',
          'sessionKey': session,
          'seq': 1,
          'state': 'final',
          'message': {
            'role': 'assistant',
            'content': [
              {'type': 'text', 'text': 'Created the workspace and queued an approval for you.'},
            ],
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final reply = ws.messages('home').last;
      expect(reply['body'], 'Created the workspace and queued an approval for you.');
      expect(reply['state'], 'complete');
      expect(reply['project'], ws.active.single['id']);
      expect(reply['approvalId'], ws.pendingApprovals.single['id']);
      expect(reply['steps'], hasLength(2));
      expect(
        (await ctrl.runProviderTool(session, 'ca_add_task', {'text': 'Too late'}))['ok'],
        isFalse,
      );
      expect(ws.tasks, isEmpty);
    } finally {
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  for (final size in [const Size(1280, 720), const Size(360, 760)]) {
    testWidgets('0.4.0 panels & Day theme render without overflow at $size (125% text)', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      t.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      final ws = Workspace(sqlite3.openInMemory());
      final p = ws.create('Bridge Short', 'Explain Roman arches', 0);
      ws.addProjectSource(p, title: 'Britannica', claim: 'Pozzolana sets underwater', status: 'verified');
      ws.replaceProjectShots(p, [
        {
          'id': id(),
          'order': 1,
          'durationSec': 6,
          'visual': 'Wide river shot',
          'narration': 'How did Roman bridges last?',
          'caption': '2,000 years',
          'assetStatus': 'needed',
        },
      ]);
      ws.addProjectCover(p, title: 'Still Standing', hook: 'No steel used');
      ws.addFeedback(channel: 'YouTube', kind: 'question', text: 'Did they use lime mortar?');
      ws.addExperiment(
        channel: 'YouTube',
        observation: 'Opening shot held attention',
        hypothesis: 'Contrast first works better',
        experiment: 'Start with ruined vs intact bridge',
      );
      ws.isDayTheme = true;

      // DaySky home screen
      await t.pumpWidget(CreatorApp(ws));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);

      // ShortsProductionPanel
      await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: ShortsProductionPanel(
            workspace: ws,
            project: p,
            onChanged: () {},
            onAssembleVideo: () {},
            onAskProducer: () {},
          ),
        ),
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.tap(find.text('Sources (1)'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.tap(find.text('Covers (1)'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);

      // ChannelReviewPanel
      await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: ChannelReviewPanel(
            workspace: ws,
            onChanged: () {},
            onPostSummary: (_) {},
          ),
        ),
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.tap(find.text('Feedback (1)'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.tap(find.text('Experiments (1)'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);

      // OnboardingDialog (save & resume step 2)
      await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: OnboardingDialog(workspace: ws, onSaved: () {}),
        ),
      ));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'Aarav');
      await t.tap(find.text('Next'));
      await t.pumpAndSettle();
      expect(ws.data['interviewStep'], 1);
      expect(ws.data['interview']['name'], 'Aarav');
      expect(t.takeException(), isNull);

      await t.pumpWidget(const SizedBox());
      ws.dispose();
    });
  }
}
