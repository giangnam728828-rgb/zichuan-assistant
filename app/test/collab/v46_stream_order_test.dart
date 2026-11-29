// v4.6 · P0-2：流式事件顺序与「尾随刷新」。
//
// 这一组测试专门盯住录屏里那个现象：**内容要等这一轮结束才出现**。
//
// 根因不是 UI，是节流：阶段事件走「立即刷新」并把 lastEmit 一起刷新，紧跟
// 在它后面的第一个正文/思考增量就被 90ms 窗口吃掉；丢掉之后没有补发，于是
// 缓冲里其实已经有字，界面却停在上一句。
//
// 这里用**真实计时**的假驱动（不是 fakeAsync）：事件之间隔开一段时间，断言
// 「在一轮结束之前」界面就已经拿到内容。

import 'dart:async';

import 'package:dsh_app/collab/collab_activity.dart';
import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/council/collab_orchestrator.dart';
import 'package:flutter_test/flutter_test.dart';

/// 手动投喂事件的驱动：测试自己决定什么时候来什么。
final class _Live implements CollabSessionDriver, CollabStreamingDriver {
  final _events = StreamController<CollabTurnEvent>();

  void add(CollabTurnEvent event) => _events.add(event);

  Future<void> close() => _events.close();

  @override
  Future<String> openSession(SeatSpec seat, {String? workspaceId}) async => 's1';

  @override
  Future<TurnOutcome> runTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  }) async => const TurnOutcome(kind: TurnKind.completed, text: '');

  @override
  Future<void> cancel(String sessionId) async {}

  @override
  Stream<CollabTurnEvent> streamTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  }) => _events.stream;
}

/// 一帧多一点：够节流窗口到期，又不至于让测试变慢。
const _settle = Duration(milliseconds: 130);

