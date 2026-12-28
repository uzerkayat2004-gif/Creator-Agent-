part of 'workspace.dart';

const kWorkspaceMigrationVersion = 2;
const workspaceRecoveryFolder = 'workspace-recovery';

String _migrationPath(String dir, String name) =>
    '$dir${Platform.pathSeparator}$name';

String? _storedWorkspace(Database db) =>
    db
            .select('SELECT content FROM local_state WHERE id=1')
            .firstOrNull?['content']
        as String?;

class _MigrationDigest implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

String _checksum(File file) {
  final digest = _MigrationDigest();
  final sink = sha256.startChunkedConversion(digest);
  final reader = file.openSync();
  try {
    while (true) {
      final bytes = reader.readSync(256 * 1024);
      if (bytes.isEmpty) break;
      sink.add(bytes);
    }
    sink.close();
    return digest.value.toString();
  } finally {
    reader.closeSync();
  }
}

Data _describeWorkspaceCopy(Database db) {
  if (db.select('PRAGMA integrity_check').any((r) => r.values.single != 'ok')) {
    throw const UpgradeException('The migration database copy is damaged.');
  }
  final state = jsonDecode(_storedWorkspace(db) ?? '{}') as Map;
  int count(String name) => (state[name] as List?)?.length ?? 0;
  return {
    'schemaVersion': db.select('PRAGMA user_version').single.values.single,
    'workspaceSchema': state['schema'],
    'counts': {
      'projects': count('projects'),
      'items': count('contentItems'),
      'messages': ((state['threads'] as Map?)?.values ?? const [])
          .whereType<List>()
          .fold(0, (n, rows) => n + rows.length),
    },
  };
}

Directory _stageCopy(String destination) {
  final dir = Directory(destination).absolute;
  final type = FileSystemEntity.typeSync(dir.path, followLinks: false);
  if (type != FileSystemEntityType.notFound &&
      (type != FileSystemEntityType.directory || dir.listSync().isNotEmpty)) {
    throw const UpgradeException('Choose a new or empty recovery folder.');
  }
  dir.parent.createSync(recursive: true);
  return dir.parent.createTempSync('.workspace-copy-');
}

void _installCopy(Directory stage, String destination) {
  final target = Directory(destination).absolute;
  if (target.existsSync()) target.deleteSync();
  stage.renameSync(target.path);
}

/// Backs up committed SQLite data without copying vault files or media.
Data createVerifiedBackup(Workspace ws, String backupDir) {
  final stage = _stageCopy(backupDir);
  try {
    final checkpoint = ws.db.select('PRAGMA wal_checkpoint(TRUNCATE)').single;
    if (checkpoint.values.first != 0) {
      throw const UpgradeException(
        'SQLite is busy. Close the other writer and retry.',
      );
    }
    final before = _storedWorkspace(ws.db);
    final file = File(_migrationPath(stage.path, 'creator.sqlite'));
    ws.db.execute('VACUUM INTO ?', [file.path]);
    final copy = sqlite3.open(file.path, mode: OpenMode.readOnly);
    late Data description;
    try {
      description = _describeWorkspaceCopy(copy);
      if (_storedWorkspace(copy) != before ||
          _storedWorkspace(ws.db) != before) {
        throw const UpgradeException(
          'The workspace changed during backup. Reopen it and retry.',
        );
      }
    } finally {
      copy.dispose();
    }
    final manifest = {
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      'sha256': _checksum(file),
      ...description,
    };
    File(_migrationPath(stage.path, 'manifest.json'))
        .writeAsStringSync(jsonEncode(manifest), flush: true);
    _installCopy(stage, backupDir);
    return manifest;
  } finally {
    if (stage.existsSync()) stage.deleteSync(recursive: true);
  }
}

