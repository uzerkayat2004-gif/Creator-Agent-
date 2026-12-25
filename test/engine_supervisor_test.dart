import 'package:creator_agent/engine_supervisor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('engine restart policy backs off and stops after the retry budget', () {
    final policy = EngineRestartPolicy(
      maxAttempts: 4,
      initialDelay: const Duration(milliseconds: 100),
    );
    expect(policy.delayFor(0), const Duration(milliseconds: 100));
    expect(policy.delayFor(1), const Duration(milliseconds: 200));
    expect(policy.delayFor(2), const Duration(milliseconds: 400));
    expect(policy.exhausted, isFalse);
    policy.noteFailure();
    policy.noteFailure();
    policy.noteFailure();
    policy.noteFailure();
    expect(policy.exhausted, isTrue);
    policy.noteSuccess();
    expect(policy.failures, 0);
    expect(policy.exhausted, isFalse);
  });

  test('free port picker skips a taken preferred port', () async {
    final taken = {19489, 19490};
    final port = await firstFreePort(19489, (candidate) async => taken.contains(candidate));
    expect(port, 19491);
  });

  test('auto-start retries with backoff and reports failure after the budget', () async {
    final policy = EngineRestartPolicy(
      maxAttempts: 3,
      initialDelay: const Duration(milliseconds: 1),
    );
    var calls = 0;
    final waits = <Duration>[];
    final ok = await startEngineWithBackoff(
      policy: policy,
      start: () async {
        calls++;
        return calls >= 3;
      },
      wait: (delay) async => waits.add(delay),
    );
    expect(ok, isTrue);
    expect(calls, 3);
    expect(waits, [
      const Duration(milliseconds: 1),
      const Duration(milliseconds: 2),
    ]);
    expect(policy.failures, 0);

    final failed = EngineRestartPolicy(
      maxAttempts: 2,
      initialDelay: const Duration(milliseconds: 1),
    );
    final started = await startEngineWithBackoff(
      policy: failed,
      start: () async => false,
      wait: (_) async {},
    );
    expect(started, isFalse);
    expect(failed.exhausted, isTrue);
  });
}
