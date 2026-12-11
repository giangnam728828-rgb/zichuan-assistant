// MASCOT-03 §6 — the deterministic projection from runtime state to Q clips.
//
// The runtime stays the ONLY behaviour source: this layer reads
// [MascotSnapshot] and never changes positions, targets, facing or work state.
// It only answers “which already-approved Q clip expresses that state now”, and
// it is pure with respect to time (all deadlines arrive through [update]):
// no Timer, no Ticker, no Random.
//
// Transition rules (任务书 §6 / §6.2):
//   * idle                       → idle_breathe (loop)
//   * start moving, new heading  → turn (front_left/front_right) → start_walk → walk
//   * keep moving                → walk (frozen walk-v2, loop)
//   * stop moving                → stop_walk → idle_breathe
//   * real tap (stage gesture)   → tap (one-shot) → base
//   * real long press (touch)    → touch (one-shot) → base
//   * drag start                 → drag_lift (held on its last frame)
//   * release with a flick       → drag_lift kept while the runtime coasts,
//                                  drag_land once when the coast finishes
//   * drag end                   → drag_land → base
//   * drag cancel                → base directly (no wrong landing pose)
//   * any action without Q art   → idle_breathe as the safe base pose
//
// The last rule is a *base pose* fallback, never a disguise: walk frames are
// never used for idle/work/error, and work/error are never mapped to tap/wave.

import 'mascot_actor.dart';
import 'mascot_ids.dart';
import 'mascot_snapshot.dart';
import 'q_sequence_animation.dart';

/// Why a Q command was issued (tests, logs, the stage's debug overlay).
enum QActionReason {
  baseIdle,
  turn,
  startWalk,
  walking,
  stopWalk,
  tap,
  touch,
  dragLift,
  dragLand,
}

/// One Q playback instruction for one actor.
class QActionCommand {
  const QActionCommand({
    required this.actor,
    required this.action,
    required this.facing,
    required this.loop,
    required this.reason,
    this.fallbackFrom,
  });

  final MascotActorId actor;

  /// Q action id (`idle_breathe`, `walk`, `turn`, …).
  final String action;
  final MascotFacing facing;
  final bool loop;
  final QActionReason reason;

  /// The canonical runtime action that had no Q art and fell back to
  /// [action] (null when the command expresses the runtime action directly).
  final String? fallbackFrom;

  @override
  String toString() =>
      'QActionCommand(${actor.name} $action/${facing.name} loop=$loop ${reason.name}'
      '${fallbackFrom == null ? '' : ' from=$fallbackFrom'})';
}

enum _Cue { none, tap, touch, dragStart, flingStart, flingEnd, dragEnd, dragCancel }

enum _Phase { none, turn, startWalk, walk, stopWalk, tap, touch, dragLift, dragFling, dragLand }

class _Track {
  _Phase phase = _Phase.none;

  /// P0-2 D4: the release was a flick and the runtime still owns the coast.
  /// `drag_land` must wait for [QActionProjector.cueFlingEnd], never fire on the
  /// release frame.
  bool flinging = false;
  int phaseEndMs = 0;
  bool moving = false;
  MascotFacing? facing;
  MascotFacing? lastMoveFacing;
  bool dragActive = false;
  _Cue cue = _Cue.none;
  bool pendingStartWalk = false;
  String lastKey = '';

  /// Latest canonical action, for the “no Q art” diagnostics on the command.
  String? currentAction;

  void reset() {
    phase = _Phase.none;
    phaseEndMs = 0;
    moving = false;
    facing = null;
    lastMoveFacing = null;
    dragActive = false;
    cue = _Cue.none;
    pendingStartWalk = false;
    lastKey = '';
    currentAction = null;
  }
}

/// Deterministic stage-side transition planner (see the file header).
class QActionProjector {
  QActionProjector({required this.library});

  final QAnimationLibrary library;

  final Map<MascotActorId, _Track> _tracks = {
    for (final id in MascotActorId.values) id: _Track(),
  };

  int _pausedAtMs = 0;

  // -- real gesture cues (the stage forwards its own input handlers) ---------

  /// A completed tap on this actor's hit region.
  void cueTap(MascotActorId id) => _tracks[id]!.cue = _Cue.tap;

  /// A long press (抚摸/按住) on this actor.
  void cueTouch(MascotActorId id) => _tracks[id]!.cue = _Cue.touch;

  /// The runtime accepted a drag transaction and the gesture started.
  void cueDragStart(MascotActorId id) => _tracks[id]!.cue = _Cue.dragStart;

  /// P0-2 D4: the release was a fast flick. The lift pose is kept while the
  /// runtime coasts; exactly one `drag_land` follows [cueFlingEnd].
  void cueFlingStart(MascotActorId id) => _tracks[id]!.cue = _Cue.flingStart;

  /// The coast finished (the actor's move is gone). Plays `drag_land` once.
  void cueFlingEnd(MascotActorId id) => _tracks[id]!.cue = _Cue.flingEnd;

