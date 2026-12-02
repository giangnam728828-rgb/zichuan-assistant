// 互动协调（方案 §4.4/§9）：双方参与者与目标位置必须齐全；进入、执行、
// 结束、中断与恢复各自活动。
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_interaction.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:flutter_test/flutter_test.dart';

MascotActor _actor(MascotActorId id, Offset position, {MascotActorState state = MascotActorState.idle}) => MascotActor(
  id: id,
  personality: MascotPersonality.forActor(id),
  position: position,
  facing: MascotFacing.right,
  currentAction: MascotActions.idleBreathe,
  state: state,
  activityPreference: MascotActivityPreference.social,
);

void main() {
  test('发起成功：双方参与者、目标位置、相向朝向齐全，阶段 approaching', () {
    final coordinator = MascotInteractionCoordinator();
    final session = coordinator.begin(
      initiator: _actor(MascotActorId.b, const Offset(80, 150)),
      receiver: _actor(MascotActorId.a, const Offset(320, 150)),
      actionId: MascotActions.pairHug,
      world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300)),
      nowMs: 1000,
    );
    expect(session, isNotNull);
    expect(coordinator.active, isTrue);
    expect(session!.initiator, MascotActorId.b);
    expect(session.receiver, MascotActorId.a);
    expect(session.actionId, MascotActions.pairHug);
    expect(session.phase, MascotInteractionPhase.approaching);
    // 两个目标位置都要有，且相距 pairSpacing。
    expect((session.initiatorTarget - session.receiverTarget).distance, closeTo(MascotWorld.pairSpacing, 0.01));
    // 相向而立。
    expect(session.initiatorFacing, MascotFacing.right);
    expect(session.receiverFacing, MascotFacing.left);
  });

  test('同一个人不能和自己互动；非双人动作拒绝', () {
    final coordinator = MascotInteractionCoordinator();
    final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300));
    expect(
      coordinator.begin(
        initiator: _actor(MascotActorId.b, const Offset(80, 150)),
        receiver: _actor(MascotActorId.b, const Offset(300, 150)),
        actionId: MascotActions.pairHug,
        world: world,
        nowMs: 1000,
      ),
      isNull,
    );
    expect(
      coordinator.begin(
        initiator: _actor(MascotActorId.b, const Offset(80, 150)),
        receiver: _actor(MascotActorId.a, const Offset(300, 150)),
        actionId: MascotActions.moveWalk, // 不是 pair 动作
        world: world,
        nowMs: 1000,
      ),
      isNull,
    );
    expect(coordinator.active, isFalse);
  });

  test('对方睡觉/已在互动中时不可发起', () {
    final world = MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300));
    final sleepingReceiver = _actor(MascotActorId.a, const Offset(300, 150), state: MascotActorState.sleeping);
    expect(
      MascotInteractionCoordinator().begin(
        initiator: _actor(MascotActorId.b, const Offset(80, 150)),
        receiver: sleepingReceiver,
        actionId: MascotActions.pairGreeting,
        world: world,
        nowMs: 1000,
      ),
      isNull,
    );
    // 会话进行中不能开第二场。
    final coordinator = MascotInteractionCoordinator();
    expect(
      coordinator.begin(
        initiator: _actor(MascotActorId.b, const Offset(80, 150)),
        receiver: _actor(MascotActorId.a, const Offset(320, 150)),
        actionId: MascotActions.pairHighFive,
        world: world,
        nowMs: 1000,
      ),
      isNotNull,
    );
    expect(
      coordinator.begin(
        initiator: _actor(MascotActorId.a, const Offset(80, 150)),
        receiver: _actor(MascotActorId.b, const Offset(320, 150)),
        actionId: MascotActions.pairGreeting,
        world: world,
        nowMs: 2000,
      ),
      isNull,
      reason: '一场互动没结束，不能开新的',
    );
  });

  test('表面太小摆不下两个人时拒绝', () {
    expect(
      MascotInteractionCoordinator().begin(
        initiator: _actor(MascotActorId.b, const Offset(15, 15)),
        receiver: _actor(MascotActorId.a, const Offset(16, 15)),
        actionId: MascotActions.pairHug,
        world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 30, 30)),
        nowMs: 1000,
      ),
      isNull,
    );
  });

  test('到达流程：一方到达仍是 approaching，双方到齐进入 performing', () {
    final coordinator = MascotInteractionCoordinator();
    final session = coordinator.begin(
      initiator: _actor(MascotActorId.b, const Offset(80, 150)),
      receiver: _actor(MascotActorId.a, const Offset(320, 150)),
      actionId: MascotActions.pairHighFive,
      world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300)),
      nowMs: 1000,
    )!;
    // 只有发起者到达。
    var next = coordinator.onArrived(session.initiator, {
      session.initiator: session.initiatorTarget,
      session.receiver: const Offset(999, 999),
    }, nowMs: 2000);
    expect(next, isNull, reason: '对方没到，不能开演');
    expect(coordinator.session!.phase, MascotInteractionPhase.approaching);
    // 双方到齐 → performing，且 startedMs 重置为真正开演时刻。
    next = coordinator.onArrived(session.receiver, {
      session.initiator: session.initiatorTarget,
      session.receiver: session.receiverTarget,
    }, nowMs: 2500);
    expect(next, isNotNull);
    expect(next!.phase, MascotInteractionPhase.performing);
    expect(next.startedMs, 2500);
  });

  test('时长未满不结束；时长结束后 done 且会话清空', () {
    final coordinator = MascotInteractionCoordinator();
    final session = coordinator.begin(
      initiator: _actor(MascotActorId.b, const Offset(80, 150)),
      receiver: _actor(MascotActorId.a, const Offset(320, 150)),
      actionId: MascotActions.pairHighFive, // 3000ms
      world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300)),
      nowMs: 1000,
    )!;
    coordinator.onArrived(session.initiator, {
      session.initiator: session.initiatorTarget,
      session.receiver: session.receiverTarget,
    }, nowMs: 2000);
    expect(coordinator.session!.phase, MascotInteractionPhase.performing);
    expect(coordinator.endIfElapsed(nowMs: 4000), isNull, reason: '2000+3000=5000 才到期');
    final finished = coordinator.endIfElapsed(nowMs: 5000);
    expect(finished, isNotNull);
    expect(finished!.phase, MascotInteractionPhase.done);
    expect(coordinator.session, isNull, reason: '结束后不留会话');
    expect(coordinator.active, isFalse);
  });

  test('中断：cancelled，会话清空，之后可以重新发起', () {
    final coordinator = MascotInteractionCoordinator();
    coordinator.begin(
      initiator: _actor(MascotActorId.b, const Offset(80, 150)),
      receiver: _actor(MascotActorId.a, const Offset(320, 150)),
      actionId: MascotActions.pairHug,
      world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300)),
      nowMs: 1000,
    );
    final stopped = coordinator.interrupt();
    expect(stopped, isNotNull);
    expect(stopped!.phase, MascotInteractionPhase.cancelled);
    expect(coordinator.session, isNull);
    // 中断后双方恢复独立：可以再发起。
    expect(
      coordinator.begin(
        initiator: _actor(MascotActorId.b, const Offset(80, 150)),
        receiver: _actor(MascotActorId.a, const Offset(320, 150)),
        actionId: MascotActions.pairGreeting,
        world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300)),
        nowMs: 5000,
      ),
      isNotNull,
    );
  });

  test('演出时长表覆盖全部双人动作', () {
    for (final action in MascotActions.pair) {
      expect(MascotActions.pairDurationMs[action], isNotNull, reason: '$action 缺少时长');
      expect(MascotActions.pairDurationMs[action], greaterThan(0));
    }
  });
}
