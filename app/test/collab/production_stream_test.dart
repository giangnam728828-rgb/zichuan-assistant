// 生产适配器的真实流式链路（V5.0.1 · 阶段 D）。
//
// 以前的 `v43_stream_activity_test` / `v46_stream_order_test` 直接把
// `CollabTurnText` 喂给缓冲层——那只能证明「缓冲层会拼接」，不能证明
// `DshCollabDriver.streamTurn` 真的把 Host 的 `assistant/chunk` 翻译成了
// 正文增量。这里用真实的 [DshCollabDriver]，只把 `DshClient.watch` 换成
// 脚本化的事件流，走完：
//
//   start → 多个 text delta → 完整 assistant/message → turn/end
//
// 断言的是「delta 到达时、这一轮结束之前，缓冲里已经有部分正文」，
// 以及终稿校准是**替换**而不是再追加一份。

import 'dart:async';

import 'package:dsh_app/collab/collab_activity.dart';
import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/council/collab_orchestrator.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只有 `watch` / `prompt` 被用到的假客户端；其余端点不走网络。
final class _FakeClient extends DshClient {
  _FakeClient(this.incoming) : super.withCarrier(_StubCarrier());

  final Stream<DshEvent> incoming;
  final prompts = <String>[];

  @override
  Stream<DshEvent> watch(String sessionId, {WatchOptions options = const WatchOptions()}) => incoming;

  @override
  Future<String> prompt(
    String sessionId,
    String text, {
    List<PromptImage> images = const [],
    List<String> fileReceiptIds = const [],
    String? requestId,
    PromptMode mode = PromptMode.queue,
    String? timeZone,
  }) async {
    prompts.add(text);
    return 'r1';
  }
}

/// 最小 carrier：这个测试不发 RPC。
final class _StubCarrier extends DshCarrier {
  @override
  String get kind => 'memory';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async =>
      RpcError(DshRemoteException('gateway/invocation-unavailable', 'no $endpoint'));

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => throw UnsupportedError('no streams');

  @override
  Future<void> close() async {}
}

SessionSnapshotEvent _snapshot({int cursor = 10}) => SessionSnapshotEvent.fromJson('s1', {
  'header': {'id': 's1'},
  'cursor': cursor,
  'records': [],
  'projections': {},
});

AssistantStreamStarted _start(String attempt, {int after = 11}) =>
    AssistantStreamStarted(attempt, 0, turn: 1, step: 1, startedAfterSeq: after);

AssistantChunkEvent _delta(String attempt, int index, String text) => AssistantChunkEvent(
  attempt,
  1 + index,
  index: index,
  time: DateTime(2026, 11, 29, 12),
  chunk: TextDeltaChunk(0, text),
);

AssistantMessageEvent _full(String text, {int seq = 40}) => AssistantMessageEvent(
  seq,
  DateTime(2026, 11, 29, 12),
  const {},
  turn: 1,
  step: 1,
  message: Message(
    id: 'm1',
    role: MessageRole.assistant,
    parts: [TextPart(text)],
    source: const MessageSource('assistant', {}),
  ),
);

TurnEndedEvent _end({int seq = 41, String reason = 'completed'}) =>
    TurnEndedEvent(seq, DateTime(2026, 11, 29, 12), const {}, turn: 1, reason: TurnEndReason(reason));

