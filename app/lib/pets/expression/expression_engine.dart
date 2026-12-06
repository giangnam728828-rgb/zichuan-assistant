// 两位角色各自的表情状态机（PET-PREVIEW-1）。
//
// 设计约束（任务书 §3.6–3.11、§4）：
//   * 两人各有独立的当前表情、独立的临时反应、独立的恢复计时；
//     一次点击只改被点的那一位。
//   * 真实工作状态（PetStateName）是唯一来源；临时反应结束后重新按「现在」
//     的状态取表情，绝不回到触发时缓存的旧值。
//   * 闲置变化是稀疏的单次调度（每人一个 Timer，随机间隔，触发后再排下
//     一次），没有 Timer.periodic，没有常驻 Ticker，没有固定 3/5 秒循环。
//   * 双人场景一次性播放，结束后恢复两人各自的表情；只有 sleeping 的
//     双人睡姿持续到状态改变。
//   * 退出页面 / 进入后台 / 隐藏时取消全部计时器。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../mascot/mascot_ids.dart';
import '../pet_state.dart';
import 'expression_manifest.dart';

/// 可取消的计时器（单测注入假实现，不依赖真实时间）。
abstract interface class ExpressionTimer {
  void cancel();
}

typedef ExpressionTimerFactory = ExpressionTimer Function(Duration delay, void Function() callback);

class _RealTimer implements ExpressionTimer {
  _RealTimer(Duration delay, void Function() callback) : _timer = Timer(delay, callback);

  final Timer _timer;

  @override
  void cancel() => _timer.cancel();
}

ExpressionTimer _realTimer(Duration delay, void Function() callback) => _RealTimer(delay, callback);

/// 一位角色此刻的画面。
@immutable
class ActorFace {
  const ActorFace({required this.expression, this.hidden = false});

  final PetExpression expression;

  /// 双人场景占用了画面。
  final bool hidden;

  @override
  bool operator ==(Object other) =>
      other is ActorFace && other.expression.id == expression.id && other.hidden == hidden;

  @override
  int get hashCode => Object.hash(expression.id, hidden);
}

/// 正在播放的双人场景。
@immutable
class ActivePairScene {
  const ActivePairScene(this.scene, this.token);

  final PairScene scene;
  final int token;

  @override
  bool operator ==(Object other) => other is ActivePairScene && other.scene.key == scene.key && other.token == token;

  @override
  int get hashCode => Object.hash(scene.key, token);
}

class DuoExpressionController {
  DuoExpressionController({
    required this.manifest,
    math.Random? random,
    ExpressionTimerFactory? timerFactory,
  }) : _random = random ?? math.Random(),
       _timer = timerFactory ?? _realTimer {
    for (final id in ExpressionActorId.values) {
      _faces[id] = ValueNotifier<ActorFace>(
        ActorFace(expression: _defaultExpression(id)),
      );
    }
  }

  final ExpressionManifest manifest;
  final math.Random _random;
  final ExpressionTimerFactory _timer;

  final Map<ExpressionActorId, ValueNotifier<ActorFace>> _faces = {};
  final ValueNotifier<ActivePairScene?> pairScene = ValueNotifier<ActivePairScene?>(null);

  /// 每人的计时器；同一时刻每人最多一个。
  final Map<ExpressionActorId, ExpressionTimer?> _timers = {
    ExpressionActorId.a: null,
    ExpressionActorId.b: null,
  };

  /// 用户交互的代号：状态一变、或又一次点击，旧的恢复回调立刻作废。
  final Map<ExpressionActorId, int> _tokens = {ExpressionActorId.a: 0, ExpressionActorId.b: 0};

  /// 当前脸是不是用户交互的临时表情（后台 / 减动效时要收回到真实状态）。
  final Set<ExpressionActorId> _temporary = {};

  ExpressionTimer? _pairTimer;
  ExpressionTimer? _pairIdleTimer;
  PetStateName _state = PetStateName.idle;
  bool _active = true;
  bool _reduced = false;
  bool _affection = true;
  double _pace = 1;
  String? _lastPairKey;
  bool _disposed = false;

  /// 页面在屏幕上、且没有进入后台。
  bool get active => _active;

  /// 现在的工作状态（测试）。
  PetStateName get state => _state;

  ValueListenable<ActorFace> faceOf(ExpressionActorId id) => _faces[id]!;

  ActorFace face(ExpressionActorId id) => _faces[id]!.value;

  MascotPersonality personalityOf(ExpressionActorId id) =>
      MascotPersonality.forActor(id == ExpressionActorId.a ? MascotActorId.a : MascotActorId.b);

  PetExpression _defaultExpression(ExpressionActorId id) {
    final actor = manifest.actor(id);
    final list = actor.expressionsFor(PetStateName.idle);
    if (list.isNotEmpty) return actor.byId(list.first) ?? actor.expressions.first;
    return actor.expressions.first;
  }