  /// The drag ended normally (token consumed by the runtime).
  void cueDragEnd(MascotActorId id) => _tracks[id]!.cue = _Cue.dragEnd;

  /// The drag was cancelled: safe recovery, never a landing pose.
  void cueDragCancel(MascotActorId id) => _tracks[id]!.cue = _Cue.dragCancel;

  /// Freezes every phase deadline; [update] is not called while paused.
  void pause(int nowMs) => _pausedAtMs = nowMs;

  /// Shifts deadlines by the paused span so resuming neither jumps nor replays.
  void resume(int nowMs) {
    if (_pausedAtMs == 0) return;
    final delta = nowMs - _pausedAtMs;
    if (delta > 0) {
      for (final t in _tracks.values) {
        if (t.phaseEndMs > 0) t.phaseEndMs += delta;
      }
    }
    _pausedAtMs = 0;
  }

  /// One deterministic tick. Returns the commands the stage should hand to the
  /// animation controller (empty when nothing changed).
  List<QActionCommand> update(MascotSnapshot snapshot, int nowMs) {
    final out = <QActionCommand>[];
    for (final id in MascotActorId.values) {
      final t = _tracks[id]!;
      final a = snapshot.actor(id);
      final moving = a.state == MascotActorState.moving && a.movement != null;
      final facing = a.facing;
      t.currentAction = a.currentAction;

      // 1) Gesture cues win over ambient state, except an in-flight drag lift.
      if (t.cue != _Cue.none) {
        final cue = t.cue;
        t.cue = _Cue.none;
        switch (cue) {
          case _Cue.dragStart:
            t.dragActive = true;
            t.pendingStartWalk = false;
            _startOneShot(t, id, 'drag_lift', facing, _Phase.dragLift, out, QActionReason.dragLift, nowMs);
            t.moving = moving;
            t.facing = facing;
            continue;
          case _Cue.flingStart:
            // Keep holding: the lift frame stays on screen while the runtime
            // coasts, so a flick never looks like a landing mid-air.
            t.flinging = t.dragActive;
            t.phase = t.dragActive ? _Phase.dragFling : t.phase;
            t.moving = moving;
            t.facing = facing;
            if (t.dragActive) continue;
          case _Cue.flingEnd:
            if (t.dragActive) {
              t.dragActive = false;
              t.flinging = false;
              _startOneShot(t, id, 'drag_land', facing, _Phase.dragLand, out, QActionReason.dragLand, nowMs);
              t.moving = moving;
              t.facing = facing;
              continue;
            }
            t.flinging = false;
          case _Cue.dragEnd:
            if (t.dragActive) {
              t.dragActive = false;
              t.flinging = false;
              _startOneShot(t, id, 'drag_land', facing, _Phase.dragLand, out, QActionReason.dragLand, nowMs);
              t.moving = moving;
              t.facing = facing;
              continue;
            }
          case _Cue.dragCancel:
            if (t.dragActive) {
              t.dragActive = false;
              t.flinging = false;
              t.phase = _Phase.none;
              _emitBase(id, t, moving, facing, out, force: true);
              t.moving = moving;
              t.facing = facing;
              continue;
            }
          case _Cue.tap:
            if (!moving && !t.dragActive) {
              _startOneShot(t, id, 'tap', facing, _Phase.tap, out, QActionReason.tap, nowMs);
              t.moving = moving;
              t.facing = facing;
              continue;
            }
          case _Cue.touch:
            if (!moving && !t.dragActive) {
              _startOneShot(t, id, 'touch', facing, _Phase.touch, out, QActionReason.touch, nowMs);
              t.moving = moving;
              t.facing = facing;
              continue;
            }
          case _Cue.none:
            break;
        }
      }

      // 2) A lifted actor stays on drag_lift's last frame until it lands.
      if (t.dragActive) {
        t.moving = moving;
        t.facing = facing;
        continue;
      }

      // 3) One-shot phases finish on their own deadline; no timer is created.
      if (_isOneShot(t.phase) && nowMs < t.phaseEndMs) {
        t.moving = moving;
        t.facing = facing;
        continue;
      }

      if (t.phase == _Phase.turn && nowMs >= t.phaseEndMs) {
        // Turn is the lead-in of a walk start; the pending step follows here.
        t.phase = _Phase.none;
        if (t.pendingStartWalk && moving) {
          t.pendingStartWalk = false;
          _startOneShot(t, id, 'start_walk', facing, _Phase.startWalk, out, QActionReason.startWalk, nowMs);
          t.moving = true;
          t.facing = facing;
          t.lastMoveFacing = facing;
          continue;
        }
        t.pendingStartWalk = false;
      }

      if (t.phase == _Phase.startWalk && nowMs >= t.phaseEndMs) {
        t.phase = _Phase.walk;
        _emit(id, t, 'walk', facing, reason: QActionReason.walking, out);
      }

      if (t.phase == _Phase.stopWalk && nowMs >= t.phaseEndMs) {
        t.phase = _Phase.none;
      }

      if (t.phase == _Phase.dragLand && nowMs >= t.phaseEndMs) {
        t.phase = _Phase.none;
      }

      if (_isOneShot(t.phase) && nowMs >= t.phaseEndMs) {
        // tap / touch / stop_walk / drag_land finished → base pose below.
        t.phase = _Phase.none;
      }

      // A still-running turn must not be mistaken for “coming back from a
      // tap/stop while moving”; its own deadline above is the only exit.
      if (t.phase == _Phase.turn) {
        t.moving = moving;
        t.facing = facing;
        continue;
      }

      // 4) Movement transitions.
      if (moving && !t.moving) {
        final needsTurn = t.lastMoveFacing != facing && library.hasAction(id, 'turn');
        if (needsTurn) {
          t.phase = _Phase.turn;
          t.phaseEndMs = nowMs + _msOf(id, 'turn', facing);
          t.pendingStartWalk = true;
          _emit(id, t, 'turn', facing, reason: QActionReason.turn, out);
        } else {
          _startOneShot(t, id, 'start_walk', facing, _Phase.startWalk, out, QActionReason.startWalk, nowMs);
          t.lastMoveFacing = facing;
        }
        t.moving = true;
        t.facing = facing;
        continue;
      }

      if (!moving && t.moving) {
        final dir = t.lastMoveFacing ?? facing;
        _startOneShot(t, id, 'stop_walk', dir, _Phase.stopWalk, out, QActionReason.stopWalk, nowMs);
        t.moving = false;
        t.facing = facing;
        continue;
      }

      if (moving && t.moving) {
        if (t.phase != _Phase.startWalk && t.phase != _Phase.walk) {
          // Coming back from a tap/stop phase while still moving.
          t.phase = _Phase.walk;
          _emit(id, t, 'walk', facing, reason: QActionReason.walking, out);
        } else if (t.phase == _Phase.walk && t.facing != facing) {
          _emit(id, t, 'walk', facing, reason: QActionReason.walking, out);
        }
        t.facing = facing;
        continue;
      }

      // 5) Standing still: base idle, no turn on ambient facing changes
      //    (turn is the front → side lead-in of a walk, per the asset spec).
      _emitBase(id, t, moving, facing, out);
      t.moving = moving;
      t.facing = facing;
    }
    return out;
  }

