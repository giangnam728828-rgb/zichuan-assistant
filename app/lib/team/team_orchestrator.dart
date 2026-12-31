// 团队（C4）的编排：群聊里的一条消息，转发给点名的队友（没点名就全体），
// 各队友在**各自的子会话**里作答，结果按发言人的身份落进群聊记录。
//
// 与议会的区别：
// 1. 团队是长会话。每个队友的 sessionId 记在 [TeamState.sessions] 里，下次
//    继续说还是同一个会话，队友记得自己之前说过什么。
// 2. 队友之间看不到彼此的会话，所以别人的发言靠 [TeamState.cursors] 按增量
//    补进提示词——每个队友只看「上次同步之后」群里的新消息，不重复复读。
// 3. @ 点名决定这一条谁能看到：点了名的只转给被点名的人，没点名转给全体。
//
// 三条硬规则沿用议会：先写盘再执行、并发有上限、失败重试一次。

import 'dart:async';
import 'dart:convert';

import '../collab/collab_activity.dart';
import '../collab/collab_intent.dart';
import '../collab/collab_session_book.dart';
import '../collab/model_call_gate.dart';
import '../council/collab_models.dart';
import '../council/collab_orchestrator.dart';
import 'team_models.dart';
import 'team_run_scheduler.dart';
import 'team_request.dart';
import '../state/active_work.dart';
import 'team_store.dart';
import 'team_tasks.dart';

/// 一次团队会话（群聊）的编排器。
final class TeamOrchestrator {
  TeamOrchestrator({
    required CollabSessionDriver driver,
    required TeamStore store,
    DateTime Function()? clock,
    String Function()? newId,
    this.maxConcurrency = ModelCallGate.channelsPerTeam,
    this.turnTimeout = const Duration(seconds: 150),
    this.contextLimit = 12,
    this.contextChars = 700,
    this.workspaceId,
    Future<void> Function(Duration)? pause,
    Duration Function(String? error)? retryDelay,
    Duration Function(int minutes)? wakeInterval,
    this.onSession,
    this.onReasoning,
    this.declaresReasoning,
    ActiveWork? activeWork,
  }) : _activeWork = activeWork,
       _driver = driver,
       _store = store,
       _clock = clock ?? DateTime.now,
       _newId = newId ?? _defaultId,
       _pause = pause ?? ((d) => Future<void>.delayed(d)),
       _retryDelay = retryDelay ?? _defaultRetryDelay,
       _wakeInterval = wakeInterval ?? ((minutes) => Duration(minutes: minutes));

  /// 后台保活租约（V5.0.5 · P0 · 5）；不传就用全局实例。
  final ActiveWork? _activeWork;

  ActiveWork get _work => _activeWork ?? ActiveWork.instance;

  final CollabSessionDriver _driver;
  final TeamStore _store;
  final DateTime Function() _clock;
  final String Function() _newId;
  final Future<void> Function(Duration) _pause;
  final Duration Function(String? error) _retryDelay;
  final Duration Function(int minutes) _wakeInterval;

  /// 开出一个队友会话时的回调：团队页据此登记，历史列表不再单列这些会话。
  final FutureOr<void> Function(CollabSessionInfo info)? onSession;

  /// 一位队友收尾时的思考链路诊断（V5.0.3 · P1 · 4.1）：只报计数与状态。
  final void Function(CollabReasoningReport report)? onReasoning;

  /// 模型目录是否声明这位队友的模型支持 reasoning；拿不到目录返回 null。
  final bool? Function(SeatSpec seat)? declaresReasoning;

  /// 同时在飞的队友数（手机并发：3）。
  /// 同时能跑的模型通道数。V5.0 起只剩一个来源：[ModelCallGate]
  /// （恒为 1）。字段留着是为了读旧配置，不再当并行开关用。
  final int maxConcurrency;

  /// 单个队友一轮的时限。
  final Duration turnTimeout;

  /// 补背景时最多带几条别人的消息。
  final int contextLimit;

  /// 单条背景消息的截断长度。
  final int contextChars;

  /// 队友子会话落在哪个工作区；空则默认目录。
  final String? workspaceId;

  static Duration _defaultRetryDelay(String? error) {
    final text = (error ?? '').toLowerCase();
    final limited =
        text.contains('429') ||
        text.contains('rate') ||
        text.contains('limit') ||
        text.contains('限流') ||
        text.contains('too many');
    if (limited) return const Duration(seconds: 4);
    return const Duration(milliseconds: 600);
  }

  final _events = StreamController<TeamState>.broadcast();
  bool _disposed = false;

  /// 串行队列：所有状态更新依次执行，避免并发队友互相覆盖。
  /// 空闲时不保留已完成的 Future，避免释放时向已经停止的 Zone 调度微任务。
  Future<void>? _queue;

  /// 最新快照的内存索引（重启后由 load 补齐）。
  final _latest = <String, TeamState>{};

  /// 每个团队一条串行闸门：同一团队的两条消息不会同时驱动同一批子会话。
  final _locks = <String, Future<void>>{};

  /// 正在飞的子会话（取消时直接停）。
  final _inflight = <String, Set<String>>{};

  /// 已被取消的团队：在飞的队友看到它就收手，不再落结果。
  final _aborted = <String>{};

  /// 正在删除的团队：新的发送、恢复、定时唤醒一律不再启动。
  final _deleting = <String>{};

  /// 已经删掉的团队：迟到的 `_update()` 一律失败，不能把旧快照写回盘
  /// （V5.0.2 · P0 · 4.3）。
  final _deleted = <String>{};

  /// 取消发生的时刻：新消息只清除「它开始之前」的取消，
  /// 不会把刚按下的停止又悄悄打开。
  final _abortedAt = <String, DateTime>{};

  /// 正在跑一轮的团队（定时唤醒看到它在跑就跳过这次）。
  final _active = <String>{};

  /// 正在执行任务图的团队：防止同一张图被重复驱动。
  final _runActive = <String>{};

  /// **唯一**的模型请求通道（v3 · 2.4）：群聊、规划、任务执行、审核、返工、
  /// 汇总、恢复全部排在同一条队列里。同一团队同一时刻只有一个请求在飞。
  final _scheduler = TeamRunScheduler();

  /// 每个团队的定时唤醒。
  final _wakeTimers = <String, Timer>{};
  // 配置写盘期间 load 仍能读到旧配置，不能据此把刚取消的表重新挂上。
  final _wakeChanges = <String, Future<TeamState>>{};

  /// 每个团队一把写锁：可写的队友排队跑，避免两个 agent 同时改同一份文件。
  final _writeGates = <String, Future<void>>{};

  var _msgSeq = 0;

  static String _defaultId() => 't${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  String _msgId() => 'm${_clock().microsecondsSinceEpoch.toRadixString(36)}${(_msgSeq++).toRadixString(36)}';

  /// 状态流：每次落盘成功后发一份新快照，界面只订阅它。
  Stream<TeamState> get events => _events.stream;

  /// 落盘仓库（界面用它列出历史团队）。
  TeamStore get store => _store;

  // ---------------------------------------------------------------------------
  // 建队与成员维护

  /// 建一个团队。队友 2 到 6 个，名字会自动去重（空名补「队友 N」）。
  ///
  /// [leadId] 指定主管（可选）：没点名时先由他接活，他可以 @ 队友分派。
  /// 建一个团队会话。[allowEmpty] 用于「点团队直接进聊天」：先建一条空会话，
  /// 队友在聊天里的初始化面板补；发消息前至少要两位（见 [send]）。
  Future<TeamState> create({
    String? id,
    required List<Teammate> teammates,
    String? leadId,
    String title = '',
    bool allowEmpty = false,
  }) async {
    final mates = normalizeTeammates(teammates);
    final max = 6;
    if (mates.length > max || (!allowEmpty && mates.length < 2)) {
      throw ArgumentError('队友数量必须在 2 到 6 之间');
    }
    if (leadId != null && !mates.any((mate) => mate.id == leadId)) {
      throw ArgumentError('指定的主管不在这个团队里');
    }
    final now = _clock();
    final state = TeamState(
      id: id ?? _newId(),
      title: title,
      teammates: mates,
      leadId: leadId,
      createdAt: now,
      updatedAt: now,
      rev: 1,
    );
    await _store.save(state);
    _latest[state.id] = state;
    _emit(state);
    return state;
  }

  /// 改会话标题（历史列表里显示）。
  Future<TeamState> rename(String teamId, String title) =>
      _update(teamId, (current) => current.copyWith(title: title.trim()));

