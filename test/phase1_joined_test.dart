import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'private_work_support.dart';

/// The parts together, by ordinary messages: the real reader, brief, memory,
/// job service and database file. Only the model, web pages and voice are
/// scripted. Tests marked "real cut" also draw and encode.
const first = 'Our release broke on Friday and I spent two days hunting a build error that Acme Corp reported. '
    'Make a faceless short video from this, plus posts for X and LinkedIn.';
const second = 'Payments stopped working overnight and we lost a whole Tuesday restoring the invoices. '
    'Turn it into a faceless video with X and LinkedIn versions.';
const third = 'A supplier contract fell through a week before the launch and I had to rebuild the pricing page alone. '
    'Make a 30 second faceless video with plain captions and post versions for X and LinkedIn.';
const told = 'The launch ate my weekend because the signup emails never arrived.';
const leaks = ['Acme', 'invoices', 'supplier', 'Tuesday', 'pricing', 'build error'];

/// A plan and copy that use only [told].
String launchPlan() => jsonEncode({
  'hook': 'The launch ate my weekend',
  'concept': 'Check the first email before launch day',
  'scenes': [
    {'visual': 'A calendar', 'narration': 'The launch ate my weekend, because the signup emails never arrived, and I was the one waiting for them.', 'caption': 'Launch day. Silence.', 'sources': [1],
      'diagram': {'type': 'compare', 'labels': ['Signup', 'form worked', 'Email', 'never arrived']}},
    {'visual': 'An empty inbox', 'narration': 'The signup worked, but the emails never arrived, so my launch weekend went on the signup emails.', 'caption': 'The quiet failure', 'sources': [1],
      'diagram': {'type': 'steps', 'labels': ['Sign up', 'Send the email', 'It arrives?']}},
    {'visual': 'A note', 'narration': 'That launch weekend is why the signup emails come first on my launch list now.', 'caption': 'Emails first', 'sources': [1]},
  ],
});
String launchCopy() => jsonEncode({
  'drafts': {
    'X': {'text': 'The launch ate my weekend. The signup emails never arrived.', 'parts': []},
    'LinkedIn': {'text': 'My launch weekend went on signup emails that never arrived.\n\nThe launch looked fine from my side. The signup emails did not.', 'parts': []},
  },
});

