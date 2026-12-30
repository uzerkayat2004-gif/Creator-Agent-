import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

void main() {
  late Directory directory;
  late Workspace workspace;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('monitor-lifecycle-');
    workspace = Workspace(sqlite3.openInMemory());
  });

  tearDown(() {
    workspace.dispose();
    directory.deleteSync(recursive: true);
  });

  Map<String, dynamic> addMonitor(String projectId) {
    final row = <String, dynamic>{
      'id': 'monitor-1',
      'kind': 'monitor',
      'projectId': projectId,
      'enabled': true,
      'status': 'Scheduled',
    };
    workspace.rows('creatorSchedules').add(row);
    return row;
  }

  test('archiving a project stops its topic monitors', () {
    final project = workspace.create('History studio', 'Roman bridges', 0);
    final monitor = addMonitor(project['id'] as String);

    workspace.archiveProject(project, closed: true);

    expect(monitor['enabled'], isFalse);
    expect(monitor['status'], 'Stopped');
    expect(monitor['reason'], 'Project archived');
  });

  test('disabling Researcher immediately stops project monitors', () async {
    final project = workspace.create('History studio', 'Roman bridges', 0);
    workspace.setResearcherEnabled(project, true);
    final monitor = addMonitor(project['id'] as String);
    final controller = AgentController(
      workspace: workspace,
      dataDir: directory.path,
      engine: buildFakeEngine(FakeLink()),
      autoStart: false,
    );
    addTearDown(controller.dispose);

    await controller.setResearcherEnabled(project['id'] as String, false);

    expect(monitor['enabled'], isFalse);
    expect(monitor['status'], 'Stopped');
  });

  test('pause all stops topic monitors immediately', () async {
    final project = workspace.create('History studio', 'Roman bridges', 0);
    final monitor = addMonitor(project['id'] as String);
    final controller = AgentController(
      workspace: workspace,
      dataDir: directory.path,
      engine: buildFakeEngine(FakeLink()),
      autoStart: false,
    );
    addTearDown(controller.dispose);

    await controller.pauseAll();

    expect(monitor['enabled'], isFalse);
    expect(monitor['status'], 'Stopped');
  });
}
