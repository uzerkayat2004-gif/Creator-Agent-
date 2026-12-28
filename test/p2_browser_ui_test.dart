import 'dart:async';

import 'package:creator_agent/tools/browser_service.dart';
import 'package:creator_agent/ui/browser_live.dart';
import 'package:creator_agent/ui/browser_panel.dart';
import 'package:creator_agent/ui/design.dart' as design;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _pixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

class _Browser extends BrowserServiceClient {
  _Browser() : super(dataDir: '.');

  final calls = <Map<String, dynamic>>[];
  final captures = <BrowserCancellation>[];
  Completer<Map<String, dynamic>>? pending;
  Map<String, dynamic>? error;
  bool paused = false;
  bool redacted = false;
  final tabs = [
    <String, dynamic>{'index': 0, 'title': 'Reading list', 'active': true},
  ];

  @override
  Future<Map<String, dynamic>> callCancellable(
    Map<String, dynamic> payload, {
    required BrowserCancellation cancellation,
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) {
    captures.add(cancellation);
    return super.callCancellable(payload, cancellation: cancellation);
  }

  @override
  Future<Map<String, dynamic>> call(
    Map<String, dynamic> payload, {
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    calls.add(payload);
    if (payload['action'] == 'takeover') paused = true;
    if (payload['action'] == 'release_control') paused = false;
    if (payload['action'] == 'new_tab') {
      tabs.last['active'] = false;
      tabs.add({'index': tabs.length, 'title': 'New tab', 'active': true});
    }
    if (payload['action'] == 'close_tab') {
      if (tabs.length == 1) {
        tabs.single['title'] = 'New tab';
      } else {
        tabs.removeAt(payload['tabIndex'] as int);
        tabs.last['active'] = true;
      }
    }
    if (pending case final wait?) return wait.future;
    return error ??
        {
          'ok': true,
          'awake': true,
          'paused': paused,
          'page_generation': 7,
          'tab_id': 'tab',
          'url': 'https://example.org/?v=1&utm_source=x#fragment',
          'title': 'Reading list',
          'identityLabel': 'Verified creator',
          'lastAction': 'Reading',
          'auth_redacted': redacted,
          'imageBase64': _pixel,
          'tabs': tabs,
        };
  }
}

Widget _panel(
  _Browser browser, {
  bool expanded = false,
  bool anonymous = false,
  VoidCallback? onExpand,
}) => AgentBrowserPanel(
  browser: browser,
  projectId: 'project',
  roleAgentId: 'producer',
  roleName: 'Producer',
  accentColor: Colors.green,
  isAgentBusy: false,
  expanded: expanded,
  anonymous: anonymous,
  onExpand: onExpand,
);

Future<void> _pump(WidgetTester tester, Widget body, {bool dark = false}) =>
    tester.pumpWidget(
      MaterialApp(
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        home: Scaffold(body: body),
      ),
    );

void main() {
  for (final dark in [false, true]) {
    testWidgets(
      'Context and controls fit in ${dark ? 'dark' : 'light'} layouts',
      (t) async {
        design.darkMode = dark;
        addTearDown(() => design.darkMode = false);
        final browser = _Browser();
        addTearDown(browser.dispose);
        var expanded = false;
        String? clipboard;
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = call.arguments['text'] as String?;
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        await _pump(
          t,
          StatefulBuilder(
            builder: (context, setState) => Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: expanded ? 760 : 320,
                child: _panel(
                  browser,
                  expanded: expanded,
                  anonymous: dark,
                  onExpand: () => setState(() => expanded = !expanded),
                ),
              ),
            ),
          ),
          dark: dark,
        );
        await t.pumpAndSettle();
        expect(find.text('Reading list'), findsNWidgets(2));
        expect(
          find.text(dark ? 'Anonymous' : 'Verified creator'),
          findsOneWidget,
        );
        await t.tap(find.byTooltip('Copy clean URL'));
        expect(clipboard, 'https://example.org/?v=1');
        await t.tap(find.byTooltip('Take over'));
        await t.pumpAndSettle();
        expect(
          browser.calls.singleWhere((call) => call['action'] == 'takeover'),
          allOf(
            containsPair('fromAgent', false),
            dark
                ? containsPair('anonymous', true)
                : isNot(contains('anonymous')),
          ),
        );
        expect(find.byTooltip('Release control'), findsOneWidget);
        await t.tap(find.byTooltip('Release control'));
        await t.pumpAndSettle();
        expect(
          browser.calls.any((call) => call['action'] == 'release_control'),
          isTrue,
        );
        await t.tap(find.byTooltip('Stop'));
        await t.pumpAndSettle();
        expect(browser.calls.any((call) => call['action'] == 'stop'), isTrue);
        await t.tap(find.byTooltip('Expand browser'));
        await t.pumpAndSettle();
        expect(find.byTooltip('Restore sidebar'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('Tab strip adds a tab and closes the selected tab', (t) async {
    final browser = _Browser();
    addTearDown(browser.dispose);
    await _pump(t, _panel(browser));
    await t.pumpAndSettle();
    final add = find.byTooltip('New tab');
    final close = find.byTooltip('Close tab');
    expect(close, findsOneWidget);
    expect(add, findsOneWidget);

    await t.tap(add);
    await t.pumpAndSettle();
    expect(browser.calls.where((c) => c['action'] == 'new_tab'), hasLength(1));
    expect(find.text('New tab'), findsOneWidget);
    expect(close, findsNWidgets(2));

    await t.tap(close.last);
    await t.pumpAndSettle();
    expect(
      browser.calls.singleWhere((c) => c['action'] == 'close_tab'),
      containsPair('tabIndex', 1),
    );
    expect(close, findsOneWidget);
    expect(add, findsOneWidget);
    await t.tap(close);
    await t.pumpAndSettle();
    expect(
      browser.calls.lastWhere((c) => c['action'] == 'close_tab'),
      containsPair('tabIndex', 0),
    );
    expect(close, findsOneWidget);
    expect(add, findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Collapsed live browser cancels capture and stops polling', (
    t,
  ) async {
    final browser = _Browser()..pending = Completer();
    final live = BrowserLive(
      client: browser,
      project: 'project',
      role: 'producer',
      running: () => true,
      anonymous: true,
    );
    addTearDown(browser.dispose);
    addTearDown(live.dispose);
    await _pump(t, BrowserLiveCard(live, onControl: () {}));
    await t.tap(find.byTooltip('Shrink browser view'));
    expect(browser.captures.first.isCancelled, isTrue);
    browser.pending!.complete({'ok': true, 'imageBase64': _pixel});
    await t.pump(const Duration(seconds: 3));
    expect(browser.calls, hasLength(1));
    expect(live.frame, isNull);
    browser.pending = null;
    live.toggle();
    await t.pump();
    expect(browser.calls, hasLength(2));
    expect(find.textContaining('Anonymous'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  for (final (failure, heading) in [
    ({'ok': false, 'transient': true}, 'Browser disconnected'),
    ({'ok': false, 'staleSnapshot': true}, 'Page changed'),
    (
      {'ok': true, 'awake': true, 'auth_redacted': true, 'imageBase64': _pixel},
      'Sign-in preview hidden',
    ),
  ]) {
    testWidgets('$heading clears the frame', (t) async {
      final browser = _Browser();
      addTearDown(browser.dispose);
      await _pump(t, _panel(browser));
      await t.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      browser.error = failure;
      await t.pump(const Duration(seconds: 3));
      await t.pump();
      expect(find.text(heading), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(find.byTooltip('Close tab'), findsNothing);
      expect(find.byTooltip('New tab'), findsNothing);
      if (failure['auth_redacted'] == true) {
        expect(find.text('Reading list'), findsNothing);
      }
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Pane forwards focused input and cancels capture on disposal', (
    t,
  ) async {
    final browser = _Browser();
    addTearDown(browser.dispose);
    await _pump(t, _panel(browser));
    await t.pumpAndSettle();
    await t.tap(find.byType(Image));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(
      browser.calls.lastWhere((c) => c['action'] == 'press'),
      containsPair('key', 'ArrowDown'),
    );
    browser.pending = Completer();
    await t.pump(const Duration(seconds: 3));
    final capture = browser.captures.last;
    await t.pumpWidget(const SizedBox());
    expect(capture.isCancelled, isTrue);
    browser.pending!.complete({'ok': true});
  });
}
