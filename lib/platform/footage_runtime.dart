import 'dart:io';

import 'component_update.dart';
import 'runtime_paths.dart';

/// Scripts ship with the app, even when the launcher selects shared engines.
class FootageRuntime {
  FootageRuntime(String appDir, {String? sharedRuntime})
    : _data = RuntimePaths.join(appDir, 'data'),
      _runtime = sharedRuntime ?? RuntimePaths.join(appDir, 'data');

  final String _data;
  final String _runtime;

  static FootageRuntime? installed() {
    final app = RuntimePaths.exeDir;
    final shared = ComponentLayout.sharedRuntimeDir();
    final data = RuntimePaths.join(app, 'data');
    if (shared == null &&
        !Directory(RuntimePaths.join(data, 'toolkit')).existsSync() &&
        !(Platform.isWindows &&
            const bool.fromEnvironment('dart.vm.product'))) {
      return null; // Source checkout, not an installed desktop app.
    }
    return FootageRuntime(app, sharedRuntime: shared);
  }

  String _required(String root, String dir, String name) {
    final file = File(RuntimePaths.join(RuntimePaths.join(root, dir), name));
    if (!file.isAbsolute ||
        !file.existsSync() ||
        FileSystemEntity.isLinkSync(file.path)) {
      throw StateError(
        'Missing or invalid packaged $name. Repair Creator Agent.',
      );
    }
    return file.path;
  }

  String get toolkit => _required(_data, 'toolkit', 'creator_toolkit.py');
  String get analyzer => _required(_data, 'toolkit', 'footage_analyzer.py');
  String get python => _required(
    _runtime,
    'python',
    Platform.isWindows ? 'python.exe' : 'python3',
  );
  String get ffmpeg => _required(
    _runtime,
    'engines',
    Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg',
  );
  String get ffprobe => _required(
    _runtime,
    'engines',
    Platform.isWindows ? 'ffprobe.exe' : 'ffprobe',
  );

  Map<String, String> get environment => {
    for (final key in ['SystemRoot', 'TEMP', 'TMP', 'TMPDIR'])
      if (Platform.environment[key] case final String value) key: value,
    'CREATOR_AGENT_FFMPEG': ffmpeg,
    'CREATOR_AGENT_FFPROBE': ffprobe,
    'PATH': Platform.isWindows
        ? RuntimePaths.join(Platform.environment['SystemRoot']!, 'System32')
        : '',
  };
}
