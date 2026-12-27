import 'dart:ui' show PointerDeviceKind;

import 'package:creator_agent/main.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets(
    'Main and manager chat scroll without thumbs and saved specialist history remains readable',
    (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 780);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final ws = Workspace(sqlite3.openInMemory());
      final p = ws.create('Scroll fixture', 'Draft a Short', 0);
      final manager = '${p['id']}/0';
      final role = '${p['id']}/1';
      for (var i = 0; i < 30; i++) {
        for (final thread in ['home', manager, role]) {
          ws.add(thread, 'Scroll fixture, reply $i. Read the next line.');
        }
      }
      await t.pumpWidget(CreatorApp(ws));
      await t.pumpAndSettle();

      Future<void> check(String thread) async {
        final list = find.byKey(PageStorageKey(thread));
        final scroll = t.widget<ListView>(list).controller!;
        final at = t.getCenter(list);
        final start = scroll.offset;
        await t.sendEventToBinding(
          PointerScrollEvent(
            kind: PointerDeviceKind.mouse,
            position: at,
            scrollDelta: const Offset(0, -120),
          ),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 250));
        expect(scroll.offset, greaterThan(start));
        final wheelOffset = scroll.offset;
        await t.pump(const Duration(milliseconds: 16));
        expect(
          find.ancestor(
            of: find.descendant(of: list, matching: find.byType(Scrollable)),
            matching: find.byType(Scrollbar),
          ),
          findsNothing,
        );
        final pan = await t.createGesture(kind: PointerDeviceKind.trackpad);
        await pan.panZoomStart(at);
        await pan.panZoomUpdate(
          at,
          pan: const Offset(0, 35),
          timeStamp: const Duration(milliseconds: 20),
        );
        await pan.panZoomUpdate(
          at,
          pan: const Offset(0, 95),
          timeStamp: const Duration(milliseconds: 45),
        );
        await t.pump();
        expect(scroll.offset, greaterThan(wheelOffset));
        await pan.panZoomEnd(timeStamp: const Duration(milliseconds: 80));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }

      await check('home');
      expect(find.byType(Scrollbar), findsWidgets);
      await t.tap(find.widgetWithText(TextButton, 'Projects'));
      await t.pumpAndSettle();
      final projects = find.byKey(const PageStorageKey('projects-list'));
      expect(
        find.ancestor(
          of: find.descendant(of: projects, matching: find.byType(Scrollable)),
          matching: find.byType(Scrollbar),
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Scroll fixture').first);
      await t.pumpAndSettle();
      await check(manager);
      await t.tap(find.text('Content'));
      await t.pumpAndSettle();
      await t.tap(find.text('Previous work'));
      await t.pumpAndSettle();
      await t.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Researcher'),
        ),
      );
      await t.pumpAndSettle();
      final history = find.byType(Dialog);
      final scroll = find.descendant(of: history, matching: find.byType(SingleChildScrollView));
      final query = find.widgetWithText(TextFormField, 'Search this history');
      await t.drag(scroll, const Offset(0, -500));
      await t.pumpAndSettle();
      expect(t.getTopLeft(query).dy, lessThan(t.getTopLeft(history).dy));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      ws.dispose();
    },
  );
}
