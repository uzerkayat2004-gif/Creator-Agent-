import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'browser_profile_contract.dart';
import 'creator_toolkit.dart';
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
      (_sharedMode.existsSync() ||
          Directory('$dataDir\\shared-browser').existsSync());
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
    this.profileResolver = const DefaultBrowserProfileResolver(),
  }) : toolkit = toolkit ?? CreatorToolkit(dataDir: dataDir);

  final String dataDir;
  final CreatorToolkit toolkit;
  final String? scriptOverride;
  final BrowserProfileResolver profileResolver;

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
  }) => _call(
    payload,
    allowLazyStart: allowLazyStart,
    timeout: timeout,
    cancellation: Zone.current[_cancellationKey] as BrowserCancellation?,
  );

  Future<Map<String, dynamic>> callCancellable(
    Map<String, dynamic> payload, {
    required BrowserCancellation cancellation,
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) => cancellation.isCancelled
      ? Future.value(_cancelled)
      : runZoned(
          () => call(payload, allowLazyStart: allowLazyStart, timeout: timeout),
          zoneValues: {_cancellationKey: cancellation},
        );

  Future<Map<String, dynamic>> _call(
    Map<String, dynamic> payload, {
    required bool allowLazyStart,
    required Duration timeout,
    BrowserCancellation? cancellation,
  }) async {
    if (_disposed || cancellation?.isCancelled == true) return _cancelled;
    final scoped = browserRequest(payload);
    final agent = scoped['actor'] == BrowserActor.agent.name;
    final actor = agent ? BrowserActor.agent : BrowserActor.owner;
    final project = scoped['projectId']?.toString() ?? 'home';
    final role = scoped['role']?.toString() ?? 'creator-manager';
    final action = scoped['action']?.toString() ?? 'status';
    void signal(bool busy) {
      if (agent && !_events.isClosed) {
        _events.add(
          BrowserActivity(project, role, action, busy, anonymous: true),
        );
      }
    }

    signal(true);
    try {
      final resolution = profileResolver.resolve(
        actor: actor,
        projectId: project,
        role: role,
      );
      final context = cancellation == null
          ? await resolution
          : await Future.any<BrowserIdentityContext?>([
              resolution,
              cancellation.whenCancelled.then((_) => null),
            ]);
      if (_disposed || context == null || cancellation?.isCancelled == true) {
        return _cancelled;
      }
      if (context.actor != actor) {
        return {
          'ok': false,
          'error': 'Browser identity did not match the caller.',
        };
      }
      final identity = agent || scoped['anonymous'] == true
          ? BrowserIdentityContext.anonymous(actor: actor)
          : context;
      final request = {
        ...scoped,
        ...identity.toServicePayload(),
        'shared':
            !identity.isAnonymous &&
            (scoped['storageKind'] != null
                ? scoped['storageKind'] == 'legacyShared'
                : _shared && identity.profileKey == null),
      };
      final safeRead =
          const {'status', 'tabs', 'health'}.contains(action) ||
          (action == 'snapshot' &&
              (request['url']?.toString().trim() ?? '').isEmpty &&
              request['screenshot'] == false &&
              request['onlyIfAwake'] == true);
      var response = await _attempt(
        request,
        allowLazyStart,
        timeout,
        cancellation,
      );
      if (safeRead &&
          response['transient'] == true &&
          !_disposed &&
          cancellation?.isCancelled != true) {
        response = await _attempt(
          request,
          allowLazyStart,
          timeout,
          cancellation,
        );
      }
      if (_disposed || cancellation?.isCancelled == true) return _cancelled;
      return {
        ...response,
        ...BrowserLiveState.fromPayload(response).toPayload(),
        'identityLabel': identity.displayLabel,
      };
    } catch (_) {
      return {'ok': false, 'error': 'Could not resolve the browser identity.'};
    } finally {
      signal(false);
    }
  }

  Map<String, dynamic> browserRequest(
    Map<String, dynamic> payload, {
    BrowserProfileStorageSpec? profileStorage,
  }) {
    final agent =
        payload['fromAgent'] == true ||
        (payload.containsKey('actor') && payload['actor'] != 'owner');
    final anonymous =
        agent ||
        payload['anonymous'] == true ||
        payload['isolated'] == true ||
        payload['storageKind'] == 'anonymousEphemeral' ||
        profileStorage?.isAnonymous == true ||
        '${payload['actor_role']}'.toLowerCase() == 'researcher' ||
        '${payload['role']}'.toLowerCase() == 'researcher';
    final request = {
        ...payload,
        'actor': agent ? 'agent' : 'owner',
        'fromAgent': agent,
        'shared': !anonymous && _shared,
        'anonymous': anonymous,
      }
      ..removeWhere(
        (key, _) => const {
          'profile',
          'profile_key',
          'profileKey',
          'storage_dir',
          'project_id',
          'request_id',
        }.contains(key),
      )
      ..removeWhere(
        (key, _) =>
            anonymous &&
            const {
              'storageKind',
              'storageKey',
              'storagePath',
              'connectionId',
              'provider',
              'expectedChannelId',
              'revocationGeneration',
              'lockId',
              'tabGroupWorkspaceId',
              'tabGroupRole',
              'persistSession',
              'allowCredentialEntry',
            }.contains(key),
      );
    if (!anonymous && profileStorage != null) {
      request.addAll(profileStorage.toBrowserPayloadFields());
    }
    return request;
  }

  Future<Map<String, dynamic>> _attempt(
    Map<String, dynamic> payload,
    bool allowLazyStart,
    Duration timeout,
    BrowserCancellation? cancellation,
  ) {
    if (cancellation == null) {
      return _send(payload, allowLazyStart: allowLazyStart, timeout: timeout);
    }
    if (cancellation.isCancelled) return Future.value(_cancelled);
    final request = {...payload, 'request_id': _newToken()};
    var sent = false;
    var completed = false;
    final response = _send(
      request,
      allowLazyStart: allowLazyStart,
      timeout: timeout,
      cancellation: cancellation,
      onSend: () => sent = true,
    ).whenComplete(() => completed = true);
    return Future.any([
      response,
      cancellation.whenCancelled.then((_) {
        if (sent && !completed && isRunning) {
          unawaited(
            _send(
              {...request, 'action': 'cancel_request'},
              allowLazyStart: false,
              timeout: const Duration(seconds: 2),
            ),
          );
        }
        return _cancelled;
      }),
    ]);
  }

  void Function()? onOwnerTakeover;

  Future<Map<String, dynamic>> takeover(Map<String, dynamic> target) {
    onOwnerTakeover?.call();
    return call({...target, 'action': 'takeover'});
  }

  Future<Map<String, dynamic>> releaseControl(Map<String, dynamic> target) =>
      call({...target, 'action': 'release_control'});

  Future<Map<String, dynamic>> stopAction(Map<String, dynamic> target) =>
      call({...target, 'action': 'stop'}, allowLazyStart: false);

  Future<Map<String, dynamic>> sendKeyInput(
    Map<String, dynamic> target,
    String key, {
    int? expectedGeneration,
    String? expectedTabId,
    String? text,
  }) => call({
    ...target,
    'action': 'press',
    'key': key,
    'key_text': ?text,
    'expected_generation': ?expectedGeneration,
    'expected_tab_id': ?expectedTabId,
  });

  static String cleanUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return '';
    }
    final private = RegExp(
      r'token|secret|password|credential|signature|^(code|state|auth|key|session|sig|otp|ticket|samlresponse|utm_.*|fbclid|gclid)$',
      caseSensitive: false,
    );
    try {
      final query = uri.query
          .split('&')
          .where(
            (field) =>
                field.isNotEmpty &&
                !private.hasMatch(
                  Uri.decodeQueryComponent(field.split('=').first),
                ),
          );
      final clean = query.join('&');
      final base = uri.toString().split(RegExp(r'[?#]')).first;
      return clean.isEmpty ? base : '$base?$clean';
    } on FormatException {
      return '';
    } on ArgumentError {
      return '';
    }
  }

  Future<Map<String, dynamic>> _send(
    Map<String, dynamic> payload, {
    required bool allowLazyStart,
    required Duration timeout,
    BrowserCancellation? cancellation,
    void Function()? onSend,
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
      final connection = payload['profile_key'];
      final hasConnection =
          connection is String &&
          RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(connection);
      final connectionRoot = '$dataDir\\browser-connections\\$connection';
      final profile = hasConnection
          ? '$connectionRoot\\tabs\\$projectId\\$role'
          : payload['shared'] == true
          ? '$sharedRoot\\tabs\\$projectId\\$role'
          : '$dataDir\\browser-profiles\\$projectId\\$role';
      final pauseRoot = hasConnection
          ? connectionRoot
          : payload['anonymous'] == true
          ? '$dataDir\\browser-controls\\$projectId\\$role'
          : payload['shared'] == true
          ? sharedRoot
          : profile;
      final pauseFile = File('$pauseRoot\\ca_paused');
      final paused =
          valid.hasMatch(projectId) &&
          valid.hasMatch(role) &&
          pauseFile.existsSync();
      var pauseReason = paused ? 'takeover' : '';
      if (paused) {
        try {
          final stored = await pauseFile.readAsString();
          if (stored.isNotEmpty) pauseReason = stored;
        } on FileSystemException {
          // A concurrent release can remove the marker.
        }
      }
      final saved =
          payload['anonymous'] != true &&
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
        'pausedByUser': paused,
        'pause_reason': pauseReason,
        'auth_redacted': pauseReason == 'sign_in',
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
    if (_disposed || cancellation?.isCancelled == true) return _cancelled;
    if (!started || _port == null || _token == null) {
      return {
        'ok': false,
        'transient': true,
        'error': 'Could not start the local browser service. Open Built-in tools and retry.',
      };
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client
          .post('127.0.0.1', _port!, '/v1/browser')
          .timeout(const Duration(seconds: 8));
      if (_disposed || cancellation?.isCancelled == true) return _cancelled;
      req.headers.contentType = ContentType.json;
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
      final body = utf8.encode(jsonEncode(payload));
      req.contentLength = body.length;
      req.add(body);
      onSend?.call();
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join().timeout(timeout);
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      return {'ok': false, 'error': 'Unexpected browser service response.'};
    } on TimeoutException {
      return {
        'ok': false,
        'transient': true,
        'error': 'Browser action timed out.',
      };
    } on IOException {
      return {
        'ok': false,
        'transient': true,
        'error': 'The browser service disconnected.',
      };
    } catch (_) {
      return {'ok': false, 'error': 'Unexpected browser service response.'};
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

final _cancellationKey = Object();

const _cancelled = {
  'ok': false,
  'cancelled': true,
  'error': 'Browser request cancelled.',
};

final class BrowserCancellation {
  final _cancelled = Completer<void>();

  bool get isCancelled => _cancelled.isCompleted;
  Future<void> get whenCancelled => _cancelled.future;

  void cancel() {
    if (!isCancelled) _cancelled.complete();
  }
}

final class BrowserLiveState {
  const BrowserLiveState({
    this.tabId,
    this.pageGeneration,
    this.paused = false,
    this.pauseReason = '',
    this.authRedacted = false,
    this.cleanUrl = '',
  });

  factory BrowserLiveState.fromPayload(Map<String, dynamic> payload) =>
      BrowserLiveState(
        tabId: payload['tab_id'] as String?,
        pageGeneration: payload['page_generation'] as int?,
        paused: payload['paused'] == true || payload['pausedByUser'] == true,
        pauseReason: payload['pause_reason'] as String? ?? '',
        authRedacted: payload['auth_redacted'] == true,
        cleanUrl: payload['clean_url'] as String? ?? '',
      );

  final String? tabId;
  final int? pageGeneration;
  final bool paused;
  final String pauseReason;
  final bool authRedacted;
  final String cleanUrl;

  Map<String, dynamic> toPayload() => {
    if (tabId != null) 'tabId': tabId,
    if (pageGeneration != null) 'pageGeneration': pageGeneration,
    'paused': paused,
    'pauseReason': pauseReason,
    'authRedacted': authRedacted,
    'cleanUrl': cleanUrl,
  };
}

class BrowserActivity {
  const BrowserActivity(
    this.project,
    this.role,
    this.action,
    this.busy, {
    this.anonymous = false,
  });
  final bool anonymous;
  final String project, role, action;
  final bool busy;
}
