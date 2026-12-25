import 'dart:async';
import 'dart:io';

import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/agent_timeline.dart';
import 'package:creator_agent/design.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'openclaw_test.dart' show FakeGatewaySocket, buildFakeClient;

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

  test('AgentController tracks live OpenClaw agent tool events into bubble step timeline', () async {
    final sock = FakeGatewaySocket();
    final client = buildFakeClient(sock);
    final dir = Directory.systemTemp.createTempSync('ca-v060-evt-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeDirect;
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
            'payload': {'runId': 'live-evt-1', 'status': 'started'},
          });
        } else {
          prev(frame);
        }
      };

      await ctrl.sendMessage(
        rawText: 'Find trending YouTube Shorts hooks.',
        threadKey: 'home',
      );
      // Emit OpenClaw native Protocol v4 `agent` tool start/result events.
      sock.push({
        'type': 'event',
        'event': 'agent',
        'payload': {
          'runId': 'live-evt-1',
          'sessionKey': 'agent:creator-manager:main',
          'stream': 'tool',
          'ts': 1000,
          'data': {
            'phase': 'start',
            'toolCallId': 'tc-1',
            'name': 'ca_youtube_search',
            'args': {'query': 'shorts hooks'},
          },
        },
      });
      await Future<void>.delayed(Duration.zero);
      var msg = ws.messages('home').last;
      expect((msg['steps'] as List).single['status'], 'running');

      sock.push({
        'type': 'event',
        'event': 'agent',
        'payload': {
          'runId': 'live-evt-1',
          'sessionKey': 'agent:creator-manager:main',
          'stream': 'tool',
          'ts': 2600,
          'data': {
            'phase': 'result',
            'toolCallId': 'tc-1',
            'name': 'ca_youtube_search',
            'result': {'ok': true, 'videos': []},
          },
        },
      });
      sock.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': 'live-evt-1',
          'sessionKey': 'agent:creator-manager:main',
          'seq': 1,
          'state': 'final',
          'message': {
            'role': 'assistant',
            'content': [{'type': 'text', 'text': 'Checked YouTube Shorts trends.'}],
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      msg = ws.messages('home').last;
      final step = (msg['steps'] as List).single as Map;
      expect(step['status'], 'done');
      expect(step['durationMs'], 1600);
      expect(msg['body'], 'Checked YouTube Shorts trends.');
    } finally {
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  test('Hermes-style parallel delegation runs concurrently and posts reports back', () async {
    final sock = FakeGatewaySocket();
    final client = buildFakeClient(sock);
    final dir = Directory.systemTemp.createTempSync('ca-v060-par-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeDirect;
    final p = ws.create('Bridge Short', 'Roman arches', 0);
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      client: client,
      autoStartRuntime: false,
    );
    try {
      await client.connect();
      var seq = 0;
      final prev = sock.onFrame!;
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
        } else {
          prev(frame);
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
      expect(ws.delegations.length, 2);
      expect(ws.delegations.every((d) => d['status'] == 'completed'), true);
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
