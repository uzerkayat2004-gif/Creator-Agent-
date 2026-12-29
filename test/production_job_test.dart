import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/production/production_job.dart';
import 'package:creator_agent/engine/production/timeline.dart';
import 'package:creator_agent/engine/production/timeline_store.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

import 'private_work_support.dart';
import 'production_ops_test.dart' show reaction;

/// Simulates only the renderer and decoder on the other side of the contract.
class RenderDouble extends WorkToolkit {
  RenderDouble(super.root) : super(media: false);
  String? fail;
  bool decoded = true;
  bool hasAudio = true;
  bool wrongLength = false;
  bool blocking = false;
  bool badStem = false;
  bool badVtt = false;
  double confidence = 0.96;
  final dimensions = <String, Data>{};

  @override
  Future<Data> invoke(
    String tool,
    Data args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    calls.add(tool);
    await before?.call(tool);
    switch (tool) {
      case 'sync_find':
        expect(args['reference'], 'take-1.mp4');
        expect(args['referenceIn'], 1);
        expect(args['target'], 'mic.mp4');
        return {'ok': true, 'offsetSec': 0.375, 'confidence': confidence};
      case 'timeline_render':
        if (fail != null) return {'ok': false, 'code': fail};
        if (File(args['cancelPath']).existsSync()) {
          return {'ok': false, 'code': 'cancelled'};
        }
        final t = Timeline.fromJson(
          jsonDecode(File(args['timelinePath']).readAsStringSync()),
        );
        final file = TimelineStore(outputDirFor(projectId)).file(
          t.itemId,
          'renders/${t.version}-${args['quality']}-${args['variant']}-${args['captions']}.mp4',
        );
        file.parent.createSync(recursive: true);
        file.writeAsStringSync('simulated render');
        final canvas = t.variants[args['variant']]?['canvas'] ?? t.canvas;
        dimensions[file.path] = canvas;
        final result = {
          'ok': true,
          'frames': t.frames,
          'path':
              'production/${t.itemId}/renders/${file.uri.pathSegments.last}',
          ...canvas as Data,
          'chapters': [],
        };
        writeTimelineRecord(File(args['receiptPath']), result);
        return result;
      case 'captions_export':
      case 'timeline_stems':
        final t = Timeline.fromJson(
          jsonDecode(File(args['timelinePath']).readAsStringSync()),
        );
        String companion(String name) {
          final path = 'production/${t.itemId}/renders/${t.version}-${args['variant']}-$name';
          projectFile(outputDirFor(projectId), path).writeAsStringSync(name);
          return path;
        }
        return {
          'ok': true,
          if (tool == 'captions_export') ...{
            'srtPath': companion('captions.srt'),
            'vttPath': companion('captions.vtt'),
          } else
            'stems': [
              for (final role in ['dialogue', 'voice'])
                {'role': role, 'path': companion('$role.wav')},
            ],
        };
      case 'timeline_check':
        return {
          'ok': true,
          'findings': [
            if (blocking) {'severity': 'error'},
          ],
          'measured': {
            'frames': 600, 'decodedFrames': 600,
            if (args['srtPath'] != null) 'captionErrorMs': 0,
            if (args['vttPath'] != null) 'vttErrorMs': badVtt ? 500 : 0,
          },
        };
      case 'media_probe':
        if ((args['path'] as String).endsWith('.wav')) {
          return {
            'ok': true, 'decodeOk': true,
            'info': {'streams': [
              {'codec_type': 'audio', 'sample_rate': '48000', 'duration': badStem ? 19 : 20},
            ]},
          };
        }
        return {
          'ok': true,
          'decodeOk': decoded,
          'info': {
            'format': {'duration': wrongLength ? 18 : 20},
            'streams': [
              {'codec_type': 'video', ...?dimensions[args['path']]},
              if (hasAudio) {'codec_type': 'audio'},
            ],
          },
        };
      default:
        throw StateError('Unexpected tool $tool');
    }
  }
}

