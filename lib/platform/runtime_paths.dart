import 'dart:io';

import 'app_version.dart';
import 'component_update.dart';

/// Portable lookup for bundled engines.
/// Windows install layout keeps the Flutter app in `app-<version>` and the
/// shared engines in `runtime-<hash>`. Older installs still keep engines under
/// `$exeDir/data`.
class RuntimePaths {
  RuntimePaths._();

  static String get exeDir => File(Platform.resolvedExecutable).parent.path;

  /// Windows PowerShell by full path, so it starts whatever PATH holds.
  static String get windowsPowerShell =>
      '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}'
      r'\System32\WindowsPowerShell\v1.0\powershell.exe';

  static List<String> get searchRoots {
    final roots = <String>[];
    final envRoot = Platform.environment['CREATOR_AGENT_RUNTIME'];
    if (envRoot != null && envRoot.trim().isNotEmpty) {
      roots.add(envRoot.trim());
    }
    final shared = ComponentLayout.sharedRuntimeDir();
    if (shared != null && shared.isNotEmpty && !roots.contains(shared)) {
      roots.add(shared);
    }
    roots.add(exeDir);
    if (!roots.contains(Directory.current.path)) {
      roots.add(Directory.current.path);
    }
    return roots;
  }

  static String join(String a, String b) =>
      '$a${Platform.pathSeparator}$b';

  static String? firstExisting(Iterable<String> candidates) {
    for (final c in candidates) {
      if (c.isEmpty) continue;
      if (File(c).existsSync()) return c;
    }
    return null;
  }

  static String? firstExistingDir(Iterable<String> candidates) {
    for (final c in candidates) {
      if (c.isEmpty) continue;
      if (Directory(c).existsSync()) return c;
    }
    return null;
  }

  static String? pythonExe() {
    final names = Platform.isWindows
        ? ['python.exe', 'pythonw.exe']
        : ['python3', 'python'];
    final bundled = firstExisting([
      for (final root in searchRoots)
        for (final name in names) ...[
          join(join(join(root, 'data'), 'python'), name),
          join(join(root, 'python'), name),
        ],
    ]);
    if (bundled != null) return bundled;
    if (!Platform.isWindows) return 'python3';
    return firstExisting([
      r'C:\Python314\python.exe',
      r'C:\Python313\python.exe',
      r'C:\Python312\python.exe',
      join(
        join(
          join(Platform.environment['LOCALAPPDATA'] ?? '', 'Programs'),
          'Python',
        ),
        r'Python314\python.exe',
      ),
    ]);
  }

  static String? engine(String name) {
    final file = Platform.isWindows && !name.endsWith('.exe') ? '$name.exe' : name;
    return firstExisting([
      for (final root in searchRoots) ...[
        join(join(join(root, 'data'), 'engines'), file),
        join(join(root, 'engines'), file),
        join(join(join(join(root, 'data'), 'engines'), name), file),
      ],
    ]);
  }

  static String? toolkitScript() {
    return firstExisting([
      for (final root in [exeDir, Directory.current.path, ...searchRoots]) ...[
        join(join(join(root, 'data'), 'toolkit'), 'creator_toolkit.py'),
        join(join(root, 'toolkit'), 'creator_toolkit.py'),
      ],
    ]);
  }

  static Map<String, String> engineEnvironment() {
    final env = <String, String>{
      'CREATOR_AGENT_VERSION': creatorAgentVersionSafe(),
    };
    final engines = firstExistingDir([
      for (final root in searchRoots) join(join(root, 'data'), 'engines'),
      for (final root in searchRoots) join(root, 'engines'),
    ]);
    if (engines != null) env['CREATOR_AGENT_ENGINES'] = engines;
    final python = pythonExe();
    if (python != null) env['CREATOR_AGENT_PYTHON'] = python;
    final ffmpeg = engine('ffmpeg');
    if (ffmpeg != null) env['CREATOR_AGENT_FFMPEG'] = ffmpeg;
    final ffprobe = engine('ffprobe');
    if (ffprobe != null) env['CREATOR_AGENT_FFPROBE'] = ffprobe;
    final whisper = engine('whisper-cli') ?? engine('main');
    if (whisper != null) env['CREATOR_AGENT_WHISPER'] = whisper;
    final browsers = firstExistingDir([
      for (final root in searchRoots) join(join(root, 'data'), 'ms-playwright'),
      for (final root in searchRoots) join(root, 'ms-playwright'),
    ]);
    if (browsers != null) env['PLAYWRIGHT_BROWSERS_PATH'] = browsers;
    final runtime = ComponentLayout.sharedRuntimeDir();
    if (runtime != null) env['CREATOR_AGENT_RUNTIME'] = runtime;
    return env;
  }

  static String creatorAgentVersionSafe() => creatorAgentVersionLabel;
}
