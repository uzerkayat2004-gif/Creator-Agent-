import 'dart:async';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/background_scheduler.dart';
import 'package:creator_agent/engine/run_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'device caps both lanes, reserving the next render for interactive work',
    () async {
      var interactive = false;
      final scheduler = BackgroundScheduler(
        paused: () => false,
        interactiveBusy: () => interactive,
      );
      final events = <String>[];
      final firstRender = Completer<void>(), firstResearch = Completer<void>();
      const render = DeviceWork.render, research = DeviceWork.research;
      final a = scheduler.run(render, () {
        events.add('render 1');
        return firstRender.future;
      });
      final b = scheduler.run(research, () {
        events.add('research 1');
        return firstResearch.future;
      });
      final c = scheduler.run(render, () async => events.add('render 2'));
      final d = scheduler.run(research, () async => events.add('research 2'));
      final e = scheduler.run(
        render,
        () async => events.add('interactive'),
        interactive: true,
      );
      await Future<void>.delayed(Duration.zero);
      expect(events, ['render 1', 'research 1']);
      interactive = true;
      firstRender.complete();
      firstResearch.complete();
      await Future.wait([a, b, e]);
      expect(events, ['render 1', 'research 1', 'interactive']);
      interactive = false;
      scheduler.wake();
      await Future.wait([c, d]);
      expect(events, [
        'render 1',
        'research 1',
        'interactive',
        'research 2',
        'render 2',
      ]);
    },
  );

  for (final close in [false, true]) {
    test(
      'pause/closure drops queued and late callbacks (close=$close)',
      () async {
        var paused = false;
        final scheduler = BackgroundScheduler(
          paused: () => paused,
          interactiveBusy: () => false,
        );
        final entered = Completer<void>(), write = Completer<void>();
        final commits = <String>[];
        final first = scheduler
            .run(DeviceWork.render, () {
              entered.complete();
              return write.future;
            })
            .then((_) => commits.add('late version'));
        final second = scheduler.run(
          DeviceWork.render,
          () async => commits.add('queued version'),
        );
        final checks = Future.wait([
          expectLater(first, throwsA(isA<DeviceWorkStopped>())),
          expectLater(second, throwsA(isA<DeviceWorkStopped>())),
        ]);
        await entered.future;
        paused = true;
        scheduler.invalidate(close: close);
        await expectLater(
          scheduler.run(DeviceWork.render, () async {}),
          throwsA(isA<DeviceWorkStopped>()),
        );
        paused = false;
        scheduler.wake();
        write.complete();
        await checks;
        expect(commits, isEmpty);
      },
    );
  }

  test(
    'duplicate schedules coalesce; missed work does not flood on resume',
    () async {
      final dir = (Directory('build')..createSync()).createTempSync('w11-');
      final ws = Workspace(sqlite3.openInMemory());
      final ctrl = AgentController(
        workspace: ws,
        dataDir: dir.path,
        autoStart: false,
      );
      addTearDown(() {
        ctrl.dispose();
        ws.dispose();
        dir.deleteSync(recursive: true);
      });
      ws.data['activeOpenClawModel'] = 'antigravity-cli/example';
      final at = DateTime(2026, 8, 3, 8);
      Data schedule() => ctrl.scheduleTurn(
        title: 'Report',
        prompt: 'Plan an episode',
        minute: 540,
        key: 'home',
        cadence: 'Every day',
        asOf: at,
      );
      final job = schedule();
      expect(schedule(), same(job));
      await ctrl.pauseAll();
      await ctrl.runChecks(at.add(const Duration(days: 3, hours: 2)));
      ctrl.resumeAll(at.add(const Duration(days: 3, hours: 2)));
      expect(ctrl.schedules, hasLength(1));
      expect(job['status'], 'Skipped while paused');
      expect(ws.messages('home').where((m) => m['me'] == true), isEmpty);
    },
  );

  test('recovery distinguishes interrupted changes from a waiting device', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final runs = RunStore(db);
    RunInfo request(String id) => runs.accept(
      requestId: id,
      thread: 'home',
      role: 'creator-manager',
      source: 'phone',
    );
    final waiting = request('offline');
    expect(runs.move(waiting.id, RunState.running), isTrue);
    expect(runs.move(waiting.id, RunState.waitingForDevice), isTrue);
    final writing = request('write');
    expect(runs.move(writing.id, RunState.running), isTrue);
    runs.beginStep(
      run: writing.id,
      tool: 'ca_assemble_timeline',
      args: {},
      changes: true,
    );
    final restarted = RunStore(db);
    restarted.recover();
    expect(restarted.find(waiting.id)!.state, RunState.waitingForDevice);
    expect(restarted.find(writing.id)!.state, RunState.needsConfirmation);
  });
}
