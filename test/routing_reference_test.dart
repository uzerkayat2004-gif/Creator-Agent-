import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'routing_trials_test.dart' show Box, boot;

/// Reference trials: phrases are resolved against saved drafts, files and
/// finished actions, through the real send path and bridge.
void main() {
  late Box b;
  late Data p;
  String thread(int role) => '${p['id']}/$role';
  Future<SendResult> say(String text, {int role = 0, bool home = false}) => b.ctrl.sendMessage(
    rawText: text,
    threadKey: home ? 'home' : thread(role),
    project: home ? null : p,
    roleIdx: role,
    forceAi: true,
  );
  String prompt() => b.toModel.last['params']['message'] as String;
  File video(String name, {bool shown = false, int role = 4}) {
    final f = File('${b.dir.path}/$name.mp4')..writeAsBytesSync(List.filled(64, 7));
    b.ws.addArtifact(projectId: '${p['id']}', role: role, kind: 'video', title: name, path: f.path);
    if (shown) b.ws.add(thread(0), 'Here is the cut.', source: 'Producer', origin: 'local', state: 'complete', artifactPath: f.path);
    return f;
  }

  Future<Map<String, dynamic>> as(String agent, int role, String tool, Map<String, dynamic> args) =>
      b.ctrl.bridge!.dispatch(tool, args, {'sessionKey': b.ws.sessionKeyFor(thread(role)), 'agentId': agent});
  Future<String> draft(String source) async {
    final res = await as('social-manager', 3, 'ca_record_draft', {'source': source, 'xText': 'x $source', 'linkedInText': 'l $source'});
    expect(res['ok'], isTrue, reason: '$res');
    return res['postId'] as String;
  }

  Future<void> finishReply(String threadKey, String text) async {
    b.link.push({
      'type': 'event',
      'event': 'chat',
      'payload': {
        'runId': 'trial',
        'sessionKey': b.ws.sessionKeyFor(threadKey),
        'seq': 1,
        'state': 'final',
        'message': {'role': 'assistant', 'content': [{'type': 'text', 'text': text}]},
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(b.ctrl.isBusy(threadKey), isFalse);
  }

  /// A request the stand-in model really carries out with one saved change.
  Future<void> act(String request, String taskText, {bool home = false}) async {
    final key = home ? 'home' : thread(0);
    expect((await say(request, home: home)).outcome, SendOutcome.sentToAi);
    expect((await b.ctrl.runProviderTool(b.ws.sessionKeyFor(key), 'ca_add_task', {'text': taskText}))['ok'], isTrue);
    await finishReply(key, 'Added.');
  }

  setUp(() async {
    b = await boot();
    p = b.ws.create('Alpha launch', 'Video', 0)
        ..remove('policy'); // Historical specialist roster before migration.
    p['team'] = [0, 1, 2, 3, 4, 5, 6];
  });

  test('"this video" with one saved file names that file', () async {
    final f = video('Street food cut');
    expect((await say('Tighten this video a little')).outcome, SendOutcome.sentToAi);
    expect(prompt(), allOf(contains('Street food cut'), contains(f.path)));
  });

  test('"this video" with two saved files asks once, then carries on', () async {
    video('Street food cut');
    video('Night market cut');
    expect((await say('Tighten this video a little')).outcome, SendOutcome.handledLocally);
    expect(b.toModel, isEmpty);
    expect(b.ws.messages(thread(0)).last['body'], allOf(contains('Street food cut'), contains('Night market cut')));
    expect((await say('Night market cut')).outcome, SendOutcome.sentToAi);
    expect(prompt(), allOf(contains('Tighten this video'), contains('Night market cut')));
    expect(b.ws.messages(thread(0)).where((m) => '${m['body']}'.startsWith('Which one')), hasLength(1));
  });

  test('"this video" means the one shown in this chat', () async {
    video('Street food cut');
    final shown = video('Night market cut', shown: true);
    expect((await say('Tighten this video a little')).outcome, SendOutcome.sentToAi);
    expect(prompt(), contains(shown.path));
  });

  test('"this video" resolves to the most recently shown video when multiple were shown earlier', () async {
    video('Older video one', shown: true);
    video('Older video two', shown: true);
    final latest = video('Tiny valve short', shown: true);
    expect((await say('Perfect this video is perfect.')).outcome, SendOutcome.sentToAi);
    expect(prompt(), contains(latest.path));
    expect(b.ws.messages(thread(0)).where((m) => '${m['body']}'.startsWith('Which one')), isEmpty);
  });

  test('"that video" with multiple shown videos asks once as Project manager', () async {
    video('Older video one', shown: true);
    video('Latest video two', shown: true);
    expect((await say('Shorten that video')).outcome, SendOutcome.handledLocally);
    final asked = b.ws.messages(thread(0)).last;
    expect(asked['body'], startsWith('Which one do you mean:'));
    expect(asked['source'], 'Project manager');
  });

  test('a file that is no longer on the device is not offered', () async {
    video('Street food cut').deleteSync();
    final kept = video('Night market cut');
    expect((await say('Tighten this video a little')).outcome, SendOutcome.sentToAi);
    final line = prompt().split('\n').firstWhere((l) => l.contains('Reference:'));
    expect(line, contains(kept.path));
    expect(line, isNot(contains('Street food cut')));
  });

  test('"that post" with one saved draft gives its id and versions', () async {
    final id = await draft('Launch day story');
    expect((await say('Make that post shorter', role: 3)).outcome, SendOutcome.sentToAi);
    expect(prompt(), allOf(contains('saved draft id $id'), contains('X version 1')));
  });

  test('"that post" with two recent drafts asks once', () async {
    await draft('Launch day story');
    await draft('Behind the scenes');
    expect((await say('Make that post shorter', role: 3)).outcome, SendOutcome.handledLocally);
    expect(b.toModel, isEmpty);
    expect(b.ws.messages(thread(3)).last['body'], allOf(contains('Launch day story'), contains('Behind the scenes')));
  });

  test('a draft in another project is never a candidate', () async {
    await draft('Launch day story');
    final other = b.ws.create('Beta recap', 'Short', 0)..remove('policy');
    b.ws.post('Private beta numbers', 'x', 'l', 'social-manager', '${other['id']}/3', projectId: '${other['id']}');
    expect((await say('Make that post shorter', role: 3)).outcome, SendOutcome.sentToAi);
    expect(prompt(), isNot(contains('Private beta numbers')));
  });

  test('"the social manager\'s version" is that role\'s latest saved revision of the draft', () async {
    final id = await draft('Launch day story');
    final rev = await as('social-manager', 3, 'ca_revise_draft', {'postId': id, 'channel': 'X', 'text': 'Social pass', 'baseVersion': 1});
    expect(rev['ok'], isTrue, reason: '$rev');
    final later = await b.ctrl.bridge!.dispatch(
      'ca_revise_draft',
      {'postId': id, 'channel': 'X', 'text': 'Manager pass', 'baseVersion': 2},
      {'sessionKey': b.session, 'agentId': 'creator-manager'},
    );
    expect(later['ok'], isTrue, reason: '$later');
    expect((await say("Use the social manager's version for the caption")).outcome, SendOutcome.sentToAi);
    expect(prompt(), allOf(contains('saved draft id $id'), contains("the social manager's latest saved version is X version 2")));
  });

  test('"the editor\'s version" is the editor\'s newest saved file, not the producer\'s', () async {
    video('Producer cut', role: 4);
    video('Editor cut one', role: 5);
    final latest = video('Editor cut two', role: 5);
    expect((await say("Send me the editor's version")).outcome, SendOutcome.sentToAi);
    expect(prompt(), contains("the editor's latest saved file, ${latest.path}"));
  });

  test('"the editor\'s version" when the editor saved none says so', () async {
    video('Producer cut', role: 4);
    await draft('Launch day story');
    expect((await say("Send me the editor's version")).outcome, SendOutcome.sentToAi);
    expect(prompt(), contains('the editor has no saved version in this project'));
  });

  test('a specialist with both a file and a draft gives one question', () async {
    await draft('Launch day story');
    video('Social teaser clip', role: 3);
    expect((await say("Use the social manager's version")).outcome, SendOutcome.handledLocally);
    expect(b.toModel, isEmpty);
    expect(b.ws.messages(thread(0)).last['body'], allOf(contains('Launch day story'), contains('Social teaser clip')));
  });

  test('"do the same tomorrow" saves the last finished action for tomorrow, in the same project', () async {
    await act('Add a task to post the teaser', 'Post the teaser');
    final sent = b.toModel.length;
    expect((await say('Do the same tomorrow')).outcome, SendOutcome.handledLocally);
    expect(b.toModel.length, sent, reason: 'no model call');
    final item = b.ws.tasks.firstWhere((t) => '${t['text']}'.startsWith('Do again:'));
    expect(item['text'], contains('Add a task to post the teaser'));
    expect(item['project'], p['id']);
    final due = DateTime.parse('${item['due']}'), tomorrow = DateTime.now().add(const Duration(days: 1));
    expect((due.year, due.month, due.day), (tomorrow.year, tomorrow.month, tomorrow.day));
    expect(b.ws.tasks.where((t) => '${t['text']}'.startsWith('Do again:')), hasLength(1));
    expect(b.ws.messages(thread(0)).last['body'], contains('has not been run again'));
  });

  test('"do the same tomorrow" with nothing finished schedules nothing', () async {
    expect((await say('Explain hooks to me in detail')).outcome, SendOutcome.sentToAi);
    await finishReply(thread(0), 'Done, I added a task and posted it.');
    expect((await say('Do the same tomorrow')).outcome, SendOutcome.handledLocally);
    expect(b.ws.tasks, isEmpty);
    expect(b.ws.messages(thread(0)).last['body'], contains('nothing was scheduled'));
  });

  test('"do the same tomorrow" with two finished actions and other talk since asks once', () async {
    await act('Add a task to post the teaser', 'Post the teaser');
    await act('Add a task to email the sponsor', 'Email the sponsor');
    expect((await say('What makes a good hook, in detail?')).outcome, SendOutcome.sentToAi);
    await finishReply(thread(0), 'A good hook is specific.');
    final sent = b.toModel.length;
    expect((await say('Do the same tomorrow')).outcome, SendOutcome.handledLocally);
    expect(b.ws.tasks.where((t) => '${t['text']}'.startsWith('Do again:')), isEmpty);
    expect(b.ws.messages(thread(0)).last['body'], allOf(contains('post the teaser'), contains('email the sponsor')));
    expect((await say('Add a task to post the teaser')).outcome, SendOutcome.handledLocally);
    expect(b.toModel.length, sent);
    final again = b.ws.tasks.where((t) => '${t['text']}'.startsWith('Do again:')).toList();
    expect(again, hasLength(1));
    expect(again.single['text'], contains('post the teaser'));
  });
}
