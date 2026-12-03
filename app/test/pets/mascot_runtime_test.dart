// MascotRuntime 测试（M2-1 §4）：单例、三标识、稀疏调度、表面绑定、暂停。
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_clock.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_provider.dart';
import 'package:dsh_app/pets/mascot/mascot_viewport.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTimer implements MascotTimer {
  _FakeTimer(this.delay, this.fire);
  final Duration delay;
  final void Function() fire;
  bool cancelled = false;
  @override
  void cancel() => cancelled = true;
}

class _ClockHarness {
  int now = 1000;
  final List<_FakeTimer> timers = [];
  MascotTimer call(Duration delay, void Function() fire) {
    final t = _FakeTimer(delay, fire);
    timers.add(t);
    return t;
  }

  _FakeTimer get last => timers.last;
}

/// 测试默认不产生自主决策，避免随机行为干扰断言。
MascotBehaviorPlan _noPlan(MascotBehaviorContext ctx) => const MascotBehaviorPlan(decisions: [], nextCheckMs: null);

MascotRuntime _runtime(_ClockHarness harness, {int? epoch, MascotPlanner? planner}) {
  final clock = MascotRuntimeClock(nowMs: () => harness.now, timerFactory: harness.call);
  return MascotRuntime(
    world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 1600, 800)),
    clock: clock,
    nowMs: () => harness.now,
    runtimeEpoch: epoch,
    planner: planner ?? _noPlan,
  );
}

