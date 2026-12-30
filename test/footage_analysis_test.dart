// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/engine/footage_analysis.dart';
import 'package:creator_agent/platform/runtime_paths.dart';
import 'package:flutter_test/flutter_test.dart';

const _owned = RightsStatus.creatorOwned;
const _item = 'founder-demo';
const _project = 'proof-e';

Future<void> _ffmpeg(List<String> args, File output) async {
  final result = await Process.run(RuntimePaths.engine('ffmpeg') ?? 'ffmpeg', [
    '-v',
    'error',
    '-nostdin',
    '-y',
    ...args,
    '-c:v',
    'h264',
    '-threads',
    '2',
    '-pix_fmt',
    'yuv420p',
    output.path,
  ]);
  if (result.exitCode != 0) {
    throw StateError('Fixture generation: ${result.stderr}');
  }
}

Future<void> _take(File output, {required bool flawed}) async {
  final length = flawed ? 12 : 10;
  final amplitude = flawed
      ? 'if(between(t,4,6.5),0,if(between(t,8.5,10),1,0.199526))'
      : '0.199526';
  final frequency = flawed ? 440 : 520;
  await _ffmpeg([
    '-f',
    'lavfi',
    '-i',
    'color=c=red:s=1920x1080:r=30:d=$length',
    '-f',
    'lavfi',
    '-i',
    "aevalsrc='$amplitude*sin(2*PI*$frequency*t)':s=48000:d=$length",
    if (flawed) ...[
      '-vf',
      "drawbox=color=black:t=fill:enable='gte(t,10.5)*lt(t,11.5)'",
    ],
    '-c:a',
    'alac',
  ], output);
}

Future<void> _demo(File output) => _ffmpeg([
  '-f',
  'lavfi',
  '-i',
  'color=c=red:s=1280x720:r=30:d=3',
  '-f',
  'lavfi',
  '-i',
  'color=c=white:s=1280x720:r=30:d=3',
  '-f',
  'lavfi',
  '-i',
  'color=c=blue:s=1280x720:r=30:d=2',
  '-filter_complex_threads',
  '1',
  '-filter_complex',
  '[0:v][1:v][2:v]concat=n=3:v=1:a=0',
], output);

Future<Map<String, dynamic>> _runCli(
  File file,
  File? transcript,
  CancelToken token,
) async {
  final request = await Directory.systemTemp.createTemp('footage-request-');
  try {
    final payload = File('${request.path}/request.json');
    await payload.writeAsString(
      jsonEncode({
        'path': file.path,
        if (transcript != null) 'transcriptPath': transcript.path,
      }),
    );
    final python =
        Platform.environment['CREATOR_AGENT_PYTHON'] ??
        RuntimePaths.pythonExe() ?? 'python';
    final result = await Process.run(python, [
      '-I',
      '-X',
      'utf8',
      'toolkit/footage_analyzer.py',
      '--json-file',
      payload.path,
    ], environment: RuntimePaths.engineEnvironment());
    token.throwIfCancelled();
    if (result.exitCode != 0) {
      throw StateError('Analysis CLI: ${result.stdout}${result.stderr}');
    }
    return jsonDecode(result.stdout as String) as Map<String, dynamic>;
  } finally {
    await request.delete(recursive: true);
  }
}

