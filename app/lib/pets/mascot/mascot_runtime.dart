// The production mascot runtime (M2-1 §4): ONE place that owns the director,
// the clock, the snapshot publisher and the business-state adapter.
//
// Invariants this class exists to guarantee:
//   * There is exactly one behaviour brain. Surfaces subscribe; they never
//     construct their own director.
//   * Movement is absolute-time, so a sparse tick is always correct and a
//     resting duo schedules nothing (zero CPU).
//   * Three identifiers never mix: `workSeq` gates business state,
//     `snapshotSeq` orders snapshots, `runtimeEpoch` invalidates a whole
//     lifetime at once.
//   * Every state change that depends on "where is the actor right now"
//     resolves the landing point FIRST (§4.3).
//
// Nothing here renders and nothing here knows about Flutter widgets: the
// in-app stage and the Android overlay are later sub-stages that merely
// consume the published snapshot.

import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:dsh_app/pets/pet_state.dart';

import 'mascot_behavior.dart';
import 'mascot_director.dart';
import 'mascot_ids.dart';
import 'mascot_interaction.dart';
import 'mascot_runtime_clock.dart';
import 'mascot_snapshot.dart';
import 'mascot_snapshot_publisher.dart';
import 'mascot_viewport.dart';
import 'mascot_work_state_adapter.dart';
import 'mascot_world.dart';

class MascotRuntime {
  MascotRuntime({
    required this.world,
    MascotRuntimeClock? clock,
    MascotSnapshotPublisher? publisher,
    MascotWorkStateAdapter? adapter,
    MascotAutonomyPrefs prefs = const MascotAutonomyPrefs(),
    MascotPlanner? planner,
    MascotNowMs? nowMs,
    math.Random? random,
    int? runtimeEpoch,
  }) : _now = nowMs ?? mascotWallClockMs,
       _epoch = runtimeEpoch ?? _newEpoch(),
       adapter = adapter ?? MascotWorkStateAdapter() {
    _clock = clock ?? MascotRuntimeClock(nowMs: _now);
    _publisher = publisher ?? MascotSnapshotPublisher(runtimeEpoch: _epoch);
    _director = MascotDirector(
      world: world,
      prefs: prefs,
      random: random,
      planner: planner ?? planMascotBehavior,
      runtimeEpoch: _epoch,
    );
    _clock.onDue = _onClockDue;
  }

  /// Logical world the director works in. Its `bounds` never change; surface
  /// geometry arrives as restrictions via [bindViewport].
  final MascotWorld world;

  /// Business-state adapter (workSeq owner).
  final MascotWorkStateAdapter adapter;

  final MascotNowMs _now;
  final int _epoch;

  late final MascotRuntimeClock _clock;
  late final MascotSnapshotPublisher _publisher;
  late final MascotDirector _director;

  MascotViewport? _viewport;

  /// Last geometry ever bound, remembered across an unbind so that
  /// "unbind → rebind with different geometry" is still recognised as a real
  /// geometry change (review P1-1.1).
  MascotViewport? _lastViewport;

  bool _running = false;

  /// Latest real (non-transient) work state, re-applied after a reaction.
  MascotWorkState? _realWork;

  /// Deadline of the transient reaction currently showing, if any.
  int? _signalUntilMs;

  int get runtimeEpoch => _epoch;
  MascotRuntimeClock get clock => _clock;
  MascotSnapshotPublisher get publisher => _publisher;
  MascotDirector get director => _director;
  MascotViewport? get viewport => _viewport;
  bool get isRunning => _running;
  MascotBusinessContext get businessContext => adapter.context;
  MascotSnapshot? get lastSnapshot => _publisher.last;

  // -- lifecycle ------------------------------------------------------------

  /// Arms the clock and publishes the first snapshot.
  void start() {
    if (_running) return;
    _running = true;
    tickNow();
  }

  /// Stops scheduling but keeps state (surface hidden, app backgrounded).
  void stop() {
    _running = false;
    _clock.scheduleAt(null);
  }

  void dispose() {
    stop();
    _clock.dispose();
  }

