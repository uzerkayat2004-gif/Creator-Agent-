// Run with flutter test --no-pub test/sky_probe.dart to see the app at each time of day.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:creator_agent/main.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  for (final mode in ['dawn', 'morning', 'afternoon', 'dusk', 'night']) {
    testWidgets('Sky at $mode', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1360, 860);
      addTearDown(t.view.reset);
      await t.runAsync(() async {
        for (final (name, file) in [
          ('Inter', 'assets/fonts/Inter.ttf'),
          ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
        ]) {
          await (FontLoader(name)..addFont(rootBundle.load(file))).load();
        }
      });
      final ws = Workspace(sqlite3.openInMemory())..skyMode = mode;
      ws.profile['name'] = 'Ari';
      ws.task('Record the opening shot');
      ws.add('home', 'What did we decide for the Rome video?', me: true);
      ws.add('home', 'Open with a close-up of the stone surface, then pull back to show how straight the road runs.', source: 'Creator manager');
      final key = GlobalKey();
      await t.pumpWidget(RepaintBoundary(key: key, child: CreatorApp(ws)));
      await t.pumpAndSettle();
      await t.runAsync(() async {
        final box = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await box.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File('build/sky-$mode.png').writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await t.pumpWidget(const SizedBox.shrink());
      ws.dispose();
    });
  }
}
