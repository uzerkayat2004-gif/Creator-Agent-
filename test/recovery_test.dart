import 'dart:io';

import 'package:creator_agent/engine/run_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// Interrupted changes, on a database file that is closed and reopened the way
/// a restart does. The "effect" is a counter the test controls.
void main() {
  late Directory dir;
  late Database db;
  late RunStore store;
  var effects = 0;

  void open() => store = RunStore(db = sqlite3.open('${dir.path}/runs.sqlite'));
  void restart() {
    db.dispose();
    open();
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('recovery');
    effects = 0;
    open();
  });
  tearDown(() {
    db.dispose();
    dir.deleteSync(recursive: true);
  });

  RunInfo attempt([String request = 'r1']) {
    final run = store.accept(requestId: request, thread: 'home', role: 'creator-manager', source: 'chat');
    store.move(run.id, RunState.running);
    return store.find(run.id)!;
  }

  StepStart begin(String run, {Map args = const {'text': 'Film the intro', 'due': '2026-06-09'}, bool changes = true}) =>
      store.beginStep(run: run, tool: changes ? 'ca_add_task' : 'ca_list_tasks', args: args, changes: changes);

  /// Runs the change the way dispatch does and reports whether it was applied.
  bool apply(String run, {Map args = const {'text': 'Film the intro', 'due': '2026-06-09'}}) {
    final step = begin(run, args: args);
    if (step is! StepRun) return false;
    effects++;
    store.endStep(step.stepId, {'ok': true});
    return true;
  }

  test('A crash before the change is recorded lets the retry run it once', () {
    attempt();
    restart();
    expect(store.recover().single.state, RunState.failed);
    expect(apply(attempt().id), isTrue);
    expect(effects, 1);
  });

  test('A crash after the change started but before its result holds every retry', () {
    final first = attempt();
    begin(first.id);
    effects++; // The effect happened, the receipt was never saved.
    restart();
    expect(store.recover().single.state, RunState.needsConfirmation);
    restart();
    expect(store.recover(), isEmpty, reason: 'recovering twice changes nothing');
    expect(store.latest('r1')!.state, RunState.needsConfirmation);
    expect(store.accept(requestId: 'r1', thread: 'home', role: 'creator-manager', source: 'chat').id, first.id);
    expect(effects, 1);
  });

  test('Evidence settles a cut-off change either way, and none leaves it uncertain', () {
    for (final (proof, run, stepState) in [
      (true, RunState.failed, StepState.done),
      (false, RunState.failed, StepState.failed),
      (null, RunState.needsConfirmation, StepState.unknown),
    ]) {
      final request = 'proof-$proof';
      final first = attempt(request);
      final step = begin(first.id);
      restart();
      final seen = <String>[];
      final cut = store.recover(evidence: (id, tool) {
        seen.add('$id $tool');
        return proof;
      });
      expect(seen, ['${step.stepId} ca_add_task']);
      expect(cut.single.state, run, reason: request);
      expect(store.settled.single.state, stepState, reason: request);
      if (run == RunState.needsConfirmation) continue;
      final retry = attempt(request);
      final again = begin(retry.id);
      expect(again, proof == true ? isA<StepReuse>() : isA<StepRun>(), reason: request);
      store.endStep(again.stepId, {'ok': true});
      store.move(retry.id, RunState.failed);
    }
  });

  test('A recovery failure rolls back earlier step decisions and retries cleanly', () {
    final first = attempt();
    store.beginStep(
      run: first.id,
      tool: 'ca_add_task',
      args: const {'text': 'First task'},
      changes: true,
    );
    store.beginStep(
      run: first.id,
      tool: 'ca_add_task',
      args: const {'text': 'Second task'},
      changes: true,
    );
    restart();

    var calls = 0;
    expect(
      () => store.recover(evidence: (_, _) {
        if (++calls == 1) return false;
        throw Exception('closed');
      }),
      throwsA(isA<Exception>()),
    );
    expect(store.find(first.id)!.state, RunState.running);
    expect(store.openChanges(first.id), hasLength(2));
    expect(
      store.openChanges(first.id).every((change) => change.state == StepState.running),
      isTrue,
    );
    expect(store.events(first.id).map((event) => event.kind), isNot(contains('step_failed')));
    expect(store.events(first.id).map((event) => event.kind), isNot(contains('recovered')));

    restart();
    expect(store.recover(evidence: (_, _) => false).single.state, RunState.failed);
    expect(store.find(first.id)!.state, RunState.failed);
    expect(store.openChanges(first.id), isEmpty);
    expect(store.events(first.id).where((event) => event.kind == 'recovered'), hasLength(1));
    final eventCount = store.events(first.id).length;

    restart();
    expect(store.recover(), isEmpty);
    expect(store.events(first.id), hasLength(eventCount));
    expect(store.events(first.id).where((event) => event.kind == 'recovered'), hasLength(1));
  });

  test('A retry made while the stopped attempt is still at work waits, and its late result settles both', () {
    final first = attempt();
    final working = begin(first.id);
    store.move(first.id, RunState.cancelled);
    expect(store.openChanges(first.id).single.state, StepState.running);
    final waiting = begin(attempt().id);
    expect(waiting, isA<StepUncertain>().having((s) => s.underWay, 'underWay', isTrue));
    expect(store.endStep(working.stepId, {'ok': true, 'id': 7}), StepState.done);
    expect(store.endStep(working.stepId, {'ok': false}), isNull, reason: 'a second answer changes nothing');
    expect(store.openChanges(first.id), isEmpty);
    restart();
    store.recover();
    final next = begin(attempt().id);
    expect(next, isA<StepReuse>().having((s) => s.result['id'], 'id', 7));
    expect(store.find(first.id)!.state, RunState.cancelled, reason: 'the late answer did not reopen the run');
  });

  test('A crash after the result was saved reuses it', () {
    final first = attempt();
    expect(apply(first.id), isTrue);
    restart();
    store.recover();
    final step = begin(attempt().id);
    expect(step, isA<StepReuse>());
    expect(effects, 1);
  });

  test('Stopping the chat does not settle a change that was under way', () {
    final first = attempt();
    begin(first.id);
    effects++;
    store.move(first.id, RunState.cancelled);
    // Same process, no restart: the earlier change has no known outcome yet.
    final second = attempt();
    expect(begin(second.id), isA<StepUncertain>());
    expect(store.find(first.id)!.state, RunState.cancelled, reason: 'the chat stays stopped');
    restart();
    store.recover();
    expect(store.latest('r1')!.state, RunState.needsConfirmation);
    expect(() => begin(attempt().id), throwsStateError, reason: 'held until the creator decides');
    expect(effects, 1);
  });

  test('A late result from a stopped attempt settles the change for the retry', () {
    final first = attempt();
    final step = begin(first.id);
    store.move(first.id, RunState.cancelled);
    effects++;
    store.endStep(step.stepId, {'ok': true, 'id': 't1'});
    final again = begin(attempt().id);
    expect(again, isA<StepReuse>());
    expect((again as StepReuse).result['id'], 't1');
    expect(effects, 1);
  });

  test('A failed parent with an unfinished change is still inspected after restart', () {
    final first = attempt();
    begin(first.id);
    effects++;
    store.move(first.id, RunState.failed, error: 'Provider error');
    restart();
    store.recover();
    expect(store.find(first.id)!.uncertain, isTrue);
    expect(begin(attempt().id), isA<StepUncertain>());
  });

  test('Only an informed retry repeats an uncertain change, and only once', () {
    final first = attempt();
    begin(first.id);
    effects++;
    store.move(first.id, RunState.cancelled);
    restart();
    store.recover();
    // Not yet told: a retry cannot clear it.
    expect(store.toldUncertain(first.id), isFalse);
    store.allowRepeat(first.id);
    final second = attempt();
    expect(begin(second.id), isA<StepUncertain>());
    store.note(second.id, 'uncertain_reported', 'ca_add_task');
    store.move(second.id, RunState.failed);
    expect(store.toldUncertain(second.id), isTrue);
    store.allowRepeat(second.id);
    final third = attempt();
    expect(apply(third.id), isTrue);
    store.move(third.id, RunState.failed);
    expect(apply(attempt().id), isFalse, reason: 'the repeat is now a known result');
    expect(effects, 2);
  });

  test('Argument order does not make a new change, different arguments do', () {
    final first = attempt();
    expect(apply(first.id), isTrue);
    store.move(first.id, RunState.failed);
    final second = attempt();
    expect(apply(second.id, args: {'due': '2026-06-09', 'text': 'Film the intro'}), isFalse);
    expect(apply(second.id, args: {'text': 'Film the outro', 'due': '2026-06-09'}), isTrue);
    expect(effects, 2);
  });

  test('An intended second identical action in one attempt runs, and a retry reuses both', () {
    final first = attempt();
    expect(apply(first.id), isTrue);
    expect(apply(first.id), isTrue);
    store.move(first.id, RunState.failed);
    final second = attempt();
    expect(apply(second.id), isFalse);
    expect(apply(second.id), isFalse);
    expect(apply(second.id), isTrue, reason: 'a third was never done');
    expect(effects, 3);
  });

  test('Reads are retried freely', () {
    final first = attempt();
    begin(first.id, changes: false);
    restart();
    expect(store.recover().single.state, RunState.failed);
    expect(begin(attempt().id, changes: false), isA<StepRun>());
  });

  test('A known failure before dispatch can be retried', () {
    final first = attempt();
    final step = begin(first.id) as StepRun;
    store.endStep(step.stepId, {'ok': false, 'error': 'Refused before it started'});
    store.move(first.id, RunState.failed);
    expect(apply(attempt().id), isTrue);
    expect(effects, 1);
  });

  test('Another request with the same arguments is its own change', () {
    expect(apply(attempt('r1').id), isTrue);
    expect(apply(attempt('r2').id), isTrue);
    expect(effects, 2);
  });
}
