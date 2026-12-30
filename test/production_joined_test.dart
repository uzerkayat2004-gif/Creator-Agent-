import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/production/private_handoff.dart';
import 'package:creator_agent/ui/production/review.dart';
import 'package:creator_agent/ui/production/review_store.dart';
import 'package:creator_agent/engine/production/timeline_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'private_work_support.dart';
import 'production_ops_test.dart' show reaction;

/// The real job, the real toolkit and real FFmpeg. Only the clips are synthetic.
class RealToolkit extends WorkToolkit {
  RealToolkit(super.root);
  static const real = {'timeline_render', 'timeline_check', 'media_probe'};
  final replies = <String, List<Data>>{};
  @override
  Future<Data> invoke(
    String tool,
    Data args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    calls.add(tool);
    if (!real.contains(tool)) throw StateError('Unexpected tool $tool');
    final result = await invokeReal(
      tool,
      args,
      projectId: projectId,
      timeout: timeout,
    );
    (replies[tool] ??= []).add(result);
    return result;
  }
}

class FootageToolkit extends WorkToolkit {
  FootageToolkit(super.root);
  static const real = {
    'timeline_render', 'timeline_check', 'captions_export', 'media_probe',
    'transcribe_audio', 'extract_frames', 'generate_cover',
  };
  final replies = <String, List<Data>>{};
  @override
  Future<Data> invoke(
    String tool,
    Data args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    if (!real.contains(tool)) {
      return super.invoke(tool, args, projectId: projectId, timeout: timeout);
    }
    calls.add(tool);
    final result = await invokeReal(tool, args, projectId: projectId, timeout: timeout);
    (replies[tool] ??= []).add(result);
    return result;
  }
}

