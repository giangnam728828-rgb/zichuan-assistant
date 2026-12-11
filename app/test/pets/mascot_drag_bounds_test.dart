// P0-DRAG-BOUNDS-1 — 拖动边界与几何契约的回归测试。
//
// 全部是纯逻辑用例（world / viewport / director），不依赖真机与渲染：
//   * 活动带与合法脚区是**闭区间**：脚踩在底边（输入框顶边）上是合法姿势；
//   * `accepts()` 仍是唯一合法性权威，段测试与它同语义（贴禁区边合法）；
//   * 视图层把底边映射到逻辑坐标系的底边（不再需要 Offset(0, -1)）。
//
// 这些用例锁死的是「沿合法区域下边缘拖动被整段拒绝 → 突然停住」的根因，
// 修复前 `dragUpdate` 在这里返回 false（reason=bounds）。
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_director.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_viewport.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:flutter_test/flutter_test.dart';

/// 一个确定不产生决策的 planner：边界测试只关心几何，不要随机行为。
MascotBehaviorPlan _noPlan(MascotBehaviorContext ctx) =>
    MascotBehaviorPlan(decisions: const [], nextCheckMs: ctx.nowMs + 1000);

MascotWorld _footWorld({List<Rect> footBlocked = const []}) {
  final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 1600, 800));
  world.applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(footBlocked));
  return world;
}

/// 1600×800 逻辑世界 → 400×300 舞台（底边 = 输入框顶边），角色 64×72。
MascotViewport _viewport({List<Rect> forbidden = const []}) => MascotViewport.tryCreateFromRects(
  logicalBounds: const Rect.fromLTRB(0, 0, 1600, 800),
  physicalBounds: const Rect.fromLTRB(0, 0, 400, 300),
  drawWidthPx: 64,
  drawHeightPx: 72,
  physicalForbidden: forbidden,
)!;

void main() {
  group('活动带 / 合法脚区是闭区间（P0-DRAG-BOUNDS-1）', () {
    test('脚点正好在 bounds.bottom 上是合法的', () {
      final world = _footWorld();
      expect(world.accepts(const Offset(800, 800)), isTrue, reason: '底边是地板，不是禁区');
      expect(world.accepts(const Offset(0, 800)), isTrue, reason: '左下角同样合法');
      expect(world.accepts(const Offset(1600, 0)), isTrue, reason: '右上角同样合法');
      expect(world.accepts(const Offset(800, 800.5)), isFalse, reason: '越过底边仍然非法');
      expect(world.accepts(const Offset(1600.5, 400)), isFalse, reason: '越过右边仍然非法');
    });

    test('沿底边的整段移动合法（旧实现整段被拒）', () {
      final world = _footWorld();
      expect(world.acceptsSegment(const Offset(200, 800), const Offset(1400, 800)), isTrue);
      expect(world.acceptsSegment(const Offset(0, 800), const Offset(1600, 800)), isTrue);
      expect(world.acceptsSegment(const Offset(800, 700), const Offset(800, 800)), isTrue);
    });

    test('贴着一个 footBlocked 矩形边缘的路径是合法的（与 accepts 同语义）', () {
      // 一个预扩张过的禁区；贴它的左边缘走不是碰撞。
      const block = Rect.fromLTRB(600, 500, 800, 800);
      final world = _footWorld(footBlocked: [block]);
      expect(world.accepts(const Offset(600, 700)), isFalse, reason: '禁区含左边缘（contains 语义）');
      expect(world.accepts(const Offset(599.5, 700)), isTrue);
      expect(world.acceptsSegment(const Offset(100, 700), const Offset(599.5, 700)), isTrue);
      expect(world.acceptsSegment(const Offset(100, 700), const Offset(700, 700)), isFalse);
    });
  });

  group('视口几何契约', () {
    test('合法脚区底边映射到逻辑底边，脚点包含判定含四边', () {
      final vp = _viewport();
      final foot = vp.legalFootBounds;
      expect(foot.left, 32);
      expect(foot.right, 368);
      expect(foot.top, 72);
      expect(foot.bottom, 300, reason: '活动带底边 = 输入框顶边，不被内缩');
      expect(vp.toLogical(Offset(200, foot.bottom)).dy, 800);
      expect(vp.containsFootPoint(Offset(200, foot.bottom)), isTrue);
      expect(vp.containsFootPoint(Offset(foot.left, foot.top)), isTrue);
      expect(vp.containsFootPoint(Offset(200, foot.bottom + 0.5)), isFalse);
    });
  });

  group('导演层拖动校验接受贴地姿势', () {
    /// A 站在左下、B 站在右上，互相不挡；拖 A 时只考察边界规则本身。
    MascotDirector directorWith(MascotViewport vp) {
      final world = MascotWorld(bounds: vp.logicalBounds);
      world.applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(vp.forbiddenLogical()));
      final director = MascotDirector(world: world, planner: _noPlan, allowPairWithoutViewport: true)
        ..setViewport(vp);
      director.seedInitialPositions(a: const Offset(200, 400), b: const Offset(1400, 100));
      return director;
    }

    test('拖到合法脚区底边（逻辑 bounds.bottom）被接受', () {
      final vp = _viewport();
      final director = directorWith(vp);
      director.tick(0);

      final started = director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 1000);
      expect(started, isA<DirectorDragStartCommitted>());

      // 舞台底边 = 300 → 逻辑 y = 800（旧实现被 Rect.contains 拒绝）。
      final floor = vp.toLogical(Offset(200, vp.legalFootBounds.bottom));
      expect(floor.dy, closeTo(800, 1e-6));
      expect(director.dragUpdate(generation: 1, logical: floor), isTrue);

      // 再来一帧同样的贴地位置：仍然接受（不是只在第一帧运气好）。
      final floor2 = vp.toLogical(Offset(240, vp.legalFootBounds.bottom));
      expect(director.dragUpdate(generation: 1, logical: floor2), isTrue);

      expect(director.dragEnd(generation: 1, logical: floor2, nowMs: 1040), MascotDragEndOutcome.landed);
      expect(director.actor(MascotActorId.a).position.dy, closeTo(800, 1e-6));
    });

    test('贴地往返横扫全程被接受（旧实现在下边缘一路拒绝）', () {
      final vp = _viewport();
      final director = directorWith(vp);
      director.tick(0);
      expect(director.commitDragStart(generation: 2, actorId: MascotActorId.a, nowMs: 2000),
          isA<DirectorDragStartCommitted>());

      for (var x = 60.0; x <= 250.0; x += 10.0) {
        final p = vp.toLogical(Offset(x, vp.legalFootBounds.bottom));
        expect(director.dragUpdate(generation: 2, logical: p), isTrue, reason: 'x=$x 处不得被拒');
      }
      expect(director.dragCancel(generation: 2, nowMs: 2100), isTrue);
    });

    test('越过活动带底边仍然被拒绝（闭区间不是无边界）', () {
      final vp = _viewport();
      final director = directorWith(vp);
      director.tick(0);
      expect(director.commitDragStart(generation: 3, actorId: MascotActorId.a, nowMs: 3000),
          isA<DirectorDragStartCommitted>());

      final below = vp.toLogical(Offset(200, vp.legalFootBounds.bottom + 20));
      expect(director.dragUpdate(generation: 3, logical: below), isFalse);
      director.dragCancel(generation: 3, nowMs: 3100);
    });
  });
}