  /// 设/撤主管。[mateId] 为空就是撤销。
  Future<TeamState> setLead(String teamId, String? mateId) => _update(teamId, (current) {
    if (mateId == null) return current.copyWith(clearLead: true);
    if (current.mate(mateId) == null) throw ArgumentError('这个队友不在团队里');
    return current.copyWith(leadId: mateId);
  });

  /// 加一个队友（建会话推迟到第一次发言）。
  Future<TeamState> addMate(String teamId, Teammate mate) => _update(teamId, (current) {
    if (current.teammates.length >= 6) throw StateError('一个团队最多 6 个队友');
    return current.copyWith(teammates: normalizeTeammates([...current.teammates, mate]));
  });

  /// 改队友的名字/角色/模型。改名撞车直接报错，不偷偷加序号。
  Future<TeamState> updateMate(String teamId, Teammate mate) => _update(teamId, (current) {
    if (mate.name.trim().isEmpty) throw ArgumentError('队友名字不能为空');
    final clash = current.teammates.any(
      (other) => other.id != mate.id && other.name.toLowerCase() == mate.name.trim().toLowerCase(),
    );
    if (clash) throw ArgumentError('已经有队友叫「${mate.name.trim()}」');
    return current.copyWith(
      teammates: [
        for (final other in current.teammates)
          other.id == mate.id ? mate.copyWith(name: mate.name.trim(), brief: mate.brief.trim()) : other,
      ],
    );
  });

  /// 移除队友：连带清掉它的会话与游标，并在群里留一句系统提示。
  Future<TeamState> removeMate(String teamId, String mateId) => _update(teamId, (current) {
    final mate = current.mate(mateId);
    if (mate == null) return current;
    final wasLead = current.leadId == mateId;
    return current.copyWith(
      teammates: [
        for (final other in current.teammates)
          if (other.id != mateId) other,
      ],
      sessions: {...current.sessions}..remove(mateId),
      cursors: {...current.cursors}..remove(mateId),
      clearLead: wasLead,
      messages: [
        ...current.messages,
        TeamMsg(
          id: _msgId(),
          role: TeamMsgRole.system,
          text: wasLead ? '「${mate.name}」离开了团队（主管一职空了出来）。' : '「${mate.name}」离开了团队。',
          at: _clock(),
        ),
      ],
    );
  });

  // ---------------------------------------------------------------------------
  // 发言

  /// 我在群里说一句：解析 @ 点名 → 落盘 → 转发给被点名的队友。
  ///
  /// 没点名时有主管就先交给主管（他会 @ 人分派），没主管才全员作答。
  /// 一位队友答完把活移交（或主管分派）给别人时，会接着把那一轮跑完，
  /// 最多再转两手，防互相推诿的死循环。
  ///
  /// 返回这一轮全部答完之后的快照；过程中每一次变化都会从 [events] 发出。
  Future<TeamState> send(
    String teamId,
    String text, {
    List<CollabAttachment> attachments = const [],
    String context = '',
  }) {
    final body = text.trim();
    // 只发附件也允许（S6）；群聊里显示「（附件）」占位。
    if (body.isEmpty && attachments.isEmpty) throw ArgumentError('消息不能为空');
    if (_gone(teamId)) throw StateError('团队已删除：$teamId');
    final startedAt = _clock();
    return _serial(teamId, () async {
      if (_gone(teamId)) throw StateError('团队已删除：$teamId');
      // 这次发送开始之后按下的停止，不能被当成上一轮的旧标记清掉。
      if (_abortedAt[teamId] case final at? when !at.isBefore(startedAt)) {
        final stopped = _latest[teamId] ?? await load(teamId);
        if (stopped != null) return stopped;
        throw StateError('团队不存在：$teamId');
      }
      _aborted.remove(teamId);
      _abortedAt.remove(teamId);
      final targets = <String>[];
      TeamRequestPlan? routed;
      final after = await _update(teamId, (current) {
        final parsed = parseMentions(current.teammates, body);
        // v4.3 · P0-B：先分流，再决定谁答、要不要出任务图。
        // 问候/讨论不会再因为「没点名 + 有主管」被送进任务规划。
        final plan = routeTeamRequest(
          text: parsed.text.trim().isEmpty ? body : parsed.text.trim(),
          teammates: current.teammates,
          leadId: current.leadId,
          mentioned: parsed.targets,
        );
        routed = plan;
        targets
          ..clear()
          ..addAll([
            for (final id in plan.targetIds)
              if (current.mate(id) != null) id,
          ]);
        // 资料只跟着**这一条**用户消息（v4.3 · P0-A · 2.4）：
        // 这一句没有明确指代此前内容，就一个字都不带，哪怕调用方传了。
        final bound = CollabContextPolicy.gate(parsed.text.trim().isEmpty ? body : parsed.text, context);
        return current.copyWith(
          messages: [
            ...current.messages,
            TeamMsg(
              id: _msgId(),
              role: TeamMsgRole.user,
              text: parsed.text.isEmpty ? '（附件）' : parsed.text,
              at: _clock(),
              context: bound,
            ),
          ],
        );
      });
      if (_disposed || _gone(teamId) || targets.isEmpty) return after;
      _active.add(teamId);
      // 群聊一轮从点名到级联收尾都要进程活着（V5.0.5 · P0 · 5）。
      unawaited(_work.hold('team:$teamId'));
      try {
        final lead = after.lead;
        final plan = routed;
        // 只有「执行类」才交给主管出任务图；其余一律按成员顺序各答一句。
        final planning = plan != null && plan.plan && lead != null && targets.length == 1 && targets.first == lead.id;
        if (!planning) {
          await _drive(
            teamId,
            targets,
            attachments: attachments,
            intent: plan?.intent ?? CollabIntent.discussion,
            // 只有寒暄不级联（不需要 @ 转交）；讨论/执行仍按原有分派继续。
            cascade: plan?.kind != TeamRequestKind.social,
          );
          return _latest[teamId] ?? after;
        }
        final planned = await _planAndRun(teamId, after, lead, attachments);
        if (planned) return _latest[teamId] ?? after;
        final latest = _latest[teamId] ?? after;
        final answer = _lastMateAnswer(latest, lead.id);
        final mentioned = answer == null
            ? const <Teammate>[]
            : parseAssignments(latest.teammates, answer, exceptId: lead.id);
        final next = [
          for (final mate in mentioned)
            if (mate.id != lead.id) mate.id,
        ];
        if (next.isNotEmpty) await _drive(teamId, next, attachments: attachments);
      } finally {
        _active.remove(teamId);
        unawaited(_work.release('team:$teamId'));
      }
      return _latest[teamId] ?? after;
    });
  }

  /// 设定时唤醒（[minutes] 为空就是关掉）。
  ///
  /// 到点时如果这一轮还没跑完就跳过，不叠着跑；[wakePrompt] 是到点要在群里
  /// 说的那句话。配置落盘，下次打开页面（或换设备）还会接着催。
  Future<TeamState> setWake(String teamId, int? minutes, {String? wakePrompt}) async {
    if (minutes != null && (minutes < 1 || minutes > 24 * 60)) {
      throw ArgumentError('间隔要在 1 分钟到 24 小时之间');
    }
    // 先停表再改配置：关掉唤醒时不能等落盘完才停，那一拍足够再催一次。
    _wakeTimers.remove(teamId)?.cancel();
    final change = _wakeChanges[teamId] = _update(teamId, (current) {
      return current.copyWith(
        wakeMinutes: minutes,
        clearWake: minutes == null,
        wakePrompt: (wakePrompt ?? '').trim().isEmpty ? null : wakePrompt!.trim(),
      );
    });
    try {
      final state = await change;
      // 并发修改时只有最后一次设置可以启动定时器。
      if (identical(_wakeChanges[teamId], change)) _scheduleWake(state);
      return state;
    } finally {
      if (identical(_wakeChanges[teamId], change)) _wakeChanges.remove(teamId);
    }
  }

  /// 开关「可写队友排队」。
  Future<TeamState> setExclusiveWrite(String teamId, bool on) =>
      _update(teamId, (current) => current.copyWith(exclusiveWrite: on));

  /// 到点：像用户发了一句那样驱动一轮。
  Future<void> _wake(String teamId, Timer timer) async {
    if (_disposed || _gone(teamId) || !identical(_wakeTimers[teamId], timer)) return;
    // 注册前快照已发布。这里到 send 占住 _locks 之间不让出执行权：
    // _active 要到首条消息落盘后才置位，慢写期间的 tick 也必须跳过。
    final state = _latest[teamId];
    if (state == null || state.wakeMinutes == null || _aborted.contains(teamId)) return;
    if (_locks.containsKey(teamId) || _runActive.contains(teamId) || _scheduler.isBusy(teamId)) return;
    try {
      await send(teamId, state.wakePrompt);
    } catch (_) {
      // 唤醒失败不该把定时器打崩：下一轮继续试。
    }
  }