/// A restore cannot overwrite an existing profile or its forgetting ledger.
Data restoreVerifiedBackup(String backupDir, String targetDir) {
  final stage = _stageCopy(targetDir);
  try {
    final manifest = jsonDecode(
      File(_migrationPath(backupDir, 'manifest.json')).readAsStringSync(),
    ) as Data;
    final copy = File(_migrationPath(backupDir, 'creator.sqlite'))
        .copySync(_migrationPath(stage.path, 'creator.sqlite'));
    if (_checksum(copy) != manifest['sha256']) {
      throw const UpgradeException(
        'The backup checksum does not match. Nothing was restored.',
      );
    }
    final db = sqlite3.open(copy.path, mode: OpenMode.readOnly);
    late Data description;
    try {
      description = _describeWorkspaceCopy(db);
    } finally {
      db.dispose();
    }
    if (description.entries.any(
      (e) => jsonEncode(manifest[e.key]) != jsonEncode(e.value),
    )) {
      throw const UpgradeException(
        'The backup manifest does not match the database.',
      );
    }
    final managed = Directory(backupDir).absolute.parent;
    var listed = false;
    if (managed.uri.pathSegments.where((s) => s.isNotEmpty).last ==
        workspaceRecoveryFolder) {
      final ledger = File(
        _migrationPath(managed.parent.path, 'forgotten.json'),
      );
      if (ledger.existsSync()) {
        ledger.copySync(_migrationPath(stage.path, 'forgotten.json'));
        listed = true;
      }
    }
    // Without that list the app says so the first time this copy opens.
    if (!listed) {
      File(_migrationPath(stage.path, 'forgotten.json')).writeAsStringSync('[{"missing":true}]', flush: true);
    }
    _installCopy(stage, targetDir);
    return {'verified': true, 'forgottenKept': listed, ...description, 'sha256': manifest['sha256']};
  } finally {
    if (stage.existsSync()) stage.deleteSync(recursive: true);
  }
}

class WorkspaceMigrator {
  WorkspaceMigrator(this.workspace);
  final Workspace workspace;

  Data get _state =>
      (workspace.data['migrationState'] as Data?) ??
      {'version': 0, 'status': 'idle'};

  String get _directory => File(
    workspace.dbPath ??
        (throw const UpgradeException('Migration requires a disk workspace.')),
  ).absolute.parent.path;

  String _copyPath(String label) => _migrationPath(
    _migrationPath(_directory, workspaceRecoveryFolder),
    '$label-${id()}',
  );

  bool run() => withUpgradeLock(_directory, () {
    final version = _state['version'] as int? ?? 0;
    if (version > kWorkspaceMigrationVersion) {
      throw const UpgradeException(
        'Open this workspace in a newer version of Creator Agent.',
      );
    }
    _checkWriter();
    if (version == kWorkspaceMigrationVersion &&
        _state['status'] == 'completed') {
      return false;
    }
    if (_state['status'] == 'in_progress' && _state['backupPath'] is String) {
      final path = _state['backupPath'] as String;
      final manifest = jsonDecode(
        File(_migrationPath(path, 'manifest.json')).readAsStringSync(),
      ) as Map;
      if (_checksum(File(_migrationPath(path, 'creator.sqlite'))) !=
          manifest['sha256']) {
        throw const UpgradeException(
          'The recovery copy is damaged. Migration did not resume.',
        );
      }
    } else {
      final path = _copyPath('before-v2');
      createVerifiedBackup(workspace, path);
      _write(() {
        workspace.data['migrationState'] = {
          ..._state,
          'version': version,
          'status': 'in_progress',
          'backupPath': path,
          'upgradedAt': null,
          'postUpgradeSnapshot': _state['postUpgradeSnapshot'],
        };
      });
    }
    _write(() {
      for (final project in workspace.projects) {
        _migrateProject(project);
      }
      _holdLegacyEffects();
      workspace.purgeForgotten();
      workspace.data['migrationState'] = {
        ..._state,
        'version': kWorkspaceMigrationVersion,
        'status': 'completed',
        'upgradedAt': now(),
      };
    });
    return true;
  });

  void _checkWriter() {
    if (_storedWorkspace(workspace.db) != workspace._savedContent) {
      throw const UpgradeException(
        'The workspace was changed by another window. Reopen it before migrating.',
      );
    }
  }

  void _write(void Function() update) {
    final ws = workspace;
    final before = jsonEncode(ws.data);
    final persisted = ws._savedContent;
    ws.db.execute('BEGIN IMMEDIATE');
    try {
      _checkWriter();
      update();
      ws.save();
      ws.db.execute('COMMIT');
    } catch (_) {
      ws.db.execute('ROLLBACK');
      ws.data = jsonDecode(before) as Data;
      ws._savedContent = persisted;
      rethrow;
    }
  }

  void _restrictRoster(Data project) {
    final policy = WorkspacePolicy.fromLegacyProject(project);
    final research = policy.optionalResearchEnabled;
    final roles = [0, if (research) 1];
    project['team'] = roles;
    project['policy'] = policy
        .copyWith(
          visibleRoles: roles,
          retiredRoles: {
            ...policy.retiredRoles.where((role) => role != 1),
            2,
            3,
            4,
            5,
            6,
          }.toList(),
        )
        .toJson();
  }

