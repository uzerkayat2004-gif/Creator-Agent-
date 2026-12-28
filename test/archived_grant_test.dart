import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:creator_agent/tools/tool_catalog.g.dart';
import 'package:creator_agent/tools/tool_spec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

class _Toolkit extends CreatorToolkit {
  _Toolkit(String path) : super(dataDir: path);

  final calls = <String>[];

  @override
  Future<Map<String, dynamic>> probeCapabilities({bool force = false}) async {
    calls.add('probe');
    return {};
  }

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
  late Directory root;
  late Workspace workspace;
  late _Toolkit toolkit;
  late CreatorBridgeServer bridge;
  late Data project;

  setUp(() async {
    root = Directory('build').createTempSync('archived-grant-');
    workspace = Workspace(sqlite3.openInMemory());
    project = workspace.create('Archive gate', 'Local project', 0);
    toolkit = _Toolkit(root.absolute.path);
    bridge = CreatorBridgeServer(
      workspace: workspace,
      toolkit: toolkit,
      dataDir: root.absolute.path,
    );
  });

  tearDown(() async {
    await bridge.stop();
    workspace.dispose();
    root.deleteSync(recursive: true);
  });

  test('a stale goal job receives no tools', () async {
    final result = await bridge.dispatch('ca_list_tools', {}, {
      'sessionKey': workspace.sessionKeyFor('${project['id']}/0'),
      'agentId': 'project-manager',
      'goalJob': 'stale-goal',
    });

    expect(result['ok'], isFalse);
    expect(result['error'], contains('does not have permission'));
    expect(toolkit.calls, isEmpty);
  });

  test('a missing project receives no tools', () {
    final grant = bridge.capabilityGrant(
      workspace.sessionKeyFor('deleted-project/0'),
      'project-manager',
    );

    expect(grant?.tools ?? const <String>{}, isEmpty);
  });

  test('a malformed policy receives no tools', () async {
    project['policy'] = {
      'workspaceId': project['id'],
      'kind': 'YouTube Short',
      'policyVersion': 'invalid',
    };

    final grant = bridge.capabilityGrant(
      workspace.sessionKeyFor('${project['id']}/0'),
      'project-manager',
    );

    expect(grant?.tools ?? const <String>{}, isEmpty);
    final result = await bridge.dispatch(
      'ca_web_search',
      {'query': 'roads'},
      {
        'sessionKey': workspace.sessionKeyFor('${project['id']}/0'),
        'agentId': 'project-manager',
      },
    );
    expect(result['ok'], isFalse);
    expect(toolkit.calls, isEmpty);
  });

  test('a closed project receives no network or browser tools', () {
    project['closed'] = true;

    final grant = bridge.capabilityGrant(
      workspace.sessionKeyFor('${project['id']}/0'),
      'project-manager',
    )!;

    expect(
      grant.tools.where((id) => toolCatalog[id]!.effect == ToolEffect.network),
      isEmpty,
    );
    expect(grant.tools.where((id) => id.startsWith('ca_browser_')), isEmpty);
    expect(
      grant.tools.every((id) => toolCatalog[id]!.effect == ToolEffect.read),
      isTrue,
    );
    expect(grant.tools, contains('ca_find_project'));
  });

  test('Main Chat can read a local file from a closed project', () async {
    project['closed'] = true;
    project.remove('policy');
    workspace.data['migrationState'] = {'status': 'legacy'};
    final file = File(
      '${toolkit.workspaceOutputDir('${project['id']}').path}/private.pdf',
    )..writeAsStringSync('private');

    final result = await bridge.dispatch(
      'ca_read_pdf',
      {'path': file.path},
      {
        'sessionKey': workspace.sessionKeyFor('home'),
        'agentId': 'creator-manager',
      },
    );

    expect(result['ok'], isTrue, reason: '$result');
    expect(toolkit.calls, ['read_pdf']);
  });
}
