import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:creator_agent/ui/appearance.dart';
import 'package:creator_agent/ui/production/review.dart';
import 'package:creator_agent/ui/production/review_page.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'production_review_test.dart' as fixture;

// An original diagram to exercise the file-backed poster, covers and slides.
Future<void> _diagram(String path, bool alternate) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final dark = const Color(0xff153b46);
  final light = const Color(0xffffefd1);
  final paper = alternate ? dark : light;
  final stones = alternate ? light : dark;
  final accent = const Color(0xffe26a3a);
  canvas.drawColor(paper, BlendMode.src);
  const centre = Offset(360, 530);
  for (var i = 0; i < 11; i++) {
    final start = math.pi * (1 + i / 11) + .01;
    const sweep = math.pi / 11 - .02;
    final arch = Path()
      ..arcTo(
        Rect.fromCircle(center: centre, radius: i == 5 ? 300 : 280),
        start,
        sweep,
        true,
      )
      ..arcTo(
        Rect.fromCircle(center: centre, radius: 190),
        start + sweep,
        -sweep,
        false,
      )
      ..close();
    canvas.drawPath(arch, Paint()..color = i == 5 ? accent : stones);
  }
  for (final x in [80.0, 550.0]) {
    canvas.drawRect(Rect.fromLTWH(x, 536, 90, 50), Paint()..color = stones);
  }
  final text = TextPainter(
    text: TextSpan(
      text: alternate ? 'ONE KEYSTONE' : 'THE ROMAN ARCH',
      style: TextStyle(
        color: stones,
        fontSize: 56,
        fontWeight: FontWeight.w700,
        letterSpacing: 2,
        fontFamily: 'Inter',
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  text.paint(canvas, Offset(360 - text.width / 2, 100));
  text.dispose();
  final picture = recorder.endRecording();
  await _save(path, await picture.toImage(720, 720));
  picture.dispose();
}

Future<void> _save(String path, ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  await File(path).writeAsBytes(data!.buffer.asUint8List());
  image.dispose();
}

void main() {
  for (final width in [360, 1184]) {
    testWidgets('ten job states and pictures at $width logical pixels', (
      t,
    ) async {
      fixture.size(t, Size(width.toDouble(), width == 360 ? 800 : 754));
      final dir = (Directory(
        'build',
      )..createSync()).createTempSync('review-pictures-');
      final pictures = [
        (path: '${dir.path}/arch.png', alt: 'A stone arch'),
        (path: '${dir.path}/key.png', alt: 'A raised keystone'),
      ];
      addTearDown(() async {
        await t.pumpWidget(const SizedBox());
        dir.deleteSync(recursive: true);
      });
      await t.runAsync(() async {
        for (final (name, file) in [
          ('Inter', 'assets/fonts/Inter.ttf'),
          ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
        ]) {
          await (FontLoader(name)..addFont(rootBundle.load(file))).load();
        }
        for (final (i, picture) in pictures.indexed) {
          await _diagram(picture.path, i == 1);
        }
      });
      final boundary = GlobalKey();
      Future<void> capture(String name) async {
        if (Platform.environment['REVIEW_CAPTURES'] != '1') return;
        await t.runAsync(() async {
          final out = Directory('build/review-captures')..createSync();
          final box =
              boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          await _save('${out.path}/$width-$name.png', await box.toImage());
        });
      }

      for (final phase in ReviewPhase.values) {
        final store = fixture.TestReview(phase, pictures: pictures);
        await t.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: creatorTheme(),
              home: ReviewPage(key: ValueKey(phase), store: store),
            ),
          ),
        );
        if (store.preview) {
          await t.runAsync(() async {
            for (final picture in pictures) {
              await precacheImage(
                FileImage(File(picture.path)),
                boundary.currentContext!,
              );
            }
          });
        }
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text(phase.title), findsOneWidget);
        if (store.status().decision.isNotEmpty) {
          expect(find.text(store.status().decision), findsOneWidget);
        }
        await capture(phase.key);
        if (phase != ReviewPhase.ready) continue;
        await fixture.press(t, find.text('Cover 2'));
        expect(store.commands.single.cover, 1);
        expect(store.commands.single.action, ReviewAction.cover);
        await fixture.press(t, find.text('Instagram'));
        await fixture.press(t, find.byTooltip('Next slide'));
        expect(find.text('Slide 2 of 2'), findsOneWidget);
        await capture('slide');
        await t.enterText(find.byType(TextField), 'Shorten just this title.');
        await fixture.press(t, find.text('Revise'));
        expect(store.commands.last.slide, 1);
        expect(store.commands.last.variant!.id, 'slides');
        await fixture.press(t, find.text('LinkedIn').first);
        expect(find.textContaining('Approved privately'), findsOneWidget);
        await capture('article');
      }
    });
  }
}
