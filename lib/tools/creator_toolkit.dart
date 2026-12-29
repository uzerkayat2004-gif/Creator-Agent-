import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../platform/footage_runtime.dart';
import '../platform/runtime_paths.dart';
import '../engine/background_scheduler.dart';

/// Invokes the bundled `toolkit/creator_toolkit.py` helper for real
/// key-free research, scraping, YouTube yt-dlp, X public search/oEmbed, Reddit,
/// RSS, edge-tts narration, faster-whisper captions, Pillow cover design,
/// HyperFrames HTML->MP4 rendering, and Remotion scaffolding.
class CreatorToolkit {
  static const timelineWork = {'timeline_render', 'timeline_stems', 'timeline_check', 'captions_export', 'sync_find'};

  CreatorToolkit({
    required this.dataDir,
    this.scriptOverride,
    this.footageRuntime,
    this.gatewayUrl,
    this.gatewayToken,
  });

  final String dataDir;
  final String? scriptOverride;
  final FootageRuntime? footageRuntime;
  String? gatewayUrl;
  String? gatewayToken;
  String? Function()? elevenLabsKey;
  BackgroundScheduler? background;
  static final _interactiveWork = Object();
  static final _workCurrent = Object();

  Future<T> withWorkPriority<T>(bool interactive, Future<T> Function() work,
      {bool Function()? isCurrent}) =>
      runZoned(work, zoneValues: {_interactiveWork: interactive, _workCurrent: isCurrent});

  Map<String, dynamic>? _cachedProbe;
  DateTime? _probeAt;

  static final _jobOutput = Object();
  static final _workerStarted = Object();
  static final _jobId = Object();

  String? get activeJobId => Zone.current[_jobId] as String?;

  Future<T> inJob<T>(
    String jobId,
    Directory output,
    void Function(String command) workerStarted,
    Future<T> Function() work,
  ) => runZoned(work, zoneValues: {
    _jobId: jobId,
    _jobOutput: output,
    _workerStarted: workerStarted,
  });

  String? locateScript() {
    if (scriptOverride != null && File(scriptOverride!).existsSync()) {
      return scriptOverride;
    }
    return RuntimePaths.toolkitScript();
  }

  String? locatePython() {
    return RuntimePaths.pythonExe() ?? (Platform.isWindows ? 'python' : 'python3');
  }

  Directory workspaceOutputDir(String? projectId) {
    final safe = (projectId ?? 'general').replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    // A Windows data root may contain both separators. Keep the exact path
    // comparison in projectFile, including its junction and symlink checks.
    final base = Platform.isWindows ? dataDir.replaceAll('/', Platform.pathSeparator) : dataDir;
    final dir = Directory('$base${Platform.pathSeparator}Outputs${Platform.pathSeparator}$safe');
    dir.createSync(recursive: true);
    return dir;
  }

  Directory outputDirFor(String? projectId) {
    final dir = Zone.current[_jobOutput] as Directory?;
    return dir == null
        ? workspaceOutputDir(projectId)
        : (dir..createSync(recursive: true));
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
    if (timelineWork.contains(tool) && timeout == const Duration(seconds: 120)) {
      timeout = const Duration(hours: 4);
    }
    final scheduler = background;
    if (scheduler != null &&
        (timelineWork.contains(tool) ||
            const {'video_edit', 'assemble_timeline', 'render_hyperframes'}.contains(tool))) {
      try {
        return await scheduler.run(DeviceWork.render, () async {
          final current = Zone.current[_workCurrent] as bool Function()?;
          if (current?.call() == false) throw const DeviceWorkStopped();
          final result = await _invoke(tool, args, projectId: projectId, timeout: timeout);
          if (current?.call() == false) throw const DeviceWorkStopped();
          return result;
        },
            interactive: Zone.current[_interactiveWork] == true);
      } on DeviceWorkStopped {
        return {'ok': false, 'stop': true, 'error': 'Rendering was stopped or paused.'};
      }
    }
    return _invoke(tool, args, projectId: projectId, timeout: timeout);
  }

