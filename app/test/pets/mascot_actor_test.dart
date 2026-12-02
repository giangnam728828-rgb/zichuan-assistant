// Actor 独立性（方案 §9）：两个 Actor 各自修改位置/动作/朝向互不污染。
import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:flutter_test/flutter_test.dart';

MascotActor _actor(MascotActorId id) => MascotActor(
  id: id,
  personality: MascotPersonality.forActor(id),
  position: const Offset(100, 200),
  facing: MascotFacing.right,
  currentAction: MascotActions.idleBreathe,
  state: MascotActorState.idle,
  activityPreference: id == MascotActorId.a ? MascotActivityPreference.rest : MascotActivityPreference.wander,
);

void main() {
  group('两个 Actor 各自独立', () {
    test('修改 A 的位置不动 B', () {
      final a = _actor(MascotActorId.a);
      final b = _actor(MascotActorId.b);
      final moved = a.copyWith(position: const Offset(55, 66));
      expect(moved.position, const Offset(55, 66));
      expect(b.position, const Offset(100, 200), reason: 'B 的位置必须保持原值');
    });

    test('修改 A 的动作与朝向不动 B', () {
      final a = _actor(MascotActorId.a);
      final b = _actor(MascotActorId.b);
      final changed = a.copyWith(currentAction: MascotActions.moveWalk, facing: MascotFacing.left);
      expect(changed.currentAction, MascotActions.moveWalk);
      expect(changed.facing, MascotFacing.left);
      expect(b.currentAction, MascotActions.idleBreathe, reason: 'B 的动作保持原值');
      expect(b.facing, MascotFacing.right, reason: 'B 的朝向保持原值');
    });

    test('修改 B 的状态不动 A', () {
      final a = _actor(MascotActorId.a);
      final b = _actor(MascotActorId.b);
      final working = b.copyWith(state: MascotActorState.working, currentAction: MascotActions.workType);
      expect(working.state, MascotActorState.working);
      expect(a.state, MascotActorState.idle, reason: 'A 不被 B 的工作状态污染');
    });

    test('性格固定在出生：A 温柔、B 活泼，copyWith 不换性格', () {
      final a = _actor(MascotActorId.a);
      final b = _actor(MascotActorId.b);
      expect(a.personality, MascotPersonality.gentle);
      expect(b.personality, MascotPersonality.lively);
      // A 走到屏幕另一头还是 gentle；没有"换个位置换个人"这回事。
      expect(a.copyWith(position: const Offset(999, 1)).personality, MascotPersonality.gentle);
      expect(a.personality.walkSpeed, lessThan(b.personality.walkSpeed), reason: 'A 走得更慢');
      expect(a.personality.runChance, lessThan(b.personality.runChance), reason: 'B 更容易小跑');
      expect(a.personality.restWeight, greaterThan(b.personality.restWeight), reason: 'A 更喜欢坐下');
      expect(b.personality.initiateWeight, greaterThan(a.personality.initiateWeight), reason: 'B 更常发起互动');
    });

    test('isMoving / isInteracting 只反映自己的状态', () {
      final a = _actor(MascotActorId.a);
      final movingA = a.copyWith(state: MascotActorState.moving, currentAction: MascotActions.moveWalk);
      expect(movingA.isMoving, isTrue);
      expect(a.isMoving, isFalse);
      expect(a.isInteracting, isFalse);
      final huggingB = _actor(MascotActorId.b)
          .copyWith(state: MascotActorState.interacting, currentAction: MascotActions.pairHug);
      expect(huggingB.isInteracting, isTrue);
      expect(movingA.isInteracting, isFalse);
    });

    test('速度：跑步动作 1.8 倍，A 的任何状态都不比 B 快', () {
      final a = _actor(MascotActorId.a);
      final b = _actor(MascotActorId.b);
      expect(a.speed, a.personality.walkSpeed);
      final runningB = b.copyWith(currentAction: MascotActions.moveRun);
      expect(runningB.speed, closeTo(b.personality.walkSpeed * 1.8, 1e-9));
      final runningA = a.copyWith(currentAction: MascotActions.moveRun);
      expect(runningA.speed, lessThan(runningB.speed));
    });
  });

  group('朝向与解析', () {
    test('towards 按屏幕坐标取向，flipped 取反', () {
      final from = const Offset(10, 10);
      expect(MascotFacing.towards(from, const Offset(50, 12)), MascotFacing.right);
      expect(MascotFacing.towards(from, const Offset(-3, 12)), MascotFacing.left);
      expect(MascotFacing.towards(from, const Offset(10, 99)), MascotFacing.right, reason: '同 x 默认向右');
      expect(MascotFacing.left.flipped, MascotFacing.right);
    });

    test('wire 往返与未知值拒绝', () {
      expect(MascotActorId.a.wire, 'a');
      expect(MascotActorId.parse('b'), MascotActorId.b);
      expect(() => MascotActorId.parse('c'), throwsFormatException);
      expect(MascotFacing.parse('left'), MascotFacing.left);
      expect(() => MascotFacing.parse('up'), throwsFormatException);
      expect(MascotActorState.parse('interacting'), MascotActorState.interacting);
      expect(() => MascotActorState.parse('flying'), throwsFormatException);
      expect(MascotActivityPreference.parse('social'), MascotActivityPreference.social);
      expect(() => MascotActivityPreference.parse('sleep'), throwsFormatException);
    });

    test('相等性与 copyWith 语义', () {
      final a = _actor(MascotActorId.a);
      expect(a, _actor(MascotActorId.a));
      expect(a.copyWith(), a, reason: '空 copyWith 原样返回');
      expect(a.copyWith(lastActionMs: 5), isNot(a));
      // targetPosition 只能用哨兵区分"不动"与"清空"。
      final withTarget = a.copyWith(targetPosition: const Offset(1, 2));
      expect(withTarget.targetPosition, const Offset(1, 2));
      final cleared = withTarget.copyWith(targetPosition: null);
      expect(cleared.targetPosition, isNull);
    });
  });
}
