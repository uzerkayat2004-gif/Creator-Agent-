import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'accounts.dart';
import 'capability_policy.dart';
import 'engine_events.dart';
import 'role_capabilities.dart';
import '../data/secret_vault.dart';
import '../platform/windows_job.dart';
import 'model_record.dart';
import 'provider_sessions.dart';
import '../tools/tool_server.dart';
import '../data/workspace.dart' show clip, contentHash;

export 'engine_events.dart';

const openAiPrefix = 'openai/';
const openAiDefaultModel = '${openAiPrefix}default';

/// Launch configuration for full Antigravity CLI Studio execution inside a
/// single project workspace. Leaving this null keeps Creator Agent's locked
/// `--mode plan` posture (Main Chat, researcher, reviewer, dashboard, automated,
/// and restricted turns).
class StudioLaunchConfig {
  const StudioLaunchConfig({
    required this.workspaceDir,
    this.sandbox = false,
    this.allowMcp = true,
    this.allowCreatorTools = true,
    this.extraEnvPaths = const [],
  });

  final String workspaceDir;
  final bool sandbox;
  final bool allowMcp;
  final bool allowCreatorTools;
  final List<String> extraEnvPaths;

  /// Deterministic binding stamp covering mode, workspace, sandbox, and MCP
  /// flags so locked and Studio conversations never cross-resume.
  String get stamp {
    var norm = workspaceDir.replaceAll('\\', '/');
    while (norm.length > 1 && norm.endsWith('/')) {
      norm = norm.substring(0, norm.length - 1);
    }
    if (Platform.isWindows) norm = norm.toLowerCase();
    return [
      'studio',
      contentHash(norm),
      sandbox ? 'sb1' : 'sb0',
      allowMcp ? 'mcp1' : 'mcp0',
      allowCreatorTools ? 'ca1' : 'ca0',
    ].join('|');
  }
}

class AccountStatus {
  const AccountStatus({required this.openAi, required this.google});

  final Connection openAi;
  final Connection google;

  bool get hasOpenAi => openAi == Connection.signedIn;
  bool get hasGoogle => google == Connection.signedIn;
  List<String> get providers => [if (hasOpenAi) 'openai', if (hasGoogle) 'google'];
  String get openAiSummary => switch (openAi) {
    Connection.signedIn => 'ChatGPT account connected to this app.',
    Connection.missing => 'Install the Codex program from OpenAI to use ChatGPT here.',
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
  /// Aligns provider MCP tool timeouts and silence watchdog with long local
  /// video renders (e.g. `ca_render_hyperframes` ≈14 min, `ca_assemble_timeline` ≈10 min)
  /// while remaining inside [turnLimit] (20 min).
  static const mcpToolTimeoutSeconds = 900;

  /// Studio mode (`agy.exe` building full custom animations, audio mastering,
  /// and renders) gets a longer wall-clock ceiling while keeping the 15 min
  /// silence watchdog so truly hung turns still abort.
  static const studioPrintTimeoutSeconds = 2700;

  CreatorEngine({
    required this.dataDir,
    this.backend = const AccountBackend(),
    this.turnSilenceLimit = const Duration(seconds: mcpToolTimeoutSeconds),
    this.turnLimit = const Duration(minutes: 20),
    this.studioTurnLimit = const Duration(minutes: 45),
  });

  /// Set by the app. Without it, providers can only answer in text.
  ToolServer? tools;
  static const _toolServer = 'creator', _toolKey = 'CREATOR_TOOLS_KEY';

  /// Marker appended to ephemeral status Q&A tool-server keys so they never
  /// overwrite or revoke a warm Studio session's MCP token.
  static const qaKeyMarker = '#qa-';
  static bool isQaSessionKey(String sessionKey) => sessionKey.contains(qaKeyMarker);
  static String baseSessionKey(String sessionKey) {
    final idx = sessionKey.indexOf(qaKeyMarker);
    return idx >= 0 ? sessionKey.substring(0, idx) : sessionKey;
  }

  final String dataDir;
  final AccountBackend backend;
  final Duration turnSilenceLimit;

  /// The longest one reply may take, however busy the provider looks.
  final Duration turnLimit;

  /// The longest one Studio project reply may take before timing out.
  final Duration studioTurnLimit;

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
  final Map<String, ({String directory, bool isStudio})> _googleDirs = {};
  final Map<String, _Turn> _turns = {};

  /// Which provider's program holds each chat's tool key.
  final Map<Account, Set<String>> _keys = {for (final a in Account.values) a: {}};
  final Map<Account, ModelListing> _listed = {};
  final Map<String, int> _cuts = {};
  int _cutAll = 0;
  Map<String, Map<String, String>>? _saved;

  String get rootDir => '$dataDir${Platform.pathSeparator}engine';
  File get _sessionFile => File('$rootDir${Platform.pathSeparator}sessions.json');
  late final records = ModelRecords(File('$rootDir${Platform.pathSeparator}models.json'));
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
    final found = Account.values.where((a) => backend.locate(a) != null).toList();
    if (found.isEmpty) {
      setPhase(
        EnginePhase.missing,
        'No AI program was found on this PC. Open Models to set up Google or ChatGPT.',
      );
      return;
    }
    log('Ready with ${found.map((a) => a.title).join(' and ')}.');
    _reaper ??= Timer.periodic(const Duration(minutes: 1), (_) => _closeIdle());
    _signIns ??= accountSignIns.stream.listen((a) => unawaited(signInStarted(a)));
    setPhase(EnginePhase.ready);
  }

  Future<void> stop() async {
    _reaper?.cancel();
    _reaper = null;
    for (final key in _turns.keys.toList()) {
      _fail(key, _stopped);
    }
    final openEntries = _google.entries.toList();
    final dirEntries = Map<String, ({String directory, bool isStudio})>.of(_googleDirs);
    _google.clear();
    _googleDirs.clear();
    for (final key in _keys[Account.google]!.toList()) {
      tools?.close(key);
    }
    _keys[Account.google]!.clear();
    await Future.wait(
      openEntries.map((entry) async {
        _GoogleChat? chat;
        try {
          chat = await entry.value;
          await chat.close();
        } catch (_) {}
        final info = dirEntries[entry.key];
        if (chat != null) {
          _removeGoogleTools(chat.cwd, isStudio: chat.isStudioWorkspace);
        } else if (info != null) {
          _removeGoogleTools(info.directory, isStudio: info.isStudio);
        }
      }),
    );
    setPhase(EnginePhase.stopped);
  }

  Future<AccountStatus> accounts() async {
    if (phase == EnginePhase.missing) await start();
    final results = await Future.wait([
      backend.identify(Account.codex),
      backend.identify(Account.google),
    ]);
    await accountSeen(Account.codex, results[0].$1, identity: results[0].$2);
    await accountSeen(Account.google, results[1].$1, identity: results[1].$2);
    return AccountStatus(openAi: results[0].$1, google: results[1].$1);
  }

  static const _accountsKey = '#accounts';
  static const _boundBy = ['account', 'privacy', 'owner', 'role', 'model'];
  static const _accountMoved =
      'Your AI account changed while this reply was running, so it was stopped. Press retry to continue with the account that is signed in now.';

  /// Who this app runs for on this PC: a fingerprint of the Windows user, never
  /// the name. A chat saved under another owner does not resume.
  String owner = contentHash(Platform.environment['USERNAME'] ?? Platform.environment['USER'] ?? '').substring(0, 12);

