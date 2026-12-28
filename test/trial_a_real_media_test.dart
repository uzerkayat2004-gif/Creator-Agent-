import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/platform/runtime_paths.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';

class _TrialToolkit extends CreatorToolkit {
  _TrialToolkit(String root)
    : super(
        dataDir: root,
        scriptOverride: '${Directory.current.path}/toolkit/creator_toolkit.py',
      );

  final secondRender = Completer<void>();

  @override
  String? locatePython() =>
      Platform.environment['TRIAL_PYTHON'] ??
      (File('/usr/bin/python3').existsSync()
          ? '/usr/bin/python3'
          : super.locatePython());

  @override
  Future<Data> invoke(
    String tool,
    Data args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) {
    final result = super.invoke(
      tool,
      args,
      projectId: projectId,
      timeout: timeout,
    );
    if (tool == 'assemble_timeline' &&
        !secondRender.isCompleted &&
        (args['scenes'] as List).any(
          (scene) => (scene['path'] as String)
              .split(Platform.pathSeparator)
              .contains('short-b'),
        )) {
      secondRender.complete();
    }
    return result;
  }
}

Future<String> _command(String name, List<String> args) async {
  final result = await Process.run(name, args);
  expect(result.exitCode, 0, reason: '$name: ${result.stderr}');
  return result.stdout.toString();
}

Future<Map<String, dynamic>> _mediaExecutables(_TrialToolkit toolkit) async {
  final result = await Process.run(
    toolkit.locatePython()!,
    [
      '-B',
      '-X',
      'utf8',
      '-c',
      'import json, sys; from pathlib import Path; '
          'sys.path.insert(0, str(Path(sys.argv[1]).parent)); '
          'from creator_toolkit import find_bin; '
          'print(json.dumps({name: find_bin(name) for name in ("ffmpeg", "ffprobe")}))',
      toolkit.locateScript()!,
    ],
    environment: {...Platform.environment, ...RuntimePaths.engineEnvironment()},
  );
  expect(result.exitCode, 0, reason: 'Media tool lookup: ${result.stderr}');
  return jsonDecode(result.stdout as String) as Map<String, dynamic>;
}

const _script = [
  'Roman roads did not have flat surfaces. Builders raised the middle so rainwater could run toward either edge.',
  'Layers of stone gave the road a firm base. The slope moved water away rather than letting it pool on the surface.',
  'Side ditches carried runoff away from the road. Keeping water moving helped protect both the surface and the layers beneath it.',
];

String _srtTime(int seconds) =>
    '00:00:${seconds.toString().padLeft(2, '0')},000';

