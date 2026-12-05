// The in-app duo stage (M2-1 step 3).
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
// While the duo is disabled this widget is never mounted (the old single-pet
// `PetLayer` stays authoritative and its code is untouched).
//
// B2 restores the page contracts the old layer used to publish: Avoid rects
// become physical forbidden zones, Cover hides the duo and drops the binding,
// the work state comes from ONE PetScope (strip → focus, everything else →
// global), and `leading` / `occupied` / `petLayerShown` / `petHeadroom` are
// published again. Rendering interpolates [MascotMovementSpec] between ticks so
// the actors glide instead of jumping at their ETA.

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:dsh_app/pets/mascot/mascot_actor.dart' show MascotActor;
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_provider.dart';
import 'package:dsh_app/pets/mascot/mascot_snapshot.dart';
import 'package:dsh_app/pets/mascot/mascot_viewport.dart';
import 'package:dsh_app/pets/pet_mood.dart' show PetScope;
import 'package:dsh_app/pets/pet_prefs.dart' show petPrefsProvider;
import 'package:dsh_app/pets/pet_signals.dart'
    show
        currentPetPackProvider,
        petClockProvider,
        petHeadroomProvider,
        petLayerShownProvider,
        petMoodProvider,
        petScopedStateProvider;
import 'package:dsh_app/pets/pet_state.dart' show PetBubble, PetBubbleKind, PetState, PetTarget;
import 'package:dsh_app/state/ui_mode_state.dart' show uiModeProvider;

import 'pet_bubble.dart' show PetBubbleSwitcher, PetBubbleView;
import 'pet_menu.dart' show showPetMenu;
import 'pet_perch.dart' show PerchKind, PerchRegistry, PerchSpot;

/// Declared draw size of one actor in Flutter logical pixels (v24.22 §8).
///
/// Deliberately the single actor box (56×72), NOT the 432-wide pair art: the
/// pair artwork split belongs to M3, and step 3 draws placeholders only.
const double kMascotDrawWidth = 56;
const double kMascotDrawHeight = 72;

