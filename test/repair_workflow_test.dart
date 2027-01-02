import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/capability_policy.dart';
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
    ws = Workspace(sqlite3.open('${root.path}/owner.sqlite'));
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

  test('Two distinct Start Goal requests from an empty workspace can become two Shorts', () async {
    final pid = project['id'] as String;
    expect(ws.itemsForWorkspace(pid), isEmpty);
    final a = await ctrl.runProjectGoal(
      project: project,
      objective: 'Research only: make a new Short on Roman bridges',
      requestKey: 'bridges',
    );
    final b = await ctrl.runProjectGoal(
      project: project,
      objective: 'Research only: make a different new Short on Egyptian ships',
      requestKey: 'ships',
    );
    final duplicateTopic = await ctrl.runProjectGoal(
      project: project,
      objective: 'Research only: make a new Short on Roman bridges',
      requestKey: 'bridge-second-item',
    );
    final items = ws.itemsForWorkspace(pid);
    expect(a['id'], isNotNull);
    expect(b['id'], isNotNull);
    expect(a['status'], 'awaiting_review', reason: '${a["reason"]}');
    expect(b['status'], 'awaiting_review', reason: '${b["reason"]}');
    expect(a['itemId'], isNot(b['itemId']));
    expect(duplicateTopic['itemId'], isNot(a['itemId']));
    expect(items, hasLength(3));
    expect(items.every((item) => item.sourceRefs.length == 1), isTrue);
  });

  test('Main Chat intake resolves exact projects and asks once when ambiguous', () async {
    final first = project;
    final second = ws.create('History duplicate', 'Another series', 0);
    second['name'] = 'History';
    Future<SendResult> send(String text) => ctrl.sendMessage(
      rawText: text,
      threadKey: 'home',
      forceAi: true,
    );

    final ambiguous = await send(
      'Make a 30-second Short about Roman bridges in my History project',
    );
    expect(ambiguous.outcome, SendOutcome.handledLocally);
    expect(ws.itemsForWorkspace(first['id'] as String), isEmpty);
    expect(ws.itemsForWorkspace(second['id'] as String), isEmpty);
    expect(ws.delegations, isEmpty);
    expect(
      ws.messages('home').last['body'],
      'Which “History” project do you mean?',
    );

    second['name'] = 'Ships';
    final created = await send(
      'Make a 30-second Short about Roman bridges in my History project',
    );
    expect(created.outcome, SendOutcome.handledLocally);
    final bridge = ws.itemsForWorkspace(first['id'] as String).single;
    expect(bridge.title, 'Roman bridges');
    expect(bridge.targetDurationSec, 30);
    expect(bridge.sourceRefs, isEmpty);

    final duplicate = await send(
      'Make a 30-second Short about Roman bridges in my History project',
    );
    expect(duplicate.outcome, SendOutcome.handledLocally);
    expect(ws.itemsForWorkspace(first['id'] as String), hasLength(1));
    expect(
      ws.messages('home').last['body'],
      'New Short or revise Roman bridges?',
    );

    await send('New Short');
    expect(ws.itemsForWorkspace(first['id'] as String), hasLength(2));
    expect(
      ws.itemsForWorkspace(first['id'] as String)
          .where((item) => item.id != bridge.id),
      hasLength(1),
    );

    await send(
      'Make a 30-second Short about Egyptian ships in my History project',
    );
    final separate = ws.itemsForWorkspace(first['id'] as String).last;
    expect(separate.id, isNot(bridge.id));
    expect(separate.sourceRefs, isEmpty);
  });
  test('Optional researcher on a manager-only roster is limited to public research', () async {
    final pid = project['id'] as String;
    expect(project['team'], [0]);
    final research = ws.sessionKeyFor('$pid/1');
    final bridge = ctrl.bridge!;
    final before = bridge.capabilityGrant(research, 'researcher')!;
    expect(before.tools, contains('ca_web_search'));
    expect(
      before.tools.intersection({
        'ca_browser_open',
        'ca_get_metrics',
        'ca_sign_in_request',
        'ca_record_draft',
        'ca_video_edit',
      }),
      isEmpty,
    );
    final brief = ws.startBrief(project, 'Roads');
    final current = bridge.capabilityGrant(research, 'researcher')!;
    expect(current.itemId, brief.id);
    expect(current.stamp, isNot(before.stamp));
    final result = await bridge.dispatch(
      'ca_youtube_search',
      {'query': 'Roman roads'},
      {'sessionKey': research, 'agentId': 'researcher'},
      grant: current,
    );
    expect(result['ok'], true, reason: '$result');
    project['policy']['optionalResearchEnabled'] = false;
    expect(bridge.capabilityGrant(research, 'researcher'), isNull);
    final after = await bridge.dispatch(
      'ca_youtube_search',
      {'query': 'Roman roads'},
      {'sessionKey': research, 'agentId': 'researcher'},
      grant: current,
    );
    expect(after['ok'], false);
  });
  test('Default controller exposes a workspace account broker after initialization', () {
    expect(ctrl.bridge, isNotNull);
    expect(ctrl.bridge!.accountBroker, isNotNull);
  });

  test(
    'Production defaults use a workspace policy even before selecting an item',
    () {
      final pid = project['id'] as String;
      expect(project['policy'], isNotNull);
      final grant = ctrl.bridge!.capabilityGrant(
        ws.sessionKeyFor('$pid/0'),
        'project-manager',
      )!;
      expect(grant.itemId, isNull);
      expect(grant.profile, WorkspaceProfile.historyShorts);
      expect(grant.stage, WorkflowStage.intake);
      expect(
        grant.tools,
        containsAll([
          'ca_video_edit',
          'ca_tts_generate',
          'ca_render_hyperframes',
          'ca_generate_cover',
          'ca_assemble_timeline',
          'ca_scaffold_remotion',
          'ca_record_draft',
          'ca_timeline',
        ]),
      );
      expect(
        grant.tools.intersection({
          'ca_propose_sources',
          'ca_create_project',
          'ca_list_projects',
          'ca_get_brief',
        }),
        isEmpty,
      );
      expect(
        grant.tools.where(
          (t) => RegExp(r'publish|delete|spend|bypass').hasMatch(t),
        ),
        isEmpty,
      );
      expect(
        grant.tools,
        CapabilityPolicy.allowedTools(
          roleId: 'project-manager',
          profile: grant.profile!,
          stage: grant.stage!,
        ),
      );
    },
  );

  test('Founder posts use the same library with independent destinations', () {
    final p = ws.create('Founder', 'Founder writing', 1);
    final row = ws.post(
      'Eight steps became three',
      'Eight to three',
      'We shortened onboarding',
      'local',
      'home',
      projectId: p['id'],
    );
    final item = ws.itemsForWorkspace(p['id']).single;
    ws.reviseDraftChannel(row, 'X', '8 to 3');
    expect(ws.revisionsForVariant(item.activeVariantIds['x']!).length, 2);
    expect(
      ws
          .revisionsForVariant(item.activeVariantIds['linkedin']!)
          .single
          .content['text'],
      'We shortened onboarding',
    );
  });
  test(
    'Saved grants and focused work survive restart, and revocation is durable',
    () async {
      final pid = project['id'] as String;
      Future<void> say(String text) async {
        final result = await ctrl.sendMessage(
          rawText: text,
          threadKey: '$pid/0',
          project: project,
        );
        expect(result.outcome, SendOutcome.handledLocally);
      }

      void restart() {
        ctrl.dispose();
        ws.dispose();
        ws = Workspace(sqlite3.open('${root.path}/owner.sqlite'));
        ctrl = AgentController(
          workspace: ws,
          dataDir: root.absolute.path,
          autoStart: false,
        );
        project = ws.find(pid)!;
      }

      final started = <String>[];
      void acceptWork() => ctrl.startPrivateWork = ({required text, required intent, required brief, required threadKey, required requestId, projectId}) async {
        started.add(ws.contentItem(intent.itemId!)!.title);
        return {'id': requestId, 'status': 'running'};
      };
      acceptWork();
      ws.recordMetric(
        channel: 'YouTube',
        on: DateTime.now(),
        count: 803,
        source: 'manual',
      );
      await say('New short: Roman bridges');
      final a = ws.itemForThread('$pid/0')!;
      ws.addProjectSource(project, title: 'Arches');
      await say('New short: Egyptian ships');
      final b = ws.itemForThread('$pid/0')!;
      expect(b.sourceRefs, isEmpty);
      expect(started, ['Roman bridges', 'Egyptian ships'], reason: 'a request starts the work, not only a saved item');
      final version = ws.ensureVariant(a.id, 'Private review');
      final cut = ws.commitRevision(
        itemId: a.id,
        variantId: version.id,
        content: {'preview': 'old-private-cut.mp4'},
        approvalState: PublicationState.privateReview,
      );
      await say('Revise item: Roman bridges');
      expect(ws.itemForThread('$pid/0')!.id, a.id);
      expect(ws.revisionsForVariant(version.id).single.id, cut.id);
      await say('Allow local metrics for YouTube');
      restart();
      expect(ws.contentItem(a.id)!.sourceRefs.single['title'], 'Arches');
      expect(ws.contentItem(b.id)!.sourceRefs, isEmpty);
      await say('Review local metrics');
      expect(ws.messages('$pid/0').last.toString(), contains('803'));
      ws.recordMetric(
        channel: 'X',
        on: DateTime.now(),
        count: 197,
        source: 'manual',
      );
      await say('Allow local metrics for X');
      await say('Review local metrics');
      expect(ws.messages('$pid/0').last.toString(), contains('197'));
      expect(ws.messages('$pid/0').last.toString(), isNot(contains('803')));
      await say('Revoke local metrics');
      restart();
      await say('Review local metrics');
      expect(
        ws.messages('$pid/0').last.toString(),
        contains('Choose a saved channel'),
      );
    },
  );
  test(
    'Current policy blocks retired specialists and stale assignments',
    () async {
      final pid = project['id'] as String;
      project['team'] = [0, 3];
      final bridge = ctrl.bridge!;
      final denied = await bridge.dispatch(
        'ca_record_draft',
        {'source': 'Example', 'xText': 'X', 'linkedInText': 'LinkedIn'},
        {'sessionKey': ws.sessionKeyFor('$pid/3'), 'agentId': 'social-manager'},
      );
      expect(denied['ok'], false);
      expect(ws.rows('posts'), isEmpty);
      ws.startBrief(project, 'Roads');
      final session = ws.sessionKeyFor('$pid/0');
      final before = bridge.capabilityGrant(session, 'project-manager')!;
      expect(before.tools, contains('ca_add_source'));
      ws.startBrief(project, 'Bridges');
      final late = await bridge.dispatch(
        'ca_add_source',
        {'title': 'Road source'},
        {'sessionKey': session, 'agentId': 'project-manager'},
        grant: before,
      );
      expect(late['ok'], false);
      expect(ws.projectSources(project), isEmpty);
    },
  );
}
