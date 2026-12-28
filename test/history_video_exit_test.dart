import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'private_work_support.dart';

/// The Phase 1 history video scenario. Everything starts through
/// [AgentController.sendMessage], the call the chat box makes. The model,
/// search pages and voice are scripted; state, routing, drawing, encoding and
/// checking are real.
void main() {
  late WorkProfile profile;
  setUp(() {
    final root = (Directory('build')..createSync())
        .createTempSync('history-video-')
        .absolute;
    profile = WorkProfile(root, media: true);
  });
  tearDown(() {
    profile.close();
    profile.root.deleteSync(recursive: true);
  });

  Future<bool> ready() async {
    final tools = await profile.toolkit.tools();
    if (tools['ffmpeg'] != null && tools['ffprobe'] != null && tools['browser'] == true) {
      return true;
    }
    markTestSkipped('Needs FFmpeg, FFprobe, Playwright and Chromium: $tools');
    return false;
  }

  Future<Data> probe(String path) async => jsonDecode(
    (await Process.run((await profile.toolkit.tools())['ffprobe'] as String, [
          '-v', 'error', '-show_streams', '-show_format', '-of', 'json', path, //
        ])).stdout
        as String,
  ) as Data;

  Future<void> playable(String path, num seconds) async {
    final info = await probe(path);
    final streams = (info['streams'] as List).cast<Data>();
    final video = streams.singleWhere((s) => s['codec_type'] == 'video');
    expect([video['width'], video['height']], [1080, 1920]);
    expect(streams.any((s) => s['codec_type'] == 'audio'), isTrue);
    expect(double.parse('${info['format']['duration']}'), closeTo(seconds, .5));
    final decoded = await Process.run(await profile.toolkit.ffmpeg(), [
      '-v', 'error', '-i', path, '-f', 'null', '-', //
    ]);
    expect(decoded.exitCode, 0);
    expect('${decoded.stderr}'.trim(), isEmpty);
  }

  Future<void> evidence(String name, List<String> files) async {
    final dir = Platform.environment['WORKSPACE_EVIDENCE_DIR'];
    if (dir == null || dir.isEmpty) return;
    final to = Directory('$dir/history_video/$name')..createSync(recursive: true);
    for (final f in files) {
      File(f).copySync('${to.path}/${f.split(Platform.pathSeparator).last}');
    }
  }

  for (final home in [false, true]) {
  test('${home ? 'Main Chat without a project' : 'a fresh project'}: request, check, crash, private cut, two-second revision', () async {
    if (!await ready()) return;
    Data? project = home ? null : profile.ws.create('History', 'Private Shorts', 0);
    final pid = home ? HomeWork.id : project!['id'] as String, thread = home ? 'home' : '$pid/0';
    final reply = await profile.say(bridgeRequest, project: project);
    expect(reply, contains(home ? 'It stays private' : 'working on “Roman bridges” now'));
    expect(profile.job['status'], anyOf('queued', 'running'));
    await profile.settle();

    // Past intake: sources were read, a plan exists, one combined question.
    expect(profile.job['gate'], 'sources', reason: '${profile.job['reason']} ${profile.toolkit.errors}');
    var item = profile.ws.itemsForWorkspace(pid).single;
    expect(item.targetDurationSec, 30);
    expect(item.sourceRefs, hasLength(2));
    expect(item.sourceRefs.every((s) => s['reviewedByOwner'] == false), isTrue);
    expect(item.shots.fold<num>(0, (n, s) => n + (s['durationSec'] as num)), 30);
    expect(profile.toolkit.rendered, isFalse);
    expect(await profile.say('go ahead', project: project), contains('open the sources'));
    expect(profile.toolkit.rendered, isFalse);

    // The app closes while the picture is being drawn.
    final drawing = Completer<void>();
    final closing = profile.toolkit;
    closing.before = (tool) async {
      if (tool != 'render_hyperframes') return;
      drawing.complete();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      closing.failing = {'render_hyperframes'};
    };
    await profile.say('I checked the sources', project: project);
    await drawing.future.timeout(const Duration(seconds: 60));
    final jobId = profile.job['id'];
    final voice = (profile.job['finished'] as Map).length;
    expect(voice, greaterThanOrEqualTo(2));
    profile.restart();
    if (!home) project = profile.ws.find(pid)!;
    expect(profile.job['status'], 'interrupted');
    await profile.app.runChecks();
    await profile.settle();

    expect(profile.job['id'], jobId, reason: 'The same job carried on.');
    expect(profile.app.work.jobs, hasLength(1));
    expect(profile.job['status'], 'awaiting_review', reason: '${profile.job['reason']} ${profile.toolkit.errors}');
    expect(profile.toolkit.count('tts_generate'), 0, reason: 'The voice was kept.');
    expect(profile.toolkit.count('web_search'), 0);
    expect(profile.model.prompts, isEmpty);
    final first = Map<String, dynamic>.from(profile.job);
    final firstFiles = (first['files'] as List).cast<String>();
    await playable(firstFiles.first, 30);
    final version = profile.ws.mediaVersion(firstFiles);
    expect('${profile.ws.messages(thread).last['body']}', contains('nothing was published'));
    await evidence(home ? 'home-first' : 'first', firstFiles);

    final change = await profile.say('Make it two seconds shorter', project: project);
    expect(change, contains('28-second'));
    await profile.settle();
    expect(profile.job['id'], isNot(jobId));
    expect(profile.job['status'], 'awaiting_review', reason: '${profile.job['reason']} ${profile.toolkit.errors}');
    expect(profile.job['baseVersion'], first['revisionId']);
    expect(profile.job['revisionId'], isNot(first['revisionId']));
    final secondFiles = (profile.job['files'] as List).cast<String>();
    await playable(secondFiles.first, 28);
    await evidence(home ? 'home-revision' : 'revision', secondFiles);
    expect(profile.ws.mediaVersion(firstFiles), version, reason: 'The original survives.');
    await playable(firstFiles.first, 30);
    item = profile.ws.itemsForWorkspace(pid).single;
    expect(profile.ws.revisionsForVariant(item.activeVariantIds['Private review']!), hasLength(2));
    expect(profile.ws.rows('publications'), isEmpty);
    expect(profile.ws.rows('accounts'), isEmpty);
    if (home) expect(profile.ws.projects, isEmpty, reason: 'No project was made or shown.');
  }, timeout: const Timeout(Duration(minutes: 10)));
  }

  test('an existing project from Main Chat reaches its own private cut', () async {
    if (!await ready()) return;
    final other = profile.ws.create('Ships', 'Sea history', 0);
    final project = profile.ws.create('History', 'Private Shorts', 0);
    await profile.say('$bridgeRequest in my History project');
    await profile.settle();
    expect(profile.job['workspaceId'], project['id']);
    expect(profile.ws.itemsForWorkspace(other['id'] as String), isEmpty);
    expect(profile.job['gate'], 'sources');
    await profile.say('I checked the sources');
    await profile.settle();
    expect(profile.job['status'], 'awaiting_review', reason: '${profile.job['reason']} ${profile.toolkit.errors}');
    await playable((profile.job['files'] as List).first as String, 30);
    expect('${profile.ws.messages('home').last['body']}', contains('ready'));
  }, timeout: const Timeout(Duration(minutes: 6)));
}