  void _migrateProject(Data project) {
    final ws = workspace;
    _restrictRoster(project);
    final policy = WorkspacePolicy.fromLegacyProject(project);
    final pid = policy.workspaceId;
    if (project.containsKey('previousWork')) return;
    final artifacts = ws.artifacts.where((a) => a['projectId'] == pid).toList();
    final drafts = ws.data['drafts'] as Map;
    final past = <Data>[
      for (final a in artifacts)
        {
          'kind': 'artifact',
          'label': a['title'],
          'artifactId': a['id'],
          'privacy': 'private',
        },
      for (final key in drafts.keys.whereType<String>())
        if (key.startsWith('$pid/') &&
            (drafts[key]?.toString().trim().isNotEmpty ?? false))
          {
            'kind': 'draft',
            'label': 'Saved draft · $key',
            'thread': key,
            'privacy': 'private',
          },
      for (final a in ws.approvals.where(
        (a) => a['projectId'] == pid && ws.releaseIntent('${a['id']}') == null,
      ))
        {
          'kind': 'approval',
          'label': 'Earlier approval · ${a['action']}',
          'approvalId': a['id'],
          'privacy': 'private',
        },
    ];
    final files = _legacyFiles(pid, artifacts);
    past.addAll(files.map((f) => {...f, 'privacy': 'private'}));
    final shots = (project['shots'] as List?)?.whereType<Data>().toList() ?? [];
    final script = project['script'];
    final videos = files
        .where(
          (f) => RegExp(
            r'\.(mp4|webm|mov)$',
            caseSensitive: false,
          ).hasMatch('${f['path']}'),
        )
        .length;
    final clear =
        policy.kind == 'YouTube Short' &&
        videos <= 1 &&
        artifacts.every((a) => a['postId'] == null) &&
        (shots.isNotEmpty ||
            script is String && script.trim().isNotEmpty ||
            videos == 1);
    if (!clear && (shots.isNotEmpty || script != null)) {
      past.add({
        'kind': 'production',
        'label': 'Earlier script and scenes',
        'privacy': 'private',
      });
    }
    project['previousWork'] = past;
    if (!clear || ws.itemsForWorkspace(pid, includeArchived: true).isNotEmpty) {
      return;
    }
    final key = contentHash('legacy-workspace-item|$pid');
    final itemId = 'legacy-$key',
        variantId = 'legacy-variant-$key',
        revisionId = 'legacy-revision-$key';
    final at = project['at']?.toString() ?? '';
    const destination = 'YouTube';
    void insert(String collection, Data record) {
      final rows = ws.rows(collection);
      if (rows.every((row) => row['id'] != record['id'])) {
        rows.add(jsonDecode(jsonEncode(record)) as Data);
      }
    }

    insert(
      'contentItems',
      ContentItem(
        id: itemId,
        workspaceId: pid,
        title: '${project['name'] ?? 'Previous video'}',
        objective: '${project['goal'] ?? ''}',
        format: policy.kind,
        sourceRefs:
            (project['sources'] as List?)?.whereType<Data>().toList() ?? [],
        shots: shots,
        currentRevisionId: revisionId,
        activeVariantIds: {destination: variantId},
        createdAt: at,
        updatedAt: at,
      ).toJson(),
    );
    insert(
      'contentVariants',
      ContentVariant(
        id: variantId,
        itemId: itemId,
        workspaceId: pid,
        destination: destination,
        currentRevisionId: revisionId,
        revisionIds: [revisionId],
        createdAt: at,
        updatedAt: at,
      ).toJson(),
    );
    insert(
      'contentRevisions',
      ContentRevision(
        id: revisionId,
        itemId: itemId,
        variantId: variantId,
        workspaceId: pid,
        destination: destination,
        version: 1,
        content: {'script': ?script, 'shots': shots},
        assetChecksums: {
          for (final f in files)
            if (f['sha256'] is String)
              WorkspaceContractCompat.canonicalAssetPath(f['path'] as String):
                  f['sha256'] as String,
        },
        verificationResults: {'legacyOutputs': files},
        changeNotes: 'Migrated private video; old outputs are historical, not approved for release.',
        approvalState: PublicationState.privateReview,
        createdAt: at,
      ).toJson(),
    );
  }

