import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/production/deliverables.dart';
import 'package:creator_agent/engine/production/production_job.dart';
import 'package:creator_agent/tools/visual_tool.dart';
import 'package:creator_agent/engine/production/timeline.dart';
import 'package:creator_agent/engine/production/timeline_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'private_work_support.dart';

class _Toolkit extends WorkToolkit {
  _Toolkit(super.root);

  @override
  Future<Data> invoke(
    String tool,
    Data args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) {
    const allowed = {
      'timeline_render',
      'timeline_check',
      'media_probe',
      'captions_export',
      'timeline_stems',
      'sync_find',
      'package_build',
      'package_open',
    };
    if (!allowed.contains(tool)) throw StateError('Unexpected tool $tool');
    calls.add(tool);
    return invokeReal(tool, args, projectId: projectId, timeout: timeout);
  }
}

void main() {
  test('real final cut decodes both versions and exports timed sidecars and stems', () async {
    final root = (Directory(
      'build',
    )..createSync()).createTempSync('final cut ').absolute;
    final p = WorkProfile(root)..close();
    final kit = _Toolkit(root.path);
    p
      ..toolkit = kit
      ..open();
    addTearDown(() {
      p.close();
      root.deleteSync(recursive: true);
    });
    final ffmpeg = Platform.environment['CREATOR_AGENT_FFMPEG'] ?? 'ffmpeg';
    final project = p.ws.create('Private cuts', 'Test pattern', 0);
    final pid = project['id'] as String;
    final item = p.ws.startBrief(project, 'First cut').id;
    final store = TimelineStore(kit.workspaceOutputDir(pid));
    final assets = <Data>[];
    for (final name in ['picture', 'reference', 'mic']) {
      final picture = name == 'picture';
      final path = picture ? 'picture.mp4' : '$name.wav';
      final file = projectFile(store.projectDir, path);
      final made = await Process.run(ffmpeg, [
        '-nostdin',
        '-v',
        'error',
        '-f',
        'lavfi',
        '-i',
        if (picture) ...[
          'testsrc2=s=480x270:r=30:d=4',
          '-c:v',
          'mpeg4',
        ] else ...[
          'sine=frequency=770:sample_rate=48000:duration=4',
          '-af',
          "volume=0:enable='not(between(t,0.63,0.8)+between(t,1.7,1.9)+between(t,2.3,2.6))',adelay=${name == 'mic' ? 375 : 0}",
        ],
        file.path,
      ]);
      expect(made.exitCode, 0, reason: '${made.stderr}');
      assets.add({
        'id': name,
        'path': path,
        'kind': picture ? 'video' : 'audio',
        'sha256': '${sha256.convert(file.readAsBytesSync())}',
        'rightsStatus': 'creatorOwned',
      });
    }
    final canvas = {'width': 480, 'height': 270};
    store.save(
      Timeline.fromJson({
        'schema': 'creator-timeline',
        'schemaVersion': 1,
        'projectId': pid,
        'itemId': item,
        'version': 1,
        'rate': '30/1',
        'sampleRate': 48000,
        'canvas': canvas,
        'variants': {
          'LinkedIn': {'canvas': canvas, 'layouts': {}},
        },
        'assets': assets,
        'tracks': [
          {'id': 'video', 'kind': 'video', 'role': 'screen', 'order': 0},
          {'id': 'dialogue', 'kind': 'audio', 'role': 'dialogue', 'order': 1},
          {'id': 'voice', 'kind': 'audio', 'role': 'voice', 'order': 2},
          {'id': 'cc', 'kind': 'captions', 'role': 'captions', 'order': 3},
        ],
        'clips': [
          {
            'id': 'shot',
            'trackId': 'video',
            'assetId': 'picture',
            'start': 0,
            'end': 120,
          },
          {
            'id': 'reference',
            'trackId': 'dialogue',
            'assetId': 'reference',
            'start': 15,
            'end': 105,
          },
          {
            'id': 'mic',
            'trackId': 'voice',
            'assetId': 'mic',
            'start': 15,
            'end': 105,
          },
        ],
        'captions': [
          {
            'id': 'cue',
            'trackId': 'cc',
            'text': 'Test & 42',
            'start': 30,
            'end': 75,
          },
        ],
        'chapters': [
          {'id': 'intro', 'title': 'The test', 'start': 0, 'end': 120},
        ],
      }),
    );
    Future<Data> sync(String text) => p.app.work.production.command(
      '$pid/0',
      {
        'action': 'edit',
        'projectId': pid,
        'itemId': item,
        'version': store.load(item)!.version,
      },
      requestId: text,
      text: text,
    );
    expect(ProductionJob.actionFor('Sync mic to reference'), 'edit');
    expect(
      ProductionJob.actionFor('Only discuss: sync mic to reference'),
      isNull,
    );
    final missing = await sync('Align clip mic with clip shot by audio');
    expect(missing['code'], 'sync', reason: '$missing');
    expect(store.load(item)!.version, 1);
    final decision = await sync('Sync mic to reference');
    expect(decision['ok'], true, reason: '$decision');
    expect(decision['sync']['shiftSamples'], -18000);
    expect(store.load(item)!.clip('mic').startSample, 6000);
    expect(store.load(item)!.clip('reference').start, 15);
    expect(kit.count('sync_find'), 2);
    final post = p.ws.saveDrafts(
      source: 'Two tracks',
      drafts: {
        'LinkedIn': 'A synchronized test pattern.',
        'X': 'Unrelated copy.',
      },
      origin: 'private',
      key: '$pid/0',
      projectId: pid,
      itemId: item,
      emitBubble: false,
    );
    final result = await p.app.work.production.command('$pid/0', {
      'action': 'finish',
      'projectId': pid,
      'itemId': item,
      'version': store.load(item)!.version,
      'variant': 'LinkedIn',
    }, requestId: 'finish');
    expect(result['ok'], true, reason: '$result');
    await p.app.work.settled(result['jobId']);
    final job = p.job;
    expect(job['phase'], 'ready_for_review', reason: '$job');
    expect(job['measured']['decodedFrames'], 120);
    expect(job['cleanMeasured']['decodedFrames'], 120);
    expect(job['measured']['captionErrorMs'], 0);
    expect(job['measured']['vttErrorMs'], 0);
    final rows = (job['timelineAssets'] as List).cast<Data>();
    File output(String label) => projectFile(
      store.projectDir,
      rows.singleWhere((a) => (a['id'] ?? a['role']) == label)['path'],
    );
    expect(
      output('srt').readAsStringSync(),
      contains('00:00:01,000 --> 00:00:02,500'),
    );
    expect(
      output('vtt').readAsStringSync(),
      contains('00:00:01.000 --> 00:00:02.500'),
    );
    expect(output('vtt').readAsStringSync(), contains('Test &amp; 42'));
    final residual = await kit.invoke('sync_find', {
      'reference': output('dialogue').path,
      'target': output('voice').path,
    }, projectId: pid);
    expect(residual['offsetSec'], 0, reason: '$residual');
    Future<List<int>> frame(String role) async {
      final r = await Process.run(ffmpeg, [
        '-v',
        'error',
        '-ss',
        '1.5',
        '-i',
        output(role).path,
        '-frames:v',
        '1',
        '-vf',
        'crop=320:100:80:160,format=gray',
        '-f',
        'rawvideo',
        '-',
      ], stdoutEncoding: null);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      return r.stdout as List<int>;
    }

    final clean = await frame('clean'), burned = await frame('video');
    expect(clean.length, 32000);
    expect(
      [
        for (var i = 0; i < clean.length; i++)
          if ((clean[i] - burned[i]).abs() > 60) i,
      ].length,
      greaterThan(100),
    );
    final studio = Deliverables(p.ws, kit);
    final tool = VisualTool(p.ws, kit, pid, item, () => true);
    Future<Data> export() => tool.run({
      'action': 'export',
      'channel': 'LinkedIn',
      'postId': post['id'],
      'revision': studio.current(post, 'LinkedIn')['revision'],
    });
    expect(studio.current(post, 'X')['assets'], isNull);
    expect((await export())['ok'], false);
    expect(kit.count('package_build'), 0);
    p.ws.reviewDraft(post, 'LinkedIn', keep: true);
    expect(
      await p.say('Export LinkedIn only', project: project),
      contains('Private package ready'),
    );
    expect(post['lastPrivatePackage']['channels'], ['LinkedIn']);
    expect(
      await p.say('Reopen the package', project: project),
      contains('Reopened'),
    );
    final built = await export();
    expect(built['ok'], true, reason: '$built');
    final fresh = _Toolkit(Directory.fromUri(root.uri.resolve('fresh')).path);
    final freshOutput = fresh.workspaceOutputDir(pid);
    projectFile(
      store.projectDir,
      built['packagePath'],
    ).copySync(projectFile(freshOutput, 'delivery.zip').path);
    final opened = await Deliverables(
      p.ws,
      fresh,
    ).open(projectId: pid, itemId: item, path: 'delivery.zip');
    expect(opened['ok'], true, reason: '$opened');
    final variant = opened['manifest']['variants'].single;
    expect(variant['captions'], endsWith('.srt'));
    expect(variant['chapters'].single['title'], 'The test');
    expect((variant['assets'] as List).map((a) => a['role']), [
      'video',
      'captions',
      'captions',
      'clean',
      'stem',
      'stem',
      'timeline',
    ]);
    expect(
      variant['assets'].where((a) => a['role'] == 'stem').map((a) => a['id']),
      unorderedEquals(['voice', 'dialogue']),
    );
    expect('$opened', isNot(contains(root.path)));
    expect('$opened', isNot(contains('reference.wav')));
    output('vtt').writeAsStringSync('changed');
    final calls = kit.count('package_build');
    expect(
      await p.say('Export LinkedIn only', project: project),
      isNot(contains('Private package ready')),
    );
    expect((await export())['ok'], false);
    expect(kit.count('package_build'), calls);
    expect(p.ws.approvals, isEmpty);
    expect(p.model.prompts, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
