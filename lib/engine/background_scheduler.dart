import 'dart:async';

enum DeviceWork { research, render }

final class DeviceWorkStopped implements Exception {
  const DeviceWorkStopped();
}

class BackgroundScheduler {
  BackgroundScheduler({
    required bool Function() paused,
    required bool Function() interactiveBusy,
  }) : _paused = paused,
       _interactiveBusy = interactiveBusy;

  final bool Function() _paused, _interactiveBusy;
  final _active = <DeviceWork>{};
  final _queued = <_Reservation>[];
  var _epoch = 0;
  var _closed = false;
  int get epoch => _epoch;

  void invalidate({bool close = false}) {
    _epoch++;
    _closed |= close;
    for (final wait in _queued.toList()) {
      _queued.remove(wait);
      wait.start.completeError(const DeviceWorkStopped());
    }
  }

  void wake() {
    if (_paused() || _closed) return;
    for (final kind in DeviceWork.values) {
      if (_active.contains(kind)) continue;
      final matching = _queued.where((r) => r.kind == kind);
      final next =
          matching.where((r) => r.interactive).firstOrNull ??
          (_interactiveBusy() ? null : matching.firstOrNull);
      if (next == null) continue;
      _queued.remove(next);
      _active.add(kind);
      next.start.complete();
    }
  }

  Future<T> run<T>(
    DeviceWork kind,
    Future<T> Function() work, {
    bool interactive = false,
  }) async {
    if (_closed || _paused()) throw const DeviceWorkStopped();
    final attempt = epoch;
    final reservation = _Reservation(kind, interactive);
    _queued.add(reservation);
    wake();
    await reservation.start.future;
    try {
      if (epoch != attempt || _paused()) throw const DeviceWorkStopped();
      final result = await work();
      if (epoch != attempt || _paused()) throw const DeviceWorkStopped();
      return result;
    } finally {
      _active.remove(kind);
      wake();
    }
  }
}

class _Reservation {
  _Reservation(this.kind, this.interactive);
  final DeviceWork kind;
  final bool interactive;
  final start = Completer<void>();
}
