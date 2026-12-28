import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'creator_toolkit.dart';
import '../engine/account_broker.dart';
import '../engine/account_profile_storage.dart';
import '../platform/runtime_paths.dart';
import '../platform/windows_job.dart';

/// Lazy loopback client and lifecycle manager for Creator Agent's per-project,
/// per-agent persistent native Chromium browser daemon (`browser_service.py`).
///
/// Key guarantees:
/// - Lazy launch: ZERO Python/Chromium processes spawn until a user or agent
///   actually interacts with a browser.
/// - Loopback-only HTTP with an ephemeral in-memory bearer token (never on disk).
/// - Attached to a Windows Job Object so closing Creator Agent kills the daemon
///   and any child Chromium processes automatically.
class BrowserServiceClient {
  // The creator chooses storage, never the tool caller. Old per-role profiles
  // remain on disk and can be reopened in separate mode.
  File get _privateMode => File('$dataDir\\browser-separate-profiles');
  File get _sharedMode => File('$dataDir\\browser-shared-sign-ins');
  // Separate unless the creator chose sharing, or already signed in to the
  // shared browser in a version where that was the default.
  late bool _shared =
      !_privateMode.existsSync() &&
      (_sharedMode.existsSync() || Directory('$dataDir\\shared-browser').existsSync());
  bool get shared => _shared;
  final _events = StreamController<BrowserActivity>.broadcast();
  Stream<BrowserActivity> get activity => _events.stream;
  Future<void> useShared(bool enabled) async {
    if (_shared == enabled) return;
    if (enabled) {
      if (await _privateMode.exists()) await _privateMode.delete();
      await _sharedMode.create(recursive: true);
    } else {
      await _privateMode.create(recursive: true);
    }
    _shared = enabled;
  }

  BrowserServiceClient({
    required this.dataDir,
    CreatorToolkit? toolkit,
    this.scriptOverride,
  }) : toolkit = toolkit ?? CreatorToolkit(dataDir: dataDir);

  final String dataDir;
  final CreatorToolkit toolkit;
  final String? scriptOverride;

  Process? _process;
  final WindowsJob _job = WindowsJob();
  int? _port;
  String? _token;
  Future<bool>? _starting;
  Future<void>? _stopping;
  bool _disposed = false;

  bool get isRunning => _process != null && _port != null && _token != null;

  String? locateScript() {
    if (scriptOverride != null && File(scriptOverride!).existsSync()) {
      return scriptOverride;
    }
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    for (final candidate in [
      '$exeDir\\data\\toolkit\\browser_service.py',
      '${Directory.current.path}\\toolkit\\browser_service.py',
    ]) {
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }

  String _newToken() {
    final rng = Random.secure();
    return List.generate(
      32,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<bool> ensureStarted() async {
    final stopping = _stopping;
    if (stopping != null) await stopping;
    if (_disposed || !Platform.isWindows) return false;
    if (isRunning) return true;
    final inflight = _starting;
    if (inflight != null) return inflight;
    final future = _startInternal();
    _starting = future;
    try {
      return await future;
    } finally {
      _starting = null;
    }
  }

  Future<bool> _startInternal() async {
    final script = locateScript();
    if (script == null) return false;
    final python = toolkit.locatePython();
    if (python == null) return false;

    final token = _newToken();
    final ready = Completer<int?>();
    try {
      final proc = await Process.start(
        python,
        ['-X', 'utf8', script],
        environment: {
          ...Platform.environment,
          ...RuntimePaths.engineEnvironment(),
          'PYTHONIOENCODING': 'utf-8',
          'CREATOR_BROWSER_TOKEN': token,
          'CREATOR_BROWSER_DATA_DIR': dataDir,
        },
        runInShell: false,
      );
      unawaited(proc.stderr.drain<void>());
      _job.attach(proc);
      _process = proc;
      _token = token;

      proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            if (!ready.isCompleted) {
              try {
                final j = jsonDecode(line);
                if (j is Map && j['ready'] == true && j['port'] is int) {
                  ready.complete(j['port'] as int);
                }
              } catch (_) {}
            }
          }, onError: (_) {});

      proc.exitCode.then((_) {
        if (!ready.isCompleted) ready.complete(null);
        if (identical(_process, proc)) {
          _job.close();
          _process = null;
          _port = null;
          _token = null;
        }
      });

      final port = await ready.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () => null,
      );
      if (port == null || !identical(_process, proc) || _disposed) {
        await _shutdownProcess();
        return false;
      }
      _port = port;
      return true;
    } catch (_) {
      await _shutdownProcess();
      return false;
    }
  }

