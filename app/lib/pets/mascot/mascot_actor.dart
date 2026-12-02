// One companion actor (MASCOT-01 §4.1). A and B each own their own state —
// position, target, facing, action, mood — and never share a motion object:
// mutating one actor can never touch the other (enforced by immutability and
// the mascot_actor_test independence cases).

import 'dart:ui' show Offset;

import 'mascot_ids.dart';

/// Which way an actor looks. Screen space: right is +x.
enum MascotFacing {
  left,
  right;

  MascotFacing get flipped => this == MascotFacing.left ? MascotFacing.right : MascotFacing.left;

  /// The facing that looks from [from] towards [to].
  static MascotFacing towards(Offset from, Offset to) => to.dx >= from.dx ? MascotFacing.right : MascotFacing.left;

  String get wire => name;

  static MascotFacing parse(String name) => MascotFacing.values.firstWhere(
    (f) => f.name == name,
    orElse: () => throw FormatException('unknown mascot facing: $name'),
  );
}

/// What an actor is doing right now (independent of the work phase of the
/// app — working actors keep their own state so one can pause while the
/// other keeps moving, which the independence tests pin down).
enum MascotActorState {
  idle,
  moving,
  working,
  interacting,
  sleeping,
  reacting;

  String get wire => name;

  static MascotActorState parse(String name) => MascotActorState.values.firstWhere(
    (s) => s.name == name,
    orElse: () => throw FormatException('unknown mascot actor state: $name'),
  );
}

/// What an actor likes to do when idle — feeds the idle-pool weighting
/// alongside the personality numbers.
enum MascotActivityPreference {
  /// Prefers sitting down and quietly watching (角色 A).
  rest,

  /// Prefers wandering around and looking at things (角色 B).
  wander,

  /// Prefers social idle actions with the other actor.
  social;

  String get wire => name;

  static MascotActivityPreference parse(String name) => MascotActivityPreference.values.firstWhere(
    (p) => p.name == name,
    orElse: () => throw FormatException('unknown mascot activity preference: $name'),
  );
}

/// Immutable state of one companion. All mutation goes through copyWith on
/// the director, so a stale snapshot can never be mutated in place.
class MascotActor {
  const MascotActor({
    required this.id,
    required this.personality,
    required this.position,
    this.targetPosition,
    required this.facing,
    required this.currentAction,
    required this.state,
    required this.activityPreference,
    this.lastActionMs,
  });

  /// The actor's identity and personality are fixed at birth: A stays gentle,
  /// B stays lively, forever.
  final MascotActorId id;
  final MascotPersonality personality;

  /// Current position in world units (logical pixels of the active surface).
  final Offset position;

  /// Where the actor is walking to, or null when standing still.
  final Offset? targetPosition;

  final MascotFacing facing;
  final String currentAction;
  final MascotActorState state;
  final MascotActivityPreference activityPreference;

  /// Wall-clock (ms) of the last autonomous action, for cooldown bookkeeping.
  final int? lastActionMs;

  bool get isMoving => state == MascotActorState.moving;
  bool get isInteracting => state == MascotActorState.interacting;

  /// The actor's effective movement speed: running actions go faster.
  double get speed => personality.walkSpeed * (currentAction == MascotActions.moveRun ? 1.8 : 1.0);

  MascotActor copyWith({
    Offset? position,
    Object? targetPosition = _unset,
    MascotFacing? facing,
    String? currentAction,
    MascotActorState? state,
    int? lastActionMs,
  }) => MascotActor(
    id: id,
    personality: personality,
    position: position ?? this.position,
    targetPosition: identical(targetPosition, _unset) ? this.targetPosition : targetPosition as Offset?,
    facing: facing ?? this.facing,
    currentAction: currentAction ?? this.currentAction,
    state: state ?? this.state,
    activityPreference: activityPreference,
    lastActionMs: lastActionMs ?? this.lastActionMs,
  );

  /// The other actor's personality preset never bleeds in: a copy keeps
  /// [id]-matched personality and preference (pinned by the identity tests).
  static const _unset = Object();

  @override
  bool operator ==(Object other) =>
      other is MascotActor &&
      other.id == id &&
      other.personality == personality &&
      other.position == position &&
      other.targetPosition == targetPosition &&
      other.facing == facing &&
      other.currentAction == currentAction &&
      other.state == state &&
      other.activityPreference == activityPreference &&
      other.lastActionMs == lastActionMs;

  @override
  int get hashCode => Object.hash(
    id,
    personality,
    position,
    targetPosition,
    facing,
    currentAction,
    state,
    activityPreference,
    lastActionMs,
  );

  @override
  String toString() =>
      'MascotActor($wire ${personality.name} ${state.wire}/${currentAction} '
      '${position.dx.toStringAsFixed(1)},${position.dy.toStringAsFixed(1)} → ${targetPosition != null ? 'moving' : 'still'} '
      '${facing.wire})';

  /// Wire name of the actor id, shorthand for the codec and logs.
  String get wire => id.wire;
}