  /// A chat resumes with a provider only under the account and privacy
  /// settings it was started with. The app sets this from the creator's
  /// recall, learning and private-word settings and what was hidden or forgotten.
  String get privacyStamp => _privacy;
  String _privacy = '';
  set privacyStamp(String value) {
    if (value == _privacy) return;
    _privacy = value;
    final ended = <String>{};
    for (final key in _chatKeys) {
      for (final provider in Account.values) {
        final entry = _sessions[key]!;
        if (entry.containsKey(provider.name) && entry['${provider.name}.privacy'] != value) {
          _drop(key, provider, save: false);
          ended.add(key);
        }
      }
    }
    if (ended.isNotEmpty) {
      log('Privacy settings changed. ${ended.length} chat(s) start fresh with their AI.');
      _saveSessions();
    }
    unawaited(_closeIdleGoogle().then((_) => ended.forEach(_clearScratch)));
  }

  Iterable<String> get _chatKeys => _sessions.keys.where((k) => k != _accountsKey).toList();

  String _account(Account provider) => _sessions[_accountsKey]?[provider.name] ?? '0:?';

  /// Everything a saved chat must still match to resume.
  Map<String, String> _binding(Account provider, String agentId, String model) => {
    'account': _account(provider),
    'privacy': _privacy,
    'owner': owner,
    'role': agentId,
    'model': modelFamily(model),
  };

  String _bound(Account provider, String agentId, String model) =>
      [for (final f in _boundBy) _binding(provider, agentId, model)[f]].join('|');

  int _cut(String sessionKey) => (_cuts[sessionKey] ?? 0) + _cutAll;

  /// False once the account, privacy settings, owner, or durable capability
  /// boundary changed, or the chat was forgotten, after this reply started.
  /// Such a reply saves nothing to resume.
  bool _live(_Turn turn) {
    final current = _capabilityGrant(turn.sessionKey, turn.agentId);
    final grantOk = turn.grant?.scoped == true
        ? (current?.scoped == true &&
              current!.conversationStamp == turn.grant!.conversationStamp)
        : (current?.scoped != true);
    return turn.bound == _bound(turn.provider, turn.agentId, turn.model) &&
        turn.cut == _cut(turn.sessionKey) &&
        grantOk;
  }

  /// Names the signed-in account behind a model. It changes when the account does.
  String accountMark(String model) {
    final provider = providerFor(model);
    return provider == null ? '' : _account(provider);
  }

  /// Records what a status check found. A sign-out, another account, or an
  /// account that can no longer be told apart ends every resume for that
  /// provider. A check that failed changes nothing.
  Future<void> accountSeen(Account provider, Connection state, {String? identity}) async {
    if (state != Connection.signedIn && state != Connection.signedOut) return;
    final now = _account(provider);
    final cut = now.indexOf(':');
    final generation = int.tryParse(now.substring(0, cut < 0 ? 0 : cut)) ?? 0, known = now.substring(cut + 1);
    final next = state == Connection.signedOut ? 'out' : identity ?? '?';
    if (next == known) return;
    // The first sighting of an address for a sign-in already in use is not a change.
    final same = known == '?' && generation == 0 && state == Connection.signedIn;
    _setAccount(provider, '${same ? generation : generation + 1}:$next');
    if (same) {
      // Chats saved before the address was known belong to this same sign-in.
      for (final key in _chatKeys) {
        final entry = _sessions[key]!;
        if (entry['${provider.name}.account'] == now) entry['${provider.name}.account'] = _account(provider);
      }
      for (final turn in _turns.values) {
        if (turn.provider == provider && turn.bound == _boundWith(turn, now)) turn.bound = _boundWith(turn, null);
      }
      for (final open in _google.values.toList()) {
        final chat = await open.then<_GoogleChat?>((c) => c, onError: (_) => null);
        if (chat != null && provider == Account.google) chat.stamp = chat.stamp.replaceFirst('$now|', '${_account(provider)}|');
      }
      _saveSessions();
      return;
    }
    await _accountChanged(provider);
  }

  String _boundWith(_Turn turn, String? account) {
    final b = _binding(turn.provider, turn.agentId, turn.model);
    if (account != null) b['account'] = account;
    return [for (final f in _boundBy) b[f]].join('|');
  }

  /// A sign-in was started in the app, which can replace the account.
  Future<void> signInStarted(Account provider) async {
    final generation = int.tryParse(_account(provider).split(':').first) ?? 0;
    _setAccount(provider, '${generation + 1}:pending');
    await _accountChanged(provider);
  }

  void _setAccount(Account provider, String value) {
    (_sessions[_accountsKey] ??= {})[provider.name] = value;
    _saveSessions();
  }

  /// Ends everything the earlier account could still be used through: replies
  /// in progress, open programs, saved chat links, tool keys, the model list,
  /// what its models proved, and each chat's scratch folder. The other
  /// provider keeps all of its own. Chat history in the app is not touched.
  Future<void> _accountChanged(Account provider) async {
    log('${provider.owner} account changed. Chats start fresh with it.');
    _listed.remove(provider);
    records.forget((model) => providerFor(model) == provider);
    if (provider == Account.codex) {
      // The list in the app's own profile was read under the earlier account.
      try {
        final list = File('${backend.codexHome}${Platform.pathSeparator}models_cache.json');
        if (list.existsSync()) list.deleteSync();
      } on FileSystemException {
        // In use. ChatGPT's program rewrites it at the next reply.
      }
    }
    final touched = <String>{..._keys[provider]!};
    for (final turn in _turns.values.toList()) {
      if (turn.provider != provider) continue;
      touched.add(turn.sessionKey);
      _finish(turn);
      turn.process?.kill();
      _emit(turn, 'error', error: _accountMoved);
    }
    for (final key in _chatKeys) {
      if (_drop(key, provider, save: false)) touched.add(key);
    }
    _saveSessions();
    if (provider == Account.google) {
      for (final key in _google.keys.toList()) {
        touched.add(key);
        await _closeGoogle(key);
      }
    }
    // Tool keys handed to the old account's programs stop working.
    for (final key in _keys[provider]!.toList()) {
      tools?.close(key);
    }
    _keys[provider]!.clear();
    touched.forEach(_clearScratch);
  }

  Future<void> _closeIdleGoogle() async {
    for (final key in _google.keys.toList()) {
      if (!_turns.containsKey(key)) await _closeGoogle(key);
    }
  }

  /// The provider's own id for this chat, only while the hard security
  /// boundaries (owner, role, account, model family, privacy settings, and
  /// durable capability boundary) match. A temporary Studio vs locked mode
  /// mismatch returns null WITHOUT dropping the saved Studio conversation.
  String? _conversation(
    String sessionKey,
    Account provider,
    String agentId,
    String model, {
    StudioLaunchConfig? studioConfig,
  }) {
    final entry = _sessions[sessionKey];
    final found = entry?[provider.name];
    if (found == null) return null;
    final want = _binding(provider, agentId, model);
    final grant = _capabilityGrant(sessionKey, agentId);
    final studioStamp = provider == Account.google ? studioConfig?.stamp : null;
    final savedCapability = entry!['${provider.name}.capability'];
    final capabilityMatches = grant?.scoped == true
        ? grant!.matchesConversationStamp(savedCapability)
        : savedCapability == null;
    final off = [
      for (final f in _boundBy)
        if (entry['${provider.name}.$f'] != want[f]) f,
      if (!roleFitsSession(sessionKey, agentId)) 'thread',
      if (!capabilityMatches) 'capability',
      if (!_conversationId.hasMatch(found)) 'id',
    ];
    if (off.isNotEmpty) {
      log('A chat starts fresh with ${provider.owner}: ${off.join(', ')} no longer match.');
      _drop(sessionKey, provider);
      return null;
    }
    if (entry['${provider.name}.studio'] != studioStamp) {
      log(
        'A chat runs a fresh ${provider.owner} turn without dropping the saved conversation: '
        'studio mode differs.',
      );
      return null;
    }
    return found;
  }