  void _scheduleWake(TeamState state) {
    _wakeTimers.remove(state.id)?.cancel();
    final minutes = state.wakeMinutes;
    if (minutes == null || minutes <= 0 || _disposed || _gone(state.id)) return;
    _wakeTimers[state.id] = Timer.periodic(_wakeInterval(minutes), (timer) => _wake(state.id, timer));
  }

  /// 跑一批人的回合；答完看谁把活交给了别人，接着跑下一批。
  ///
  /// 同一个人在一次 [send] 里只跑一轮（[seen] 记着），所以 A→B→A 的推诿
  /// 会在第三跳停下；[depth] 再兜一层底。
  Future<void> _drive(
    String teamId,
    List<String> mateIds, {
    int depth = 0,
    Set<String>? seen,
    List<CollabAttachment> attachments = const [],
    CollabIntent intent = CollabIntent.discussion,
    bool cascade = true,
  }) async {
    final visited = seen ?? <String>{};
    final pending = [
      for (final id in mateIds)
        if (id.isNotEmpty && !visited.contains(id)) id,
    ];
    if (pending.isEmpty || _aborted.contains(teamId)) return;
    visited.addAll(pending);
    final answers = <String, ({String text, String? toId})>{};
    await _each(pending, (mateId) async {
      final answer = await _runMate(teamId, mateId, attachments, intent: intent);
      if (answer != null) answers[mateId] = answer;
      // 严格一个接一个：所有模型请求都从 [_scheduler] 的单通道走，群聊回合
      // 也不抢跑（用户看到的就是「上一位说完，下一位再开口」）。
    });
    if (!cascade) return;
    if (depth >= 2 || _aborted.contains(teamId) || answers.isEmpty) return;

    final state = await load(teamId);
    if (state == null) return;
    final next = <String>[];
    void queue(String id) {
      if (visited.contains(id) || next.contains(id)) return;
      if (state.mate(id) == null) return;
      next.add(id);
    }

    for (final entry in answers.entries) {
      // 移交给谁：答复末尾写了「移交 @名字」。
      final toId = entry.value.toId;
      if (toId != null) queue(toId);
      // 主管在正文里 @ 人分派。
      if (state.leadId == entry.key) {
        for (final target in parseAssignments(state.teammates, entry.value.text, exceptId: entry.key)) {
          queue(target.id);
        }
      }
    }
    if (next.isEmpty) return;
    // 递归分派沿用这一轮的意图与级联开关：执行类后续仍是执行语气，
    // 问候/讨论不会因为「有人被 @」就转成任务。
    await _drive(
      teamId,
      next,
      depth: depth + 1,
      seen: visited,
      attachments: attachments,
      intent: intent,
      cascade: cascade,
    );
  }

  /// 停掉这一轮：置标志 + 尽力停掉在飞的子会话，群里留一句提示。
  Future<void> cancel(String teamId) async {
    _abortedAt[teamId] = _clock();
    final first = _aborted.add(teamId);
    // 队列里还没开始的成员不再启动（方案 2.7：取消后队列正确结束）。
    _scheduler.clearQueue(teamId);
    for (final sessionId in _inflight[teamId]?.toList() ?? const <String>[]) {
      unawaited(_driver.cancel(sessionId).catchError((_) {}));
    }
    if (!first) return;
    await _update(teamId, (current) {
      final run = current.run;
      return current.copyWith(
        running: const [],
        // 任务图一起停：没完成的任务标取消，已完成的成果保留。
        run: run?.copyWith(
          status: TeamRunStatus.cancelled,
          tasks: [
            for (final task in run.tasks)
              if (task.isOpen) task.copyWith(status: TeamTaskStatus.cancelled) else task,
          ],
        ),
        messages: [
          ...current.messages,
          TeamMsg(id: _msgId(), role: TeamMsgRole.system, text: '已停止这一轮。', at: _clock()),
        ],
      );
    });
  }

  /// 这个团队是不是正在删 / 已删掉：所有会「重新开一轮」的入口都先问它。
  bool _gone(String teamId) => _deleting.contains(teamId) || _deleted.contains(teamId);

  /// 删除一个团队（编排器级，V5.0.2 · P0 · 4.3）。
  ///
  /// 只删文件是不够的：内存里还留着 [_latest] 快照，后台那一轮跑完会用
  /// [_update] 把整份状态重新写回 JSON——历史里删掉的团队又冒出来。
  /// 所以顺序是「先标记 → 再取消 → 等安静 → 才删盘」，删完之后任何迟到的
  /// 写入都直接失败，不会再有第二次落盘。绝不先删文件再让后台写回。
  Future<void> deleteTeam(String teamId) async {
    if (teamId.trim().isEmpty) return;
    _deleting.add(teamId);
    // 新的发送、恢复、定时唤醒从这一刻起都不再碰它。
    _wakeTimers.remove(teamId)?.cancel();
    try {
      await cancel(teamId);
    } on Object {
      // 取消过程中写不进去（比如上一轮已经取消过）不算删除失败。
    }
    await _awaitQuiet(teamId);
    // 从这里开始，任何针对这个 id 的 _update() 都不再落盘。
    _deleted.add(teamId);
    try {
      await _store.delete(teamId);
    } on Object {
      // 文件删不掉也把内存清干净：至少这个进程里它不会再出现。
    }
    _latest.remove(teamId);
    _active.remove(teamId);
    _runActive.remove(teamId);
    _inflight.remove(teamId);
    _aborted.remove(teamId);
    _abortedAt.remove(teamId);
    _locks.remove(teamId);
    _writeGates.remove(teamId);
    _deleting.remove(teamId);
  }

  /// 等在跑的队友、任务图与模型通道退出。有限次等待：不依赖时钟，
  /// 也不会因为一次卡死的请求把删除永远挂住。
  Future<void> _awaitQuiet(String teamId) async {
    for (var i = 0; i < 100; i++) {
      final quiet = !_active.contains(teamId) && !_runActive.contains(teamId) && !_scheduler.isBusy(teamId);
      if (quiet) return;
      await _pause(const Duration(milliseconds: 50));
    }
  }

  // ---------------------------------------------------------------------------
  // S8：任务图（主管规划 → 依赖调度 → 审核 → 汇总）

  /// 让主管出计划。返回 true 表示这一轮已经按任务图处理（不管成败），
  /// false 表示没有拿到可用计划，调用方退回群聊分派。
  Future<bool> _planAndRun(String teamId, TeamState state, Teammate lead, List<CollabAttachment> attachments) async {
    final planStarted = _clock();
    CollabActivity? planTrace;
    final reply = await _runMateTurn(
      teamId,
      state,
      lead,
      attachments,
      promptOverride: _planPrompt(state, lead),
      append: false,
      onSettled: (trace) => planTrace = trace,
    );
    if (reply == null) return false;
    final plan = parseTeamPlan(reply.text);
    if (plan == null) {
      // 不是计划：把这段当普通回答落进群聊，可能它本身就是答案。
      await _appendAnswer(teamId, lead, reply.text);
      return false;
    }
    final idOfName = {for (final mate in state.teammates) mate.name.toLowerCase(): mate.id};
    final bound = bindPlan(plan, idOfName: idOfName);
    if (bound.tasks == null) {
      await _appendSystem(teamId, '主管的计划没能执行：${bound.problem}。改按群聊分派继续。');
      return false;
    }
    final now = _clock();
    final ask = _lastAsk(state.messages);
    final run = TeamRun(
      id: 'run${now.microsecondsSinceEpoch.toRadixString(36)}',
      sessionId: teamId,
      status: plan.tasks.isEmpty ? TeamRunStatus.done : TeamRunStatus.running,
      supervisorId: lead.id,
      tasks: bound.tasks!,
      // 规划也是真实发生过的一步：模型真的被调用、可能用了工具、可能重试。
      // 它不写进群聊正文，但任务工作台必须看得到（V5.1 · P0 · 2.3）。
      process: [
        TeamRunStep(
          id: 'step${now.microsecondsSinceEpoch.toRadixString(36)}',
          kind: TeamStepKind.planning,
          title: '主管规划',
          ownerId: lead.id,
          status: TeamStepStatus.done,
          startedAt: planStarted,
          endedAt: now,
          model: '${lead.provider} · ${lead.model}',
          toolCalls: planTrace?.tools.length ?? 0,
          reasoningChars: planTrace?.reasoning.length ?? 0,
          attempts: planTrace?.attempt ?? 1,
          note: plan.tasks.isEmpty ? '未拆分，直接作答' : '拆成 ${plan.tasks.length} 个任务',
        ),
      ],
      goal: _lastUserText(state),
      // 任务本身带着当初交代的资料：恢复时队友还看得到方案与仓库要求。
      context: ask == null ? '' : CollabContextPolicy.gate(ask.text, ask.context),
      summary: plan.summary,
      createdAt: now,
      updatedAt: now,
    );
    await _update(teamId, (current) => current.copyWith(run: run));
    if (_aborted.contains(teamId)) {
      await _markRunCancelled(teamId, run.id);
      return true;
    }
    if (plan.tasks.isEmpty) {
      // 不拆分：主管给的 summary 就是最终答复。
      final answer = plan.summary.isEmpty ? reply.text.trim() : plan.summary;
      if (answer.isNotEmpty) await _appendAnswer(teamId, lead, answer);
      return true;
    }
    await _executeRun(teamId, run);
    return true;
  }