  /// Forgets every phase (stage pause/teardown) without touching the runtime.
  void reset() {
    for (final t in _tracks.values) {
      t.reset();
    }
    _pausedAtMs = 0;
  }

  static bool _isOneShot(_Phase p) =>
      p == _Phase.tap || p == _Phase.touch || p == _Phase.startWalk || p == _Phase.stopWalk || p == _Phase.dragLand;

  void _startOneShot(
    _Track t,
    MascotActorId id,
    String action,
    MascotFacing facing,
    _Phase phase,
    List<QActionCommand> out,
    QActionReason reason,
    int nowMs,
  ) {
    final ms = _msOf(id, action, facing);
    if (ms <= 0) {
      // No art for this transition: leave the phase empty; the next tick's
      // normal transition pass (which already knows the current moving state)
      // picks the correct base pose.
      t.phase = _Phase.none;
      return;
    }
    t.phase = phase;
    t.phaseEndMs = nowMs + ms;
    _emit(id, t, action, facing, reason: reason, out);
  }

  void _emitBase(
    MascotActorId id,
    _Track t,
    bool moving,
    MascotFacing facing,
    List<QActionCommand> out, {
    bool force = false,
  }) {
    if (moving) {
      t.phase = _Phase.walk;
      _emit(id, t, 'walk', facing, reason: QActionReason.walking, out);
      return;
    }
    t.phase = _Phase.none;
    _emit(
      id,
      t,
      'idle_breathe',
      facing,
      reason: QActionReason.baseIdle,
      out,
      force: force,
      fallbackFrom: _fallbackSource(t),
    );
  }

  /// Records which runtime action had no dedicated Q art (only when it is not
  /// one of the neutral idle variants — those are the base pose already).
  String? _fallbackSource(_Track t) {
    final canonical = t.currentAction;
    if (canonical == null) return null;
    if (canonical == MascotActions.idleBreathe || canonical == MascotActions.idleBlink) return null;
    if (canonical == MascotActions.moveWalk) return null;
    return canonical;
  }

  int _msOf(MascotActorId id, String action, MascotFacing facing) =>
      library.clip(id, action, facing)?.totalMs ?? 0;

  void _emit(
    MascotActorId id,
    _Track t,
    String action,
    MascotFacing facing,
    List<QActionCommand> out, {
    required QActionReason reason,
    String? fallbackFrom,
    bool force = false,
  }) {
    // Manifest is the single authority for `loop`; the controller rejects a
    // mismatch, so the projector must take the value from the same clip table.
    final clip = library.clip(id, action, facing);
    if (clip == null) return;
    final key = '$action/${facing.name}';
    if (!force && t.lastKey == key) return;
    t.lastKey = key;
    out.add(
      QActionCommand(
        actor: id,
        action: action,
        facing: facing,
        loop: clip.loop,
        reason: reason,
        fallbackFrom: fallbackFrom,
      ),
    );
  }
}
