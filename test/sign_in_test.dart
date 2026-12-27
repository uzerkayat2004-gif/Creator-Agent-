import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/main.dart' show CreatorApp;
import 'package:creator_agent/tools/browser_service.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/sign_in_sites.dart';
import 'package:creator_agent/ui/sign_in_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

/// Answers like the browser service, with a sign-in window that never opens.
class _Browser extends BrowserServiceClient {
  _Browser(String dir) : super(dataDir: dir);
  final calls = <Map<String, dynamic>>[];
  final signedIn = <String>{};
  String? window;

  @override
  Future<Map<String, dynamic>> call(
    Map<String, dynamic> payload, {
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    calls.add(Map.of(payload));
    switch (payload['action']) {
      case 'sign_in':
        if (payload['fromAgent'] == true)
          return {'ok': false, 'error': 'Only the creator can sign in.'};
        window = payload['site'].toString();
        return {'ok': true, 'signInOpen': true};
      case 'signed_in':
        return {'ok': true, 'signedIn': signedIn.contains(payload['site'])};
      case 'open':
        return {
          'ok': true,
          'needsUser': true,
          'blockerReason':
              'Sign-in page detected — press Sign in to log in yourself.',
          'url': 'https://x.com/i/flow/login',
        };
    }
    return {'ok': true, 'awake': false, 'signInOpen': window != null};
  }
}

void main() {
  test('only a sign-in page of a known site asks for a sign-in', () {
    expect(signInSiteFor('https://twitter.com/home'), 'x');
    expect(signInSiteFor('https://m.youtube.com/watch?v=1'), 'youtube');
    expect(signInSiteFor('https://notlinkedin.com/login'), isNull);
    const wall = 'Sign-in page detected — press Sign in to log in yourself.';
    expect(
      signInAsked(
        'ca_browser_open',
        {
          'needsUser': true,
          'blockerReason': wall,
          'url': 'https://www.linkedin.com/login',
        },
        project: 'p1',
        role: 'researcher',
      ),
      {'site': 'linkedin', 'projectId': 'p1', 'role': 'researcher'},
    );
    expect(
      signInAsked('ca_browser_open', {
        'needsUser': true,
        'blockerReason': 'Human verification',
        'url': 'https://x.com',
      }),
      isNull,
    );
    expect(
      signInAsked('ca_web_fetch', {
        'needsUser': true,
        'blockerReason': wall,
        'url': 'https://x.com',
      }),
      isNull,
    );
    expect(
      signInAsked('ca_browser_open', {
        'needsUser': true,
        'blockerReason': wall,
        'url': 'https://bank.example',
      }),
      isNull,
    );
    expect(
      signInAsked('ca_sign_in_request', {
        'signIn': {'site': 'made-up'},
      }),
      isNull,
    );
    expect(
      signInAsked('ca_browser_open', {
        'ok': true,
        'url': 'https://x.com/i/jf/onboarding/web?mode=login',
      })?['site'],
      'x',
    );
    expect(
      signInAsked('ca_browser_open', {'ok': true, 'url': 'https://x.com/home'}),
      isNull,
    );
  });

  testWidgets(
    'an agent puts a sign-in button in the chat, the creator signs in once and is not asked again',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 1000);
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('ca-sign-in-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final ws = Workspace(sqlite3.openInMemory())
        ..profile['name'] = 'Ari'
        ..chatMode = chatModeDirect;
      final browser = _Browser(dir.path);
      await t.runAsync(() => browser.useShared(true));
      final sock = FakeLink();
      final ctrl = AgentController(
        workspace: ws,
        dataDir: dir.path,
        engine: buildFakeEngine(sock),
        autoStart: false,
      );
      ctrl.bridge = CreatorBridgeServer(
        workspace: ws,
        dataDir: dir.path,
        browser: browser,
      );
      await t.pumpWidget(CreatorApp(ws, controller: ctrl));
      await t.pump(const Duration(milliseconds: 500));

      final session = ws.sessionKeyFor('home');
      final results = <Map<String, dynamic>>[];
      Future<void> ask(
        String words,
        List<(String, Map<String, dynamic>)> tools,
      ) => t.runAsync(() async {
        sock.onFrame = (frame) async {
          if (frame['method'] != 'chat.send') return;
          sock.push({
            'type': 'res',
            'id': frame['id'],
            'ok': true,
            'payload': {'runId': words, 'status': 'started'},
          });
          for (final (tool, args) in tools) {
            results.add(await ctrl.runProviderTool(session, tool, args));
          }
          sock.push({
            'type': 'event',
            'event': 'chat',
            'payload': {
              'runId': words,
              'sessionKey': session,
              'seq': 1,
              'state': 'final',
              'message': {
                'role': 'assistant',
                'content': [
                  {'type': 'text', 'text': 'Reply to $words'},
                ],
              },
            },
          });
        };
        await ctrl.sendMessage(rawText: words, threadKey: 'home');
        for (var i = 0; i < 50 && ctrl.activeRunFor('home') != null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });

      await t.runAsync(() => (ctrl.engine as FakeEngine).connect());
      await ask('connect my LinkedIn', [
        ('ca_sign_in_request', {'site': 'linkedin'}),
        ('ca_sign_in_request', {'site': 'x'}),
      ]);
      await t.pump(const Duration(milliseconds: 500));
      expect(results.first['needsUser'], isTrue);
      expect(results.first['message'], contains('Sign in to LinkedIn'));
      expect(
        results.last['stop'],
        isTrue,
        reason: 'the agent waits for the creator after asking',
      );
      final button = find.widgetWithText(FilledButton, 'Sign in to LinkedIn');
      expect(button, findsOneWidget);
      expect(find.text('Signed in to LinkedIn'), findsNothing);

      await t.ensureVisible(button);
      await t.tap(button);
      await t.pump(const Duration(milliseconds: 100));
      final opened = browser.calls.lastWhere((c) => c['action'] == 'sign_in');
      expect(opened, containsPair('site', 'linkedin'));
      expect(opened, containsPair('fromAgent', false));
      expect(opened, containsPair('projectId', 'home'));
      expect(find.text('Waiting for you'), findsOneWidget);

      // Closing the window without signing in is reported honestly.
      browser.window = null;
      await t.pump(const Duration(seconds: 2));
      await t.pump(const Duration(milliseconds: 100));
      expect(
        find.textContaining('No LinkedIn sign-in was found'),
        findsOneWidget,
      );
      expect(ws.data['signIns'], anyOf(isNull, isEmpty));

      await t.tap(find.widgetWithText(FilledButton, 'Sign in to LinkedIn'));
      await t.pump(const Duration(milliseconds: 100));
      browser
        ..signedIn.add('linkedin')
        ..window = null;
      await t.pump(const Duration(seconds: 2));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Signed in to LinkedIn'), findsOneWidget);
      expect(
        find.textContaining('You will not be asked again'),
        findsOneWidget,
      );
      expect(ws.data['signIns'], {'shared/linkedin': true});

      // The next request finds the saved sign-in and adds no button.
      results.clear();
      await ask('read my LinkedIn inbox', [
        ('ca_sign_in_request', {'site': 'linkedin'}),
      ]);
      await t.pump(const Duration(milliseconds: 500));
      expect(results.single['signedIn'], isTrue);
      expect(results.single.containsKey('needsUser'), isFalse);
      expect(find.byType(SignInCard), findsOneWidget);

      // A browser that stops at X's sign-in page gets a button for X.
      await ask('open x.com', [
        ('ca_browser_open', {'url': 'https://x.com/home'}),
      ]);
      await t.pump(const Duration(milliseconds: 500));
      expect(find.widgetWithText(FilledButton, 'Sign in to X'), findsOneWidget);
      // The button names the browser the agent used, not always Main Chat's.
      expect(results.last['projectId'], 'home');
      expect(results.last['role'], 'creator-manager');
      expect(
        signInAsked('ca_browser_open', {
          ...results.last,
          'projectId': 'p1',
          'role': 'x-agent',
        }),
        {'site': 'x', 'projectId': 'p1', 'role': 'x-agent'},
      );

      await t.pumpWidget(const SizedBox());
      await t.runAsync(() async => ctrl.dispose());
      ws.dispose();
    },
  );
}
