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
//   * The runtime owns its collaborators. A production caller hands over an
//     immutable [MascotWorldConfig] and autonomy preferences — never a mutable
//     world, adapter, clock or publisher — so nothing outside can reach in and
//     change runtime state behind the controlled API's back (v24.22 §6).
//
// Nothing here renders and nothing here knows about Flutter widgets: the
// in-app stage and the Android overlay are later sub-stages that merely
// consume the published snapshot.

import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:dsh_app/pets/pet_state.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'mascot_actor.dart' show MascotMovementSpec;
import 'mascot_behavior.dart';
import 'mascot_director.dart';
import 'mascot_ids.dart';
import 'mascot_runtime_clock.dart';
import 'mascot_snapshot.dart';
import 'mascot_snapshot_publisher.dart';
import 'mascot_trace.dart';
import 'mascot_viewport.dart';
import 'mascot_work_state_adapter.dart';
import 'mascot_world.dart';

/// Opaque handle for one drag transaction (v24.22 §4.4).
///
/// Created and validated by the runtime only: the constructor is library
/// private, so a stage can hold a token and pass it back but can never mint
/// one. `runtimeEpoch` isolates lifetimes (a token from a disposed runtime is
/// dead on arrival); `generation` isolates gestures inside one lifetime (a late
/// callback from a finished drag cannot touch the next one).
class DragToken {
  const DragToken._({required this.runtimeEpoch, required this.generation});

  /// Lifetime this token belongs to.
  final int runtimeEpoch;

  /// Gesture generation inside that lifetime.
  final int generation;
}

/// Result of asking for a drag transaction (v24.22 §4.4). Six explicit states
/// rather than a nullable token, so a stage can tell the rejection reasons
/// apart.
sealed class DragStartResult {
  const DragStartResult();
}

final class DragStarted extends DragStartResult {
  const DragStarted(this.token);

  final DragToken token;
}

final class DragRejectedRuntimeStopped extends DragStartResult {
  const DragRejectedRuntimeStopped();
}

final class DragRejectedDisposed extends DragStartResult {
  const DragRejectedDisposed();
}

final class DragRejectedViewportUnbound extends DragStartResult {
  const DragRejectedViewportUnbound();
}

final class DragRejectedAlreadyDragging extends DragStartResult {
  const DragRejectedAlreadyDragging();
}

final class DragRejectedPaused extends DragStartResult {
  const DragRejectedPaused();
}

/// Result of a manual interaction offer (v24.22 §6, v24.18 P2-3).
///
/// A sealed class with ten final subtypes and ten named factories, so consumers
/// switch exhaustively on the type. The ten factories split as: started 1 +
/// runtime lifecycle rejections 2 + director domain rejections 3 + preparation
/// rejections 3 + commit data-integrity rejection 1. (The director's own
/// rejection mapping has seven entries — do not confuse the two counts.)
sealed class InteractionOfferResult {
  const InteractionOfferResult();

  factory InteractionOfferResult.started() = Started;
  factory InteractionOfferResult.rejectedRuntimeStopped() = RejectedRuntimeStopped;
  factory InteractionOfferResult.rejectedDisposed() = RejectedDisposed;
  factory InteractionOfferResult.rejectedViewportUnbound() = RejectedViewportUnbound;
  factory InteractionOfferResult.rejectedDragInProgress() = RejectedDragInProgress;
  factory InteractionOfferResult.rejectedPaused() = RejectedPaused;
  factory InteractionOfferResult.rejectedPreparationFailed() = RejectedPreparationFailed;
  factory InteractionOfferResult.rejectedTargetFailed() = RejectedTargetFailed;
  factory InteractionOfferResult.rejectedPreparedInconsistent() = RejectedPreparedInconsistent;
  factory InteractionOfferResult.rejectedPreparedInvalid() = RejectedPreparedInvalid;
}

final class Started extends InteractionOfferResult {
  const Started();
}

final class RejectedRuntimeStopped extends InteractionOfferResult {
  const RejectedRuntimeStopped();
}

final class RejectedDisposed extends InteractionOfferResult {
  const RejectedDisposed();
}

final class RejectedViewportUnbound extends InteractionOfferResult {
  const RejectedViewportUnbound();
}

final class RejectedDragInProgress extends InteractionOfferResult {
  const RejectedDragInProgress();
}

final class RejectedPaused extends InteractionOfferResult {
  const RejectedPaused();
}

