import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/production/production_job.dart';
import 'package:creator_agent/engine/production/timeline_store.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'private_work_support.dart';
import 'production_ops_test.dart' show reaction;

class _RecordingToolkit extends CreatorToolkit {
  _RecordingToolkit(String dataDir) : super(dataDir: dataDir);
  final calls = <(String, String?)>[];
  String? jobId;

  @override
  String? get activeJobId => jobId;

  @override
  Future<Map<String, dynamic>> invoke(
    String command,
    Map<String, dynamic> args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    calls.add((command, projectId));
    final file = File('${outputDirFor(projectId).path}/out.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('ok');
    return {'ok': true, 'path': file.path, 'bytes': 2};
  }
}

void main() {
  group('creator_bridge Slice C', () {
    late Directory root;
    late Workspace ws;
    late _RecordingToolkit toolkit;
    late CreatorBridgeServer bridge;
    late Data project;
    late Data other;
    late ContentItem item;
    late ContentItem otherItem;
    late String pid;
    late String otherPid;

    setUp(() {
      root = Directory.systemTemp.createTempSync('ca-bridge-slice-c-');
      ws = Workspace(sqlite3.openInMemory());
      ws.data['migrationState'] = {'status': 'completed'};
      project = ws.create('Shorts', 'Roman bridges Short', 0);
      other = ws.create('Other', 'Foreign project', 0);
      pid = project['id'] as String;
      otherPid = other['id'] as String;
      item = ws.updateContentItem(
        ws.createContentItem(workspaceId: pid, title: 'Bridges').copyWith(
              stage: 'production',
            ),
      );
      otherItem = ws.updateContentItem(
        ws.createContentItem(workspaceId: otherPid, title: 'Foreign').copyWith(
              stage: 'production',
            ),
      );
      toolkit = _RecordingToolkit(root.path);
      bridge = CreatorBridgeServer(
        workspace: ws,
        toolkit: toolkit,
        dataDir: root.path,
        assignmentItem: (thread) => thread == 'home' ? null : item,
        onTimeline: (thread, args, current) async => {
          'ok': true,
          'thread': thread,
          'projectId': args['projectId'],
          'action': args['action'],
          'active': current(),
        },
      );
    });

    tearDown(() async {
      await bridge.stop();
      ws.dispose();
      root.deleteSync(recursive: true);
    });

    Map<String, dynamic> pm([String? projectId]) => {
      'sessionKey': ws.sessionKeyFor('${projectId ?? pid}/0'),
      'agentId': 'project-manager',
    };

    Map<String, dynamic> cm() => {
      'sessionKey': ws.sessionKeyFor('home'),
      'agentId': 'creator-manager',
    };

    test('creator-manager allows local non-publishing writes on migrated project', () async {
      final writeRes = await bridge.dispatch(
        'ca_write_project_file',
        {
          'projectId': pid,
          'relativePath': 'notes/script.txt',
          'content': 'Roman bridges still stand.',
        },
        cm(),
      );
      expect(writeRes['ok'], isTrue, reason: '$writeRes');
      expect(toolkit.calls, [('write_project_file', pid)]);

      final taskRes = await bridge.dispatch(
        'ca_add_task',
        {'projectId': pid, 'text': 'Review final cut'},
        cm(),
      );
      expect(taskRes['ok'], isTrue, reason: '$taskRes');

      final draftRes = await bridge.dispatch(
        'ca_record_draft',
        {
          'projectId': pid,
          'source': 'Roman bridges still stand because of lime mortar.',
          'xText': 'Roman bridges still stand.',
        },
        cm(),
      );
      expect(draftRes['ok'], isTrue, reason: '$draftRes');
    });

    test('creator-manager keeps gates for browser/desktop writes and archived projects', () async {
      final browserAct = await bridge.dispatch(
        'ca_browser_act',
        {'projectId': pid, 'action': 'click', 'ref': 'e1'},
        cm(),
      );
      expect(browserAct['ok'], isFalse);
      expect(
        '${browserAct['error']}',
        anyOf(contains('workspace assignment'), contains('does not have permission')),
      );

      final desktopAct = await bridge.dispatch(
        'ca_computer_act',
        {'snapshot': 's', 'ref': 'r', 'action': 'press'},
        cm(),
      );
      expect(desktopAct['ok'], isFalse);

      ws.archiveProject(other, closed: true);
      final archivedWrite = await bridge.dispatch(
        'ca_write_project_file',
        {'projectId': otherPid, 'relativePath': 'x.txt', 'content': 'blocked'},
        cm(),
      );
      expect(archivedWrite['ok'], isFalse);
      expect(archivedWrite['error'], contains('archived'));
    });

    test('ca_timeline rejects cross-project mismatch and allows scoped goalJob', () async {
      final mismatch = await bridge.dispatch(
        'ca_timeline',
        {'projectId': otherPid, 'itemId': item.id, 'action': 'read'},
        pm(),
      );
      expect(mismatch['ok'], isFalse);

      final sibling = ws.updateContentItem(
        ws.createContentItem(workspaceId: pid, title: 'Sibling').copyWith(
              stage: 'production',
            ),
      );
      final job = ws.createGoal(projectId: pid, title: 'Bridges', steps: []);
      job.addAll({
        'status': 'running',
        'actor': 'project-manager',
        'projectId': pid,
        'itemId': item.id,
        'baseVersion': item.currentRevisionId,
        'stage': item.stage,
        'inputVersion': ws.goalInputVersion(item),
      });
      toolkit.jobId = job['id'] as String;

      final okGoal = await bridge.dispatch(
        'ca_timeline',
        {'projectId': pid, 'itemId': item.id, 'action': 'read'},
        {...pm(), 'goalJob': job['id']},
      );
      expect(okGoal['ok'], isTrue, reason: '$okGoal');

      final wrongItem = await bridge.dispatch(
        'ca_timeline',
        {'projectId': pid, 'itemId': sibling.id, 'action': 'read'},
        {...pm(), 'goalJob': job['id']},
      );
      expect(wrongItem['ok'], isFalse);

      final staleJob = await bridge.dispatch(
        'ca_timeline',
        {'projectId': pid, 'itemId': item.id, 'action': 'read'},
        {...pm(), 'goalJob': 'stale-id'},
      );
      expect(staleJob['ok'], isFalse);

      final omittedProjectPm = await bridge.dispatch(
        'ca_timeline',
        {'itemId': item.id, 'action': 'read'},
        pm(),
      );
      expect(omittedProjectPm['ok'], isTrue, reason: '$omittedProjectPm');

      final omittedProjectCm = await bridge.dispatch(
        'ca_timeline',
        {'itemId': item.id, 'action': 'read'},
        cm(),
      );
      expect(omittedProjectCm['ok'], isFalse);
    });

    test('ca_analyze_footage rejects cross-project mismatch and defaults omitted projectId for PM', () async {
      final mismatch = await bridge.dispatch(
        'ca_analyze_footage',
        {
          'projectId': otherPid,
          'itemId': otherItem.id,
          'assets': <Map<String, dynamic>>[],
        },
        pm(),
      );
      expect(mismatch['ok'], isFalse);

      final omittedProjectCm = await bridge.dispatch(
        'ca_analyze_footage',
        {'itemId': item.id, 'assets': <Map<String, dynamic>>[]},
        cm(),
      );
      expect(omittedProjectCm['ok'], isFalse);
      expect(omittedProjectCm['error'], contains('active item'));

      // Empty assets fails validation inside _footage.run (proving it passed scope check).
      final omittedProjectPm = await bridge.dispatch(
        'ca_analyze_footage',
        {'itemId': item.id, 'assets': <Map<String, dynamic>>[]},
        pm(),
      );
      expect('${omittedProjectPm['error']}', isNot(contains('current project')));
    });
  });

  group('ProductionJob natural requests', () {
    test('allows natural local Short production requests without blocking on narrow regex', () {
      for (final request in [
        'Make a 30-second YouTube Short about Roman bridges with voiceover and captions',
        'Build and render a vertical Short about why cats purr',
        'Assemble the timeline from my intro shot and B-roll',
        'Can you create a YouTube Short about ancient Rome?',
        'Make a private Short about Roman bridges, do not publish',
      ]) {
        expect(ProductionJob.actionFor(request), isNotNull, reason: request);
        expect(ProductionJob.allowsAction(request, 'import'), isTrue, reason: request);
        expect(ProductionJob.allowsAction(request, 'edit'), isTrue, reason: request);
        expect(ProductionJob.allowsAction(request, 'preview'), isTrue, reason: request);
        expect(ProductionJob.allowsAction(request, 'status'), isTrue, reason: request);
        expect(ProductionJob.allowsAction(request, 'cancel'), isFalse, reason: request);
        expect(ProductionJob.allowsAction(request, 'pin'), isFalse, reason: request);
      }
      expect(
        ProductionJob.allowsAction(
          'Make a 30-second YouTube Short about Roman bridges',
          'finish',
        ),
        isTrue,
      );
      expect(
        ProductionJob.allowsAction(
          'Make a preview of this Short about canals',
          'finish',
        ),
        isFalse,
      );
    });

    test('keeps chatter, questions, analysis, quotes, negations, tasks and publish blocked', () {
      for (final request in [
        'analyze only',
        'just save this',
        'how do I preview?',
        'transcript: finish the cut',
        '"finish the cut"',
        'do not render',
        'Only discuss: sync mic to reference',
        'Hi, how are you?',
        'Tell me a joke about cats',
        'Write a script for my YouTube Short',
        'Add a task to record my Short tomorrow',
        'Publish my YouTube Short',
        'Create a Short and upload it to YouTube',
        'Delete my project files',
        'Make a Short — research only',
        'Should I build a Short about bridges?',
      ]) {
        expect(ProductionJob.actionFor(request), isNull, reason: request);
        expect(ProductionJob.allowsAction(request, 'edit'), isFalse, reason: request);
        expect(ProductionJob.allowsAction(request, 'finish'), isFalse, reason: request);
      }
    });

    test('natural request does not hijack route() but allows structured ops in command()', () async {
      final root = Directory.systemTemp.createTempSync('ca-prod-natural-');
      final p = WorkProfile(root)..close();
      final toolkit = WorkToolkit(root.path, media: false);
      p
        ..toolkit = toolkit
        ..open();
      try {
        final project = p.ws.create('Private cuts', 'History', 0);
        final pid = project['id'] as String;
        final item = p.ws.startBrief(project, 'Bridges').id;
        final store = TimelineStore(toolkit.workspaceOutputDir(pid));
        final t = reaction();
        for (final asset in t.assets) {
          projectFile(store.projectDir, asset.path).writeAsStringSync(jsonEncode(asset.id));
        }
        store.save(t.withChanges({'projectId': pid, 'itemId': item}));

        const ask = 'Build a 20-second YouTube Short about Roman bridges and set up captions';
        expect(p.app.work.production.route(ask, '$pid/0', project), isNull);

        final edited = await p.app.work.production.command(
          '$pid/0',
          {
            'projectId': pid,
            'itemId': item,
            'action': 'edit',
            'version': 1,
            'ops': [
              {'op': 'split', 'id': 'camera', 'frame': 350},
            ],
          },
          requestId: 'nat-1',
          text: ask,
        );
        expect(edited['ok'], isTrue, reason: '$edited');
        expect(store.load(item)!.version, 2);
      } finally {
        p.close();
        root.deleteSync(recursive: true);
      }
    });
  });
}
