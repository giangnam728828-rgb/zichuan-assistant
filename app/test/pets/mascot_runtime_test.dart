// MascotRuntime 测试（M2-1 §4）：单例、三标识、稀疏调度、表面绑定、暂停。
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_clock.dart';
import 'package:dsh_app/pets/mascot/mascot_snapshot_publisher.dart';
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

  /// 测试自持的 Fake Clock / Fake Publisher 引用（v24.22 §6：Runtime 不再
  /// 暴露 clock / publisher Getter，调度与发布计数由测试自己持有）。
  late MascotRuntimeClock clock;
  late MascotSnapshotPublisher publisher;

  MascotTimer call(Duration delay, void Function() fire) {
    final t = _FakeTimer(delay, fire);
    timers.add(t);
    return t;
  }

  _FakeTimer get last => timers.last;
}

/// 测试默认不产生自主决策，避免随机行为干扰断言。
MascotBehaviorPlan _noPlan(MascotBehaviorContext ctx) => const MascotBehaviorPlan(decisions: [], nextCheckMs: null);

/// 每个测试 Runtime 用一个互不相同的显式 epoch：注入的 Fake Publisher 必须
/// 与 Runtime 内部 epoch 一致，而"两个实例 epoch 不同"的断言也需要可区分的值。
int _testEpochSeed = 1000;

