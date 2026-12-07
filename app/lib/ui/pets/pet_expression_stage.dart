// 第一批双角色表情预览（PET-PREVIEW-1）。
//
// 这是「体验版」，不是完整桌宠：两张表情素材是头肩图，所以两位角色各自站在
// 舞台的左右两侧，不伪装走路；双人动作仍用仓库原有的同框图集一次性播放。
//
// 与旧 PetLayer 的关系：
//   * 由 PetStage 在 `--dart-define=petDuoPreview=true` 且清单加载成功时才挂载；
//   * 其余情况（正式包、清单缺失、素材损坏）继续走旧 PetLayer，本文件不接管；
//   * 可见性、隐藏、Cover、网页模式等规则沿用同一套 PetPrefs / PerchRegistry。
//
// PET-CHAT-UX-1：位置不再由本文件猜 30% / 70%。正式预览绑定唯一的
// MascotRuntime，A/B 的脚点来自 Runtime Snapshot（真实 viewport、真实控件
// 禁区、真实角色尺寸）；本文件只负责把逻辑坐标映射成两张图的绘制矩形、
// 抓取偏移、alpha 命中区和消息列表的可见 headroom。
//
// 性能：没有常驻 Ticker；表情是静态图片，只在状态变化 / 用户点击 / 稀疏的
// 自主变化时换一张；两位角色各自 RepaintBoundary，A 变化不重绘 B。


import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../pets/expression/expression_engine.dart';
import '../../pets/expression/expression_manifest.dart';
import '../../pets/mascot/mascot_ids.dart';
import '../../pets/mascot/mascot_runtime.dart';
import '../../pets/mascot/mascot_runtime_provider.dart';
import '../../pets/mascot/mascot_snapshot.dart';
import '../../pets/mascot/mascot_viewport.dart';
import '../../pets/pet_mood.dart';
import '../../pets/pet_pack.dart';
import '../../pets/pet_prefs.dart';
import '../../pets/pet_signals.dart';
import '../../pets/pet_state.dart';
import '../../state/ui_mode_state.dart';
import '../theme/theme.dart';
import 'mascot_stage.dart' show MascotStageMode, PetStageController;
import 'pet_menu.dart';
import 'pet_perch.dart';
import 'pet_sprite.dart';

/// 舞台左右两侧的落点（占可站立宽度的比例）。
const _leftShare = 0.30;
const _rightShare = 0.70;

/// 消息底边与角色 alpha 可见顶部之间的目标空隙（设备预览参数）。
const _messageGap = 10.0;

/// 当前素材下一位角色的绘制高度（逻辑像素）。
///
/// 与本文件的渲染同一个公式：清单的 [PetExpression.displayHeight] 乘以
/// 宠物设置里的身高比例。舞台控制器用它建立真实 footprint，不能再用
/// 56×72 的占位尺寸。
double expressionDisplayHeight(PetExpression expression, PetPrefs prefs) {
  final scale = (prefs.bodyHeight / 30).clamp(0.5, 2.0);
  return expression.displayHeight * scale;
}

/// 双人预览的绘制尺寸（取两人中较大的一个）。
Size expressionDuoSize(ExpressionManifest manifest, PetPrefs prefs) {
  var width = 0.0;
  var height = 0.0;
  for (final id in ExpressionActorId.values) {
    final expression = manifest.actor(id).expressions.first;
    final h = expressionDisplayHeight(expression, prefs);
    width = math.max(width, h * expression.aspect);
    height = math.max(height, h);
  }
  return Size(width, height);
}

class PetExpressionDuoPreview extends ConsumerStatefulWidget {
  const PetExpressionDuoPreview({
    super.key,
    required this.manifest,
    required this.controller,
    required this.registry,
  });

  final ExpressionManifest manifest;
  final PetStageController controller;
  final PerchRegistry registry;

  @override
  ConsumerState<PetExpressionDuoPreview> createState() => PetExpressionDuoPreviewState();
}

class PetExpressionDuoPreviewState extends ConsumerState<PetExpressionDuoPreview> with WidgetsBindingObserver {
  late DuoExpressionController _engine;
  late final MascotRuntime _runtime;
  MascotSnapshot? _snapshot;

