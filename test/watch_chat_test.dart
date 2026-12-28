import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/research/research_contracts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

void main() {
  late Directory root;
  late Workspace ws;
  late AgentController app;
  late Data project;

  setUp(() {
    root = (Directory('build')..createSync())
        .createTempSync('watch-chat-')
        .absolute;
    ws = Workspace(sqlite3.openInMemory());
    app = AgentController(
      workspace: ws,
      dataDir: root.path,
      engine: buildFakeEngine(FakeLink()),
      autoStart: false,
    )..timeNow = () => DateTime(2026, 12, 1, 12);
    project = ws.create('Bridges', 'Roman bridges', 0);
    ws.setResearcherEnabled(project, true);
  });
  tearDown(() {
    app.dispose();
    ws.dispose();
    root.deleteSync(recursive: true);
  });

  Future<String> say(String text, {bool home = false}) async {
    await app.sendMessage(
      rawText: text,
      threadKey: home ? 'home' : '${project['id']}/0',
      project: home ? null : project,
    );
    return '${ws.messages(home ? 'home' : '${project['id']}/0').last['body']}';
  }

  test('create, inspect, pause, resume and remove from the project chat', () async {
    final reply = await say(
      'Keep watching these creators: @toldinstone and @historiacivilis',
    );
    final monitor = app.monitorsFor().single;
    expect(monitor['channels'], ['@toldinstone', '@historiacivilis']);
    expect(monitor['topic'], '');
    expect(monitor['enabled'], isTrue);
    expect(reply, contains('@toldinstone · @historiacivilis'));
    expect(reply, contains('every day at 03:00'));
    expect(reply, contains('at most 2 public lookups'));
    expect(reply, contains('next check 2026-12-02 03:00'));
    expect(await say('What are you watching?'), contains('@toldinstone'));
    expect(
      await say('Keep watching these creators: @toldinstone @historiacivilis'),
      startsWith('Already watching'),
    );
    expect(app.monitorsFor(), hasLength(1));
    await say('Pause the watch on toldinstone');
    expect(monitor['enabled'], isFalse);
    expect(await say('What are you watching?'), contains('Paused by you'));
    await say('Resume the watch');
    expect(monitor['enabled'], isTrue);
    await say('Remove the watch');
    expect(app.monitorsFor(), isEmpty);
  });

  test('a TikTok watch does not replace a YouTube watch from chat', () async {
    final tiktok = app.createMonitor(
      projectId: project['id'] as String,
      topic: '',
      channels: ['@toldinstone'],
      cadence: 'daily',
      minute: 180,
      platform: ResearchPlatform.tiktok,
    );
    expect(app.describeMonitor(tiktok), contains('TikTok'));
    expect(app.describeMonitor(tiktok), isNot(contains('New videos')));
    expect(await say('Keep watching @toldinstone'), startsWith('Watching.'));
    expect(app.monitorsFor(), hasLength(2));
    expect(
      await say('Keep watching @toldinstone'),
      startsWith('Already watching'),
    );
  });

  test('“these creators” means the ones just named, else asks once', () async {
    expect(await say('Keep watching these creators'), contains('Which creators?'));
    expect(app.monitorsFor(), isEmpty);
    await say('@toldinstone');
    expect(app.monitorsFor().single['channels'], ['@toldinstone']);
    await say('Remove the watch');
    ws.add('${project['id']}/0', 'I like @one and @two', me: true);
    await say('Keep an eye on them weekly at 6am');
    final monitor = app.monitorsFor().single;
    expect(monitor['channels'], ['@one', '@two']);
    expect(monitor['cadence'], 'weekly');
    expect(monitor['minute'], 360);
  });

  test('Main Chat asks only when the project is unclear', () async {
    await say('Monitor Roman engineering every week', home: true);
    expect(app.monitorsFor().single['topic'], 'Roman engineering');
    final other = ws.create('Roads', 'Roman roads', 0);
    ws.setResearcherEnabled(other, false);
    expect(
      await say('Keep watching @toldinstone', home: true),
      contains('Which project'),
    );
    expect(await say('Roads', home: true), contains('Researcher'));
    expect(app.monitorsFor(other['id'] as String), isEmpty);
    await say('yes', home: true);
    expect(app.monitorsFor(other['id'] as String), hasLength(1));
  });

  test('an answer about something else drops the question', () async {
    await say('Keep watching these creators');
    final pending = ws.data['pendingWatch'];
    expect(pending, isNotNull);
    await say('What are you watching?');
    expect(ws.data['pendingWatch'], isNull);
  });

  test('automation, private words and ordinary talk create nothing', () async {
    await app.sendMessage(
      rawText: 'Keep watching @toldinstone',
      threadKey: '${project['id']}/0',
      project: project,
      automated: true,
    );
    for (final text in [
      'Watch your tone in the next draft',
      'I was watching a film about Rome',
      'Track how long that took',
    ]) {
      expect(app.localRoute(text, 'home', null), isNull);
      await say(text);
    }
    expect(app.monitorsFor(), isEmpty);
  });
}
