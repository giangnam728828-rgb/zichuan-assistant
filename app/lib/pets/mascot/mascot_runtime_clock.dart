// Sparse scheduling for the mascot runtime (M2-1 §4.3 / §7).
//
// ONE timer, always armed for the *earliest* interesting instant: the next
// behaviour check, the nearest movement ETA, or the end of a running pair
// action. Nothing is armed when there is nothing to wait for, so a resting duo
// costs zero CPU and publishes nothing.
//
// The clock is passive: it never ticks by itself, it only fires the callback
// the runtime gave it. Time itself comes from [nowMs], injectable so tests can
// drive it without sleeping.

import 'dart:async';

/// Wall-clock source, epoch milliseconds.
typedef MascotNowMs = int Function();

/// A cancellable timer handle (lets tests substitute a fake).
abstract class MascotTimer {
  void cancel();
}

/// Creates a timer that fires [fire] after [delay].
typedef MascotTimerFactory = MascotTimer Function(Duration delay, void Function() fire);

class _RealMascotTimer implements MascotTimer {
  _RealMascotTimer(this._timer);
  final Timer _timer;
  @override
  void cancel() => _timer.cancel();
}

MascotTimer _defaultTimerFactory(Duration delay, void Function() fire) => _RealMascotTimer(Timer(delay, fire));

/// Single-timer scheduler. All times are epoch milliseconds.
class MascotRuntimeClock {
  MascotRuntimeClock({required this.nowMs, MascotTimerFactory? timerFactory})
    : _timerFactory = timerFactory ?? _defaultTimerFactory;

  /// Upper bound on a single wait (24 h). Longer gaps are re-armed when the
  /// clamped timer fires, which also keeps Duration arithmetic well away from
  /// overflow on pathological clocks.
  static const int maxDelayMs = 24 * 60 * 60 * 1000;

  final MascotNowMs nowMs;
  final MascotTimerFactory _timerFactory;

  /// Called when the armed instant is reached.
  void Function()? onDue;

  MascotTimer? _timer;
  int? _scheduledForMs;

  /// The instant this clock is currently armed for, or null.
  int? get scheduledForMs => _scheduledForMs;

  bool get isArmed => _timer != null;

  /// Arms the single timer for [dueMs]; null disarms it.
  void scheduleAt(int? dueMs) {
    _cancel();
    if (dueMs == null) return;
    var delay = dueMs - nowMs();
    if (delay < 0) delay = 0;
    if (delay > maxDelayMs) delay = maxDelayMs;
    _scheduledForMs = dueMs;
    _timer = _timerFactory(Duration(milliseconds: delay), () {
      _timer = null;
      _scheduledForMs = null;
      onDue?.call();
    });
  }

  void cancel() => _cancel();

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _scheduledForMs = null;
  }

  void dispose() {
    _cancel();
    onDue = null;
  }
}

/// Default wall clock (epoch ms).
int mascotWallClockMs() => DateTime.now().millisecondsSinceEpoch;