  static final _conversationId = RegExp(r'^[\w-]{8,128}$');

  /// Both providers' models from their own programs' lists.
  /// The list is kept with the account it was read under, so a model is
  /// checked against what this account offers now, not an earlier one.
  Future<List<EngineModel>> models(AccountStatus status) async {
    final out = <EngineModel>[];
    for (final (provider, has) in [(Account.codex, status.hasOpenAi), (Account.google, status.hasGoogle)]) {
      final account = _account(provider);
      if (!has) {
        _listed.remove(provider);
        continue;
      }
      final found = provider == Account.codex ? await _openAiModels() : await _googleModels();
      if (account == _account(provider)) {
        _listed[provider] = ModelListing(account, {
          for (final m in found)
            if (m.confirmed) m.id: m.levels,
        });
      }
      out.addAll(found);
    }
    return out;
  }

  /// Called when the signed-in account's own model list may now exist, so the
  /// list on screen can be read again.
  void Function()? modelListDue;

  ModelListing? _listing(Account provider) {
    final list = _listed[provider];
    // "ChatGPT default" alone is a placeholder, not a list from the account.
    final real = list != null && list.account == _account(provider) && list.levels.keys.any((id) => id != 'default');
    return real ? list : null;
  }

  /// Whether the signed-in account's current list has [model]. Null when no
  /// list was read for this account yet.
  bool? lists(String model) {
    final provider = providerFor(model);
    final list = provider == null ? null : _listing(provider);
    if (list == null) return null;
    final id = modelId(model);
    return id.isEmpty || id == 'default' || list.levels.containsKey(id);
  }

  /// The thinking level a reply will really run at. A model missing from the
  /// account's current list is refused: no other model is used in its place.
  String _usable(Account provider, String model, String? effort) {
    if (lists(model) == false) {
      throw EngineException(
        '"${modelId(model)}" is not in your ${provider.owner} account\'s current model list. Choose a model in Models.',
      );
    }
    return usedEffort(
      provider == Account.google,
      model,
      effort,
      _listing(provider)?.levels[modelId(model).isEmpty ? 'default' : modelId(model)],
    );
  }

  Future<List<EngineModel>> _googleModels() async => [
    for (final (id, title) in await backend.googleCatalog()) EngineModel(id: id, provider: 'google', label: title),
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
    // The app's own profile has no list until its first ChatGPT reply. Until
    // then the list ChatGPT's program keeps for this PC is shown so a model can
    // be chosen. It may belong to another account, so those entries are marked
    // unconfirmed and are never used to check a model or to resume a chat.
    final shared = backend.sharedCodexHome;
    for (final dir in [backend.codexHome, if (shared.isNotEmpty && shared != backend.codexHome) shared]) {
      try {
        final file = File('$dir${Platform.pathSeparator}models_cache.json');
        final list = (jsonDecode(await file.readAsString()) as Map)['models'];
        for (final m in (list as List).whereType<Map>()) {
          final slug = m['slug']?.toString() ?? '';
          if (!RegExp(r'^[\w.-]{2,100}$').hasMatch(slug) || m['visibility'] == 'hide') continue;
          final levels = [
            for (final l in (m['supported_reasoning_levels'] as List? ?? const []).whereType<Map>())
              if (_effort.hasMatch('${l['effort']}')) '${l['effort']}',
          ];
          final usual = m['default_reasoning_level']?.toString();
          out.add(EngineModel(
            id: slug,
            provider: 'openai',
            label: m['display_name']?.toString(),
            levels: levels,
            defaultLevel: levels.contains(usual) ? usual : null,
            confirmed: dir == backend.codexHome,
          ));
        }
        if (out.length > 1) break;
      } catch (_) {
        // No list here. The default still works.
      }
    }
    return out;
  }

  static final _effort = RegExp(r'^[a-z]{2,12}$');

  CapabilityGrant? _capabilityGrant(String sessionKey, String roleId) =>
      tools?.currentGrant(sessionKey, roleId);

  bool _offersTools(CapabilityGrant? grant) => grant != null && grant.tools.isNotEmpty && tools?.address != null;

  static Account? providerFor(String model) => model.startsWith(googlePrefix)
      ? Account.google
      : model.isEmpty || model.startsWith(openAiPrefix) || model.startsWith('openai-codex/')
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

  /// Saves the provider's id for a chat, with what it must match to resume.
  /// A non-persistent turn, or a reply that started before a boundary change,
  /// saves nothing. Never overwrites a saved Studio conversation with a
  /// temporary locked or mismatched Studio turn.
  void _keep(_Turn turn, String? conversation) {
    if (!turn.persistConversation ||
        conversation == null ||
        !_conversationId.hasMatch(conversation) ||
        !_live(turn)) {
      return;
    }
    final entry = _sessions[turn.sessionKey] ??= {}, name = turn.provider.name;
    final want = _binding(turn.provider, turn.agentId, turn.model);
    final capability =
        turn.grant?.scoped == true ? turn.grant!.conversationStamp : null;
    final studio = turn.studioStamp;
    final savedId = entry[name];
    final savedStudio = entry['$name.studio'];
    final savedCapability = entry['$name.capability'];
    final capabilityStillCompatible = turn.grant?.scoped == true
        ? turn.grant!.matchesConversationStamp(savedCapability)
        : savedCapability == null;
    final sameHardBinding = savedId != null &&
        _conversationId.hasMatch(savedId) &&
        capabilityStillCompatible &&
        _boundBy.every((f) => entry['$name.$f'] == want[f]);
    if (turn.provider == Account.google &&
        sameHardBinding &&
        savedStudio != null &&
        savedStudio != studio) {
      return;
    }
    if (savedId == conversation &&
        savedCapability == capability &&
        savedStudio == studio &&
        _boundBy.every((f) => entry['$name.$f'] == want[f])) {
      return;
    }
    entry[name] = conversation;
    for (final f in _boundBy) {
      entry['$name.$f'] = want[f]!;
    }
    if (capability == null) {
      entry.remove('$name.capability');
    } else {
      entry['$name.capability'] = capability;
    }
    if (studio == null) {
      entry.remove('$name.studio');
    } else {
      entry['$name.studio'] = studio;
    }
    _saveSessions();
  }

  /// Ends one provider's link to a chat and removes the copy ChatGPT's program
  /// kept in the app's own profile. True when there was a link.
  bool _drop(String sessionKey, Account provider, {bool save = true}) {
    final entry = _sessions[sessionKey];
    final found = entry?.remove(provider.name);
    final had = entry?.keys.any((k) => k.startsWith('${provider.name}.')) ?? false;
    entry?.removeWhere((k, _) => k.startsWith('${provider.name}.'));
    if (found == null && !had) return false;
    if (entry!.isEmpty) _sessions.remove(sessionKey);
    if (found != null && provider == Account.codex && _conversationId.hasMatch(found)) {
      removeSavedRollouts(backend.codexHome, {found});
    }
    if (save) _saveSessions();
    return true;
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
  /// A reply still running finishes, but its chat is not saved for resuming.
  Future<void> forgetConversations() async {
    _cutAll++;
    for (final key in _chatKeys) {
      for (final account in Account.values) {
        _drop(key, account, save: false);
      }
    }
    _saveSessions();
    await _closeIdleGoogle();
    final busy = {for (final key in {..._turns.keys, ..._google.keys}) contentHash(key)};
    try {
      for (final dir in Directory('$rootDir${Platform.pathSeparator}work').listSync()) {
        if (!busy.contains(dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty))) dir.deleteSync(recursive: true);
      }
    } on FileSystemException {
      // No scratch folders yet, or one is still in use and goes when its chat closes.
    }
  }