/// Which stage instance last published the page contracts. Teardown cleanup is
/// deferred to a microtask (Riverpod forbids writes during a build) and must not
/// wipe values a freshly mounted stage already published.
Object? _lastPublisher;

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
  PetStageController({
    required this.registry,
    required this.stageBox,
    required this.logicalBounds,
    this.avoidGap = 8.0,
  });

  final PerchRegistry registry;

  /// The stage's own render box (null while unmounted/detached).
  final RenderBox? Function() stageBox;

  /// Logical frame the runtime's world uses (the config's bounds).
  final Rect logicalBounds;

  /// Padding added around every Avoid rect, mirroring `PetMetrics.avoidGap`.
  /// Passed in by the stage owner so this file never imports `pet_stage.dart`
  /// back (that would be an import cycle).
  final double avoidGap;

  PerchSpot? _spot;
  Size _stageSize = Size.zero;
  MascotViewport? _viewport;
  MascotStageMode _mode = MascotStageMode.noSurface;
  bool _aside = false;
  bool _covered = false;
  List<Rect> _avoid = const [];
  bool _attached = false;
  bool _polling = false;
  bool _disposed = false;

  PerchSpot? get spot => _spot;
  Size get stageSize => _stageSize;
  MascotViewport? get viewport => _viewport;
  MascotStageMode get mode => _mode;

  /// The page says something covers the pet area (sheet, dialog…): the duo must
  /// disappear instead of floating over it.
  bool get covered => _covered;

  /// Physical Avoid rects currently reported by the page (already inflated).
  List<Rect> get avoidRects => _avoid;

  /// Constant false without a usable binding (contract).
  bool get duoViewportUsable => _mode == MascotStageMode.duoReady && _viewport?.isUsable == true;

  /// A real surface exists and nothing covers it. Visibility preferences are
  /// applied by the widget, which owns the Riverpod reads.
  bool get presentable => duoViewportUsable && !_covered;

  /// Samples every frame while mounted: perches move with the keyboard and with
  /// strips rising, neither of which changes the stage size. Sampling is cheap
  /// and [notifyListeners] only fires on a real geometry change.
  void attach() {
    if (_attached) return;
    _attached = true;
    registry.addListener(_wake);
    _wake();
  }

  void setAside(bool aside) {
    if (_aside == aside) return;
    _aside = aside;
    _wake();
  }

  /// Something may have moved: sample after the next frame, and make sure a
  /// frame actually happens.
  void _wake() {
    if (_disposed) return;
    if (!_polling) {
      _polling = true;
      SchedulerBinding.instance.addPostFrameCallback(_sample);
    }
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// The recurring half of the poll rides on frames the app already produces
  /// (layout, keyboard, animations) and must NOT ask for one: requesting a
  /// frame here would make `pumpAndSettle` — and any idle app — never settle.
  void _requestSample() {
    if (_polling || _disposed) return;
    _polling = true;
    SchedulerBinding.instance.addPostFrameCallback(_sample);
  }

  void _sample(Duration _) {
    _polling = false;
    if (_disposed) return;
    // Keep watching while mounted: perch rects move without a size change.
    _requestSample();
    final box = stageBox();
    if (box == null || !box.hasSize || !box.attached) {
      _publish(MascotStageMode.noSurface, null, null, Size.zero, const [], false);
      return;
    }
    final avoid = <Rect>[for (final r in registry.avoids(box)) r.inflate(avoidGap)];
    final covered = registry.covered;
    final spot = _topmost(registry.spots(box));
    if (spot == null) {
      _publish(MascotStageMode.noSurface, null, null, box.size, avoid, covered);
      return;
    }
    // A null viewport is a real state ("this surface cannot hold one actor"),
    // and consumers must clear any previous binding rather than keep it.
    final vp = MascotViewport.tryCreateFromRects(
      logicalBounds: logicalBounds,
      physicalBounds: _physicalBoundsFor(spot, box.size),
      drawWidthPx: kMascotDrawWidth,
      drawHeightPx: kMascotDrawHeight,
      physicalForbidden: avoid,
    );
    // Fail closed: a surface that cannot hold BOTH actors is not a duo surface.
    // Showing them overlapped would make `pairFits` false forever, so drag and
    // interactions could never work (v24.22 §5.4).
    final pair = vp?.initialPairPlacement();
    final ready = vp != null && pair != null;
    _publish(
      ready ? MascotStageMode.duoReady : MascotStageMode.viewportUnavailable,
      ready ? vp : null,
      spot,
      box.size,
      avoid,
      covered,
    );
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

  PerchSpot? _topmost(List<PerchSpot> spots) {
    final candidates = _aside
        ? [
            for (final s in spots)
              if (s.kind == PerchKind.composer) s,
          ]
        : spots;
    PerchSpot? top;
    for (final s in candidates) {
      if (top == null || s.rect.top < top.rect.top - 0.5) top = s;
    }
    return top;
  }

  void _publish(MascotStageMode mode, MascotViewport? vp, PerchSpot? spot, Size stage, List<Rect> avoid, bool covered) {
    if (_disposed) return;
    final changed =
        mode != _mode ||
        !_sameViewport(vp, _viewport) ||
        spot?.perch != _spot?.perch ||
        stage != _stageSize ||
        covered != _covered ||
        !_sameRects(avoid, _avoid);
    _mode = mode;
    _viewport = vp;
    _spot = spot;
    _stageSize = stage;
    _covered = covered;
    _avoid = avoid;
    if (changed) notifyListeners();
  }

  /// Geometry equality, not identity: a fresh viewport object describing the
  /// same surface must NOT be republished, otherwise every frame would rebind
  /// the runtime and re-tick it.
  static bool _sameViewport(MascotViewport? a, MascotViewport? b) {
    if (a == null || b == null) return a == b;
    return a.sameGeometryAs(b);
  }

  static bool _sameRects(List<Rect> a, List<Rect> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if ((a[i].topLeft - b[i].topLeft).distance > 0.25 || a[i].size != b[i].size) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    if (_attached) registry.removeListener(_wake);
    super.dispose();
  }
}

class MascotStage extends ConsumerStatefulWidget {
  const MascotStage({super.key, required this.controller, this.onReveal});

  final PetStageController controller;

  /// Go and look at a bubble's target (the page's existing reveal action).
  final void Function(PetTarget target, PetBubbleKind kind)? onReveal;

  @override
  ConsumerState<MascotStage> createState() => MascotStageState();
}

class MascotStageState extends ConsumerState<MascotStage> with SingleTickerProviderStateMixin {
  late final MascotRuntime _runtime;
  late final Ticker _ticker;
  late final PerchRegistry _registry = widget.controller.registry;

  MascotSnapshot? _snapshot;
  final Map<MascotActorId, DragToken> _tokens = {};
  final Map<MascotActorId, Offset> _lastDragSurface = {};

  ProviderSubscription<PetState>? _stateSub;
  PetScope? _scope;

  /// Runtime clock stamp of the newest snapshot, plus the frame stamp it was
  /// rebased on. Interpolation time = snapshot time + frame delta since then.
  int _snapAtMs = 0;
  Duration _snapFrame = Duration.zero;

  /// Frame stamp of the frame being built. `currentFrameTimeStamp` asserts when
  /// read outside a frame (e.g. inside a gesture callback), so it is sampled
  /// only where it is legal and reused elsewhere.
  Duration _frameNow = Duration.zero;
  bool _rebase = false;

  /// What the page currently sees. Drives lease, UI contracts and rendering.
  bool _shown = false;

  // Write handles captured at init so `dispose` never touches `ref`.
  void Function(double)? _setHeadroom;
  void Function(bool)? _setLayerShown;

  /// Current mode (tests).
  @visibleForTesting
  MascotStageMode get mode => widget.controller.mode;

  /// Current viewport (tests).
  @visibleForTesting
  MascotViewport? get viewport => widget.controller.viewport;

  /// Last published snapshot this stage renders (tests).
  @visibleForTesting
  MascotSnapshot? get snapshot => _snapshot;

  /// Whether the duo is currently presented (tests).
  @visibleForTesting
  bool get shown => _shown;

  /// A drag in flight: the bubble steps aside so it cannot be grabbed through.
  bool get _dragging => _tokens.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _runtime = ref.read(mascotRuntimeProvider);
    _setHeadroom = ref.read(petHeadroomProvider.notifier).set;
    _setLayerShown = ref.read(petLayerShownProvider.notifier).set;
    _ticker = createTicker(_onFrame);
    // Subscribe BEFORE feeding the first PetState: `fireImmediately` can tick
    // and publish synchronously, and a listener attached afterwards would miss
    // that snapshot — the publisher de-duplicates by content, so a missed frame
    // would leave the stage rendering stale positions forever.
    _runtime.addListener(_onSnapshot);
    // Start on the default scope; `_sync` switches as soon as the perch is
    // known (a strip perch means the focused conversation's pet).
    _listenScope(PetScope.global);
    widget.controller.addListener(_onController);
    widget.controller.attach();
    // First binding lands post-frame: calling into the runtime from initState
    // could tick synchronously and setState during the very first build.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync();
    });
  }

  @override
  void didUpdateWidget(MascotStage old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
      _sync();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    _runtime.removeListener(_onSnapshot);
    _stateSub?.close();
    _ticker.dispose();
    if (_runtime.isRunning) _runtime.stop();
    // Leaving the tree releases every page contract it owned: a stale headroom
    // or `occupied` would keep the chat padded for a pet that is no longer
    // there. Deferred because Riverpod forbids provider writes during a build,
    // and skipped when a newer stage already published its own values.
    final me = this;
    Future<void>.microtask(() {
      if (_lastPublisher != me) return;
      _publish(shown: false, kind: null, headroom: 0, leading: false);
      _lastPublisher = null;
    });
    super.dispose();
  }

  // ── scope ──────────────────────────────────────────────────────────────────

  /// Exactly one scope feeds the runtime (old rule: strip → focus, else
  /// global). Two subscriptions would overwrite each other's work phase.
  void _listenScope(PetScope scope) {
    if (_scope == scope) return;
    _scope = scope;
    _stateSub?.close();
    _stateSub = ref.listenManual<PetState>(
      petScopedStateProvider(scope),
      (_, next) => _runtime.applyPetState(next),
      fireImmediately: true,
    );
  }

  PetScope get _scopeForSpot => widget.controller.spot?.kind == PerchKind.strip ? PetScope.focus : PetScope.global;

  // ── runtime ↔ page ─────────────────────────────────────────────────────────

  void _onSnapshot(MascotSnapshot s) {
    if (!mounted) return;
    // A new snapshot re-bases the interpolation clock: positions inside it were
    // resolved at `capturedMs`, which is the runtime's own clock. Publishing can
    // happen between frames (drag callbacks), so the frame stamp is taken in the
    // next build instead of here.
    _snapAtMs = s.capturedMs;
    _rebase = true;
    setState(() => _snapshot = s);
    _syncTicker();
  }

  void _onController() => _sync();

  /// The ONE place the renderer touches the runtime's lifecycle and the page
  /// contracts. Idempotent: called from the controller, the snapshot listener
  /// and once per frame after build.
  void _sync() {
    if (!mounted) return;
    _listenScope(_scopeForSpot);
    final prefs = ref.read(petPrefsProvider);
    final pack = ref.read(currentPetPackProvider);
    final web = ref.read(uiModeProvider).web;
    final now = ref.read(petClockProvider)();
    final visible =
        pack != null &&
        prefs.loaded &&
        prefs.enabled &&
        !prefs.hiddenAt(now) &&
        !web &&
        widget.controller.spot != null &&
        !widget.controller.covered;
    final shown = widget.controller.presentable && visible;

    final vp = shown ? widget.controller.viewport : null;
    // Rebind only on a real geometry change: `bindViewport` re-applies surface
    // restrictions and requests a tick, so calling it every frame would tick
    // the runtime at 60 Hz for nothing.
    final current = _runtime.viewport;
    final same = (current == null && vp == null) || (current != null && vp != null && current.sameGeometryAs(vp));
    if (!same) _runtime.bindViewport(vp);
    if (vp != null) {
      if (!_runtime.isRunning) _runtime.start();
    } else if (_runtime.isRunning) {
      _runtime.stop();
    }
    _publish(
      shown: shown,
      kind: widget.controller.spot?.kind,
      headroom: shown ? (vp?.drawHeightPx ?? 0) : 0,
      leading: pack != null && widget.controller.spot != null,
    );
    final changed = shown != _shown;
    _shown = shown;
    _syncTicker();
    if (changed) setState(() {});
  }

  /// Publishes the four page contracts the old `PetLayerState` used to own.
  ///
  /// Best effort by design: during widget-tree teardown the provider container
  /// may already be gone, in which case there is nobody left to read these
  /// values — the reset must not turn into an exception.
  void _publish({required bool shown, required PerchKind? kind, required double headroom, required bool leading}) {
    _lastPublisher = this;
    // The registry's notifiers die with the parent stage, which unmounts *after*
    // its children — so on teardown these writes can be too late. Providers are
    // reset independently so a dead registry cannot skip the headroom cleanup.
    try {
      final registry = _registry;
      if (registry.leading.value != leading) registry.leading.value = leading;
      final occupied = shown ? kind : null;
      if (registry.occupied.value != occupied) registry.occupied.value = occupied;
    } catch (_) {
      // Registry already disposed (teardown).
    }
    try {
      _setLayerShown?.call(shown);
      _setHeadroom?.call(headroom);
    } catch (_) {
      // Provider container already disposed (app/test teardown).
    }
  }

  // ── interpolation ──────────────────────────────────────────────────────────

  /// Runs only while somebody is actually travelling: no idle frames.
  void _syncTicker() {
    final snap = _snapshot;
    final needs =
        _shown &&
        snap != null &&
        snap.actors.values.any((a) {
          final m = a.movement;
          return m != null && !m.isInstant;
        });
    if (needs && !_ticker.isActive) {
      _ticker.start();
    } else if (!needs && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onFrame(Duration _) {
    if (!mounted || !_shown) return;
    _frameNow = SchedulerBinding.instance.currentFrameTimeStamp;
    if (_rebase) {
      _snapFrame = _frameNow;
      _rebase = false;
    }
    setState(() {});
  }

  /// Runtime-clock time this frame represents.
  int get _interpolatedMs => _snapAtMs + (_frameNow - _snapFrame).inMilliseconds;

  /// Where an actor is drawn right now: its movement spec evaluated
  /// analytically (方案 §4.2 — walking is interpolated, not published per
  /// frame).
  Offset _drawPosition(MascotActor actor) {
    final m = actor.movement;
    if (m == null || m.isInstant) return actor.position;
    return m.positionAt(_interpolatedMs);
  }

  // ── gestures (stage coordinates in, controlled runtime calls out) ──────────

  void _startDrag(MascotActorId id) {
    final result = _runtime.handleDragStart(id);
    if (result case DragStarted(:final token)) {
      _tokens[id] = token;
      _lastDragSurface.remove(id);
    }
  }

  void _updateDrag(MascotActorId id, Offset globalPosition) {
    final token = _tokens[id];
    if (token == null) return;
    final surface = _toStage(globalPosition);
    if (surface == null) return;
    _lastDragSurface[id] = surface;
    _runtime.handleDragUpdate(token, surface);
  }

  void _endDrag(MascotActorId id) {
    final token = _tokens.remove(id);
    final surface = _lastDragSurface.remove(id);
    if (token == null) return;
    if (surface == null) {
      _runtime.handleDragCancel(token);
      return;
    }
    _runtime.handleDragEnd(token, surface);
  }

  void _cancelDrag(MascotActorId id) {
    final token = _tokens.remove(id);
    _lastDragSurface.remove(id);
    if (token != null) _runtime.handleDragCancel(token);
  }

  Offset? _toStage(Offset globalPosition) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached) return null;
    return box.globalToLocal(globalPosition);
  }

  // ── bubble / menu (reuse the existing views, do not re-implement) ─────────

  /// Bubble dismissal goes through the mood controller of the scope currently
  /// feeding the runtime (strip → focus, otherwise global).
  void _dismissBubble(String id) {
    ref.read(petMoodProvider(_scope ?? PetScope.global).notifier).dismissBubble(id);
  }

  /// Long press on either actor opens the ONE existing menu (it performs the
  /// swap / hide / settings actions itself).
  Future<void> _openMenu() async {
    final pack = ref.read(currentPetPackProvider);
    if (pack == null || !mounted) return;
    await showPetMenu(context, pack: pack);
  }

  /// The bubble floats above the duo as a whole: horizontally centred on the
  /// pair's bounding box and kept inside the stage.
  Widget _bubbleLayer(PetBubble bubble, MascotViewport vp, MascotSnapshot snap) {
    const room = 160.0;
    const margin = 8.0;
    final rects = [for (final id in MascotActorId.values) vp.actorRectAt(_drawPosition(snap.actor(id)))];
    final left = rects.map((r) => r.left).reduce(math.min);
    final right = rects.map((r) => r.right).reduce(math.max);
    final top = rects.map((r) => r.top).reduce(math.min);
    final stage = widget.controller.stageSize;
    final width = math.max(0.0, stage.width - 2 * margin);
    final centre = (left + right) / 2;
    final x = (centre - width / 2).clamp(margin, math.max(margin, stage.width - margin - width)).toDouble();
    final y = math.max(0.0, top - room - 6);
    return Positioned.fromRect(
      rect: Rect.fromLTWH(x, y, width, room),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: PetBubbleSwitcher(
          child: _BubbleSwipe(
            key: ValueKey<String>(bubble.id),
            onSwipeUp: () => _dismissBubble(bubble.id),
            child: PetBubbleView(
              bubble: bubble,
              onTap: () {
                _dismissBubble(bubble.id);
                widget.onReveal?.call(bubble.target, bubble.kind);
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Legal place to read the frame stamp (see `_frameNow`).
    _frameNow = SchedulerBinding.instance.currentFrameTimeStamp;
    if (_rebase) {
      _snapFrame = _frameNow;
      _rebase = false;
    }
    // Page contracts must follow preference/cover changes even when no snapshot
    // and no controller event arrives (hiding the pet is one such change).
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync();
    });
    final vp = widget.controller.viewport;
    // The listener may not have fired yet on the very first frame after `start`;
    // falling back to the runtime's last snapshot keeps the actors visible.
    final snap = _snapshot ?? _runtime.lastSnapshot;
    if (!_shown || vp == null || snap == null) {
      return const SizedBox.shrink();
    }
    final scoped = ref.watch(petScopedStateProvider(_scope ?? PetScope.global));
    final bubble = _dragging ? null : scoped.bubble;
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final id in MascotActorId.values) _actor(id, vp, snap.actor(id)),
        if (bubble != null) _bubbleLayer(bubble, vp, snap),
      ],
    );
  }

  /// One actor: the draw rect IS the hit rect IS `actorRectAt`, so the picture
  /// and the grab area can never disagree (方案 §7). Hit testing is confined to
  /// that rect, so taps on the composer underneath still pass through.
  Widget _actor(MascotActorId id, MascotViewport vp, MascotActor actor) {
    final rect = vp.actorRectAt(_drawPosition(actor));
    return Positioned.fromRect(
      rect: rect,
      child: GestureDetector(
        key: ValueKey<String>('mascot-${id.name}'),
        behavior: HitTestBehavior.opaque,
        onLongPress: _openMenu,
        onPanStart: (_) => _startDrag(id),
        onPanUpdate: (d) => _updateDrag(id, d.globalPosition),
        onPanEnd: (_) => _endDrag(id),
        onPanCancel: () => _cancelDrag(id),
        child: CustomPaint(
          painter: _ActorPainter(id: id, action: actor.currentAction),
        ),
      ),
    );
  }
}

