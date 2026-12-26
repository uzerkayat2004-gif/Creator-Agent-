import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:creator_agent/tools/render.dart';

void main() {
  test('combine a silent clip with a voiced clip, preserve inputs', () async {
    final root = Directory.systemTemp.createTempSync('creator-export-');
    try {
      final sources = <String>[];
      for (final audio in [true, false]) {
        final file = '${root.path}/input $audio.mp4';
        sources.add(file);
        final result = await Process.run(LocalCut.binary('ffmpeg')!, [
          '-v',
          'error',
          '-f',
          'lavfi',
          '-i',
          'color=c=${audio ? 'red' : 'blue'}:s=320x240:r=30:d=1',
          if (audio) ...['-f', 'lavfi', '-i', 'sine=frequency=500:duration=1'],
          '-threads',
          '1',
          '-c:v',
          'libx264',
          file,
        ]);
        expect(result.exitCode, 0, reason: result.stderr);
      }
      final out = await LocalCut().render(sources, root);
      final info = jsonDecode(
        (await Process.run(LocalCut.binary('ffprobe')!, [
          '-v',
          'error',
          '-show_entries',
          'stream=codec_type,width,height:format=duration',
          '-of',
          'json',
          out,
        ])).stdout,
      );
      expect(info['streams'][0]['width'], 720);
      expect(info['streams'][0]['height'], 1280);
      expect(info['streams'][1]['codec_type'], 'audio');
      expect(double.parse(info['format']['duration']), closeTo(2, .1));
      expect(sources.every((p) => File(p).existsSync()), true);
    } finally {
      root.deleteSync(recursive: true);
    }
  }, skip: !LocalCut.available);
}