  /// 按当前真实状态取表情（永远重新读清单，不缓存旧值）。
  PetExpression _stateExpression(ExpressionActorId id) {
    final actor = manifest.actor(id);
    final list = actor.expressionsFor(_state);
    for (final candidate in list) {
      final e = actor.byId(candidate);
      if (e != null && e.enabled) return e;
    }
    // 清单已校验过；这里只兜底到 idle，再兜底到该角色第一张。
    for (final candidate in actor.expressionsFor(PetStateName.idle)) {
      final e = actor.byId(candidate);
      if (e != null && e.enabled) return e;
    }
    return actor.expressions.first;
  }

  /// 进入页面：绑定初始状态并开始稀疏调度。
  void start(PetStateName state) {
    _state = state;
    _applyStateFaces();
    _scheduleAll();
  }

  /// 真实工作状态变化。工作开始时闲置反应被中断；临时交互也一并结束，
  /// 因为更新的工作反馈优先于正在淡出的旧反应。
  void applyState(PetStateName next) {
    if (_disposed || next == _state) return;
    _state = next;
    _cancelAllInteractionTimers();
    _applyStateFaces();
    final scene = manifest.sceneForState(next);
    if (scene != null) {
      _beginPair(scene, persistent: true);
    } else if (pairScene.value != null && pairScene.value!.scene.forState != null) {
      // 离开 sleeping：收起持续的双人睡姿。
      _endPair();
    }
    _scheduleAll();
  }

  void _applyStateFaces() {
    for (final id in ExpressionActorId.values) {
      _setFace(id, _stateExpression(id), hidden: _pairHidesActors);
    }
  }

  bool get _pairHidesActors => pairScene.value != null;

  void _setFace(ExpressionActorId id, PetExpression expression, {bool? hidden}) {
    final current = _faces[id]!.value;
    final next = ActorFace(expression: expression, hidden: hidden ?? current.hidden);
    if (next != current) _faces[id]!.value = next;
  }

  // ── 用户交互 ───────────────────────────────────────────────────────────────

  /// 单独点击一位：只改这一位，另一位保持原状态。
  void tap(ExpressionActorId id) {
    if (_disposed) return;
    // 睡着时只交给原有唤醒逻辑，不在睡姿上叠一张表情。
    if (_state == PetStateName.sleeping || _state == PetStateName.waking) return;
    // 双人场景中点击：场景自然收尾，回到独立表情后再反馈。
    if (pairScene.value != null && pairScene.value!.scene.forState == null) _endPair();
    final actor = manifest.actor(id);
    final token = (_tokens[id] ?? 0) + 1;
    _tokens[id] = token;
    _timers[id]?.cancel();
    final choices = actor.reactionsFor('tap');
    final picked = _pick(actor, choices) ?? _stateExpression(id);
    _temporary.add(id);
    _setFace(id, picked);
    final hold = id == ExpressionActorId.a ? 1800 : 2200;
    _timers[id] = _timer(Duration(milliseconds: hold), () {
      if (_disposed || token != _tokens[id]) return; // 过期回调：不许覆盖新表情
      _temporary.remove(id);
      _setFace(id, _stateExpression(id));
      _scheduleIdle(id);
    });
  }

  PetExpression? _pick(ExpressionActor actor, List<String> ids) {
    final options = <PetExpression>[
      for (final id in ids)
        if (actor.byId(id) case final e? when e.enabled) e,
    ];
    if (options.isEmpty) return null;
    return options[_random.nextInt(options.length)];
  }

  /// 立即播放一次双人场景（调试 / 测试入口；正常路径由稀疏调度触发）。
  bool playPairScene(String key) {
    if (_disposed) return false;
    for (final scene in manifest.pairScenes) {
      if (scene.key == key) {
        _beginPair(scene, persistent: scene.forState != null);
        return true;
      }
    }
    return false;
  }

  // ── 调度 ───────────────────────────────────────────────────────────────────

  void _scheduleAll() {
    for (final id in ExpressionActorId.values) {
      _scheduleIdle(id);
    }
    _schedulePairIdle();
  }

  /// 每人下一次自主变化的间隔：以性格均值为中心，0.5–1.5 倍随机；再做
  /// 「随机互动频率」缩放。空转时不排（真实状态不是 idle）。
  void _scheduleIdle(ExpressionActorId id) {
    _timers[id]?.cancel();
    _timers[id] = null;
    if (_disposed || !_active || _reduced || _state != PetStateName.idle || _pairHidesActors) return;
    final personality = personalityOf(id);
    final mean = personality.idleMeanMs * _pace;
    final ms = (mean * (0.5 + _random.nextDouble())).round().clamp(12000, 300000);
    _timers[id] = _timer(Duration(milliseconds: ms), () => _idleTick(id));
  }

  void _idleTick(ExpressionActorId id) {
    if (_disposed) return;
    if (!_active || _reduced || _state != PetStateName.idle || _pairHidesActors) {
      _timers[id] = null;
      return;
    }
    final actor = manifest.actor(id);
    final pool = <PetExpression>[
      for (final expressionId in actor.expressionsFor(PetStateName.idle))
        if (actor.byId(expressionId) case final e? when e.enabled) e,
    ];
    // 不连续换同一张；只有一张时保持不变。
    final current = face(id).expression.id;
    final choices = pool.where((e) => e.id != current).toList();
    if (choices.isNotEmpty) {
      _setFace(id, choices[_random.nextInt(choices.length)]);
    }
    _timers[id] = null;
    _scheduleIdle(id);
  }

