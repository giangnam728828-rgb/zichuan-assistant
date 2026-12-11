// P0-2 D1–D4 — director-level drag motion: constrained slides, soft pushes,
// fling coasts, and the two release behaviours.
//
// Everything here runs on the real `MascotDirector` with a real
// `MascotViewport` and a real `MascotWorld`, so the assertions are about the
// same kernel the chat page uses, not about a test-only re-implementation.
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_director.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_viewport.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:flutter_test/flutter_test.dart';

/// Nothing ever plans: these tests drive the actors by hand.
MascotBehaviorPlan _noPlan(MascotBehaviorContext ctx) =>
    MascotBehaviorPlan(decisions: const [], nextCheckMs: ctx.nowMs + 1000);

/// 400×300 stage, 56×72 actor → legal foot region [28, 72] – [372, 300].
MascotViewport _viewport({List<Rect> forbidden = const []}) => MascotViewport.tryCreateFromRects(
  logicalBounds: const Rect.fromLTRB(0, 0, 400, 300),
  physicalBounds: const Rect.fromLTRB(0, 0, 400, 300),
  drawWidthPx: 56,
  drawHeightPx: 72,
  physicalForbidden: forbidden,
)!;

MascotDirector _director({
  List<Rect> forbidden = const [],
  Offset positionA = const Offset(80, 240),
  Offset positionB = const Offset(320, 240),
  MascotPlanner planner = _noPlan,
}) {
  final vp = _viewport(forbidden: forbidden);
  final world = MascotWorld(bounds: vp.logicalBounds);
  world.applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(vp.forbiddenLogical()));
  final director = MascotDirector(
    world: world,
    planner: planner,
    positionA: positionA,
    positionB: positionB,
    allowPairWithoutViewport: true,
  )..setViewport(vp);
  director.tick(0);
  return director;
}

Offset _foot(MascotDirector d, MascotActorId id) => d.viewport!.toSurface(d.actor(id).position);

