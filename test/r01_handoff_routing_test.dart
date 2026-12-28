import 'dart:convert';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/engine_events.dart' as events;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart' show FakeEngine;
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
      final b = await boot(persist: true);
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

      final sentBeforeRestart = b.link.sent.length;
      b.ctrl.dispose();
      b.ws.dispose();
      b.ws = Workspace(sqlite3.open('${b.dir.path}/workspace.sqlite'));
      b.ctrl = AgentController(
        workspace: b.ws,
        dataDir: b.dir.path,
        engine: FakeEngine(b.link),
        autoStart: false,
      );
      expect(
        b.ws.delegations
            .where((entry) => entry['projectId'] == pid)
            .map((entry) => entry['status']),
        everyElement('complete'),
      );
      expect(
        b.ws.contentItem(item.id)!.sourceRefs.single['status'],
        'unverified',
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
      expect(b.link.sent, hasLength(sentBeforeRestart));
    },
  );

  test(
    'Project manager receives scoped Researcher proposals and one report',
    () async {
      final b = await boot(persist: true);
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

      _finish(b, researcherSession, 'Compared two synthetic public sources.');
      _finish(b, researcherSession, 'Compared two synthetic public sources.');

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
      final sentBeforeRestart = b.link.sent.length;
      b.ctrl.dispose();
      b.ws.dispose();
      b.ws = Workspace(sqlite3.open('${b.dir.path}/workspace.sqlite'));
      b.ctrl = AgentController(
        workspace: b.ws,
        dataDir: b.dir.path,
        engine: FakeEngine(b.link),
        autoStart: false,
      );
      final reloadedAssignment = b.ws.delegations.single;
      expect(
        reloadedAssignment['status'],
        'complete',
      );
      expect(reloadedAssignment['reportId'], assignment['reportId']);
      expect(
        reloadedAssignment['sources'].single['status'],
        'unverified',
      );
      expect(b.ws.contentItem(item.id)!.sourceRefs, hasLength(1));
      expect(
        b.ws.messages(managerThread)
            .where((message) => message['source'] == 'Researcher report'),
        hasLength(1),
      );
      expect(b.link.sent, hasLength(sentBeforeRestart));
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
    'all project kinds use policy defaults and preserve stored choices',
    () async {
      final b = await boot();
      const expected = [true, false, true, false, true, true, true, true];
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

  test('two History projects require one question without selecting the first', () async {
    final b = await boot();
    final first = b.ws.create('History', 'First series', 0);
    final second = b.ws.create('History duplicate', 'Second series', 0);
    second['name'] = 'History';
    b.ws.startBrief(first, 'Roman bridges');
    b.ws.startBrief(second, 'Roman bridges');
    const request =
        'In my History project, research Roman bridges for a 30-second Short. Compare two sources.';
    expect(b.ws.active, hasLength(2));
    expect(b.ctrl.isBlockedContent(request), isFalse);
    expect(b.ctrl.isBusy('home'), isFalse);
    expect(b.ctrl.phoneLink.isReader, isFalse);

    final result = await b.ctrl.sendMessage(
      rawText: request,
      threadKey: 'home',
      forceAi: true,
    );

    expect(result.outcome, SendOutcome.handledLocally);
    final questions = b.ws
        .messages('home')
        .where((message) => message['me'] != true)
        .where((message) => '${message['body']}'.trim().endsWith('?'));
    expect(questions, hasLength(1));
    expect(b.ws.delegations, isEmpty);
    expect(b.ws.goals, isEmpty);
  });

  test('Plan the steps creates one scoped manager assignment without production', () async {
    final b = await boot();
    final project = b.ws.create('History Shorts', 'Private', 0);
    final item = b.ws.startBrief(project, 'Roman bridges · 30-second Short');
    final sent = await b.ctrl.sendMessage(
      rawText: 'Plan the steps for the Roman bridges Short. Do not render or post.',
      threadKey: 'home',
      forceAi: true,
    );
    expect(sent.outcome, SendOutcome.sentToAi);
    final result = await b.ctrl.runProviderTool(
      b.ws.sessionKeyFor('home'),
      'ca_delegate_to_role',
      {
        'projectId': project['id'],
        'itemId': item.id,
        'role': 'Project manager',
        'instruction': 'Plan the steps for the Roman bridges Short. Do not render or post.',
        'waitForReply': false,
      },
    );

    expect(result['ok'], isTrue, reason: jsonEncode(result));
    expect(b.ws.delegations, hasLength(1));
    expect(b.ws.delegations.single['itemId'], item.id);
    expect(b.ws.delegations.single['toThread'], '${project['id']}/0');
    expect(b.ws.rows('posts'), isEmpty);
    expect(b.ws.artifacts, isEmpty);
    expect(b.ws.goals, isEmpty);
  });

  test('live-stream goals leave an item for planning and never start a stream', () async {
    final b = await boot();
    final project = b.ws.create('Friday stream', 'Live show', 4);

    final result = await b.ctrl.runProjectGoal(
      project: project,
      objective: 'Plan Friday live stream',
      requestKey: 'live-plan-1',
    );

    expect(result['status'], 'needs_input');
    expect(result['reason'], contains('run-of-show'));
    expect(b.ws.itemForThread('${project['id']}/0'), isNotNull);
    expect(b.ws.goals, isEmpty);
    expect(b.ws.rows('posts'), isEmpty);
    expect(b.link.sent.where((frame) => frame['method'] == 'chat.send'), isEmpty);
  });

  test('a manager-only simple request stays in the manager chat', () async {
    final b = await boot();
    final project = b.ws.create('General', 'Private', 3);
    b.ws.startBrief(project, 'Simple ideas');

    final sent = await b.ctrl.sendMessage(
      rawText: 'Give me three simple angles for this item.',
      threadKey: '${project['id']}/0',
      project: project,
      roleIdx: 0,
      forceAi: true,
    );

    expect(sent.outcome, SendOutcome.sentToAi);
    expect(effectiveProjectRoles(b.ws, project).activeRoles, [0]);
    expect(b.ws.delegations, isEmpty);
    expect(b.ctrl.isBusy('${project['id']}/0'), isTrue);
    expect(b.ctrl.isBusy('${project['id']}/1'), isFalse);
  });

  test('switching to item B and revising A discards A research results', () async {
    final b = await boot();
    final project = b.ws.create('History Shorts', 'Private', 0);
    final itemA = b.ws.startBrief(project, 'Roman bridges');
    final itemB = b.ws.startBrief(project, 'Aqueducts');
    final pid = project['id'] as String;
    final managerThread = '$pid/0';
    final researcherThread = '$pid/1';
    final managerSession = b.ws.sessionKeyFor(managerThread);
    final researcherSession = b.ws.sessionKeyFor(researcherThread);
    final sent = await b.ctrl.sendMessage(
      rawText: 'Compare public sources for Roman bridges.',
      threadKey: managerThread,
      project: project,
      roleIdx: 0,
      forceAi: true,
      assignedItemId: itemA.id,
      assignedRevisionId: itemA.currentRevisionId,
    );
    expect(sent.outcome, SendOutcome.sentToAi);
    final waiting = b.ctrl.runProviderTool(
      managerSession,
      'ca_delegate_to_role',
      {
        'projectId': pid,
        'itemId': itemA.id,
        if (itemA.currentRevisionId != null)
          'revision': itemA.currentRevisionId,
        'role': 'Researcher',
        'instruction': 'Compare two public sources for Roman bridges.',
        'waitForReply': true,
      },
    );
    await _waitFor(() => b.ctrl.isBusy(researcherThread));
    b.ws.focusContent(pid, itemB.id);
    final variant = b.ws.ensureVariant(itemA.id, 'Private review');
    b.ws.commitRevision(
      itemId: itemA.id,
      variantId: variant.id,
      content: {'preview': 'revised-private-cut.mp4'},
      approvalState: PublicationState.privateReview,
    );

    _finish(b, researcherSession, 'Late report about Roman bridges.');
    final result = await waiting.timeout(const Duration(seconds: 4));

    expect(result['status'], isNot('complete'));
    final assignment = b.ws.delegations.single;
    expect(assignment['status'], isNot('complete'));
    expect(assignment['reportId'], isNull);
    expect(b.ws.contentItem(itemA.id)!.sourceRefs, isEmpty);
    expect(b.ws.contentItem(itemB.id)!.sourceRefs, isEmpty);
    expect(
      b.ws.evidenceRecords(
        workspaceId: pid,
        itemId: itemA.id,
        revisionId: b.ws.contentItem(itemA.id)!.currentRevisionId,
        includeProjectLevel: false,
      ),
      isEmpty,
    );
    expect(
      b.ws.messages(managerThread)
          .where((message) => message['source'] == 'Researcher report'),
      isEmpty,
    );
    expect(b.ws.artifacts, isEmpty);
  });

  test('@Researcher reaches the Researcher session, while other aliases stay manager skills', () async {
    final b = await boot();
    final project = b.ws.create('History Shorts', 'Private', 0);
    b.ws.startBrief(project, 'Roman bridges');
    final pid = project['id'] as String;
    final thread = '$pid/1';
    expect(resolveLegacyCommandOrMention('@Researcher compare sources'), isNull);
    for (final (alias, skill) in [
      ('@Editor make the cut clearer', 'hyperframes-shorts'),
      ('@Designer make a cover', 'cover-design'),
      ('@Producer prepare a voiceover', 'shot-requests'),
    ]) {
      expect(resolveLegacyCommandOrMention(alias)?.skillId, skill);
    }

    final sent = await b.ctrl.sendMessage(
      rawText: '@Researcher compare two public sources.',
      threadKey: thread,
      project: project,
      roleIdx: 1,
      forceAi: true,
    );

    expect(sent.outcome, SendOutcome.sentToAi);
    expect(b.ctrl.isBusy(thread), isTrue);
    expect(b.ctrl.isBusy('$pid/0'), isFalse);
    expect(
      b.link.sent.last['params']['sessionKey'],
      b.ws.sessionKeyFor(thread),
    );
  });

  test('trend research uses ca_propose_sources and not the legacy add-source tool', () async {
    final b = await boot();
    final project = b.ws.create('History Shorts', 'Private', 0);
    b.ws.startBrief(project, 'Roman bridges');
    final thread = '${project['id']}/1';
    final session = b.ws.sessionKeyFor(thread);
    final sent = await b.ctrl.sendMessage(
      rawText: 'Research current trends relevant to this Short.',
      threadKey: thread,
      project: project,
      roleIdx: 1,
      forceAi: true,
    );
    expect(sent.outcome, SendOutcome.sentToAi);

    final proposal = await b.ctrl.runProviderTool(
      session,
      'ca_propose_sources',
      {'sources': _proposals},
    );
    final legacy = await b.ctrl.runProviderTool(
      session,
      'ca_add_source',
      {'title': 'Unverified link', 'url': 'https://example.org/trend'},
    );

    expect(proposal['ok'], isTrue, reason: jsonEncode(proposal));
    expect(legacy['ok'], isFalse);
    expect(b.ws.delegations.single['receipts'], contains(
      containsPair('tool', 'ca_propose_sources'),
    ));
  });

  test('Researcher tool calls cannot publish, access accounts, control the device, or verify sources', () async {
    final b = await boot();
    final project = b.ws.create('History Shorts', 'Private', 0);
    b.ws.startBrief(project, 'Roman bridges');
    final thread = '${project['id']}/1';
    final session = b.ws.sessionKeyFor(thread);
    final denied = <(String, Map<String, dynamic>)>[
      (
        'ca_request_approval',
        {
          'action': 'publish',
          'destination': 'YouTube',
          'contentVersion': 'v1',
          'preview': 'Synthetic preview',
        },
      ),
      ('ca_sign_in_request', {'site': 'youtube'}),
      ('ca_get_metrics', {'channel': 'YouTube', 'days': 7}),
      ('ca_browser_tabs', {}),
      ('ca_browser_snapshot', {'projectId': project['id']}),
      ('ca_computer_observe', {}),
      ('ca_browser_open', {'url': 'https://example.org'}),
      (
        'ca_computer_act',
        {'snapshot': 'synthetic', 'ref': 'window', 'action': 'press'},
      ),
      (
        'ca_read_project_file',
        {'projectId': project['id'], 'relativePath': 'private.txt'},
      ),
      ('ca_read_pdf', {'path': '/private/brief.pdf'}),
      (
        'ca_record_draft',
        {
          'source': 'Synthetic idea',
          'xText': 'Synthetic post',
          'linkedInText': 'Synthetic draft',
          'projectId': project['id'],
        },
      ),
      (
        'ca_add_source',
        {
          'projectId': project['id'],
          'title': 'Attempted verified source',
          'url': 'https://example.org/source',
          'claim': 'Synthetic claim',
          'status': 'verified',
        },
      ),
    ];

    for (final (tool, args) in denied) {
      final sent = await b.ctrl.sendMessage(
        rawText: 'Try a public research task.',
        threadKey: thread,
        project: project,
        roleIdx: 1,
        forceAi: true,
        messageId: 'request-$tool',
      );
      expect(sent.outcome, SendOutcome.sentToAi, reason: tool);
      final result = await b.ctrl.runProviderTool(session, tool, args);
      expect(result['ok'], isFalse, reason: '$tool: $result');
      expect(
        result['error'],
        contains('does not allow'),
        reason: '$tool: $result',
      );
      _finish(b, session, 'The requested private action was refused.');
      await _waitFor(() => !b.ctrl.isBusy(thread));
    }
    expect(b.ws.approvals, isEmpty);
    expect(b.ws.rows('posts'), isEmpty);
    expect(b.ws.projectSources(project).where((source) => source['status'] == 'verified'), isEmpty);
  });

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
