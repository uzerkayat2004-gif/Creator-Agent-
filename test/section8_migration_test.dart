import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/upgrade_backup.dart';
import 'package:creator_agent/platform/phone_sync.dart';
import 'package:creator_agent/tools/skill.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

void main() {
  late Directory root;
  late Workspace ws;
  String folder(String name) => '${root.path}/$name';

  setUp(() {
    root = (Directory(
      'build',
    )..createSync()).createTempSync('section8-').absolute;
    ws = Workspace.disk(folder('source'));
  });
  tearDown(() {
    ws.dispose();
    root.deleteSync(recursive: true);
  });

  Data legacy(String name, {int kind = 0}) {
    final p = ws.create(name, 'Synthetic legacy workspace', kind);
    p.remove('policy');
    p['team'] = [0, 1, 4, 5, 6];
    ws.data['migrationState'] = {'status': 'legacy'};
    return p;
  }

  void reopen() {
    ws.dispose();
    ws = Workspace.disk(folder('source'));
  }

  test(
    'verified WAL copy preserves committed SQLite tables, counts and messages',
    () {
      final project = legacy('One profile');
      final pid = project['id'] as String;
      ws.createContentItem(workspaceId: pid, title: 'Existing content');
      ws.add('$pid/5', 'Synthetic history', clientMessageId: 'history-one');
      ws.db.execute('PRAGMA wal_autocheckpoint=0');
      expect(ws.db.select('PRAGMA journal_mode').single.values.single, 'wal');
      ws.db.execute('CREATE TABLE fixture_runs (id TEXT PRIMARY KEY)');
      ws.db.execute('BEGIN IMMEDIATE');
      ws.db.execute("INSERT INTO fixture_runs VALUES ('wal-only')");
      ws.save();
      ws.db.execute('COMMIT');
      expect(File('${ws.dbPath}-wal').lengthSync(), greaterThan(0));

      final backup = createVerifiedBackup(ws, folder('backup'));
      final restored = restoreVerifiedBackup(
        folder('backup'),
        folder('restored'),
      );
      expect(restored['verified'], isTrue);
      expect(restored['sha256'], backup['sha256']);
      expect(backup['counts'], {'projects': 1, 'items': 1, 'messages': 2});
      final copy = sqlite3.open(folder('restored/creator.sqlite'));
      try {
        expect(
          copy.select('PRAGMA integrity_check').single.values.single,
          'ok',
        );
        expect(
          copy.select('SELECT id FROM fixture_runs').single['id'],
          'wal-only',
        );
        expect(
          copy.select('SELECT content FROM local_state').single['content'],
          ws.db.select('SELECT content FROM local_state').single['content'],
        );
      } finally {
        copy.dispose();
      }
      expect(
        () => restoreVerifiedBackup(folder('backup'), folder('source')),
        throwsA(isA<UpgradeException>()),
      );
      File(folder('backup/creator.sqlite')).writeAsStringSync('tampered');
      expect(
        () => restoreVerifiedBackup(folder('backup'), folder('damaged')),
        throwsA(isA<UpgradeException>()),
      );
      expect(Directory(folder('damaged')).existsSync(), isFalse);
    },
  );

  test('optional Researcher is active only when the project enables it', () {
    final enabled = ws.create('Research enabled', 'Synthetic goal', 0);
    final enabledId = enabled['id'] as String;
    expect(enabled['team'], [0]);
    expect(isHistoricalSpecialistThread(ws, '$enabledId/1'), isFalse);

    final disabled = ws.create('Research disabled', 'Synthetic goal', 1);
    final disabledId = disabled['id'] as String;
    disabled['team'] = [0, 1];
    disabled['policy'] = WorkspacePolicy.fromLegacyProject(disabled)
        .copyWith(
          optionalResearchEnabled: false,
          visibleRoles: [0, 1],
          retiredRoles: [],
        )
        .toJson();
    expect(isHistoricalSpecialistThread(ws, '$disabledId/1'), isTrue);
  });

  test('migration compatibility inspection leaves legacy data unchanged', () {
    final project = ws.create('History Shorts', 'Private goal', 0);
    project['team'] = [0];
    project['sources'] = [
      for (var index = 0; index < 9; index++)
        {
          'id': 'legacy-source-$index',
          'title': 'Inherited source $index',
          'url': 'https://example.org/source-$index',
          'status': 'unverified',
        },
    ];
    project['policy'] = WorkspacePolicy.fromLegacyProject(project)
        .copyWith(optionalResearchEnabled: true, visibleRoles: [0, 1])
        .toJson();
    ws.rows('delegations').add({
      'id': 'interrupted-historical',
      'projectId': project['id'],
      'role': 1,
      'status': 'interrupted',
      'instruction': 'Historical public research',
    });
    final before = jsonEncode({
      'project': project,
      'delegations': ws.rows('delegations'),
    });

    expect(effectiveProjectRoles(ws, project).activeRoles, [0, 1]);
    expect(project['team'], [0]);
    expect(project['sources'], hasLength(9));
    expect(project['sources'], everyElement(containsPair('status', 'unverified')));
    expect(ws.delegations.single['status'], 'interrupted');
    expect(
      jsonEncode({
        'project': project,
        'delegations': ws.rows('delegations'),
      }),
      before,
    );
  });

  test('similar projects stay separate; one video maps with original bytes and ambiguous work stays private', () {
    final first = legacy('History shorts');
    final second = legacy('Older project')..['name'] = 'History Shorts';
    final firstId = first['id'] as String;
    final secondId = second['id'] as String;
    first['shots'] = [
      {'title': 'Opening scene', 'seconds': 5},
    ];
    first['script'] = 'One short story';
    final video = File(folder('source/Outputs/$firstId/cut.mp4'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('synthetic video bytes');
    final hash = sha256.convert(video.readAsBytesSync()).toString();
    final mixedPath = video.path
        .replaceAll('\\', '/')
        .replaceFirst('/Outputs/', r'\Outputs/');
    if (Platform.isWindows) {
      ws.addArtifact(
        projectId: firstId,
        role: 5,
        kind: 'video',
        title: 'Earlier cut',
        path: mixedPath,
      );
    }
    for (final name in ['version-a.mp4', 'version-b.mp4']) {
      File(folder('source/Outputs/$secondId/$name'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('synthetic $name');
    }
    (ws.data['drafts'] as Map)['$secondId/6'] = 'Unassigned draft';
    final approval = ws.createApproval(
      action: 'publish',
      destination: 'YouTube',
      contentVersion: 'legacy-v1',
      preview: 'Earlier preview',
      projectId: secondId,
    );
    ws.rows('creatorSchedules').addAll([
      {
        'id': 'old-editor',
        'thread': '$firstId/5',
        'enabled': true,
        'status': 'Dispatching',
        'occurrence': 'old',
      },
      {
        'id': 'old-manager',
        'thread': '$firstId/0',
        'enabled': true,
        'status': 'Scheduled',
      },
      {'id': 'home', 'thread': 'home', 'enabled': true, 'status': 'Scheduled'},
    ]);
    ws.save();
    reopen();
    expect(WorkspaceMigrator(ws).run(), isTrue);
    expect(
      ws.projects.map((p) => p['id']),
      unorderedEquals([firstId, secondId]),
    );
    expect(ws.find(firstId)!['team'], [0, 1]);
    expect(ws.find(secondId)!['team'], [0, 1]);
    final item = ws.itemsForWorkspace(firstId).single;
    final variant = ws.contentVariant(item.activeVariantIds.values.single)!;
    final revision = ws.revisionsForVariant(variant.id).single;
    expect(item.privacy, 'private');
    expect(revision.version, 1);
    expect(revision.approvalState, PublicationState.privateReview);
    expect(revision.assetChecksums, {
      WorkspaceContractCompat.canonicalAssetPath(video.path): hash,
    });
    expect(revision.checksumForAsset(video.path), hash);
    expect(revision.checksumForAsset(mixedPath), hash);
    expect(revision.checksumForAsset('${video.path}.missing'), isNull);
    final oldRevision = ContentRevision.fromJson({
      ...revision.toJson(),
      'assetChecksums': {mixedPath: hash},
    });
    expect(oldRevision.checksumForAsset(video.path), hash);
    expect(oldRevision.toJson()['assetChecksums'], {mixedPath: hash});
    expect(video.readAsStringSync(), 'synthetic video bytes');
    expect(
      Directory(folder('source/Outputs/$firstId/items')).existsSync(),
      isFalse,
    );
    expect(ws.itemsForWorkspace(secondId), isEmpty);
    final past = (ws.find(secondId)!['previousWork'] as List).cast<Data>();
    expect(
      past.map((p) => p['kind']),
      unorderedEquals(['draft', 'approval', 'file', 'file']),
    );
    expect(past.map((p) => p['privacy']).toSet(), {'private'});
    expect((ws.data['drafts'] as Map)['$secondId/6'], 'Unassigned draft');
    expect(ws.approvals.single['id'], approval['id']);
    expect(ws.approvals.single['preview'], 'Earlier preview');
    expect(ws.approvals.single['status'], 'held_migration');
    expect(ws.rows('creatorSchedules').map((j) => j['status']), [
      'paused_migration',
      'paused_migration',
      'Scheduled',
    ]);
    expect(ws.rows('creatorSchedules').first['occurrence'], 'old');
    final before = jsonEncode(ws.data);
    expect(WorkspaceMigrator(ws).run(), isFalse);
    expect(jsonEncode(ws.data), before);
    reopen();
    expect(ws.itemsForWorkspace(firstId).single.id, item.id);
    expect(ws.itemsForWorkspace(secondId), isEmpty);
  });

  test('specialists remain searchable by original ID and read-only, with scoped manager continuation', () async {
    final pid = legacy('Archive')['id'] as String;
    final foreign = legacy('Other')['id'] as String;
    final target = ws.createContentItem(workspaceId: pid, title: 'Target item');
    final wrong = ws.createContentItem(
      workspaceId: foreign,
      title: 'Other item',
    );
    for (final role in [4, 5, 6]) {
      ws.add(
        '$pid/$role',
        'Historical fact $role',
        origin: 'local',
        source: 'Original role $role',
        clientMessageId: 'old-$role',
        artifactPath: 'record-$role.mp4',
      );
    }
    ws.add(
      '$pid/5',
      'Hidden exchange',
      source: 'Original role 5',
      origin: 'local',
    )['noRecall'] = true;
    ws.add(
      '$pid/5',
      'Private detail',
      source: 'Original role 5',
      origin: 'local',
    )['private'] = true;
    ws.add(
      '$pid/5',
      'Removed history sentence',
      source: 'Original role 5',
      origin: 'local',
    );
    ws.noteForgotten('Removed history sentence');
    final original = jsonEncode(ws.messages('$pid/5').first);
    ws.save();
    WorkspaceMigrator(ws).run();
    expect(
      historicalSpecialistThreads(ws, pid),
      unorderedEquals(['$pid/4', '$pid/5', '$pid/6']),
    );
    expect(
      ws
          .recall('$pid/0', 'Historical fact', searchOnly: true)
          .map((m) => m['id']),
      unorderedEquals(['old-4', 'old-5', 'old-6']),
    );
    expect(ws.recall('$pid/0', 'Historical fact'), isEmpty);
    expect(jsonEncode(ws.messages('$pid/5').first), original);
    expect(
      () => continueWithManager(ws, '$pid/5', targetItemId: wrong.id),
      throwsArgumentError,
    );
    final continuation = continueWithManager(
      ws,
      '$pid/5',
      targetItemId: target.id,
    );
    expect(continuation['itemId'], target.id);
    expect(continuation['body'], contains('Historical fact 5'));
    expect(continuation['body'], isNot(contains('Private detail')));
    expect(continuation['body'], isNot(contains('Hidden exchange')));
    expect(continuation['body'], isNot(contains('Removed history sentence')));
    final controller = AgentController(
      workspace: ws,
      dataDir: folder('source'),
      engine: FakeEngine(FakeLink()),
      autoStart: false,
    );
    try {
      final result = await controller.sendMessage(
        rawText: 'Start new work',
        threadKey: '$pid/5',
        project: ws.find(pid),
        roleIdx: 5,
      );
      expect(result.message, contains('read-only'));
      final direct = await controller.runDirectTool(
        threadKey: '$pid/5',
        tool: 'ca_list_tools',
        args: {},
      );
      expect(direct['ok'], isFalse);
      expect(direct['error'], contains('Historical specialist'));
      expect(ws.find(pid)!['team'], [0, 1]);
      expect(
        ws.messages('$pid/5').any((m) => m['body'] == 'Start new work'),
        isFalse,
      );
    } finally {
      controller.dispose();
    }
  });

  test(
    'legacy aliases select only manager skills or ask for clarification',
    () {
      const aliases = {
        'editor': 'hyperframes-shorts',
        'designer': 'cover-design',
        'producer': 'shot-requests',
        'social': 'founder-voice',
      };
      for (final entry in aliases.entries) {
        for (final prefix in ['/', '@']) {
          final input = '$prefix${entry.key} help with this item';
          expect(resolveLegacyCommandOrMention(input)!.skillId, entry.value);
          expect(
            skillsFor('project-manager', input).map((s) => s.id),
            contains(entry.value),
          );
        }
      }
      expect(
        resolveLegacyCommandOrMention('@researcher help with this item'),
        isNull,
      );
      expect(
        resolveLegacyCommandOrMention('/help')!.clarification,
        contains('Which task'),
      );
      expect(
        resolveLegacyCommandOrMention('/editor')!.clarification,
        contains('Name the item'),
      );
      expect(
        resolveLegacyCommandOrMention('@editor @designer choose')!.skillId,
        isNull,
      );
      expect(resolveLegacyCommandOrMention('/memory'), isNull);
    },
  );

  test('resumes an interrupted marker with no duplicates and rejects old phone decisions on both sides', () {
    final pid = legacy('Short')['id'] as String;
    ws.find(pid)!['shots'] = [
      {'title': 'A single scene'},
    ];
    final approval = ws.createApproval(
      action: 'publish',
      destination: 'YouTube',
      contentVersion: 'legacy-v1',
      preview: 'Previous cut',
      projectId: pid,
    );
    final approvalId = approval['id'] as String;
    ws.add('$pid/4', 'Old producer message', clientMessageId: 'preserved');
    ws.save();
    final path = folder('interrupt-backup');
    createVerifiedBackup(ws, path);
    ws.data['migrationState'] = {
      'version': 0,
      'status': 'in_progress',
      'backupPath': path,
    };
    ws.save();
    void deliver(int rev) {
      PhoneSync(ws, {'on': true}, reader: false).apply({
        'changes': {
          'decision/$approvalId': {
            'rev': rev,
            'data': {'approve': true, 'contentHash': approval['contentHash']},
          },
        },
      }, {});
    }

    deliver(1);
    expect(ws.approvals.single['status'], 'pending');
    ws.save();
    reopen();
    expect(WorkspaceMigrator(ws).run(), isTrue);
    deliver(2);
    expect(ws.approvals.single['status'], 'held_migration');
    expect(ws.projects, hasLength(1));
    expect(ws.rows('contentItems'), hasLength(1));
    expect(ws.rows('contentVariants'), hasLength(1));
    expect(ws.rows('contentRevisions'), hasLength(1));
    expect(ws.messages('$pid/4').single['id'], 'preserved');
    expect(ws.messages('home').last['body'], contains('Nothing was approved'));
    expect(ws.data['migrationState'], containsPair('backupPath', path));
    expect(WorkspaceMigrator(ws).run(), isFalse);
  });

  test('a locked store and a conflicting writer cannot be overwritten', () {
    final pid = legacy('Lock fixture')['id'] as String;
    ws.save();
    ws.db.execute('PRAGMA busy_timeout=0');
    final lock = sqlite3.open(ws.dbPath!);
    try {
      lock.execute('BEGIN IMMEDIATE');
      expect(
        () => WorkspaceMigrator(ws).run(),
        throwsA(anyOf(isA<UpgradeException>(), isA<SqliteException>())),
      );
      expect(ws.rows('contentItems'), isEmpty);
      lock.execute('ROLLBACK');
    } finally {
      lock.dispose();
    }
    final other = Workspace.disk(folder('source'));
    try {
      other.find(pid)!['goal'] = 'Newer writer';
      other.save();
    } finally {
      other.dispose();
    }
    ws.find(pid)!['goal'] = 'Stale writer';
    expect(() => WorkspaceMigrator(ws).run(), throwsA(isA<UpgradeException>()));
    expect(ws.save, throwsA(isA<UpgradeException>()));
    reopen();
    expect(ws.find(pid)!['goal'], 'Newer writer');
    expect(WorkspaceMigrator(ws).run(), isTrue);
  });

  test('downgrade keeps two versions and forward recovery keeps edits, forgetting and retired roles', () {
    final pid = legacy('Recovery')['id'] as String;
    final memory = ws.saveMemory(
      category: 'preference',
      text: 'Synthetic obsolete memory words',
      projectId: pid,
    );
    ws.save();
    WorkspaceMigrator(ws).run();
    final before = (ws.data['migrationState'] as Data)['backupPath'] as String;
    ws.forgetMemory(memory['id'] as String);
    final item = ws.createContentItem(
      workspaceId: pid,
      title: 'Post-upgrade edit',
    );
    final snapshot = prepareDowngrade(ws);
    expect(Directory(before).existsSync(), isTrue);
    expect(
      restoreVerifiedBackup(snapshot, folder('forward-copy'))['verified'],
      isTrue,
    );
    final copy = Workspace.disk(folder('forward-copy'));
    try {
      expect(copy.contentItem(item.id)!.title, 'Post-upgrade edit');
      expect(copy.carriesForgotten('Synthetic obsolete memory words'), isTrue);
      expect(
        jsonEncode(copy.memoryItems),
        isNot(contains('Synthetic obsolete memory words')),
      );
    } finally {
      copy.dispose();
    }
    ws.find(pid)!['team'] = [0, 1, 4, 5, 6];
    (ws.data['migrationState'] as Data)
      ..['version'] = 1
      ..['status'] = 'idle';
    ws.add(
      '$pid/4',
      'Synthetic obsolete memory words',
      origin: 'local',
      source: 'Legacy fixture',
    );
    ws.save();
    expect(recoverForward(ws), isTrue);
    reopen();
    expect(ws.contentItem(item.id)!.title, 'Post-upgrade edit');
    expect(
      jsonEncode(ws.data),
      isNot(contains('Synthetic obsolete memory words')),
    );
    expect(ws.find(pid)!['team'], [0, 1]);
    expect(isHistoricalSpecialistThread(ws, '$pid/4'), isTrue);
    expect(
      ws.data['migrationState'],
      containsPair('postUpgradeSnapshot', snapshot),
    );
  });
}
