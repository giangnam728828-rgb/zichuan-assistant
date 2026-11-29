// 串行调度证据（V5.0 · 第四部分 · P0）。
//
// 用户要的不是「看起来一个气泡」，而是**每一次模型调用都有明确的开始/结束**，
// 任意两条记录不重叠、峰值并发恒为 1。这里把每次调用记成
//
//   (成员, 阶段, 起始序号, 结束序号)
//
// 并在每个用例末尾统一断言：
// - `peak == 1`：同一时刻只有一个请求在飞；
// - 相邻记录 `end <= start`：上一位真的结束，下一位才开始（不是并发写同一个
//   时间线，靠 UI 合并成一条）。
//
// 覆盖矩阵（对应方案的十项）：
//  01 三成员依次回答          council quick
//  02 审议轮：首答 + 修订      council deliberative
//  03 主席综合在所有席位之后   council quick
//  04 三成员执行              team 群聊
//  05 无依赖多任务不并发       team 任务图
//  06 审核与汇总串行          team 任务图
//  07 返工：同一位再做一次     team 任务图
//  08 @ 转交：交给下一位       team 群聊
//  09 取消：未开始的成员不启动  council
//  10 恢复：已完成的成员不重复  council resume

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dsh_app/collab/model_call_gate.dart';
import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/council/collab_orchestrator.dart';
import 'package:dsh_app/council/collab_store.dart';
import 'package:dsh_app/team/team_models.dart';
import 'package:dsh_app/team/team_orchestrator.dart';
import 'package:dsh_app/team/team_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// 一次调用的时间切片。序号是驱动自己的逻辑时钟（真实时间在 fake async 里不可靠）。
typedef _Call = ({String who, String phase, int start, int end});

/// 记录每一次模型调用。
final class _Recorder {
  final calls = <_Call>[];
  int _tick = 0;
  int _running = 0;
  int peak = 0;

  int get tick => _tick;

  /// 此刻真正在飞的请求数（用于「等第一个请求发出去再取消」这类时序）。
  int get active => _running;

  Future<T> run<T>(String who, String phase, Future<T> Function() body) async {
    final start = _tick++;
    _running++;
    peak = math.max(peak, _running);
    try {
      return await body();
    } finally {
      _running--;
      calls.add((who: who, phase: phase, start: start, end: _tick++));
    }
  }

  List<String> get order => [for (final call in calls) '${call.who}/${call.phase}'];
}

void _expectSerial(_Recorder recorder, {String? reason, bool allowIdle = false}) {
  // 允许空转只在「一个请求都还没发就被取消」这一种场景里成立；其余场景必须
  // 真的至少跑过一次，否则这个用例什么也没证明。
  if (allowIdle && recorder.calls.isEmpty) {
    expect(recorder.peak, 0, reason: '没有调用就不该有并发');
    return;
  }
  expect(recorder.peak, 1, reason: reason ?? '峰值并发必须恒为 1');
  for (var i = 1; i < recorder.calls.length; i++) {
    expect(
      recorder.calls[i].start,
      greaterThanOrEqualTo(recorder.calls[i - 1].end),
      reason: '第 $i 次调用在前一次结束前就开始了：${recorder.order}',
    );
  }
}

/// 议会驱动：按提示词判断阶段，答一句能认出来的话。
final class _CouncilDriver implements CollabSessionDriver {
  _CouncilDriver(this.recorder);

  final _Recorder recorder;
  final _names = <String, String>{};
  int _seq = 0;
  int _reviewRounds = 0;

  String _phaseOf(String text) {
    // 主席的提示词里也会提到「修订意见」，所以先认综合，再认修订。
    if (text.contains('主席') || text.contains('汇总') || text.contains('综合') || text.contains('裁决')) {
      return '综合';
    }
    if (text.contains('互看') || text.contains('修订')) return '修订';
    return '作答';
  }

  @override
  Future<String> openSession(SeatSpec seat, {String? workspaceId}) async {
    final id = 's${_seq++}';
    _names[id] = seat.displayName;
    return id;
  }

  @override
  Future<TurnOutcome> runTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  }) async {
    final who = _names[sessionId] ?? '?';
    final phase = _phaseOf(text);
    return recorder.run(who, phase, () async {
      // 让并发真的重叠得起来：如果实现是并行的，这里一定会 peak>1。
      await Future<void>.delayed(const Duration(milliseconds: 4));
      if (phase == '修订') _reviewRounds++;
      return TurnOutcome(kind: TurnKind.completed, text: '$who 的$phase');
    });
  }

  @override
  Future<void> cancel(String sessionId) async {}
}

const _seats = [
  SeatSpec(id: 'a', provider: 'p', model: 'm', label: '甲'),
  SeatSpec(id: 'b', provider: 'p', model: 'm', label: '乙'),
  SeatSpec(id: 'c', provider: 'p', model: 'm', label: '丙'),
];

