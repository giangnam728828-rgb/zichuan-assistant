// V5.0.5 · P0 · 2：议会三个模型必须逐位真正执行。
//
// 这一组测试盯住三件事：
// 1. 循证模式（evidence）里主席先答，但其余成员仍然要各自跑一次——哪怕这句话
//    只是问候、根本不需要主席综合；
// 2. 单个席位出问题（抛异常、权限被拦、超时重试）不能掀翻整个 worker，
//    后面的成员照常执行；
// 3. 三位成员各用各的子会话，严格串行，峰值并发恒为 1。

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/council/collab_orchestrator.dart';
import 'package:dsh_app/council/collab_store.dart';
import 'package:dsh_app/state/active_work.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 一位模拟成员的行为。
enum _Behaviour {
  normal,

  /// runTurn 直接抛异常（不是返回 failed）。
  throwOnRun,

  /// 开会话时被权限拦截。
  permissionDenied,

  /// 第一次返回可重试的超时，第二次正常。
  timeoutThenOk,
}

final class _SeatDriver implements CollabSessionDriver {
  _SeatDriver(this.behaviour);

  final Map<String, _Behaviour> behaviour;
  final started = <String>[];
  final prompts = <String, String>{};
  final answers = <String>[];
  final _seatOf = <String, String>{};
  final _sessionSeat = <String, String>{};
  final calls = <String, int>{};
  int _sessions = 0;
  int _running = 0;
  int peak = 0;

  @override
  Future<String> openSession(SeatSpec seat, {String? workspaceId}) async {
    if (behaviour[seat.id] == _Behaviour.permissionDenied) {
      throw StateError('PERMISSION_DENIED：权限预设 read-only 没有应用成功');
    }
    final id = 'session-${_sessions++}';
    _seatOf[id] = seat.id;
    _sessionSeat[seat.id] = id;
    return id;
  }

  @override
  Future<TurnOutcome> runTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  }) async {
    final seat = _seatOf[sessionId] ?? '?';
    final count = (calls[seat] ?? 0) + 1;
    calls[seat] = count;
    started.add(seat);
    prompts[seat] = text;
    _running++;
    if (_running > peak) peak = _running;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      switch (behaviour[seat]) {
        case _Behaviour.throwOnRun:
          throw StateError('模型连接突然断了');
        case _Behaviour.timeoutThenOk:
          if (count == 1) {
            return const TurnOutcome(kind: TurnKind.failed, error: '超过 1 秒没有完成');
          }
        case _Behaviour.normal:
        case _Behaviour.permissionDenied:
        case null:
          break;
      }
      return TurnOutcome(kind: TurnKind.completed, text: '答案来自$seat');
    } finally {
      _running--;
    }
  }

  @override
  Future<void> cancel(String sessionId) async {}

  String? sessionOf(String seatId) => _sessionSeat[seatId];
}

CouncilSpec _spec({CollabMode mode = CollabMode.quick, String question = '按前面那一大段方案执行'}) => CouncilSpec(
  question: question,
  mode: mode,
  seats: [
    for (var i = 0; i < 3; i++)
      SeatSpec(
        id: 'seat$i',
        provider: 'provider$i',
        model: 'model-$i',
        label: '成员$i',
        reasoningEffort: i == 0 ? 'high' : null,
      ),
  ],
  chairId: 'seat0',
  seatTimeout: const Duration(milliseconds: 200),
);