  /// Geometry this renderer last bound into the runtime. A new viewport means a
  /// new surface (keyboard, rotation, plugin row): rebind and let the runtime
  /// clamp/terminate any transaction safely.
  MascotViewport? _boundViewport;

  PetStateName? _applied;
  bool _appVisible = true;
  bool _ticking = true;
  bool _disposed = false;
  bool _publishScheduled = false;
  bool _registryRebuildScheduled = false;
  ({bool shown, PerchKind? kind, double headroom})? _pendingPublish;

  // ONE transaction at a time. A second pointer's start is refused by the
  // runtime (`DragRejectedAlreadyDragging`) and never touches these fields.
  DragToken? _dragToken;
  ExpressionActorId? _dragActor;
  Offset? _grabOffset;
  Offset? _lastDragSurface;

  /// Current表情（测试）：`a:neutral_01`。
  @visibleForTesting
  String faceOf(ExpressionActorId id) => '${id.wire}:${_engine.face(id).expression.id}';

  @visibleForTesting
  String? get pairKey => _engine.pairScene.value?.scene.key;

  @visibleForTesting
  DuoExpressionController get engine => _engine;

  @visibleForTesting
  MascotRuntime get runtime => _runtime;

  @visibleForTesting
  MascotViewport? get viewport => widget.controller.viewport;

  @visibleForTesting
  PerchSpot? get perchSpot => widget.controller.spot;

  /// The live drag transaction (tests): token + the grab offset captured at
  /// pan start. Null when no transaction is active.
  @visibleForTesting
  DragToken? get dragToken => _dragToken;

  @visibleForTesting
  Offset? get grabOffset => _grabOffset;

  /// 当前 A/B 的绘制矩形（舞台坐标，测试/真机核对用）。
  @visibleForTesting
  Rect? actorRectOf(ExpressionActorId id) {
    final vp = widget.controller.viewport;
    final foot = _feet[id];
    if (vp == null || foot == null) return null;
    final expression = _engine.face(id).expression;
    final h = expressionDisplayHeight(expression, ref.read(petPrefsProvider));
    final w = h * expression.aspect;
    return Rect.fromLTWH(foot.dx - expression.anchorX * w, foot.dy - expression.anchorY * h, w, h);
  }

  /// 当前 A/B 的 alpha 可见矩形（舞台坐标）。
  @visibleForTesting
  Rect? visibleRectOf(ExpressionActorId id) {
    final rect = actorRectOf(id);
    if (rect == null) return null;
    final e = _engine.face(id).expression;
    return _alphaRect(rect, e);
  }

  /// 当前 A/B 的触控命中矩形（舞台坐标；与可见身体一致）。
  @visibleForTesting
  Rect? hitRectOf(ExpressionActorId id) => visibleRectOf(id);

  final Map<ExpressionActorId, Offset?> _feet = {};
  double _lastHeadroom = 0;

  @visibleForTesting
  double get lastHeadroom => _lastHeadroom;

  @override
  void initState() {
    super.initState();
    _engine = DuoExpressionController(manifest: widget.manifest);
    _runtime = ref.read(mascotRuntimeProvider);
    _runtime.addListener(_onSnapshot);
    widget.controller.addListener(_onController);
    WidgetsBinding.instance.addObserver(this);
    widget.registry.addListener(_onRegistry);
    final initial = ref.read(petScopedStateProvider(PetScope.global)).state;
    _applied = initial;
    _engine.start(initial);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onController();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ticking = TickerMode.valuesOf(context).enabled;
    _syncActive();
  }

  @override
  void didUpdateWidget(PetExpressionDuoPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != widget.registry) {
      oldWidget.registry.removeListener(_onRegistry);
      widget.registry.addListener(_onRegistry);
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
      _boundViewport = null;
      _onController();
    }
    if (!identical(oldWidget.manifest, widget.manifest)) {
      _engine.dispose();
      _engine = DuoExpressionController(manifest: widget.manifest)..start(_applied ?? PetStateName.idle);
      // A different asset set can have a different draw size; the stage
      // controller is told from PetStage.build via expressionDuoSize.
      widget.controller.scheduleSample();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appVisible = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    _syncActive();
  }

