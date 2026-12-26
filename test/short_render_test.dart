import 'dart:io';

import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:creator_agent/data/quality_gate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('renders a real 45s 9:16 Short when FFmpeg and TTS are present', () async {
    final ffmpeg = _which('ffmpeg');
    if (ffmpeg == null) {
      // ignore: avoid_print
      print('SKIP: FFmpeg is not on this machine. Run tool/verify-windows.ps1 on the owner laptop.');
      return;
    }
    final dir = Directory.systemTemp.createTempSync('roman-roads-short-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final toolkit = CreatorToolkit(
      dataDir: dir.path,
      scriptOverride: '${Directory.current.path}/toolkit/creator_toolkit.py',
    );
    final scenes = <Map<String, dynamic>>[];
    for (var i = 1; i <= 3; i++) {
      final png = File('${dir.path}/scene-$i.png');
      final made = await Process.run(ffmpeg, [
        '-y',
        '-f',
        'lavfi',
        '-i',
        'color=c=0x1b2a4a:s=1080x1920:d=1',
        '-frames:v',
        '1',
        png.path,
      ]);
      expect(made.exitCode, 0, reason: made.stderr.toString());
      scenes.add({'path': png.path, 'durationSec': 15});
    }
    final tts = await toolkit.invoke('tts_generate', {
      'text':
          'Roman roads were layered. Surveyors set the line. Workers packed stone, gravel, and a fitted surface so armies and traders could move in any weather.',
      'fileName': 'roman-roads',
    }, timeout: const Duration(seconds: 60));
    expect(tts['ok'], true, reason: tts['error']?.toString());
    final srt = File('${dir.path}/roman-roads.srt')
      ..writeAsStringSync('''
1
00:00:00,000 --> 00:00:15,000
Roman roads were layered.

2
00:00:15,000 --> 00:00:30,000
Surveyors set the line.

3
00:00:30,000 --> 00:00:45,000
Stone, gravel, and a fitted surface.
''');
    final cut = await toolkit.invoke(
      'assemble_timeline',
      {
        'scenes': scenes,
        'audioPath': tts['path'],
        'srtPath': srt.path,
      },
      timeout: const Duration(minutes: 4),
    );
    expect(cut['ok'], true, reason: cut['error']?.toString());
    expect(cut['width'], 1080);
    expect(cut['height'], 1920);
    expect(cut['hasAudio'], true);
    expect((cut['durationSec'] as num) >= 40, isTrue);
    final cover = await toolkit.invoke('generate_cover', {
      'title': 'How Roman roads were built',
      'subtitle': 'A 45-second history Short',
    });
    expect(cover['ok'], true, reason: cover['error']?.toString());
    expect(File(cover['path'].toString()).existsSync(), isTrue);
    expect(File(cut['path'].toString()).existsSync(), isTrue);
    expect(srt.existsSync(), isTrue);
    final gate = QualityGate.evaluateShort(
      width: cut['width'] as int?,
      height: cut['height'] as int?,
      hasAudio: cut['hasAudio'] == true,
      hasCaptions: cut['hasCaptions'] == true,
      durationSec: (cut['durationSec'] as num).toDouble(),
    );
    expect(gate['ok'], true, reason: gate['issues'].toString());
  }, timeout: const Timeout(Duration(minutes: 5)));
}

String? _which(String name) {
  final path = Platform.environment['PATH'] ?? '';
  for (final dir in path.split(Platform.isWindows ? ';' : ':')) {
    final file = File('$dir${Platform.pathSeparator}$name${Platform.isWindows ? ".exe" : ""}');
    if (file.existsSync()) return file.path;
  }
  return null;
}