void main() {
  test('思考→工具→正文：每一段都在 done 之前到达界面', () async {
    final driver = _Live();
    final seen = <CollabActivity>[];
    final turn = runTurnObserved(
      driver: driver,
      sessionId: 's1',
      text: '查一下',
      timeout: const Duration(seconds: 5),
      onActivity: seen.add,
    );

    driver.add(const CollabTurnStage('thinking'));
    driver.add(const CollabTurnThought('正在分析用户的问题'));
    await Future<void>.delayed(_settle);
    expect(seen.last.reasoning, '正在分析用户的问题', reason: '思考正文不能等 done');
    expect(seen.last.phase, CollabActivityPhase.thinking);

    // 第二个思考增量：累积，不覆盖。
    driver.add(const CollabTurnThought('正在分析用户的问题，准备查找相关资料'));
    await Future<void>.delayed(_settle);
    expect(seen.last.reasoning, contains('准备查找相关资料'));

    // 工具：调用 → 结果，同一行就地更新。
    driver.add(const CollabTurnStage('tool', detail: 'web_search', toolId: 'c1', toolStatus: '执行中', arguments: '{"q":"x"}'));
    await Future<void>.delayed(_settle);
    expect(seen.last.tools, hasLength(1));
    expect(seen.last.tools.single.name, 'web_search');
    expect(seen.last.tools.single.status, CollabToolStatus.calling);
    expect(seen.last.tools.single.arguments, '{"q":"x"}', reason: '真实参数要带上');
    expect(seen.last.phase, CollabActivityPhase.tool);

    driver.add(const CollabTurnStage('tool', detail: 'web_search', toolId: 'c1', toolStatus: '完成', result: '三条结果'));
    await Future<void>.delayed(_settle);
    expect(seen.last.tools, hasLength(1), reason: '同一个 callId 不该变成两行');
    expect(seen.last.tools.single.status, CollabToolStatus.done);
    expect(seen.last.tools.single.name, 'web_search', reason: '结果事件不能改写工具名');
    expect(seen.last.tools.single.result, '三条结果');

    // 正文逐段进来：每段都要真的到界面，不能等 done。
    driver.add(const CollabTurnStage('replying'));
    driver.add(const CollabTurnText('第一段'));
    await Future<void>.delayed(_settle);
    expect(seen.last.text, '第一段');
    expect(seen.last.phase, CollabActivityPhase.replying);

    driver.add(const CollabTurnText('第二段'));
    driver.add(const CollabTurnText('第三段'));
    await Future<void>.delayed(_settle);
    expect(seen.last.text, '第一段第二段第三段', reason: '合并通知可以，丢字不行');

    driver.add(const CollabTurnDone(const TurnOutcome(kind: TurnKind.completed, text: '第一段第二段第三段')));
    final outcome = await turn;
    expect(outcome.isCompleted, isTrue);
    expect(seen.last.text, '第一段第二段第三段', reason: '终稿与缓冲一致时不重复追加');
    await driver.close();
  });

  test('只有一个思考增量、后面没有阶段事件：也不能等到结束', () async {
    final driver = _Live();
    final seen = <CollabActivity>[];
    final turn = runTurnObserved(
      driver: driver,
      sessionId: 's1',
      text: '你好',
      timeout: const Duration(seconds: 5),
      onActivity: seen.add,
    );

    driver.add(const CollabTurnStage('thinking'));
    driver.add(const CollabTurnThought('单独一条思考'));
    // 故意什么也不发，只等一个节流窗口。
    await Future<void>.delayed(_settle);
    expect(
      seen.any((a) => a.reasoning.contains('单独一条思考')),
      isTrue,
      reason: '尾随刷新必须在一轮结束前把最后一段送出去',
    );

    driver.add(const CollabTurnDone(const TurnOutcome(kind: TurnKind.completed, text: '')));
    await turn;
    await driver.close();
  });

  test('终稿修正前文：执行全文替换，不重复追加', () async {
    final driver = _Live();
    final seen = <CollabActivity>[];
    final turn = runTurnObserved(
      driver: driver,
      sessionId: 's1',
      text: '你好',
      timeout: const Duration(seconds: 5),
      onActivity: seen.add,
    );

    driver.add(const CollabTurnText('草稿前半'));
    await Future<void>.delayed(_settle);
    driver.add(const CollabTurnText('你好，我是甲。', replace: true));
    await Future<void>.delayed(_settle);
    expect(seen.last.text, '你好，我是甲。');

    driver.add(const CollabTurnDone(const TurnOutcome(kind: TurnKind.completed, text: '你好，我是甲。')));
    await turn;
    expect(seen.last.text, '你好，我是甲。');
    await driver.close();
  });

  test('终稿为空：不能把已经显示出来的正文抹掉', () async {
    final driver = _Live();
    final seen = <CollabActivity>[];
    final turn = runTurnObserved(
      driver: driver,
      sessionId: 's1',
      text: '你好',
      timeout: const Duration(seconds: 5),
      onActivity: seen.add,
    );

    driver.add(const CollabTurnText('已经写出来的正文'));
    await Future<void>.delayed(_settle);
    driver.add(const CollabTurnDone(const TurnOutcome(kind: TurnKind.completed, text: '')));
    await turn;
    expect(seen.last.text, '已经写出来的正文');
    await driver.close();
  });

  test('两位成员同时跑：各自的思考与正文互不串线', () async {
    final a = _Live();
    final b = _Live();
    final seenA = <CollabActivity>[];
    final seenB = <CollabActivity>[];
    final turnA = runTurnObserved(
      driver: a,
      sessionId: 'sa',
      text: '甲',
      timeout: const Duration(seconds: 5),
      onActivity: seenA.add,
    );
    final turnB = runTurnObserved(
      driver: b,
      sessionId: 'sb',
      text: '乙',
      timeout: const Duration(seconds: 5),
      onActivity: seenB.add,
    );

    a.add(const CollabTurnThought('甲的思考'));
    b.add(const CollabTurnThought('乙的思考'));
    a.add(const CollabTurnText('甲的正文'));
    b.add(const CollabTurnText('乙的正文'));
    await Future<void>.delayed(_settle);

    expect(seenA.last.reasoning, '甲的思考');
    expect(seenA.last.text, '甲的正文');
    expect(seenB.last.reasoning, '乙的思考');
    expect(seenB.last.text, '乙的正文');

    a.add(const CollabTurnDone(const TurnOutcome(kind: TurnKind.completed, text: '甲的正文')));
    b.add(const CollabTurnDone(const TurnOutcome(kind: TurnKind.completed, text: '乙的正文')));
    await Future.wait([turnA, turnB]);
    await a.close();
    await b.close();
  });

  test('工具完成状态不会退回「执行中」，收尾也不会留悬空行', () async {
    final driver = _Live();
    final seen = <CollabActivity>[];
    final turn = runTurnObserved(
      driver: driver,
      sessionId: 's1',
      text: '你好',
      timeout: const Duration(seconds: 5),
      onActivity: seen.add,
    );

    driver.add(const CollabTurnStage('tool', detail: 'bash', toolId: 'c1', toolStatus: '执行中'));
    await Future<void>.delayed(_settle);
    // 只给结果、不给「回到思考」：状态必须自己收敛。
    driver.add(const CollabTurnStage('tool', detail: '完成', toolId: 'c1', toolStatus: '完成'));
    await Future<void>.delayed(_settle);
    expect(seen.last.tools.single.status, CollabToolStatus.done);

    // 收尾时还有「执行中」的行也要收住。
    driver.add(const CollabTurnStage('tool', detail: 'read', toolId: 'c2', toolStatus: '执行中'));
    await Future<void>.delayed(_settle);
    driver.add(const CollabTurnDone(const TurnOutcome(kind: TurnKind.completed, text: '好了')));
    await turn;
    expect(seen.last.tools.every((s) => s.status != CollabToolStatus.calling), isTrue);
    await driver.close();
  });

  test('等待秒数来自真实起点，不随增量重置', () async {
    final driver = _Live();
    final seen = <CollabActivity>[];
    final turn = runTurnObserved(
      driver: driver,
      sessionId: 's1',
      text: '你好',
      timeout: const Duration(seconds: 5),
      onActivity: seen.add,
    );

    driver.add(const CollabTurnThought('思考中'));
    await Future<void>.delayed(_settle);
    final startedAt = seen.last.startedAt;
    expect(startedAt, isNotNull, reason: '「已等待 N 秒」要有真实起点');

    driver.add(const CollabTurnText('正文'));
    await Future<void>.delayed(_settle);
    expect(seen.last.startedAt, startedAt, reason: '增量不能把起点往后推');

    driver.add(const CollabTurnDone(const TurnOutcome(kind: TurnKind.completed, text: '正文')));
    await turn;
    await driver.close();
  });
}