void main() {
  test('a factual cut from footage waits for checked sources, then has captions, covers and take replacement', () async {
    final root = (Directory('build')..createSync()).createTempSync('footage job ').absolute;
    final p = WorkProfile(root)..close();
    final toolkit = FootageToolkit(root.path);
    p
      ..toolkit = toolkit
      ..open();
    addTearDown(() {
      p.close();
      root.deleteSync(recursive: true);
    });
    final project = p.ws.create('Private cuts', 'History', 0);
    final pid = project['id'] as String;
    final ffmpeg = await toolkit.ffmpeg();
    final envelopes = <String>[];
    for (final (name, source) in [('a', 'testsrc2'), ('b', 'smptehdbars')]) {
      final speech = '${root.path}${Platform.pathSeparator}$name.wav';
      await offlineSpeech(
        'Roman bridges still stand because every stone arch presses down into solid piers. '
        'The builders set wide foundations in the river.',
        speech,
        ffmpeg,
      );
      final media = '${root.path}${Platform.pathSeparator}walk-take-$name.mp4';
      final made = await Process.run(ffmpeg, [
        '-nostdin', '-y', '-v', 'error',
        '-f', 'lavfi', '-i', '$source=s=360x640:r=30',
        '-i', speech, '-shortest',
        '-af', 'volume=-6dB',
        '-c:v', 'mpeg4', '-q:v', '4', '-c:a', 'aac', media,
      ]);
      expect(made.exitCode, 0, reason: '${made.stderr}');
      p.ws.recordAttachment(name: 'walk-take-$name.mp4', path: media, projectId: pid);
      envelopes.add('Attached file: walk-take-$name.mp4 ($media).');
    }
    // The same recording attached twice is one recording.
    final again = '${root.path}${Platform.pathSeparator}again-walk-take-b.mp4';
    File('${root.path}${Platform.pathSeparator}walk-take-b.mp4').copySync(again);
    p.ws.recordAttachment(name: 'again-walk-take-b.mp4', path: again, projectId: pid);
    envelopes.add('Attached file: again-walk-take-b.mp4 ($again).');
    // Attached first, typed afterwards.
    final answer = await p.say(
      '\n\n${envelopes.join('\n\n')}Make me a private narrated 8-second Short with a cover about why Roman bridges still stand, from my footage.',
      project: project,
    );
    expect(p.app.work.jobs, isNotEmpty, reason: answer);
    await p.settle();
    expect(p.app.work.jobs, hasLength(1));
    final id = p.job['id'], item = p.job['itemId'] as String;
    expect(p.job['gate'], 'sources', reason: '${p.job}');
    expect(p.toolkit.calls, contains('web_search'));
    expect(p.toolkit.calls, isNot(contains('transcribe_audio')));
    final chat = jsonEncode(p.ws.data);
    expect(chat, isNot(contains('You changed the plan or sources')));
    expect(
      chat,
      contains(RegExp(r'Before I edit your footage[^"]*\\n1\. [^"]*https://')),
    );
    await p.say('I checked the sources', project: project);
    await p.settle();
    expect(p.app.work.jobs.map((j) => j['id']), [id]);
    expect(p.job['status'], 'awaiting_review', reason: '${p.job} ${toolkit.replies}');
    final store = TimelineStore(toolkit.workspaceOutputDir(pid));
    var timeline = store.load(item)!;
    expect(timeline.captions, isNotEmpty, reason: '${toolkit.replies['transcribe_audio']}');
    expect(timeline.assets.map((a) => a.path.split('/').last), containsAll([endsWith('-take-a.mp4'), endsWith('-take-b.mp4')]));
    expect(p.job['timelineCues'], isNotEmpty);
    final shown = timeline.clips.firstWhere((c) => timeline.track(c.trackId).kind == 'video');
    final other = timeline.asset(shown.assetId!).path.endsWith('-take-a.mp4') ? 'B' : 'A';

    // Two covers belong to the reviewed cut; approving then changing one
    // leaves the new revision unapproved and refuses a private export.
    final revision = p.ws.revisionsForVariant(p.job['variantId']).last;
    expect(revision.outputManifest.where((r) => '${r['kind']}'.endsWith('cover')), hasLength(2), reason: '${toolkit.replies['generate_cover']}');
    expect(revision.content['selectedCover'], 0);
    expect(
      revision.outputManifest.firstWhere((r) => r['kind'] == 'cover')['alt'],
      'Cover 1: Roman bridges still stand',
    );
    final review = productionReviewStore(p.app, reviewScope(p.job)!);
    Future<ReviewVariant> cut() async =>
        (await review.load()).singleWhere((v) => v.destination == 'Private review');
    Future<void> act(ReviewAction action, {int? cover}) async => review.apply(
      ReviewCommand(review.status().scope, action, variant: await cut(), cover: cover),
    );
    expect((await cut()).actions, containsAll([ReviewAction.approve, ReviewAction.cover]));
    await act(ReviewAction.approve);
    expect((await cut()).approved, isTrue);
    await act(ReviewAction.export);
    final packages = Directory(store.projectDir.path)
        .listSync(recursive: true)
        .where((f) => f.path.endsWith('.zip'));
    expect(packages, hasLength(1));
    final listed = await Process.run('tar', ['-tf', packages.single.path]);
    expect('${listed.stdout}', allOf(contains('cover'), contains('.mp4')));
    await p.say('Reopen my last private package', project: project);
    await p.settle();
    expect(jsonEncode(p.ws.data), contains('Reopened and verified'));
    await act(ReviewAction.cover, cover: 1);
    final changed = await cut();
    expect(changed.approved, isFalse);
    expect(changed.actions, isNot(contains(ReviewAction.export)));
    expect(changed.actions, contains(ReviewAction.approve));
    expect(p.ws.revisionsForVariant(p.job['variantId']).last.version, revision.version + 1);
    await expectLater(act(ReviewAction.export), throwsStateError);
    await expectLater(
      PrivateHandoff(p.ws, toolkit).exportCut(p.job),
      throwsA(anything),
    );
    await act(ReviewAction.approve);
    await act(ReviewAction.export);

    await p.say('Replace 00:01-00:03 with take $other', project: project);
    await p.settle();
    timeline = store.load(item)!;
    expect(timeline.clips.map((c) => c.assetId).toSet(), hasLength(2), reason: '${p.job['reason']}');
    await p.say('undo', project: project);
    expect(store.load(item)!.clips.map((c) => c.assetId).toSet(), hasLength(1));
    await p.say('redo', project: project);
    expect(store.load(item)!.clips.map((c) => c.assetId).toSet(), hasLength(2));

    // The revised timeline renders into a new cut that needs its own approval.
    await review.apply(
      ReviewCommand(
        review.status().scope,
        ReviewAction.finish,
        variant: (await review.load()).first,
      ),
    );
    await p.settle();
    expect(p.job['phase'], 'ready_for_review', reason: '${p.job['reason']}');
    final revised = productionReviewStore(p.app, reviewScope(p.job)!);
    final next = (await revised.load()).singleWhere((v) => v.destination == 'Private review');
    expect(next.approved, isFalse);
    expect(next.current.covers, hasLength(2));
    expect(next.actions, contains(ReviewAction.approve));
    expect(next.current.timeline!.captions, isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('a chat revision renders, checks and undoes with real media', () async {
    final root = (Directory(
      'build',
    )..createSync()).createTempSync('joined job ').absolute;
    final p = WorkProfile(root)..close();
    final toolkit = RealToolkit(root.path);
    p
      ..toolkit = toolkit
      ..open();
    addTearDown(() {
      p.close();
      root.deleteSync(recursive: true);
    });
    final ffmpeg = Platform.environment['CREATOR_AGENT_FFMPEG'] ?? 'ffmpeg';
    final project = p.ws.create('Private cuts', 'History', 0);
    final item = p.ws.startBrief(project, 'First cut').id;
    final store = TimelineStore(toolkit.workspaceOutputDir(project['id']));
    final base = reaction();
    final hashes = <String, String>{};
    for (final (i, asset) in base.assets.indexed) {
      final file = projectFile(store.projectDir, asset.path);
      file.parent.createSync(recursive: true);
      final made = await Process.run(ffmpeg, [
        '-nostdin', '-y', '-v', 'error',
        '-f', 'lavfi', '-i', 'testsrc2=s=640x360:r=30:d=30,hue=h=${i * 70}',
        '-f', 'lavfi', '-i',
        'sine=frequency=${220 + i * 110}:sample_rate=48000:duration=30',
        '-c:v', 'mpeg4', '-q:v', '4', '-c:a', 'aac', file.path,
      ]);
      expect(made.exitCode, 0, reason: '${made.stderr}');
      hashes[asset.id] = '${sha256.convert(file.readAsBytesSync())}';
    }
    store.save(
      base.withChanges({
        'projectId': project['id'],
        'itemId': item,
        'assets': [
          for (final a in base.assets) {...a.data, 'sha256': hashes[a.id]},
        ],
      }),
    );
    await p.say('preview', project: project);
    await p.settle();
    expect(p.job['phase'], 'preview_ready', reason: '${p.job} ${toolkit.replies}');
    await p.say(
      'Replace 00:08-00:12 with take B, leave the rest alone',
      project: project,
    );
    await p.say('preview', project: project);
    await p.settle();
    expect(p.job['phase'], 'preview_ready', reason: '${p.job} ${toolkit.replies}');
    final renders = toolkit.replies['timeline_render']!;
    expect(renders.map((r) => r['frames']), [600, 600]);
    expect(renders[0]['path'], isNot(renders[1]['path']));
    for (final r in renders) {
      expect(projectFile(store.projectDir, r['path']).existsSync(), true);
    }
    await p.say('undo', project: project);
    expect(store.load(item)!.version, 1);
    for (final a in base.assets) {
      final bytes = projectFile(store.projectDir, a.path).readAsBytesSync();
      expect('${sha256.convert(bytes)}', hashes[a.id]);
    }
    expect(p.model.prompts, isEmpty);
    expect(p.ws.approvals, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 8)));
}
