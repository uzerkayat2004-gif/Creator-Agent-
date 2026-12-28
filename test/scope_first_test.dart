import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

const _model = 'antigravity-cli/gemini-helium-high';

class _ScopeWorld {
  _ScopeWorld(this.root) {
    workspace = Workspace(sqlite3.openInMemory());
    workspace.chatMode = chatModeDirect;
    workspace.data['activeOpenClawModel'] = _model;
    link = FakeLink();
    engine = FakeEngine(link);
    controller = AgentController(
      workspace: workspace,
      dataDir: root.path,
      engine: engine,
      autoStart: false,
    );
  }

  final Directory root;
  late final Workspace workspace;
  late final FakeLink link;
  late final FakeEngine engine;
  late final AgentController controller;
  late final Data projectA;
  late final Data projectB;
  late final Data projectC;
  late final Data memoryA;
  late final Data memoryB;
  late final Data memoryC;
  late final Data memoryGlobal;
  late final Data oldDraftA;
  late final Data draftB;
  late final Data draftGlobal;
  late final Data draftB2;
  late final String sourceB;
  int _nextRun = 0;

  Future<void> start() async {
    await engine.connect();
    link.onFrame = (frame) {
      if (frame['method'] != 'chat.send') return;
      link.push({
        'type': 'res',
        'id': frame['id'],
        'ok': true,
        'payload': {'runId': 'scope-${++_nextRun}', 'status': 'started'},
      });
    };
    seed();
  }

  void seed() {
    projectA = _project('Project A', 'MARK_A');
    projectB = _project('Project B', 'MARK_B');
    projectC = _project('Project C', 'MARK_C');
    projectC['closed'] = true;

    memoryA = workspace.saveMemory(
      category: 'decision',
      text: 'MARK_A_MEMORY synthetic project note.',
      projectId: projectA['id'],
    );
    memoryB = workspace.saveMemory(
      category: 'decision',
      text: 'MARK_B_MEMORY synthetic project note.',
      projectId: projectB['id'],
    );
    memoryC = workspace.saveMemory(
      category: 'decision',
      text: 'MARK_C_MEMORY synthetic archived note.',
      projectId: projectC['id'],
    );
    memoryGlobal = workspace.saveMemory(
      category: 'decision',
      text: 'MARK_G_MEMORY synthetic workspace note.',
    );

    workspace.task('MARK_G_TASK open all-project action');
    _globalNotesArtifact();

    oldDraftA = workspace.post(
      'MARK_A_OLD_DRAFT',
      'Old A draft text.',
      'Old A linked text.',
      'synthetic',
      '${projectA['id']}/0',
      projectId: projectA['id'],
      emitBubble: false,
    )..['at'] = '2024-01-01T00:00:00.000Z';
    sourceB = 'MARK_B_DUPLICATE';
    draftB = _post(
      source: 'MARK_B_NEW_DRAFT_ONE',
      projectId: projectB['id'],
      at: '2025-01-01T00:00:00.000Z',
    );
    draftGlobal = _post(
      source: 'MARK_G_NEW_DRAFT',
      projectId: null,
      at: '2025-02-01T00:00:00.000Z',
    );
    draftB2 = _post(
      source: 'MARK_B_NEW_DRAFT_TWO',
      projectId: projectB['id'],
      at: '2025-03-01T00:00:00.000Z',
    );

    workspace.addFeedback(
      channel: 'YouTube',
      kind: 'request',
      text: 'MARK_G_FEEDBACK audience request.',
    );
    final published = DateTime.now().subtract(const Duration(days: 2));
    final release = workspace.trackRelease(
      title: 'MARK_G_EVIDENCE post',
      channel: 'X',
      account: 'synthetic account',
      format: 'Short',
      published: published,
    );
    workspace.observeRelease(
      release,
      observed: published.add(const Duration(days: 1)),
      count: 31,
      lesson: 'MARK_G_LESSON observation.',
    );

    _message(
      '${projectA['id']}/1',
      'MARK_A_CHAT project conversation control.',
    );
    _message(
      '${projectB['id']}/0',
      'MARK_B_CHAT private project conversation.',
    );
    _message(
      '${projectC['id']}/0',
      'MARK_C_CHAT archived project conversation.',
    );
  }