void main() {
  group('D1 受约束拖动解析', () {
    test('贴住活动带底边同时向下 + 向右：纵向停、横向继续（关键验收）', () {
      final vp = _viewport();
      final director = _director();
      expect(
        director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 1000),
        isA<DirectorDragStartCommitted>(),
      );

      // 先把 A 拖到地板行。
      final floor = vp.toLogical(Offset(150, vp.legalFootBounds.bottom));
      expect(director.dragUpdate(generation: 1, logical: floor, nowMs: 1010), isTrue);
      expect(_foot(director, MascotActorId.a).dy, closeTo(vp.legalFootBounds.bottom, 0.01));

      // 同一个样本里继续往下 + 往右：旧实现在这里整段返回 false。
      final diagonal = vp.toLogical(Offset(190, vp.legalFootBounds.bottom + 40));
      expect(director.dragUpdate(generation: 1, logical: diagonal, nowMs: 1020), isTrue);
      final after = _foot(director, MascotActorId.a);
      expect(after.dy, closeTo(vp.legalFootBounds.bottom, 0.01), reason: '不得进入底边');
      expect(after.dx, closeTo(190, 0.6), reason: '横向必须跟着手指继续移动');
    });

    test('贴住左、右边界后仍能沿边界上下移动', () {
      final vp = _viewport();
      final director = _director();
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      expect(director.dragUpdate(generation: 1, logical: vp.toLogical(const Offset(0, 200)), nowMs: 10), isTrue);
      final left = _foot(director, MascotActorId.a);
      expect(left.dx, closeTo(vp.legalFootBounds.left, 0.01));
      // 向左（出界）+ 向上：只有竖向兑现。
      expect(director.dragUpdate(generation: 1, logical: vp.toLogical(const Offset(-60, 120)), nowMs: 20), isTrue);
      final slid = _foot(director, MascotActorId.a);
      expect(slid.dx, closeTo(vp.legalFootBounds.left, 0.01));
      expect(slid.dy, closeTo(120, 0.6));

      // 右边同理。
      expect(director.dragUpdate(generation: 1, logical: vp.toLogical(const Offset(900, 100)), nowMs: 30), isTrue);
      final right = _foot(director, MascotActorId.a);
      expect(right.dx, closeTo(vp.legalFootBounds.right, 0.01));
      expect(right.dy, closeTo(100, 0.6));
      director.dragCancel(generation: 1, nowMs: 40);
    });

    test('身体永不越过活动带', () {
      final vp = _viewport();
      final director = _director();
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      for (final target in [
        const Offset(-400, -400),
        const Offset(900, 900),
        const Offset(200, 900),
        const Offset(-300, 150),
      ]) {
        director.dragUpdate(generation: 1, logical: target, nowMs: 10);
        final body = vp.actorRectAt(director.actor(MascotActorId.a).position);
        expect(body.left, greaterThanOrEqualTo(vp.physicalBounds.left - 0.01));
        expect(body.top, greaterThanOrEqualTo(vp.physicalBounds.top - 0.01));
        expect(body.right, lessThanOrEqualTo(vp.physicalBounds.right + 0.01));
        expect(body.bottom, lessThanOrEqualTo(vp.physicalBounds.bottom + 0.01));
      }
      director.dragCancel(generation: 1, nowMs: 20);
    });
  });

  group('D2 插件栏 / 输入框禁区', () {
    // 一条横贯舞台的胶囊行（插件栏），真实控件矩形落在活动带里。
    const pluginRow = Rect.fromLTRB(0, 120, 400, 150);

    test('角色无法进入插件栏区域', () {
      final vp = _viewport(forbidden: const [pluginRow]);
      final director = _director(
        forbidden: const [pluginRow],
        positionA: const Offset(200, 260),
        positionB: const Offset(360, 200),
      );
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      // 从下往上塞进插件栏：身体顶边只能停在栏底。
      expect(director.dragUpdate(generation: 1, logical: const Offset(200, 60), nowMs: 10), isTrue);
      final body = vp.actorRectAt(director.actor(MascotActorId.a).position);
      expect(body.top, greaterThanOrEqualTo(pluginRow.bottom - 0.5), reason: '身体不得压进插件栏');
      director.dragCancel(generation: 1, nowMs: 20);
    });

    test('沿插件栏边缘拖动不会整体冻结', () {
      final vp = _viewport(forbidden: const [pluginRow]);
      final director = _director(
        forbidden: const [pluginRow],
        positionA: const Offset(200, 260),
        positionB: const Offset(360, 200),
      );
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      expect(director.dragUpdate(generation: 1, logical: const Offset(200, 90), nowMs: 10), isTrue);
      final pressed = _foot(director, MascotActorId.a);
      // 贴着栏底继续横拖：每一帧都要动。
      for (var dx = 30.0; dx <= 120; dx += 30) {
        final target = vp.toLogical(Offset(pressed.dx + dx, pressed.dy - 20));
        expect(
          director.dragUpdate(generation: 1, logical: target, nowMs: 10 + dx.round()),
          isTrue,
          reason: '沿边缘不得冻在 dx=$dx',
        );
      }
      expect(_foot(director, MascotActorId.a).dx, greaterThan(pressed.dx + 30));
      director.dragCancel(generation: 1, nowMs: 200);
    });

    test('输入框（底边禁区）从上方压入会被挡住，但可以贴边横移', () {
      // 活动带底边就是输入框顶边；再给一个真实的输入框矩形作为禁区。
      const composer = Rect.fromLTRB(0, 300, 400, 380);
      final vp = _viewport(forbidden: const [composer]);
      final director = _director(
        forbidden: const [composer],
        positionA: const Offset(120, 200),
        positionB: const Offset(320, 150),
      );
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      expect(director.dragUpdate(generation: 1, logical: const Offset(120, 400), nowMs: 10), isTrue);
      final foot = _foot(director, MascotActorId.a);
      expect(foot.dy, closeTo(vp.legalFootBounds.bottom, 0.01), reason: '脚点停在输入框顶边');
      expect(director.dragUpdate(generation: 1, logical: const Offset(220, 400), nowMs: 20), isTrue);
      expect(director.actor(MascotActorId.a).position.dx, closeTo(220, 1.0), reason: '贴边横移必须继续');
      director.dragCancel(generation: 1, nowMs: 30);
    });

    test('禁区几何变化后立即按新几何判定', () {
      final free = _viewport();
      final blocked = _viewport(forbidden: const [pluginRow]);
      final director = _director();
      // 同一个逻辑点：旧几何合法，新几何被挡。
      final point = const Offset(200, 130);
      expect(free.acceptsLogical(point), isTrue);
      expect(blocked.acceptsLogical(point), isFalse);
      director.setViewport(blocked);
      director.world.applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(blocked.forbiddenLogical()));
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      director.dragUpdate(generation: 1, logical: point, nowMs: 10);
      expect(blocked.actorRectAt(director.actor(MascotActorId.a).position).overlaps(pluginRow), isFalse);
      director.dragCancel(generation: 1, nowMs: 20);
    });
  });

  group('D3 双角色软推动', () {
    test('A 推动 B：B 有空间就让开，两人同时合法', () {
      final vp = _viewport();
      final director = _director(positionA: const Offset(120, 240), positionB: const Offset(240, 240));
      final bBefore = director.actor(MascotActorId.b).position;
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      expect(director.dragUpdate(generation: 1, logical: const Offset(280, 240), nowMs: 10), isTrue);
      final bAfter = director.actor(MascotActorId.b).position;
      expect(bAfter.dx, greaterThan(bBefore.dx), reason: 'B 必须被软推开');
      expect(vp.pairFits(director.actor(MascotActorId.a).position, bAfter), isTrue, reason: '同一结果里两人同时合法');
      director.dragCancel(generation: 1, nowMs: 20);
    });

    test('B 没有空间时 A 沿碰撞边缘滑动，且不穿透', () {
      final vp = _viewport();
      // B 被顶到右下角，A 从左侧斜着压上去。
      final director = _director(positionA: const Offset(120, 240), positionB: const Offset(400, 300));
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      final bBefore = director.actor(MascotActorId.b).position;
      final moved = director.dragUpdate(generation: 1, logical: const Offset(400, 240), nowMs: 10);
      expect(moved, isTrue, reason: '推不动也必须能沿边滑，不得整段冻结');
      final a = vp.actorRectAt(director.actor(MascotActorId.a).position);
      final b = vp.actorRectAt(director.actor(MascotActorId.b).position);
      expect(a.overlaps(b), isFalse, reason: '绝不穿透');
      expect(director.actor(MascotActorId.b).position, bBefore, reason: '推不动就不许推');
      director.dragCancel(generation: 1, nowMs: 20);
    });

    test('对角线接触不会被过保守的 AABB 误判整段', () {
      final vp = _viewport();
      final director = _director(positionA: const Offset(120, 300), positionB: const Offset(260, 240));
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      // 斜着从 B 的左下绕过：两个轴都该有进展。
      final target = const Offset(210, 180);
      expect(director.dragUpdate(generation: 1, logical: target, nowMs: 10), isTrue);
      final foot = _foot(director, MascotActorId.a);
      expect(foot.dx, greaterThan(120), reason: '横向必须有进展');
      expect(foot.dy, lessThan(300 - 5), reason: '纵向必须有进展');
      expect(vp.pairFits(director.actor(MascotActorId.a).position, director.actor(MascotActorId.b).position), isTrue);
      director.dragCancel(generation: 1, nowMs: 20);
    });

    test('被推动角色原有的移动不会在下一 tick 跳回旧位置', () {
      // B 先自己走上一条直线，A 再把它推开。
      var planned = false;
      MascotBehaviorPlan planner(MascotBehaviorContext ctx) {
        if (planned) return const MascotBehaviorPlan(decisions: [], nextCheckMs: null);
        planned = true;
        return const MascotBehaviorPlan(
          decisions: [
            MascotDecision(
              actor: MascotActorId.b,
              targetPosition: Offset(390, 240),
              action: MascotActions.moveWalk,
              state: MascotActorState.moving,
            ),
          ],
          nextCheckMs: null,
        );
      }

      final director = _director(
        planner: planner,
        positionA: const Offset(100, 240),
        positionB: const Offset(200, 240),
      );
      director.tick(100);
      final move = director.actor(MascotActorId.b).movement;
      expect(move, isNotNull, reason: 'B 必须正在移动');

      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: move!.departMs + 100);
      // 压向 B：B 被推开。
      expect(director.dragUpdate(generation: 1, logical: const Offset(260, 240), nowMs: move.departMs + 110), isTrue);
      final pushed = director.actor(MascotActorId.b).position;
      expect(pushed.dx, greaterThan(200 - 40), reason: 'B 被推动了');

      // 下一 tick：B 必须从被推的位置继续走，不能瞬移回旧轨迹。
      final later = director.tick(move.departMs + 160).actor(MascotActorId.b);
      expect((later.position.dx - pushed.dx).abs(), lessThan(80), reason: '不得跳回旧位置');
      expect(later.position.dx, greaterThanOrEqualTo(pushed.dx - 0.01), reason: '只能沿原目标方向继续');
      expect(later.movement, isNotNull, reason: '原有移动轨迹必须保留');
      director.dragCancel(generation: 1, nowMs: move.departMs + 200);
    });
  });

  group('D4 松手与甩动', () {
    test('普通松手立即落地，没有惯性', () {
      final director = _director();
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      final target = const Offset(160, 200);
      expect(director.dragEnd(generation: 1, logical: target, nowMs: 100), MascotDragEndOutcome.landed);
      expect(director.actor(MascotActorId.a).movement, isNull);
      expect(director.actor(MascotActorId.a).targetPosition, isNull);
      expect((director.actor(MascotActorId.a).position - target).distance, lessThan(40));
    });

    test('快速甩动产生有限惯性移动，并在 ETA 落地', () {
      final vp = _viewport();
      final director = _director(positionA: const Offset(120, 240), positionB: const Offset(360, 150));
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      final outcome = director.dragEnd(
        generation: 1,
        logical: const Offset(140, 240),
        nowMs: 100,
        flingVelocityPxPerSec: const Offset(3000, 0),
      );
      expect(outcome, MascotDragEndOutcome.flinging);

      final move = director.actor(MascotActorId.a).movement;
      expect(move, isNotNull, reason: '甩动必须是一段确定性移动，不是逐帧 Timer');
      expect(move!.etaMs - move.departMs, inInclusiveRange(kMascotFlingMinDurationMs, kMascotFlingMaxDurationMs));
      expect((move.to - move.from).distance, greaterThan(5), reason: '真的甩出去了');
      expect(vp.acceptsLogical(move.to), isTrue, reason: '甩动终点必须合法');
      expect(vp.actorRectAt(move.to).overlaps(vp.actorRectAt(director.actor(MascotActorId.b).position)), isFalse);

      // 中途：位置在两点之间（渲染插值，不需要额外发布）。
      final mid = director.tick(move.departMs + ((move.etaMs - move.departMs) ~/ 2)).actor(MascotActorId.a);
      expect((mid.position - move.from).distance, greaterThan(0.5));
      expect((mid.position - move.to).distance, greaterThan(0.5));

      // ETA：落地，目标清空。
      final landed = director.tick(move.etaMs + 1).actor(MascotActorId.a);
      expect((landed.position - move.to).distance, lessThan(0.01));
      expect(landed.movement, isNull);
      expect(landed.targetPosition, isNull);
    });

    test('甩动不会越过边界 / 禁区 / 另一个角色', () {
      const wall = Rect.fromLTRB(330, 0, 400, 300);
      final vp = _viewport(forbidden: const [wall]);
      final director = _director(
        forbidden: const [wall],
        positionA: const Offset(120, 240),
        positionB: const Offset(360, 160),
      );
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      final outcome = director.dragEnd(
        generation: 1,
        logical: const Offset(140, 240),
        nowMs: 100,
        flingVelocityPxPerSec: const Offset(9000, -2000), // 远超上限的速度
      );
      expect(outcome, MascotDragEndOutcome.flinging);
      final move = director.actor(MascotActorId.a).movement!;
      final body = vp.actorRectAt(move.to);
      expect(body.right, lessThanOrEqualTo(wall.left + 0.5), reason: '不得甩进禁区');
      expect(body.right, lessThanOrEqualTo(vp.physicalBounds.right + 0.01));
      expect(body.overlaps(vp.actorRectAt(director.actor(MascotActorId.b).position)), isFalse);
      // 速度上限：位移不超过策略上限。
      expect(
        (vp.toSurface(move.to) - vp.toSurface(move.from)).distance,
        lessThanOrEqualTo(kMascotFlingMaxDistancePx + 0.5),
      );
    });

    test('太慢的甩动退化为普通落地', () {
      final director = _director();
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      final outcome = director.dragEnd(
        generation: 1,
        logical: const Offset(120, 240),
        nowMs: 100,
        flingVelocityPxPerSec: const Offset(kMascotFlingMinSpeedPxPerSec - 100, 0),
      );
      expect(outcome, MascotDragEndOutcome.landed);
      expect(director.actor(MascotActorId.a).movement, isNull);
    });

    test('取消不落地、不回放旧移动；失效 generation 一律拒绝', () {
      final director = _director();
      final start = director.actor(MascotActorId.a).position;
      director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      expect(director.dragUpdate(generation: 1, logical: const Offset(140, 220), nowMs: 10), isTrue);
      expect(director.dragCancel(generation: 1, nowMs: 20), isTrue);
      expect(director.actor(MascotActorId.a).position, start);
      expect(director.actor(MascotActorId.a).movement, isNull);

      // 旧 generation 不再拥有事务。
      expect(director.dragUpdate(generation: 1, logical: const Offset(200, 200), nowMs: 30), isFalse);
      expect(director.dragEnd(generation: 1, logical: const Offset(200, 200), nowMs: 40), MascotDragEndOutcome.stale);
      expect(director.actor(MascotActorId.a).position, start);
    });
  });
}
