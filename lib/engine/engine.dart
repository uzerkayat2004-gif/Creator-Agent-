import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'accounts.dart';
import 'engine_events.dart';
import 'role_capabilities.dart';
import '../data/secret_vault.dart';
import '../platform/windows_job.dart';
import 'model_record.dart';
import '../tools/tool_server.dart';
import '../data/workspace.dart' show clip, contentHash;

export 'engine_events.dart';

const openAiPrefix = 'openai/';
const openAiDefaultModel = '${openAiPrefix}default';

class AccountStatus {
  const AccountStatus({required this.openAi, required this.google});

  final Connection openAi;
  final Connection google;

  bool get hasOpenAi => openAi == Connection.signedIn;
  bool get hasGoogle => google == Connection.signedIn;
  List<String> get providers => [
    if (hasOpenAi) 'openai',
    if (hasGoogle) 'google',
  ];
  String get openAiSummary => switch (openAi) {
    Connection.signedIn => 'ChatGPT account connected to this app.',
    Connection.missing =>
      'Install the Codex program from OpenAI to use ChatGPT here.',
    Connection.failed => 'Could not check your sign-in. Refresh to try again.',
    _ => 'Not signed in yet. Connect to use ChatGPT here.',
  };
}

/// Creator Agent's own engine.
///
/// It talks straight to the provider programs the creator already signed in to:
/// Google's `agy` and OpenAI's `codex`. There is no server, port or token. A
/// Google chat keeps one program open, so only its first reply pays the
/// program's start-up time; [warm] pays that before the creator types.
///
/// Models get no shell, file or network permissions of their own. Every tool
/// runs through the app's permission-checked tool host.
class CreatorEngine extends ChangeNotifier {
  CreatorEngine({
    required this.dataDir,
    this.backend = const AccountBackend(),
    this.turnSilenceLimit = const Duration(minutes: 4),
    this.turnLimit = const Duration(minutes: 20),
  });

  /// Set by the app. Without it, providers can only answer in text.
  ToolServer? tools;
  static const _toolServer = 'creator', _toolKey = 'CREATOR_TOOLS_KEY';

  final String dataDir;
  final AccountBackend backend;
  final Duration turnSilenceLimit;

  /// The longest one reply may take, however busy the provider looks.
  final Duration turnLimit;

  static const _stopped = 'The engine was stopped.';
  static const maxIdleChats = 3;
  static const idleLimit = Duration(minutes: 15);
  static const homeSession = 'agent:creator-manager:main';
  static const _frame = Duration(milliseconds: 60);

  final _events = StreamController<EngineChatEvent>.broadcast();
  Stream<EngineChatEvent> get chatEvents => _events.stream;

  EnginePhase phase = EnginePhase.stopped;
  String? lastError;
  bool _disposed = false;
  int _runCounter = 0;
  Timer? _reaper;
  StreamSubscription<Account>? _signIns;

  final Map<String, Future<_GoogleChat>> _google = {};
  final Map<String, _Turn> _turns = {};
  Map<String, Map<String, String>>? _saved;

  String get rootDir => '$dataDir${Platform.pathSeparator}engine';
  File get _sessionFile =>
      File('$rootDir${Platform.pathSeparator}sessions.json');
  late final records = ModelRecords(
    File('$rootDir${Platform.pathSeparator}models.json'),
  );
  File get logFile => File('$rootDir${Platform.pathSeparator}engine.log');

  bool get isReady => phase == EnginePhase.ready;

  void setPhase(EnginePhase next, [String? error]) {
    if (_disposed || (phase == next && lastError == error)) return;
    phase = next;
    lastError = error;
    notifyListeners();
  }

  /// Ready the moment a provider program is found.
  Future<void> start() async {
    final found = Account.values
        .where((a) => backend.locate(a) != null)
        .toList();
    if (found.isEmpty) {
      setPhase(
        EnginePhase.missing,
        'No AI program was found on this PC. Open Models to set up Google or ChatGPT.',
      );
      return;
    }
    log('Ready with ${found.map((a) => a.title).join(' and ')}.');
    _reaper ??= Timer.periodic(const Duration(minutes: 1), (_) => _closeIdle());
    _signIns ??= accountSignIns.stream.listen(
      (a) => unawaited(signInStarted(a)),
    );
    setPhase(EnginePhase.ready);
  }

