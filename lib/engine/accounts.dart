import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

const googlePrefix='antigravity-cli/';

enum Account {
  codex('Codex', 'ChatGPT'),
  google('Antigravity', 'Google');

  const Account(this.title, this.owner);
  final String title, owner;
  List<String> get check =>
      this == codex ? ['login', 'status'] : ['login', '--status'];
  List<String> get login =>
      this == codex ? ['login', '--device-auth'] : ['login', '--no-browser'];
  Uri get setup => Uri.parse(
    this == codex
        ? 'https://developers.openai.com/codex/cli/'
        : 'https://antigravity.google/docs/install/?tab=cli',
  );
}

enum Connection { missing, checking, signedOut, signedIn, failed }

/// Tells the engine a sign-in was started for a provider. Starting one can
/// replace the signed-in account, so chats stop resuming under the old one.
final accountSignIns = StreamController<Account>.broadcast();


class AccountBackend {
  const AccountBackend({this.testHome});
  final String? testHome;

  static final Expando<_AccountJobs> _jobs = Expando<_AccountJobs>();

  _AccountJobs get _jobState => _jobs[this] ??= _AccountJobs();

  /// Stops in-flight CLI status/model probes and cancels their timeout timers.
  void cancelPending() => _jobState.cancel();
  String get codexHome =>
      testHome ??
      '${Platform.environment["LOCALAPPDATA"]}\\CreatorAgent\\codex-profile';

  /// The folder ChatGPT's own program uses outside this app. Only its public
  /// model list is ever read from it, for display. Sign-in files are not opened.
  String get sharedCodexHome {
    final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '';
    return home.isEmpty ? '' : '$home${Platform.pathSeparator}.codex';
  }

  File? locate(Account account) {
    if (!Platform.isWindows) return null;
    final env = Platform.environment;
    final paths = (env['PATH'] ?? '')
        .split(';')
        .where((s) => RegExp(r'^[A-Za-z]:[\\/]').hasMatch(s));
    final pathsToTry = account == Account.google
        ? [
            '${env["LOCALAPPDATA"]}\\CreatorAgent\\runtime\\agy.exe',
            '${env["LOCALAPPDATA"]}\\agy\\bin\\agy.exe',
            for (final dir in paths) '$dir\\agy.exe',
          ]
        : [
            for (final dir in paths) ...[
              '$dir\\codex.exe',
              '$dir\\node_modules\\@openai\\codex\\node_modules\\@openai\\codex-win32-x64\\vendor\\x86_64-pc-windows-msvc\\bin\\codex.exe',
            ],
          ];
    return pathsToTry.map(File.new).where((f) => f.existsSync()).firstOrNull;
  }

  // Keep user shell API keys out of subscription-backed tasks.
  Map<String, String> get environment =>
      Map<String, String>.of(Platform.environment)..removeWhere(
        (k, v) => const {
          'OPENAI_API_KEY',
          'CODEX_API_KEY',
          'CODEX_ACCESS_TOKEN',
          'GEMINI_API_KEY',
          'GOOGLE_API_KEY',
          'ANTHROPIC_API_KEY',
          'GOOGLE_APPLICATION_CREDENTIALS',
          'GOOGLE_CLOUD_PROJECT',
          'GOOGLE_GENAI_USE_VERTEXAI',
          'OPENAI_BASE_URL',
          'OPENAI_API_BASE',
          'GEMINI_BASE_URL',
        }.contains(k.toUpperCase()),
      );
  Future<Process> start(
    Account account,
    List<String> args, {
    String? directory,
    Map<String, String> extra = const {},
  }) {
    final exe = locate(account);
    if (exe == null) throw StateError('Provider CLI is missing.');
    final env = environment..addAll(extra);
    if (account == Account.codex) {
      // Starting device auth may clear a prior login even when cancelled.
      // Never run device login, status or inference against the global profile.
      Directory(codexHome).createSync(recursive: true);
      env['CODEX_HOME'] = codexHome;
    }
    return Process.start(
      exe.path,
      args,
      workingDirectory: directory ?? Directory.systemTemp.path,
      environment: env,
      includeParentEnvironment: false,
    );
  }

  Future<int> _exitWithin(Process process, Duration limit) {
    final jobs = _jobState;
    jobs.processes.add(process);
    final done = Completer<int>();
    late final Timer timer;
    timer = Timer(limit, () {
      jobs.timers.remove(timer);
      try {
        process.kill();
      } catch (_) {}
      if (!done.isCompleted) done.complete(-1);
    });
    jobs.timers.add(timer);
    process.exitCode.then(
      (code) {
        timer.cancel();
        jobs.timers.remove(timer);
        jobs.processes.remove(process);
        if (!done.isCompleted) done.complete(code);
      },
      onError: (_) {
        timer.cancel();
        jobs.timers.remove(timer);
        jobs.processes.remove(process);
        if (!done.isCompleted) done.complete(-1);
      },
    );
    return done.future;
  }

