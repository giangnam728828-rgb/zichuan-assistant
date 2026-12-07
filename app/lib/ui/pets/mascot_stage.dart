// The in-app duo stage (M2-1 step 3, submission B).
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

import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/gestures.dart';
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
import 'package:dsh_app/pets/pet_signals.dart' show petScopedStateProvider;
import 'package:dsh_app/pets/pet_state.dart' show PetState;

import 'pet_perch.dart' show PerchKind, PerchRegistry, PerchSpot;

/// Declared draw size of one actor in Flutter logical pixels (v24.22 §8).
///
/// Deliberately the single actor box (56×72), NOT the 432-wide pair art: the
/// pair artwork split belongs to M3, and step 3 draws placeholders only.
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
  /// The duo placeholder draws 56×72, but the expression preview draws the
  /// manifest's busts. The controller owns the ONE viewport, so it must be
  /// told which footprint the current renderer really paints: a viewport built
  /// for 56×72 would let a 96dp-tall bust overlap controls that the collision
  /// math believed were clear.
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
    final spot = _topmost(registry.spots(box));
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
      physicalForbidden: registry.avoids(box),
    );
    _publish(vp == null ? MascotStageMode.viewportUnavailable : MascotStageMode.duoReady, vp, spot, box.size);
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
  const MascotStage({super.key, required this.controller});

  final PetStageController controller;

  @override
  ConsumerState<MascotStage> createState() => MascotStageState();
}

class MascotStageState extends ConsumerState<MascotStage> {
  late final MascotRuntime _runtime;

  MascotSnapshot? _snapshot;
  final Map<MascotActorId, DragToken> _tokens = {};
  final Map<MascotActorId, Offset> _lastDragSurface = {};
  final Map<MascotActorId, Offset> _grabOffsets = {};

  ProviderSubscription<PetState>? _globalSub;
  ProviderSubscription<PetState>? _focusSub;

  /// Current mode (tests).
  @visibleForTesting
  MascotStageMode get mode => widget.controller.mode;

  /// Current viewport (tests).
  @visibleForTesting
  MascotViewport? get viewport => widget.controller.viewport;

  /// Last published snapshot this stage renders (tests).
  @visibleForTesting
  MascotSnapshot? get snapshot => _snapshot;

  @override
  void initState() {
    super.initState();
    // This renderer draws the 56×72 placeholder; the controller's viewport
    // must be built for that footprint (the expression preview overrides it
    // with its manifest size while it is the mounted renderer).
    widget.controller.setActorSize(const Size(kMascotDrawWidth, kMascotDrawHeight));
    _runtime = ref.read(mascotRuntimeProvider);

    // 1) Feed PetState FIRST (both scopes, fireImmediately): the runtime must
    // know the work phase before its first tick, otherwise the first snapshot
    // shows an idle pair over a running turn.
    _globalSub = ref.listenManual<PetState>(
      petScopedStateProvider(PetScope.global),
      (_, next) => _runtime.applyPetState(next),
      fireImmediately: true,
    );
    _focusSub = ref.listenManual<PetState>(
      petScopedStateProvider(PetScope.focus),
      (_, next) => _runtime.applyPetState(next),
      fireImmediately: true,
    );

    _runtime.addListener(_onSnapshot);
    widget.controller.addListener(_onController);
    // 2) First binding lands post-frame: calling into the runtime from initState
    //    could tick synchronously and setState during the very first build.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onController();
    });
    widget.controller.scheduleSample();
  }

  @override
  void didUpdateWidget(MascotStage old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
      _onController();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    _runtime.removeListener(_onSnapshot);
    _globalSub?.close();
    _focusSub?.close();
    // Leaving the tree releases the lease: the runtime stops and any drag
    // transaction is terminated (rolled back) by the runtime itself.
    if (_runtime.isRunning) _runtime.stop();
    super.dispose();
  }

  void _onSnapshot(MascotSnapshot s) {
    if (!mounted) return;
    setState(() => _snapshot = s);
  }

  /// The ONE place the renderer touches the runtime's lifecycle.
  ///
  /// Binding happens on every controller update — including a null viewport,
  /// which must CLEAR a stale binding. The lease moves with the mode: leaving
  /// `duoReady` stops the runtime, entering it starts it.
  void _onController() {
    final vp = widget.controller.viewport;
    _runtime.bindViewport(vp);
    if (widget.controller.mode != MascotStageMode.duoReady) {
      if (_runtime.isRunning) _runtime.stop();
    } else if (!_runtime.isRunning) {
      _runtime.start();
    }
    if (mounted) setState(() {});
  }

  // ── gestures (stage coordinates in, controlled runtime calls out) ──────────

  void _startDrag(MascotActorId id, DragStartDetails details) {
    final result = _runtime.handleDragStart(id);
    if (result case DragStarted(:final token)) {
      final vp = widget.controller.viewport;
      final snap = _snapshot ?? _runtime.lastSnapshot;
      final p = _toStage(details.globalPosition);
      if (vp != null && snap != null && p != null) {
        final foot = vp.toSurface(snap.actor(id).position);
        _grabOffsets[id] = p - foot;
      } else {
        _grabOffsets.remove(id);
      }
      _tokens[id] = token;
      _lastDragSurface.remove(id);
    }
  }

  void _updateDrag(MascotActorId id, Offset globalPosition) {
    final token = _tokens[id];
    if (token == null) return;
    final surface = _toStage(globalPosition);
    if (surface == null) return;
    final grab = _grabOffsets[id];
    final desired = grab == null ? surface : surface - grab;
    _lastDragSurface[id] = desired;
    _runtime.handleDragUpdate(token, desired);
  }

  void _endDrag(MascotActorId id) {
    final token = _tokens.remove(id);
    final surface = _lastDragSurface.remove(id);
    _grabOffsets.remove(id);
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
    _grabOffsets.remove(id);
    if (token != null) _runtime.handleDragCancel(token);
  }

  Offset? _toStage(Offset globalPosition) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached) return null;
    return box.globalToLocal(globalPosition);
  }

  @override
  Widget build(BuildContext context) {
    final vp = widget.controller.viewport;
    // The listener may not have fired yet on the very first frame after `start`;
    // falling back to the runtime's last snapshot keeps the actors visible.
    final snap = _snapshot ?? _runtime.lastSnapshot;
    if (widget.controller.mode != MascotStageMode.duoReady || vp == null || snap == null) {
      return const SizedBox.shrink();
    }
    return Stack(
      fit: StackFit.expand,
      children: [for (final id in MascotActorId.values) _actor(id, vp, snap.actor(id))],
    );
  }

  /// One actor: the draw rect IS the hit rect IS `actorRectAt`, so the picture
  /// and the grab area can never disagree (方案 §7). Hit testing is confined to
  /// that rect, so taps on the composer underneath still pass through.
  Widget _actor(MascotActorId id, MascotViewport vp, MascotActor actor) {
    final rect = vp.actorRectAt(actor.position);
    return Positioned.fromRect(
      rect: rect,
      child: GestureDetector(
        key: ValueKey<String>('mascot-${id.name}'),
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onPanStart: (d) => _startDrag(id, d),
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
