import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

import '../engine/intent.dart';
import '../engine/read_intent.dart';
import '../engine/public_links.dart';
import '../ui/live_sky.dart' show sunElevation;
import '../engine/upgrade_backup.dart';
import 'memory_meaning.dart';
import 'memory_vocabulary.dart';
import 'publishing.dart' show ReleaseCoordinator;
import 'workspace_contracts.dart';
import 'evidence.dart';

part 'post_reviews.dart';
part 'continuity.dart';
part 'product_contract.dart';
part 'round2.dart';
part 'attention.dart';
part 'posting_rules.dart';
part 'memory_records.dart';
part 'founder_drafts.dart';
part 'home_work.dart';
part 'memory_learning.dart';
part 'memory_reading.dart';
part 'learning_cycle.dart';
part 'automations.dart';
part 'next_step.dart';
part 'input_requests.dart';
part 'forgetting.dart';
part 'workspace_items.dart';
part 'evidence_store.dart';
part 'active_content.dart';
part 'workspace_migration.dart';

typedef Data = Map<String, dynamic>;

const roles = [
  'Project manager',
  'Researcher',
  'Analyst',
  'Social manager',
  'Producer',
  'Editor',
  'Designer',
];

const roleAgentIds = [
  'project-manager',
  'researcher',
  'analyst',
  'social-manager',
  'producer',
  'editor',
  'designer',
];

const duties = [
  'I run this project’s plan, coordinate specialists, and bring decisions and blockers to you.',
  'I find credible evidence, audience signals, and angles we can make our own.',
  'I compare available metrics and suggest one measurable test.',
  'I develop distinct angles for X and LinkedIn using confirmed facts only.',
  'I turn your idea into a production plan and tell you exactly what I need from you.',
  'I assemble and revise cuts, check pacing and captions, and flag anything that needs your review.',
  'I design covers and visuals that fit your brand, your audience, and the platform.',
];

const kinds = [
  'YouTube Short',
  'Founder story',
  'Channel review',
  'General',
  'Live stream',
  'Daily content',
  'Reels / TikTok',
  'Long video',
];

/// Initial visible roles by project kind. Historical roles retain their IDs.
const teams = [
  productRoster,
  productRoster,
  productRoster,
  productRoster,
  productRoster,
  productRoster,
  productRoster,
  productRoster,
];
const channels = ['X', 'LinkedIn', 'YouTube'];

const chatModeReview = 'review_every';
const chatModeDirect = 'direct_enter';
const chatModeLocal = 'local_only';

String id() =>
    '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 30)}';