  String _planPrompt(TeamState state, Teammate lead) {
    final members = [
      for (final mate in state.teammates)
        if (mate.id != lead.id) '${mate.name}${mate.brief.trim().isEmpty ? '' : '（${mate.brief.trim()}）'}',
    ];
    final ask = _lastAsk(state.messages);
    final askContext = ask == null ? '' : CollabContextPolicy.gate(ask.text, ask.context);
    return [
      '你是团队的主管。把用户这件事拆成任务图，交给队友执行；能一个人做完就不要拆。',
      if (askContext.isNotEmpty) ...['', askContext, ''],
      '用户的这句话是在交代要做什么（若用了「上面/前面/那个方案」，指的就在上面的资料里）：',
      if (members.isNotEmpty) '可用的队友：${members.join('、')}。',
      '规则：每个任务一个负责人，负责人必须写队友的名字；deps 填依赖的任务编号，没有依赖就写 []；',
      '任务不要比队友多；不要写你准备怎么做，直接给结构。',
      '只输出一个 JSON 代码块，不要别的文字：',
      '{"tasks":[{"id":"t1","title":"任务标题","owner":"队友名字","deps":[],"input":"具体要他做什么"}],"summary":"不需要拆分时，这里直接给最终答复，否则留空"}',
    ].join('\n');
  }

  String _taskPrompt(TeamState state, TeamRun run, TeamTask task) {
    final buffer = StringBuffer()
      ..writeln('你是团队里的「${state.mate(task.ownerId)?.name ?? '队友'}」。')
      ..writeln('团队的总目标：${run.goal.isEmpty ? '（见群聊）' : run.goal}')
      ..writeln()
      ..writeln('你负责的任务「${task.title}」：')
      ..writeln(task.input.trim().isEmpty ? task.title : task.input.trim());
    if (task.review.trim().isNotEmpty && task.attempts > 0) {
      buffer
        ..writeln()
        ..writeln('【主管的返工意见】')
        ..writeln(task.review.trim());
    }
    if (run.context.trim().isNotEmpty) {
      buffer
        ..writeln()
        ..writeln(run.context.trim());
    }
    final upstream = [
      for (final other in run.tasks)
        if (task.deps.contains(other.id) && other.result.trim().isNotEmpty)
          '「${other.title}」的结果：${_clip(other.result)}',
    ];
    if (upstream.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('【上游任务的结果】')
        ..writeln(upstream.join('\n'));
    }
    buffer
      ..writeln()
      ..writeln('只完成这一个任务，直接给结果；不要复述这段说明，不要 @ 别人。');
    return buffer.toString();
  }

  Future<void> _executeRun(String teamId, TeamRun run) async {
    if (_gone(teamId) || !_runActive.add(teamId)) return;
    try {
      if (_aborted.contains(teamId)) {
        await _markRunCancelled(teamId, run.id);
        return;
      }
      await _runReadyRound(teamId, run.id);
      await _reviewAndSummarize(teamId, run.id);
    } on StateError {
      // 跑到一半被删了：这一轮到此为止，不再写任何东西。
    } finally {
      _runActive.remove(teamId);
    }
  }

  /// 跑掉所有依赖已满足的任务；每个成员同一时间只拿一个。
  Future<void> _runReadyRound(String teamId, String runId) async {
    var guard = 0;
    while (guard++ < 24) {
      if (_aborted.contains(teamId) || _disposed) return;
      final state = await load(teamId);
      final run = state?.run;
      if (state == null || run == null || run.id != runId) return;
      if (run.status == TeamRunStatus.cancelled || run.status == TeamRunStatus.done) return;
      final settled = settleBlocked(run.tasks);
      if (!_sameTaskStatuses(settled, run.tasks)) {
        await _update(teamId, (current) => current.copyWith(run: current.run?.copyWith(tasks: settled)));
      }
      final ready = readyTasks(settled);
      if (ready.isEmpty) return;
      // v3 · 2.3：严格一次一个。即使三个任务互不依赖，也按创建顺序排队；
      // 上一项的结果落盘后才重算依赖、再拿下一项。
      final next = ready.first;
      await _runTask(teamId, runId, next);
    }
  }

  Future<void> _runTask(String teamId, String runId, TeamTask task) async {
    final state = await load(teamId);
    final run = state?.run;
    if (state == null || run == null || run.id != runId || _aborted.contains(teamId)) return;
    final mate = state.mate(task.ownerId);
    if (mate == null) {
      await _update(
        teamId,
        (current) => current.copyWith(
          run: current.run?.withTask(task.id, (t) => t.copyWith(status: TeamTaskStatus.failed, review: '负责人已经不在团队里')),
        ),
      );
      return;
    }
    // 先写盘再执行：进程被杀后知道这个任务曾经开跑。
    await _update(
      teamId,
      (current) => current.copyWith(
        run: current.run?.withTask(
          task.id,
          (t) => t.copyWith(status: TeamTaskStatus.running, attempts: t.attempts + 1),
        ),
      ),
    );
    final current = await load(teamId);
    if (current == null) return;
    final live = current.run?.task(task.id) ?? task;
    final stepStarted = _clock();
    CollabActivity? stepTrace;
    final reply = await _runMateTurn(
      teamId,
      current,
      mate,
      const [],
      promptOverride: _taskPrompt(current, current.run ?? run, live),
      onSettled: (trace) => stepTrace = trace,
    );
    await _recordStep(
      teamId,
      TeamRunStep(
        id: 'step${stepStarted.microsecondsSinceEpoch.toRadixString(36)}',
        kind: TeamStepKind.task,
        title: '执行：${task.title}',
        ownerId: mate.id,
        status: reply == null ? TeamStepStatus.failed : TeamStepStatus.done,
        startedAt: stepStarted,
        endedAt: _clock(),
        model: '${mate.provider} · ${mate.model}',
        toolCalls: stepTrace?.tools.length ?? 0,
        reasoningChars: stepTrace?.reasoning.length ?? 0,
        attempts: stepTrace?.attempt ?? 1,
        note: reply == null ? '执行失败' : '已交回结果',
      ),
    );
    if (reply == null) {
      await _update(
        teamId,
        (current) => current.copyWith(
          run: current.run?.withTask(task.id, (t) => t.copyWith(status: TeamTaskStatus.failed, review: '执行失败')),
        ),
      );
      return;
    }
    await _update(
      teamId,
      (current) => current.copyWith(
        run: current.run?.withTask(
          task.id,
          (t) => t.copyWith(status: TeamTaskStatus.done, result: reply.text, review: ''),
        ),
      ),
    );
  }

  /// 审核 → 需要时返工（单任务最多两次）→ 汇总。
  Future<void> _reviewAndSummarize(String teamId, String runId) async {
    for (var round = 0; round < 3; round++) {
      final state = await load(teamId);
      final run = state?.run;
      if (state == null || run == null || run.id != runId) return;
      if (run.status == TeamRunStatus.cancelled) return;
      final done = [
        for (final task in run.tasks)
          if (task.status == TeamTaskStatus.done) task,
      ];
      final unfinished = [
        for (final task in run.tasks)
          if (task.status != TeamTaskStatus.done) task,
      ];
      if (done.isEmpty) {
        await _update(
          teamId,
          (current) => current.copyWith(
            run: current.run?.copyWith(status: TeamRunStatus.failed, note: '没有任何任务完成'),
          ),
        );
        return;
      }
      await _update(teamId, (current) => current.copyWith(run: current.run?.copyWith(status: TeamRunStatus.reviewing)));
      final decisions = await _review(teamId, state, run, done);
      var revised = false;
      await _update(teamId, (current) {
        final live = current.run;
        if (live == null) return current;
        var tasks = live.tasks;
        for (final task in tasks) {
          final decision = decisions[task.id];
          if (decision == null) continue;
          final (verdict, note) = decision;
          if (verdict == 'revise' && task.attempts <= 2) {
            revised = true;
            tasks = [
              for (final t in tasks)
                if (t.id == task.id) t.copyWith(status: TeamTaskStatus.pending, review: note) else t,
            ];
          } else {
            tasks = [
              for (final t in tasks)
                if (t.id == task.id) t.copyWith(review: note) else t,
            ];
          }
        }
        return current.copyWith(
          run: live.copyWith(tasks: tasks, status: revised ? TeamRunStatus.running : TeamRunStatus.summarizing),
        );
      });
      if (!revised) {
        await _summarize(teamId, runId, note: unfinished.isEmpty ? '' : '有 ${unfinished.length} 个任务没有完成');
        return;
      }
      await _runReadyRound(teamId, runId);
    }
    await _summarize(teamId, runId, note: '达到返工上限，用已有结果汇总');
  }

