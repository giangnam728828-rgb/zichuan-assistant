// 长考与重试：累计等待不归零，重试讲清楚（V5.0.2 · P1 · 6）。
//
// 以前 runTurnObserved 每次调用都自建 startedAt，超时重试等于把「已等待」归零；
// 界面上第二次尝试又显示「正在思考」，看起来像模型突然忘了上文从头再来。
// 现在由编排器把这一轮的总起点传进来，attempt 也一并透传，界面据此显示
// 「第一次请求超时，正在重试（2/2）」。

import 'package:dsh_app/collab/collab_activity.dart';
import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/council/collab_orchestrator.dart';
import 'package:flutter_test/flutter_test.dart';

final class _StreamingFake implements CollabSessionDriver, CollabStreamingDriver {
  _StreamingFake(this.events);

  final List<CollabTurnEvent> events;

  @override
  Future<String> openSession(SeatSpec seat, {String? workspaceId}) async => 's-${seat.id}';

  @override
  Future<TurnOutcome> runTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  }) async => const TurnOutcome(kind: TurnKind.completed, text: 'fallback');

  @override
  Future<void> cancel(String sessionId) async {}

  @override
  Stream<CollabTurnEvent> streamTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  }) async* {
    for (final event in events) {
      yield event;
    }
  }
}

void main() {
  test('第二次尝试：label 讲清「正在重试」，不装成从头思考', () {
    final retry = CollabActivity(
      phase: CollabActivityPhase.thinking,
      attempt: 2,
      totalAttempts: 2,
      startedAt: DateTime(2026, 11, 30, 11, 0),
    );
    expect(retry.isRetry, isTrue);
    expect(retry.label, contains('第一次请求超时，正在重试（2/2）'));
    expect(retry.label, contains('正在思考'));

    final first = CollabActivity(
      phase: CollabActivityPhase.thinking,
      attempt: 1,
      totalAttempts: 2,
      startedAt: DateTime(2026, 11, 30, 11, 0),
    );
    expect(first.isRetry, isFalse);
    expect(first.label, isNot(contains('重试')));
  });

  test('runTurnObserved：传入的总起点原样透传，attempt 也透传', () async {
    final startedAt = DateTime(2026, 11, 30, 11, 0);
    final seen = <CollabActivity>[];
    final driver = _StreamingFake(const [
      CollabTurnStage('thinking'),
      CollabTurnDone(TurnOutcome(kind: TurnKind.completed, text: '答案')),
    ]);

    final outcome = await runTurnObserved(
      driver: driver,
      sessionId: 's1',
      text: '问题',
      timeout: const Duration(seconds: 5),
      onActivity: seen.add,
      startedAt: startedAt,
      attempt: 2,
      totalAttempts: 2,
    );

    expect(outcome.kind, TurnKind.completed);
    expect(seen, isNotEmpty);
    // 收尾的那份 activity 也要带着累计起点与尝试序号，界面才不至于归零。
    final last = seen.last;
    expect(last.startedAt, startedAt);
    expect(last.attempt, 2);
    expect(last.totalAttempts, 2);
  });

  test('不传总起点时退回调用时刻，仍是合法行为（单次调用）', () async {
    final seen = <CollabActivity>[];
    final driver = _StreamingFake(const [
      CollabTurnStage('thinking'),
      CollabTurnDone(TurnOutcome(kind: TurnKind.completed, text: '答案')),
    ]);

    await runTurnObserved(
      driver: driver,
      sessionId: 's1',
      text: '问题',
      timeout: const Duration(seconds: 5),
      onActivity: seen.add,
    );

    expect(seen.last.startedAt, isNotNull);
    expect(seen.last.attempt, 1);
    expect(seen.last.totalAttempts, 1);
    expect(seen.last.isRetry, isFalse);
  });
}
