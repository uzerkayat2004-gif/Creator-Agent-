import 'dart:io';

import 'package:creator_agent/action_protocol.dart';
import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/channel_panel.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/onboarding.dart';
import 'package:creator_agent/shorts_panel.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'openclaw_test.dart' show FakeGatewaySocket, buildFakeClient;

void main() {
  test('parseCreatorActions extracts valid blocks, ignores malformed ones, and strips prose', () {
    const raw = '''
Done! I set up the project and added a task.

```creator-action
{"type":"create_project","name":"Aqueduct Short","goal":"Explain Roman aqueducts","kind":"YouTube Short"}
```

```creator-action
{not valid json
```

```creator-action
[{"type":"add_task","text":"Record hook"},{"type":"add_milestone","projectName":"Aqueduct Short","title":"Rough cut"}]
```
''';
    final res = parseCreatorActions(raw);
    expect(res.visibleText, 'Done! I set up the project and added a task.');
    expect(res.actions.length, 3);
    expect(res.actions[0]['type'], 'create_project');
    expect(res.actions[2]['type'], 'add_milestone');
  });

  test('executeCreatorActions enforces project isolation, secret blocking, and manager-only delegation', () {
    final ws = Workspace(sqlite3.openInMemory());
    ws.profile['private'] = 'topsecretword';
    final p1 = ws.create('Bridge Short', 'Roman bridges', 0);
    final p2 = ws.create('Founder Post', 'Lessons', 1);

    // Global manager can create projects, add tasks, drafts, memory, sources, shots, experiments, approvals, and delegate.
    final globalExec = executeCreatorActions(
      workspace: ws,
      actions: [
        {'type': 'create_project', 'name': 'Arch Reel', 'goal': 'Roman arches'},
        {'type': 'add_source', 'projectName': 'Bridge Short', 'title': 'Britannica', 'status': 'verified'},
        {
          'type': 'set_shots',
          'projectName': 'Bridge Short',
          'shots': [
            {'durationSec': 5, 'visual': 'River shot', 'narration': 'Intro', 'assetStatus': 'needed'},
            {'durationSec': 7, 'visual': 'Arch close-up', 'narration': 'Physics', 'assetStatus': 'ready'},
          ],
        },
        {
          'type': 'save_draft_pair',
          'source': 'Built v0.4 locally',
          'xText': 'Shipped v0.4 today.',
          'linkedInText': 'Today I shipped Creator Agent 0.4 locally.',
          'angle': 'Milestone',
        },
        {'type': 'save_memory', 'category': 'lesson', 'text': 'Keep hooks under 12 words', 'reason': 'Draft edit'},
        {'type': 'delegate_to_role', 'projectName': 'Bridge Short', 'role': 'Researcher', 'instruction': 'Verify span length'},
      ],
      threadKey: 'home',
      isGlobalManager: true,
      scopedProjectId: null,
      isBlocked: (t) => t.toLowerCase().contains('topsecretword'),
      actor: 'Antigravity',
    );
    expect(globalExec.appliedLabels.length, 6);
    expect(globalExec.rejectedLabels, isEmpty);
    expect(ws.active.length, 3);
    expect(ws.projectSources(p1).length, 1);
    expect(ws.projectShots(p1).length, 2);
    expect(ws.rows('posts').length, 1);
    expect(ws.memoryItems.first['reason'], 'Draft edit');
    expect(globalExec.pendingDelegations.single.roleIndex, 1);

    // Non-manager specialist CANNOT create projects, touch another project, use secrets, or delegate.
    final specExec = executeCreatorActions(
      workspace: ws,
      actions: [
        {'type': 'create_project', 'name': 'Forbidden', 'goal': 'Should fail'},
        {'type': 'add_milestone', 'projectId': p2['id'], 'title': 'Cross project'},
        {'type': 'add_task', 'text': 'Leak topsecretword'},
        {'type': 'delegate_to_role', 'projectId': p1['id'], 'role': 'Editor', 'instruction': 'Loop'},
      ],
      threadKey: '${p1["id"]}/1',
      isGlobalManager: false,
      scopedProjectId: p1['id'].toString(),
      isBlocked: (t) => t.toLowerCase().contains('topsecretword'),
    );
    expect(specExec.appliedLabels, isEmpty);
    expect(specExec.rejectedLabels.length, 4);
    expect(specExec.pendingDelegations, isEmpty);
    ws.dispose();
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

  test('AgentController executes Google Antigravity creator-action blocks and strips them from visible chat', () async {
    final sock = FakeGatewaySocket();
    final client = buildFakeClient(sock);
    final dir = Directory.systemTemp.createTempSync('ca-v040-ctrl-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeDirect;
    ws.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-low';
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      client: client,
      autoStartRuntime: false,
    );
    try {
      await client.connect();
      final prev = sock.onFrame!;
      sock.onFrame = (frame) {
        if (frame['method'] == 'chat.send') {
          sock.push({
            'type': 'res',
            'id': frame['id'],
            'ok': true,
            'payload': {'runId': 'ag-act-1', 'status': 'started'},
          });
        } else {
          prev(frame);
        }
      };

      await ctrl.sendMessage(
        rawText: 'Please set up a Roman bridge Short project and queue a publish approval for review.',
        threadKey: 'home',
      );
      final sentPrompt = sock.sent
          .lastWhere((f) => f['method'] == 'chat.send')['params']['message']
          .toString();
      expect(sentPrompt, contains('creator-action'));

      sock.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': 'ag-act-1',
          'sessionKey': 'agent:creator-manager:main',
          'seq': 1,
          'state': 'final',
          'message': {
            'role': 'assistant',
            'content': [
              {
                'type': 'text',
                'text': 'Created the workspace and queued an approval for you.\n\n```creator-action\n[{"type":"create_project","name":"Pantheon Short","goal":"Dome concrete"},{"type":"request_approval","action":"publish","destination":"YouTube","contentVersion":"v1","preview":"Pantheon draft"}]\n```',
              },
            ],
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final reply = ws.messages('home').last;
      expect(reply['body'], 'Created the workspace and queued an approval for you.');
      expect(reply['body'], isNot(contains('creator-action')));
      expect(reply['actionSummary'], contains('Pantheon Short'));
      expect(reply['project'], isNotNull);
      expect(reply['approvalId'], isNotNull);
      expect(ws.active.single['name'], 'Pantheon Short');
      expect(ws.pendingApprovals.length, 1);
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