String clockLabel(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, "0")}:${(minute % 60).toString().padLeft(2, "0")}';
String clean(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');
String clip(String s, int n) {
  if (s.runes.length <= n) return s;
  final head = String.fromCharCodes(s.runes.take(n - 1))
      .replaceFirst(RegExp(r'[.…\s]+$'), '');
  return '$head…';
}

String day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
/// What an approval asks for, in the creator's words.
String approvalTitle(Map approval) {
  final action = '${approval['action'] ?? 'approval'}';
  if (action == 'review_cut') return 'Watch your private video';
  final said = switch (action) {
    'publish' => 'Publish',
    'outreach' => 'Send a message',
    'phone_request' => 'Request from your phone',
    _ => action.replaceAll('_', ' ').replaceFirstMapped(RegExp('^.'), (m) => m[0]!.toUpperCase()),
  };
  final where = '${approval['destination'] ?? ''}'.trim();
  return where.isEmpty ? said : '$said · $where';
}

String dateLabel(DateTime d) =>
    '${const ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][d.weekday - 1]}, ${const ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][d.month - 1]} ${d.day}';
String now() => DateTime.now().toIso8601String();
String longDate(DateTime d) {
  const days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  return '${days[d.weekday - 1]}, ${months[d.month - 1]} ${d.day}';
}

String clock(String s) {
  final d = DateTime.tryParse(s);
  if (d == null) return '';
  return '${d.hour % 12 == 0 ? 12 : d.hour % 12}:${d.minute.toString().padLeft(2, "0")} ${d.hour >= 12 ? "PM" : "AM"}';
}

/// Deterministic content fingerprint (FNV-1a 64-bit hex) for approval binding.
String contentHash(String input) {
  var hash = 0xcbf29ce484222325;
  final bytes = utf8.encode(input);
  for (final b in bytes) {
    hash ^= b;
    hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}

/// Map a local thread key to a stable agent ID and session key.
({String agentId, String sessionKey}) routeForThread(String threadKey) {
  if (threadKey == 'home') {
    return (
      agentId: 'creator-manager',
      sessionKey: 'agent:creator-manager:main',
    );
  }
  final parts = threadKey.split('/');
  final rawProjectId = parts.first.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
  final roleIndex = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
  final boundedRole = roleIndex.clamp(0, roleAgentIds.length - 1);
  final agentId = roleAgentIds[boundedRole];
  final projectHash = contentHash(rawProjectId).substring(0, 12);
  return (agentId: agentId, sessionKey: 'agent:$agentId:project-$projectHash');
}

class Workspace {
  final Database db;
  final String? dbPath;
  late Data data;
  String? _savedContent;

  /// Creator messages not yet read for preferences, and the clock that dates
  /// what is learned from them.
  final typed = <({String key, Data msg})>[];
  DateTime Function() readClock = DateTime.now;

  static Workspace disk(String dir) {
    Directory(dir).createSync(recursive: true);
    if (Platform.isWindows) {
      open.overrideFor(
        OperatingSystem.windows,
        () => DynamicLibrary.open('winsqlite3.dll'),
      );
    }
    finishRestore(dir);
    final path = '$dir/creator.sqlite';
    final db = sqlite3.open(path);
    try {
      db.execute('PRAGMA busy_timeout=5000');
      withUpgradeLock(dir, () => backUpBeforeUpgrade(db, dir));
      return Workspace(db, dbPath: path);
    } catch (_) {
      db.dispose();
      rethrow;
    }
  }

  Workspace(this.db, {this.dbPath}) {
    db.execute('PRAGMA secure_delete=ON');
    db.execute('PRAGMA journal_mode=WAL');
    db.execute('PRAGMA synchronous=NORMAL');
    db.execute('PRAGMA cache_size=-8000');
    db.execute('PRAGMA temp_store=MEMORY');
    db.execute('PRAGMA busy_timeout=5000');
    db.execute(
      'CREATE TABLE IF NOT EXISTS local_state (id INTEGER PRIMARY KEY, content TEXT NOT NULL)',
    );
    final r = db.select('SELECT content FROM local_state WHERE id=1');
    if (r.isEmpty) {
      data = _defaultState();
    } else {
      _savedContent = r.first['content'] as String;
      final decoded = jsonDecode(_savedContent!);
      if (decoded is! Map) throw StateError('Unrecognized workspace format');
      data = Map<String, dynamic>.from(decoded);
      _migrate();
      redactOldAudit();
    }
    data['auditPolicy'] = 2;
    applyForgotten();
  }

  static Data _defaultState() => {
    'schema': 2,
    'projects': <Data>[],
    'contentItems': <Data>[],
    'contentVariants': <Data>[],
    'contentRevisions': <Data>[],
    'workspaceAssets': <Data>[],
    'releaseIntents': <Data>[],
    'migrationState': {'version': 0, 'status': 'idle'},
    'threads': <String, dynamic>{},
    'tasks': <Data>[],
    'drafts': <String, dynamic>{},
    'profile': <String, dynamic>{},
    'metrics': <Data>[],
    'releases': <Data>[],
    'posts': <Data>[],
    'history': <Data>[],
    'memory': <Data>[],
    'approvals': <Data>[],
    'delegations': <Data>[],
    'routines': <Data>[],
    'artifacts': <Data>[],
    'audit': <Data>[],
    'sessionMap': <String, dynamic>{},
    'scroll': <String, dynamic>{},
    'chatMode': chatModeDirect,
    'activeOpenClawModel': '',
    'themeMode': 'auto',
    'keepWarmInTray': true,
    'goals': <Data>[],
    'roleModels': <String, dynamic>{},
    'roleNotes': <String, dynamic>{},
    'feedback': <Data>[],
    'experiments': <Data>[],
    'ideas': <Data>[],
    'accounts': <Data>[],
    'publications': <Data>[],
    'incidents': <Data>[],
    'standingRules': <Data>[],
    'handoffs': <Data>[],
    'captures': <Data>[],
    'publicationSchedules': <Data>[],
    'performance': <Data>[],
    'attachments': <Data>[],
    'streams': <Data>[],
    'sponsors': <Data>[],
    'collaborators': <Data>[],
    'connectors': <Data>[],
    'acceptanceNotes': <Data>[],
    'offerDailyBrief': true,
    'dailyBriefShownDate': '',
    'lastBriefAt': null,
    'lastSuccessfulModelAt': null,
    'lastSuccessfulRoute': null,
    'first': now(),
  };

  /// Non-destructive v1 -> v2 migration preserving all existing owner records,
  /// threads, preferences, and provider flags.
  void _migrate() {
    final schema = data['schema'];
    if (schema != 1 && schema != 2) {
      throw StateError('Unrecognized workspace format (schema=$schema)');
    }
    data['projects'] ??= <Data>[];
    data['contentItems'] ??= <Data>[];
    data['contentVariants'] ??= <Data>[];
    data['contentRevisions'] ??= <Data>[];
    data['workspaceAssets'] ??= <Data>[];
    data['releaseIntents'] ??= <Data>[];
    data['threads'] ??= <String, dynamic>{};
    data['tasks'] ??= <Data>[];
    data['drafts'] ??= <String, dynamic>{};
    data['profile'] ??= <String, dynamic>{};
    data['metrics'] ??= <Data>[];
    data['posts'] ??= <Data>[];
    data['history'] ??= <Data>[];
    data['memory'] ??= <Data>[];
    data['approvals'] ??= <Data>[];
    data['delegations'] ??= <Data>[];
    data['routines'] ??= <Data>[];
    data['artifacts'] ??= <Data>[];
    data['audit'] ??= <Data>[];
    data['sessionMap'] ??= <String, dynamic>{};
    data['scroll'] ??= <String, dynamic>{};
    data.remove('gatewayPort');
    data['activeOpenClawModel'] ??= '';
    data['themeMode'] ??= 'auto';
    data['keepWarmInTray'] ??= true;
    data['goals'] ??= <Data>[];
    for (final approval in approvals) {
      if (approval['requestedBy'] == 'goal-runner' &&
          approval['action'] == 'publish' &&
          approval['status'] == 'pending') {
        approval['status'] = 'superseded';
        approval['note'] = 'Legacy goal requires a fresh private review.';
        approval['resolvedAt'] = now();
      }
    }
    for (final g in goals.where((g) => g['status'] == 'running')) {
      g['status'] = 'interrupted';
      g['reason'] =
          'Interrupted by restart. Inspect existing files before retrying.';
      for (final step in (g['steps'] as List? ?? [])) {
        if (step['status'] == 'running') step['status'] = 'error';
      }
    }
    data['roleModels'] ??= <String, dynamic>{};
    data['roleNotes'] ??= <String, dynamic>{};
    data['feedback'] ??= <Data>[];
    data['experiments'] ??= <Data>[];
    data['releases'] ??= <Data>[];
    data['ideas'] ??= <Data>[];
    data['accounts'] ??= <Data>[];
    data['publications'] ??= <Data>[];
    data['incidents'] ??= <Data>[];
    data['standingRules'] ??= <Data>[];
    data['handoffs'] ??= <Data>[];
    data['captures'] ??= <Data>[];
    data['publicationSchedules'] ??= <Data>[];
    data['performance'] ??= <Data>[];
    data['attachments'] ??= <Data>[];
    data['streams'] ??= <Data>[];
    data['sponsors'] ??= <Data>[];
    data['collaborators'] ??= <Data>[];
    data['connectors'] ??= <Data>[];
    data['acceptanceNotes'] ??= <Data>[];
    data['offerDailyBrief'] ??= true;
    data['dailyBriefShownDate'] ??= '';
    data['lastBriefAt'] ??= '';
    for (final project in projects) {
      initializeProjectPolicy(project);
    }
    if (data['chatMode'] == null) {
      // Existing workspaces keep review-before-send until the owner changes it.
      data['chatMode'] = chatModeReview;
    }
    // Older builds copied a memory's first words into the history. Forgetting
    // the memory left that copy behind, so every such excerpt is removed.
    for (final row in rows('audit')) {
      final detail = row['detail'];
      if (row['action'] == 'memory_saved' &&
          detail is String &&
          detail.contains('): ')) {
        row['detail'] = detail.substring(0, detail.indexOf('): ') + 1);
      }
    }
    if (schema == 1) {
      data['schema'] = 2;
      recordAudit(
        actor: 'system',
        action: 'workspace_migrated',
        outcome: 'ok',
        detail:
            'Upgraded local schema v1 -> v2 while preserving existing records.',
      );
      save();
    }
  }

  /// Consistent SQLite snapshot backup (uses VACUUM INTO so WAL state is safe).
  void backupTo(String destinationPath) {
    final dest = File(destinationPath);
    if (dest.existsSync()) dest.deleteSync();
    dest.parent.createSync(recursive: true);
    final escaped = destinationPath.replaceAll("'", "''");
    db.execute("VACUUM INTO '$escaped'");
  }

  bool containsProtectedContent(String text) {
    final keys = (profile['private'] as String? ?? '')
        .toLowerCase()
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);
    return keys.any(text.toLowerCase().contains) ||
        RegExp(
          r'(?:sk-[\w-]{16,}|AIza[\w-]{20,}|gh[pousr]_[\w-]{20,}|-----BEGIN [\w ]*PRIVATE KEY-----|password\s*[:=])',
          caseSensitive: false,
        ).hasMatch(text);
  }

  Timer? _saveTimer;

  /// Coalesced background write for high-frequency edits (typing, drafts,
  /// scroll positions) so the UI thread never blocks on SQLite per frame.
  void scheduleSave([Duration delay = const Duration(milliseconds: 220)]) {
    _saveTimer?.cancel();
    _saveTimer = Timer(delay, () {
      _saveTimer = null;
      _commitSave();
    });
  }

  void _commitSave() {
    final content = jsonEncode(data);
    if (_savedContent == null) {
      db.execute('INSERT OR IGNORE INTO local_state(id,content) VALUES(1,?)', [
        content,
      ]);
    } else {
      db.execute('UPDATE local_state SET content=? WHERE id=1 AND content=?', [
        content,
        _savedContent,
      ]);
    }
    if (db.updatedRows != 1) {
      throw const UpgradeException(
        'Your data was changed by another window. Reopen this workspace before saving.',
      );
    }
    _savedContent = content;
  }

  void save() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _commitSave();
  }

  void dispose() {
    if (_saveTimer != null) {
      _saveTimer?.cancel();
      _saveTimer = null;
      _commitSave();
    }
    db.dispose();
  }

  List<Data> rows(String key) {
    final raw = data[key] ??= <Data>[];
    return (raw as List).cast<Data>();
  }

  List<Data> get projects => rows('projects');
  List<Data> get active => projects.where((p) => p['closed'] != true).toList();
  List<Data> get tasks => rows('tasks');
  List<Data> get memoryItems => rows('memory');
  List<Data> get approvals => rows('approvals');
  List<Data> get pendingApprovals =>
      approvals.where((a) => a['status'] == 'pending').toList();
  List<Data> get delegations => rows('delegations');
  List<Data> get routines => rows('routines');
  List<Data> get artifacts => rows('artifacts');
  List<Data> get auditLog => rows('audit');
  List<Data> get feedbackItems => rows('feedback');
  List<Data> get experiments => rows('experiments');
  List<Data> get goals => rows('goals');
  Data get profile => (data['profile'] ??= <String, dynamic>{}) as Data;

  bool get keepWarmInTray => data['keepWarmInTray'] != false;
  set keepWarmInTray(bool v) => data['keepWarmInTray'] = v;

  /// Smart reasoning effort mode: `auto` picks low for quick chat/follow-ups,
  /// medium for planning/scripts/drafts, and high for deep research/strategy.
  String get thinkingMode => (data['thinkingMode'] as String?) ?? 'auto';
  set thinkingMode(String v) =>
      data['thinkingMode'] = RegExp(r'^[a-z]{2,12}$').hasMatch(v) ? v : 'auto';

  /// Hark-style ambient sky mode: `auto` follows local clock seamlessly
  /// (dawn 5-6, morning 7-11, afternoon 12-16, dusk 17-19, night 20-4).
  String get skyMode => (data['themeMode'] as String?) ?? 'auto';
  set skyMode(String mode) => data['themeMode'] = mode;

  String resolveSkyPhase([DateTime? when]) {
    final mode = skyMode;
    if (mode == 'day' || mode == 'morning') return 'morning';
    if (mode == 'dawn' ||
        mode == 'afternoon' ||
        mode == 'dusk' ||
        mode == 'night') {
      return mode;
    }
    final time = when ?? DateTime.now();
    final place = data['skyPlace'];
    if (place is Map && place['lat'] is num && place['lon'] is num) {
      final lat = (place['lat'] as num).toDouble(),
          lon = (place['lon'] as num).toDouble();
      final height = sunElevation(time, lat, lon);
      final rising =
          sunElevation(time.add(const Duration(minutes: 5)), lat, lon) > height;
      if (height < -5) return 'night';
      if (height < 7) return rising ? 'dawn' : 'dusk';
      return rising ? 'morning' : 'afternoon';
    }
    final h = time.hour;
    if (h >= 5 && h < 7) return 'dawn';
    if (h >= 7 && h < 12) return 'morning';
    if (h >= 12 && h < 17) return 'afternoon';
    if (h >= 17 && h < 20) return 'dusk';
    return 'night';
  }

  bool get isDayTheme {
    final p = resolveSkyPhase();
    return p == 'morning' || p == 'afternoon';
  }

  set isDayTheme(bool dayMode) =>
      data['themeMode'] = dayMode ? 'morning' : 'night';

  Data createGoal({
    required String projectId,
    required String title,
    required List<Data> steps,
  }) {
    final rec = <String, dynamic>{
      'id': id(),
      'projectId': projectId,
      'title': clean(title),
      'status': 'ready',
      'steps': steps,
      'createdAt': now(),
      'updatedAt': now(),
    };
    goals.insert(0, rec);
    return rec;
  }

  String roleModelFor(int roleIdx) =>
      ((data['roleModels'] as Map?)?['$roleIdx'] as String?) ?? '';
  void setRoleModel(int roleIdx, String model) {
    final map = (data['roleModels'] ??= <String, dynamic>{}) as Map;
    if (model.trim().isEmpty) {
      map.remove('$roleIdx');
    } else {
      map['$roleIdx'] = model.trim();
    }
  }

  String roleNoteFor(int roleIdx) =>
      ((data['roleNotes'] as Map?)?['$roleIdx'] as String?) ?? '';
  void setRoleNote(int roleIdx, String note) {
    final map = (data['roleNotes'] ??= <String, dynamic>{}) as Map;
    if (note.trim().isEmpty) {
      map.remove('$roleIdx');
    } else {
      map['$roleIdx'] = note.trim();
    }
  }

  String get chatMode => (data['chatMode'] as String?) ?? chatModeDirect;
  set chatMode(String mode) {
    data['chatMode'] = mode;
    // Keep legacy flag aligned for backward visibility.
    data['reviewOnEnter'] = mode == chatModeReview;
  }

  String sessionKeyFor(String threadKey) {
    final map = data['sessionMap'] as Map;
    final existing = map[threadKey];
    if (existing is String && existing.isNotEmpty) return existing;
    final route = routeForThread(threadKey);
    map[threadKey] = route.sessionKey;
    return route.sessionKey;
  }

  String? threadKeyForSession(String sessionKey) {
    if (sessionKey == 'agent:creator-manager:main') return 'home';
    final map = data['sessionMap'] as Map;
    for (final e in map.entries) {
      if (e.value == sessionKey) return e.key.toString();
    }
    for (final p in projects) {
      for (final int roleIdx in effectiveProjectRoles(this, p).activeRoles) {
        final key = '${p['id']}/$roleIdx';
        if (routeForThread(key).sessionKey == sessionKey) return key;
      }
    }
    return null;
  }

  List<Data> messages(String key) {
    final threads = data['threads'] as Map;
    final raw = threads[key] ??= <Data>[];
    return (raw as List).cast<Data>();
  }

  Data add(
    String key,
    String body, {
    bool me = false,
    String? project,
    String? post,
    String? source,
    String? clientMessageId,
    String? idempotencyKey,
    String? runId,
    String? state,
    String? origin,
    String? delegationId,
    String? artifactId,
    String? approvalId,
    String? errorDetail,
    String? actionSummary,
    String? specialistThread,
    String? artifactPath,
    List<Data>? steps,
    List<Data>? sourceCards,
  }) {
    final msg = <String, dynamic>{
      'id': clientMessageId ?? id(),
      'at': now(),
      'body': body,
      'me': me,
      'project': ?project,
      'post': ?post,
      'source': ?source,
      'idempotencyKey': ?idempotencyKey,
      'runId': ?runId,
      'state': ?state,
      'origin': ?origin,
      'delegationId': ?delegationId,
      'artifactId': ?artifactId,
      'approvalId': ?approvalId,
      'errorDetail': ?errorDetail,
      'actionSummary': ?actionSummary,
      'specialistThread': ?specialistThread,
      'artifactPath': ?artifactPath,
      'steps': ?steps,
      'sourceCards': ?sourceCards,
    };
    messages(key).add(msg);
    if (me) typed.add((key: key, msg: msg));
    return msg;
  }

  Data? findMessageById(String key, String msgId) =>
      messages(key).where((m) => m['id'] == msgId).firstOrNull;

  Data? find(String? i) =>
      i == null
      ? null
      : i == HomeWork.id
      ? homeWorkIfAny
      : projects.where((p) => p['id'] == i).firstOrNull;

  static void initializeProjectPolicy(Data project) {
    project['policy'] ??= _mutableWorkspaceRecord(
      WorkspacePolicy.fromLegacyProject(project).toJson(),
    );
    final policy = WorkspacePolicy.fromLegacyProject(project);
    project['team'] ??= [0, if (policy.optionalResearchEnabled) 1];
  }

  bool setResearcherEnabled(Data project, bool enabled) {
    final policy = WorkspacePolicy.fromLegacyProject(project);
    if (policy.optionalResearchEnabled == enabled) return false;
    project['policy'] = policy
        .copyWith(
          optionalResearchEnabled: enabled,
          visibleRoles: [0, if (enabled) 1],
          retiredRoles: {
            ...policy.retiredRoles.where((role) => role != 1),
            2,
            3,
            4,
            5,
            6,
          }.toList(),
          policyVersion: policy.policyVersion + 1,
        )
        .toJson();
    project['team'] = [0, if (enabled) 1];
    if (!enabled) {
      for (final assignment in delegations.where(
        (record) =>
            record['projectId'] == project['id'] &&
            record['role'] == 1 &&
            const ['queued', 'running', 'waiting'].contains(record['status']),
      )) {
        assignment['status'] = 'cancelled';
        assignment['reason'] = 'Researcher disabled by the creator.';
        assignment['updatedAt'] = now();
      }
    }
    save();
    return true;
  }

  static int infer(String s) {
    if (RegExp(
      r'live\s*stream|livestream|twitch|obs|podcast',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 4;
    }
    if (RegExp(
      r'daily\s+content|daily\s+post|content\s+pipeline|automat',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 5;
    }
    final format = namedFormat(s);
    if (format == 'long_video') return 7;
    if (format == 'short_video' &&
        namedDestinations(s).any(const {'instagram', 'tiktok'}.contains) &&
        !namedDestinations(s).contains('youtube')) {
      return 6;
    }
    if (RegExp(
      'short|youtube|video|film|reel',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 0;
    }
    if (RegExp(
      'founder|post|social|linkedin|twitter',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 1;
    }
    if (RegExp(
      'review|analytics|audience|report',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 2;
    }
    return 3;
  }

  Data create(String name, String goal, int kind) {
    final existing = projects
        .where(
          (p) => clean(p['name']).toLowerCase() == clean(name).toLowerCase(),
        )
        .firstOrNull;
    if (existing != null) return existing;
    if (clean(name).isEmpty) throw ArgumentError('Name required');
    final boundedKind = kind.clamp(0, kinds.length - 1);
    final backlog = active.where((p) => p['backlog'] != true).length >= 3;
    final p = <String, dynamic>{
      'name': clean(name),
      'id': id(),
      'goal': goal.trim(),
      'kind': boundedKind,
      'team': [...teams[boundedKind]],
      'steps': <Data>[],
      'at': now(),
      'closed': false,
      'backlog': backlog,
    };
    initializeProjectPolicy(p);
    projects.insert(0, p);
    sessionKeyFor('${p['id']}/0');
    add(
      '${p['id']}/0',
      goal.trim().isEmpty
          ? 'Project created. What outcome should ${p["name"]} hit first?'
          : 'Brief saved.\n\n${goal.trim()}\n\nAdd milestones or ask for a plan to track progress.',
      source: 'Project manager',
      origin: 'system',
    );
    recordAudit(
      actor: 'creator',
      projectId: p['id'],
      action: 'project_created',
      outcome: 'ok',
      detail: 'Created ${p['name']} (${kinds[boundedKind]})',
    );
    return p;
  }

  static int? progress(Data p) {
    final steps = (p['steps'] as List?) ?? const [];
    if (steps.isEmpty) return null;
    return (100 * steps.where((s) => s['done'] == true).length / steps.length)
        .round();
  }

  static String status(Data p) {
    final n = progress(p);
    final steps = (p['steps'] as List?) ?? const [];
    final next = steps.where((s) => s['done'] != true).firstOrNull;
    return n == null
        ? 'Planning'
        : next == null
        ? 'All milestones complete'
        : '$n% complete · Next: ${next["text"]}';
  }

  Data? step(Data p, String title) {
    if (clean(title).isEmpty) return null;
    final s = <String, dynamic>{
      'id': id(),
      'text': clean(title),
      'done': false,
      'at': now(),
    };
    (p['steps'] as List).add(s);
    add(
      '${p['id']}/0',
      'Milestone added · ${clean(title)}',
      source: 'Project log',
      origin: 'system',
    );
    recordAudit(
      actor: 'creator',
      projectId: p['id'],
      action: 'milestone_added',
      outcome: 'ok',
      detail: clean(title),
    );
    return s;
  }

  void flip(Data p, Data s, {bool? value}) {
    s['done'] = value ?? !(s['done'] == true);
    s['doneAt'] = s['done'] == true ? now() : null;
    add(
      '${p['id']}/0',
      '${s['done'] ? 'Completed' : 'Reopened'} · ${s["text"]}\n${status(p)}',
      source: 'Project log',
      origin: 'system',
    );
    recordAudit(
      actor: 'creator',
      projectId: p['id'],
      action: s['done'] ? 'milestone_completed' : 'milestone_reopened',
      outcome: 'ok',
      detail: s['text'].toString(),
    );
  }

  Data? task(String text, {String? project, DateTime? due}) {
    if (clean(text).isEmpty) return null;
    final t = <String, dynamic>{
      'id': id(),
      'text': clean(text),
      'project': ?project,
      'due': due == null ? null : day(due),
      'done': false,
      'at': now(),
    };
    tasks.insert(0, t);
    recordAudit(
      actor: 'creator',
      projectId: project,
      action: 'task_added',
      outcome: 'ok',
      detail: clean(text),
    );
    return t;
  }

  void archiveProject(Data p, {required bool closed}) {
    if (closed) invalidateCutReviews(p, 'Project archived.');
    p['closed'] = closed;
    if (closed) {
      // Automatically pause project routines on archive.
      for (final r in routines.where((r) => r['projectId'] == p['id'])) {
        if (r['enabled'] == true) {
          r['enabled'] = false;
          r['pausedReason'] = 'Project archived';
        }
      }
      for (final schedule in rows('creatorSchedules').where(
        (row) =>
            row['kind'] == 'monitor' &&
            row['projectId'] == p['id'] &&
            row['enabled'] == true,
      )) {
        schedule
          ..['enabled'] = false
          ..['status'] = 'Stopped'
          ..['reason'] = 'Project archived';
      }
    }
    recordAudit(
      actor: 'creator',
      projectId: p['id'],
      action: closed ? 'project_archived' : 'project_reopened',
      outcome: 'ok',
      detail: p['name'].toString(),
    );
  }

  // --- Structured Memory (MEM-01 .. MEM-05) ---

  Data saveMemory({
    required String category,
    required String text,
    String source = 'Owner',
    String? projectId,
    bool isPrivate = false,
    String? supersedesId,
    String? expiresAt,
    String? reason,
  }) {
    final cleaned = clean(text);
    if (cleaned.isEmpty) throw ArgumentError('Memory text cannot be empty');
    final normalizedReason = reason?.trim().isNotEmpty == true
        ? clean(reason!)
        : null;
    final existing = supersedesId == null || supersedesId.isEmpty
        ? memoryItems
              .where(
                (m) =>
                    m['category'] == category &&
                    m['text'] == cleaned &&
                    m['source'] == source &&
                    m['projectId'] == projectId &&
                    m['private'] == isPrivate &&
                    m['status'] == 'active' &&
                    m['expiresAt'] ==
                        (expiresAt?.isNotEmpty == true ? expiresAt : null) &&
                    m['reason'] == normalizedReason,
              )
              .firstOrNull
        : null;
    if (existing != null) return existing;
    if (supersedesId != null && supersedesId.isNotEmpty) {
      final old = memoryItems.where((m) => m['id'] == supersedesId).firstOrNull;
      if (old != null) {
        if (old['projectId'] != projectId || old['status'] != 'active') {
          throw ArgumentError(
            'Only a current memory in the same scope can be replaced.',
          );
        }
        suppressOrigin(old);
        old['status'] = 'historical';
        old['replacedAt'] = now();
      }
    }
    final record = <String, dynamic>{
      'id': id(),
      'category': category,
      'text': cleaned,
      'source': source,
      'projectId': ?projectId,
      'scope': projectId == null ? 'global' : 'project',
      'private': isPrivate,
      'status': 'active',
      'supersedesId': ?supersedesId,
      if (expiresAt != null && expiresAt.isNotEmpty) 'expiresAt': expiresAt,
      'reason': ?normalizedReason,
      'createdAt': now(),
    };
    memoryItems.insert(0, record);
    recordAudit(
      actor: source,
      projectId: projectId,
      action: 'memory_saved',
      outcome: 'ok',
      // The memory's words never go into the history, so forgetting it leaves no copy.
      detail: '$category (${isPrivate ? 'private' : 'shared'}) ${record['id']}',
    );
    return record;
  }

  void forgetMemory(String memoryId) {
    final m = memoryItems.where((x) => x['id'] == memoryId).firstOrNull;
    if (m == null) return;
    recheckWorkUsing(memoryId);
    if (forgetPattern(m)) {
      _memoryChanged(m, 'memory_forgotten', narrows: true);
      return;
    }
    suppressOrigin(m);
    final linked = m['thread'] is String
        ? findMessageById(m['thread'], '${m['messageId']}')
        : null;
    if (linked != null) linked['body'] = Forgetting.removed;
    noteForgotten('${m['text']}');
    m['status'] = 'forgotten';
    m['text'] = '[Removed by owner]';
    m['forgottenAt'] = now();
    data['privacyEdits'] = ((data['privacyEdits'] as num?)?.toInt() ?? 0) + 1;
    for (final key in ['reason', 'field', 'evidence', 'choices', 'storyClass', 'preparesPrivately']) {
      m.remove(key);
    }
    purgeForgotten();
    recheckDependents(m);
    recordAudit(
      actor: 'creator',
      projectId: m['projectId']?.toString(),
      action: 'memory_forgotten',
      outcome: 'ok',
      detail: memoryId,
    );
  }

  List<Data> searchMemory({
    String query = '',
    String? projectId,
    bool includeHistorical = false,
    bool includePrivate = true,
  }) {
    final q = query.trim().toLowerCase();
    final nowDt = DateTime.now();
    return memoryItems.where((m) {
      if (m['status'] == 'forgotten') return false;
      if (!includeHistorical && m['status'] != 'active') return false;
      if (!includePrivate && (m['private'] == true || m['excluded'] == true)) {
        return false;
      }
      final exp = m['expiresAt']?.toString();
      if (exp != null && exp.isNotEmpty) {
        final expDt = DateTime.tryParse(exp);
        if (expDt != null && expDt.isBefore(nowDt)) return false;
      }
      // Enforce strict project scoping: a project cannot read another project's memory.
      if (projectId != null &&
          m['projectId'] != null &&
          m['projectId'] != projectId) {
        return false;
      }
      if (q.isEmpty) return true;
      final text = m['text'].toString().toLowerCase();
      final cat = m['category'].toString().toLowerCase();
      return text.contains(q) ||
          cat.contains(q) ||
          q.split(' ').any((w) => w.length > 2 && text.contains(w));
    }).toList();
  }

  // --- Approvals (REL-01 .. REL-05, SEC-01) ---

  Data createApproval({
    required String action,
    required String destination,
    required String contentVersion,
    required String preview,
    String? projectId,
    int? role,
    String actor = 'agent',
    String? releaseDigest,
  }) {
    final hash = contentHash(
      '$action|$destination|$contentVersion|$preview${releaseDigest ?? ''}',
    );
    final duplicate = approvals
        .where((a) => a['status'] == 'pending' && a['contentHash'] == hash)
        .firstOrNull;
    if (duplicate != null) return duplicate;

    final record = <String, dynamic>{
      'id': id(),
      'projectId': ?projectId,
      'role': ?role,
      'action': action,
      'destination': destination,
      'contentVersion': contentVersion,
      'contentHash': hash,
      'preview': preview,
      'releaseDigest': ?releaseDigest,
      'status': 'pending',
      'requestedBy': actor,
      'createdAt': now(),
      'expiresAt': DateTime.now()
          .add(const Duration(days: 7))
          .toIso8601String(),
    };
    approvals.insert(0, record);
    recordAudit(
      actor: actor,
      projectId: projectId,
      action: 'approval_requested',
      destination: destination,
      version: contentVersion,
      outcome: 'pending',
      detail: action,
    );
    return record;
  }

  String productionVersion(Data p) => contentHash(
    jsonEncode([p['name'], p['goal'], projectSources(p), projectShots(p)]),
  );
  String goalInputVersion(ContentItem item) => contentHash(
    jsonEncode([
      item.title,
      item.objective,
      item.stopPoint,
      item.format,
      item.targetDurationSec,
      item.sourceRefs,
      item.shots,
      item.reusableAssetRefs,
    ]),
  );
  String mediaVersion(List<String> paths) {
    final stamps = <String>[];
    for (final path in paths) {
      final stat = File(path).statSync();
      if (stat.type != FileSystemEntityType.file || stat.size <= 0) return '';
      stamps.add('$path|${stat.size}|${stat.modified.microsecondsSinceEpoch}');
    }
    return contentHash(stamps.join('\n'));
  }

  void invalidateCutReviews(Data project, String reason) {
    for (final goal in goals.where(
      (g) =>
          g['projectId'] == project['id'] &&
          g['status'] == 'awaiting_review' &&
          g['approvalId'] != null &&
          (project['closed'] == true ||
              g['itemId'] == null ||
              g['itemId'] == project['workingItemId'] ||
              g['legacyInputs'] == true),
    )) {
      goal['status'] = 'needs_input';
      goal['reason'] = reason;
      for (final a
          in pendingApprovals
              .where((a) => a['id'] == goal['approvalId'])
              .toList()) {
        a['status'] = 'superseded';
        a['note'] = reason;
        a['resolvedAt'] = now();
      }
    }
  }

  bool resolveApproval(
    String approvalId, {
    required bool approve,
    String? note,
  }) {
    final a = approvals.where((x) => x['id'] == approvalId).firstOrNull;
    if (a == null || a['status'] != 'pending') return false;
    final releases = ReleaseCoordinator(this);
    if (releaseIntent(approvalId) != null) {
      return approve
          ? releases.approveReleaseIntent(
              approvalId,
              fingerprint: a['approvalFingerprint'] as String? ?? '',
              note: note,
            )
          : releases.denyReleaseIntent(approvalId, note: note);
    }
    final goal = goals.where((g) => g['approvalId'] == approvalId).firstOrNull;
    if (goal != null && approve) {
      final project = find(goal['projectId']);
      final item = contentItem('${goal['itemId']}');
      final inputsChanged = goal['itemId'] == null
          ? project == null || goal['version'] != productionVersion(project)
          : item == null ||
                item.archived ||
                item.workspaceId != goal['projectId'] ||
                (goal['timelineJob'] == true
                    ? contentVariant(goal['variantId'])?.currentRevisionId != goal['revisionId'] ||
                        (project?['accountRef'] != goal['accountRef'])
                    : item.currentRevisionId != goal['revisionId']) ||
                goalInputVersion(item) != goal['inputVersion'] ||
                (goal['legacyInputs'] == true &&
                    (project == null ||
                        goal['legacyVersion'] != productionVersion(project)));
      if (project == null ||
          project['closed'] == true ||
          inputsChanged ||
          goal['fileVersion'] !=
              mediaVersion((goal['files'] as List).cast<String>())) {
        goal['status'] = 'needs_input';
        goal['reason'] =
            'Files or production inputs changed. Run the goal again.';
        a['status'] = 'superseded';
        a['resolvedAt'] = now();
        return false;
      }
    }
    final exp = DateTime.tryParse(a['expiresAt']?.toString() ?? '');
    if (approve && exp != null && exp.isBefore(DateTime.now())) {
      a['status'] = 'expired';
      if (goal != null) {
        goal['status'] = 'expired';
      }
      a['resolvedAt'] = now();
      return false;
    }
    if (goal != null) {
      goal['status'] = approve ? 'reviewed' : 'changes_requested';
      goal['updatedAt'] = now();
      (goal['steps'] as List).last['status'] = approve ? 'done' : 'blocked';
      if (!approve) goal['reason'] = 'Revise the cut and request a new review.';
    }
    a['status'] = approve ? 'approved' : 'denied';
    a['resolvedAt'] = now();
    if (note != null && note.isNotEmpty) a['note'] = note;
    recordAudit(
      actor: 'creator',
      projectId: a['projectId']?.toString(),
      action: approve ? 'approval_granted' : 'approval_denied',
      destination: a['destination']?.toString(),
      version: a['contentVersion']?.toString(),
      outcome: a['status'].toString(),
      detail: a['action'].toString(),
    );
    return true;
  }

  // --- Delegations ---

  Data createDelegation({
    required String fromThread,
    required String projectId,
    required int role,
    required String instruction,
  }) {
    final toThread = '$projectId/$role';
    // Guard against duplicate in-flight delegation with identical target + instruction.
    final dup = delegations
        .where(
          (d) =>
              d['toThread'] == toThread &&
              clean(d['instruction'].toString()).toLowerCase() ==
                  clean(instruction).toLowerCase() &&
              (d['status'] == 'queued' || d['status'] == 'running'),
        )
        .firstOrNull;
    if (dup != null) return dup;

    final taskRec = task(
      '${roles[role]}: ${clip(instruction, 90)}',
      project: projectId,
    );
    final record = <String, dynamic>{
      'id': id(),
      'taskId': taskRec?['id'],
      'fromThread': fromThread,
      'toThread': toThread,
      'projectId': projectId,
      'role': role,
      'instruction': instruction,
      'status': 'queued',
      'createdAt': now(),
      'updatedAt': now(),
    };
    delegations.insert(0, record);
    return record;
  }

  // --- Artifacts ---

  Data addArtifact({
    required String projectId,
    required int role,
    required String kind,
    required String title,
    String? path,
    String? postId,
    String? summary,
  }) {
    final project = find(projectId);
    final itemId = postId != null
        ? (rows('posts').where((p) => p['id'] == postId).firstOrNull?['itemId'])
        : (project == null ? null : workingRecord(project)?['id']);
    final existingCount = artifacts
        .where((a) => a['projectId'] == projectId && a['kind'] == kind)
        .length;
    final rec = <String, dynamic>{
      'id': id(),
      'projectId': projectId,
      'role': role,
      'kind': kind,
      'title': clean(title),
      'path': ?path,
      'postId': ?postId,
      'summary': ?summary,
      if (itemId != null) 'itemId': itemId,
      'version': existingCount + 1,
      'createdAt': now(),
    };
    artifacts.insert(0, rec);
    return rec;
  }

  // --- Audit log ---

  void recordAudit({
    required String actor,
    String? projectId,
    required String action,
    String? destination,
    String? version,
    required String outcome,
    String? detail,
    String? cost,
  }) {
    final list = rows('audit');
    list.insert(0, {
      'id': id(),
      'at': now(),
      'actor': actor,
      'projectId': ?projectId,
      'action': action,
      'destination': ?destination,
      'version': ?version,
      'outcome': outcome,
      if (detail != null) 'detail': auditSafe(clip(detail, 240)),
      'cost': ?cost,
    });
    if (list.length > 300) {
      list.removeRange(300, list.length);
    }
  }

  // --- YouTube Short Sources, Shots & Covers (VID-01..04) ---

  List<Data> projectSources(Data p) => activeInputs(p, 'sourceRefs', 'sources');
  List<Data> projectShots(Data p) => activeInputs(p, 'shots', 'shots');
  List<Data> projectCovers(Data p) {
    final key = workingRecord(p)?['id'];
    if (key == null) return ((p['covers'] ??= <Data>[]) as List).cast<Data>();
    return itemCovers(p, key as String);
  }

  List<Data> itemCovers(Data p, String key) =>
      ((((p['itemCovers'] ??= <String, dynamic>{}) as Map)[key] ??= <Data>[])
              as List)
          .cast<Data>();

  Data addProjectSource(
    Data p, {
    required String title,
    String url = '',
    String claim = '',
    String status = 'unverified',
    String note = '',
  }) {
    final item = <String, dynamic>{
      'id': id(),
      'title': clean(title),
      'url': url.trim(),
      'claim': claim.trim(),
      'status': const ['verified', 'disputed', 'unverified'].contains(status)
          ? status
          : 'unverified',
      'note': note.trim(),
      'at': now(),
    };
    projectSources(p).insert(0, item);
    addArtifact(
      projectId: p['id'].toString(),
      role: 1,
      kind: 'source',
      title: clean(title),
      summary: '${item["status"]} source',
    );
    return item;
  }

  void replaceProjectShots(Data p, List<Data> shots, {String by = 'Creator'}) {
    invalidateCutReviews(p, 'Shot list changed. Review a fresh cut.');
    final next = List<Data>.from(shots);
    projectShots(p)
      ..clear()
      ..addAll(next);
    syncShotRequests(p, role: by);
    addArtifact(
      projectId: p['id'].toString(),
      role: 4,
      kind: 'shot_list',
      title: '${p["name"]} shot list (${shots.length})',
      summary:
          '${shots.fold<int>(0, (s, x) => s + ((x["durationSec"] as num?)?.toInt() ?? 0))}s planned',
    );
    recordAudit(
      actor: 'creator',
      projectId: p['id'].toString(),
      action: 'shot_list_updated',
      outcome: 'ok',
      detail: '${shots.length} scenes',
    );
  }

  Data addProjectCover(
    Data p, {
    required String title,
    required String hook,
    String? path,
  }) {
    final item = <String, dynamic>{
      'id': id(),
      'title': clean(title),
      'hook': clean(hook),
      'path': ?path,
      'selected': projectCovers(p).isEmpty,
      'at': now(),
    };
    projectCovers(p).add(item);
    addArtifact(
      projectId: p['id'].toString(),
      role: 6,
      kind: 'cover',
      title: clean(title),
      path: path,
      summary: clip(hook, 80),
    );
    return item;
  }

  void selectProjectCover(Data p, String coverId) {
    invalidateCutReviews(p, 'Cover changed. Review a fresh cut.');
    for (final c in projectCovers(p)) {
      c['selected'] = c['id'] == coverId;
    }
    // Invalidate any pending release approval for this project when cover changes (ROL-05).
    for (final a in pendingApprovals.where(
      (x) =>
          x['projectId'] == p['id'] &&
          (x['action'] != 'review_cut' ||
              x['itemId'] == null ||
              x['itemId'] == p['legacyGoalItemId']),
    )) {
      a['status'] = 'superseded';
      a['note'] = 'Cover selection changed — review updated preview.';
      a['resolvedAt'] = now();
    }
  }

  // --- Audience Feedback & Experiments (RES-01..05) ---

  /// Turns a comment into one task and keeps the moment it mentions.
  Data taskFromFeedback(Data item) {
    final linked = tasks.where((t) => t['id'] == item['taskId']).firstOrNull;
    if (linked != null) return linked;
    final text = '${item['text']}';
    final at = RegExp(r'\b(?:\d{1,2}:)?\d{1,2}:[0-5]\d\b').firstMatch(text)?[0];
    final made = task(
      clip(
        '${at == null ? '' : '$at '}Check on ${item['channel']}: $text',
        200,
      ),
    )!;
    item['taskId'] = made['id'];
    save();
    return made;
  }

  Data addFeedback({
    required String channel,
    required String kind,
    required String text,
    String source = 'manual',
    String? date,
  }) {
    final cleaned = clean(text);
    // Deduplicate identical comments (RES-01).
    final dup = feedbackItems
        .where(
          (f) =>
              f['channel'] == channel &&
              clean(f['text'].toString()).toLowerCase() ==
                  cleaned.toLowerCase(),
        )
        .firstOrNull;
    if (dup != null) return dup;
    final rec = <String, dynamic>{
      'id': id(),
      'channel': channel,
      'kind': const ['question', 'complaint', 'request'].contains(kind)
          ? kind
          : 'request',
      'text': cleaned,
      'source': source,
      'date': date ?? day(DateTime.now()),
      'status': 'open',
      'at': now(),
    };
    feedbackItems.insert(0, rec);
    return rec;
  }

  Data addExperiment({
    required String channel,
    required String observation,
    required String hypothesis,
    required String experiment,
    String successSignal = '',
  }) {
    final rec = <String, dynamic>{
      'id': id(),
      'channel': channel,
      'observation': observation.trim(),
      'hypothesis': hypothesis.trim(),
      'experiment': experiment.trim(),
      'successSignal': successSignal.trim(),
      'status': 'proposed',
      'createdAt': now(),
    };
    experiments.insert(0, rec);
    return rec;
  }

  /// One total per channel and day, so saving it again replaces it.
  void recordMetric({
    required String channel,
    required DateTime on,
    required int count,
    required String source,
    bool rounded = false,
  }) {
    final key = day(on);
    rows('metrics')
      ..removeWhere((m) => m['day'] == key && m['channel'] == channel)
      ..add({
        'day': key,
        'channel': channel,
        'count': count,
        'source': source,
        if (rounded) 'rounded': true,
      });
    save();
  }

  /// Import channel metrics CSV (`date,channel,count` or `date,count` with defaultChannel).
  /// Deduplicates by `(day, channel)` and skips malformed rows safely.
  int importMetricsCsv(String csvText, {String? defaultChannel}) {
    final metricRows = rows('metrics');
    int imported = 0;
    for (final rawLine in const LineSplitter().convert(csvText)) {
      final line = rawLine.trim();
      if (line.isEmpty || line.toLowerCase().startsWith('date')) continue;
      final parts = line.split(',').map((s) => s.trim()).toList();
      if (parts.length < 2) continue;
      final d = DateTime.tryParse(parts[0]);
      if (d == null) continue;
      String? ch;
      int? count;
      if (parts.length >= 3) {
        final rawCh = parts[1].toLowerCase();
        ch = channels.where((c) => c.toLowerCase() == rawCh).firstOrNull;
        count = int.tryParse(parts[2]);
      } else {
        ch = defaultChannel;
        count = int.tryParse(parts[1]);
      }
      if (ch == null || count == null || count < 0) continue;
      final dateKey = day(d);
      metricRows.removeWhere((m) => m['day'] == dateKey && m['channel'] == ch);
      metricRows.add({
        'day': dateKey,
        'channel': ch,
        'count': count,
        'source': 'csv_import',
      });
      imported++;
    }
    return imported;
  }

  /// Generate weekly (7-day) or monthly (previous calendar month) factual summary (BRF-05).
  String periodicBrief({required bool monthly, DateTime? asOf}) {
    final ref = asOf ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    final DateTime start;
    final DateTime end;
    final String heading;
    if (monthly) {
      final firstThisMonth = DateTime(today.year, today.month, 1);
      end = firstThisMonth.subtract(const Duration(days: 1));
      start = DateTime(end.year, end.month, 1);
      heading =
          '## Monthly review · ${start.year}-${start.month.toString().padLeft(2, "0")}';
    } else {
      end = today.subtract(const Duration(days: 1));
      start = end.subtract(const Duration(days: 6));
      heading = '## Weekly review · ${day(start)} to ${day(end)}';
    }
    final lines = [heading];
    final posted = releases.where((r) {
      final on = day(publishedAt(r));
      return on.compareTo(day(start)) >= 0 && on.compareTo(day(end)) <= 0;
    }).toList();
    lines.add(
      posted.isEmpty
          ? 'No posts logged in this period.'
          : '${posted.length} post${posted.length == 1 ? '' : 's'} logged:',
    );
    for (final r in posted.take(5)) {
      lines.add('- ${r["channel"]} · ${clip(r["title"].toString(), 80)}');
    }
    final results = rows('metrics');
    if (results.isEmpty) lines.add('No data recorded in this period.');
    for (final ch in results.isEmpty ? const <String>[] : channels) {
      int sum = 0;
      int daysRecorded = 0;
      var rounded = false;
      for (
        var d = start;
        !d.isAfter(end);
        d = DateTime(d.year, d.month, d.day + 1)
      ) {
        final hit = results
            .where((r) => r['day'] == day(d) && r['channel'] == ch)
            .firstOrNull;
        if (hit != null) {
          sum += (hit['count'] as num).toInt();
          daysRecorded++;
          if (hit['rounded'] == true) rounded = true;
        }
      }
      final unit = ch == 'YouTube' ? 'views' : 'impressions';
      final totalDays = (end.difference(start).inHours / 24).round() + 1;
      if (daysRecorded == 0) {
        lines.add('- $ch · No data recorded ($totalDays days missing)');
      } else {
        lines.add(
          '- $ch · ${rounded ? 'about ' : ''}$sum $unit ($daysRecorded/$totalDays days recorded)',
        );
      }
    }
    final open = tasks.where((t) => t['done'] != true).toList();
    if (open.isNotEmpty || pendingApprovals.isNotEmpty) {
      lines.add('\n### Still to do');
      for (final a in pendingApprovals.take(3)) {
        lines.add('- Decide · ${a["action"]} · ${a["destination"]}');
      }
      for (final t in open.take(3)) {
        lines.add('- ${clip(t["text"].toString(), 90)}');
      }
    }
    final openFeedback = feedbackItems
        .where((f) => f['status'] == 'open')
        .toList();
    if (openFeedback.isNotEmpty) {
      lines.add('\n### Audience feedback (${openFeedback.length} open)');
      for (final f in openFeedback.take(3)) {
        lines.add(
          '• [${f["channel"]} ${f["kind"]}] ${clip(f["text"].toString(), 90)}',
        );
      }
    }
    final activeExp = experiments
        .where((e) => e['status'] != 'dismissed')
        .toList();
    if (activeExp.isNotEmpty) {
      lines.add('\n### Experiments (${activeExp.length})');
      for (final e in activeExp.take(2)) {
        lines.add(
          '• [${e["channel"]}] ${clip(e["experiment"].toString(), 90)} (${e["status"]})',
        );
      }
    }
    final samples = evidenceSummary(
      asOf: DateTime(
        end.year,
        end.month,
        end.day + 1,
      ).subtract(const Duration(microseconds: 1)),
      from: start,
    );
    if (samples.isNotEmpty) {
      lines.add('\n### Post checks · manual observations\n$samples');
    }
    return lines.join('\n');
  }

  // --- Comparable Window Channel Review (BRF-01..03) ---

  Map<String, dynamic> channelReview({
    String? channel,
    int windowDays = 7,
    DateTime? asOf,
  }) {
    final ref = asOf ?? DateTime.now();
    final todayDate = DateTime(ref.year, ref.month, ref.day);
    final results = rows('metrics');
    final targetChannels = channel == null ? channels : [channel];
    final report = <String, dynamic>{};
    for (final ch in targetChannels) {
      final currentDays = <String>[];
      final priorDays = <String>[];
      int currentSum = 0;
      int currentCount = 0;
      int priorSum = 0;
      int priorCount = 0;
      String? lastRecordedDay;
      for (int i = 1; i <= windowDays; i++) {
        final d = day(todayDate.subtract(Duration(days: i)));
        currentDays.add(d);
        final hit = results
            .where((r) => r['day'] == d && r['channel'] == ch)
            .firstOrNull;
        if (hit != null) {
          currentSum += (hit['count'] as num).toInt();
          currentCount++;
          lastRecordedDay ??= d;
        }
      }
      for (int i = windowDays + 1; i <= windowDays * 2; i++) {
        final d = day(todayDate.subtract(Duration(days: i)));
        priorDays.add(d);
        final hit = results
            .where((r) => r['day'] == d && r['channel'] == ch)
            .firstOrNull;
        if (hit != null) {
          priorSum += (hit['count'] as num).toInt();
          priorCount++;
        }
      }
      report[ch] = {
        'unit': ch == 'YouTube' ? 'views' : 'impressions',
        'windowDays': windowDays,
        'recordedDays': currentCount,
        'missingDays': windowDays - currentCount,
        'total': currentCount == 0 ? null : currentSum,
        'priorWindowRecordedDays': priorCount,
        'priorWindowTotal': priorCount == 0 ? null : priorSum,
        'comparable': currentCount == windowDays && priorCount == windowDays,
        'lastRecordedDay': lastRecordedDay,
        'source': 'manual_entry',
      };
    }
    return {
      'asOf': day(todayDate),
      'windowDays': windowDays,
      'channels': report,
    };
  }

  String brief([DateTime? when]) {
    final today = when ?? DateTime.now();
    final yesterday = day(DateTime(today.year, today.month, today.day - 1));
    final out = ['# Your brief · ${dateLabel(today)}'];
    final open = tasks.where((t) => t['done'] != true).toList();
    final approvalsCount = pendingApprovals.length;
    out.add(
      '${active.length} active project${active.length == 1 ? '' : 's'} · ${open.length} open task${open.length == 1 ? '' : 's'}'
      '${approvalsCount > 0 ? ' · $approvalsCount approval${approvalsCount == 1 ? '' : 's'} waiting' : ''}',
    );
    if (active.isNotEmpty) out.add('\n### Projects');
    for (final p in active.take(5)) {
      out.add('- **${p["name"]}** · ${status(p)}');
    }
    if (open.isNotEmpty) out.add('\n### Tasks');
    for (final t in open.take(3)) {
      out.add('- ${t["text"]}${t["due"] == null ? "" : " · ${t["due"]}"}');
    }
    final results = rows('metrics');
    if (results.isEmpty) {
      out.add(
        '\n### Yesterday ($yesterday) · Channel totals\nNo data recorded yet. Add your numbers in Channel review.',
      );
    } else {
      out.add('\n### Yesterday ($yesterday) · Channel totals');
    }
    for (final c in results.isEmpty ? const <String>[] : channels) {
      final r = results
          .where((r) => r['day'] == yesterday && r['channel'] == c)
          .firstOrNull;
      if (r == null) {
        final earlier =
            results
                .where(
                  (v) =>
                      v['channel'] == c &&
                      v['day'].toString().compareTo(yesterday) < 0,
                )
                .map((v) => v['day'].toString())
                .toList()
              ..sort();
        out.add(
          '- $c · No data${earlier.isEmpty ? " recorded" : " for yesterday · last entry ${earlier.last}"}',
        );
        continue;
      }
      final prior = results
          .where(
            (x) =>
                x['day'] ==
                    day(DateTime(today.year, today.month, today.day - 2)) &&
                x['channel'] == c,
          )
          .firstOrNull;
      final delta = prior == null
          ? null
          : (r['count'] as num) - (prior['count'] as num);
      out.add(
        '- $c · ${r['count']} ${c == "YouTube" ? "views" : "impressions"}${delta == null ? "" : " (${delta >= 0 ? '+' : ''}$delta vs previous day)"} · ${r["source"] == "csv_import" ? "CSV import" : "manual"}',
      );
    }
    final reviews = dueChecks(today);
    if (reviews.isNotEmpty) {
      out.add('\n### Post reviews due · ${reviews.length}');
      for (final item in reviews.take(3)) {
        out.add(
          '- ${item["channel"]} · ${nextCheck(item, today).label} · ${clip(item["title"], 60)}',
        );
      }
    }
    final samples = evidenceSummary(
      asOf: today,
      from: DateTime(today.year, today.month, today.day - 1),
      limit: 3,
    );
    if (samples.isNotEmpty) {
      out.add('\n### Recent post checks · manual\n$samples');
    }
    out.addAll(reportTail(today));
    return out.join('\n');
  }

  /// Deterministic command handler backed by [classifyMessage].
  /// Returns `'chat'` or `'greeting'` when the message MUST go to the AI
  /// (never hijacks substantive prompts with a brief!).
  String respond(String text, String key, Data? project, int role) {
    final intent = classifyMessage(
      text,
      inProject: project != null,
      activeProjectNames: active.map((p) => p['name'].toString()).toList(),
    );
    switch (intent.kind) {
      case MessageKind.createProject:
        final p = create(intent.name!, intent.body ?? '', infer(text));
        add(
          key,
          '${p["name"]} · ${p["closed"] == true ? "Archived" : status(p)}',
          project: p['id'],
          source: 'Workspace',
          origin: 'local',
        );
        return 'project';
      case MessageKind.task:
        task(intent.body!, project: project?['id']);
        add(
          key,
          'Added to your tasks · ${intent.body}',
          source: 'Workspace',
          origin: 'local',
        );
        return 'task';
      case MessageKind.milestone:
        if (project != null) {
          step(project, intent.body!);
          if (role != 0) {
            add(
              key,
              'Milestone saved to ${project["name"]}.',
              source: 'Workspace',
              origin: 'local',
            );
          }
          return 'step';
        }
        return 'chat';
      case MessageKind.status:
        final lowTarget = (intent.name ?? '').toLowerCase();
        final matches = lowTarget.isEmpty
            ? <Data>[]
            : active
                  .where(
                    (p) =>
                        lowTarget.contains(p['name'].toString().toLowerCase()),
                  )
                  .toList();
        if (matches.length > 1) {
          add(
            key,
            'Which project? ${matches.map((p) => p["name"]).join(", ")}',
            source: 'Workspace',
            origin: 'local',
          );
          return 'ask';
        }
        final target = matches.firstOrNull ?? project;
        if (target != null) {
          add(
            key,
            '${target["name"]} · ${status(target)}',
            project: target['id'],
            source: 'Workspace',
            origin: 'local',
          );
          return 'status';
        }
        add(key, brief(), source: 'Daily brief', origin: 'local');
        return 'status';
      case MessageKind.brief:
        add(
          key,
          todayReport(DateTime.now()),
          source: 'Daily brief',
          origin: 'local',
        );
        return 'brief';
      case MessageKind.help:
        add(
          key,
          'Ask anything naturally — your chosen AI handles conversations and follow-ups.\n\n'
          'Deterministic commands:\n'
          '• /brief (or “show my daily brief”)\n'
          '• /note <private text> — saves privately without sending to AI\n'
          '• Create a project called Bridge Short to explain Roman bridges\n'
          '• Task: record the opening\n'
          '• Milestone: Rough cut (inside a project)\n'
          '• Status Bridge Short',
          source: 'Creator Agent',
          origin: 'local',
        );
        return 'help';
      case MessageKind.privateNote:
        return 'note';
      case MessageKind.openProject:
        final match = active
            .where(
              (p) =>
                  p['name'].toString().toLowerCase() ==
                  (intent.name ?? '').toLowerCase(),
            )
            .firstOrNull;
        add(
          key,
          match == null
              ? 'No single project matched that name.'
              : 'Opening ${match["name"]}.',
          project: match?['id'],
          source: 'Workspace',
          origin: 'local',
        );
        return 'open';
      case MessageKind.greetingOnly:
        return 'greeting';
      case MessageKind.chat:
        return 'chat';
    }
  }

  String? repeated(String text, {bool Function(Data post)? where}) {
    Set<String> terms(String s) => s
        .toLowerCase()
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((w) => w.length > 3)
        .toSet();
    final a = terms(text);
    for (final post in rows('posts').where(where ?? (_) => true).take(20)) {
      final b = terms(post['source'].toString());
      if (clean(text).toLowerCase() ==
              clean(post['source'].toString()).toLowerCase() ||
          (a.length >= 3 &&
              b.isNotEmpty &&
              a.intersection(b).length / min(a.length, b.length) >= .65)) {
        return clip(post['source'].toString(), 70);
      }
    }
    return null;
  }

  Data post(
    String source,
    String x,
    String linked,
    String origin,
    String key, {
    String? projectId,
    String? angle,
    bool emitBubble = true,
  }) {
    return saveDrafts(
      source: source,
      drafts: {'X': x, 'LinkedIn': linked},
      origin: origin,
      key: key,
      projectId: projectId,
      angle: angle,
      emitBubble: emitBubble,
    );
  }

  String export() {
    // Export workspace state strictly excluding any OS vault / token material.
    return const JsonEncoder.withIndent('  ').convert(data);
  }
}