  Future<Connection> status(Account account) async => (await identify(account)).$1;

  /// The connection and, when the program prints one, a fingerprint of the
  /// signed-in address. The address itself is never kept.
  Future<(Connection, String?)> identify(Account account) async {
    String? who;
    final state = await _status(account, (text) {
      final mail = RegExp(r'[\w.+-]+@[\w-]+(?:\.[\w-]+)+').firstMatch(text)?.group(0);
      if (mail != null) who = sha256.convert(utf8.encode(mail.toLowerCase())).toString().substring(0, 16);
    });
    return (state, state == Connection.signedIn ? who : null);
  }

  Future<Connection> _status(Account account, void Function(String text) seen) async {
    if (locate(account) == null) return Connection.missing;
    try {
      final p = await start(account, account.check);
      final out = p.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      final err = p.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      await p.stdin.close();
      final exit = await _exitWithin(p, const Duration(seconds: 16));
      final text = '${await out}\n${await err}';
      seen(text);
      if (exit == 0) {
        if (account == Account.codex &&
            !text.contains('Logged in using ChatGPT')) {
          return Connection.signedOut;
        }
        if (account == Account.google) {
          if (RegExp(
            r'not signed in|logged out',
            caseSensitive: false,
          ).hasMatch(text)) {
            return Connection.signedOut;
          }
          if (!RegExp(r'\bSigned in\b', caseSensitive: false).hasMatch(text)) {
            return Connection.failed;
          }
        }
        return Connection.signedIn;
      }
      return exit == 1 ? Connection.signedOut : Connection.failed;
    } catch (_) {
      return Connection.failed;
    }
  }

  Future<List<String>> googleModels() async => [for (final m in await googleCatalog()) m.$1];

  /// Google's models as (name, title) pairs from its own program.
  Future<List<(String, String)>> googleCatalog() async {
    try {
      final p = await start(Account.google, ['models']);
      final out = p.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      final err = p.stderr.drain<void>();
      await p.stdin.close();
      final exit = await _exitWithin(p, const Duration(seconds: 40));
      await err;
      if (exit != 0) return [];
      final seen = <String>{};
      return [
        for (final line in const LineSplitter().convert(await out))
          if (line.split('\t') case [final id, final title, ...]
              when RegExp(r'^[\w.-]{2,100}$').hasMatch(id.trim()) && seen.add(id.trim()))
            (id.trim(), title.trim()),
      ];
    } catch (_) {
      return [];
    }
  }
}

class _AccountJobs {
  final processes = <Process>{};
  final timers = <Timer>{};

  void cancel() {
    for (final timer in timers.toList()) {
      timer.cancel();
    }
    timers.clear();
    for (final process in processes.toList()) {
      try {
        process.kill();
      } catch (_) {}
    }
    processes.clear();
  }
}

bool validWebUri(Uri u, String host) =>
    u.scheme == 'https' &&
    u.userInfo.isEmpty &&
    u.host == host &&
    u.port == 443;
bool allowedLogin(Account account, Uri u) {
  if (account == Account.codex) {
    return validWebUri(u, 'auth.openai.com') &&
        u.path == '/codex/device' &&
        !u.hasQuery &&
        !u.hasFragment;
  }
  final q = u.queryParameters;
  final callback = Uri.tryParse(q['redirect_uri'] ?? '');
  return validWebUri(u, 'accounts.google.com') &&
      ['/o/oauth2/auth', '/o/oauth2/v2/auth'].contains(u.path) &&
      callback != null &&
      validWebUri(callback, 'antigravity.google') &&
      callback.path == '/oauth-callback' &&
      q['response_type'] == 'code' &&
      q['code_challenge_method'] == 'S256' &&
      (q['code_challenge'] ?? '').isNotEmpty &&
      (q['state'] ?? '').isNotEmpty;
}

String? googleCode(String raw, Uri login) {
  final s = raw.trim();
  if (s.isEmpty || s.length > 8192 || s.contains(RegExp(r'[\r\n]'))) {
    return null;
  }
  String value = s;
  if (s.contains('://')) {
    final u = Uri.tryParse(s);
    if (u == null ||
        !validWebUri(u, 'antigravity.google') ||
        u.path != '/oauth-callback' ||
        u.queryParameters['state'] != login.queryParameters['state'] ||
        u.queryParameters.containsKey('error')) {
      return null;
    }
    value = u.queryParameters['code'] ?? '';
  }
  return RegExp(r'^[A-Za-z0-9_./~+=-]{8,2048}$').hasMatch(value) ? value : null;
}