  void addListener(void Function(MascotSnapshot) fn) => _publisher.addListener(fn);

  void removeListener(void Function(MascotSnapshot) fn) => _publisher.removeListener(fn);

  // -- surface binding ------------------------------------------------------

  /// Binds (or unbinds) the surface geometry. Null means "no surface": the
  /// restrictions are cleared and the duo keeps its logical state untouched.
  ///
  /// This is the runtime half of the §5.5 six-step rebind: hand the viewport's
  /// **already size-expanded** foot-blocked rects to the world (never as
  /// ordinary obstacles — that would expand the actor twice), then let the
  /// director clamp/resolve everyone without resetting identity or behaviour.
  void bindViewport(MascotViewport? next) {
    // Unbind: the surface goes away — display-only, and *nothing else*.
    //
    // Review P1-1 (round 4): the previous version also switched the world back
    // to `obstacle` semantics and re-ran applySurfaceChange, which silently
    // re-positioned actors (e.g. a foot-legal (0,0) became (28,36)) and could
    // clear targets/movement. A disappearing surface must not touch logical
    // positions, movement specs or the running interaction.
    //
    // So: keep `foot-point` semantics and merely drop the surface's blocked
    // regions; do not resolve, clamp, interrupt or republish.
    if (next == null) {
      _viewport = null;
      _director.setViewport(null);
      world.applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(const []));
      return;
    }

    // Compare against the last geometry we ever had — not against the current
    // one, which is null right after an unbind.
    final remembered = _lastViewport;
    final firstBind = remembered == null;
    final sameGeometry = remembered != null && remembered.sameGeometryAs(next);
    _viewport = next;
    _lastViewport = next;
    _director.setViewport(next);

