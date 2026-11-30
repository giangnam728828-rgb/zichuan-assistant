// 每位成员的思考展示（V5.0.3 · P1 · 4）。
//
// 三个模拟模型覆盖三种真实到达方式：
// - A：推理增量 + 正文增量（最常见的流式模型）；
// - B：只有正文，完全没有 reasoning；
// - C：没有增量，只在终稿 assistant/message 里带 ReasoningPart。
//
// 锁的是：思考只进这一位自己的活动状态、能落盘、历史重进还在；没有
// reasoning 的模型不会被伪造成「正在思考」；诊断只记计数与状态。

import 'dart:math' as math;
import 'dart:io';

import 'package:dsh_app/collab/collab_activity.dart';
import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/council/collab_orchestrator.dart';
import 'package:dsh_app/council/collab_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// 一位成员的脚本：累计的思考增量、终稿里的思考、正文分段。
final class _Script {
  const _Script({this.thoughts = const [], this.finalReasoning, this.text = '我的答案。', this.textParts = const []});

  /// 逐段到达的 reasoning 增量（未累计，驱动自己累积）。
  final List<String> thoughts;

  /// 终稿 `ReasoningPart` 的内容；没有就 null。
  final String? finalReasoning;

  final String text;
  final List<String> textParts;
}

/// 按席位脚本吐事件的驱动：同时实现一次性与流式两个接口。
final class _ScriptedDriver implements CollabSessionDriver, CollabStreamingDriver {
  _ScriptedDriver(this.scripts);

  /// 席位 id → 脚本。
  final Map<String, _Script> scripts;

  /// 同一时刻正在跑的席位（用来确认仍然严格串行）。
  final active = <String>{};
  int maxConcurrent = 0;
  final calls = <String, int>{};

  @override
  Future<String> openSession(SeatSpec seat, {String? workspaceId}) async => 'sess-${seat.id}';

  @override
  Future<TurnOutcome> runTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  }) async => TurnOutcome(kind: TurnKind.completed, text: '不该走到一次性路径');

  @override
  Future<void> cancel(String sessionId) async {}

  @override
  Stream<CollabTurnEvent> streamTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  }) async* {
    final seatId = sessionId.replaceFirst('sess-', '');
    final script = scripts[seatId] ?? const _Script(text: '主席裁决。');
    calls[seatId] = (calls[seatId] ?? 0) + 1;
    active.add(seatId);
    maxConcurrent = math.max(maxConcurrent, active.length);
    try {
      yield const CollabTurnStage('thinking');
      var reasoning = '';
      for (final delta in script.thoughts) {
        await Future<void>.delayed(Duration.zero);
        reasoning += delta;
        // 与真实驱动一致：每次给的是**累计**的思考正文。
        yield CollabTurnThought(reasoning);
      }
      if (script.finalReasoning case final finalPart?) {
        yield CollabTurnThought(reasoning.isEmpty ? finalPart : '$reasoning$finalPart', fromMessage: true);
      }
      final parts = script.textParts.isEmpty ? [script.text] : script.textParts;
      for (final part in parts) {
        await Future<void>.delayed(Duration.zero);
        yield CollabTurnText(part);
      }
      yield CollabTurnDone(TurnOutcome(kind: TurnKind.completed, text: script.text));
    } finally {
      active.remove(seatId);
    }
  }
}

CouncilSpec _spec({String chairId = 'seat0'}) => CouncilSpec(
  question: '这版要不要上线？',
  seats: const [
    SeatSpec(id: 'seat0', provider: 'p0', model: 'model-a', label: '模型 A'),
    SeatSpec(id: 'seat1', provider: 'p1', model: 'model-b', label: '模型 B'),
    SeatSpec(id: 'seat2', provider: 'p2', model: 'model-c', label: '模型 C'),
  ],
  chairId: chairId,
  mode: CollabMode.quick,
  seatTimeout: const Duration(seconds: 5),
);

