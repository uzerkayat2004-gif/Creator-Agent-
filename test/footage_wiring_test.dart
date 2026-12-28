import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/tool_routing.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:creator_agent/tools/skill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _manager = 'project-manager';
const _tool = 'ca_analyze_footage';
const _renders = {
  'ca_render_hyperframes',
  'ca_assemble_timeline',
  'ca_video_edit',
};

class _TrackedToolkit extends CreatorToolkit {
  _TrackedToolkit(String dataDir) : super(dataDir: dataDir);

  final invocations = <String>[];

  @override
  Future<Map<String, dynamic>> invoke(
    String tool,
    Map<String, dynamic> args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) {
    invocations.add(tool);
    return super.invoke(tool, args, projectId: projectId, timeout: timeout);
  }
}

void main() {
  test('dictated and typed requests route to the local footage workflow', () {
    for (final (text, id) in [
      ('Hey, which take should I use?', 'footage-analysis'),
      (
        'Could you check my screen recording for bad audio?',
        'footage-analysis',
      ),
      ('Analyze this footage and give pacing advice.', 'footage-analysis'),
      ('What am I missing to shoot?', 'visual-rights-director'),
      (
        'Can I use this clip? Give me director notes on the missing angle.',
        'visual-rights-director',
      ),
    ]) {
      expect(skillsFor(_manager, text).first.id, id);
      expect(routeCreatorTurn(text, _manager).tools, contains(_tool));
      expect(
        routeCreatorTurn(text, 'researcher').tools,
        isNot(contains(_tool)),
      );
    }
    expect(skillsFor('researcher', 'Analyze this footage'), isEmpty);
    expect(
      routeCreatorTurn('Discuss "analyze this footage".', _manager).tools,
      isNot(contains(_tool)),
    );
  });

  test('competing playbooks keep the visibility cap and mandatory and explicit limits', () {
    const mixed =
        'Analyze only: which take should I use? Render the approved Short. '
        'Give me a shot list for the missing footage. Keep the client private; the wrong link is live.';
    final visible = skillsFor(_manager, mixed);
    expect(visible, hasLength(maxActiveSkills));
    expect(visible.map((s) => s.id), [
      'incident-recovery',
      'footage-analysis',
      'privacy-filtering',
    ]);
    expect(
      skillBlocks(_manager, mixed),
      containsAll([
        ..._renders,
        'ca_request_approval',
        'ca_browser_act',
        'ca_computer_act',
      ]),
    );
    expect(
      skillBlocks(
        _manager,
        'Which take should I use? Render the approved Short.',
      ),
      isNot(contains('ca_render_hyperframes')),
    );
    expect(
      skillBlocks(_manager, 'Which take should I use?'),
      containsAll(_renders),
    );
    const hiddenMandatory = Skill(
      id: 'test-extra-mandatory',
      version: 1,
      description: '',
      roles: [_manager],
      tools: [],
      blocks: ['ca_set_shots'],
      trigger: 'fixture',
      instructions: '',
      mandatory: true,
    );
    expect(blockedBy([...visible, hiddenMandatory]), contains('ca_set_shots'));
  });

  test('real bridge analyzes approved project footage, writes plan and rejects foreign scope', () async {
    final root = Directory.systemTemp.createTempSync('footage-bridge-');
    final ws = Workspace(sqlite3.openInMemory());
    final toolkit = _TrackedToolkit(root.path);
    final project = ws.create('Founder demo', 'Private footage review', 0);
    final projectId = project['id'] as String;
    project['team'] = [0, 1];
    project['policy'] = WorkspacePolicy(
      workspaceId: projectId,
      kind: 'Founder story',
      optionalResearchEnabled: true,
      visibleRoles: const [0, 1],
    ).toJson();
    final otherProject = ws.create('Unrelated', 'Foreign fixture', 0);
    final foreignId = otherProject['id'] as String;
    final item = ws.updateContentItem(
      ws
          .createContentItem(workspaceId: projectId, title: 'Product demo')
          .copyWith(stage: 'planning'),
    );
    final otherItem = ws.createContentItem(
      workspaceId: foreignId,
      title: 'Different project',
    );
    final siblingItem = ws.createContentItem(
      workspaceId: projectId,
      title: 'Different assignment',
    );
    final bridge = CreatorBridgeServer(
      workspace: ws,
      toolkit: toolkit,
      dataDir: root.path,
      assignmentItem: (_) => item,
    );
    addTearDown(() async {
      await bridge.stop();
      ws.dispose();
      root.deleteSync(recursive: true);
    });
    final output = toolkit.workspaceOutputDir(projectId);
    final foreign = toolkit.workspaceOutputDir(foreignId);
    final clip = File('${output.path}/founder.mp4');
    final made = await Process.run('ffmpeg', [
      '-hide_banner',
      '-v',
      'error',
      '-nostdin',
      '-f',
      'lavfi',
      '-i',
      'color=c=red:s=320x180:r=30:d=2',
      '-c:v',
      'libx264',
      '-threads',
      '1',
      '-pix_fmt',
      'yuv420p',
      clip.path,
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    final foreignClip = clip.copySync('${foreign.path}/foreign.mp4');
    final manager = {'sessionKey': ws.sessionKeyFor('$projectId/0')};
    final researcher = {'sessionKey': ws.sessionKeyFor('$projectId/1')};
    final args = <String, dynamic>{
      'projectId': projectId,
      'itemId': item.id,
      'assets': [
        {
          'assetId': 'take-2',
          'path': 'founder.mp4',
          'role': 'founder',
          'rightsStatus': 'creatorOwned',
        },
      ],
      'plannedBeats': ['founder', 'reaction'],
      'brief': {'fullScript': 'Omit the unrequested script'},
      'visualReferences': [
        {
          'sourceLink': 'https://example.test/clip',
          'sceneSupported': 'reaction',
          'suggestedUse': 'Reference',
          'evidenceRef': 'public-search-fixture',
        },
      ],
    };
    expect(
      bridge.capabilityGrant(manager['sessionKey']!, _manager)!.tools,
      contains(_tool),
    );
    final denied = await bridge.dispatch(_tool, args, researcher);
    expect(denied['ok'], isFalse);
    expect(denied['error'], contains('does not have permission'));
    expect(
      await bridge.dispatch(_tool, {...args, 'itemId': otherItem.id}, manager),
      containsPair('ok', false),
    );
    expect(
      await bridge.dispatch(_tool, {...args, 'itemId': siblingItem.id}, manager),
      containsPair('ok', false),
    );
    final invalidAssets = [
      (args['assets'] as List).single,
      {'path': '../$foreignId/foreign.mp4'},
    ];
    expect(
      await bridge.dispatch(_tool, {...args, 'assets': invalidAssets}, manager),
      containsPair('ok', false),
    );
    expect(
      await bridge.dispatch(_tool, {
        ...args,
        'assets': [
          {'path': foreignClip.path},
        ],
      }, manager),
      containsPair('ok', false),
    );
    if (!Platform.isWindows) {
      Link('${output.path}/redirect.mp4').createSync(foreignClip.path);
      expect(
        await bridge.dispatch(_tool, {
          ...args,
          'assets': [
            {'path': 'redirect.mp4'},
          ],
        }, manager),
        containsPair('ok', false),
      );
    }
    expect(Directory('${output.path}/footage_analysis').existsSync(), isFalse);
    final result = await bridge.dispatch(_tool, args, manager);
    expect(result['ok'], isTrue, reason: '$result');
    expect(result['artifactKind'], 'edit_plan');
    expect(result['analyzeOnly'], isTrue);
    expect(toolkit.invocations, isEmpty);
    for (final key in ['path', 'shotSheetPath', 'inventoryPath']) {
      final artifact = File(result[key] as String);
      expect(artifact.existsSync(), isTrue);
      expect(
        artifact.parent.parent.path,
        '${output.path}${Platform.pathSeparator}footage_analysis',
      );
    }
    final persisted = jsonDecode(
      File(result['path'] as String).readAsStringSync(),
    );
    expect(persisted, result['roughEditPlan']);
    expect((persisted['decisions'] as List).single['sourceAssetId'], 'take-2');
    expect(
      File(result['shotSheetPath'] as String).readAsStringSync(),
      contains('no video rendered'),
    );
    final director = result['directorShotList'] as Map;
    expect(director.containsKey('fullScript'), isFalse);
    expect((director['missingShots'] as List).single['shotRole'], 'reaction');
    final rights =
        ((result['visualRightsManifest'] as Map)['entries'] as List).single
            as Map;
    expect(rights['rightsStatus'], 'unknownReviewRequired');
    expect(rights['evidenceRef'], 'public-search-fixture');
    final repeated = await bridge.dispatch(_tool, {
      ...args,
      'includeFullScript': true,
    }, manager);
    expect(repeated['path'], result['path']);
    expect(
      (repeated['directorShotList'] as Map)['fullScript'],
      'Omit the unrequested script',
    );
    expect(Directory('${foreign.path}/footage_analysis').existsSync(), isFalse);

    final noMedia = await bridge.dispatch(_tool, {
      'projectId': projectId,
      'itemId': item.id,
      'assets': [],
      'plannedBeats': ['new angle'],
    }, manager);
    expect(noMedia['ok'], isTrue, reason: '$noMedia');
    expect(
      ((noMedia['directorShotList'] as Map)['missingShots'] as List)
          .single['shotRole'],
      'new angle',
    );

    final direct = await toolkit.invoke('analyze_footage', {
      'path': 'founder.mp4',
    }, projectId: projectId);
    expect(direct['ok'], isTrue, reason: '$direct');
    expect(direct['durationSec'], 2);
    final batch = await toolkit.invoke('analyze_footage', {
      'assets': [
        {'assetId': 'take-2', 'path': 'founder.mp4'},
      ],
    }, projectId: projectId);
    expect(batch['ok'], isTrue, reason: '$batch');
    final measured = (batch['assets'] as List).single as Map;
    expect(measured['assetId'], 'take-2');
    expect(measured['contentHash'], direct['contentHash']);
    expect(
      await toolkit.invoke('analyze_footage', {
        'assets': [],
      }, projectId: projectId),
      {'ok': true, 'assets': []},
    );
    final rejected = await toolkit.invoke('analyze_footage', {
      'path': foreignClip.path,
    }, projectId: projectId);
    expect(rejected['ok'], isFalse);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