  Future<void> _stopWorker(Process process, bool separateGroup) async {
    try {
      if (Platform.isWindows) {
        final system = Platform.environment['SystemRoot'] ?? r'C:\Windows';
        await Process.run('$system\\System32\\taskkill.exe',
            ['/PID', '${process.pid}', '/T', '/F']);
      } else if (separateGroup) {
        await Process.run('/bin/kill', ['-KILL', '--', '-${process.pid}']);
      }
    } on ProcessException {
      // Still stop the worker if the OS utility is unavailable.
    } finally {
      process.kill(ProcessSignal.sigkill);
    }
  }

  Future<Map<String, dynamic>> _invoke(
    String tool, Map<String, dynamic> args, {
    required String? projectId, required Duration timeout,
  }) async {
    final analysis = tool == 'analyze_footage';
    final runtime = analysis ? footageRuntime ?? FootageRuntime.installed() : null;
    late final String? script, python;
    try {
      script = runtime?.toolkit ?? locateScript();
      python = runtime?.python ?? locatePython();
    } on StateError catch (error) {
      return {'ok': false, 'error': error.message};
    }
    if (script == null) {
      return {
        'ok': false,
        'error': 'creator_toolkit.py was not found. Reinstall Creator Agent to restore local creator tools.',
      };
    }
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
      final environment = runtime?.environment ??
          (<String, String>{...Platform.environment}
            ..remove('CREATOR_AGENT_ELEVENLABS_KEY')
            ..addAll({
              'PYTHONIOENCODING': 'utf-8',
              ...RuntimePaths.engineEnvironment(),
              if ((gatewayUrl ?? '').trim().isNotEmpty)
                'CREATOR_AGENT_GATEWAY_URL': gatewayUrl!.trim(),
              if ((gatewayToken ?? '').trim().isNotEmpty)
                'CREATOR_AGENT_GATEWAY_TOKEN': gatewayToken!.trim(),
            }));
      if (tool == 'tts_generate') {
        final key = elevenLabsKey?.call()?.trim();
        if (key != null && key.isNotEmpty) {
          environment['CREATOR_AGENT_ELEVENLABS_KEY'] = key;
        }
      }
      final separateGroup = Platform.isLinux && File('/usr/bin/setsid').existsSync();
      final proc = await Process.start(
        separateGroup ? '/usr/bin/setsid' : python,
        [
          if (separateGroup) python,
          if (analysis) ...['-I', '-B'],
          '-X', 'utf8', script,
        ],
        environment: environment,
        includeParentEnvironment: runtime == null,
        runInShell: false,
      );
      (Zone.current[_workerStarted] as void Function(String)?)?.call(tool);
      proc.stdin.write(payload);
      await proc.stdin.close();
      final outFuture = proc.stdout.transform(utf8.decoder).join();
      final errFuture = proc.stderr.transform(utf8.decoder).join();
      // Short local writes finish after a stop so their result is reported.
      final current = timelineWork.contains(tool)
          ? Zone.current[_workCurrent] as bool Function()?
          : null;
      final cancelled = Completer<int>();
      final watch = current == null ? null : Timer.periodic(
        const Duration(milliseconds: 250), (timer) {
          if (!current()) {
            timer.cancel();
            cancelled.complete(-2);
          }
        },
      );
      final exit = await Future.any([proc.exitCode, cancelled.future])
          .timeout(timeout, onTimeout: () => -1)
          .whenComplete(() => watch?.cancel());
      if (exit == -1 || cancelled.isCompleted) {
        await _stopWorker(proc, separateGroup);
      }
      final out = (await outFuture).trim();
      final err = (await errFuture).trim();
      if (cancelled.isCompleted) {
        return {'ok': false, 'code': 'cancelled', 'stop': true, 'error': 'Work stopped.'};
      }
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
