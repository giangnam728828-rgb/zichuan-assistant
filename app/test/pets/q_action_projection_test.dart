// QActionProjector：确定性过渡编排的单元测试。
//
// 它只读 snapshot，不改变行为；这里验证“什么状态 → 什么 Q 动作”、
// A/B 独立、一次性动作的结束、暂停不跳帧、无资源动作安全回退。
import 'dart:io';

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_snapshot.dart';
import 'package:dsh_app/pets/mascot/q_action_projection.dart';
import 'package:dsh_app/pets/mascot/q_sequence_animation.dart';
import 'package:flutter_test/flutter_test.dart';

MascotActor _actor(
  MascotActorId id, {
  MascotActorState state = MascotActorState.idle,
  String action = MascotActions.idleBreathe,
  MascotFacing facing = MascotFacing.left,
  MascotMovementSpec? movement,
}) => MascotActor(
  id: id,
  personality: MascotPersonality.forActor(id),
  position: movement?.from ?? const Offset(100, 300),
  targetPosition: movement?.to,
  facing: facing,
  currentAction: action,
  state: state,
  activityPreference: id == MascotActorId.a ? MascotActivityPreference.rest : MascotActivityPreference.wander,
  movement: movement,
);

MascotSnapshot _snap({
  MascotActor? a,
  MascotActor? b,
  int now = 0,
}) => MascotSnapshot(
  sequence: 1,
  work: const MascotWorkState(phase: MascotWorkPhase.idle, sequence: 1),
  actors: {
    MascotActorId.a: a ?? _actor(MascotActorId.a),
    MascotActorId.b: b ?? _actor(MascotActorId.b, facing: MascotFacing.right),
  },
  capturedMs: now,
);

MascotMovementSpec _move(MascotFacing facing) => MascotMovementSpec(
  from: Offset(facing == MascotFacing.left ? 200 : 100, 300),
  to: Offset(facing == MascotFacing.left ? 100 : 200, 300),
  departMs: 0,
  etaMs: 4000,
);

