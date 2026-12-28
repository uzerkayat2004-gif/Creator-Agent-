import 'dart:convert';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/engine_events.dart' as events;
import 'package:flutter_test/flutter_test.dart';

import 'routing_trials_test.dart' show Box, boot;

Future<void> _waitFor(bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!ready() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void _finish(Box box, String session, String text) {
  box.link.push({
    'type': 'event',
    'event': 'chat',
    'payload': {
      'runId': 'trial',
      'sessionKey': session,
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
}

final _proposals = [
  {
    'title': 'Synthetic bridge engineering paper',
    'url': 'https://example.org/roman-bridge-study',
    'summary': 'A synthetic public source about Roman bridge construction.',
    'supportedClaim': 'Roman builders used durable stone arch techniques.',
    'provider': 'web',
    'publishedAt': '2024-01-02T00:00:00Z',
    'observedAt': '2026-01-03T00:00:00Z',
    'confidence': 'medium',
    'limits': 'Synthetic test evidence; not independently verified.',
  },
];

void main() {
  test(
    'Main Chat assigns work to the exact project manager and item',
    () async {
      final b = await boot();
      final project = b.ws.create(
        'History Shorts',
        'Make historical shorts',
        0,
      );
      final item = b.ws.startBrief(project, 'Roman bridges · 30-second Short');

      final sent = await b.ctrl.sendMessage(
        rawText: 'In my History Shorts project, research Roman bridges for a 30-second Short. Compare two sources. No rendering or publishing.',
        threadKey: 'home',
        forceAi: true,
      );
      expect(sent.outcome, SendOutcome.sentToAi);

      final result = await b.model('ca_delegate_to_role', {
        'projectId': project['id'],
        'itemId': item.id,
        'role': 'Project manager',
        'instruction': 'Plan the Roman bridges Short. Compare two public sources. Do not render or publish.',
        'waitForReply': false,
      });

      expect(result['ok'], isTrue, reason: jsonEncode(result));
      expect(b.ws.delegations, hasLength(1));
      final assignment = b.ws.delegations.single;
      expect(assignment['fromThread'], 'home');
      expect(assignment['toThread'], '${project['id']}/0');
      expect(assignment['projectId'], project['id']);
      expect(assignment['itemId'], item.id);
      expect(assignment['requestId'], isA<String>());
      expect(assignment['status'], anyOf('queued', 'running', 'waiting'));
    },
  );

  test(
    'Main Chat routes a scoped research request through its manager',
    () async {
      final b = await boot();
      final project = b.ws.create(
        'History Shorts',
        'Make historical shorts',
        0,
      );
      final item = b.ws.startBrief(project, 'Roman bridges · 30-second Short');
      final pid = project['id'] as String;
      final managerThread = '$pid/0';
      final researcherThread = '$pid/1';
      final homeSession = b.ws.sessionKeyFor('home');
      final managerSession = b.ws.sessionKeyFor(managerThread);
      final researcherSession = b.ws.sessionKeyFor(researcherThread);

      final sent = await b.ctrl.sendMessage(
        rawText: 'In my History Shorts project, research Roman bridges for a 30-second Short. Compare two sources. No rendering or publishing.',
        threadKey: 'home',
        forceAi: true,
      );
      expect(sent.outcome, SendOutcome.sentToAi);
      final managerJob = await b.ctrl.runProviderTool(
        homeSession,
        'ca_delegate_to_role',
        {
          'projectId': pid,
          'itemId': item.id,
          'role': 'Project manager',
          'instruction': 'Research Roman bridges for a 30-second Short. Compare two sources. No rendering or publishing.',
          'waitForReply': false,
        },
      );
      expect(managerJob['ok'], isTrue, reason: jsonEncode(managerJob));
      await _waitFor(() => b.ctrl.isBusy(managerThread));
      expect(b.ctrl.isBusy(managerThread), isTrue);

      final researcherJob = b.ctrl.runProviderTool(
        managerSession,
        'ca_delegate_to_role',
        {
          'projectId': pid,
          'itemId': item.id,
          'role': 'Researcher',
          'instruction': 'Compare two public sources about Roman bridges and return evidence for the assigned 30-second Short. Do not render or publish.',
          'waitForReply': true,
        },
      );
      await _waitFor(() => b.ctrl.isBusy(researcherThread));
      expect(b.ctrl.isBusy(researcherThread), isTrue);

      final proposal = await b.ctrl.runProviderTool(
        researcherSession,
        'ca_propose_sources',
        {'sources': _proposals},
      );
      expect(proposal['ok'], isTrue, reason: jsonEncode(proposal));
      _finish(b, researcherSession, 'Compared two synthetic public sources.');
      final researcherResult = await researcherJob.timeout(
        const Duration(seconds: 4),
      );
      expect(researcherResult['status'], 'complete');

      _finish(b, managerSession, 'The plan compares two public sources.');
      await _waitFor(() => b.ws.delegations.first['status'] == 'complete');
      _finish(b, homeSession, 'The scoped manager plan is ready.');
      await _waitFor(() => b.ctrl.activeRuns.isEmpty);

      expect(b.ws.delegations, hasLength(2));
      final managerAssignment = b.ws.delegations.singleWhere(
        (entry) => entry['role'] == 0,
      );
      final researchAssignment = b.ws.delegations.singleWhere(
        (entry) => entry['role'] == 1,
      );
      expect(managerAssignment['fromThread'], 'home');
      expect(managerAssignment['toThread'], managerThread);
      expect(managerAssignment['projectId'], pid);
      expect(managerAssignment['itemId'], item.id);
      expect(managerAssignment['status'], 'complete');
      expect(researchAssignment['fromThread'], managerThread);
      expect(researchAssignment['toThread'], researcherThread);
      expect(researchAssignment['parentJobId'], managerAssignment['id']);
      expect(researchAssignment['itemId'], item.id);
      expect(researchAssignment['revisionId'], item.currentRevisionId);
      expect(researchAssignment['childRunId'], 'trial');
      expect(researchAssignment['status'], 'complete');
      expect(
        researchAssignment['receipts'],
        contains(containsPair('tool', 'ca_propose_sources')),
      );
      expect(
        b.ws
            .messages(managerThread)
            .where((message) => message['source'] == 'Researcher report'),
        hasLength(1),
      );
      expect(
        b.ws
            .messages('home')
            .where((message) => message['source'] == 'Project manager report'),
        hasLength(1),
      );
      final savedItem = b.ws.contentItem(item.id)!;
      expect(savedItem.sourceRefs, hasLength(1));
      expect(savedItem.sourceRefs.single['status'], 'unverified');
      expect(savedItem.sourceRefs.single['itemId'], item.id);
      expect(savedItem.sourceRefs.single['revisionId'], item.currentRevisionId);

      final reloaded = Workspace(b.ws.db);
      expect(
        reloaded.delegations
            .where((entry) => entry['projectId'] == pid)
            .map((entry) => entry['status']),
        everyElement('complete'),
      );
      expect(
        reloaded.contentItem(item.id)!.sourceRefs.single['status'],
        'unverified',
      );
    },
  );

  test(
    'Project manager receives scoped Researcher proposals and one report',
    () async {
      final b = await boot();
      final project = b.ws.create(
        'History Shorts',
        'Make historical shorts',
        0,
      );
      final item = b.ws.startBrief(project, 'Roman bridges · 30-second Short');
      final pid = project['id'] as String;
      final managerThread = '$pid/0';
      final researcherThread = '$pid/1';

      final sent = await b.ctrl.sendMessage(
        rawText: 'Compare two public sources about Roman bridges.',
        threadKey: managerThread,
        project: project,
        roleIdx: 0,
        forceAi: true,
      );
      expect(sent.outcome, SendOutcome.sentToAi);

      final childResult = b.ctrl.runProviderTool(
        b.ws.sessionKeyFor(managerThread),
        'ca_delegate_to_role',
        {
          'projectId': pid,
          'itemId': item.id,
          'role': 'Researcher',
          'instruction':
              'Compare two sources about Roman bridges. Research only.',
          'waitForReply': true,
        },
      );
      await _waitFor(() => b.ctrl.isBusy(researcherThread));
      expect(
        b.ctrl.isBusy(researcherThread),
        isTrue,
        reason: 'The tool call must dispatch a real Researcher chat run.',
      );

      final researcherSession = b.ws.sessionKeyFor(researcherThread);
      final grant = b.ctrl.bridge!.capabilityGrant(
        researcherSession,
        'researcher',
      );
      expect(grant, isNotNull);
      expect(grant!.tools, contains('ca_propose_sources'));
      expect(grant.tools, isNot(contains('ca_add_source')));
      for (final forbidden in [
        'ca_add_source',
        'ca_verify_source',
        'ca_read_project_file',
        'ca_read_pdf',
        'ca_browser_open',
        'ca_browser_act',
        'ca_computer_click',
        'ca_publish_post',
      ]) {
        expect(grant.tools, isNot(contains(forbidden)), reason: forbidden);
      }

      final proposal = await b.ctrl.runProviderTool(
        researcherSession,
        'ca_propose_sources',
        {'sources': _proposals},
      );
      expect(proposal['ok'], isTrue, reason: jsonEncode(proposal));

      b.link.push({
        'type': 'event',
        'event': 'chat',
        'payload': {
          'runId': 'trial',
          'sessionKey': researcherSession,
          'seq': 1,
          'state': 'final',
          'message': {
            'role': 'assistant',
            'content': [
              {
                'type': 'text',
                'text': 'Compared two synthetic public sources.',
              },
            ],
          },
        },
      });
      _finish(b, researcherSession, 'Late duplicate callback.');

      final result = await childResult.timeout(const Duration(seconds: 4));
      expect(result['ok'], isTrue, reason: jsonEncode(result));
      expect(result['status'], 'complete');
      final assignment = b.ws.delegations.single;
      expect(assignment['fromThread'], managerThread);
      expect(assignment['toThread'], researcherThread);
      expect(assignment['itemId'], item.id);
      expect(assignment['revisionId'], item.currentRevisionId);
      expect(assignment['status'], 'complete');
      expect(assignment['childRunId'], 'trial');
      expect(assignment['reportId'], isA<String>());
      expect(assignment['sources'], hasLength(1));
      expect(assignment['sources'].single['status'], 'unverified');
      expect(assignment['sources'].single['itemId'], item.id);
      expect(
        assignment['sources'].single['revisionId'],
        item.currentRevisionId,
      );
      expect(
        assignment['receipts'],
        contains(containsPair('tool', 'ca_propose_sources')),
      );
      expect(
        b.ws
            .messages(managerThread)
            .where((m) => m['source'] == 'Researcher report'),
        hasLength(1),
      );
      final savedItem = b.ws.contentItem(item.id)!;
      expect(savedItem.sourceRefs, hasLength(1));
      expect(savedItem.sourceRefs.single['status'], 'unverified');
      expect(savedItem.sourceRefs.single['revisionId'], item.currentRevisionId);
      final reloaded = Workspace(b.ws.db);
      expect(
        reloaded.delegations.single['sources'].single['status'],
        'unverified',
      );
    },
  );

  test(
    'direct Researcher proposals stay in chat until saved or forwarded',
    () async {
      final b = await boot();
      final project = b.ws.create(
        'History Shorts',
        'Make historical shorts',
        0,
      );
      final item = b.ws.startBrief(project, 'Roman bridges · 30-second Short');
      final pid = project['id'] as String;
      final thread = '$pid/1';
      final session = b.ws.sessionKeyFor(thread);

      final sent = await b.ctrl.sendMessage(
        rawText: 'Research Roman bridges for a 30-second Short. Compare two sources. No rendering or publishing.',
        threadKey: thread,
        project: project,
        roleIdx: 1,
        forceAi: true,
      );
      expect(sent.outcome, SendOutcome.sentToAi);
      expect(b.ws.delegations, hasLength(1));
      final assignment = b.ws.delegations.single;
      expect(assignment['direct'], isTrue);
      expect(assignment['fromThread'], thread);
      expect(assignment['toThread'], thread);

      final grant = b.ctrl.bridge!.capabilityGrant(session, 'researcher')!;
      expect(grant.tools, contains('ca_propose_sources'));
      for (final forbidden in [
        'ca_add_source',
        'ca_read_project_file',
        'ca_read_pdf',
        'ca_browser_open',
        'ca_computer_click',
        'ca_publish_post',
      ]) {
        expect(grant.tools, isNot(contains(forbidden)), reason: forbidden);
      }
      final proposal = await b.ctrl.runProviderTool(
        session,
        'ca_propose_sources',
        {'sources': _proposals},
      );
      expect(proposal['ok'], isTrue, reason: jsonEncode(proposal));
      _finish(b, session, 'Compared two synthetic public sources.');
      await _waitFor(() => assignment['status'] == 'complete');

      expect(b.ws.contentItem(item.id)!.sourceRefs, isEmpty);
      final reportMessage = b.ws.findMessageById(
        thread,
        assignment['assistantMessageId'].toString(),
      )!;
      expect(
        reportMessage['assignmentReport']['sources'].single['status'],
        'unverified',
      );
      expect(
        b.ws
            .messages(thread)
            .where((message) => message['source'] == 'Researcher report'),
        isEmpty,
      );
      expect(b.ctrl.saveResearcherSources(assignment['id'].toString()), isNull);
      final saved = b.ws.contentItem(item.id)!;
      expect(saved.sourceRefs, hasLength(1));
      expect(saved.sourceRefs.single['status'], 'unverified');
      expect(saved.sourceRefs.single['revisionId'], item.currentRevisionId);
      final forwarded = await b.ctrl.sendResearchToManager(
        assignment['id'].toString(),
      );
      expect(forwarded['ok'], isTrue, reason: jsonEncode(forwarded));
      expect(
        b.ws.delegations.where((entry) => entry['toThread'] == '$pid/0'),
        hasLength(1),
      );
    },
  );

  test(
    'all six project kinds use policy defaults and preserve stored choices',
    () async {
      final b = await boot();
      const expected = [true, false, true, false, true, true];
      for (var index = 0; index < kinds.length; index++) {
        final project = b.ws.create('Default $index', '', index);
        expect(effectiveProjectRoles(b.ws, project).activeRoles, [
          0,
          if (expected[index]) 1,
        ], reason: kinds[index]);
      }
      final stored = b.ws.create('Stored choice', '', 0);
      stored['policy'] = WorkspacePolicy.fromLegacyProject(stored)
          .copyWith(optionalResearchEnabled: false)
          .toJson();
      Workspace.initializeProjectPolicy(stored);
      expect(effectiveProjectRoles(b.ws, stored).activeRoles, [0]);
    },
  );

  test(
    'a manager cannot substitute another project for its assignment',
    () async {
      final b = await boot();
      final first = b.ws.create('History Shorts', 'Make historical shorts', 0);
      final second = b.ws.create('Founder story', 'Tell the founder story', 1);
      final secondItem = b.ws.startBrief(second, 'Founder profile');
      final thread = '${first['id']}/0';
      final sent = await b.ctrl.sendMessage(
        rawText: 'Review the Short plan.',
        threadKey: thread,
        project: first,
        roleIdx: 0,
        forceAi: true,
      );
      expect(sent.outcome, SendOutcome.sentToAi);
      final result = await b.ctrl.runProviderTool(
        b.ws.sessionKeyFor(thread),
        'ca_delegate_to_role',
        {
          'projectId': second['id'],
          'itemId': secondItem.id,
          'role': 'Researcher',
          'instruction': 'Research the founder story.',
        },
      );
      expect(result['ok'], isFalse);
      expect(b.ws.delegations, isEmpty);
    },
  );

  test(
    'disabling Researcher revokes the grant and discards a late reply',
    () async {
      final b = await boot();
      final project = b.ws.create(
        'History Shorts',
        'Make historical shorts',
        0,
      );
      final item = b.ws.startBrief(project, 'Roman bridges · 30-second Short');
      final pid = project['id'] as String;
      final managerThread = '$pid/0';
      final researcherThread = '$pid/1';
      final managerSession = b.ws.sessionKeyFor(managerThread);
      final researcherSession = b.ws.sessionKeyFor(researcherThread);
      final sent = await b.ctrl.sendMessage(
        rawText: 'Research Roman bridges.',
        threadKey: managerThread,
        project: project,
        roleIdx: 0,
        forceAi: true,
      );
      expect(sent.outcome, SendOutcome.sentToAi);
      final waiting = b.ctrl.runProviderTool(
        managerSession,
        'ca_delegate_to_role',
        {
          'projectId': pid,
          'itemId': item.id,
          'role': 'Researcher',
          'instruction': 'Compare two public sources.',
          'waitForReply': true,
        },
      );
      await _waitFor(() => b.ctrl.isBusy(researcherThread));
      expect(b.ctrl.isBusy(researcherThread), isTrue);
      final assignment = b.ws.delegations.single;
      await b.ctrl.setResearcherEnabled(pid, false);
      expect(assignment['status'], 'cancelled');
      expect(effectiveProjectRoles(b.ws, project).activeRoles, [0]);
      final disabledGrant = b.ctrl.bridge!.capabilityGrant(
        researcherSession,
        'researcher',
      );
      expect(disabledGrant, isNull);

      _finish(b, researcherSession, 'Late reply must not be reported.');
      final result = await waiting.timeout(const Duration(seconds: 4));
      expect(result['status'], 'cancelled');
      expect(
        b.ws
            .messages(managerThread)
            .where((message) => message['source'] == 'Researcher report'),
        isEmpty,
      );
      final direct = await b.ctrl.sendMessage(
        rawText: 'Research one more public source.',
        threadKey: researcherThread,
        project: project,
        roleIdx: 1,
        forceAi: true,
      );
      expect(direct.outcome, SendOutcome.failed);
      expect(b.ws.delegations, hasLength(1));
    },
  );

  test('Researcher is not assigned when no model is connected', () async {
    final b = await boot();
    final project = b.ws.create('History Shorts', 'Make historical shorts', 0);
    b.ctrl.engine.setPhase(events.EnginePhase.stopped, 'Disconnected for test');
    final result = await b.ctrl.sendMessage(
      rawText: 'Research Roman bridges.',
      threadKey: '${project['id']}/1',
      project: project,
      roleIdx: 1,
      forceAi: true,
    );
    expect(result.outcome, SendOutcome.engineUnavailable);
    expect(b.ws.delegations, isEmpty);
  });
}
