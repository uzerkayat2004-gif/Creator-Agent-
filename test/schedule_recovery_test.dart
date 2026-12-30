import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

/// A scheduled turn across a restart, on a database file.
void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('sched'));
  tearDown(() => dir.deleteSync(recursive: true));

  final t = DateTime(2026, 6, 8, 10);

  (Workspace, AgentController, FakeLink) open() {
    final ws = Workspace(sqlite3.open('${dir.path}/creator.sqlite'));
    ws.data['activeOpenClawModel'] = 'antigravity-cli/example';
    final link = FakeLink();
    return (ws, AgentController(workspace: ws, dataDir: dir.path, engine: buildFakeEngine(link), autoStart: false), link);
  }

  Future<void> answer(AgentController bot, FakeLink link) async {
    await (bot.engine as FakeEngine).connect();
    link.onFrame = (f) {
      if (f['method'] == 'chat.send') {
        link.push({'type': 'res', 'id': f['id'], 'ok': true, 'payload': {'runId': 'run-${f['id']}', 'status': 'started'}});
      }
    };
  }

  for (final cadence in ['Once', 'Every day']) {
    test('$cadence: a turn marked started with no saved request runs after restart', () async {
      var (ws, bot, link) = open();
      final job = bot.scheduleTurn(
        title: 'Report', prompt: 'Plan an episode', minute: 540, key: 'home', cadence: cadence,
        asOf: t.subtract(const Duration(hours: 2)),
      );
      // The app closes after the slot was reserved and before the request.
      job
        ..['lastDay'] = '2026-06-08'
        ..['occurrence'] = 'sched-${job['id']}-2026-06-08'
        ..['status'] = 'Dispatching';
      if (cadence == 'Once') job['enabled'] = false;
      ws.save();
      bot.dispose();
      ws.dispose();

      (ws, bot, link) = open();
      final again = bot.schedules.single;
      expect(again['status'], 'Scheduled');
      expect(again['enabled'], true);
      await answer(bot, link);
      await bot.runChecks(t);
      expect(link.sent.where((f) => f['method'] == 'chat.send'), hasLength(1));
      expect(ws.messages('home').where((m) => m['me'] == true), hasLength(1));
      bot.dispose();
      ws.dispose();
    });
  }

  test('A turn whose request was saved is not sent again after restart', () async {
    var (ws, bot, link) = open();
    bot.scheduleTurn(
      title: 'Report', prompt: 'Plan an episode', minute: 540, key: 'home', cadence: 'Every day',
      asOf: t.subtract(const Duration(hours: 2)),
    );
    await answer(bot, link);
    await bot.runChecks(t);
    expect(link.sent.where((f) => f['method'] == 'chat.send'), hasLength(1));
    bot.schedules.single['status'] = 'Dispatching'; // closed before the status was updated
    ws.save();
    bot.dispose();
    ws.dispose();

    (ws, bot, link) = open();
    expect(bot.schedules.single['status'], 'Interrupted · check chat');
    await answer(bot, link);
    await bot.runChecks(t);
    await bot.runChecks(t.add(const Duration(minutes: 5)));
    expect(link.sent.where((f) => f['method'] == 'chat.send'), isEmpty);
    expect(ws.messages('home').where((m) => m['me'] == true), hasLength(1));
    bot.dispose();
    ws.dispose();
  });
}
