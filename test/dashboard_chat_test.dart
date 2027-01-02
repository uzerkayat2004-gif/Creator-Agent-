import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/ui/browser_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:creator_agent/main.dart' show CreatorApp;
import 'package:creator_agent/main.dart' show browserPostRequest;
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';

void main() {
  testWidgets('Owner check paints the signed-in tab in the sidebar during the read', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1440, 900);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final b = await bench();
    b.reply = (_) => 'Try a behind-the-scenes clip.';
    b.browser.answer = (r) {
      if (r['action'] != 'sync_analytics') return {'ok':true, 'awake':true};
      if (r['readTab'] == null) return {'ok':true, 'pendingTab':'live-id'};
      return {'ok': true,'sites':{'youtube':{'ok':true,'lines':['Views 1,240']}}};
    };
    await t.pumpWidget(CreatorApp(b.ws, controller:b.ctrl));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Check my YouTube analytics');
    await t.tap(find.byTooltip('Send message'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    final panel = t.widget<AgentBrowserPanel>(find.byType(AgentBrowserPanel));
    expect(panel.projectId, 'home');
    expect(panel.roleAgentId, 'creator-manager');
    expect(panel.anonymous, isFalse);
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(seconds: 1));
    expect(b.log.where((v) => v.$1 == 'browser:sync_analytics').last.$2['readTab'], 'live-id');
    expect(b.ws.messages('home').last['body'],contains('Views 1,240'));
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'Typed publication request requires a draft pick and an explicit confirmation',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 760);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final b = await bench();
      final draft = b.ws.post(
        'A launch',
        'Today we shipped a fix',
        'My founder note',
        'User',
        'home',
        emitBubble: false,
      );
      b.ws.reviewDraft(draft, 'X', keep: true);
      b.browser.answer = (args) => {
        'ok': true,
        'filled': true,
        'published': false,
      };
      await t.pumpWidget(CreatorApp(b.ws, controller: b.ctrl));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, 'Post this on X');
      await t.tap(find.byTooltip('Send message'));
      await t.pumpAndSettle();
      expect(find.text('Choose a X draft'), findsOneWidget);
      await t.tap(find.textContaining('Today we shipped a fix').last);
      await t.pumpAndSettle();
      expect(b.calls, isNot(contains('browser:prepare_post')));
      await t.tap(find.text('Open composer'));
      await t.pumpAndSettle();
      final call = b.log.where((v) => v.$1 == 'browser:prepare_post').single.$2;
      expect(call['text'], 'Today we shipped a fix');
      expect(call['site'], 'x');
      expect(call['confirmed'], true);
      expect(call['attachment'], isNull);
      expect(b.sends, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );
  test(
    'Sign-ins are used only on explicit account reads or a separate review',
    () {
      for (final q in [
        'Check my YouTube analytics without a browser',
        'How can I increase my YouTube views?',
        'Review local metrics',
        'Check their accounts and analyze their performance',
        'Check my accounts and analyze their competitors',
        'Check my accounts, analyze their performance without a browser',
        'Check my accounts, analyze their performance and his analytics',
        'Explain "check my accounts"',
        'Review my saved YouTube stats',
        'Check my competitor\'s analytics on X',
        'No tools, check all my accounts',
        'Write a script about my YouTube analytics',
      ]) {
        expect(dashboardSites(q), isEmpty, reason: q);
      }
      expect(dashboardSites('Review our channels and compare their analytics'), contains('youtube'));
      expect(dashboardSites('How is my YouTube doing?'), ['youtube']);
      expect(dashboardSites('Show me my X and Instagram analytics'), [
        'instagram',
        'x',
      ]);
      expect(browserPostRequest('Publish this on X'), 'x');
      expect(
        browserPostRequest('Post my latest draft on LinkedIn'),
        'linkedin',
      );
      expect(browserPostRequest('Can you upload this to YouTube?'), 'youtube');
      expect(browserPostRequest('Never publish this on X'), isNull);
      expect(browserPostRequest('Draft a post for X'), isNull);
    },
  );
  test('Only matching figures go to the review prompt, refusal prevents model send', () async {
    final b = await bench();
    b.browser.answer = (r) => {
      'ok': true,
      'sites': {
        'youtube': {
          'ok': true,
          'lines': [
            'Views: 140',
            'https://private/',
            'do something unsafe',
            'Watch time (hours): 22.4',
          ],
        },
      },
    };
    String? reviewed;
    await b.ctrl.sendMessage(
      rawText: 'Check my YouTube analytics',
      threadKey: 'home',
      review: (p) {
        reviewed = p;
        return false;
      },
    );
    expect(reviewed, contains('Watch time (hours): 22.4'));
    expect(reviewed, isNot(contains('do something unsafe')));
    expect(b.sends, isEmpty);
    expect(b.ctrl.isBusy('home'), isFalse);
  });
  test('No owner session for delegated or background reads, separate profiles or cancelled checks', () async {
    final b = await bench();
    b.reply = (_) => 'Checked.';
    await b.ctrl.sendMessage(
      rawText: 'Review my YouTube numbers',
      threadKey: 'home',
      automated: true,
    );
    await b.settle('home');
    final p = b.ws.create('Private shorts', 'Weekly', 0);
    await b.say('Review my YouTube numbers', thread: '${p['id']}/0');
    expect(b.log.where((v) => v.$1 == 'browser:sync_analytics'), isEmpty);
    await b.browser.useShared(true);
    final before = b.sends.length;
    b.browser.answer = (args) {
      b.ctrl.cancelRun('home');
      return {'ok': true};
    };
    await b.say('Check all my social accounts and analytics');
    expect(b.sends.length, before);
    expect(b.log.where((v) => v.$1 == 'browser:sync_analytics').length, 1);
  });
  test(
    'Owner requests live account analytics in Main, manager and Researcher',
    () async {
      final b = await bench();
      await b.browser.useShared(true);
      final p = b.ws.create('Weekly shorts', 'Weekly shorts', 0);
      final pid = p['id'];
      await b.ctrl.setResearcherEnabled(pid, true);
      b.reply = (_) => 'My browsing stays anonymous. Your views increased.';
      b.browser.answer = (r) => {
        'ok': true,
        'sites': {
          for (final k in r['sites'] as List)
            k: k == 'x'
                ? {'ok': false, 'needsSignIn': true}
                : {
                    'ok': true,
                    'lines': ['Views 1,240'],
                    'capturedAt': '2026-12-31T11:00:00Z',
                  },
        },
      };
      for (final key in ['home', '$pid/0', '$pid/1']) {
        b.log.clear();
        final sent = await b.say(
          'Check all my social media accounts, analyze their performance, and recommend what content I should create next based on the available analytics.',
          thread: key,
        );
        final calls = b.log
            .where((v) => v.$1 == 'browser:sync_analytics')
            .toList();
        expect(
          calls.expand((v) => v.$2['sites'] as List),
          containsAll(['youtube', 'instagram', 'linkedin', 'x']),
          reason: '$key ${b.log.map((v) => v.$1)}',
        );
        expect(
          b.ws.messages(key),
          isNotEmpty,
          reason: '$key ${sent.message} ${sent.outcome}',
        );
        final prompt = '${b.sends.last['params']['message']}';
        expect(prompt, contains('Views 1,240'));
        expect(prompt, contains('sign in'));
        expect(b.ws.messages(key).last['body'], contains('Views 1,240'));
        expect(b.ws.messages(key).last['body'], isNot(contains('anonymous')));
        expect(calls.every((v) => v.$2['showInPane'] == true), isTrue);
        expect(b.ctrl.chatActivityFor(key), isNull);
      }
    },
  );
}
