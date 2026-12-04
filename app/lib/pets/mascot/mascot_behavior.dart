// Behavior decision core (MASCOT-01 §4.3). This file owns WHEN each actor
// does WHAT — cooldowns, personality weights, busy-state guards, pause gate,
// dedup — and nothing about pixels. Renderers consume decisions; they never
// make them (no Random and no Timers live in widgets any more for the duo).

import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'mascot_actor.dart';
import 'mascot_ids.dart';
import 'mascot_world.dart';

/// The app's real work phase, distilled from the same signals that drive the
/// single-pet `PetMood` (A3 mapping stays the source of truth; the director
/// consumes the distilled phase through [MascotWorkState]).
enum MascotWorkPhase {
  idle,
  thinking,
  working,
  notification,
  error,
  celebrating,
  sleeping;

  String get wire => name;

  static MascotWorkPhase parse(String name) => MascotWorkPhase.values.firstWhere(
    (p) => p.name == name,
    orElse: () => throw FormatException('unknown mascot work phase: $name'),
  );

  /// True while the assistants are busy — idle-pool autonomy is suspended.
  bool get busy => this == thinking || this == working || this == notification;
}

/// Work phase + monotonic sequence. A late event with an older sequence is
/// rejected by the director, so a stale overlay push can never override a
/// newer state (方案 §9 状态同步：旧事件不能覆盖新事件).
class MascotWorkState {
  const MascotWorkState({required this.phase, required this.sequence});

  final MascotWorkPhase phase;
  final int sequence;

  bool operator >(MascotWorkState other) => sequence > other.sequence;

  @override
  bool operator ==(Object other) => other is MascotWorkState && other.phase == phase && other.sequence == sequence;

  @override
  int get hashCode => Object.hash(phase, sequence);

  @override
  String toString() => 'MascotWorkState(${phase.wire}#$sequence)';
}

/// The user-facing autonomy preferences, mirroring the single-pet
/// `PetPrefs` semantics (wander / playful / affection / idlePace). One value
/// object is shared by both surfaces — the overlay never invents its own.
class MascotAutonomyPrefs {
  const MascotAutonomyPrefs({
    this.wander = true,
    this.playful = true,
    this.affection = true,
    this.paceScale = 1.0,
    this.paused = false,
  });

  /// 允许自由走动.
  final bool wander;

  /// 允许闲置小动作与双人互动（关闭后只剩工作/睡眠表达）.
  final bool playful;

  /// 允许亲密动作（pair_hug）进随机池.
  final bool affection;

  /// Multiplier on idle gaps (低频 ×2 / 适中 ×1 / 高频 ×0.6).
  final double paceScale;

  /// 用户主动暂停：不再产生任何自主行为，也冻结正在进行的互动.
  final bool paused;

  /// Idle gap for [mean] under the user's pace, clamped to sane bounds
  /// (20 s – 300 s), matching the single-pet clamp.
  int gapFor(int meanMs) {
    final scaled = (meanMs * paceScale).round();
    return scaled.clamp(20000, 300000);
  }
}

/// One actor's next step, decided by the controller. Null fields mean "keep
/// what you have" so a tick never forces unrelated churn; [clearTarget] is
/// the explicit "stop where you are" instruction (busy work must stop a
/// walking actor, null alone cannot say that).
class MascotDecision {
  const MascotDecision({
    required this.actor,
    this.targetPosition,
    this.action,
    this.facing,
    this.state,
    this.markActionTime = false,
    this.clearTarget = false,
    this.initiatePair,
  });

  final MascotActorId actor;
  final Offset? targetPosition;
  final String? action;
  final MascotFacing? facing;
  final MascotActorState? state;

  /// Whether this decision is an autonomous action worth stamping into
  /// `lastActionMs` (drives the next cooldown).
  final bool markActionTime;

  /// Drop the current walk target and stop (work/sleep/reactions).
  final bool clearTarget;

  /// Non-null when the actor wants to start a pair interaction with the
  /// other actor using this action. The director routes it through the
  /// interaction coordinator — behavior proposes, coordination disposes.
  final String? initiatePair;
}

/// Everything a tick needs. Kept as one value object so tests can assemble
/// worlds easily and the director can stay a thin executor.
class MascotBehaviorContext {
  const MascotBehaviorContext({
    required this.world,
    required this.actors,
    required this.work,
    required this.prefs,
    required this.nowMs,
    required this.random,
  });

