import 'dart:io';

import 'package:creator_agent/main.dart';
import 'package:creator_agent/engine/provider.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('persistent unique project, milestones and protected drafts', () {
    final dir = Directory.systemTemp.createTempSync('creator-test');
    try {
      var w = Workspace.disk(dir.path);
      w.respond(
        'Create a project called Bridge Short to explain Roman bridges.',
        'home',
        null,
        0,
      );
      final p = w.active.single;
      expect(p['name'], 'Bridge Short');
      expect(p['kind'], 0);
      expect(w.create('bridge short', 'ignored', 2)['id'], p['id']);
      expect(Workspace.status(p), 'Planning');
      for (int i = 0; i < 5; i++) {
        w.step(p, 'Step $i');
      }
      for (int i = 0; i < 3; i++) {
        w.flip(p, p['steps'][i]);
      }
      expect(Workspace.progress(p), 60);
      w.flip(p, p['steps'][1]);
      expect(Workspace.progress(p), 40);
      w.data['drafts']['home'] = 'unfinished';
      w.post('Releasing our new video editor today', 'x', 'y', 'local', 'home');
      expect(w.repeated('Releasing our new video editor today'), isNotNull);
      w.save();
      w.dispose();
      w = Workspace.disk(dir.path);
      expect(Workspace.progress(w.active.single), 40);
      expect(w.data['drafts']['home'], 'unfinished');
      expect(w.messages('home').length, 2);
      expect(w.messages('${p["id"]}/1'), isEmpty);
      w.dispose();
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('brief distinguishes missing metrics and zero at month boundary', () {
    final w = Workspace(sqlite3.openInMemory());
    w.rows('metrics').addAll([
      {'day': '2026-01-31', 'channel': 'X', 'count': 0},
      {'day': '2026-01-30', 'channel': 'X', 'count': 12},
    ]);
    final brief = w.brief(DateTime(2026, 2, 1));
    expect(brief, contains('-12 vs previous day'));
    expect(brief, contains('YouTube · No data'));
    w.dispose();
  });

  test('draft response parser requires both platforms', () {
    expect(readPair('{"X":"first","LinkedIn":"second"}')['X'], 'first');
    expect(() => readPair('{"X":"oops"}'), throwsFormatException);
  });

  for (final size in [
    const Size(1280, 720),
    const Size(360, 760),
    const Size(890, 680),
  ]) {
    testWidgets('main chat, list, project and back $size', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final w = Workspace(sqlite3.openInMemory());
      await t.pumpWidget(CreatorApp(w));
      await t.pumpAndSettle();
      await t.enterText(
        find.byType(TextField).last,
        'Create a project called Bridge Short to explain Roman bridges',
      );
      await t.tap(find.byTooltip('Send message'));
      await t.pumpAndSettle();
      expect(w.active.length, 1);
      expect(t.takeException(), isNull);
      await t.enterText(find.byType(TextField).last, 'Keep this note');
      await t.tap(find.widgetWithText(TextButton, 'Projects').first);
      await t.pumpAndSettle();
      expect(find.byTooltip('Work details'), findsNothing);
      final pid = w.active.single['id'];
      w.add('$pid/1', 'Earlier research on Roman bridges.', source: 'Researcher');
      await t.tap(find.text('Bridge Short').first);
      await t.pumpAndSettle();
      expect(find.text('Project manager'), findsWidgets);
      expect(t.takeException(), isNull);
      if (size.width < 1000) {
        await t.tap(find.byKey(const ValueKey('workspace-sidebar-open-button')));
        await t.pumpAndSettle();
      }
      final sidebar = find.byKey(const ValueKey('workspace-sidebar'));
      expect(
        find.descendant(of: sidebar, matching: find.text('Researcher')),
        findsOneWidget,
      );
      await t.tap(find.descendant(of: sidebar, matching: find.text('Content')));
      await t.pumpAndSettle();
      expect(find.text('No content items yet.'), findsOneWidget);
      await t.tap(find.byTooltip('Close').last);
      await t.pumpAndSettle();
      if (size.width < 1000) {
        await t.tap(find.byKey(const ValueKey('workspace-sidebar-open-button')));
        await t.pumpAndSettle();
      }
      await t.tap(find.byKey(ValueKey('workspace-thread-$pid-1')));
      await t.pumpAndSettle();
      expect(find.text('Earlier research on Roman bridges.'), findsWidgets);
      if (size.width < 1000) {
        await t.tap(find.byKey(const ValueKey('workspace-sidebar-open-button')));
        await t.pumpAndSettle();
      }
      await t.tap(find.byKey(ValueKey('workspace-thread-$pid-0')));
      await t.pumpAndSettle();
      expect((t.state(find.byType(Desk)) as dynamic).agent, 0);
      await t.tap(find.byTooltip('Work details'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      if (size.width < 1090) {
        await t.tap(find.byTooltip('Close details'));
        await t.pumpAndSettle();
      }
      if (size.width < 1000) {
        await t.tap(find.byKey(const ValueKey('workspace-sidebar-open-button')));
        await t.pumpAndSettle();
      }
      await t.tap(find.descendant(of: sidebar, matching: find.text('Main chat')));
      await t.pumpAndSettle();
      expect(find.text('Keep this note'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      w.dispose();
    });
  }
}
