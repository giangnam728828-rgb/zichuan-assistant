// Identity, personality and action-ID vocabulary for the dual-companion
// mascot (MASCOT-01). Pure Dart, no Flutter imports: the same vocabulary is
// consumed by the in-app stage, the Android overlay adapter and tests.
//
// Two characters are two independent actors (角色 A 温柔安静, 角色 B 活泼
// 好奇). Personality is data, not prose: the behavior controller reads these
// numbers to decide who walks, who rests and who initiates an interaction.

/// Which of the two companions an actor state (or a command) belongs to.
enum MascotActorId {
  /// 角色 A：原 APP 图标人物，温柔、安静、细腻。
  a,

  /// 角色 B：银蓝短发原创搭档，活泼、好奇、主动。
  b;

  /// The other actor, for pair logic.
  MascotActorId get opposite => this == MascotActorId.a ? MascotActorId.b : MascotActorId.a;

  /// Stable wire name (mascot snapshot codec, future overlay channel).
  String get wire => name;

  /// Parses [wire]; unknown names throw so bad payloads surface early.
  static MascotActorId parse(String name) => MascotActorId.values.firstWhere(
    (id) => id.name == name,
    orElse: () => throw FormatException('unknown mascot actor: $name'),
  );
}

/// Behavior weights of one companion. Frequencies are per-decision weights
/// and cooldowns in milliseconds — the behavior controller turns them into
/// concrete choices, so tuning personality means editing numbers here.
class MascotPersonality {
  const MascotPersonality({
    required this.name,
    required this.idleMeanMs,
    required this.walkSpeed,
    required this.runChance,
    required this.wanderWeight,
    required this.restWeight,
    required this.observeWeight,
    required this.initiateWeight,
    required this.focusAction,
    required this.activeAction,
  });

  /// 角色 A：安静细腻。更常坐下休息、走得更慢、几乎不跑；工作时长专注
  /// 一个动作（看笔记本），偶尔回应别人而不是主动找人。
  static const gentle = MascotPersonality(
    name: 'gentle',
    idleMeanMs: 110000,
    walkSpeed: 26,
    runChance: 0.05,
    wanderWeight: 0.6,
    restWeight: 2.2,
    observeWeight: 1.2,
    initiateWeight: 0.4,
    focusAction: MascotActions.workThink,
    activeAction: MascotActions.workType,
  );

  /// 角色 B：活泼主动。更容易走动、偶尔小跑、更常观察四周、更经常
  /// 发起双人互动；工作时表现得积极。
  static const lively = MascotPersonality(
    name: 'lively',
    idleMeanMs: 70000,
    walkSpeed: 42,
    runChance: 0.30,
    wanderWeight: 1.6,
    restWeight: 0.8,
    observeWeight: 1.0,
    initiateWeight: 1.5,
    focusAction: MascotActions.workType,
    activeAction: MascotActions.workType,
  );

  final String name;

  /// Mean gap between autonomous idle actions; the controller jitters it
  /// around ±(mean/2) and scales it with the user's idle-pace preference.
  final int idleMeanMs;

  /// Walking speed in world units per second; running multiplies it.
  final double walkSpeed;

  /// Probability that a wander becomes a run instead of a walk (0..1).
  final double runChance;

  /// Relative weights for the idle-pool choice.
  final double wanderWeight;
  final double restWeight;
  final double observeWeight;
  final double initiateWeight;

  /// Work action while the app is focused-busy (A 专注, B 积极).
  final String focusAction;

  /// Work action while a tool runs / streams.
  final String activeAction;

  /// The preset for an [MascotActorId].
  static MascotPersonality forActor(MascotActorId id) =>
      id == MascotActorId.a ? MascotPersonality.gentle : MascotPersonality.lively;
}

/// Canonical action IDs (方案 §6.2). These are interface identifiers only —
/// phase MASCOT-01 ships no new art; [mascotActionToPackAnim] bridges them to
/// the placeholder pose sheets in `assets/pets/zichuan-duo/` until production
/// per-character animation arrives.
class MascotActions {
  const MascotActions._();

  static const idleBreathe = 'idle_breathe';
  static const idleBlink = 'idle_blink';
  static const idleSit = 'idle_sit';
  static const idleLookAround = 'idle_look_around';

  static const moveWalk = 'move_walk';
  static const moveRun = 'move_run';
  static const moveTurn = 'move_turn';

  static const workThink = 'work_think';
  static const workType = 'work_type';
  static const workWait = 'work_wait';

  static const reactMessage = 'react_message';
  static const reactPause = 'react_pause';
  static const reactError = 'react_error';
  static const reactSuccess = 'react_success';

  static const pairGreeting = 'pair_greeting';
  static const pairHighFive = 'pair_high_five';
  static const pairHug = 'pair_hug';

  /// Every known action ID; the registry is closed so typos surface in tests.
  static const all = <String>{
    idleBreathe, idleBlink, idleSit, idleLookAround, //
    moveWalk, moveRun, moveTurn, //
    workThink, workType, workWait, //
    reactMessage, reactPause, reactError, reactSuccess, //
    pairGreeting, pairHighFive, pairHug, //
  };

  /// Actions two actors perform together as one coordinated session.
  static const pair = <String>{pairGreeting, pairHighFive, pairHug};

  /// Intimate pair actions — the `affection` preference gates these in the
  /// random pool (a direct user gesture may still trigger them, same rule as
  /// the single-pet `pack.intimate`).
  static const intimate = <String>{pairHug};

  /// Rough performance length of each pair action, so the interaction
  /// coordinator knows when to release the actors. Placeholder values until
  /// real animation durations exist.
  static const pairDurationMs = <String, int>{pairGreeting: 4600, pairHighFive: 3000, pairHug: 4400};

  /// Category prefix of an action ID (`idle` / `move` / `work` / `react` /
  /// `pair`); unknown IDs throw so a typo cannot silently route nowhere.
  static String categoryOf(String action) {
    final cut = action.indexOf('_');
    if (cut <= 0) throw FormatException('malformed mascot action: $action');
    final category = action.substring(0, cut);
    if (!const {'idle', 'move', 'work', 'react', 'pair'}.contains(category)) {
      throw FormatException('unknown mascot action category: $action');
    }
    if (!all.contains(action)) throw FormatException('unknown mascot action: $action');
    return category;
  }

  /// Whether [action] needs both actors aligned in one session.
  static bool isPair(String action) => pair.contains(action);
}

/// Bridge from the canonical action IDs to the current zichuan-duo pose
/// sheets. Adapters consult this, behavior logic never does — swapping in
/// production per-character animation later means editing this table only.
const mascotActionToPackAnim = <String, String>{
  MascotActions.idleBreathe: 'idle',
  MascotActions.idleBlink: 'idle',
  MascotActions.idleSit: 'idle',
  MascotActions.idleLookAround: 'lounge',
  MascotActions.moveWalk: 'walk',
  MascotActions.moveRun: 'walk',
  MascotActions.moveTurn: 'idle',
  MascotActions.workThink: 'think',
  MascotActions.workType: 'work',
  MascotActions.workWait: 'ask',
  MascotActions.reactMessage: 'greet',
  MascotActions.reactPause: 'idle',
  MascotActions.reactError: 'confused',
  MascotActions.reactSuccess: 'cheer',
  MascotActions.pairGreeting: 'pair-chat',
  MascotActions.pairHighFive: 'cheer',
  MascotActions.pairHug: 'pair-hug',
};
