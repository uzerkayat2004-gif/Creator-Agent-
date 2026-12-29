import 'dart:io';

import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/capability_policy.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/ui/channel_panel.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'private_work_support.dart' show offlineSpeech;

class _Media extends CreatorBridgeServer {
  final Directory dir;
  _Media(Workspace ws, this.dir)
    : super(
        workspace: ws,
        dataDir: dir.path,
      );
  bool fail = false;
  bool returnPreviousNarration = false;
  bool includeCaptionsPath = false;
  var transcriptionCalls = 0;
  String? previousNarration;
  int renderAttempts = 0;
  @override
  Future<Data> dispatch(String tool, Data args, Data caller, {CapabilityGrant? grant}) async {
    if (tool == 'ca_render_hyperframes' || tool == 'ca_assemble_timeline') {
      renderAttempts++;
      if (fail) return {'ok': false};
    }
    if (tool == 'ca_tts_generate' && returnPreviousNarration) {
      return {'ok': true, 'path': previousNarration!};
    }
    if (tool == 'ca_media_search') {
      return {'ok': true, 'images': <Map<String, dynamic>>[]};
    }
    if (tool == 'ca_download_asset') return {'ok': false};
    if (tool == 'ca_transcribe_audio') {
      transcriptionCalls++;
      final file = File('${toolkit.outputDirFor(null).path}/test.srt')
        ..writeAsStringSync('1\n00:00:00,000 --> 00:00:04,000\nA road.\n');
      return {'ok': true, 'srtPath': file.path, 'path': file.path};
    }
    final ext = {
      'ca_render_hyperframes': 'mp4',
      'ca_assemble_timeline': 'mp4',
      'ca_generate_cover': 'png',
      'ca_tts_generate': 'mp3',
    }[tool]!;
    final name = args['palette'] ?? 'test';
    final file = File('${toolkit.outputDirFor(null).path}/$name.$ext');
    if (tool == 'ca_render_hyperframes' || tool == 'ca_assemble_timeline') {
      final media = await toolkit.invoke('media_check', const {});
      if (media['ok'] != true) {
        throw StateError('No working video encoder for the test cut.');
      }
      final speech = '${file.path}.wav';
      await offlineSpeech('A road through the hills.', speech, media['ffmpeg'] as String);
      final rendered = Process.runSync(media['ffmpeg'] as String, [
        '-v',
        'error',
        '-f',
        'lavfi',
        '-i',
        'color=c=black:s=1080x1920:r=1:d=45',
        '-i',
        speech,
        '-af',
        'apad',
        '-t',
        '45',
        '-c:v',
        media['videoEncoder'] as String,
        '-pix_fmt',
        'yuv420p',
        '-r',
        '1',
        '-c:a',
        'aac',
        '-b:a',
        '64k',
        '-y',
        file.path,
      ]);
      if (rendered.exitCode != 0) {
        throw StateError(
          'ffmpeg failed to create the test cut: ${rendered.stderr}',
        );
      }
    } else {
      file.writeAsStringSync('fixture');
    }
    if (tool == 'ca_tts_generate') previousNarration = file.path;
    final result = <String, dynamic>{
      'ok': true,
      'path': file.path,
      'hasAudio': true,
      'durationSec': 45,
      'width': 1080,
      'height': 1920,
      'hasCaptions': true,
    };
    if (tool == 'ca_tts_generate' && includeCaptionsPath) {
      final captions = File('${toolkit.outputDirFor(null).path}/test.srt')
        ..writeAsStringSync('1\n00:00:00,000 --> 00:00:04,000\nA road.\n');
      result['captionsPath'] = captions.path;
    }
    return result;
  }
}

