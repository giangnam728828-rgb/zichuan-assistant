// MASCOT-03 §4 — the production Q-character renderer for one actor.
//
// Responsibilities are deliberately narrow:
//   * draw the PNG a [QFrameSnapshot] points at, on the manifest's 640×720
//     canvas, scaled proportionally into the draw box the viewport reserved;
//   * keep the previous image on screen while the next one decodes
//     (`gaplessPlayback`), and warm the frames of the incoming clip;
//   * expose the stable manifest `hitBounds` as a local hit rect so touches on
//     transparent corners pass through to the chat page underneath.
//
// It owns no behaviour: no Random, no Timer, no “what should it do next”. The
// position comes from the runtime snapshot through MascotStage, the action from
// QActionProjector, and the frame from QSequenceAnimationController.
//
// Canvas geometry (P2 manifest):
//   canvas   640 × 720
//   anchor   x = 320 (horizontal centre)
//   baseline y = 712 (foot line, 8 px above the canvas bottom)
// The draw box is the whole canvas, so `anchor.x` is exactly its centre and the
// 8 px bottom band stays transparent below the feet.

import 'dart:developer' show Timeline;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../pets/mascot/mascot_ids.dart';
import '../../pets/mascot/mascot_trace.dart';
import '../../pets/mascot/q_sequence_animation.dart';

/// Height of the Q canvas in logical pixels on the stage.
///
/// The old placeholder box was 56×72; the real canvas is 640:720, so keeping
/// the same height implies a 64-wide box (not 56 — that would stretch the art).
const double kQMascotCanvasHeight = 72;

/// `640 / 720 × 72` — the canvas keeps its original aspect ratio.
const double kQMascotCanvasWidth = 64;

/// Manifest canvas geometry, as a value object (no library instance needed).
typedef QCanvas = ({int w, int h});
typedef QAnchor = ({int x, int baseline});

/// The P2 manifest defaults, so the placeholder path uses the same geometry.
const QCanvas kQDefaultCanvas = (w: 640, h: 720);
const QAnchor kQDefaultAnchor = (x: 320, baseline: 712);

/// Maps the 640×720 canvas onto a stage rectangle and back.
///
/// Pure geometry: the same instance is used by painting, hit testing and the
/// tests, so the picture and the grab area cannot disagree.
class QMascotLayout {
  const QMascotLayout({required this.rect, required this.canvas, required this.anchor});

  /// The whole canvas on the stage, in stage coordinates.
  final Rect rect;
  final QCanvas canvas;
  final QAnchor anchor;

  double get scale => rect.width / canvas.w;

  /// Where the character's feet stand: canvas `(anchor.x, baseline)`.
  Offset get footPoint => Offset(rect.left + anchor.x * scale, rect.top + anchor.baseline * scale);

  /// The 8 px transparent band under the feet (canvas bottom minus baseline).
  double get bottomPad => (canvas.h - anchor.baseline) * scale;

  /// Canvas-space `[x, y, w, h]` (XYWH) → stage rect.
  Rect rectOfBounds(List<int> bounds) => Rect.fromLTWH(
    rect.left + bounds[0] * scale,
    rect.top + bounds[1] * scale,
    bounds[2] * scale,
    bounds[3] * scale,
  );

  /// Local (0..size) hit rect for a manifest `hitBounds`.
  Rect hitRectLocal(List<int> hitBounds) =>
      Rect.fromLTWH(hitBounds[0] * scale, hitBounds[1] * scale, hitBounds[2] * scale, hitBounds[3] * scale);

  /// Builds the layout for an actor standing at [foot] with the canvas height
  /// [height]. The canvas is anchored so `(anchor.x, baseline)` sits exactly on
  /// the foot point.
  static QMascotLayout atFoot({
    required Offset foot,
    required QCanvas canvas,
    required QAnchor anchor,
    double height = kQMascotCanvasHeight,
  }) {
    final scale = height / canvas.h;
    final width = canvas.w * scale;
    return QMascotLayout(
      rect: Rect.fromLTWH(foot.dx - anchor.x * scale, foot.dy - anchor.baseline * scale, width, height),
      canvas: canvas,
      anchor: anchor,
    );
  }