  /// 双人交流场景：稀疏单次，45–150 秒。
  void _schedulePairIdle() {
    _pairIdleTimer?.cancel();
    _pairIdleTimer = null;
    if (_disposed || !_active || _reduced || _state != PetStateName.idle) return;
    if (manifest.idleScenes.isEmpty || pairScene.value != null) return;
    final ms = (45000 + _random.nextDouble() * 105000).round();
    _pairIdleTimer = _timer(Duration(milliseconds: ms), _pairIdleTick);
  }

  void _pairIdleTick() {
    _pairIdleTimer = null;
    if (_disposed || !_active || _reduced || _state != PetStateName.idle) return;
    if (pairScene.value != null) {
      _schedulePairIdle();
      return;
    }
    final pool = <PairScene>[
      for (final s in manifest.idleScenes)
        if ((_affection || !s.intimate) && s.key != _lastPairKey) s,
    ];
    final usable = pool.isEmpty
        ? [for (final s in manifest.idleScenes) if (_affection || !s.intimate) s]
        : pool;
    if (usable.isEmpty) return;
    final scene = usable[_random.nextInt(usable.length)];
    _lastPairKey = scene.key;
    _beginPair(scene, persistent: false);
  }

  /// 播放一次双人场景：暂时隐藏两张独立表情图，结束后恢复。
  void _beginPair(PairScene scene, {required bool persistent}) {
    _pairTimer?.cancel();
    _pairTimer = null;
    _pairIdleTimer?.cancel();
    _pairIdleTimer = null;
    final token = (pairScene.value?.token ?? 0) + 1;
    pairScene.value = ActivePairScene(scene, token);
    for (final id in ExpressionActorId.values) {
      _timers[id]?.cancel();
      _timers[id] = null;
      _setFace(id, face(id).expression, hidden: true);
    }
    if (persistent) return;
    _pairTimer = _timer(Duration(milliseconds: scene.durationMs), () {
      if (_disposed || pairScene.value?.token != token) return;
      _endPair(reschedule: true);
    });
  }

  /// 收起双人场景，恢复两位各自的当前表情。
  void _endPair({bool reschedule = false}) {
    _pairTimer?.cancel();
    _pairTimer = null;
    if (pairScene.value == null) return;
    pairScene.value = null;
    for (final id in ExpressionActorId.values) {
      _setFace(id, _stateExpression(id), hidden: false);
      _scheduleIdle(id);
    }
    if (reschedule) _schedulePairIdle();
  }

  // ── 页面 / 设置变化 ─────────────────────────────────────────────────────────

  /// 页面进入前台 / 退到后台。后台里没有任何计时器。
  void setActive(bool active) {
    if (_disposed || _active == active) return;
    _active = active;
    if (!active) {
      _settleFaces();
      _cancelAllTimers();
    } else {
      _scheduleAll();
    }
  }

  /// 回到「真实状态该有的样子」：收起一次性双人场景、撤回临时表情。
  /// 后台、减动效、页面离开时用；否则一个被打断的计时器会让画面停在
  /// 临时表情或半场双人动作上。
  void _settleFaces() {
    if (pairScene.value != null && pairScene.value!.scene.forState == null) _endPair();
    for (final id in ExpressionActorId.values) {
      if (_temporary.remove(id)) _setFace(id, _stateExpression(id), hidden: _pairHidesActors);
    }
  }

  void setReducedMotion(bool reduced) {
    if (_disposed || _reduced == reduced) return;
    _reduced = reduced;
    if (reduced) {
      _settleFaces();
      _cancelAllTimers();
    } else if (_active) {
      _scheduleAll();
    }
  }

  void setAffection(bool on) {
    _affection = on;
  }

  /// 「随机互动频率」：calm ×2, normal ×1, lively ×0.6（与旧桌宠一致）。
  void setPace(double pace) {
    if (_disposed || (_pace - pace).abs() < 0.001) return;
    _pace = pace;
    if (_active && _state == PetStateName.idle) _scheduleAll();
  }

  void _cancelAllTimers() {
    for (final id in ExpressionActorId.values) {
      _timers[id]?.cancel();
      _timers[id] = null;
    }
    _pairTimer?.cancel();
    _pairTimer = null;
    _pairIdleTimer?.cancel();
    _pairIdleTimer = null;
  }

  void _cancelAllInteractionTimers() {
    _temporary.clear();
    for (final id in ExpressionActorId.values) {
      _tokens[id] = (_tokens[id] ?? 0) + 1;
      _timers[id]?.cancel();
      _timers[id] = null;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelAllTimers();
    for (final notifier in _faces.values) {
      notifier.dispose();
    }
    pairScene.dispose();
  }
}
