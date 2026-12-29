import 'dart:io';

import 'package:creator_agent/data/memory_brief.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:flutter_test/flutter_test.dart';

import 'private_work_support.dart';

void main() {
  const original = 'Our release broke on Friday and I spent two days hunting a build error that Acme Corp reported.';
  const overlap = 'Our release broke on Friday. My laptop was stolen at the airport.';
  const request = 'Turn it into content. Text only today for X.';
  late WorkProfile profile;

  setUp(() {
    final root = Directory.systemTemp.createTempSync('story-restart-');
    profile = WorkProfile(root);
    addTearDown(() {
      profile.close();
      root.deleteSync(recursive: true);
    });
  });

  Data tell(String text, {String key = 'home'}) {
    final message = profile.ws.add(key, text, me: true, origin: 'openclaw', state: 'sent');
    profile.ws.learnFromTurn(key, message);
    return message;
  }

  test('Main Chat creates separate private work after a partially overlapping story is reloaded', () async {
    final previous = profile.ws.post(original, 'Old post', 'Old reflection', 'test', 'home');
    profile.restart();
    expect(profile.ws.knownStory(overlap), isNull);
    await profile.say('$overlap Just venting.');
    expect(profile.app.work.jobs, isEmpty);
    profile.model.copy = ['{"drafts":{"X":"My laptop was stolen at the airport."}}'];
    final reply = await profile.say('$overlap $request');
    expect(profile.app.work.jobs, hasLength(1), reason: reply);
    await profile.settle();
    final job = profile.app.work.jobs.single;
    expect(job['kind'], 'text');
    expect(job['status'], 'awaiting_review', reason: '${job['reason']}');
    expect(job['storyId'], isNotNull);
    expect(job['storyId'], isNot(previous['storyId']));
    expect(profile.model.copyPrompts.single, isNot(contains('Acme')));
    profile.restart();
    expect(profile.ws.knownStory(original)?['id'], previous['storyId']);
    expect(profile.ws.knownStory(overlap)?['id'], job['storyId']);
    expect(await profile.say('$overlap $request'), contains('fresh angle'));
    expect(profile.app.work.jobs, hasLength(1));
  });

  test('even a long identical opening does not merge two unrelated endings', () {
    const opening = 'Our small engineering team gathered downtown after another difficult product launch on Friday.';
    const first = '$opening We recovered missing invoices.';
    const second = '$opening My bicycle was stolen.';
    final a = profile.ws.noteStory(first, key: 'home', at: profile.at)!;
    profile.restart();
    expect(profile.ws.knownStory(second), isNull);
    final b = profile.ws.noteStory(second, key: 'home', at: profile.at)!;
    expect(b['id'], isNot(a['id']));
    profile.restart();
    expect(profile.ws.knownStory(first)?['id'], a['id']);
    expect(profile.ws.knownStory(second)?['id'], b['id']);
    expect(profile.ws.creatorStories, hasLength(2));
  });

  test('a correction stays distinct until it really repeats a saved story', () {
    final first = tell('$original $request')['id'] as String;
    final second = tell('My bicycle was stolen on Tuesday. Make a carousel.')['id'] as String;
    final id = profile.ws.storyOfMessage(second)!['id'];
    profile.restart();
    expect(profile.ws.correctMessage('home', second, '$overlap $request'), isTrue);
    profile.restart();
    expect(profile.ws.creatorStories, hasLength(2));
    expect(profile.ws.storyOfMessage(second)?['id'], id);
    expect(profile.ws.knownStory(overlap)?['id'], id);
    expect(profile.ws.correctMessage('home', second, '$original $request'), isTrue);
    profile.restart();
    expect(profile.ws.creatorStories, hasLength(1));
    expect(profile.ws.storyOfMessage(second)?['id'], profile.ws.storyOfMessage(first)!['id']);
  });

  test('naming a project in Main Chat does not reuse a private home job', () async {
    final project = profile.ws.create('Maple', 'Founder posts', 1)['id'];
    profile.app.pauseAll();
    await profile.say('$overlap $request');
    final home = profile.app.work.jobs.single;
    profile.restart();
    profile.app.pauseAll();
    final reply = await profile.say('$overlap Turn it into content for Maple. Text only today for X.');
    expect(profile.app.work.jobs, hasLength(2), reason: reply);
    final named = profile.job;
    expect(named['workspaceId'], project);
    expect(named['storyId'], isNotNull);
    expect(named['storyId'], isNot(home['storyId']));
    profile.restart();
    expect(profile.ws.knownStory(overlap)?['id'], home['storyId']);
    expect(profile.ws.knownStory(overlap, projectId: project)?['id'], named['storyId']);
  });

  test('saved work, follow-ups and corrections stay in their own project', () {
    final a = profile.ws.create('Alpha', 'g', 1)['id'] as String;
    final b = profile.ws.create('Beta', 'g', 1)['id'] as String;
    final post = profile.ws.post(original, 'Alpha post', 'Alpha reflection', 'test', '$a/0', projectId: a);
    profile.restart();
    String? existing(String? project) => resolveBrief(
      profile.ws,
      original,
      const CreatorIntent(goal: CreatorGoal.make),
      projectId: project,
    ).existingWorkId;
    expect(existing(a), post['id']);
    expect(existing(b), isNull);
    expect(existing(null), isNull);
    final now = profile.ws.readClock();
    expect(profile.ws.currentStory('home', now), isNull);
    expect(profile.ws.currentStory('$b/0', now), isNull);
    expect(profile.ws.currentStory('$a/2', now)?['id'], post['storyId']);
    final message = tell('$overlap $request', key: '$b/0');
    profile.restart();
    expect(profile.ws.correctMessage('$b/0', message['id'], '$original $request'), isTrue);
    final beta = profile.ws.post(original, 'Beta post', 'Beta reflection', 'test', '$b/0', projectId: b);
    expect(beta['storyId'], isNot(post['storyId']));
    profile.restart();
    expect(existing(a), post['id']);
    expect(existing(b), beta['id']);
    expect(existing(null), isNull);
    expect(profile.ws.creatorStories, hasLength(2));
  });
}
