import 'package:creator_agent/engine/agent_controller.dart';
import 'dart:io';

import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/data/operations.dart';
import 'package:creator_agent/platform/phone_link.dart';
import 'package:creator_agent/data/proactive.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// Checks named after the product requirement they prove. Requirements already
/// covered elsewhere are listed in docs/engine/LEDGER.md.
void main() {
  late Workspace ws;
  setUp(() => ws = Workspace(sqlite3.openInMemory()));
  tearDown(() => ws.dispose());

  test('TXT-02 an offline draft uses only the words of the creator', () {
    ws.setChannelPreference('LinkedIn', 'voice', 'warm');
    const story = 'I cut setup from eight steps to three. It took one afternoon.';
    final post = ws.draftFounderPair(story: story);
    expect((post['X'] as List).single, 'I cut setup from eight steps to three.');
    expect((post['LinkedIn'] as List).single, 'I cut setup from eight steps to three.\n\nIt took one afternoon.');
  });

  test('PRJ-01 creating the same project twice keeps one', () {
    final first = ws.create('Rome roads', 'Explain Roman roads', 0);
    expect(ws.create('  rome ROADS ', 'Something else', 0)['id'], first['id']);
    expect(ws.projects, hasLength(1));
    expect(first['goal'], 'Explain Roman roads');
  });

  test('PRJ-02 progress counts confirmed milestones and never guesses', () {
    final p = ws.create('Rome roads', 'Explain', 0);
    expect(Workspace.status(p), 'Planning');
    for (var i = 1; i <= 5; i++) {
      (p['steps'] as List).add({'text': 'Step $i', 'done': i <= 3});
    }
    expect(Workspace.progress(p), 60);
    (p['steps'] as List)[0]['done'] = false;
    expect(Workspace.progress(p), 40);
  });

  test('JOB-01 upcoming clock changes are sent with their exact minute', () {
    final spring = DateTime.utc(2027, 3, 14, 7), autumn = DateTime.utc(2027, 11, 7, 6);
    int newYork(DateTime t) => t.isBefore(spring) || !t.isBefore(autumn) ? -300 : -240;
    expect(PhoneLink.clockChanges(DateTime.utc(2026, 12, 26, 10, 7), offsetAt: newYork), [
      {'at': spring.millisecondsSinceEpoch, 'utcOffsetMinutes': -240},
      {'at': autumn.millisecondsSinceEpoch, 'utcOffsetMinutes': -300},
    ]);
    expect(PhoneLink.clockChanges(DateTime.utc(2026, 12, 26), offsetAt: (_) => 330), isEmpty);
  });

  test('HUB-03 an unclear project name offers every match, and an exact name opens', () {
    ws.create('Rome', 'a', 0);
    ws.create('Rome roads', 'b', 0);
    expect(ws.openProjectMatches('open rom'), hasLength(2));
    expect(ws.matchOpenProject('open rom'), isNull);
    expect(ws.matchOpenProject('open Rome')!['name'], 'Rome');
    expect(ws.openProjectMatches('Tell me about Rome'), isEmpty);
  });

  test('RES-01 one viewer asking twice is not demand, two viewers are', () {
    expect(Operations.importComments(ws, '@amy: Please make a Roman roads tutorial\n@amy: I want that Roman roads tutorial\n@amy: Please make a Roman roads tutorial'), 2);
    expect(ws.clusterAudienceSignals(), isNull);
    Operations.importComments(ws, '@ben: Please make a Roman roads tutorial');
    final found = ws.clusterAudienceSignals()!;
    expect(found['viewers'], 2);
    expect(found['observation'], startsWith('3 comments: 2 named viewers, logged '));
    expect(ws.clusterAudienceSignals()!['id'], found['id']);
    expect(ws.experiments, hasLength(1));
  });

  test('REL-01 changing a draft ends the approval of its old text only', () {
    final post = ws.draftFounderPair(story: 'I cut setup to three steps. It took a day.');
    Data ask(String channel) => ws.createApproval(
        action: 'publish', destination: channel, contentVersion: 'v1', preview: (post[channel] as List).last.toString());
    final x = ask('X')..['status'] = 'approved';
    final linkedIn = ask('LinkedIn')..['status'] = 'approved';
    ws.reviseDraftChannel(post, 'X', 'Setup is three steps now.');
    expect(x['status'], 'superseded');
    expect(linkedIn['status'], 'approved');
  });

  test('HUB-05 repeated stops for one missing input are one request that clears when it is supplied', () {
    final p = ws.create('Rome', 'Explain roads', 0);
    for (var i = 0; i < 5; i++) {
      ws.createGoal(projectId: p['id'].toString(), title: 'Short', steps: [])
        ..['status'] = 'needs_input'
        ..['reason'] = 'Add your footage'
        ..['stoppedAt'] = ws.productionVersion(p);
    }
    final time = DateTime(2030, 5, 2, 12);
    expect(ws.attention(time).single.link, 'project:${p["id"]}');
    ws.projectShots(p).add({'text': 'Road', 'assetStatus': 'ready'});
    expect(ws.attention(time), isEmpty);
    expect(ws.noticeDue(time), isNull);
  });

  test('JOB-04 notices are grouped, wait for quiet hours and snooze, and link to the item', () {
    final night = DateTime(2030, 5, 2, 23), noon = DateTime(2030, 5, 3, 12);
    ws.add('home', 'Old message');
    expect(ws.noticeDue(DateTime(2030, 5, 2, 12)), isNull);
    final first = ws.task('Film', due: DateTime(2030, 5, 2))!;
    ws.task('Edit', due: DateTime(2030, 5, 2));
    ws.add('home', 'Your draft is ready');
    expect(ws.noticeDue(night), isNull);
    final notice = ws.noticeDue(noon)!;
    expect(notice.title, '3 updates');
    expect(notice.body, contains('Overdue · Film'));
    expect(notice.link, 'activity');
    expect(ws.noticeDue(noon), isNull, reason: 'told once');

    ws.snooze('task-${first["id"]}', noon.add(const Duration(hours: 1)));
    expect(ws.attention(noon), hasLength(1));
    expect(ws.noticeDue(noon), isNull);
    final again = ws.noticeDue(noon.add(const Duration(hours: 2)))!;
    expect(again.body, 'Overdue · Film');
    expect(again.link, 'tasks');

    ws.tasks.clear();
    final a = ws.createApproval(action: 'publish', destination: 'X', contentVersion: 'v1', preview: 'Hi');
    expect(ws.noticeDue(noon)!.link, 'approval:${a["id"]}');
  });

  test('HUB-04 moving a deadline in chat changes the same task, within the project only', () async {
    final host = CreatorBridgeServer(
      dataDir: Directory.systemTemp.path,
      workspace: ws,
    );
    final mine = ws.create('Bridge film', 'Facts', 0), other = ws.create('Client film', 'Facts', 0);
    final task = ws.task('Film the intro', project: '${mine['id']}', due: DateTime(2030, 5, 2))!;
    final theirs = ws.task('Send the cut', project: '${other['id']}', due: DateTime(2030, 5, 2))!;
    final chat = {
      'sessionKey': ws.sessionKeyFor('${mine['id']}/0'),
      'agentId': roleAgentIds[0],
    };
    Future<bool> move(Map t, String due) async =>
        (await host.dispatch('ca_reschedule_task', {'taskId': t['id'], 'due': due}, chat))['ok'] == true;

    expect(await move(task, '2030-05-09'), isTrue);
    expect(ws.tasks.where((t) => t['text'] == 'Film the intro').single['due'], '2030-05-09');
    expect(await move(task, '2030-02-31'), isFalse);
    expect(await move(theirs, '2030-05-09'), isFalse);
    expect(theirs['due'], '2030-05-02');
  });

  test('PUB-05 a comment becomes one task with its moment in the video, and no reply is sent', () {
    final item = ws.addFeedback(channel: 'YouTube', kind: 'complaint', text: 'The sound drops out at 1:42');
    final task = ws.taskFromFeedback(item);
    expect(task['text'], startsWith('1:42 '));
    expect(ws.taskFromFeedback(item)['id'], task['id']);
    expect(ws.tasks.length, 1);
    expect(ws.rows('publications'), isEmpty);
    expect(ws.approvals, isEmpty);
  });

  test('RES-05 accepting an idea twice makes one linked project', () {
    final idea = ws.addIdea(title: 'Why bridges hum in the wind', reason: 'Two viewers asked');
    final first = ws.acceptIdea(idea), again = ws.acceptIdea(idea);
    expect(first.refused, isNull);
    expect(again.project!['id'], first.project!['id']);
    expect(ws.projects.length, 1);
    expect(idea['status'], 'accepted');
    expect(first.project!['goal'], 'Two viewers asked');
  });

  test('MEM-05 a saved lesson reaches the next draft', () {
    ws.saveMemory(
      category: 'lesson',
      text: '[X] Never open a bridge post with a question',
      source: 'Draft edit',
      reason: 'Learned from editing',
    );
    final context = ws.recallContext('home', 'Draft an X post about the bridge', draft: true);
    expect(context, contains('Never open a bridge post with a question'));
  });

  test('MEM-01 today only on X ends tonight and leaves the lasting preferences alone', () {
    void say(String text) => ws.learnFromTurn('home', ws.add('home', text, me: true)..['origin'] = 'openclaw');
    say('Remember that LinkedIn stays formal');
    say('My style is plain and dry');
    say('Remember that X posts are more casual today');
    say('My style is casual today');
    List<String> known() => [for (final m in ws.searchMemory()) '${m['text']}'];
    expect(known(), containsAll(['LinkedIn stays formal', 'X posts are more casual today', 'My style is casual today']));

    // Tomorrow, as the saved end times see it.
    for (final m in ws.memoryItems.where((m) => m['expiresAt'] != null)) {
      m['expiresAt'] = DateTime.now().subtract(const Duration(minutes: 1)).toIso8601String();
    }
    expect(known(), unorderedEquals(['LinkedIn stays formal', 'My style is plain and dry']));
  });

  test('ACC-04 without a shared folder the step says so, and drafting still works', () async {
    final dir = Directory.systemTemp.createTempSync('declined-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final p = ws.create('Alpha', 'Posts', 1);
    final host = CreatorBridgeServer(workspace: ws, dataDir: dir.path);
    final res = await host.dispatch('ca_list_shared_folder', {'projectId': p['id']}, {'sessionKey': ws.sessionKeyFor('home')});
    expect(res['needsUser'], isTrue);
    expect(res['error'], contains('share one in the project under Files'));
    expect(ws.draftFounderPair(story: 'I cut setup to three steps.')['X'], isNotEmpty);
  });

  test('RES-05 a dismissed idea stays away until its reason changes', () {
    ws.profile['youtube'] = 'Three history Shorts a week';
    Data? goal() => ws.openIdeas.where((i) => i['kind'] == 'goal').firstOrNull;
    ws.refreshIdeas();
    ws.setIdeaStatus('${goal()!['id']}', 'dismissed');
    ws.refreshIdeas();
    expect(goal(), isNull);
    ws.profile['youtube'] = 'One long history film a month';
    ws.refreshIdeas();
    expect(goal()!['reason'], contains('One long history film'));
  });

  test('BRF-05 a quiet week says so, lists open work and invents nothing', () {
    ws.task('Record the opening shot');
    ws.trackRelease(channel: 'X', account: 'Me', format: 'Text', title: 'Too old', published: DateTime(2026, 12, 19, 23), asOf: DateTime(2026, 12, 27));
    final quiet = ws.periodicBrief(monthly: false, asOf: DateTime(2026, 12, 27, 9));
    expect(quiet, contains('2026-12-20 to 2026-12-26'));
    expect(quiet, contains('No posts logged in this period.'));
    expect(quiet, contains('No data recorded in this period.'));
    expect(quiet, contains('Record the opening shot'));
    expect(quiet, isNot(contains('Too old')));
    ws.trackRelease(channel: 'X', account: 'Me', format: 'Text', title: 'First day', published: DateTime(2026, 12, 20, 0, 5), asOf: DateTime(2026, 12, 27));
    expect(ws.periodicBrief(monthly: false, asOf: DateTime(2026, 12, 27, 9)), contains('First day'));
  });

  test('RES-03 project chats see what viewers asked for', () {
    final dir = Directory.systemTemp.createTempSync('feedback-');
    final ws = Workspace(sqlite3.openInMemory());
    final app = AgentController(workspace: ws, dataDir: dir.path, autoStart: false);
    addTearDown(() {
      app.dispose();
      ws.dispose();
      dir.deleteSync(recursive: true);
    });
    final p = ws.create('Old roads', 'History Shorts', 0);
    ws.addFeedback(channel: 'YouTube', kind: 'request', text: 'Show how they drained the water');
    final prompt = app.buildScopedPrompt('Give me two experiments for my next Short.', p, 0);
    expect(prompt, contains('Show how they drained the water'));
    expect(prompt, contains('viewer requests'));
  });
}
