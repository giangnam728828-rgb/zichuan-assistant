// 行为决策（方案 §5/§9）：A/B 性格差异真实生效、忙碌守卫、暂停门、
// 去重、互动开关。全部决策走纯函数 planMascotBehavior，注入固定种子
// 的 Random，结果可复现。
import 'dart:math' as math;
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:flutter_test/flutter_test.dart';

MascotActor _actor(MascotActorId id, {int? lastActionMs, String action = MascotActions.idleBreathe}) => MascotActor(
  id: id,
  personality: MascotPersonality.forActor(id),
  position: Offset(id == MascotActorId.a ? 120 : 280, 150),
  facing: MascotFacing.right,
  currentAction: action,
  state: MascotActorState.idle,
  activityPreference: id == MascotActorId.a ? MascotActivityPreference.rest : MascotActivityPreference.wander,
  lastActionMs: lastActionMs,
);

MascotBehaviorContext _ctx({
  Map<MascotActorId, MascotActor>? actors,
  MascotWorkState work = const MascotWorkState(phase: MascotWorkPhase.idle, sequence: 1),
  MascotAutonomyPrefs prefs = const MascotAutonomyPrefs(),
  required int nowMs,
  int seed = 7,
}) => MascotBehaviorContext(
  world: MascotWorldView(MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300))),
  actors: actors ?? {MascotActorId.a: _actor(MascotActorId.a), MascotActorId.b: _actor(MascotActorId.b)},
  work: work,
  prefs: prefs,
  nowMs: nowMs,
  random: math.Random(seed),
);