  Future<void> forgetConversation(String key) async {
    _cuts[key] = (_cuts[key] ?? 0) + 1;
    for (final account in Account.values) {
      _drop(key, account, save: false);
    }
    _saveSessions();
    if (!_turns.containsKey(key)) {
      await _closeGoogle(key);
      _clearScratch(key);
    }
  }

  /// Removes a chat's private folder, where a provider program may have left
  /// files and where Google's program reads its tool key. Kept while in use.
  /// Never touches a Studio project workspace directory.
  void _clearScratch(String sessionKey) {
    if (_turns.containsKey(sessionKey) || _google.containsKey(sessionKey)) return;
    if (_googleDirs[sessionKey]?.isStudio == true) return;
    try {
      final dir = Directory([rootDir, 'work', contentHash(sessionKey)].join(Platform.pathSeparator));
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Still held open by a closing program. The next change removes it.
    }
  }

  /// Whether the provider still holds this chat, so context can stay short.
  bool remembers(String sessionKey, String model, {StudioLaunchConfig? studioConfig}) {
    final provider = providerFor(model);
    if (provider == null) return false;
    // A chat's key names its role. Other keys resume under the role they were saved with.
    final role = roleOfSession(sessionKey) ?? _sessions[sessionKey]?['${provider.name}.role'] ?? '';
    return _conversation(sessionKey, provider, role, model, studioConfig: studioConfig) != null;
  }

  /// Opens the Google program for a chat ahead of its next message.
  Future<void> warm({
    required String sessionKey,
    required String agentId,
    required String model,
    StudioLaunchConfig? studioConfig,
  }) async {
    if (_disposed || !isReady || providerFor(model) != Account.google) return;
    if (backend.locate(Account.google) == null || _turns.containsKey(sessionKey)) return;
    try {
      await _googleChat(sessionKey, agentId, model, studioConfig: studioConfig);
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
    StudioLaunchConfig? studioConfig,
    bool persistConversation = true,
  }) async {
    if (!isReady) throw EngineException(lastError ?? 'The engine is not running.');
    if (_turns.containsKey(sessionKey)) {
      throw const EngineException('This chat is already replying.');
    }
    final provider = providerFor(model);
    if (provider == null) {
      throw EngineException('"$model" is not available. Choose a Google or ChatGPT model in Models.');
    }
    if (backend.locate(provider) == null) {
      throw EngineException('${provider.owner} is not set up on this PC. Open Models to set it up.');
    }
    final activeStudio = provider == Account.google ? studioConfig : null;
    final used = _usable(provider, model, effort);
    final turn = _Turn(
      'run-${++_runCounter}-${DateTime.now().millisecondsSinceEpoch}',
      sessionKey,
      model,
      provider,
      agentId,
      _bound(provider, agentId, model),
      _cut(sessionKey),
      _capabilityGrant(sessionKey, agentId),
      studioStamp: activeStudio?.stamp,
      persistConversation: persistConversation,
    );
    _turns[sessionKey] = turn;
    final resuming = persistConversation &&
        _conversation(
              sessionKey,
              provider,
              agentId,
              model,
              studioConfig: activeStudio,
            ) !=
            null;
    final prompt = resuming
        ? message
        : '${roleBriefing(agentId, fullStudio: activeStudio != null, workspaceDir: activeStudio?.workspaceDir)}\n\n$message';
    try {
      if (provider == Account.google) {
        final _GoogleChat chat;
        if (persistConversation) {
          chat = await _googleChat(
            sessionKey,
            agentId,
            model,
            studioConfig: activeStudio,
          );
        } else {
          final ephemeralToolKey = '$sessionKey$qaKeyMarker${turn.id}';
          chat = await _openGoogle(
            sessionKey,
            agentId,
            model,
            turn.grant,
            studioConfig: activeStudio,
            persistConversation: false,
            toolSessionKey: ephemeralToolKey,
          );
          turn.ephemeralChat = chat;
        }
        if (turn.done) return ChatSendAck(runId: turn.id, status: 'started', model: model, effort: used);
        if (!_live(turn)) throw const EngineException('The assignment changed. Please retry.');
        if (persistConversation && chat.conversationId != null) {
          _keep(turn, chat.conversationId);
        }
        chat.usedAt = DateTime.now();
        chat.process.stdin.writeln(jsonEncode({
          'event': 'user',
          'message': {'content': prompt},
        }));
        await chat.process.stdin.flush();
      } else {
        await _startCodexTurn(turn, agentId, model, prompt, used);
      }
    } catch (e) {
      _finish(turn);
      if (provider == Account.google && persistConversation) {
        unawaited(_closeGoogle(sessionKey));
      }
      if (e is EngineException) rethrow;
      log('Send failed: $e');
      throw EngineException('Could not start ${provider.owner}. Check it in Models, then retry.');
    }
    _watch(turn);
    return ChatSendAck(runId: turn.id, status: 'started', model: model, effort: used);
  }

  Future<void> chatAbort(String sessionKey) async {
    final turn = _turns[sessionKey];
    if (turn == null) return;
    final ephemeral = turn.ephemeralChat;
    final wasPersistent = turn.persistConversation;
    _finish(turn);
    turn.process?.kill();
    if (ephemeral != null) {
      await _closeEphemeralGoogle(sessionKey, ephemeral);
    } else if (wasPersistent) {
      await _closeGoogle(sessionKey);
    }
  }

  // Google ------------------------------------------------------------------

  Future<_GoogleChat> _googleChat(
    String sessionKey,
    String agentId,
    String model, {
    StudioLaunchConfig? studioConfig,
  }) async {
    final studioStamp = studioConfig?.stamp;
    final open = _google[sessionKey];
    if (open != null) {
      final chat = await open;
      if (!chat.closed &&
          chat.model == model &&
          chat.stamp == _bound(Account.google, agentId, model) &&
          chat.capabilityStamp == _capabilityGrant(sessionKey, agentId)?.stamp &&
          chat.studioStamp == studioStamp) {
        return chat;
      }
      await _closeGoogle(sessionKey);
    }
    final next = _openGoogle(
      sessionKey,
      agentId,
      model,
      _capabilityGrant(sessionKey, agentId),
      studioConfig: studioConfig,
    );
    _google[sessionKey] = next;
    try {
      final chat = await next;
      // The account, privacy, capability, or Studio settings changed while starting.
      if ((chat.stamp != _bound(Account.google, agentId, model) ||
              chat.capabilityStamp != _capabilityGrant(sessionKey, agentId)?.stamp ||
              chat.studioStamp != studioStamp) &&
          _google[sessionKey] == next) {
        await _closeGoogle(sessionKey);
        return await _googleChat(
          sessionKey,
          agentId,
          model,
          studioConfig: studioConfig,
        );
      }
      return chat;
    } catch (_) {
      if (_google[sessionKey] == next) _google.remove(sessionKey);
      rethrow;
    }
  }