  /// The layout for a draw box that starts at [rect] (the whole canvas box).
  static QMascotLayout inRect({required Rect rect, required QCanvas canvas, required QAnchor anchor}) =>
      QMascotLayout(rect: rect, canvas: canvas, anchor: anchor);
}

/// One actor's visual + touch surface.
class QMascotActorRenderer extends StatefulWidget {
  const QMascotActorRenderer({
    super.key,
    required this.actor,
    required this.layout,
    this.frame,
    this.hitBounds,
    this.warmup = true,
    this.onTap,
    this.onLongPress,
    this.onPanStart,
    this.onPanUpdate,
    this.onPanEnd,
    this.onPanCancel,
  });

  final MascotActorId actor;

  /// Canvas geometry on the stage (see [QMascotLayout]).
  final QMascotLayout layout;

  /// The frame to show; null draws the safe placeholder instead of nothing.
  final QFrameSnapshot? frame;

  /// Stable manifest touch box `[x, y, w, h]`; null falls back to the whole
  /// canvas (never to “no hit area”).
  final List<int>? hitBounds;

  /// Pre-decode the frames of the incoming clip (disable in tests that do not
  /// need real image decoding).
  final bool warmup;

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final GestureDragStartCallback? onPanStart;
  final GestureDragUpdateCallback? onPanUpdate;
  final GestureDragEndCallback? onPanEnd;
  final VoidCallback? onPanCancel;

  @override
  State<QMascotActorRenderer> createState() => _QMascotActorRendererState();
}

class _QMascotActorRendererState extends State<QMascotActorRenderer> {
  QAnimationClip? _warmed;

  @override
  void initState() {
    super.initState();
    _warmIncoming();
  }

  @override
  void didUpdateWidget(QMascotActorRenderer old) {
    super.didUpdateWidget(old);
    if (!identical(old.frame?.clip, widget.frame?.clip)) {
      _warmIncoming();
      // M3.2-A: the new clip's first frame is requested now; the post-frame
      // callback below records when a frame carrying it was actually
      // scheduled — the honest proxy for "first frame drawn" without a
      // per-pixel hook.
      final frame = widget.frame;
      if (frame != null) {
        MascotTrace.instance.instant(
          'clip.firstFrame.request',
          actor: frame.actor.wire,
          data: () => {'action': frame.clip.action, 'index': frame.index},
        );
        WidgetsBinding.instance.addPostFrameCallback((_) {
          MascotTrace.instance.instant(
            'clip.firstFrame.presented',
            actor: frame.actor.wire,
            data: () => {'action': frame.clip.action, 'index': frame.index},
          );
        });
      }
    }
  }