void main() {
  group('忙碌守卫：工作状态不能进入普通闲置行为', () {
    test('working：两人分别用各自的性格工作动作，并停下移动', () {
      final actors = {
        MascotActorId.a: _actor(MascotActorId.a),
        MascotActorId.b: _actor(MascotActorId.b, lastActionMs: null),
      };
      final plan = planMascotBehavior(
        _ctx(
          actors: actors,
          work: const MascotWorkState(phase: MascotWorkPhase.working, sequence: 2),
          nowMs: 1000,
        ),
      );
      expect(plan.decisions, hasLength(2));
      final da = plan.decisions.firstWhere((d) => d.actor == MascotActorId.a);
      final db = plan.decisions.firstWhere((d) => d.actor == MascotActorId.b);
      expect(da.action, MascotActions.workThink, reason: 'A 专注（托腮思考）');
      expect(db.action, MascotActions.workType, reason: 'B 积极（看笔记本）');
      expect(da.state, MascotActorState.working);
      expect(da.clearTarget, isTrue, reason: '走动中的角色必须被停下');
      expect(da.initiatePair, isNull, reason: '工作中不发起互动');
      expect(plan.nextCheckMs, isNull);
    });

    test('notification → work_wait；error/celebrating → 一次性反应', () {
      final notify = planMascotBehavior(
        _ctx(work: const MascotWorkState(phase: MascotWorkPhase.notification, sequence: 3), nowMs: 1000),
      );
      expect(notify.decisions.every((d) => d.action == MascotActions.workWait), isTrue);

      final error = planMascotBehavior(
        _ctx(work: const MascotWorkState(phase: MascotWorkPhase.error, sequence: 4), nowMs: 1000),
      );
      expect(error.decisions.every((d) => d.action == MascotActions.reactError), isTrue);

      final cheer = planMascotBehavior(
        _ctx(work: const MascotWorkState(phase: MascotWorkPhase.celebrating, sequence: 5), nowMs: 1000),
      );
      expect(cheer.decisions.every((d) => d.action == MascotActions.reactSuccess), isTrue);
    });

    test('sleeping → 安静坐下，不产生自主活动', () {
      final plan = planMascotBehavior(
        _ctx(work: const MascotWorkState(phase: MascotWorkPhase.sleeping, sequence: 6), nowMs: 1000),
      );
      expect(
        plan.decisions.every((d) => d.state == MascotActorState.sleeping && d.action == MascotActions.idleSit),
        isTrue,
      );
    });
  });

  group('暂停门', () {
    test('用户暂停后不再产生任何自主行为', () {
      final plan = planMascotBehavior(_ctx(prefs: const MascotAutonomyPrefs(paused: true), nowMs: 1000));
      expect(plan.decisions, isEmpty);
      expect(plan.nextCheckMs, isNull);
    });
  });

  group('闲置冷却：相同动作不能短时间无条件重复', () {
    test('刚行动过的角色不立刻再行动', () {
      final actors = {
        MascotActorId.a: _actor(MascotActorId.a, lastActionMs: 900),
        MascotActorId.b: _actor(MascotActorId.b, lastActionMs: 900),
      };
      final plan = planMascotBehavior(_ctx(actors: actors, nowMs: 1000));
      expect(plan.decisions, isEmpty, reason: '冷却期内不产生决策');
      expect(plan.nextCheckMs, isNotNull, reason: '但给出了下次该醒来的时间');
    });

    test('从未行动的角色立即可决策', () {
      final plan = planMascotBehavior(_ctx(nowMs: 1000));
      expect(plan.decisions, hasLength(2));
    });

    test('连续 500 次闲置决策没有同一安静动作连播（去重）', () {
      final random = math.Random(11);
      var now = 1000;
      var a = _actor(MascotActorId.a);
      var b = _actor(MascotActorId.b);
      var aLast = '', bLast = '';
      const quiet = {MascotActions.idleSit, MascotActions.idleLookAround, MascotActions.idleBreathe};
      for (var i = 0; i < 500; i++) {
        now += 400000; // 每轮都越过冷却
        final plan = planMascotBehavior(
          _ctx(actors: {MascotActorId.a: a, MascotActorId.b: b}, nowMs: now, seed: random.nextInt(1 << 32)),
        );
        for (final d in plan.decisions) {
          if (quiet.contains(d.action)) {
            final last = d.actor == MascotActorId.a ? aLast : bLast;
            expect(d.action, isNot(last), reason: '${d.actor.wire} 第 $i 轮安静动作连播');
          }
        }
        // 反映决策结果，让去重真正生效。
        for (final d in plan.decisions) {
          final actor = d.actor == MascotActorId.a ? a : b;
          final next = actor.copyWith(currentAction: d.action ?? actor.currentAction, lastActionMs: now);
          if (d.actor == MascotActorId.a) {
            a = next;
            aLast = d.action ?? aLast;
          } else {
            b = next;
            bLast = d.action ?? bLast;
          }
        }
      }
    });
  });

  group('性格差异真实生效', () {
    // 每轮都强制"到期"，采样 400 个闲置决策，统计各动作频次。
    (int, int, int, int) sampleCounts({required MascotActorId who, required MascotAutonomyPrefs prefs}) {
      var wander = 0, rest = 0, observe = 0, initiate = 0;
      final random = math.Random(23);
      final other = _actor(who.opposite, lastActionMs: null);
      for (var i = 0; i < 400; i++) {
        final self = _actor(who, lastActionMs: null);
        final plan = planMascotBehavior(
          _ctx(actors: {who: self, who.opposite: other}, prefs: prefs, nowMs: 1000 + i, seed: random.nextInt(1 << 32)),
        );
        for (final d in plan.decisions.where((d) => d.actor == who)) {
          switch (d.action) {
            case MascotActions.moveWalk || MascotActions.moveRun:
              wander++;
            case MascotActions.idleSit || MascotActions.idleBreathe:
              rest++;
            case MascotActions.idleLookAround:
              observe++;
          }
          if (d.initiatePair != null) initiate++;
        }
      }
      return (wander, rest, observe, initiate);
    }

    test('B 更爱走动，A 更爱静坐（wander/rest 权重差）', () {
      final (aWander, aRest, _, _) = sampleCounts(who: MascotActorId.a, prefs: const MascotAutonomyPrefs());
      final (bWander, bRest, _, _) = sampleCounts(who: MascotActorId.b, prefs: const MascotAutonomyPrefs());
      expect(bWander, greaterThan(aWander), reason: 'B(wander=1.6) 走动应多于 A(0.6)');
      expect(aRest, greaterThan(bRest), reason: 'A(rest=2.2) 静坐应多于 B(0.8)');
    });

    test('B 更常发起双人互动', () {
      final (_, _, _, aInit) = sampleCounts(who: MascotActorId.a, prefs: const MascotAutonomyPrefs());
      final (_, _, _, bInit) = sampleCounts(who: MascotActorId.b, prefs: const MascotAutonomyPrefs());
      expect(bInit, greaterThan(aInit), reason: 'B(initiate=1.5) 发起互动应多于 A(0.4)');
      expect(bInit, greaterThan(0), reason: '采样里 B 应发起过互动');
    });

    test('关闭随机互动后不再发起，只留走动与静息', () {
      final (_, _, _, init) = sampleCounts(who: MascotActorId.b, prefs: const MascotAutonomyPrefs(playful: false));
      expect(init, 0, reason: 'playful=false 时 B 不得发起任何互动');
    });

    test('关闭走动后不再设置移动目标', () {
      final (wander, _, _, _) = sampleCounts(who: MascotActorId.b, prefs: const MascotAutonomyPrefs(wander: false));
      expect(wander, 0, reason: 'wander=false 时不得产生 move_* 决策');
    });

    test('关闭亲密动作后 hug 退出随机池', () {
      final random = math.Random(31);
      final seen = <String>{};
      for (var i = 0; i < 400; i++) {
        final plan = planMascotBehavior(
          _ctx(
            actors: {MascotActorId.b: _actor(MascotActorId.b), MascotActorId.a: _actor(MascotActorId.a)},
            prefs: const MascotAutonomyPrefs(affection: false),
            nowMs: 1000 + i,
            seed: random.nextInt(1 << 32),
          ),
        );
        for (final d in plan.decisions) {
          if (d.initiatePair != null) seen.add(d.initiatePair!);
        }
      }
      expect(seen.contains(MascotActions.pairHug), isFalse, reason: 'affection=false 时不得出现 pair_hug');
    });

    test('对方睡觉时不发起互动', () {
      final random = math.Random(37);
      var initiated = 0;
      for (var i = 0; i < 200; i++) {
        final plan = planMascotBehavior(
          _ctx(
            actors: {
              MascotActorId.b: _actor(MascotActorId.b),
              MascotActorId.a: _actor(MascotActorId.a).copyWith(state: MascotActorState.sleeping),
            },
            nowMs: 1000 + i,
            seed: random.nextInt(1 << 32),
          ),
        );
        if (plan.decisions.any((d) => d.actor == MascotActorId.b && d.initiatePair != null)) initiated++;
      }
      expect(initiated, 0, reason: '睡着的 A 不可被打扰');
    });
  });

  group('闲置节奏', () {
    test('pace 缩放并钳制在 20s–300s', () {
      const prefs = MascotAutonomyPrefs(paceScale: 2.0);
      expect(prefs.gapFor(70000), 140000, reason: '低频 ×2');
      expect(const MascotAutonomyPrefs(paceScale: 0.6).gapFor(70000), 42000, reason: '高频 ×0.6');
      expect(const MascotAutonomyPrefs(paceScale: 99).gapFor(70000), 300000, reason: '上限 300s');
      expect(const MascotAutonomyPrefs(paceScale: 0.01).gapFor(70000), 20000, reason: '下限 20s');
    });
  });
}
