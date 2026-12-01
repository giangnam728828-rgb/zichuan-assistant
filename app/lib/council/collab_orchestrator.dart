// 议会/团队的编排内核（C1）：一个可恢复的状态机，不依赖界面存活。
//
// 流程（议会议题）：
//   queued → round1（各席位并发独立作答）→ reviewing（可选：互看匿名
//   答案后修订）→ synthesizing（主席综合出裁决）→ done / cancelled / failed
//
// 三条硬规则：
// 1. 先写盘再执行。所有状态更新走串行队列（[_update]）：读盘上最新快照 →
//    改 → 原子落盘 → 广播。落盘成功后才发下一个请求；进程被杀后
//    [resume] 从盘上的状态继续，已答过的席位不重复提问。
// 2. 手机并发有上限。[CouncilSpec.maxConcurrency] 决定同时在飞的席位数，
//    单席超过 [CouncilSpec.seatTimeout] 记超时，失败重试一次。
// 3. 不设调用次数硬上限（V4.4 · 1.4）。[CollabRun.callsUsed] 只用来展示
//    「这次跑了几次」；正常讨论不会因为一个固定数字被掐断。防止无限循环靠
//    结构本身：单席位最多重试 1 次、返工/追加轮数有上限，且每一轮都落盘。
//
// 这里不碰 Flutter：驱动接口 [CollabSessionDriver] 在生产里由
// [DshCollabDriver]（包 DshClient）实现，测试里由 Fake 实现。

import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:dsh_client/dsh_client.dart';

import '../collab/collab_activity.dart';
import '../collab/collab_intent.dart';
import '../collab/collab_session_book.dart';
import '../collab/model_call_gate.dart';
import '../state/active_work.dart';
import 'collab_models.dart';
import 'council_request.dart';
import 'collab_store.dart';

/// 单次 turn 的收尾方式。
enum TurnKind { completed, aborted, failed }

/// 一次 turn 的结果：终稿文本与用量。
final class TurnOutcome {
  const TurnOutcome({
    required this.kind,
    this.text = '',
    this.tokensIn = 0,
    this.tokensOut = 0,
    this.error,
    this.code = '',
    this.turnKind = '',
  });

  final TurnKind kind;
  final String text;
  final int tokensIn;
  final int tokensOut;
  final String? error;

  /// Host 的结构化错误码（`reason.error.code`）；没有就空着。
  final String code;

  /// Host 的 `reason.kind` 原文（completed / aborted / blocked / …）。
  final String turnKind;

  bool get isCompleted => kind == TurnKind.completed;

  /// 这次收尾的失败分类（V5.0.3 · P0 · 2.2）：给编排器决定重不重试，给界面
  /// 决定显示哪一句话。
  CollabFailure get failure =>
      CollabFailure.of(error: error, code: code, turnKind: turnKind, cancelled: kind == TurnKind.aborted);
}

/// 编排器与模型侧之间的最小接口。
///
/// 生产实现：[DshCollabDriver]。测试实现直接给结果，不经过网络。
abstract interface class CollabSessionDriver {
  /// 为席位开一个子会话并设好模型，返回 sessionId。
  Future<String> openSession(SeatSpec seat, {String? workspaceId});

  /// 在会话里发一条消息，等这一轮结束，返回终稿。
  ///
  /// [timeout] 到点后放弃等待（内部负责取消订阅），由调用方决定怎么记。
  /// [attachments] 与正文一起发给这一位（同一轮的多位成员共享同一份来源）。
  Future<TurnOutcome> runTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  });

  /// 尽量停下会话里正在跑的一轮（取消时用）。
  Future<void> cancel(String sessionId);
}

/// 一轮进行中的真实事件（驱动能吐多少就吐多少，不编）。
sealed class CollabTurnEvent {
  const CollabTurnEvent();
}

/// Host 真正开始了一次 assistant stream（`AssistantStreamStarted`）。
///
/// 与「阶段变成 thinking」区分开：thinking 也可能是本地等待/重试，只有这个
/// 事件能证明模型这一次真的开始产出了（诊断与「正在思考」都据此更新）。
final class CollabTurnStarted extends CollabTurnEvent {
  const CollabTurnStarted(this.attemptId);
  final String attemptId;
}

/// 进入某个阶段：思考 / 调工具 / 开始写正文。`detail` 是真实的工具名等。
final class CollabTurnStage extends CollabTurnEvent {
  const CollabTurnStage(
    this.stage, {
    this.detail = '',
    this.summary = '',
    this.toolStatus = '',
    this.toolId = '',
    this.failed = false,
    this.arguments = '',
    this.result = '',
  });

  /// `thinking` / `tool` / `replying`。
  final String stage;
  final String detail;

  /// 提供方**明确标为用户可见**的思考摘要；原始 reasoning delta 不写这里。
  final String summary;

  /// 工具执行状态（调用中 / 完成 / 失败）。
  final String toolStatus;

  /// 工具调用的 callId：同一次调用的开始与结果靠它对上。
  final String toolId;

  /// 这次工具调用是不是失败了（[detail] 是真实错误）。
  final bool failed;

  /// 工具的真实参数原文（`tool/call` 的 arguments，JSON 字符串）。
  final String arguments;

  /// 工具的真实返回文本（`tool/result` 的正文）。拿不到就空着，不编。
  final String result;
}

/// 这一轮到目前为止的思考正文（与普通聊天同源的 reasoning 增量）。
///
/// 只用于「用户可见的思考」展示：驱动拿不到就一个字都不发，界面只显示
/// 真实的「正在思考」。
final class CollabTurnThought extends CollabTurnEvent {
  const CollabTurnThought(this.text, {this.fromMessage = false});
  final String text;

  /// true 表示这段思考来自终稿里的 `ReasoningPart`（模型没有给增量，只在
  /// 完整消息里带了推理）。诊断要能把「增量」与「终稿补的」分开计数。
  final bool fromMessage;
}

/// 正文增量（逐 token）。只来自 Host 的 assistant-stream。
final class CollabTurnText extends CollabTurnEvent {
  const CollabTurnText(this.delta, {this.replace = false});

  final String delta;

  /// true 表示这是一条**完整消息**（assistant/message 落盘的那一份），
  /// 用来校准/替换前面逐段拼出来的正文，而不是再追加一遍。
  final bool replace;
}

/// 这一轮结束。
final class CollabTurnDone extends CollabTurnEvent {
  const CollabTurnDone(this.outcome);
  final TurnOutcome outcome;
}

/// 能吐实时过程的驱动。生产实现是 [DshCollabDriver]；测试的假驱动不必实现，
/// 编排器会退回 `runTurn`。
abstract interface class CollabStreamingDriver {
  /// 在会话里发一条消息，边跑边吐 [CollabTurnEvent]；最后一条是
  /// [CollabTurnDone]。订阅取消等于放弃等待（不保证停下远端）。
  Stream<CollabTurnEvent> streamTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  });
}

/// 一次流式回合的诊断（V5.0.1 · 阶段 D）。
///
/// 只记计数与时间，**不含任何正文**：粘日志、上报都可以，不会带出用户内容。
/// 用来回答「这一轮到底有没有真流式」：收到几次 start、多少个增量、第一个
/// 正文什么时候到、终稿有没有把增量替换掉。
///
/// 不放 `@immutable`：这个文件刻意不依赖 Flutter，字段全 final 已经够。
class CollabStreamDiagnostics {
  const CollabStreamDiagnostics({
    required this.attemptId,
    required this.started,
    required this.chunks,
    required this.textDeltas,
    required this.thoughtDeltas,
    required this.toolDeltas,
    required this.fullMessages,
    required this.firstTextMs,
    required this.replaced,
    required this.elapsedMs,
  });

  /// 本轮真正在跑的 attempt（空 = Host 没给）。
  final String attemptId;

  /// 收到几次 `AssistantStreamStarted`。
  final int started;

  /// 收到多少个 `AssistantChunkEvent`。
  final int chunks;

  /// 其中正文增量、思考增量、工具增量的个数。
  final int textDeltas;
  final int thoughtDeltas;
  final int toolDeltas;

  /// 收到几条完整 `assistant/message`。
  final int fullMessages;

  /// 第一个正文 delta 距本轮开始的毫秒数；没收到为 null。
  final int? firstTextMs;

  /// 终稿是否替换了已经流出来的增量（内容不一致时为 true）。
  final bool replaced;

  final int elapsedMs;

  @override
  String toString() =>
      'CollabStreamDiagnostics(attempt=$attemptId, started=$started, chunks=$chunks, '
      'text=$textDeltas, thought=$thoughtDeltas, tool=$toolDeltas, full=$fullMessages, '
      'firstTextMs=$firstTextMs, replaced=$replaced, elapsedMs=$elapsedMs)';
}

/// 单个席位崩溃后，这一轮还能不能继续。
enum _SeatCrash { recorded, runGone, storageBroken }

class _Cancelled implements Exception {}

/// 这次运行已经从本地删掉（或不在内存里）：不能再往下执行，也不能把它写回盘。
final class _RunGone implements Exception {
  const _RunGone(this.runId);
  final String runId;

  @override
  String toString() => '运行已删除：$runId';
}

