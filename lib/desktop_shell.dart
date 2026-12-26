import 'dart:io';

/// Windows startup, tray, and Help paths. Registry writes stay on this PC.
class DesktopShell {
  static const runKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const runValue = 'CreatorAgent';
  static const appUserModelId = 'UzerKayat.CreatorAgent';

  /// Opens a link or file with its default app. Never goes through cmd.exe,
  /// which would run anything after an `&` in the address.
  static Future<void> openExternal(String target) async {
    if (!isWindows) return;
    await Process.run('rundll32.exe', ['url.dll,FileProtocolHandler', target]);
  }

  static bool get isWindows => Platform.isWindows;

  static Future<bool> startsWithWindows() async {
    if (!isWindows) return false;
    final res = await Process.run('reg', ['query', runKey, '/v', runValue]);
    return res.exitCode == 0 &&
        res.stdout.toString().toLowerCase().contains('creator agent.exe');
  }

  static String startupExecutable() {
    final local = Platform.environment['LOCALAPPDATA'];
    if (local != null && local.isNotEmpty) {
      final stable =
          '$local${Platform.pathSeparator}Programs${Platform.pathSeparator}Creator Agent${Platform.pathSeparator}Creator Agent.exe';
      if (File(stable).existsSync()) return stable;
    }
    return Platform.resolvedExecutable;
  }

  static Future<void> setStartsWithWindows(bool enabled) async {
    if (!isWindows) return;
    if (!enabled) {
      await Process.run('reg', ['delete', runKey, '/v', runValue, '/f']);
      return;
    }
    final exe = startupExecutable();
    await Process.run('reg', [
      'add',
      runKey,
      '/v',
      runValue,
      '/t',
      'REG_SZ',
      '/d',
      '"$exe" --minimized',
      '/f',
    ]);
  }

  static String? docsDir() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final parent = Directory(exeDir).parent.path;
    final candidates = [
      '$exeDir${Platform.pathSeparator}docs',
      '$parent${Platform.pathSeparator}docs',
      '${Directory.current.path}${Platform.pathSeparator}docs',
    ];
    for (final path in candidates) {
      if (Directory(path).existsSync()) return path;
    }
    return null;
  }

  static String? docsFile(String name) {
    final dir = docsDir();
    if (dir != null) {
      final path = '$dir${Platform.pathSeparator}$name';
      if (File(path).existsSync()) return path;
    }
    final loose = '${Directory.current.path}${Platform.pathSeparator}$name';
    if (File(loose).existsSync()) return loose;
    return null;
  }

  static Future<void> openHelp() async {
    final dir = docsDir();
    final path = dir ?? docsFile('QUICKSTART.md');
    if (path == null) return;
    if (Platform.isWindows) {
      await openExternal(path);
    }
  }
}