  /// Read-only view of the world (v24.22 §6, v24.5 P2-2): the planner can ask
  /// for geometry and proposals but has no way to mutate the runtime's world.
  final MascotWorldView world;
  final Map<MascotActorId, MascotActor> actors;
  final MascotWorkState work;
  final MascotAutonomyPrefs prefs;
  final int nowMs;
  final math.Random random;
}

/// Pure decision function: context in, decisions out. No hidden state, so
/// the same context always yields the same plan (tests pin this).
MascotBehaviorPlan planMascotBehavior(MascotBehaviorContext ctx) {
  final decisions = <MascotDecision>[];
  if (ctx.prefs.paused) return MascotBehaviorPlan(decisions: decisions, nextCheckMs: null);

  final work = ctx.work.phase;

  // Busy work: both actors express the phase with their personality's work
  // action. No idle autonomy, no wandering — 工作时不能跑去玩耍; a walking
  // actor is stopped in place (clearTarget), not left to wander through a
  // work phase.
  if (work.busy) {
    for (final id in MascotActorId.values) {
      final actor = ctx.actors[id]!;
      decisions.add(
        MascotDecision(
          actor: id,
          action: work == MascotWorkPhase.notification
              ? MascotActions.workWait
              : (id == MascotActorId.a ? actor.personality.focusAction : actor.personality.activeAction),
          state: work == MascotWorkPhase.notification ? MascotActorState.reacting : MascotActorState.working,
          clearTarget: true,
        ),
      );
    }
    return MascotBehaviorPlan(decisions: decisions, nextCheckMs: null);
  }

  // Error / celebrating are one-shot reactions both actors show together,
  // then the phase falls back to real run state outside (A3 semantics).
  if (work == MascotWorkPhase.error || work == MascotWorkPhase.celebrating) {
    for (final id in MascotActorId.values) {
      decisions.add(
        MascotDecision(
          actor: id,
          action: work == MascotWorkPhase.error ? MascotActions.reactError : MascotActions.reactSuccess,
          state: MascotActorState.reacting,
          clearTarget: true,
        ),
      );
    }
    return MascotBehaviorPlan(decisions: decisions, nextCheckMs: null);
  }

  // Sleeping: quiet, no autonomy.
  if (work == MascotWorkPhase.sleeping) {
    for (final id in MascotActorId.values) {
      decisions.add(
        MascotDecision(actor: id, action: MascotActions.idleSit, state: MascotActorState.sleeping, clearTarget: true),
      );
    }
    return MascotBehaviorPlan(decisions: decisions, nextCheckMs: null);
  }

  // Idle: autonomous choices, personality-weighted, per-actor cooldown.
  int? nextCheck;
  for (final id in MascotActorId.values) {
    final actor = ctx.actors[id]!;
    final dueAt = _nextDueFor(actor, ctx);
    if (dueAt > ctx.nowMs) {
      // 还在冷却里：把最早到期时间交给调用方排程。
      nextCheck = (nextCheck == null || dueAt < nextCheck) ? dueAt : nextCheck;
      continue;
    }
    final decision = _decideIdle(id, ctx);
    decisions.add(decision);
    final gap = ctx.prefs.gapFor(actor.personality.idleMeanMs);
    nextCheck = (nextCheck == null || ctx.nowMs + gap < nextCheck) ? ctx.nowMs + gap : nextCheck;
  }
  return MascotBehaviorPlan(decisions: decisions, nextCheckMs: nextCheck);
}

/// The output plan: decisions plus when the director should tick again.
class MascotBehaviorPlan {
  const MascotBehaviorPlan({required this.decisions, required this.nextCheckMs});

  final List<MascotDecision> decisions;

  /// Earliest ms timestamp at which another tick makes sense, or null when
  /// nothing is scheduled (paused / busy).
  final int? nextCheckMs;
}

/// The behavior seam the director consumes. Swapping in a different decision
/// core later (e.g. learning-based idle selection) means implementing this —
/// renderers, interaction coordination and state sync stay untouched.
typedef MascotPlanner = MascotBehaviorPlan Function(MascotBehaviorContext ctx);

int _nextDueFor(MascotActor actor, MascotBehaviorContext ctx) {
  final last = actor.lastActionMs;
  if (last == null) return ctx.nowMs; // never acted: due immediately
  final gap = ctx.prefs.gapFor(actor.personality.idleMeanMs);
  // Deterministic ±25% wobble derived from the last action stamp: gaps are
  // not metronomic, but tests stay reproducible (no hidden RNG state).
  final wobble = (last % 97) - 48; // -48..48
  final varied = (gap * (100 + wobble) ~/ 100).clamp(gap ~/ 2, gap * 3 ~/ 2);
  return last + varied;
}