void main() {
  late Directory root, project, foreign;
  late File take1, take2, screenDemo, captions;
  late FootageAnalysisService service;
  const roles = ['founder', 'screen', 'reaction'];
  const request = [
    DirectorShotItem(
      shotRole: 'founder',
      purpose: 'Introduce the demo',
      framing: 'Medium',
      action: 'State the problem',
      durationSec: 8,
      lighting: 'Soft key',
      microphone: 'Lavalier',
    ),
    DirectorShotItem(
      shotRole: 'screen',
      purpose: 'Show the feature',
      framing: 'Full screen',
      action: 'Open the editor',
      durationSec: 8,
      lighting: 'Not applicable',
      microphone: 'Separate track',
      separateScreenAndFaceTracks: true,
    ),
    DirectorShotItem(
      shotRole: 'reaction',
      purpose: 'Show an authentic response',
      framing: 'Eye-level close-up',
      action: 'Watch the demo and respond in your own words',
      durationSec: 4,
      lighting: 'Soft key',
      microphone: 'Lavalier',
      separateScreenAndFaceTracks: true,
    ),
  ];

  Future<ClipAssetAnalysis> analyze(
    String id,
    File file,
    String role, {
    File? transcript,
    String item = _item,
    CancelToken? token,
    RightsStatus rights = _owned,
  }) => service.analyzeAsset(
    projectId: _project,
    itemId: item,
    assetId: id,
    path: file.path,
    shotRole: role,
    transcriptPath: transcript?.path,
    cancelToken: token,
    rightsStatus: rights,
  );

  void interval(
    ClipAssetAnalysis clip,
    String kind,
    double start,
    double end,
    double tolerance,
  ) {
    final hits = clip.technicalIssues
        .where((issue) => issue.kind == kind)
        .toList();
    print(
      'Proof E Local — $kind expected [$start, $end]; measured '
      '${hits.map((issue) => '[${issue.startSec}, ${issue.endSec}]').join(', ')}',
    );
    expect(hits, hasLength(1));
    expect(hits.single.startSec, closeTo(start, tolerance));
    expect(hits.single.endSec, closeTo(end, tolerance));
  }

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('creator-footage-proof-e-');
    project = await Directory('${root.path}/$_project').create();
    foreign = await Directory('${root.path}/other-project').create();
    take1 = File('${project.path}/take1.mp4');
    take2 = File('${project.path}/take2.mp4');
    screenDemo = File('${project.path}/screen_demo.mp4');
    captions = await File('${project.path}/bad_captions.srt').writeAsString(
      '1\n00:00:01,000 --> 00:00:03,000\nSupplied line A\n\n'
      '2\n00:00:02,500 --> 00:00:04,000\nSupplied line B\n\n'
      '3\n00:00:11,500 --> 00:00:13,000\nOutside clip\n\n'
      '4\n00:00:09,000 --> 00:00:10,000\n',
    );
    await Future.wait([
      _take(take1, flawed: true),
      _take(take2, flawed: false),
      _demo(screenDemo),
    ]);
  });

  setUp(() {
    service = FootageAnalysisService(projectsRoot: root);
    service.removeProjectScope(_project);
  });

  tearDownAll(() async => root.delete(recursive: true));

  test('Local Proof E measures actual defects, scenes and supplied captions', () async {
    final result = await Future.wait([
      analyze('take1', take1, 'founder', transcript: captions),
      analyze('take2', take2, 'founder'),
      analyze('screen', screenDemo, 'screen'),
    ]);
    final bad = result[0], clean = result[1], screen = result[2];
    print(
      'Proof E Local — durations expected [12.0, 10.0, 8.0]; '
      'measured ${result.map((asset) => asset.durationSec).toList()}',
    );
    expect(bad.durationSec, closeTo(12, 0.05));
    expect(clean.durationSec, closeTo(10, 0.05));
    expect(screen.durationSec, closeTo(8, 0.05));
    expect(
      [bad.width, bad.height, bad.orientation, bad.fps.toString()],
      [1920, 1080, 'landscape', '30/1'],
    );
    expect(
      [bad.videoCodec, bad.audioCodec, bad.sampleRate, bad.channels],
      ['h264', 'alac', 48000, 1],
    );
    expect(bad.streamTimebase, isNotNull);
    expect(bad.hasAudio, isTrue);
    expect(bad.maxVolumeDb, greaterThanOrEqualTo(-1));
    expect(bad.meanVolumeDb, isNotNull);
    expect(screen.hasAudio, isFalse);
    expect(screen.maxVolumeDb, isNull);
    expect(bad.contentHash, matches(RegExp(r'^[0-9a-f]{64}$')));
    interval(bad, 'silence', 4, 6.5, 0.12);
    interval(bad, 'overLoud', 8.5, 10, 0.15);
    interval(bad, 'blackFrames', 10.5, 11.5, 0.05);
    final scenes = screen.sceneChanges
        .map((scene) => scene.timestampSec)
        .toList();
    print(
      'Proof E Local — scene changes expected [3.0, 6.0]; measured $scenes',
    );
    expect(scenes, [closeTo(3, 0.05), closeTo(6, 0.05)]);
    expect(screen.frameSamples.first.timestampSec, 0);
    expect(clean.technicalIssues, isEmpty);
    expect(clean.maxVolumeDb, closeTo(-14, 1));
    expect(bad.transcriptionAvailable, isTrue);
    expect(bad.captionCues.first.text, 'Supplied line A');
    final conflicts = bad.technicalIssues
        .where((issue) => issue.kind == 'captionConflict')
        .toList();
    print(
      'Proof E Local — caption conflict ranges expected [[2.5, 3.0], [9.0, 10.0], [11.5, 13.0]]; '
      'measured ${conflicts.map((issue) => [issue.startSec, issue.endSec]).toList()}',
    );
    expect(conflicts.map((issue) => [issue.startSec, issue.endSec]), [
      [2.5, 3],
      [9, 10],
      [11.5, 13],
    ]);
    expect(clean.transcriptionAvailable, isFalse);
    expect(clean.visionAvailable, isFalse);
    expect(clean.captionCues, isEmpty);
    expect(
      clean.uncertainObservations.map((observation) => observation.kind),
      containsAll(['vision', 'transcription', 'sync']),
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Local Proof E ranks takes, bounds alternatives and exports a plan, not video', () async {
    final flawed = await analyze(
      'take1',
      take1,
      'founder',
      transcript: captions,
    );
    final alone = service.buildRoughEditPlan(
      projectId: _project,
      itemId: _item,
      requiredShotRoles: ['founder'],
    );
    final only = alone.decisions.single;
    expect(only.sourceOutSec, closeTo(4, 0.12));
    for (final issue in flawed.technicalIssues.where(
      (issue) => issue.blocksSelect,
    )) {
      expect(
        only.sourceOutSec <= issue.startSec || only.sourceInSec >= issue.endSec,
        isTrue,
      );
    }
    final clean = await analyze('take2', take2, 'founder');
    await analyze('screen', screenDemo, 'screen');
    final plan = service.buildRoughEditPlan(
      projectId: _project,
      itemId: _item,
      requiredShotRoles: roles,
    );
    expect(plan.planVersion, greaterThan(alone.planVersion));
    expect(plan.artifactKind, 'edit_plan');
    expect(plan.analyzeOnly, isTrue);
    expect(plan.validationErrors, isEmpty);
    expect(plan.decisions.map((decision) => decision.sourceAssetId), [
      'take2',
      'screen',
    ]);
    expect(plan.decisions.first.evidenceRef, contains(clean.contentHash));
    expect(plan.missingInputRequests.single, contains('reaction'));
    expect(plan.qualityFlags, contains(contains('overlap')));
    expect(plan.qualityFlags, contains(contains('uncertain sync')));
    expect(plan.toShotSheetMarkdown(), contains('no video rendered'));
    expect(
      plan.toShotSheetMarkdown(),
      contains('| founder | take2 | 0.000–10.000 s |'),
    );
    final files = Directory('${project.path}/footage_analysis')
        .listSync(recursive: true)
        .whereType<File>()
        .toList();
    expect(
      files
          .where(
            (file) => file.path.endsWith('shot_sheet_v${plan.planVersion}.md'),
          )
          .single
          .readAsStringSync(),
      plan.toShotSheetMarkdown(),
    );
    expect(
      files.every(
        (file) => file.path.endsWith('.json') || file.path.endsWith('.md'),
      ),
      isTrue,
    );
    expect(
      service
          .inventory(projectId: _project, itemId: _item)
          .search('supplied line B')
          .single
          .assetId,
      'take1',
    );
  });

  test(
    'asks for only missing coverage and scripts only when requested',
    () async {
      await analyze('take2', take2, 'founder');
      await analyze('screen', screenDemo, 'screen');
      final permitted = service.assessVisualRights(
        sourceLink: 'https://example.test/reference',
        sceneSupported: 'screen',
        suggestedUse: 'Framing reference',
        documentedStatus: RightsStatus.permittedReference,
        primaryRightsEvidence: 'Creator authorized reference only.',
      );
      final shotList = service.buildDirectorShotList(
        projectId: _project,
        itemId: _item,
        workingBrief: request,
        visualRights: VisualRightsManifest([permitted]),
        fullScript: 'Explicit script',
      );
      expect(shotList.toJson(), isNot(contains('fullScript')));
      expect(shotList.missingShots.single.shotRole, 'reaction');
      expect(shotList.missingShots.single.framing, 'Eye-level close-up');
      expect(shotList.shots[1].separateScreenAndFaceTracks, isTrue);
      expect(shotList.shots[1].reuseAssetId, 'screen');
      expect(
        shotList.permittedReferences.single.status,
        RightsStatus.permittedReference,
      );
      final scripted = service.buildDirectorShotList(
        projectId: _project,
        itemId: _item,
        workingBrief: request,
        fullScript: 'Explicit script',
        includeFullScript: true,
      );
      expect(scripted.fullScript, 'Explicit script');
      expect(
        service
            .buildDirectorShotList(
              projectId: _project,
              itemId: _item,
              workingBrief: [],
            )
            .missingShots,
        isEmpty,
      );
    },
  );

  test(
    'Local replacement, cached dedup, incremental invalidation and restart',
    () async {
      final runs = <String>[];
      service = FootageAnalysisService(
        projectsRoot: root,
        runner: (media, srt, token) {
          runs.add(media.uri.pathSegments.last);
          return _runCli(media, srt, token);
        },
      );
      await Future.wait([
        analyze('take2', take2, 'founder'),
        analyze('take2', take2, 'founder'),
        analyze('screen', screenDemo, 'screen'),
      ]);
      expect(runs, unorderedEquals(['take2.mp4', 'screen_demo.mp4']));
      final prior = service.buildRoughEditPlan(
        projectId: _project,
        itemId: _item,
        requiredShotRoles: roles,
      );
      final replacement = await take2.copy('${project.path}/replacement.mp4');
      final corrected = await service.acceptReplacementShot(
        projectId: _project,
        itemId: _item,
        assetId: 'close-up',
        path: replacement.path,
        shotRole: 'reaction',
        rightsStatus: _owned,
      );
      expect(corrected.planVersion, prior.planVersion + 1);
      expect(corrected.missingInputRequests, isEmpty);
      expect(
        corrected.decisions.take(2).map((decision) => decision.toJson()),
        prior.decisions.map((decision) => decision.toJson()),
      );
      final second = await screenDemo.copy(replacement.path);
      await analyze('close-up', second, 'reaction');
      await analyze('screen', screenDemo, 'screen');
      final updated = service.loadPlan(projectId: _project, itemId: _item)!;
      expect(updated.planVersion, corrected.planVersion + 1);
      expect(
        updated.decisions.last.sourceVersion,
        isNot(corrected.decisions.last.sourceVersion),
      );
      expect(updated.decisions[1].toJson(), corrected.decisions[1].toJson());
      expect(
        runs,
        unorderedEquals([
          'take2.mp4',
          'screen_demo.mp4',
          'replacement.mp4',
          'replacement.mp4',
        ]),
      );
      service = FootageAnalysisService(
        projectsRoot: root,
        runner: (_, _, _) =>
            throw StateError('Restart should reuse cached analysis.'),
      );
      expect(
        service.loadPlan(projectId: _project, itemId: _item)!.toJson(),
        updated.toJson(),
      );
      expect(
        (await analyze('screen', screenDemo, 'screen')).sourceVersion,
        updated.decisions[1].sourceVersion,
      );
    },
  );

  test('unknown and competitor material cannot become a select', () async {
    final unknown = service.assessVisualRights(
      sourceLink: 'https://example.test/search',
      sceneSupported: 'reaction',
      suggestedUse: 'B-roll',
      license: 'search snippet says CC',
      documentedStatus: RightsStatus.ccLicensed,
    );
    final competitor = service.assessVisualRights(
      sourceLink: 'https://example.test/competitor',
      sceneSupported: 'reaction',
      suggestedUse: 'B-roll',
      competitorClip: true,
      documentedStatus: RightsStatus.publicDomain,
      primaryRightsEvidence: 'Unverified source claim',
    );
    expect(unknown.status, RightsStatus.unknownReviewRequired);
    expect(competitor.status, RightsStatus.restrictedDoNotCopy);
    expect(competitor.suggestedUse, contains('Do not copy'));
    await analyze('unknown', take2, 'reaction', rights: unknown.status);
    final plan = service.buildRoughEditPlan(
      projectId: _project,
      itemId: _item,
      requiredShotRoles: ['reaction'],
    );
    expect(plan.decisions, isEmpty);
    expect(plan.missingInputRequests.single, contains('rights-cleared'));
  });

  test('rejects foreign media, transcripts and local playlist indirection', () async {
    final other = await take2.copy('${foreign.path}/foreign.mp4');
    final foreignCaptions = await captions.copy('${foreign.path}/foreign.srt');
    await expectLater(
      analyze('foreign', other, 'founder'),
      throwsArgumentError,
    );
    await expectLater(
      analyze('foreign-caption', take2, 'founder', transcript: foreignCaptions),
      throwsArgumentError,
    );
    if (!Platform.isWindows) {
      final link = await Link('${project.path}/linked.mp4').create(other.path);
      await expectLater(
        analyze('linked', File(link.path), 'founder'),
        throwsArgumentError,
      );
    }
    final playlist = await File('${project.path}/redirect.m3u8').writeAsString(
      '#EXTM3U\n#EXT-X-TARGETDURATION:10\n#EXTINF:10,\n${other.path}\n#EXT-X-ENDLIST\n',
    );
    await expectLater(
      analyze('playlist', playlist, 'founder'),
      throwsStateError,
    );
    expect(
      service.inventory(projectId: _project, itemId: _item).assets,
      isEmpty,
    );
  });

  test(
    'stops independently, can retry, and removes only the requested scope',
    () async {
      final firstStarted = Completer<void>();
      final firstWork = Completer<Map<String, dynamic>>();
      var calls = 0;
      service = FootageAnalysisService(
        projectsRoot: root,
        runner: (media, srt, token) {
          if (++calls == 1) {
            firstStarted.complete();
            return firstWork.future;
          }
          return _runCli(media, srt, token);
        },
      );
      final token = CancelToken();
      final first = expectLater(
        analyze('take2', take2, 'founder', token: token),
        throwsA(isA<FootageAnalysisStopped>()),
      );
      await firstStarted.future;
      token.cancel();
      await first;
      expect(
        service.inventory(projectId: _project, itemId: _item).assets,
        isEmpty,
      );
      final retry = await analyze('take2', take2, 'founder');
      firstWork.completeError(StateError('Stopped worker exited.'));
      final another = await analyze(
        'screen',
        screenDemo,
        'screen',
        item: 'another',
      );
      final plan = service.buildRoughEditPlan(
        projectId: _project,
        itemId: _item,
        requiredShotRoles: ['founder'],
      );
      expect(plan.decisions.single.sourceAssetId, retry.assetId);
      service.removeItemScope(projectId: _project, itemId: _item);
      expect(service.loadPlan(projectId: _project, itemId: _item), isNull);
      expect(
        service
            .inventory(projectId: _project, itemId: 'another')
            .assets
            .single
            .assetId,
        another.assetId,
      );
      service.removeProjectScope(_project);
      expect(
        service.inventory(projectId: _project, itemId: 'another').assets,
        isEmpty,
      );
      expect(take2.existsSync(), isTrue);
    },
  );

  test(
    'validates empty/invalid plans, gaps, overlaps, bounds and rate conversion',
    () async {
      final empty = service.buildRoughEditPlan(
        projectId: _project,
        itemId: _item,
        requiredShotRoles: [],
        timebase: const Timebase(30, 0),
      );
      expect(empty.validationErrors.single, contains('positive rational'));
      expect(empty.decisions, isEmpty);
      final asset = await analyze('take2', take2, 'founder');
      final plan = service.buildRoughEditPlan(
        projectId: _project,
        itemId: _item,
        requiredShotRoles: ['founder'],
        timebase: const Timebase(24, 1),
      );
      expect(plan.validationErrors, isEmpty);
      expect(
        plan.qualityFlags,
        contains(contains('frame-rate conversion to 24/1')),
      );
      EditDecision at(double start, double end) => EditDecision(
        projectId: _project,
        itemId: _item,
        sourceAssetId: asset.assetId,
        sourceVersion: asset.sourceVersion,
        sourceInSec: 0,
        sourceOutSec: end - start,
        timelineInSec: start,
        timelineOutSec: end,
        shotRole: 'founder',
        confidence: 0.65,
        evidenceRef: asset.evidenceRef,
        rightsStatus: _owned,
      );
      final errors = service.validateDecisions(
        service.inventory(projectId: _project, itemId: _item),
        const Timebase(30, 1),
        [at(1, 12), at(11, 12.01)],
      );
      expect(
        errors,
        containsAll([
          contains('gap'),
          contains('overlap'),
          contains('source bounds'),
          contains('timebase'),
        ]),
      );
    },
  );
}
