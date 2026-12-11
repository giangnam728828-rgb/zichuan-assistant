// 导演层（方案 §8 M1-5 验收 + §9 状态同步）：注入脚本化 planner 后，
// 移动积分、互动全流程、忙碌中断、暂停、序列防污染全部确定可测。
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_director.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_interaction.dart';
import 'package:dsh_app/pets/mascot/mascot_snapshot.dart';
import 'package:dsh_app/pets/mascot/mascot_viewport.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:flutter_test/flutter_test.dart';

/// 依次吐出脚本决策的 planner；脚本耗尽后返回空计划，避免默认行为
/// 引入随机性。
class ScriptedPlanner {
  final List<List<MascotDecision>> _script = [];

  void enqueue(List<MascotDecision> decisions) => _script.add(decisions);

  /// Tear-off that satisfies [MascotPlanner].
  MascotPlanner get asPlanner => plan;

  MascotBehaviorPlan plan(MascotBehaviorContext ctx) {
    final decisions = _script.isEmpty ? const <MascotDecision>[] : _script.removeAt(0);
    return MascotBehaviorPlan(decisions: decisions, nextCheckMs: ctx.nowMs + 1000);
  }
}

/// 无脚本 planner：除脚本外所有 tick 都不产生决策。
MascotBehaviorPlan _noPlan(MascotBehaviorContext ctx) =>
    MascotBehaviorPlan(decisions: const [], nextCheckMs: ctx.nowMs + 1000);

MascotDirector _director({
  MascotWorld? world,
  MascotPlanner? planner,
  MascotAutonomyPrefs prefs = const MascotAutonomyPrefs(),
}) => MascotDirector(
  world: world ?? MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300)),
  prefs: prefs,
  planner: planner ?? _noPlan,
  // 纯逻辑用例显式开启：生产默认没有 viewport 就不允许双人互动（P1-4）。
  allowPairWithoutViewport: true,
);