MascotDecision _decideIdle(MascotActorId id, MascotBehaviorContext ctx) {
  final actor = ctx.actors[id]!;
  final p = actor.personality;
  final other = ctx.actors[id.opposite]!;

  // Weighted choice across the actor's idle menu. Weights come from the
  // personality; the actor's own activity preference nudges its favored
  // category (data-driven 性格, not hardcoded per-widget behavior).
  var wanderW = p.wanderWeight;
  var restW = p.restWeight;
  var observeW = p.observeWeight;
  var initiateW = p.initiateWeight;
  switch (actor.activityPreference) {
    case MascotActivityPreference.rest:
      restW *= 1.5;
    case MascotActivityPreference.wander:
      wanderW *= 1.5;
    case MascotActivityPreference.social:
      initiateW *= 1.5;
  }

  // 互动必须有可互动对象：对方也在闲置、且不在互动中，才保留发起权重。
  final otherAvailable = other.state == MascotActorState.idle || other.state == MascotActorState.working;
  if (!ctx.prefs.playful) {
    // 随机互动关闭：只剩走动（若允许）与静息。
    initiateW = 0;
    observeW *= 0.5;
  }
  if (!ctx.prefs.wander) wanderW = 0;
  if (!otherAvailable) initiateW = 0;

  final total = wanderW + restW + observeW + initiateW;
  if (total <= 0) {
    // Everything gated off: fall back to a quiet breathe.
    return MascotDecision(
      actor: id,
      action: MascotActions.idleBreathe,
      state: MascotActorState.idle,
      markActionTime: true,
    );
  }

  var roll = ctx.random.nextDouble() * total;
  String choice;
  if ((roll -= wanderW) < 0) {
    choice = 'wander';
  } else if ((roll -= restW) < 0) {
    choice = 'rest';
  } else if ((roll -= observeW) < 0) {
    choice = 'observe';
  } else {
    choice = 'initiate';
  }

  switch (choice) {
    case 'wander':
      // 偶尔小跑（B 的 runChance 更高）；目标永远由 world 提议并约束。
      final running = ctx.random.nextDouble() < p.runChance;
      final target = ctx.world.proposeTarget(ctx.random, near: actor.position);
      if (target == null) {
        // 世界没有任何可走点（极端窄面）：安全退化为安静动作，绝不返回非法目标。
        return MascotDecision(
          actor: id,
          action: id == MascotActorId.a ? MascotActions.idleSit : MascotActions.idleLookAround,
          state: MascotActorState.idle,
          markActionTime: true,
        );
      }
      return MascotDecision(
        actor: id,
        targetPosition: target,
        action: running ? MascotActions.moveRun : MascotActions.moveWalk,
        facing: MascotFacing.towards(actor.position, target),
        state: MascotActorState.moving,
        markActionTime: true,
      );
    case 'rest':
    case 'observe':
      {
        // 安静动作去重：刚做过同一个安静动作就换另一个（相同动作不能
        // 短时间无条件重复）。观察者总是面向另一位角色。
        final quiet = choice == 'rest' ? MascotActions.idleSit : MascotActions.idleLookAround;
        final action = actor.currentAction == quiet
            ? (quiet == MascotActions.idleSit ? MascotActions.idleBreathe : MascotActions.idleSit)
            : quiet;
        final facing = choice == 'observe' ? MascotFacing.towards(actor.position, other.position) : actor.facing;
        return MascotDecision(
          actor: id,
          action: action,
          state: MascotActorState.idle,
          facing: facing,
          markActionTime: true,
        );
      }
    default:
      // 发起互动：亲密动作受 affection 开关约束（随机池；点按不受限）。
      final action = _pickPairAction(ctx, actor);
      return MascotDecision(actor: id, initiatePair: action, markActionTime: true);
  }
}

String _pickPairAction(MascotBehaviorContext ctx, MascotActor actor) {
  // Placeholder pool until production pair art: greeting is common, hug is
  // rare and affection-gated. High-five sits in between.
  final affectionOk = ctx.prefs.affection;
  final roll = ctx.random.nextDouble();
  if (affectionOk && roll < 0.15) return MascotActions.pairHug;
  if (roll < 0.45) return MascotActions.pairHighFive;
  return MascotActions.pairGreeting;
}
