// PetState → MascotWorkState / MascotBusinessContext / MascotSignal
// (M2-1 §4.4).
//
// This is an ADAPTER, not a second reducer: `reducePetMood` stays the single
// source of truth for the app's mood (priority, minDisplay, autoReturn,
// doneHold, sleep/wake). We only translate its output into the duo's work
// phase and bump a business version when — and only when — the semantic state
// actually changes, so identical PetStates never churn the runtime.
//
// Honest scope note (audit fact D7): the app only has five real one-shot
// events — PetEventKind.{done, failed, stopped, approval, question}. Signals
// such as `messageSent` / `taskStarted` / `taskPaused` have NO source in the
// codebase and are deliberately NOT invented here.

import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_state.dart';

import 'mascot_behavior.dart';

/// One-shot flavour layered over the current work phase.
enum MascotSignalKind {
  taskCompleted,
  taskFailed,
  taskStopped,
  approvalWaiting,
  userTouched,
  userDragged;

  String get wire => name;
}

class MascotSignal {
  const MascotSignal(this.kind);
  final MascotSignalKind kind;
  @override
  String toString() => 'MascotSignal(${kind.wire})';
}

/// Business metadata the runtime may use for guards/degradation. It is an
/// INTERNAL object and never goes into the duo wire payload (the top-level
/// `PetState.toMap()` already carries it — no second source of truth).
class MascotBusinessContext {
  const MascotBusinessContext({
    this.tier = 0,
    this.active = false,
    this.foreground = true,
    this.quiet = false,
    this.reduceMotion = false,
    this.canStop = false,
    this.size = PetSize.medium,
    this.bodyHeight = 30,
    this.packId = '',
  });

  factory MascotBusinessContext.from(PetState s) => MascotBusinessContext(
    tier: s.tier,
    active: s.active,
    foreground: s.foreground,
    quiet: s.quiet,
    reduceMotion: s.reduceMotion,
    canStop: s.canStop,
    size: s.size,
    bodyHeight: s.bodyHeight,
    packId: s.packId,
  );

  final int tier;
  final bool active;
  final bool foreground;
  final bool quiet;
  final bool reduceMotion;
  final bool canStop;
  final PetSize size;
  final double bodyHeight;
  final String packId;

  @override
  String toString() =>
      'MascotBusinessContext(tier=$tier active=$active fg=$foreground quiet=$quiet '
      'reduceMotion=$reduceMotion canStop=$canStop size=${size.name})';
}

class MascotWorkStateAdapter {
  MascotWorkStateAdapter({MascotBusinessContext context = const MascotBusinessContext()}) : _context = context;

  int _seq = 0;
  PetState? _last;
  MascotBusinessContext _context;

  /// Current business version (workSeq).
  int get workSeq => _seq;

  /// Latest business context.
  MascotBusinessContext get context => _context;

  /// Translates [next] into a work state, or null when nothing semantic
  /// changed (same phase, same tier, same bubble presence).
  MascotWorkState? adapt(PetState next) {
    _context = MascotBusinessContext.from(next);
    final prev = _last;
    _last = next;
    final changed =
        prev == null ||
        prev.state != next.state ||
        prev.tier != next.tier ||
        (prev.bubble != null) != (next.bubble != null);
    if (!changed) return null;
    _seq += 1;
    return MascotWorkState(phase: phaseFor(next.state), sequence: _seq);
  }

  /// Allocates a strictly larger version (used when the runtime re-applies the
  /// latest real state after a transient reaction).
  int nextWorkSeq() {
    _seq += 1;
    return _seq;
  }

  /// PetStateName → duo work phase (audit §4.4 table).
  static MascotWorkPhase phaseFor(PetStateName name) => switch (name) {
    PetStateName.idle || PetStateName.waking => MascotWorkPhase.idle,
    PetStateName.thinking => MascotWorkPhase.thinking,
    PetStateName.working ||
    PetStateName.juggling ||
    PetStateName.sweeping ||
    PetStateName.carrying => MascotWorkPhase.working,
    PetStateName.notification => MascotWorkPhase.notification,
    PetStateName.attention => MascotWorkPhase.celebrating,
    PetStateName.error => MascotWorkPhase.error,
    PetStateName.sleeping => MascotWorkPhase.sleeping,
  };

  /// PetEvent → one-shot signal, for the five kinds that actually exist.
  static MascotSignal? signalFor(PetEvent event) => switch (event.kind) {
    PetEventKind.done => const MascotSignal(MascotSignalKind.taskCompleted),
    PetEventKind.failed => const MascotSignal(MascotSignalKind.taskFailed),
    PetEventKind.stopped => const MascotSignal(MascotSignalKind.taskStopped),
    PetEventKind.approval || PetEventKind.question => const MascotSignal(MascotSignalKind.approvalWaiting),
  };
}
