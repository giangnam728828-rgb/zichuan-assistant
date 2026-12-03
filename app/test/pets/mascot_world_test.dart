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
  group('复审 P2-1：nearestWalkable 完备性（不得因采样漏解）', () {
    MascotWorld footWorld(Rect bounds, List<Rect> blocked) =>
        MascotWorld(bounds: bounds)..applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(blocked));

    test('2×2 孤立合法区域必须被找到', () {
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const [
        Rect.fromLTRB(0, 0, 100, 10),
        Rect.fromLTRB(0, 12, 100, 100),
        Rect.fromLTRB(0, 0, 10, 12),
        Rect.fromLTRB(12, 0, 100, 12),
      ]);
      expect(world.accepts(const Offset(11, 11)), isTrue, reason: '洞里确实合法');
      final found = world.nearestWalkable(const Offset(50, 50));
      expect(found, isNotNull, reason: '存在 2×2 合法洞，不能因采样而返回 null');
      expect(world.accepts(found!), isTrue);
      expect(found.dx, inInclusiveRange(10, 12));
      expect(found.dy, inInclusiveRange(10, 12));
    });

    test('4×4 狭窄走廊（obstacle 模式按外接框内缩）', () {
      final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 60, 76), extent: const Size(56, 72));
      final found = world.nearestWalkable(const Offset(0, 0));
      expect(found, isNotNull);
      expect(world.accepts(found!), isTrue);
      expect(found.dx, inInclusiveRange(28, 32));
      expect(found.dy, inInclusiveRange(36, 40));
    });

    test('合法区域贴近 bounds 边缘也能找到', () {
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const [Rect.fromLTRB(0, 0, 98, 100)]);
      final found = world.nearestWalkable(const Offset(10, 10));
      expect(found, isNotNull);
      expect(world.accepts(found!), isTrue);
      expect(found.dx, greaterThanOrEqualTo(98));
    });

    test('完全阻塞时返回 null（明确无解，不是采样未命中）', () {
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const [Rect.fromLTRB(0, 0, 100, 100)]);
      expect(world.nearestWalkable(const Offset(50, 50)), isNull);
    });

    test('半开边界：禁区左边界上的输入必须返回紧邻左侧的合法点，而不是区间中点', () {
      // 复审第四轮 P2 反例：1000×1000，右半整条被禁，p 恰在禁区左边界上。
      // 左边界是「含」的（contains），所以 p 非法；但 x 略小于 900 立刻合法，
      // 正确结果应紧贴 900 左侧一个 ULP，而不是区间中点 (450,500)。
      final world = footWorld(const Rect.fromLTRB(0, 0, 1000, 1000), const [Rect.fromLTRB(900, 0, 1000, 1000)]);
      const p = Offset(900, 500);
      expect(world.accepts(p), isFalse, reason: '左边界属于禁区');
      final found = world.nearestWalkable(p);
      expect(found, isNotNull);
      expect(world.accepts(found!), isTrue);
      expect(found.dy, 500);
      expect(found.dx, lessThan(900));
      expect(900.0 - found.dx, lessThan(1e-6), reason: '应紧贴 900 左侧，而不是区间中点: $found');
      expect((found - p).distance, lessThan(1e-6));
    });

    test('半开边界：禁区上边界与 bounds 右/下边界同理', () {
      final world = footWorld(const Rect.fromLTRB(0, 0, 1000, 1000), const [Rect.fromLTRB(0, 900, 1000, 1000)]);
      final found = world.nearestWalkable(const Offset(500, 900));
      expect(found, isNotNull);
      expect(world.accepts(found!), isTrue);
      expect(found.dx, 500);
      expect(900.0 - found.dy, lessThan(1e-6), reason: '上边界含 → 应取紧邻上方: $found');

      // bounds 的右/下边界是排他的：p 恰在外沿时，最近合法点在边界内侧一个 ULP。
      final open = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 100, 100))
        ..applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(const []));
      expect(open.accepts(const Offset(100, 50)), isFalse);
      final edge = open.nearestWalkable(const Offset(100, 50));
      expect(edge, isNotNull);
      expect(open.accepts(edge!), isTrue);
      expect(100.0 - edge.dx, lessThan(1e-9), reason: '外沿不可用，必须退到一个 ULP 内侧: $edge');
    });

    test('随机半开边界：输入恰在禁区边缘时必须紧贴合法侧', () {
      final random = math.Random(20261205);
      for (var i = 0; i < 25; i++) {
        final edgeX = 30 + random.nextDouble() * 60; // 30..90
        final y = random.nextDouble() * 100;
        final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), [Rect.fromLTRB(edgeX, 0, 100, 100)]);
        final found = world.nearestWalkable(Offset(edgeX, y));
        expect(found, isNotNull, reason: '第 $i 组 edgeX=$edgeX y=$y');
        expect(world.accepts(found!), isTrue, reason: '第 $i 组返回了非法点 $found');
        expect(edgeX - found.dx, lessThan(1e-6), reason: '第 $i 组应紧贴 $edgeX 左侧: $found');
        expect((found - Offset(edgeX, y)).distance, lessThan(1e-6), reason: '第 $i 组距离应≈0: $found');
      }
    });

    test('随机禁区 vs 0.5px 网格参考：不得漏解，且返回点必须合法且不比网格更远', () {
      final random = math.Random(20261204);
      for (var i = 0; i < 40; i++) {
        final rects = <Rect>[];
        final count = random.nextInt(4);
        for (var k = 0; k < count; k++) {
          final x1 = random.nextDouble() * 100;
          final y1 = random.nextDouble() * 100;
          final w = random.nextDouble() * 60;
          final h = random.nextDouble() * 60;
          rects.add(Rect.fromLTRB(x1, y1, math.min(x1 + w, 100), math.min(y1 + h, 100)));
        }
        final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), rects);
        final start = Offset(random.nextDouble() * 100, random.nextDouble() * 100);

        // 网格参考取「最近的合法网格点」，不只做存在性判断：只证明有解不足以
        // 发现「返回中点而旁边就有一个紧贴边界的合法点」这类次优解。
        Offset? reference;
        var referenceDistance = double.infinity;
        for (var x = 0.0; x <= 100; x += 0.5) {
          for (var y = 0.0; y <= 100; y += 0.5) {
            final candidate = Offset(x, y);
            if (!world.accepts(candidate)) continue;
            final d = (candidate - start).distance;
            if (d < referenceDistance) {
              referenceDistance = d;
              reference = candidate;
            }
          }
        }

        final found = world.nearestWalkable(start);
        if (reference != null) {
          expect(found, isNotNull, reason: '第 $i 组：网格找到 $reference，求解器不得漏解 rects=$rects');
        }
        if (found != null) {
          expect(world.accepts(found), isTrue, reason: '第 $i 组返回了非法点 $found');
          if (reference != null) {
            expect(
              (found - start).distance,
              lessThanOrEqualTo(referenceDistance + 1e-6),
              reason: '第 $i 组：求解器 $found 比网格参考 $reference 还远 rects=$rects',
            );
          }
        }
      }
    });

    test('最近点以原始输入 p 为基准（两个合法口袋）', () {
      const bounds = Rect.fromLTRB(0, 0, 100, 100);
      final blocked = <Rect>[];
      for (var cx = 0; cx < 5; cx++) {
        for (var cy = 0; cy < 5; cy++) {
          final pocketA = cx == 0 && cy == 4; // x[0,20)  y[80,100)
          final pocketB = cx == 1 && cy == 2; // x[20,40) y[40,60)
          if (pocketA || pocketB) continue;
          blocked.add(Rect.fromLTRB(cx * 20.0, cy * 20.0, cx * 20.0 + 20, cy * 20.0 + 20));
        }
      }
      final world = footWorld(bounds, blocked);

      // 输入在允许区左侧之外：裁剪后的 start 是 (0,50)。
      const p = Offset(-50, 50);
      final found = world.nearestWalkable(p);
      expect(found, isNotNull);
      expect(world.accepts(found!), isTrue);

      // 相对 p：A 口袋的 (0,80) 约 58.3，B 口袋的 (20,50) 是 70；
      // 相对 start=(0,50) 则 B(20) 比 A(30) 更近——两者会分歧。
      expect(found.dy, greaterThanOrEqualTo(80), reason: '必须按原始输入 p 选更近的 A 口袋: $found');
      expect(found.dx, lessThanOrEqualTo(20));
    });

    test('有合法点时必须能把落在禁区里的角色移出去', () {
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const [Rect.fromLTRB(0, 0, 50, 100)]);
      final moved = world.nearestWalkable(const Offset(25, 50));
      expect(moved, isNotNull);
      expect(world.accepts(moved!), isTrue);
      expect(moved.dx, greaterThanOrEqualTo(50), reason: '不得留在新禁区内');
    });
  });
}
