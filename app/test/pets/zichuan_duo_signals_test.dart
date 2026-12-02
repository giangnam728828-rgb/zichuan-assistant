// A3 · 知川双子的业务状态联动：真实运行事件 → 心情状态 → 双子动画。
// 团队/议会队友与子代理都是 host 会话（pet_signals 的 _HostRuns 订阅
// hostEvents），这里按同一信号模型驱动 reducer，验证方案 §5 的映射表
// 与「旧事件不得覆盖新任务」的防污染保证。
import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

final t0 = DateTime(2026, 11, 20, 10);
const local = HostRef.local;

PetFocus focus(String id, [PetActivity activity = PetActivity.none]) =>
    PetFocus(host: local, sessionId: id, activity: activity);

PetRun run(String id, {bool sub = false, String? root, DateTime? since}) =>
    PetRun(local, id, subagent: sub, root: root, since: since);

PetEvent event(PetEventKind kind, String id, DateTime at, {String key = 'evt'}) =>
    PetEvent(kind: kind, host: local, sessionId: id, key: key, at: at, bubble: true);

class Drive {
  Drive() : now = t0, mood = PetMood.initial(t0);
  DateTime now;
  PetMood mood;
  PetSignals signals = PetSignals(lastInteraction: t0);

  PetMood set({
    PetFocus? focus,
    List<PetRun> runs = const [],
    List<PetPending> pending = const [],
    List<PetEvent> events = const [],
  }) {
    signals = PetSignals(focus: focus, runs: runs, pending: pending, lastInteraction: now);
    return step(events: events);
  }

  PetMood step({List<PetEvent> events = const []}) =>
      mood = reducePetMood(mood, signals, now, events: events, timings: const PetTimings());

  PetMood wait(Duration d) {
    final end = now.add(d);
    while (true) {
      final next = mood.next;
      if (next == null || next.isAfter(end)) break;
      now = next;
      step();
    }
    now = end;
    return step();
  }

  PetStateName get state => mood.shown;
}

void main() {
  final duo = diskPack('zichuan-duo');
  String anim(PetStateName s) => duo.animFor(s).name;

  test('用户发送消息 / 模型开始响应 → thinking → think', () {
    final d = Drive();
    d.set(focus: focus('a', PetActivity.thinking), runs: [run('a', since: t0)]);
    expect(d.state, PetStateName.thinking);
    expect(anim(d.state), 'think');
  });

  test('工具执行 / 流式回复 → working → work', () {
    final d = Drive();
    d.set(focus: focus('a', PetActivity.working), runs: [run('a', since: t0)]);
    expect(d.state, PetStateName.working);
    expect(anim(d.state), 'work');
  });

  test('等待确认 / 提问 → notification → ask（持续到处理完）', () {
    final d = Drive();
    d.set(focus: focus('a'), pending: [const PetPending(host: local, sessionId: 'a', key: 'evt-1', question: false)]);
    expect(d.state, PetStateName.notification);
    expect(anim(d.state), 'ask');
    d.wait(const Duration(minutes: 5));
    expect(d.state, PetStateName.notification, reason: '等待不自动消失');
  });

  test('正常完成 → attention → cheer，随后回 idle', () {
    final d = Drive();
    d.set(focus: focus('a'), events: [event(PetEventKind.done, 'a', t0)]);
    d.wait(const Duration(milliseconds: 1600));
    expect(d.state, PetStateName.attention);
    expect(anim(d.state), 'cheer');
    d.wait(const Duration(milliseconds: 5400));
    expect(d.state, PetStateName.idle);
    expect(anim(d.state), 'idle');
  });

  test('任务失败 → error → confused，随后回 idle', () {
    final d = Drive();
    d.set(events: [event(PetEventKind.failed, 'a', t0)]);
    expect(d.state, PetStateName.error);
    expect(anim(d.state), 'confused');
    d.wait(const Duration(milliseconds: 5000));
    expect(d.state, PetStateName.idle);
  });

  test('任务取消（stopped）→ 不庆祝不出错，回 idle', () {
    final d = Drive();
    d.set(focus: focus('a', PetActivity.thinking), runs: [run('a', since: t0)]);
    d.set(events: [event(PetEventKind.stopped, 'a', t0)]);
    d.wait(const Duration(seconds: 2));
    expect(d.state, PetStateName.idle);
    expect(anim(d.state), 'idle');
  });

  test('团队并行：子代理运行 → juggling → work', () {
    final d = Drive();
    d.set(focus: focus('team'), runs: [
      run('mate-1', sub: true, root: 'team', since: t0),
      run('mate-2', sub: true, root: 'team', since: t0),
    ]);
    expect(d.state, PetStateName.juggling);
    expect(anim(d.state), 'work');
  });

  test('防污染：1.5s 内新一轮开始，旧 done 不触发庆祝', () {
    final d = Drive();
    d.set(focus: focus('a'), events: [event(PetEventKind.done, 'a', t0)]);
    d.now = d.now.add(const Duration(milliseconds: 600));
    d.set(focus: focus('a', PetActivity.thinking), runs: [run('a', since: d.now)]);
    d.wait(const Duration(seconds: 3));
    expect(d.state, PetStateName.thinking);
    expect(anim(d.state), 'think');
  });

  test('防污染：忙碌中旧失败事件不压过正在运行的工作', () {
    final d = Drive();
    d.set(focus: focus('a', PetActivity.working), runs: [run('a', since: t0)]);
    // 旧任务（另一会话）的失败一次性提示后，当前工作继续。
    d.set(focus: focus('a', PetActivity.working), runs: [run('a', since: t0)],
        events: [event(PetEventKind.failed, 'old', t0)]);
    expect(d.state, PetStateName.error, reason: '失败优先提示');
    d.wait(const Duration(milliseconds: 5000));
    expect(d.state, PetStateName.working, reason: '提示结束回到真实运行状态');
    expect(anim(d.state), 'work');
  });

  test('长时间无任务 → sleeping → sleep', () {
    final d = Drive();
    d.set();
    d.wait(const Duration(minutes: 2));
    expect(d.state, PetStateName.sleeping);
    expect(anim(d.state), 'sleep');
  });
}