void main() {
  group('生命周期与发布', () {
    test('start 发布首条快照，带 epoch 与 snapshotSeq=1', () {
      final h = _ClockHarness();
      final runtime = _runtime(h, epoch: 42);
      expect(runtime.lastSnapshot, isNull);
      runtime.start();
      final s = runtime.lastSnapshot;
      expect(s, isNotNull);
      expect(s!.snapshotSeq, 1);
      expect(s.runtimeEpoch, 42);
      expect(s.workSeq, 0);
      runtime.dispose();
    });

    test('内容不变时不重复发布（snapshotSeq 不涨）', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      final first = runtime.publisher.snapshotSeq;
      runtime.tickNow();
      runtime.tickNow();
      expect(runtime.publisher.snapshotSeq, first, reason: '没有决策变化就不该有新快照');
      runtime.dispose();
    });

    test('工作状态变化会发布新快照并推进 snapshotSeq', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      final before = runtime.publisher.snapshotSeq;
      expect(runtime.applyWork(const MascotWorkState(phase: MascotWorkPhase.working, sequence: 1)), isTrue);
      expect(runtime.publisher.snapshotSeq, greaterThan(before));
      expect(runtime.lastSnapshot!.workSeq, 1);
      runtime.dispose();
    });

    test('旧 workSeq 被拒绝（不覆盖新状态）', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      expect(runtime.applyWork(const MascotWorkState(phase: MascotWorkPhase.working, sequence: 5)), isTrue);
      expect(runtime.applyWork(const MascotWorkState(phase: MascotWorkPhase.idle, sequence: 3)), isFalse);
      expect(runtime.lastSnapshot!.work.phase, MascotWorkPhase.working);
      runtime.dispose();
    });

    test('两个 Runtime 的 epoch 不同（生命周期可区分）', () {
      final a = _runtime(_ClockHarness());
      final b = _runtime(_ClockHarness());
      expect(a.runtimeEpoch, isNot(b.runtimeEpoch));
      a.dispose();
      b.dispose();
    });
  });

  group('稀疏调度', () {
    test('暂停时不再武装定时器', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      runtime.setPaused(true);
      expect(runtime.clock.isArmed, isFalse, reason: '暂停后必须完全静止');
      runtime.dispose();
    });

    test('空闲时 nextDueMs 由行为检查/ETA/互动决定，可能为 null', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      final due = runtime.nextDueMs();
      if (due != null) {
        expect(due, greaterThanOrEqualTo(h.now), reason: '不能排到过去');
      }
      runtime.dispose();
    });

    test('stop 解除武装，start 恢复', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      runtime.stop();
      expect(runtime.clock.isArmed, isFalse);
      runtime.start();
      expect(runtime.isRunning, isTrue);
      runtime.dispose();
    });
  });

  group('表面绑定（§5.5 六步的运行时一半）', () {
    test('绑定 viewport 后世界进入 foot-point 语义并注入禁区', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      final vp = MascotViewport.tryCreateFromRects(
        logicalBounds: const Rect.fromLTRB(0, 0, 1600, 800),
        physicalBounds: const Rect.fromLTRB(0, 100, 1000, 500),
        drawWidthPx: 56,
        drawHeightPx: 72,
        physicalForbidden: const [Rect.fromLTRB(400, 400, 600, 500)],
      );
      expect(vp, isNotNull);
      runtime.bindViewport(vp);
      expect(runtime.viewport, same(vp));
      expect(runtime.world.usesFootPointSemantics, isTrue);
      expect(runtime.world.footBlocked, isNotEmpty);
      runtime.dispose();
    });

    test('解绑 viewport 清空限制但保留逻辑状态', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      runtime.applyWork(const MascotWorkState(phase: MascotWorkPhase.thinking, sequence: 2));
      runtime.bindViewport(null);
      // 解绑只清限制，不切换世界语义：脚点语义保留，禁入区清空（复审 P1-1 第四轮）。
      expect(runtime.world.usesFootPointSemantics, isTrue);
      expect(runtime.world.footBlocked, isEmpty);
      expect(runtime.lastSnapshot!.work.phase, MascotWorkPhase.thinking, reason: '表面变化不得重置业务状态');
      runtime.dispose();
    });
  });

  group('Provider 单例与实例稳定', () {
    test('同一容器多次 read 返回同一 Runtime 与同一 Director', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final a = container.read(mascotRuntimeProvider);
      final b = container.read(mascotRuntimeProvider);
      expect(identical(a, b), isTrue);
      expect(identical(a.director, b.director), isTrue, reason: '页面重建不得新建行为脑');
    });

    test('双角色开关默认关闭（D1）', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(mascotDuoEnabledProvider), isFalse);
    });
  });

  group('复审 P1-1：解绑与重复绑定不得打断互动', () {
    MascotRuntime runtimeWithSession(_ClockHarness h) {
      final runtime = _runtime(h);
      runtime.start();
      final session = runtime.director.coordinator.begin(
        initiator: runtime.director.actor(MascotActorId.b),
        receiver: runtime.director.actor(MascotActorId.a),
        actionId: MascotActions.pairGreeting,
        world: runtime.world,
        nowMs: h.now,
      );
      expect(session, isNotNull);
      expect(runtime.director.coordinator.active, isTrue);
      return runtime;
    }

    test('bindViewport(null) 只解除显示，不打断进行中的互动', () {
      final h = _ClockHarness();
      final runtime = runtimeWithSession(h);
      runtime.bindViewport(null);
      expect(runtime.viewport, isNull);
      expect(runtime.director.coordinator.active, isTrue, reason: '解绑不得中断互动');
      runtime.dispose();
    });

    test('同一几何重复绑定是 no-op，不打断互动', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      MascotViewport make() => MascotViewport.tryCreateFromRects(
        logicalBounds: const Rect.fromLTRB(0, 0, 1600, 800),
        physicalBounds: const Rect.fromLTRB(0, 0, 1600, 400),
        drawWidthPx: 56,
        drawHeightPx: 72,
      )!;
      final viewport = make();
      runtime.bindViewport(viewport);
      // 用该表面的合法会面点开会话，确保后续断言只考察"重复绑定"本身。
      final session = runtime.director.coordinator.begin(
        initiator: runtime.director.actor(MascotActorId.b),
        receiver: runtime.director.actor(MascotActorId.a),
        actionId: MascotActions.pairGreeting,
        world: runtime.world,
        nowMs: h.now,
        spots: viewport.meetingSpotsFor(
          runtime.director.actor(MascotActorId.a).position,
          runtime.director.actor(MascotActorId.b).position,
        ),
      );
      expect(session, isNotNull);
      runtime.bindViewport(make());
      expect(runtime.director.coordinator.active, isTrue, reason: '等价几何重复绑定不得中断');
      runtime.dispose();
    });
  });

  group('复审 P1-2：工作状态到达前先解析落点', () {
    test('忙碌中断时位置等于事件时刻的解析位置，而非上次采样', () {
      final h = _ClockHarness();
      var move = true;
      final runtime = MascotRuntime(
        world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 1600, 800)),
        clock: MascotRuntimeClock(nowMs: () => h.now, timerFactory: h.call),
        nowMs: () => h.now,
        runtimeEpoch: 11,
        planner: (ctx) => move
            ? const MascotBehaviorPlan(
                decisions: [
                  MascotDecision(
                    actor: MascotActorId.b,
                    targetPosition: Offset(1400, 400),
                    action: MascotActions.moveWalk,
                    state: MascotActorState.moving,
                  ),
                ],
                nextCheckMs: null,
              )
            : const MascotBehaviorPlan(decisions: [], nextCheckMs: null),
      );
      runtime.start();
      final spec = runtime.director.actor(MascotActorId.b).movement;
      expect(spec, isNotNull);
      move = false;
      // 走到一半时收到忙碌事件。
      h.now = spec!.departMs + (spec.etaMs - spec.departMs) ~/ 2;
      final expected = spec.positionAt(h.now);
      expect(runtime.applyWork(const MascotWorkState(phase: MascotWorkPhase.working, sequence: 3)), isTrue);
      expect(runtime.director.actor(MascotActorId.b).position, expected, reason: '必须先解析真实落点再中断');
      runtime.dispose();
    });
  });
  group('复审 P1-1：解绑后重绑不同几何必须中断', () {
    MascotViewport wide() => MascotViewport.tryCreateFromRects(
      logicalBounds: const Rect.fromLTRB(0, 0, 1600, 800),
      physicalBounds: const Rect.fromLTRB(0, 0, 1600, 400),
      drawWidthPx: 56,
      drawHeightPx: 72,
    )!;

    MascotViewport narrow() => MascotViewport.tryCreateFromRects(
      logicalBounds: const Rect.fromLTRB(0, 0, 1600, 800),
      physicalBounds: const Rect.fromLTRB(0, 0, 300, 400),
      drawWidthPx: 56,
      drawHeightPx: 72,
    )!;

    void startLogicSession(MascotRuntime runtime, _ClockHarness h) {
      final session = runtime.director.coordinator.begin(
        initiator: runtime.director.actor(MascotActorId.b),
        receiver: runtime.director.actor(MascotActorId.a),
        actionId: MascotActions.pairGreeting,
        world: runtime.world,
        nowMs: h.now,
      );
      expect(session, isNotNull);
      expect(runtime.director.coordinator.active, isTrue);
    }

    test('无 viewport 时的互动：首次绑定合法表面后保留且目标通过 pairFits', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      startLogicSession(runtime, h);

      final viewport = wide();
      runtime.bindViewport(viewport);
      expect(runtime.director.coordinator.active, isTrue, reason: '首次绑定不因几何变化中断');
      final session = runtime.director.coordinator.session!;
      expect(
        viewport.pairFits(session.initiatorTarget, session.receiverTarget),
        isTrue,
        reason: '继续运行的互动目标必须通过新 Viewport 的 pairFits',
      );
      runtime.dispose();
    });

    test('无 viewport 时的互动：首次绑定不合法表面必须中断', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      startLogicSession(runtime, h);

      runtime.bindViewport(narrow());
      expect(runtime.director.coordinator.active, isFalse, reason: '旧目标在新表面上放不下，不得继续');
      runtime.dispose();
    });

    test('解绑后重绑不同尺寸 → 中断', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      startLogicSession(runtime, h);

      runtime.bindViewport(wide());
      expect(runtime.director.coordinator.active, isTrue);
      runtime.bindViewport(null);
      expect(runtime.director.coordinator.active, isTrue, reason: '解绑本身不中断');
      runtime.bindViewport(narrow());
      expect(runtime.director.coordinator.active, isFalse, reason: '不同几何的重绑必须中断');
      runtime.dispose();
    });

    test('解绑后重绑相同几何 → 保留互动且目标仍合法', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      startLogicSession(runtime, h);

      final first = wide();
      runtime.bindViewport(first);
      runtime.bindViewport(null);
      final again = wide();
      runtime.bindViewport(again);
      expect(runtime.director.coordinator.active, isTrue, reason: '完全相同的几何不得误中断');
      final session = runtime.director.coordinator.session!;
      expect(again.pairFits(session.initiatorTarget, session.receiverTarget), isTrue);
      runtime.dispose();
    });
  });

  group('复审 P1-4：Runtime 未绑定真实表面时不得建立互动', () {
    test('start() 时没有 viewport，planner 提议互动必须被拒绝', () {
      final h = _ClockHarness();
      final runtime = _runtime(
        h,
        planner: (ctx) => const MascotBehaviorPlan(
          decisions: [MascotDecision(actor: MascotActorId.b, initiatePair: MascotActions.pairGreeting)],
          nextCheckMs: null,
        ),
      );
      runtime.start();
      expect(runtime.lastSnapshot!.interaction, isNull);
      expect(runtime.director.allowPairWithoutViewport, isFalse);
      runtime.dispose();
    });

    test('绑定有效 viewport 后允许屏幕框合法的互动', () {
      final h = _ClockHarness();
      final runtime = _runtime(
        h,
        planner: (ctx) => const MascotBehaviorPlan(
          decisions: [MascotDecision(actor: MascotActorId.b, initiatePair: MascotActions.pairGreeting)],
          nextCheckMs: null,
        ),
      );
      final viewport = MascotViewport.tryCreateFromRects(
        logicalBounds: const Rect.fromLTRB(0, 0, 1600, 800),
        physicalBounds: const Rect.fromLTRB(0, 0, 1600, 400),
        drawWidthPx: 56,
        drawHeightPx: 72,
      )!;
      runtime.bindViewport(viewport);
      runtime.start();
      final session = runtime.lastSnapshot!.interaction;
      expect(session, isNotNull);
      expect(viewport.pairFits(session!.initiatorTarget, session.receiverTarget), isTrue);
      runtime.dispose();
    });

    test('窄屏下 planner 提议互动必须被拒绝', () {
      final h = _ClockHarness();
      final runtime = _runtime(
        h,
        planner: (ctx) => const MascotBehaviorPlan(
          decisions: [MascotDecision(actor: MascotActorId.b, initiatePair: MascotActions.pairGreeting)],
          nextCheckMs: null,
        ),
      );
      runtime.bindViewport(
        MascotViewport.tryCreateFromRects(
          logicalBounds: const Rect.fromLTRB(0, 0, 1600, 800),
          physicalBounds: const Rect.fromLTRB(0, 0, 100, 300),
          drawWidthPx: 56,
          drawHeightPx: 72,
        )!,
      );
      runtime.start();
      expect(runtime.lastSnapshot!.interaction, isNull, reason: '窄屏（脚点区宽 44 < 58）放不下两人');
      runtime.dispose();
    });
  });
  group('复审 P1-1（第四轮）：解绑不得改变坐标/移动/互动', () {
    MascotViewport surface() => MascotViewport.tryCreateFromRects(
      logicalBounds: const Rect.fromLTRB(0, 0, 1600, 800),
      physicalBounds: const Rect.fromLTRB(0, 0, 1600, 400),
      drawWidthPx: 56,
      drawHeightPx: 72,
    )!;

    test('解绑保持脚点语义且不重定位角色', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      final viewport = surface();
      runtime.bindViewport(viewport);
      runtime.start();
      // 逻辑 (0,0) 在脚点语义下合法，但落到 obstacle 语义会被推成 (28,36)。
      runtime.handleDragEnd(MascotActorId.a, viewport.toSurface(const Offset(0, 0)));
      final before = runtime.director.actor(MascotActorId.a);
      expect(before.position, const Offset(0, 0));

      runtime.bindViewport(null);
      expect(runtime.world.usesFootPointSemantics, isTrue, reason: '解绑只清限制，不切换语义');
      final after = runtime.director.actor(MascotActorId.a);
      expect(after.position, before.position, reason: '解绑不得重定位角色');
      expect(after.movement, before.movement);
      expect(after.targetPosition, before.targetPosition);
      runtime.dispose();
    });

    test('解绑不重建进行中的移动，也不提前解析位置', () {
      final h = _ClockHarness();
      final runtime = _runtime(
        h,
        planner: (ctx) => const MascotBehaviorPlan(
          decisions: [
            MascotDecision(
              actor: MascotActorId.b,
              targetPosition: Offset(1400, 400),
              action: MascotActions.moveWalk,
              state: MascotActorState.moving,
            ),
          ],
          nextCheckMs: null,
        ),
      );
      runtime.bindViewport(surface());
      runtime.start();
      final before = runtime.director.actor(MascotActorId.b);
      final spec = before.movement;
      expect(spec, isNotNull);

      runtime.bindViewport(null);
      final after = runtime.director.actor(MascotActorId.b);
      expect(after.movement, spec, reason: 'MovementSpec 不得被清空或重建');
      expect(after.position, before.position, reason: '解绑不得提前 resolve 位置');
      runtime.dispose();
    });

    test('解绑不改变角色坐标且互动继续', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      final session = runtime.director.coordinator.begin(
        initiator: runtime.director.actor(MascotActorId.b),
        receiver: runtime.director.actor(MascotActorId.a),
        actionId: MascotActions.pairGreeting,
        world: runtime.world,
        nowMs: h.now,
      );
      expect(session, isNotNull);
      final aBefore = runtime.director.actor(MascotActorId.a).position;
      final bBefore = runtime.director.actor(MascotActorId.b).position;

      runtime.bindViewport(null);
      expect(runtime.director.coordinator.active, isTrue, reason: '解绑不得中断互动');
      expect(runtime.director.actor(MascotActorId.a).position, aBefore);
      expect(runtime.director.actor(MascotActorId.b).position, bBefore);
      runtime.dispose();
    });
  });
}