/// Preparation could not generate a proposal.
final class RejectedPreparationFailed extends InteractionOfferResult {
  const RejectedPreparationFailed();
}

/// Preparation could not compute a legal receiver / target.
final class RejectedTargetFailed extends InteractionOfferResult {
  const RejectedTargetFailed();
}

/// Preparation's own self-check found the prepared data inconsistent.
final class RejectedPreparedInconsistent extends InteractionOfferResult {
  const RejectedPreparedInconsistent();
}

/// The commit-time integrity check rejected the prepared data.
final class RejectedPreparedInvalid extends InteractionOfferResult {
  const RejectedPreparedInvalid();
}

class MascotRuntime {
  /// Production constructor (v24.22 §6, v24.5 P2-4).
  ///
  /// Takes only an immutable [MascotWorldConfig] and autonomy preferences. The
  /// world, adapter, clock, publisher, time source, random source and epoch are
  /// all built here, so no caller keeps a reference it could mutate the runtime
  /// through. There is deliberately no `planner` parameter: production always
  /// uses [planMascotBehavior].
  MascotRuntime({required MascotWorldConfig config, MascotAutonomyPrefs prefs = const MascotAutonomyPrefs()})
    : this._(
        config: config,
        prefs: prefs,
        clock: null,
        publisher: null,
        planner: planMascotBehavior,
        nowMs: null,
        random: null,
        runtimeEpoch: null,
      );

  /// Test-only constructor (v24.22 §6, v24.5 P2-4): the only place a fake
  /// clock / publisher, a custom planner, a time source, a random source or an
  /// explicit epoch can be injected.
  ///
  /// `@visibleForTesting` is a static-analysis convention, not a runtime access
  /// control — production code must have no call site here.
  @visibleForTesting
  MascotRuntime.forTest({
    required MascotWorldConfig config,
    MascotAutonomyPrefs prefs = const MascotAutonomyPrefs(),
    MascotRuntimeClock? clock,
    MascotSnapshotPublisher? publisher,
    MascotPlanner? planner,
    MascotNowMs? nowMs,
    math.Random? random,
    int? runtimeEpoch,
  }) : this._(
         config: config,
         prefs: prefs,
         clock: clock,
         publisher: publisher,
         planner: planner ?? planMascotBehavior,
         nowMs: nowMs,
         random: random,
         runtimeEpoch: runtimeEpoch,
       );

  MascotRuntime._({
    required MascotWorldConfig config,
    required MascotAutonomyPrefs prefs,
    required MascotRuntimeClock? clock,
    required MascotSnapshotPublisher? publisher,
    required MascotPlanner planner,
    required MascotNowMs? nowMs,
    required math.Random? random,
    required int? runtimeEpoch,
  }) : _now = nowMs ?? mascotWallClockMs,
       _epoch = runtimeEpoch ?? _newEpoch() {
    // The runtime owns every collaborator: the world is rebuilt from the
    // immutable config, the adapter is created here, and the clock/publisher
    // are either injected by a test or created here.
    _world = config.buildWorld();
    _adapter = MascotWorkStateAdapter();
    _clock = clock ?? MascotRuntimeClock(nowMs: _now);
    _publisher = publisher ?? MascotSnapshotPublisher(runtimeEpoch: _epoch);
    _director = MascotDirector(world: _world, prefs: prefs, random: random, planner: planner, runtimeEpoch: _epoch);
    _clock.onDue = _onClockDue;
  }

  final MascotNowMs _now;
  final int _epoch;

  late final MascotWorld _world;
  late final MascotWorkStateAdapter _adapter;
  late final MascotRuntimeClock _clock;
  late final MascotSnapshotPublisher _publisher;
  late final MascotDirector _director;

  MascotViewport? _viewport;

  /// Last geometry ever bound, remembered across an unbind so that
  /// "unbind → rebind with different geometry" is still recognised as a real
  /// geometry change (review P1-1.1).
  MascotViewport? _lastViewport;

  bool _running = false;

  /// Irreversible lifetime flag. Once true nothing schedules, publishes or
  /// changes director state again.
  bool _disposed = false;

  /// Latest real (non-transient) work state, re-applied after a reaction.
  MascotWorkState? _realWork;

  /// Deadline of the transient reaction currently showing, if any.
  int? _signalUntilMs;

  /// Strictly monotonic drag generation counter. A candidate generation is
  /// consumed the moment it is produced — a failed commit does NOT roll it back
  /// — so a late callback from an old gesture can never match a new transaction.
  int _nextDragGeneration = 0;

