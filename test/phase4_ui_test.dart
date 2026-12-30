import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show rootBundle, FontLoader;
import 'package:creator_agent/main.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  for (final size in [const Size(1184, 820), const Size(360, 800)]) {
    testWidgets('Release review from the actual draft library $size', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final w = Workspace(sqlite3.openInMemory());
      w.data['quietHoursStart'] = 0;
      w.data['quietHoursEnd'] = 0;
      final p = w.saveDrafts(
        source: 'Two days late',
        drafts: {'x': 'My launch took two more days.'},
        origin: 'Fixture',
        key: 'home',
      );
      w.reviewDraft(p, 'X', keep: true);
      final folder = Platform.environment['PHASE4_EVIDENCE'];
      final boundary = GlobalKey();
      if (folder != null) {
        await t.runAsync(() async {
          for (final (name, file) in [
            ('Inter', 'assets/fonts/Inter.ttf'),
            ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
          ]) {
            await (FontLoader(name)..addFont(rootBundle.load(file))).load();
          }
        });
      }
      Future<void> capture(String step) async {
        if (folder == null) return;
        await t.runAsync(() async {
          final out = Directory('$folder/ui/${size.width.toInt()}')
            ..createSync(recursive: true);
          final box =
              boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          final image = await box.toImage();
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            File('${out.path}/$step.png')
                .writeAsBytesSync(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }

      await t.pumpWidget(RepaintBoundary(key: boundary, child: CreatorApp(w)));
      await t.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        expect(finder, findsWidgets);
        await t.ensureVisible(finder.last);
        await t.pumpAndSettle();
        await t.tap(finder.last);
        await t.pumpAndSettle();
      }

      await tap(find.byTooltip('Create or quick actions'));
      for (final label in [
        'Releases & results',
        'Choose draft',
        'Two days late',
        'Release review',
      ]) {
        await tap(find.text(label));
        if (label == 'Releases & results') await capture('01-releases');
      }
      await t.enterText(find.byKey(const ValueKey('release-account')), 'demo');
      await t.pumpAndSettle();
      await capture('02-destination');
      await tap(find.text('Preview exact version'));
      await capture('03-review');
      expect(
        w.rows('releaseDesk4'),
        isNotEmpty,
        reason: t
            .widgetList<Text>(find.byType(Text))
            .map((e) => e.data)
            .toList()
            .reversed
            .take(8)
            .join(' '),
      );
      await tap(find.text('Approve simulation'));
      await capture('04-rehearsal');
      expect(w.rows('releaseDesk4').single['state'], 'rehearsed');
      await tap(find.text('Practice results'));
      expect(find.text('Test data only'), findsOneWidget);
      Finder input(String label) => find.widgetWithText(TextFormField, label);
      await t.enterText(input('Count at this moment'), '42');
      await tap(find.text('Record observation'));
      expect(
        w.rows('releaseDesk4').single['samples'].single['values']['views'],
        42,
      );
      await capture('05-result');
      await t.enterText(
        input('Anonymized viewer feedback'),
        'Please shorten the intro.',
      );
      await tap(find.text('Triage privately'));
      await tap(find.text('Accept'));
      expect(w.rows('releaseDecisions4'), hasLength(1));
      await capture('06-experiment');
      expect(w.releases, isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  }
}
