import 'dart:io';

import 'package:creator_agent/agent_controller.dart';
import 'package:creator_agent/agent_timeline.dart';
import 'package:creator_agent/design.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/rich_text.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'openclaw_test.dart' show FakeGatewaySocket, buildFakeClient;

void main() {
  testWidgets('links keep parentheses inside the address', (t) async {
    const url = 'https://en.wikipedia.org/wiki/Rome_(city)';
    final opened = <String>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RichMessageBody(
            '# Read [Rome]($url) (see $url).',
            color: ink,
            onOpenUrl: opened.add,
          ),
        ),
      ),
    );
    for (final rich in t.widgetList<RichText>(find.byType(RichText))) {
      rich.text.visitChildren((s) {
        if (s is TextSpan && s.recognizer is TapGestureRecognizer) {
          (s.recognizer! as TapGestureRecognizer).onTap!();
        }
        return true;
      });
    }
    expect(opened, [url, url]);
    expect(stripMarkdown('[Rome]($url) next'), 'Rome next');
  });

  test('stripMarkdown cleans sidebar previews cleanly', () {
    expect(
      stripMarkdown("Hey! We're still in **Planning** for **A YouTube sorts production.**"),
      "Hey! We're still in Planning for A YouTube sorts production.",
    );
    expect(
      stripMarkdown('Check [Jared Owen](https://youtu.be/abc) `299s` — **20M views**'),
      'Check Jared Owen 299s — 20M views',
    );
    expect(
      stripMarkdown('### 1. Trends\n---\n- *3D explainers*'),
      'Trends 3D explainers',
    );
  });

  test('humanizeToolName turns internal ca_* identifiers into Antigravity-style verbs', () {
    expect(humanizeToolName('ca_youtube_search'), 'Searched YouTube');
    expect(humanizeToolName('ca_youtube_search', status: 'running'), 'Searching YouTube');
    expect(humanizeToolName('ca_youtube_search', status: 'error'), 'YouTube search failed');
    expect(humanizeToolName('ca_add_source'), 'Saved project source');
    expect(humanizeToolName('ca_render_hyperframes', status: 'running'), 'Rendering 9:16 MP4');
    expect(humanizeToolName('ca_browser_snapshot'), 'Captured page snapshot');
  });

  for (final size in [const Size(1280, 720), const Size(360, 760)]) {
    testWidgets('RichMessageBody renders Researcher GFM table, rules, nested italic+code, and clickable URLs at $size', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      t.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      const sample = '''
Yes — **3D animation explainers** are strong **evergreen** formats.

*(Fetched **2026-12-24**, `08:06–08:08 UTC`. Note: `yt-dlp` did not return dates.)*

---

### 1. The 3 Proven Evergreen Formats
#### C. Micro-Curiosity Shorts
- *The Student With The Answers* · https://www.youtube.com/shorts/8H_kI3jisUc
- *Why Airplane Bathrooms Have Ashtrays* · https://www.youtube.com/shorts/l6wc3_g3phc

*(For broader lists: **DecodingYT** `867,364 views` https://www.youtube.com/watch?v=FioWlQQG2fU, **Alex Christian** `66,984 views` https://www.youtube.com/watch?v=_UGtVdyJIxA.)*

---

### 2. Which Format Fits *You* Best?

| Format | Evergreen Ceiling | Fit |
|---|---|---|
| **Pure 3D "How It Works"** | Very high (4M–20M views) | **Strongest** |
| **3D Documentary** (`fern` style) | Very high (7.5M–9M views) | Better long-form |

> Verified via [OpenClaw Docs](https://example.com/docs)

```json
{"ok": true}
```
''';
      final opened = <String>[];
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: Scaffold(
            backgroundColor: Colors.white,
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: RichMessageBody(
                sample,
                color: ink,
                onOpenUrl: opened.add,
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      // Must render real Table and Divider widgets, never raw markdown tokens!
      expect(find.byType(Table), findsOneWidget);
      expect(find.byType(Divider), findsAtLeastNWidgets(2));
      expect(t.takeException(), isNull);

      // Verify zero raw backticks, asterisks, triple dashes, or pipe separators leaked.
      final allText = t.widgetList<RichText>(find.byType(RichText))
          .map((rt) => rt.text.toPlainText())
          .join('\n');
      expect(allText, isNot(contains('`867,364')));
      expect(allText, isNot(contains('**Pure')));
      expect(allText, isNot(contains('|---|')));
      expect(allText, isNot(contains('---')));
      expect(allText, contains('867,364 views'));
      expect(allText, contains('Pure 3D "How It Works"'));
      expect(allText, contains('Copy'));
    });

    testWidgets('WorkingPulseRow, light AgentStepTimeline rail, and expandable source strip render cleanly at $size', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      var stopped = false;
      final cards = List.generate(
        6,
        (i) => {
          'kind': 'youtube',
          'title': 'Sample Video $i',
          'url': 'https://www.youtube.com/watch?v=id$i',
          'meta': 'Channel $i · 100K views',
        },
      );
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: Scaffold(
            backgroundColor: Colors.white,
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  WorkingPulseRow(
                    phase: 'Searching YouTube',
                    startedAt: DateTime.now().subtract(const Duration(seconds: 4)),
                    onStop: () => stopped = true,
                  ),
                  AgentStepTimeline(
                    steps: const [
                      {
                        'id': '1',
                        'tool': 'ca_youtube_search',
                        'label': 'Running ca_youtube_search',
                        'status': 'done',
                        'durationMs': 1400,
                        'preview': 'Found 6 results',
                        'raw': '{"videos": 6}',
                      },
                      {
                        'id': '2',
                        'tool': 'ca_add_source',
                        'label': 'ca_add_source',
                        'status': 'running',
                        'preview': 'Saving benchmark source',
                      },
                    ],
                    phaseLabel: 'Saving project source',
                    toolRound: 2,
                    startedAt: DateTime.now().subtract(const Duration(seconds: 5)),
                  ),
                  richSourceStrip(cards: cards, onOpenUrl: (_) {}, lightSurface: true),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pump();
      expect(find.text('Searching YouTube…'), findsOneWidget);
      expect(find.text('Searched YouTube'), findsOneWidget);
      expect(find.text('Saving project source'), findsOneWidget);
      expect(find.text('R2/3'), findsOneWidget);
      expect(find.text('+2 more sources'), findsOneWidget);
      await t.tap(find.text('+2 more sources'));
      await t.pump();
      expect(find.text('Sample Video 5'), findsOneWidget);
      await t.tap(find.text('Stop'));
      expect(stopped, isTrue);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  test('clip strips trailing dots before ellipsis so .... never appears', () {
    expect(clip('Researching formats....', 20), isNot(contains('..')));
    expect(clip('Researching formats.', 18), endsWith('…'));
    expect(clip('Short', 10), 'Short');
  });

  for (final size in [const Size(1280, 720), const Size(360, 760)]) {
    testWidgets('Grouped Settings dialog removes duplicates and renders cleanly at $size', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      final ws = Workspace(sqlite3.openInMemory());
      await t.pumpWidget(CreatorApp(ws));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Settings (Ctrl+,)'));
      await t.pumpAndSettle();

      expect(find.text('ACCOUNT & ENGINE'), findsOneWidget);
      expect(find.text('PREFERENCES'), findsOneWidget);
      expect(find.text('SAFETY & SYSTEM'), findsOneWidget);
      expect(find.text('Models & usage'), findsOneWidget);
      expect(find.text('Built-in tools'), findsOneWidget);
      expect(find.text('Accounts'), findsOneWidget);
      expect(find.descendant(of: find.byType(Dialog), matching: find.text('Daily check-ins')), findsOneWidget);
      // Verify removed duplicate content entries are no longer cluttering Settings!
      expect(find.descendant(of: find.byType(Dialog), matching: find.text('Private drafts')), findsNothing);
      expect(find.descendant(of: find.byType(Dialog), matching: find.text('Channel review')), findsNothing);
      // Verify inline preference toggles work cleanly.
      await t.ensureVisible(find.widgetWithText(ChoiceChip, 'Fast'));
      await t.tap(find.widgetWithText(ChoiceChip, 'Fast'));
      await t.pumpAndSettle();
      expect(ws.thinkingMode, 'low');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      ws.dispose();
    });
  }

  test('Auto thinking router picks Low/Medium/High, slims follow-up prompts, and skips redundant sessionsPatch', () async {
    final sock = FakeGatewaySocket();
    final client = buildFakeClient(sock);
    final dir = Directory.systemTemp.createTempSync('ca-v0110-fast-');
    final ws = Workspace(sqlite3.openInMemory());
    ws.chatMode = chatModeDirect;
    ws.data['activeOpenClawModel'] = 'antigravity-cli/gemini-helium-high';
    final p = ws.create('Shorts Lab', 'Explain 3D mechanisms', 0);
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      client: client,
      autoStartRuntime: false,
    );
    try {
      expect(ctrl.classifyTurnEffort('hey'), 'low');
      expect(ctrl.classifyTurnEffort('Thanks, looks good!'), 'low');
      expect(ctrl.classifyTurnEffort('Research the best evergreen YouTube Shorts niches and compare formats'), 'high');
      expect(ctrl.classifyTurnEffort('Rewrite this opening sentence so it feels tighter and easier to speak aloud in front of a camera without sounding robotic'), 'medium');

      ws.thinkingMode = 'low';
      expect(ctrl.classifyTurnEffort('Research best YouTube Shorts niches'), 'low');
      ws.thinkingMode = 'auto';

      final fullPrompt = ctrl.buildScopedPrompt('hi there', p, 1, isFollowUp: false);
      final slimPrompt = ctrl.buildScopedPrompt('hi there', p, 1, isFollowUp: true);
      expect(slimPrompt.length, lessThan(fullPrompt.length * 0.35));

      await client.connect();
      var patchCount = 0;
      String? lastSentMsg;
      final prev = sock.onFrame!;
      sock.onFrame = (frame) {
        if (frame['method'] == 'sessions.patch') {
          patchCount++;
          sock.push({'type': 'res', 'id': frame['id'], 'ok': true, 'payload': {'ok': true}});
        } else if (frame['method'] == 'chat.send') {
          lastSentMsg = frame['params']['message']?.toString();
          final sKey = frame['params']['sessionKey'];
          sock.push({'type': 'res', 'id': frame['id'], 'ok': true, 'payload': {'runId': 'r-$patchCount-${lastSentMsg?.length}', 'status': 'started'}});
          Future.microtask(() => sock.push({
            'type': 'event',
            'event': 'chat',
            'payload': {
              'runId': 'r-$patchCount-${lastSentMsg?.length}',
              'sessionKey': sKey,
              'seq': 1,
              'state': 'final',
              'message': {'role': 'assistant', 'content': [{'type': 'text', 'text': 'Quick reply!'}]},
            },
          }));
        } else {
          prev(frame);
        }
      };

      await ctrl.sendMessage(rawText: 'hey there', threadKey: '${p["id"]}/0', project: p, roleIdx: 0, forceAi: true);
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(patchCount, 1);
      expect(lastSentMsg, startsWith('<!--ca-effort:low-->'));

      await ctrl.sendMessage(rawText: 'sounds great', threadKey: '${p["id"]}/0', project: p, roleIdx: 0, forceAi: true);
      await Future<void>.delayed(const Duration(milliseconds: 25));
      // Second turn on the same model MUST skip blocking sessions.patch!
      expect(patchCount, 1);
      expect(lastSentMsg!.length, lessThan(450));
    } finally {
      ctrl.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
