// 失败可见性与重试策略（V5.0.3 · P0 · 2.1–2.3）。
//
// 这里锁的是：
// - 失败按 Host 的结构化错误码 / 文本分成拦截、凭据、权限、超时、网络、取消；
// - 整轮失败时，每个席位自己的类别都留在快照里（不再统一成「没有给出答案」）；
// - 明确的权限 / 凭据 / 拦截不重试；暂时性网络错误仍保留原来的一次重试；
// - 类别随席位落盘，重新读盘恢复后仍然按原类别显示。

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/council/collab_orchestrator.dart';
import 'package:dsh_app/council/collab_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// 每个席位固定返回一条失败（或成功）结果。
final class _ScriptedDriver implements CollabSessionDriver {
  _ScriptedDriver(this.errors, {this.answers = const {}});

  /// 席位 id → 失败文本；不在表里的席位正常回答。
  final Map<String, String> errors;
  final Map<String, String> answers;

  final calls = <String, int>{};
  final opened = <String>[];

  @override
  Future<String> openSession(SeatSpec seat, {String? workspaceId}) async {
    opened.add(seat.id);
    return 'session-${seat.id}';
  }

  @override
  Future<TurnOutcome> runTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  }) async {
    final seatId = sessionId.replaceFirst('session-', '');
    calls[seatId] = (calls[seatId] ?? 0) + 1;
    final error = errors[seatId];
    if (error != null) return TurnOutcome(kind: TurnKind.failed, error: error);
    return TurnOutcome(kind: TurnKind.completed, text: answers[seatId] ?? '我的答案。');
  }

  @override
  Future<void> cancel(String sessionId) async {}
}

CouncilSpec _spec({int seats = 2, String? chairId}) => CouncilSpec(
  question: '这版要不要上线？',
  seats: [for (var i = 0; i < seats; i++) SeatSpec(id: 'seat$i', provider: 'p$i', model: 'm$i', label: '模型$i')],
  mode: CollabMode.quick,
  chairId: chairId,
  maxConcurrency: 3,
  seatTimeout: const Duration(seconds: 5),
);