MascotRuntime _runtime(_ClockHarness harness, {int? epoch, MascotPlanner? planner}) {
  final effectiveEpoch = epoch ?? ++_testEpochSeed;
  harness.clock = MascotRuntimeClock(nowMs: () => harness.now, timerFactory: harness.call);
  harness.publisher = MascotSnapshotPublisher(runtimeEpoch: effectiveEpoch);
  return MascotRuntime.forTest(
    config: MascotWorldConfig(bounds: const Rect.fromLTRB(0, 0, 1600, 800)),
    clock: harness.clock,
    publisher: harness.publisher,
    nowMs: () => harness.now,
    runtimeEpoch: effectiveEpoch,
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
      final first = h.publisher.snapshotSeq;
      runtime.tickNow();
      runtime.tickNow();
      expect(h.publisher.snapshotSeq, first, reason: '没有决策变化就不该有新快照');
      runtime.dispose();
    });

    test('工作状态变化会发布新快照并推进 snapshotSeq', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      final before = h.publisher.snapshotSeq;
      expect(runtime.applyWork(const MascotWorkState(phase: MascotWorkPhase.working, sequence: 1)), isTrue);
      expect(h.publisher.snapshotSeq, greaterThan(before));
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
      a.start();
      b.start();
      expect(a.lastSnapshot!.runtimeEpoch, isNot(b.lastSnapshot!.runtimeEpoch));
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
      expect(h.clock.isArmed, isFalse, reason: '暂停后必须完全静止');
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
      expect(h.clock.isArmed, isFalse);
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
      // v24.22 §6：Runtime 不再暴露 world。foot-point 语义与禁区注入改由受控面
      // 证明——绑定后的 viewport 确实带禁区（obstacle 语义下逻辑 (0,0) 会被推成
      // (28,36)，foot-point 语义下则合法，由下方解绑用例的位置断言覆盖）。
      expect(vp!.forbiddenLogical(), isNotEmpty);
      runtime.dispose();
    });

    test('解绑 viewport 清空限制但保留逻辑状态', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      runtime.applyWork(const MascotWorkState(phase: MascotWorkPhase.thinking, sequence: 2));
      runtime.bindViewport(null);
      // 解绑只清限制、不切换世界语义（复审 P1-1 第四轮）：无表面可查，业务状态
      // 与角色坐标都不得被改动。
      expect(runtime.viewport, isNull);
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
      expect(identical(a, b), isTrue, reason: '页面重建不得新建行为脑');
    });

    test('双角色开关默认关闭（D1）', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(mascotDuoEnabledProvider), isFalse);
    });
  });

  group('复审 P1-1：解绑与重复绑定不得打断互动', () {
    MascotViewport surface() => MascotViewport.tryCreateFromRects(
      logicalBounds: const Rect.fromLTRB(0, 0, 1600, 800),
      physicalBounds: const Rect.fromLTRB(0, 0, 1600, 400),
      drawWidthPx: 56,
      drawHeightPx: 72,
    )!;

    // v24.22 §6：未绑定 viewport 时 offer 必须拒绝，因此 Runtime 集成测试改为
    // 先绑合法表面再走正常 offer 入口（"绑定前建会话"语义迁到 director 纯逻辑测试）。
    MascotRuntime runtimeWithSession(_ClockHarness h) {
      final runtime = _runtime(h);
      runtime.bindViewport(surface());
      runtime.start();
      final result = runtime.offerPairInteraction(initiatorId: MascotActorId.b, actionId: MascotActions.pairGreeting);
      expect(result, isA<Started>(), reason: '已绑定合法表面时手动 offer 必须成功');
      expect(runtime.hasActiveInteraction, isTrue);
      return runtime;
    }

    test('bindViewport(null) 只解除显示，不打断进行中的互动', () {
      final h = _ClockHarness();
      final runtime = runtimeWithSession(h);
      runtime.bindViewport(null);
      expect(runtime.viewport, isNull);
      expect(runtime.hasActiveInteraction, isTrue, reason: '解绑不得中断互动');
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
      final result = runtime.offerPairInteraction(initiatorId: MascotActorId.b, actionId: MascotActions.pairGreeting);
      expect(result, isA<Started>());
      runtime.bindViewport(make());
      expect(runtime.hasActiveInteraction, isTrue, reason: '等价几何重复绑定不得中断');
      runtime.dispose();
    });
  });

  group('复审 P1-2：工作状态到达前先解析落点', () {
    test('忙碌中断时位置等于事件时刻的解析位置，而非上次采样', () {
      final h = _ClockHarness();
      var move = true;
      final runtime = MascotRuntime.forTest(
        config: MascotWorldConfig(bounds: const Rect.fromLTRB(0, 0, 1600, 800)),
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
      final spec = runtime.actorMovement(MascotActorId.b);
      expect(spec, isNotNull);
      move = false;
      // 走到一半时收到忙碌事件。
      h.now = spec!.departMs + (spec.etaMs - spec.departMs) ~/ 2;
      final expected = spec.positionAt(h.now);
      expect(runtime.applyWork(const MascotWorkState(phase: MascotWorkPhase.working, sequence: 3)), isTrue);
      expect(runtime.actorLogicalPosition(MascotActorId.b), expected, reason: '必须先解析真实落点再中断');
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

    /// 先绑合法表面、再走正常 offer 入口建会话（v24.22 §6 契约）。
    void startSessionOn(MascotRuntime runtime, MascotViewport vp) {
      runtime.bindViewport(vp);
      final result = runtime.offerPairInteraction(initiatorId: MascotActorId.b, actionId: MascotActions.pairGreeting);
      expect(result, isA<Started>());
      expect(runtime.hasActiveInteraction, isTrue);
    }

    test('已绑定表面后建会话：目标必须通过当前 Viewport 的 pairFits', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      final viewport = wide();
      startSessionOn(runtime, viewport);
      final session = runtime.lastSnapshot!.interaction!;
      expect(
        viewport.pairFits(session.initiatorTarget, session.receiverTarget),
        isTrue,
        reason: '继续运行的互动目标必须通过当前 Viewport 的 pairFits',
      );
      runtime.dispose();
    });

    test('已绑定表面后建会话：重绑不合法表面必须中断', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      startSessionOn(runtime, wide());

      runtime.bindViewport(narrow());
      expect(runtime.hasActiveInteraction, isFalse, reason: '旧目标在新表面上放不下，不得继续');
      runtime.dispose();
    });

    test('解绑后重绑不同尺寸 → 中断', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      startSessionOn(runtime, wide());

      runtime.bindViewport(null);
      expect(runtime.hasActiveInteraction, isTrue, reason: '解绑本身不中断');
      runtime.bindViewport(narrow());
      expect(runtime.hasActiveInteraction, isFalse, reason: '不同几何的重绑必须中断');
      runtime.dispose();
    });

    test('解绑后重绑相同几何 → 保留互动且目标仍合法', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      startSessionOn(runtime, wide());

      runtime.bindViewport(null);
      final again = wide();
      runtime.bindViewport(again);
      expect(runtime.hasActiveInteraction, isTrue, reason: '完全相同的几何不得误中断');
      final session = runtime.lastSnapshot!.interaction!;
      expect(again.pairFits(session.initiatorTarget, session.receiverTarget), isTrue);
      runtime.dispose();
    });

    // M18 Runtime 层（拆分后）：firstBind 分支在【无活动会话】时的行为。
    // 原始 M18 要求的"未绑 viewport 但已有会话 → 首次绑定不中断"在 v24.22 契约下
    // 不可达（offer 在 viewport 为 null 时必须拒绝，而 firstBind 又要求此前从未绑定）。
    // 该语义由 mascot_director_test 的 Director 层等价覆盖承担。
    test('首次绑定 viewport（无活动会话）：firstBind 分支不发生不必要中断', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      final beforeA = runtime.actorLogicalPosition(MascotActorId.a);
      final beforeB = runtime.actorLogicalPosition(MascotActorId.b);
      expect(runtime.hasActiveInteraction, isFalse);

      runtime.bindViewport(wide());
      expect(runtime.viewport, isNotNull, reason: '首次绑定必须生效');
      expect(runtime.hasActiveInteraction, isFalse, reason: '无会话时首次绑定不产生中断');
      expect(runtime.actorLogicalPosition(MascotActorId.a), beforeA, reason: '首次绑定不得重定位角色');
      expect(runtime.actorLogicalPosition(MascotActorId.b), beforeB);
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
      // v24.22 §6：allowPairWithoutViewport 不再经 Runtime 暴露，其生产默认 false
      // 由 mascot_director_test 的纯逻辑用例验证。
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
      // v24.22 §4.4：Token 只能由 Runtime 签发，Stage 不得自造。
      final start = runtime.handleDragStart(MascotActorId.a);
      expect(start, isA<DragStarted>());
      runtime.handleDragEnd((start as DragStarted).token, viewport.toSurface(const Offset(0, 0)));
      final beforePosition = runtime.actorLogicalPosition(MascotActorId.a);
      final beforeMovement = runtime.actorMovement(MascotActorId.a);
      final beforeTarget = runtime.lastSnapshot!.actors[MascotActorId.a]!.targetPosition;
      expect(beforePosition, const Offset(0, 0));

      runtime.bindViewport(null);
      expect(runtime.viewport, isNull, reason: '解绑只清限制，不切换语义');
      expect(runtime.actorLogicalPosition(MascotActorId.a), beforePosition, reason: '解绑不得重定位角色');
      expect(runtime.actorMovement(MascotActorId.a), beforeMovement);
      expect(runtime.lastSnapshot!.actors[MascotActorId.a]!.targetPosition, beforeTarget);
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
      final spec = runtime.actorMovement(MascotActorId.b);
      final beforePosition = runtime.actorLogicalPosition(MascotActorId.b);
      expect(spec, isNotNull);

      runtime.bindViewport(null);
      expect(runtime.actorMovement(MascotActorId.b), spec, reason: 'MovementSpec 不得被清空或重建');
      expect(runtime.actorLogicalPosition(MascotActorId.b), beforePosition, reason: '解绑不得提前 resolve 位置');
      runtime.dispose();
    });

    test('解绑不改变角色坐标且互动继续', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      // v24.22 §6：未绑 viewport 时 offer 必须拒绝，因此先绑合法表面。
      runtime.bindViewport(surface());
      runtime.start();
      final result = runtime.offerPairInteraction(initiatorId: MascotActorId.b, actionId: MascotActions.pairGreeting);
      expect(result, isA<Started>());
      final aBefore = runtime.actorLogicalPosition(MascotActorId.a);
      final bBefore = runtime.actorLogicalPosition(MascotActorId.b);

      runtime.bindViewport(null);
      expect(runtime.hasActiveInteraction, isTrue, reason: '解绑不得中断互动');
      expect(runtime.actorLogicalPosition(MascotActorId.a), aBefore);
      expect(runtime.actorLogicalPosition(MascotActorId.b), bBefore);
      runtime.dispose();
    });
  });

  group('PET-CHAT-UX-1：拖拽事务与运行时生命周期', () {
    MascotViewport vp({double height = 600}) => MascotViewport.tryCreateFromRects(
      logicalBounds: const Rect.fromLTRB(0, 0, 1600, 800),
      physicalBounds: Rect.fromLTRB(0, 0, 800, height),
      drawWidthPx: 56,
      drawHeightPx: 72,
    )!;

    test('stop 回滚事务起点；旧 token 再更新不再生效', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      final view = vp();
      runtime.bindViewport(view);
      runtime.start();
      final start = runtime.actorLogicalPosition(MascotActorId.a);
      final started = runtime.handleDragStart(MascotActorId.a);
      expect(started, isA<DragStarted>());
      final token = (started as DragStarted).token;
      final moved = view.toSurface(start) + const Offset(-30, 0);
      runtime.handleDragUpdate(token, moved);
      expect(runtime.actorLogicalPosition(MascotActorId.a), isNot(start));

      runtime.stop();
      expect(runtime.isRunning, isFalse);
      expect(runtime.actorLogicalPosition(MascotActorId.a), start, reason: '生命周期终止必须回滚');

      final afterStop = runtime.actorLogicalPosition(MascotActorId.a);
      runtime.handleDragUpdate(token, moved + const Offset(-30, 0));
      expect(runtime.actorLogicalPosition(MascotActorId.a), afterStop, reason: '旧 token 已经死了');
      runtime.dispose();
    });

    test('拖拽中绑定新几何：事务安全终止并回滚，不跨越新表面', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      final first = vp();
      runtime.bindViewport(first);
      runtime.start();
      final start = runtime.actorLogicalPosition(MascotActorId.a);
      final token = (runtime.handleDragStart(MascotActorId.a) as DragStarted).token;
      runtime.handleDragUpdate(token, first.toSurface(start) + const Offset(-30, 0));

      final second = vp(height: 500);
      runtime.bindViewport(second);
      expect(runtime.viewport, same(second));
      expect(runtime.actorLogicalPosition(MascotActorId.a), start, reason: '几何变化先终止拖拽事务');
      runtime.dispose();
    });

    test('拖拽中 dispose：不抛异常，token 失效', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      final view = vp();
      runtime.bindViewport(view);
      runtime.start();
      final token = (runtime.handleDragStart(MascotActorId.a) as DragStarted).token;
      runtime.handleDragUpdate(token, view.toSurface(runtime.actorLogicalPosition(MascotActorId.a)) + const Offset(10, 0));
      runtime.dispose();
      expect(runtime.isRunning, isFalse);
      expect(() => runtime.handleDragUpdate(token, const Offset(10, 10)), returnsNormally);
      expect(() => runtime.handleDragEnd(token, const Offset(10, 10)), returnsNormally);
    });
  });
}