/// 状态落盘失败（磁盘满、权限、目录被移走…）。
///
/// 这时继续执行下一位只会让盘上的快照与真正跑过的席位各说一套，所以整轮
/// 必须明确结束；不能把异常吞掉假装其他成员正常完成（V5.0.5 · P0 · 2.2）。
final class _StorageUnavailable implements Exception {
  const _StorageUnavailable(this.cause);
  final Object cause;

  @override
  String toString() => '状态存储不可用：$cause';
}

/// 议会/团队的编排器。
final class CollabOrchestrator {
  CollabOrchestrator({
    required CollabSessionDriver driver,
    required CollabStore store,
    String Function()? newId,
    DateTime Function()? clock,
    Duration Function(int attempt, TurnOutcome last)? retryDelay,
    Future<void> Function(Duration)? pause,
    this.onSession,
    this.onReasoning,
    this.declaresReasoning,
    ActiveWork? activeWork,
  }) : _activeWork = activeWork,
       _driver = driver,
       _store = store,
       _newId = newId ?? _defaultId,
       _clock = clock ?? DateTime.now,
       _retryDelay = retryDelay ?? _defaultRetryDelay,
       _pause = pause ?? ((d) => Future<void>.delayed(d));

  /// 后台保活租约（V5.0.5 · P0 · 5）；不传就用全局实例。
  final ActiveWork? _activeWork;

  ActiveWork get _work => _activeWork ?? ActiveWork.instance;

  final CollabSessionDriver _driver;
  final CollabStore _store;
  final String Function() _newId;
  final DateTime Function() _clock;

  /// 等驱动退出时的短暂停顿（测试注入成立即返回）。
  final Future<void> Function(Duration) _pause;

  /// 开出一个席位会话时的回调：协作页据此登记，历史列表不再单列这些会话。
  final FutureOr<void> Function(CollabSessionInfo info)? onSession;

  /// 一位成员收尾时的思考链路诊断（V5.0.3 · P1 · 4.1）。
  ///
  /// 只报计数与状态，不含正文：日志里能回答「这一位到底有没有真思考」，
  /// 又不会把用户内容带出去。
  final void Function(CollabReasoningReport report)? onReasoning;

  /// 模型目录是否声明这一位选中的模型支持 reasoning；拿不到目录时返回 null。
  final bool? Function(SeatSpec seat)? declaresReasoning;

  /// 失败重试前的等待：限流给更长的时间，普通错误短等。
  final Duration Function(int attempt, TurnOutcome last) _retryDelay;

  static Duration _defaultRetryDelay(int attempt, TurnOutcome last) {
    final text = (last.error ?? '').toLowerCase();
    final limited =
        text.contains('429') ||
        text.contains('rate') ||
        text.contains('limit') ||
        text.contains('限流') ||
        text.contains('too many');
    if (limited) return attempt <= 1 ? const Duration(seconds: 4) : const Duration(seconds: 8);
    return const Duration(milliseconds: 600);
  }

  final _events = StreamController<CollabRun>.broadcast();
  bool _disposed = false;

  /// 正在驱动中的运行（防止同一 run 被并行驱动两次）。
  final _driving = <String>{};

  /// 正在跑的席位会话（取消时直接停）。
  final _activeSessions = <String>{};

  /// 串行队列：所有状态更新依次执行，避免并发席位互相覆盖。
  Future<void> _queue = Future<void>.value();

  /// 最新快照的内存索引（重启后由 load 补齐）。
  final _latest = <String, CollabRun>{};

  /// 正在被忘掉的运行（会话被删）：驱动循环看到它就收手。
  final _forgetting = <String>{};

  /// 已经忘掉的运行：迟到的 `_update()` 与落盘一律拒绝，被删的议会
  /// 不能再自己把运行文件写回来（V5.0.2 · P0 · 4.4）。
  final _forgotten = <String>{};

  static String _defaultId() => 'c${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  /// 状态流转流：每次落盘成功后发一份新快照，界面只订阅它。
  Stream<CollabRun> get events => _events.stream;

  /// 落盘仓库（界面用它捡回未完成的运行）。
  CollabStore get store => _store;

  /// 提交议题：校验 → 落盘 → 后台驱动。返回初始快照。
  ///
  /// [seedSessions] 是上一轮各席位的子会话 id：带上的话这一轮直接续在同一个
  /// 会话里问，模型自己记得上文（多轮议会靠它，不用把历史塞进提示词）。
  /// [runId] 是**预留的**运行 id：页面可以先生成它、把父会话的回合连同这个
  /// runId 一起落盘，再来提交。这样即使运行立刻开始（甚至瞬间结束），父会话
  /// 记录里也一定找得到对应的 runId，不会出现「run 在盘上、父会话找不到」
  /// 的断层（方案第六部分 · Council 运行关联竞态）。
  Future<CollabRun> submit(
    CouncilSpec spec, {
    Map<String, String> seedSessions = const {},
    List<CollabAttachment> attachments = const [],
    String? runId,
  }) async {
    _validate(spec);
    // v4.3 · P0-A：资料只跟着「明确指代此前内容」的那一句。
    // 问候、闲聊、独立提问即使被调用方塞了资料，也一个字都不进提示词。
    final effective = withGatedContext(spec);
    final now = _clock();
    final id = (runId == null || runId.trim().isEmpty) ? _newId() : runId.trim();
    // 一位成员一个子会话：即使调用方给了重复的 seed（旧数据/恢复快照），
    // 也只让第一位沿用，其余重新开会话——三个席位指向同一个 sessionId
    // 会让它们互相看到对方的上下文（V5.0.5 · P0 · 2.3）。
    final seeds = <String, String>{};
    final claimed = <String>{};
    for (final seat in effective.seats) {
      final seeded = seedSessions[seat.id]?.trim() ?? '';
      if (seeded.isEmpty || !claimed.add(seeded)) continue;
      seeds[seat.id] = seeded;
    }
    final run = CollabRun(
      id: id,
      spec: effective,
      phase: CollabPhase.queued,
      seats: {for (final s in effective.seats) s.id: SeatState(sessionId: seeds[s.id])},
      createdAt: now,
      updatedAt: now,
    );
    await _store.save(run);
    _latest[run.id] = run;
    if (attachments.isNotEmpty) _runAttachments[run.id] = List.unmodifiable(attachments);
    if (!_disposed && !_events.isClosed) _events.add(run);
    _driveLater(run.id);
    return run;
  }

  /// 从盘上恢复；已到终态则原样返回，不再驱动。
  ///
  /// 页面切走再切回来会再调一次：这个 run 如果**正在驱动**，直接把内存里的
  /// 最新快照还回去，不重置席位、也不再起一条驱动循环（同一 run 只驱动一次）。
  Future<CollabRun?> resume(String runId) async {
    if (_driving.contains(runId)) {
      final live = _latest[runId];
      if (live != null) return live;
    }
    // 内存比盘新：所有更新都先写内存再落盘，正在跑的 run 不能被盘上的旧快照
    // 覆盖（否则会把 running 席位重置成 pending，导致同一位被问两次）。
    final memory = _latest[runId];
    final disk = await _store.load(runId);
    final run = switch ((memory, disk)) {
      (final m?, final d?) => m.updatedAt.isBefore(d.updatedAt) ? d : m,
      (final m?, null) => m,
      (null, final d?) => d,
      _ => null,
    };
    if (run == null) return null;
    _latest[run.id] = run;
    if (run.phase.isTerminal) return run;
    // 上次执行到一半被打断：running 的席位保留 sessionId，回到待执行。
    late final CollabRun fixed;
    try {
      fixed = await _update(run.id, (current) {
        var next = current;
        for (final seat in current.spec.seats) {
          final state = current.seatOf(seat.id);
          if (state.status == SeatStatus.running) {
            next = next.withSeat(seat.id, state.copyWith(status: SeatStatus.pending));
          }
        }
        return next;
      });
    } on _RunGone {
      // 读盘与落盘之间会话被删了：这里不再把它建回来。
      return null;
    } on _StorageUnavailable {
      // 落盘失败时盘上仍是上一份完整快照，返回它让界面照实显示；
      // 下一次 resume 还能再试，不要在这里抛给页面。
      return run;
    }
    _driveLater(fixed.id);
    return fixed;
  }

  /// 请求取消：置标志并尝试停下正在跑的会话；驱动循环在下一步收敛。
  Future<void> cancel(String runId) async {
    final current = _latest[runId] ?? await _store.load(runId);
    if (current == null || current.phase.isTerminal) return;
    try {
      await _update(runId, (r) => r.copyWith(cancelRequested: true));
    } on _RunGone {
      return;
    } on _StorageUnavailable {
      // 取消标志写不进去：至少把正在飞的请求停掉，驱动循环会在下一次
      // 状态更新失败时明确结束（不能假装已取消）。
    }
    // 只停这次运行的席位：同一连接上可能还有别的议会在跑，不能一起掐掉。
    final sessions = <String>{
      for (final seat in current.spec.seats)
        if (current.seatOf(seat.id).sessionId case final sid? when sid.isNotEmpty) sid,
    };
    for (final session in sessions.intersection(_activeSessions)) {
      unawaited(_driver.cancel(session).catchError((_) {}));
    }
  }