void main() {
  late Directory tmp;
  late CollabStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('collab_reasoning');
    store = CollabStore(tmp);
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('三种模型：思考各归各位，能落盘，历史重进还在', () async {
    final driver = _ScriptedDriver({
      // A：推理增量 + 正文，终稿再带一份更完整的推理。
      'seat0': const _Script(thoughts: ['先看灰度', '，再核对回滚方案'], finalReasoning: '。', text: 'A 的答案。'),
      // B：只有正文。
      'seat1': const _Script(text: 'B 的答案。'),
      // C：没有任何增量，只在终稿里给 ReasoningPart。
      'seat2': const _Script(finalReasoning: '终稿里的推理。', text: 'C 的答案。'),
    });
    final reports = <CollabReasoningReport>[];
    final snapshots = <CollabRun>[];
    final o = CollabOrchestrator(
      driver: driver,
      store: store,
      newId: () => 'run1',
      retryDelay: (_, _) => Duration.zero,
      onReasoning: reports.add,
    );
    addTearDown(o.dispose);

    final terminal = o.events.firstWhere((s) => s.phase.isTerminal);
    final sub = o.events.listen(snapshots.add);
    addTearDown(sub.cancel);
    await o.submit(_spec());
    final done = await terminal;

    expect(done.phase, CollabPhase.done);
    // 严格串行：任何时刻只有一位在跑。
    expect(driver.maxConcurrent, 1);

    // A：增量逐段进活动状态，最终随席位落盘。
    final a = done.seatOf('seat0');
    expect(a.reasoning, '先看灰度，再核对回滚方案。');
    // B：没有思考就是没有，不留空壳也不编造。
    expect(done.seatOf('seat1').reasoning, isEmpty);
    // C：终稿里的 ReasoningPart 同样能展示、能落盘。
    expect(done.seatOf('seat2').reasoning, '终稿里的推理。');

    // 诊断：每位一份（主席还有综合那一轮），取每位的第一次。
    CollabReasoningReport first(String seatId) => reports.firstWhere((r) => r.seatId == seatId);
    final reportA = first('seat0');
    expect(reportA.thoughtDeltas, 2);
    expect(reportA.finalReasoningPart, isTrue);
    expect(reportA.reasoningChars, greaterThan(0));
    expect(reportA.activityReasoning, isTrue);
    expect(reportA.persisted, isTrue);
    final reportB = first('seat1');
    expect(reportB.thoughtDeltas, 0);
    expect(reportB.finalReasoningPart, isFalse);
    expect(reportB.reasoningChars, 0);
    expect(reportB.activityReasoning, isFalse);
    expect(reportB.persisted, isFalse);
    final reportC = first('seat2');
    expect(reportC.thoughtDeltas, 0, reason: 'C 没有增量');
    expect(reportC.finalReasoningPart, isTrue, reason: 'C 的思考来自终稿');
    expect(reportC.reasoningChars, greaterThan(0));
    expect(reportC.persisted, isTrue);

    // 诊断是「可粘日志」的：只有计数与状态，没有任何思考正文。
    for (final report in reports) {
      final line = report.summary;
      for (final secret in ['先看灰度', '回滚', '终稿里的推理']) {
        expect(line, isNot(contains(secret)), reason: '诊断不能带出正文：$secret');
      }
      expect(line, contains('deltas='));
    }

    // 过程中也没有串线：B 的活动状态里从没出现过别人的思考。
    for (final run in snapshots) {
      final bLive = run.activity['seat1'];
      if (bLive != null) expect(bLive.reasoning, isEmpty);
      final cLive = run.activity['seat2'];
      if (cLive != null) {
        expect(cLive.reasoning, isNot(contains('灰度')));
      }
    }

    // 重新读盘：历史里仍然能看到 A/C 的思考，B 仍然没有。
    final reloaded = await store.load('run1');
    expect(reloaded, isNotNull);
    expect(reloaded!.seatOf('seat0').reasoning, '先看灰度，再核对回滚方案。');
    expect(reloaded.seatOf('seat1').reasoning, isEmpty);
    expect(reloaded.seatOf('seat2').reasoning, '终稿里的推理。');
  });

  test('推理只在它自己的活动状态里：另一位不会被覆盖', () async {
    final driver = _ScriptedDriver({
      'seat0': const _Script(thoughts: ['甲的推理'], text: '甲的答案。'),
      'seat1': const _Script(finalReasoning: '乙的推理', text: '乙的答案。'),
      'seat2': const _Script(text: '丙的答案。'),
    });
    final o = CollabOrchestrator(
      driver: driver,
      store: store,
      newId: () => 'run1',
      retryDelay: (_, _) => Duration.zero,
    );
    addTearDown(o.dispose);

    final terminal = o.events.firstWhere((s) => s.phase.isTerminal);
    await o.submit(_spec());
    final done = await terminal;

    expect(done.seatOf('seat0').reasoning, '甲的推理');
    expect(done.seatOf('seat1').reasoning, '乙的推理');
    expect(done.seatOf('seat2').reasoning, isEmpty);
  });
}
