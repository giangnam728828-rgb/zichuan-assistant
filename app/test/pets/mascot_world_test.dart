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
      // P0-DRAG-BOUNDS-1：贴边（含 bounds 四边、含禁区四边）现在都算合法，
      // 所以想做成"只有这个 2×2 洞可用"，禁区必须比 bounds 各向外多一圈，
      // 否则 x=100 这一整列会因为「贴边不碰撞」而变成合法出口。
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const [
        Rect.fromLTRB(-1, -1, 101, 10),
        Rect.fromLTRB(-1, 12, 101, 101),
        Rect.fromLTRB(-1, -1, 10, 101),
        Rect.fromLTRB(12, -1, 101, 101),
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
      // P0-DRAG-BOUNDS-1：禁区是「严格内部」才算碰撞，贴边合法；所以想真正
      // 把整个 surface 封死，禁区必须比 bounds 各大一圈。
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const [Rect.fromLTRB(-5, -5, 105, 105)]);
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

    test('半开边界：禁区上边界含；bounds 四边含（P0 闭区间）', () {
      final world = footWorld(const Rect.fromLTRB(0, 0, 1000, 1000), const [Rect.fromLTRB(0, 900, 1000, 1000)]);
      final found = world.nearestWalkable(const Offset(500, 900));
      expect(found, isNotNull);
      expect(world.accepts(found!), isTrue);
      expect(found.dx, 500);
      expect(900.0 - found.dy, lessThan(1e-6), reason: '上边界含 → 应取紧邻上方: $found');

      // P0-DRAG-BOUNDS-1：bounds 四边改为**闭区间**（贴边＝身体刚好贴住舞台
      // 边缘，是合法姿势），所以恰在外沿上的 p 本身合法，求解器原样返回。
      final closed = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 100, 100))
        ..applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(const []));
      expect(closed.accepts(const Offset(100, 50)), isTrue, reason: '右边界属于活动带');
      final edge = closed.nearestWalkable(const Offset(100, 50));
      expect(edge, const Offset(100, 50), reason: '边界点已合法，不该再内移一个 ULP: $edge');

      // 越出边界仍然非法，且搜索不得返回界外的一个 ULP（否则每次都会贴到
      // -5e-324 那种界外薄片，看起来像"乱跳"）。
      expect(closed.accepts(const Offset(100.5, 50)), isFalse);
      final outside = closed.nearestWalkable(const Offset(100.5, 50));
      expect(outside, isNotNull);
      expect(closed.accepts(outside!), isTrue);
      expect(outside.dx, lessThanOrEqualTo(100), reason: '不得停在界外: $outside');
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
  group('P0 闭区间回归：bounds 四边都含（取代 P3-2 的排他对称）', () {
    MascotWorld footWorld(Rect bounds, List<Rect> blocked) =>
        MascotWorld(bounds: bounds)..applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(blocked));

    test('p=(50,100) 恰在 bounds 下边界：合法，原样返回（地板可以踩）', () {
      // P0-DRAG-BOUNDS-1：底边就是地板（聊天页＝输入框顶边），贴地必须合法，
      // 否则沿下边缘拖动会被整段拒绝——这正是本次修复的主症状。
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const []);
      expect(world.accepts(const Offset(50, 100)), isTrue, reason: '底边含');
      final found = world.nearestWalkable(const Offset(50, 100));
      expect(found, isNotNull);
      expect(world.accepts(found!), isTrue);
      expect(found, const Offset(50, 100), reason: '已经合法，不该内移');
    });

    test('p=(100,50) 恰在 bounds 右边界：与下边界对称，原样返回', () {
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const []);
      expect(world.accepts(const Offset(100, 50)), isTrue, reason: '右边界含');
      expect(world.nearestWalkable(const Offset(100, 50)), const Offset(100, 50));
    });

    test('越出下边界 0.5：退回界内最近点，且不得停在界外', () {
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const []);
      final found = world.nearestWalkable(const Offset(50, 100.5));
      expect(found, isNotNull);
      expect(world.accepts(found!), isTrue);
      expect(found.dy, lessThanOrEqualTo(100), reason: '不得停在界外: $found');
      expect(found.dy, greaterThan(99.9), reason: '应贴着底边，而不是回到中点');
      expect(found.dx, closeTo(50, 1e-9));
    });
  });

  group('acceptsSegment 连续路径判定（v24.22 §3，禁止采样）', () {
    MascotWorld footWorld(Rect bounds, List<Rect> blocked) =>
        MascotWorld(bounds: bounds)..applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(blocked));

    test('两端合法且路径不穿禁区 → true', () {
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const [Rect.fromLTRB(40, 40, 60, 60)]);
      expect(world.acceptsSegment(const Offset(10, 10), const Offset(90, 10)), isTrue);
    });

    test('穿过 1px 窄禁区 → false（固定步长采样会整段漏掉）', () {
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const [Rect.fromLTRB(50, 0, 51, 100)]);
      expect(
        world.acceptsSegment(const Offset(10, 50), const Offset(90, 50)),
        isFalse,
        reason: '连续判定必须抓到 1px 窄禁区，采样无法证明',
      );
    });

    test('沿禁区下边界（排他侧）恰好通过 → true', () {
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const [Rect.fromLTRB(40, 40, 60, 60)]);
      expect(world.acceptsSegment(const Offset(10, 60), const Offset(90, 60)), isTrue, reason: '下边界排他：接触但未进入，合法');
    });

    test('沿禁区上边界恰好通过 → true（P0：贴边不算碰撞，与 accepts 同语义）', () {
      // P0-DRAG-BOUNDS-1：段测试改取「严格内部」——与 accepts() 的 contains
      // 完全一致。以前段测试把上/左边界算作内部，于是每个采样都合法的路径
      // 整段被拒；现在贴边通过是合法的。
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const [Rect.fromLTRB(40, 40, 60, 60)]);
      expect(world.acceptsSegment(const Offset(10, 40), const Offset(90, 40)), isTrue);
      expect(
        world.acceptsSegment(const Offset(10, 40.5), const Offset(90, 40.5)),
        isFalse,
        reason: '真的进入禁区内部仍然要拒绝',
      );
    });

    test('端点越出 bounds → false', () {
      final world = footWorld(const Rect.fromLTRB(0, 0, 100, 100), const []);
      expect(world.acceptsSegment(const Offset(10, 10), const Offset(150, 10)), isFalse);
    });

    test('obstacle 语义：完整角色占地扫掠穿障碍 → false', () {
      final world = MascotWorld(
        bounds: const Rect.fromLTRB(0, 0, 200, 200),
        forbidden: const [Rect.fromLTRB(80, 80, 120, 120)],
      );
      expect(
        world.acceptsSegment(const Offset(40, 100), const Offset(160, 100)),
        isFalse,
        reason: '56×72 占地沿线段扫掠必然压到障碍',
      );
    });

    test('obstacle 语义：远离障碍的路径 → true', () {
      final world = MascotWorld(
        bounds: const Rect.fromLTRB(0, 0, 200, 200),
        forbidden: const [Rect.fromLTRB(80, 80, 120, 120)],
      );
      // 障碍 (80,80,120,120) 按 28/36 半框扩张后为 (52,44,148,156)；
      // y=50 会压到扩张区（本就非法），y=40 才真正远离。
      expect(world.acceptsSegment(const Offset(40, 40), const Offset(160, 40)), isTrue);
    });
  });
}