  Future<void> stop() async {
    _reaper?.cancel();
    _reaper = null;
    for (final key in _turns.keys.toList()) {
      _fail(key, _stopped);
    }
    final open = _google.values.toList();
    _google.clear();
    await Future.wait(
      open.map((f) => f.then((c) => c.close(), onError: (_) {})),
    );
    setPhase(EnginePhase.stopped);
  }

  Future<AccountStatus> accounts() async {
    final results = await Future.wait([
      backend.identify(Account.codex),
      backend.identify(Account.google),
    ]);
    await accountSeen(Account.codex, results[0].$1, identity: results[0].$2);
    await accountSeen(Account.google, results[1].$1, identity: results[1].$2);
    return AccountStatus(openAi: results[0].$1, google: results[1].$1);
  }

  static const _accountsKey = '#accounts';

  /// A chat resumes with a provider only under the account and privacy
  /// settings it was started with. The app sets this from the creator's
  /// recall, learning and private-word settings and what was hidden or forgotten.
  String get privacyStamp => _privacy;
  String _privacy = '';
  set privacyStamp(String value) {
    if (value == _privacy) return;
    _privacy = value;
    unawaited(_closeIdleGoogle());
  }

  /// Names the signed-in account behind a model. It changes when the account does.
  String accountMark(String model) {
    final provider = providerFor(model);
    return provider == null
        ? ''
        : _sessions[_accountsKey]?[provider.name] ?? '0:?';
  }

  String _stamp(Account provider) =>
      '${_sessions[_accountsKey]?[provider.name] ?? '0:?'}|$_privacy';

  /// Records what a status check found. A sign-out, another account, or an
  /// account that can no longer be told apart ends every resume for that
  /// provider. A check that failed changes nothing.
  Future<void> accountSeen(
    Account provider,
    Connection state, {
    String? identity,
  }) async {
    if (state != Connection.signedIn && state != Connection.signedOut) return;
    final now = _sessions[_accountsKey]?[provider.name] ?? '0:?';
    final cut = now.indexOf(':');
    final generation = int.tryParse(now.substring(0, cut < 0 ? 0 : cut)) ?? 0,
        known = now.substring(cut + 1);
    final next = state == Connection.signedOut ? 'out' : identity ?? '?';
    if (next == known) return;
    // The first sighting of an address for a sign-in already in use is not a change.
    final same =
        known == '?' && generation == 0 && state == Connection.signedIn;
    _setAccount(provider, '${same ? generation : generation + 1}:$next');
    if (!same) await _accountChanged(provider);
  }

  /// A sign-in was started in the app, which can replace the account.
  Future<void> signInStarted(Account provider) async {
    final now = _sessions[_accountsKey]?[provider.name] ?? '0:?';
    final generation = int.tryParse(now.split(':').first) ?? 0;
    _setAccount(provider, '${generation + 1}:pending');
    await _accountChanged(provider);
  }

  void _setAccount(Account provider, String value) {
    (_sessions[_accountsKey] ??= {})[provider.name] = value;
    _saveSessions();
  }

  Future<void> _accountChanged(Account provider) async {
    log('${provider.owner} account changed. Chats start fresh with it.');
    for (final key in _sessions.keys.where((k) => k != _accountsKey).toList()) {
      _remember(key, provider, null);
    }
    if (provider == Account.google) await _closeIdleGoogle();
    // Tool keys handed to the old account's programs stop working.
    tools?.revokeAll(except: _turns.keys.toSet());
  }

  Future<void> _closeIdleGoogle() async {
    for (final key in _google.keys.toList()) {
      if (!_turns.containsKey(key)) await _closeGoogle(key);
    }
  }

  /// The provider's own id for this chat, only while the account and privacy
  /// settings are the ones it was saved under.
  String? _conversation(String sessionKey, Account provider) {
    final entry = _sessions[sessionKey];
    final found = entry?[provider.name];
    if (found == null) return null;
    if (entry!['${provider.name}.stamp'] == _stamp(provider)) return found;
    _remember(sessionKey, provider, null);
    return null;
  }