  /// Locked mode denies every permission except the app's own tools, when offered.
  /// Studio mode (when [studioConfig] is non-null) runs `accept-edits` scoped to
  /// [StudioLaunchConfig.workspaceDir] with skills enabled and `--sandbox` only
  /// when explicitly requested.
  static List<String> googleArguments(
    String model, {
    String? conversation,
    bool tools = false,
    StudioLaunchConfig? studioConfig,
  }) {
    final id = model.startsWith(googlePrefix) ? model.substring(googlePrefix.length) : model;
    if (!RegExp(r'^\w[\w.-]{1,99}$').hasMatch(id)) {
      throw const EngineException('That Google model name is not valid. Choose one in Models.');
    }
    // Security note: when studioConfig.sandbox is false, OS-level isolation
    // is off, so keeping Studio away from Creator Agent's vault,
    // shared-browser, and site-data directories is prompt-enforced rather than
    // OS-sandboxed. App-mediated MCP calls remain hard-gated by the bridge,
    // and agent browsing stays anonymous (fromAgent: true). Do not add
    // unverified read_file/write_file deny entries here until verified against
    // agy v1.6.7 (deny entries can override allow rules for workspace dirs).
    if (studioConfig != null) {
      final allowCreator = tools && studioConfig.allowCreatorTools;
      final allow = <String>[
        'command(*)',
        'read_file(*)',
        'write_file(*)',
        'read_url(*)',
        if (studioConfig.allowMcp)
          'mcp(*)'
        else if (allowCreator)
          'mcp($_toolServer/*)',
      ];
      return [
        '--mode', 'accept-edits',
        '--add-dir', studioConfig.workspaceDir,
        '--print-timeout', '${studioPrintTimeoutSeconds}s',
        if (studioConfig.sandbox) '--sandbox',
        '--settings', jsonEncode({
          'permissions': {
            'allow': allow,
            // Verified on agy v1.6.7: `deny: ['mcp(*)']` overrides
            // `allow: ['mcp(creator/*)']` and blocks Creator Agent's own tools,
            // whereas omitting `deny` with only `allow: ['mcp(creator/*)']`
            // allows `creator/*` and blocked an unallowed peer MCP server.
            if (!studioConfig.allowMcp && !allowCreator) 'deny': ['mcp(*)'],
          },
        }),
        '--input-format', 'stream-json',
        '--output-format', 'stream-json',
        '--model', id,
        if (conversation != null) ...['--conversation', conversation],
      ];
    }
    final denied = [
      'command', 'unsandboxed', 'read_file', 'write_file', 'read_url', 'execute_url',
      if (!tools) 'mcp',
    ];
    return [
      '--mode', 'plan',
      '--disable-slash-commands',
      '--settings', jsonEncode({
        'permissions': {
          if (tools) 'allow': ['mcp($_toolServer/*)'],
          'deny': [for (final d in denied) '$d(*)'],
        },
      }),
      '--input-format', 'stream-json',
      '--output-format', 'stream-json',
      '--model', id,
      if (conversation != null) ...['--conversation', conversation],
    ];
  }

