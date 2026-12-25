import 'dart:async';

/// Backoff and retry bookkeeping for the silent local engine.
class EngineRestartPolicy {
  EngineRestartPolicy({
    this.maxAttempts = 5,
    this.initialDelay = const Duration(milliseconds: 400),
  });

  final int maxAttempts;
  final Duration initialDelay;
  int failures = 0;

  bool get exhausted => failures >= maxAttempts;

  Duration delayFor(int failureIndex) {
    final shift = failureIndex < 0 ? 0 : (failureIndex > 6 ? 6 : failureIndex);
    return initialDelay * (1 << shift);
  }

  Duration get nextDelay => delayFor(failures);

  void noteFailure() => failures++;

  void noteSuccess() => failures = 0;
}

/// Returns [preferred] or the next free port in a short range.
Future<int?> firstFreePort(
  int preferred,
  Future<bool> Function(int port) inUse, {
  int span = 32,
}) async {
  for (var i = 0; i < span; i++) {
    final port = preferred + i;
    if (port <= 0 || port > 65535) break;
    if (!await inUse(port)) return port;
  }
  return null;
}

/// Runs [start] until it succeeds or [policy] is exhausted.
Future<bool> startEngineWithBackoff({
  required EngineRestartPolicy policy,
  required Future<bool> Function() start,
  Future<void> Function(Duration delay)? wait,
}) async {
  final pause = wait ?? Future<void>.delayed;
  while (!policy.exhausted) {
    if (await start()) {
      policy.noteSuccess();
      return true;
    }
    policy.noteFailure();
    if (policy.exhausted) return false;
    await pause(policy.delayFor(policy.failures - 1));
  }
  return false;
}