    // Always (re)apply restrictions: an unbind cleared them.
    world.applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(next.forbiddenLogical()));

    // Interrupt only on a genuine geometry change:
    //   first bind                → no
    //   identical geometry rebind → no
    //   different geometry (even after an unbind, or direct swap) → yes
    _director.applySurfaceChange(_now(), interruptInteraction: !firstBind && !sameGeometry);
    _requestTick();
  }

  // -- business state -------------------------------------------------------

  /// Feeds a fresh [PetState]; no-op when nothing semantic changed.
  void applyPetState(PetState next) {
    final adapted = adapter.adapt(next);
    if (adapted == null) return;
    _realWork = adapted;
    // A busy phase must win immediately; otherwise keep a running reaction
    // until its deadline and re-apply this state afterwards.
    if (_signalUntilMs != null && !adapted.phase.busy) {
      _requestTick();
      return;
    }
    _signalUntilMs = null;
    if (!_director.applyWork(adapted, nowMs: _now())) {
      // An externally supplied work state may have pushed the version higher
      // than the adapter's counter; retry once with a strictly larger one.
      _director.applyWork(
        MascotWorkState(phase: adapted.phase, sequence: _nextSeq()),
        nowMs: _now(),
      );
    }
    _requestTick();
  }

  /// Applies a work state directly (tests, overlay actions, manual probes).
  bool applyWork(MascotWorkState next) {
    final accepted = _director.applyWork(next, nowMs: _now());
    if (!accepted) return false;
    _realWork = next;
    _signalUntilMs = null;
    _requestTick();
    return true;
  }

  /// Shows a short reaction on top of the current real state.
  ///
  /// Only the signals that have a genuine source are supported (see the
  /// adapter): done/failed/stopped/approval-waiting. Touch/drag are handled by
  /// the gesture methods directly.
  void applySignal(MascotSignal signal) {
    final phase = _phaseForSignal(signal.kind);
    if (phase == null) return;
    if (!_director.applyWork(
      MascotWorkState(phase: phase, sequence: _nextSeq()),
      nowMs: _now(),
    ))
      return;
    _signalUntilMs = _now() + _durationForSignal(signal.kind);
    _requestTick();
  }

  void setPaused(bool paused) {
    _director.setPaused(paused, nowMs: _now());
    if (paused) {
      _clock.scheduleAt(null);
    } else {
      _requestTick();
    }
  }

  // -- gestures (surface px in, logical state out) --------------------------

  void handleTap(MascotActorId id) {
    final now = _now();
    _director.resolveTo(now);
    _director.stampAction(id, now);
    _requestTick();
  }

  void handleDragStart(MascotActorId id) {
    final now = _now();
    _director.resolveTo(now);
    _director.stopActor(id, _director.actor(id).position);
    _requestTick();
  }

  void handleDragUpdate(MascotActorId id, Offset surfacePx) {
    final vp = _viewport;
    if (vp == null) return;
    _director.stopActor(id, vp.toLogical(surfacePx));
    _requestTick();
  }

  void handleDragEnd(MascotActorId id, Offset surfacePx) {
    final vp = _viewport;
    final now = _now();
    if (vp != null) {
      _director.stopActor(id, vp.toLogical(surfacePx));
    }
    _director.stampAction(id, now);
    _requestTick();
  }

  // -- ticking --------------------------------------------------------------

  /// Runs one full tick now, publishes if the decision content changed, and
  /// re-arms the single timer.
  MascotSnapshot tickNow() {
    final now = _now();
    _expireTransient(now);
    final raw = _director.tick(now);
    final out = _publisher.publish(raw, force: _publisher.snapshotSeq == 0);
    _schedule();
    return out;
  }

  void _onClockDue() {
    if (!_running) return;
    tickNow();
  }

  void _requestTick() => tickNow();

  void _expireTransient(int now) {
    final until = _signalUntilMs;
    if (until == null || now < until) return;
    _signalUntilMs = null;
    // No real state yet: fall back to idle rather than getting stuck in the
    // reaction phase forever.
    final phase = _realWork?.phase ?? MascotWorkPhase.idle;
    _director.applyWork(
      MascotWorkState(phase: phase, sequence: _nextSeq()),
      nowMs: now,
    );
  }

  /// Earliest instant worth waking for: next behaviour check, nearest ETA,
  /// end of a performing pair action, or a reaction deadline.
  int? nextDueMs() {
    int? due;
    void add(int? t) {
      if (t == null) return;
      if (due == null || t < due!) due = t;
    }

    add(_director.nextCheckMs);
    for (final id in MascotActorId.values) {
      add(_director.actor(id).movement?.etaMs);
    }
    final session = _director.coordinator.session;
    if (session != null && session.phase == MascotInteractionPhase.performing) {
      add(session.startedMs + (MascotActions.pairDurationMs[session.actionId] ?? 3200));
    }
    add(_signalUntilMs);
    return due;
  }

  void _schedule() {
    if (!_running || _director.prefs.paused) {
      _clock.scheduleAt(null);
      return;
    }
    _clock.scheduleAt(nextDueMs());
  }

  // -- signal helpers -------------------------------------------------------

  static MascotWorkPhase? _phaseForSignal(MascotSignalKind kind) => switch (kind) {
    MascotSignalKind.taskCompleted => MascotWorkPhase.celebrating,
    MascotSignalKind.taskFailed => MascotWorkPhase.error,
    MascotSignalKind.approvalWaiting => MascotWorkPhase.notification,
    MascotSignalKind.taskStopped => MascotWorkPhase.idle,
    MascotSignalKind.userTouched || MascotSignalKind.userDragged => null,
  };

  static int _durationForSignal(MascotSignalKind kind) => switch (kind) {
    MascotSignalKind.taskCompleted => 1500, // PetTimings.doneHold
    MascotSignalKind.taskFailed => 4800, // PetTimings.defaultMinDisplay[error]
    MascotSignalKind.approvalWaiting => 3200, // defaultMinDisplay[notification]
    MascotSignalKind.taskStopped => 1200,
    MascotSignalKind.userTouched || MascotSignalKind.userDragged => 0,
  };

  /// A business version strictly larger than anything the director has seen.
  int _nextSeq() => math.max(adapter.nextWorkSeq(), _director.sequence + 1);

  /// Random positive 62-bit lifetime id (process restart always differs).
  static int _newEpoch() {
    final r = math.Random.secure();
    return (r.nextInt(1 << 31) << 31) | r.nextInt(1 << 31);
  }
}