  /// 忘掉一组运行（议会会话被删时调用，V5.0.2 · P0 · 4.4）。
  ///
  /// 只删会话记录是不够的：正在跑的 run 下一轮 [_update] 会把
  /// `runs/<runId>/run.json` 重新写出来，历史里删掉的议会又带着运行目录
  /// 回来。这里先让驱动收手、取消在飞的席位，再等落盘队列安静，最后才把
  /// 内存与盘上的运行一起清掉；之后任何写入都直接失败。
  Future<void> forgetRuns(Iterable<String> runIds) async {
    final ids = {
      for (final id in runIds)
        if (id.trim().isNotEmpty) id.trim(),
    };
    if (ids.isEmpty) return;
    _forgetting.addAll(ids);
    for (final id in ids) {
      try {
        await cancel(id);
      } on Object {
        // 已到终态、或内存里已经没有它：都不影响删除。
      }
    }
    // 等这次驱动真的退出（有限次；不依赖时钟，也不会被卡死的请求挂住）。
    for (var i = 0; i < 40; i++) {
      if (!ids.any(_driving.contains)) break;
      await _pause(const Duration(milliseconds: 50));
    }
    await _queue;
    // 从这里开始，任何针对这些 id 的 _update() 都不再落盘。
    _forgotten.addAll(ids);
    for (final id in ids) {
      _latest.remove(id);
      _forgetting.remove(id);
      try {
        await _store.delete(id);
      } on Object {
        // 目录删不掉也把内存清干净：这个进程里它不会再被写回。
      }
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await _events.close();
  }

  /// 进程内的最新快照（不读盘）：页面首屏与「切回来」先用它。
  ///
  /// v4.3 · P0-J：切回正在跑的议会时，当前成员、已生成的正文与工具状态
  /// 都在这里，不必等盘上的旧回合读完。
  CollabRun? peek(String runId) => _latest[runId];

  /// 最近一次快照（内存优先，没有则读盘）。
  Future<CollabRun?> snapshot(String runId) async => _latest[runId] ?? await _store.load(runId);

  // ---------------------------------------------------------------------------
  // 串行状态更新

  /// 在串行队列里更新一次运行状态：读最新 → 改 → 落盘 → 广播。
  Future<CollabRun> _update(String runId, CollabRun Function(CollabRun current) mutate) {
    final task = _queue.then((_) async {
      // 会话已经删掉：这一笔不能再落盘，否则运行目录又会被建回来。
      if (_forgotten.contains(runId)) throw _RunGone(runId);
      final current = _latest[runId] ?? await _store.load(runId);
      if (current == null) throw _RunGone(runId);
      final next = mutate(current).copyWith(updatedAt: _clock(), rev: current.rev + 1);
      try {
        await _store.save(next);
      } on Object catch (error) {
        // 落盘失败与「这一位模型失败」是两件事：必须让驱动循环看见并终止，
        // 不能当成普通席位异常继续跑下一位。
        throw _StorageUnavailable(error);
      }
      _latest[runId] = next;
      if (!_disposed && !_events.isClosed) _events.add(next);
      return next;
    });
    _queue = task.then((_) {}, onError: (_) {});
    return task;
  }

  /// 只改内存并广播（实时过程每 90ms 一次，写盘会把并发拖成串行）。
  void _emitLocal(String runId, CollabRun Function(CollabRun current) mutate) {
    final current = _latest[runId];
    if (current == null) return;
    final next = mutate(current);
    _latest[runId] = next;
    if (!_disposed && !_events.isClosed) _events.add(next);
  }

  void _setSeatActivity(String runId, String seatId, CollabActivity activity) {
    _emitLocal(runId, (current) => current.copyWith(activity: {...current.activity, seatId: activity}));
  }

  void _driveLater(String runId) {
    if (_driving.contains(runId)) return;
    _driving.add(runId);
    // 这一轮从开始到收尾都要进程活着：挂一份具名租约，收尾时摘掉
    // （V5.0.5 · P0 · 5）。挂/摘重复调用无副作用，恢复执行不会叠出第二份。
    unawaited(_work.hold('council:$runId'));
    unawaited(
      _drive(runId)
          .catchError((Object e) async {
            // 到这一步说明驱动循环里出现了没有归类的异常（编排器自身的问题）。
            // 先尽量落盘；落不下也必须让内存里的这一轮明确失败——界面上
            // 不能留一条永远「正在运行」的议会（V5.0.5 · P0 · 2.2 · 5）。
            try {
              final latest = await _store.load(runId);
              if (latest != null && !latest.phase.isTerminal) {
                await _update(runId, (r) => r.copyWith(phase: CollabPhase.failed, failure: '内部错误：$e'));
              }
            } on Object {
              _failLocally(runId, '内部错误：$e');
            }
          })
          .whenComplete(() {
            _driving.remove(runId);
            unawaited(_work.release('council:$runId'));
          }),
    );
  }

  /// 盘已经写不进去时的最后一份内存状态：只广播，不再尝试落盘。
  void _failLocally(String runId, String failure) {
    final current = _latest[runId];
    if (current == null || current.phase.isTerminal) return;
    final next = current.copyWith(
      phase: CollabPhase.failed,
      failure: failure,
      updatedAt: _clock(),
      rev: current.rev + 1,
    );
    _latest[runId] = next;
    if (!_disposed && !_events.isClosed) _events.add(next);
  }

  Future<void> _drive(String runId) async {
    try {
      while (true) {
        // 会话在跑的过程中被删了：不再往下走，也不再落盘。
        if (_forgetting.contains(runId)) return;
        final run = _require(runId);
        if (run.cancelRequested) {
          await _transition(runId, CollabPhase.cancelled);
          return;
        }
        switch (run.phase) {
          case CollabPhase.queued:
          case CollabPhase.round1:
            await _roundOne(runId);
          case CollabPhase.reviewing:
            await _review(runId);
          case CollabPhase.verifying:
            await _verify(runId);
          case CollabPhase.synthesizing:
            await _synthesize(runId);
          case CollabPhase.done:
            await _store.writeVerdict(_require(runId));
            return;
          case CollabPhase.cancelled:
          case CollabPhase.failed:
            return;
        }
        if (_require(runId).phase.isTerminal) return;
      }
    } on _Cancelled {
      await _transition(runId, CollabPhase.cancelled);
    } on _RunGone {
      // 会话已删：安静收手，绝不把运行写回来。
      return;
    } on _StorageUnavailable catch (error) {
      // 状态存储坏了：继续跑下去只会让「跑过的席位」与盘上快照对不上。
      // 明确把这一轮标成失败（写不进去就只改内存），不假装其他成员正常。
      try {
        await _update(runId, (r) => r.copyWith(phase: CollabPhase.failed, failure: '$error'));
      } on Object {
        _failLocally(runId, '$error');
      }
    }
  }

  CollabRun _require(String runId) {
    final run = _latest[runId];
    if (run == null) throw StateError('运行不在内存里：$runId');
    return run;
  }

  // ---------------------------------------------------------------------------
  // 第一轮：各席位独立作答

  Future<void> _roundOne(String runId) async {
    if (_require(runId).phase == CollabPhase.queued) {
      await _transition(runId, CollabPhase.round1);
    }
    final run = _require(runId);
    final evidence = run.spec.mode == CollabMode.evidence;
    // 循证：第一轮先问权威席位（主席），其余席位到校验轮再上场。
    //
    // 已答过的席位不再问一次：进程恢复后回到 round1 时，这里只补没跑完的。
    final pending = evidence
        ? [if (!run.seatOf(run.spec.chair.id).isUsable) run.spec.chair]
        : [
            for (final seat in run.spec.seats)
              if (!run.seatOf(seat.id).isUsable) seat,
          ];
    await _eachSeat(
      runId,
      pending,
      (current, seat) => _roundPrompt(current, seat),
      (seat, outcome) => _update(runId, (current) {
        if (outcome.kind != TurnKind.completed) return current;
        final state = current.seatOf(seat.id);
        return current.withSeat(seat.id, state.copyWith(status: SeatStatus.answered, answer: outcome.text.trim()));
      }),
    );
    final latest = _require(runId);
    if (latest.cancelRequested) throw _Cancelled();

    // 循证模式：主席回答之后，其余**每一位已配置并启用的成员**都必须真正
    // 执行自己的校验或简短回应；不能因为这句话「不需要综合」就把整轮标成
    // 完成（V5.0.5 · P0 · 2.1）。
    //
    // 校验轮本身就是「其余席位各自的 turn」，所以这里只负责把它排上；
    // 真正的收尾（done / synthesizing / failed）在校验轮跑完之后决定。
    if (evidence) {
      final rest = [
        for (final seat in latest.spec.seats)
          if (seat.id != latest.spec.chair.id && !latest.seatOf(seat.id).isUsable) seat,
      ];
      if (rest.isEmpty) {
        // 恢复场景：其余席位在上一进程已经跑过，直接按校验轮之后的状态收尾。
        await _finishAfterVerify(runId);
        return;
      }
      await _transition(runId, CollabPhase.verifying);
      return;
    }

    if (latest.answeredCount == 0) {
      // 整轮失败的原因按各席位的真实类别写（V5.0.3 · P0 · 2.1）：以前统一写
      // 「所有席位都没能给出答案」，用户看不出是拦截、缺凭据还是断网。
      await _transition(runId, CollabPhase.failed, failure: latest.roundFailureText);
      return;
    }
    // 社交轮（问候/闲聊/半个字）：各席位回应完就结束，不再让主席写一篇
    // 「结论 / 共识 / 分歧」——那不是用户要的（v4.3 · P0-A · 2.6）。
    if (!CouncilRequestRules.of(latest.spec.question).synthesizes) {
      await _transition(runId, CollabPhase.done);
      return;
    }
    final next = switch (latest.spec.mode) {
      CollabMode.deliberative => CollabPhase.reviewing,
      CollabMode.evidence => CollabPhase.synthesizing, // 上面已提前返回
      CollabMode.quick => CollabPhase.synthesizing,
    };
    await _transition(runId, next);
  }

  // ---------------------------------------------------------------------------
  // 校验轮（循证）：权威首答 + 其余席位校验补漏

  Future<void> _verify(String runId) async {
    final run = _require(runId);
    final authority = run.spec.chair;
    final first = run.seatOf(authority.id).best;
    final social = !CouncilRequestRules.of(run.spec.question).synthesizes;
    final seats = [
      for (final seat in run.spec.seats)
        if (seat.id != authority.id && !run.seatOf(seat.id).isUsable) seat,
    ];
    await _eachSeat(
      runId,
      seats,
      // 主席没有给出首答（失败/超时）或这句只是问候：其余成员按正常问题
      // 独立回答，而不是对着一份空首答「校验」。宁可各自说一句，也不能
      // 把成员跳过去（V5.0.5 · P0 · 2.1 · 2/3）。
      (current, seat) => (first == null || first.isEmpty || social)
          ? _roundPrompt(current, seat)
          : _verifyPrompt(current, seat, first),
      (seat, outcome) => _update(runId, (current) {
        if (outcome.kind != TurnKind.completed) return current;
        final state = current.seatOf(seat.id);
        return current.withSeat(seat.id, state.copyWith(status: SeatStatus.answered, answer: outcome.text.trim()));
      }),
    );
    if (_require(runId).cancelRequested) throw _Cancelled();
    await _finishAfterVerify(runId);
  }

  /// 校验轮之后的收尾：没有可用答案才算整轮失败；社交轮到此结束；
  /// 其余进入主席综合。
  Future<void> _finishAfterVerify(String runId) async {
    final latest = _require(runId);
    if (latest.answeredCount == 0) {
      await _transition(runId, CollabPhase.failed, failure: latest.roundFailureText);
      return;
    }
    if (!CouncilRequestRules.of(latest.spec.question).synthesizes) {
      await _transition(runId, CollabPhase.done);
      return;
    }
    await _transition(runId, CollabPhase.synthesizing);
  }

  List<({String label, String text})> _answers(CollabRun run, {String? exceptId}) => [
    for (final seat in run.spec.seats)
      if (seat.id != exceptId && run.seatOf(seat.id).best?.isNotEmpty == true)
        (label: seat.displayName, text: run.seatOf(seat.id).best!),
  ];

  // ---------------------------------------------------------------------------
  // 审议轮：互看匿名答案后修订

  Future<void> _review(String runId) async {
    final run = _require(runId);
    final seats = [
      for (final seat in run.spec.seats)
        if (run.seatOf(seat.id).isUsable) seat,
    ];
    await _eachSeat(
      runId,
      seats,
      (current, seat) => _reviewPrompt(current, seat),
      (seat, outcome) => _update(runId, (current) {
        if (outcome.kind != TurnKind.completed) return current;
        final state = current.seatOf(seat.id);
        return current.withSeat(seat.id, state.copyWith(status: SeatStatus.revised, revised: outcome.text.trim()));
      }),
    );
    if (_require(runId).cancelRequested) throw _Cancelled();
    await _transition(runId, CollabPhase.synthesizing);
  }

  // ---------------------------------------------------------------------------
  // 综合：主席写裁决

  Future<void> _synthesize(String runId) async {
    final run = _require(runId);
    final chair = run.spec.chair;
    final answers = _answers(run);
    if (answers.isEmpty) {
      await _transition(runId, CollabPhase.failed, failure: '没有可综合的答案');
      return;
    }
    // 主席先写裁决；主席这一路失败（连接/额度/模型错误）时，换一位**有可用
    // 答案的成员**再试一次，而不是把一场已经答完的议会整轮判失败。
    // 这不是并发：仍然严格一位一位地跑。
    final candidates = [
      chair,
      for (final seat in run.spec.seats)
        if (seat.id != chair.id && run.seatOf(seat.id).isUsable) seat,
    ];
    CollabFailure? lastFailure;
    for (final seat in candidates) {
      if (_require(runId).cancelRequested) throw _Cancelled();
      final outcome = await _runSeat(runId, seat, _synthPrompt(run, answers));
      switch (outcome.kind) {
        case TurnKind.completed:
          final verdict = outcome.text.trim();
          final latest = _require(runId);
          if (latest.cancelRequested) throw _Cancelled();
          final withVerdict = await _update(
            runId,
            (r) => r.copyWith(verdict: verdict.isEmpty ? '（${seat.displayName} 没有写出裁决）' : verdict),
          );
          // 裁决正文单独存一份可读的 Markdown，落好了才进终态。
          await _store.writeVerdict(withVerdict);
          await _transition(runId, CollabPhase.done);
          return;
        case TurnKind.aborted:
          throw _Cancelled();
        case TurnKind.failed:
          lastFailure = outcome.failure;
          continue;
      }
    }
    await _transition(
      runId,
      CollabPhase.failed,
      failure: '没有成员能写出裁决${lastFailure == null ? '' : '：${lastFailure.label}'}',
    );
  }

  // ---------------------------------------------------------------------------
  // 并发池

  /// 在并发上限内跑完 [seats]；每席位先取提示词再执行，结果交给 [apply]。
  Future<void> _eachSeat(
    String runId,
    List<SeatSpec> seats,
    String Function(CollabRun current, SeatSpec seat) promptOf,
    Future<void> Function(SeatSpec seat, TurnOutcome outcome) apply,
  ) async {
    if (seats.isEmpty) return;
    // v3 · 2.5：席位执行永远逐位进行。字段 maxConcurrency 只保留旧配置的
    // 可读性，不再当并行开关用（历史里存过 3 的会话也按 1 跑）。
    // V5.0：worker 数只从 [ModelCallGate] 取，全局只有一个 1。
    const maxWorkers = ModelCallGate.workersPerChannel;
    var index = 0;
    Future<void> worker() async {
      while (true) {
        // 会话被删了：不再开下一位，等在飞的这一位收手。
        if (index >= seats.length || _forgetting.contains(runId) || _forgotten.contains(runId)) return;
        final seat = seats[index++];
        if (_require(runId).cancelRequested) return;
        final String prompt;
        try {
          prompt = promptOf(_require(runId), seat);
        } on _RunGone {
          return;
        } on Object {
          // 取提示词是纯字符串拼接，出错说明这一位的数据坏了：只结束这一位，
          // 不能让后面配好的成员一起消失。
          final recorded = await _recordSeatCrash(runId, seat, '这一位的数据不完整');
          if (recorded == _SeatCrash.runGone) return;
          if (recorded == _SeatCrash.storageBroken) throw _StorageUnavailable('席位状态落盘失败');
          continue;
        }
        TurnOutcome outcome;
        try {
          // 单个席位自己的执行边界：模型连接失败、会话创建失败、工具失败、
          // 诊断回调异常都只能结束这一位，不能掀翻整个 worker（V5.0.5 · P0 · 2.2）。
          outcome = await _runSeat(runId, seat, prompt);
        } on _RunGone {
          return;
        } on _StorageUnavailable {
          rethrow;
        } on Object catch (error, stack) {
          final recorded = await _recordSeatCrash(runId, seat, '$error', stack);
          if (recorded == _SeatCrash.runGone) return;
          if (recorded == _SeatCrash.storageBroken) throw _StorageUnavailable(error);
          // 这一位已经有明确的失败记录：继续下一位。
          continue;
        }
        try {
          await apply(seat, outcome);
        } on _RunGone {
          return;
        } on _StorageUnavailable {
          rethrow;
        } on Object catch (error) {
          // apply 只做状态落盘（外加广播）；这里失败说明状态存储不可用。
          throw _StorageUnavailable(error);
        }
      }
    }

    await Future.wait([for (var i = 0; i < maxWorkers; i++) worker()]);
  }

  /// 把一次未预期的席位异常落成这一位的失败；返回「这一轮还能不能继续」。
  Future<_SeatCrash> _recordSeatCrash(String runId, SeatSpec seat, String error, [StackTrace? stack]) async {
    developer.log('seat ${seat.id} crashed: $error', name: 'council', error: error, stackTrace: stack);
    try {
      await _settleFailure(runId, seat, TurnOutcome(kind: TurnKind.failed, error: '席位执行异常：$error'), SeatStatus.failed);
      return _SeatCrash.recorded;
    } on _RunGone {
      return _SeatCrash.runGone;
    } on Object {
      // 连失败都写不进去：盘已经不可信，整轮必须明确终止。
      return _SeatCrash.storageBroken;
    }
  }

  /// 跑一个席位的一轮：先落盘「running」（先写盘再执行），超时/失败重试一次。
  /// 本次 run 的附件（只在席位第一次收到消息时投递，避免同会话重复上传）。
  final _runAttachments = <String, List<CollabAttachment>>{};

  Future<TurnOutcome> _runSeat(String runId, SeatSpec seat, String prompt) async {
    var attempts = 0;
    var last = const TurnOutcome(kind: TurnKind.failed, error: '没有结果');
    // 这一轮的总起点：重试时也传同一个，界面「已等待 N 秒」才累计
    // 而不是每试一次归零（V5.0.2 · P1 · 6）。
    final turnStart = _clock();
    // 尝试代次（V5.0.3 · P0 · 2.3 · 4）：超时/取消之后旧会话流可能还在吐事件，
    // 只有当前代次的增量能写进席位的活动状态，迟到的旧 attempt 一律丢掉。
    var generation = 0;
    // 这一位最后的思考链路计数（只数次数与长度，不留正文）。
    var reasoningTrace = const CollabStreamStats();
    try {
      while (attempts < 2) {
        // 会话被删了：不再重试，也不再落盘。
        if (_forgetting.contains(runId)) return const TurnOutcome(kind: TurnKind.aborted, error: '已删除');
        attempts++;
        final gen = ++generation;
        // 只计数，不设上限：调用次数用于展示与导出，不再作为终止条件。
        // 新一次尝试开始时把上一次的失败抹掉：重试成功后席位上不能还挂着旧错误。
        final before = await _update(runId, (r) {
          return r.copyWith(
            callsUsed: r.callsUsed + 1,
            seats: {
              ...r.seats,
              seat.id: r.seatOf(seat.id).copyWith(status: SeatStatus.running, attempts: attempts, clearFailure: true),
            },
          );
        });
        final state = before.seatOf(seat.id);
        String sessionId;
        try {
          sessionId = state.sessionId ?? await _driver.openSession(seat, workspaceId: before.spec.workspaceId);
        } on Object catch (e) {
          // 开会话失败：凭据/权限/预设问题原样再开一次也一样，不重试；只有明确
          // 的网络类失败才保留一次重试（V5.0.3 · P0 · 2.3）。
          last = TurnOutcome(kind: TurnKind.failed, error: '开会话失败：$e');
          await _settleFailure(runId, seat, last, SeatStatus.failed);
          if (!last.failure.retryable || attempts >= 2) return last;
          if (_require(runId).cancelRequested) return last;
          await Future<void>.delayed(_retryDelay(attempts, last));
          continue;
        }
        await _update(runId, (r) {
          final s = r.seatOf(seat.id);
          return r.withSeat(seat.id, s.copyWith(sessionId: sessionId));
        });
        // 先登记为活跃，再等登记表落盘：这中间用户点取消也要能停掉它。
        _activeSessions.add(sessionId);
        var retryable = true;
        try {
          if (_require(runId).cancelRequested) {
            // 取消发生在开会话/登记的当口：不等这一轮跑完，立刻停。
            unawaited(_driver.cancel(sessionId).catchError((_) {}));
            return const TurnOutcome(kind: TurnKind.aborted, error: '已取消');
          }
          if (state.sessionId == null) {
            // 新开出来的会话：登记它属于这次议会的哪个席位（失败也不影响运行）。
            try {
              await onSession?.call((
                sessionId: sessionId,
                label: seat.label ?? seat.model,
                ownerId: runId,
                parentLabel: before.spec.question,
              ));
            } on Object {
              // 登记只是给历史列表用的，不能挡住议会。
            }
          }
          // v4.6 · P0-4：收尾时把公开思考与工具轨迹一起带上，随席位落盘。
          // 过程中不写盘：每个增量写一次会把并发席位拖成串行。
          var trace = const CollabActivity(phase: CollabActivityPhase.thinking);
          final outcome = await runTurnObserved(
            driver: _driver,
            sessionId: sessionId,
            text: prompt,
            timeout: before.spec.seatTimeout,
            // 新开的会话才带附件：同一席位后面的修订轮次已经在上下文里了。
            attachments: state.sessionId == null ? (_runAttachments[runId] ?? const []) : const [],
            onActivity: (activity) {
              // 旧 attempt 迟到的事件不能覆盖新 attempt 的正文/阶段。
              if (gen != generation) return;
              _setSeatActivity(runId, seat.id, activity);
            },
            onTrace: (activity) {
              if (gen == generation) trace = activity;
            },
            onStats: (counts) {
              // 旧 attempt 的尾巴不能改写这一位的诊断。
              if (gen == generation) reasoningTrace = counts;
            },
            startedAt: turnStart,
            attempt: attempts,
            totalAttempts: 2,
          );
          last = outcome;
          final failure = outcome.kind == TurnKind.failed ? outcome.failure : null;
          retryable = failure?.retryable ?? true;
          await _update(runId, (r) {
            final s = r.seatOf(seat.id);
            return r.withSeat(
              seat.id,
              s.copyWith(
                status: switch (outcome.kind) {
                  // 已经修订过的席位再被叫来综合时，不能把「已修订」降回
                  // 「已答」：历史与界面都靠这个状态区分两轮。
                  TurnKind.completed => s.revised == null ? SeatStatus.answered : SeatStatus.revised,
                  TurnKind.aborted => SeatStatus.cancelled,
                  TurnKind.failed => SeatStatus.failed,
                },
                tokensIn: s.tokensIn + outcome.tokensIn,
                tokensOut: s.tokensOut + outcome.tokensOut,
                // 成功/取消把旧失败抹掉；失败按真实类别落盘。
                clearFailure: !(outcome.kind == TurnKind.failed),
                error: outcome.kind == TurnKind.failed ? (outcome.error ?? '').trim() : null,
                failureKind: failure?.kind.name,
                // 只覆盖有内容的那一次：重试失败不该把上一轮已保存的
                // 思考与工具抹成空。
                reasoning: trace.reasoning.trim().isEmpty ? s.reasoning : trace.reasoning,
                tools: trace.tools.isEmpty ? s.tools : trace.tools,
              ),
            );
          });
          if (outcome.kind != TurnKind.failed) return outcome; // aborted 也不重试
          // 明确的权限拒绝 / 凭据缺失 / 策略拦截：同一个请求再发一次只会再被拒。
          if (!retryable) return outcome;
        } on TimeoutException {
          last = TurnOutcome(kind: TurnKind.failed, error: '超过 ${before.spec.seatTimeout.inSeconds} 秒没有完成');
          await _settleFailure(runId, seat, last, SeatStatus.timedOut);
        } on _RunGone {
          rethrow;
        } on _StorageUnavailable {
          // 落盘失败不是「这一位模型失败」：往上交给驱动循环终止整轮。
          rethrow;
        } on Object catch (e) {
          last = TurnOutcome(kind: TurnKind.failed, error: '$e');
          retryable = last.failure.retryable;
          await _settleFailure(runId, seat, last, SeatStatus.failed);
          if (!retryable) return last;
        } finally {
          _activeSessions.remove(sessionId);
          _emitLocal(runId, (r) => r.copyWith(activity: {...r.activity}..remove(seat.id)));
        }
        // 还有一次机会：先退避再试（限流等更久）；用户已取消就收手。
        if (attempts < 2) {
          if (_require(runId).cancelRequested) return last;
          await Future<void>.delayed(_retryDelay(attempts, last));
        }
      }
      return last;
    } finally {
      // 无论成功、失败、超时还是取消，这一位都要留一份思考诊断：
      // 「没思考」与「思考没送到」必须分得出来（V5.0.3 · P1 · 4.1）。
      await _reportReasoning(runId, seat, reasoningTrace);
    }
  }

  /// 发一份成员级思考诊断：只带计数与状态，不含思考正文。
  Future<void> _reportReasoning(String runId, SeatSpec seat, CollabStreamStats trace) async {
    final callback = onReasoning;
    if (callback == null) return;
    if (_forgetting.contains(runId) || _forgotten.contains(runId)) return;
    final state = _latest[runId]?.seatOf(seat.id);
    if (state == null) return;
    // 诊断是辅助：回调里抛异常不能覆盖这一位真实的模型结果，更不能让
    // 整个 worker 退出（V5.0.5 · P0 · 2.2 · 6）。
    try {
      callback(
        CollabReasoningReport(
          seatId: seat.id,
          seatName: seat.displayName,
          provider: seat.provider,
          model: seat.model,
          reasoningEffort: seat.reasoningEffort,
          catalogDeclares: declaresReasoning?.call(seat),
          thoughtDeltas: trace.thoughtDeltas,
          finalReasoningPart: trace.finalReasoningPart,
          reasoningChars: trace.reasoningChars,
          activityReasoning: trace.reasoningChars > 0,
          persisted: state.reasoning.trim().isNotEmpty,
          started: trace.started,
          textDeltas: trace.textDeltas,
          toolCalls: trace.toolCalls,
          toolFailures: trace.toolFailures,
          firstTextMs: trace.firstTextMs,
          replacedFinalText: trace.replacedFinalText,
          persistedTools: state.tools.isNotEmpty,
        ),
      );
    } on Object catch (error) {
      developer.log('reasoning diagnostic failed: $error', name: 'council');
    }
  }

  /// 把一次失败落成席位状态（V5.0.3 · P0 · 2.2）：类别与原始错误都写进去，
  /// 但不伪造任何正文。整轮收尾时 [CollabRun.roundFailureText] 据此归纳。
  Future<void> _settleFailure(String runId, SeatSpec seat, TurnOutcome outcome, SeatStatus status) async {
    final failure = outcome.failure;
    final text = (outcome.error ?? '').trim();
    await _update(runId, (r) {
      final s = r.seatOf(seat.id);
      return r.withSeat(
        seat.id,
        s.copyWith(status: status, error: text.isEmpty ? null : text, failureKind: failure.kind.name),
      );
    });
  }

  // ---------------------------------------------------------------------------
  // 提示词

  String _roundPrompt(CollabRun run, SeatSpec seat) {
    final kind = CouncilRequestRules.of(run.spec.question);
    // 资料只在「明确指代此前内容」时存在（submit 已按策略收口）；社交轮
    // 即使旧会话里存着资料也不再重复，避免把问候答成上一次的工程任务。
    final context = kind == CouncilRequestKind.social ? '' : run.spec.context.trim();
    final buffer = StringBuffer();
    if (kind == CouncilRequestKind.social) {
      buffer
        ..writeln('你是议会中的一员。用户这句话只是打招呼或简短互动。')
        ..writeln()
        ..writeln('【用户说的话】')
        ..writeln(run.spec.question)
        ..writeln();
      if (seat.role.briefing.isNotEmpty) {
        buffer
          ..writeln('【你的角色】')
          ..writeln(seat.role.briefing)
          ..writeln();
      }
      buffer
        ..writeln('【要求】')
        ..writeln('- 用一两句话自然回应，像群聊里打招呼。')
        ..writeln('- 不要提以前的工程任务、仓库、提交或结论。')
        ..writeln('- 不要写结论/共识/分歧这类格式，也不要长篇分析。')
        ..writeln('- 你是议会成员之一，别人也会回应；只说你自己这一句。');
      return buffer.toString();
    }
    buffer
      ..writeln('你是议会中的一员，正在独立回答下面的议题。')
      ..writeln();
    if (context.isNotEmpty) {
      buffer
        ..writeln(context)
        ..writeln();
    }
    buffer
      ..writeln('【议题】')
      ..writeln(run.spec.question)
      ..writeln();
    if (seat.role.briefing.isNotEmpty) {
      buffer
        ..writeln('【你的角色】')
        ..writeln(seat.role.briefing)
        ..writeln();
    }
    buffer
      ..writeln('【要求】')
      ..writeln('- 直接给出你的答案，不要复述议题，不要客套。')
      ..writeln('- 只回答【议题】里这一句；以前的讨论只能当背景，不能盖过它。')
      ..writeln('- 议题引用前面资料时（例如「上面那一大段」），先把资料里的目标任务说清楚，再作答。')
      ..writeln('- 资料里已经给出的仓库、分支、步骤直接采用，不要要求用户再贴一遍。')
      ..writeln('- 结论先行，理由随后；不确定的地方明确标注「不确定」。')
      ..writeln('- 控制在 200 到 400 字。');
    return buffer.toString();
  }

  String _reviewPrompt(CollabRun run, SeatSpec seat) {
    final own = run.seatOf(seat.id).answer ?? '';
    final others = _answers(run, exceptId: seat.id);
    final buffer = StringBuffer()
      ..writeln('你在议会里已经回答过一次议题，现在看到其他成员的匿名答案，请修订你的回答。')
      ..writeln()
      ..writeln('【议题】')
      ..writeln(run.spec.question)
      ..writeln()
      ..writeln('【你之前的回答】')
      ..writeln(own)
      ..writeln();
    if (others.isNotEmpty) {
      buffer.writeln('【其他成员的答案（匿名）】');
      for (var i = 0; i < others.length; i++) {
        buffer
          ..writeln('成员 ${i + 1}：')
          ..writeln(others[i].text)
          ..writeln();
      }
    }
    buffer
      ..writeln('【要求】')
      ..writeln('- 保留你认为正确的内容，明确你改变了什么、为什么。')
      ..writeln('- 不要迎合多数：如果坚持原判断，说明其他成员漏掉了什么。')
      ..writeln('- 输出修订后的完整答案，200 到 400 字。');
    return buffer.toString();
  }

  String _verifyPrompt(CollabRun run, SeatSpec seat, String first) {
    final buffer = StringBuffer()
      ..writeln('你是议会中的验证者。一位权威成员已经就下面的议题给出首答，请你校验并补漏。')
      ..writeln()
      ..writeln('【议题】')
      ..writeln(run.spec.question)
      ..writeln()
      ..writeln('【首答】')
      ..writeln(first)
      ..writeln();
    if (seat.role.briefing.isNotEmpty) {
      buffer
        ..writeln('【你的角色】')
        ..writeln(seat.role.briefing)
        ..writeln();
    }
    buffer
      ..writeln('【要求】')
      ..writeln('- 指出首答里的事实错误、逻辑漏洞或遗漏，逐条写明。')
      ..writeln('- 补充你认为必要的点；如果你认同首答，说明你核对了什么。')
      ..writeln('- 不要重复首答的全文，控制在 150 到 300 字。');
    return buffer.toString();
  }

  String _synthPrompt(CollabRun run, List<({String label, String text})> answers) {
    final buffer = StringBuffer();
    if (!CouncilRequestRules.of(run.spec.question).synthesizes) {
      // 兜底：社交轮正常不会进综合（见 _roundOne）。真进来了也只写一句
      // 自然回应，不套「结论 / 共识 / 分歧」。
      buffer
        ..writeln('你是议会主席。用户刚才只是打招呼或简短互动，成员们各自回应了几句。')
        ..writeln('用一两句话接住这场对话即可：不要写结论/共识/分歧，不要提旧任务。')
        ..writeln()
        ..writeln('【用户说的话】')
        ..writeln(run.spec.question);
      return buffer.toString();
    }
    buffer
      ..writeln('你是议会主席。下面是同一个议题的所有成员答案，请综合出最终裁决。')
      ..writeln();
    if (run.spec.context.trim().isNotEmpty) {
      buffer
        ..writeln(run.spec.context.trim())
        ..writeln();
    }
    buffer
      ..writeln('【议题】')
      ..writeln(run.spec.question)
      ..writeln()
      ..writeln('【成员答案】');
    for (var i = 0; i < answers.length; i++) {
      buffer
        ..writeln('成员 ${i + 1}（${answers[i].label}）：')
        ..writeln(answers[i].text)
        ..writeln();
    }
    final failed = [
      for (final seat in run.spec.seats)
        if (!run.seatOf(seat.id).isUsable) seat.displayName,
    ];
    if (failed.isNotEmpty) {
      buffer
        ..writeln('（${failed.join('、')} 没有给出有效答案，综合时请说明这一点。）')
        ..writeln();
    }
    buffer
      ..writeln('【输出格式】')
      ..writeln('## 结论')
      ..writeln('一句话结论，然后给出置信度（高 / 中 / 低）和理由。')
      ..writeln('## 共识')
      ..writeln('成员们一致同意的点，逐条列出。')
      ..writeln('## 分歧')
      ..writeln('成员之间的分歧，说明哪边更有说服力。')
      ..writeln('## 建议核实')
      ..writeln('需要用户自己确认的事实或前提。');
    return buffer.toString();
  }

  // ---------------------------------------------------------------------------

  Future<void> _transition(String runId, CollabPhase phase, {String? failure}) =>
      _update(runId, (r) => r.copyWith(phase: phase, failure: failure));

  /// 把 spec 的资料按当前问题收口：不允许带历史时清空 context 与来源编号。
  ///
  /// 公开成静态方法：页面在提交前也用同一条规则算「这一轮到底带了什么」，
  /// 界面上的任务记录与真正发出去的提示词不会各说一套。
  static CouncilSpec withGatedContext(CouncilSpec spec) {
    final context = spec.context.trim();
    if (context.isEmpty) return spec;
    if (CollabContextPolicy.allowsHistory(spec.question)) return spec;
    return CouncilSpec(
      question: spec.question,
      seats: spec.seats,
      mode: spec.mode,
      chairId: spec.chairId,
      maxConcurrency: spec.maxConcurrency,
      seatTimeout: spec.seatTimeout,
      budgetCalls: spec.budgetCalls,
      workspaceId: spec.workspaceId,
      context: '',
      sourceMessageIds: const [],
    );
  }

  void _validate(CouncilSpec spec) {
    if (spec.question.trim().isEmpty) throw ArgumentError('议题不能为空');
    if (spec.seats.length < 2 || spec.seats.length > 6) {
      throw ArgumentError('席位数量必须在 2 到 6 之间');
    }
    final ids = <String>{};
    for (final seat in spec.seats) {
      if (seat.id.isEmpty) throw ArgumentError('席位 id 不能为空');
      if (!ids.add(seat.id)) throw ArgumentError('席位 id 重复：${seat.id}');
    }
  }
}

/// 生产驱动：在 [DshClient] 上的实现。
///
/// 每席位一个普通子会话：`session/create` → `session/selectModel` →
/// `session/prompt` → `session/follow` 直到 `turn/end`。
/// 普通聊天当前生效的 Agent / 权限预设：协作子会话默认继承这一份。
///
/// 只是**默认值**：席位/队友自己配了就用自己那份；两者都空时保留 Host 的
/// 默认，不凭空覆盖用户已有设置（V5.0.3 · P0 · 3.5 · 7）。
final class CollabSessionDefaults {
  const CollabSessionDefaults({this.agentPreset, this.permissionPreset});

