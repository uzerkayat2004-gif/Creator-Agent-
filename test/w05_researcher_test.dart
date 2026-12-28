import 'dart:async';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/research_assignment.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

class ResearchToolkit extends CreatorToolkit {
  ResearchToolkit(String dataDir) : super(dataDir: dataDir);
  final started = <Data>[];
  Future<Data> Function(Data)? wait;

  @override
  Future<Data> invoke(
    String tool,
    Data args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    started.add({'tool': tool, ...args});
    return wait == null ? evidence(args) : await wait!(args);
  }

  static Data evidence(Data args) => {
    'ok': true,
    'status': 200,
    'url': args['url'],
    'text': 'The Roman bridge had five arches.',
  };
}

void main() {
  late Directory dir;
  late Workspace ws;
  late AgentController ctrl;
  late ResearchToolkit toolkit;
  late Data project;
  late ContentItem item;
  final t = DateTime.utc(2026, 8, 1);

  void open() {
    ws = Workspace(sqlite3.open('${dir.path}/test.sqlite'));
    toolkit = ResearchToolkit(dir.path);
    ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      toolkit: toolkit,
      clock: () => t,
      autoStart: false,
    );
  }

  setUp(() {
    dir = (Directory('build')..createSync()).createTempSync('w05-');
    open();
    project = ws.create('History', 'Roman bridge', 0);
    item = ws.createContentItem(
      workspaceId: project['id'] as String,
      title: 'Bridge',
    );
  });

  tearDown(() {
    ctrl.dispose();
    ws.dispose();
    dir.deleteSync(recursive: true);
  });

  ResearchAssignment assignment(String key, {int count = 2}) =>
      ResearchAssignment(
        assignmentId: key,
        workspaceId: item.workspaceId,
        itemId: item.id,
        baseVersion: item.currentRevisionId,
        question: 'How many arches did the Roman bridge have?',
        allowedSources: List.generate(
          count,
          (i) => Uri.parse('https://source$i.example/bridge'),
        ),
        deadline: t.add(const Duration(minutes: 1)),
        maxToolCalls: 2,
        requiredEvidence: 2,
        revocationGeneration: WorkspacePolicy.fromLegacyProject(project)
            .policyVersion,
      );

  Future<Data?> run(
    ResearchAssignment a, {
    bool independent = true,
    bool answered = false,
  }) => ctrl.runIndependentResearch(
    a,
    independent: independent,
    alreadyAnswered: answered,
    justification: 'Compare independently published records',
  );

  test('compares figures, retaining unverified evidence only in this brief',()async{
    toolkit.wait=(args)async=>{...ResearchToolkit.evidence(args),
      'text':'The Roman bridge had ${toolkit.started.length+3} arches.'};
    await run(assignment('dispute'));
    final record=ResearchRecord.fromJson(ws.rows('researchRecords').single);
    expect(record.itemId,item.id);
    expect(record.conflicts.single,contains('arches'));
    expect(record.evidence,hasLength(2));
    expect(ws.contentItem(item.id)!.evidence,isEmpty);
  });
  test(
    'only justified independent and scoped work uses the public fetch worker',
    () async {
      ws.add('${item.workspaceId}/0', 'Unrelated manager history');
      expect(await run(assignment('trivial', count: 1)), isNull);
      expect(await run(assignment('direct'), independent: false), isNull);
      expect(await run(assignment('known'), answered: true), isNull);
      final checkpoint = (await run(assignment('eligible')))!;
      expect(checkpoint['state'], 'completed');
      expect(checkpoint['toolCalls'], 2);
      expect(checkpoint['handoff']['sourceLinks'], hasLength(2));
      expect(checkpoint['handoff']['sourcesIndependent'], isTrue);
      expect(
        checkpoint['handoff']['independenceReason'],
        contains('distinct public domains'),
      );
      expect(toolkit.started.map((a) => a['tool']), ['web_fetch', 'web_fetch']);
      expect(
        toolkit.started.toString(),
        isNot(contains('Unrelated manager history')),
      );
      expect(ws.contentItem(item.id)!.evidence, isEmpty);
      final a = assignment('decision');
      final decision = ctrl.requestResearchDecision(
        a,
        'license',
        'Check the source license',
      );
      expect(decision, isNotNull);
      ws.resolveInput(decision!['id'] as String);
      expect(
        ctrl.requestResearchDecision(a, 'license', 'Review that license'),
        same(decision),
      );
      expect(ws.inputRequests, hasLength(1));
      final policy = WorkspacePolicy.fromLegacyProject(project);
      project['policy'] = policy
          .copyWith(optionalResearchEnabled: false)
          .toJson();
      expect(await run(assignment('disabled')), isNull);
    },
  );

  test('same-domain references are not described as independent sources', () async {
    final base = assignment('same-domain');
    final result = (await run(
      ResearchAssignment(
        assignmentId: base.assignmentId,
        workspaceId: base.workspaceId,
        itemId: base.itemId,
        baseVersion: base.baseVersion,
        question: base.question,
        allowedSources: [
          Uri.parse('https://same.example/first'),
          Uri.parse('https://same.example/second'),
        ],
        deadline: base.deadline,
        maxToolCalls: base.maxToolCalls,
        requiredEvidence: base.requiredEvidence,
        revocationGeneration: base.revocationGeneration,
      ),
    ))!;

    expect(result['state'], 'completed');
    expect(result['handoff']['sourcesIndependent'], isFalse);
    expect(
      result['handoff']['independenceReason'],
      contains('independence is not established'),
    );
  });

  test('distinct credited owners can establish independence on one domain', () async {
    final base = assignment('same-domain-owners');
    final sources = [
      Uri.parse('https://same.example/first'),
      Uri.parse('https://same.example/second'),
    ];
    final result = (await run(
      ResearchAssignment(
        assignmentId: base.assignmentId,
        workspaceId: base.workspaceId,
        itemId: base.itemId,
        baseVersion: base.baseVersion,
        question: base.question,
        allowedSources: sources,
        sourceAttributions: {
          sources[0].toString(): 'Channel One',
          sources[1].toString(): 'Channel Two',
        },
        deadline: base.deadline,
        maxToolCalls: base.maxToolCalls,
        requiredEvidence: base.requiredEvidence,
        revocationGeneration: base.revocationGeneration,
      ),
    ))!;

    expect(result['handoff']['sourcesIndependent'], isTrue);
    expect(
      result['handoff']['independenceReason'],
      contains('attribution was not independently verified'),
    );
  });

  test('project-manager delegation can target the optional researcher', () async {
    final projectId = project['id'] as String;
    expect(project['team'], [0]);
    await ctrl.delegateParallel(
      fromThread: '$projectId/0',
      projectId: projectId,
      tasks: [
        (
          roleIndex: 1,
          instruction: 'Find two credible sources for the Roman bridge.',
        ),
      ],
      itemId: item.id,
    );
    expect(ws.delegations.single['toThread'], '$projectId/1');
    expect(ws.delegations.single['status'], 'failed');
  });

  for (final state in [
    'obsolete',
    'archived',
    'revoked',
    'paused',
    'cancelled',
    'interrupted',
  ]) {
    test('late $state result is discarded and checkpoint survives', () async {
      final started = Completer<Data>();
      final release = Completer<Data>();
      toolkit.wait = (args) {
        started.complete(args);
        return release.future;
      };
      final a = assignment('active');
      final work = run(a);
      final args = await started.future;
      expect(await run(assignment('dupe')), isNull);
      switch (state) {
        case 'obsolete':
          ws.updateContentItem(
            item.copyWith(objective: 'Edited while working'),
          );
        case 'archived':
          ws.archiveContentItem(item.id);
        case 'revoked':
          final policy = WorkspacePolicy.fromLegacyProject(project);
          project['policy'] = policy
              .copyWith(policyVersion: policy.policyVersion + 1)
              .toJson();
        case 'paused':
          await ctrl.pauseAll();
          ctrl.resumeAll(t);
        case 'cancelled':
          ctrl.cancelResearch(a.assignmentId);
        case 'interrupted':
          ctrl.dispose();
          ws.dispose();
          open();
      }
      release.complete(ResearchToolkit.evidence(args));
      expect((await work)?['state'], state);
      expect(ctrl.researchCheckpoints.single['state'], state);
      expect(ctrl.researchCheckpoints.single['handoff'], isNull);
      expect(ws.contentItem(item.id)!.evidence, isEmpty);
    });
  }

  test(
    'budget stop retains partial evidence and does not try a third source',
    () async {
      toolkit.wait = (args) async => toolkit.started.length == 1
          ? ResearchToolkit.evidence(args)
          : {'ok': false};
      final result = (await run(assignment('budget', count: 3)))!;
      expect(result['state'], 'budgetStopped');
      expect(result['observations'], hasLength(1));
      expect(toolkit.started, hasLength(2));
      expect(result['handoff']['stopReason'], contains('unavailable'));
    },
  );
}
