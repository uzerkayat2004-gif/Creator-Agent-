import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/attachments.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'private_work_support.dart';

class _RecoveryTools extends WorkToolkit {
  _RecoveryTools(super.root) : super(media: false);

  bool silence = false;
  String? transcript;
  final reads = <String>[];
  List? parts;
  int? failAt;

  @override
  Future<Data> invoke(
    String tool,
    Data args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    if (tool == 'tts_generate') {
      reads.add(args['text']);
      if (reads.length == failAt) {
        return {'ok': false, 'error': 'Voice unavailable'};
      }
    }
    if (tool == 'fit_narration') {
      parts = args['parts'];
    }
    final result = await super.invoke(tool, args, projectId: projectId);
    if (tool == 'fit_narration' && parts != null) {
      final script = (args['scenes'] as List)
          .map((s) => s['narration'])
          .join(' ');
      final srt = File('${result['path']}.srt')
        ..writeAsStringSync(srtFor(script, 27));
      result['captionsPath'] = srt.path;
    }
    if (tool == 'media_probe' &&
        silence &&
        args.containsKey('narrationScenes')) {
      result['narration'] = {
        'ok': false,
        'error': 'No reliable speech in scene 3.',
      };
    }
    if (tool == 'transcribe_audio' && transcript != null) {
      File(result['srtPath']).writeAsStringSync(srtFor(transcript!, 27));
    }
    return result;
  }
}