void main() {
  group('移动积分与独立性（M1-5 验收 1–4）', () {
    test('B 走向目标时 A 保持原位原状态原朝向', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner);
      final initial = director.tick(0);
      final aBefore = initial.actor(MascotActorId.a);

      // 脚本：B 向右走一段。
      planner.enqueue([
        MascotDecision(
          actor: MascotActorId.b,
          targetPosition: const Offset(320, 150),
          action: MascotActions.moveWalk,
          state: MascotActorState.moving,
        ),
      ]);
      var snapshot = director.tick(1000);
      expect(snapshot.actor(MascotActorId.b).isMoving, isTrue);
      expect(snapshot.actor(MascotActorId.b).targetPosition, const Offset(320, 150));
      // A 在同一次 tick 里纹丝不动。
      expect(snapshot.actor(MascotActorId.a), aBefore);

      // 后续 tick：B 逼近目标，A 依旧不动（脚本已空，无新决策）。
      for (final t in [1250, 1500, 1750, 2000]) {
        snapshot = director.tick(t);
        expect(snapshot.actor(MascotActorId.a), aBefore, reason: 't=$t 时 A 不得被 B 的移动影响');
        expect(snapshot.actor(MascotActorId.b).position.dx, greaterThan(100));
      }
      // 到达后清目标、停在目标点（绝对时间：到 ETA 即解析置位）。
      var t = 2250;
      while (snapshot.actor(MascotActorId.b).targetPosition != null && t < 10000) {
        snapshot = director.tick(t);
        t += 250;
      }
      expect(snapshot.actor(MascotActorId.b).position, const Offset(320, 150));
      expect(snapshot.actor(MascotActorId.b).targetPosition, isNull);
      expect(snapshot.actor(MascotActorId.b).isMoving, isFalse);
    });

    test('绝对时间移动：同一时刻跑步位移大于走路', () {
      // 决策帧发出 MovementSpec，下一帧按绝对时间解析位置。
      final startX = 200 + MascotWorld.pairSpacing;
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner);
      director.tick(0);
      planner.enqueue([
        MascotDecision(
          actor: MascotActorId.b,
          targetPosition: const Offset(380, 150),
          action: MascotActions.moveRun,
          state: MascotActorState.moving,
        ),
      ]);
      director.tick(1000); // 决策帧
      final runTick = director.tick(1250); // 决策后 250ms 的解析位置
      final runDistance = (runTick.actor(MascotActorId.b).position.dx - startX).abs();

      final planner2 = ScriptedPlanner();
      final director2 = _director(planner: planner2.asPlanner);
      director2.tick(0);
      planner2.enqueue([
        MascotDecision(
          actor: MascotActorId.b,
          targetPosition: const Offset(380, 150),
          action: MascotActions.moveWalk,
          state: MascotActorState.moving,
        ),
      ]);
      director2.tick(1000);
      final walkTick = director2.tick(1250);
      final walkDistance = (walkTick.actor(MascotActorId.b).position.dx - startX).abs();
      expect(walkDistance, greaterThan(0), reason: '走路帧确实移动了');
      expect(runDistance, greaterThan(walkDistance), reason: '同一时刻跑步应走得更远');
    });

    test('各自朝向独立：B 走向右侧时 A 可以同时面向左侧', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner);
      director.tick(0);
      planner.enqueue([
        MascotDecision(
          actor: MascotActorId.b,
          targetPosition: const Offset(380, 150),
          action: MascotActions.moveWalk,
          state: MascotActorState.moving,
        ),
        MascotDecision(
          actor: MascotActorId.a,
          action: MascotActions.idleLookAround,
          facing: MascotFacing.left,
          state: MascotActorState.idle,
        ),
      ]);
      var snapshot = director.tick(1000); // B 得到移动决策
      snapshot = director.tick(1250); // A 得到观察决策
      expect(snapshot.actor(MascotActorId.a).facing, MascotFacing.left);
      expect(snapshot.actor(MascotActorId.b).facing, MascotFacing.right, reason: 'B 朝自己的移动方向');
    });
  });

  group('双人互动全流程（M1-5 验收 5）', () {
    test('发起 → 走近 → 演出 → 结束，全程对齐且结束后原地恢复', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner);
      director.tick(0);

      // B 发起 hug。
      planner.enqueue([MascotDecision(actor: MascotActorId.b, initiatePair: MascotActions.pairHug)]);
      final assigned = director.tick(1000);
      final assignedSession = assigned.interaction;
      expect(assignedSession, isNotNull);
      expect(assignedSession!.initiator, MascotActorId.b);
      expect(assignedSession.receiver, MascotActorId.a);
      expect(assignedSession.phase, MascotInteractionPhase.approaching);
      // 双方都在向各自目标走。
      expect(assigned.actor(MascotActorId.b).targetPosition, assignedSession.initiatorTarget);
      expect(assigned.actor(MascotActorId.a).targetPosition, assignedSession.receiverTarget);
      expect(assigned.actor(MascotActorId.a).isMoving, isTrue, reason: 'A 也被拉入会话走向自己的点位');

      // 走路若干 tick（速度 ~42 px/s，两点距离 < 200px，最多几秒）。
      // 注意会话对象会被 withPhase 替换：阶段判断永远读当前快照。
      var snapshot = assigned;
      for (var t = 1500; t < 20000; t += 250) {
        snapshot = director.tick(t);
        if (snapshot.interaction?.phase == MascotInteractionPhase.performing) break;
      }
      final performing = snapshot.interaction;
      expect(performing, isNotNull, reason: '双方到齐后应处于会话中');
      expect(performing!.phase, MascotInteractionPhase.performing, reason: '双方到齐后开演');
      // 演出中：双方 interacting，动作都是 pair_hug，位置锁定在目标点位。
      expect(snapshot.actor(performing.initiator).state, MascotActorState.interacting);
      expect(snapshot.actor(performing.receiver).state, MascotActorState.interacting);
      expect(snapshot.actor(performing.initiator).currentAction, MascotActions.pairHug);
      expect(snapshot.actor(performing.receiver).currentAction, MascotActions.pairHug);
      expect(snapshot.actor(performing.initiator).position, performing.initiatorTarget);
      expect(snapshot.actor(performing.receiver).position, performing.receiverTarget);
      expect(
        snapshot.actor(performing.initiator).facing,
        snapshot.actor(performing.receiver).facing.flipped,
        reason: '相向而立',
      );

      // 演出时长（4400ms）结束 → 双方在原地恢复独立 idle，位置不瞬移。
      final endAt = performing.startedMs + MascotActions.pairDurationMs[MascotActions.pairHug]! + 250;
      snapshot = director.tick(endAt);
      expect(snapshot.interaction, isNull, reason: '会话已结束');
      expect(snapshot.actor(MascotActorId.a).state, MascotActorState.idle);
      expect(snapshot.actor(MascotActorId.b).state, MascotActorState.idle);
      expect(snapshot.actor(MascotActorId.a).position, performing.receiverTarget, reason: 'A 留在会面点，不瞬移');
      expect(snapshot.actor(MascotActorId.b).position, performing.initiatorTarget);
    });

    test('忙碌打断互动：会话取消，双方停下恢复工作姿态', () {
      // 这条用真实行为核心：忙碌决策来自 planMascotBehavior，不来自脚本。
      final planner = ScriptedPlanner();
      final director = MascotDirector(
        world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300)),
        planner: (ctx) => ctx.work.phase.busy ? planMascotBehavior(ctx) : planner.asPlanner(ctx),
        allowPairWithoutViewport: true,
      );
      director.tick(0);
      planner.enqueue([MascotDecision(actor: MascotActorId.b, initiatePair: MascotActions.pairGreeting)]);
      final assigned = director.tick(1000);
      expect(assigned.interaction, isNotNull);

      // 工作状态到来（真实 sequence 更大）。
      final accepted = director.applyWork(const MascotWorkState(phase: MascotWorkPhase.working, sequence: 2));
      expect(accepted, isTrue);
      final busy = director.tick(1250);
      expect(busy.interaction, isNull, reason: '互动被打断');
      expect(busy.actor(MascotActorId.a).state, MascotActorState.working);
      expect(busy.actor(MascotActorId.b).state, MascotActorState.working);
      expect(busy.actor(MascotActorId.b).targetPosition, isNull, reason: '被打断的人不再有走路目标');
    });
  });

  group('状态同步与防污染（M1-5 验收 6 + §9）', () {
    test('旧序列事件不能覆盖新状态', () {
      final director = _director();
      expect(director.applyWork(const MascotWorkState(phase: MascotWorkPhase.working, sequence: 5)), isTrue);
      expect(director.workPhase, MascotWorkPhase.working);
      final stale = director.applyWork(const MascotWorkState(phase: MascotWorkPhase.idle, sequence: 3));
      expect(stale, isFalse, reason: 'seq 3 < 5，拒绝');
      expect(director.workPhase, MascotWorkPhase.working, reason: '状态未被旧事件覆盖');
      expect(director.sequence, 5);
    });

    test('任务状态变更传递给双方；从忙碌回到闲置时双方恢复安静姿态', () {
      // 真实行为核心：忙碌→working，回闲置→安静姿态。
      final director = MascotDirector(
        world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300)),
        planner: planMascotBehavior,
      );
      director.tick(0);
      director.applyWork(const MascotWorkState(phase: MascotWorkPhase.working, sequence: 1));
      final busy = director.tick(1000);
      expect(busy.actor(MascotActorId.a).state, MascotActorState.working);
      expect(busy.actor(MascotActorId.b).state, MascotActorState.working);

      director.applyWork(const MascotWorkState(phase: MascotWorkPhase.idle, sequence: 2));
      final idle = director.tick(2000);
      // 回到闲置后可以立刻自主活动（含走动），但绝不还挂着工作/互动姿态。
      expect(idle.actor(MascotActorId.a).state, isNot(MascotActorState.working));
      expect(idle.actor(MascotActorId.b).state, isNot(MascotActorState.working));
      expect(idle.actor(MascotActorId.a).state, isNot(MascotActorState.interacting));
      expect(idle.actor(MascotActorId.b).state, isNot(MascotActorState.interacting));
    });

    test('用户暂停：会话取消、移动清空、之后 tick 不再产生任何变化', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner);
      director.tick(0);
      planner.enqueue([
        MascotDecision(
          actor: MascotActorId.b,
          targetPosition: const Offset(360, 150),
          action: MascotActions.moveWalk,
          state: MascotActorState.moving,
        ),
      ]);
      director.tick(1000);

      director.setPaused(true);
      final paused = director.tick(1250);
      expect(paused.actor(MascotActorId.b).targetPosition, isNull);
      expect(paused.actor(MascotActorId.b).isMoving, isFalse);

      final frozen = director.tick(5000);
      expect(frozen.actor(MascotActorId.a), paused.actor(MascotActorId.a), reason: '暂停后 A 完全冻结');
      expect(frozen.actor(MascotActorId.b), paused.actor(MascotActorId.b), reason: '暂停后 B 完全冻结');
    });

    test('stopActor 就地放置并回 idle', () {
      final director = _director();
      director.tick(0);
      director.stopActor(MascotActorId.a, const Offset(50, 60));
      final snapshot = director.tick(1000);
      expect(snapshot.actor(MascotActorId.a).position, const Offset(50, 60));
      expect(snapshot.actor(MascotActorId.a).isMoving, isFalse);
    });

    test('同一份 snapshot 供两个表面消费（应用内 + 悬浮层）', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner);
      director.tick(0);
      planner.enqueue([MascotDecision(actor: MascotActorId.b, initiatePair: MascotActions.pairHug)]);
      final snapshot = director.tick(1000);

      final inApp = _RecordingAdapter();
      final overlay = _RecordingAdapter();
      inApp.render(snapshot); // 应用内适配器
      overlay.render(snapshot); // 悬浮层适配器（同一条数据）
      expect(inApp.last, overlay.last, reason: '两个表面拿到完全相同的角色状态');
      expect(inApp.last!.actor(MascotActorId.a).targetPosition, overlay.last!.actor(MascotActorId.a).targetPosition);
      expect(inApp.last!.interaction!.actionId, MascotActions.pairHug);
    });

    test('stampAction 重置冷却：点击回应后不再立刻自主行动', () {
      final director = _director();
      director.tick(0);
      director.stampAction(MascotActorId.a, 500);
      // 快速连打几帧（默认 planner 不给决策，这里只验证盖章不抛错且被记录）。
      final snapshot = director.tick(600);
      expect(snapshot.actor(MascotActorId.a).lastActionMs, 500);
    });
  });

  group('M2-1 §4.3：绝对时间移动（取代 dt 步进）', () {
    test('一次长 tick 就能走完 3 秒的路（稀疏调度可兼容）', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner);
      director.tick(0);
      planner.enqueue([
        MascotDecision(
          actor: MascotActorId.b,
          targetPosition: const Offset(380, 150),
          action: MascotActions.moveWalk,
          state: MascotActorState.moving,
        ),
      ]);
      final departed = director.tick(1000);
      final move = departed.actor(MascotActorId.b).movement;
      expect(move, isNotNull, reason: '决策后必须带 MovementSpec');
      expect(move!.departMs, 1000);
      expect(move.etaMs, greaterThan(1000));
      expect(move.from, departed.actor(MascotActorId.b).position);
      expect(move.to, const Offset(380, 150));

      // 直接跳到 ETA：必须精确到达，而不是只推进 250ms。
      final arrived = director.tick(move.etaMs);
      expect(arrived.actor(MascotActorId.b).position, const Offset(380, 150));
      expect(arrived.actor(MascotActorId.b).targetPosition, isNull);
      expect(arrived.actor(MascotActorId.b).movement, isNull);
      expect(arrived.actor(MascotActorId.b).isMoving, isFalse);
    });

    test('positionAt 端点解析：出发前=from，ETA 后=to，中途线性', () {
      const spec = MascotMovementSpec(from: Offset(0, 0), to: Offset(100, 50), departMs: 1000, etaMs: 3000);
      expect(spec.positionAt(0), const Offset(0, 0));
      expect(spec.positionAt(1000), const Offset(0, 0));
      expect(spec.positionAt(2000), const Offset(50, 25));
      expect(spec.positionAt(3000), const Offset(100, 50));
      expect(spec.positionAt(99999), const Offset(100, 50));
    });

    test('零距离移动 ETA == 出发时间，立即到达', () {
      final eta = MascotMovementSpec.etaFor(
        from: const Offset(10, 10),
        to: const Offset(10, 10),
        departMs: 500,
        speed: 40,
      );
      expect(eta, 500);
      const spec = MascotMovementSpec(from: Offset(10, 10), to: Offset(10, 10), departMs: 500, etaMs: 500);
      expect(spec.positionAt(500), const Offset(10, 10));
    });

    test('暂停前先解析落点：冻结在真实位置而不是上一帧近似值', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner);
      director.tick(0);
      planner.enqueue([
        MascotDecision(
          actor: MascotActorId.b,
          targetPosition: const Offset(380, 150),
          action: MascotActions.moveWalk,
          state: MascotActorState.moving,
        ),
      ]);
      director.tick(1000);
      // 在 1500ms 暂停：位置必须解析到中途，而不是停在 1000ms 的值。
      director.setPaused(true, nowMs: 1500);
      final a = director.actor(MascotActorId.b);
      expect(a.movement, isNull, reason: '暂停后不再移动');
      expect(a.targetPosition, isNull);
      expect(a.position.dx, greaterThan(264), reason: '必须已离开出发点');
      expect(a.position.dx, lessThan(380), reason: '还没到终点');
    });

    test('表面变更：目标落入禁区则原地停下，不瞬移', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner);
      director.tick(0);
      planner.enqueue([
        MascotDecision(
          actor: MascotActorId.b,
          targetPosition: const Offset(380, 150),
          action: MascotActions.moveWalk,
          state: MascotActorState.moving,
        ),
      ]);
      director.tick(1000);
      // 把右半区全部设为禁区（foot-point 语义）。
      director.world.applySurfaceRestrictions(
        MascotSurfaceRestrictions.footBlocked(const [Rect.fromLTRB(300, 0, 400, 300)]),
      );
      director.applySurfaceChange(1500);
      final a = director.actor(MascotActorId.b);
      expect(a.targetPosition, isNull, reason: '目标在禁区里必须放弃');
      expect(a.movement, isNull);
      expect(a.isMoving, isFalse);
      expect(a.position.dx, lessThanOrEqualTo(300), reason: '位置被拉回可走区');
    });
  });
  group('复审 P1-4：互动必须通过真实屏幕绘制框校验', () {
    MascotViewport vp(Rect physical) => MascotViewport.tryCreateFromRects(
      logicalBounds: const Rect.fromLTRB(0, 0, 400, 300),
      physicalBounds: physical,
      drawWidthPx: 56,
      drawHeightPx: 72,
    )!;

    test('真实屏幕放不下两人时拒绝互动', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner);
      director.tick(0);
      // 60×100：脚点区 4×28，两人真实框必然重叠。
      director.setViewport(vp(const Rect.fromLTRB(0, 0, 60, 100)));
      planner.enqueue([const MascotDecision(actor: MascotActorId.b, initiatePair: MascotActions.pairGreeting)]);
      final snapshot = director.tick(1000);
      expect(snapshot.interaction, isNull, reason: '逻辑间距 64 映射到屏幕只剩几 px，必须拒绝');
    });

    test('放得下时互动目标满足真实框间距', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner);
      director.tick(0);
      final viewport = vp(const Rect.fromLTRB(0, 0, 1000, 400));
      director.setViewport(viewport);
      planner.enqueue([const MascotDecision(actor: MascotActorId.b, initiatePair: MascotActions.pairGreeting)]);
      final snapshot = director.tick(1000);
      final session = snapshot.interaction;
      expect(session, isNotNull);
      expect(viewport.pairFits(session!.initiatorTarget, session.receiverTarget), isTrue, reason: '会面点必须通过真实绘制框校验');
      expect(
        viewport.actorRectAt(session.initiatorTarget).overlaps(viewport.actorRectAt(session.receiverTarget)),
        isFalse,
      );
    });
  });
  group('复审 P1-4：没有有效 Viewport 不得启动互动', () {
    test('生产默认（未绑定 viewport）拒绝互动', () {
      final planner = ScriptedPlanner();
      final director = MascotDirector(
        world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300)),
        planner: planner.asPlanner,
      );
      expect(director.allowPairWithoutViewport, isFalse, reason: '生产默认必须是关闭的');
      director.tick(0);
      planner.enqueue([const MascotDecision(actor: MascotActorId.b, initiatePair: MascotActions.pairGreeting)]);
      final snapshot = director.tick(1000);
      expect(snapshot.interaction, isNull, reason: '没有真实表面时不得用逻辑间距当碰撞证明');
    });

    test('禁区挡住会面区时拒绝互动', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner);
      director.tick(0);
      final viewport = MascotViewport.tryCreateFromRects(
        logicalBounds: const Rect.fromLTRB(0, 0, 400, 300),
        physicalBounds: const Rect.fromLTRB(0, 0, 300, 200),
        drawWidthPx: 56,
        drawHeightPx: 72,
        physicalForbidden: const [Rect.fromLTRB(100, 0, 200, 200)],
      )!;
      director.setViewport(viewport);
      planner.enqueue([const MascotDecision(actor: MascotActorId.b, initiatePair: MascotActions.pairGreeting)]);
      final snapshot = director.tick(1000);
      expect(snapshot.interaction, isNull, reason: '会面点落在禁区里必须拒绝');
    });

    test('表面尺寸变化后旧互动目标不合法必须中断', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner);
      director.tick(0);
      final wide = MascotViewport.tryCreateFromRects(
        logicalBounds: const Rect.fromLTRB(0, 0, 400, 300),
        physicalBounds: const Rect.fromLTRB(0, 0, 1000, 400),
        drawWidthPx: 56,
        drawHeightPx: 72,
      )!;
      director.setViewport(wide);
      planner.enqueue([const MascotDecision(actor: MascotActorId.b, initiatePair: MascotActions.pairGreeting)]);
      expect(director.tick(1000).interaction, isNotNull);

      final narrow = MascotViewport.tryCreateFromRects(
        logicalBounds: const Rect.fromLTRB(0, 0, 400, 300),
        physicalBounds: const Rect.fromLTRB(0, 0, 60, 100),
        drawWidthPx: 56,
        drawHeightPx: 72,
      )!;
      director.setViewport(narrow);
      director.applySurfaceChange(1200);
      expect(director.hasActiveInteraction, isFalse, reason: '新表面放不下旧目标时必须中断');
    });
  });
  group('M18 Director 层：活动会话首次几何绑定（拆分覆盖）', () {
    // M18 原语义"未绑 viewport 但已有会话 → 首次绑定不中断"在 Runtime 公共 API 下
    // 不可达（offer 在 viewport 为 null 时必须拒绝）。Director 拥有该职责的等价语义：
    // 几何初始化（interruptInteraction=false）不得错误中断活动会话，且目标须过 pairFits。
    test('测试专用路径建会话 → 首次 setViewport 不中断且 pairFits 正确', () {
      final director = _director();
      director.tick(0);
      final preparation = director.prepareOffer(
        initiatorId: MascotActorId.b,
        actionId: MascotActions.pairGreeting,
        nowMs: 0,
      );
      expect(preparation, isA<DirectorOfferPrepared>(), reason: '测试专用路径允许无 viewport 准备');
      final committed = director.commitInteractionOffer(prepared: (preparation as DirectorOfferPrepared).prepared);
      expect(committed, isA<DirectorOfferCommitted>());
      expect(director.hasActiveInteraction, isTrue);

      // 物理宽度必须足够：逻辑 pairSpacing 64 映射到物理后要 >= 2×28+2=58px，
      // 否则 pairFits 必然 false、applySurfaceChange 会按契约中断会话。
      final vp = MascotViewport.tryCreateFromRects(
        logicalBounds: const Rect.fromLTRB(0, 0, 400, 300),
        physicalBounds: const Rect.fromLTRB(0, 0, 800, 200),
        drawWidthPx: 56,
        drawHeightPx: 72,
      )!;
      director.setViewport(vp);
      director.applySurfaceChange(0, interruptInteraction: false);

      expect(director.hasActiveInteraction, isTrue, reason: '首次几何绑定不得中断活动会话');
      final session = director.snapshot(0).interaction!;
      expect(vp.pairFits(session.initiatorTarget, session.receiverTarget), isTrue);
    });
  });

  group('静态表现六相映射（v24.22 §4.1，拖拽锁期间）', () {
    MascotDirector dragLocked() {
      final director = _director();
      director.setViewport(
        MascotViewport.tryCreateFromRects(
          logicalBounds: const Rect.fromLTRB(0, 0, 400, 300),
          physicalBounds: const Rect.fromLTRB(0, 0, 400, 200),
          drawWidthPx: 56,
          drawHeightPx: 72,
        )!,
      );
      director.tick(0);
      final started = director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0);
      expect(started, isA<DirectorDragStartCommitted>());
      expect(director.dragSessionActive, isTrue);
      return director;
    }

    void expectStatic(
      MascotWorkPhase phase, {
      required MascotActorState state,
      required String actionA,
      required String actionB,
    }) {
      final director = dragLocked();
      final beforeA = director.actor(MascotActorId.a).position;
      final beforeB = director.actor(MascotActorId.b).position;
      expect(director.applyWork(MascotWorkState(phase: phase, sequence: 1), nowMs: 0), isTrue);
      final snap = director.snapshot(0);
      for (final id in MascotActorId.values) {
        final a = snap.actor(id);
        expect(a.state, state, reason: '${phase.wire} 的 ActorState');
        expect(a.currentAction, id == MascotActorId.a ? actionA : actionB, reason: '${phase.wire} 的动作');
        expect(a.targetPosition, isNull, reason: '静态同步必须清 target');
        expect(a.movement, isNull, reason: '静态同步必须清 movement');
      }
      // 关键约束：静态同步不得移动角色，也不得产生 MovementSpec。
      expect(snap.actor(MascotActorId.a).position, beforeA, reason: '静态同步不得改变 position');
      expect(snap.actor(MascotActorId.b).position, beforeB);
    }

    test('thinking → working 表现（A focusAction / B activeAction）', () {
      final d = dragLocked();
      expectStatic(
        MascotWorkPhase.thinking,
        state: MascotActorState.working,
        actionA: d.actor(MascotActorId.a).personality.focusAction,
        actionB: d.actor(MascotActorId.b).personality.activeAction,
      );
    });

    test('working → working 表现（A focusAction / B activeAction）', () {
      final d = dragLocked();
      expectStatic(
        MascotWorkPhase.working,
        state: MascotActorState.working,
        actionA: d.actor(MascotActorId.a).personality.focusAction,
        actionB: d.actor(MascotActorId.b).personality.activeAction,
      );
    });

    test('notification → reacting + workWait（双方同）', () {
      expectStatic(
        MascotWorkPhase.notification,
        state: MascotActorState.reacting,
        actionA: MascotActions.workWait,
        actionB: MascotActions.workWait,
      );
    });

    test('error → reacting + reactError（双方同）', () {
      expectStatic(
        MascotWorkPhase.error,
        state: MascotActorState.reacting,
        actionA: MascotActions.reactError,
        actionB: MascotActions.reactError,
      );
    });

    test('celebrating → reacting + reactSuccess（双方同）', () {
      expectStatic(
        MascotWorkPhase.celebrating,
        state: MascotActorState.reacting,
        actionA: MascotActions.reactSuccess,
        actionB: MascotActions.reactSuccess,
      );
    });

    test('sleeping → sleeping + idleSit（双方同）', () {
      expectStatic(
        MascotWorkPhase.sleeping,
        state: MascotActorState.sleeping,
        actionA: MascotActions.idleSit,
        actionB: MascotActions.idleSit,
      );
    });

    test('idle → 安静待机（A idleSit / B idleLookAround）', () {
      expectStatic(
        MascotWorkPhase.idle,
        state: MascotActorState.idle,
        actionA: MascotActions.idleSit,
        actionB: MascotActions.idleLookAround,
      );
    });

    test('静态同步期间不调用 Planner、不产生 MovementSpec', () {
      final planner = ScriptedPlanner();
      planner.enqueue([
        const MascotDecision(
          actor: MascotActorId.b,
          targetPosition: Offset(320, 150),
          action: MascotActions.moveWalk,
          state: MascotActorState.moving,
        ),
      ]);
      final director = _director(planner: planner.asPlanner);
      director.setViewport(
        MascotViewport.tryCreateFromRects(
          logicalBounds: const Rect.fromLTRB(0, 0, 400, 300),
          physicalBounds: const Rect.fromLTRB(0, 0, 400, 200),
          drawWidthPx: 56,
          drawHeightPx: 72,
        )!,
      );
      director.tick(0);
      expect(
        director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0),
        isA<DirectorDragStartCommitted>(),
      );
      expect(director.applyWork(const MascotWorkState(phase: MascotWorkPhase.error, sequence: 1), nowMs: 0), isTrue);
      // 拖拽锁期间 tick 直接返回，不执行 _planAndApply：脚本决策未被消费。
      director.tick(100);
      final snap = director.snapshot(100);
      expect(snap.actor(MascotActorId.b).movement, isNull, reason: '拖拽锁期间不得产生 MovementSpec');
      expect(snap.actor(MascotActorId.b).state, MascotActorState.reacting);
    });
  });

  group('PET-CHAT-UX-1：拖拽只锁被拖角色', () {
    MascotViewport vp() => MascotViewport.tryCreateFromRects(
      logicalBounds: const Rect.fromLTRB(0, 0, 400, 300),
      physicalBounds: const Rect.fromLTRB(0, 0, 400, 200),
      drawWidthPx: 56,
      drawHeightPx: 72,
    )!;

    test('commitDragStart 不再把 B 切成静态工作姿态，也不清 B 的移动', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner)..setViewport(vp());
      director.tick(0);
      planner.enqueue([
        const MascotDecision(
          actor: MascotActorId.b,
          targetPosition: Offset(320, 150),
          action: MascotActions.moveWalk,
          state: MascotActorState.moving,
        ),
      ]);
      director.tick(100);
      final bBefore = director.actor(MascotActorId.b);
      expect(bBefore.movement, isNotNull);

      expect(
        director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 150),
        isA<DirectorDragStartCommitted>(),
      );
      final bAfter = director.actor(MascotActorId.b);
      expect(bAfter.currentAction, bBefore.currentAction, reason: '动作不被 A 的拖拽重置');
      expect(bAfter.state, bBefore.state, reason: '状态不被 A 的拖拽重置');
      expect(bAfter.facing, bBefore.facing);
      expect(bAfter.targetPosition, bBefore.targetPosition);
      expect(bAfter.movement, bBefore.movement, reason: '移动计划保留');
      expect(bAfter.lastActionMs, bBefore.lastActionMs);
      // 解算到同一时刻是允许的（位置向前推进），但不得被拉回起点。
      expect(bAfter.position, bBefore.movement!.positionAt(150));
      expect(bAfter.position, isNot(bBefore.position));

      // 拖拽锁期间 B 仍在走：位置按绝对时间继续推进。
      final at300 = director.tick(300).actor(MascotActorId.b);
      expect(at300.position, bBefore.movement!.positionAt(300));
      expect(at300.movement, isNotNull);
    });

    test('dragEnd 的冷却按 actor 记：A 冷却中 B 仍能接受新计划', () {
      final planner = ScriptedPlanner();
      final director = _director(planner: planner.asPlanner)..setViewport(vp());
      director.tick(0);
      expect(
        director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0),
        isA<DirectorDragStartCommitted>(),
      );
      final foot = vp().toSurface(director.actor(MascotActorId.a).position);
      expect(
        director.dragEnd(generation: 1, logical: vp().toLogical(foot), nowMs: 0),
        MascotDragEndOutcome.landed,
        reason: '没有速度的松手就是普通落地',
      );
      expect(director.plannerRecoveryDeadlineMs, 800);

      planner.enqueue([
        const MascotDecision(
          actor: MascotActorId.a,
          targetPosition: Offset(80, 150),
          action: MascotActions.moveWalk,
          state: MascotActorState.moving,
        ),
        const MascotDecision(
          actor: MascotActorId.b,
          targetPosition: Offset(320, 150),
          action: MascotActions.moveWalk,
          state: MascotActorState.moving,
        ),
      ]);
      final aBefore = director.actor(MascotActorId.a);
      final snapshot = director.tick(100);
      expect(snapshot.actor(MascotActorId.b).movement, isNotNull, reason: 'B 不受 A 的冷却影响');
      expect(snapshot.actor(MascotActorId.b).state, MascotActorState.moving);
      expect(snapshot.actor(MascotActorId.a).movement, aBefore.movement, reason: 'A 在冷却中不接收新计划');
      expect(snapshot.actor(MascotActorId.a).targetPosition, aBefore.targetPosition);

      // 冷却过期后 A 恢复自主规划。
      planner.enqueue([
        const MascotDecision(
          actor: MascotActorId.a,
          targetPosition: Offset(80, 150),
          action: MascotActions.moveWalk,
          state: MascotActorState.moving,
        ),
      ]);
      expect(director.tick(900).actor(MascotActorId.a).movement, isNotNull);
    });
  });

  group('PET-CHAT-UX-1：拖拽路径与落点', () {
    MascotDirector dragDirector({List<Rect> forbidden = const []}) {
      final director = MascotDirector(
        world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300)),
        planner: _noPlan,
        positionA: const Offset(80, 240),
        positionB: const Offset(320, 240),
        allowPairWithoutViewport: true,
      );
      director.setViewport(
        MascotViewport.tryCreateFromRects(
          logicalBounds: const Rect.fromLTRB(0, 0, 400, 300),
          physicalBounds: const Rect.fromLTRB(0, 0, 400, 300),
          drawWidthPx: 56,
          drawHeightPx: 72,
          physicalForbidden: forbidden,
        )!,
      );
      director.tick(0);
      return director;
    }

    test('扫过禁区改为滑到接触面：不再整段拒绝（P0-2 D1）', () {
      const wall = Rect.fromLTRB(180, 60, 220, 300);
      final director = dragDirector(forbidden: const [wall]);
      expect(
        director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0),
        isA<DirectorDragStartCommitted>(),
      );
      expect(director.dragUpdate(generation: 1, logical: const Offset(130, 240)), isTrue);
      // 端点合法但扫掠盒穿过墙：旧实现整段拒绝；现在停在墙的接触面。
      expect(director.dragUpdate(generation: 1, logical: const Offset(270, 240)), isTrue, reason: '接触面之前的位移必须兑现');
      final vpUnderTest = director.viewport!;
      final bodyRight = vpUnderTest.actorRectAt(director.actor(MascotActorId.a).position).right;
      expect(bodyRight, closeTo(wall.left, 0.5), reason: '身体右缘停在墙面，不得进入禁区');

      // 松手时仍贴着墙：位置保留，不穿越。
      expect(director.dragEnd(generation: 1, logical: const Offset(270, 240), nowMs: 100), MascotDragEndOutcome.landed);
      expect(
        vpUnderTest.actorRectAt(director.actor(MascotActorId.a).position).right,
        lessThanOrEqualTo(wall.left + 0.5),
      );
    });

    test('接触另一角色时软推动对方；无空间时自己沿边滑动（P0-2 D3）', () {
      final director = dragDirector();
      expect(
        director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0),
        isA<DirectorDragStartCommitted>(),
      );
      final bStart = director.actor(MascotActorId.b).position;
      // B 站在 320：A 向右压过去，B 有空间 → 被推开，A 继续前进。
      expect(director.dragUpdate(generation: 1, logical: const Offset(300, 240)), isTrue);
      final bPushed = director.actor(MascotActorId.b).position;
      expect(bPushed.dx, greaterThan(bStart.dx), reason: 'B 必须让开');
      final vpUnderTest = director.viewport!;
      expect(
        vpUnderTest.pairFits(director.actor(MascotActorId.a).position, bPushed),
        isTrue,
        reason: '一次提交后两人必须同时合法、不允许一帧穿透',
      );

      // 再把 A 拖到最右边：B 已被逼到边，A 只能停下（横轴被占，纵轴没请求）。
      expect(director.dragUpdate(generation: 1, logical: const Offset(500, 240)), isFalse);
      expect(
        vpUnderTest.pairFits(director.actor(MascotActorId.a).position, director.actor(MascotActorId.b).position),
        isTrue,
      );
    });

    test('dragCancel 回到事务起点；松手后 A 的冷却不影响 B', () {
      final director = dragDirector();
      final start = director.actor(MascotActorId.a).position;
      expect(
        director.commitDragStart(generation: 1, actorId: MascotActorId.a, nowMs: 0),
        isA<DirectorDragStartCommitted>(),
      );
      expect(director.dragUpdate(generation: 1, logical: const Offset(110, 240)), isTrue);
      expect(director.dragCancel(generation: 1, nowMs: 50), isTrue);
      expect(director.actor(MascotActorId.a).position, start);
      expect(director.dragSessionActive, isFalse);
    });
  });
}

class _RecordingAdapter implements MascotSurfaceAdapter {
  MascotSnapshot? last;
  @override
  void render(MascotSnapshot snapshot) => last = snapshot;
}
