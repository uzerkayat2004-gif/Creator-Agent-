import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../platform/runtime_paths.dart';
import '../../tools/render.dart';

/// WPF can report the new position without presenting a paused video frame.
/// Decode just that frame from the checked local cut, without writing a still.
class ReviewFrame {
  ReviewFrame(String path, int ms) {
    bytes = _read(path, ms);
  }

  late final Future<Uint8List?> bytes;
  Process? _process;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _process?.kill();
  }

  Future<Uint8List?> _read(String path, int ms) async {
    final ffmpeg =
        RuntimePaths.engine('ffmpeg') ??
        (Platform.isWindows ? LocalCut.binary('ffmpeg') : 'ffmpeg');
    if (ffmpeg == null || !File(path).existsSync()) return null;
    try {
      final process = _process = await Process.start(ffmpeg, [
        '-nostdin',
        '-v',
        'error',
        '-ss',
        (ms / 1000).toStringAsFixed(3),
        '-i',
        path,
        '-frames:v',
        '1',
        '-vf',
        "scale='min(iw,1280)':'min(ih,1280)':force_original_aspect_ratio=decrease",
        '-c:v',
        'png',
        '-f',
        'image2pipe',
        'pipe:1',
      ]);
      if (_cancelled) process.kill();
      final timeout = Timer(const Duration(seconds: 10), cancel);
      try {
        final output = BytesBuilder(copy: false);
        await Future.wait([
          process.stderr.drain<void>(),
          process.stdout.forEach(output.add),
        ]);
        if (await process.exitCode == 0 && !_cancelled && output.isNotEmpty) {
          return output.takeBytes();
        }
      } finally {
        timeout.cancel();
        _process = null;
      }
    } on IOException {
      return null;
    }
    return null;
  }
}
