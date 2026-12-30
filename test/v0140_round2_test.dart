import 'dart:io';

import 'package:creator_agent/data/attachments.dart';
import 'package:creator_agent/engine/intent.dart';
import 'package:creator_agent/data/secret_vault.dart';
import 'package:creator_agent/data/proactive.dart';
import 'package:creator_agent/data/publishing.dart';
import 'package:creator_agent/platform/update_service.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/platform/runtime_paths.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('the file dialog starts Windows PowerShell without PATH', () async {
    final shell = RuntimePaths.windowsPowerShell;
    expect(File(shell).isAbsolute, isTrue);
    final result = await Process.run(
      shell,
      ['-NoProfile', '-NonInteractive', '-Command', "'ready'"],
      environment: {'PATH': ''},
    );
    expect('${result.stdout}'.trim(), 'ready');
  }, testOn: 'windows');

  late Workspace ws;
  late Directory dir;

  setUp(() {
    ws = Workspace(sqlite3.openInMemory());
    dir = Directory.systemTemp.createTempSync('creator-r2-');
  });
  tearDown(() {
    ws.dispose();
    dir.deleteSync(recursive: true);
  });

  test('R8 every profile field can be edited per channel with provenance', () {
    ws.setProfileField('linkedinTone', 'Measured and specific', provenanceKind: 'creator-confirmed');
    ws.setProfileField('xVoice', 'Short and dry', provenanceKind: 'imported');
    ws.setProfileField('historyNarration', 'Calm documentary', provenanceKind: 'inferred');
    ws.setProfileField('timezone', 'Europe/London');
    ws.setProfileField('helpLevel', 'Ask before drafting');
    expect(ws.profile['linkedinTone'], 'Measured and specific');
    expect(ws.profile['xVoice'], 'Short and dry');
    expect(ws.profile['historyNarration'], 'Calm documentary');
    expect(ws.profileProvenance('linkedinTone'), 'creator-confirmed');
    expect(ws.profileProvenance('xVoice'), 'imported');
    expect(ws.profileProvenance('historyNarration'), 'inferred');
    expect(Round2.profileFields.map((f) => f.$1), containsAll(['timezone', 'languages', 'writingSamples', 'editingStyle']));
  });

  test('R12 cricket stream memory can be inspected, corrected, and survive restart', () {
    final disk = Workspace.disk(dir.path);
    final saved = disk.saveMemory(
      category: 'decision',
      text: 'Old cricket stream ran at night.',
      reason: 'A planning question surfaced the cricket stream.',
    );
    expect(disk.searchMemory(query: 'cricket').single['id'], saved['id']);
    disk.saveMemory(
      category: 'decision',
      text: 'Cricket streams now start in the morning.',
      supersedesId: saved['id'].toString(),
      reason: 'Creator corrected the cricket stream record.',
    );
    disk.save();
    disk.dispose();
    final reopened = Workspace.disk(dir.path);
    expect(reopened.searchMemory(query: 'cricket').single['text'], contains('morning'));
    expect(reopened.searchMemory(query: 'cricket', includeHistorical: true).length, 2);
    reopened.dispose();
  });

  test('R33 replacing a source updates or flags dependent script text', () {
    final project = ws.create('Roman roads', 'How Roman roads were built', 0);
    ws.addProjectSource(
      project,
      title: 'Old survey',
      claim: 'Roads were packed earth only',
    );
    project['script'] = 'Roads were packed earth only, then paved.';
    ws.replaceProjectShots(project, [
      {
        'id': 's1',
        'narration': 'Roads were packed earth only.',
        'caption': 'Packed earth',
        'visual': 'Road',
      },
    ]);
    final sourceId = ws.projectSources(project).single['id'].toString();
    ws.replaceProjectSource(
      project,
      sourceId,
      title: 'Via Appia notes',
      claim: 'Roads used layered stone and gravel',
      status: 'verified',
    );
    expect(project['script'], contains('layered stone and gravel'));
    expect(project['scriptNeedsReview'], true);
    expect(ws.projectShots(project).single['needsReview'], true);
  });

  test('R47 reschedule clears the old reminder stamp', () {
    final task = ws.task('Record pickup shots', due: DateTime(2026, 12, 25))!;
    ws.data['alertDays'] = {'task-${task["id"]}': '2026-12-25'};
    expect(ws.alertIfDue(DateTime(2026, 12, 25, 10)), isFalse);
    ws.rescheduleTask(task['id'].toString(), DateTime(2026, 12, 26));
    expect(task['due'], '2026-12-26');
    expect((ws.data['alertDays'] as Map).containsKey('task-${task["id"]}'), isFalse);
    expect(ws.alertIfDue(DateTime(2026, 12, 26, 10)), isTrue);
    expect(ws.messages('home').last['body'], contains('Record pickup shots'));
  });

  test('R55 open the football project resolves one project', () {
    ws.create('Football notes', 'Kit history', 0);
    ws.create('Roman roads', 'Roads', 0);
    expect(
      classifyMessage(
        'open the football project',
        inProject: false,
        activeProjectNames: ws.active.map((p) => p['name'].toString()).toList(),
      ).kind,
      MessageKind.openProject,
    );
    expect(ws.matchOpenProject('open the football project')?['name'], 'Football notes');
  });

  test('R32 repetitive launch angle is rejected', () {
    ws.post('Launch the football kit history short this week', 'x', 'li', 'local', 'home');
    final verdict = ws.evaluateIdeaAngle('Launch the football kit history short this week');
    expect(verdict['rejected'], true);
    expect(verdict['reason'], contains('repeats'));
  });

  test('R34 recording checklist is bound to the script version', () {
    final project = ws.create('Roman roads', 'Roads', 0);
    ws.markScriptEdited(project, 'Open on the quarry.');
    final first = ws.recordingChecklist(project);
    expect(first, isNotEmpty);
    expect(first.first['stale'], false);
    ws.markScriptEdited(project, 'Open on the finished road.');
    expect((project['recordingChecklist'] as List).first['stale'], true);
  });

  test('R60 due reminder opens the tracked post and completes the 24h check', () {
    ws.data['quietHoursStart'] = 0;
    ws.data['quietHoursEnd'] = 0;
    final published = DateTime.now().subtract(const Duration(hours: 25));
    final release = ws.trackRelease(
      title: 'Roman roads cut',
      channel: 'YouTube',
      account: 'Main',
      format: 'Short',
      published: published,
    );
    expect(ws.alertIfDue(DateTime.now()), isTrue);
    expect(ws.dueChecks(DateTime.now()).first['id'], release['id']);
    ws.observeRelease(release, observed: DateTime.now(), count: 120, lesson: 'Hook held.', asOf: DateTime.now());
    expect(ws.nextCheck(release, DateTime.now()).label, isNot('24h'));
  });

  test('R61 revoking an account pauses dependent queued work', () async {
    final publishing = PublishingService(
      workspace: ws,
      vault: SecretVault(dir.path),
      simulate: true,
    );
    await publishing.connect('youtube');
    final approval = ws.createApproval(
      action: 'publish',
      destination: 'YouTube',
      contentVersion: 'v1',
      preview: 'Private cut',
    );
    ws.resolveApproval(approval['id'].toString(), approve: true);
    publishing.enqueue(
      approvalId: approval['id'].toString(),
      provider: 'youtube',
      destination: 'YouTube',
      contentVersion: 'v1',
      body: 'cut',
    );
    await publishing.revoke('youtube');
    expect(publishing.queue.single['status'], 'paused');
    expect(ws.auditLog.first['action'], 'account_revoked');
    expect(ws.auditLog.first['detail'], 'youtube');
  });

  test('R49 attachments stay inside their project folder', () async {
    final a = ws.create('Project A', 'A', 0);
    final b = ws.create('Project B', 'B', 0);
    final file = File('${dir.path}/clip.txt')..writeAsStringSync('clip-a');
    final service = AttachmentService(dataDir: dir.path);
    final ingested = await service.ingest(file.path, projectId: a['id'].toString());
    ws.recordAttachment(
      name: ingested['name'].toString(),
      path: ingested['path'].toString(),
      projectId: a['id'].toString(),
    );
    expect(service.browse(projectId: a['id'].toString()), isNotEmpty);
    expect(service.browse(projectId: b['id'].toString()), isEmpty);
  });

  test('R75 R76 R77 R78 local-first workflows hold consent and revoke cleanly', () {
    final stream = ws.planStream(title: 'Night stream', platform: 'YouTube');
    final held = ws.recordStreamIncident(
      stream['id'].toString(),
      kind: 'low_audio',
      evidence: 'Meter at -30 dB',
    );
    expect(held['fixed'], false);
    final fixed = ws.recordStreamIncident(
      stream['id'].toString(),
      kind: 'low_audio',
      evidence: 'Meter at -30 dB',
      grantFix: true,
    );
    expect(fixed['fixed'], true);
    expect(ws.afterStreamReport(stream['id'].toString()), contains('low_audio'));

    final sponsor = ws.addSponsor(name: 'Football boots', projectFit: 'Kit history');
    final dry = ws.dryRunSponsorOutreach(sponsor['id'].toString());
    expect(dry['status'], 'pending');
    expect(sponsor['outreach'], 'held_for_approval');
    expect(ws.sponsorPackage(sponsor['id'].toString()), contains('Nothing was sent'));

    final one = ws.create('Cut one', 'Edit', 0);
    final two = ws.create('Cut two', 'Edit', 0);
    ws.create('Unrelated', 'Other', 0);
    final invite = ws.inviteCollaborator(
      name: 'Editor',
      projectIds: [one['id'].toString(), two['id'].toString()],
      expiresAt: DateTime.now().add(const Duration(days: 2)),
    );
    expect(
      ws.collaboratorScope(invite['id'].toString()).map((p) => p['name']).toSet(),
      {'Cut one', 'Cut two'},
    );
    ws.revokeCollaborator(invite['id'].toString());
    expect(ws.collaboratorScope(invite['id'].toString()), isEmpty);

    final connector = ws.connectExternalAgent('Personal agent');
    expect(ws.externalAgentCanRead(connector['id'].toString()), isTrue);
    ws.revokeExternalAgent(connector['id'].toString());
    expect(ws.externalAgentCanRead(connector['id'].toString()), isFalse);
    expect(ws.active.length, 3);
  });

  test('version compare, checksum, and update state machine never auto-install', () async {
    expect(UpdateService.isNewer('0.14.3', '0.14.2'), isTrue);
    expect(UpdateService.isNewer('v0.14.2', '0.14.2'), isFalse);
    expect(UpdateService.isNewer('0.13.5', '0.14.2'), isFalse);
    expect(UpdateService.isNewer('0.14.2', '0.14.2'), isFalse);
    expect(
      UpdateService.sha256Hex(const []),
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    );
    final bytes = 'setup-bytes'.codeUnits;
    final hash = UpdateService.sha256Hex(bytes);
    expect(hash.length, 64);
    expect(UpdateService.verifySha256(bytes, hash), isTrue);
    expect(UpdateService.verifySha256(bytes, '0' * 64), isFalse);
    expect(UpdateService.verifySha256(bytes, 'not-a-hash'), isFalse);
    expect(
      UpdateService.checksumFor('$hash  Creator-Agent-Setup.exe\n', 'Creator-Agent-Setup.exe'),
      hash,
    );
    final updates = UpdateService();
    updates.phase = UpdatePhase.ready;
    updates.downloadedPath = '${dir.path}/Creator-Agent-Setup.exe';
    final blocked = await updates.installAfterConfirm(userClicked: false);
    expect(blocked, UpdatePhase.ready);
    expect(updates.error, contains('click Install'));
  });
}
