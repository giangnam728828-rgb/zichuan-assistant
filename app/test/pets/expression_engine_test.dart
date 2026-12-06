import 'dart:math' as math;

import 'package:dsh_app/pets/expression/expression_engine.dart';
import 'package:dsh_app/pets/expression/expression_manifest.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'expression_fixture.dart';

/// 可手动触发的假计时器：不依赖真实时间，能断言「到点后不再重复」。
class _FakeTimer implements ExpressionTimer {
  _FakeTimer(this.delay, this.callback);

  final Duration delay;
  final void Function() callback;
  bool cancelled = false;
  bool fired = false;

  void fire() {
    if (cancelled || fired) return;
    fired = true;
    callback();
  }

  @override
  void cancel() => cancelled = true;
}

class _Scheduler {
  final List<_FakeTimer> all = [];

  ExpressionTimer call(Duration delay, void Function() callback) {
    final timer = _FakeTimer(delay, callback);
    all.add(timer);
    return timer;
  }

  List<_FakeTimer> get pending => [for (final t in all) if (!t.cancelled && !t.fired) t];

  _FakeTimer get shortest => (pending..sort((a, b) => a.delay.compareTo(b.delay))).first;

  void fireNext() {
    final list = pending..sort((a, b) => a.delay.compareTo(b.delay));
    if (list.isNotEmpty) list.first.fire();
  }

  void fireAll() {
    for (final t in List.of(all)) {
      if (!t.cancelled && !t.fired) t.fire();
    }
  }
}

class _Zero implements math.Random {
  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0;

  @override
  int nextInt(int max) => 0;
}

DuoExpressionController _controller({
  _Scheduler? scheduler,
  ExpressionManifest? manifest,
  math.Random? random,
}) => DuoExpressionController(
  manifest: manifest ?? testManifest(),
  random: random ?? _Zero(),
  timerFactory: (scheduler ?? _Scheduler()).call,
);

