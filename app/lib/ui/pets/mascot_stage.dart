// The in-app duo stage (M2-1 step 3, submission B; MASCOT-03 real art).
//
// Two pieces live here, deliberately separated:
//   * [PetStageController] — geometry sampling and the branch decision. It is
//     owned by the always-mounted stage widget, so "is there a surface / is it
//     usable / is the duo ready" survives swapping the renderer subtree.
//   * [MascotStage] — a pure display + input surface over the one shared
//     runtime. It owns NO behaviour state; positions, actions and interactions
//     all come from the published snapshot, and drawing / hit testing / the drag
//     inverse transform all go through the SAME [MascotViewport] (方案 §7).
//
// MASCOT-03 replaces the placeholder painter with the imported Q art:
//   runtime snapshot → QActionProjector → QSequenceAnimationController →
//   QMascotActorRenderer (640×720 PNG frames).
// The stage only drives the clock: one Ticker, `advance(nowMs)` per frame, and
// a rebuild only for the actor whose frame index actually changed.
//
// While the duo is disabled this widget is never mounted (the old single-pet
// `PetLayer` stays authoritative and its code is untouched).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:dsh_app/pets/mascot/mascot_animation.dart';
import 'package:dsh_app/pets/mascot/mascot_director.dart' show MascotDragEndOutcome;
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_provider.dart';
import 'package:dsh_app/pets/mascot/mascot_snapshot.dart';
import 'package:dsh_app/pets/mascot/mascot_trace.dart';
import 'package:dsh_app/pets/mascot/mascot_viewport.dart';
import 'package:dsh_app/pets/mascot/mascot_visual_position.dart';
import 'package:dsh_app/pets/mascot/q_action_projection.dart';
import 'package:dsh_app/pets/mascot/q_sequence_animation.dart';
import 'package:dsh_app/pets/pet_mood.dart' show PetScope;
import 'package:dsh_app/pets/pet_signals.dart' show petScopedStateProvider;
import 'package:dsh_app/pets/pet_state.dart' show PetState;

import 'pet_perch.dart' show PerchKind, PerchRegistry, PerchSpot;
import 'q_mascot_actor_renderer.dart';

/// Legacy placeholder draw size (M3 placeholder art, still used before the Q
/// library finishes loading). The real Q canvas is
/// [kQMascotCanvasWidth] × [kQMascotCanvasHeight].
const double kMascotDrawWidth = 56;
const double kMascotDrawHeight = 72;

/// The three states the stage can be in (submission B contract).
enum MascotStageMode {
  /// No perch reported at all — there is nothing to stand on.
  noSurface,

  /// A perch exists but cannot hold one full actor box (viewport refused).
  viewportUnavailable,

  /// A usable viewport is bound and the runtime is running.
  duoReady,
}

/// Geometry + branch decisions for the duo stage.
///
/// Owned by the always-mounted stage widget, not by either renderer: the answer
/// must not disappear when the renderer subtree is swapped, and the viewport it
/// produces is exactly what the runtime binds.
class PetStageController extends ChangeNotifier {
  PetStageController({required this.registry, required this.stageBox, required this.logicalBounds});

  final PerchRegistry registry;

  /// The stage's own render box (null while unmounted/detached).
  final RenderBox? Function() stageBox;

  /// Logical frame the runtime's world uses (the config's bounds).
  final Rect logicalBounds;

  PerchSpot? _spot;
  Size _stageSize = Size.zero;
  MascotViewport? _viewport;
  MascotStageMode _mode = MascotStageMode.noSurface;
  bool _aside = false;
  bool _sampling = false;
  bool _disposed = false;

  /// Real actor draw size for the renderer that is mounted now.
  ///
  /// The duo draws the 640×720 Q canvas, but the expression preview draws the
  /// manifest's busts. The controller owns the ONE viewport, so it must be
  /// told which footprint the current renderer really paints: a viewport built
  /// for a smaller box would let a larger bust overlap controls that the
  /// collision math believed were clear.
  Size _actorSize = const Size(kMascotDrawWidth, kMascotDrawHeight);

  PerchSpot? get spot => _spot;
  Size get stageSize => _stageSize;
  MascotViewport? get viewport => _viewport;
  MascotStageMode get mode => _mode;
  Size get actorSize => _actorSize;

  /// Constant false without a usable binding (contract).
  bool get duoViewportUsable => _mode == MascotStageMode.duoReady && _viewport?.isUsable == true;

  /// Which renderer is drawing (and therefore how large one actor really is).
  void setActorSize(Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    if ((size.width - _actorSize.width).abs() < 0.01 && (size.height - _actorSize.height).abs() < 0.01) return;
    _actorSize = size;
    scheduleSample();
  }

