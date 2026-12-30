import 'dart:io';

import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/intent.dart';
import 'package:creator_agent/data/operations.dart';
import 'package:creator_agent/data/publishing.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Workspace ws;
  late Directory dir;
  late AgentController ctrl;

  setUp(() {
    ws = Workspace(sqlite3.openInMemory());
    dir = Directory.systemTemp.createTempSync('creator-accept-');
    ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      autoStart: false,
    );
  });
  tearDown(() {
    ctrl.dispose();
    ws.dispose();
    dir.deleteSync(recursive: true);
  });

  test('R3 a greeting goes to the AI and never gets a ready-made reply', () async {
    expect(
      classifyMessage("Hey, what's up?", inProject: false).kind,
      MessageKind.greetingOnly,
    );
    expect(
      classifyMessage('What worked yesterday?', inProject: false).kind,
      MessageKind.chat,
    );
    final greet = await ctrl.sendMessage(rawText: "Hey, what's up?", threadKey: 'home');
    expect(greet.outcome, isNot(SendOutcome.handledLocally));
    expect(ws.messages('home').where((m) => m['me'] != true && m['origin'] == 'local'), isEmpty);
  });

  test('R6 every new project starts with the manager', () {
    for (var kind = 0; kind < kinds.length; kind++) {
      final project = ws.create('Project $kind', 'Goal', kind);
      expect(project['team'], [0]);
    }
  });

  test('R8 LinkedIn tone change leaves X and history narration unchanged', () {
    ws.profile['xVoice'] = 'short and dry';
    ws.profile['historyNarration'] = 'calm documentary';
    ws.setChannelPreference('LinkedIn', 'tone', 'warmer and more specific');
    expect(ws.profile['linkedinTone'], 'warmer and more specific');
    expect(ws.profile['xVoice'], 'short and dry');
    expect(ws.profile['historyNarration'], 'calm documentary');
  });

  test('R9 vacation changes planning without leaking the private story', () {
    ws.setAvailability(
      publicReason: 'Away',
      until: DateTime.now().add(const Duration(days: 30)),
      privateStory: 'Family is staying at the lake house',
    );
    final note = ws.planningWindowNote();
    expect(note, contains('Planning window is limited'));
    expect(note, isNot(contains('lake house')));
    final prompt = ctrl.buildScopedPrompt('What should I plan this month?', null, 0);
    expect(prompt, isNot(contains('lake house')));
    expect(
      ws.searchMemory(query: 'lake', includePrivate: false),
      isEmpty,
    );
  });

  test('R10 current schedule wins and history remains available', () {
    final night = ws.saveMemory(
      category: 'preference',
      text: 'Night streams at 10 PM',
    );
    ws.saveMemory(
      category: 'preference',
      text: 'Morning streams at 8 AM',
      supersedesId: night['id'].toString(),
    );
    final current = ws.searchMemory(query: 'streams');
    expect(current.single['text'], contains('Morning'));
    final history = ws.searchMemory(query: 'streams', includeHistorical: true);
    expect(history.any((m) => m['text'].toString().contains('Night')), isTrue);
  });

  test('R11 a one-off formal email does not change the default X voice', () {
    ws.add('home', 'Please make this email more formal just this once', me: true, origin: 'openclaw', state: 'sent');
    ws.learnFromTurn('home', ws.messages('home').last);
    expect(ws.memoryItems, isEmpty);
    ws.profile['xVoice'] = 'casual';
    expect(ws.channelVoice('X'), 'casual');
  });

  test('R13 protected notes stay out of prompts, drafts, and exports', () async {
    ws.profile['private'] = 'lake house';
    ws.saveMemory(
      category: 'fact',
      text: 'The lake house alarm code is private',
      isPrivate: true,
    );
    ws.add('home', 'Do not mention the lake house', me: true, origin: 'local', state: 'local');
    final prompt = ctrl.buildScopedPrompt('Draft a founder post', null, 0);
    expect(prompt, isNot(contains('lake house')));
    expect(prompt, isNot(contains('alarm code')));
    final file = await Operations.exportWorkspace(ws, dir.path);
    final exported = file.readAsStringSync();
    expect(exported, isNot(contains('lake house')));
    expect(exported, isNot(contains('alarm code')));
  });

  test('daily briefs default on for new and migrated workspaces', () {
    expect(ws.dailyEnabled, isTrue);
    final db = sqlite3.openInMemory();
    final created = Workspace(db);
    created.data.remove('offerDailyBrief');
    created.save();
    final migrated = Workspace(db);
    expect(migrated.dailyEnabled, isTrue);
    migrated.dispose();
  });

  test('R15 daily brief runs once after a missed morning and records last run', () {
    final morning = DateTime(2026, 6, 8, 8, 30);
    final late = DateTime(2026, 6, 8, 10, 15);
    expect(ws.checkIn(morning), isFalse);
    expect(ws.checkIn(late), isTrue);
    expect(ws.data['lastBriefAt'], isNotNull);
    expect(ws.messages('home').single['body'], contains('Last brief run'));
    expect(ws.checkIn(late.add(const Duration(hours: 2))), isFalse);
    expect(Workspace(ws.db).checkIn(late), isFalse);
  });

  test('first-message brief bypasses schedule and quiet-hours checks', () {
    ws.data['dailyMinute'] = 540;
    ws.data['quietHoursStart'] = 22;
    ws.data['quietHoursEnd'] = 7;
    final firstMessage = DateTime(2026, 6, 8, 2);

    expect(ws.checkIn(firstMessage, onFirstMessage: true), isTrue);
    expect(ws.messages('home').single['source'], 'Morning brief');
    expect(ws.messages('home').single['body'], isNot(contains('Last brief run')));
    expect(ws.checkIn(firstMessage, onFirstMessage: true), isFalse);
  });

  test('R15 time zone change uses the creator local clock', () {
    ws.data['timeZoneOffsetMinutes'] = -240;
    final utc = DateTime.utc(2026, 3, 8, 13, 5);
    expect(ws.creatorLocal(utc).hour, 9);
    expect(ws.checkIn(utc), isTrue);
    ws.data['dailyBriefShownDate'] = '';
    ws.data['timeZoneOffsetMinutes'] = -300;
    expect(ws.creatorLocal(utc).hour, 8);
    expect(ws.checkIn(utc), isFalse);
  });

  test('R16 month boundary review uses the prior month once', () {
    ws.rows('metrics').add({'day': '2026-05-31', 'channel': 'YouTube', 'count': 12, 'source': 'manual'});
    ws.rows('metrics').add({'day': '2026-06-01', 'channel': 'YouTube', 'count': 99, 'source': 'manual'});
    final first = DateTime(2026, 6, 1, 10);
    expect(ws.checkIn(first), isTrue);
    final body = ws.messages('home').single['body'].toString();
    expect(body, contains('Monthly review · 2026-05'));
    expect(body, contains('12 views'));
    expect(body, isNot(contains('99 views')));
    expect(ws.checkIn(first.add(const Duration(hours: 1))), isFalse);
  });

  test('R17 repeated tutorial requests become a proposed format', () {
    ws.feedbackItems.addAll([
      {'id': '1', 'channel': 'YouTube', 'kind': 'request', 'text': 'Please make a Roman roads tutorial', 'status': 'open'},
      {'id': '2', 'channel': 'YouTube', 'kind': 'request', 'text': 'Need a Roman roads tutorial with sources', 'status': 'open'},
    ]);
    final experiment = ws.clusterAudienceSignals();
    expect(experiment, isNotNull);
    expect(experiment!['experiment'], contains('Proposed format'));
    expect(experiment['examples'], isNotEmpty);
  });

  test('R19 filming tomorrow prefers clearing the script approval', () {
    final project = ws.create('Road Short', 'Film tomorrow', 0);
    ws.task('Film the opening', project: project['id'].toString(), due: DateTime(2026, 6, 9));
    ws.createApproval(
      action: 'review_script',
      destination: 'Road Short',
      contentVersion: 'v1',
      preview: 'Script',
      projectId: project['id'].toString(),
    );
    expect(
      ws.nextAction(DateTime(2026, 6, 8, 11)),
      contains('Clear the script approval'),
    );
  });

  // The profile goal is guidance, not something that happened today: the
  // evening prompt asks for a real moment once and writes no draft from it.
  test('R23 evening prompt asks once and drafts nothing from the profile', () async {
    ws.data['profile'] = {'founder': 'Share the Android build lesson'};
    ws.data['ideaPrompt'] = true; // the prompt is opt-in
    ws.data['offerDailyBrief'] = false;
    ws.data['localAlerts'] = false;
    final at = DateTime(2026, 6, 8, 17, 5);
    final before = ws.messages('home').length;
    await ctrl.runChecks(at);
    expect(ws.rows('posts'), isEmpty);
    expect(ws.messages('home'), hasLength(before + 1));
    expect(ws.messages('home').last['body'], contains('Nothing was drafted or posted'));
    await ctrl.runChecks(at.add(const Duration(minutes: 10)));
    expect(ws.rows('posts'), isEmpty);
    expect(ws.messages('home'), hasLength(before + 1));
  });

  test('R26 step-by-step preference yields three recording requests', () {
    final requests = ws.recordingRequests();
    expect(requests, hasLength(3));
    expect(requests.first, contains('destination'));
  });

  test('R30 brief change marks handoffs stale', () {
    final project = ws.create('Roads', 'Explain Roman roads', 0);
    ws.recordHandoff(
      projectId: project['id'].toString(),
      fromThread: '${project["id"]}/0',
      role: 1,
      instruction: 'Find sources',
    );
    project['goal'] = 'Explain Roman roads and aqueducts';
    final stale = ws.reconcileHandoffs(project['id'].toString());
    expect(stale, isNotEmpty);
    expect(stale.first['status'], 'stale');
    expect(ws.messages('${project["id"]}/0').last['body'], contains('Stale inputs'));
  });

  test('R39 and R64 LinkedIn edit leaves the X draft unchanged', () {
    final post = ws.draftFounderPair(
      story: 'I found a snag while shipping the Android build.',
    );
    final x = (post['X'] as List).last;
    ws.reviseDraftChannel(post, 'LinkedIn', 'A different LinkedIn opening.');
    expect((post['X'] as List).last, x);
    expect((post['LinkedIn'] as List).last, 'A different LinkedIn opening.');
    expect((post['X'] as List).last, isNot((post['LinkedIn'] as List).last));
  });

  test('R43 and R44 duplicate submission and timeout stay safe', () async {
    final publishing = PublishingService(
      workspace: ws,
      vault: ctrl.vault,
      simulate: true,
    );
    await publishing.connect('youtube');
    final approval = ws.createApproval(
      action: 'publish',
      destination: 'YouTube',
      contentVersion: 'v1',
      preview: 'Private upload',
    );
    ws.resolveApproval(approval['id'].toString(), approve: true);
    final job = publishing.enqueue(
      approvalId: approval['id'].toString(),
      provider: 'youtube',
      destination: 'YouTube',
      contentVersion: 'v1',
      body: 'A short',
    );
    final again = publishing.enqueue(
      approvalId: approval['id'].toString(),
      provider: 'youtube',
      destination: 'YouTube',
      contentVersion: 'v1',
      body: 'A short',
    );
    expect(again['id'], job['id']);
    publishing.simulateTimeout = true;
    final timedOut = await publishing.dispatch(job['id'].toString());
    expect(timedOut['unknown'], isTrue);
    expect(job['status'], 'unknown');
    final retry = await publishing.dispatch(job['id'].toString());
    expect(retry['ok'], isFalse);
    expect(retry['error'], contains('Check the destination'));
  });

  test('R43 schedule survives in workspace data and title change invalidates approval', () {
    final project = ws.create('Road Short', 'Ship it', 0);
    final approval = ws.createApproval(
      action: 'publish',
      destination: 'YouTube',
      contentVersion: 'v1',
      preview: 'Title A',
      projectId: project['id'].toString(),
    );
    ws.resolveApproval(approval['id'].toString(), approve: true);
    final scheduled = ws.schedulePublication(
      approvalId: approval['id'].toString(),
      provider: 'youtube',
      destination: 'YouTube',
      contentVersion: 'v1',
      when: DateTime(2026, 6, 9, 9),
      timeZone: 'America/New_York',
      projectId: project['id'].toString(),
    );
    expect(scheduled['status'], 'scheduled locally');
    project['name'] = 'Road Short revised';
    ws.invalidateApprovalsForVersion(project['id'].toString(), 'Title changed');
    expect(approval['status'], 'superseded');
    expect(scheduled['status'], 'awaiting approval');
    final reloaded = Workspace(ws.db);
    expect(reloaded.publicationSchedules, isNotEmpty);
    reloaded.dispose();
  });

  test('R48 approving a private cut leaves publishing blocked without a publish approval', () async {
    final publishing = PublishingService(
      workspace: ws,
      vault: ctrl.vault,
      simulate: true,
    );
    final review = ws.createApproval(
      action: 'review_cut',
      destination: 'Private cut',
      contentVersion: 'cut-1',
      preview: 'Private cut',
    );
    ws.resolveApproval(review['id'].toString(), approve: true);
    expect(
      () => publishing.enqueue(
        approvalId: review['id'].toString(),
        provider: 'youtube',
        destination: 'YouTube',
        contentVersion: 'cut-2',
        body: 'cut',
      ),
      throwsStateError,
    );
  });

  test('R82 unready flag blocks a due release even with an old approval', () {
    final project = ws.create('Road Short', 'Ship it', 0);
    final approval = ws.createApproval(
      action: 'publish',
      destination: 'YouTube',
      contentVersion: 'v1',
      preview: 'Cut',
      projectId: project['id'].toString(),
    );
    ws.resolveApproval(approval['id'].toString(), approve: true);
    ws.schedulePublication(
      approvalId: approval['id'].toString(),
      provider: 'youtube',
      destination: 'YouTube',
      contentVersion: 'v1',
      when: DateTime.now(),
      projectId: project['id'].toString(),
    );
    ws.flagCutUnready(project, 'Bad audio on the opening');
    expect(ws.publishBlocked(project), isTrue);
    expect(ws.publicationSchedules.first['status'], 'blocked');
    final publishing = PublishingService(
      workspace: ws,
      vault: ctrl.vault,
      simulate: true,
    );
    expect(
      () => publishing.enqueue(
        approvalId: approval['id'].toString(),
        provider: 'youtube',
        destination: 'YouTube',
        contentVersion: 'v1',
        body: 'cut',
        projectId: project['id'].toString(),
      ),
      throwsStateError,
    );
  });

  test('R84 quota pause keeps inputs and does not switch routes', () {
    ws.pauseForQuota('Daily gateway quota reached');
    final publishing = PublishingService(
      workspace: ws,
      vault: ctrl.vault,
      simulate: true,
    );
    final approval = ws.createApproval(
      action: 'publish',
      destination: 'YouTube',
      contentVersion: 'v1',
      preview: 'Cut',
    );
    ws.resolveApproval(approval['id'].toString(), approve: true);
    expect(
      () => publishing.enqueue(
        approvalId: approval['id'].toString(),
        provider: 'youtube',
        destination: 'YouTube',
        contentVersion: 'v1',
        body: 'cut',
      ),
      throwsStateError,
    );
  });

  test('R63 capture stays retrievable in the workspace', () {
    final capture = ws.captureStory(
      story: 'I found a snag while shipping the Android build.',
      audience: 'founders',
    );
    expect(ws.captures.single['id'], capture['id']);
    expect(ws.messages('home').last['body'], contains('Saved privately'));
  });

  test('stale approval cannot publish', () async {
    final publishing = PublishingService(
      workspace: ws,
      vault: ctrl.vault,
      simulate: true,
    );
    final approval = ws.createApproval(
      action: 'publish',
      destination: 'YouTube',
      contentVersion: 'v1',
      preview: 'Cut',
    );
    ws.resolveApproval(approval['id'].toString(), approve: true);
    approval['status'] = 'superseded';
    expect(
      () => publishing.enqueue(
        approvalId: approval['id'].toString(),
        provider: 'youtube',
        destination: 'YouTube',
        contentVersion: 'v1',
        body: 'cut',
      ),
      throwsStateError,
    );
  });
}
