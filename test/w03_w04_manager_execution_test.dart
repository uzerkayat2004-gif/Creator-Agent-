import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory root;
  late Workspace ws;
  late AgentController ctrl;
  late Data project;

  setUp(() {
    root = (Directory('build')..createSync()).createTempSync('manager-goal-');
    ws = Workspace(sqlite3.openInMemory());
    final script = File('${root.path}/fixture.py');
    script.writeAsStringSync(r'''
import json
import pathlib
import sys

req = json.load(sys.stdin)
command = req["tool"]
args = req["args"]
output = pathlib.Path(req["outputDir"])
result = {"ok": True}
if command == "youtube_search":
    result["videos"] = [{"title": "Synthetic source", "url": "https://example.test/reference"}]
elif command == "fit_narration":
    path = output / "fit.wav"
    path.write_text("mock speech")
    result.update(path=str(path), captionsPath=args["srtPath"])
elif command == "media_probe":
    result["narration"] = {"ok": True}
    result.update(decodeOk=True, info={"format": {"duration": "30"},
        "streams": [{"codec_type": "video", "width": 1080, "height": 1920},
                    {"codec_type": "audio"}]})
else:
    names = {"tts_generate": "voice.mp3", "transcribe_audio": "captions.srt",
             "render_hyperframes": "cut.mp4",
             "assemble_timeline": "cut.mp4",
             "generate_cover": args.get("palette", "cover") + ".png"}
    path = output / names[command]
    path.write_text(str(args), encoding="utf-8")
    result["path"] = str(path)
    if command == "transcribe_audio":
        path.write_text("1\n00:00:00,000 --> 00:00:30,000\nSynthetic captions.\n", encoding="utf-8")
        result["srtPath"] = str(path)
    if command in ("render_hyperframes", "assemble_timeline"):
        result.update(width=1080, height=1920, durationSec=30, hasAudio=True)
print(json.dumps(result))
''');
    final toolkit = CreatorToolkit(
      dataDir: root.absolute.path,
      scriptOverride: script.absolute.path,
    );
    ctrl = AgentController(
      workspace: ws,
      dataDir: root.absolute.path,
      toolkit: toolkit,
      autoStart: false,
    );
    project = ws.create('History', 'Private Shorts', 0);
  });

  tearDown(() {
    ctrl.dispose();
    ws.dispose();
    root.deleteSync(recursive: true);
  });

  ContentItem item(
    String title, {
    String? narration = 'Local history narration',
    bool rights = true,
    bool checked = true,
    String stopPoint = 'private_review',
  }) {
    final created = ws.createContentItem(
      workspaceId: project['id'] as String,
      title: title,
      stopPoint: stopPoint,
      targetDurationSec: 30,
    );
    return ws.updateContentItem(
      created.copyWith(
        sourceRefs: checked
            ? [
                {'status': 'verified', 'reviewedByOwner': true},
              ]
            : [],
        shots: [
          for (var i = 0; i < 3; i++)
            {
              'narration': narration,
              'visual': title,
              'durationSec': 10,
              'rightsApproved': rights,
            },
        ],
      ),
    );
  }

  Future<Data> run(
    ContentItem item,
    String key, {
    String objective = 'Tell the story',
  }) => ctrl.runProjectGoal(
    project: project,
    itemId: item.id,
    requestKey: key,
    objective: objective,
  );

  test('W03: one manager, separate tool and process counts, concurrent items and durable replay', () async {
    final a = item('Roads');
    final b = item('Bridges');
    final pending = run(a, 'request');
    expect((await run(a, 'request'))['status'], 'running');
    final (first, second) = await (pending, run(b, 'request')).wait;
    for (final job in [first, second]) {
      expect(job['status'], 'awaiting_review', reason: '${job['reason']}');
      expect(job['actor'], 'project-manager');
      expect(job['reasoningOwner'], 'project-manager');
      expect(job['jobId'], job['id']);
      expect(job.containsKey('baseVersion'), isTrue);
      expect(
        job['reasoningTurns'],
        0,
        reason: 'The manager runs this deterministic workflow without a model call.',
      );
      expect(job['helperTurns'], 0);
      expect(job['toolCalls'], 5);
      expect(
        job['workerProcesses'],
        8,
        reason:
            'The scene fit and two verification probes are local workers.',
      );
      expect(
        (job['workers'] as List).where((name) => name == 'media_probe'),
        hasLength(2),
      );
      expect((job['stages'] as List).map((s) => s['stage']), [
        'research_only',
        'planning',
        'production',
        'review',
      ]);
      final files = (job['files'] as List).cast<String>();
      expect(
        files.every(
          (p) => WorkspaceContractCompat.isCanonicalItemPath(
            ctrl.toolkit.outputDirFor(project['id'] as String).path,
            job['itemId'] as String,
            p,
          ),
        ),
        isTrue,
      );
      expect(
        File(files.first).readAsStringSync(),
        contains(job == first ? 'Roads' : 'Bridges'),
      );
    }
    final pid = project['id'] as String;
    expect((ws.data['sessionMap'] as Map).keys, ['$pid/0']);
    expect(
      ws.messages('$pid/0').map((m) => m['body']).join(' '),
      isNot(contains('Producer')),
    );
    expect(ws.artifacts.map((a) => a['role']).toSet(), {0});
    final replay = await run(a, 'request');
    expect(replay['jobId'], first['jobId']);
    expect(ws.goals, hasLength(2));
    final variant = ws.contentItem(a.id)!.activeVariantIds.values.single;
    expect(ws.revisionsForVariant(variant), hasLength(1));
    expect(
      ws.resolveApproval(first['approvalId'] as String, approve: true),
      isTrue,
    );
  });

  test('W04: research-only stop point and request both stay out of media production', () async {
    for (final (stopPoint, objective) in [
      ('research_only', 'Study old roads'),
      ('private_review', 'Research only: old roads'),
    ]) {
      final a = item('Research', checked: false, stopPoint: stopPoint);
      final job = await run(a, 'research', objective: objective);
      expect(job['status'], 'awaiting_review', reason: '${job['reason']}');
      expect(job['reason'], contains('need owner verification'));
      expect((job['tools'] as List).map((t) => t['tool']), [
        'ca_youtube_search',
      ]);
      expect(job['workerProcesses'], 1);
      expect(ws.contentItem(a.id)!.stage, 'research_only');
      expect(ws.contentItem(a.id)!.sourceRefs.single['status'], 'unverified');
      expect(ws.contentItem(a.id)!.currentRevisionId, isNull);
    }
    expect(ws.pendingApprovals, isEmpty);
  });

  test('W04: missing narration, denied rights and unsupported production block honestly', () async {
    final silent = await run(item('Silent', narration: null), 'silent');
    final unlicensed = await run(item('Unlicensed', rights: false), 'rights');
    project = ws.create('Live', 'Planning only', 4);
    final unsupported = await run(item('Live cut'), 'unsupported');
    for (final (job, reason) in [
      (silent, 'Narration is missing'),
      (unlicensed, 'approved usage rights'),
      (unsupported, 'Live operations are unavailable'),
    ]) {
      expect(job['status'], 'needs_input');
      expect(job['reason'], contains(reason));
      expect(job['toolCalls'], 0);
      expect(job['workerProcesses'], 0);
      expect(job['files'], isNull);
    }
    expect(ws.pendingApprovals, isEmpty);
  });
}