  List<Data> _legacyFiles(String pid, List<Data> artifacts) {
    String fileKey(String path) => Platform.isWindows
        ? WorkspaceContractCompat.canonicalAssetPath(path)
        : path;
    final rows = <String, Data>{
      for (final a in artifacts)
        if (a['path'] case final String path)
          fileKey(path): {
            'kind': 'file',
            'label': a['title'],
            'path': path,
            'sha256': ?a['sha256'],
          },
    };
    final root = Directory(
      _migrationPath(
        _migrationPath(_directory, 'Outputs'),
        pid.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_'),
      ),
    );
    if (FileSystemEntity.typeSync(root.path, followLinks: false) ==
        FileSystemEntityType.directory) {
      Iterable<File> oldFiles(Directory dir) sync* {
        for (final entry in dir.listSync(followLinks: false)) {
          if (entry is File) yield entry;
          if (entry is Directory &&
              entry.uri.pathSegments.where((s) => s.isNotEmpty).last !=
                  'items') {
            yield* oldFiles(entry);
          }
        }
      }

      for (final f in oldFiles(root)) {
        final path = f.absolute.path;
        final row = rows.putIfAbsent(
          fileKey(path),
          () => {'kind': 'file', 'label': f.uri.pathSegments.last, 'path': path},
        );
        row['path'] = path;
        row['sha256'] ??= _checksum(f);
      }
    }
    return rows.values.toList();
  }

  void _holdLegacyEffects() {
    final ws = workspace;
    bool scopeOkay(Data row) {
      final thread = row['thread'] ?? row['threadKey'];
      final pid = row['projectId'];
      final role = row['role'] ?? row['roleIndex'] ?? row['roleIdx'];
      if (role != null && role != 0 && role != '0') return false;
      if (thread == 'home') return pid == null;
      final p = ws.find(pid?.toString() ?? thread?.toString().split('/').first);
      if (p == null ||
          p['closed'] == true ||
          thread != null && thread != '${p['id']}/0') {
        return false;
      }
      return row['itemId'] is String &&
          ws.contentItem(row['itemId'])?.workspaceId == p['id'];
    }

    for (final key in [
      'creatorSchedules',
      'routines',
      'publicationSchedules',
      'automations',
    ]) {
      for (final row in ws.rows(key)) {
        if (key != 'publicationSchedules' &&
            scopeOkay(row) &&
            row['status'] != 'Dispatching' &&
            row['lastStatus'] != 'sending') {
          continue;
        }
        row['migrationPreviousStatus'] ??= row['status'] ?? row['lastStatus'];
        row['status'] = 'paused_migration';
        row['enabled'] = false;
        if (row['decision'] != null) {
          row['migrationPreviousDecision'] = row.remove('decision');
        }
        row['pausedReason'] =
            'Review workspace, item and destination before resuming.';
      }
    }
    for (final a in ws.approvals) {
      if (!{'pending', 'approved'}.contains(a['status']) ||
          ws.releaseIntent('${a['id']}') != null) {
        continue;
      }
      a['migrationPreviousStatus'] = a['status'];
      a['status'] = 'held_migration';
    }
    for (final key in ['delegations', 'publications']) {
      for (final row in ws.rows(key)) {
        if (!{
          'queued',
          'pending',
          'running',
          'sending',
          'started',
          'approved',
        }.contains(row['status'])) {
          continue;
        }
        row['migrationPreviousStatus'] = row['status'];
        row['status'] = 'held_migration';
      }
    }
  }

  /// Preserves the forward database independently rather than overwriting it
  /// with a lossy inverse migration.
  String snapshotForDowngrade() => withUpgradeLock(_directory, () {
    if (_state['version'] != kWorkspaceMigrationVersion ||
        _state['status'] != 'completed') {
      throw const UpgradeException(
        'Complete workspace migration before preparing a downgrade.',
      );
    }
    _write(() => workspace.purgeForgotten());
    final snapshot = _copyPath('forward-v2');
    createVerifiedBackup(workspace, snapshot);
    _write(
      () => workspace.data['migrationState'] = {
        ..._state,
        'postUpgradeSnapshot': snapshot,
      },
    );
    return snapshot;
  });

  bool resumeForward() {
    final changed = run();
    withUpgradeLock(_directory, () {
      _write(() {
        workspace.purgeForgotten();
        for (final p in workspace.projects) {
          _restrictRoster(p);
        }
      });
    });
    return changed;
  }
}

String prepareDowngrade(Workspace ws) =>
    WorkspaceMigrator(ws).snapshotForDowngrade();
bool recoverForward(Workspace ws) => WorkspaceMigrator(ws).resumeForward();

bool researcherEnabledForProject(Data project) {
  final policy = WorkspacePolicy.fromLegacyProject(project);
  return project['closed'] != true &&
      policy.optionalResearchEnabled;
}

final class EffectiveProjectRoles {
  const EffectiveProjectRoles({
    required this.activeRoles,
    required this.historicalRoles,
  });