  final String? agentPreset;
  final String? permissionPreset;
}

final class DshCollabDriver implements CollabSessionDriver, CollabStreamingDriver {
  DshCollabDriver(this.client, {this.defaults});

  final DshClient client;

  /// 每次开会话时现读：用户在设置里换了预设，下一位成员就用新的。
  final CollabSessionDefaults Function()? defaults;

  /// 每轮结束时的诊断回调（测试/排查用；不输出正文）。
  ///
  /// 默认不打日志：手机上每轮刷一行会淹掉别的。需要时在调试入口挂上它。
  static void Function(CollabStreamDiagnostics diagnostics)? onDiagnostics;

  @override
  Future<String> openSession(SeatSpec seat, {String? workspaceId}) async {
    final inherited = defaults?.call();
    // 预设决定这个会话能用哪些工具（比如联网）；空则用 Host 的默认。
    final preset = seat.agentPreset ?? inherited?.agentPreset;
    final created = await client.createSession(workspaceId: workspaceId, agentPreset: preset);
    if (created.sessionId.isEmpty) {
      throw StateError('session/create 没有返回 sessionId');
    }
    // 权限在模型开始运行**之前**落地（V5.0.3 · P0 · 3.5 · 4）。只读成员永远
    // 强制 read-only，不会因为继承父会话而拿到写权限（3.5 · 5）。
    final permission = seat.readOnly ? 'read-only' : (seat.permissionPreset ?? inherited?.permissionPreset);
    if (permission != null && permission.trim().isNotEmpty) {
      final result = await client.setPermissionPreset(created.sessionId, permission.trim());
      if (!result.success) {
        // 不能静默退回一个权限未知的环境：这一席明确失败并说明原因（3.5 · 6）。
        throw StateError(
          'PERMISSION_DENIED：权限预设 ${permission.trim()} 没有应用成功${result.text == null ? '' : '：${result.text}'}',
        );
      }
    }
    await client.setModel(
      created.sessionId,
      provider: seat.provider,
      model: seat.model,
      reasoningEffort: seat.reasoningEffort,
    );
    return created.sessionId;
  }