  /// Sends an authenticated loopback command to `browser_service.py`.
  /// When [allowLazyStart] is false and the daemon isn't running yet, returns
  /// a lightweight `sleeping` status payload without spawning Python.
  Future<Map<String, dynamic>> call(
    Map<String, dynamic> payload, {
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final request = browserRequest(payload);
    final agent = payload['fromAgent'] == true;
    void signal(bool busy) {
      if (agent && !_events.isClosed) {
        _events.add(
          BrowserActivity(
            payload['projectId']?.toString() ?? 'home',
            payload['role']?.toString() ?? 'creator-manager',
            payload['action']?.toString() ?? 'status',
            busy,
            anonymous: request['anonymous'] == true,
          ),
        );
      }
    }

    signal(true);
    try {
      return await _send(
        request,
        allowLazyStart: allowLazyStart,
        timeout: timeout,
      );
    } finally {
      signal(false);
    }
  }

  Map<String, dynamic> browserRequest(
    Map<String, dynamic> payload, {
    BrowserProfileStorageSpec? profileStorage,
  }) {
    final anonymous = AccountBroker.anonymousBrowser(
      fromAgent: payload['fromAgent'] == true && payload['action'] != 'signed_in',
      role: '${payload['actor_role'] ?? payload['role'] ?? ''}',
      requested:
          payload['anonymous'] == true ||
          payload['isolated'] == true ||
          '${payload['role']}'.toLowerCase() == 'researcher',
    );
    if (!anonymous && profileStorage != null && !profileStorage.isAnonymous) {
      return {
        ...payload,
        ...profileStorage.toBrowserPayloadFields(),
        'anonymous': false,
      };
    }
    return {
      ...payload,
      'shared': !anonymous && _shared,
      'anonymous': anonymous,
    };
  }

  Future<Map<String, dynamic>> _send(
    Map<String, dynamic> payload, {
    required bool allowLazyStart,
    required Duration timeout,
  }) async {
    if (!Platform.isWindows) {
      return {
        'ok': false,
        'error': 'Local persistent Chromium browsers are available on Windows desktop.',
      };
    }
    if (!allowLazyStart && !isRunning) {
      final projectId = payload['projectId']?.toString() ?? 'home';
      final role = payload['role']?.toString() ?? 'creator-manager';
      final valid = RegExp(r'^[a-zA-Z0-9_-]{1,64}$');
      final sharedRoot = '$dataDir\\shared-browser';
      final profile = payload['shared'] == true
          ? '$sharedRoot\\tabs\\$projectId\\$role'
          : '$dataDir\\browser-profiles\\$projectId\\$role';
      final pauseRoot = payload['shared'] == true ? sharedRoot : profile;
      final saved = payload['anonymous'] != true &&
          valid.hasMatch(projectId) &&
          valid.hasMatch(role) &&
          Directory(profile).existsSync();
      return {
        'ok': true,
        'projectId': projectId,
        'role': role,
        'awake': false,
        'visible': false,
        'hasSavedProfile': saved,
        'pausedByUser': payload['anonymous'] != true &&
            valid.hasMatch(projectId) &&
            valid.hasMatch(role) &&
            File('$pauseRoot\\ca_paused').existsSync(),
        'awakeCount': 0,
        'maxActive': 0,
        'url': '',
        'title': '',
        'tabs': const <Map<String, dynamic>>[],
        'lastAction': saved ? 'Saved on this device' : 'Ready to browse',
        'needsUser': false,
        'blockerReason': '',
        'consoleErrors': const <String>[],
      };
    }
    final started = await ensureStarted();
    if (!started || _port == null || _token == null) {
      return {
        'ok': false,
        'error': 'Could not start the local browser service. Open Built-in tools and retry.',
      };
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client
          .post('127.0.0.1', _port!, '/v1/browser')
          .timeout(const Duration(seconds: 8));
      req.headers.contentType = ContentType.json;
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
      final body = utf8.encode(jsonEncode(payload));
      req.contentLength = body.length;
      req.add(body);
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join().timeout(timeout);
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      return {'ok': false, 'error': 'Unexpected browser service response.'};
    } on TimeoutException {
      return {'ok': false, 'error': 'Browser action timed out.'};
    } catch (e) {
      return {'ok': false, 'error': 'Browser service error: $e'};
    } finally {
      client.close(force: true);
    }
  }

  Future<void> stop() => _stopping ??= _stopAfterStartup();

  Future<void> _stopAfterStartup() async {
    try {
      final starting = _starting;
      if (starting != null) await starting;
      await _shutdownProcess();
    } finally {
      _stopping = null;
    }
  }

  Future<void> _shutdownProcess() async {
    final port = _port;
    final token = _token;
    final proc = _process;
    _port = null;
    _token = null;
    _process = null;
    if (port != null && token != null) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 2);
      try {
        final req = await client
            .post('127.0.0.1', port, '/shutdown')
            .timeout(const Duration(seconds: 2));
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        final res = await req.close().timeout(const Duration(seconds: 28));
        await res.drain<void>();
      } catch (_) {
      } finally {
        client.close(force: true);
      }
    }
    if (proc != null) {
      try {
        // Let the browser flush site storage and release profile locks.
        await proc.exitCode.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        proc.kill();
      }
    }
    _job.close();
  }

  void dispose() {
    _disposed = true;
    unawaited(_events.close());
    unawaited(stop());
  }
}

class BrowserActivity {
  const BrowserActivity(this.project, this.role, this.action, this.busy, {this.anonymous = false});
  final bool anonymous;
  final String project, role, action;
  final bool busy;
}
