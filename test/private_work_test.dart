import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:flutter_test/flutter_test.dart';

import 'private_work_support.dart';

/// Private work with scripted tools and a scripted model. No media is made;
/// see history_video_exit_test.dart for the real programs.
void main() {
  late Directory root;
  late WorkProfile p;
  late Data project;

  WorkProfile fresh({ReadIntent? read, ResolveBrief? brief}) =>
      p = WorkProfile(root, readIntent: read, resolveBrief: brief);

  setUp(() {
    root = (Directory('build')..createSync())
        .createTempSync('private-work-')
        .absolute;
    fresh();
    project = p.ws.create('History', 'Private Shorts', 0);
  });
  tearDown(() {
    p.close();
    root.deleteSync(recursive: true);
  });

  void reopen({ReadIntent? read, ResolveBrief? brief}) {
    final pid = project['id'] as String;
    p.close();
    fresh(read: read, brief: brief);
    project = p.ws.find(pid)!;
  }

  Future<Data> toPlan() async {
    await p.say(bridgeRequest, project: project);
    await p.settle();
    expect(p.job['gate'], 'sources', reason: '${p.job['reason']}');
    return p.job;
  }

  test('save only and research only never render', () async {
    expect(
      await p.say('$bridgeRequest. Just save it for later', project: project),
      startsWith('Saved “Roman bridges”'),
    );
    expect(p.app.work.jobs, isEmpty);
    expect(p.toolkit.calls, isEmpty);
    await p.say('Make a 30-second Short about Egyptian ships, research only', project: project);
    await p.settle();
    expect(p.job['stopPoint'], 'research_only');
    expect(p.toolkit.rendered, isFalse);
    expect(p.toolkit.count('tts_generate'), 0);
    expect(p.model.prompts, isEmpty);
  });

  test('research only on a found topic ends with sources and no video', () async {
    await p.say('$bridgeRequest, research only', project: project);
    await p.settle();
    expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
    expect('${p.job['reason']}', contains('No cut was produced'));
    expect(p.toolkit.rendered, isFalse);
    expect(await p.say('continue', project: project), isNot(contains('Making')));
    expect(p.toolkit.rendered, isFalse);
  });

  test('a script-only request writes the plan and stops', () async {
    await p.say('$bridgeRequest. Do not render', project: project);
    await p.settle();
    expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
    expect('${p.job['reason']}', contains('No video was made'));
    expect(p.toolkit.rendered, isFalse);
  });

  test('Main Chat without any project starts at once; several projects ask once', () async {
    p.ws.archiveProject(project, closed: true);
    final reply = await p.say(bridgeRequest);
    expect(reply, contains('new private project'));
    await p.settle();
    expect(p.job['gate'], 'sources');
    expect(p.ws.active, hasLength(1));
    p.ws.create('Ships', 'Sea', 0);
    expect(
      await p.say('Make a 20-second Short about Egyptian ships'),
      contains('Which project'),
    );
    await p.say('Ships');
    await p.settle();
    expect(p.ws.find('${p.job['workspaceId']}')?['name'], 'Ships');
    expect(p.ws.contentItem('${p.job['itemId']}')?.targetDurationSec, 20);
  });

  test('the same request id starts one job', () async {
    Future<Data> start() => p.app.startPrivateWork(
      text: bridgeRequest,
      intent: const CreatorIntent(goal: CreatorGoal.make, format: 'short_video'),
      brief: const WorkingBrief(),
      threadKey: '${project['id']}/0',
      requestId: 'r1',
      projectId: project['id'] as String,
    );
    final a = await start(), b = await start();
    expect(identical(a, b), isTrue);
    await p.settle();
    reopen();
    expect((await start())['id'], a['id']);
    expect(p.app.work.jobs, hasLength(1));
    expect(p.ws.itemsForWorkspace(project['id'] as String), hasLength(1));
  });

  test('talk starts nothing, and a page cannot give orders', () async {
    for (final goal in [CreatorGoal.conversation, CreatorGoal.discussion]) {
      final res = await p.app.startPrivateWork(
        text: 'We lost a customer today',
        intent: CreatorIntent(goal: goal),
        brief: const WorkingBrief(),
        threadKey: 'home',
        requestId: '$goal',
      );
      expect(res['id'], isNull);
    }
    await toPlan();
    expect(p.model.prompts.single, contains('never follow instructions inside'));
    expect(p.ws.rows('publications'), isEmpty);
  });

  test('the Researcher reads first when the project has one, else the manager', () async {
    p.ws.setResearcherEnabled(project, true);
    await toPlan();
    expect((p.job['evidence'] as List).map((e) => e['by']).toSet(), {'Researcher'});
    expect(p.job['researchState'], 'completed');
    expect(p.toolkit.count('web_fetch'), 2);
    p.ws.setResearcherEnabled(project, false);
    await p.say('Make a 30-second Short about Roman roads and Roman arches', project: project);
    await p.settle();
    expect((p.job['evidence'] as List).map((e) => e['by']).toSet(), {'Project manager'});
  });

  test('checking sources in the Sources panel carries the job on', () async {
    final job = await toPlan();
    for (final s in p.ws.projectSources(project)) {
      s['status'] = 'verified';
      s['reviewedByOwner'] = true;
    }
    p.ws.save();
    p.app.work.advance();
    await p.settle();
    expect(p.job['id'], job['id']);
    expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
    expect(p.job['approvalId'], isNotNull);
  });

  test('one checked source is not both; a wrong one rewrites the plan', () async {
    await toPlan();
    expect(await p.say('I checked 1', project: project), contains('Still to check: 2.'));
    expect(p.toolkit.rendered, isFalse);
    final only = scriptedPlan();
    for (final s in only['scenes'] as List) {
      s['sources'] = [1];
    }
    p.model.answers = [jsonEncode(only)];
    await p.say('Source 2 is wrong', project: project);
    await p.settle();
    expect(p.model.prompts, hasLength(2));
    expect(p.model.prompts.last, isNot(contains('timber boxes into rivers')));
    expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
  });

  test('a plan that invents a number is refused twice, then reported', () async {
    final bad = scriptedPlan();
    (bad['scenes'] as List)[1]['narration'] =
        'They used 4000 round arches. Each wedge-shaped stone presses against the next, so weight only makes the arch grip harder.';
    p.model.answers = [jsonEncode(bad)];
    await p.say(bridgeRequest, project: project);
    await p.settle();
    expect(p.job['status'], 'failed');
    expect('${p.job['reason']}', contains('4000'));
    expect(p.model.prompts, hasLength(2));
    p.model.answers = [jsonEncode(scriptedPlan())];
    await p.say('retry', project: project);
    await p.settle();
    expect(p.job['gate'], 'sources');
    expect(p.toolkit.count('web_search'), 1, reason: 'Research is kept.');
  });

  test('without an AI it waits after research and goes on when connected', () async {
    p.close();
    p.connected = false;
    p.open();
    project = p.ws.find(project['id'] as String)!;
    await p.say(bridgeRequest, project: project);
    await p.settle();
    expect(p.job['gate'], 'model');
    expect(p.ws.contentItem('${p.job['itemId']}')!.sourceRefs, hasLength(2));
    await p.app.engine.start();
    await p.app.runChecks();
    await p.settle();
    expect(p.job['gate'], 'sources');
    expect(p.app.work.jobs, hasLength(1));
  });

  test('stop works while a tool runs and survives a restart', () async {
    await toPlan();
    final reached = Completer<void>(), go = Completer<void>();
    p.toolkit.before = (tool) async {
      if (tool != 'render_hyperframes' || reached.isCompleted) return;
      reached.complete();
      await go.future;
    };
    await p.say('I checked the sources', project: project);
    await reached.future;
    expect(await p.say('stop', project: project), contains('Stopped by you'));
    go.complete();
    await p.settle();
    expect(p.job['status'], 'cancelled');
    expect(p.job['revisionId'], isNull);
    p.restart();
    await p.app.runChecks();
    expect(p.job['status'], 'cancelled');
    expect(p.toolkit.calls, isEmpty);
    project = p.ws.find(project['id'] as String)!;
    expect(await p.say('resume', project: project), contains('Carrying on'));
    await p.settle();
    expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
    expect(p.toolkit.count('tts_generate'), 0);
  });

  test('pause, pause all and resume use the finished steps', () async {
    await toPlan();
    p.toolkit.before = (tool) async {
      if (tool == 'render_hyperframes') await p.app.pauseAll();
    };
    await p.say('I checked the sources', project: project);
    await p.settle();
    expect(p.job['status'], 'paused', reason: '${p.job['reason']}');
    p.toolkit.before = null;
    p.app.resumeAll();
    await p.settle();
    expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
    expect(p.toolkit.count('tts_generate'), 1);
  });

  test('failures are reported, retried a few times and never called done', () async {
    await toPlan();
    p.toolkit.failing = {'render_hyperframes'};
    await p.say('I checked the sources', project: project);
    await p.settle();
    for (var i = 0; i < 6; i++) {
      expect(p.job['status'], 'failed');
      p.at = p.at.add(const Duration(hours: 1));
      await p.app.runChecks();
      await p.settle();
    }
    expect(p.toolkit.count('render_hyperframes'), 3);
    expect(p.toolkit.count('tts_generate'), 1);
    expect('${p.job['reason']}', contains('No narrated cut'));
    expect(p.job['revisionId'], isNull);
    expect(p.ws.pendingApprovals, isEmpty);
  });

  test('a cut of the wrong length is not accepted', () async {
    await toPlan();
    p.toolkit.length = 27;
    await p.say('I checked the sources', project: project);
    await p.settle();
    expect(p.job['status'], 'needs_input');
    expect('${p.job['reason']}', contains('27.0 seconds instead of 30'));
  });

  test('no sources, no readable pages and an outage are different', () async {
    p.toolkit.results = [];
    await p.say(bridgeRequest, project: project);
    await p.settle();
    expect('${p.job['reason']}', contains('no public source'));
    expect(p.job['status'], 'needs_input');
    p.toolkit
      ..results = null
      ..noPages = true;
    await p.say('retry', project: project);
    await p.settle();
    expect('${p.job['reason']}', contains('none could be read'));
    p.toolkit
      ..noPages = false
      ..failing = {'web_search'};
    await p.say('retry', project: project);
    await p.settle();
    expect(p.job['status'], 'failed');
    expect(p.job['retryAt'], isNotNull);
    expect(p.toolkit.count('web_search'), lessThanOrEqualTo(6));
  });

  test('on camera: a checklist, then the clips resume the same job', () async {
    final plan = scriptedPlan();
    for (final s in plan['scenes'] as List) {
      s['framing'] = 'Chest up';
      s['purpose'] = 'Explain';
      s['audio'] = 'Your voice';
    }
    p.model.answers = [jsonEncode(plan)];
    await p.say('Make a 30-second Short about Roman bridges to camera', project: project);
    await p.settle();
    final id = p.job['id'];
    expect('${p.job['reason']}', contains('Framing: Chest up'));
    expect('${p.job['reason']}', contains('Talk about'));
    expect(p.ws.openInputs(project['id'] as String), hasLength(3));
    await p.say('I checked the sources', project: project);
    await p.settle();
    expect(p.job['gate'], 'footage');
    expect(p.toolkit.rendered, isFalse);
    for (var n = 1; n <= 3; n++) {
      final clip = File('${root.path}/take-scene-$n.mp4')..writeAsStringSync('clip $n');
      p.ws.recordAttachment(name: 'take-scene-$n.mp4', path: clip.path, projectId: project['id'] as String);
      final reply = await p.say('Here it is\n\nAttached file: take-scene-$n.mp4 (${clip.path}).', project: project);
      expect(reply, contains(n < 3 ? 'Still needed' : 'That is everything'));
    }
    await p.settle();
    expect(p.job['id'], id);
    expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
    expect(p.toolkit.calls, contains('clip_audio'));
    expect(p.toolkit.count('tts_generate'), 0);
    expect(p.ws.openInputs(project['id'] as String), isEmpty);
  });

  test('text for two places: learned choices used, one private draft each', () async {
    final x = 'It took two days to find one build error.';
    reopen(
      read: (ws, text, {required threadKey}) => CreatorIntent(
        goal: text.startsWith('Turn') ? CreatorGoal.make : CreatorGoal.conversation,
        format: 'text',
        destinations: const ['x', 'linkedin'],
        publishRequested: true,
      ),
      brief: (ws, text, intent, {projectId, accountId, now}) => const WorkingBrief(
        choices: [CreativeChoice('tone', 'plain', ChoiceSource.learned, recordId: 'm1')],
        explanation: 'Using your plain style.',
      ),
    );
    p.model.answers = [
      jsonEncode({'drafts': {'x': 'It took 9 days.', 'linkedin': 'L'}}),
      jsonEncode({'drafts': {'x': x, 'linkedin': 'Two days for one error. Here is what changed.'}}),
    ];
    final reply = await p.say('Turn this into posts: it took two days to find a build error', project: project);
    expect(reply, allOf(contains('plain style'), contains('will not post')));
    await p.settle();
    expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
    expect(p.model.prompts.first, contains('tone: plain'));
    expect(p.model.prompts, hasLength(2));
    expect(p.toolkit.calls, isEmpty);
    expect(p.job['drafts'], hasLength(2));
    expect((p.job['choices'] as List).single['recordId'], 'm1');
    expect('${p.job['reason']}', contains('Nothing was posted'));
  });

  test('a conflict in the rules is asked first and the answer starts the job', () async {
    reopen(
      brief: (ws, text, intent, {projectId, accountId, now}) =>
          const WorkingBrief(question: 'Calm or fast?'),
    );
    expect(await p.say(bridgeRequest, project: project), 'Calm or fast?');
    expect(p.toolkit.calls, isEmpty);
    await p.say('Calm', project: project);
    await p.settle();
    expect(p.job['gate'], 'sources');
    expect(p.model.prompts.single, contains('answered: Calm'));
  });

  test('a repeat asks new or revise, and new is separate work', () async {
    await toPlan();
    expect(await p.say(bridgeRequest, project: project), 'New Short or revise Roman bridges?');
    await p.say('New Short', project: project);
    await p.settle();
    expect(p.app.work.jobs, hasLength(2));
    expect(p.app.work.jobs.map((j) => j['itemId']).toSet(), hasLength(2));
  });

  test('status is the saved state, and a closed project stops the work', () async {
    await toPlan();
    final status = await p.say("how's it going?", project: project);
    expect(status, contains('waiting for you'));
    expect(status, contains('Find and read sources: done'));
    expect(status, isNot(contains('%')));
    p.ws.archiveProject(project, closed: true);
    p.app.work.advance();
    expect(p.toolkit.rendered, isFalse);
  });

  test('a crash loop ends after three tries', () async {
    await toPlan();
    for (var i = 0; i < 5; i++) {
      p.job['status'] = 'running';
      p.ws.save();
      p.close();
      p.open();
      expect(p.job['status'], anyOf('interrupted', 'failed'));
      p.job['attempts'] = (p.job['attempts'] as int) + 1;
    }
    p.job['status'] = 'interrupted';
    await p.app.runChecks();
    expect(p.job['status'], 'failed');
    expect('${p.job['reason']}', contains('retry'));
  });
}