void main() {
  test('初始：两人各用 idle 的第一张，互不相同', () {
    final c = _controller();
    expect(c.face(ExpressionActorId.a).expression.id, 'neutral_01');
    expect(c.face(ExpressionActorId.b).expression.id, 'neutral_01');
    c.dispose();
  });

  test('工作状态：A、B 各自映射，不是同一张图', () {
    final c = _controller();
    c.start(PetStateName.idle);
    c.applyState(PetStateName.thinking);
    expect(c.face(ExpressionActorId.a).expression.id, 'thinking_01');
    expect(c.face(ExpressionActorId.b).expression.id, 'curious_01');
    c.applyState(PetStateName.error);
    expect(c.face(ExpressionActorId.a).expression.id, 'worried_01');
    expect(c.face(ExpressionActorId.b).expression.id, 'worried_01');
    c.dispose();
  });

  test('点击 A 只改 A；到点后按现在的状态恢复', () {
    final s = _Scheduler();
    final c = _controller(scheduler: s);
    c.start(PetStateName.idle);
    final bBefore = c.face(ExpressionActorId.b).expression.id;
    c.tap(ExpressionActorId.a);
    expect(c.face(ExpressionActorId.a).expression.id, 'happy_01');
    expect(c.face(ExpressionActorId.b).expression.id, bBefore, reason: 'B 不该被点 A 带着变');
    s.fireNext();
    expect(c.face(ExpressionActorId.a).expression.id, 'neutral_01');
    c.dispose();
  });

  test('临时表情遇到新工作状态：立刻切到新状态，旧计时器不能再覆盖', () {
    final s = _Scheduler();
    final c = _controller(scheduler: s);
    c.start(PetStateName.idle);
    c.tap(ExpressionActorId.a);
    final stale = s.shortest; // A 的临时表情计时器（1.8s）
    final staleCallback = stale.callback;
    c.applyState(PetStateName.working);
    expect(c.face(ExpressionActorId.a).expression.id, 'thinking_01');
    // 模拟竞态：旧计时器的回调在新状态之后才被调用，也不许把画面拉回 happy。
    staleCallback();
    expect(c.face(ExpressionActorId.a).expression.id, 'thinking_01');
    c.dispose();
  });

  test('闲置变化是稀疏单次：一次只动一位，触发后再排下一次，不是周期循环', () {
    final s = _Scheduler();
    final pairless = testManifest({
      ...expressionJson(),
      'pairScenes': [
        {'key': 'sleep', 'anim': 'sleep', 'durationMs': 100, 'idle': false, 'intimate': false, 'forState': 'sleeping'},
      ],
    });
    final c = _controller(scheduler: s, manifest: pairless);
    c.start(PetStateName.idle);
    expect(s.pending.length, 2, reason: '每人一个计时器，各自独立');
    final a0 = c.face(ExpressionActorId.a).expression.id;
    final b0 = c.face(ExpressionActorId.b).expression.id;
    s.fireNext();
    final a1 = c.face(ExpressionActorId.a).expression.id;
    final b1 = c.face(ExpressionActorId.b).expression.id;
    expect((a0 != a1) ^ (b0 != b1), isTrue, reason: '一次只动一位，不能同时换');
    expect(s.pending.length, 2, reason: '触发后只排下一次单次计时，没有 periodic');
    c.dispose();
  });

  test('非 idle 状态不排任何计时器；回到 idle 才恢复', () {
    final s = _Scheduler();
    final c = _controller(scheduler: s);
    c.start(PetStateName.idle);
    expect(s.pending, isNotEmpty);
    c.applyState(PetStateName.working);
    expect(s.pending, isEmpty);
    c.applyState(PetStateName.idle);
    expect(s.pending.length, 3, reason: '两人 + 一个双人场景');
    c.dispose();
  });

  test('双人场景：一次性播放，结束恢复两人各自表情', () {
    final s = _Scheduler();
    final c = _controller(scheduler: s);
    c.start(PetStateName.idle);
    expect(c.playPairScene('chat'), isTrue);
    expect(c.pairScene.value?.scene.key, 'chat');
    expect(c.face(ExpressionActorId.a).hidden, isTrue);
    expect(c.face(ExpressionActorId.b).hidden, isTrue);
    s.fireAll();
    expect(c.pairScene.value, isNull);
    expect(c.face(ExpressionActorId.a).hidden, isFalse);
    expect(c.face(ExpressionActorId.b).hidden, isFalse);
    c.dispose();
  });

  test('sleeping 用双人睡姿并持续到状态改变', () {
    final s = _Scheduler();
    final c = _controller(scheduler: s);
    c.start(PetStateName.idle);
    c.applyState(PetStateName.sleeping);
    expect(c.pairScene.value?.scene.key, 'sleep');
    expect(s.pending, isEmpty, reason: '睡姿不需要计时器');
    c.tap(ExpressionActorId.a);
    expect(c.face(ExpressionActorId.a).hidden, isTrue, reason: '睡着时点击不在睡姿上叠表情');
    c.applyState(PetStateName.waking);
    expect(c.pairScene.value, isNull);
    c.dispose();
  });

  test('后台 / 关闭时没有计时器；dispose 全部取消', () {
    final s = _Scheduler();
    final c = _controller(scheduler: s);
    c.start(PetStateName.idle);
    c.setActive(false);
    expect(s.pending, isEmpty);
    c.setActive(true);
    expect(s.pending, isNotEmpty);
    c.dispose();
    expect(s.pending, isEmpty);
  });

  test('后台 / 减动效：临时表情与一次性双人场景都收回到真实状态', () {
    final s = _Scheduler();
    final c = _controller(scheduler: s);
    c.start(PetStateName.idle);
    c.tap(ExpressionActorId.a);
    expect(c.face(ExpressionActorId.a).expression.id, 'happy_01');
    c.setActive(false);
    expect(c.face(ExpressionActorId.a).expression.id, 'neutral_01', reason: '后台不能停在临时表情');
    expect(s.pending, isEmpty);

    c.setActive(true);
    c.playPairScene('chat');
    expect(c.pairScene.value?.scene.key, 'chat');
    c.setActive(false);
    expect(c.pairScene.value, isNull, reason: '后台不能停在半场双人动作');
    expect(c.face(ExpressionActorId.b).hidden, isFalse);

    c.playPairScene('chat');
    c.setReducedMotion(true);
    expect(c.pairScene.value, isNull, reason: '减动效时不播一次性场景');
    c.dispose();
  });

  test('性格沿用 gentle / lively', () {
    final c = _controller();
    expect(c.personalityOf(ExpressionActorId.a).name, 'gentle');
    expect(c.personalityOf(ExpressionActorId.b).name, 'lively');
    expect(c.personalityOf(ExpressionActorId.b).idleMeanMs, lessThan(c.personalityOf(ExpressionActorId.a).idleMeanMs));
    c.dispose();
  });
}
