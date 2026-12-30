import 'dart:async';
import 'dart:io';

import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/ui/agent_timeline.dart';
import 'package:creator_agent/ui/design.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

void main() {
  test('Hark-style auto sky resolves dawn, morning, afternoon, dusk, and night phases', () {
    final ws = Workspace(sqlite3.openInMemory());
    expect(ws.skyMode, 'auto');
    expect(ws.resolveSkyPhase(DateTime(2026, 12, 23, 5, 30)), 'dawn');
    expect(ws.resolveSkyPhase(DateTime(2026, 12, 23, 9, 0)), 'morning');
    expect(ws.resolveSkyPhase(DateTime(2026, 12, 23, 14, 0)), 'afternoon');
    expect(ws.resolveSkyPhase(DateTime(2026, 12, 23, 18, 0)), 'dusk');
    expect(ws.resolveSkyPhase(DateTime(2026, 12, 23, 22, 0)), 'night');

    ws.skyMode = 'dusk';
    expect(ws.resolveSkyPhase(DateTime(2026, 12, 23, 9, 0)), 'dusk');
    expect(ws.isDayTheme, false);

    ws.skyMode = 'morning';
    expect(ws.isDayTheme, true);
    ws.dispose();
  });

  test('extractSourceCards formats YouTube, Web, X, and Reddit results cleanly', () {
    final ytCards = extractSourceCards('ca_youtube_search', {
      'videos': [
        {
          'title': '1,000 Viral Hooks Studied',
          'channel': 'heyDominik',
          'viewCount': 913996,
          'url': 'https://www.youtube.com/watch?v=Xqy9L-88wcw',
        },
      ],
    });
    expect(ytCards.single['kind'], 'youtube');
    expect(ytCards.single['meta'], 'heyDominik · 914.0K views');

    final rdCards = extractSourceCards('ca_reddit_search', {
      'posts': [
        {
          'title': 'Best Shorts retention tips',
          'subreddit': 'r/NewTubers',
          'url': 'https://www.reddit.com/r/NewTubers/test',
        },
      ],
    });
    expect(rdCards.single['kind'], 'reddit');
    expect(rdCards.single['meta'], 'r/NewTubers');
  });

  test('Parallel delegation only runs explicitly assigned legacy roles', () async {
    final sock = FakeLink();
    final client = buildFakeEngine(sock);
    final dir = Directory.systemTemp.createTempSync('ca-v060-par-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeDirect;
      final p = ws.create('Bridge Short', 'Roman arches', 0)
        ..remove('policy')
        ..['team'] = [0, 1];
      ws.data['migrationState'] = {'status': 'legacy'};
      ws.startBrief(p, 'Legacy parallel delegation fixture');
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      engine: client,
      autoStart: false,
    );
    try {
      await client.connect();
      var seq = 0;
      sock.onFrame = (frame) {
        if (frame['method'] == 'chat.send') {
          seq++;
          final runId = 'par-$seq';
          final sKey = frame['params']['sessionKey'];
          sock.push({'type': 'res', 'id': frame['id'], 'ok': true, 'payload': {'runId': runId, 'status': 'started'}});
          scheduleMicrotask(() {
            sock.push({
              'type': 'event',
              'event': 'chat',
              'payload': {
                'runId': runId,
                'sessionKey': sKey,
                'seq': 1,
                'state': 'final',
                'message': {
                  'role': 'assistant',
                  'content': [{'type': 'text', 'text': 'Completed specialist run $runId'}],
                },
              },
            });
          });
        }
      };

      await ctrl.delegateParallel(
        fromThread: '${p["id"]}/0',
        projectId: p['id'].toString(),
        tasks: const [
          (roleIndex: 1, instruction: 'Find Roman bridge facts'),
          (roleIndex: 6, instruction: 'Suggest cover titles'),
        ],
      );
      expect(seq, 1);
      expect(ws.delegations.length, 1);
      expect(ws.delegations.single['toThread'], '${p["id"]}/1');
      expect(ws.delegations.single['status'], 'complete');
      expect(p['team'], [0, 1]);

      p['team'] = [0, 1, 6];
      await ctrl.delegateParallel(
        fromThread: '${p["id"]}/0',
        projectId: p['id'].toString(),
        tasks: const [
          (roleIndex: 1, instruction: 'Find Roman bridge facts'),
          (roleIndex: 6, instruction: 'Suggest cover titles'),
        ],
      );
      expect(ws.delegations.length, 3);
      expect(ws.delegations.every((d) => d['status'] == 'complete'), true);
      final pmMsgs = ws.messages('${p["id"]}/0').map((m) => m['source']).toList();
      expect(pmMsgs, contains('Researcher report'));
      expect(pmMsgs, contains('Designer report'));
    } finally {
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  for (final size in [const Size(1280, 720), const Size(360, 760)]) {
    testWidgets('0.6.0 timeline, source cards, goal card, and autocomplete render cleanly at $size', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      final ws = Workspace(sqlite3.openInMemory());
      ws.skyMode = 'dusk';
      ws.create('Bridge Short', 'Roman arches', 0);
      ws.add('home', 'Checked YouTube trends.',
          source: 'Creator manager',
          state: 'complete',
          steps: [
            {
              'id': 's1',
              'tool': 'ca_youtube_search',
              'label': 'ca_youtube_search',
              'status': 'done',
              'durationMs': 1400,
              'preview': 'Found 2 results',
              'raw': '{"ok": true}',
            },
          ],
          sourceCards: [
            {
              'kind': 'youtube',
              'title': 'Roman Bridge Mystery',
              'url': 'https://www.youtube.com/watch?v=abc',
              'meta': 'HistoryLab · 210K views',
            },
          ]);
      final goal = ws.createGoal(
        projectId: ws.active.single['id'].toString(),
        title: 'Produce Bridge Short',
        steps: [
          {'id': 'r', 'role': 'Researcher', 'title': 'Find facts', 'status': 'done'},
          {'id': 'e', 'role': 'Editor', 'title': 'Render MP4', 'status': 'running'},
        ],
      );

      await t.pumpWidget(CreatorApp(ws));
      await t.pumpAndSettle();
      expect(find.text('1 step completed · 1.4s'), findsOneWidget);
      expect(find.text('Roman Bridge Mystery'), findsOneWidget);
      // Typing `/` triggers autocomplete strip.
      await t.enterText(find.byType(TextField).last, '/');
      await t.pumpAndSettle();
      expect(find.text('/goal · Run full Goal pipeline'), findsOneWidget);
      expect(t.takeException(), isNull);

      await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          backgroundColor: studioBg,
          body: goalProgressCard(goal: goal, onRun: () {}, onOpen: () {}),
        ),
      ));
      await t.pumpAndSettle();
      expect(find.text('1/2'), findsOneWidget);
      expect(t.takeException(), isNull);

      await t.pumpWidget(const SizedBox());
      ws.dispose();
    });
  }
}
