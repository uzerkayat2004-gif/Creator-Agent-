import 'dart:io';

import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/data/operations.dart';
import 'package:creator_agent/data/proactive.dart';
import 'package:creator_agent/data/publishing.dart';
import 'package:creator_agent/data/quality_gate.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Workspace ws;
  late Directory dir;

  setUp(() {
    ws = Workspace(sqlite3.openInMemory());
    dir = Directory.systemTemp.createTempSync('creator-014-');
  });
  tearDown(() {
    ws.dispose();
    dir.deleteSync(recursive: true);
  });

  test('new workspaces send directly and offer the daily brief', () {
    expect(ws.chatMode, chatModeDirect);
    expect(ws.dailyEnabled, isTrue);
  });

  test('proactive ideas come from goals and stay unpublished', () {
    ws.data['profile'] = {
      'youtube': 'History Shorts about Roman engineering',
      'founder': 'Share founder lessons on X and LinkedIn',
    };
    ws.refreshIdeas();
    expect(ws.openIdeas, isNotEmpty);
    expect(ws.openIdeas.first['title'], isNotEmpty);
    ws.setIdeaStatus(ws.openIdeas.first['id'].toString(), 'dismissed');
    expect(
      ws.ideas.where((i) => i['status'] == 'dismissed'),
      isNotEmpty,
    );
  });

  test('a fourth project stays in the quiet backlog', () {
    ws.create('One', 'a', 0);
    ws.create('Two', 'b', 1);
    ws.create('Three', 'c', 2);
    final fourth = ws.create('Four', 'd', 0);
    expect(fourth['backlog'], isTrue);
    expect(ws.capacityNote(), contains('quiet backlog'));
  });

  test('today-only memory expires and a greeting gets no ready-made reply', () async {
    ws.saveMemory(
      category: 'preference',
      text: 'casual tone today',
      expiresAt: DateTime.now().subtract(const Duration(minutes: 1)).toIso8601String(),
    );
    expect(ws.searchMemory(query: 'casual'), isEmpty);

    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      autoStart: false,
    );
    addTearDown(ctrl.dispose);
    final res = await ctrl.sendMessage(rawText: 'hey', threadKey: 'home');
    expect(res.outcome, isNot(SendOutcome.handledLocally));
    expect(ws.messages('home').where((m) => m['me'] != true && m['origin'] == 'local'), isEmpty);
  });

  test('quality gate keeps readiness separate from approval', () {
    final bad = QualityGate.evaluateShort(
      width: 720,
      height: 1280,
      hasAudio: false,
      hasCaptions: false,
      durationSec: 8,
    );
    expect(bad['ok'], isFalse);
    final good = QualityGate.evaluateShort(
      width: 1080,
      height: 1920,
      hasAudio: true,
      hasCaptions: true,
      durationSec: 45,
    );
    expect(good['ok'], isTrue);
  });

  test('publication queue binds approval and refuses a double post', () async {
    final vaultDir = '${dir.path}/vault';
    final publishing = PublishingService(
      workspace: ws,
      vault: AgentController(
        workspace: ws,
        dataDir: vaultDir,
        autoStart: false,
      ).vault,
      simulate: true,
    );
    await publishing.connect('youtube');
    final approval = ws.createApproval(
      action: 'publish',
      destination: 'YouTube',
      contentVersion: 'v1',
      preview: 'Private upload',
    );
    expect(
      () => publishing.enqueue(
        approvalId: approval['id'].toString(),
        provider: 'youtube',
        destination: 'YouTube',
        contentVersion: 'v1',
        body: 'A short',
      ),
      throwsStateError,
    );
    ws.resolveApproval(approval['id'].toString(), approve: true);
    final job = publishing.enqueue(
      approvalId: approval['id'].toString(),
      provider: 'youtube',
      destination: 'YouTube',
      contentVersion: 'v1',
      body: 'A short',
    );
    expect(job['visibility'], 'private');
    final first = await publishing.dispatch(job['id'].toString());
    expect(first['ok'], isTrue);
    final second = await publishing.dispatch(job['id'].toString());
    expect(second['duplicate'], isTrue);
  });

  test('comment import dedupes and export strips nothing secret from empty vault', () async {
    expect(Operations.importComments(ws, 'Why did the aqueduct leak?\nWhy did the aqueduct leak?'), 1);
    final file = await Operations.exportWorkspace(ws, dir.path);
    expect(file.existsSync(), isTrue);
    expect(file.readAsStringSync(), isNot(contains('gateway-install-token')));
  });

  test('research deliverable stops before a cut', () async {
    final ctrl = AgentController(
      workspace: ws,
      dataDir: dir.path,
      autoStart: false,
    );
    addTearDown(ctrl.dispose);
    final p = ws.create('History', 'Tell a story', 0);
    p['deliverableMode'] = 'research';
    final item = ws.createContentItem(
      workspaceId: p['id'] as String,
      title: 'Old roads',
      stopPoint: 'research_only',
    );
    ws.updateContentItem(
      item.copyWith(
        sourceRefs: [
          {
            'id': 'a-reference',
            'title': 'A reference',
            'url': 'https://example.com/roads',
            'status': 'verified',
            'reviewedByOwner': true,
          },
        ],
      ),
    );
    final goal = await ctrl.runProjectGoal(
      project: p,
      itemId: item.id,
      objective: 'Old roads',
    );
    expect(goal['status'], 'awaiting_review');
    expect(goal['reason'], contains('Research stop'));
  });
}