void main() {
  test('Trial A: real narrated cuts and an isolated two-second map revision', () async {
    final root = (Directory(
      'build',
    )..createSync()).createTempSync('trial-a-').absolute;
    addTearDown(() => root.deleteSync(recursive: true));
    final toolkit = _TrialToolkit(root.path);
    final executables = await _mediaExecutables(toolkit);
    final ffmpeg = executables['ffmpeg'] as String?;
    final ffprobe = executables['ffprobe'] as String?;
    if (ffmpeg == null || ffprobe == null) {
      final missing = [
        if (ffmpeg == null) 'ffmpeg',
        if (ffprobe == null) 'ffprobe',
      ];
      markTestSkipped(
        'Trial A requires ${missing.join(' and ')}. Install the bundled runtime, '
        'set CREATOR_AGENT_FFMPEG/CREATOR_AGENT_FFPROBE, or add the tools to PATH.',
      );
      return;
    }
    Future<void> ffmpegCommand(List<String> args) async =>
        _command(ffmpeg, ['-y', '-hide_banner', '-loglevel', 'error', ...args]);
    final ws = Workspace.disk(root.path);
    final ctrl = AgentController(
      workspace: ws,
      dataDir: root.path,
      toolkit: toolkit,
      autoStart: false,
    );
    addTearDown(() {
      ctrl.dispose();
      ws.dispose();
    });
    final evidenceDir = Platform.environment['WORKSPACE_EVIDENCE_DIR']?.trim();
    final evidenceRoot = evidenceDir == null || evidenceDir.isEmpty
        ? '${root.path}/evidence'
        : evidenceDir;
    final evidence = Directory('$evidenceRoot/trial_a')
      ..createSync(recursive: true);
    final p = ws.create('History Shorts', 'Private history cuts', 0);
    final pid = p['id'] as String;
    final outputRoot = toolkit.workspaceOutputDir(pid).path;
    String path(ContentItem item, String relative) =>
        ws.resolveItemOutputFile(outputRoot, item.id, relative).path;
    const labels = [
      'Roman Road Map',
      'Raised road center',
      'Roadside drainage',
    ];
    const backgrounds = ['0x203e55', '0x553428', '0x184435'];
    const labelFont = 'assets/fonts/Inter.ttf';
    expect(File(labelFont).existsSync(), isTrue);
    Future<ContentItem> create(
      String title,
      String folder, {
      bool alternate = false,
    }) async {
      final item = ws.createContentItem(
        workspaceId: pid,
        title: title,
        format: 'Short',
        targetDurationSec: 30,
      );
      return ws.updateContentItem(
        item.copyWith(
          sourceRefs: [
            {
              'title': 'Synthetic owner-reviewed trial notes',
              'status': 'verified',
              'reviewedByOwner': true,
            },
          ],
          shots: [
            for (final (i, label) in labels.indexed)
              {
                'visual': alternate ? 'Short B - $label' : label,
                'assetPath': path(
                  item,
                  '$folder/${i == 0 ? 'opening' : 'scene-$i'}.mp4',
                ),
                'provenance': 'Synthetic creator-owned trial footage',
                'durationSec': 10,
                'narration': _script[i],
                'rightsApproved': true,
              },
          ],
        ),
      );
    }

    final a = await create('Roman roads and rainwater', 'short-a');
    final b = await create(
      'A second Short in the same workspace',
      'short-b',
      alternate: true,
    );
    final audioMode = <String>[];
    Future<String> probeDuration(String file) => _command(ffprobe, [
      '-v',
      'error',
      '-show_entries',
      'format=duration',
      '-of',
      'csv=p=0',
      file,
    ]);

    Future<void> visuals(ContentItem item) async {
      for (final (i, shot) in item.shots.indexed) {
        final destination = File(shot['assetPath'] as String)
          ..parent.createSync(recursive: true);
        await ffmpegCommand([
          '-f',
          'lavfi',
          '-i',
          'color=c=${backgrounds[i]}:s=540x960:r=15',
          '-vf',
          'drawgrid=w=90:h=90:t=2:c=white@0.13,'
              'drawbox=x=235:y=260:w=70:h=410:c=tan:t=fill,'
              'drawbox=x=260:y=260:w=20:h=410:c=white@0.6:t=fill,'
              'drawtext=fontfile=$labelFont:text=${shot['visual']}:fontcolor=white:fontsize=32:x=(w-tw)/2:y=130',
          '-t',
          '10',
          '-an',
          '-threads',
          '2',
          '-preset',
          'ultrafast',
          destination.path,
        ]);
      }
    }

    Future<({String audio, String captions})> narration(
      ContentItem item,
      String version,
      int first,
    ) async {
      final audio = File(path(item, '$version/narration.wav'))
        ..parent.createSync(recursive: true);
      final captions = File(path(item, '$version/captions.srt'));
      final cues = <String>[], segments = <String>[];
      var start = 0;
      for (final (i, line) in _script.indexed) {
        final length = i == 0 ? first : 10;
        final raw = path(item, '$version/raw-$i.wav');
        final part = path(item, '$version/part-$i.wav');
        final generated = await Process.run(ffmpeg, [
          '-y',
          '-v',
          'error',
          '-f',
          'lavfi',
          '-i',
          'flite=text=$line:voice=slt',
          '-ar',
          '24000',
          raw,
        ]);
        var speech=generated.exitCode == 0;
        if(!speech && Platform.isWindows){
          final voice=await Process.start('powershell.exe',['-NoProfile','-NonInteractive','-Command',r'''
            $ErrorActionPreference='Stop'
            Add-Type -AssemblyName System.Speech
            $voice=New-Object System.Speech.Synthesis.SpeechSynthesizer
            try {
              $voice.SetOutputToWaveFile($env:CA_TEST_WAV)
              $voice.Speak($env:CA_TEST_LINE)
            } finally { $voice.Dispose() }
          '''],environment:{'CA_TEST_WAV':File(raw).absolute.path,'CA_TEST_LINE':line});
          unawaited(voice.stderr.drain<void>());
          unawaited(voice.stdout.drain<void>());
          speech=await voice.exitCode.timeout(const Duration(seconds:25),onTimeout:(){voice.kill();return -1;})==0;
        }
        if (speech) {
          audioMode.add(generated.exitCode==0?'flite':'Windows offline speech');
          final spoken = double.parse((await probeDuration(raw)).trim());
          expect(spoken, greaterThan(1));
          final speed = (spoken / (length - .3)).clamp(1, 2);
          await ffmpegCommand([
            '-i',
            raw,
            '-af',
            'atempo=$speed,apad',
            '-t',
            '$length',
            part,
          ]);
        } else {
          audioMode.add('tone fallback');
          await ffmpegCommand([
            '-f',
            'lavfi',
            '-i',
            'sine=frequency=380:sample_rate=24000',
            '-t',
            '$length',
            part,
          ]);
        }
        segments.add(part);
        final words = line.split(' ');
        final middle = start + length ~/ 2;
        for (final (from, to, text) in [
          (start, middle, words.take(words.length ~/ 2).join(' ')),
          (middle, start + length, words.skip(words.length ~/ 2).join(' ')),
        ]) {
          cues.add(
            '${cues.length + 1}\n${_srtTime(from)} --> ${_srtTime(to)}\n$text',
          );
        }
        start += length;
      }
      final concat = File(path(item, '$version/segments.txt'))
        ..writeAsStringSync(
          segments.map((p) => "file '${p.replaceAll('\\', '/')}'").join('\n'),
        );
      await ffmpegCommand([
        '-f',
        'concat',
        '-safe',
        '0',
        '-i',
        concat.path,
        '-c',
        'copy',
        audio.path,
      ]);
      captions.writeAsStringSync('${cues.join('\n\n')}\n');
      return (audio: audio.path, captions: captions.path);
    }

    await visuals(a);
    await visuals(b);
    final audioA1 = await narration(a, 'input-v1', 10);
    final audioA2 = await narration(a, 'input-v2', 8);
    final audioB = await narration(b, 'input-v1', 10);
    Future<Data> run(
      ContentItem item,
      String key,
      String objective,
      ({String audio, String captions}) input,
    ) => ctrl.runProjectGoal(
      project: p,
      objective: objective,
      itemId: item.id,
      requestKey: key,
      preparedNarration: input,
    );
    final first = await run(
      a,
      'a1',
      'Roman roads: rainwater drainage',
      audioA1,
    );
    expect(first['status'], 'awaiting_review', reason: '${first['reason']}');
    final original = File((first['files'] as List).first as String);
    final version = ws.mediaVersion([original.path]);
    final other = run(
      b,
      'b1',
      'A separately scoped drainage explainer',
      audioB,
    );
    await toolkit.secondRender.future.timeout(const Duration(seconds: 30));
    expect(
      ws.goals.singleWhere((job) => job['itemId'] == b.id)['status'],
      'running',
    );
    final current = ws.contentItem(a.id)!;
    ws.updateContentItem(
      current.copyWith(
        shots: [
          {...current.shots.first, 'durationSec': 8},
          ...current.shots.skip(1),
        ],
      ),
    );
    final (revised, second) = await (
      run(a, 'a2', 'Trim the first map by two seconds', audioA2),
      other,
    ).wait;
    for (final result in [revised, second]) {
      expect(
        result['status'],
        'awaiting_review',
        reason: '${result['reason']}',
      );
    }
    expect(revised['baseVersion'], first['revisionId']);
    expect(ws.mediaVersion([original.path]), version);
    for (final result in [first, revised, second]) {
      expect(result['helperTurns'], 0);
      expect((result['tools'] as List).map((r) => r['tool']), [
        'ca_assemble_timeline',
        'ca_generate_cover',
        'ca_generate_cover',
      ]);
      expect(
        (result['files'] as List).every(
          (file) => WorkspaceContractCompat.isCanonicalItemPath(
            outputRoot,
            result['itemId'] as String,
            file as String,
          ),
        ),
        isTrue,
      );
    }
    expect(ws.rows('accounts'), isEmpty);
    Future<double> export(Data result, String suffix) async {
      final files = (result['files'] as List).cast<String>();
      final video = File(files[0])
          .copySync('${evidence.path}/roman_roads_$suffix.mp4');
      File(files[3]).copySync('${evidence.path}/captions_$suffix.srt');
      final probe = await _command(ffprobe, [
        '-v',
        'error',
        '-show_streams',
        '-show_format',
        '-of',
        'json',
        video.path,
      ]);
      File('${evidence.path}/ffprobe_$suffix.json').writeAsStringSync(probe);
      final report = jsonDecode(probe) as Data;
      final streams = (report['streams'] as List).cast<Data>();
      final image = streams.singleWhere((s) => s['codec_type'] == 'video');
      expect([image['width'], image['height']], [1080, 1920]);
      expect(streams.any((s) => s['codec_type'] == 'audio'), isTrue);
      final duration = double.parse(report['format']['duration'] as String);
      stdout.writeln(
        '$suffix: ${image['width']}x${image['height']}, audio=${streams.singleWhere((s) => s['codec_type'] == 'audio')['codec_name']}, duration=${duration.toStringAsFixed(6)}s',
      );
      return duration;
    }

    final duration1 = await export(first, 'v1');
    final duration2 = await export(revised, 'v2');
    expect(duration1, inInclusiveRange(28, 32));
    expect(duration1 - duration2, closeTo(2, .1));
    expect(
      File('${evidence.path}/captions_v1.srt').readAsStringSync(),
      contains('00:00:10,000 -->'),
    );
    expect(
      File('${evidence.path}/captions_v2.srt').readAsStringSync(),
      contains('00:00:08,000 -->'),
    );
    File((first['files'] as List)[1] as String)
        .copySync('${evidence.path}/cover.png');
    for (final (version, at, label) in [
      ('v1', '1', 'start'),
      ('v1', '4', 'map'),
      ('v1', '15', 'mid'),
      ('v1', '28', 'end'),
      ('v2', '4', 'map'),
    ]) {
      final dest = '${evidence.path}/frame_${version}_$label.png';
      await ffmpegCommand([
        '-ss',
        at,
        '-i',
        '${evidence.path}/roman_roads_$version.mp4',
        '-frames:v',
        '1',
        '-threads',
        '1',
        dest,
      ]);
      expect(File(dest).lengthSync(), greaterThan(1000));
    }
    expect(audioMode, hasLength(9));
    File('${evidence.path}/narration_mode.txt')
        .writeAsStringSync('${audioMode.join(', ')}\n');
    stdout.writeln(
      'Narration: ${audioMode.toSet().join(', ')}; A v1, A v2 and B isolated; no helper turns or social logins.',
    );
  }, timeout: const Timeout(Duration(minutes: 5)));
}
