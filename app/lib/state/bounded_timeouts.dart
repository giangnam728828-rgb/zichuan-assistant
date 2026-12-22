// Bounded waits whose timers are cancelled when their owner is disposed. Plain
// `Future.timeout` timers outlive a disposed ProviderContainer and trigger
// pending-timer failures in widget tests (and needless callbacks in the app).

import 'dart:async';

class BoundedTimeouts {
  final Set<Timer> _timers = <Timer>{};

  Future<T> run<T>(Future<T> Function() action, Duration limit, FutureOr<T> Function() onTimeout) {
    final done = Completer<T>();
    late final Timer timer;
    timer = Timer(limit, () {
      _timers.remove(timer);
      Future<T>.sync(onTimeout).then(
        (value) {
          if (!done.isCompleted) done.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          if (!done.isCompleted) done.completeError(error, stack);
        },
      );
    });
    _timers.add(timer);
    Future<T>.sync(action).then(
      (value) {
        timer.cancel();
        _timers.remove(timer);
        if (!done.isCompleted) done.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        timer.cancel();
        _timers.remove(timer);
        if (!done.isCompleted) done.completeError(error, stack);
      },
    );
    return done.future;
  }

  void cancelAll() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
  }
}