  /// 主管审核；解析不出来就当作全部通过，不让格式问题卡住交付。
  Future<Map<String, (String, String)>> _review(
    String teamId,
    TeamState state,
    TeamRun run,
    List<TeamTask> done,
  ) async {
    final lead = state.mate(run.supervisorId);
    if (lead == null) return const {};
    final listing = [for (final task in done) '任务 ${task.id}「${task.title}」：\n${_clipLong(task.result, 1200)}']
        .join('\n\n');
    final prompt = [
      '你是团队的主管，审核队友交回的结果。',
      '总目标：${run.goal}',
      '',
      listing,
      '',
      '只输出一个 JSON 代码块：',
      '{"reviews":[{"taskId":"t1","verdict":"pass","note":"一句话结论"}]}',
      'verdict 只能是 pass 或 revise；revise 表示这份结果没完成任务、需要返工。不要因为措辞不好就退回。',
    ].join('\n');
    final reviewStarted = _clock();
    CollabActivity? reviewTrace;
    final reply = await _runMateTurn(
      teamId,
      state,
      lead,
      const [],
      promptOverride: prompt,
      append: false,
      onSettled: (trace) => reviewTrace = trace,
    );
    await _recordStep(
      teamId,
      TeamRunStep(
        id: 'step${reviewStarted.microsecondsSinceEpoch.toRadixString(36)}',
        kind: TeamStepKind.review,
        title: '主管审核',
        ownerId: lead.id,
        status: reply == null ? TeamStepStatus.failed : TeamStepStatus.done,
        startedAt: reviewStarted,
        endedAt: _clock(),
        model: '${lead.provider} · ${lead.model}',
        toolCalls: reviewTrace?.tools.length ?? 0,
        reasoningChars: reviewTrace?.reasoning.length ?? 0,
        attempts: reviewTrace?.attempt ?? 1,
        note: reply == null ? '审核调用失败' : '已给出审核结论',
      ),
    );
    if (reply == null) return const {};
    return _parseReviews(reply.text);
  }

