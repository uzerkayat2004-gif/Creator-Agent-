import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/engine/run_store.dart';
import 'package:creator_agent/engine/upgrade_backup.dart';
import 'package:creator_agent/data/secret_vault.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

void main() {
  group('RunStore', () {
    late Database db;
    late RunStore store;
    setUp(() => store = RunStore(db = sqlite3.openInMemory()));
    tearDown(() => db.dispose());

    RunInfo accept([String request = 'r1', String thread = 'home']) =>
        store.accept(requestId: request, thread: thread, role: 'creator-manager', source: 'chat');
    StepStart step(String run, {Map args = const {'text': 'Film the intro'}, bool changes = true}) =>
        store.beginStep(run: run, tool: 'ca_add_task', args: args, changes: changes);

    test('Sending the same request twice keeps one run', () {
      final first = accept();
      expect(accept().id, first.id);
      expect(db.select('SELECT COUNT(*) n FROM engine_runs').first['n'], 1);
      expect(() => accept('r1', 'other/1'), throwsStateError);
    });

    test('A stopped run ignores late results and a retry is a new attempt', () {
      final run = accept();
      expect(store.move(run.id, RunState.running), isTrue);
      expect(store.move(run.id, RunState.cancelled), isTrue);
      expect(store.move(run.id, RunState.completed), isFalse);
      expect(store.find(run.id)!.state, RunState.cancelled);
      expect(() => step(run.id), throwsStateError);
      expect(accept().attempt, 2);
    });

    test('A retry reuses finished changes, but a deliberate repeat runs again', () {
      final one = accept();
      store.move(one.id, RunState.running);
      final first = step(one.id);
      expect(first, isA<StepRun>());
      store.endStep(first.stepId, {'ok': true, 'task': {'id': 't1'}});
      expect(step(one.id), isA<StepRun>(), reason: 'asked twice on purpose');
      store.move(one.id, RunState.failed);

      final two = accept();
      store.move(two.id, RunState.running);
      final again = step(two.id, args: {'text': 'Film the intro'});
      expect((again as StepReuse).result['task'], {'id': 't1'});
      expect(step(two.id, args: {'text': 'Film the outro'}), isA<StepRun>());
    });

    test('Each hand-off is counted from the first request', () {
      RunInfo child(String request, String parent) => store.accept(
        requestId: request, thread: 'p/$request', role: 'researcher', source: 'delegation', parentRun: parent);
      final top = accept(), one = child('1', top.id), two = child('2', one.id);
      expect([top, one, two].map((r) => store.depth(r.id)), [0, 1, 2]);
    });

    test('A crash during a change needs a check, a crash while reading does not', () {
      final write = accept('w'), read = accept('q');
      store.move(write.id, RunState.running);
      store.move(read.id, RunState.running);
      step(write.id);
      step(read.id, changes: false);
      final reopened = RunStore(db);
      expect({for (final r in reopened.recover()) r.requestId: r.state}, {
        'w': RunState.needsConfirmation,
        'q': RunState.failed,
      });
      expect(reopened.recover(), isEmpty);
      expect(accept('w').id, write.id, reason: 'not retried on its own');

      store.allowRepeat(write.id);
      final next = accept('w');
      expect(next.attempt, 2);
      store.move(next.id, RunState.running);
      expect(step(next.id), isA<StepRun>());
    });

    test('Events are numbered per run and can be read from a cursor', () {
      final run = accept();
      store.move(run.id, RunState.running);
      store.endStep(step(run.id).stepId, {'ok': true});
      store.move(run.id, RunState.completed);
      final all = store.events(run.id);
      expect(all.map((e) => e.sequence), [1, 2, 3, 4, 5]);
      expect(all.map((e) => e.kind), ['accepted', 'running', 'step_started', 'step_done', 'completed']);
      expect(store.events(run.id, cursor: 3).map((e) => e.sequence), [4, 5]);
    });
  });

  group('Upgrade backup', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('upgrade-'));
    tearDown(() => dir.deleteSync(recursive: true));

    Database legacy(String content) => sqlite3.open('${dir.path}/creator.sqlite')
      ..execute('CREATE TABLE local_state (id INTEGER PRIMARY KEY, content TEXT NOT NULL)')
      ..execute('INSERT INTO local_state VALUES(1,?)', [content]);
    List<File> copies() => Directory('${dir.path}/backups').existsSync()
        ? Directory('${dir.path}/backups').listSync().whereType<File>().where((f) => f.path.endsWith('.sqlite')).toList()
        : [];
    const saved =
        '{"schema":2,"projects":[],"threads":{"home":[{"id":"m1","body":"Hello","me":true,"at":"2026-12-24T10:00:00"}]}}';

    test('An old profile is copied once, and the copy opens with the same chat', () {
      legacy(saved).dispose();
      final ws = Workspace.disk(dir.path);
      RunStore(ws.db);
      ws.save();
      ws.dispose();
      expect(copies(), hasLength(1));
      final again = Workspace.disk(dir.path);
      expect(again.messages('home').single['body'], 'Hello');
      again.dispose();
      expect(copies(), hasLength(1));
      final copy = sqlite3.open(copies().single.path);
      expect(copy.select('SELECT content FROM local_state').first['content'], saved);
      expect(copy.select('PRAGMA user_version').first.values.first, 0);
      copy.dispose();
    });

    test('Unreadable data or a failed copy stops the upgrade and changes nothing', () {
      legacy('{"schema":2').dispose();
      expect(() => Workspace.disk(dir.path), throwsA(isA<UpgradeException>()));
      final db = sqlite3.open('${dir.path}/creator.sqlite');
      expect(db.select('SELECT content FROM local_state').first['content'], '{"schema":2');
      db.execute('UPDATE local_state SET content=?', [saved]);
      File('${dir.path}/backups').parent.createSync();
      if (Directory('${dir.path}/backups').existsSync()) {
        Directory('${dir.path}/backups').deleteSync(recursive: true);
      }
      File('${dir.path}/backups').writeAsStringSync('in the way');
      expect(() => backUpBeforeUpgrade(db, dir.path), throwsA(isA<UpgradeException>()));
      expect(db.select('PRAGMA user_version').first.values.first, 0);
      db.dispose();
    });

    test('Data from a newer version is refused, not overwritten', () {
      legacy(saved)
        ..execute('PRAGMA user_version=99')
        ..dispose();
      expect(() => Workspace.disk(dir.path), throwsA(isA<UpgradeException>()));
    });
  });

  test('A backup restores the old data, even if the app closes midway', () async {
    final dir = Directory.systemTemp.createTempSync('restore-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final old = sqlite3.open('${dir.path}/creator.sqlite')
      ..execute('CREATE TABLE local_state (id INTEGER PRIMARY KEY, content TEXT NOT NULL)')
      ..execute('INSERT INTO local_state VALUES(1, ?)', [jsonEncode({'schema': 2, 'tasks': [{'id': 't', 'text': 'Before'}], 'threads': {}})]);
    final backup = backUpBeforeUpgrade(old, dir.path)!;
    old.execute('UPDATE local_state SET content=?', [jsonEncode({'schema': 2, 'tasks': [], 'threads': {}})]);
    old.dispose();
    String stored(String path) {
      final db = sqlite3.open(path);
      try {
        return db.select('SELECT content FROM local_state').first.values.first as String;
      } finally {
        db.dispose();
      }
    }

    final now = '${dir.path}/creator.sqlite';
    final note = File('${backup.path}.json'), good = note.readAsStringSync();
    note.writeAsStringSync('{"fingerprint":"wrong"}');
    expect(() => restoreBackup(dir.path, backup), throwsA(isA<UpgradeException>()));
    expect(stored(now), isNot(contains('Before')));
    note.writeAsStringSync(good);

    final aside = restoreBackup(dir.path, backup);
    expect(stored(now), contains('Before'));
    expect(stored('${aside.path}/creator.sqlite'), isNot(contains('Before')));

    // Closed after the old file moved away but before the new one arrived.
    File(now).renameSync('${dir.path}/creator.sqlite.restored');
    finishRestore(dir.path);
    expect(stored(now), contains('Before'));

    if (Platform.isLinux) {
      final other = await Process.start('python3', ['-c',
        'import fcntl,sys\nf=open(sys.argv[1],"a")\nfcntl.lockf(f,fcntl.LOCK_EX)\nprint("held",flush=True)\nsys.stdin.read()',
        '${dir.path}/upgrade.lock']);
      await other.stdout.first;
      expect(() => restoreBackup(dir.path, backup), throwsA(isA<UpgradeException>()));
      other.kill();
      await other.exitCode;
      restoreBackup(dir.path, backup);
    }
  });

  test('Only credentials still in use move to the new vault, once', () {
    final dir = Directory.systemTemp.createTempSync('vault-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final older = SecretVault('${dir.path}/old')..write('gateway-url', 'https://a.example')..write('bridge-token', 'retired');
    final vault = SecretVault('${dir.path}/new')..importFrom(older);
    expect(vault.read('gateway-url'), 'https://a.example');
    expect(vault.read('bridge-token'), isNull);
    vault.delete('gateway-url');
    vault.importFrom(older);
    expect(vault.read('gateway-url'), isNull, reason: 'a disconnected account stays disconnected');
    expect(older.read('gateway-url'), isNotNull);
  });

  test('Two edits from the same draft version cannot overwrite each other', () async {
    final ws = Workspace(sqlite3.openInMemory());
    addTearDown(ws.dispose);
    final p = ws.create('Launch', 'Posts', 1), other = ws.create('Other', 'Posts', 1);
    p
      ..remove('policy')
      ..remove('workspacePolicy');
    other
      ..remove('policy')
      ..remove('workspacePolicy');
    ws.data['migrationState'] = {'status': 'legacy'};
    final post = ws.post('Setup', 'Old X', 'Old LinkedIn', 'test', 'home', projectId: '${p["id"]}');
    final host = CreatorBridgeServer(workspace: ws, dataDir: '');
    Future<Map> edit(String text, {String thread = 'home', String channel = 'X'}) => host.dispatch(
      'ca_revise_draft',
      {'postId': post['id'], 'channel': channel, 'text': text, 'baseVersion': 1},
      {'sessionKey': ws.sessionKeyFor(thread)},
    );
    final social = roles.indexOf('Social manager');
    ws.find(other['id'])!['team'] = [0, social];
    expect((await edit('Stolen', thread: '${other["id"]}/$social'))['error'], 'Draft not found.');
    expect((await edit('First'))['version'], 2);
    final late = await edit('Second');
    expect(late['ok'], isFalse);
    expect(late['currentText'], 'First');
    expect((await edit('New LinkedIn', channel: 'LinkedIn'))['ok'], isTrue);
    expect(post['X'], ['Old X', 'First']);
    expect(post['LinkedIn'], ['Old LinkedIn', 'New LinkedIn']);
  });

  test('A retried reply does not add the same task twice', () async {
    final ws = Workspace(sqlite3.openInMemory());
    addTearDown(ws.dispose);
    final dir = Directory.systemTemp.createTempSync('retry-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = RunStore(ws.db);
    final host = CreatorBridgeServer(workspace: ws, dataDir: dir.path, runs: store);
    Future<Map> attempt() {
      final run = store.accept(requestId: 'm1', thread: 'home', role: 'creator-manager', source: 'chat');
      store.move(run.id, RunState.running);
      return host.dispatch('ca_add_task', {'text': 'Film the intro'}, {
        'sessionKey': ws.sessionKeyFor('home'),
        'run': run.id,
      }).whenComplete(() => store.move(run.id, RunState.failed));
    }

    expect((await attempt())['ok'], isTrue);
    final again = await attempt();
    expect(again['alreadyDone'], isTrue);
    expect(ws.tasks, hasLength(1));
  });

  test('A reply cut off by closing the app becomes retryable', () async {
    final ws = Workspace(sqlite3.openInMemory());
    ws.data['dailyBriefShownDate'] = DateTime.now().toIso8601String().substring(0, 10);
    addTearDown(ws.dispose);
    final dir = Directory.systemTemp.createTempSync('recover-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final link = FakeLink();
    link.onFrame = (f) => link.push({
      'type': 'res',
      'id': f['id'],
      'ok': true,
      'payload': {'runId': 'run-1', 'status': 'started'},
    });
    final engine = FakeEngine(link);
    final ctrl = AgentController(workspace: ws, dataDir: dir.path, engine: engine);
    await engine.start();
    ws.data['activeOpenClawModel'] = 'openai/default';
    final sent = await ctrl.sendMessage(rawText: 'Plan my week in detail please', threadKey: 'home', forceAi: true);
    expect(sent.outcome, SendOutcome.sentToAi);
    expect(ws.messages('home').firstWhere((m) => m['me'] != true)['state'], 'streaming');

    final session = ws.sessionKeyFor('home');
    expect((await ctrl.runProviderTool('someone-else', 'ca_add_task', {'text': 'Forged'}))['ok'], isFalse);
    expect((await ctrl.runProviderTool(session, 'ca_add_task', {'text': 'Film the intro'}))['ok'], isTrue);
    expect(ws.tasks.map((t) => t['text']), ['Film the intro']);
    expect(ctrl.activeRunFor('home')!.liveSteps.single['status'], 'done');
    await ctrl.runProviderTool(session, 'ca_list_projects', {});
    await ctrl.runProviderTool(session, 'ca_list_projects', {});
    expect((await ctrl.runProviderTool(session, 'ca_list_projects', {}))['error'], contains('already returned'));

    await ctrl.cancelRun('home');
    await ctrl.sendMessage(rawText: 'Did the post go out?', threadKey: 'home', forceAi: true);
    final refused = await ctrl.runProviderTool(session, 'ca_request_approval', {'title': 'Post again', 'detail': 'x'});
    expect(refused['error'], contains('playbook'));
    expect(ws.approvals, isEmpty);
    expect(RunStore(ws.db).events(ctrl.activeRunFor('home')!.record!).map((e) => e.detail), contains('release-reconciliation@1'));

    final reopened = AgentController(workspace: ws, dataDir: dir.path, engine: FakeEngine(FakeLink()));
    addTearDown(reopened.dispose);
    addTearDown(ctrl.dispose);
    final reply = ws.messages('home').lastWhere((m) => m['me'] != true);
    expect(reply['state'], 'error');
    expect(reply['errorDetail'], contains('Press retry'));
  });
}