  /// True while this renderer is the one whose viewport the runtime holds.
  /// A newer page may bind before this one disposes; the old renderer must
  /// then leave the runtime alone instead of unbinding the new surface.
  bool get _ownsBinding => _boundViewport != null && identical(_runtime.viewport, _boundViewport);

  void _syncActive() {
    if (_disposed) return;
    final active = mounted && _appVisible && _ticking;
    _engine.setActive(active);
    if (!active) {
      _clearDrag(cancel: true);
      if (_ownsBinding && _runtime.isRunning) _runtime.stop();
    } else {
      _onController();
    }
  }

  void _onRegistry() {
    if (_disposed || !mounted) return;
    widget.controller.scheduleSample();
    // A PetAvoid can flip active while its parent is building (the jump key
    // appearing). Marking this widget dirty right now would be a build-phase
    // setState; coalesce to one post-frame rebuild instead.
    if (_registryRebuildScheduled) return;
    _registryRebuildScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _registryRebuildScheduled = false;
      if (mounted) setState(() {});
    });
  }

  void _onSnapshot(MascotSnapshot snapshot) {
    if (_disposed || !mounted) return;
    setState(() {
      _snapshot = snapshot;
      // Positions now come from the runtime; the fallback is only for the
      // first frame(s) before the first publish.
    });
  }

  /// The ONE place this renderer touches the runtime lifecycle: bind the real
  /// viewport (or clear it), seed the first stand pair from the viewport's
  /// legal floor, then start/stop with the page's active state.
  void _onController() {
    if (_disposed || !mounted) return;
    final vp = widget.controller.viewport;
    if (vp == null || widget.controller.mode != MascotStageMode.duoReady) {
      _clearDrag(cancel: true);
      // Do not clear a surface another (newer) page already owns.
      if (_boundViewport == null || _ownsBinding) {
        _runtime.bindViewport(null);
        if (_runtime.isRunning) _runtime.stop();
      }
      _boundViewport = null;
      _feet.clear();
      if (mounted) setState(() {});
      return;
    }
    if (!identical(vp, _boundViewport)) {
      final placement = vp.chatPairPlacement(leftShare: _leftShare, rightShare: _rightShare);
      final fallback = placement ?? vp.initialPairPlacement();
      if (_runtime.lastSnapshot == null && fallback != null) {
        _runtime.seedInitialPair(
          viewport: vp,
          a: vp.toLogical(fallback.a),
          b: vp.toLogical(fallback.b),
        );
      }
      _runtime.bindViewport(vp);
      _boundViewport = vp;
    }
    if (mounted && _appVisible && _ticking && !_runtime.isRunning) _runtime.start();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _disposed = true;
    // Detach first: cancelling a drag publishes a snapshot, and a listener on
    // a state that is being disposed must not call setState.
    widget.controller.removeListener(_onController);
    _runtime.removeListener(_onSnapshot);
    _clearDrag(cancel: true);
    widget.registry.removeListener(_onRegistry);
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsBinding) {
      if (_runtime.isRunning) _runtime.stop();
      _runtime.bindViewport(null);
    }
    // The stage's shared state must not outlive the renderer: perches stop
    // leading, the run strip gets its tail back, the empty state its whale.
    widget.registry.leading.value = false;
    widget.registry.occupied.value = null;
    try {
      ref.read(petLayerShownProvider.notifier).set(false);
      ref.read(petHeadroomProvider.notifier).set(0);
    } on Object {
      // The provider container is going away with the page.
    }
    _engine.dispose();
    super.dispose();
  }

  /// Tells the rest of the page what it needs to know about the pet: perches
  /// lead their layer links (the actors follow the composer in the same
  /// frame), the strip hides its tail, the empty state its whale, and the
  /// list keeps room for the busts. Post-frame: these are listened to in
  /// build. The latest value wins; at most one callback is pending.
  void _publish({required bool shown, PerchKind? kind, required double headroom}) {
    _pendingPublish = (shown: shown, kind: kind, headroom: headroom);
    if (_publishScheduled) return;
    _publishScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _publishScheduled = false;
      final next = _pendingPublish;
      _pendingPublish = null;
      if (!mounted || next == null) return;
      final registry = widget.registry;
      if (registry.leading.value != next.shown) registry.leading.value = next.shown;
      final occupied = next.shown ? next.kind : null;
      if (registry.occupied.value != occupied) registry.occupied.value = occupied;
      ref.read(petLayerShownProvider.notifier).set(next.shown);
      ref.read(petHeadroomProvider.notifier).set(next.shown ? next.headroom : 0);
    });
  }

  Future<void> _menu() async {
    final pack = ref.read(currentPetPackProvider);
    if (pack == null) return;
    await showPetMenu(context, pack: pack);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(petPrefsProvider);
    final web = ref.watch(uiModeProvider.select((m) => m.web));
    _engine.setAffection(prefs.affection);
    _engine.setPace(prefs.idlePace.scale);
    _engine.setReducedMotion(AppMotion.reduced(context));

    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final spot = widget.controller.spot;
        final vp = widget.controller.viewport;
        if (spot == null || vp == null) {
          _feet.clear();
          _publish(shown: false, headroom: 0);
          return const SizedBox.shrink();
        }
        // 与旧 PetLayer 同一条规则：站在思考条上时看本对话，否则看全局。
        final scope = spot.kind == PerchKind.strip ? PetScope.focus : PetScope.global;
        final pet = ref.watch(petScopedStateProvider(scope));
        if (pet.state != _applied) {
          _applied = pet.state;
          final next = pet.state;
          // 不在 build 里改 Notifier（会在构建期触发监听者重建）。
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _engine.applyState(next);
          });
        }
        final now = ref.read(petClockProvider)();
        final shown = prefs.loaded && prefs.enabled && !prefs.hiddenAt(now) && !web && !widget.registry.covered;

        final snap = _snapshot ?? _runtime.lastSnapshot;
        final floor = vp.chatPairPlacement(leftShare: _leftShare, rightShare: _rightShare) ?? vp.initialPairPlacement();
        if (floor == null && snap == null) {
          // The surface genuinely cannot hold a legal pair. Do not stack them
          // on a button: stay hidden and release the headroom.
          _feet.clear();
          _publish(shown: false, headroom: 0);
          return const SizedBox.shrink();
        }
        for (final id in ExpressionActorId.values) {
          final logical = snap?.actors[_idOf(id)]?.position;
          _feet[id] = logical == null ? (floor == null ? null : _footFor(id, floor)) : vp.toSurface(logical);
        }
        final headroom = shown && floor != null ? _headroomFor(spot, floor, prefs) : 0.0;
        _lastHeadroom = headroom;
        _publish(shown: shown, kind: spot.kind, headroom: headroom);

        final fade = AppMotion.of(context, AppMotion.standard);
        return AnimatedOpacity(
          opacity: shown ? 1 : 0,
          duration: fade,
          curve: AppMotion.std,
          child: IgnorePointer(
            ignoring: !shown,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final id in ExpressionActorId.values) _actor(id, spot, prefs, context, shown),
                _pairScene(spot, prefs, context),
              ],
            ),
          ),
        );
      },
    );
  }

  Offset _footFor(ExpressionActorId id, ({Offset a, Offset b}) placement) =>
      id == ExpressionActorId.a ? placement.a : placement.b;

  MascotActorId _idOf(ExpressionActorId id) => id == ExpressionActorId.a ? MascotActorId.a : MascotActorId.b;

  /// The list's bottom padding: message bottom → the higher of the two actors'
  /// **visible** tops, plus [_messageGap]. Measured from the composer top (the
  /// list viewport's bottom), not from the perch: when the busts step up above
  /// a plugin row, that lift is part of the reserved room.
  double _headroomFor(PerchSpot spot, ({Offset a, Offset b}) floor, PetPrefs prefs) {
    // The message viewport ends at the TOP of the whole bottom chrome, not at
    // the composer card: an open plugin row lifts that edge by its own height.
    // Using the composer's top here would reserve an extra 36dp of blank under
    // every reply whenever plugins are present.
    final listBottom = _listBottom(spot);
    var visibleTop = double.infinity;
    for (final id in ExpressionActorId.values) {
      final e = widget.manifest.actor(id).expressions.first;
      final foot = _footFor(id, floor);
      final h = expressionDisplayHeight(e, prefs);
      final top = foot.dy - e.anchorY * h + e.alphaBounds[1] / e.outputSize[1] * h;
      visibleTop = math.min(visibleTop, top);
    }
    if (!visibleTop.isFinite) return 0;
    return math.max(0, listBottom - visibleTop + _messageGap);
  }

  /// Top edge of the bottom chrome stack in stage coordinates (composer, an
  /// open plugin row, the activity strip, the dock, a banner).
  double _listBottom(PerchSpot fallback) {
    final stage = context.findRenderObject();
    if (stage is RenderBox && stage.attached && stage.hasSize) {
      double? top;
      for (final s in widget.registry.spots(stage)) {
        if (top == null || s.rect.top < top) top = s.rect.top;
      }
      if (top != null) return top;
    }
    return fallback.rect.top;
  }

  Widget _actor(ExpressionActorId id, PerchSpot spot, PetPrefs prefs, BuildContext context, bool shown) {
    return ValueListenableBuilder<ActorFace>(
      valueListenable: _engine.faceOf(id),
      builder: (context, face, _) {
        if (face.hidden) return const SizedBox.shrink();
        final foot = _feet[id];
        if (foot == null) return const SizedBox.shrink();
        final expression = face.expression;
        final height = expressionDisplayHeight(expression, prefs);
        final width = height * expression.aspect;
        final left = foot.dx - expression.anchorX * width;
        final top = foot.dy - expression.anchorY * height;
        final hit = _alphaRect(Rect.fromLTWH(left, top, width, height), expression);
        final localHit = hit.shift(-Offset(left, top));
        return CompositedTransformFollower(
          link: spot.link,
          showWhenUnlinked: false,
          offset: Offset(left - spot.rect.left, top - spot.rect.top),
          child: MediaQuery(
            // A drag starts after 6dp (the default slop is far more).
            data: MediaQuery.of(context).copyWith(
              gestureSettings: const DeviceGestureSettings(touchSlop: 3),
            ),
            child: GestureDetector(
              // The pet follows the finger from where it went down.
              dragStartBehavior: DragStartBehavior.down,
              onTap: () {
                if (_dragToken != null) return;
                HapticFeedback.selectionClick();
                _engine.tap(id);
              },
              onLongPress: () {
                if (_dragToken != null) return;
                _menu();
              },
              onPanStart: (d) => _startDrag(id, d),
              onPanUpdate: (d) => _updateDrag(id, d),
              onPanEnd: (_) => _endDrag(id),
              onPanCancel: () => _cancelDrag(id),
              child: _HitRect(
                rect: localHit,
                child: RepaintBoundary(
                  child: SizedBox(
                    width: width,
                    height: height,
                    child: Image(
                      key: ValueKey('pet-expression-${id.wire}'),
                      // Decode at the size it is drawn: the 640×720 masters are
                      // never held at full size for a 72dp bust.
                      image: ResizeImage(
                        AssetImage(
                          widget.manifest.fileOf(expression),
                          bundle: DefaultAssetBundle.of(context),
                        ),
                        height: (height * MediaQuery.devicePixelRatioOf(context)).round(),
                        allowUpscaling: false,
                      ),
                      width: width,
                      height: height,
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.medium,
                      gaplessPlayback: true,
                      excludeFromSemantics: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The opaque part of the canvas, in the same coordinate space as [rect].
  Rect _alphaRect(Rect rect, PetExpression expression) {
    final ow = expression.outputSize[0].toDouble();
    final oh = expression.outputSize[1].toDouble();
    return Rect.fromLTWH(
      rect.left + expression.alphaBounds[0] / ow * rect.width,
      rect.top + expression.alphaBounds[1] / oh * rect.height,
      expression.alphaBounds[2] / ow * rect.width,
      expression.alphaBounds[3] / oh * rect.height,
    );
  }

  // ── drag (surface px in; grab offset preserved) ────────────────────────────

  Offset? _stagePoint(Offset global) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached) return null;
    return box.globalToLocal(global);
  }

  void _startDrag(ExpressionActorId id, DragStartDetails details) {
    if (_dragToken != null) return; // one transaction only
    final foot = _feet[id];
    final p = _stagePoint(details.globalPosition);
    if (foot == null || p == null) return;
    final result = _runtime.handleDragStart(_idOf(id));
    if (result is! DragStarted) return;
    _dragToken = result.token;
    _dragActor = id;
    // Grab offset, never the raw pointer: a finger on the hair/shoulder must
    // keep that exact point under it, and the first update must not teleport.
    _grabOffset = p - foot;
    _lastDragSurface = foot;
    widget.controller.scheduleSample();
  }

  void _updateDrag(ExpressionActorId id, DragUpdateDetails details) {
    final token = _dragToken;
    if (token == null || _dragActor != id) return;
    final p = _stagePoint(details.globalPosition);
    final grab = _grabOffset;
    if (p == null || grab == null) return;
    final desired = p - grab;
    _lastDragSurface = desired;
    _runtime.handleDragUpdate(token, desired);
  }

  void _endDrag(ExpressionActorId id) {
    final token = _dragToken;
    if (token == null || _dragActor != id) return;
    final surface = _lastDragSurface;
    _clearDrag();
    if (surface != null) {
      _runtime.handleDragEnd(token, surface);
    } else {
      _runtime.handleDragCancel(token);
    }
  }

  void _cancelDrag(ExpressionActorId id) {
    if (_dragActor != id) return;
    _clearDrag(cancel: true);
  }

  /// Drops the transaction. With [cancel], the runtime rolls it back; without,
  /// the caller is about to call `handleDragEnd` with the saved point.
  void _clearDrag({bool cancel = false}) {
    final token = _dragToken;
    _dragToken = null;
    _dragActor = null;
    _grabOffset = null;
    _lastDragSurface = null;
    if (cancel && token != null) _runtime.handleDragCancel(token);
  }

  /// 双人场景：一次性播放，或 sleeping 的持续睡姿。
  Widget _pairScene(PerchSpot spot, PetPrefs prefs, BuildContext context) {
    return ValueListenableBuilder<ActivePairScene?>(
      valueListenable: _engine.pairScene,
      builder: (context, pair, _) {
        if (pair == null) return const SizedBox.shrink();
        final pack = ref.read(currentPetPackProvider);
        final anim = pack?.animations[pair.scene.anim];
        if (pack == null || anim == null) return const SizedBox.shrink();
        // 双人同框是一整幅全身图：按「和两张胸像差不多的视觉重量」放大，
        // 而不是沿用旧桌宠 30dp 的全身高度——否则场景一出现就像突然拉远。
        final pairHeight = expressionDisplayHeight(
              widget.manifest.actor(ExpressionActorId.a).expressions.first,
              prefs,
            ) *
            1.15;
        final scale = pairHeight / pack.canvas.height;
        final size = Size(pack.canvas.width * scale, pack.canvas.height * scale);
        return CompositedTransformFollower(
          link: spot.link,
          showWhenUnlinked: false,
          offset: Offset(spot.rect.width / 2 - size.width / 2, -size.height),
          child: IgnorePointer(
            child: RepaintBoundary(
              child: PetSprite(
                pack: pack,
                anim: _oneShot(anim),
                scale: scale,
                still: pair.scene.forState != null,
              ),
            ),
          ),
        );
      },
    );
  }

  static PetAnimation _oneShot(PetAnimation anim) => PetAnimation(
    name: anim.name,
    sheet: anim.sheet,
    frameWidth: anim.frameWidth,
    frameHeight: anim.frameHeight,
    cols: anim.cols,
    box: anim.box,
    frames: anim.frames,
    loop: false,
  );
}

/// Takes touches only inside [rect] (the opaque body), so the transparent
/// canvas never steals a tap from the composer or a plugin control.
class _HitRect extends SingleChildRenderObjectWidget {
  const _HitRect({required this.rect, super.child});

  final Rect rect;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHitRect(rect);

  @override
  void updateRenderObject(BuildContext context, _RenderHitRect renderObject) => renderObject.rect = rect;
}

class _RenderHitRect extends RenderProxyBox {
  _RenderHitRect(this.rect);

  Rect rect;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position) || !rect.contains(position)) return false;
    result.add(BoxHitTestEntry(this, position));
    // Let the picture / semantics inside the opaque body participate too, so
    // `find.byKey(image)` hit tests the way a user's finger does.
    hitTestChildren(result, position: position);
    return true;
  }
}