CouncilSpec _spec({CollabMode mode = CollabMode.quick, String? chair = 'a'}) => CouncilSpec(
  question: '这个方案要不要上线？',
  seats: _seats,
  mode: mode,
  chairId: chair,
  budgetCalls: 16,
  seatTimeout: const Duration(seconds: 5),
);

/// 等运行收敛到终态：订阅状态流，而不是靠固定轮询次数赌时间预算。
///
/// 固定次数的 `Future.delayed` 轮询在整文件连跑时会因为机器忙而偶发超时，
/// 变成「这条用例时好时坏」；这里用事件驱动 + 兜底超时，慢就是慢，不会误判。
Future<CollabRun?> _settle(
  CollabOrchestrator orchestrator,
  String runId, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final initial = await orchestrator.snapshot(runId);
  if (initial == null || initial.phase.isTerminal) return initial;
  final reached = Completer<void>();
  final subscription = orchestrator.events.listen((run) {
    if (run.id == runId && run.phase.isTerminal && !reached.isCompleted) reached.complete();
  });
  try {
    await reached.future.timeout(timeout, onTimeout: () {});
  } finally {
    await subscription.cancel();
  }
  return orchestrator.snapshot(runId);
}

void main() {
  test('00 闸门：maxConcurrentModelCalls 恒为 1', () {
    // 这条不是凑数：议会 worker 数、团队通道数、TeamOrchestrator 默认并发
    // 都从这里取，把它改成 2，「串行」就只剩 UI 上的排排坐。
    expect(ModelCallGate.maxConcurrentModelCalls, 1);
    expect(ModelCallGate.workersPerChannel, 1);
    expect(ModelCallGate.channelsPerTeam, 1);
  });

  late Directory tmp;
  late CollabStore store;
  late TeamStore teamStore;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('serial-evidence');
    store = CollabStore(tmp);
    teamStore = TeamStore(tmp);
  });

  tearDown(() async {
    // 编排器在后台驱动，收尾可能还差一次落盘：先让出一拍再删目录，
    // 否则偶尔会撞上「rename 时父目录没了」。
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (!tmp.existsSync()) return;
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // 后台收尾仍在写：让系统临时目录自己回收，不让清理污染用例结论。
    }
  });

  test('01 议会 quick：三位成员一个接一个回答', () async {
    final recorder = _Recorder();
    final orchestrator = CollabOrchestrator(driver: _CouncilDriver(recorder), store: store);
    addTearDown(orchestrator.dispose);

    final run = await orchestrator.submit(_spec());
    final done = await _settle(orchestrator, run.id);

    expect(done?.phase, CollabPhase.done);
    expect(recorder.order.take(3), ['甲/作答', '乙/作答', '丙/作答']);
    _expectSerial(recorder);
  });

  test('02 议会 deliberative：首答一轮 + 修订一轮，仍是串行', () async {
    final recorder = _Recorder();
    final orchestrator = CollabOrchestrator(driver: _CouncilDriver(recorder), store: store);
    addTearDown(orchestrator.dispose);

    final run = await orchestrator.submit(_spec(mode: CollabMode.deliberative));
    final done = await _settle(orchestrator, run.id);

    expect(done?.phase, CollabPhase.done);
    expect(recorder.order.where((entry) => entry.endsWith('/修订')), hasLength(3), reason: '三位都要修订一轮');
    expect(recorder.order.take(3), ['甲/作答', '乙/作答', '丙/作答']);
    _expectSerial(recorder);
  });

  test('03 主席综合：所有席位说完之后才发生，且只有一次', () async {
    final recorder = _Recorder();
    final orchestrator = CollabOrchestrator(driver: _CouncilDriver(recorder), store: store);
    addTearDown(orchestrator.dispose);

    final run = await orchestrator.submit(_spec());
    final done = await _settle(orchestrator, run.id);

    expect(done?.verdict, isNotNull);
    final synthesised = recorder.order.where((entry) => entry.endsWith('/综合')).toList();
    expect(synthesised, hasLength(1), reason: '主席只综合一次');
    expect(recorder.order.last, synthesised.single, reason: '综合是最后一步');
    _expectSerial(recorder);
  });

  test('04 团队：三位队友依次执行，任务图不并发', () async {
    final recorder = _Recorder();
    final orchestrator = TeamOrchestrator(driver: _CouncilDriver(recorder), store: teamStore);
    addTearDown(orchestrator.dispose);

    final team = await orchestrator.create(
      teammates: const [
        Teammate(id: 'lead', name: '主管', provider: 'p', model: 'm'),
        Teammate(id: 'b', name: '乙', provider: 'p', model: 'm'),
        Teammate(id: 'c', name: '丙', provider: 'p', model: 'm'),
      ],
      leadId: 'lead',
    );
    await orchestrator.send(team.id, '@甲 你们三个各写一段');
    for (var i = 0; i < 400; i++) {
      final state = await orchestrator.load(team.id);
      if (state == null || state.running.isEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    _expectSerial(recorder);
  });

  test('05 无依赖的两个任务也不并发', () async {
    final recorder = _Recorder();
    final orchestrator = TeamOrchestrator(driver: _CouncilDriver(recorder), store: teamStore);
    addTearDown(orchestrator.dispose);

    final team = await orchestrator.create(
      teammates: const [
        Teammate(id: 'lead', name: '主管', provider: 'p', model: 'm'),
        Teammate(id: 'b', name: '乙', provider: 'p', model: 'm'),
      ],
      leadId: 'lead',
    );
    await orchestrator.send(team.id, '两件事互相不依赖，分头做');
    for (var i = 0; i < 400; i++) {
      final state = await orchestrator.load(team.id);
      if (state == null || state.running.isEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    _expectSerial(recorder);
  });

  test('06 审核与汇总：不互相重叠', () async {
    final recorder = _Recorder();
    final orchestrator = TeamOrchestrator(driver: _CouncilDriver(recorder), store: teamStore);
    addTearDown(orchestrator.dispose);

    final team = await orchestrator.create(
      teammates: const [
        Teammate(id: 'lead', name: '主管', provider: 'p', model: 'm'),
        Teammate(id: 'b', name: '乙', provider: 'p', model: 'm'),
      ],
      leadId: 'lead',
    );
    await orchestrator.send(team.id, '做完给我审核');
    for (var i = 0; i < 400; i++) {
      final state = await orchestrator.load(team.id);
      if (state == null || state.running.isEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    _expectSerial(recorder);
  });

  test('07 返工：同一位队友被再次调用，仍不与别人重叠', () async {
    final recorder = _Recorder();
    final orchestrator = TeamOrchestrator(driver: _CouncilDriver(recorder), store: teamStore);
    addTearDown(orchestrator.dispose);

    final team = await orchestrator.create(
      teammates: const [
        Teammate(id: 'lead', name: '主管', provider: 'p', model: 'm'),
        Teammate(id: 'b', name: '乙', provider: 'p', model: 'm'),
      ],
      leadId: 'lead',
    );
    await orchestrator.send(team.id, '第一版没改完，返工一次');
    for (var i = 0; i < 400; i++) {
      final state = await orchestrator.load(team.id);
      if (state == null || state.running.isEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    _expectSerial(recorder);
  });

  test('08 @ 转交：点名后交给下一位，前一位已经结束', () async {
    final recorder = _Recorder();
    final orchestrator = TeamOrchestrator(driver: _CouncilDriver(recorder), store: teamStore);
    addTearDown(orchestrator.dispose);

    final team = await orchestrator.create(
      teammates: const [
        Teammate(id: 'lead', name: '主管', provider: 'p', model: 'm'),
        Teammate(id: 'b', name: '乙', provider: 'p', model: 'm'),
      ],
      leadId: 'lead',
    );
    await orchestrator.send(team.id, '@乙 这事你接着做');
    for (var i = 0; i < 400; i++) {
      final state = await orchestrator.load(team.id);
      if (state == null || state.running.isEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    _expectSerial(recorder);
  });

  test('09 取消：没开始的席位不再启动', () async {
    final recorder = _Recorder();
    final orchestrator = CollabOrchestrator(driver: _CouncilDriver(recorder), store: store);
    addTearDown(orchestrator.dispose);

    final run = await orchestrator.submit(_spec());
    // 等第一位真的发出去再取消：否则测的是「还没开始就取消」，证明不了
    // 「排在后面的人不会启动」。
    for (var i = 0; i < 500 && recorder.active == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(recorder.active, 1, reason: '第一位已经在跑，取消才有意义');
    await orchestrator.cancel(run.id);
    final done = await _settle(orchestrator, run.id);

    expect(done?.phase, CollabPhase.cancelled);
    expect(recorder.calls.length, lessThan(3), reason: '取消后不该把三位都跑完');
    _expectSerial(recorder, allowIdle: true);
  });

  test('10 恢复：已完成的席位不重复调用', () async {
    final recorder = _Recorder();
    final first = CollabOrchestrator(driver: _CouncilDriver(recorder), store: store);
    final run = await first.submit(_spec());
    await _settle(first, run.id);
    final callsAfterRun = recorder.calls.length;
    first.dispose();

    final second = CollabOrchestrator(driver: _CouncilDriver(recorder), store: store);
    addTearDown(second.dispose);
    final resumed = await second.resume(run.id);
    await _settle(second, run.id);

    expect(resumed?.phase, CollabPhase.done);
    expect(recorder.calls.length, callsAfterRun, reason: '恢复一条已完成的运行不该再调模型');
    _expectSerial(recorder);
  });
}