  final List<int> activeRoles;
  final List<int> historicalRoles;
}

EffectiveProjectRoles effectiveProjectRoles(Workspace ws, Data project) {
  final migrationStatus =
      (ws.data['migrationState'] as Map?)?['status']?.toString();
  final legacyRoster = project['policy'] == null &&
      project['workspacePolicy'] == null &&
      migrationStatus != 'completed';
  final active = legacyRoster
      ? ((project['team'] as List? ?? const [])
            .whereType<num>()
            .map((role) => role.toInt())
            .where((role) => role >= 0 && role <= 6)
            .toSet()
            .toList()
          ..sort())
      : <int>[0, if (researcherEnabledForProject(project)) 1];
  return EffectiveProjectRoles(
    activeRoles: List.unmodifiable(active),
    historicalRoles: List.unmodifiable([
      for (var role = 1; role <= 6; role++)
        if (!active.contains(role)) role,
    ]),
  );
}

bool isHistoricalSpecialistThread(Workspace ws, String threadKey) {
  final parts = threadKey.split('/');
  if (parts.length != 2) return false;
  final role = int.tryParse(parts.last);
  final project = ws.find(parts.first);
  if (project == null || role == null || role < 1 || role > 6) return false;
  return effectiveProjectRoles(ws, project).historicalRoles.contains(role);
}

List<String> historicalSpecialistThreads(Workspace ws, String workspaceId) => [
  for (final key in (ws.data['threads'] as Map).keys.whereType<String>())
    if (key.startsWith('$workspaceId/') &&
        isHistoricalSpecialistThread(ws, key))
      key,
];

Data continueWithManager(
  Workspace ws,
  String historicalThreadKey, {
  String? targetItemId,
}) {
  if (!isHistoricalSpecialistThread(ws, historicalThreadKey)) {
    throw ArgumentError('Choose a historical specialist thread.');
  }
  final pid = historicalThreadKey.split('/').first;
  final project = ws.find(pid)!;
  final item = targetItemId == null ? null : ws.contentItem(targetItemId);
  if (project['closed'] == true ||
      (targetItemId != null &&
          (item == null || item.workspaceId != pid || item.archived))) {
    throw ArgumentError('Choose an active item in this workspace.');
  }
  final allowed = ws
      .recallable(historicalThreadKey)
      .where(
        (m) =>
            m['private'] != true &&
            m['excluded'] != true &&
            !ws.carriesForgotten(m['body']) &&
            (m['itemId'] == null || m['itemId'] == targetItemId),
      );
  final excerpts = allowed.toList().reversed.take(3).toList().reversed;
  final summary = [
    'Continued from private workspace history${item == null ? '' : ' · ${item.title}'}.',
    for (final m in excerpts) '• ${clip(m['body'].toString(), 240)}',
    if (excerpts.isEmpty) 'No shareable context was found.',
  ].join('\n');
  final message = ws.add(
    '$pid/0',
    summary,
    source: 'Workspace history',
    origin: 'local',
  )..['fromHistory'] = historicalThreadKey;
  if (item != null) message['itemId'] = item.id;
  ws.save();
  return message;
}

({String? skillId, String? clarification, String request})?
resolveLegacyCommandOrMention(String input) {
  const skills = {
    'editor': 'hyperframes-shorts',
    'designer': 'cover-design',
    'producer': 'shot-requests',
    'social': 'founder-voice',
    'research': 'youtube-shorts-research',
    'script': 'shot-requests',
    'render': 'hyperframes-shorts',
    'cover': 'cover-design',
  };
  final text = input.trim();
  final prefix = RegExp(
    r'^[/@]([a-z]+)(?=\s|$)',
    caseSensitive: false,
  ).firstMatch(text);
  if (prefix == null) return null;
  final alias = prefix.group(1)!.toLowerCase();
  final skill = skills[alias];
  final request = text.substring(prefix.end).trim();
  if (alias == 'help' ||
      alias == 'analyst' ||
      skill != null &&
          RegExp(
            r'^[/@][a-z]+(?=\s|$)',
            caseSensitive: false,
          ).hasMatch(request)) {
    return (
      skillId: null,
      clarification: 'Which task should the manager handle? Name one workspace item and the result you want.',
      request: request,
    );
  }
  if (skill == null) return null;
  return (
    skillId: skill,
    clarification: request.isEmpty
        ? 'What should the manager do with ${skill.replaceAll('-', ' ')}? Name the item and the result you want.'
        : null,
    request: request,
  );
}