  void attach() {
    registry.addListener(scheduleSample);
    scheduleSample();
  }

  void setAside(bool aside) {
    if (_aside == aside) return;
    _aside = aside;
    scheduleSample();
  }

  /// Samples after the next frame: layout (and therefore the perch rects) must
  /// exist first, and doing it inside build would read a stale RenderObject.
  void scheduleSample() {
    if (_sampling || _disposed) return;
    _sampling = true;
    SchedulerBinding.instance.addPostFrameCallback(_sample);
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _sample(Duration _) {
    _sampling = false;
    if (_disposed) return;
    final box = stageBox();
    if (box == null || !box.hasSize || !box.attached) {
      _publish(MascotStageMode.noSurface, null, null, Size.zero);
      return;
    }
    final spots = registry.spots(box);
    final spot = _topmost(spots);
    if (spot == null) {
      _publish(MascotStageMode.noSurface, null, null, box.size);
      return;
    }
    // A null viewport is a real state ("this surface cannot hold one actor"),
    // and consumers must clear any previous binding rather than keep it.
    //
    // PET-CHAT-UX-1：真实控件矩形从这里进入唯一 viewport。以前 Director
    // 的禁区检查存在，但 physicalForbidden 一直是空的，所以角色会压在
    // 插件入口 / 状态胶囊上。这里只传 registry 里 active 的精确 Rect，
    // 坐标同为舞台坐标，不做第二套变换、不重复乘 DPR。
    final vp = MascotViewport.tryCreateFromRects(
      logicalBounds: logicalBounds,
      physicalBounds: _physicalBoundsFor(spot, box.size),
      drawWidthPx: _actorSize.width,
      drawHeightPx: _actorSize.height,
      physicalForbidden: _forbiddenRects(spot, spots, box),
    );
    _publish(vp == null ? MascotStageMode.viewportUnavailable : MascotStageMode.duoReady, vp, spot, box.size);
  }

  /// Every real control rect the duo must not walk into (P0-2 D2).
  ///
  /// Two sources, one coordinate space — both are already stage-local Rect
  /// objects read from the live RenderBoxes, so nothing here multiplies by the
  /// device pixel ratio a second time:
  ///
  ///   1. `registry.avoids()` — the explicit [PetAvoid] areas (jump-to-bottom,
  ///      palettes, anything a page declared as "step aside");
  ///   2. **every other perch** — the composer, the plugin capsule row, the run
  ///      strip, the dock bars and the banners are real controls, and a perch was
  ///      never a forbidden rect before. PET-CHAT-UX-1 only fed the avoids in, so
  ///      a plugin row registered as [PerchKind.plugin] could be walked straight
  ///      through. The perch the duo stands on is excluded: its top edge IS the
  ///      floor line and its body lies below the band.
  List<Rect> _forbiddenRects(PerchSpot stand, List<PerchSpot> spots, RenderBox stage) {
    final out = <Rect>[...registry.avoids(stage)];
    for (final s in spots) {
      if (identical(s.perch, stand.perch)) continue;
      out.add(s.rect);
    }
    return out;
  }

  /// The activity band above the perch's top edge, in stage coordinates.
  ///
  /// Two-dimensional on purpose: the foot point may travel across the full
  /// stage width but never below the perch it stands on, so the band is
  /// `[0, perch.top]` tall rather than a single line.
  Rect _physicalBoundsFor(PerchSpot spot, Size stage) {
    final top = spot.rect.top < 0 ? 0.0 : spot.rect.top;
    return Rect.fromLTRB(0, 0, stage.width, top);
  }

  /// The perch the duo stands on.
  ///
  /// PET-ANCHOR-1: the chat page has many capsules above the composer, and
  /// "highest visible rectangle" let a banner or an opened plugin row lift the
  /// pet off the input box. The order is now explicit:
  ///   1. an ActivityStrip that is actually showing content;
  ///   2. a Todo/Goal dock that is actually showing content;
  ///   3. the composer (the default);
  /// A banner or plugin row never wins merely by sitting higher. In aside
  /// (landscape typing) only the composer is a surface at all.
  PerchSpot? _topmost(List<PerchSpot> spots) {
    if (_aside) return _best(spots, const {PerchKind.composer});
    return _best(spots, const {PerchKind.strip}) ??
        _best(spots, const {PerchKind.dock}) ??
        _best(spots, const {PerchKind.composer}) ??
        // No composer in this layout (not the chat page): keep the old rule
        // rather than report no surface at all.
        _best(spots, null);
  }

  /// The highest spot whose kind is in [kinds]; null kinds accepts any.
  PerchSpot? _best(List<PerchSpot> spots, Set<PerchKind>? kinds) {
    PerchSpot? top;
    for (final s in spots) {
      if (kinds != null && !kinds.contains(s.kind)) continue;
      if (top == null || s.rect.top < top.rect.top - 0.5) top = s;
    }
    return top;
  }

  void _publish(MascotStageMode mode, MascotViewport? vp, PerchSpot? spot, Size stage) {
    if (_disposed) return;
    final changed = mode != _mode || vp != _viewport || spot?.perch != _spot?.perch || stage != _stageSize;
    _mode = mode;
    _viewport = vp;
    _spot = spot;
    _stageSize = stage;
    if (changed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    registry.removeListener(scheduleSample);
    super.dispose();
  }
}

class MascotStage extends ConsumerStatefulWidget {
  const MascotStage({
    super.key,
    required this.controller,
    this.library,
    this.clock,
    this.warmup = true,
    this.visibleActors,
  });

  final PetStageController controller;

  /// Preloaded Q manifest library (tests / callers that already parsed it).
  /// When null the stage loads `assets/pets/zichuan-q/manifest.json` once.
  final QAnimationLibrary? library;

  /// Testable monotonic time source; production uses the wall clock.
  final int Function()? clock;

  /// Pre-decode incoming clips (disable in tests that do not draw real PNGs).
  final bool warmup;

  /// Actors to render. Null (the default) renders both. The Mascot Lab
  /// passes a single actor for the A-only / B-only control groups: the
  /// hidden actor keeps running in the runtime (so behaviour is unchanged)
  /// but is never built, so no image decode or raster work is spent on it.
  final Set<MascotActorId>? visibleActors;

  @override
  ConsumerState<MascotStage> createState() => MascotStageState();
}

/// Immutable visual state of one actor at one instant.
///
/// `frame` is compared by identity on purpose: the animation controller creates
/// a new snapshot only when the frame index/action really changed, so an
/// identical frame must not repaint.
class _QMascotVisual {
  const _QMascotVisual({required this.position, required this.frame});

  final Offset position;
  final QFrameSnapshot? frame;

  @override
  bool operator ==(Object other) =>
      other is _QMascotVisual && other.position == position && identical(other.frame, frame);

  @override
  int get hashCode => Object.hash(position, identityHashCode(frame));
}

class MascotStageState extends ConsumerState<MascotStage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final MascotRuntime _runtime;
  late final Ticker _ticker;
  late final int Function() _clock;

  MascotSnapshot? _snapshot;
  final Map<MascotActorId, DragToken> _tokens = {};

  /// Actors whose release started a coast (P0-2 D4): the landing pose is held
  /// back until their movement is gone, so a flick never plays `drag_land` on
  /// the release frame.
  final Set<MascotActorId> _flinging = {};
  final Map<MascotActorId, Offset> _lastDragSurface = {};

  /// Latest pointer position per actor, consumed at most once per vsync.
  final Map<MascotActorId, Offset> _pendingDragSurface = {};
  final Map<MascotActorId, Offset> _grabOffsets = {};

  /// Latest frame per actor (animation clock, independent of the move clock).
  final Map<MascotActorId, QFrameSnapshot?> _frames = {};

  /// Per-actor visual notifier: only the actor that moved or changed frame
  /// rebuilds, never the other actor and never the chat page.
  late final Map<MascotActorId, ValueNotifier<_QMascotVisual>> _visuals;

  QAnimationLibrary? _library;
  QSequenceAnimationController? _anim;
  QActionProjector? _projector;

  bool _timerModeOn = true;
  bool _lifecycleResumed = true;
  bool _animPaused = false;
  bool _disposed = false;
  bool _libraryLoadStarted = false;

  ProviderSubscription<PetState>? _globalSub;
  ProviderSubscription<PetState>? _focusSub;
  bool _stateSeeded = false;

  /// Current mode (tests).
  @visibleForTesting
  MascotStageMode get mode => widget.controller.mode;

  /// Current viewport (tests).
  @visibleForTesting
  MascotViewport? get viewport => widget.controller.viewport;

  /// Last published snapshot this stage renders (tests).
  @visibleForTesting
  MascotSnapshot? get snapshot => _snapshot;

  /// Parsed Q library, once available (tests).
  @visibleForTesting
  QAnimationLibrary? get library => _library;

  /// Current frame for one actor (tests).
  @visibleForTesting
  QFrameSnapshot? frameOf(MascotActorId id) => _frames[id];

  /// The position the renderer currently places the actor's feet at (tests).
  @visibleForTesting
  Offset visualPositionOf(MascotActorId id) => _visuals[id]!.value.position;

  /// Pointer samples waiting for the next vsync (tests: must stay 0..1).
  @visibleForTesting
  int get pendingDragUpdates => _pendingDragSurface.length;

  /// How many times a frame's visual pass ran (P0 D1 invariant: one per vsync,
  /// never one per snapshot).
  @visibleForTesting
  int get visualPasses => _visualPasses;
  int _visualPasses = 0;

  // Per-frame counters for the `stage.frame` trace summary (P0 D5). They are
  // reset by every `stage.frame` event, so they describe "since the last frame".
  int _frameDragSamples = 0;
  int _frameDragMerged = 0;
  int _frameDragRejected = 0;
  int _frameSnapshots = 0;
  int? _frameFirstSampleMs;

  @override
  void initState() {
    super.initState();
    _clock = widget.clock ?? _wallClockMs;
    _visuals = {
      for (final id in MascotActorId.values)
        id: ValueNotifier<_QMascotVisual>(const _QMascotVisual(position: Offset.zero, frame: null)),
    };
    // The Q canvas is 640×720; the viewport must reserve exactly that box.
    widget.controller.setActorSize(const Size(kQMascotCanvasWidth, kQMascotCanvasHeight));
    _runtime = ref.read(mascotRuntimeProvider);
    _ticker = createTicker(_onTick);
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _lifecycleResumed = lifecycle == null || lifecycle == AppLifecycleState.resumed;

    // Subscriptions start without a fireImmediately tick: the first work state
    // is injected inside [_onController], AFTER the pair is seeded on the real
    // surface. Otherwise the init tick would publish snapshot #1 at the logical
    // centre and `seedInitialPair` would (correctly) refuse to move it.
    _globalSub = ref.listenManual<PetState>(
      petScopedStateProvider(PetScope.global),
      (_, next) => _runtime.applyPetState(next),
    );
    _focusSub = ref.listenManual<PetState>(
      petScopedStateProvider(PetScope.focus),
      (_, next) => _runtime.applyPetState(next),
    );

    _runtime.addListener(_onSnapshot);
    widget.controller.addListener(_onController);

    unawaited(_loadLibrary());

    // First binding lands post-frame: calling into the runtime from initState
    // could tick synchronously and setState during the very first build.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onController();
    });
    widget.controller.scheduleSample();
  }

  static int _wallClockMs() => DateTime.now().millisecondsSinceEpoch;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final on = TickerMode.valuesOf(context).enabled;
    if (on != _timerModeOn) {
      _timerModeOn = on;
      _syncAnimationClock();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleResumed = state == AppLifecycleState.resumed;
    _syncAnimationClock();
  }

  /// P0-2 D2: the stage box itself changing (rotation, a keyboard-driven
  /// resize that fires before any perch reports, a window drag) must re-sample
  /// the geometry. Without this the old Viewport stayed bound until some other
  /// listener happened to notify, and the band disagreed with the controls on
  /// screen.
  @override
  void didChangeMetrics() => widget.controller.scheduleSample();

  @override
  void didUpdateWidget(MascotStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
      _onController();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onController);
    _runtime.removeListener(_onSnapshot);
    _globalSub?.close();
    _focusSub?.close();
    _ticker.dispose();
    for (final visual in _visuals.values) {
      visual.dispose();
    }
    _anim?.dispose();
    _projector?.reset();
    // Leaving the tree releases the lease: the runtime stops and any drag
    // transaction is terminated (rolled back) by the runtime itself.
    if (_runtime.isRunning) _runtime.stop();
    super.dispose();
  }

  // -- Q library / clocks ----------------------------------------------------

  Future<void> _loadLibrary() async {
    if (_libraryLoadStarted) return;
    _libraryLoadStarted = true;
    final injected = widget.library;
    if (injected != null) {
      _installLibrary(injected);
      return;
    }
    try {
      final raw = await rootBundle.loadString('assets/pets/zichuan-q/manifest.json');
      if (!mounted) return;
      _installLibrary(QAnimationLibrary.parse(raw));
    } catch (_) {
      // Missing/broken manifest: keep the placeholder. The characters stay
      // visible instead of disappearing.
    }
  }

  void _installLibrary(QAnimationLibrary library) {
    if (!mounted || _library != null) return;
    _library = library;
    _anim = QSequenceAnimationController(library: library, clock: _clock);
    _projector = QActionProjector(library: library);
    _frames
      ..clear()
      ..addEntries([for (final id in MascotActorId.values) MapEntry(id, null)]);
    setState(() {});
    _syncAnimationClock();
    _pumpStageFrame();
  }

  /// Single place that starts/stops the Ticker and freezes/resumes the
  /// animation timelines.
  ///
  /// The Ticker also runs before the library has loaded: positions must
  /// interpolate even while the placeholder is on screen.
  void _syncAnimationClock() {
    if (_disposed) return;
    final active =
        widget.controller.mode == MascotStageMode.duoReady &&
        _runtime.isRunning &&
        _timerModeOn &&
        _lifecycleResumed;
    final now = _clock();
    final animActive = active && _anim != null;
    if (!animActive && !_animPaused) {
      _anim?.pause(now);
      _projector?.pause(now);
      _animPaused = true;
    } else if (animActive && _animPaused) {
      _anim?.resume(now);
      _projector?.resume(now);
      _animPaused = false;
    }
    if (active) {
      if (!_ticker.isActive) _ticker.start();
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  /// One frame: consume at most one drag sample, advance the animation, then
  /// publish the interpolated position and frame to each actor's own notifier.
  void _onTick(Duration _) {
    if (!mounted || _disposed) return;
    final now = _clock();
    final span = MascotTrace.instance.begin('stage.tick');
    // 1) At most one pointer sample per vsync; older samples are dropped, never
    //    replayed (M3.1 §1.2).
    _flushDrag();
    // 2) Exactly ONE animation advance + ONE visual dispatch per frame
    //    (P0-DRAG-BOUNDS-1 D1). The snapshot a drag sample published inside
    //    _flushDrag is read here, after the flush — it no longer renders itself,
    //    which used to double every visual pass of a drag frame.
    final snap = _snapshot ?? _runtime.lastSnapshot;
    var changed = 0;
    if (snap != null) changed = _renderFrame(snap, now);
    _emitFrameSummary(now, changed);
    span.end(data: () => {'visualUpdates': changed});
  }

  /// The ONE visual pass of a frame: advance the animation clock, then push the
  /// interpolated position + frame to each actor's own notifier.
  int _renderFrame(MascotSnapshot snap, int nowMs) {
    _visualPasses++;
    _applyAnimationFrame(snap, nowMs);
    return _publishVisuals(snap, nowMs);
  }

  /// Emits the per-frame summary (P0 D5) and resets the counters.
  ///
  /// `latencyMs` is the worst case of this frame: from the OLDEST pointer sample
  /// still waiting at frame start to the moment the visual pass runs, so a
  /// single merged burst cannot hide behind an average.
  void _emitFrameSummary(int nowMs, int visualUpdates) {
    final trace = MascotTrace.instance;
    if (trace.enabled) {
      final first = _frameFirstSampleMs;
      trace.instant(
        'stage.frame',
        data: () => {
          'dragSamples': _frameDragSamples,
          'dragMerged': _frameDragMerged,
          'dragRejected': _frameDragRejected,
          'snapshots': _frameSnapshots,
          'visualUpdates': visualUpdates,
          'latencyMs': first == null ? null : nowMs - first,
        },
      );
    }
    _frameDragSamples = 0;
    _frameDragMerged = 0;
    _frameDragRejected = 0;
    _frameSnapshots = 0;
    _frameFirstSampleMs = null;
  }

  /// Plays pending projection commands, advances the controller and stores any
  /// frame that changed. Returns true when at least one frame changed.
  bool _applyAnimationFrame(MascotSnapshot? snap, int nowMs) {
    final anim = _anim;
    final projector = _projector;
    if (snap == null || anim == null || projector == null) return false;
    // P0-2 D4: a coast ends exactly when the runtime drops the actor's move.
    // Detected here, before the projector runs, so the landing frame is the
    // first frame after the coast — never a frame late and never twice.
    if (_flinging.isNotEmpty) {
      for (final id in _flinging.toList(growable: false)) {
        if (snap.actor(id).movement != null) continue;
        _flinging.remove(id);
        projector.cueFlingEnd(id);
        MascotTrace.instance.instant('drag.fling.end', actor: id.wire);
      }
    }
    final span = MascotTrace.instance.begin('stage.animation');
    var commands = 0;
    for (final command in projector.update(snap, nowMs)) {
      commands++;
      anim.play(
        MascotPlayCommand(
          actor: command.actor,
          actionId: command.action,
          facing: command.facing,
          loop: command.loop,
          speed: 1,
        ),
      );
    }
    anim.advance(nowMs);
    var changed = false;
    for (final id in MascotActorId.values) {
      final next = anim.frameOf(id);
      if (!_sameFrame(_frames[id], next)) {
        _frames[id] = next;
        changed = true;
      }
    }
    span.end(data: () => {'commands': commands, 'framesChanged': changed});
    return changed;
  }

  /// Interpolated position + current frame, pushed per actor.
  /// Returns how many actors' notifiers actually changed (0 means the
  /// snapshot arrived but nothing visible moved — the M3.2-A double-publish
  /// question).
  int _publishVisuals(MascotSnapshot snap, int nowMs) {
    var changed = 0;
    for (final id in MascotActorId.values) {
      final next = _QMascotVisual(
        position: mascotVisualPosition(snap.actor(id), nowMs),
        frame: _frames[id],
      );
      final notifier = _visuals[id]!;
      if (notifier.value != next) {
        notifier.value = next;
        changed++;
      }
    }
    MascotTrace.instance.instant('stage.visuals', data: () => {'changedActors': changed});
    return changed;
  }

  static bool _sameFrame(QFrameSnapshot? a, QFrameSnapshot? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    return identical(a.clip, b.clip) && a.index == b.index && a.finished == b.finished;
  }

  /// Immediate single visual pass, used by the library install, by controller
  /// rebinds and as the fallback while the vsync loop is not running.
  ///
  /// Gestures deliberately do NOT call this any more (P0 D1): they change runtime
  /// state, and the next vsync draws it once.
  void _pumpStageFrame() {
    if (!mounted || _disposed) return;
    final span = MascotTrace.instance.begin('stage.pump');
    final snap = _snapshot ?? _runtime.lastSnapshot;
    if (snap == null) {
      span.end();
      return;
    }
    final now = _clock();
    final changed = _renderFrame(snap, now);
    _emitFrameSummary(now, changed);
    span.end(data: () => {'visualUpdates': changed});
  }

  void _onSnapshot(MascotSnapshot s) {
    if (!mounted || _disposed) return;
    final span = MascotTrace.instance.begin('stage.snapshot', data: () => {'seq': s.snapshotSeq});
    final first = _snapshot == null;
    _snapshot = s;
    _frameSnapshots++;
    _syncAnimationClock();
    span.end();
    // P0 D1: a snapshot carries STATE only. The frame is drawn by the vsync
    // tick, once. When the ticker cannot run (paused, TickerMode off, no usable
    // binding yet) render here so state never becomes invisible.
    if (!_ticker.isActive) _pumpStageFrame();
    // The stage only rebuilds when the Stack itself must appear; per-actor
    // updates go through the notifiers.
    if (first) setState(() {});
  }

  /// The ONE place the renderer touches the runtime's lifecycle.
  void _onController() {
    if (!mounted || _disposed) return;
    final vp = widget.controller.viewport;
    // Seed the pair on the first usable surface BEFORE binding publishes the
    // first snapshot; afterwards the runtime keeps its identity (no teleport).
    if (widget.controller.mode == MascotStageMode.duoReady && vp != null) {
      final placement = vp.chatPairPlacement();
      if (placement != null) {
        // P0-DRAG-BOUNDS-1: no `Offset(0, -1)` compensation any more. The
        // logical frame's bottom edge is a legal pose now, so the pair stands
        // exactly on the perch's top edge, where the art puts its feet.
        _runtime.seedInitialPair(
          viewport: vp,
          a: vp.toLogical(placement.a),
          b: vp.toLogical(placement.b),
        );
      }
    }
    if (!_stateSeeded) {
      _stateSeeded = true;
      // Feed PetState before the first published snapshot.
      _runtime.applyPetState(ref.read(petScopedStateProvider(PetScope.global)));
      _runtime.applyPetState(ref.read(petScopedStateProvider(PetScope.focus)));
    }
    _runtime.bindViewport(vp);
    if (widget.controller.mode != MascotStageMode.duoReady) {
      if (_runtime.isRunning) _runtime.stop();
      // A coast can never survive the surface going away: drop the pending
      // landing bookkeeping with the runtime that owned it.
      _flinging.clear();
    } else if (!_runtime.isRunning) {
      _runtime.start();
    }
    _syncAnimationClock();
    _pumpStageFrame();
    if (mounted) setState(() {});
  }

  // -- gestures --------------------------------------------------------------

  void _startDrag(MascotActorId id, DragStartDetails details) {
    final now = _clock();
    final result = _runtime.handleDragStart(id);
    MascotTrace.instance.instant(
      'drag.start',
      actor: id.wire,
      generation: result is DragStarted ? result.token.generation : null,
      data: () => {'result': result.runtimeType.toString()},
    );
    if (result case DragStarted(:final token)) {
      final vp = widget.controller.viewport;
      final snap = _snapshot ?? _runtime.lastSnapshot;
      final p = _toStage(details.globalPosition);
      if (vp != null && snap != null && p != null) {
        // The grab offset must be measured against what the user actually sees
        // (the interpolated foot), not the last director sample.
        final foot = vp.toSurface(mascotVisualPosition(snap.actor(id), now));
        _grabOffsets[id] = p - foot;
      } else {
        _grabOffsets.remove(id);
      }
      _tokens[id] = token;
      _lastDragSurface.remove(id);
      _pendingDragSurface.remove(id);
      // A real drag start is the only source of drag_lift.
      _projector?.cueDragStart(id);
    }
  }

  /// Records the newest pointer position only. The runtime is updated once per
  /// vsync in [_flushDrag], so a burst of pointer events cannot queue up.
  void _updateDrag(MascotActorId id, Offset globalPosition) {
    if (_tokens[id] == null) return;
    final surface = _toStage(globalPosition);
    if (surface == null) return;
    final grab = _grabOffsets[id];
    final desired = grab == null ? surface : surface - grab;
    // A second sample for the same actor inside one frame is a merge, not a
    // queue entry (P0 D5 counts them; the map only ever holds the newest).
    if (_pendingDragSurface.containsKey(id)) _frameDragMerged++;
    _lastDragSurface[id] = desired;
    _pendingDragSurface[id] = desired;
    _frameFirstSampleMs ??= _clock();
    MascotTrace.instance.instant(
      'pointer.sample',
      actor: id.wire,
      generation: _tokens[id]?.generation,
      data: () => {'pendingActors': _pendingDragSurface.length},
    );
  }

  /// Consumes at most one pending sample per actor, from the Ticker only.
  ///
  /// A release does NOT flush first any more (P0 D2): `_endDrag` hands the
  /// newest sample straight to `handleDragEnd`, which validates the same
  /// coordinate through the same kernel and publishes once.
  void _flushDrag() {
    if (_pendingDragSurface.isEmpty) return;
    final span = MascotTrace.instance.begin(
      'drag.flush',
      data: () => {'samples': _pendingDragSurface.length, 'merged': _frameDragMerged},
    );
    final entries = _pendingDragSurface.entries.toList(growable: false);
    for (final entry in entries) {
      _pendingDragSurface.remove(entry.key);
      final token = _tokens[entry.key];
      if (token == null) continue;
      // An accepted update always forces a publish, so an unchanged sequence
      // number is exactly "the director refused this position".
      final before = _runtime.lastSnapshot?.snapshotSeq ?? 0;
      _runtime.handleDragUpdate(token, entry.value);
      _frameDragSamples++;
      if ((_runtime.lastSnapshot?.snapshotSeq ?? 0) == before) _frameDragRejected++;
    }
    span.end();
  }

  void _endDrag(MascotActorId id, DragEndDetails details) {
    // P0 D2: the newest pointer sample IS the release position. The old code
    // flushed it as a separate dragUpdate, then ended the transaction, then
    // pumped — three publishes and three visual passes for one gesture end.
    // handleDragEnd validates the same final coordinate through the same kernel
    // and sweeps from lastAcceptedPosition, so one publish is enough and the
    // resulting picture is identical.
    final pending = _pendingDragSurface.remove(id);
    final last = _lastDragSurface.remove(id);
    _grabOffsets.remove(id);
    final span = MascotTrace.instance.begin(
      'drag.end',
      actor: id.wire,
      generation: _tokens[id]?.generation,
      data: () => {'pendingExisted': pending != null},
    );
    final token = _tokens.remove(id);
    if (token == null) {
      span.end(data: () => {'outcome': 'noToken'});
      return;
    }
    final surface = pending ?? last;
    if (surface == null) {
      _runtime.handleDragCancel(token);
      _projector?.cueDragCancel(id);
      span.end(data: () => {'outcome': 'cancelled'});
      return;
    }
    // P0-2 D4: the release velocity decides between an ordinary landing and a
    // bounded coast. The stage never interprets the velocity itself — it hands
    // the raw stage-pixel velocity over and lets the runtime/director convert it
    // through the viewport.
    final velocity = details.velocity.pixelsPerSecond;
    final outcome = _runtime.handleDragEnd(token, surface, velocityPxPerSec: velocity);
    switch (outcome) {
      case MascotDragEndOutcome.flinging:
        // Keep the lift pose while the runtime coasts; `drag_land` waits for
        // the coast to finish (see _applyAnimationFrame).
        _flinging.add(id);
        _projector?.cueFlingStart(id);
      case MascotDragEndOutcome.landed:
        _projector?.cueDragEnd(id);
      case MascotDragEndOutcome.stale:
        break;
    }
    span.end(
      data: () => {
        'outcome': outcome.name,
        'speedPx': velocity.distance.round(),
      },
    );
  }

  void _cancelDrag(MascotActorId id) {
    final token = _tokens.remove(id);
    _lastDragSurface.remove(id);
    _grabOffsets.remove(id);
    _pendingDragSurface.remove(id);
    _flinging.remove(id);
    if (token != null) {
      MascotTrace.instance.instant('drag.cancel', actor: id.wire, generation: token.generation);
      _runtime.handleDragCancel(token);
      // Cancelled on purpose: safe recovery, never a landing pose.
      _projector?.cueDragCancel(id);
    }
  }

  void _tapActor(MascotActorId id) {
    _runtime.handleTap(id);
    _projector?.cueTap(id);
  }

  void _touchActor(MascotActorId id) {
    // 长按 = 摸一下：有真实手势来源，不产生随机触摸。
    _projector?.cueTouch(id);
  }

  Offset? _toStage(Offset globalPosition) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached) return null;
    return box.globalToLocal(globalPosition);
  }

  @override
  Widget build(BuildContext context) {
    final box = context.findRenderObject();
    if (widget.controller.mode == MascotStageMode.duoReady &&
        box is RenderBox &&
        box.hasSize &&
        box.size != widget.controller.stageSize) {
      // The band is derived from this size + the perch rects; if the box moved
      // since the last sample, re-sample after this frame (never inside build).
      widget.controller.scheduleSample();
    }
    final vp = widget.controller.viewport;
    final snap = _snapshot ?? _runtime.lastSnapshot;
    if (widget.controller.mode != MascotStageMode.duoReady || vp == null || snap == null) {
      return const SizedBox.shrink();
    }
    final visible = widget.visibleActors;
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final id in MascotActorId.values)
          if (visible == null || visible.contains(id))
          _QActorLayer(
            id: id,
            visual: _visuals[id]!,
            viewport: vp,
            library: _library,
            warmup: widget.warmup,
            onTap: () => _tapActor(id),
            onLongPress: () => _touchActor(id),
            onPanStart: (d) => _startDrag(id, d),
            onPanUpdate: (d) => _updateDrag(id, d.globalPosition),
            onPanEnd: (details) => _endDrag(id, details),
            onPanCancel: () => _cancelDrag(id),
          ),
      ],
    );
  }
}