void main() {
  late QAnimationLibrary library;
  late QActionProjector projector;

  setUpAll(() {
    // 直接读磁盘上的正式清单：投影层的方向/时长必须和发布资源一致。
    library = QAnimationLibrary.parse(File('assets/pets/zichuan-q/manifest.json').readAsStringSync());
  });

  setUp(() {
    projector = QActionProjector(library: library);
  });

  List<QActionCommand> tick(MascotSnapshot s, int now) => projector.update(s, now);

  test('idle maps to the base idle_breathe loop for both actors', () {
    final out = tick(_snap(), 0);
    expect(out.length, 2);
    expect(out.every((c) => c.action == 'idle_breathe' && c.loop), isTrue);
    expect(out.map((c) => c.actor).toSet(), MascotActorId.values.toSet());
  });

  test('idle variants without Q art fall back to the base idle, with the source recorded', () {
    final out = tick(_snap(a: _actor(MascotActorId.a, action: MascotActions.idleSit)), 0);
    final a = out.firstWhere((c) => c.actor == MascotActorId.a);
    expect(a.action, 'idle_breathe');
    expect(a.fallbackFrom, MascotActions.idleSit);
  });

  test('work/error actions are NOT disguised as tap or wave', () {
    for (final action in [MascotActions.workThink, MascotActions.workType, MascotActions.reactError]) {
      final p = QActionProjector(library: library);
      final out = p.update(_snap(a: _actor(MascotActorId.a, action: action)), 0);
      final a = out.firstWhere((c) => c.actor == MascotActorId.a);
      expect(a.action, 'idle_breathe', reason: action);
      expect(a.fallbackFrom, action);
      expect(out.any((c) => c.action == 'tap' || c.action == 'wave'), isFalse);
    }
  });

  test('moving without a previous heading plays turn → start_walk → walk', () {
    final facing = MascotFacing.left;
    final moving = _snap(
      a: _actor(
        MascotActorId.a,
        state: MascotActorState.moving,
        action: MascotActions.moveWalk,
        facing: facing,
        movement: _move(facing),
      ),
    );

    var out = tick(moving, 0);
    var a = out.firstWhere((c) => c.actor == MascotActorId.a);
    expect(a.action, 'turn');
    expect(a.reason, QActionReason.turn);
    expect(a.facing, facing);

    // turn is 720 ms for both actors; start_walk follows.
    out = tick(moving, 720);
    a = out.firstWhere((c) => c.actor == MascotActorId.a);
    expect(a.action, 'start_walk');
    expect(a.reason, QActionReason.startWalk);
    expect(a.loop, isFalse);

    // start_walk is 440 ms.
    out = tick(moving, 1160);
    a = out.firstWhere((c) => c.actor == MascotActorId.a);
    expect(a.action, 'walk');
    expect(a.loop, isTrue);
    expect(out.where((c) => c.actor == MascotActorId.a).length, 1);
  });

  test('the same heading again skips turn and goes straight to start_walk', () {
    final facing = MascotFacing.right;
    final moving = _snap(
      a: _actor(
        MascotActorId.a,
        state: MascotActorState.moving,
        action: MascotActions.moveWalk,
        facing: facing,
        movement: _move(facing),
      ),
    );
    // First heading: turn, because no previous move heading exists.
    expect(tick(moving, 0).firstWhere((c) => c.actor == MascotActorId.a).action, 'turn');
    // Finish the turn and the start_walk, then stop and return to idle.
    tick(moving, 720);
    tick(moving, 1160);
    tick(_snap(a: _actor(MascotActorId.a, facing: facing)), 1200);
    tick(_snap(a: _actor(MascotActorId.a, facing: facing)), 1640);

    // Same heading again: start_walk directly, no turn.
    final out = tick(moving, 2000);
    final a = out.firstWhere((c) => c.actor == MascotActorId.a);
    expect(a.action, 'start_walk');
    expect(out.where((c) => c.action == 'turn'), isEmpty);
  });

  test('stop_walk follows walking and then returns to idle', () {
    final facing = MascotFacing.left;
    final moving = _snap(
      a: _actor(
        MascotActorId.a,
        state: MascotActorState.moving,
        action: MascotActions.moveWalk,
        facing: facing,
        movement: _move(facing),
      ),
    );
    var out = tick(moving, 0); // turn
    expect(out.firstWhere((c) => c.actor == MascotActorId.a).action, 'turn');
    out = tick(moving, 720); // start_walk
    expect(out.firstWhere((c) => c.actor == MascotActorId.a).action, 'start_walk');
    out = tick(moving, 1160); // walk
    expect(out.firstWhere((c) => c.actor == MascotActorId.a).action, 'walk');

    out = tick(_snap(a: _actor(MascotActorId.a, facing: facing)), 1200);
    final stop = out.firstWhere((c) => c.actor == MascotActorId.a);
    expect(stop.action, 'stop_walk');
    expect(stop.facing, facing);
    expect(stop.loop, isFalse);

    out = tick(_snap(a: _actor(MascotActorId.a, facing: facing)), 1640);
    final idle = out.firstWhere((c) => c.actor == MascotActorId.a);
    expect(idle.action, 'idle_breathe');
    expect(idle.reason, QActionReason.baseIdle);
  });

  test('a real tap plays tap once and then the base pose; moving taps are ignored', () {
    projector.cueTap(MascotActorId.a);
    var out = tick(_snap(), 0);
    var a = out.firstWhere((c) => c.actor == MascotActorId.a);
    expect(a.action, 'tap');
    expect(a.loop, isFalse);

    out = tick(_snap(), 390);
    a = out.firstWhere((c) => c.actor == MascotActorId.a);
    expect(a.action, 'idle_breathe');

    // Moving: a tap must not interrupt the walk cycle.
    final facing = MascotFacing.left;
    final p = QActionProjector(library: library);
    final moving = _snap(
      a: _actor(
        MascotActorId.a,
        state: MascotActorState.moving,
        action: MascotActions.moveWalk,
        facing: facing,
        movement: _move(facing),
      ),
    );
    p.update(moving, 0);
    p.update(moving, 2000);
    p.cueTap(MascotActorId.a);
    final outMoving = p.update(moving, 2010);
    expect(outMoving.any((c) => c.action == 'tap'), isFalse);
    expect(outMoving.any((c) => c.action == 'walk'), isFalse, reason: 'same walk key is de-duplicated');
  });

  test('long press plays touch, separately from tap', () {
    projector.cueTouch(MascotActorId.b);
    final out = tick(_snap(), 0);
    final b = out.firstWhere((c) => c.actor == MascotActorId.b);
    expect(b.action, 'touch');
    expect(b.reason, QActionReason.touch);
    expect(out.any((c) => c.action == 'tap'), isFalse);
  });

  test('drag start lifts, drag end lands, drag cancel recovers without a landing pose', () {
    projector.cueDragStart(MascotActorId.a);
    var out = tick(_snap(), 0);
    var a = out.firstWhere((c) => c.actor == MascotActorId.a);
    expect(a.action, 'drag_lift', reason: 'lift starts');
    expect(out.any((c) => c.action == 'drag_land'), isFalse);

    // Mid-drag: nothing else may take over the stage.
    out = tick(_snap(), 200);
    expect(out.where((c) => c.actor == MascotActorId.a), isEmpty);

    projector.cueDragEnd(MascotActorId.a);
    out = tick(_snap(), 600);
    a = out.firstWhere((c) => c.actor == MascotActorId.a);
    expect(a.action, 'drag_land');

    out = tick(_snap(), 1050);
    a = out.firstWhere((c) => c.actor == MascotActorId.a);
    expect(a.action, 'idle_breathe');

    // Cancel path: lift then cancel, never a drag_land.
    final p = QActionProjector(library: library);
    p.cueDragStart(MascotActorId.a);
    p.update(_snap(), 0);
    p.cueDragCancel(MascotActorId.a);
    final cancelled = p.update(_snap(), 100);
    expect(cancelled.any((c) => c.action == 'drag_land'), isFalse);
    expect(cancelled.firstWhere((c) => c.actor == MascotActorId.a).action, 'idle_breathe');
  });

  test('P0-2 D4：甩动期间保持 drag_lift，惯性结束后只落地一次', () {
    // 甩动 = 松手后 runtime 还在带惯性滑行。落地动作必须等惯性结束，
    // 否则角色会在半空中播 drag_land。
    projector.cueDragStart(MascotActorId.a);
    var out = tick(_snap(), 0);
    expect(out.firstWhere((c) => c.actor == MascotActorId.a).action, 'drag_lift');

    // 松手：进入 fling 生命周期，此时不得出现 drag_land。
    projector.cueFlingStart(MascotActorId.a);
    out = tick(_snap(), 100);
    expect(out.where((c) => c.actor == MascotActorId.a), isEmpty, reason: 'fling 期间沿用 drag_lift 的保持帧');
    expect(out.any((c) => c.action == 'drag_land'), isFalse, reason: '松手瞬间不得提前落地');

    // 惯性还在继续（runtime 仍有 movement）：仍然不落地。
    final coasting = _snap(
      a: _actor(
        MascotActorId.a,
        state: MascotActorState.moving,
        action: MascotActions.moveWalk,
        facing: MascotFacing.right,
        movement: _move(MascotFacing.right),
      ),
      now: 200,
    );
    out = tick(coasting, 200);
    expect(out.any((c) => c.action == 'drag_land'), isFalse, reason: '惯性未结束不落地');

    // 惯性结束：恰好一次 drag_land。
    projector.cueFlingEnd(MascotActorId.a);
    out = tick(_snap(), 400);
    expect(out.where((c) => c.actor == MascotActorId.a && c.action == 'drag_land'), hasLength(1));

    // 重复的 flingEnd / dragEnd 不得再播第二次落地。
    projector.cueFlingEnd(MascotActorId.a);
    projector.cueDragEnd(MascotActorId.a);
    out = tick(_snap(), 460);
    expect(out.any((c) => c.action == 'drag_land'), isFalse, reason: '一次甩动只能落地一次');
  });

  test('P0-2 D4：甩动中取消不播落地，直接回到基础姿态', () {
    projector.cueDragStart(MascotActorId.a);
    tick(_snap(), 0);
    projector.cueFlingStart(MascotActorId.a);
    tick(_snap(), 100);
    projector.cueDragCancel(MascotActorId.a);
    final out = tick(_snap(), 200);
    expect(out.any((c) => c.action == 'drag_land'), isFalse);
    expect(out.firstWhere((c) => c.actor == MascotActorId.a).action, 'idle_breathe');
  });

  test('A walking does not stop B idle playback (independent tracks)', () {
    final facing = MascotFacing.right;
    final s = _snap(
      a: _actor(
        MascotActorId.a,
        state: MascotActorState.moving,
        action: MascotActions.moveWalk,
        facing: facing,
        movement: _move(facing),
      ),
      b: _actor(MascotActorId.b, facing: MascotFacing.left),
    );
    final out = tick(s, 0);
    expect(out.firstWhere((c) => c.actor == MascotActorId.a).action, 'turn');
    expect(out.firstWhere((c) => c.actor == MascotActorId.b).action, 'idle_breathe');

    tick(s, 720); // start_walk
    final later = tick(s, 1160);
    expect(later.firstWhere((c) => c.actor == MascotActorId.a).action, 'walk');
    // B stays on the same base command and is de-duplicated.
    expect(later.where((c) => c.actor == MascotActorId.b), isEmpty);
  });

  test('pause/resume shifts phase deadlines instead of jumping to the next phase', () {
    final facing = MascotFacing.left;
    final moving = _snap(
      a: _actor(
        MascotActorId.a,
        state: MascotActorState.moving,
        action: MascotActions.moveWalk,
        facing: facing,
        movement: _move(facing),
      ),
    );
    tick(moving, 0); // turn until 720
    projector.pause(100);
    projector.resume(5000); // +4900
    final out = tick(moving, 1000);
    // Without the shift this would already be start_walk; with it the turn is
    // still running (deadline is 5620).
    expect(out.any((c) => c.actor == MascotActorId.a), isFalse);
    final out2 = tick(moving, 5620);
    expect(out2.firstWhere((c) => c.actor == MascotActorId.a).action, 'start_walk');
  });

  test('the base idle command is de-duplicated across ticks', () {
    expect(tick(_snap(), 0), isNotEmpty);
    expect(tick(_snap(), 16), isEmpty, reason: 'no visual change means no new command');
  });
}