  Future<_GoogleChat> _openGoogle(
    String sessionKey,
    String agentId,
    String model,
    CapabilityGrant? grant, {
    StudioLaunchConfig? studioConfig,
    bool persistConversation = true,
    String? toolSessionKey,
  }) async {
    final conversation = persistConversation
        ? _conversation(
            sessionKey,
            Account.google,
            agentId,
            model,
            studioConfig: studioConfig,
          )
        : null;
    final stamp = _bound(Account.google, agentId, model);
    final watch = Stopwatch()..start();
    final isStudio = studioConfig != null;
    final directory = isStudio
        ? studioConfig.workspaceDir
        : persistConversation
            ? _workDir(sessionKey)
            : _ephemeralWorkDir(sessionKey);
    if (isStudio) Directory(directory).createSync(recursive: true);
    if (persistConversation) {
      _googleDirs[sessionKey] = (directory: directory, isStudio: isStudio);
    }
    // Use a distinct `#qa-<turnId>` tool key for non-persistent turns so
    // ephemeral PM status Q&A keeps read-only `ca_*` MCP tools without ever
    // overwriting or revoking a warm Studio session's MCP key.
    final effectiveToolKey = toolSessionKey ?? sessionKey;
    final usesDistinctToolKey = effectiveToolKey != sessionKey;
    final sharesWarmToolKey = !persistConversation &&
        !usesDistinctToolKey &&
        (_google.containsKey(sessionKey) || _keys[Account.google]!.contains(sessionKey));
    final effectiveGrant = (isStudio && !studioConfig.allowCreatorTools) ||
            sharesWarmToolKey
        ? null
        : usesDistinctToolKey
            ? _capabilityGrant(effectiveToolKey, agentId)
            : grant;
    if (!sharesWarmToolKey) {
      _writeGoogleTools(
        directory,
        effectiveToolKey,
        agentId,
        effectiveGrant,
        isStudio: isStudio,
      );
    }
    final envExtra = isStudio && studioConfig.extraEnvPaths.isNotEmpty
        ? AccountBackend.pathOverride(backend.environment, studioConfig.extraEnvPaths)
        : const <String, String>{};
    final Process process;
    try {
      process = await backend.start(
        Account.google,
        googleArguments(
          model,
          conversation: conversation,
          tools: _offersTools(effectiveGrant),
          studioConfig: studioConfig,
        ),
        directory: directory,
        extra: envExtra,
      );
    } catch (_) {
      if (persistConversation) _googleDirs.remove(sessionKey);
      if (!sharesWarmToolKey) {
        if (_keys[Account.google]!.remove(effectiveToolKey)) {
          tools?.close(effectiveToolKey);
        }
        _removeGoogleTools(directory, isStudio: isStudio);
      }
      rethrow;
    }
    final chat = _GoogleChat(
      process,
      model,
      stamp,
      grant?.stamp,
      studioConfig?.stamp,
      directory,
      isStudio,
      persistConversation: persistConversation,
      ownsToolKey: !sharesWarmToolKey && _offersTools(effectiveGrant),
      toolSessionKey: effectiveToolKey,
    );
    chat.job.attach(process);
    process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) {
          final item = _json(line);
          if (item == null) return;
          if (item['event'] == 'init') {
            final init = item['init'] is Map ? item['init'] as Map : null;
            final initModel = init?['model']?.toString() ?? modelId(model);
            final cwdRaw = init?['cwd']?.toString() ?? directory;
            final cwdLeaf = cwdRaw
                .split(RegExp(r'[\\/]'))
                .lastWhere((s) => s.isNotEmpty, orElse: () => '');
            log(
              'Google chat open in ${watch.elapsedMilliseconds} ms ($agentId, '
              '${isStudio ? 'studio' : 'locked'}, model: $initModel, cwd: $cwdLeaf).',
            );
          }
          _onGoogle(sessionKey, chat, item);
        });
    process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen((s) {
      if (chat.errors.length < 2000) chat.errors.write(s);
    });
    // A write to a program that just exited must not surface as an app error.
    unawaited(process.stdin.done.catchError((_) {}));
    unawaited(process.exitCode.then((code) => _onGoogleExit(sessionKey, chat, code)));
    if (persistConversation) _closeIdle();
    return chat;
  }

  /// The program reads its tool servers from this folder. The key changes each
  /// time and stops working when the chat closes. `.agents/mcp_config.json`
  /// merges with global `~/.gemini/config/mcp_config.json` and plugin MCP servers.
  void _writeGoogleTools(
    String directory,
    String sessionKey,
    String agentId,
    CapabilityGrant? grant, {
    bool isStudio = false,
  }) {
    final file = File([directory, '.agents', 'mcp_config.json'].join(Platform.pathSeparator));
    final server = tools, address = server?.address;
    if (server == null || address == null || grant == null || !_offersTools(grant)) {
      _removeGoogleTools(directory, isStudio: isStudio);
      return;
    }
    _keys[Account.codex]!.remove(sessionKey);
    _keys[Account.google]!.add(sessionKey);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      jsonEncode({
        'mcpServers': {
          _toolServer: {
            'serverUrl': '$address',
            'headers': {'Authorization': 'Bearer ${server.open(sessionKey, agentId, grant: grant)}'},
            'timeoutSeconds': mcpToolTimeoutSeconds,
            'tools': {
              for (final t in grant.tools) t: {'eager': true},
            },
          },
        },
      }),
      flush: true,
    );
  }

  /// Removes ONLY `.agents/mcp_config.json` (and `.agents` if empty in Studio
  /// mode). Never deletes a project's workspace directory.
  void _removeGoogleTools(String directory, {required bool isStudio}) {
    try {
      final agentsDir = Directory([directory, '.agents'].join(Platform.pathSeparator));
      final file = File([agentsDir.path, 'mcp_config.json'].join(Platform.pathSeparator));
      if (file.existsSync()) file.deleteSync();
      if (isStudio && agentsDir.existsSync()) {
        try {
          if (agentsDir.listSync(followLinks: false).isEmpty) agentsDir.deleteSync();
        } on FileSystemException {
          // Non-empty or still held open; never force-delete Studio folders.
        }
      }
    } on FileSystemException {
      // Removed with the scratch folder or on next close.
    }
  }

  void _onGoogle(String sessionKey, _GoogleChat chat, Map<String, dynamic> item) {
    final init = item['init'] is Map ? item['init'] as Map : null;
    final stepMap = item['step_update'] is Map ? item['step_update'] as Map : null;
    final result = item['result'] is Map ? item['result'] as Map : null;
    final conversation = (item['conversation_id'] ??
            init?['conversation_id'] ??
            stepMap?['conversation_id'] ??
            result?['conversation_id'])
        ?.toString() ??
        '';
    if (!chat.closed && conversation.isNotEmpty) {
      chat.conversationId = conversation;
    }
    final turn = _turns[sessionKey];
    if (chat.closed || turn == null) return;
    _watch(turn);
    final event = item['event'];
    // Persist immediately on init / step_update so a long turn that times out,
    // errors, or aborts can still resume the exact same agy.exe conversation.
    if (conversation.isNotEmpty &&
        (event == 'init' || event == 'step_update')) {
      _keep(turn, conversation);
    }
    if (event == 'error') {
      final err = item['error'];
      final raw = (err is Map ? err['message'] : err ?? item['message'])?.toString() ?? '';
      _fail(sessionKey, raw);
      return;
    }
    if (event == 'step_update') {
      final step = item['step_update'];
      if (step is! Map) return;
      final stepType = step['step_type']?.toString();
      if (stepType == 'tool') {
        final toolInfo = step['tool_info'] is Map ? step['tool_info'] as Map : null;
        final rawToolName = (step['tool_name'] ?? toolInfo?['name'])?.toString().trim() ?? '';
        final toolName = rawToolName.isEmpty ? 'tool' : rawToolName;
        final params = toolInfo?['parameters'] is Map ? toolInfo!['parameters'] as Map : const {};
        final rawState = step['state']?.toString().toUpperCase() ?? '';
        final output = toolInfo?['output']?.toString() ?? '';
        final hasNonZeroExit = RegExp(
          r'Command exited with code (?!0\b)\d+',
          caseSensitive: false,
        ).hasMatch(output);
        final hasErrFlag =
            step['error'] != null || toolInfo?['error'] != null || toolInfo?['is_error'] == true;
        final String toolStatus;
        if (rawState == 'ACTIVE') {
          toolStatus = 'active';
        } else if (rawState == 'ERROR' || rawState == 'FAILED' || rawState == 'CANCELLED') {
          toolStatus = 'error';
        } else if (rawState == 'DONE') {
          toolStatus = (hasNonZeroExit || hasErrFlag) ? 'error' : 'done';
        } else {
          return;
        }
        final durSec = step['duration_seconds'];
        final durationMs = durSec is num && durSec.isFinite && durSec >= 0
            ? (durSec * 1000).round()
            : null;
        if (toolStatus == 'done') records.usedTool(turn.model);
        _emit(
          turn,
          'tool',
          toolName: toolName,
          toolStatus: toolStatus,
          activityLabel: humanizeNativeActivity(toolName, params),
          isNativeTool: true,
          durationMs: durationMs,
        );
        return;
      }
      if (stepType != null && stepType != 'agent_response') return;
      if (step['text_delta'] is! String) return;
      turn.add(step['step_index'], step['text_delta'] as String);
      _show(turn);
      return;
    }
    if (event != 'result') return;
    final failed = RegExp('error|fail|cancel', caseSensitive: false)
        .hasMatch(result?['status']?.toString() ?? '');
    if (failed) {
      _fail(sessionKey, result?['error']?.toString() ?? '');
      return;
    }
    if (conversation.isNotEmpty) _keep(turn, conversation);
    chat.usedAt = DateTime.now();
    final text = result?['response']?.toString().trim() ?? '';
    final finalText = text.isEmpty ? turn.text.trim() : text;
    if (finalText.isEmpty &&
        turn.studioStamp != null &&
        turn.age.elapsed >= const Duration(seconds: studioPrintTimeoutSeconds - 20)) {
      _fail(sessionKey, 'timed out');
      return;
    }
    _complete(turn, finalText);
  }

  /// Maps a native Antigravity tool call to a short, secret-free activity label.
  @visibleForTesting
  static String humanizeNativeActivity(String toolName, Map parameters) {
    final lower = toolName.trim().toLowerCase();
    if (lower == 'run_command') {
      final cmd = (parameters['CommandLine'] ?? parameters['command'] ?? parameters['cmd'] ?? '')
          .toString()
          .toLowerCase();
      if (cmd.contains('remotion')) return 'Rendering Remotion video…';
      if (cmd.contains('hyperframes')) return 'Rendering animation…';
      if (cmd.contains('ffmpeg')) return 'Rendering video…';
      if (cmd.contains('ffprobe')) return 'Checking media…';
      if (cmd.contains('edge-tts') || cmd.contains('edge_tts') || cmd.contains('piper') || cmd.contains('gtts')) {
        return 'Generating voiceover…';
      }
      if (cmd.contains('faster-whisper') ||
          cmd.contains('faster_whisper') ||
          cmd.contains('whisper-cli') ||
          RegExp(r'\bwhisper\b').hasMatch(cmd)) {
        return 'Transcribing audio…';
      }
      if (cmd.contains('yt-dlp') || cmd.contains('yt_dlp')) return 'Fetching media…';
      if (cmd.contains('moviepy')) return 'Editing video…';
      if (RegExp(r'\bpython3?\b').hasMatch(cmd)) return 'Running script…';
      if (RegExp(r'\b(?:npm|npx|pnpm|node)\b').hasMatch(cmd)) return 'Running build step…';
      if (RegExp(r'\bgit\b').hasMatch(cmd)) return 'Checking project files…';
      if (RegExp(r'get-childitem|\bls\b|\bdir\b').hasMatch(cmd)) return 'Inspecting project folder…';
      return 'Running command…';
    }
    if (lower == 'write_file' ||
        lower == 'edit_file' ||
        lower == 'multi_edit' ||
        lower == 'replace_file_content' ||
        lower == 'create_file') {
      final rawPath = (parameters['Path'] ?? parameters['TargetFile'] ?? parameters['path'] ?? '')
          .toString();
      final leaf = rawPath.split(RegExp(r'[\\/]')).last.toLowerCase();
      if (RegExp(r'\.(?:tsx?|jsx?|mjs|cjs|css|html|svg)$').hasMatch(leaf)) {
        return 'Writing animation code…';
      }
      if (leaf.endsWith('.py')) return 'Writing script…';
      return lower == 'edit_file' || lower == 'multi_edit' || lower == 'replace_file_content'
          ? 'Editing project file…'
          : 'Writing project file…';
    }
    if (lower == 'read_file' || lower == 'view_file') return 'Reading project file…';
    if (lower == 'list_dir' || lower == 'find_by_name' || lower == 'grep_search') {
      return 'Inspecting project folder…';
    }
    if (lower == 'read_url' || lower == 'fetch_url' || lower == 'web_fetch') {
      return 'Reading web page…';
    }
    if (lower == 'search_web' || lower == 'web_search') return 'Searching the web…';

    String? server;
    final mcpParen = RegExp(r'^mcp\(([^/)]+)/').firstMatch(lower);
    final mcpDunder = RegExp(r'^mcp__([^_]+)__').firstMatch(lower);
    final mcpSingle = RegExp(r'^mcp_([a-z0-9-]+)_').firstMatch(lower);
    if (mcpParen != null) {
      server = mcpParen.group(1);
    } else if (mcpDunder != null) {
      server = mcpDunder.group(1);
    } else if (mcpSingle != null) {
      server = mcpSingle.group(1);
    } else {
      for (final prefix in const [
        'creator',
        'zapier',
        'mobbin',
        'pascal',
        'cloudflare',
        'scientific-literature',
        'structural-biology',
      ]) {
        if (lower == prefix || lower.startsWith('${prefix}_') || lower.startsWith('$prefix/')) {
          server = prefix;
          break;
        }
      }
    }
    if (server != null) {
      return switch (server) {
        'creator' => 'Updating Creator Agent…',
        'zapier' => 'Using Zapier…',
        'mobbin' => 'Using Mobbin…',
        'pascal' => 'Using Pascal…',
        'cloudflare' => 'Using Cloudflare…',
        'scientific-literature' => 'Searching literature…',
        'structural-biology' => 'Using biology tools…',
        _ => () {
          final safe = server!.replaceAll(RegExp(r'[^a-zA-Z0-9 -]'), ' ').trim();
          if (safe.isEmpty) return 'Working…';
          final clipped = safe.length > 24 ? safe.substring(0, 24).trim() : safe;
          return 'Using ${clipped[0].toUpperCase()}${clipped.substring(1)}…';
        }(),
      };
    }
    return 'Working…';
  }

  void _onGoogleExit(String sessionKey, _GoogleChat chat, int code) {
    final expected = chat.closed;
    chat.release();
    if (!chat.persistConversation) {
      final toolKey = chat.toolSessionKey;
      final ownsDistinctKey = toolKey != sessionKey;
      if (chat.ownsToolKey &&
          (ownsDistinctKey || !_google.containsKey(sessionKey)) &&
          _keys[Account.google]!.remove(toolKey)) {
        tools?.close(toolKey);
      }
      _removeGoogleTools(chat.cwd, isStudio: chat.isStudioWorkspace);
      if (!chat.isStudioWorkspace) {
        try {
          final dir = Directory(chat.cwd);
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        } on FileSystemException {
          // Still held open briefly on Windows; safe to leave for temp cleanup.
        }
      }
      if (!expected) {
        final why = chat.errors.toString().trim();
        log('Google ephemeral program closed (code $code). ${clip(why, 220)}');
        final active = _turns[sessionKey];
        if (active != null && identical(active.ephemeralChat, chat)) {
          _fail(sessionKey, why);
        }
      }
      return;
    }
    final open = _google[sessionKey];
    if (open != null) {
      unawaited(open.then((c) {
        if (identical(c, chat) && _google[sessionKey] == open) {
          _google.remove(sessionKey);
          _googleDirs.remove(sessionKey);
          if (_keys[Account.google]!.remove(sessionKey)) tools?.close(sessionKey);
          _removeGoogleTools(chat.cwd, isStudio: chat.isStudioWorkspace);
        }
      }, onError: (_) {}));
    }
    if (expected) return;
    final why = chat.errors.toString().trim();
    log('Google program closed (code $code). ${clip(why, 220)}');
    if (_turns.containsKey(sessionKey)) {
      _fail(sessionKey, why);
    } else if (_lostConversation(why)) {
      _drop(sessionKey, Account.google);
    }
  }

  Future<void> _closeEphemeralGoogle(String sessionKey, _GoogleChat chat) async {
    final toolKey = chat.toolSessionKey;
    final ownsDistinctKey = toolKey != sessionKey;
    if (chat.ownsToolKey &&
        (ownsDistinctKey || !_google.containsKey(sessionKey)) &&
        _keys[Account.google]!.remove(toolKey)) {
      tools?.close(toolKey);
    }
    try {
      await chat.close();
    } catch (_) {}
    _removeGoogleTools(chat.cwd, isStudio: chat.isStudioWorkspace);
    if (!chat.isStudioWorkspace) {
      try {
        final dir = Directory(chat.cwd);
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Still held open briefly on Windows; safe to leave for temp cleanup.
      }
    }
  }

  Future<void> _closeGoogle(String sessionKey) async {
    final open = _google.remove(sessionKey);
    final info = _googleDirs.remove(sessionKey);
    if (open == null) {
      if (info != null) _removeGoogleTools(info.directory, isStudio: info.isStudio);
      return;
    }
    if (_keys[Account.google]!.remove(sessionKey)) tools?.close(sessionKey);
    _GoogleChat? chat;
    try {
      chat = await open;
      await chat.close();
    } catch (_) {}
    // The key in this file no longer works, and it is not left on disk either.
    if (!_google.containsKey(sessionKey)) {
      if (chat != null) {
        _removeGoogleTools(chat.cwd, isStudio: chat.isStudioWorkspace);
      } else if (info != null) {
        _removeGoogleTools(info.directory, isStudio: info.isStudio);
      } else {
        _removeGoogleTools(
          [rootDir, 'work', contentHash(sessionKey)].join(Platform.pathSeparator),
          isStudio: false,
        );
      }
    }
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
        if (i >= maxIdleChats || now.difference(chat.usedAt) > idleLimit) await _closeGoogle(key);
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
      throw const EngineException('That ChatGPT model name is not valid. Choose one in Models.');
    }
    return [
      'exec', '--json', '--color', 'never', '--skip-git-repo-check',
      '-s', 'read-only',
      for (final f in ['shell_tool', 'apps', 'plugins', 'browser_use', 'computer_use']) ...['--disable', f],
      '-C', directory,
      if (id.isNotEmpty && id != 'default') ...['-m', id],
      if (effort != null && effort != 'auto' && _effort.hasMatch(effort)) ...['-c', 'model_reasoning_effort="$effort"'],
      if (toolAddress != null) ...[
        '-c', 'mcp_servers.$_toolServer.url="$toolAddress"',
        '-c', 'mcp_servers.$_toolServer.bearer_token_env_var="$_toolKey"',
        '-c', 'mcp_servers.$_toolServer.enabled_tools=${jsonEncode(toolNames)}',
        '-c', 'mcp_servers.$_toolServer.tool_timeout_sec=$mcpToolTimeoutSeconds',
        '-c', 'mcp_servers.$_toolServer.default_tools_approval_mode="approve"',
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
    final sharesWarmGoogleKey =
        !turn.persistConversation && _google.containsKey(turn.sessionKey);
    final toolAddress =
        (!sharesWarmGoogleKey && _offersTools(turn.grant)) ? tools?.address : null;
    // An open Google program holds this chat's earlier key, which opening replaces.
    if (toolAddress != null && turn.persistConversation) {
      await _closeGoogle(turn.sessionKey);
    }
    if (!_live(turn)) throw const EngineException('The assignment changed. Please retry.');
    final key = toolAddress == null ? null : tools!.open(turn.sessionKey, agentId, grant: turn.grant);
    if (key != null) _keys[Account.codex]!.add(turn.sessionKey);
    final process = await backend.start(
      Account.codex,
      codexArguments(
        model,
        directory,
        conversation: turn.persistConversation
            ? _conversation(turn.sessionKey, Account.codex, agentId, model)
            : null,
        effort: effort,
        toolAddress: toolAddress,
        toolNames: turn.grant?.tools.toList() ?? const [],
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
              _keep(turn, item['thread_id']?.toString());
            case 'item.updated' || 'item.completed':
              final part = item['item'];
              if (part is Map && part['type'] == 'agent_message' && part['text'] is String) {
                turn.text = part['text'] as String;
                _show(turn);
              }
            case 'turn.failed':
              failure = (item['error'] is Map ? item['error']['message'] : item['error'])?.toString();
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
      if (_turns[turn.sessionKey] == turn || !_turns.containsKey(turn.sessionKey)) {
        if (!_google.containsKey(turn.sessionKey) && _keys[Account.codex]!.remove(turn.sessionKey)) {
          tools?.close(turn.sessionKey);
        }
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
    final limit = turn.studioStamp != null ? studioTurnLimit : turnLimit;
    final left = limit - turn.age.elapsed;
    turn.silence = Timer(left < turnSilenceLimit ? left : turnSilenceLimit, () {
      final ephemeral = turn.ephemeralChat;
      final wasPersistent = turn.persistConversation;
      _fail(turn.sessionKey, 'timed out');
      turn.process?.kill();
      if (ephemeral != null) {
        unawaited(_closeEphemeralGoogle(turn.sessionKey, ephemeral));
      } else if (wasPersistent) {
        unawaited(_closeGoogle(turn.sessionKey));
      }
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
    // ChatGPT's program writes this account's model list during its first reply.
    if (turn.provider == Account.codex && _listing(Account.codex) == null) modelListDue?.call();
    _emit(turn, 'final', message: text);
  }

  void _fail(String sessionKey, String raw) {
    final turn = _turns[sessionKey];
    if (turn == null || turn.done) return;
    if (turn.persistConversation && _lostConversation(raw)) {
      _drop(sessionKey, turn.provider);
    }
    if (raw.trim().isNotEmpty) log('Reply failed: ${clip(raw.trim(), 300)}');
    _finish(turn);
    // A lost chat or the app closing says nothing about the model.
    if (!_lostConversation(raw) && raw != _stopped) records.failed(turn.model, _problem(raw));
    _emit(turn, 'error', error: friendlyError(raw));
  }

  void _finish(_Turn turn) {
    turn.done = true;
    turn.silence?.cancel();
    turn.pending?.cancel();
    if (_turns[turn.sessionKey] == turn) _turns.remove(turn.sessionKey);
    final ephemeral = turn.ephemeralChat;
    if (ephemeral != null) {
      turn.ephemeralChat = null;
      unawaited(_closeEphemeralGoogle(turn.sessionKey, ephemeral));
      return;
    }
    if (!_disposed && turn.persistConversation && !_live(turn)) {
      // It ran under settings that no longer hold: nothing of it stays open.
      final key = turn.sessionKey;
      unawaited(_closeGoogle(key).then((_) => _clearScratch(key)));
    }
  }

  void _emit(
    _Turn turn,
    String state, {
    String? delta,
    String? message,
    String? error,
    String? toolName,
    String? toolStatus,
    String? activityLabel,
    bool isNativeTool = false,
    int? durationMs,
  }) {
    if (_disposed) return;
    _events.add(EngineChatEvent(
      runId: turn.id,
      sessionKey: turn.sessionKey,
      seq: ++turn.seq,
      state: state,
      deltaText: delta,
      replace: delta != null,
      messageText: message,
      errorMessage: error,
      toolName: toolName,
      toolStatus: toolStatus,
      activityLabel: activityLabel,
      isNativeTool: isNativeTool,
      durationMs: durationMs,
    ));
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
      'Your AI account is signed out. Open Models or Settings → Antigravity CLI and sign in again.';
  static const _limited =
      'Your plan limit is used up for now. Try again later or choose another model in Models.';
  static const _notOnPlan = 'That model is not available on your plan. Choose another one in Models.';

  static String friendlyError(String raw) {
    bool has(String pattern) => RegExp(pattern, caseSensitive: false).hasMatch(raw);
    if (_lostConversation(raw)) {
      return 'This chat could not be reopened with your AI. Press retry and it continues from your recent messages.';
    }
    if (has(r'not (?:logged|signed) in|unauthori[sz]ed|\b401\b|sign.?in required|login required|authentication failed|waiting for authentication|auth(?:entication)? timed out')) {
      return _signedOut;
    }
    if (has(r'quota|rate.?limit|usage limit|resource.?exhausted|\b429\b')) {
      return _limited;
    }
    if (has(r'invalid model|unknown model|model[^\n]{0,60}(?:not found|not supported|not available)')) {
      return _notOnPlan;
    }
    if (has(r'timed out|timeout')) return 'The AI stopped responding. Press retry.';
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

  String _ephemeralWorkDir(String sessionKey) {
    final dir = Directory(
      [rootDir, 'work', '${contentHash(sessionKey)}-tmp-${DateTime.now().microsecondsSinceEpoch}']
          .join(Platform.pathSeparator),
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
      if (logFile.existsSync() && logFile.lengthSync() > 512 * 1024) logFile.deleteSync();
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
      return SecretVault.redact(text.length <= 12000 ? text : text.substring(text.length - 12000));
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
    final openEntries = _google.entries.toList();
    final dirEntries = Map<String, ({String directory, bool isStudio})>.of(_googleDirs);
    _google.clear();
    _googleDirs.clear();
    for (final entry in openEntries) {
      unawaited(entry.value.then((c) async {
        await c.close();
        _removeGoogleTools(c.cwd, isStudio: c.isStudioWorkspace);
      }, onError: (_) {
        final info = dirEntries[entry.key];
        if (info != null) _removeGoogleTools(info.directory, isStudio: info.isStudio);
      }));
    }
    backend.cancelPending();
    unawaited(_events.close());
    super.dispose();
  }
}

class _GoogleChat {
  _GoogleChat(
    this.process,
    this.model,
    this.stamp,
    this.capabilityStamp,
    this.studioStamp,
    this.cwd,
    this.isStudioWorkspace, {
    this.persistConversation = true,
    this.ownsToolKey = true,
    required this.toolSessionKey,
  });

  final Process process;
  final String model;
  final String? capabilityStamp;
  final String? studioStamp;
  final String cwd;
  final bool isStudioWorkspace;
  final bool persistConversation;
  final bool ownsToolKey;
  final String toolSessionKey;

  /// The owner, role, account, model and privacy settings this program was started under.
  String stamp;
  String? conversationId;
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
    await process.exitCode.timeout(const Duration(seconds: 3), onTimeout: () => -1);
  }

  void release() {
    closed = true;
    job.close();
  }
}

class _Turn {
  _Turn(
    this.id,
    this.sessionKey,
    this.model,
    this.provider,
    this.agentId,
    this.bound,
    this.cut,
    this.grant, {
    this.studioStamp,
    this.persistConversation = true,
  });

  final String id;
  final String sessionKey;
  final String model;
  final Account provider;
  final String agentId;

  /// What held when this reply started. See [CreatorEngine._live].
  String bound;
  final int cut;
  final CapabilityGrant? grant;
  final String? studioStamp;
  final bool persistConversation;
  _GoogleChat? ephemeralChat;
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
      if (delta.trim().isEmpty && text.trim().isNotEmpty) return;
      step = index;
      text = '';
    }
    text += delta;
  }
}