  Map<String, (String, String)> _parseReviews(String raw) {
    final text = raw.trim();
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) return const {};
    Object? decoded;
    try {
      decoded = jsonDecode(text.substring(start, end + 1));
    } on FormatException {
      return const {};
    }
    if (decoded is! Map || decoded['reviews'] is! List) return const {};
    final out = <String, (String, String)>{};
    for (final item in decoded['reviews'] as List) {
      if (item is! Map) continue;
      final id = item['taskId'] as String? ?? item['id'] as String?;
      if (id == null) continue;
      final verdict = (item['verdict'] as String? ?? 'pass').toLowerCase() == 'revise' ? 'revise' : 'pass';
      out[id] = (verdict, (item['note'] as String? ?? '').trim());
    }
    return out;
  }

  Future<void> _summarize(String teamId, String runId, {String note = ''}) async {
    final state = await load(teamId);
    final run = state?.run;
    if (state == null || run == null || run.id != runId) return;
    if (run.status == TeamRunStatus.cancelled || _aborted.contains(teamId)) return;
    final lead = state.mate(run.supervisorId);
    String summary = '';
    final summaryStarted = _clock();
    CollabActivity? summaryTrace;
    ({String text, String? toId})? reply;
    if (lead != null) {
      final results = [
        for (final task in run.tasks)
          if (task.result.trim().isNotEmpty) '「${task.title}」：\n${_clipLong(task.result, 1500)}',
      ].join('\n\n');
      final prompt = [
        '你是团队的主管。把下面这些结果汇总成一条给用户的完整答复。',
        '总目标：${run.goal}',
        if (note.isNotEmpty) '注意：$note',
        '',
        results.isEmpty ? '（没有可用的任务结果）' : results,
        '',
        '直接写答复本身；不要 JSON，不要提任务编号，不要罗列过程。用户只想要结论。',
      ].join('\n');
      reply = await _runMateTurn(
        teamId,
        state,
        lead,
        const [],
        promptOverride: prompt,
        append: false,
        onSettled: (trace) => summaryTrace = trace,
      );
      summary = reply?.text.trim() ?? '';
    }
    final modelFailed = lead != null && (reply == null || summary.isEmpty);
    if (summary.isEmpty) {
      summary = [
        for (final task in run.tasks)
          if (task.result.trim().isNotEmpty) task.result.trim(),
      ].join('\n\n');
    }
    await _recordStep(
      teamId,
      TeamRunStep(
        id: 'step${summaryStarted.microsecondsSinceEpoch.toRadixString(36)}',
        kind: TeamStepKind.summary,
        title: '主管汇总',
        ownerId: lead?.id ?? run.supervisorId,
        status: summary.isEmpty ? TeamStepStatus.failed : TeamStepStatus.done,
        startedAt: summaryStarted,
        endedAt: _clock(),
        model: lead == null ? '' : '${lead.provider} · ${lead.model}',
        modelCalled: lead != null,
        toolCalls: summaryTrace?.tools.length ?? 0,
        reasoningChars: summaryTrace?.reasoning.length ?? 0,
        attempts: summaryTrace?.attempt ?? 1,
        note: lead == null
            ? '没有主管，直接拼接任务结果'
            : (modelFailed ? (summary.isEmpty ? '汇总调用失败' : '汇总调用失败，改用已有结果') : '已生成最终答复'),
      ),
    );
    final finalNote = note.isEmpty ? '' : note;
    await _update(
      teamId,
      (current) => current.copyWith(
        run: current.run?.copyWith(
          status: summary.isEmpty ? TeamRunStatus.failed : TeamRunStatus.done,
          summary: summary,
          note: finalNote,
        ),
      ),
    );
    if (summary.isNotEmpty && lead != null) await _appendAnswer(teamId, lead, summary);
    if (summary.isEmpty) await _appendSystem(teamId, '这次没有拿到可汇总的结果。');
  }

  Future<void> _markRunCancelled(String teamId, String runId) async {
    await _update(teamId, (current) {
      final run = current.run;
      if (run == null || run.id != runId) return current;
      return current.copyWith(
        run: run.copyWith(
          status: TeamRunStatus.cancelled,
          tasks: [
            for (final task in run.tasks)
              if (task.isOpen) task.copyWith(status: TeamTaskStatus.cancelled) else task,
          ],
        ),
      );
    });
  }

  /// 应用被杀/引擎断开后继续：已完成的跳过，中断的重新排队。
  Future<TeamState?> resumeRun(String teamId) async {
    if (_gone(teamId)) return null;
    final state = await load(teamId);
    final run = state?.run;
    if (state == null || run == null || run.isTerminal) return state;
    if (_runActive.contains(teamId) || _active.contains(teamId) || _scheduler.isBusy(teamId)) return state;
    final reset = [
      for (final task in run.tasks)
        if (task.status == TeamTaskStatus.running) task.copyWith(status: TeamTaskStatus.pending) else task,
    ];
    final next = run.copyWith(
      status: TeamRunStatus.running,
      tasks: settleBlocked(reset),
      note: '',
      updatedAt: _clock(),
    );
    final updated = await _update(teamId, (current) => current.copyWith(run: next));
    unawaited(_executeRun(teamId, next));
    return updated;
  }

  Future<void> _appendSystem(String teamId, String text) => _update(teamId, (current) {
    return current.copyWith(
      messages: [
        ...current.messages,
        TeamMsg(id: _msgId(), role: TeamMsgRole.system, text: text, at: _clock()),
      ],
    );
  });

  String? _lastMateAnswer(TeamState state, String mateId) {
    for (final message in state.messages.reversed) {
      if (message.teammateId == mateId && message.role == TeamMsgRole.teammate) return message.text;
    }
    return null;
  }

  static String _lastUserText(TeamState state) {
    for (final message in state.messages.reversed) {
      if (message.role == TeamMsgRole.user) return message.text;
    }
    return '';
  }

  static bool _sameTaskStatuses(List<TeamTask> a, List<TeamTask> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id || a[i].status != b[i].status) return false;
    }
    return true;
  }

  static String _clipLong(String text, int limit) {
    final one = text.trim();
    return one.length <= limit ? one : '${one.substring(0, limit)}…';
  }

  // ---------------------------------------------------------------------------
  // 读取

  /// 进程内的最新快照（不读盘、不同步）：页面首屏与「切回来」先用它。
  ///
  /// 返回 null 表示这个进程里还没有这条团队的实时状态，调用方再走 [load]。
  TeamState? peek(String teamId) => _latest[teamId];

  Future<TeamState?> load(String teamId) async {
    final loaded = _latest[teamId] ?? await _store.load(teamId);
    if (loaded == null || _gone(teamId)) return null;
    // 读盘期间可能已有更新落盘，不让较早的读请求覆盖它。
    var state = _latest[teamId] ??= loaded;
    // 盘上还记着「谁在跑」，但这个进程里没有一轮在跑：上次进程留下的残影，
    // 擦掉再显示，免得页面永远挂着「正在跑」。
    if (state.running.isNotEmpty && !_active.contains(state.id)) {
      try {
        state = await _update(state.id, (current) => current.copyWith(running: const []));
      } on Object {
        // 擦不掉就照原样显示，不挡打开团队。
      }
    }
    // 盘上有唤醒配置但内存里没在跑（进程刚起来）：接上。
    if (state.wakeMinutes != null && !_wakeTimers.containsKey(state.id) && !_wakeChanges.containsKey(state.id)) {
      _scheduleWake(state);
    }
    return state;
  }

  /// 全部团队，最近更新的在前。
  Future<List<TeamState>> list() async {
    final all = await _store.list();
    for (final state in all) {
      _latest[state.id] = state;
    }
    return all;
  }

  /// 最近一个团队（进入团队页时先看它）。
  Future<TeamState?> latest() async {
    final all = await list();
    return all.isEmpty ? null : all.first;
  }

  Future<void> dispose() async {
    _disposed = true;
    for (final timer in _wakeTimers.values) {
      timer.cancel();
    }
    _wakeTimers.clear();
    // 不等模型网络请求；已开始的原子替换必须在 dispose 返回前结束。
    _aborted.addAll(_active);
    final pending = _queue;
    if (pending != null) await pending;
    await _events.close();
  }

  // ---------------------------------------------------------------------------
  // 单个队友的一轮

  /// 跑一位队友的一轮；成功返回它说的正文和「移交给了谁」。
  ///
  /// 可写的队友排队跑（同一团队一把写锁），只读顾问可以并行——他们不动文件。
  Future<({String text, String? toId})?> _runMate(
    String teamId,
    String mateId,
    List<CollabAttachment> attachments, {
    CollabIntent intent = CollabIntent.discussion,
  }) async {
    try {
      final state = await load(teamId);
      final mate = state?.mate(mateId);
      final gated = mate != null && !mate.readOnly && (state?.exclusiveWrite ?? true);
      if (!gated) return await _runMateOnce(teamId, mateId, attachments, intent: intent);
      return await _withWriteGate(teamId, () => _runMateOnce(teamId, mateId, attachments, intent: intent));
    } catch (_) {
      // 落盘失败等内部错误不该拖垮其他队友；这个队友这一轮没结果就是没结果。
      return null;
    }
  }

  /// 同一团队的可写回合串行：前一位收工，下一位才动文件。
  Future<T> _withWriteGate<T>(String teamId, Future<T> Function() action) {
    final previous = _writeGates[teamId] ?? Future<void>.value();
    final done = Completer<void>();
    _writeGates[teamId] = done.future;
    return previous.then((_) async {
      try {
        return await action();
      } finally {
        done.complete();
        if (identical(_writeGates[teamId], done.future)) _writeGates.remove(teamId);
      }
    });
  }

  Future<({String text, String? toId})?> _runMateOnce(
    String teamId,
    String mateId,
    List<CollabAttachment> attachments, {
    CollabIntent intent = CollabIntent.discussion,
  }) async {
    final snapshot = await load(teamId);
    if (snapshot == null || _aborted.contains(teamId)) return null;
    final mate = snapshot.mate(mateId);
    if (mate == null) return null;
    return _runMateTurn(teamId, snapshot, mate, attachments, intent: intent);
  }

  /// 「谁在跑」：内存 + 广播，不排队写盘。结束时顺手擦掉这一位的实时过程。
  void _setRunning(String teamId, String mateId, {required bool on}) {
    final current = _latest[teamId];
    if (current == null) return;
    final running = [...current.running]..remove(mateId);
    if (on) running.add(mateId);
    final activity = {...current.activity};
    if (!on) activity.remove(mateId);
    final next = current.copyWith(running: running, activity: activity);
    _latest[teamId] = next;
    _emit(next);
  }

  /// 一位队友此刻的真实进度：内存 + 广播，不写盘（每个事件一次；界面按帧合并）。
  void _setActivity(String teamId, String mateId, CollabActivity activity) {
    final current = _latest[teamId];
    if (current == null) return;
    // 已经收工的回合迟到的事件不再写回去：那一行进度得跟着人一起消失。
    if (!current.running.contains(mateId)) return;
    final next = current.copyWith(activity: {...current.activity, mateId: activity});
    _latest[teamId] = next;
    _emit(next);
  }

  /// 记一条任务图内部过程（V5.1 · P0 · 2.3）。
  ///
  /// 只挂在这一轮的任务图上；旧会话没有 `run` 时什么都不写。上限 60 条，
  /// 超出丢最早的，避免一张长任务把整个团队 JSON 撑大。
  Future<void> _recordStep(String teamId, TeamRunStep step) async {
    final live = _latest[teamId];
    if (live == null || live.run == null) return;
    await _update(teamId, (current) {
      final run = current.run;
      if (run == null) return current;
      final next = [...run.process, step];
      return current.copyWith(run: run.copyWith(process: next.length <= 60 ? next : next.sublist(next.length - 60)));
    });
  }

  /// 一位队友的一轮正文：开会话、问、落答案或失败，失败重试一次。
  ///
  /// **所有**模型调用都从这里进 [_scheduler]：群聊回合、主管规划、任务执行、
  /// 审核、返工、汇总、恢复。上一个请求真的结束（返回/失败/取消）之后，下一个
  /// 才会拿到通道——不是靠 UI 隐藏气泡，是底层串行。
  Future<({String text, String? toId})?> _runMateTurn(
    String teamId,
    TeamState snapshot,
    Teammate mate,
    List<CollabAttachment> attachments, {

    /// 任务图执行时用任务专属说明；空则用群聊上下文。
    String? promptOverride,

    /// 规划/审核/汇总这类内部调用不把原文写进群聊。
    bool append = true,

    /// 这一轮的意图：问候/讨论不套执行口吻（v4.3 · P0-B）。
    CollabIntent intent = CollabIntent.discussion,

    /// 收尾时交出最后一次尝试的完整过程快照（含失败时的思考与工具）。
    /// 只有任务图内部步骤需要它；群聊消息仍以落盘消息为准。
    void Function(CollabActivity trace)? onSettled,
  }) {
    if (_gone(teamId)) return Future<({String text, String? toId})?>.value(null);
    return _scheduler.run(teamId, () async {
      // 拿到通道时再问一次：排队等通道的这段时间里可能已经被删了。
      if (_gone(teamId)) return null;
      // 「谁在跑」和实时过程只在这里记账：页面上谁在动一目了然；跑完
      // （含失败、取消）一起擦掉，不留一条「还在动」的残影。
      _setRunning(teamId, mate.id, on: true);
      try {
        return await _runMateTurnBody(
          teamId,
          snapshot,
          mate,
          attachments,
          promptOverride: promptOverride,
          append: append,
          intent: intent,
          onSettled: onSettled,
        );
      } finally {
        _setRunning(teamId, mate.id, on: false);
      }
    }, label: mate.name);
  }

  Future<({String text, String? toId})?> _runMateTurnBody(
    String teamId,
    TeamState snapshot,
    Teammate mate,
    List<CollabAttachment> attachments, {
    String? promptOverride,
    bool append = true,
    CollabIntent intent = CollabIntent.discussion,
    void Function(CollabActivity trace)? onSettled,
  }) async {
    final prompt = promptOverride ?? _prompt(snapshot, mate, intent: intent);
    var sessionId = snapshot.sessions[mate.id];
    String? lastError;
    CollabFailure? lastFailure;
    // 尝试代次：超时/取消后旧会话流可能还在吐事件，只有当前代次能写进进度。
    var generation = 0;
    // 这一轮的总起点：重试也传同一个，等待秒数累计而不是每试一次归零
    // （V5.0.2 · P1 · 6）。
    final turnStart = _clock();
    // 这一位的思考链路计数（只数次数与长度，不留正文）。
    var reasoningTrace = const CollabStreamStats();
    // 当前 attempt 的完整过程快照：每次重试重置；只接受当前代次的事件。
    // 失败/超时也要把它随失败消息落盘，历史里仍能展开看当时的思考与工具。
    var attemptTrace = CollabActivity(
      phase: CollabActivityPhase.thinking,
      startedAt: turnStart,
      attempt: 1,
      totalAttempts: 2,
    );
    try {
      for (var attempt = 1; attempt <= 2; attempt++) {
        if (_aborted.contains(teamId)) return null;
        final gen = ++generation;
        // 快照属于 attempt：新一次尝试从空白开始，旧 attempt 的迟到事件
        // 被 gen 挡在门外，不会污染这一份。
        attemptTrace = CollabActivity(
          phase: CollabActivityPhase.thinking,
          startedAt: turnStart,
          attempt: attempt,
          totalAttempts: 2,
        );
        String? registered;
        try {
          if (sessionId == null) {
            sessionId = await _driver.openSession(_seatOf(mate), workspaceId: workspaceId);
            if (sessionId.isEmpty) throw StateError('会话没有返回 sessionId');
            final created = sessionId;
            // 先落盘会话 id 再发消息：进程中途被杀时下次还能接上同一会话。
            await _update(teamId, (current) => current.copyWith(sessions: {...current.sessions, mate.id: created}));
            // 登记它属于这个团队的哪位队友（失败也不影响这一轮）。
            try {
              await onSession?.call((
                sessionId: created,
                label: mate.name,
                ownerId: teamId,
                parentLabel: snapshot.messages.where((m) => m.role == TeamMsgRole.user).firstOrNull?.text,
              ));
            } on Object {
              // 登记只是给历史列表用的，不能挡住群聊。
            }
            if (_aborted.contains(teamId)) {
              // 取消发生在开会话/落盘的当口：刚开出来的会话也停掉，别留着它空转。
              unawaited(_driver.cancel(created).catchError((_) {}));
              return null;
            }
          }
          final sid = sessionId;
          _inflight.putIfAbsent(teamId, () => <String>{}).add(sid);
          registered = sid;
          if (_aborted.contains(teamId)) {
            // 取消发生在开会话/登记的当口：这一轮还没发出去，直接停下。
            unawaited(_driver.cancel(sid).catchError((_) {}));
            return null;
          }
          // v4.6 · P0-4：收尾时的公开思考与工具轨迹，随这条队友消息一起落盘。
          final outcome = await runTurnObserved(
            driver: _driver,
            sessionId: sid,
            text: prompt,
            timeout: turnTimeout,
            // 附件只在这一位第一次拿到消息时投递，后续轮次已经在会话上下文里。
            attachments: snapshot.sessions[mate.id] == null ? attachments : const [],
            onActivity: (activity) {
              // 旧 attempt 迟到的事件不能覆盖新 attempt 的正文/阶段。
              if (gen == generation) {
                attemptTrace = activity;
                _setActivity(teamId, mate.id, activity);
              }
            },
            onTrace: (activity) {
              if (gen == generation) attemptTrace = activity;
            },
            onStats: (counts) {
              // 旧 attempt 的尾巴不能改写这一位的诊断。
              if (gen == generation) reasoningTrace = counts;
            },
            startedAt: turnStart,
            attempt: attempt,
            totalAttempts: 2,
          );
          if (_aborted.contains(teamId)) return null;
          final text = outcome.text.trim();
          if (outcome.isCompleted && text.isNotEmpty) {
            final parsed = parseHandoff(snapshot.teammates, text);
            final body = parsed.text.isEmpty && parsed.toId != null ? '（这件事交给下一位）' : parsed.text;
            if (append) {
              await _appendAnswer(
                teamId,
                mate,
                body,
                handoffTo: parsed.toId,
                reasoning: attemptTrace.reasoning,
                tools: attemptTrace.tools,
              );
            }
            return (text: body, toId: parsed.toId);
          }
          lastError = _reasonOf(outcome);
          lastFailure = outcome.kind == TurnKind.completed ? null : outcome.failure;
          // 被中断/取消的回合不再重发：用户已经让它停了。
          if (outcome.kind == TurnKind.aborted) break;
        } catch (error) {
          if (_aborted.contains(teamId)) return null;
          lastError = '$error';
          lastFailure = CollabFailure.of(error: lastError);
        } finally {
          if (registered != null) _inflight[teamId]?.remove(registered);
        }
        if (attempt >= 2) break;
        // 明确的权限拒绝 / 凭据缺失 / 策略拦截：同一个请求再发一次只会再被拒。
        if (lastFailure != null && !lastFailure.retryable) break;
        await _pause(_retryDelay(lastError));
      }
    } finally {
      // 成功、失败、取消都要留下这一位的思考诊断（V5.0.3 · P1 · 4.1）。
      await _reportReasoning(teamId, mate, reasoningTrace);
      // 任务图内部步骤需要最后一次 attempt 的真实过程；群聊消息不用它。
      onSettled?.call(attemptTrace);
    }
    if (append) {
      await _appendFailure(
        teamId,
        mate,
        lastError ?? '调用失败',
        lastFailure,
        reasoning: attemptTrace.reasoning,
        tools: attemptTrace.tools,
      );
    }
    return null;
  }

  /// 发一份队友级思考诊断：只带计数与状态，不含思考正文。
  Future<void> _reportReasoning(String teamId, Teammate mate, CollabStreamStats trace) async {
    final callback = onReasoning;
    if (callback == null) return;
    if (_aborted.contains(teamId)) return;
    final state = _latest[teamId];
    if (state == null) return;
    final last = state.messages.reversed
        .where((m) => m.role == TeamMsgRole.teammate && m.teammateId == mate.id)
        .firstOrNull;
    try {
      callback(
        CollabReasoningReport(
          seatId: mate.id,
          seatName: mate.name,
          provider: mate.provider,
          model: mate.model,
          reasoningEffort: mate.reasoningEffort,
          catalogDeclares: declaresReasoning?.call(_seatOf(mate)),
          thoughtDeltas: trace.thoughtDeltas,
          finalReasoningPart: trace.finalReasoningPart,
          reasoningChars: trace.reasoningChars,
          activityReasoning: trace.reasoningChars > 0,
          // 这一轮真的把思考写进了消息（历史重进还能看到）。
          persisted: trace.reasoningChars > 0 && (last?.reasoning.trim().isNotEmpty ?? false),
          started: trace.started,
          textDeltas: trace.textDeltas,
          toolCalls: trace.toolCalls,
          toolFailures: trace.toolFailures,
          firstTextMs: trace.firstTextMs,
          replacedFinalText: trace.replacedFinalText,
          persistedTools: last?.tools.isNotEmpty ?? false,
        ),
      );
    } on Object {
      // 诊断失败不影响这一位真实的结果。
    }
  }

  static String _reasonOf(TurnOutcome outcome) {
    final error = outcome.error?.trim();
    if (error != null && error.isNotEmpty) return error;
    return switch (outcome.kind) {
      TurnKind.completed => '空回复',
      TurnKind.aborted => '被中断',
      TurnKind.failed => '调用失败',
    };
  }

  Future<void> _appendAnswer(
    String teamId,
    Teammate mate,
    String text, {
    String? handoffTo,
    String reasoning = '',
    List<CollabToolStep> tools = const [],
  }) => _update(teamId, (current) {
    final messages = [
      ...current.messages,
      TeamMsg(
        id: _msgId(),
        role: TeamMsgRole.teammate,
        teammateId: mate.id,
        text: text,
        at: _clock(),
        handoffTo: handoffTo,
        // v4.6 · P0-4：收尾时一并落盘，历史里能展开看当时的思考与工具。
        reasoning: reasoning,
        tools: tools,
      ),
    ];
    return current.copyWith(
      messages: messages,
      // 它已经看过群里到目前为止的全部内容（含自己这条）。
      cursors: {...current.cursors, mate.id: messages.length},
    );
  });

  /// 落一条失败消息（V5.0.3 · P0 · 2.2）：正文留空，只存真实错误原文与
  /// 类别；界面上是一行「失败：类别」+ 可展开详情，不伪造任何回答。
  ///
  /// V5.1 · P0 · 2.2：失败前已经产生的思考与工具也随消息落盘。它们属于
  /// 这最后一次 attempt（旧 attempt 的迟到事件已被代次挡掉），历史重进仍能
  /// 展开；不是重新生成，也不把失败说成回答。
  Future<void> _appendFailure(
    String teamId,
    Teammate mate,
    String error,
    CollabFailure? failure, {
    String reasoning = '',
    List<CollabToolStep> tools = const [],
  }) => _update(teamId, (current) {
    return current.copyWith(
      messages: [
        ...current.messages,
        TeamMsg(
          id: _msgId(),
          role: TeamMsgRole.teammate,
          teammateId: mate.id,
          text: error,
          at: _clock(),
          failed: true,
          failureKind: failure?.kind.name ?? CollabFailure.of(error: error).kind.name,
          reasoning: reasoning,
          tools: tools,
        ),
      ],
    );
  });

  // ---------------------------------------------------------------------------
  // 提示词

  /// 拼一个队友这一轮看到的全部内容：自己是谁、别人是谁、群里新发生了什么、
  /// 现在要回应的那句话。
  String _prompt(TeamState state, Teammate mate, {CollabIntent intent = CollabIntent.discussion}) {
    final isLead = state.leadId == mate.id;
    final buffer = StringBuffer()..writeln('你是团队里的「${mate.name}」。');
    if (mate.brief.trim().isNotEmpty) buffer.writeln('你的角色：${mate.brief.trim()}');
    final others = [
      for (final other in state.teammates)
        if (other.id != mate.id) other,
    ];
    if (others.isEmpty) {
      buffer.writeln('这个团队目前只有你一个人。');
    } else {
      final list = [
        for (final other in others) other.brief.trim().isEmpty ? other.name : '${other.name}（${other.brief.trim()}）',
      ];
      buffer.writeln('团队其他成员：${list.join('、')}。');
    }
    if (mate.readOnly) {
      buffer.writeln('你是团队的只读顾问：只给分析、方案和结论，不要修改文件，也不要执行会产生副作用的命令。');
    }
    if (isLead) {
      buffer
        ..writeln('你是这个团队的主管：能自己做的就自己做；需要别人动手时，在回复里用 @名字 说明要他做什么，')
        ..writeln('系统会把你的话转给他们，他们答完你也能看到。');
    } else {
      buffer.writeln('如果这件事该由别的队友接手，在回复最后单独写一行「移交 @名字」；不要替别人作答。');
    }
    buffer
      ..writeln('你们在一个群聊里，各答各的那一份：不要假装别人已经回答。')
      ..writeln('直接说内容，不要复述这段说明。');
    if (intent.isSocial) {
      // 问候/短互动：自然接一句就好，不展开工作、不写报告（v4.3 · P0-B · 3.3）。
      buffer
        ..writeln('用户这句只是打招呼或简短互动：用一两句话自然回应，不要提以前的工程任务，')
        ..writeln('不要写分析报告，也不要假装有任务要执行。');
    }

    final ask = _lastAsk(state.messages);
    // 资料只属于带着它的那条用户消息（v4.3 · P0-A · 2.4）：这一句没有指代
    // 此前内容时，一个字都不补——上一次交代的仓库/方案不再污染新消息。
    final askContext = ask == null ? '' : CollabContextPolicy.gate(ask.text, ask.context);
    if (askContext.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln(askContext);
    }
    if (intent == CollabIntent.execution && ask != null) {
      buffer
        ..writeln()
        ..writeln('用户这一句要求真的动手做事：给出你能直接交付的结果或方案，不要只复述计划。');
    }
    final from = (state.cursors[mate.id] ?? 0).clamp(0, state.messages.length);
    final relay = <TeamMsg>[];
    for (var i = from; i < state.messages.length; i++) {
      final msg = state.messages[i];
      if (msg.teammateId == mate.id) continue; // 自己说过的话在会话里，不重复喂
      if (ask != null && msg.id == ask.id) continue; // 要回应的那句单独放
      relay.add(msg);
    }
    final tail = relay.length > contextLimit ? relay.sublist(relay.length - contextLimit) : relay;
    if (tail.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('【群里刚发生的事】');
      for (final msg in tail) {
        buffer.writeln('${_who(state, msg)}：${_clip(msg.text)}');
      }
    }
    // 有人明确把活交给这位队友：单独提一句，别让它埋在群聊流水里。
    for (var i = state.messages.length - 1; i >= from; i--) {
      final msg = state.messages[i];
      if (msg.handoffTo != mate.id) continue;
      buffer
        ..writeln()
        ..writeln('【这件事交给你了】')
        ..writeln('${_who(state, msg)} 把下面的活交给了你：')
        ..writeln(_clip(msg.text));
      break;
    }
    if (ask != null) {
      buffer
        ..writeln()
        ..writeln('【现在需要你回应】')
        ..writeln(ask.text);
    }
    return buffer.toString();
  }

  static TeamMsg? _lastAsk(List<TeamMsg> messages) {
    for (var i = messages.length - 1; i >= 0; i--) {
      if (messages[i].role == TeamMsgRole.user) return messages[i];
    }
    return null;
  }

  static String _who(TeamState state, TeamMsg msg) => switch (msg.role) {
    TeamMsgRole.user => '我（用户）',
    TeamMsgRole.teammate => state.mate(msg.teammateId ?? '')?.name ?? '队友',
    TeamMsgRole.system => '系统',
  };

  static final _space = RegExp(r'\s+');

  String _clip(String text) {
    final one = text.replaceAll(_space, ' ').trim();
    return one.length <= contextChars ? one : '${one.substring(0, contextChars)}…';
  }

  static SeatSpec _seatOf(Teammate mate) => SeatSpec(
    id: mate.id,
    provider: mate.provider,
    model: mate.model,
    reasoningEffort: mate.reasoningEffort,
    label: mate.name,
    agentPreset: mate.agentPreset,
    // V5.0.3 · P0 · 3.5：队友自己的权限预设；只读队友在开会话时强制只读。
    permissionPreset: mate.permissionPreset,
    readOnly: mate.readOnly,
  );

  // ---------------------------------------------------------------------------
  // 队列与并发

  /// 同一团队串行：一条消息的答复全部落盘之后，才轮到下一条。
  Future<T> _serial<T>(String teamId, Future<T> Function() action) {
    final previous = _locks[teamId] ?? Future<void>.value();
    final done = Completer<void>();
    _locks[teamId] = done.future;
    return previous.then((_) async {
      try {
        return await action();
      } finally {
        done.complete();
        if (identical(_locks[teamId], done.future)) _locks.remove(teamId);
      }
    });
  }

  /// 群聊默认顺序回答：一个接一个，同一时刻只有一位在说话（方案第五部分）。
  ///
  /// 任务图的执行走自己的调度（[_scheduler]），不受这里影响；需要真正并行
  /// 群聊发言时显式传 [concurrency]。
  Future<void> _each(List<String> ids, Future<void> Function(String id) task, {int concurrency = 1}) async {
    if (ids.isEmpty) return;
    final limit = concurrency.clamp(1, ids.length);
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= ids.length) return;
        await task(ids[index]);
      }
    }

    await Future.wait([for (var i = 0; i < limit; i++) worker()]);
  }

  /// 串行更新：读最新 → 改 → 原子落盘 → 广播。
  Future<TeamState> _update(String teamId, TeamState Function(TeamState current) mutate) {
    final task = (_queue ?? Future<void>.value()).then((_) async {
      if (_disposed) throw StateError('团队编排器已释放');
      // 团队已经删掉：迟到的这一笔不能再落盘，否则历史里会复活一条。
      if (_deleted.contains(teamId)) throw StateError('团队已删除：$teamId');
      final current = _latest[teamId] ?? await _store.load(teamId);
      if (current == null) throw StateError('团队不存在：$teamId');
      final next = mutate(current).copyWith(updatedAt: _clock(), rev: current.rev + 1);
      // running 描述的是「这个进程此刻谁在跑」，不写进盘：进程被杀后
      // 下次打开就不会以为还在跑。
      await _store.save(next.copyWith(running: const []));
      _latest[teamId] = next;
      _emit(next);
      return next;
    });
    // 只允许最后一笔清空队尾；写失败仍由原 task 报给调用方。
    late final Future<void> tail;
    void clearTail() {
      if (identical(_queue, tail)) _queue = null;
    }

    tail = task.then<void>((_) => clearTail(), onError: (Object _) => clearTail());
    _queue = tail;
    return task;
  }

  void _emit(TeamState state) {
    if (_disposed || _events.isClosed) return;
    _events.add(state);
  }
}
