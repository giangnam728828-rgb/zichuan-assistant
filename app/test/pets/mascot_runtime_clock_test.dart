// 稀疏调度时钟测试（M2-1 §7）：单 Timer、按最早到期、可注入时钟。
import 'package:dsh_app/pets/mascot/mascot_runtime_clock.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTimer implements MascotTimer {
  _FakeTimer(this.delay, this.fire);
  final Duration delay;
  final void Function() fire;
  bool cancelled = false;
  @override
  void cancel() => cancelled = true;
}

class _FakeFactory {
  final List<_FakeTimer> timers = [];
  int get count => timers.length;
  _FakeTimer get last => timers.last;

  MascotTimer call(Duration delay, void Function() fire) {
    final t = _FakeTimer(delay, fire);
    timers.add(t);
    return t;
  }
}

void main() {
  late int now;
  late _FakeFactory factory;
  late MascotRuntimeClock clock;
  var fired = 0;

  setUp(() {
    now = 1000;
    fired = 0;
    factory = _FakeFactory();
    clock = MascotRuntimeClock(nowMs: () => now, timerFactory: factory.call)..onDue = () => fired++;
  });

  tearDown(() => clock.dispose());

  test('按到期时间算出延迟并武装单一定时器', () {
    clock.scheduleAt(5000);
    expect(clock.isArmed, isTrue);
    expect(clock.scheduledForMs, 5000);
    expect(factory.count, 1);
    expect(factory.last.delay, const Duration(milliseconds: 4000));
  });

  test('到期回调只触发一次，触发后解除武装', () {
    clock.scheduleAt(5000);
    factory.last.fire();
    expect(fired, 1);
    expect(clock.isArmed, isFalse);
    expect(clock.scheduledForMs, isNull);
  });

  test('scheduleAt(null) 取消定时器（静止时零 CPU）', () {
    clock.scheduleAt(5000);
    clock.scheduleAt(null);
    expect(clock.isArmed, isFalse);
    expect(factory.last.cancelled, isTrue);
  });

  test('重新排程会取消上一个定时器', () {
    clock.scheduleAt(5000);
    final first = factory.last;
    clock.scheduleAt(9000);
    expect(first.cancelled, isTrue);
    expect(factory.last.delay, const Duration(milliseconds: 8000));
  });

  test('已经过期的时刻立即触发（延迟钳到 0，不丢 tick）', () {
    clock.scheduleAt(500);
    expect(factory.last.delay, Duration.zero);
  });

  test('超长等待被钳到 maxDelayMs，避免溢出', () {
    clock.scheduleAt(now + MascotRuntimeClock.maxDelayMs * 3);
    expect(factory.last.delay, const Duration(milliseconds: MascotRuntimeClock.maxDelayMs));
  });

  test('dispose 取消定时器并断开回调', () {
    clock.scheduleAt(5000);
    final t = factory.last;
    clock.dispose();
    expect(t.cancelled, isTrue);
    t.fire();
    expect(fired, 0, reason: 'dispose 后不再回调');
  });
}
