import 'dart:io';

import 'package:creator_agent/data/shared_folder.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/run_store.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/retry_policy.dart';
import 'package:creator_agent/tools/tool_catalog.g.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

class _Closed extends Error {}

/// The app closing at a chosen point of a tool call: the store stops there and
/// nothing after it is written.
class _ClosingStore extends RunStore {
  _ClosingStore(super.db, {required this.beforeEffect});

  final bool beforeEffect;

  @override
  StepStart beginStep({
    required String run,
    required String tool,
    required Map args,
    required bool changes,
    bool reuse = false,
  }) {
    final step = super.beginStep(run: run, tool: tool, args: args, changes: changes, reuse: reuse);
    if (beforeEffect && !{'ca_write_project_file', 'ca_copy_shared_file'}.contains(tool)) {
      throw _Closed();
    }
    return step;
  }

  @override
  void saveIntent(String step, Map<String, dynamic> intent) {
    super.saveIntent(step, intent);
    if (beforeEffect) throw _Closed();
  }

  @override
  StepState? endStep(String step, Map<String, dynamic> result, {bool keep = true}) => throw _Closed();
}

/// Whole requests through the controller and tool dispatch, on a database file
/// that is closed without warning and opened again.
void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('flow'));
  tearDown(() => dir.deleteSync(recursive: true));

  const task = {'text': 'Film the intro'};
  const note = {'category': 'decision', 'text': 'Captions stay under two lines'};

  // Replay receipts from the pre-policy host. Current workspaces reject
  // legacy direct writes and specialist threads (see repair_workflow_test).
  Data legacyProject(Workspace ws) {
    ws.data['migrationState'] = {'status': 'legacy'};
    final project = ws.create('Rome', 'Short', 0)
      ..remove('policy')
      ..remove('workspacePolicy');
    ws.startBrief(project, 'Recovery item');
    return project;
  }

  Future<(Workspace, AgentController, FakeLink)> open() async {
    final ws = Workspace(sqlite3.open('${dir.path}/creator.sqlite'));
    for(final p in ws.projects) {
      p
        ..remove('policy')
        ..remove('workspacePolicy');
    }
    ws.data['activeOpenClawModel'] = 'openai/default';
    final link = FakeLink();
    final bot = AgentController(workspace: ws, dataDir: dir.path, engine: buildFakeEngine(link), autoStart: false);
    await (bot.engine as FakeEngine).connect();
    link.onFrame = (f) {
      if (f['method'] == 'chat.send') {
        link.push({'type': 'res', 'id': f['id'], 'ok': true, 'payload': {'runId': 'run-${f['id']}', 'status': 'started'}});
      }
    };
    return (ws, bot, link);
  }

  Future<String> ask(AgentController bot, {String? retry}) async {
    final sent = await bot.sendMessage(
      rawText: 'Add the intro to my tasks please', threadKey: 'home', forceAi: true, retryUserMessageId: retry,
    );
    expect(sent.outcome, SendOutcome.sentToAi);
    return bot.activeRunFor('home')!.record!;
  }

  String askedId(Workspace ws) => '${ws.messages('home').lastWhere((m) => m['me'] == true)['id']}';
  Data reply(Workspace ws, String run) => ws.messages('home').firstWhere((m) => m['record'] == run);

  Future<void> waitFor(bool Function() condition) async {
    for (var i = 0; i < 200 && !condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(condition(), isTrue);
  }

  Future<void> waitForDelegation(
    AgentController bot,
    String thread,
    Future<Map<String, dynamic>> pending,
  ) async {
    Map<String, dynamic>? result;
    pending.then((value) => result = value);
    await waitFor(() => bot.isBusy(thread) || result != null);
    expect(bot.isBusy(thread), isTrue, reason: 'Delegation result: $result');
  }

  /// Runs [tool] for the open reply and closes the app at the chosen point.
  Future<String> closeDuring(
    String tool,
    Map<String, dynamic> args, {
    required bool beforeEffect,
    Future<Map<String, dynamic>> Function(Workspace, AgentController)? prepare,
  }) async {
    final (ws, bot, _) = await open();
    final run = await ask(bot);
    final host = CreatorBridgeServer(
      workspace: ws, dataDir: dir.path, runs: _ClosingStore(ws.db, beforeEffect: beforeEffect),
    );
    await expectLater(
      host.dispatch(tool, prepare == null ? args : await prepare(ws, bot), {
        'sessionKey': ws.sessionKeyFor('home'),
        'run': run,
      }),
      throwsA(isA<_Closed>()),
    );
    bot.dispose();
    ws.db.dispose(); // No goodbye: nothing in memory is written.
    return run;
  }

  test('Closed after a task was saved and before its result: known done, retry adds nothing', () async {
    final first = await closeDuring('ca_add_task', task, beforeEffect: false);
    final (ws, bot, _) = await open();
    expect(ws.tasks, hasLength(1));
    expect(bot.runs.find(first)!.state, RunState.failed, reason: 'nothing is left to confirm');
    expect(reply(ws, first)['state'], 'error');
    expect(reply(ws, first)['changeState'], 'done');
    expect(ws.data[openStepsKey], isEmpty);

    await ask(bot, retry: askedId(ws));
    final again = await bot.runProviderTool(ws.sessionKeyFor('home'), 'ca_add_task', task);
    expect(again['alreadyDone'], isTrue);
    expect(again['recovered'], isTrue);
    expect(ws.tasks, hasLength(1));
    bot.dispose();
    ws.dispose();
  });

  test('Closed before the task was saved: known not done, retry adds it once', () async {
    final first = await closeDuring('ca_add_task', task, beforeEffect: true);
    final (ws, bot, _) = await open();
    expect(ws.tasks, isEmpty);
    expect(bot.runs.find(first)!.state, RunState.failed);
    expect(reply(ws, first)['changeState'], 'notDone');

    await ask(bot, retry: askedId(ws));
    expect((await bot.runProviderTool(ws.sessionKeyFor('home'), 'ca_add_task', task))['ok'], isTrue);
    expect(ws.tasks, hasLength(1));
    bot.dispose();
    ws.dispose();
  });

  test('A local write after its effect is recovered and reused', () async {
    const args = {'relativePath': 'notes.txt', 'content': 'intro'};
    final first = await closeDuring(
      'ca_write_project_file',
      args,
      beforeEffect: false,
    );
    final (ws, bot, _) = await open();
    final file = File(
      '${bot.toolkit.outputDirFor(null).path}${Platform.pathSeparator}notes.txt',
    );
    expect(file.existsSync(), isTrue);
    expect(file.readAsStringSync(), 'intro');
    expect(bot.runs.find(first)!.state, RunState.failed);
    expect(reply(ws, first)['changeState'], 'done');

    await ask(bot, retry: askedId(ws));
    final again = await bot.runProviderTool(
      ws.sessionKeyFor('home'),
      'ca_write_project_file',
      args,
    );
    expect(again['alreadyDone'], isTrue);
    expect(again['recovered'], isTrue);
    expect(file.readAsStringSync(), 'intro');
    bot.dispose();
    ws.dispose();
  });

  test('A local write before its effect is retried, including when old content is present', () async {
    const args = {'relativePath': 'notes.txt', 'content': 'intro'};
    final first = await closeDuring(
      'ca_write_project_file',
      args,
      beforeEffect: true,
    );
    final (ws, bot, _) = await open();
    var file = File(
      '${bot.toolkit.outputDirFor(null).path}${Platform.pathSeparator}notes.txt',
    );
    expect(file.existsSync(), isFalse);
    expect(bot.runs.find(first)!.state, RunState.failed);
    expect(reply(ws, first)['changeState'], 'notDone');

    await ask(bot, retry: askedId(ws));
    expect(
      (await bot.runProviderTool(
        ws.sessionKeyFor('home'),
        'ca_write_project_file',
        args,
      ))['ok'],
      isTrue,
    );
    expect(file.readAsStringSync(), 'intro');
    bot.dispose();
    ws.dispose();

    final old = await closeDuring(
      'ca_write_project_file',
      args,
      beforeEffect: true,
      prepare: (ws, bot) async {
        final file = File(
          '${bot.toolkit.outputDirFor(null).path}${Platform.pathSeparator}notes.txt',
        );
        file.writeAsStringSync('older content');
        return args;
      },
    );
    final (oldWs, oldBot, _) = await open();
    file = File(
      '${oldBot.toolkit.outputDirFor(null).path}${Platform.pathSeparator}notes.txt',
    );
    expect(oldBot.runs.find(old)!.state, RunState.failed);
    expect(reply(oldWs, old)['changeState'], 'notDone');
    expect(file.readAsStringSync(), 'older content');

    await ask(oldBot, retry: askedId(oldWs));
    expect(
      (await oldBot.runProviderTool(
        oldWs.sessionKeyFor('home'),
        'ca_write_project_file',
        args,
      ))['ok'],
      isTrue,
    );
    expect(file.readAsStringSync(), 'intro');
    oldBot.dispose();
    oldWs.dispose();
  });

  test('A shared copy is recovered, while a pre-existing copy is not mistaken for it', () async {
    final source = (Directory('build')..createSync(recursive: true)).createTempSync('shared-evidence-');
    addTearDown(() => source.deleteSync(recursive: true));
    File('${source.path}${Platform.pathSeparator}notes.md')
        .writeAsStringSync('Original words');

    Future<Map<String, dynamic>> prepare(
      Workspace ws,
      AgentController bot,
    ) async {
      final project = legacyProject(ws);
      expect(SharedFolder(ws, dataDir: dir.path).share(project, source.path), isNull);
      ws.save();
      return {'projectId': project['id'], 'file': 'notes.md'};
    }

    final first = await closeDuring(
      'ca_copy_shared_file',
      const {},
      beforeEffect: false,
      prepare: prepare,
    );
    final (ws, bot, _) = await open();
    final project = ws.projects.single;
    final output = bot.toolkit.outputDirFor('${project['id']}');
    var shared = Directory('${output.path}${Platform.pathSeparator}shared');
    expect(shared.listSync().whereType<File>(), hasLength(1));
    expect(
      File(shared.listSync().whereType<File>().single.path).readAsStringSync(),
      'Original words',
    );
    expect(bot.runs.find(first)!.state, RunState.failed);
    expect(reply(ws, first)['changeState'], 'done');

    final copyArgs = {'projectId': project['id'], 'file': 'notes.md'};
    await ask(bot, retry: askedId(ws));
    expect(
      (await bot.runProviderTool(
        ws.sessionKeyFor('home'),
        'ca_copy_shared_file',
        copyArgs,
      ))['alreadyDone'],
      isTrue,
    );
    expect(shared.listSync().whereType<File>(), hasLength(1));
    bot.dispose();
    ws.dispose();

    final before = await closeDuring(
      'ca_copy_shared_file',
      const {},
      beforeEffect: true,
      prepare: (ws, bot) async {
        final args = await prepare(ws, bot);
        final folder = Directory(
          '${bot.toolkit.outputDirFor('${args['projectId']}').path}${Platform.pathSeparator}shared',
        )..createSync(recursive: true);
        File('${folder.path}${Platform.pathSeparator}notes.md')
            .writeAsStringSync('Original words');
        return args;
      },
    );
    final (beforeWs, beforeBot, _) = await open();
    final beforeProject = beforeWs.projects.single;
    shared = Directory(
      '${beforeBot.toolkit.outputDirFor('${beforeProject['id']}').path}${Platform.pathSeparator}shared',
    );
    expect(beforeBot.runs.find(before)!.state, RunState.failed);
    expect(reply(beforeWs, before)['changeState'], 'notDone');
    expect(shared.listSync().whereType<File>(), hasLength(1));

    await ask(beforeBot, retry: askedId(beforeWs));
    expect(
      (await beforeBot.runProviderTool(
        beforeWs.sessionKeyFor('home'),
        'ca_copy_shared_file',
        {'projectId': beforeProject['id'], 'file': 'notes.md'},
      ))['ok'],
      isTrue,
    );
    expect(shared.listSync().whereType<File>(), hasLength(2));
    beforeBot.dispose();
    beforeWs.dispose();
  });

  test(
    'A hand-off interrupted before its change waits for the creator',
    () async {
      expect(savedWithWorkspace, isNot(contains('ca_delegate_to_role')));
      final first = await closeDuring(
        'ca_delegate_to_role',
        const {},
        beforeEffect: true,
        prepare: (ws, _) async {
          final social = roles.indexOf('Social manager');
          final project = legacyProject(ws)..['team'] = [0, social];
          ws.save();
          return {
            'projectId': project['id'],
            'role': 'Social manager',
            'instruction': 'Draft the caption for the Rome short',
            'waitForReply': true,
          };
        },
      );
      final (ws, bot, _) = await open();
      expect(bot.runs.find(first)!.state, RunState.needsConfirmation);
      expect(reply(ws, first)['changeState'], 'unknown');
      expect(reply(ws, first)['changeNote'], contains('may or may not'));

      final auto = await bot.sendMessage(
        rawText: 'Add the intro to my tasks please',
        threadKey: 'home',
        forceAi: true,
        retryUserMessageId: askedId(ws),
        automated: true,
      );
      expect(auto.outcome, SendOutcome.failed);
      expect(bot.runs.latest(askedId(ws))!.state, RunState.needsConfirmation);
      bot.dispose();
      ws.dispose();
    },
  );

  test('Stopping a reply keeps "stopped" apart from what its last change did', () async {
    final (ws, bot, _) = await open();
    final first = await ask(bot);
    // The change is under way in a worker when the creator presses stop.
    final step = bot.runs.beginStep(run: first, tool: 'ca_add_task', args: task, changes: true);
    await bot.cancelRun('home');
    expect(reply(ws, first)['state'], 'aborted');
    expect(reply(ws, first)['changeState'], 'checking');
    expect(reply(ws, first)['changeNote'], startsWith('Checking previous result'));
    expect(bot.runs.events(first).map((e) => e.kind), contains('change_outstanding'));

    // A retry while it is still under way waits instead of doing it again.
    await ask(bot, retry: askedId(ws));
    final session = ws.sessionKeyFor('home');
    final waiting = await bot.runProviderTool(session, 'ca_add_task', task);
    expect(waiting['checking'], isTrue);
    expect(ws.tasks, isEmpty);

    // The stopped worker's answer arrives late: it settles the change and
    // leaves the stopped reply stopped.
    expect(bot.runs.endStep(step.stepId, {'ok': true, 'taskId': 't1'}), StepState.done);
    expect(bot.runs.find(first)!.state, RunState.cancelled);
    await bot.cancelRun('home');
    await ask(bot, retry: askedId(ws));
    final settled = await bot.runProviderTool(session, 'ca_add_task', task);
    expect(settled['alreadyDone'], isTrue);
    expect(settled['taskId'], 't1');
    expect(ws.tasks, isEmpty, reason: 'the retry did not add it itself');
    bot.dispose();
    ws.dispose();
  });

  test('A tool that answers after its reply was stopped is recorded on that reply', () async {
    final (ws, bot, link) = await open();
    final social = roles.indexOf('Social manager');
    final project = legacyProject(ws)..['team'] = [0, social];
    final thread = '${project['id']}/$social';
    final first = await ask(bot);
    final session = ws.sessionKeyFor('home');
    final handOff = {
      'projectId': project['id'],
      'itemId': ws.itemForThread('${project['id']}/0')!.id,
      'role': 'Social manager',
      'instruction': 'Draft the caption for the Rome short',
      'waitForReply': true,
    };
    final pending = bot.runProviderTool(session, 'ca_delegate_to_role', handOff);
    await waitForDelegation(bot, thread, pending);
    final child = bot.activeRunFor(thread)!.record!;
    expect(bot.runs.openChildren(first).single.id, child);
    final before = ws.memoryItems.length;
    expect((await bot.runProviderTool(ws.sessionKeyFor(thread), 'ca_memory_save', note))['ok'], isTrue);
    expect(ws.memoryItems, hasLength(before + 1));

    await bot.cancelRun('home');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(bot.isBusy(thread), isFalse, reason: 'stopping the parent stops the specialist');
    expect(bot.runs.find(child)!.state, RunState.cancelled);
    expect(link.sent.where((f) => f['method'] == 'chat.abort'), hasLength(2));
    expect(ws.delegations.single['status'], 'cancelled');
    await pending;
    expect(reply(ws, first)['state'], 'aborted');

    // Retrying creates a fresh assignment without duplicating the saved fact.
    await ask(bot, retry: askedId(ws));
    final again = bot.runProviderTool(session, 'ca_delegate_to_role', handOff);
    await waitForDelegation(bot, thread, again);
    expect(
      bot.runs.find(bot.activeRunFor(thread)!.record!)!.requestId,
      isNot(bot.runs.find(child)!.requestId),
    );
    expect((await bot.runProviderTool(ws.sessionKeyFor(thread), 'ca_memory_save', note))['ok'], isTrue);
    expect(ws.memoryItems, hasLength(before + 1));
    await bot.cancelRun('home');
    await again;
    bot.dispose();
    ws.dispose();
  });

  test('A late local write updates the stopped reply with its result', () async {
    final (ws, bot, _) = await open();
    final first = await ask(bot);
    const args = {'relativePath': 'late.txt', 'content': 'finished after stop'};
    final pending = bot.runProviderTool(
      ws.sessionKeyFor('home'),
      'ca_write_project_file',
      args,
    );

    await bot.cancelRun('home');
    expect(reply(ws, first)['state'], 'aborted');
    expect(reply(ws, first)['changeState'], 'checking');

    final result = await pending;
    final file = File(
      '${bot.toolkit.outputDirFor(null).path}${Platform.pathSeparator}late.txt',
    );
    expect(result['stop'], isTrue);
    expect(file.existsSync(), isTrue);
    expect(file.readAsStringSync(), 'finished after stop');
    expect(reply(ws, first)['changeState'], 'done');
    expect(reply(ws, first)['changeNote'], contains('finished'));
    bot.dispose();
    ws.dispose();
  });

  test('An interrupted specialist change needs creator confirmation before retry', () async {
    final (ws, bot, _) = await open();
    final social = roles.indexOf('Social manager');
    final project = legacyProject(ws)..['team'] = [0, social];
    final thread = '${project['id']}/$social';
    final parent = await ask(bot);
    final parentMessage = askedId(ws);
    final session = ws.sessionKeyFor('home');
    final childSession = ws.sessionKeyFor(thread);
    final handOff = {
      'projectId': project['id'],
      'itemId': ws.itemForThread('${project['id']}/0')!.id,
      'role': 'Social manager',
      'instruction': 'Draft the caption for the Rome short',
      'waitForReply': true,
    };
    final pending = bot.runProviderTool(session, 'ca_delegate_to_role', handOff);
    await waitForDelegation(bot, thread, pending);
    final child = bot.activeRunFor(thread)!.record!;
    await waitFor(() => bot.activeRunFor(thread)?.runId != null);
    bot.runs.beginStep(
      run: child,
      tool: 'ca_browser_act',
      args: const {'action': 'click', 'ref': 'e1'},
      changes: true,
    );

    bot.dispose();
    await pending;
    ws.db.dispose();
    final (reopened, retryBot, link) = await open();
    expect(retryBot.runs.find(child)!.state, RunState.needsConfirmation);
    expect(retryBot.runs.find(parent)!.state, RunState.failed);
    expect(retryBot.runs.find(child)!.uncertain, isTrue);

    final auto = await retryBot.sendMessage(
      rawText: 'Add the intro to my tasks please',
      threadKey: 'home',
      forceAi: true,
      retryUserMessageId: parentMessage,
      automated: true,
    );
    expect(auto.outcome, SendOutcome.sentToAi);
    expect(
      link.sent.where(
        (frame) =>
            frame['method'] == 'chat.send' &&
            (frame['params'] as Map)['sessionKey'] == childSession,
      ),
      isEmpty,
    );
    await retryBot.cancelRun('home');

    await ask(retryBot, retry: parentMessage);
    final result = await retryBot.runProviderTool(
      reopened.sessionKeyFor('home'),
      'ca_delegate_to_role',
      handOff,
    );
    expect(result['outcomeUnknown'], isTrue);
    expect(result['error'], contains('interrupted during a change'));
    expect(
      link.sent.where(
        (frame) =>
            frame['method'] == 'chat.send' &&
            (frame['params'] as Map)['sessionKey'] == childSession,
      ),
      isEmpty,
    );
    retryBot.dispose();
    reopened.dispose();
  });

  test('A completed specialist hand-off is recovered without sending it twice', () async {
    final (ws, bot, link) = await open();
    final social = roles.indexOf('Social manager');
    final project = legacyProject(ws)..['team'] = [0, social];
    final thread = '${project['id']}/$social';
    final parent = await ask(bot);
    final parentMessage = askedId(ws);
    final handOff = {
      'projectId': project['id'],
      'itemId': ws.itemForThread('${project['id']}/0')!.id,
      'role': 'Social manager',
      'instruction': 'Draft the caption for the Rome short',
      'waitForReply': true,
    };
    final pending = bot.runProviderTool(
      ws.sessionKeyFor('home'),
      'ca_delegate_to_role',
      handOff,
    );
    await waitForDelegation(bot, thread, pending);
    final child = bot.activeRunFor(thread)!.record!;
    final childSession = ws.sessionKeyFor(thread);
    final childFrame = link.sent.lastWhere(
      (frame) =>
          frame['method'] == 'chat.send' &&
          (frame['params'] as Map)['sessionKey'] == childSession,
    );
    const specialistReply = 'The social caption is ready.';
    link.push({
      'type': 'event',
      'event': 'chat',
      'payload': {
        'runId': 'run-${childFrame['id']}',
        'sessionKey': childSession,
        'seq': 1,
        'state': 'final',
        'message': {'content': specialistReply},
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(bot.runs.find(child)!.state, RunState.completed);

    await pending;
    bot.dispose();
    ws.db.dispose();
    final (reopened, retryBot, retryLink) = await open();
    expect(retryBot.runs.find(parent)!.state, RunState.failed);
    expect(reopened.delegations.single['status'], 'complete');

    await ask(retryBot, retry: parentMessage);
    final before = retryLink.sent.where(
      (frame) =>
          frame['method'] == 'chat.send' &&
          (frame['params'] as Map)['sessionKey'] == childSession,
    ).length;
    final result = await retryBot.runProviderTool(
      reopened.sessionKeyFor('home'),
      'ca_delegate_to_role',
      handOff,
    );
    expect(result['alreadyDone'], isTrue);
    expect(result['status'], 'complete');
    expect(result['reply'], specialistReply);
    expect(
      retryLink.sent.where(
        (frame) =>
            frame['method'] == 'chat.send' &&
            (frame['params'] as Map)['sessionKey'] == childSession,
      ),
      hasLength(before),
    );
    retryBot.dispose();
    reopened.dispose();
  });

  test('A deleted output is refused instead of being silently recreated', () async {
    final (ws, bot, _) = await open();
    const args = {'relativePath': 'gone.txt', 'content': 'first result'};
    final first = await ask(bot);
    final session = ws.sessionKeyFor('home');
    final completed = await bot.runProviderTool(
      session,
      'ca_write_project_file',
      args,
    );
    expect(completed['ok'], isTrue);
    final file = File(completed['path'] as String);
    expect(file.existsSync(), isTrue);

    await bot.cancelRun('home');
    file.deleteSync();
    final retry = await ask(bot, retry: askedId(ws));
    final refused = await bot.runProviderTool(
      session,
      'ca_write_project_file',
      args,
    );
    expect(retry, isNot(first));
    expect(refused['ok'], isFalse);
    expect(refused['alreadyDone'], isTrue);
    expect(refused['error'], contains('no longer there'));
    expect(file.existsSync(), isFalse);
    bot.dispose();
    ws.dispose();
  });

  test('A retried draft revision checks the latest version before changing it', () async {
    final first = await closeDuring(
      'ca_revise_draft',
      const {},
      beforeEffect: true,
      prepare: (ws, _) async {
        final post = ws.post(
          'Setup',
          'Old X',
          'Old LinkedIn',
          'test',
          'home',
        );
        ws.save();
        return {
          'postId': post['id'],
          'channel': 'X',
          'text': 'Retry text',
          'baseVersion': 1,
        };
      },
    );
    final (ws, bot, _) = await open();
    final post = ws.rows('posts').single;
    expect(bot.runs.find(first)!.state, RunState.failed);
    ws.reviseDraftChannel(post, 'X', 'Creator text');
    final versionCount = (post['X'] as List).length;

    await ask(bot, retry: askedId(ws));
    final refused = await bot.runProviderTool(
      ws.sessionKeyFor('home'),
      'ca_revise_draft',
      {
        'postId': post['id'],
        'channel': 'X',
        'text': 'Retry text',
        'baseVersion': 1,
      },
    );
    expect(refused['error'], contains('changed since you read it'));
    expect(refused['currentText'], 'Creator text');
    expect((post['X'] as List).length, versionCount);
    expect(post['X'], ['Old X', 'Creator text']);
    bot.dispose();
    ws.dispose();
  });

  test('A retried shared copy requires the creator to share the folder again', () async {
    final source = (Directory('build')..createSync(recursive: true)).createTempSync('shared-revalidate-');
    addTearDown(() => source.deleteSync(recursive: true));
    File('${source.path}${Platform.pathSeparator}notes.md')
        .writeAsStringSync('Original words');
    final first = await closeDuring(
      'ca_copy_shared_file',
      const {},
      beforeEffect: true,
      prepare: (ws, _) async {
        final project = legacyProject(ws);
        expect(SharedFolder(ws, dataDir: dir.path).share(project, source.path), isNull);
        return {'projectId': project['id'], 'file': 'notes.md'};
      },
    );
    final (ws, bot, _) = await open();
    final project = ws.projects.single;
    expect(bot.runs.find(first)!.state, RunState.failed);
    expect(reply(ws, first)['changeState'], 'notDone');
    SharedFolder(ws, dataDir: dir.path).stop(project);

    await ask(bot, retry: askedId(ws));
    final refused = await bot.runProviderTool(
      ws.sessionKeyFor('home'),
      'ca_copy_shared_file',
      {'projectId': project['id'], 'file': 'notes.md'},
    );
    expect(refused['needsUser'], isTrue);
    final shared = Directory(
      '${bot.toolkit.outputDirFor('${project['id']}').path}${Platform.pathSeparator}shared',
    );
    expect(
      shared.existsSync() ? shared.listSync() : const <FileSystemEntity>[],
      isEmpty,
    );
    bot.dispose();
    ws.dispose();
  });

  test('A retry sends to the creator-selected current model', () async {
    final (ws, bot, link) = await open();
    const text = 'Suggest one harmless idea for a short video.';
    for(final p in ws.projects){p.remove('policy');}
    ws.data['activeOpenClawModel'] = 'openai/model-A';
    link.onFrame = (frame) {
      if (frame['method'] == 'chat.send') {
        link.push({
          'type': 'res',
          'id': frame['id'],
          'ok': false,
          'error': {'message': 'model unavailable', 'code': 'INVALID_REQUEST'},
        });
      }
    };
    final first = await bot.sendMessage(
      rawText: text,
      threadKey: 'home',
      forceAi: true,
    );
    expect(first.outcome, SendOutcome.failed);
    final message = askedId(ws);
    final firstSend = link.sent.singleWhere((frame) => frame['method'] == 'chat.send');
    expect((firstSend['params'] as Map)['model'], 'openai/model-A');

    for(final p in ws.projects){p.remove('policy');}
    ws.data['activeOpenClawModel'] = 'openai/model-B';
    link.onFrame = (frame) {
      if (frame['method'] == 'chat.send') {
        link.push({
          'type': 'res',
          'id': frame['id'],
          'ok': true,
          'payload': {'runId': 'retry-run', 'status': 'started'},
        });
      }
    };
    final retry = await bot.sendMessage(
      rawText: text,
      threadKey: 'home',
      forceAi: true,
      retryUserMessageId: message,
    );
    expect(retry.outcome, SendOutcome.sentToAi);
    final sends = link.sent.where((frame) => frame['method'] == 'chat.send');
    expect(sends, hasLength(2));
    expect((sends.last['params'] as Map)['model'], 'openai/model-B');
    bot.dispose();
    ws.dispose();
  });

  test('Concurrent delivery of one message creates one saved run and one send', () async {
    final (ws, bot, link) = await open();
    const messageId = 'duplicate-message';
    final first = bot.sendMessage(
      rawText: 'Give me one short video idea.',
      threadKey: 'home',
      forceAi: true,
      messageId: messageId,
    );
    final duplicate = bot.sendMessage(
      rawText: 'Give me one short video idea.',
      threadKey: 'home',
      forceAi: true,
      messageId: messageId,
    );

    final results = await Future.wait([first, duplicate]);
    expect(results.map((result) => result.outcome), [
      SendOutcome.sentToAi,
      SendOutcome.failed,
    ]);
    expect(
      link.sent.where((frame) => frame['method'] == 'chat.send'),
      hasLength(1),
    );
    expect(
      ws.db.select(
        'SELECT COUNT(*) AS n FROM engine_runs WHERE request_id=?',
        [messageId],
      ).single['n'],
      1,
    );
    bot.dispose();
    ws.dispose();
  });

  test('One identical change per reply; a second needs a new creator message', () async {
    final (ws, bot, _) = await open();
    const args = {'text': 'Film the intro'};
    final session = ws.sessionKeyFor('home');
    await ask(bot);
    final first = await bot.runProviderTool(session, 'ca_add_task', args);
    final duplicate = await bot.runProviderTool(session, 'ca_add_task', args);
    expect(first['ok'], isTrue);
    expect(duplicate['alreadyDone'], isTrue);
    expect(ws.tasks, hasLength(1));

    await bot.cancelRun('home');
    await ask(bot, retry: askedId(ws));
    final retriedFirst = await bot.runProviderTool(session, 'ca_add_task', args);
    expect(retriedFirst['alreadyDone'], isTrue);
    expect(ws.tasks, hasLength(1));

    await bot.cancelRun('home');
    await ask(bot);
    final secondMessage = askedId(ws);
    final secondChange = await bot.runProviderTool(session, 'ca_add_task', args);
    expect(secondChange['ok'], isTrue);
    expect(secondChange['alreadyDone'], isNot(true));
    expect(ws.tasks, hasLength(2));

    await bot.cancelRun('home');
    await ask(bot, retry: secondMessage);
    final retriedSecond = await bot.runProviderTool(session, 'ca_add_task', args);
    expect(retriedSecond['alreadyDone'], isTrue);
    expect(ws.tasks, hasLength(2));
    await bot.cancelRun('home');
    bot.dispose();
    ws.dispose();
  });

  test('Connection loss keeps an unfinished change checking on retry', () async {
    final (ws, bot, link) = await open();
    final first = await ask(bot);
    const args = {'text': 'Film the intro'};
    bot.runs.beginStep(
      run: first,
      tool: 'ca_add_task',
      args: args,
      changes: true,
    );
    final active = bot.activeRunFor('home')!;
    link.push({
      'type': 'event',
      'event': 'chat',
      'payload': {
        'runId': active.runId,
        'sessionKey': ws.sessionKeyFor('home'),
        'seq': 1,
        'state': 'error',
        'errorMessage': 'connection lost',
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(reply(ws, first)['state'], 'error');
    expect(reply(ws, first)['changeState'], 'checking');
    expect(bot.runs.events(first).map((event) => event.kind), contains('change_outstanding'));
    expect(ws.tasks, isEmpty);

    await ask(bot, retry: askedId(ws));
    final checking = await bot.runProviderTool(
      ws.sessionKeyFor('home'),
      'ca_add_task',
      args,
    );
    expect(checking['checking'], isTrue);
    expect(ws.tasks, isEmpty);
    expect(bot.runs.openChanges(first), hasLength(1));
    await bot.cancelRun('home');
    bot.dispose();
    ws.dispose();
  });

  test('A saved result for generated media is reused only while its file exists', () async {
    final (ws, bot, _) = await open();
    final editor = roles.indexOf('Editor');
    final project = legacyProject(ws)..['team'] = [0, editor];
    final thread = '${project['id']}/$editor';
    Future<String> askEditor({String? retry}) async {
      final sent = await bot.sendMessage(
        rawText: 'Pull review frames from the cut', threadKey: thread, project: project, roleIdx: editor,
        forceAi: true, retryUserMessageId: retry,
      );
      expect(sent.outcome, SendOutcome.sentToAi);
      return bot.activeRunFor(thread)!.record!;
    }

    String asked() => '${ws.messages(thread).lastWhere((m) => m['me'] == true)['id']}';
    final file = File('${dir.path}/frames.jpg')..writeAsStringSync('x');
    const tool = 'ca_extract_frames';
    final folder = bot.toolkit.outputDirFor('${project['id']}')..createSync(recursive: true);
    final args = {'path': (File('${folder.path}/cut.mp4')..writeAsStringSync('not a video')).path};
    expect(retryPolicyFor(tool), RetryPolicy.reuseResult);
    final first = await askEditor();
    final step = bot.runs.beginStep(run: first, tool: tool, args: args, changes: toolCatalog[tool]!.changes);
    bot.runs.endStep(step.stepId, {'ok': true, 'path': file.path});
    await bot.cancelRun(thread);

    final second = await askEditor(retry: asked());
    final session = ws.sessionKeyFor(thread);
    final reused = await bot.runProviderTool(session, tool, args);
    expect(reused['alreadyDone'], isTrue);
    expect(reused['path'], file.path);
    await bot.cancelRun(thread);

    file.deleteSync();
    final third = await askEditor(retry: asked());
    final redone = await bot.runProviderTool(session, tool, args);
    expect(redone['alreadyDone'], isNot(true), reason: 'a saved success is not proof the file is there');
    expect(redone['ok'], isFalse, reason: 'the tool itself ran and found no video');
    expect(bot.runs.events(second).map((e) => e.kind), isNot(contains('step_redone')));
    expect(bot.runs.events(third).map((e) => e.kind), contains('step_redone'));
    bot.dispose();
    ws.dispose();
  });

  test('A retry checks the project again instead of trusting the first attempt', () async {
    final (ws, bot, _) = await open();
    final project = legacyProject(ws);
    final args = {'projectId': project['id'], 'title': 'Publish the short'};
    final first = await ask(bot);
    // The first attempt was cut off before the change, then the project was archived.
    final step = bot.runs.beginStep(run: first, tool: 'ca_add_milestone', args: args, changes: true);
    bot.runs.endStep(step.stepId, {'ok': false, 'error': 'Not reached.'});
    await bot.cancelRun('home');
    project['closed'] = true;

    await ask(bot, retry: askedId(ws));
    final refused = await bot.runProviderTool(ws.sessionKeyFor('home'), 'ca_add_milestone', args);
    expect(refused['error'], contains('archived'));
    project['closed'] = false;
    await bot.cancelRun('home');
    await ask(bot, retry: askedId(ws));
    expect((await bot.runProviderTool(ws.sessionKeyFor('home'), 'ca_add_milestone', args))['ok'], isTrue);
    bot.dispose();
    ws.dispose();
  });

  test('Every tool states what a retry may do with it', () {
    expect(retryPolicies.keys.toSet(), toolCatalog.keys.toSet());
    for (final MapEntry(key: tool, value: spec) in toolCatalog.entries) {
      if (spec.changes) expect(retryPolicies[tool], RetryPolicy.once, reason: tool);
      if (savedWithWorkspace.contains(tool)) expect(spec.changes, isTrue, reason: tool);
    }
  });
}
