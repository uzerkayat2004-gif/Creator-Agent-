import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/operations.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/engine/run_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

const _model = 'antigravity-cli/gemini-helium-high';

class _Harness {
  _Harness(this.root, this.workspace) {
    link = FakeLink();
    engine = FakeEngine(link);
    workspace.chatMode = chatModeDirect;
    workspace.data['activeOpenClawModel'] = _model;
    controller = AgentController(
      workspace: workspace,
      dataDir: root.path,
      engine: engine,
      autoStart: false,
    );
  }

  final Directory root;
  final Workspace workspace;
  late final FakeLink link;
  late final FakeEngine engine;
  late final AgentController controller;
  int _nextRun = 0;
  bool _closed = false;

  Future<void> start() async {
    await engine.connect();
    link.onFrame = (frame) {
      if (frame['method'] != 'chat.send') return;
      link.push({
        'type': 'res',
        'id': frame['id'],
        'ok': true,
        'payload': {'runId': 'forgetting-${++_nextRun}', 'status': 'started'},
      });
    };
  }

  Future<Map<String, dynamic>> send(
    String text, {
    String threadKey = 'home',
    Data? project,
    int roleIdx = 0,
    String? model,
  }) async {
    final before = link.sent.length;
    final result = await controller.sendMessage(
      rawText: text,
      threadKey: threadKey,
      project: project,
      roleIdx: roleIdx,
      forceAi: true,
      model: model,
    );
    expect(result.outcome, SendOutcome.sentToAi);
    return link.sent
        .skip(before)
        .lastWhere((frame) => frame['method'] == 'chat.send');
  }

  Future<void> finish(Map<String, dynamic> frame, String text) async {
    final params = frame['params'] as Map;
    link.push({
      'type': 'event',
      'event': 'chat',
      'payload': {
        'runId': 'forgetting-$_nextRun',
        'sessionKey': params['sessionKey'],
        'seq': 1,
        'state': 'final',
        'message': {
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': text},
          ],
        },
      },
    });
    await Future<void>.delayed(Duration.zero);
  }

  Future<void> fail(Map<String, dynamic> frame) async {
    final params = frame['params'] as Map;
    link.push({
      'type': 'event',
      'event': 'chat',
      'payload': {
        'runId': 'forgetting-$_nextRun',
        'sessionKey': params['sessionKey'],
        'seq': 1,
        'state': 'error',
        'errorMessage': 'Synthetic retry control failure.',
      },
    });
    await Future<void>.delayed(Duration.zero);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    controller.dispose();
    workspace.dispose();
  }
}