void main() {
  late WorkProfile p;
  setUp(() {
    p = WorkProfile((Directory('build')..createSync()).createTempSync('joined-').absolute);
    p.at = DateTime(2026, 3, 1, 12);
  });
  tearDown(() {
    p.close();
    p.root.deleteSync(recursive: true);
  });

  /// Three stories on days 1, 5 and 9, each the creator's own request.
  Future<void> month() async {
    p.model.answers = ['{}'];
    for (final (day, text) in [(1, first), (5, second), (9, third)]) {
      p.at = DateTime(2026, 3, day, 12);
      await p.say(text, messageId: 'story-$day');
      await p.settle();
      await p.say('stop');
    }
    p.at = DateTime(2026, 4, 8, 12);
    p.restart();
    p.ws.data['activeOpenClawModel'] = 'another/model';
    p.model
      ..answers = [launchPlan()]
      ..copy = [launchCopy()];
  }

  Future<bool> real() async {
    final t = await p.toolkit.tools();
    if (t['ffmpeg'] != null && t['ffprobe'] != null && t['browser'] == true) return true;
    markTestSkipped('Needs FFmpeg, FFprobe, Playwright and Chromium: $t');
    return false;
  }

  test('day 39, real cut: a new story becomes the usual package', () async {
    if (!await real()) return;
    await month();
    p.toolkit = WorkToolkit(p.root.path, media: true);
    p.close();
    p.open();
    p.ws.data['activeOpenClawModel'] = 'another/model';
    p.model
      ..answers = [launchPlan()]
      ..copy = [launchCopy()];
    await p.say('$told Turn it into content.', messageId: 'day-39');
    await p.settle();
    if (p.job['gate'] == 'claims') {
      await p.say('That is right');
      await p.settle();
    }
    final job = p.job;
    expect(job['status'], 'awaiting_review', reason: '${job['reason']} ${p.toolkit.errors}');
    expect(p.toolkit.calls, isNot(contains('web_search')), reason: 'Their own story needs no research.');
    expect('${job['choices']}', allOf(contains('faceless'), contains('learned')));
    final video = (job['files'] as List).first as String;
    final probe = await p.toolkit.invoke('media_probe', {'path': video}, projectId: '${job['workspaceId']}');
    expect(probe['decodeOk'], isTrue);
    final post = p.ws.rows('posts').firstWhere((x) => x['id'] == job['postId']);
    expect(p.ws.draftFiles(post, 'X').single['path'], video);
    expect(p.ws.draftFiles(post, 'LinkedIn'), isEmpty);
    expect(FounderDrafts.draftOf(post, 'X'), isNot(FounderDrafts.draftOf(post, 'LinkedIn')));
    final made = '${p.model.prompts} ${p.model.copyPrompts} ${jsonEncode(post)} ${p.ws.contentItem('${job['itemId']}')!.shots}';
    for (final old in leaks) {
      expect(made, isNot(contains(old)));
    }
    expect(p.ws.projects, isEmpty, reason: 'No project was made or picked.');
    expect(await p.say('Post it'), startsWith('It was not posted.'));
    expect(p.ws.rows('publications'), isEmpty);
    final keep = Platform.environment['WORKSPACE_EVIDENCE_DIR'] ?? '';
    if (keep.isNotEmpty) {
      File(video).copySync((File('$keep/day-39.mp4')..parent.createSync(recursive: true)).path);
    }
  }, timeout: const Timeout(Duration(minutes: 8)));

  test('a standing rule starts one job; private talk none; forgetting it stops the job', () async {
    await month();
    await p.say('Whenever I share a founder setback here, prepare my usual private package.');
    final before = p.app.work.jobs.length;
    await p.say('The staging server crashed and I lost my Sunday to backups. Just venting, keep it private.');
    expect(p.app.work.jobs, hasLength(before));
    p.app.pauseAll();
    await p.say(told, messageId: 'rule-1');
    await p.say(told, messageId: 'rule-1');
    await p.say(told, messageId: 'rule-2');
    expect(p.app.work.jobs, hasLength(before + 1));
    expect(p.job['ruleId'], isNotNull);
    expect(p.job['status'], 'paused');
    p.ws.forgetMemory('${p.job['ruleId']}');
    p.app.resumeAll();
    p.app.work.advance();
    await p.settle();
    expect(p.job['status'], 'cancelled');
    expect('${p.job['reason']}', contains('removed the rule'));
    expect(p.toolkit.calls, isNot(contains('render_hyperframes')));
  });

  test('forgetting a preference while a job waits stops it and shows the new way', () async {
    await month();
    p.app.pauseAll();
    await p.say('$told Turn it into content.', messageId: 'changed-1');
    expect(p.job['status'], 'paused');
    final learned = [
      for (final c in (p.job['choices'] as List).whereType<Map>())
        if (c['value'] == 'faceless') '${c['recordId']}',
    ];
    expect(learned, isNotEmpty);
    learned.forEach(p.ws.forgetMemory);
    p.app.resumeAll();
    p.app.work.advance();
    await p.settle();
    expect(p.job['status'], 'needs_input');
    expect(p.job['gate'], 'recheck');
    expect('${p.job['reason']}', allOf(contains('changed'), contains('continue')));
    expect('${p.job['choices']}', isNot(contains('faceless')));
    expect('${p.ws.messages('home').last['body']}', contains('changed'));
    expect(p.toolkit.calls, isNot(contains('render_hyperframes')));
    final id = p.job['id'];
    await p.say('continue');
    await p.settle();
    expect(p.job['id'], id);
    expect(p.job['gate'], isNot('recheck'));
  });

  test('a finished piece whose preference is forgotten is marked for a look, files kept', () async {
    await month();
    await p.say('$told Turn it into content.', messageId: 'finished-1');
    await p.settle();
    await p.say('that is right');
    await p.settle();
    expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
    final item = p.ws.contentItem('${p.job['itemId']}')!;
    final before = item.currentRevisionId;
    for (final c in (p.job['choices'] as List).whereType<Map>()) {
      if (c['value'] == 'faceless') p.ws.forgetMemory('${c['recordId']}');
    }
    p.app.work.advance();
    await p.settle();
    expect(p.job['status'], 'awaiting_review');
    expect('${p.job['reason']}', contains('needs a look'));
    expect(p.ws.contentItem(item.id)!.currentRevisionId, before);
    expect(before, isNotEmpty);
  });

  test('a story kind only the model recognized never starts the package', () async {
    await month();
    await p.say('Whenever I share a founder setback here, prepare my usual private package.');
    final before = p.app.work.jobs.length;
    const spanish = 'El servidor nos dejó tirados el lunes y tuve que escribir a cada cliente.';
    Object? read;
    p.model.onTurn = (session) async {
      final message = p.ws.messages('home').lastWhere((m) => m['me'] == true);
      read = p.ws.takeReading('home', '${message['id']}', {'kind': 'founder_setback'});
    };
    await p.say(spanish);
    await pumpUntil(() => read != null && !p.app.isBusy('home'));
    expect('$read', contains('used: true'), reason: 'The reading itself was accepted.');
    p.model.onTurn = null;
    await p.say('Gracias');
    await pumpUntil(() => !p.app.isBusy('home'));
    expect(p.app.work.jobs, hasLength(before));
  });

  test('a goal the model stated reaches the same job service once', () async {
    final project = p.ws.create('History', 'Private Shorts', 0);
    final results = <Data>[];
    p.model.onTurn = (session) async {
      for (var i = 0; i < 2; i++) {
        results.add(await p.app.runProviderTool(session, 'ca_state_goal', {
          'goal': 'make',
          'quote': 'bash out a clip showing Roman bridges',
          'about': 'Roman bridges',
        }));
      }
    };
    await p.say('right then, bash out a clip showing Roman bridges', project: project, messageId: 'stated-1');
    await pumpUntil(() => results.length == 2 && !p.app.isBusy('${project['id']}/0'));
    expect(results.first['ok'], isTrue, reason: '$results');
    expect(p.app.work.jobs, hasLength(1));
    expect(p.ws.itemsForWorkspace('${project['id']}'), hasLength(1));
    await p.settle();
    expect(p.job['gate'], 'sources');
    expect(p.job['itemId'], p.ws.itemsForWorkspace('${project['id']}').single.id);
  });

  test('Instagram Reels: set-up, restart, first, another, revise the first', () async {
    await p.say('Set up a project for Instagram Reels about Roman bridges for curious beginners');
    final pid = '${p.ws.projects.single['id']}';
    p.restart();
    Data project() => p.ws.find(pid)!;
    Future<void> toReview() async {
      await p.settle();
      if (p.job['gate'] == 'sources') {
        await p.say('I checked the sources', project: project());
        await p.settle();
      }
      expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']} ${p.job['gate']}');
    }

    final said = <String>[await p.say('make the first one', project: project())];
    expect(p.app.work.jobs, hasLength(1), reason: '$said');
    await toReview();
    final first = '${p.job['itemId']}', firstCut = '${(p.job['files'] as List).first}';
    expect(p.job['destinations'], contains('instagram'));

    said.add(await p.say('make another one', project: project()));
    expect(p.job['itemId'], isNot(first), reason: '$said');
    await toReview();
    final second = '${p.job['itemId']}';
    expect(p.ws.itemsForWorkspace(pid), hasLength(2));

    p.toolkit.length = 28;
    said.add(await p.say('revise the first, make it two seconds shorter', project: project()));
    await toReview();
    expect(p.job['itemId'], first, reason: '$said');
    expect(p.job['itemId'], isNot(second));
    expect(p.job['revisionOf'] ?? p.job['baseVersion'], isNotNull);
    expect(p.ws.itemsForWorkspace(pid), hasLength(2));
    expect(File(firstCut).existsSync(), isTrue);
    expect(p.ws.projects, hasLength(1));
    expect(p.ws.rows('publications'), isEmpty);
  });
}

Future<void> pumpUntil(bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue);
}