  Data _project(String name, String marker) {
    final project = workspace.create(name, '${marker}_GOAL objective', 0);
    workspace.addProjectSource(
      project,
      title: '${marker}_SOURCE',
      url: 'https://synthetic.test/$marker',
      claim: '${marker}_CLAIM',
    );
    workspace.task(
      '${marker}_TASK open project action',
      project: project['id'],
    );
    _notesArtifact(marker, project['id']);
    return project;
  }

  void _notesArtifact(String marker, String projectId) {
    final dir = Directory(
      '${root.path}${Platform.pathSeparator}artifacts${Platform.pathSeparator}$projectId',
    )..createSync(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}notes.txt')
      ..writeAsStringSync('$marker notes file content.');
    workspace.addArtifact(
      projectId: projectId,
      role: 1,
      kind: 'notes',
      title: '${marker}_ARTIFACT notes.txt',
      path: file.path,
      summary: '$marker artifact',
    );
  }

  void _globalNotesArtifact() {
    final dir = Directory(
      '${root.path}${Platform.pathSeparator}artifacts${Platform.pathSeparator}global',
    )..createSync(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}notes.txt')
      ..writeAsStringSync('MARK_G_ARTIFACT notes file content.');
    workspace.artifacts.add({
      'id': 'global-notes-artifact',
      'projectId': null,
      'role': 0,
      'kind': 'notes',
      'title': 'MARK_G_ARTIFACT notes.txt',
      'path': file.path,
      'summary': 'MARK_G global artifact',
    });
  }

  Data _post({
    required String source,
    required String? projectId,
    required String at,
  }) => workspace.post(
    source,
    '$source X text',
    '$source LinkedIn text',
    'synthetic',
    projectId == null ? 'home' : '$projectId/0',
    projectId: projectId,
    emitBubble: false,
  )..['at'] = at;

  Data _message(String thread, String text) =>
      workspace.add(thread, text, me: true, origin: 'openclaw', state: 'sent');

  Map<String, dynamic> caller(Data project, {int role = 0}) => {
    'sessionKey': workspace.sessionKeyFor('${project['id']}/$role'),
    'agentId': roleAgentIds[role],
  };

  Future<Map<String, dynamic>> sendPair(String text, Data project) async {
    final before = link.sent.length;
    final result = await controller.sendMessage(
      rawText: text,
      threadKey: '${project['id']}/0',
      project: project,
      roleIdx: 0,
      forceAi: true,
      isPairDraft: true,
    );
    expect(result.outcome, SendOutcome.sentToAi);
    return link.sent
        .skip(before)
        .lastWhere((frame) => frame['method'] == 'chat.send');
  }

  Future<void> finish(Map<String, dynamic> frame) async {
    final params = frame['params'] as Map;
    link.push({
      'type': 'event',
      'event': 'chat',
      'payload': {
        'runId': 'scope-$_nextRun',
        'sessionKey': params['sessionKey'],
        'seq': 1,
        'state': 'final',
        'message': {
          'role': 'assistant',
          'content': [
            {
              'type': 'text',
              'text': '{"X":"ScopePositiveControl","LinkedIn":"ScopePositiveControl"}',
            },
          ],
        },
      },
    });
    await Future<void>.delayed(Duration.zero);
  }

  Future<void> close() async {
    controller.dispose();
    workspace.dispose();
  }
}

