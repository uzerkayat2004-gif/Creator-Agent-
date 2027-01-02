import 'dart:io';

import 'package:creator_agent/engine/workspace_artifacts.dart';
import 'package:creator_agent/ui/agent_timeline.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isSupportingMediaPath and isCoverOrThumbImage', () {
    test('classifies real studio stills, frames, QA checks, and intermediate audio as supporting', () {
      const supporting = [
        r'E:\Proj\stills\02_hook_stamp.jpg',
        r'E:\Proj\frame-automate-the-edit-animated-v2-1-1798800642.jpg',
        r'E:\Proj\verify_bt709_buckets.jpg',
        r'E:\Proj\mix_pre.wav',
        r'E:\Proj\vo_48k.wav',
        r'E:\Proj\audio_master.wav',
        r'E:\Proj\frames\frame_001.png',
        r'E:\Proj\qa\check_cut.jpg',
        r'E:\Proj\screenshots\browser_1.png',
        r'E:\Proj\browser\capture.png',
        r'E:\Proj\contact_sheets\sheet.jpg',
        r'E:\Proj\raw_frames\0001.png',
        r'E:\Proj\previews\draft_cut.mp4',
        r'E:\Proj\clip-frame-12.jpg',
        r'E:\Proj\stem_music.wav',
        r'E:\Proj\voice_raw.wav',
      ];
      for (final path in supporting) {
        expect(isSupportingMediaPath(path), isTrue, reason: path);
      }

      const deliverables = [
        r'E:\Proj\cover-automate-the-edit-v2.png',
        r'E:\Proj\automate-the-edit-animated-v2.mp4',
        r'E:\Proj\automate-the-edit-animated-v2.srt',
        r'E:\Proj\thumb_final.jpg',
        r'E:\Proj\poster.webp',
        r'E:\Proj\narration_final.mp3',
        r'E:\Proj\diagram_pipeline.png',
      ];
      for (final path in deliverables) {
        expect(isSupportingMediaPath(path), isFalse, reason: path);
      }

      expect(isCoverOrThumbImage(r'E:\Proj\cover-automate-the-edit-v2.png'), isTrue);
      expect(isCoverOrThumbImage(r'E:\Proj\thumb_final.jpg'), isTrue);
      expect(isCoverOrThumbImage(r'E:\Proj\poster.webp'), isTrue);
      expect(isCoverOrThumbImage(r'E:\Proj\stills\cover-draft.png'), isFalse);
      expect(isCoverOrThumbImage(r'E:\Proj\verify_cover.png'), isFalse);
      expect(isCoverOrThumbImage(r'E:\Proj\automate-the-edit-animated-v2.mp4'), isFalse);
      expect(isCoverOrThumbImage(r'E:\Proj\diagram_pipeline.png'), isFalse);
    });

    test('ignores Windows AppData\\Local\\Temp ancestor and strips rootDir', () {
      const winTempFile = r'C:\Users\Test\AppData\Local\Temp\ca-proj-123\final.mp4';
      expect(isSupportingMediaPath(winTempFile), isFalse);

      const nestedTempFile = r'C:\Users\Test\AppData\Local\Temp\ca-proj-123\temp\scratch.jpg';
      expect(isSupportingMediaPath(nestedTempFile), isTrue);

      const customRoot = r'E:\work\temp\project';
      expect(
        isSupportingMediaPath(r'E:\work\temp\project\final.mp4', rootDir: customRoot),
        isFalse,
      );
      expect(
        isSupportingMediaPath(r'E:\work\temp\project\stills\01.jpg', rootDir: customRoot),
        isTrue,
      );
    });
  });

  group('partitionArtifactsForDisplay', () {
    test('with video: keeps primary video only inline; covers and supporting files collapse', () {
      const video = r'E:\Proj\automate-the-edit-animated-v2.mp4';
      const cover1 = r'E:\Proj\cover-automate-the-edit-v2.png';
      const cover2 = r'E:\Proj\thumb_alt.jpg';
      const cover3 = r'E:\Proj\poster_extra.png';
      const srt = r'E:\Proj\automate-the-edit-animated-v2.srt';
      const still = r'E:\Proj\stills\02_hook_stamp.jpg';
      const frame = r'E:\Proj\frame-automate-the-edit-animated-v2-1-1798800642.jpg';
      const verifyJpg = r'E:\Proj\verify_bt709_buckets.jpg';
      const mixPre = r'E:\Proj\mix_pre.wav';
      const vo48 = r'E:\Proj\vo_48k.wav';
      const audioMaster = r'E:\Proj\audio_master.wav';
      const finalAudio = r'E:\Proj\final_voice.mp3';
      const extraImg = r'E:\Proj\chart.png';
      const previewVid = r'E:\Proj\previews\draft.mp4';

      final parts = partitionArtifactsForDisplay([
        still,
        frame,
        verifyJpg,
        mixPre,
        vo48,
        audioMaster,
        cover1,
        cover2,
        cover3,
        video,
        video.replaceAll('\\', '/'),
        srt,
        finalAudio,
        extraImg,
        previewVid,
      ]);

      expect(parts.inline, [video]);
      expect(parts.supporting, containsAll([
        previewVid,
        cover1,
        cover2,
        cover3,
        finalAudio,
        extraImg,
        srt,
        still,
        frame,
        verifyJpg,
        mixPre,
        vo48,
        audioMaster,
      ]));
      expect(parts.supporting.length, 13);
    });

    test('without video: keeps non-supporting audio, up to 3 images (covers first), and existing dirs inline', () {
      final dir = Directory.systemTemp.createTempSync('ca-part-dir-');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      const audio = r'E:\Proj\podcast_clip.mp3';
      const cover = r'E:\Proj\cover-ep1.png';
      const img1 = r'E:\Proj\slide_1.png';
      const img2 = r'E:\Proj\slide_2.png';
      const img3 = r'E:\Proj\slide_3.png';
      const srt = r'E:\Proj\podcast_clip.srt';
      const still = r'E:\Proj\stills\02_hook_stamp.jpg';
      const mixPre = r'E:\Proj\mix_pre.wav';

      final parts = partitionArtifactsForDisplay([
        still,
        mixPre,
        img1,
        img2,
        cover,
        img3,
        audio,
        srt,
        dir.path,
      ]);

      expect(parts.inline, [audio, cover, img1, img2, dir.path]);
      expect(parts.supporting, containsAll([img3, srt, still, mixPre]));
      expect(parts.supporting, hasLength(4));
    });

    test('diffMedia prioritizes deliverables over supporting media under maxResults cap', () {
      final root = Directory.systemTemp.createTempSync('ca-diff-rank-');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final before = WorkspaceSnapshot.capture('${root.path}${Platform.pathSeparator}empty');
      final now = DateTime(2026, 5, 1, 12, 0, 0);

      File write(String rel, List<int> bytes, DateTime mtime) {
        final f = File('${root.path}${Platform.pathSeparator}$rel');
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync(bytes, flush: true);
        f.setLastModifiedSync(mtime);
        return f;
      }

      for (var i = 0; i < 6; i++) {
        write('stills${Platform.pathSeparator}0${i}_hook.jpg', [0xFF, 0xD8, 0xFF, 0xE0], now.add(Duration(seconds: 60 + i)));
      }
      final video = write('automate-the-edit-animated-v2.mp4', [0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70], now);
      final cover = write('cover-automate-the-edit-v2.png', [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], now);
      final srt = write('automate-the-edit-animated-v2.srt', '1\n00:00:00,000 --> 00:00:01,000\nhi'.codeUnits, now);
      write('mix_pre.wav', 'RIFF0000WAVEfmt '.codeUnits, now.add(const Duration(seconds: 120)));

      final found = diffMedia(before, root.path, maxResults: 3);
      expect(found.map(normalizeArtifactKey).toList(), [
        normalizeArtifactKey(video.path),
        normalizeArtifactKey(cover.path),
        normalizeArtifactKey(srt.path),
      ]);
    });
  });

  group('supportingArtifactsCard widget', () {
    late Directory root;
    late Directory stillsDir;
    late File still1;
    late File still2;
    late File verifyJpg;
    late File mixPre;

    setUp(() {
      root = Directory.systemTemp.createTempSync('ca-card-widget-');
      stillsDir = Directory('${root.path}${Platform.pathSeparator}stills')..createSync();
      // Valid minimal JPEG/WAV headers so any accidental Image.file would try decoding.
      still1 = File('${stillsDir.path}${Platform.pathSeparator}02_hook_stamp.jpg')
        ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10], flush: true);
      still2 = File('${stillsDir.path}${Platform.pathSeparator}frame-automate-the-edit-animated-v2-1-1798800642.jpg')
        ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10], flush: true);
      verifyJpg = File('${root.path}${Platform.pathSeparator}verify_bt709_buckets.jpg')
        ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10], flush: true);
      mixPre = File('${root.path}${Platform.pathSeparator}mix_pre.wav')
        ..writeAsBytesSync('RIFF0000WAVEfmt '.codeUnits, flush: true);
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    testWidgets('collapsed by default, opens common folder, toggles Show all/Hide, and renders zero Image widgets', (tester) async {
      final opened = <String>[];
      final revealed = <String>[];
      final paths = [still1.path, still2.path, verifyJpg.path, mixPre.path];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => supportingArtifactsCard(
                context: context,
                paths: paths,
                onOpen: opened.add,
                onReveal: revealed.add,
                lightSurface: true,
              ),
            ),
          ),
        ),
      );

      // Collapsed summary, no filenames, zero Image widgets.
      expect(find.text('4 supporting files in folder'), findsOneWidget);
      expect(find.text('Show all'), findsOneWidget);
      expect(find.text('Hide'), findsNothing);
      expect(find.text('02_hook_stamp.jpg'), findsNothing);
      expect(find.byType(Image), findsNothing);

      // Open folder fires onReveal with the common parent directory.
      await tester.tap(find.text('Open folder'));
      await tester.pump();
      expect(revealed, [root.path]);

      // Show all expands lightweight rows and toggles to Hide, still zero Image widgets.
      await tester.tap(find.text('Show all'));
      await tester.pumpAndSettle();
      expect(find.text('Hide'), findsOneWidget);
      expect(find.text('Show all'), findsNothing);
      expect(find.text('02_hook_stamp.jpg'), findsOneWidget);
      expect(find.text('frame-automate-the-edit-animated-v2-1-1798800642.jpg'), findsOneWidget);
      expect(find.text('verify_bt709_buckets.jpg'), findsOneWidget);
      expect(find.text('mix_pre.wav'), findsOneWidget);
      expect(find.byType(Image), findsNothing);

      // Clicking a row fires onOpen.
      await tester.tap(find.text('mix_pre.wav'));
      await tester.pump();
      expect(opened, [mixPre.path]);

      // Clicking Hide collapses back.
      await tester.tap(find.text('Hide'));
      await tester.pumpAndSettle();
      expect(find.text('Show all'), findsOneWidget);
      expect(find.text('02_hook_stamp.jpg'), findsNothing);
    });

    testWidgets('uses singular label for a single supporting file', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => supportingArtifactsCard(
                context: context,
                paths: [verifyJpg.path],
                onOpen: (_) {},
                onReveal: (_) {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('1 supporting file in folder'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });
  });
}
