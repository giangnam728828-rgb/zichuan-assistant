// Minimal architecture prototype stage (MASCOT-01 M1-5). Renders a
// [MascotSnapshot] with two placeholder figures — distinct colors and
// simple facing marks — driven by one shared [MascotDirector].
//
// 这不是正式美术：占位资源只用于验证双角色架构（各自位置/朝向/动作、
// 互动对齐、同一份状态被两个表面消费），替换正式素材时只换
// [MascotAnimationController] 实现，本 Widget 与行为层都不用改。
// 禁止用概念图裁切冒充角色素材（方案 §10.8）——占位图形是刻意抽象的。

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../pets/mascot/mascot_actor.dart';
import '../../pets/mascot/mascot_ids.dart';
import '../../pets/mascot/mascot_snapshot.dart';
import '../../pets/mascot/mascot_world.dart';

/// Draws two placeholder figures at their world positions, scaled from the
/// world's actor extent to this widget's logical size.
class MascotSnapshotStage extends StatelessWidget {
  const MascotSnapshotStage({super.key, required this.snapshot, required this.worldSize, this.backgroundColor});

  final MascotSnapshot snapshot;
  final Size worldSize;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: worldSize,
      painter: _MascotSnapshotPainter(snapshot: snapshot, worldSize: worldSize, background: backgroundColor),
    );
  }
}

class _MascotSnapshotPainter extends CustomPainter {
  const _MascotSnapshotPainter({required this.snapshot, required this.worldSize, required this.background});

  final MascotSnapshot snapshot;
  final Size worldSize;
  final Color? background;

  static const _colors = <MascotActorId, Color>{
    // 占位色：A 暖珊瑚（图标人物意象）、B 冷钢蓝（银蓝短发搭档意象）。
    MascotActorId.a: Color(0xFFE4707E),
    MascotActorId.b: Color(0xFF6E86B8),
  };

  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    if (background != null) {
      canvas.drawRect(Offset.zero & size, ui.Paint()..color = background!);
    }
    for (final id in MascotActorId.values) {
      final actor = snapshot.actor(id);
      _paintActor(canvas, size, actor, _colors[id]!);
    }
    // 互动时画一条对齐参考线：两个占位人的脚点被会话目标位锁定。
    final pair = snapshot.interaction;
    if (pair != null) {
      final paint = ui.Paint()
        ..color = const Color(0x55FFFFFF)
        ..strokeWidth = 1
        ..style = ui.PaintingStyle.stroke;
      canvas.drawLine(_scale(pair.initiatorTarget, size), _scale(pair.receiverTarget, size), paint);
    }
  }

  void _paintActor(ui.Canvas canvas, ui.Size size, MascotActor actor, Color color) {
    final world = MascotWorld.defaultExtent;
    final scaleW = size.width / worldSize.width;
    final scaleH = size.height / worldSize.height;
    final w = world.width * scaleW;
    final h = world.height * scaleH;
    final center = Offset(actor.position.dx * scaleW, actor.position.dy * scaleH);

    // 身体：圆角胶囊。工作/移动/互动用轻微形变区分（占位语义，不是美术）。
    final bodyRect = Rect.fromCenter(center: center, width: w, height: h);
    final rrect = ui.RRect.fromRectAndRadius(bodyRect.deflate(2), ui.Radius.circular(w / 2.4));
    canvas.drawRRect(rrect, ui.Paint()..color = color);

    // 头部圆点 + 朝向标记：面向哪边，点就偏向哪边。
    final headShift = actor.facing == MascotFacing.right ? w * 0.16 : -w * 0.16;
    final headCenter = Offset(center.dx + headShift, center.dy - h * 0.28);
    canvas.drawCircle(headCenter, w * 0.14, ui.Paint()..color = const Color(0xFFF4E9E4));

    // 状态标记：移动中画速度点，互动中画连线环，睡眠画下移的弧。
    final mark = ui.Paint()
      ..color = const Color(0x66000000)
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 1.4;
    switch (actor.state) {
      case MascotActorState.moving:
        canvas.drawCircle(Offset(center.dx, center.dy + h * 0.42), 2.2, mark..style = ui.PaintingStyle.fill);
      case MascotActorState.interacting:
        canvas.drawCircle(center, w * 0.62, mark);
      case MascotActorState.sleeping:
        canvas.drawArc(
          Rect.fromCenter(center: Offset(center.dx, center.dy + h * 0.3), width: w * 0.5, height: 6),
          0,
          math.pi,
          false,
          mark,
        );
      default:
        break;
    }
  }

  /// World units → widget-local pixels.
  Offset _scale(Offset worldPoint, ui.Size canvasSize) => Offset(
    worldPoint.dx * (worldSize.width == 0 ? 0 : canvasSize.width / worldSize.width),
    worldPoint.dy * (worldSize.height == 0 ? 0 : canvasSize.height / worldSize.height),
  );

  @override
  bool shouldRepaint(covariant _MascotSnapshotPainter old) =>
      old.snapshot != snapshot || old.worldSize != worldSize || old.background != background;
}