/// One actor's independently rebuilt layer.
///
/// Lives as a Stack child so `Positioned` still belongs to the Stack; the
/// `ValueListenableBuilder` rebuilds only this actor when its position or frame
/// changes.
class _QActorLayer extends StatelessWidget {
  const _QActorLayer({
    required this.id,
    required this.visual,
    required this.viewport,
    required this.library,
    required this.warmup,
    required this.onTap,
    required this.onLongPress,
    required this.onPanStart,
    required this.onPanUpdate,
    required this.onPanEnd,
    required this.onPanCancel,
  });

  final MascotActorId id;
  final ValueNotifier<_QMascotVisual> visual;
  final MascotViewport viewport;
  final QAnimationLibrary? library;
  final bool warmup;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final GestureDragStartCallback onPanStart;
  final GestureDragUpdateCallback onPanUpdate;
  final GestureDragEndCallback onPanEnd;
  final VoidCallback onPanCancel;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<_QMascotVisual>(
    valueListenable: visual,
    builder: (context, value, _) {
      // Same geometry for picture, foot point and hitBounds: one layout object.
      final layout = QMascotLayout.atFoot(
        foot: viewport.toSurface(value.position),
        canvas: library?.canvas ?? kQDefaultCanvas,
        anchor: library?.anchor ?? kQDefaultAnchor,
        height: kQMascotCanvasHeight,
      );
      return Positioned.fromRect(
        rect: layout.rect,
        child: QMascotActorRenderer(
          key: ValueKey<String>('mascot-${id.name}'),
          actor: id,
          layout: layout,
          frame: value.frame,
          hitBounds: library?.hitBoundsOf(id),
          warmup: warmup,
          onTap: onTap,
          onLongPress: onLongPress,
          onPanStart: onPanStart,
          onPanUpdate: onPanUpdate,
          onPanEnd: onPanEnd,
          onPanCancel: onPanCancel,
        ),
      );
    },
  );
}