void main() {
  group('失败分类', () {
    test('Host 拦截', () {
      final failure = CollabFailure.of(error: 'policy blocked', turnKind: 'blocked');
      expect(failure.kind, CollabFailureKind.blocked);
      expect(failure.label, '本轮被 Host 拦截');
      expect(failure.retryable, isFalse);
    });

    test('缺凭据 / 权限不足 都不是暂时性错误', () {
      expect(CollabFailure.of(code: 'MISSING_CREDENTIAL').kind, CollabFailureKind.missingCredential);
      expect(CollabFailure.of(code: 'AUTH', error: 'API key missing').kind, CollabFailureKind.missingCredential);
      expect(CollabFailure.of(code: 'AUTH', error: '403 permission denied').kind, CollabFailureKind.permissionDenied);
      expect(CollabFailure.of(code: 'PERMISSION_DENIED').retryable, isFalse);
      expect(CollabFailure.of(code: 'AUTH', error: '403').retryable, isFalse);
    });

    test('超时 / 网络断开算暂时性错误', () {
      expect(CollabFailure.of(timedOut: true).kind, CollabFailureKind.timeout);
      expect(CollabFailure.of(code: 'TRANSPORT').kind, CollabFailureKind.network);
      expect(CollabFailure.of(error: 'connection reset by peer').kind, CollabFailureKind.network);
      expect(CollabFailure.of(error: 'connection reset by peer').retryable, isTrue);
      expect(CollabFailure.of(timedOut: true).retryable, isTrue);
    });

    test('用户取消不算失败', () {
      final failure = CollabFailure.of(cancelled: true);
      expect(failure.kind, CollabFailureKind.cancelled);
      expect(failure.isCancellation, isTrue);
    });

    test('模型不支持的组合不重试，未知原文保留原有重试', () {
      expect(CollabFailure.of(code: 'MODEL_UNSUPPORTED').retryable, isFalse);
      expect(CollabFailure.of(code: 'CLIENT_UPGRADE_REQUIRED').retryable, isFalse);
      expect(CollabFailure.of(code: 'SERVER').retryable, isTrue);
      expect(CollabFailure.of(error: '供应商报错').retryable, isTrue);
    });
  });

  group('议会运行', () {
    late Directory tmp;
    late CollabStore store;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('collab_failure');
      store = CollabStore(tmp);
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    /// 先订阅再提交：假驱动是同步返回的，终态可能比订阅更早到。
    Future<CollabRun> runAfterSubmit(CollabOrchestrator o, {CouncilSpec? spec}) async {
      final terminal = o.events.firstWhere((snapshot) => snapshot.phase.isTerminal);
      await o.submit(spec ?? _spec());
      return terminal;
    }

    test('全员被拦截：每个席位都留下 blocked，整轮原因按类别归纳', () async {
      final driver = _ScriptedDriver({'seat0': 'policy blocked', 'seat1': 'policy blocked'});
      final o = CollabOrchestrator(
        driver: driver,
        store: store,
        newId: () => 'run1',
        retryDelay: (_, _) => Duration.zero,
      );
      addTearDown(o.dispose);

      final done = await runAfterSubmit(o);

      expect(done.phase, CollabPhase.failed);
      for (final id in ['seat0', 'seat1']) {
        final seat = done.seatOf(id);
        expect(seat.status, SeatStatus.failed);
        expect(seat.failureKind, CollabFailureKind.blocked.name);
        expect(seat.failure?.label, '本轮被 Host 拦截');
      }
      expect(done.failure, contains('所有席位都没能给出答案'));
      expect(done.failure, contains('本轮被 Host 拦截 ×2'));
      // 拦截是明确拒绝：同一请求不再发第二遍。
      expect(driver.calls['seat0'], 1);
      expect(driver.calls['seat1'], 1);
    });

    test('一个席位被拦截，其他席位正常作答，整轮不算失败', () async {
      final driver = _ScriptedDriver({'seat1': 'policy blocked'}, answers: {'seat0': '甲的看法。'});
      final o = CollabOrchestrator(
        driver: driver,
        store: store,
        newId: () => 'run1',
        retryDelay: (_, _) => Duration.zero,
      );
      addTearDown(o.dispose);

      final done = await runAfterSubmit(o);

      expect(done.phase, CollabPhase.done);
      expect(done.answeredCount, greaterThan(0));
      expect(done.seatOf('seat0').status, SeatStatus.answered);
      expect(done.seatOf('seat1').status, SeatStatus.failed);
      expect(done.seatOf('seat1').failure?.kind, CollabFailureKind.blocked);
      expect(done.seatOf('seat1').best, isNull);
    });

    test('暂时性网络错误仍重试一次', () async {
      // 主席换成 seat1：否则主席综合那一步还会再问 seat0 两次，把「重试一次」
      // 与「主席再答一轮」混成同一个计数。
      final driver = _ScriptedDriver({'seat0': 'connection reset'});
      final o = CollabOrchestrator(
        driver: driver,
        store: store,
        newId: () => 'run1',
        retryDelay: (_, _) => Duration.zero,
      );
      addTearDown(o.dispose);

      final done = await runAfterSubmit(o, spec: _spec(chairId: 'seat1'));

      expect(driver.calls['seat0'], 2);
      expect(done.seatOf('seat0').attempts, 2);
      expect(done.seatOf('seat0').failureKind, CollabFailureKind.network.name);
    });

    test('失败类别落盘，重新读盘恢复后仍按原类别显示', () async {
      final driver = _ScriptedDriver({'seat0': 'policy blocked'});
      final o = CollabOrchestrator(
        driver: driver,
        store: store,
        newId: () => 'run1',
        retryDelay: (_, _) => Duration.zero,
      );
      addTearDown(o.dispose);

      await runAfterSubmit(o);

      final onDisk = await store.load('run1');
      expect(onDisk, isNotNull);
      final seat = onDisk!.seatOf('seat0');
      expect(seat.failureKind, CollabFailureKind.blocked.name);
      expect(seat.error, 'policy blocked');
      expect(seat.failure?.label, '本轮被 Host 拦截');
    });
  });
}