  // -- read-only queries (no mutable internals are exposed) -----------------

  MascotViewport? get viewport => _viewport;
  bool get isRunning => _running;
  MascotBusinessContext get businessContext => _adapter.context;
  MascotSnapshot? get lastSnapshot => _publisher.last;

  /// Controlled query: is a pair interaction running?
  bool get hasActiveInteraction => _director.hasActiveInteraction;

  /// Controlled query: the actor's current logical position.
  Offset actorLogicalPosition(MascotActorId id) => _director.actor(id).position;

  /// Controlled query: the actor's in-flight move, if any.
  MascotMovementSpec? actorMovement(MascotActorId id) => _director.actor(id).movement;

  // -- lifecycle ------------------------------------------------------------

  /// Arms the clock and publishes the first snapshot.
  void start() {
    // A disposed runtime never starts again: the lifetime is over for good.
    if (_disposed || _running) return;
    _running = true;
    tickNow();
  }

  /// Stops scheduling but keeps state (surface hidden, app backgrounded).
  /// Restartable — unlike [dispose].
  void stop() {
    if (_disposed || !_running) return;
    // An active drag transaction must not survive a stop, otherwise a later
    // start would be refused by the stale transaction and the old token would
    // still look valid. Rolls back to the start position, sets no gate.
    _director.terminateDragForLifecycle(reason: DragTerminationReason.stop);
    _running = false;
    _armClockAt(null);
  }