  /// Both providers' models from their own programs' lists.
  Future<List<EngineModel>> models(AccountStatus status) async => [
    if (status.hasOpenAi) ...await _openAiModels(),
    if (status.hasGoogle) ...await _googleModels(),
  ];

  Future<List<EngineModel>> _googleModels() async => [
    for (final (id, title) in await backend.googleCatalog())
      EngineModel(id: id, provider: 'google', label: title),
  ];

  Future<List<EngineModel>> _openAiModels() async {
    final out = <EngineModel>[
      const EngineModel(
        id: 'default',
        provider: 'openai',
        label: 'ChatGPT default',
        levels: ['low', 'medium', 'high'],
      ),
    ];
    // The app's own profile has no list until its first ChatGPT reply, so the
    // list ChatGPT's program keeps for this Windows account fills in.
    final home =
        Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        '';
    for (final dir in [
      backend.codexHome,
      if (home.isNotEmpty) '$home${Platform.pathSeparator}.codex',
    ]) {
      try {
        final file = File('$dir${Platform.pathSeparator}models_cache.json');
        final list = (jsonDecode(await file.readAsString()) as Map)['models'];
        for (final m in (list as List).whereType<Map>()) {
          final slug = m['slug']?.toString() ?? '';
          if (!RegExp(r'^[\w.-]{2,100}$').hasMatch(slug) ||
              m['visibility'] == 'hide')
            continue;
          final levels = [
            for (final l
                in (m['supported_reasoning_levels'] as List? ?? const [])
                    .whereType<Map>())
              if (_effort.hasMatch('${l['effort']}')) '${l['effort']}',
          ];
          final usual = m['default_reasoning_level']?.toString();
          out.add(
            EngineModel(
              id: slug,
              provider: 'openai',
              label: m['display_name']?.toString(),
              levels: levels,
              defaultLevel: levels.contains(usual) ? usual : null,
            ),
          );
        }
        if (out.length > 1) break;
      } catch (_) {
        // No list here. The default still works.
      }
    }
    return out;
  }

  static final _effort = RegExp(r'^[a-z]{2,12}$');

  bool _offersTools(String agentId) =>
      agentId != reviewerAgentId && tools?.address != null;

  static Account? providerFor(String model) => model.startsWith(googlePrefix)
      ? Account.google
      : model.isEmpty ||
            model.startsWith(openAiPrefix) ||
            model.startsWith('openai-codex/')
      ? Account.codex
      : null;

  Map<String, Map<String, String>> get _sessions {
    if (_saved != null) return _saved!;
    final out = <String, Map<String, String>>{};
    try {
      final raw = jsonDecode(_sessionFile.readAsStringSync()) as Map;
      raw.forEach((k, v) => out['$k'] = Map<String, String>.from(v as Map));
    } catch (_) {
      // First launch, or an unreadable file: chats start fresh with recent context.
    }
    return _saved = out;
  }

  void _remember(String sessionKey, Account provider, String? conversation) {
    final entry = _sessions[sessionKey] ??= {};
    final stamp = '${provider.name}.stamp';
    if (entry[provider.name] == conversation &&
        (conversation == null || entry[stamp] == _stamp(provider)))
      return;
    if (conversation == null) {
      entry
        ..remove(provider.name)
        ..remove(stamp);
    } else {
      if (!RegExp(r'^[\w-]{8,128}$').hasMatch(conversation)) return;
      entry[provider.name] = conversation;
      entry[stamp] = _stamp(provider);
    }
    _saveSessions();
  }

  void _saveSessions() {
    try {
      Directory(rootDir).createSync(recursive: true);
      final temp = File('${_sessionFile.path}.tmp')
        ..writeAsStringSync(jsonEncode(_sessions), flush: true);
      temp.renameSync(_sessionFile.path);
    } catch (e) {
      log('Could not save chat links: $e');
    }
  }

  /// Starts every chat fresh with its provider, so it cannot keep using
  /// something the creator removed. A copy may remain with the provider.
  Future<void> forgetConversations() async {
    for (final key in _sessions.keys.where((k) => k != _accountsKey).toList()) {
      for (final account in Account.values) {
        _remember(key, account, null);
      }
      if (!_turns.containsKey(key)) await _closeGoogle(key);
    }
  }

