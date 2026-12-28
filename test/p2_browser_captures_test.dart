import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:creator_agent/tools/browser_service.dart';
import 'package:creator_agent/ui/appearance.dart';
import 'package:creator_agent/ui/browser_panel.dart';
import 'package:creator_agent/ui/design.dart' as design;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _SyntheticBrowser extends BrowserServiceClient {
  _SyntheticBrowser(this.response) : super(dataDir: '.');

  final Map<String, dynamic> response;

  @override
  Future<Map<String, dynamic>> call(
    Map<String, dynamic> payload, {
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) async => response;
}

Future<ByteData> _png(ui.Image image) async {
  try {
    return (await image.toByteData(format: ui.ImageByteFormat.png))!;
  } finally {
    image.dispose();
  }
}

Future<String> _syntheticPage() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final paint = Paint()..color = const Color(0xFFF1F5EE);
  canvas.drawRect(const Rect.fromLTWH(0, 0, 640, 416), paint);
  paint.color = const Color(0xFFFFFFFF);
  canvas.drawRRect(
    RRect.fromLTRBR(28, 126, 612, 380, const Radius.circular(14)),
    paint,
  );
  void label(String text, double x, double y, double size, Color color) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontFamily: 'Inter', fontSize: size, color: color),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 580);
    painter.paint(canvas, Offset(x, y));
    painter.dispose();
  }

  const pine = Color(0xFF244739);
  label('FIELD NOTES  /  EXAMPLE ARCHIVE', 28, 24, 19, pine);
  label('Wetland field guide', 28, 57, 40, pine);
  label('Three starting points for local research', 50, 152, 26, pine);
  for (final (index, source) in [
    'Seasonal water levels',
    'Common reed-bed birds',
    'Public trail maps',
  ].indexed) {
    label('0${index + 1}   $source', 55, 215 + index * 47.0, 23, pine);
  }
  final picture = recorder.endRecording();
  try {
    final data = await _png(await picture.toImage(640, 416));
    return base64Encode(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } finally {
    picture.dispose();
  }
}

void main() {
  testWidgets('Export four synthetic browser UI captures', (tester) async {
    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    final output = Directory(
      '${home ?? Directory.systemTemp.path}/p2-browser-captures',
    );
    final page = (await tester.runAsync(() async {
      for (final (family, asset) in [
        ('Inter', 'assets/fonts/Inter.ttf'),
        ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
      ]) {
        await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
      }
      await output.create(recursive: true);
      return _syntheticPage();
    }))!;
    final active = <String, dynamic>{
      'ok': true,
      'awake': true,
      'page_generation': 1,
      'tab_id': 'field-guide',
      'url': 'https://fieldnotes.example/wetlands',
      'title': 'Wetland field guide',
      'lastAction': 'Reading sources',
      'frameWidth': 640,
      'frameHeight': 416,
      'imageBase64': page,
      'tabs': [
        {
          'index': 0,
          'title': 'Wetland field guide',
          'active': true,
          'url': 'https://fieldnotes.example/wetlands',
        },
      ],
    };
    final cases = [
      (
        '01_light_narrow_active.png',
        const Size(420, 780),
        false,
        true,
        active,
        find.text('Anonymous'),
      ),
      (
        '02_dark_expanded_takeover.png',
        const Size(960, 720),
        true,
        false,
        {
          ...active,
          'imageBase64': '',
          'identityLabel': 'Owner',
          'paused': true,
          'pause_reason': 'takeover',
        },
        find.text('Agent actions and page previews are paused.'),
      ),
      (
        '03_light_auth_redacted.png',
        const Size(420, 780),
        false,
        false,
        {'ok': true, 'awake': true, 'auth_redacted': true},
        find.text('Sign-in preview hidden'),
      ),
      (
        '04_dark_disconnected_stale.png',
        const Size(420, 780),
        true,
        false,
        {'ok': false, 'transient': true},
        find.text('Try reconnecting to the browser.'),
      ),
    ];

    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final previousDarkMode = design.darkMode;
    addTearDown(() => design.darkMode = previousDarkMode);

    for (final (name, size, dark, anonymous, response, visibleState) in cases) {
      final browser = _SyntheticBrowser(response);
      addTearDown(browser.dispose);
      final boundaryKey = GlobalKey();
      final expanded = size.width == 960;
      design.darkMode = dark;
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          theme: creatorTheme(),
          home: RepaintBoundary(
            key: boundaryKey,
            child: Scaffold(
              body: AgentBrowserPanel(
                browser: browser,
                projectId: 'sample-research',
                roleAgentId: 'producer',
                roleName: 'Producer',
                accentColor: const Color(0xFF39846A),
                isAgentBusy: false,
                anonymous: anonymous,
                expanded: expanded,
                onExpand: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (anonymous) {
        final preview = tester.widget<Image>(find.byType(Image));
        await tester.runAsync(
          () =>
              precacheImage(preview.image, tester.element(find.byType(Image))),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('Stop'), findsOneWidget);
        expect(find.byTooltip('Take over'), findsOneWidget);
        expect(find.byTooltip('Copy clean URL'), findsOneWidget);
        final subtitle = find.text('fieldnotes.example · Reading sources');
        expect(tester.widget<Text>(subtitle).maxLines, 1);
        expect(
          tester.getRect(subtitle).right,
          lessThanOrEqualTo(tester.getRect(find.text('Anonymous')).left - 8),
        );
      } else {
        expect(find.byType(Image), findsNothing);
      }
      if (expanded) {
        expect(find.byTooltip('Release control'), findsOneWidget);
        expect(find.text('Release control'), findsOneWidget);
      }
      final control = find.byTooltip(
        expanded ? 'Release control' : 'Take over',
      );
      expect(tester.getRect(control).right, closeTo(size.width - 8, 0.5));
      if (anonymous || expanded) {
        expect(find.byTooltip('New tab'), findsOneWidget);
        expect(find.byTooltip('Close tab'), findsOneWidget);
      }
      if (response['transient'] == true) {
        expect(find.text('Offline'), findsOneWidget);
      }
      expect(visibleState, findsOneWidget);

      final boundary =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final written = await tester.runAsync(() async {
        final data = await _png(await boundary.toImage(pixelRatio: 2));
        return File('${output.path}/$name').writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      });
      expect(written, isNotNull);
      expect(written!.lengthSync(), greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
