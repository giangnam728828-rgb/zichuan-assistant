// 一轮执行过程中的「现在在干什么」。
//
// 议会与团队都按席位/队友各存一份，互不串线。内容只来自 Host 的真实事件：
// assistant-stream 的正文增量、reasoning 增量、tool/call 的工具名、
// tool/result 的结果、turn/end 的收尾；没有拿到就直接说「正在思考」，绝不
// 编造进度或推理正文。
//
// v4.3 · P0-C：这里补齐三件与普通聊天对齐的事——
// 1. 正文三种到达方式都接住：逐段增量、只有完整消息、两者都有。完整消息是
//    「替换」而不是「再追加一遍」，收尾时再用终稿校准一次。
// 2. 思考不再是空标记：与普通聊天同源的 reasoning 增量累积进
//    [CollabActivity.reasoning]，界面用同一个 ThinkingPill 渲染。
// 3. 工具调用按 callId 记录真实名称与真实结果（完成/失败 + 错误原因），
//    界面按成员各画各的行。
//
// v5.0.5 · P0 · 4：这里**不再有固定 Timer 节流**。
//
// 以前这里有一层 40ms 合并、议会/团队页又各有一层 32ms Timer：正文最多
// 25 次/秒上屏，120Hz 屏幕也只能按 25Hz 跳。现在数据到达立刻落缓冲并通知
// 界面，由界面唯一的一层「帧同步合并器」按屏幕帧合并；同一帧内多少条 delta
// 都只触发一次重建。数据层永不丢字，也不再自己造一个假帧时钟。

import 'dart:async';

import '../council/collab_models.dart';
import '../council/collab_orchestrator.dart';

/// 一位成员一轮的链路计数（V5.0.5 · P0 · 3.2）。
///
/// 只有次数、长度与时间，不含正文、提示词或工具凭据：可以直接写日志。
/// 每个席位各有一份，互不串线。
final class CollabStreamStats {
  const CollabStreamStats({
    this.attemptId = '',
    this.started = 0,
    this.textDeltas = 0,
    this.thoughtDeltas = 0,
    this.toolCalls = 0,
    this.toolFailures = 0,
    this.finalReasoningPart = false,
    this.reasoningChars = 0,
    this.firstTextMs,
    this.replacedFinalText = false,
  });

  /// Host 真正开始的 attempt（空 = 没收到 `AssistantStreamStarted`）。
  final String attemptId;

  /// 收到几次 `AssistantStreamStarted`。
  final int started;

  /// 正文 / reasoning 增量个数。
  final int textDeltas;
  final int thoughtDeltas;

  /// 工具调用次数与其中失败的次数。
  final int toolCalls;
  final int toolFailures;

  /// 终稿消息里是否带 `ReasoningPart`。
  final bool finalReasoningPart;

  /// 思考正文最终字符数（只用来判断「有没有内容」）。
  final int reasoningChars;

  /// 第一个正文增量距本轮开始的毫秒数；没收到为 null。
  final int? firstTextMs;

  /// 终稿与已经流出来的增量是否不一致（发生了替换校准）。
  final bool replacedFinalText;

  CollabStreamStats copyWith({
    String? attemptId,
    int? started,
    int? textDeltas,
    int? thoughtDeltas,
    int? toolCalls,
    int? toolFailures,
    bool? finalReasoningPart,
    int? reasoningChars,
    int? firstTextMs,
    bool? replacedFinalText,
  }) => CollabStreamStats(
    attemptId: attemptId ?? this.attemptId,
    started: started ?? this.started,
    textDeltas: textDeltas ?? this.textDeltas,
    thoughtDeltas: thoughtDeltas ?? this.thoughtDeltas,
    toolCalls: toolCalls ?? this.toolCalls,
    toolFailures: toolFailures ?? this.toolFailures,
    finalReasoningPart: finalReasoningPart ?? this.finalReasoningPart,
    reasoningChars: reasoningChars ?? this.reasoningChars,
    firstTextMs: firstTextMs ?? this.firstTextMs,
    replacedFinalText: replacedFinalText ?? this.replacedFinalText,
  );
}