  Future<void> forgetConversation(String key) async {
    for (final account in Account.values) {
      _remember(key, account, null);
    }
    if (!_turns.containsKey(key)) await _closeGoogle(key);
  }

  /// Whether the provider still holds this chat, so context can stay short.
  bool remembers(String sessionKey, String model) {
    final provider = providerFor(model);
    return provider != null && _conversation(sessionKey, provider) != null;
  }

  /// Opens the Google program for a chat ahead of its next message.
  Future<void> warm({
    required String sessionKey,
    required String agentId,
    required String model,
  }) async {
    if (_disposed || !isReady || providerFor(model) != Account.google) return;
    if (backend.locate(Account.google) == null ||
        _turns.containsKey(sessionKey))
      return;
    try {
      await _googleChat(sessionKey, agentId, model);
    } catch (e) {
      log('Could not prepare chat: $e');
    }
  }

  Future<ChatSendAck> chatSend({
    required String sessionKey,
    required String agentId,
    required String message,
    required String model,
    String? effort,
  }) async {
    if (!isReady)
      throw EngineException(lastError ?? 'The engine is not running.');
    if (_turns.containsKey(sessionKey)) {
      throw const EngineException('This chat is already replying.');
    }
    final provider = providerFor(model);
    if (provider == null) {
      throw EngineException(
        '"$model" is not available. Choose a Google or ChatGPT model in Models.',
      );
    }
    if (backend.locate(provider) == null) {
      throw EngineException(
        '${provider.owner} is not set up on this PC. Open Models to set it up.',
      );
    }
    final turn = _Turn(
      'run-${++_runCounter}-${DateTime.now().millisecondsSinceEpoch}',
      sessionKey,
      model,
    );
    _turns[sessionKey] = turn;
    final prompt = remembers(sessionKey, model)
        ? message
        : '${roleBriefing(agentId)}\n\n$message';
    try {
      if (provider == Account.google) {
        final chat = await _googleChat(sessionKey, agentId, model);
        if (turn.done) return ChatSendAck(runId: turn.id, status: 'started');
        chat.usedAt = DateTime.now();
        chat.process.stdin.writeln(
          jsonEncode({
            'event': 'user',
            'message': {'content': prompt},
          }),
        );
        await chat.process.stdin.flush();
      } else {
        await _startCodexTurn(turn, agentId, model, prompt, effort);
      }
    } catch (e) {
      _finish(turn);
      if (provider == Account.google) unawaited(_closeGoogle(sessionKey));
      if (e is EngineException) rethrow;
      log('Send failed: $e');
      throw EngineException(
        'Could not start ${provider.owner}. Check it in Models, then retry.',
      );
    }
    _watch(turn);
    return ChatSendAck(runId: turn.id, status: 'started');
  }

  Future<void> chatAbort(String sessionKey) async {
    final turn = _turns[sessionKey];
    if (turn == null) return;
    _finish(turn);
    turn.process?.kill();
    await _closeGoogle(sessionKey);
  }

  // Google ------------------------------------------------------------------

  Future<_GoogleChat> _googleChat(
    String sessionKey,
    String agentId,
    String model,
  ) async {
    final open = _google[sessionKey];
    if (open != null) {
      final chat = await open;
      if (!chat.closed &&
          chat.model == model &&
          chat.stamp == _stamp(Account.google))
        return chat;
      await _closeGoogle(sessionKey);
    }
    final next = _openGoogle(sessionKey, agentId, model);
    _google[sessionKey] = next;
    try {
      return await next;
    } catch (_) {
      if (_google[sessionKey] == next) _google.remove(sessionKey);
      rethrow;
    }
  }

  /// Every permission is denied except the app's own tools, when offered.
  static List<String> googleArguments(
    String model, {
    String? conversation,
    bool tools = false,
  }) {
    final id = model.startsWith(googlePrefix)
        ? model.substring(googlePrefix.length)
        : model;
    if (!RegExp(r'^\w[\w.-]{1,99}$').hasMatch(id)) {
      throw const EngineException(
        'That Google model name is not valid. Choose one in Models.',
      );
    }
    final denied = [
      'command',
      'unsandboxed',
      'read_file',
      'write_file',
      'read_url',
      'execute_url',
      if (!tools) 'mcp',
    ];
    return [
      '--mode',
      'plan',
      '--disable-slash-commands',
      '--settings',
      jsonEncode({
        'permissions': {
          if (tools) 'allow': ['mcp($_toolServer/*)'],
          'deny': [for (final d in denied) '$d(*)'],
        },
      }),
      '--input-format',
      'stream-json',
      '--output-format',
      'stream-json',
      '--model',
      id,
      if (conversation != null) ...['--conversation', conversation],
    ];
  }