/// An upward flick sends the bubble away without opening anything (same
/// threshold as the single-pet layer; the widget itself is private there, so it
/// is mirrored here rather than copied wholesale).
class _BubbleSwipe extends StatelessWidget {
  const _BubbleSwipe({super.key, required this.onSwipeUp, required this.child});

  final VoidCallback onSwipeUp;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onVerticalDragEnd: (d) {
      if ((d.primaryVelocity ?? 0) < -150) onSwipeUp();
    },
    child: child,
  );
}

/// Placeholder art (M3 brings the real pack): a rounded body plus a letter, so
/// the two actors are distinguishable and a wrong ordering is obvious.
class _ActorPainter extends CustomPainter {
  const _ActorPainter({required this.id, required this.action});

  final MascotActorId id;
  final String action;

  @override
  void paint(Canvas canvas, Size size) {
    final body = Paint()..color = id == MascotActorId.a ? const Color(0xFF7FB3D5) : const Color(0xFFB39DDB);
    final rect = Rect.fromLTWH(0, 0, size.width, size.height);
    canvas.drawRRect(RRect.fromRectAndRadius(rect.deflate(2), const Radius.circular(10)), body);
    final label = TextPainter(
      text: TextSpan(
        text: id == MascotActorId.a ? 'A' : 'B',
        style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 20, fontWeight: FontWeight.w700),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    label.paint(canvas, Offset((size.width - label.width) / 2, (size.height - label.height) / 2));
  }

  @override
  bool shouldRepaint(_ActorPainter old) => old.id != id || old.action != action;
}