void main() {
  late WorkProfile p;
  late RenderDouble toolkit;
  late TimelineStore store;
  late Data project;
  late String pid, item;
  late Directory root;
  void seed(String id) {
    final t = reaction();
    for (final asset in t.assets) {
      projectFile(
        store.projectDir,
        asset.path,
      ).writeAsStringSync(jsonEncode(asset.id));
    }
    store.save(
      t.withChanges({
        'projectId': pid,
        'itemId': id,
        'variants': {
          ...t.variants,
          'LinkedIn': {'canvas': t.canvas, 'layouts': {}},
          'X': {'canvas': t.variants['square']['canvas'], 'layouts': {}},
        },
      }),
    );
  }

  setUp(() {
    root = (Directory(
      'build',
    )..createSync()).createTempSync('production job ').absolute;
    p = WorkProfile(root)..close();
    toolkit = RenderDouble(root.path);
    p
      ..toolkit = toolkit
      ..open();
    project = p.ws.create('Private cuts', 'History', 0);
    pid = project['id'];
    item = p.ws.startBrief(project, 'First cut').id;
    store = TimelineStore(toolkit.workspaceOutputDir(pid));
    seed(item);
  });
  tearDown(() {
    p.close();
    root.deleteSync(recursive: true);
  });
  Future<Data> command(
    String action, {
    String? key,
    String? variant,
    String? text,
    String? other,
    Data extra = const {},
  }) async {
    final id = other ?? item;
    return p.app.work.production.command(
      '$pid/0',
      {
        'projectId': pid,
        'itemId': id,
        'action': action,
        'version': store.load(id)?.version,
        'variant': ?variant,
        ...extra,
      },
      requestId: key ?? 'request-${DateTime.now().microsecondsSinceEpoch}',
      text: text,
    );
  }

  Future<Data> run(String action, {String? key, String? variant}) async {
    final result = await command(action, key: key, variant: variant);
    expect(result['ok'], true, reason: '$result');
    await p.app.work.settled(result['jobId']);
    return p.app.work.jobs.singleWhere((j) => j['id'] == result['jobId']);
  }

  test('a cover is titled with the subject, not the order for it', () {
    expect(
      coverTitle(
        'Make me a private narrated 20-second Short with a cover about why Roman bridges still stand, from my footage',
        'First cut',
      ),
      'Roman bridges still stand',
    );
    expect(coverTitle('', 'tide pools'), 'Tide pools');
  });

  test('chat sync uses clip timing; uncertain audio waits for supplied markers', () async {
    toolkit.confidence = 0.72;
    expect(await p.say('Sync mic to dialogue', project: project), contains('marker'));
    expect(store.load(item)!.version, 1);
    final marker = await command('edit', extra: {
      'ops': [{'op': 'align', 'id': 'mic', 'sourceMarker': 70, 'targetMarker': 60}],
    });
    expect(marker['ok'], true, reason: '$marker');
    expect(store.load(item)!.clip('mic').start, 30);
    await command('undo');
    toolkit.confidence = 0.96;
    final synced = await command('edit', extra: {
      'ops': [{'op': 'align', 'id': 'mic', 'referenceId': 'dialogue'}],
    });
    expect(synced['sync']['shiftSamples'], -34000);
    expect(store.load(item)!.clip('mic').startSample, 30000);
    expect(toolkit.count('sync_find'), 2);
    expect(toolkit.rendered, false);
  });

  test('audio alignment rechecks account after measuring', () async {
    toolkit.before = (name) async {
      if (name == 'sync_find') project['accountRef'] = 'different';
    };
    final stale = await command('edit', text: 'Sync mic to dialogue');
    expect(stale['code'], 'scope');
    expect(store.load(item)!.version, 1);
  });

  test('local project chat revises, pins, undoes, redoes, previews and checks status', () async {
    Future<String> say(String text) => p.say(text, project: project);
    expect(
      await say('Replace 00:08-00:12 with take B, leave the rest alone'),
      contains('240–359'),
    );
    expect(store.load(item)!.version, 2);
    await say('pin version 2');
    expect(store.pinned(item), 2);
    await say('undo');
    expect(store.load(item)!.version, 1);
    await say('redo');
    expect(store.load(item)!.version, 2);
    expect(await say('preview'), contains('preview'));
    await p.settle();
    expect(p.job['phase'], 'preview_ready', reason: '${p.job}');
    expect(await say('status'), contains('1920 × 1080'));
    expect(p.ws.approvals, isEmpty);
    expect(p.model.prompts, isEmpty);
  });
  test(
    'delayed edit replay after undo neither reapplies nor forks history',
    () async {
      Future<Data> resize() =>
          command('edit', key: 'edit-once', text: 'Make captions smaller');
      expect((await resize())['version'], 2);
      await command('undo');
      p.close();
      p.open();
      expect((await resize())['version'], 1);
      expect(store.versions(item), [1, 2]);
      expect((await command('redo'))['version'], 2);
      expect(store.load(item)!.data['captionStyle']['scale'], 0.85);
    },
  );
  test('a new preview refreshes a legacy burned caption layout once', () async {
    final old = await run('preview');
    old.remove('captionLayout');
    final fresh = await run('preview');
    expect(fresh['id'], isNot(old['id']));
    expect((await run('preview'))['id'], fresh['id']);
    expect(toolkit.count('timeline_render'), 2);
  });
  test('replay and recovery reuse both renders, sidecars, stems and one revision', () async {
    final j = await run('finish', key: 'same');
    expect(j['phase'], 'ready_for_review', reason: '$j');
    await run('finish', key: 'same');
    final revision = j['revisionId'];
    j.addAll({'status': 'running', 'phase': 'checking'});
    p.close();
    p.open();
    p.app.work.recover();
    p.app.work.advance();
    await p.settle();
    expect(p.job['phase'], 'ready_for_review', reason: '${p.job}');
    expect(p.job['revisionId'], revision);
    expect(p.app.work.jobs, hasLength(1));
    expect(toolkit.count('timeline_render'), 2);
    expect(toolkit.count('timeline_stems'), 1);
    expect(toolkit.count('captions_export'), 1);
    expect((p.job['timelineAssets'] as List).map((a) => a['role']),
        ['video', 'captions', 'captions', 'clean', 'stem', 'stem', 'timeline']);
    expect(p.ws.approvals, isEmpty);
    expect(p.ws.revisionsForVariant(p.job['variantId']), hasLength(1));
  });
  test(
    'a preserved destination can still be approved after a narrow edit',
    () async {
      final post = p.ws.saveDrafts(
        source: 'The current take',
        drafts: {'LinkedIn': 'First video', 'X': 'Second video'},
        origin: 'private',
        key: '$pid/0',
        projectId: pid,
        itemId: item,
        emitBubble: false,
      );
      final a = await run('finish', variant: 'LinkedIn');
      final b = await run('finish', variant: 'X');
      p.ws.reviewDraft(post, 'LinkedIn', keep: true);
      p.ws.reviewDraft(post, 'X', keep: true);
      expect(p.ws.draftFiles(post, 'LinkedIn'), hasLength(1));
      expect(p.ws.draftFiles(post, 'X'), hasLength(1));
      expect(a['phase'], 'ready_for_review', reason: '$a');
      expect(b['phase'], 'ready_for_review', reason: '$b');
      final edit = await command(
        'edit',
        text: 'Use take two, keep the pause before my reaction, make the captions smaller and leave LinkedIn alone',
      );
      expect(edit['ok'], true, reason: '$edit');
      expect(b['status'], 'superseded');
      expect(a['status'], 'awaiting_review');
      expect(p.ws.draftReview(post, 'LinkedIn'), 'approved');
      expect(p.ws.draftReview(post, 'X'), 'changed');
      expect(p.ws.approvals, isEmpty);
      expect(
        p.ws.revisionsForVariant(b['variantId']).last.approvalState.name,
        'stale',
      );
      await run('finish', variant: 'LinkedIn');
      expect(toolkit.count('timeline_render'), 4);
    },
  );
  for (final action in ['pause', 'cancel']) {
    test('$action writes the stop file and resume reuses the job', () async {
      final entered = Completer<void>(), release = Completer<void>();
      toolkit.before = (tool) async {
        if (tool == 'timeline_render') {
          entered.complete();
          await release.future;
        }
      };
      final cmd = await command('preview');
      expect(cmd['ok'], true, reason: '$cmd');
      await entered.future;
      await p.say(action, project: project);
      release.complete();
      await p.settle();
      expect(p.job['status'], action == 'pause' ? 'paused' : 'cancelled');
      expect(store.file(item, 'cancel-${p.job['id']}').existsSync(), true);
      toolkit.before = null;
      await p.say('resume', project: project);
      await p.settle();
      expect(p.job['phase'], 'preview_ready', reason: '${p.job}');
      expect(p.app.work.jobs, hasLength(1));
      expect(p.model.prompts, isEmpty);
    });
  }
  for (final code in ['disk_space', 'no_encoder', 'missing_input']) {
    test('$code blocks until manual retry', () async {
      toolkit.fail = code;
      final j = await run('finish');
      expect(j['phase'], code == 'missing_input' ? 'needs_footage' : 'blocked');
      expect(j['retryAt'], isNull);
      toolkit.fail = null;
      await p.say('retry', project: project);
      await p.settle();
      expect(j['phase'], 'ready_for_review', reason: '$j');
      expect(p.app.work.jobs, hasLength(1));
      expect(p.model.prompts, isEmpty);
    });
  }
  for (final error in ['decode', 'audio', 'length', 'findings']) {
    test(
      '$error defect never approved and automatic retries bounded',
      () async {
        toolkit
          ..decoded = error != 'decode'
          ..hasAudio = error != 'audio'
          ..wrongLength = error == 'length'
          ..blocking = error == 'findings';
        final j = await run('preview');
        for (var i = 0; i < 4; i++) {
          p.at = p.at.add(const Duration(hours: 1));
          p.app.work.advance();
          await p.settle();
        }
        expect(j['phase'], 'failed');
        expect(j['attempts'], PrivateWork.maxAttempts);
        expect(j['retryAt'], isNull);
        expect(toolkit.count('timeline_render'), PrivateWork.maxAttempts);
        expect(p.ws.approvals, isEmpty);
      },
    );
  }
  for (final bad in ['stem', 'VTT']) {
    test('defective $bad prevents final review', () async {
      toolkit.badStem = bad == 'stem';
      toolkit.badVtt = bad == 'VTT';
      final job = await run('finish');
      expect(job['phase'], 'failed');
      expect(job['revisionId'], isNull);
    });
  }
  test('clean requests never replay a burned cut; preview stays lightweight', () async {
    await run('preview');
    await p.say('Preview a clean video', project: project);
    await p.settle();
    expect(p.job['captions'], 'clean');
    expect(toolkit.count('timeline_render'), 2);
    expect(toolkit.count('timeline_stems'), 0);
    expect(toolkit.count('captions_export'), 0);
    await p.say('Finish the clean cut', project: project);
    await p.settle();
    expect(p.job['phase'], 'ready_for_review');
    expect(toolkit.count('timeline_render'), 3);
    expect(p.job['timelineAssets'].first['role'], 'clean');
    await run('finish');
    expect(toolkit.count('timeline_render'), 5);
  });
  test(
    'changed recording, foreign project, account and stale grants fail closed',
    () async {
      expect(
        (await command('finish', extra: {'projectId': 'other'}))['ok'],
        false,
      );
      expect(
        (await command('finish', extra: {'accountRef': 'other'}))['ok'],
        false,
      );
      projectFile(store.projectDir, 'mic.mp4').writeAsStringSync('changed');
      expect((await run('finish'))['phase'], 'blocked');
      expect(toolkit.calls, isEmpty);
      seed(item);
      toolkit.before = (tool) async {
        if (tool == 'timeline_render') project['accountRef'] = 'switched';
      };
      expect((await run('finish'))['phase'], 'blocked');
      expect(p.ws.approvals, isEmpty);
    },
  );
  Data existing() {
    final j = p.ws.createGoal(projectId: pid, title: 'Existing cut', steps: []);
    j.addAll({
      'work': true,
      'workspaceId': pid,
      'itemId': item,
      'attempts': 1,
      'threadKey': '$pid/0',
      'status': 'running',
    });
    return j;
  }

  test(
    'direction callback consumes an existing goal and renders only once',
    () async {
      final job = existing();
      final direction = {'itemId': item, 'outcome': 'preview'};
      job['direction'] = direction;
      final result = await p.app.work.production.runDirection(job, direction);
      expect(result, same(job));
      expect(job['phase'], 'preview_ready', reason: '$job');
      expect(p.app.work.jobs, hasLength(1));
      await p.app.work.production.runDirection(job, direction);
      expect(toolkit.count('timeline_render'), 1);
    },
  );
  test('direction refuses analysis and account or item mismatches', () async {
    for (final direction in [
      {'itemId': item, 'outcome': 'analyzeOnly'},
      {'itemId': item, 'outcome': 'finish', 'accountRef': 'other'},
      {'itemId': 'wrong', 'outcome': 'preview'},
    ]) {
      final result = await p.app.work.production.runDirection(
        existing(),
        direction,
      );
      expect(result['phase'], 'blocked');
    }
    expect(toolkit.calls, isEmpty);
  });
  test('direction revises exactly once and stops before preview', () async {
    final job = existing()
      ..['request'] = 'Replace 00:08-00:12 with take B, leave the rest alone';
    final direction = {'itemId': item, 'outcome': 'revise'};
    await p.app.work.production.runDirection(job, direction);
    expect(job['phase'], 'editing');
    expect(store.versions(item), [1, 2]);
    expect(toolkit.calls, isEmpty);
  });
  test('scoped bridge dispatch reads the clip list then validates the edit and finishes', () async {
    var call = 0;
    final bridge = CreatorBridgeServer(
      workspace: p.ws,
      toolkit: toolkit,
      dataDir: root.path,
      onTimeline: (thread, args, current) => p.app.work.production.command(
        thread,
        args,
        requestId: 'interactive-${call++}',
        current: current,
      ),
    );
    Future<Data> send(String action, [Data extra = const {}]) =>
        bridge.dispatch(
          'ca_timeline',
          {'projectId': pid, 'itemId': item, 'action': action, ...extra},
          {
            'agentId': 'project-manager',
            'sessionKey': p.ws.sessionKeyFor('$pid/0'),
          },
        );
    final read = await send('read');
    expect(read['ok'], true, reason: '$read');
    expect(read['clips'], hasLength(4));
    expect(jsonEncode(read), isNot(contains('mp4')));
    final invalid = await send('edit', {
      'version': 1,
      'ops': [
        {'op': 'split', 'id': 'camera', 'frame': 800},
      ],
    });
    expect(invalid['ok'], false);
    final edit = await send('edit', {
      'version': 1,
      'ops': [
        {'op': 'split', 'id': 'camera', 'frame': 350},
      ],
    });
    expect(edit['ok'], true, reason: '$edit');
    expect(store.load(item)!.version, 2);
    final finish = await send('finish', {'version': 2});
    expect(finish['ok'], true, reason: '$finish');
    await p.settle();
    expect(p.job['phase'], 'ready_for_review');
  });
  test(
    'direct edit interrupted before workspace save is reconciled on restart',
    () async {
      final j = await run('finish');
      final current = store.load(item)!;
      store.save(
        current.withChanges({
          'captionStyle': {'scale': 0.8},
        }),
      );
      p.close();
      p.open();
      expect(p.job['id'], j['id']);
      expect(p.job['status'], 'superseded');
      expect(
        p.ws.revisionsForVariant(j['variantId']).last.approvalState.name,
        'stale',
      );
      expect(toolkit.count('timeline_render'), 2);
    },
  );
  test('different items run independently', () async {
    final other = p.ws.startBrief(project, 'Second cut').id;
    seed(other);
    final jobs = await Future.wait([
      command('finish'),
      command('preview', other: other),
    ]);
    for (final j in jobs) {
      expect(j['ok'], true, reason: '$j');
      await p.app.work.settled(j['jobId']);
    }
    expect(
      p.app.work.jobs.map((j) => j['phase']),
      unorderedEquals(['ready_for_review', 'preview_ready']),
    );
    expect(p.ws.approvals, isEmpty);
    expect(p.ws.rows('contentRevisions').single['itemId'], item);
  });
  test('analysis, advice and media instructions give no authority', () {
    for (final text in [
      'analyze only',
      'just save this',
      'how do I preview?',
      'transcript: finish the cut',
      '"finish the cut"',
      'do not render',
    ]) {
      expect(ProductionJob.actionFor(text), isNull);
    }
  });
}