  /// 附件落地缓存：同一会话里同名的文件只上传一次（方案 S6：只落地一次）。
  final _stagedFiles = <String, Map<String, String>>{};

  /// 把附件变成 prompt 需要的三样东西：内联图片、文件 receipt、工作区路径。
  Future<({List<PromptImage> images, List<String> receipts, List<String> paths})> _stageAttachments(
    String sessionId,
    List<CollabAttachment> attachments,
  ) async {
    final images = <PromptImage>[];
    final receipts = <String>[];
    final paths = <String>[];
    for (final attachment in attachments) {
      if (attachment.isImage) {
        images.add(PromptImage.fromBytes(attachment.bytes, mediaType: attachment.mediaType!, name: attachment.name));
        continue;
      }
      final cacheKey = '$sessionId\u0000${attachment.name}\u0000${attachment.size}';
      final cached = _stagedFiles[sessionId]?[cacheKey];
      if (cached != null) {
        if (cached.startsWith('receipt:')) {
          receipts.add(cached.substring(8));
        } else {
          paths.add(cached.substring(5));
        }
        continue;
      }
      if (client.supportsEndpoint('fileUploads/upload')) {
        final receipt = await client.uploadFile(sessionId, attachment.bytes, name: attachment.name);
        (_stagedFiles[sessionId] ??= {})[cacheKey] = 'receipt:${receipt.receiptId}';
        receipts.add(receipt.receiptId);
      } else {
        final file = await client.uploadWorkspaceFile(sessionId, attachment.bytes, name: attachment.name);
        (_stagedFiles[sessionId] ??= {})[cacheKey] = 'path:${file.path}';
        paths.add(file.path);
      }
    }
    return (images: images, receipts: receipts, paths: paths);
  }