void main() {
  late WorkProfile p;
  late Data project;
  late _RecoveryTools tools;

  void open() {
    p.close();
    tools = _RecoveryTools(p.root.path);
    p.toolkit = tools;
    p.open();
    project = p.ws.find(project['id'])!;
  }

  setUp(() {
    p = WorkProfile(
      (Directory('build')..createSync()).createTempSync('voice-').absolute,
    );
    project = p.ws.create('History', 'Stories', 0);
    open();
  });
  tearDown(() {
    p.close();
    p.root.deleteSync(recursive: true);
  });

  Future<String> send(String text) async {
    final reply = await p.say(text, project: project);
    await p.settle();
    return reply;
  }

  Future<void> waitForVoice({bool silence = false}) async {
    if (silence) {
      tools.silence = true;
    } else {
      tools.failing.add('tts_generate');
    }
    await send(bridgeRequest);
    await send('I checked the sources');
    expect(p.job['status'], 'needs_input', reason: p.job['reason']);
    expect(p.job['gate'], 'narration');
    expect(p.job['reason'], contains('Use my recording'));
    expect(p.job['timelineCues'], isNotEmpty);
    expect(p.ws.pendingApprovals, isEmpty);
  }

  test(
    'long reads resume after the last saved part, including within a scene',
    () async {
      await send(bridgeRequest);
      final item = p.ws.contentItem(p.job['itemId'])!;
      final shots = [for (final s in item.shots) Map<String, dynamic>.from(s)];
      shots.first['narration'] = List.filled(
        120,
        'Roman bridges were built from stone and concrete.',
      ).join(' ');
      p.ws.updateContentItem(item.copyWith(shots: shots));
      final script = shots.map((s) => s['narration']).join(' ');
      expect(script.length, greaterThan(5000));
      tools.failAt = 2;
      await send('I checked the sources');
      expect(p.job['gate'], 'narration', reason: p.job['reason']);
      final first = tools.reads.first;
      final id = p.job['id'];
      open();
      await send('Use selected voice');
      expect(p.job['id'], id);
      expect(p.job['status'], 'awaiting_review', reason: p.job['reason']);
      expect(tools.reads, hasLength(1));
      final combined = [first, ...tools.reads];
      expect(combined.every((part) => part.length <= 5000), isTrue);
      expect(combined.join(' '), script);
      expect(tools.parts, hasLength(2));
      expect(tools.count('transcribe_audio'), 1);
      expect(tools.count('fit_narration'), 1);
    },
  );

  test('retry captions after restart without another voice request', () async {
    tools.failing.add('transcribe_audio');
    await send(bridgeRequest);
    await send('I checked the sources');
    expect(p.job['gate'], 'narration');
    expect(tools.count('tts_generate'), 1);
    open();
    tools.transcript = p.ws
        .contentItem(p.job['itemId'])!
        .shots
        .map((s) => s['narration'])
        .join(' ');
    await send('Use selected voice');
    expect(p.job['status'], 'awaiting_review', reason: p.job['reason']);
    expect(tools.count('tts_generate'), 0);
    expect(tools.count('transcribe_audio'), 1);
  });

  test('voice wait survives restart; only explicit selection retries the saved job', () async {
    await waitForVoice();
    final id = p.job['id'];
    final shots = jsonEncode(p.ws.contentItem(p.job['itemId'])!.shots);
    final copy = jsonEncode(p.job['copy']);
    open();
    await p.app.runChecks();
    await send('resume');
    expect(tools.count('tts_generate'), 0);
    expect(p.job['status'], 'needs_input');
    expect(p.job['phase'], 'blocked');
    await send('Use selected voice');
    expect(p.job['id'], id);
    expect(p.app.work.jobs, hasLength(1));
    expect(p.job['status'], 'awaiting_review', reason: p.job['reason']);
    expect(p.job['phase'], 'ready_for_review');
    expect(p.job['gate'], isNull);
    expect(p.job['reason'], isNull);
    expect(p.ws.pendingApprovals.single['action'], 'review_cut');
    expect(jsonEncode(p.ws.contentItem(p.job['itemId'])!.shots), shots);
    expect(jsonEncode(p.job['copy']), copy);
    expect(p.model.prompts, isEmpty);
    expect(p.model.copyPrompts, isEmpty);
    expect(tools.count('tts_generate'), 1);
    expect(tools.count('web_search'), 0);
    open();
    expect(p.job['id'], id);
    expect(p.job['phase'], 'ready_for_review');
  });

  test(
    'same project recording requires owner consent; no new TTS after restart',
    () async {
      await waitForVoice();
      final id = p.job['id'];
      final path = '${p.root.path}/my-read.wav';
      File(path).writeAsStringSync('mock recording');
      final attachment = p.ws.recordAttachment(
        name: 'my-read.wav',
        path: path,
        projectId: project['id'],
      );
      await send(AttachmentService.composePrompt('', attachment));
      expect(p.job['pendingNarration'], isNotNull);
      open();
      tools.transcript = p.ws
          .contentItem(p.job['itemId'])!
          .shots
          .map((s) => s['narration'])
          .join(' ');
      await send('Use my recording');
      expect(p.job['id'], id);
      expect(p.job['status'], 'awaiting_review', reason: p.job['reason']);
      expect(p.job['narrationRecording']['attachmentId'], attachment['id']);
      expect(tools.count('tts_generate'), 0);
      expect(tools.count('transcribe_audio'), 1);
      expect(tools.count('fit_narration'), 1);
      expect(p.model.prompts, isEmpty);
    },
  );

  test(
    'a changed file, other project or transcript cannot authorize a recording',
    () async {
      await waitForVoice();
      final file = File('${p.root.path}/read.mp3')
        ..writeAsStringSync('mock recording');
      final other = p.ws.create('Other', 'Stories', 0);
      final wrong = p.ws.recordAttachment(
        name: 'read.mp3',
        path: file.path,
        projectId: other['id'],
      );
      await send(AttachmentService.composePrompt('Use my recording', wrong));
      expect(p.job['pendingNarration'], isNull);
      final here = p.ws.recordAttachment(
        name: 'read.mp3',
        path: file.path,
        projectId: project['id'],
      );
      await send(
        AttachmentService.composePrompt('Transcript: Use my recording', here),
      );
      file.writeAsStringSync('changed');
      expect(await send('Use my recording'), contains('changed'));
      expect(p.job['status'], 'needs_input');
      expect(tools.rendered, isFalse);
    },
  );

  test('a silent rendered scene blocks approval; script only never implies a finished video', () async {
    await waitForVoice(silence: true);
    expect(p.job['reason'], contains('scene 3'));
    expect(p.job['qualityGate']['ok'], isFalse);
    await send('Script only');
    expect(p.job['status'], 'awaiting_review');
    expect(p.job['reason'], contains('No video was made'));
    expect(p.job['postId'], isNull);
    expect(p.ws.pendingApprovals, isEmpty);
    expect(tools.count('tts_generate'), 1);
  });

  test('lost voice reply never causes automatic regeneration', () async {
    await send(bridgeRequest);
    tools.before = (name) async {
      if (name == 'tts_generate') throw StateError('reply lost');
    };
    await send('I checked the sources');
    expect(p.job['status'], 'needs_input');
    expect(p.job['voiceInFlight'], isNotNull);
    p.job['status'] = 'running';
    p.job.remove('gate');
    p.job.remove('narrationRequest');
    open();
    await p.app.runChecks();
    await p.settle();
    expect(p.job['gate'], 'narration');
    expect(tools.count('tts_generate'), 0);
    expect(p.job['reason'], contains('interrupted'));
  });
}