void main() {
  group('Forgetting protections', () {
    late Directory temp;
    late List<_Harness> harnesses;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('ca_issue4_');
      harnesses = [];
    });

    tearDown(() async {
      for (final h in harnesses) {
        await h.close();
      }
      final root = Directory.systemTemp.resolveSymbolicLinksSync();
      final actual = temp.resolveSymbolicLinksSync();
      if (Directory(actual).parent.path == root &&
          Directory(actual).uri.pathSegments.last.startsWith('ca_issue4_')) {
        await temp.delete(recursive: true);
      }
    });

    Future<_Harness> open({bool disk = false, String? dir}) async {
      final workspace = disk
          ? Workspace.disk(dir ?? temp.path)
          : Workspace(sqlite3.openInMemory());
      final h = _Harness(temp, workspace);
      harnesses.add(h);
      await h.start();
      return h;
    }

    test(
      'forgets linked memory from provider, export, audit and run results',
      () async {
        final h = await open();
        const marker = 'My style is BirchHarbor82';
        final memory = h.workspace.saveMemory(
          category: 'preference',
          text: marker,
        );
        final linked = h.workspace.add(
          'home',
          marker,
          me: true,
          origin: 'openclaw',
          state: 'sent',
        );
        memory['thread'] = 'home';
        memory['messageId'] = linked['id'];
        expect(linked['body'], contains(marker));

        final removedRun = h.controller.runs.accept(
          requestId: 'step-with-removed-result',
          thread: 'home',
          role: 'creator-manager',
          source: 'test',
        );
        h.controller.runs.move(removedRun.id, RunState.running);
        final removedStep = h.controller.runs.beginStep(
          run: removedRun.id,
          tool: 'synthetic',
          args: const {'kind': 'removed'},
          changes: false,
        );
        h.controller.runs.endStep(removedStep.stepId, {'detail': marker});
        final keptRun = h.controller.runs.accept(
          requestId: 'step-with-kept-result',
          thread: 'home',
          role: 'creator-manager',
          source: 'test',
        );
        h.controller.runs.move(keptRun.id, RunState.running);
        final keptStep = h.controller.runs.beginStep(
          run: keptRun.id,
          tool: 'synthetic',
          args: const {'kind': 'kept'},
          changes: false,
        );
        h.controller.runs.endStep(keptStep.stepId, const {
          'detail': 'RunStorePositiveControl74',
        });

        h.controller.forgetMemory(memory['id']);

        expect(linked['body'], Forgetting.removed);
        final frame = await h.send('How should my style guide this reply?');
        final payload = (frame['params'] as Map)['message'] as String;
        expect(payload, contains('How should my style guide this reply?'));
        expect(payload, isNot(contains(marker)));
        final export = await Operations.exportWorkspace(h.workspace, temp.path);
        expect(export.readAsStringSync(), isNot(contains(marker)));
        expect(
          export.readAsStringSync(),
          contains('How should my style guide this reply?'),
        );
        expect(h.workspace.rows('audit').toString(), isNot(contains(marker)));
        expect(
          h.workspace
              .rows('audit')
              .any((row) => row['action'] == 'memory_forgotten'),
          isTrue,
        );
        final results = h.workspace.db.select(
          'SELECT result FROM engine_steps WHERE result IS NOT NULL',
        );
        expect(
          results.any((row) => '${row['result']}'.contains(marker)),
          isFalse,
        );
        expect(
          results.any(
            (row) => '${row['result']}'.contains('RunStorePositiveControl74'),
          ),
          isTrue,
        );
      },
    );

    test(
      'an unlinked six-word quote is removed without touching unrelated text',
      () async {
        final h = await open();
        final memory = h.workspace.saveMemory(
          category: 'preference',
          text: 'My long preference is Cedar Maple Amber Birch across every morning.',
        );
        final quoted = h.workspace.add(
          'other/0',
          'Please use Cedar Maple Amber Birch across every in the opening.',
          me: true,
        );
        expect(
          quoted['body'],
          contains('Cedar Maple Amber Birch across every'),
        );
        final unrelated = h.workspace.add(
          'other/0',
          'Unrelated material remains available to the owner.',
          me: true,
        );

        h.controller.forgetMemory(memory['id']);

        expect(quoted['body'], Forgetting.removed);
        expect(
          unrelated['body'],
          'Unrelated material remains available to the owner.',
        );
        expect(
          h.workspace.carriesForgotten('Cedar Maple Amber Birch across every'),
          isTrue,
        );
      },
    );

    test('Unicode markers are scrubbed from messages and exports', () async {
      final h = await open();
      const marker = 'Café Zürich naïve 東京タワー ölçü';
      final memory = h.workspace.saveMemory(category: 'fact', text: marker);
      final message = h.workspace.add(
        'home',
        'Keep this quote: $marker',
        me: true,
      );
      final control = h.workspace.add(
        'home',
        'UnicodePositiveControl22 remains.',
        me: true,
      );
      expect(message['body'], contains(marker));

      h.controller.forgetMemory(memory['id']);
      final export = await Operations.exportWorkspace(h.workspace, temp.path);

      expect(message['body'], Forgetting.removed);
      expect(control['body'], contains('UnicodePositiveControl22'));
      expect(export.readAsStringSync(), isNot(contains(marker)));
      expect(export.readAsStringSync(), contains('UnicodePositiveControl22'));
    });

    test(
      'a short single-word memory only removes its linked message',
      () async {
        final h = await open();
        final memory = h.workspace.saveMemory(category: 'fact', text: 'ETA');
        final linked = h.workspace.add('home', 'ETA', me: true);
        final unrelated = h.workspace.add(
          'home',
          'The ETA remains useful in this unrelated note.',
          me: true,
        );
        memory['thread'] = 'home';
        memory['messageId'] = linked['id'];
        expect(linked['body'], 'ETA');

        h.controller.forgetMemory(memory['id']);

        expect(linked['body'], Forgetting.removed);
        expect(unrelated['body'], contains('ETA'));
        expect(h.workspace.carriesForgotten('ETA'), isFalse);
      },
    );

    test('dependents are rechecked by project and time, but not for private memory', () async {
      final h = await open();
      final a = h.workspace.create('Project A', 'Video', 0);
      final b = h.workspace.create('Project B', 'Video', 0);
      const createdAt = '2024-01-01T00:00:00.000Z';
      final memory = h.workspace.saveMemory(
        category: 'decision',
        text: 'DependentRecordMarker81',
        projectId: a['id'],
      )..['createdAt'] = createdAt;
      expect(memory['text'], 'DependentRecordMarker81');
      final before = {'projectId': a['id'], 'at': '2023-12-31T23:59:59.000Z'};
      final after = {'projectId': a['id'], 'at': '2024-01-01T00:00:01.000Z'};
      final otherProject = {
        'projectId': b['id'],
        'at': '2024-01-02T00:00:00.000Z',
      };
      h.workspace.rows('posts').addAll([before, after, otherProject]);
      final oldApproval = {
        'projectId': a['id'],
        'createdAt': '2023-12-31T23:59:59.000Z',
        'status': 'pending',
      };
      final newApproval = {
        'projectId': a['id'],
        'createdAt': '2024-01-01T00:00:01.000Z',
        'status': 'pending',
      };
      final otherApproval = {
        'projectId': b['id'],
        'createdAt': '2024-01-02T00:00:00.000Z',
        'status': 'pending',
      };
      h.workspace.approvals.addAll([oldApproval, newApproval, otherApproval]);

      h.controller.forgetMemory(memory['id']);

      expect(before['needsRecheck'], isNull);
      expect(after['needsRecheck'], isTrue);
      expect(otherProject['needsRecheck'], isNull);
      expect(oldApproval['status'], 'pending');
      expect(newApproval['status'], 'superseded');
      expect(otherApproval['status'], 'pending');

      final privateMemory = h.workspace.saveMemory(
        category: 'decision',
        text: 'PrivateDependentMarker82',
        projectId: a['id'],
        isPrivate: true,
      )..['createdAt'] = createdAt;
      expect(privateMemory['text'], 'PrivateDependentMarker82');
      final privatePost = {
        'projectId': a['id'],
        'at': '2024-02-01T00:00:00.000Z',
      };
      final privateApproval = {
        'projectId': a['id'],
        'createdAt': '2024-02-01T00:00:00.000Z',
        'status': 'pending',
      };
      h.workspace.rows('posts').add(privatePost);
      h.workspace.approvals.add(privateApproval);

      h.controller.forgetMemory(privateMemory['id']);

      expect(privatePost['needsRecheck'], isNull);
      expect(privateApproval['status'], 'pending');
      expect(after['needsRecheck'], isTrue);
    });

    test('a late final after forgetting is withheld while an unrelated reply is kept', () async {
      final h = await open();
      const marker = 'My style is HarborSignal83';
      final memory = h.workspace.saveMemory(
        category: 'preference',
        text: marker,
      );
      final frame = await h.send('How should I write using my style?');
      expect((frame['params'] as Map)['message'], contains(marker));

      h.controller.forgetMemory(memory['id']);
      await h.finish(frame, 'The reply repeats $marker.');

      final withheld = h.workspace.messages('home').last;
      expect(withheld['state'], 'error');
      expect(withheld['noRecall'], isTrue);
      expect(withheld['body'], isNot(contains(marker)));

      final safeFrame = await h.send('Give me a simple greeting.');
      await h.finish(safeFrame, 'SafeLateResultControl84');
      final kept = h.workspace.messages('home').last;
      expect(kept['state'], 'complete');
      expect(kept['body'], contains('SafeLateResultControl84'));
    });

    test('hidden retries are skipped, stale phone asks fail, and fresh owner text is allowed', () async {
      final h = await open();
      final project = h.workspace.create('Retry Project', 'Video', 0);
      final projectThread = '${project['id']}/0';
      final visibleFrame = await h.send(
        'VisibleRetryControl85',
        threadKey: projectThread,
        project: project,
      );
      expect(
        (visibleFrame['params'] as Map)['message'],
        contains('VisibleRetryControl85'),
      );
      await h.fail(visibleFrame);
      final visibleRequest = h.workspace
          .messages(projectThread)
          .firstWhere((message) => message['me'] == true);
      final hiddenFrame = await h.send('HiddenRetryMarker86');
      expect(
        (hiddenFrame['params'] as Map)['message'],
        contains('HiddenRetryMarker86'),
      );
      await h.fail(hiddenFrame);
      final hiddenRequest = h.workspace
          .messages('home')
          .firstWhere((message) => message['me'] == true);
      final now = DateTime.now();
      h.controller.retryLater(
        projectThread,
        visibleRequest['id'],
        at: now.subtract(const Duration(minutes: 10)),
      );
      h.controller.retryLater(
        'home',
        hiddenRequest['id'],
        at: now.subtract(const Duration(minutes: 10)),
      );
      h.workspace.hideExchange('home', hiddenRequest['id']);
      final beforeRetries = h.link.sent
          .where((frame) => frame['method'] == 'chat.send')
          .length;

      await h.controller.runWaitingRetries(now.add(const Duration(seconds: 1)));

      final retries = h.link.sent
          .where((frame) => frame['method'] == 'chat.send')
          .skip(beforeRetries)
          .map((frame) => (frame['params'] as Map)['message'] as String)
          .toList();
      expect(retries, hasLength(1));
      expect(retries.single, contains('VisibleRetryControl85'));
      expect(retries.single, isNot(contains('HiddenRetryMarker86')));

      const marker = 'My style is FreshOwnerMarker87';
      final memory = h.workspace.saveMemory(
        category: 'preference',
        text: marker,
      );
      final oldAt = DateTime.now()
          .subtract(const Duration(minutes: 1))
          .toIso8601String();
      h.controller.forgetMemory(memory['id']);
      h.controller.phoneLink.shared.asks['stale-ask'] = {
        'id': 'stale-ask',
        'thread': 'home',
        'text': marker,
        'at': oldAt,
        'status': 'queued',
      };
      await h.controller.runPhoneAsks();
      final stale = h.controller.phoneLink.shared.asks['stale-ask'] as Map;
      expect(stale['status'], 'failed');
      expect(stale['text'], Forgetting.removed);

      final fresh = await h.send(marker);
      expect((fresh['params'] as Map)['message'], contains(marker));
      expect(h.workspace.carriesForgotten(marker), isFalse);
      expect(
        h.workspace
            .messages('home')
            .lastWhere((message) => message['me'] == true)['body'],
        marker,
      );
    });

    test(
      'disk restart keeps forgotten text absent and its fingerprint active',
      () async {
        final h = await open(disk: true);
        const marker = 'RestartMemoryMarker88';
        final memory = h.workspace.saveMemory(category: 'fact', text: marker);
        final removed = h.workspace.add('home', 'Remember $marker.', me: true);
        final kept = h.workspace.add(
          'home',
          'RestartPositiveControl89.',
          me: true,
        );
        expect(removed['body'], contains(marker));
        h.controller.forgetMemory(memory['id']);
        h.workspace.save();
        h.workspace.db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
        await h.close();

        final reopened = await open(disk: true);
        expect(
          reopened.workspace.messages('home').first['body'],
          Forgetting.removed,
        );
        expect(reopened.workspace.carriesForgotten(marker), isTrue);
        expect(reopened.workspace.messages('home').last['body'], kept['body']);
        expect(removed['body'], Forgetting.removed);
      },
    );

    test(
      'restoring an old SQLite backup reapplies removal and audits it once',
      () async {
        final currentDir = Directory(
          '${temp.path}${Platform.pathSeparator}current',
        )..createSync();
        final backupDir = Directory(
          '${temp.path}${Platform.pathSeparator}backup',
        )..createSync();
        var h = await open(disk: true, dir: currentDir.path);
        const marker = 'RestoredBackupMarker90';
        final memory = h.workspace.saveMemory(category: 'fact', text: marker);
        final oldCopy = h.workspace.add(
          'home',
          'Old backup copy $marker.',
          me: true,
        );
        h.workspace.add('home', 'BackupPositiveControl91.', me: true);
        h.workspace.save();
        h.workspace.db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
        expect(oldCopy['body'], contains(marker));
        await File('${currentDir.path}/creator.sqlite')
            .copy('${backupDir.path}/creator.sqlite');

        h.controller.forgetMemory(memory['id']);
        h.workspace.save();
        h.workspace.db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
        await h.close();
        await File('${backupDir.path}/creator.sqlite')
            .copy('${currentDir.path}/creator.sqlite');

        h = await open(disk: true, dir: currentDir.path);
        expect(jsonEncode(h.workspace.data), isNot(contains(marker)));
        expect(h.workspace.carriesForgotten(marker), isTrue);
        expect(
          h.workspace
              .messages('home')
              .any(
                (message) =>
                    '${message['body']}'.contains('BackupPositiveControl91'),
              ),
          isTrue,
        );
        expect(
          h.workspace
              .rows('audit')
              .where((row) => row['action'] == 'removed_content_reapplied'),
          hasLength(1),
        );
        await h.close();

        h = await open(disk: true, dir: currentDir.path);
        expect(
          h.workspace
              .rows('audit')
              .where((row) => row['action'] == 'removed_content_reapplied'),
          hasLength(1),
        );
        expect(jsonEncode(h.workspace.data), isNot(contains(marker)));
      },
    );

    test(
      'switching models after forgetting cannot restore the old marker',
      () async {
        final h = await open();
        const marker = 'ModelSwitchMarker92';
        final memory = h.workspace.saveMemory(category: 'fact', text: marker);
        final first = await h.send('Use this note: $marker');
        await h.finish(first, 'Initial provider response is safe.');
        expect((first['params'] as Map)['message'], contains(marker));

        h.controller.forgetMemory(memory['id']);
        h.workspace.data['activeOpenClawModel'] = 'openai/gpt-4.1';
        final switched = await h.send(
          'Answer the same question after switching models.',
          model: 'openai/gpt-4.1',
        );
        final payload = (switched['params'] as Map)['message'] as String;
        expect(
          payload,
          contains('Answer the same question after switching models.'),
        );
        expect(payload, isNot(contains(marker)));
      },
    );

    test(
      'forgetting deletes old exports and keeps new exports clean',
      () async {
        final h = await open();
        const marker = 'ExportLifecycleMarker93';
        final memory = h.workspace.saveMemory(category: 'fact', text: marker);
        h.workspace.profile['name'] = 'ExportPositiveControl94';
        final oldExport = await Operations.exportWorkspace(
          h.workspace,
          temp.path,
        );
        expect(oldExport.readAsStringSync(), contains(marker));

        h.controller.forgetMemory(memory['id']);

        expect(oldExport.existsSync(), isFalse);
        final newExport = await Operations.exportWorkspace(
          h.workspace,
          temp.path,
        );
        final contents = newExport.readAsStringSync();
        expect(contents, isNot(contains(marker)));
        expect(contents, contains('ExportPositiveControl94'));
      },
    );

    test(
      'old audit details are redacted once while plain IDs and new rows remain',
      () async {
        var h = await open(disk: true);
        h.workspace.data['auditPolicy'] = 1;
        h.workspace.rows('audit').addAll([
          {
            'id': 'old-free-text',
            'action': 'old_action',
            'detail': 'A lengthy descriptive audit detail from an older build.',
          },
          {
            'id': 'old-plain-id',
            'action': 'old_action',
            'detail': 'plain-record-123',
          },
        ]);
        h.workspace.save();
        await h.close();

        h = await open(disk: true);
        expect(
          h.workspace
              .rows('audit')
              .firstWhere((row) => row['id'] == 'old-free-text')['detail'],
          '[detail removed in a privacy update]',
        );
        expect(
          h.workspace
              .rows('audit')
              .firstWhere((row) => row['id'] == 'old-plain-id')['detail'],
          'plain-record-123',
        );
        h.workspace.rows('audit').add({
          'id': 'new-description',
          'action': 'new_action',
          'detail': 'A later descriptive audit detail remains available.',
        });
        h.workspace.save();
        await h.close();

        h = await open(disk: true);
        expect(
          h.workspace
              .rows('audit')
              .firstWhere((row) => row['id'] == 'new-description')['detail'],
          'A later descriptive audit detail remains available.',
        );
      },
    );

    test(
      'hiding preserves local text but excludes it from recall and export',
      () async {
        final h = await open();
        const marker = 'HiddenExchangeMarker95';
        final question = h.workspace.add(
          'home',
          marker,
          me: true,
          state: 'sent',
        );
        h.workspace.add(
          'home',
          'Hidden assistant response.',
          state: 'complete',
        );
        final kept = h.workspace.add(
          'home',
          'VisibleExchangeControl96 remains.',
          me: true,
        );
        h.workspace.hideExchange('home', question['id']);

        expect(question['body'], marker);
        expect(
          h.workspace.recallContext('home', 'What was said about $marker?'),
          isNot(contains(marker)),
        );
        final export = await Operations.exportWorkspace(h.workspace, temp.path);
        expect(export.readAsStringSync(), isNot(contains(marker)));
        expect(export.readAsStringSync(), contains('VisibleExchangeControl96'));
        expect(kept['body'], contains('VisibleExchangeControl96'));
      },
    );

    test('deleting a conversation removes runs and asks but leaves memory unlinked', () async {
      final h = await open();
      final project = h.workspace.create('Delete Project', 'Video', 0);
      final thread = '${project['id']}/0';
      const marker = 'DeletedConversationMemory97';
      final message = h.workspace.add(thread, marker, me: true, state: 'sent');
      expect(message['body'], marker);
      final memory =
          h.workspace.saveMemory(
              category: 'fact',
              text: marker,
              projectId: project['id'],
            )
            ..['thread'] = thread
            ..['messageId'] = message['id'];
      final run = h.controller.runs.accept(
        requestId: 'deleted-thread-run',
        thread: thread,
        role: 'researcher',
        source: 'test',
      );
      h.controller.runs.move(run.id, RunState.running);
      final step = h.controller.runs.beginStep(
        run: run.id,
        tool: 'synthetic',
        args: const {'kind': 'delete'},
        changes: false,
      );
      h.controller.runs.endStep(step.stepId, const {
        'detail': 'DeleteRunControl98',
      });
      h.controller.phoneLink.shared.asks['delete-ask'] = {
        'thread': thread,
        'status': 'queued',
      };
      h.workspace.save();

      await h.controller.deleteConversation(thread);

      expect((h.workspace.data['threads'] as Map).containsKey(thread), isFalse);
      expect(
        h.workspace.db.select('SELECT id FROM engine_runs WHERE thread=?', [
          thread,
        ]),
        isEmpty,
      );
      expect(h.workspace.db.select('SELECT id FROM engine_steps'), isEmpty);
      expect(
        h.controller.phoneLink.shared.asks.containsKey('delete-ask'),
        isFalse,
      );
      expect(memory['status'], 'active');
      expect(memory.containsKey('thread'), isFalse);
      expect(memory.containsKey('messageId'), isFalse);

      h.controller.forgetMemory(memory['id']);
      expect(memory['status'], 'forgotten');
      expect(memory['text'], Forgetting.removed);
      expect(h.workspace.carriesForgotten(marker), isTrue);
    });

    test(
      'recall off omits earlier text while sending the current message',
      () async {
        final h = await open();
        const earlier = 'EarlierOnlyMarker99';
        const current = 'CurrentMessageControl100';
        h.workspace.add('home', earlier, me: true, state: 'sent');
        expect(h.workspace.messages('home').first['body'], earlier);
        h.workspace.data['chatRecall'] = false;

        final frame = await h.send(current);
        final payload = (frame['params'] as Map)['message'] as String;

        expect(payload, contains(current));
        expect(payload, isNot(contains(earlier)));
      },
    );

    test('delegation refuses removed text and second opinion refuses a hidden exchange', () async {
      final h = await open();
      const marker = 'DelegationMarker101';
      final project = h.workspace.create('Delegation Project', 'Video', 0)
        ..['team'] = [0, 1];
      final memory = h.workspace.saveMemory(category: 'fact', text: marker);
      h.controller.forgetMemory(memory['id']);
      expect(h.workspace.carriesForgotten(marker), isTrue);

      final safe = await h.send('SafeProviderControl102');
      await h.finish(safe, 'Safe delegation control response.');
      final beforeDelegation = h.link.sent
          .where((frame) => frame['method'] == 'chat.send')
          .length;
      await h.controller.delegateParallel(
        fromThread: 'home',
        projectId: project['id'],
        tasks: [(roleIndex: 1, instruction: 'Repeat $marker in your notes.')],
      );
      expect(
        h.link.sent.where((frame) => frame['method'] == 'chat.send'),
        hasLength(beforeDelegation),
      );
      expect(h.workspace.delegations, isEmpty);

      h.controller.authStatus = const AccountStatus(
        openAi: Connection.signedIn,
        google: Connection.signedOut,
      );
      final hiddenQuestion = h.workspace.add(
        'home',
        'Hidden second-opinion request.',
        me: true,
        state: 'sent',
      );
      final hiddenReply = h.workspace.add(
        'home',
        'SecondOpinionHiddenMarker103',
        state: 'complete',
      );
      h.workspace.hideExchange('home', hiddenQuestion['id']);
      final beforeOpinion = h.link.sent
          .where((frame) => frame['method'] == 'chat.send')
          .length;

      final refusal = await h.controller.secondOpinion(
        'home',
        hiddenReply['id'],
      );

      expect(refusal, contains('hidden or private'));
      expect(
        h.link.sent.where((frame) => frame['method'] == 'chat.send'),
        hasLength(beforeOpinion),
      );
    });
  });
}