/// ShellExecute opens only approved HTTPS pages. No command shell or URL logging.
bool openProviderPage(Account account, Uri url) {
  if (!Platform.isWindows ||
      !(url == account.setup || allowedLogin(account, url))) {
    return false;
  }
  final fn = DynamicLibrary.open('shell32.dll')
      .lookupFunction<
        IntPtr Function(
          IntPtr,
          Pointer<Utf16>,
          Pointer<Utf16>,
          Pointer<Utf16>,
          Pointer<Utf16>,
          Int32,
        ),
        int Function(
          int,
          Pointer<Utf16>,
          Pointer<Utf16>,
          Pointer<Utf16>,
          Pointer<Utf16>,
          int,
        )
      >('ShellExecuteW');
  final target = url.toString().toNativeUtf16();
  try {
    return fn(0, nullptr, target, nullptr, nullptr, 1) > 32;
  } finally {
    malloc.free(target);
  }
}

enum SignPhase {
  starting,
  waiting,
  verifying,
  connected,
  failed,
  expired,
  cancelled,
}

class SignInSession extends ChangeNotifier {
  SignInSession(this.account, this.backend);
  final Account account;
  final AccountBackend backend;
  SignPhase phase = SignPhase.starting;
  Uri? url;
  String? code, issue;
  String _buffer = '';
  Process? _process;
  Timer? _deadline;
  bool _done = false;
  bool get finished => _done;
  bool get ready => url != null && (account == Account.google || code != null);
  Future<void> start() async {
    if (_done || _deadline != null) return;
    _deadline = Timer(
      const Duration(seconds: 45),
      () => _end(
        SignPhase.failed,
        'The sign-in program did not return a link. Check your network and CLI version.',
      ),
    );
    try {
      accountSignIns.add(account);
      final p = await backend.start(account, account.login);
      if (_done) {
        p.kill();
        return;
      }
      _process = p;
      final streams = Future.wait([
        for (final stream in [p.stdout, p.stderr])
          stream
              .transform(const Utf8Decoder(allowMalformed: true))
              .forEach(_read),
      ]);
      final status = await p.exitCode;
      await streams;
      if (_done) return;
      if (status != 0 ||
          !ready ||
          account == Account.google && phase != SignPhase.verifying) {
        _end(
          SignPhase.failed,
          account == Account.codex
              ? 'Sign-in did not complete. Check that device sign-in is enabled in ChatGPT and try a fresh code.'
              : 'Google sign-in was cancelled or rejected. Start a new sign-in and use its matching code.',
        );
        return;
      }
      phase = SignPhase.verifying;
      notifyListeners();
      if (await backend.status(account) == Connection.signedIn) {
        _end(SignPhase.connected);
      } else {
        _end(
          SignPhase.failed,
          'The provider did not confirm sign-in. Check the connection and try again.',
        );
      }
    } catch (_) {
      _end(
        SignPhase.failed,
        'Could not start or reach the sign-in program. Check the installation and retry.',
      );
    }
  }

  void _read(String chunk) {
    if (_done || phase != SignPhase.starting) return;
    _buffer += chunk;
    if (_buffer.length > 32768) {
      _end(SignPhase.failed, 'Unexpected login response.');
      return;
    }
    final text = _buffer.replaceAll(RegExp(r'\x1B\[[0-?]*[ -/]*[@-~]'), '');
    for (final hit in RegExp(r'https://[^\s]+\s').allMatches(text)) {
      final u = Uri.tryParse(hit[0]!.trim());
      if (u != null && allowedLogin(account, u)) {
        url = u;
        break;
      }
    }
    if (account == Account.codex) {
      code = RegExp(r'\b([A-Z0-9]{4}-[A-Z0-9]{4,6})(?=\s)')
          .firstMatch(text)?[1];
    }
    if (ready) {
      _buffer = '';
      phase = SignPhase.waiting;
      _deadline?.cancel();
      _deadline = Timer(
        const Duration(minutes: 15),
        () => _end(
          SignPhase.expired,
          'This login expired. Start again for a fresh session.',
        ),
      );
      notifyListeners();
    }
  }

  Future<void> submit(String raw) async {
    if (_done ||
        phase != SignPhase.waiting ||
        account != Account.google ||
        url == null) {
      return;
    }
    final value = googleCode(raw, url!);
    if (value == null) {
      issue = 'Paste the new code or the complete Google callback URL from this sign-in.';
      notifyListeners();
      return;
    }
    issue = null;
    phase = SignPhase.verifying;
    notifyListeners();
    try {
      _process!.stdin.writeln(value);
      await _process!.stdin.flush();
    } catch (_) {
      _end(SignPhase.failed, 'The sign-in process ended. Request a new link.');
    }
  }

  void _end(SignPhase next, [String? message]) {
    if (_done) return;
    _done = true;
    phase = next;
    issue = message;
    _deadline?.cancel();
    _process?.kill();
    _buffer = '';
    url = null;
    code = null;
    if (next != SignPhase.cancelled) notifyListeners();
  }

  @override
  void dispose() {
    _end(SignPhase.cancelled);
    super.dispose();
  }
}