  Future<_GoogleChat> _openGoogle(
    String sessionKey,
    String agentId,
    String model,
  ) async {
    final conversation = _conversation(sessionKey, Account.google);
    final watch = Stopwatch()..start();
    final directory = _workDir(sessionKey);
    _writeGoogleTools(directory, sessionKey, agentId);
    final process = await backend.start(
      Account.google,
      googleArguments(
        model,
        conversation: conversation,
        tools: _offersTools(agentId),
      ),
      directory: directory,
    );
    final chat = _GoogleChat(process, model, _stamp(Account.google));
    chat.job.attach(process);
    process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) {
          final item = _json(line);
          if (item == null) return;
          if (item['event'] == 'init') {
            log(
              'Google chat open in ${watch.elapsedMilliseconds} ms (${agentId}).',
            );
          }
          _onGoogle(sessionKey, chat, item);
        });
    process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen((
      s,
    ) {
      if (chat.errors.length < 2000) chat.errors.write(s);
    });
    // A write to a program that just exited must not surface as an app error.
    unawaited(process.stdin.done.catchError((_) {}));
    unawaited(
      process.exitCode.then((code) => _onGoogleExit(sessionKey, chat, code)),
    );
    _closeIdle();
    return chat;
  }

  /// The program reads its tool servers from this folder. The key changes each
  /// time and stops working when the chat closes.
  void _writeGoogleTools(String directory, String sessionKey, String agentId) {
    final file = File(
      [directory, '.agents', 'mcp_config.json'].join(Platform.pathSeparator),
    );
    final server = tools, address = server?.address;
    if (server == null || address == null || !_offersTools(agentId)) {
      if (file.existsSync()) file.deleteSync();
      return;
    }
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      jsonEncode({
        'mcpServers': {
          _toolServer: {
            'serverUrl': '$address',
            'headers': {
              'Authorization': 'Bearer ${server.open(sessionKey, agentId)}',
            },
            'timeoutSeconds': 240,
            'tools': {
              for (final t in roleToolAllowlist[agentId] ?? const <String>[])
                t: {'eager': true},
            },
          },
        },
      }),
      flush: true,
    );
  }

  void _onGoogle(
    String sessionKey,
    _GoogleChat chat,
    Map<String, dynamic> item,
  ) {
    final result = item['result'] is Map ? item['result'] as Map : null;
    final conversation =
        (item['conversation_id'] ?? result?['conversation_id'])?.toString() ??
        '';
    final turn = _turns[sessionKey];
    if (chat.closed || turn == null) return;
    _watch(turn);
    if (item['event'] == 'step_update') {
      final step = item['step_update'];
      if (step is! Map || step['text_delta'] is! String) return;
      turn.add(step['step_index'], step['text_delta'] as String);
      _show(turn);
      return;
    }
    if (item['event'] != 'result') return;
    final failed = RegExp(
      'error|fail|cancel',
      caseSensitive: false,
    ).hasMatch(result?['status']?.toString() ?? '');
    if (failed) {
      _fail(sessionKey, result?['error']?.toString() ?? '');
      return;
    }
    if (conversation.isNotEmpty)
      _remember(sessionKey, Account.google, conversation);
    chat.usedAt = DateTime.now();
    final text = result?['response']?.toString().trim() ?? '';
    _complete(turn, text.isEmpty ? turn.text.trim() : text);
  }

  void _onGoogleExit(String sessionKey, _GoogleChat chat, int code) {
    final expected = chat.closed;
    chat.release();
    final open = _google[sessionKey];
    if (open != null) {
      unawaited(
        open.then((c) {
          if (identical(c, chat) && _google[sessionKey] == open)
            _google.remove(sessionKey);
        }, onError: (_) {}),
      );
    }
    if (expected) return;
    final why = chat.errors.toString().trim();
    log('Google program closed (code $code). ${clip(why, 220)}');
    if (_turns.containsKey(sessionKey)) {
      _fail(sessionKey, why);
    } else if (_lostConversation(why)) {
      _remember(sessionKey, Account.google, null);
    }
  }

  Future<void> _closeGoogle(String sessionKey) async {
    final open = _google.remove(sessionKey);
    if (open == null) return;
    tools?.close(sessionKey);
    try {
      await (await open).close();
    } catch (_) {}
  }

  void _closeIdle() {
    unawaited(() async {
      final idle = <(String, _GoogleChat)>[];
      for (final e in _google.entries.toList()) {
        if (_turns.containsKey(e.key)) continue;
        try {
          idle.add((e.key, await e.value));
        } catch (_) {}
      }
      idle.sort((a, b) => b.$2.usedAt.compareTo(a.$2.usedAt));
      final now = DateTime.now();
      for (var i = 0; i < idle.length; i++) {
        final (key, chat) = idle[i];
        if (key == homeSession || _turns.containsKey(key)) continue;
        if (i >= maxIdleChats || now.difference(chat.usedAt) > idleLimit)
          await _closeGoogle(key);
      }
    }());
  }

  // ChatGPT -----------------------------------------------------------------

  static List<String> codexArguments(
    String model,
    String directory, {
    String? conversation,
    String? effort,
    Uri? toolAddress,
    List<String> toolNames = const [],
  }) {
    final id = model.contains('/') ? model.split('/').last : model;
    if (id.isNotEmpty && !RegExp(r'^\w[\w.-]{1,99}$').hasMatch(id)) {
      throw const EngineException(
        'That ChatGPT model name is not valid. Choose one in Models.',
      );
    }
    return [
      'exec',
      '--json',
      '--color',
      'never',
      '--skip-git-repo-check',
      '-s',
      'read-only',
      for (final f in [
        'shell_tool',
        'apps',
        'plugins',
        'browser_use',
        'computer_use',
      ]) ...['--disable', f],
      '-C',
      directory,
      if (id.isNotEmpty && id != 'default') ...['-m', id],
      if (effort != null && effort != 'auto' && _effort.hasMatch(effort)) ...[
        '-c',
        'model_reasoning_effort="$effort"',
      ],
      if (toolAddress != null) ...[
        '-c',
        'mcp_servers.$_toolServer.url="$toolAddress"',
        '-c',
        'mcp_servers.$_toolServer.bearer_token_env_var="$_toolKey"',
        '-c',
        'mcp_servers.$_toolServer.enabled_tools=${jsonEncode(toolNames)}',
        '-c',
        'mcp_servers.$_toolServer.tool_timeout_sec=240',
        '-c',
        'mcp_servers.$_toolServer.default_tools_approval_mode="approve"',
      ],
      if (conversation != null) ...['resume', conversation],
      '-',
    ];
  }

  Future<void> _startCodexTurn(
    _Turn turn,
    String agentId,
    String model,
    String prompt,
    String? effort,
  ) async {
    final directory = _workDir(turn.sessionKey);
    final toolAddress = _offersTools(agentId) ? tools?.address : null;
    // An open Google program holds this chat's earlier key, which opening replaces.
    if (toolAddress != null) await _closeGoogle(turn.sessionKey);
    final key = toolAddress == null
        ? null
        : tools!.open(turn.sessionKey, agentId);
    final process = await backend.start(
      Account.codex,
      codexArguments(
        model,
        directory,
        conversation: _conversation(turn.sessionKey, Account.codex),
        effort: effort,
        toolAddress: toolAddress,
        toolNames: roleToolAllowlist[agentId] ?? const [],
      ),
      directory: directory,
      extra: {_toolKey: ?key},
    );
    final job = WindowsJob()..attach(process);
    turn.process = process;
    if (turn.done) {
      process.kill();
      return;
    }
    String? failure;
    final errors = StringBuffer();
    final output = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((line) {
          final item = _json(line);
          if (item == null || turn.done) return;
          _watch(turn);
          switch (item['type']) {
            case 'thread.started':
              _remember(
                turn.sessionKey,
                Account.codex,
                item['thread_id']?.toString(),
              );
            case 'item.updated' || 'item.completed':
              final part = item['item'];
              if (part is Map &&
                  part['type'] == 'agent_message' &&
                  part['text'] is String) {
                turn.text = part['text'] as String;
                _show(turn);
              }
            case 'turn.failed':
              failure =
                  (item['error'] is Map
                          ? item['error']['message']
                          : item['error'])
                      ?.toString();
            case 'error':
              failure = item['message']?.toString();
            case 'turn.completed':
              failure = null;
          }
        });
    final problems = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .forEach((s) {
          if (errors.length < 2000) errors.write(s);
        });
    unawaited(process.stdin.done.catchError((_) {}));
    unawaited(() async {
      final code = await process.exitCode;
      await Future.wait([output, problems]).catchError((_) => const <void>[]);
      job.close();
      // Another provider may have reopened this chat with its own key.
      if (_turns[turn.sessionKey] == turn ||
          !_turns.containsKey(turn.sessionKey)) {
        if (!_google.containsKey(turn.sessionKey))
          tools?.close(turn.sessionKey);
      }
      if (turn.done) return;
      if (code == 0 && failure == null && turn.text.trim().isNotEmpty) {
        _complete(turn, turn.text.trim());
      } else {
        _fail(turn.sessionKey, failure ?? errors.toString());
      }
    }());
    process.stdin.write(prompt);
    await process.stdin.close();
  }

  // Turns -------------------------------------------------------------------

  void _watch(_Turn turn) {
    turn.silence?.cancel();
    if (turn.done) return;
    final left = turnLimit - turn.age.elapsed;
    turn.silence = Timer(left < turnSilenceLimit ? left : turnSilenceLimit, () {
      _fail(turn.sessionKey, 'timed out');
      turn.process?.kill();
      unawaited(_closeGoogle(turn.sessionKey));
    });
  }

  /// Sends growing text at most once per [_frame], so a fast reply cannot make
  /// the chat rebuild for every few characters.
  void _show(_Turn turn) {
    if (turn.done || turn.pending != null) return;
    turn.pending = Timer(_frame, () {
      turn.pending = null;
      if (turn.done) return;
      _emit(turn, 'delta', delta: turn.text);
    });
  }

  void _complete(_Turn turn, String text) {
    if (turn.done) return;
    _finish(turn);
    records.replied(turn.model);
    _emit(turn, 'final', message: text);
  }

  void _fail(String sessionKey, String raw) {
    final turn = _turns[sessionKey];
    if (turn == null || turn.done) return;
    if (_lostConversation(raw)) {
      for (final account in Account.values) {
        _remember(sessionKey, account, null);
      }
    }
    if (raw.trim().isNotEmpty) log('Reply failed: ${clip(raw.trim(), 300)}');
    _finish(turn);
    // A lost chat or the app closing says nothing about the model.
    if (!_lostConversation(raw) && raw != _stopped)
      records.failed(turn.model, _problem(raw));
    _emit(turn, 'error', error: friendlyError(raw));
  }

  void _finish(_Turn turn) {
    turn.done = true;
    turn.silence?.cancel();
    turn.pending?.cancel();
    if (_turns[turn.sessionKey] == turn) _turns.remove(turn.sessionKey);
  }

  void _emit(
    _Turn turn,
    String state, {
    String? delta,
    String? message,
    String? error,
  }) {
    if (_disposed) return;
    _events.add(
      EngineChatEvent(
        runId: turn.id,
        sessionKey: turn.sessionKey,
        seq: ++turn.seq,
        state: state,
        deltaText: delta,
        replace: delta != null,
        messageText: message,
        errorMessage: error,
      ),
    );
  }

  static bool _lostConversation(String raw) => RegExp(
    r'(?:conversation|session|thread|rollout)[^\n]{0,80}(?:not found|does not exist|no longer|invalid)|no (?:such )?(?:conversation|session|rollout)',
    caseSensitive: false,
  ).hasMatch(raw);

  /// Notes that the model in this chat completed one of the app's tools.
  void toolWorked(String sessionKey) {
    final turn = _turns[sessionKey];
    if (turn != null) records.usedTool(turn.model);
  }

  static ModelProof _problem(String raw) => switch (friendlyError(raw)) {
    _signedOut => ModelProof.signedOut,
    _limited => ModelProof.limited,
    _notOnPlan => ModelProof.unavailable,
    _ => ModelProof.failing,
  };

  static const _signedOut =
      'Your AI account is signed out. Open Models and sign in again.';
  static const _limited =
      'Your plan limit is used up for now. Try again later or choose another model in Models.';
  static const _notOnPlan =
      'That model is not available on your plan. Choose another one in Models.';

  static String friendlyError(String raw) {
    bool has(String pattern) =>
        RegExp(pattern, caseSensitive: false).hasMatch(raw);
    if (_lostConversation(raw)) {
      return 'This chat could not be reopened with your AI. Press retry and it continues from your recent messages.';
    }
    if (has(
      r'not (?:logged|signed) in|unauthori[sz]ed|\b401\b|sign.?in required|login required',
    )) {
      return _signedOut;
    }
    if (has(r'quota|rate.?limit|usage limit|resource.?exhausted|\b429\b')) {
      return _limited;
    }
    if (has(
      r'invalid model|unknown model|model[^\n]{0,60}(?:not found|not supported|not available)',
    )) {
      return _notOnPlan;
    }
    if (has(r'timed out|timeout'))
      return 'The AI stopped responding. Press retry.';
    if (has(r'network|connection|dns|offline|unreachable|ENOTFOUND')) {
      return 'Could not reach your AI provider. Check your internet and retry.';
    }
    return 'The reply did not finish. Press retry, or check your sign-in in Models.';
  }

  /// A private folder per chat, so a provider never reads the creator's own
  /// files or another chat's tool key.
  String _workDir(String sessionKey) {
    final dir = Directory(
      [rootDir, 'work', contentHash(sessionKey)].join(Platform.pathSeparator),
    )..createSync(recursive: true);
    return dir.path;
  }

  static Map<String, dynamic>? _json(String line) {
    if (!line.startsWith('{')) return null;
    try {
      return jsonDecode(line) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // Logs --------------------------------------------------------------------

  void log(String line) {
    try {
      Directory(rootDir).createSync(recursive: true);
      if (logFile.existsSync() && logFile.lengthSync() > 512 * 1024)
        logFile.deleteSync();
      logFile.writeAsStringSync(
        '${DateTime.now().toIso8601String()} ${SecretVault.redact(line).trim()}\n',
        mode: FileMode.append,
      );
    } catch (_) {}
  }

  String readLogs() {
    try {
      if (!logFile.existsSync()) return 'No engine logs yet.';
      final text = logFile.readAsStringSync();
      return SecretVault.redact(
        text.length <= 12000 ? text : text.substring(text.length - 12000),
      );
    } catch (e) {
      return SecretVault.redact('Could not read engine logs: $e');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _signIns?.cancel();
    _reaper?.cancel();
    for (final turn in _turns.values.toList()) {
      _finish(turn);
      turn.process?.kill();
    }
    for (final open in _google.values) {
      unawaited(open.then((c) => c.close(), onError: (_) {}));
    }
    _google.clear();
    backend.cancelPending();
    unawaited(_events.close());
    super.dispose();
  }
}

class _GoogleChat {
  _GoogleChat(this.process, this.model, this.stamp);

  final Process process;
  final String model;

  /// The account and privacy settings this program was started under.
  final String stamp;
  final job = WindowsJob();
  final errors = StringBuffer();
  DateTime usedAt = DateTime.now();
  bool closed = false;

  Future<void> close() async {
    if (closed) return;
    closed = true;
    process.kill();
    job.close();
    // The next launch resumes the same conversation, so let this one end first.
    await process.exitCode.timeout(
      const Duration(seconds: 3),
      onTimeout: () => -1,
    );
  }

  void release() {
    closed = true;
    job.close();
  }
}

class _Turn {
  _Turn(this.id, this.sessionKey, this.model);

  final String id;
  final String sessionKey;
  final String model;
  final age = Stopwatch()..start();
  Process? process;
  Timer? silence;
  Timer? pending;
  Object? step;
  String text = '';
  int seq = 0;
  bool done = false;

  /// Each answer step restarts the visible text; only the last one is the reply.
  void add(Object? index, String delta) {
    if (step != index) {
      step = index;
      text = '';
    }
    text += delta;
  }
}
