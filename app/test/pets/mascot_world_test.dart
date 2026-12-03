// MascotWorld：活动区域、禁区、目标提议与双人会面点位（方案 §4.2）。
// 应用内（舞台）与悬浮层（整屏）构造出不同的可用区域，但共享同一套
// 世界坐标与约束逻辑。
import 'dart:math' as math;
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('舞台世界（应用内）', () {
    test('bounds 按内缩构造', () {
      final world = MascotWorld.forStage(
        const Size(400, 300),
        insets: const EdgeInsetsStage(left: 10, top: 20, right: 10, bottom: 30),
      );
      expect(world.bounds, const Rect.fromLTRB(10, 20, 390, 270));
    });

    test('accepts：界内可用、越界拒绝、压禁区拒绝', () {
      final world = MascotWorld(
        bounds: const Rect.fromLTRB(0, 0, 400, 300),
        forbidden: [const Rect.fromLTRB(150, 200, 250, 300)], // 输入框上方禁区
      );
      final ok = world.accepts(const Offset(50, 100));
      expect(ok, isTrue);
      // 脚点贴边时身体一半出界 → 拒绝。
      expect(world.accepts(const Offset(-10, 100)), isFalse);
      expect(world.accepts(const Offset(410, 100)), isFalse);
      expect(world.accepts(const Offset(200, 260)), isFalse, reason: '禁区里的点不能作为目标');
    });

    test('clamp 拉回界内，且在退化矩形上不崩', () {
      final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300));
      expect(world.clamp(const Offset(-50, 999)).dx, greaterThanOrEqualTo(MascotWorld.defaultExtent.width / 2));
      expect(world.clamp(const Offset(-50, 999)).dy, lessThanOrEqualTo(300));
      final degenerate = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 10, 10));
      final clamped = degenerate.clamp(const Offset(5, 5));
      expect(clamped.dx.isFinite, isTrue);
      expect(clamped.dy.isFinite, isTrue);
    });

    test('proposeTarget 永远落在可站立位置', () {
      final world = MascotWorld(
        bounds: const Rect.fromLTRB(0, 0, 400, 300),
        forbidden: [const Rect.fromLTRB(150, 200, 250, 300)],
      );
      final random = math.Random(3);
      for (var i = 0; i < 200; i++) {
        final target = world.proposeTarget(random, near: const Offset(200, 150));
        expect(target, isNotNull, reason: '第 $i 次提议不应为空（表面宽裕）');
        expect(world.accepts(target!), isTrue, reason: '第 $i 次提议的目标越界/踩禁区: $target');
      }
    });

    test('meetingSpots：间距与相向朝向', () {
      final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300));
      final spots = world.meetingSpots(const Offset(100, 150), const Offset(300, 150));
      expect(spots, isNotNull);
      expect((spots!.a - spots.b).distance, closeTo(MascotWorld.pairSpacing, 0.01));
      expect(spots.facingA, MascotFacing.right, reason: '左点位面向右');
      expect(spots.facingB, MascotFacing.left, reason: '右点位面向左');
    });

    test('meetingSpots：窄小表面上拒绝而不是让两人重叠', () {
      final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 30, 30));
      final spots = world.meetingSpots(const Offset(15, 15), const Offset(15, 15));
      expect(spots, isNull, reason: '摆不下两个人时返回 null，绝不重叠');
    });
  });

  group('悬浮层世界（应用外）', () {
    test('同一块逻辑屏，两条构造路径给出不同边界', () {
      final screen = const Size(1080, 2400);
      final overlay = MascotWorld.forOverlayScreen(screen, safe: const EdgeInsetsStage(top: 96, bottom: 120));
      final stage = MascotWorld.forStage(const Size(1080, 2400), insets: const EdgeInsetsStage(bottom: 400));
      expect(overlay.bounds.top, 96, reason: '悬浮层避开状态栏');
      expect(overlay.bounds.bottom, 2280, reason: '悬浮层避开导航栏');
      expect(stage.bounds.bottom, 2000, reason: '应用内舞台避开了输入条高度');
      expect(overlay.bounds.height, greaterThan(stage.bounds.height), reason: '悬浮层可用区域更大');
    });

    test('悬浮层目标提议同样全程合法', () {
      final world = MascotWorld.forOverlayScreen(
        const Size(1080, 2400),
        safe: const EdgeInsetsStage(top: 96, bottom: 120),
      );
      final random = math.Random(9);
      for (var i = 0; i < 100; i++) {
        final target = world.proposeTarget(random);
        expect(target, isNotNull);
        expect(world.accepts(target!), isTrue);
      }
    });
  });

  test('distance 是普通欧氏距离', () {
    final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 100, 100));
    expect(world.distance(const Offset(0, 0), const Offset(3, 4)), closeTo(5, 1e-9));
  });

  group('M2-1 §5.1/§5.5：pairSpacing 与禁区唯一更新入口', () {
    test('pairSpacing 已从 48 提升到 64（= 外接框宽 56 + 8）', () {
      expect(MascotWorld.pairSpacing, 64.0);
      expect(MascotWorld.pairSpacing, greaterThan(MascotWorld.defaultExtent.width));
    });

    test('旧参数反例：56×72 外接框、间距 48 必判重叠；间距 64 不重叠', () {
      final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300));
      final a = world.footprintAt(const Offset(100, 150));
      expect(
        a.overlaps(world.footprintAt(const Offset(148, 150))),
        isTrue,
        reason: '间距 48 < 宽 56，两框必然重叠 8 单位——这是被否决的旧参数',
      );
      expect(a.overlaps(world.footprintAt(const Offset(164, 150))), isFalse, reason: '间距 64 ≥ 宽 56，两框应分离');
    });

    test('applySurfaceRestrictions 是禁区更新的唯一入口，且立刻生效（obstacle 语义）', () {
      final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300));
      const spot = Offset(200, 150);
      expect(world.accepts(spot), isTrue, reason: '初始无禁区');

      world.applySurfaceRestrictions(MascotSurfaceRestrictions.obstacles(const [Rect.fromLTRB(150, 100, 250, 200)]));
      expect(world.forbidden, hasLength(1));
      expect(world.usesFootPointSemantics, isFalse);
      expect(world.accepts(spot), isFalse, reason: '新禁区覆盖该点后应拒绝');

      world.applySurfaceRestrictions(MascotSurfaceRestrictions.obstacles(const []));
      expect(world.forbidden, isEmpty);
      expect(world.accepts(spot), isTrue, reason: '清空禁区后恢复可用');
    });

    test('applySurfaceRestrictions 会复制入参，外部改动不影响内部', () {
      final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300));
      final external = <Rect>[const Rect.fromLTRB(0, 0, 10, 10)];
      world.applySurfaceRestrictions(MascotSurfaceRestrictions.obstacles(external));
      external.add(const Rect.fromLTRB(100, 100, 200, 200));
      expect(world.forbidden, hasLength(1), reason: '内部不应受到外部列表后续修改的影响');
    });

    test('forbidden 只读视图不可被外部直接改写', () {
      final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300));
      expect(() => world.forbidden.add(const Rect.fromLTRB(0, 0, 1, 1)), throwsUnsupportedError);
    });

    test('禁区更新不改变 bounds（逻辑界固定）', () {
      final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300));
      final before = world.bounds;
      world.applySurfaceRestrictions(MascotSurfaceRestrictions.obstacles(const [Rect.fromLTRB(10, 10, 20, 20)]));
      expect(world.bounds, before);
    });

    // —— M2-1 复审 P1-1：两种禁区语义互不混用，尺寸只算一次 ——

    test('obstacle 语义保持原有"身体压到障碍即拒绝"的保护（不回归）', () {
      final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300));
      world.applySurfaceRestrictions(MascotSurfaceRestrictions.obstacles(const [Rect.fromLTRB(150, 100, 250, 200)]));
      // (130,150) 中心在外接框逻辑上不必要，但 56×72 身体会压进 [150,250]。
      expect(world.accepts(const Offset(130, 150)), isFalse, reason: 'obstacle 语义必须按外接框扩张后判定');
      expect(world.accepts(const Offset(80, 150)), isTrue, reason: '远处不受影响');
    });

    test('foot-point 语义：脚点禁入区不再被二次扩张（P1-1）', () {
      final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 1600, 800));
      world.applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(const [Rect.fromLTRB(500, 500, 700, 700)]));
      expect(world.usesFootPointSemantics, isTrue);
      expect(world.footBlocked, hasLength(1));
      // 脚点 (490,650) 在禁入区外；若再按 56×72 外接框扩张会被误拒，正确行为是放行。
      expect(world.accepts(const Offset(490, 650)), isTrue, reason: '尺寸只算一次，不得二次扩张');
      expect(world.accepts(const Offset(600, 600)), isFalse, reason: '脚点落在禁入区内 → 拒绝');
    });
  });
}
