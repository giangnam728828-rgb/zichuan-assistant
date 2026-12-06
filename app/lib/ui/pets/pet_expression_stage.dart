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
// 性能：没有常驻 Ticker；表情是静态图片，只在状态变化 / 用户点击 / 稀疏的
// 自主变化时换一张；两位角色各自 RepaintBoundary，A 变化不重绘 B。


import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../pets/expression/expression_engine.dart';
import '../../pets/expression/expression_manifest.dart';
import '../../pets/pet_mood.dart';
import '../../pets/pet_pack.dart';
import '../../pets/pet_prefs.dart';
import '../../pets/pet_signals.dart';
import '../../pets/pet_state.dart';
import '../../state/ui_mode_state.dart';
import '../theme/theme.dart';
import 'mascot_stage.dart' show PetStageController;
import 'pet_menu.dart';
import 'pet_perch.dart';
import 'pet_sprite.dart';

/// 舞台左右两侧的落点（占可站立宽度的比例）。
const _leftShare = 0.30;
const _rightShare = 0.70;
const _edgeInset = 16.0;
const _minGap = 12.0;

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
  PetStateName? _applied;
  bool _appVisible = true;
  bool _ticking = true;
  bool _publishScheduled = false;
  ({bool shown, PerchKind? kind, double headroom})? _pendingPublish;

  /// 当前表情（测试）：`a:neutral_01`。
  @visibleForTesting
  String faceOf(ExpressionActorId id) => '${id.wire}:${_engine.face(id).expression.id}';

  @visibleForTesting
  String? get pairKey => _engine.pairScene.value?.scene.key;

  @visibleForTesting
  DuoExpressionController get engine => _engine;

  @override
  void initState() {
    super.initState();
    _engine = DuoExpressionController(manifest: widget.manifest);
    WidgetsBinding.instance.addObserver(this);
    widget.registry.addListener(_onRegistry);
    final initial = ref.read(petScopedStateProvider(PetScope.global)).state;
    _applied = initial;
    _engine.start(initial);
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
    if (!identical(oldWidget.manifest, widget.manifest)) {
      _engine.dispose();
      _engine = DuoExpressionController(manifest: widget.manifest)..start(_applied ?? PetStateName.idle);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appVisible = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    _syncActive();
  }

  void _syncActive() => _engine.setActive(mounted && _appVisible && _ticking);

  void _onRegistry() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.registry.removeListener(_onRegistry);
    WidgetsBinding.instance.removeObserver(this);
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
        if (spot == null) {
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
        final headroom = _heightOf(widget.manifest.actor(ExpressionActorId.a).expressions.first, prefs);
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
                for (final id in ExpressionActorId.values) _actor(id, spot, prefs, context),
                _pairScene(spot, prefs, context),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _actor(ExpressionActorId id, PerchSpot spot, PetPrefs prefs, BuildContext context) {
    return ValueListenableBuilder<ActorFace>(
      valueListenable: _engine.faceOf(id),
      builder: (context, face, _) {
        if (face.hidden) return const SizedBox.shrink();
        final height = _heightOf(face.expression, prefs);
        final width = height * face.expression.aspect;
        final box = _boxes(spot, prefs);
        final left = id == ExpressionActorId.a ? box.a : box.b;
        return CompositedTransformFollower(
          link: spot.link,
          showWhenUnlinked: false,
          offset: Offset(left - spot.rect.left, -height),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              _engine.tap(id);
            },
            onLongPress: _menu,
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
                      widget.manifest.fileOf(face.expression),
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
        );
      },
    );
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
        final pairHeight = _heightOf(widget.manifest.actor(ExpressionActorId.a).expressions.first, prefs) * 1.15;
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

  double _heightOf(PetExpression expression, PetPrefs prefs) {
    // 宠物设置里的「大小」同样作用于表情图：以 30dp 身高为 1.0。
    final scale = (prefs.bodyHeight / 30).clamp(0.5, 2.0);
    return expression.displayHeight * scale;
  }

  /// A、B 的左边位置（底边中点对齐）。两人等宽时保持 30% / 70%，被夹住时
  /// 再把两人一起挪回舞台内，保证不重叠、不越界。
  ({double a, double b}) _boxes(PerchSpot spot, PetPrefs prefs) {
    final actorA = widget.manifest.actor(ExpressionActorId.a);
    final actorB = widget.manifest.actor(ExpressionActorId.b);
    final ha = _heightOf(actorA.expressions.first, prefs);
    final hb = _heightOf(actorB.expressions.first, prefs);
    final wa = ha * actorA.expressions.first.aspect;
    final wb = hb * actorB.expressions.first.aspect;

    final left = spot.rect.left + _edgeInset;
    final right = spot.rect.right - _edgeInset;
    double ca = spot.rect.left + spot.rect.width * _leftShare;
    double cb = spot.rect.left + spot.rect.width * _rightShare;
    ca = ca.clamp(left + wa / 2, right - wa / 2);
    cb = cb.clamp(left + wb / 2, right - wb / 2);
    final minCentre = (wa + wb) / 2 + _minGap;
    if (cb - ca < minCentre) {
      final mid = (ca + cb) / 2;
      ca = mid - minCentre / 2;
      cb = mid + minCentre / 2;
      if (ca - wa / 2 < left) {
        ca = left + wa / 2;
        cb = ca + minCentre;
      }
      if (cb + wb / 2 > right) {
        cb = right - wb / 2;
        ca = cb - minCentre;
      }
    }
    return (a: ca - wa / 2, b: cb - wb / 2);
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
