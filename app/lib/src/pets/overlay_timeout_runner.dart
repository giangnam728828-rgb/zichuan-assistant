import 'dart:async';

import 'package:flutter/foundation.dart';

/// Package-internal timeout composition helper. It is intentionally not exported
/// from the public pets library surface.
@internal
/// Runs [source] with one timeout timer. Listeners are attached before the timer is created so
/// a timer-creation failure cannot leave an unhandled late error. Completion is finish-once;
/// timer creation/cancel failures and onTimeout throws never escape synchronously.
Future<T> petOverlayRunWithTimeout<T>(
  Future<T> source,
  Duration timeout,
  FutureOr<T> Function() onTimeout, {
  void Function(String diagnostic)? onDiagnostic,
}) {
  final done = Completer<T>();
  var finished = false;
  Timer? timer;

  void cancelTimer() {
    final current = timer;
    timer = null;
    if (current == null) return;
    try {
      current.cancel();
    } catch (_) {
      onDiagnostic?.call('timer_cancel_failed');
    }
  }

  void completeValue(T value) {
    if (!done.isCompleted) done.complete(value);
  }

  void completeError(Object error, StackTrace stack) {
    if (!done.isCompleted) done.completeError(error, stack);
  }

  void timeoutNow() {
    if (finished) return;
    finished = true;
    Future<T>.sync(onTimeout).then(
      (value) {
        cancelTimer();
        completeValue(value);
      },
      onError: (Object error, StackTrace stack) {
        cancelTimer();
        completeError(error, stack);
      },
    );
  }

  // Attach raw success/error listeners before creating the Timer.
  source.then<void>(
    (value) {
      if (finished) return;
      finished = true;
      cancelTimer();
      completeValue(value);
    },
    onError: (Object error, StackTrace stack) {
      if (finished) return;
      finished = true;
      cancelTimer();
      completeError(error, stack);
    },
  );

  try {
    timer = Timer(timeout, timeoutNow);
  } catch (_) {
    timeoutNow();
  }
  return done.future;
}

