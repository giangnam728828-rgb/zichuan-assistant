// MascotRuntime 测试（M2-1 §4）：单例、三标识、稀疏调度、表面绑定、暂停。
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_clock.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_provider.dart';
import 'package:dsh_app/pets/mascot/mascot_viewport.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTimer implements MascotTimer {
  _FakeTimer(this.delay, this.fire);
  final Duration delay;
  final void Function() fire;
  bool cancelled = false;
  @override
  void cancel() => cancelled = true;
}

class _ClockHarness {
  int now = 1000;
  final List<_FakeTimer> timers = [];
  MascotTimer call(Duration delay, void Function() fire) {
    final t = _FakeTimer(delay, fire);
    timers.add(t);
    return t;
  }

  _FakeTimer get last => timers.last;
}

MascotRuntime _runtime(_ClockHarness harness, {int epoch = 7}) {
  final clock = MascotRuntimeClock(nowMs: () => harness.now, timerFactory: harness.call);
  return MascotRuntime(
    world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 1600, 800)),
    clock: clock,
    nowMs: () => harness.now,
    runtimeEpoch: epoch,
  );
}

void main() {
  group('生命周期与发布', () {
    test('start 发布首条快照，带 epoch 与 snapshotSeq=1', () {
      final h = _ClockHarness();
      final runtime = _runtime(h, epoch: 42);
      expect(runtime.lastSnapshot, isNull);
      runtime.start();
      final s = runtime.lastSnapshot;
      expect(s, isNotNull);
      expect(s!.snapshotSeq, 1);
      expect(s.runtimeEpoch, 42);
      expect(s.workSeq, 0);
      runtime.dispose();
    });

    test('内容不变时不重复发布（snapshotSeq 不涨）', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      final first = runtime.publisher.snapshotSeq;
      runtime.tickNow();
      runtime.tickNow();
      expect(runtime.publisher.snapshotSeq, first, reason: '没有决策变化就不该有新快照');
      runtime.dispose();
    });

    test('工作状态变化会发布新快照并推进 snapshotSeq', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      final before = runtime.publisher.snapshotSeq;
      expect(runtime.applyWork(const MascotWorkState(phase: MascotWorkPhase.working, sequence: 1)), isTrue);
      expect(runtime.publisher.snapshotSeq, greaterThan(before));
      expect(runtime.lastSnapshot!.workSeq, 1);
      runtime.dispose();
    });

    test('旧 workSeq 被拒绝（不覆盖新状态）', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      expect(runtime.applyWork(const MascotWorkState(phase: MascotWorkPhase.working, sequence: 5)), isTrue);
      expect(runtime.applyWork(const MascotWorkState(phase: MascotWorkPhase.idle, sequence: 3)), isFalse);
      expect(runtime.lastSnapshot!.work.phase, MascotWorkPhase.working);
      runtime.dispose();
    });

    test('两个 Runtime 的 epoch 不同（生命周期可区分）', () {
      final a = _runtime(_ClockHarness());
      final b = _runtime(_ClockHarness());
      expect(a.runtimeEpoch, isNot(b.runtimeEpoch));
      a.dispose();
      b.dispose();
    });
  });

  group('稀疏调度', () {
    test('暂停时不再武装定时器', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      runtime.setPaused(true);
      expect(runtime.clock.isArmed, isFalse, reason: '暂停后必须完全静止');
      runtime.dispose();
    });

    test('空闲时 nextDueMs 由行为检查/ETA/互动决定，可能为 null', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      final due = runtime.nextDueMs();
      if (due != null) {
        expect(due, greaterThanOrEqualTo(h.now), reason: '不能排到过去');
      }
      runtime.dispose();
    });

    test('stop 解除武装，start 恢复', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      runtime.stop();
      expect(runtime.clock.isArmed, isFalse);
      runtime.start();
      expect(runtime.isRunning, isTrue);
      runtime.dispose();
    });
  });

  group('表面绑定（§5.5 六步的运行时一半）', () {
    test('绑定 viewport 后世界进入 foot-point 语义并注入禁区', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      final vp = MascotViewport.tryCreateFromRects(
        logicalBounds: const Rect.fromLTRB(0, 0, 1600, 800),
        physicalBounds: const Rect.fromLTRB(0, 100, 1000, 500),
        drawWidthPx: 56,
        drawHeightPx: 72,
        physicalForbidden: const [Rect.fromLTRB(400, 400, 600, 500)],
      );
      expect(vp, isNotNull);
      runtime.bindViewport(vp);
      expect(runtime.viewport, same(vp));
      expect(runtime.world.usesFootPointSemantics, isTrue);
      expect(runtime.world.footBlocked, isNotEmpty);
      runtime.dispose();
    });

    test('解绑 viewport 清空限制但保留逻辑状态', () {
      final h = _ClockHarness();
      final runtime = _runtime(h);
      runtime.start();
      runtime.applyWork(const MascotWorkState(phase: MascotWorkPhase.thinking, sequence: 2));
      runtime.bindViewport(null);
      expect(runtime.world.usesFootPointSemantics, isFalse);
      expect(runtime.world.footBlocked, isEmpty);
      expect(runtime.lastSnapshot!.work.phase, MascotWorkPhase.thinking, reason: '表面变化不得重置业务状态');
      runtime.dispose();
    });
  });

  group('Provider 单例与实例稳定', () {
    test('同一容器多次 read 返回同一 Runtime 与同一 Director', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final a = container.read(mascotRuntimeProvider);
      final b = container.read(mascotRuntimeProvider);
      expect(identical(a, b), isTrue);
      expect(identical(a.director, b.director), isTrue, reason: '页面重建不得新建行为脑');
    });

    test('双角色开关默认关闭（D1）', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(mascotDuoEnabledProvider), isFalse);
    });
  });
}
