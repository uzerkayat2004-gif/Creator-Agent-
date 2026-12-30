import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:creator_agent/engine/role_capabilities.dart';
import 'package:creator_agent/tools/tool_signatures.dart';
import 'package:creator_agent/tools/tool_catalog.g.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../tool/generate_tools.dart' as generator;

class _Toolkit extends CreatorToolkit {
  _Toolkit(this.dir) : super(dataDir: dir);
  final String dir;
  final calls = <String>[];

  @override
  Future<Map<String, dynamic>> invoke(
    String command,
    Map<String, dynamic> args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    calls.add(command);
    return {'ok': true};
  }
}

void main() {
  late Workspace ws;
  late Directory dir;
  late _Toolkit toolkit;
  late CreatorBridgeServer host;
  late String a, b;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('tool-gate-');
    ws = Workspace(sqlite3.openInMemory());
    toolkit = _Toolkit(dir.path);
    host = CreatorBridgeServer(workspace: ws, toolkit: toolkit, dataDir: dir.path);
    a = ws.create('Roads', 'A Short', 0)['id'];
    b = ws.create('Bridges', 'A Short', 0)['id'];
  });
  tearDown(() {
    ws.dispose();
    dir.deleteSync(recursive: true);
  });

  Map<String, dynamic> as(String thread, [String? agent]) => {
    'sessionKey': ws.sessionKeyFor(thread),
    'agentId': ?agent,
  };

  test('The generated catalog matches the contract', () {
    expect(
      File('lib/tools/tool_catalog.g.dart').readAsStringSync().replaceAll('\r\n', '\n'),
      generator.generate(File('contracts/tools/tools.json').readAsStringSync()),
      reason: 'Run: dart run tool/generate_tools.dart',
    );
  });

  test('Every tool has a handler, a summary and only known roles', () {
    final source = File('lib/tools/creator_bridge.dart').readAsStringSync();
    final handlers = {
      for (final m in RegExp(r"case '(ca_\w+)':").allMatches(source)) m[1],
    };
    expect(handlers, toolCatalog.keys.toSet());
    expect(toolSummaries.keys.toSet(), toolCatalog.keys.toSet());
    for (final t in toolCatalog.values) {
      expect(t.roles.toSet().difference({'creator-manager', ...roleAgentIds}), isEmpty, reason: t.id);
      expect(toolSignatures[t.id], t.signature);
    }
  });

  test('All 480 role and tool pairs match the reviewed listing, and unlisted ones are refused', () async {
    final legacy = (jsonDecode(File('test/fixtures/legacy_tool_roles.json').readAsStringSync()) as Map)
        .cast<String, List>();
    const letters = {
      'creator-manager': 'M', 'project-manager': 'P', 'researcher': 'R', 'analyst': 'A',
      'social-manager': 'S', 'producer': 'U', 'editor': 'E', 'designer': 'D',
    };
    final project = ws.find(a)!;
    project.remove('policy');
    project['team'] = [for (var i = 0; i < roleAgentIds.length; i++) i];
    ws.data['migrationState'] = {'status': 'legacy'};
    var pairs = 0;
    for (final MapEntry(key: agent, value: letter) in letters.entries) {
      final caller = agent == 'creator-manager' ? as('home') : as('$a/${roleAgentIds.indexOf(agent)}');
      for (final MapEntry(key: tool, value: listed) in legacy.entries) {
        pairs++;
        expect(canRoleUseTool(agent, tool), listed.contains(letter), reason: '$agent $tool');
        if (listed.contains(letter)) continue;
        final res = await host.dispatch(tool, {}, caller);
        expect(res['ok'], isFalse, reason: '$agent $tool');
        expect(res['error'], contains('does not have permission'));
      }
    }
    expect(pairs, 480);
    expect(toolkit.calls, isEmpty);
  });

  test('Unknown, forged and stale callers get nothing', () async {
    final before = ws.projects.length;
    for (final caller in <Map<String, dynamic>>[
      {},
      {'agentId': 'creator-manager'},
      {'sessionKey': ''},
      {'sessionKey': 'agent:creator-manager:other', 'agentId': 'creator-manager'},
      {'sessionKey': 'agent:researcher:missing', 'agentId': 'researcher'},
      as('$a/1', 'creator-manager'),
      as('$a/1', 'editor'),
      as('home', 'project-manager'),
      as('$a/99'),
      as('gone/1'),
      as('$a/${[0, 1, 2, 3, 4, 5, 6].firstWhere((i) => !(ws.find(a)!['team'] as List).contains(i))}'),
    ]) {
      final res = await host.dispatch('ca_create_project', {'name': 'Forged'}, caller);
      expect(res['ok'], isFalse, reason: '$caller');
    }
    expect(ws.projects.length, before);
  });

  test('A workspace manager cannot reach another project', () async {
    final res = await host.dispatch('ca_find_project', {'projectId': b}, as('$a/0'));
    expect(res['error'], contains('outside project scope'));
  });

  test('Delegation cannot add a role to a manager-only workspace', () async {
    final project = ws.find(a)!;
    project['policy'] = WorkspacePolicy.fromLegacyProject(project)
        .copyWith(optionalResearchEnabled: false)
        .toJson();
    var delegated = false;
    host = CreatorBridgeServer(
      workspace: ws,
      toolkit: toolkit,
      dataDir: dir.path,
      onDelegate: ({
        required fromThread,
        required projectId,
        required roleIndex,
        required instruction,
        required waitForReply,
        String? itemId,
        String? revision,
        String? purpose,
        List<String>? constraints,
        String? requestId,
        int? deadlineSeconds,
      }) async {
        delegated = true;
        return {'ok': true};
      },
    );
    final result = await host.dispatch('ca_delegate_to_role', {
      'projectId': a,
      'role': 'Researcher',
      'instruction': 'Read a public report.',
    }, as('$a/0'));
    expect(result['error'], contains('not assigned'));
    expect(delegated, isFalse);
    expect(ws.find(a)!['team'], [0]);
  });

  test('Shot lists preserve fractional inserts and long scenes beyond shot 25', () async {
    final shots = [
      for (var i = 0; i < 26; i++)
        {'visual': i == 25 ? 'River at dusk' : 'Arch $i', 'durationSec': i == 25 ? 75.5 : 0.5},
    ];
    final result = await host.dispatch('ca_set_shots', {'projectId': a, 'shots': shots}, as('$a/0'));
    expect(result['ok'], isTrue, reason: '$result');
    final saved = ws.projectShots(ws.find(a)!);
    expect(saved.map((s) => s['durationSec']), shots.map((s) => s['durationSec']));
    expect(ws.openInputs(a).map((r) => r['durationSec']), unorderedEquals([0.5, 75.5]));
    final invalid = await host.dispatch('ca_set_shots', {
      'projectId': a,
      'shots': [...shots, {'durationSec': 0}],
    }, as('$a/0'));
    expect(invalid['ok'], isFalse);
    expect(ws.projectShots(ws.find(a)!), hasLength(26));
  });

  test('Arguments follow the full contract, including nested values', () async {
    Future<Object?> error(String tool, Map<String, dynamic> args, String thread) async =>
        (await host.dispatch(tool, args, as(thread)))['error'];
    expect(await error('ca_create_project', {}, 'home'), 'Missing name.');
    expect(await error('ca_create_project', {'name': 'X', 'approved': true}, 'home'), 'Unknown argument approved.');
    expect(await error('ca_web_search', {'query': 'rome', 'maxResults': 900}, 'home'), contains('between 1 and 12'));
    expect(
      await error('ca_set_shots', {'shots': [{'visual': 'Map'}, {'visual': 4}]}, '$a/0'),
      'Expected shots[1].visual of type string.',
    );
    expect(
      await error('ca_set_shots', {'shots': [{'visual': 'Map', 'shell': 'x'}]}, '$a/0'),
      'Unknown argument shots[0].shell.',
    );
  });

  test('A file outside the project is refused even inside a list', () async {
    final secret = File('${dir.path}/private.mp4')..writeAsStringSync('x');
    final own = File('${toolkit.outputDirFor(a).path}/scene.mp4')
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    Future<Map> cut(String path) => host.dispatch('ca_assemble_timeline', {
      'scenes': [
        {'path': own.path, 'durationSec': 3},
        {'path': path, 'durationSec': 3},
      ],
    }, as('$a/0'));
    expect((await cut(secret.path))['error'], contains('project folder'));
    expect(toolkit.calls, isEmpty);
    expect((await cut(own.path))['ok'], isTrue);
  });
}
