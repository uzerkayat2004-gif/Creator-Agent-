import 'dart:io';
import 'dart:ui' as ui;

import 'package:creator_agent/ui/chat_finish.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets('Main Chat long-thread scroll diagnostic', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1360, 820);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final clock = Stopwatch();
    final durations = <int>[];
    final timings = <ui.FrameTiming>[];
    void record(List<ui.FrameTiming> values) => timings.addAll(values);
    tester.binding.addTimingsCallback(record);
    addTearDown(() => tester.binding.removeTimingsCallback(record));

    final ws = Workspace(sqlite3.openInMemory());
    ws.skyMode = 'morning';
    for (var i = 0; i < 100; i++) {
      ws.add('home', 'Can you check the draft for clip $i?', me: true);
      ws.add(
        'home',
        '### Draft $i\n\n'
            'Start with the close-up. Keep **the first line** short and put the reveal at the end.\n\n'
            '- Place the reference beside the first cut.\n'
            '- Leave the punchline uncut.\n\n'
            'One quick question before reviewing the final.',
        source: 'Creator manager',
      );
    }
    final paint = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: paint, child: CreatorApp(ws)));
    await tester.pumpAndSettle();
    final controller = tester
        .widget<MainChatHistory>(find.byType(MainChatHistory))
        .controller;
    Future<void> move(double value, {bool count = false}) async {
      clock.reset();
      if (count) clock.start();
      controller.jumpTo(value);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump();
      if (count) {
        clock.stop();
        durations.add(clock.elapsedMicroseconds);
      }
    }

    for (var i = 0; i < 8; i++) {
      await move(i * 112);
    }
    for (var r = 0; r < 3; r++) {
      for (var i = 0; i < 28; i++) {
        await move(i * 112, count: true);
      }
      for (var i = 28; i >= 1; i--) {
        await move(i * 112, count: true);
      }
    }
    await move(900);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Jump to latest message'), findsOneWidget);
    expect(tester.takeException(), isNull);
    durations.sort();
    // This is widget-pipeline wall time, not a device frame-rate claim.
    print(
      'CHAT_SCROLL_WIDGET_US p50=${durations[durations.length ~/ 2]} '
      'p95=${durations[(durations.length * .95).floor()]} '
      'samples=${durations.length} engine_frame_samples=${timings.length}',
    );
    final tag = Platform.environment['CREATOR_SCROLL_CAPTURE'] ?? 'local';
    final boundary =
        paint.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/chat-scroll-$tag.png')
          .writeAsBytesSync(png!.buffer.asUint8List());
      image.dispose();
    });
    await tester.pumpWidget(const SizedBox.shrink());
    ws.dispose();
  });
}