  /// Irreversible teardown. Idempotent: a second call is a no-op.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _director.terminateDragForLifecycle(reason: DragTerminationReason.dispose);
    // Done here rather than through the public stop(), which is a no-op once
    // disposed — otherwise a running runtime would report isRunning == true
    // after disposal.
    _running = false;
    _clock.dispose();
    _publisher.clearListeners();
  }

  void addListener(void Function(MascotSnapshot) fn) {
    if (_disposed) return;
    _publisher.addListener(fn);
  }

  void removeListener(void Function(MascotSnapshot) fn) {
    if (_disposed) return;
    _publisher.removeListener(fn);
  }

  /// The single throat for every clock operation (v24.22 §6, v24.1 P2-1).
  /// The disposal guard sits first so no path can re-arm a dead runtime.
  void _armClockAt(int? dueMs) {
    if (_disposed) return;
    _clock.scheduleAt(dueMs);
  }

  // -- surface binding ------------------------------------------------------

  /// Seeds the first stand positions from the real surface before [start].
  ///
  /// The chat stage knows the floor (composer / plugin row) and the viewport's
  /// legal pair placement; the director's default is the logical centre. The
  /// viewport's restrictions are applied **before** the seed: the world must
  /// already use foot-point semantics, otherwise the legacy footprint clamp
  /// pulls a floor position up by half an actor height.
  ///
  /// A no-op once the runtime has published anything or is already running, so
  /// a page re-entering the shared runtime never teleports the pets.
  void seedInitialPair({
    required MascotViewport viewport,
    required Offset a,
    required Offset b,
  }) {
    if (_disposed || _running || _publisher.snapshotSeq > 0) return;
    _world.applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(viewport.forbiddenLogical()));
    _director.seedInitialPositions(a: a, b: b);
  }

  /// Binds (or unbinds) the surface geometry. Null means "no surface": the
  /// restrictions are cleared and the duo keeps its logical state untouched.
  ///
  /// This is the runtime half of the §5.5 six-step rebind: hand the viewport's
  /// **already size-expanded** foot-blocked rects to the world (never as
  /// ordinary obstacles — that would expand the actor twice), then let the
  /// director clamp/resolve everyone without resetting identity or behaviour.
  void bindViewport(MascotViewport? next) {
    if (_disposed) return;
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
      _world.applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(const []));
      // Read the flag BEFORE terminating: the transaction is gone afterwards.
      final terminatedDrag = _director.dragSessionActive;
      if (terminatedDrag) {
        _director.terminateDragForLifecycle(reason: DragTerminationReason.lease);
      }
      // Three-way scheduling (v24.22 §4.3): `scheduleAt` cancels first, so a
      // running runtime with no active drag must not touch the clock at all —
      // that would cancel a live ETA timer.
      if (!_running || _director.prefs.paused) {
        _armClockAt(null);
      } else if (terminatedDrag) {
        // Releasing the drag lock needs one wake-up, otherwise nothing would
        // ever schedule planning again.
        _armClockAt(_now());
      }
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
    _world.applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(next.forbiddenLogical()));

    // A genuine geometry change invalidates the drag transaction first — its
    // last accepted position belongs to the old mapping.
    final geometryChanged = !firstBind && !sameGeometry;
    if (geometryChanged) {
      _director.terminateDragForLifecycle(reason: DragTerminationReason.lease);
    }

    // Interrupt only on a genuine geometry change:
    //   first bind                → no
    //   identical geometry rebind → no
    //   different geometry (even after an unbind, or direct swap) → yes
    _director.applySurfaceChange(_now(), interruptInteraction: geometryChanged);
    _requestTick();
  }

  // -- business state -------------------------------------------------------

  /// Feeds a fresh [PetState]; no-op when nothing semantic changed.
  void applyPetState(PetState next) {
    final adapted = _adapter.adapt(next);
    if (adapted == null) return;
    // After disposal the adapter cache update above is the ONLY write that
    // still happens: no tick, no publish, no reschedule.
    if (_disposed) return;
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
    if (_disposed) return false;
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
    if (_disposed) return;
    final phase = _phaseForSignal(signal.kind);
    if (phase == null) return;
    if (!_director.applyWork(
      MascotWorkState(phase: phase, sequence: _nextSeq()),
      nowMs: _now(),
    )) {
      return;
    }
    _signalUntilMs = _now() + _durationForSignal(signal.kind);
    _requestTick();
  }

  void setPaused(bool paused) {
    if (_disposed) return;
    _director.setPaused(paused, nowMs: _now());
    if (paused) {
      _armClockAt(null);
    } else {
      _requestTick();
    }
  }

  // -- interaction offer ----------------------------------------------------

  /// The one production entry for starting a pair interaction by hand
  /// (v24.22 §6).
  ///
  /// Rejection order is fixed: disposed → stopped → viewport → drag in
  /// progress → paused. The last three are director domain state, read through
  /// [MascotDirector.validateInteractionOffer] — the runtime never reads the
  /// director's private fields.
  InteractionOfferResult offerPairInteraction({required MascotActorId initiatorId, required String actionId}) {
    if (_disposed) return InteractionOfferResult.rejectedDisposed();
    if (!_running) return InteractionOfferResult.rejectedRuntimeStopped();
    final domain = _director.validateInteractionOffer();
    if (domain != null) return _mapOfferDomain(domain);

    // Manual path: capture the time once, and hand the same value to
    // preparation so it shares this tick's time base.
    final now = _now();
    final preparation = _director.prepareOffer(initiatorId: initiatorId, actionId: actionId, nowMs: now);
    if (preparation is DirectorOfferPreparationRejected) {
      // Preparation failed: map it and return immediately — no commit, no
      // state change of any kind.
      return switch (preparation.reason) {
        DirectorOfferPreparationRejection.proposalGenerationFailed =>
          InteractionOfferResult.rejectedPreparationFailed(),
        DirectorOfferPreparationRejection.targetComputationFailed => InteractionOfferResult.rejectedTargetFailed(),
        DirectorOfferPreparationRejection.preparedDataInconsistent =>
          InteractionOfferResult.rejectedPreparedInconsistent(),
      };
    }
    final prepared = (preparation as DirectorOfferPrepared).prepared;
    final committed = _director.commitInteractionOffer(prepared: prepared);
    return switch (committed) {
      // Success: one synchronous tick registers zero-distance arrivals, then
      // publishes and re-arms.
      DirectorOfferCommitted() => _afterManualCommit(),
      DirectorOfferCommitRejected(:final rejection) => switch (rejection) {
        DirectorOfferDomainRejected(:final reason) => _mapOfferDomain(reason),
        DirectorOfferPreparedDataInvalid() => InteractionOfferResult.rejectedPreparedInvalid(),
      },
    };
  }

  InteractionOfferResult _afterManualCommit() {
    tickNow();
    return InteractionOfferResult.started();
  }

  InteractionOfferResult _mapOfferDomain(DirectorOfferRejection reason) => switch (reason) {
    DirectorOfferRejection.viewportUnbound => InteractionOfferResult.rejectedViewportUnbound(),
    DirectorOfferRejection.dragInProgress => InteractionOfferResult.rejectedDragInProgress(),
    DirectorOfferRejection.paused => InteractionOfferResult.rejectedPaused(),
  };

  /// Stops a running interaction (v24.22 §6).
  ///
  /// May publish the final snapshot straight through the publisher — it must
  /// NOT go through [tickNow], which would run a director tick and could
  /// restart the clock.
  bool stopInteraction() {
    if (_disposed) return false;
    if (!_director.stopInteraction(_now())) return false;
    _publisher.publish(_director.snapshot(_now()), force: true);
    _schedule();
    return true;
  }

  // -- gestures (surface px in, logical state out) --------------------------

  void handleTap(MascotActorId id) {
    if (_disposed) return;
    final now = _now();
    _director.resolveTo(now);
    _director.stampAction(id, now);
    _requestTick();
  }

  /// Starts a drag transaction (v24.22 §4.4).
  ///
  /// Order: disposed → stopped → director domain pre-check → candidate
  /// generation (consumed immediately, no token yet) → commit → only then a
  /// real token. A failed commit therefore leaves no token and no transaction,
  /// and the generation counter does not roll back.
  DragStartResult handleDragStart(MascotActorId id) {
    if (_disposed) return const DragRejectedDisposed();
    if (!_running) return const DragRejectedRuntimeStopped();
    final domain = _director.validateDragStart();
    if (domain != null) return _mapDragDomain(domain);

    final candidate = ++_nextDragGeneration;
    final committed = _director.commitDragStart(generation: candidate, actorId: id, nowMs: _now());
    return switch (committed) {
      DirectorDragStartCommitted(:final generation) => DragStarted(
        DragToken._(runtimeEpoch: _epoch, generation: generation),
      ),
      // A refused second commit keeps the first transaction intact.
      DirectorDragStartCommitRejected(:final reason) => _mapDragDomain(reason),
    };
  }

  DragStartResult _mapDragDomain(DirectorDragStartRejection reason) => switch (reason) {
    DirectorDragStartRejection.viewportUnbound => const DragRejectedViewportUnbound(),
    DirectorDragStartRejection.alreadyDragging => const DragRejectedAlreadyDragging(),
    DirectorDragStartRejection.paused => const DragRejectedPaused(),
  };

  /// Drag update: the complete Runtime update time for one drag sample.
  ///
  /// The span covers the Director validation + state update AND the forced
  /// Snapshot publish that follows an accepted update, so it is the full
  /// Runtime cost of one drag sample — not just the validation. The Director
  /// validation alone is the nested `drag.validate` span (phase=update).
  /// A rejected update records the span with `accepted=false` and publishes
  /// nothing; the span then covers only the validation.
  void handleDragUpdate(DragToken token, Offset surfacePx) {
    if (_disposed || token.runtimeEpoch != _epoch) return;
    final vp = _viewport;
    if (vp == null) return;
    final span = MascotTrace.instance.begin('drag.update.runtime', generation: token.generation);
    final accepted = _director.dragUpdate(
      generation: token.generation,
      logical: vp.toLogical(surfacePx),
      nowMs: _now(),
    );
    if (!accepted) {
      span.end(data: () => {'accepted': false});
      return;
    }
    _publishDragSnapshot();
    span.end(data: () => {'accepted': true});
  }

  /// Ends the drag (P0-2 D4).
  ///
  /// [velocityPxPerSec] is `DragEndDetails.velocity` in **stage pixels**; the
  /// director applies it through the viewport (the coast distance is measured
  /// in surface pixels, so squeezing the logical frame into a different band
  /// cannot change a flick's feel). Returns whether the release landed or
  /// started a coasting move, so the stage knows whether to hold `drag_lift`
  /// or play `drag_land` right away.
  MascotDragEndOutcome handleDragEnd(DragToken token, Offset surfacePx, {Offset velocityPxPerSec = Offset.zero}) {
    if (_disposed || token.runtimeEpoch != _epoch) return MascotDragEndOutcome.stale;
    final vp = _viewport;
    if (vp == null) return MascotDragEndOutcome.stale;
    // M3.2-A review fix: the Runtime end event is "drag.end.runtime" — the
    // Stage owns "drag.end". Same span, same generation, different name, so
    // the Lab can count the two layers separately and never mix them.
    // The span stays open across _publishDragSnapshot so the Runtime
    // internal time covers the complete Snapshot publish: the publish is
    // nested inside this span (a `snapshot.publish` span within it), not
    // after it. Ending the span before the publish would attribute the
    // publish cost to the Stage instead of the Runtime.
    final span = MascotTrace.instance.begin('drag.end.runtime', generation: token.generation);
    final outcome = _director.dragEnd(
      generation: token.generation,
      logical: vp.toLogical(surfacePx),
      nowMs: _now(),
      flingVelocityPxPerSec: velocityPxPerSec,
    );
    _publishDragSnapshot();
    // `sessionMatched` is kept verbatim: the Mascot Lab (and its tests) read
    // this key to prove the release really owned the transaction. `outcome`
    // adds the P0-2 release behaviour on top.
    span.end(
      data: () => {'sessionMatched': outcome != MascotDragEndOutcome.stale, 'outcome': outcome.name},
    );
    return outcome;
  }

  void handleDragCancel(DragToken token) {
    if (_disposed || token.runtimeEpoch != _epoch) return;
    MascotTrace.instance.instant('drag.cancel', generation: token.generation);
    _director.dragCancel(generation: token.generation, nowMs: _now());
    _publishDragSnapshot();
  }

  /// Drag positions must reach the stage (v24.22 §4.2, v24.5 P1-2): during a
  /// drag only `position` changes, and position is deliberately NOT part of the
  /// publisher's content key (so walking does not publish every frame). Without
  /// forcing, every drag update would be de-duplicated away and the stage would
  /// never move.
  void _publishDragSnapshot() {
    // M3.2-A: the force publish is synchronous fan-out — the stage's
    // _onSnapshot (projector + advance + visuals) runs inside this call.
    // The span measures exactly that cost; the seq delta proves whether a
    // real publish happened.
    final before = _publisher.snapshotSeq;
    final span = MascotTrace.instance.begin('snapshot.publish', data: () => {'force': true});
    _publisher.publish(_director.snapshot(_now()), force: true);
    span.end(data: () => {'seqBefore': before, 'seqAfter': _publisher.snapshotSeq});
    _schedule();
  }

  // -- ticking --------------------------------------------------------------

  /// Runs one full tick now, publishes if the decision content changed, and
  /// re-arms the single timer.
  ///
  /// After disposal this returns the last published snapshot without advancing
  /// anything; null when nothing was ever published.
  MascotSnapshot? tickNow() {
    if (_disposed) return _publisher.last;
    final span = MascotTrace.instance.begin('runtime.tick');
    final now = _now();
    _expireTransient(now);
    final raw = _director.tick(now);
    final before = _publisher.snapshotSeq;
    final out = _publisher.publish(raw, force: _publisher.snapshotSeq == 0);
    span.end(data: () => {'published': _publisher.snapshotSeq != before});
    _schedule();
    return out;
  }

  /// Test-only manual tick (v24.22 §6): production has no caller.
  @visibleForTesting
  void manualTickForTest() => tickNow();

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

  /// Earliest instant worth waking for: nearest ETA, end of a performing pair
  /// action, a reaction deadline, or the next behaviour check.
  ///
  /// Business events are never suppressed by the recovery gate (v24.22 §4.6).
  /// A zero-distance spec (`etaMs == nowMs`) is a real executable event and is
  /// deliberately NOT filtered out by an `etaMs <= now` test — dropping it would
  /// leave the session stuck in `approaching` forever.
  int? nextDueMs() {
    if (_disposed) return null;
    int? due;
    void add(int? t) {
      if (t == null) return;
      if (due == null || t < due!) due = t;
    }

    // Business events.
    for (final id in MascotActorId.values) {
      add(_director.actor(id).movement?.etaMs);
    }
    add(_director.interactionDeadlineMs());
    add(_signalUntilMs);

    // Autonomous planning: while the gate is valid the deadline governs — the
    // pre-drag `nextCheckMs` may already be in the past and must not be allowed
    // to turn into a zero-delay wake-up.
    final deadline = _director.plannerRecoveryDeadlineMs;
    final now = _now();
    if (deadline != null && now < deadline) {
      add(deadline);
    } else {
      add(_director.nextCheckMs);
    }
    return due;
  }

  void _schedule() {
    if (_disposed) return;
    if (!_running || _director.prefs.paused) {
      _armClockAt(null);
      return;
    }
    _armClockAt(nextDueMs());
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
  int _nextSeq() => math.max(_adapter.nextWorkSeq(), _director.sequence + 1);

  /// Random positive 62-bit lifetime id (process restart always differs).
  static int _newEpoch() {
    final r = math.Random.secure();
    return (r.nextInt(1 << 31) << 31) | r.nextInt(1 << 31);
  }
}