  void _warmIncoming() {
    final clip = widget.frame?.clip;
    if (!widget.warmup || clip == null || identical(clip, _warmed)) return;
    _warmed = clip;
    final assets = [for (final f in clip.frames) f.asset];
    // M3.2-A: count cache hits before precaching — the H3 question is
    // whether A pays a first-frame decode that B does not.
    final cache = PaintingBinding.instance.imageCache;
    var hits = 0;
    for (final asset in assets) {
      if (cache.containsKey(AssetImage(asset))) hits++;
    }
    final requestedAt = Timeline.now;
    final actor = widget.frame?.actor.wire;
    MascotTrace.instance.instant(
      'clip.warmup.request',
      actor: actor,
      data: () => {'action': clip.action, 'frames': assets.length, 'cacheHits': hits},
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      var remaining = assets.length;
      void done() {
        if (--remaining == 0) {
          MascotTrace.instance.instant(
            'clip.warmup.complete',
            actor: actor,
            data: () => {'action': clip.action, 'frames': assets.length, 'durUs': Timeline.now - requestedAt},
          );
        }
      }

      for (final asset in assets) {
        // ImageCache is shared with Image.asset, so a warmed frame is a hit
        // when the controller actually reaches it.
        precacheImage(AssetImage(asset), context, onError: (_, _) {}).then((_) => done(), onError: (_) => done());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    final hit = widget.hitBounds == null ? Offset.zero & layout.rect.size : layout.hitRectLocal(widget.hitBounds!);
    return QMascotHitRegion(
      hitRect: hit,
      behavior: HitTestBehavior.opaque,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onPanStart: widget.onPanStart,
        onPanUpdate: widget.onPanUpdate,
        onPanEnd: widget.onPanEnd,
        onPanCancel: widget.onPanCancel,
        child: RepaintBoundary(
          child: SizedBox.fromSize(
            key: ValueKey<String>('q-mascot-${widget.actor.name}'),
            size: layout.rect.size,
            child: _frameImage(),
          ),
        ),
      ),
    );
  }

  Widget _frameImage() {
    final frame = widget.frame;
    if (frame == null) return _QPlaceholderActor(actor: widget.actor);
    return Image.asset(
      frame.frame.asset,
      // No key: the same Image element must survive the asset swap so
      // gaplessPlayback can keep the previous frame while the next decodes.
      fit: BoxFit.contain,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      // A missing PNG must never make the character disappear.
      errorBuilder: (context, error, stack) => _QPlaceholderActor(actor: widget.actor),
    );
  }
}

/// Restricts hit testing to [hitRect] (local coordinates); everything outside
/// is transparent to the layer below.
class QMascotHitRegion extends SingleChildRenderObjectWidget {
  const QMascotHitRegion({super.key, required this.hitRect, this.behavior = HitTestBehavior.opaque, super.child});

  final Rect hitRect;
  final HitTestBehavior behavior;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderQMascotHitRegion(hitRect, behavior);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderQMascotHitRegion)
      ..hitRect = hitRect
      ..behavior = behavior;
  }
}

class _RenderQMascotHitRegion extends RenderProxyBox {
  _RenderQMascotHitRegion(this._hitRect, this._behavior);

  Rect _hitRect;
  HitTestBehavior _behavior;

  set hitRect(Rect value) {
    if (value == _hitRect) return;
    _hitRect = value;
    markNeedsPaint();
  }

  set behavior(HitTestBehavior value) {
    if (value == _behavior) return;
    _behavior = value;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (_hitRect.isEmpty || !_hitRect.contains(position)) return false;
    if (_behavior == HitTestBehavior.translucent) {
      // Still let the parent see the pointer, but do not claim the hit.
      hitTestChildren(result, position: position);
      return false;
    }
    return super.hitTest(result, position: position);
  }
}

/// Safe fallback: the old A/B placeholder, never an empty hole.
class _QPlaceholderActor extends StatelessWidget {
  const _QPlaceholderActor({required this.actor});

  final MascotActorId actor;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _QPlaceholderPainter(actor));
}

class _QPlaceholderPainter extends CustomPainter {
  const _QPlaceholderPainter(this.actor);

  final MascotActorId actor;

  @override
  void paint(Canvas canvas, Size size) {
    final body = Paint()..color = actor == MascotActorId.a ? const Color(0xFF7FB3D5) : const Color(0xFFB39DDB);
    final rect = Rect.fromLTWH(0, 0, size.width, size.height);
    canvas.drawRRect(RRect.fromRectAndRadius(rect.deflate(2), const Radius.circular(10)), body);
    final label = TextPainter(
      text: TextSpan(
        text: actor == MascotActorId.a ? 'A' : 'B',
        style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 20, fontWeight: FontWeight.w700),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    label.paint(canvas, Offset((size.width - label.width) / 2, (size.height - label.height) / 2));
  }

  @override
  bool shouldRepaint(_QPlaceholderPainter old) => old.actor != actor;
}