void main() {
  test('生产驱动：start → 多个 delta → 完整消息 → end，正文逐段到达', () async {
    final events = StreamController<DshEvent>.broadcast();
    addTearDown(events.close);
    final driver = DshCollabDriver(_FakeClient(events.stream));

    final seen = <CollabTurnEvent>[];
    final texts = <String>[];
    final done = Completer<TurnOutcome>();
    final sub = driver.streamTurn('s1', '写点东西').listen((event) {
      seen.add(event);
      if (event is CollabTurnText) texts.add(event.delta);
      if (event is CollabTurnDone) done.complete(event.outcome);
    });
    addTearDown(sub.cancel);

    events.add(_snapshot());
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect((driver as Object), isNotNull);

    events.add(_start('a1'));
    events.add(_delta('a1', 0, '先看'));
    events.add(_delta('a1', 1, '灰度数据，'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // delta 已经到了，这一轮还没结束：正文必须是「部分」而不是等终稿。
    expect(texts, ['先看', '灰度数据，'], reason: '每个 text delta 都要当场翻译成正文增量');

    events.add(_full('先看灰度数据，再决定。'));
    events.add(_end());
    final outcome = await done.future;

    expect(outcome.kind, TurnKind.completed);
    expect(outcome.text, '先看灰度数据，再决定。');
    // 终稿是 replace（不是再拼一段）：最终正文里不会出现重复前缀。
    expect(texts.last, '先看灰度数据，再决定。');
    expect(texts.join(), isNot(contains('先看先看')), reason: '终稿校准不能把增量再追加一遍');
  });

  test('旧 attempt 的历史增量被过滤，只认本轮 attempt', () async {
    final events = StreamController<DshEvent>.broadcast();
    addTearDown(events.close);
    final driver = DshCollabDriver(_FakeClient(events.stream));

    final texts = <String>[];
    final done = Completer<TurnOutcome>();
    final sub = driver.streamTurn('s1', '再来一次').listen((event) {
      if (event is CollabTurnText) texts.add(event.delta);
      if (event is CollabTurnDone) done.complete(event.outcome);
    });
    addTearDown(sub.cancel);

    // 基线 = 20：旧 attempt（startedAfterSeq 5）属于上一轮。
    events.add(_snapshot(cursor: 20));
    await Future<void>.delayed(const Duration(milliseconds: 120));

    events.add(_start('old', after: 5));
    events.add(_delta('old', 0, '上一轮的正文'));
    events.add(_start('new', after: 21));
    events.add(_delta('new', 0, '这一轮的正文'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(texts, ['这一轮的正文'], reason: '回放的旧增量不能混进本轮');

    events.add(_full('这一轮的正文'));
    events.add(_end());
    final outcome = await done.future;
    expect(outcome.text, '这一轮的正文');
  });

  test('runTurnObserved：缓冲层在 done 之前就能给出部分正文', () async {
    final events = StreamController<DshEvent>.broadcast();
    addTearDown(events.close);
    final driver = DshCollabDriver(_FakeClient(events.stream));

    final activities = <CollabActivity>[];
    final running = runTurnObserved(
      driver: driver,
      sessionId: 's1',
      text: '写点东西',
      timeout: const Duration(seconds: 5),
      onActivity: activities.add,
      throttle: const Duration(milliseconds: 8),
    );

    events.add(_snapshot());
    await Future<void>.delayed(const Duration(milliseconds: 120));
    events.add(_start('a1'));
    events.add(_delta('a1', 0, '第一段'));
    await Future<void>.delayed(const Duration(milliseconds: 40));

    // 只到了一段：activity 里已经有它，且这一轮还没结束。
    expect(
      activities.where((a) => a.phase == CollabActivityPhase.replying && a.text == '第一段'),
      isNotEmpty,
      reason: '首个 delta 之后页面就该看到部分正文',
    );

    events.add(_delta('a1', 1, '第二段'));
    events.add(_full('第一段第二段'));
    events.add(_end());
    final outcome = await running;

    expect(outcome.kind, TurnKind.completed);
    expect(outcome.text, '第一段第二段');
    // 终稿校准之后，最后一份 activity 是完整正文，且没有重复。
    expect(activities.last.text, '第一段第二段');
    expect(activities.last.phase, CollabActivityPhase.done);
  });

  test('诊断：记录本轮真实事件计数与首个正文时间，不含正文', () async {
    final events = StreamController<DshEvent>.broadcast();
    addTearDown(events.close);
    final driver = DshCollabDriver(_FakeClient(events.stream));

    final reports = <CollabStreamDiagnostics>[];
    DshCollabDriver.onDiagnostics = reports.add;
    addTearDown(() => DshCollabDriver.onDiagnostics = null);

    final done = Completer<TurnOutcome>();
    final sub = driver.streamTurn('s1', '写点东西').listen((event) {
      if (event is CollabTurnDone) done.complete(event.outcome);
    });
    addTearDown(sub.cancel);

    events.add(_snapshot());
    await Future<void>.delayed(const Duration(milliseconds: 120));
    events.add(_start('a1'));
    events.add(
      AssistantChunkEvent('a1', 12, index: 0, time: DateTime(2026, 11, 29, 12), chunk: ReasoningDeltaChunk(0, '先想')),
    );
    events.add(_delta('a1', 0, '先看'));
    events.add(_delta('a1', 1, '灰度数据，'));
    events.add(_full('先看灰度数据，再决定。'));
    events.add(_end());
    await done.future;
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(reports, hasLength(1), reason: '一轮只回调一次诊断');
    final diag = reports.single;
    expect(diag.attemptId, 'a1');
    expect(diag.started, 1, reason: '本轮确实收到了 AssistantStreamStarted');
    expect(diag.chunks, 3, reason: '两个正文增量 + 一个思考增量');
    expect(diag.textDeltas, 2);
    expect(diag.thoughtDeltas, 1);
    expect(diag.fullMessages, 1);
    expect(diag.firstTextMs, isNotNull, reason: '第一个正文 delta 的时间必须记下来');
    expect(diag.replaced, isTrue, reason: '终稿与已流出的增量不一致时算替换');

    // 诊断只允许出现计数与时间：正文一个字都不能带出去。
    final text = diag.toString();
    for (final leaked in ['先看', '灰度数据', '再决定', '先想']) {
      expect(text, isNot(contains(leaked)), reason: '诊断日志不能包含消息正文：$leaked');
    }
    expect(text, contains('started=1'));
    expect(text, contains('text=2'));
  });

  test('没有流式事件时：只有终稿，不伪造增量', () async {
    final events = StreamController<DshEvent>.broadcast();
    addTearDown(events.close);
    final driver = DshCollabDriver(_FakeClient(events.stream));

    final texts = <String>[];
    final done = Completer<TurnOutcome>();
    final sub = driver.streamTurn('s1', '写点东西').listen((event) {
      if (event is CollabTurnText) texts.add(event.delta);
      if (event is CollabTurnDone) done.complete(event.outcome);
    });
    addTearDown(sub.cancel);

    events.add(_snapshot());
    await Future<void>.delayed(const Duration(milliseconds: 120));
    // 模型只给完整消息（没有 AssistantStreamStarted / chunk）。
    events.add(_full('整段答案'));
    events.add(_end());
    final outcome = await done.future;

    expect(outcome.text, '整段答案');
    // 一条 replace 的终稿，不是把整段拆成一串假增量。
    expect(texts, ['整段答案']);
  });
}