void main() {
  late Workspace ws;
  late Database db;
  setUp(() {
    db = sqlite3.openInMemory();
    ws = Workspace(db);
  });
  tearDown(() => db.dispose());
  final today = DateTime(2026, 6, 12, 10);
  Data track(int days, {String account = 'Founder', String format = 'Short'}) =>
      ws.trackRelease(
        title: 'Story $days',
        channel: 'YouTube',
        account: account,
        format: format,
        published: today.subtract(Duration(days: days)),
        asOf: today,
      );
  void snapshot(Data r, int count, {int hours = 24}) => ws.observeRelease(
    r,
    observed: ws.publishedAt(r).add(Duration(hours: hours)),
    count: count,
    asOf: today,
  );
  test('Age, channel, format and account determine a baseline. Restores after save without duplicating totals.', () {
    for (final i in [2, 3, 4]) {
      snapshot(track(i), i * 10);
    }
    snapshot(track(5, account: 'Other'), 1000);
    snapshot(track(6, format: 'Long'), 500);
    snapshot(track(8), 999, hours: 168);
    final r = track(1);
    expect(ws.dueChecks(today), contains(r));
    expect(ws.brief(today), contains('Story 1'));
    snapshot(r, 45);
    snapshot(r, 45);
    expect(ws.checks(r), hasLength(1));
    expect(ws.baseline(r, ws.checks(r).first), [20, 30, 40]);
    expect(ws.comparePost(r, ws.checks(r).first), contains('50.0% above'));
    expect(ws.nextCheck(r, today).label, '7d');
    expect(ws.rows('metrics'), isEmpty);
    ws.save();
    expect(Workspace(db).releases, hasLength(7));
  });
  test('Rejects invalid and future observations and explains weak or zero baselines', () {
    final post = track(1);
    expect(() => snapshot(post, 1, hours: 26), throwsFormatException);
    expect(() => snapshot(post, -1), throwsFormatException);
    snapshot(post, 2);
    expect(ws.comparePost(post, ws.checks(post).first), contains('Too few'));
    for (final day in [2, 3, 4]) {
      snapshot(track(day), 0);
    }
    expect(
      ws.comparePost(post, ws.checks(post).first),
      contains('zero median'),
    );
    expect(ws.nextCheck(post, today.add(const Duration(days: 6))).due, isTrue);
    expect(ws.nextCheck(post, today.add(const Duration(days: 9))).due, isFalse);
  });
  test('Goal blocks unchecked references, missing narration and failed render, then requires current files', () async {
    final dir = (Directory('build')..createSync()).createTempSync('creator-cut-test');
    final agent = AgentController(
      workspace: ws,
      dataDir: dir.path,
      autoStart: false,
    );
    final media = _Media(ws, dir);
    agent.bridge = media;
    try {
      final p = ws.create('History', 'Tell a story', 0);
      final item = ws.startBrief(
        p,
        'Old roads',
        targetDurationSec: 45,
      );
      Future<Data> run() => agent.runProjectGoal(
        project: p,
        itemId: item.id,
        objective: 'Old roads',
      );
      void setSourceReview(bool checked) {
        final current = ws.contentItem(item.id)!;
        ws.updateContentItem(
          current.copyWith(
            sourceRefs: [
              {
                'id': 'a-reference',
                'title': 'A reference',
                'url': 'https://example.test/reference',
                'status': checked ? 'verified' : 'unverified',
                'reviewedByOwner': checked,
              },
            ],
          ),
        );
      }
      setSourceReview(false);
      expect((await run())['status'], 'needs_input');
      setSourceReview(true);
      expect((await run())['status'], 'needs_input');
      ws.replaceProjectShots(p, [
        {
          'durationSec': 4,
          'order': 1,
          'narration': 'A road through the hills.',
          'visual': 'Road',
          'caption': 'Route',
          'assetStatus': 'ready',
        },
      ]);
      media.fail = true;
      expect((await run())['status'], 'failed');
      expect(ws.pendingApprovals, isEmpty);
      media.fail = false;
      final stale = await run();
      expect(
        stale['status'],
        'awaiting_review',
        reason: stale['reason']?.toString(),
      );
      expect(media.renderAttempts, 2);
      File(stale['files'][0]).writeAsStringSync('changed bytes');
      expect(ws.resolveApproval(stale['approvalId'], approve: true), isFalse);
      expect(stale['status'], 'needs_input');
      media.returnPreviousNarration = true;
      final wrongJob = await run();
      expect(wrongJob['status'], 'failed');
      expect(wrongJob['reason'], startsWith('Voiceover failed'));
      expect(media.renderAttempts, 2);
      media.returnPreviousNarration = false;
      media.includeCaptionsPath = true;
      media.transcriptionCalls = 0;
      agent.vault.write(
        'elevenlabs-api-key',
        'sk_${List<String>.filled(24, 'A').join()}',
      );
      final current = await run();
      expect(media.transcriptionCalls, 0);
      expect(ws.pendingApprovals.single['action'], 'review_cut');
      expect(ws.resolveApproval(current['approvalId'], approve: true), isTrue);
      expect(current['status'], 'reviewed');
    } finally {
      agent.dispose();
      dir.deleteSync(recursive: true);
    }
  });
  test(
    'A project specialist cannot request files from another project',
    () async {
      final a = ws.create('Creator', 'First', 0);
      a['team'] = [0, 1];
      final b = ws.create('Studio', 'Other', 0);
      final dir = (Directory('build')..createSync()).createTempSync('creator-scope-test');
      try {
        final server = CreatorBridgeServer(
          workspace: ws,
          dataDir: dir.path,
        );
        final result = await server.dispatch(
          'ca_list_project_files',
          {'projectId': b['id']},
          {
            'agentId': 'researcher',
            'sessionKey': ws.sessionKeyFor('${a["id"]}/1'),
          },
        );
        expect(result['ok'], isFalse);
        expect(result['error'], contains('scope'));
      } finally {
        dir.deleteSync(recursive: true);
      }
    },
  );
  for (final width in [390.0, 1100.0]) {
    testWidgets('Posts panel opens at $width', (t) async {
      t.view.physicalSize = Size(width, 850);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChannelReviewPanel(
              workspace: ws,
              onChanged: () {},
              onPostSummary: (_) {},
            ),
          ),
        ),
      );
      await t.ensureVisible(find.text('Posts'));
      await t.tap(find.text('Posts'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Track a post'));
      await t.tap(find.text('Track a post'));
      await t.pumpAndSettle();
      expect(find.text('Track a published post'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
