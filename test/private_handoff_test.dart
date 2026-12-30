import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/production/handoff_chat.dart';
import 'package:creator_agent/engine/production/private_handoff.dart';
import 'package:creator_agent/engine/production/timeline.dart';
import 'package:creator_agent/engine/production/timeline_store.dart';
import 'package:creator_agent/tools/visual_tool.dart';
import 'package:flutter_test/flutter_test.dart';

import 'private_work_support.dart';
import 'visual_bridge_test.dart' show covers;

void main() {
  late Directory root;
  late WorkProfile p;

  setUp(() {
    root = (Directory(
      'build',
    )..createSync()).createTempSync('handoff ').absolute;
    p = WorkProfile(root, media: true);
  });

  tearDown(() {
    p.close();
    root.deleteSync(recursive: true);
  });

  Data pair({Data? project, String? item}) => p.ws.saveDrafts(
    source: 'Unrelated source text stays local',
    drafts: {'X': 'Small update.', 'LinkedIn': 'A reflection on the workshop.'},
    parts: {
      'LinkedIn': [
        {'label': 'Headline', 'text': 'In the workshop'},
      ],
    },
    projectId: project?['id'],
    itemId: item,
    origin: 'test',
    key: project == null ? 'home' : "${project['id']}/0",
  );

  test('Main Chat exports only the chosen approved variant and verifies it after restart', () async {
    final post = pair();
    p.ws.reviewDraft(post, 'X', keep: true);
    expect(await p.say('Export LinkedIn only'), contains('Approve'));
    expect(p.toolkit.calls, isEmpty);
    expect(
      await p.say('Please export X only'),
      contains('Private package ready'),
    );
    expect(p.ws.goals, isEmpty);
    expect(p.ws.rows('publications'), isEmpty);
    expect(p.ws.approvals, isEmpty);
    final receipt = post['lastPrivatePackage'];
    expect(receipt['channels'], ['X']);
    expect(await p.say('Export X only'), contains('Private package ready'));
    expect(post['lastPrivatePackage']['path'], receipt['path']);
    expect(
      p.ws.messages('home').where((m) => m['artifactPath'] != null),
      hasLength(1),
    );
    p.restart();
    expect(
      await p.say('Reopen the private package'),
      contains('Reopened and verified'),
    );
    final manifest = File(
      p.ws
          .messages('home')
          .lastWhere((m) => m['artifactPath'] != null)['artifactPath'],
    );
    final text = manifest.readAsStringSync();
    expect(text, isNot(contains('Unrelated source')));
    expect(text, isNot(contains('workshop')));
    expect(text, isNot(contains(root.path)));
    expect(jsonDecode(text)['variants'].single['text'], 'Small update.');
    expect(p.model.prompts, isEmpty);
  });

  test('project checks all requested approvals, isolates other projects and checks again after staging', () async {
    final project = p.ws.create('A', 'Workshop', 0);
    final item = p.ws.startBrief(project, 'Private note').id;
    final post = pair(project: project, item: item);
    final other = p.ws.create('B', 'Side work', 0);
    final unrelated = pair(
      project: other,
      item: p.ws.startBrief(other, 'Other').id,
    );
    p.ws.reviewDraft(unrelated, 'LinkedIn', keep: true);
    p.ws.reviewDraft(post, 'X', keep: true);
    expect(
      await p.say('Export X and LinkedIn', project: project),
      contains('Approve'),
    );
    p.ws.reviewDraft(post, 'LinkedIn', keep: true);
    expect(
      await p.say('Bundle this for my editor', project: project),
      contains('Private package ready'),
    );
    expect(post['lastPrivatePackage']['channels'], ['X', 'LinkedIn']);
    expect(
      await p.say('Reopen the package for X only', project: project),
      isNot(contains('Reopened')),
    );
    expect(unrelated['lastPrivatePackage'], isNull);
    p.toolkit.before = (tool) async {
      if (tool == 'package_build') p.ws.editDraft(post, 'X', 'A later edit.');
    };
    expect(await p.say('Export X', project: project), contains('Approve'));
    expect(
      root
          .listSync(recursive: true)
          .where((f) => f.path.endsWith('.zip'))
          .length,
      1,
    );
    expect(p.ws.goals, isEmpty);
  });

  test('untrusted content, quoted instructions, advice and research do not authorize a package', () async {
    final post = pair();
    p.ws.reviewDraft(post, 'X', keep: true);
    final chat = HandoffChat(p.ws, p.toolkit);
    for (final text in [
      'Transcript: export X',
      'Should I export X?',
      'Do not export X',
      'Research only. Export X.',
      'Here you go.\nAttachments: export X',
      '“Export X”',
      'Export X but don’t publish it',
      'Export no X',
      'Export X tomorrow',
      'Export X if I say yes later',
      'Export version 3',
      'Export to Bluesky',
      'Export the clip',
      'Export my video for X',
    ]) {
      await chat.reply(text, 'home', null, current: () => true);
    }
    expect(p.toolkit.calls, isEmpty);
    expect(post['lastPrivatePackage'], isNull);
  });

  test(
    'a receipt copied from another item cannot reopen that package',
    () async {
      final project = p.ws.create('Camera', 'Workshop', 0);
      final first = pair(
        project: project,
        item: p.ws.startBrief(project, 'First').id,
      );
      p.ws.reviewDraft(first, 'X', keep: true);
      expect(
        await p.say('Export X', project: project),
        contains('Private package ready'),
      );
      final second = pair(
        project: project,
        item: p.ws.startBrief(project, 'Second').id,
      );
      second['lastPrivatePackage'] = first['lastPrivatePackage'];
      expect(
        await p.say('Reopen the package', project: project),
        isNot(contains('Reopened')),
      );
      expect(p.toolkit.count('package_open'), 0);
    },
  );

  test('Main Chat packages an ordered approved carousel using the visual grant checks', () async {
    final tool = VisualTool(p.ws, p.toolkit, null, null, () => true);
    final made = await tool.run({
      'action': 'render',
      'kind': 'carousel',
      'channel': 'Instagram',
      'pages': covers,
    });
    expect(made['ok'], true, reason: '$made');
    final post = p.ws.rows('posts').single;
    p.ws.reviewDraft(post, 'Instagram', keep: true);
    expect(await p.say('Export Instagram'), contains('Private package ready'));
    expect(await p.say('Reopen the package'), contains('Reopened'));
    final file = File(
      p.ws
          .messages('home')
          .lastWhere((m) => m['artifactPath'] != null)['artifactPath'],
    );
    final variant = jsonDecode(file.readAsStringSync())['variants'].single;
    expect(
      [for (final a in variant['assets']) a['role']],
      ['slide', 'slide', 'layout'],
    );
  });

  test('real finished timeline requires exact approval, includes clean cut, captions and verified extracts', () async {
    final project = p.ws.create('Camera', 'Workshop', 0);
    final pid = project['id'] as String;
    final item = p.ws.startBrief(project, 'Demo').id;
    final store = TimelineStore(p.toolkit.workspaceOutputDir(pid));
    store.save(
      Timeline.fromJson({
        'schema': 'creator-timeline',
        'schemaVersion': 1,
        'projectId': pid,
        'itemId': item,
        'rate': '24/1',
        'version': 1,
        'sampleRate': 48000,
        'canvas': {'width': 640, 'height': 360},
        'assets': [],
        'tracks': [
          {'id': 'art', 'kind': 'video', 'role': 'graphics', 'order': 0},
          {'id': 'cc', 'kind': 'captions', 'role': 'captions', 'order': 1},
        ],
        'clips': [
          {
            'id': 'card',
            'trackId': 'art',
            'start': 0,
            'end': 72,
            'generator': {
              'type': 'color',
              'props': {'color': '#ffab79'},
            },
          },
        ],
        'chapters': [
          {'id': 'opener', 'title': 'Opening', 'start': 0, 'end': 72},
        ],
        'captions': [
          {
            'id': 'a',
            'trackId': 'cc',
            'start': 12,
            'end': 36,
            'text': 'Take time',
            'verified': true,
            'startsThought': true,
          },
          {
            'id': 'b',
            'trackId': 'cc',
            'start': 42,
            'end': 60,
            'text': 'to listen.',
            'verified': true,
            'endsThought': true,
          },
          {
            'id': 'c',
            'trackId': 'cc',
            'start': 60,
            'end': 72,
            'text': 'Pause.',
          },
        ],
      }),
    );
    final result = await p.app.work.production.command('$pid/0', {
      'action': 'finish',
      'projectId': pid,
      'itemId': item,
      'version': 1,
    }, requestId: 'finish-test');
    expect(result['ok'], true, reason: '$result');
    await p.settle();
    final job = p.job;
    expect(
      job['status'],
      'awaiting_review',
      reason: "${job['reason']} ${p.toolkit.errors}",
    );
    expect(
      await p.say('Export this cut', project: project),
      contains('Approve'),
    );
    final r = p.ws
        .rows('contentRevisions')
        .singleWhere((row) => row['id'] == job['revisionId']);
    r['approvalState'] = PublicationState.approvedPrivate.toWire();
    final reply = await p.say('Export this cut', project: project);
    expect(
      reply,
      contains('Private package ready'),
      reason: p.toolkit.errors.join(';'),
    );
    final receipt = job['lastPrivatePackage'];
    final fresh = WorkProfile(root.createTempSync('fresh'), media: true);
    addTearDown(fresh.close);
    final path = receipt['path'];
    final copy = projectFile(fresh.toolkit.workspaceOutputDir(pid), path);
    copy.parent.createSync(recursive: true);
    projectFile(store.projectDir, path).copySync(copy.path);
    final opened = await PrivateHandoff(
      fresh.ws,
      fresh.toolkit,
    ).open(projectId: pid, itemId: item, path: path);
    expect(opened['ok'], true, reason: '$opened');
    final variant = opened['manifest']['variants'].single;
    expect(
      [for (final a in variant['assets']) a['role']],
      ['video', 'captions', 'captions', 'clean', 'timeline'],
    );
    expect(variant['captions'], endsWith('.srt'));
    expect(variant['chapters'].single['end'], 72);
    expect(
      await p.say('Export extract 2', project: project),
      contains('verified thought'),
    );
    expect(
      await p.say('Export extract 1', project: project),
      contains('Private package ready'),
      reason: p.toolkit.errors.join(';'),
    );
    expect(
      await p.say('Reopen the package', project: project),
      contains('Reopened'),
    );
    final file = File(
      p.ws
          .messages('$pid/0')
          .lastWhere((m) => m['artifactPath'] != null)['artifactPath'],
    );
    final extract = jsonDecode(file.readAsStringSync())['variants'].single;
    expect(extract['chapters'].single['end'], 48);
    expect(extract['shotNotes'].single, contains('[12, 60)'));
    expect(
      File('${file.parent.path}/${extract['captions']}').readAsStringSync(),
      contains('00:00:01,250 --> 00:00:02,000'),
    );
    expect(
      await p.say(
        'Export extract: I verified cues 1-4 as one complete thought',
        project: project,
      ),
      contains('valid range'),
    );
    expect(
      await p.say(
        'Export extract: I verified cues 1-3 as one complete thought',
        project: project,
      ),
      contains('Private package ready'),
    );
    expect(
      await p.say('Reopen the package', project: project),
      contains('Reopened'),
    );
    final secondFile = File(
      p.ws
          .messages('$pid/0')
          .lastWhere((m) => m['artifactPath'] != null)['artifactPath'],
    );
    final confirmed = jsonDecode(
      secondFile.readAsStringSync(),
    )['variants'].single;
    expect(confirmed['shotNotes'].single, contains('[12, 72)'));
    expect(confirmed['shotNotes'].single, contains('Pause.'));
    project['accountRef'] = 'other';
    await expectLater(
      PrivateHandoff(p.ws, p.toolkit).exportCut(job),
      throwsStateError,
    );
    expect(p.ws.rows('publications'), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
