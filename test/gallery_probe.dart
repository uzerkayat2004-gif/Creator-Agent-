// Run with flutter test --no-pub test/appearance_probe.dart.
// Fixtures are private to this test. No live account or provider is attached.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:creator_agent/main.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  for (final width in [1360.0, 390.0]) {
    testWidgets('Preview $width', (tester) async {
      final device = width > 700 ? 'windows' : 'android';
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, width > 700 ? 860 : 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        for (final pair in [
          ('Inter', 'assets/fonts/Inter.ttf'),
          ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
        ]) {
          final font = FontLoader(pair.$1)..addFont(rootBundle.load(pair.$2));
          await font.load();
        }
      });
      final ws = Workspace(sqlite3.openInMemory());
      ws.profile['name'] = 'Ari';
      ws.skyMode = Platform.environment['SKY'] ?? 'morning';
      ws.data['skyPlace'] = <String, dynamic>{'name': 'Surat', 'country': 'IN', 'lat': 21.17, 'lon': 72.83};
      ws.data['skyWeather'] = <String, dynamic>{'temp': 25.2, 'feels': 24, 'humidity': 40, 'code': 2, 'cloud': 48, 'wind': 9, 'at': DateTime.now().toIso8601String()};
      ws.data['offerDailyBrief'] = true;
      final p = ws.create(
        'The roads of Rome',
        'Plan a 45-second history Short about the way Roman roads were built.',
        0,
      );
      ws.step(p, 'Collect references');
      ws.step(p, 'Record the opening');
      ws.step(p, 'Review the cut');
      ws.flip(p, p['steps'][0]);
      ws.task('Record the opening shot');
      ws.add(
        'home',
        'Can you remind me what we decided for the Rome video?',
        me: true,
      );
      ws.add(
        'home',
        'Open with a close-up of the stone surface. Then pull back to show how straight the road runs across the landscape.',
        source: 'Creator manager',
      );
      ws.add(
        'home',
        'What if we open on a map of the whole empire instead?',
        me: true,
      );
      ws.add(
        'home',
        'I’d keep the close-up. It gives people a concrete question to follow — how did these stones last so long?\n\nSave the map for the moment you reveal the scale of the network.',
        source: 'Creator manager',
      );
      ws.add('${p["id"]}/0', 'How should we start?', me: true);
      ws.add(
        '${p["id"]}/0',
        'Start at ground level. Let the audience see the marks on the old stones before revealing the road.',
        source: 'Project manager',
      );
      const plan = 'You’re right, the last three posts looked the same. Here is a better mix for next week.\n\n## New plan for Roman roads\n\n### Each week\n1. **Three short clips.** Real close-ups of the stones, so people can see the wear.\n2. **One question post.** Ask what people think the grooves are.\n3. **One behind the scenes.** Show how you record.\n\n### First clip\n- Open on the stone surface\n- Pull back to show the straight line\n- End on the map\n\n| Day | Post |\n|---|---|\n| Monday | Stone close-up |\n| Thursday | Question |\n\nShall I draft Monday’s post?';
      ws.add('home', plan, source: 'Creator manager');
      ws.add('${p["id"]}/0', plan, source: 'Project manager');
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(key: boundary, child: CreatorApp(ws)),
      );
      await tester.pumpAndSettle();
      Future<void> snap(String name) async {
        expect(tester.takeException(), isNull);
        final box =
            boundary.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await box.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File('build/$device-$name-preview.png')
              .writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await snap('chat');
      await tester.tap(find.widgetWithText(TextButton, 'Projects'));
      await tester.pumpAndSettle();
      expect(find.text('New project'), findsOneWidget);
      await snap('projects');
      await tester.tap(find.text('The roads of Rome').first);
      await tester.pumpAndSettle();
      if (width < 700) {
        await snap('agents');
        await tester.tap(find.text('Project manager').first);
        await tester.pumpAndSettle();
      }
      await snap('studio');
      Future<void> tapText(String text) async {
        final target = find.text(text).last;
        await tester.ensureVisible(target);
        await tester.pump();
        await tester.tap(target, warnIfMissed: false);
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }
      }

      Future<void> close() async {
        while (find.byType(Dialog).evaluate().isNotEmpty) {
          Navigator.of(tester.element(find.byType(Dialog).last)).pop();
          for (var i = 0; i < 6; i++) {
            await tester.pump(const Duration(milliseconds: 60));
          }
        }
      }

      if (width > 700) {
        for (final tab in ['Browser', 'Steps', 'Files', 'Plan']) {
          await tapText(tab);
          await snap('tab-$tab'.toLowerCase());
        }
        await tapText('Preview');
        await tester.tap(find.byTooltip('Back to projects'));
        await tester.pumpAndSettle();
      } else {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      await tester.tap(find.widgetWithText(TextButton, 'Activity'));
      await tester.pumpAndSettle();
      await snap('activity');
      await tester.tap(find.widgetWithText(TextButton, 'Chat'));
      await tester.pumpAndSettle();
      if (width > 700) {
        for (final item in ['Channel review', 'Private drafts', 'Memory & routines']) {
          await tapText(item);
          await snap(item.toLowerCase().replaceAll(' & ', '-').replaceAll(' ', '-'));
          await close();
        }
      }
      Future<void> settings() async {
        await tester.tap(find.byTooltip('Settings (Ctrl+,)'));
        await tester.pumpAndSettle();
      }

      await settings();
      await snap('settings');
      final items = [
        for (final e in find.descendant(of: find.byType(Dialog), matching: find.byType(ListTile)).evaluate())
          ((e.widget as ListTile).title as Text).data!,
      ];
      debugPrint('SETTINGS $items');
      await close();
      for (final item in items) {
        await settings();
        await tapText(item);
        try {
          await snap('set-${item.toLowerCase().replaceAll(RegExp('[^a-z]+'), '-')}');
        } catch (e) {
          debugPrint('SNAPFAIL $item ${e.toString().split('\n').take(3).join(' ')}');
        }
        await close();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      ws.dispose();
    });
  }
}
