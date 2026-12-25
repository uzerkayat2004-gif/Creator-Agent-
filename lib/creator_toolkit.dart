import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Invokes the bundled `openclaw-plugin/creator_toolkit.py` helper for real
/// key-free research, scraping, YouTube yt-dlp, X public search/oEmbed, Reddit,
/// RSS, edge-tts narration, faster-whisper captions, Pillow cover design,
/// HyperFrames HTML->MP4 rendering, and Remotion scaffolding.
class CreatorToolkit {
  CreatorToolkit({required this.dataDir, this.scriptOverride});

  final String dataDir;
  final String? scriptOverride;

  Map<String, dynamic>? _cachedProbe;
  DateTime? _probeAt;

  String? locateScript() {
    if (scriptOverride != null && File(scriptOverride!).existsSync()) {
      return scriptOverride;
    }
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    for (final candidate in [
      '$exeDir\\data\\openclaw-plugin\\creator_toolkit.py',
      '${Directory.current.path}\\openclaw-plugin\\creator_toolkit.py',
    ]) {
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }

  String? locatePython() {
    if (!Platform.isWindows) return 'python3';
    for (final candidate in [
      'C:\\Python314\\python.exe',
      'C:\\Python313\\python.exe',
      'C:\\Python312\\python.exe',
      '${Platform.environment["LOCALAPPDATA"] ?? ""}\\Programs\\Python\\Python314\\python.exe',
      '${Platform.environment["LOCALAPPDATA"] ?? ""}\\Programs\\Python\\Python313\\python.exe',
      '${Platform.environment["LOCALAPPDATA"] ?? ""}\\Programs\\Python\\Python312\\python.exe',
      '${Platform.environment["USERPROFILE"] ?? ""}\\.local\\bin\\python3.12.exe',
    ]) {
      if (candidate.isNotEmpty && File(candidate).existsSync()) {
        return candidate;
      }
    }
    return 'python';
  }

  Directory outputDirFor(String? projectId) {
    final safe = (projectId ?? 'general').replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final dir = Directory('$dataDir${Platform.pathSeparator}Outputs${Platform.pathSeparator}$safe');
    dir.createSync(recursive: true);
    return dir;
  }

  /// Cached live readiness probe (re-checked after 60s or when [force] is true).
  Future<Map<String, dynamic>> probeCapabilities({bool force = false}) async {
    if (!force &&
        _cachedProbe != null &&
        _probeAt != null &&
        DateTime.now().difference(_probeAt!) < const Duration(seconds: 60)) {
      return _cachedProbe!;
    }
    final res = await invoke('probe_capabilities', const {}, timeout: const Duration(seconds: 20));
    if (res['ok'] == true) {
      _cachedProbe = res;
      _probeAt = DateTime.now();
    }
    return res;
  }

  Future<Map<String, dynamic>> invoke(
    String tool,
    Map<String, dynamic> args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final script = locateScript();
    if (script == null) {
      return {
        'ok': false,
        'error': 'creator_toolkit.py was not found. Reinstall Creator Agent to restore local creator tools.',
      };
    }
    final python = locatePython();
    if (python == null) {
      return {
        'ok': false,
        'error': 'Python 3 is required for local research and media tools.',
      };
    }
    final outDir = outputDirFor(projectId);
    final payload = jsonEncode({
      'tool': tool,
      'args': args,
      'outputDir': outDir.path,
    });
    try {
      final proc = await Process.start(
        python,
        ['-X', 'utf8', script],
        environment: {
          ...Platform.environment,
          'PYTHONIOENCODING': 'utf-8',
        },
        runInShell: false,
      );
      proc.stdin.write(payload);
      await proc.stdin.close();
      final outFuture = proc.stdout.transform(utf8.decoder).join();
      final errFuture = proc.stderr.transform(utf8.decoder).join();
      final exit = await proc.exitCode.timeout(
        timeout,
        onTimeout: () {
          proc.kill();
          return -1;
        },
      );
      final out = (await outFuture).trim();
      final err = (await errFuture).trim();
      if (exit == -1) {
        return {'ok': false, 'error': 'Tool "$tool" timed out after ${timeout.inSeconds}s.'};
      }
      if (out.isEmpty) {
        return {
          'ok': false,
          'error': err.isEmpty ? 'Tool "$tool" returned no output (exit $exit).' : err,
        };
      }
      final startIdx = out.indexOf('{');
      final endIdx = out.lastIndexOf('}');
      if (startIdx >= 0 && endIdx > startIdx) {
        final decoded = jsonDecode(out.substring(startIdx, endIdx + 1));
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      }
      return {'ok': false, 'error': 'Tool "$tool" returned invalid JSON.'};
    } catch (e) {
      return {'ok': false, 'error': 'Could not run tool "$tool": $e'};
    }
  }
}