/// 跑一轮，同时把真实过程回调出去；返回终稿。
///
/// 驱动支持 [CollabStreamingDriver] 时逐事件转发；不支持的假驱动退回一次性
/// `runTurn`，只在结束时给一个终态。
///
/// [onTrace] 在这一轮收尾时给出**最终**的一份过程快照（含完整 reasoning、
/// 工具轨迹与终稿），供编排器落盘；过程中间的回调只用于界面，不写盘。
Future<TurnOutcome> runTurnObserved({
  required CollabSessionDriver driver,
  required String sessionId,
  required String text,
  required Duration timeout,
  required void Function(CollabActivity activity) onActivity,
  List<CollabAttachment> attachments = const [],
  void Function(CollabActivity activity)? onTrace,
  void Function(CollabStreamStats stats)? onStats,
  DateTime? startedAt,
  int attempt = 1,
  int totalAttempts = 1,
}) async {
  final now = DateTime.now();
  // 这一轮的总起点：重试时由调用方把同一次请求的第一次起点传进来，
  // 「已等待 N 秒」才累计而不是每试一次归零（V5.0.2 · P1 · 6）。
  final turnStart = startedAt ?? now;
  final streaming = driver is CollabStreamingDriver ? driver as CollabStreamingDriver : null;
  if (streaming == null) {
    final outcome = await driver.runTurn(sessionId, text, timeout: timeout, attachments: attachments);
    final activity = CollabActivity(
      phase: outcome.isCompleted ? CollabActivityPhase.done : CollabActivityPhase.failed,
      text: outcome.text,
      at: now,
      startedAt: turnStart,
      attempt: attempt,
      totalAttempts: totalAttempts,
    );
    onActivity(activity);
    onTrace?.call(activity);
    onStats?.call(const CollabStreamStats());
    return outcome;
  }

  final completer = Completer<TurnOutcome>();
  var phase = CollabActivityPhase.thinking;
  var detail = '';
  var thoughtSummary = '';
  var reasoning = '';
  var toolName = '';
  var toolStatus = '';
  var buffer = StringBuffer();
  var tools = const <CollabToolStep>[];
  var attemptId = '';
  var closed = false;
  // 链路计数：只数次数与长度，不留正文（V5.0.5 · P0 · 3.2）。
  var stats = const CollabStreamStats();

  /// 上一次发出去的阶段名（用来吃掉完全重复的阶段事件）。
  var lastStage = '';

  CollabActivity snapshot() => CollabActivity(
    phase: phase,
    detail: detail,
    text: buffer.toString(), // 只有回答正文
    attemptId: attemptId,
    thoughtSummary: thoughtSummary, // 只有公开摘要
    reasoning: reasoning, // 与普通聊天同源的思考正文
    tools: tools, // 真实工具轨迹
    toolName: toolName,
    toolStatus: toolStatus,
    at: DateTime.now(),
    startedAt: turnStart, // 跨重试累计的起点，不是每次调用重新计时
    attempt: attempt,
    totalAttempts: totalAttempts,
  );

  /// 立即把最新缓冲交给界面。没有节流：界面自己做帧同步合并。
  void flush() {
    if (closed) return;
    onActivity(snapshot());
  }

  /// 工具状态按 callId 就地更新：同一次调用只占一行，状态从「执行中」走到
  /// 「完成/失败」，不会一调用就多出一串重复行。
  void applyTool(CollabTurnStage stage) {
    final name = stage.detail.trim();
    final id = stage.toolId.isNotEmpty ? stage.toolId : 'tool-${tools.length}';
    final status = stage.failed
        ? CollabToolStatus.failed
        : switch (stage.toolStatus) {
            '完成' => CollabToolStatus.done,
            '失败' => CollabToolStatus.failed,
            _ => CollabToolStatus.calling,
          };
    final index = tools.indexWhere((step) => step.id == id);
    final stamp = DateTime.now();
    if (index < 0) {
      // 名字为空（只有结果没有调用）时不凭空造一行。
      if (name.isEmpty && status != CollabToolStatus.failed) return;
      tools = [
        ...tools,
        CollabToolStep(
          id: id,
          name: name.isEmpty ? '工具' : name,
          status: status,
          detail: stage.failed ? name : '',
          arguments: stage.arguments,
          result: stage.result,
          startedAt: stamp,
          endedAt: status == CollabToolStatus.calling ? null : stamp,
        ),
      ];
    } else {
      final current = tools[index];
      tools = [
        for (var i = 0; i < tools.length; i++)
          if (i == index)
            current.copyWith(
              // 名称只由 tool/call 事件确定；结果事件带的是错误原因，绝不覆盖名字。
              name: current.name,
              status: status,
              detail: stage.failed ? name : '',
              // 入参只认调用事件、返回只认结果事件；后到的空值不覆盖已有内容。
              arguments: stage.arguments.isEmpty ? current.arguments : stage.arguments,
              result: stage.result.isEmpty ? current.result : stage.result,
              endedAt: status == CollabToolStatus.calling ? current.endedAt : (current.endedAt ?? stamp),
            )
          else
            tools[i],
      ];
    }
    final step = tools[index < 0 ? tools.length - 1 : index];
    toolName = step.name;
    toolStatus = step.status.label;
    phase = CollabActivityPhase.tool;
  }

  void settle(TurnOutcome outcome) {
    if (completer.isCompleted) return;
    phase = outcome.isCompleted ? CollabActivityPhase.done : CollabActivityPhase.failed;
    // 终稿校准：模型可能先给增量、最后给一份完整消息（或修正前文）。
    // 有终稿就以终稿为准，且是**替换**，绝不再追加一份；终稿为空时保留
    // 已经正确显示出来的正文，不能被空串抹掉。
    final finalText = outcome.text.trim();
    if (finalText.isNotEmpty && finalText != buffer.toString().trim()) {
      // 走到这里说明最后一条完整消息与逐段拼出来的正文不一致（例如模型
      // 改了措辞）。用完整消息校准一次，避免界面同时存在两份。
      buffer = StringBuffer(finalText);
      stats = stats.copyWith(replacedFinalText: true);
    }
    // 收尾时把还挂着的工具收住：这一轮结束了，不该有一条永远「执行中」。
    if (tools.any((s) => s.status == CollabToolStatus.calling)) {
      tools = [
        for (final step in tools)
          if (step.status == CollabToolStatus.calling) step.copyWith(status: CollabToolStatus.done) else step,
      ];
      final last = tools.isEmpty ? null : tools.last;
      if (last != null) {
        toolName = last.name;
        toolStatus = last.status.label;
      }
    }
    flush();
    onTrace?.call(snapshot());
    onStats?.call(stats.copyWith(reasoningChars: reasoningCharsOf(reasoning)));
    completer.complete(outcome);
  }

  final sub = streaming
      .streamTurn(sessionId, text, timeout: timeout, attachments: attachments)
      .listen(
        (event) {
          switch (event) {
            case CollabTurnStarted(attemptId: final startedAttempt):
              attemptId = startedAttempt;
              stats = stats.copyWith(attemptId: startedAttempt, started: stats.started + 1);
              phase = CollabActivityPhase.thinking;
              flush();
            case final CollabTurnStage stage:
              detail = stage.detail;
              // 摘要只接受提供方明确公开的那一份。
              if (stage.summary.isNotEmpty) thoughtSummary = stage.summary;
              if (stage.stage == 'tool') {
                if (stage.arguments.isNotEmpty || stage.toolStatus == '执行中') {
                  stats = stats.copyWith(toolCalls: stats.toolCalls + 1);
                }
                if (stage.failed) stats = stats.copyWith(toolFailures: stats.toolFailures + 1);
                applyTool(stage);
              } else {
                // 阶段没变、也没带新信息：不必打断正在排队的正文刷新。
                // 但**第一次**进入某个阶段一定要发（初始 phase 也是 thinking，
                // 不看名字的话第一条「开始思考」会被自己吃掉）。
                final repeat = stage.stage == lastStage && stage.detail.isEmpty && stage.summary.isEmpty;
                lastStage = stage.stage;
                if (repeat) break;
                phase = switch (stage.stage) {
                  'replying' => CollabActivityPhase.replying,
                  _ => CollabActivityPhase.thinking,
                };
                // 回到思考态时把工具那一行收住：工具已经结束，不该还挂着
                // 「正在调用」。已完成/失败的真实结论留在 tools 里。
                if (phase == CollabActivityPhase.thinking && tools.any((s) => s.status == CollabToolStatus.calling)) {
                  tools = [
                    for (final step in tools)
                      if (step.status == CollabToolStatus.calling)
                        step.copyWith(status: CollabToolStatus.done)
                      else
                        step,
                  ];
                  final last = tools.isEmpty ? null : tools.last;
                  if (last != null) {
                    toolName = last.name;
                    toolStatus = last.status.label;
                  }
                }
              }
              // 阶段变化不节流：工具/思考只来一两次，漏了界面就停在上一句。
              flush();
            case CollabTurnThought(:final text, :final fromMessage):
              if (text == reasoning) break;
              if (fromMessage) {
                stats = stats.copyWith(finalReasoningPart: true);
              } else {
                stats = stats.copyWith(thoughtDeltas: stats.thoughtDeltas + 1);
              }
              // 先落缓冲，再谈通知：任何合并都不能吃掉思考正文。
              reasoning = text;
              // 思考正文到达时只在还没有正文的情况下切回思考态：正文已经
              // 开始写了就不该把状态倒回去。
              if (buffer.isEmpty) phase = CollabActivityPhase.thinking;
              flush();
            case CollabTurnText(:final delta, :final replace):
              if (replace) {
                if (delta.trim().isEmpty) break;
                buffer = StringBuffer(delta);
              } else {
                if (stats.firstTextMs == null) {
                  stats = stats.copyWith(firstTextMs: DateTime.now().difference(turnStart).inMilliseconds);
                }
                stats = stats.copyWith(textDeltas: stats.textDeltas + 1);
                buffer.write(delta);
              }
              phase = CollabActivityPhase.replying;
              flush();
            case CollabTurnDone(:final outcome):
              settle(outcome);
          }
        },
        onError: (Object error) => settle(TurnOutcome(kind: TurnKind.failed, error: '$error')),
        onDone: () {
          if (!completer.isCompleted) {
            settle(const TurnOutcome(kind: TurnKind.failed, error: '过程流断开了'));
          }
        },
      );

  try {
    return await completer.future.timeout(
      timeout + const Duration(seconds: 5),
      onTimeout: () {
        phase = CollabActivityPhase.failed;
        flush();
        onStats?.call(stats.copyWith(reasoningChars: reasoningCharsOf(reasoning)));
        return const TurnOutcome(kind: TurnKind.failed, error: '这一轮超时了');
      },
    );
  } finally {
    closed = true;
    await sub.cancel();
  }
}

/// 只看长度，不带走正文。
int reasoningCharsOf(String text) => text.length;
