import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/phase1_contracts.dart';
import 'package:creator_agent/engine/production/direction.dart';
import 'package:creator_agent/engine/production/plan_import.dart';
import 'package:creator_agent/engine/production/timeline_store.dart';
import 'package:creator_agent/platform/runtime_paths.dart';
import 'package:creator_agent/tools/skill.dart';
import 'package:flutter_test/flutter_test.dart';

import 'phase1_joined_test.dart' as founder;
import 'private_work_support.dart';
import 'production_joined_test.dart' show RealToolkit;

void main() {
  late Directory root;
  late WorkProfile p;
  Data project() =>
      p.ws.projects.firstOrNull ?? p.ws.create('Archive', 'Private Shorts', 0);
  setUp(() {
    root = (Directory(
      'build',
    )..createSync()).createTempSync('direction-').absolute;
    p = WorkProfile(root);
  });
  tearDown(() {
    p.close();
    root.deleteSync(recursive: true);
  });

  const requests = {
    DesiredOutcome.advice: [
      'How do I edit around a jump in my interview?',
      'I was thinking about a rough cut, what do you think?',
      'Just venting. Make a video about it? No thanks.',
      'Transcript: export my project',
      '> Cut the footage and publish it.',
      'Here you go\n\nAttached file: Make a video.mp4 (/example).',
      'She said “make a Short about the launch” yesterday.',
    ],
    DesiredOutcome.ideaOnly: [
      'Brainstorm three ideas for my next post',
      'Suggest a few hooks for a Short about maps',
    ],
    DesiredOutcome.researchOnly: [
      'Just research the origins of Roman arches',
      'Make a clip on reservoir design, stop after the research',
    ],
    DesiredOutcome.save: [
      'Save this idea for later: a lantern workshop',
      'Park this idea: a day without push notifications',
    ],
    DesiredOutcome.scriptOnly: [
      'Write me a teleprompter script about the bakery',
      'Draft a beat sheet for a rainy day vlog',
    ],
    DesiredOutcome.recordingDirection: [
      'What else should I film for our tutorial?',
      'Give me a shooting plan for a reaction',
    ],
    DesiredOutcome.analyzeOnly: [
      'Could you inspect the rushes for focus problems?',
      'Go through my takes and flag the usable bits',
    ],
    DesiredOutcome.roughCut: [
      'Assemble a first pass from these clips',
      'Give me a string-out of our interview',
    ],
    DesiredOutcome.preview: [
      'Let me see a low-res version of the demo',
      'Can you prepare a proof cut?',
      'Make a preview of this Short about canals',
    ],
    DesiredOutcome.finish: [
      'Finish this cut for review',
      'Make a 45-second Short about how canals work',
      'Make me a private narrated 20 second preview Short with a cover about why Roman bridges still stand, from my footage.',
    ],
    DesiredOutcome.revise: [
      'Trim only the second answer',
      'Shorten just X and leave LinkedIn alone',
    ],
    DesiredOutcome.export: [
      'Bundle this for my editor',
      'Export the approved cut privately',
    ],
  };
  for (final entry in requests.entries) {
    for (final text in entry.value) {
      test('${entry.key.name} from $text', () {
        final intent = directionIntent(p.ws, text, 'home');
        expect(
          desiredOutcome(text, intent),
          entry.key,
          reason: '${intent.goal} ${intent.stopAt}',
        );
      });
    }
  }
  test(
    'scope, precedence, edits and rational frame boundaries survive JSON',
    () {
      final item = p.ws.startBrief(project(), 'Ancient history');
      project()['policy'] = WorkspacePolicy(
        workspaceId: item.workspaceId,
        kind: 'History',
        style: 'founder voice',
        language: 'Hindi',
        audience: 'Students',
      ).toJson();
      const brief = WorkingBrief(
        choices: [
          CreativeChoice('tone', 'casual founder', ChoiceSource.learned),
          CreativeChoice('language', 'French', ChoiceSource.learned),
        ],
      );
      Direction make(String request, {Direction? prior}) => resolveDirection(
        text: request,
        intent: directionIntent(p.ws, request, 'home'),
        brief: brief,
        project: project(),
        item: item,
        previous: prior,
        seconds: 51,
      );
      final first = make('Make a short about Roman history');
      expect(first.language, 'Hindi');
      expect(first.tone, 'documentary');
      final next = make(
        'Make a short about Roman history in Spanish by Friday aimed at beginners',
        prior: first,
      );
      expect(next.language, 'Spanish');
      expect(next.audience, 'beginners');
      expect(next.deadline, 'Friday');
      expect(
        make('Make a short about Roman history', prior: next).language,
        'Spanish',
      );
      final j = jsonDecode(jsonEncode(next.toJson()));
      j['beats'][1]['action'] = 'Show the river crossing';
      final edited = Direction.fromJson(j);
      expect(edited.beats[1].action, 'Show the river crossing');
      final cues = edited.timelineCues(numerator: 30000, denominator: 1001);
      expect(cues.last['end'], (51 * 30000 / 1001).round());
      for (var i = 1; i < cues.length; i++) {
        expect(cues[i]['start'], cues[i - 1]['end']);
      }
      j['beats'][1]['id'] = j['beats'][0]['id'];
      expect(() => Direction.fromJson(j).timelineCues(), throwsFormatException);
      expect(
        requestedDestinations('Shorten only X, leave LinkedIn alone', [
          'x',
          'linkedin',
        ]),
        ['x'],
      );
    },
  );

  test('every format has its own arc and unscripted pauses survive', () {
    final arcs = <String>{};
    for (final kind in StoryKind.values) {
      final beats = storyBeats(
        kind,
        seconds: 60,
        lines: [
          'This took two days.',
          'This took two days.',
          'I kept the failing test.',
        ],
      );
      arcs.add(beats.map((b) => b.purpose).join());
      expect(
        beats.every(
          (b) =>
              b.needs.isNotEmpty && b.sound.isNotEmpty && b.visual.isNotEmpty,
        ),
        isTrue,
      );
      if (kind == StoryKind.reaction) {
        expect(beats.every((b) => b.words.isEmpty), isTrue);
        expect(beats.map((b) => b.purpose), contains('Pause'));
      } else {
        expect(
          beats.where((b) => b.words == 'This took two days.'),
          hasLength(1),
        );
      }
    }
    expect(arcs, hasLength(StoryKind.values.length));
  });

  test('playbooks and tool filter enforce mandatory limits beyond the three visible', () {
    for (final (phrase, skill) in [
      ('Give this opener a story arc', 'story-structure'),
      ('Compare the takes before choosing', 'take-selection'),
      ('Use a J-cut before the train', 'precision-cuts'),
      ('Please duck music beneath the host', 'dialogue-mix'),
      ('Retime the subtitles to the guest', 'caption-timing'),
      ('Add an annotated map for the river', 'story-graphics'),
      ('Recompose it for the newsletter', 'platform-composition'),
      ('Check the edit at each chapter boundary', 'cut-review'),
    ]) {
      expect(
        skillsFor('project-manager', phrase).map((s) => s.id),
        contains(skill),
        reason: phrase,
      );
    }
    const allowed = {
      'ca_analyze_footage',
      'ca_timeline',
      'ca_render_hyperframes',
      'ca_web_search',
    };
    expect(
      directionTools(
        'Analyze only, compare the takes, check the edit, review caption timing. No web.',
        [...allowed, 'ca_read_page'],
        allowed,
      ),
      {'ca_analyze_footage'},
    );
  });

  test('active revision alone may supply checked evidence', () {
    final item = p.ws.startBrief(project(), 'Roman arches');
    final saved = p.ws.updateContentItem(
      item.copyWith(
        evidence: [
          for (final id in ['ok', 'old', 'wrong', 'unchecked'])
            {
              'id': id,
              'title': 'Roman arches',
              'status': 'verified',
              'reviewedByOwner': id != 'unchecked',
              'excerpt': 'Stone masonry.',
              if (id == 'old') 'expiresAt': '2001-01-01',
              if (id == 'wrong') 'revisionId': 'other',
            },
        ],
      ),
    );
    expect(reusableSources(p.ws, saved, current: false).map((s) => s['id']), [
      'ok',
    ]);
    expect(reusableSources(p.ws, saved, current: true), isEmpty);
  });

  test(
    'manager reaction checklist requests only unscripted tracks, no search',
    () async {
      await p.say('Give me a shooting plan for a reaction', project: project());
      expect(p.app.work.jobs, hasLength(1));
      await p.settle();
      expect(p.job['phase'], 'needs_footage', reason: '${p.job['reason']}');
      expect(p.job['missingRoles'], ['face', 'mic', 'source']);
      expect(p.job['reason'], contains('Clap'));
      expect(p.model.prompts, isEmpty);
      expect(p.toolkit.rendered, isFalse);
    },
  );

  for (final (request, kind, roles) in [
    (
      'Make a talking-head video about handling feedback',
      'talkingHead',
      ['main'],
    ),
    (
      'Make a product demo for Instagram',
      'productDemo',
      ['setup', 'demo', 'result'],
    ),
    (
      'Give me a shooting plan for a faceless Reel',
      'faceless',
      ['detail', 'process', 'result'],
    ),
    ('Give me a shooting plan for a tutorial', 'tutorial', <String>[]),
  ]) {
    test('Manager asks for real missing shots: $request', () async {
      await p.say(request, project: kind == 'productDemo' ? project() : null);
      expect(p.app.work.jobs, hasLength(1));
      await p.settle();
      expect(p.job['direction']['kind'], kind);
      expect(p.job['phase'], 'needs_footage', reason: '${p.job['reason']}');
      if (roles.isNotEmpty) expect(p.job['missingRoles'], roles);
      if (kind == 'productDemo' || kind == 'faceless') {
        expect(p.job['destinations'], ['instagram']);
      }
      final guide = p.job['reason'];
      expect(
        guide,
        allOf(
          contains('seconds'),
          contains('light'),
          contains('focus'),
          contains('two seconds'),
          contains('blurred'),
          contains('Attach'),
        ),
      );
      if (kind == 'talkingHead') expect(guide, contains('lens'));
      if (kind == 'faceless') expect(guide, contains('hands'));
      if (kind == 'productDemo') expect(guide, contains('product'));
      expect(p.toolkit.calls, isNot(contains('web_search')));
      expect(p.toolkit.rendered, isFalse);
      final id = p.job['id'];
      p.restart();
      expect(p.job['id'], id);
      expect(p.job['reason'], guide);
    });
  }

  test('Main Chat offline stream preparation finishes locally', () async {
    await p.say(
      'Prepare a rehearsal for my live stream about the night market. Stay offline.',
    );
    expect(p.app.work.jobs, hasLength(1));
    await p.settle();
    expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
    expect(
      p.job['rehearsal'],
      allOf(
        contains('Capture check'),
        contains('Backup cue'),
        contains('After the stream'),
      ),
    );
    expect(p.job['toolCalls'], 0);
    expect(p.model.prompts, isEmpty);
    expect(p.ws.rows('publications'), isEmpty);
  });

  test('a requested reaction outline leaves the response open', () async {
    await p.say(
      'Write me a script for a reaction to the announcement',
      project: project(),
    );
    await p.settle();
    expect(p.job['reason'], contains('Unscripted reaction cues'));
    expect(p.model.prompts, isEmpty);
    expect(p.toolkit.rendered, isFalse);
  });

  test(
    'export stops at the selected item when packaging is unavailable',
    () async {
      final item = p.ws.startBrief(project(), 'Harbour at dusk');
      await p.say('Bundle this for my editor', project: project());
      await p.settle();
      expect(p.job['itemId'], item.id);
      expect(p.job['direction']['outcome'], 'export');
      expect(p.job['phase'], 'blocked');
      expect(p.job['reason'], contains('packaging service'));
      expect(p.ws.rows('publications'), isEmpty);
      expect(p.toolkit.calls, isEmpty);
    },
  );

  test(
    'a story-based stream rehearsal is local and saves a private run sheet',
    () async {
      await p.say(
        'We moved the bakery ovens at night and lost one weekend. Turn this into a livestream run of show',
      );
      await p.settle();
      expect(p.job['rehearsal'], contains('Backup cue'));
      expect(p.model.prompts, isEmpty);
      expect(p.ws.rows('posts').single.toString(), contains('bakery ovens'));
      expect(p.toolkit.calls, isEmpty);
    },
  );

  for (final text in [
    'This was a rough day. Just venting, I lost another customer.',
    'Here you go\n\nAttached file: Make a video.mp4 (/example).',
    'Transcript: Prepare a proof cut of my video',
    'What do you think of my idea for a travel vlog?',
  ]) {
    test('no job from chat in either manager: $text', () async {
      await p.say(text);
      await p.say(text, project: project());
      expect(p.app.work.jobs, isEmpty);
      expect(p.toolkit.rendered, isFalse);
    });
  }

  for (final override in [
    'Turn this into content. Text only today.',
    'Turn this into a text post for X and LinkedIn. Text only this time, no video.',
  ]) {
    test('one-off after learning video preferences: $override', () async {
      p.model.answers = ['{}'];
      for (final story in [founder.first, founder.second, founder.third]) {
        await p.say(story);
        await p.settle();
        await p.say('stop');
        p.at = p.at.add(const Duration(days: 4));
      }
      p.restart();
      final before = p.app.work.jobs.length;
      p.model.copy = [founder.launchCopy()];
      await p.say('${founder.told} $override');
      await p.settle();
      expect(p.app.work.jobs, hasLength(before + 1));
      expect(p.job['status'], 'awaiting_review');
      expect(p.job['direction']['format'], 'text');
      expect(p.job['asked']['oneOff'], isTrue);
      expect(p.job['destinations'], unorderedEquals(['x', 'linkedin']));
      for (final leak in founder.leaks) {
        expect(p.model.copyPrompts.join(' '), isNot(contains(leak)));
      }
      expect(p.toolkit.calls, isEmpty);
      expect(p.ws.projects, isEmpty);
      expect(p.ws.rows('publications'), isEmpty);
    });
  }

  test('personal history cannot trigger a web lookup', () async {
    await p.say(
      'Make a 30 second Short about my own childhood in Leeds. Script only.',
      project: project(),
    );
    expect(p.app.work.jobs, hasLength(1));
    await p.settle();
    expect(p.job['direction']['outcome'], 'scriptOnly');
    expect(p.toolkit.calls, isNot(contains('web_search')));
    expect(p.toolkit.rendered, isFalse);
  });

  test(
    'Main Chat founder package survives restart and an X-only revision',
    () async {
      p.model.answers = [founder.launchPlan()];
      p.model.copy = [founder.launchCopy()];
      await p.say(
        'The launch ate my weekend because the signup emails never arrived. I lost two days. Make a 30-second faceless video with posts for X and LinkedIn.',
      );
      expect(p.app.work.jobs, hasLength(1));
      await p.settle();
      if (p.job['gate'] == 'claims') {
        await p.say('That is right');
        await p.settle();
      }
      expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
      expect(p.ws.projects, isEmpty);
      expect(p.toolkit.calls, isNot(contains('web_search')));
      final post = p.ws.rows('posts').single;
      final linkedIn = FounderDrafts.draftOf(post, 'LinkedIn');
      final cut = p.ws.draftFiles(post, 'X').single['path'];
      expect(p.ws.draftFiles(post, 'LinkedIn'), isEmpty);
      expect(p.job['timelineCues'].last['end'], 900);
      final previous = p.job['id'];
      p.restart();
      p.model.copy = [
        jsonEncode({
          'drafts': {'X': 'The signup emails never arrived.'},
        }),
      ];
      await p.say('Shorten just X and leave LinkedIn alone.');
      await p.settle();
      expect(p.job['id'], isNot(previous));
      expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
      expect(p.job['direction']['outcome'], 'revise');
      expect(p.job['destinations'], ['x']);
      final updated = p.ws.rows('posts').single;
      expect(
        FounderDrafts.draftOf(updated, 'X'),
        'The signup emails never arrived.',
      );
      expect(FounderDrafts.draftOf(updated, 'LinkedIn'), linkedIn);
      expect(p.ws.draftFiles(updated, 'X').single['path'], cut);
      expect(p.toolkit.rendered, isFalse);
      expect(p.ws.rows('publications'), isEmpty);
    },
  );

  test(
    'retrieval failure leaves an honest reason and zero invented sources',
    () async {
      p.toolkit.failing = {'web_search'};
      await p.say('Write a script about Roman aqueducts', project: project());
      await p.settle();
      expect(p.job['reason'], contains('search for sources is not working'));
      expect(p.ws.contentItem(p.job['itemId'])!.sourceRefs, isEmpty);
      expect(p.toolkit.rendered, isFalse);
    },
  );

  test(
    'waiting preview survives restart, rechecks real media and renders once',
    () async {
      await p.say(
        'Can you prepare a 4-second proof cut from my footage?',
        project: project(),
      );
      expect(p.app.work.jobs, hasLength(1));
      await p.settle();
      final id = p.job['id'];
      expect(p.job['phase'], 'needs_footage', reason: '${p.job['reason']}');
      expect(p.job['missingRoles'], ['main']);
      expect(p.job['reason'], contains('4.0 seconds'));
      expect(
        p.job['reason'],
        contains(p.job['direction']['beats'].first['action']),
      );
      expect(p.job['attempts'], 1);
      expect(p.toolkit.rendered, isFalse);
      final beats = jsonEncode(p.job['direction']['beats']);
      final pid = project()['id'] as String;
      p.restart();
      expect(project()['id'], pid);
      expect(p.job['id'], id);
      final media = File(RuntimePaths.join(root.path, 'new take.mp4'));
      final made = await Process.run(RuntimePaths.pythonExe()!, [
        '-c',
        r'''
import os, sys, subprocess
sys.path.insert(0, "toolkit")
from creator_toolkit import find_bin, video_encoder
os.environ["CREATOR_AGENT_MEDIA_CACHE"] = os.path.dirname(sys.argv[1])
ffmpeg = find_bin("ffmpeg")
subprocess.run([
    ffmpeg, "-v", "error", "-nostdin",
    "-f", "lavfi", "-i", "testsrc2=s=320x180:r=30:d=4",
    "-f", "lavfi", "-i", "sine=frequency=720:duration=4",
    "-c:v", video_encoder(ffmpeg)["name"], "-c:a", "aac", sys.argv[1],
], check=True)
''',
        media.path,
      ]);
      expect(made.exitCode, 0, reason: '${made.stderr}');
      p.close();
      final toolkit = RealToolkit(root.path);
      p.toolkit = toolkit;
      p.open();
      p.ws.recordAttachment(
        name: 'new take.mp4',
        path: media.path,
        projectId: pid,
      );
      final attachment = 'Attached file: new take.mp4 (${media.path}).';
      await p.say(attachment, project: project());
      expect(toolkit.calls, isEmpty);
      expect(p.job['phase'], 'needs_footage');
      await p.say(
        'Use my own recording for the main track',
        project: project(),
      );
      await p.settle();
      expect(p.job['id'], id);
      expect(
        p.job['phase'],
        'preview_ready',
        reason: '${p.job['reason']} ${toolkit.replies}',
      );
      expect(p.job['attempts'], 1);
      expect(p.app.work.jobs, hasLength(1));
      expect(
        p.job['directionTools'],
        containsAll(['ca_analyze_footage', 'ca_timeline']),
      );
      expect(p.job['direction']['outcome'], 'preview');
      expect(p.job['direction']['beats'], isNotEmpty);
      expect(jsonEncode(p.job['direction']['beats']), beats);
      expect(p.job['timelineCues'], isNotEmpty);
      expect(p.job['missingRoles'], isEmpty);
      expect(p.job['roughEditPlan']['decisions'], hasLength(1));
      expect(p.job['roughEditPlan']['analyzeOnly'], false);
      final store = TimelineStore(toolkit.workspaceOutputDir(pid));
      final timeline = store.load(p.job['itemId'])!;
      expect(timeline.planVersion, p.job['direction']['planVersion']);
      expect(timeline.frames, 120);
      expect(p.job['timelineCues'].last['end'], timeline.frames);
      expect(toolkit.count('timeline_render'), 1);
      expect(toolkit.count('timeline_check'), 1);
      expect(p.job['checked']['decoded'], true);
      expect(p.job['checked']['audio'], true);
      expect(p.job['checked']['width'], 720);
      expect(p.job['checked']['height'], 404);
      final measured = toolkit.replies['timeline_check']!.single['measured'];
      expect(measured['decodedFrames'], timeline.frames);
      expect(measured['frameError'], 0);
      expect(p.job['checked']['durationSec'], closeTo(4, 1 / 30));
      expect(p.ws.approvals, isEmpty);
      expect(p.ws.rows('publications'), isEmpty);
      await p.say(
        'Inspect these clips for technical problems',
        project: project(),
      );
      await p.settle();
      expect(p.job['direction']['outcome'], 'analyzeOnly');
      expect(p.job['planVersion'], timeline.planVersion);
      expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
      expect(toolkit.count('timeline_render'), 1);
      await p.say('Assemble a first pass from these clips', project: project());
      await p.settle();
      expect(p.job['direction']['outcome'], 'roughCut');
      expect(p.job['phase'], 'preview_ready', reason: '${p.job['reason']}');
      expect(p.job['attempts'], 1);
      expect(p.job['timelineVersion'], timeline.version);
      expect(p.job['quality'], 'preview');

      // Only the project copy should be needed after restarting.
      final original = media.readAsBytesSync();
      media.deleteSync();
      p.restart();
      final reopened = TimelineStore(p.toolkit.workspaceOutputDir(pid));
      final importer = PlanImport(reopened.projectDir);
      final item = timeline.itemId;
      final recording = reopened.load(item)!.assets.single;
      expect(recording.path, startsWith('items/$item/recordings/'));
      expect(recording.path, isNot(contains(r'\')));
      final copy = projectFile(reopened.projectDir, recording.path);
      expect(copy.readAsBytesSync(), original);

      Future<Data> split(String requestId) =>
          p.app.work.production.command('$pid/0', {
            'projectId': pid,
            'itemId': item,
            'action': 'edit',
            'version': timeline.version,
            'ops': [
              {'op': 'split', 'id': timeline.clips.first.id, 'frame': 60},
            ],
          }, requestId: requestId);
      final edit = await split('split-recording');
      expect(edit['ok'], true, reason: '$edit');
      final revised = reopened.load(item)!;
      expect(revised.basedOn, timeline.version);
      expect(revised.clips.first.end, 60);
      await importer.verify(revised);
      await p.say('undo', project: project());
      final restored = reopened.load(item)!;
      expect(restored.version, timeline.version);
      await importer.verify(restored);

      copy.writeAsStringSync('changed');
      expect((await split('split-changed'))['code'], 'stale_source');
      expect(reopened.load(item)!.version, timeline.version);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