void main() {
  late Directory tmp;
  late CollabStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('council_seats');
    store = CollabStore(tmp);
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  CollabOrchestrator make(
    CollabSessionDriver driver, {
    void Function(CollabReasoningReport)? onReasoning,
    ActiveWork? activeWork,
  }) => CollabOrchestrator(
    driver: driver,
    store: store,
    newId: () => 'run-seats',
    retryDelay: (_, _) => Duration.zero,
    onReasoning: onReasoning,
    activeWork: activeWork,
  );

  Future<CollabRun> run(CollabOrchestrator o, CouncilSpec spec) async {
    final terminal = o.events.firstWhere((run) => run.phase.isTerminal);
    await o.submit(spec);
    return terminal.timeout(const Duration(seconds: 5));
  }

  test('quick：三位成员全部按顺序回答，再进入主席综合', () async {
    final driver = _SeatDriver({});
    final o = make(driver);
    final done = await run(o, _spec());
    expect(done.phase, CollabPhase.done);
    expect(done.answeredCount, 3);
    for (final seat in done.spec.seats) {
      expect(done.seatOf(seat.id).answer, '答案来自${seat.id}');
    }
    // 前三位是成员，最后一位是主席综合。
    expect(driver.started, ['seat0', 'seat1', 'seat2', 'seat0']);
    expect(driver.peak, 1);
    await o.dispose();
  });

  test('deliberative：三位完成第一轮后进入审议，再综合', () async {
    final driver = _SeatDriver({});
    final o = make(driver);
    final done = await run(o, _spec(mode: CollabMode.deliberative));
    expect(done.phase, CollabPhase.done);
    // 3 首答 + 3 修订 + 1 综合。
    expect(driver.started.length, 7);
    expect(driver.started.take(3), ['seat0', 'seat1', 'seat2']);
    expect(driver.started.skip(3).take(3), ['seat0', 'seat1', 'seat2']);
    for (final seat in done.spec.seats) {
      expect(done.seatOf(seat.id).status, SeatStatus.revised);
    }
    expect(driver.peak, 1);
    await o.dispose();
  });

  test('evidence：主席先答，其余成员仍然实际执行验证', () async {
    final driver = _SeatDriver({});
    final o = make(driver);
    final done = await run(o, _spec(mode: CollabMode.evidence));
    expect(done.phase, CollabPhase.done);
    expect(driver.started, ['seat0', 'seat1', 'seat2', 'seat0']);
    for (final id in ['seat1', 'seat2']) {
      expect(driver.prompts[id], contains('验证者'), reason: '$id 应当执行校验');
      expect(done.seatOf(id).answer, isNotNull);
    }
    expect(done.seatOf('seat0').answer, isNotNull);
    await o.dispose();
  });

  test('evidence + 简短问候：不会只回答主席，也不生成多余综合', () async {
    final driver = _SeatDriver({});
    final o = make(driver);
    final done = await run(o, _spec(mode: CollabMode.evidence, question: '你们好'));
    expect(done.phase, CollabPhase.done);
    // 三位都跑了，且没有第四次主席综合。
    expect(driver.started, ['seat0', 'seat1', 'seat2']);
    expect(done.answeredCount, 3);
    expect(done.verdict, isNull);
    expect(done.callsUsed, 3);
    await o.dispose();
  });

  test('第一位抛异常：第二、第三位仍然执行并给出答案', () async {
    final driver = _SeatDriver({'seat0': _Behaviour.throwOnRun});
    final o = make(driver);
    final done = await run(o, _spec());
    expect(driver.started.contains('seat1'), isTrue);
    expect(driver.started.contains('seat2'), isTrue);
    expect(done.seatOf('seat1').answer, isNotNull);
    expect(done.seatOf('seat2').answer, isNotNull);
    expect(done.seatOf('seat0').status, SeatStatus.failed);
    expect(done.seatOf('seat0').error, isNotNull);
    expect(done.phase, CollabPhase.done);
    await o.dispose();
  });

  test('第二位被权限拦截：不影响第三位，失败类别准确', () async {
    final driver = _SeatDriver({'seat1': _Behaviour.permissionDenied});
    final o = make(driver);
    final done = await run(o, _spec());
    expect(done.seatOf('seat1').status, SeatStatus.failed);
    expect(done.seatOf('seat1').failure?.kind, CollabFailureKind.permissionDenied);
    expect(done.seatOf('seat2').answer, isNotNull);
    expect(done.phase, CollabPhase.done);
    await o.dispose();
  });

  test('第一位超时重试：不重复插入回答，也不跳过下一位', () async {
    final driver = _SeatDriver({'seat0': _Behaviour.timeoutThenOk});
    final o = make(driver);
    final done = await run(o, _spec());
    expect(driver.started, ['seat0', 'seat0', 'seat1', 'seat2', 'seat0']);
    expect(done.seatOf('seat0').answer, '答案来自seat0');
    // 每位的 answer 只有一份：重试成功不会多插一条。
    expect(done.spec.seats.where((s) => done.seatOf(s.id).answer != null).length, 3);
    expect(driver.peak, 1);
    await o.dispose();
  });

  test('三位成员各用各的子会话，绝不指向同一个 sessionId', () async {
    final driver = _SeatDriver({});
    final o = make(driver);
    final done = await run(o, _spec());
    final ids = [for (final seat in done.spec.seats) done.seatOf(seat.id).sessionId];
    expect(ids.every((id) => id != null && id.isNotEmpty), isTrue);
    expect(ids.toSet().length, 3, reason: '三位成员不能共用同一个子会话');
    for (final seat in done.spec.seats) {
      expect(done.seatOf(seat.id).sessionId, driver.sessionOf(seat.id));
    }
    await o.dispose();
  });

  test('重复的 seed 不会让两位成员指向同一个子会话', () async {
    final driver = _SeatDriver({});
    final o = make(driver);
    final terminal = o.events.firstWhere((run) => run.phase.isTerminal);
    await o.submit(
      _spec(),
      // 旧数据/恢复快照里两个席位错误地共用一个会话：只有第一位可以沿用。
      seedSessions: const {'seat0': 'shared', 'seat1': 'shared', 'seat2': 'own'},
    );
    final done = await terminal.timeout(const Duration(seconds: 5));
    expect(done.seatOf('seat0').sessionId, 'shared');
    expect(done.seatOf('seat1').sessionId, isNot('shared'));
    expect(done.seatOf('seat2').sessionId, 'own');
    final ids = [for (final seat in done.spec.seats) done.seatOf(seat.id).sessionId];
    expect(ids.toSet().length, 3);
    await o.dispose();
  });

  test('一轮议会在跑的时候挂着后台保活租约，收尾就摘掉', () async {
    final driver = _SeatDriver({});
    // 没有原生侧也不要紧：租约表照样记名字，只是不发通道调用。
    final lease = ActiveWork(channel: const MethodChannel('test/active-work'));
    final o = make(driver, activeWork: lease);
    final terminal = o.events.firstWhere((run) => run.phase.isTerminal);
    await o.submit(_spec());
    expect(lease.held, {'council:run-seats'}, reason: '开工就要挂上，后台才不会被系统收走');
    await terminal.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(Duration.zero);
    expect(lease.held, isEmpty, reason: '收尾必须摘掉，不能把前台服务钉死');
    await o.dispose();
  });

  test('诊断回调抛异常：不覆盖模型结果，也不终止整轮', () async {
    final reports = <CollabReasoningReport>[];
    final driver = _SeatDriver({});
    final o = make(
      driver,
      onReasoning: (report) {
        reports.add(report);
        throw StateError('诊断回调自己坏了');
      },
    );
    final done = await run(o, _spec());
    expect(done.phase, CollabPhase.done);
    expect(done.answeredCount, 3);
    expect(reports.map((r) => r.seatId).toSet(), {'seat0', 'seat1', 'seat2'});
    await o.dispose();
  });

  test('保存快照失败：整轮明确失败，不假装其他成员正常完成', () async {
    final driver = _SeatDriver({});
    final broken = _BrokenStore(tmp);
    final o = CollabOrchestrator(
      driver: driver,
      store: broken,
      newId: () => 'run-seats',
      retryDelay: (_, _) => Duration.zero,
    );
    final terminal = o.events.firstWhere((run) => run.phase.isTerminal);
    await o.submit(_spec());
    final done = await terminal.timeout(const Duration(seconds: 5));
    expect(done.phase, CollabPhase.failed);
    expect(done.failure, contains('状态存储'));
    await o.dispose();
  });
}

/// 第 4 次 save 开始写不进去（提交 1 次 + 每席位 running 1 次）。
final class _BrokenStore extends CollabStore {
  _BrokenStore(super.root);

  int _saves = 0;

  @override
  Future<void> save(CollabRun run) async {
    _saves++;
    if (_saves >= 4) throw const FileSystemException('No space left on device');
    return super.save(run);
  }
}