  /// 正文 + 工作区文件路径提示（与普通聊天的行为一致）。
  String _contentWithPaths(String text, List<String> paths) {
    if (paths.isEmpty) return text;
    final list = paths.map((path) => '- ${jsonEncode(path)}').join('\n');
    return [if (text.isNotEmpty) text, '以下文件已经放进工作区，可以用读文件工具打开：\n$list'].join('\n\n');
  }

  @override
  Future<TurnOutcome> runTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  }) async {
    final completer = Completer<TurnOutcome>();
    var answer = '';
    var tokensIn = 0;
    var tokensOut = 0;
    var baseline = 0; // 快照之前的旧事件（历史回放）不参与本次 turn 的判定
    var sawSnapshot = false;
    final subscription = client
        .watch(sessionId)
        .listen(
          (event) {
            if (event is SessionSnapshotEvent) {
              sawSnapshot = true;
              // 快照的 cursor 就是这次切到的最后一条事件：events 为空时
              // 也要拿它当基线。否则基线停在 0，上一轮 attempt 的回放增量
              // 会被当成这一轮的（正文里混进上一次的答案）。
              if (event.cursor > baseline) baseline = event.cursor;
              for (final e in event.events) {
                if (e.seq > baseline) baseline = e.seq;
              }
              return;
            }
            if (event is! SessionLogEvent || event.seq <= baseline) return;
            if (event is AssistantMessageEvent) {
              final texts = [
                for (final part in event.message.parts)
                  if (part is TextPart) part.text,
              ];
              if (texts.isNotEmpty) answer = texts.join('\n');
              tokensIn += event.usage?.inputTokens ?? 0;
              tokensOut += event.usage?.outputTokens ?? 0;
            } else if (event is TurnEndedEvent) {
              if (completer.isCompleted) return;
              final reason = event.reason;
              completer.complete(
                TurnOutcome(
                  kind: reason.isCompleted
                      ? TurnKind.completed
                      : reason.isAborted
                      ? TurnKind.aborted
                      : TurnKind.failed,
                  text: answer,
                  tokensIn: tokensIn,
                  tokensOut: tokensOut,
                  error: reason.isError
                      ? (reason.error?.message ?? reason.kind)
                      : (reason.isCompleted ? null : reason.kind),
                ),
              );
            }
          },
          onError: (Object e) {
            if (!completer.isCompleted) {
              completer.complete(TurnOutcome(kind: TurnKind.failed, error: '$e'));
            }
          },
          onDone: () {
            if (!completer.isCompleted) {
              completer.complete(const TurnOutcome(kind: TurnKind.failed, error: '会话流已经断开'));
            }
          },
        );
    try {
      // 等快照（基线）最多 5 秒再发 prompt，避免历史回放干扰判定。
      for (var i = 0; i < 50 && !sawSnapshot; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (completer.isCompleted) break;
      }
      final staged = await _stageAttachments(sessionId, attachments);
      try {
        await client.prompt(
          sessionId,
          _contentWithPaths(text, staged.paths),
          images: staged.images,
          fileReceiptIds: staged.receipts,
        );
      } on DshRemoteException catch (error) {
        // 纯文本模型拒图：把图片改投成工作区文件，消息仍然送到，由工具去读。
        if (staged.images.isEmpty || error.details['reason'] != 'MODEL_DOES_NOT_SUPPORT_IMAGES') rethrow;
        final fallback = await _stageAttachments(sessionId, [
          for (final attachment in attachments)
            if (!attachment.isImage) attachment,
        ]);
        final uploaded = <String>[];
        for (final attachment in attachments) {
          if (!attachment.isImage) continue;
          final file = await client.uploadWorkspaceFile(sessionId, attachment.bytes, name: attachment.name);
          uploaded.add(file.path);
        }
        await client.prompt(
          sessionId,
          _contentWithPaths(text, [...fallback.paths, ...uploaded]),
          fileReceiptIds: fallback.receipts,
        );
      }
      return await completer.future.timeout(timeout ?? const Duration(seconds: 90));
    } finally {
      await subscription.cancel();
    }
  }

  @override
  Stream<CollabTurnEvent> streamTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  }) {
    late final StreamController<CollabTurnEvent> controller;
    StreamSubscription<DshEvent>? subscription;
    Timer? timer;
    var answer = '';
    var reasoning = '';
    var tokensIn = 0;
    var tokensOut = 0;
    var baseline = 0; // 快照之前的旧事件（历史回放）不参与本轮
    var sawSnapshot = false;
    var finished = false;
    // 一个 turn 可能有多步（调工具后接着写）。每一步的终稿都要留下：
    // 只留最后一条会把前面已经回答的正文吞掉，正文看起来像「突然变短」。
    final textBySeq = <int, String>{};
    final reasoningBySeq = <int, String>{};

    String joinedText() => [
      for (final entry in textBySeq.entries)
        if (entry.value.trim().isNotEmpty) entry.value,
    ].join('\n\n');

    String joinedReasoning() => [
      for (final entry in reasoningBySeq.entries)
        if (entry.value.trim().isNotEmpty) entry.value,
    ].join('\n\n');

    // 诊断计数：只有次数与时间，没有任何正文。
    final clock = Stopwatch()..start();
    var diagStarted = 0;
    var diagChunks = 0;
    var diagText = 0;
    var diagThought = 0;
    var diagTool = 0;
    var diagFull = 0;
    var diagAttempt = '';
    var diagStreamed = '';
    int? diagFirstTextMs;
    var diagReplaced = false;

    /// 上一次发出去的阶段名。
    ///
    /// v4.6 · P0-2：以前每来一个正文/思考增量都先发一次 `Stage(...)`。阶段
    /// 事件是「立即刷新」的低频信号，混进每个 token 就变成了：阶段刷新 →
    /// 紧接着的增量被节流窗口吃掉。这里只在阶段**真的变化**时才发。
    var stage = '';

    /// 这次 turn 真正在跑的 attempt：只有它之后的增量才算数。
    /// 会话是复用的，重新订阅时 Host 会把旧事件回放一遍；不挡住就会把上一次
    /// 的思考与正文当成这一次的（v4.3 · P0-C · 4.4）。
    final attempts = <String, bool>{};

    /// callId → 工具名：tool/result 只带 callId，名字从 tool/call 记下来。
    final toolNames = <String, String>{};

    bool accepting(String attemptId) {
      if (attemptId.isEmpty) return true;
      return attempts[attemptId] ?? false;
    }

    void emit(CollabTurnEvent event) {
      if (!controller.isClosed) controller.add(event);
    }

    /// 只在阶段真的变化时发一次：重复的同名阶段只会把刷新窗口往后推。
    void enter(String next) {
      if (stage == next) return;
      stage = next;
      emit(CollabTurnStage(next));
    }

    void finish(TurnOutcome outcome) {
      if (finished) return;
      finished = true;
      timer?.cancel();
      DshCollabDriver.onDiagnostics?.call(
        CollabStreamDiagnostics(
          attemptId: diagAttempt,
          started: diagStarted,
          chunks: diagChunks,
          textDeltas: diagText,
          thoughtDeltas: diagThought,
          toolDeltas: diagTool,
          fullMessages: diagFull,
          firstTextMs: diagFirstTextMs,
          replaced: diagReplaced,
          elapsedMs: clock.elapsedMilliseconds,
        ),
      );
      emit(CollabTurnDone(outcome));
      unawaited(subscription?.cancel());
      unawaited(controller.close());
    }

    controller = StreamController<CollabTurnEvent>(
      onListen: () async {
        subscription = client
            .watch(sessionId)
            .listen(
              (event) {
                if (event is SessionSnapshotEvent) {
                  sawSnapshot = true;
                  // 与 runTurn 同一条规则：cursor 也是一条真实基线。
                  if (event.cursor > baseline) baseline = event.cursor;
                  for (final e in event.events) {
                    if (e.seq > baseline) baseline = e.seq;
                  }
                  return;
                }
                if (event is AssistantStreamStarted) {
                  diagStarted++;
                  diagAttempt = event.attemptId;
                  // 这次 attempt 是否发生在本轮开始之后：决定了它的增量算不算。
                  attempts[event.attemptId] = !sawSnapshot || event.startedAfterSeq >= baseline;
                  if (accepting(event.attemptId)) {
                    emit(CollabTurnStarted(event.attemptId));
                    enter('thinking');
                  }
                  return;
                }
                if (event is AssistantChunkEvent) {
                  // Host 在少数版本里先发增量、后发 AssistantStreamStarted，
                  // 或者根本不发 started。本轮还没有任何已知 attempt 时，
                  // 第一个出现的 attempt 就是这一次的；一旦已经确认过
                  // attempt，再来的陌生 id 只可能是上一次重试的尾巴，必须丢。
                  if (event.attemptId.isNotEmpty && !attempts.containsKey(event.attemptId)) {
                    if (attempts.isNotEmpty) return;
                    attempts[event.attemptId] = true;
                  }
                  if (!accepting(event.attemptId)) return;
                  diagChunks++;
                  final chunk = event.chunk;
                  if (chunk is TextDeltaChunk) {
                    diagText++;
                    diagFirstTextMs ??= clock.elapsedMilliseconds;
                    diagStreamed += chunk.text;
                    enter('replying');
                    emit(CollabTurnText(chunk.text));
                  } else if (chunk is ReasoningDeltaChunk) {
                    diagThought++;
                    // 与普通聊天同一份数据：累积起来交给 ThinkingPill。
                    reasoning += chunk.text;
                    enter('thinking');
                    emit(CollabTurnThought(reasoning));
                  } else if (chunk is ToolCallDeltaChunk) {
                    diagTool++;
                    final name = chunk.name?.trim() ?? '';
                    if (name.isNotEmpty) {
                      toolNames[chunk.id] = name;
                      emit(CollabTurnStage('tool', detail: name, toolId: chunk.id, toolStatus: '准备调用'));
                    }
                  }
                  return;
                }
                if (event is! SessionLogEvent || event.seq <= baseline) return;
                if (event is ToolCallEvent) {
                  toolNames[event.callId] = event.name;
                  // 参数一并带上：协作模式也能像普通聊天那样展开看真实入参。
                  emit(
                    CollabTurnStage(
                      'tool',
                      detail: event.name,
                      toolId: event.callId,
                      toolStatus: '执行中',
                      arguments: event.arguments,
                    ),
                  );
                } else if (event is ToolResultEvent) {
                  final name = toolNames[event.callId] ?? '';
                  final failure = event.failure;
                  final body = [
                    for (final part in event.message.parts)
                      if (part is TextPart) part.text,
                  ].join('\n').trim();
                  final reason = event.isError ? (failure?.reason ?? failure?.code ?? body) : '';
                  emit(
                    CollabTurnStage(
                      'tool',
                      detail: reason.isEmpty ? name : reason,
                      toolId: event.callId,
                      toolStatus: event.isError ? '失败' : '完成',
                      failed: event.isError,
                      result: body,
                    ),
                  );
                  // 工具结束、正文还没开始：回到思考态，让状态如实变化。
                  enter('thinking');
                } else if (event is AssistantMessageEvent) {
                  diagFull++;
                  final texts = [
                    for (final part in event.message.parts)
                      if (part is TextPart) part.text,
                  ];
                  final partsReasoning = [
                    for (final part in event.message.parts)
                      if (part is ReasoningPart) part.text,
                  ].join();
                  if (partsReasoning.isNotEmpty) {
                    // 同一 seq 重复到达时覆盖，不会越拼越长；新的一步追加。
                    reasoningBySeq[event.seq] = partsReasoning;
                    reasoning = joinedReasoning();
                    emit(CollabTurnThought(reasoning, fromMessage: true));
                  }
                  if (texts.isNotEmpty) {
                    textBySeq[event.seq] = texts.join('\n');
                    answer = joinedText();
                    // 终稿与已经流出来的增量不一致：这是**替换**，不是追加。
                    diagReplaced = diagStreamed.isNotEmpty && answer.trim() != diagStreamed.trim();
                    // 完整消息立即进入 UI 数据流：模型不给增量、只给终稿时，
                    // 用户也能当场看到正文，而不是等这一轮结束才「啪」地出现。
                    emit(CollabTurnText(answer, replace: true));
                  }
                  tokensIn += event.usage?.inputTokens ?? 0;
                  tokensOut += event.usage?.outputTokens ?? 0;
                  enter('replying');
                } else if (event is TurnEndedEvent) {
                  final reason = event.reason;
                  finish(
                    TurnOutcome(
                      kind: reason.isCompleted
                          ? TurnKind.completed
                          : reason.isAborted
                          ? TurnKind.aborted
                          : TurnKind.failed,
                      text: answer,
                      tokensIn: tokensIn,
                      tokensOut: tokensOut,
                      error: reason.isError
                          ? (reason.error?.message ?? reason.kind)
                          : (reason.isCompleted ? null : reason.kind),
                    ),
                  );
                }
              },
              onError: (Object e) => finish(TurnOutcome(kind: TurnKind.failed, error: '$e')),
              onDone: () {
                if (!finished) finish(const TurnOutcome(kind: TurnKind.failed, error: '会话流已经断开'));
              },
            );
        timer = Timer(timeout ?? const Duration(seconds: 90), () {
          finish(const TurnOutcome(kind: TurnKind.failed, error: '这一轮超时了'));
        });
        try {
          // 等快照（基线）最多 5 秒再发 prompt，避免历史回放干扰判定。
          for (var i = 0; i < 50 && !sawSnapshot && !finished; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          if (finished) return;
          enter('thinking');
          final staged = await _stageAttachments(sessionId, attachments);
          try {
            await client.prompt(
              sessionId,
              _contentWithPaths(text, staged.paths),
              images: staged.images,
              fileReceiptIds: staged.receipts,
            );
          } on DshRemoteException catch (error) {
            if (staged.images.isEmpty || error.details['reason'] != 'MODEL_DOES_NOT_SUPPORT_IMAGES') rethrow;
            final fallback = await _stageAttachments(sessionId, [
              for (final attachment in attachments)
                if (!attachment.isImage) attachment,
            ]);
            final uploaded = <String>[];
            for (final attachment in attachments) {
              if (!attachment.isImage) continue;
              final file = await client.uploadWorkspaceFile(sessionId, attachment.bytes, name: attachment.name);
              uploaded.add(file.path);
            }
            await client.prompt(
              sessionId,
              _contentWithPaths(text, [...fallback.paths, ...uploaded]),
              fileReceiptIds: fallback.receipts,
            );
          }
        } on Object catch (e) {
          finish(TurnOutcome(kind: TurnKind.failed, error: '$e'));
        }
      },
      onCancel: () async {
        timer?.cancel();
        await subscription?.cancel();
      },
    );
    return controller.stream;
  }

  @override
  Future<void> cancel(String sessionId) async {
    // 会话级「停」没有单独 RPC：归档并停止活动，等价于把这次运行放弃。
    await client.archiveSession(sessionId, stopActivity: true);
  }
}
