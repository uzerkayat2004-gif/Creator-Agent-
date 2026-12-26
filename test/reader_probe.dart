// Run with SKY=night flutter test --no-pub test/reader_probe.dart.
// Renders the message reader, live browser and video views with sample data.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:creator_agent/ui/browser_live.dart';
import 'package:creator_agent/tools/browser_service.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/ui/video_view.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

class _Browser extends BrowserServiceClient {
  _Browser() : super(dataDir: Directory.systemTemp.path);
  final png = base64Encode(File('build/page.png').readAsBytesSync());
  @override
  Future<Map<String, dynamic>> call(
    Map<String, dynamic> payload, {
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) async => {'ok': true, 'awake': true, 'url': 'https://www.example.com/post', 'imageBase64': png};
}

void main() {
  final sky = Platform.environment['SKY'] ?? 'morning';
  for (final width in [1360.0, 390.0]) {
    testWidgets('Reader $width', (tester) async {
      final device = width > 700 ? 'windows' : 'android';
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, width > 700 ? 860 : 844);
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        for (final (name, path) in [
          ('Inter', 'assets/fonts/Inter.ttf'),
          ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
        ]) {
          await (FontLoader(name)..addFont(rootBundle.load(path))).load();
        }
      });
      final ws = Workspace(sqlite3.openInMemory());
      ws.profile['name'] = 'Ari';
      ws.skyMode = sky;
      final p = ws.create('The roads of Rome', 'Plan a history Short.', 0);
      const plan = 'I changed the plan so each post feels different. It starts tonight.\n\n## New plan for Roman roads\n\n### Each week\n1. **Three short clips.** Real close-ups of the stones, so people can see the wear.\n2. **One question post.** Ask what people think the grooves are.\n3. **One behind the scenes.** Show how you record.\n\n### First clip\n- Open on the stone surface\n- Pull back to show the straight line\n- End on the map\n\n### Rules\n1. Never the same format two days in a row.\n2. Video over images.\n3. The hook goes in the first few words.\n4. Nothing made up: real places, real footage, real facts.\n\n### Later\n- Compare the first three clips\n- Keep the format people finish\n\nShall I draft Monday’s post?';
      final long = List.filled(9, 'I want the video to start close to the stone and explain why the road is so straight before we ever show the map.').join(' ');
      for (final key in ['home', '${p["id"]}/0']) {
        ws.add(key, long, me: true);
        ws.add(key, plan, source: key == 'home' ? 'Creator manager' : 'Project manager');
        ws.add(key, 'Great, make the first draft.', me: true);
ws.post('Roman roads', 'Roman roads were built so straight that you can still follow them from the air.\n\nHow did they do it without a map?', 'Two thousand years later, you can still follow Roman roads from the air.\n\nHere is how the builders kept them straight, and what that says about planning.', 'local', key);
      }
      final boundary = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(key: boundary, child: CreatorApp(ws)));
      await tester.pumpAndSettle();
      Future<void> snap(String name) async {
        expect(tester.takeException(), isNull);
        final box = boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await box.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File('build/reader-$device-$sky-$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await snap('chat');
      final open = find.byTooltip('Open full message').at(1);
      await tester.ensureVisible(open);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).last, const Offset(0, 160));
      await tester.pumpAndSettle();
      await tester.tap(open);
      await tester.pumpAndSettle();
      await snap('open');
      await tester.drag(find.byType(Scrollbar).last, const Offset(0, -240));
      await tester.pumpAndSettle();
      await snap('scrolled');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Summary'), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, 'Projects'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('The roads of Rome').first);
      await tester.pumpAndSettle();
      if (width < 700) {
        await tester.tap(find.text('Project manager').first);
        await tester.pumpAndSettle();
      }
      await snap('agent');

      final context = tester.element(find.byType(Scaffold).first);
      var running = true;
      final live = BrowserLive(client: _Browser(), project: 'home', role: 'x', running: () => running);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      openBrowserLive(context, live, onControl: () {});
      await tester.pump();
      await tester.runAsync(() => precacheImage(MemoryImage(live.frame!), context));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await snap('browser');
      running = false;
      await tester.runAsync(live.poll);
      Navigator.pop(context);
      await tester.pumpAndSettle();
      expect(live.done, isTrue);

      tester.binding.defaultBinaryMessenger.setMockMessageHandler('studio.creator/player', (data) async {
        final text = const StringCodec().decodeMessage(data)!;
        return const StringCodec().encodeMessage(
          text.startsWith('state') ? '1\t4000\t12000\t1280\t720\tok' : 'ok',
        );
      });
      openVideo(context, 'build/sample.mp4', onExternal: () => fail('played outside'), onReveal: () {});
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await snap('video');
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(VideoPage), findsNothing);
      live.toggle();
      await tester.pumpWidget(RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          home: Center(child: SizedBox(width: width < 700 ? 340 : 540, child: BrowserLiveCard(live, onControl: () {}))),
        ),
      ));
      await tester.pumpAndSettle();
      await snap('inline-browser');
      live.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      ws.dispose();
    });
  }
}