void main() {
  group('Scope before selection', () {
    late Directory temp;
    late _ScopeWorld world;

    setUp(() async {
      temp = Directory.systemTemp.createTempSync('ca_issue5_');
      world = _ScopeWorld(temp);
      await world.start();
    });

    tearDown(() async {
      await world.close();
      final root = Directory.systemTemp.resolveSymbolicLinksSync();
      final actual = temp.resolveSymbolicLinksSync();
      if (Directory(actual).parent.path == root &&
          Directory(actual).uri.pathSegments.last.startsWith('ca_issue5_')) {
        await temp.delete(recursive: true);
      }
    });

    test('project provider payload selects scoped records before force-pair ranking', () async {
      final filePaths = world.workspace.artifacts
          .where((artifact) => artifact['kind'] == 'notes')
          .map((artifact) => '${artifact['path']}')
          .toList();
      expect(filePaths, hasLength(4));
      expect(filePaths.every((path) => path.endsWith('notes.txt')), isTrue);
      expect(filePaths.every((path) => File(path).existsSync()), isTrue);
      final fileContents = filePaths
          .map((path) => File(path).readAsStringSync())
          .join('\n');
      expect(fileContents, contains('MARK_A'));
      expect(fileContents, contains('MARK_B'));
      expect(fileContents, contains('MARK_C'));
      expect(fileContents, contains('MARK_G'));
      expect(
        File(
          filePaths.firstWhere((path) => path.contains(world.projectA['id'])),
        ).readAsStringSync(),
        contains('MARK_A'),
      );
      expect(
        world.workspace.rows('posts').take(3).map((post) => post['source']),
        containsAll([
          world.draftB2['source'],
          world.draftGlobal['source'],
          world.draftB['source'],
        ]),
      );
      expect(world.oldDraftA['at'], '2024-01-01T00:00:00.000Z');
      expect(world.memoryB['text'], contains('MARK_B_MEMORY'));
      expect(world.memoryC['text'], contains('MARK_C_MEMORY'));
      expect(world.memoryGlobal['text'], contains('MARK_G_MEMORY'));
      expect(
        world.projectB['sources'].any(
          (source) => source['title'] == 'MARK_B_SOURCE',
        ),
        isTrue,
      );
      expect(
        world.projectC['sources'].any(
          (source) => source['title'] == 'MARK_C_SOURCE',
        ),
        isTrue,
      );
      expect(
        world.workspace.tasks.any(
          (task) => task['text'] == 'MARK_B_TASK open project action',
        ),
        isTrue,
      );
      expect(
        world.workspace.tasks.any(
          (task) => task['text'] == 'MARK_C_TASK open project action',
        ),
        isTrue,
      );
      expect(
        world.workspace.tasks.any(
          (task) => task['text'] == 'MARK_G_TASK open all-project action',
        ),
        isTrue,
      );

      final frame = await world.sendPair(
        'Create a distinct pair about memory notes.',
        world.projectA,
      );
      final payload = (frame['params'] as Map)['message'] as String;

      expect(payload, contains('MARK_A_GOAL'));
      expect(payload, contains('MARK_A_SOURCE'));
      expect(payload, contains('MARK_A_ARTIFACT'));
      expect(payload, contains('MARK_A_TASK'));
      expect(payload, contains('MARK_A_OLD_DRAFT'));
      expect(payload, contains('MARK_A_MEMORY'));
      expect(payload, contains('MARK_G_MEMORY'));
      expect(payload, isNot(contains('MARK_B_GOAL')));
      expect(payload, isNot(contains('MARK_B_SOURCE')));
      expect(payload, isNot(contains('MARK_B_ARTIFACT')));
      expect(payload, isNot(contains('MARK_B_TASK')));
      expect(payload, isNot(contains('MARK_B_NEW_DRAFT')));
      expect(payload, isNot(contains('MARK_C_GOAL')));
      expect(payload, isNot(contains('MARK_C_SOURCE')));
      expect(payload, isNot(contains('MARK_C_ARTIFACT')));
      expect(payload, isNot(contains('MARK_C_TASK')));
      expect(payload, isNot(contains('MARK_G_NEW_DRAFT')));
      expect(payload, isNot(contains('MARK_G_TASK')));
      await world.finish(frame);
    });

    test('Main excludes archived open tasks and labels tasks while channel data is explicit', () {
      expect(world.projectB['goal'], contains('MARK_B_GOAL'));
      expect(world.projectC['goal'], contains('MARK_C_GOAL'));
      expect(
        world.workspace.tasks.any(
          (task) => task['text'] == 'MARK_C_TASK open project action',
        ),
        isTrue,
      );
      expect(
        world.workspace.tasks.any(
          (task) => task['text'] == 'MARK_B_TASK open project action',
        ),
        isTrue,
      );
      final mainPrompt = world.controller.buildScopedPrompt(
        'Summarize open tasks, audience feedback, and post results.',
        null,
        0,
      );
      expect(mainPrompt, contains('[Project A] MARK_A_TASK'));
      expect(mainPrompt, contains('[Project B] MARK_B_TASK'));
      expect(mainPrompt, contains('[all projects] MARK_G_TASK'));
      expect(mainPrompt, isNot(contains('MARK_C_TASK')));
      expect(mainPrompt, contains('MARK_G_FEEDBACK'));
      expect(mainPrompt, contains('MARK_G_EVIDENCE'));
      expect(mainPrompt, contains('MARK_G_LESSON'));

      final projectPrompt = world.controller.buildScopedPrompt(
        'Review audience feedback and post results for this project.',
        world.projectA,
        0,
      );
      expect(
        projectPrompt,
        contains(
          'These are channel-wide (all projects), not records of this project.',
        ),
      );
      expect(projectPrompt, contains('MARK_G_FEEDBACK'));
      expect(projectPrompt, contains('MARK_G_EVIDENCE'));
      expect(projectPrompt, contains('MARK_A_TASK'));
      expect(projectPrompt, isNot(contains('MARK_B_GOAL')));
      expect(projectPrompt, isNot(contains('MARK_C_GOAL')));
      expect(projectPrompt, isNot(contains('MARK_B_TASK')));
      expect(projectPrompt, isNot(contains('MARK_C_TASK')));
    });

    test(
      'record-draft returns only a generic warning for an outside duplicate',
      () async {
        // Simulate an older social-manager workspace before retirement.
        world.projectA.remove('policy');
        world.projectA['team'] = [...world.projectA['team'] as List, 3];
        world.workspace.sessionKeyFor('${world.projectA['id']}/3');
        final outside = world.workspace.post(
          world.sourceB,
          'Outside X version.',
          'Outside LinkedIn version.',
          'synthetic',
          '${world.projectB['id']}/0',
          projectId: world.projectB['id'],
          emitBubble: false,
        );
        expect(outside['source'], 'MARK_B_DUPLICATE');
        final result = await world.controller.bridge!.dispatch(
          'ca_record_draft',
          {
            'projectId': world.projectA['id'],
            'source': outside['source'],
            'xText': (outside['X'] as List).last,
            'linkedInText': (outside['LinkedIn'] as List).last,
          },
          world.caller(world.projectA, role: 3),
        );

        expect(result['ok'], isTrue);
        expect(
          result['similarRecentAngle'],
          'A similar idea was drafted outside this project recently.',
        );
        expect(jsonEncode(result), isNot(contains('MARK_B_DUPLICATE')));
        expect(
          world.workspace
              .rows('posts')
              .any(
                (post) =>
                    post['projectId'] == world.projectB['id'] &&
                    post['source'] == 'MARK_B_DUPLICATE',
              ),
          isTrue,
        );
        expect(
          world.workspace
              .rows('posts')
              .any(
                (post) =>
                    post['id'] == result['postId'] &&
                    post['projectId'] == world.projectA['id'],
              ),
          isTrue,
        );
      },
    );

    test(
      'project recall excludes B and Main labels archived C as read-only',
      () {
        expect(
          world.workspace
              .messages('${world.projectB['id']}/0')
              .any((message) => '${message['body']}'.contains('MARK_B_CHAT')),
          isTrue,
        );
        expect(
          world.workspace
              .messages('${world.projectC['id']}/0')
              .any((message) => '${message['body']}'.contains('MARK_C_CHAT')),
          isTrue,
        );
        final projectContext = world.workspace.recallContext(
          '${world.projectA['id']}/1',
          'What does MARK_B_CHAT say?',
        );
        expect(projectContext, contains('MARK_A_CHAT'));
        expect(projectContext, isNot(contains('MARK_B_CHAT')));

        final mainContext = world.workspace.recallContext(
          'home',
          'What does MARK_C_CHAT say?',
        );
        expect(mainContext, contains('MARK_C_CHAT'));
        expect(mainContext, contains('Project C (archived, read only)'));
      },
    );

    test(
      'memory search dispatch returns only project and global memories',
      () async {
        expect(world.memoryB['text'], contains('MARK_B_MEMORY'));
        expect(world.memoryC['text'], contains('MARK_C_MEMORY'));
        final result = await world.controller.bridge!.dispatch(
          'ca_memory_search',
          {'query': 'memory'},
          world.caller(world.projectA),
        );
        expect(result['ok'], isTrue);
        final items = (result['items'] as List).cast<Map>();
        final encoded = jsonEncode(items);

        expect(encoded, contains('MARK_A_MEMORY'));
        expect(encoded, contains('MARK_G_MEMORY'));
        expect(encoded, isNot(contains('MARK_B_MEMORY')));
        expect(encoded, isNot(contains('MARK_C_MEMORY')));
        expect(
          items.firstWhere(
            (item) => '${item['text']}'.contains('MARK_A_MEMORY'),
          )['scope'],
          'project',
        );
        expect(
          items.firstWhere(
            (item) => '${item['text']}'.contains('MARK_G_MEMORY'),
          )['scope'],
          'global',
        );
      },
    );
  });
}
