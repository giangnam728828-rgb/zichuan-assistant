// 团队：统一聊天工作区里的一种模式（总方案 v4）。
//
// 不再是独立整页：ChatScreen 是唯一聊天根页面，这里只提供团队的内容——
// 群聊时间线、@ 点名、成员管理、运行恢复。顶栏由统一的 ChatHeader 渲染，
// 本视图把标题/状态/菜单动作发布到 [header]。
//
// 启动分两段（方案九）：
// 第一段：只读本地 TeamStore，确定/创建团队，立刻呈现时间线和输入栏——
// 不等 TeamOrchestrator、不等引擎连接、不等历史登记。
// 第二段：后台连编排器、订阅队友状态、登记内部子会话、恢复运行/审批。
//
// 编排在 [TeamOrchestrator]（lib/team/），进程级共享：切到议会/聊天不打断
// 正在答的队友，回来还能接着看。

import 'dart:async';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../collab/collab_approval_banner.dart';
import '../../collab/collab_context_pack.dart';
import '../../collab/collab_frame_updates.dart';
import '../../collab/collab_task_context.dart';
import '../../collab/github_delivery.dart';
import '../../collab/collab_approvals.dart';
import '../../collab/collab_export.dart';
import '../../collab/collab_runtime.dart' show sharedTeamOrchestrator;
import '../../collab/collab_session_book.dart';
import '../../council/collab_models.dart';
import '../../council/collab_orchestrator.dart';
import '../../state/attachments.dart';
import '../../state/chat_state.dart';
import '../../state/conversation_mode_state.dart';
import '../../state/features_state.dart';
import '../../state/hosts_state.dart';
import '../../state/new_chat_modes.dart';
import '../../state/models_state.dart';
import '../../state/read_list_identity.dart';
import '../../state/render_snapshot.dart';
import '../../team/team_tasks.dart';
import '../../team/team_models.dart';
import '../../team/team_store.dart';
import '../../team/team_orchestrator.dart';
import '../chat/model_brand_mark.dart';
import '../chat/new_chat_options.dart';
import '../chat/widgets/attachments.dart';
import '../chat/widgets/plus_panel.dart';
import '../chat/shared/conversation_mode_host.dart';
import '../chat/shared/restore_preview.dart';
import '../chat/shared/conversation_transcript.dart';
import '../chat/model_sheet.dart' show shortModelName;
import '../shell/root_tab.dart';
import '../theme/app_icons.dart';
import '../collab/collab_kit.dart';
import '../collab/github_credential_sheet.dart';
import '../collab/collab_members.dart';
import '../../collab/collab_conversations.dart' show collabHistoryProvider, teamRootProvider, teamStoreProvider;

/// 进程级共享的团队编排器：离开视图不打断在跑的队友。
TeamOrchestrator? _shared;
DshClient? _sharedClient;

class TeamModeView extends ConsumerStatefulWidget {
  const TeamModeView({
    super.key,
    this.orchestrator,
    this.teamId,
    this.createNew = true,
    this.resumeLatest = false,
    this.teamStoreRoot,
    this.header,
    this.topInset = 0,
    this.parentSessionId,
    this.draftController,
    this.composerFocus,
    this.onChrome,
  });

  /// 测试注入用；生产为空，视图自己建（进程级共享）实例。
  final TeamOrchestrator? orchestrator;

  /// 从历史记录或通知打开的那个团队；空表示新会话。
  final String? teamId;

  /// 没给 [teamId] 时是否新建一条团队会话。
  final bool createNew;

  /// 没有指定的团队时，先恢复最近一条（冷启动恢复走这条）；
  /// 一条都没有才新建。
  final bool resumeLatest;

  /// 测试注入的团队目录；生产为空，走 [teamRootProvider]。
  final Future<Directory> Function()? teamStoreRoot;

  /// 统一顶栏的信息通道；测试里可以不接。
  final ValueNotifier<CollabHeaderInfo?>? header;

  /// 顶栏（含状态栏）高度。
  final double topInset;

  /// 这一页所在的普通聊天会话：用户「前面那一大段方案」就在它的历史里。
  /// 团队队友各自开会话，发送时从这里检索资料一并带给主管。
  final String? parentSessionId;

  /// 宿主持有的常驻草稿：切换模式不重建输入框，焦点与文字都留着。
  final TextEditingController? draftController;

  /// 宿主那条输入框的焦点：插件插完文字要回焦到同一个框。
  final FocusNode? composerFocus;

  /// 把横幅 / 错误行 / 输入栏配置发布给宿主。
  final ValueChanged<CollabChrome>? onChrome;

  @override
  ConsumerState<TeamModeView> createState() => _TeamModeViewState();
}

class _TeamModeViewState extends ConsumerState<TeamModeView> {
  /// 优先用宿主给的常驻控制器（切模式不丢焦点）；单独使用时自己建一条。
  late final TextEditingController _draft = widget.draftController ?? TextEditingController();
  bool get _ownsDraft => widget.draftController == null;

  TeamOrchestrator? _orchestrator;
  TeamStore? _store;
  StreamSubscription<TeamState>? _sub;
  CollabApprovalInbox? _inbox;
  TeamState? _team;
  bool _loading = true;

  /// 正在提交新消息 / 恢复运行：只锁发送，不锁停止。
  bool _submitting = false;

  /// 已经点过停止：等取消结果期间禁止重复点。
  bool _stopping = false;
  String? _error;

  /// S7：最后一次收到真实事件的时间；副标题据此显示「已等待 N 秒」。
  DateTime _lastBeatAt = DateTime.now();
  Timer? _waitTicker;

  /// 已选、未发送的附件（S6：与普通聊天同一套选择与预算）。
  List<DraftAttachment> _drafts = const [];

  /// 这一轮对应的任务上下文 id（与团队 runId 同源）。
  String? _taskId;

  /// 已经呈现过的消息：切回旧团队时不再重播每条消息的进场。
  final _seenMessages = <String>{};

  /// 时间线的滚动控制器：恢复会话后停在最新一轮，跟随规则由时间线管。
  /// 消息记录：与普通聊天、议会同一套时间线引擎。
  final _transcript = ConversationTranscriptController();

  late final String _hostKey = conversationHostKey(ref.read(activeHostProvider));

  /// 应用级容器：共享编排器活得比视图久。
  ///
  /// 长生命周期回调（declaresReasoning / inherited / onSession）和「页面关掉
  /// 了也要完成」的落盘只能读它，不能抓页面的 [ref]（V5.0.4 · P0 · 2.2）。
  late final ProviderContainer _app;

  @override
  void initState() {
    super.initState();
    _app = ProviderScope.containerOf(context, listen: false);
    unawaited(_bootLocal());
  }

  @override
  void dispose() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
    _waitTicker?.cancel();
    _sub?.cancel();
    _teamFrames.dispose();
    _inbox?.dispose();
    if (_ownsDraft) _draft.dispose();
    super.dispose();
  }

  final _timers = <Timer>{};
  final _initTrace = <String, String>{};
  bool _engineBooting = false;

  Future<T?> _limit<T>(Future<T> future, Duration limit) {
    final completer = Completer<T?>();
    late Timer timer;
    void settle(void Function() done) {
      timer.cancel();
      _timers.remove(timer);
      if (!completer.isCompleted) done();
    }

    timer = Timer(limit, () => settle(() => completer.complete(null)));
    _timers.add(timer);
    future.then(
      (value) => settle(() => completer.complete(value)),
      onError: (Object error, StackTrace stack) => settle(() => completer.completeError(error, stack)),
    );
    return completer.future;
  }

  void _trace(String phase, Stopwatch watch, [Object? error]) {
    final line = error == null ? '${watch.elapsedMilliseconds} ms' : 'failed: $error';
    _initTrace[phase] = line;
    debugPrint('[team boot] $phase: $line');
  }

  // ---------------------------------------------------------------------------
  // 第一段：只读本地 TeamStore，立刻出聊天界面（方案九）

  Future<void> _bootLocal() async {
    final watch = Stopwatch()..start();
    try {
      // 测试注入的编排器自带仓库（内存实现）；生产走本地 TeamStore。
      final override = widget.teamStoreRoot;
      final TeamStore store =
          widget.orchestrator?.store ??
          (override != null ? TeamStore(await override()) : await ref.read(teamStoreProvider.future));
      _store = store;
      _trace('teamStoreReady', watch);

      TeamState? team;
      if (widget.teamId case final id?) team = await store.load(id);
      if (team == null && widget.resumeLatest) team = await store.latest();
      if (team == null) team = await _createLocal(store);
      // v4.3 · P0-J：进程内已有这一轮的实时快照（切走再切回来 / 从历史打开），
      // 先用它出首屏——正在生成的正文、正在答的队友立刻可见，不等引擎。
      final live = _shared?.peek(team.id);
      if (live != null && live.rev >= team.rev) team = live;
      if (!mounted) return;
      setState(() {
        _team = team;
        _loading = false;
      });
      _remember(team);
      _restoreDraft(team);
      _seenMessages.addAll([for (final msg in team.messages) msg.id]);
      _trace('showTeam', watch);
    } on Object catch (error) {
      _trace('bootLocal', watch, error);
      if (mounted) {
        setState(() {
          _error = '团队记录没能读出来：$error';
          _loading = false;
        });
      }
    }
    // 第二段：引擎/编排器，全部后台。
    unawaited(_bootEngine());
  }

  /// 新团队：默认沿用上一个团队的队友配置（复制成独立的一份），没有就按
  /// 已缓存的模型目录给两位；目录还没到就先建一条空会话，聊天里再补。
  /// 不复制旧团队的消息与运行任务，两个团队不共享可变消息列表。
  Future<TeamState> _createLocal(TeamStore store) async {
    final mates = <Teammate>[];
    final past = await store.list();
    if (past.isNotEmpty) {
      final source = past.first;
      var index = 0;
      for (final mate in source.teammates) {
        mates.add(
          Teammate(
            id: 'mate-${DateTime.now().microsecondsSinceEpoch}-${index++}',
            name: mate.name,
            brief: mate.brief,
            provider: mate.provider,
            model: mate.model,
            reasoningEffort: mate.reasoningEffort,
            readOnly: mate.readOnly,
            agentPreset: mate.agentPreset,
          ),
        );
      }
    }
    if (mates.isEmpty) {
      // 读盘之后才走到这里：页面可能已经销毁，目录从应用级容器读。
      final catalog = _app.read(currentModelCatalogProvider);
      if (catalog != null) {
        // V4.4 · 7.5：默认给一支「有身份」的小队，而不是「队友 1/2」这种
        // 占位名。名字可以随时改，brief 也会进入主管的规划提示词。
        const roles = [
          ('队长', '负责拆解任务、分派队友、审核并汇总最终结果'),
          ('研究员', '查资料、读代码、把事实、约束和风险讲清楚'),
          ('实现者', '动手改代码、跑命令，交付可运行的结果'),
          ('审查者', '检查错误、回归风险和遗漏，必要时要求返工'),
        ];
        for (final group in catalog.groups) {
          for (final info in group.models) {
            if (mates.length >= 2) break;
            final (name, brief) = roles[mates.length];
            mates.add(
              Teammate(
                id: 'mate-${DateTime.now().microsecondsSinceEpoch}-${mates.length}',
                name: name,
                brief: brief,
                provider: info.provider,
                model: info.id,
              ),
            );
          }
          if (mates.length >= 2) break;
        }
      }
    }
    final normalized = normalizeTeammates(mates);
    final now = DateTime.now();
    final state = TeamState(
      id: 't${now.microsecondsSinceEpoch.toRadixString(36)}',
      teammates: normalized,
      leadId: normalized.isNotEmpty ? normalized.first.id : null,
      createdAt: now,
      updatedAt: now,
      rev: 1,
    );
    await store.save(state);
    return state;
  }

  // ---------------------------------------------------------------------------
  // 第二段：编排器、订阅、历史登记、运行恢复（全部不挡首帧）

  Future<void> _bootEngine() async {
    if (_engineBooting) return;
    _engineBooting = true;
    try {
      final watch = Stopwatch()..start();
      final orchestrator = await _ensureOrchestratorSafely(watch);
      if (orchestrator == null || !mounted) return;
      _listen();
      // 把已经建过的团队会话补登记进协作登记表：老会话不再单列在历史里。
      // 用 _limit 而不是 Future.timeout：页面销毁时计时器一起取消，测试不会
      // 报「Timer still pending」，登记本身仍走应用级容器完成。
      unawaited(
        _limit(
          _registerPastSessions(orchestrator),
          const Duration(seconds: 6),
        ).then<void>((_) {}).catchError((Object error) => _trace('registerPastSessions', watch, error)),
      );
      // 让编排器认一遍当前团队：擦掉上次进程留下的「在跑」残影、接上定时唤醒。
      final team = _team;
      if (team != null) {
        try {
          final loaded = await _limit(orchestrator.load(team.id), const Duration(seconds: 4));
          _trace('loadTeam', watch);
          if (mounted && loaded != null && loaded.rev >= team.rev) {
            setState(() => _team = loaded);
          }
        } on Object catch (error) {
          _trace('loadTeam', watch, error);
        }
      }
      _watchApprovals();
    } finally {
      _engineBooting = false;
    }
  }

  Future<TeamOrchestrator?> _ensureOrchestratorSafely(Stopwatch watch) async {
    try {
      final orchestrator = await _limit(_ensureOrchestrator(), const Duration(seconds: 8));
      _trace('ensureOrchestrator', watch);
      return orchestrator;
    } on Object catch (error) {
      _trace('ensureOrchestrator', watch, error);
      if (mounted) setState(() => _error = '还没连上引擎，团队暂时只能看记录。');
    }
    return null;
  }

  /// 连接换了：旧订阅作废，按新客户端重建编排器。
  void _onConnectionChanged() {
    _sub?.cancel();
    _sub = null;
    _orchestrator = null;
    unawaited(_bootEngine());
  }

  void _listen() {
    if (_sub != null) return;
    final orchestrator = _orchestrator;
    if (orchestrator == null) return;
    _sub = orchestrator.events.listen((state) {
      final current = _team;
      if (!mounted || current == null || current.id != state.id) return;
      _lastBeatAt = DateTime.now();
      _invalidateHistory();
      _armWaitTicker();
      _syncTaskProgressThrottled(state);
      // 与议会同一条规则：逐 delta 的事件交给帧同步合并器，同一帧只重建
      // 一次；全部结束、阶段变化、新消息立即上屏（V5.0.5 · P0 · 4）。
      _pushTeam(state, immediate: _teamNeedsImmediate(_team, state));
    });
  }

  /// 帧同步上屏：唯一的一层合并，不再有固定 Timer。
  late final FrameCoalescer<TeamState> _teamFrames = FrameCoalescer<TeamState>(onFlush: _flushTeam);

  void _pushTeam(TeamState state, {bool immediate = false}) {
    _teamFrames.push(state, immediate: immediate || state.running.isEmpty);
  }

  void _flushTeam(TeamState state) {
    if (!mounted) return;
    setState(() => _team = state);
  }

  bool _teamNeedsImmediate(TeamState? before, TeamState now) {
    if (before == null) return true;
    if (now.running.isEmpty) return true;
    if (before.run?.status != now.run?.status) return true;
    if (before.messages.length != now.messages.length) return true;
    return false;
  }

  /// 任务进度只在阶段/任务图真的变化时同步：逐 delta 都写一遍会让整个
  /// 任务中心跟着每个 token 重建。
  String? _lastTaskProgress;
  void _syncTaskProgressThrottled(TeamState team) {
    final run = team.run;
    final signature =
        '${team.running.length}|${run?.status.name}|'
        '${run?.tasks.map((task) => '${task.id}:${task.status.name}').join(',')}';
    if (signature == _lastTaskProgress) return;
    _lastTaskProgress = signature;
    _syncTaskProgress(team);
  }

  /// 把团队的任务图与运行状态写进任务上下文（落盘）。
  void _syncTaskProgress(TeamState team) {
    final taskId = _taskId;
    if (taskId == null) return;
    final run = team.run;
    final stage = run == null
        ? (team.running.isEmpty ? CollabTaskStage.planning : CollabTaskStage.running)
        : switch (run.status) {
            TeamRunStatus.planning => CollabTaskStage.planning,
            TeamRunStatus.running => CollabTaskStage.running,
            TeamRunStatus.reviewing || TeamRunStatus.summarizing => CollabTaskStage.running,
            TeamRunStatus.done => CollabTaskStage.done,
            TeamRunStatus.failed => CollabTaskStage.failed,
            TeamRunStatus.cancelled => CollabTaskStage.cancelled,
          };
    final items = [
      for (final task in run?.tasks ?? const [])
        CollabTaskItem(
          id: task.id,
          title: task.title,
          owner: team.mate(task.ownerId)?.name ?? task.ownerId,
          deps: task.deps,
          status: switch (task.status) {
            TeamTaskStatus.done => CollabTaskStage.done,
            TeamTaskStatus.failed => CollabTaskStage.failed,
            TeamTaskStatus.cancelled => CollabTaskStage.cancelled,
            TeamTaskStatus.running || TeamTaskStatus.reviewing => CollabTaskStage.running,
            _ => CollabTaskStage.planning,
          },
          result: task.result,
        ),
    ];
    unawaited(
      ref
          .read(collabTaskProvider.notifier)
          .patch(
            taskId,
            (current) => current.copyWith(
              stage: stage,
              items: items,
              // 主管规划/审核/汇总与成员执行的真实过程：任务工作台展开可见，
              // 不进群聊正文（V5.1 · P0 · 2.3）。
              process: [
                for (final step in run?.process ?? const <TeamRunStep>[])
                  CollabTaskProcessStep(
                    id: step.id,
                    title: step.title,
                    owner: team.mate(step.ownerId)?.name ?? step.ownerId,
                    status: step.status == TeamStepStatus.done ? CollabTaskStage.done : CollabTaskStage.failed,
                    model: step.model,
                    modelCalled: step.modelCalled,
                    toolCalls: step.toolCalls,
                    attempts: step.attempts,
                    note: step.note,
                    startedAt: step.startedAt,
                    endedAt: step.endedAt,
                  ),
              ],
              // 没拆出子任务时不说「任务图 0/0」（V5.0.4 · P1 · 8.2）：
              // 数字只在这轮真的有任务图时才有意义。
              currentStep: run == null
                  ? (team.running.isEmpty ? '等待派活' : '队友在答')
                  : run.tasks.isEmpty
                  ? switch (run.status) {
                      TeamRunStatus.planning => '主管在安排',
                      TeamRunStatus.running || TeamRunStatus.reviewing || TeamRunStatus.summarizing => '队友在答',
                      TeamRunStatus.done => '已收尾',
                      TeamRunStatus.failed => '失败：${run.note.isEmpty ? '未知原因' : run.note}',
                      TeamRunStatus.cancelled => '已取消',
                    }
                  : '任务图 ${run.doneCount}/${run.tasks.length}${run.note.isEmpty ? '' : ' · ${run.note}'}',
              done: [
                for (final item in items)
                  if (item.status == CollabTaskStage.done) item.title,
              ],
              pending: [
                for (final item in items)
                  if (item.isOpen) item.title,
              ],
              failure: run?.status == TeamRunStatus.failed ? run?.note : null,
            ),
          ),
    );
  }

  /// 记住这是团队「上次用的那个」：冷启动恢复时直接回到它。
  void _remember(TeamState team) {
    ref.read(conversationModeProvider.notifier).rememberTeam(_hostKey, team.id);
  }

  void _restoreDraft(TeamState team) {
    final saved = ref.read(conversationModeProvider).draftOf(ConversationMode.team, _hostKey, team.id);
    if (saved.isEmpty || _draft.text.isNotEmpty) return;
    _draft.text = saved;
    _draft.selection = TextSelection.collapsed(offset: saved.length);
  }

  /// 草稿按「模式 + 主机 + 团队」存：切走再切回来，没发的字还在。
  void _saveDraft(String _) {
    final team = _team;
    if (team == null) return;
    ref.read(conversationModeProvider.notifier).saveDraft(ConversationMode.team, _hostKey, team.id, _draft.text);
  }

  /// 把队友子会话登记进协作登记表（历史列表据此折叠）。
  Future<void> _registerPastSessions(TeamOrchestrator orchestrator) async {
    try {
      final past = await orchestrator.store.list();
      final owners = <CollabSessionOwner>[
        for (final state in past)
          for (final entry in state.sessions.entries)
            if (entry.value case final sid? when sid.isNotEmpty)
              CollabSessionOwner(
                sessionId: sid,
                kind: CollabSessionKind.team,
                ownerId: state.id,
                label: state.mate(entry.key)?.name ?? '队友',
                parentLabel: state.messages.where((m) => m.role == TeamMsgRole.user).firstOrNull?.text,
              ),
      ];
      if (owners.isNotEmpty) {
        // 页面可能已经在读盘期间关掉：登记是全局动作，走应用级容器。
        unawaited(_app.read(collabSessionBookProvider.notifier).registerAll(owners));
      }
    } on Object {
      // 登记失败只影响历史列表的折叠。
    }
  }

  void _invalidateHistory() => ref.invalidate(collabHistoryProvider);

  /// 共享实例：同一个引擎连接上复用，重连后重建。
  Future<TeamOrchestrator> _ensureOrchestrator() async {
    final injected = widget.orchestrator;
    if (injected != null) return _orchestrator = injected;
    final conn = ref.read(readListLiveConnectionProvider);
    if (conn == null) throw StateError('还没有连上引擎');
    final existing = _shared;
    if (existing != null && identical(_sharedClient, conn.client)) return _orchestrator = existing;
    final override = widget.teamStoreRoot;
    final root = override != null ? await override() : await _app.read(teamRootProvider)();
    // 队友默认继承普通聊天当前生效的 Agent / 权限预设；只读队友仍强制只读
    // （V5.0.3 · P0 · 3.5）。
    final parentSession = widget.parentSessionId;
    CollabSessionDefaults inherited() {
      final presets = _app.read(agentPresetsProvider).value;
      final picked = _app.read(pendingNewChatModesProvider).preset;
      final permission = _app.read(permissionStateProvider(parentSession)).value;
      return CollabSessionDefaults(
        agentPreset: newChatPresetToApply(presets, picked),
        permissionPreset: permission?.current ?? permission?.hostDefault,
      );
    }

    final created = TeamOrchestrator(
      driver: DshCollabDriver(conn.client, defaults: inherited),
      store: TeamStore(root),
      // 返回 Future：编排器发消息前会等它落盘，内部会话不会先在历史里闪一下。
      onSession: (info) => _app
          .read(collabSessionBookProvider.notifier)
          .register(
            CollabSessionOwner(
              sessionId: info.sessionId,
              kind: CollabSessionKind.team,
              ownerId: info.ownerId,
              label: info.label,
              parentLabel: info.parentLabel,
            ),
          ),
      // 队友级思考诊断：只打计数与状态，日志里能核对「这一位到底有没有真思考」。
      onReasoning: (report) {
        if (kDebugMode) debugPrint(report.summary);
      },
      declaresReasoning: (seat) {
        // 目录还没加载完时 findModel 返回 null（未知），不能当成「不支持
        // reasoning」——那会让队友在目录到达前被误判成没有思考能力。
        final model = findModel(
          _app.read(modelCatalogProvider).value,
          ModelSelection(provider: seat.provider, model: seat.model),
        );
        if (model == null) return null;
        return model.efforts.any((e) => e.id != 'off' && e.id != 'none');
      },
    );
    if (existing != null) unawaited(existing.dispose());
    _shared = created;
    _sharedClient = conn.client;
    // 历史抽屉/任务中心要复用同一个实例（重命名、继续运行），登记到全局。
    sharedTeamOrchestrator = created;
    return _orchestrator = created;
  }

  /// 队友子会话的审批：按 sessionId 认人，标明「谁在申请」。
  void _watchApprovals() {
    if (_inbox != null) return;
    final client = _sharedClient;
    if (client == null) return;
    _inbox = CollabApprovalInbox(
      events: client.hostEvents,
      // 打开视图时已经挂着的请求（通知点进来、重连）也要接住。
      pending: client.mux.pendingRequests,
      labelOf: (sessionId) => _team?.mateBySession(sessionId)?.name,
      respond: (request, decision) => client.respondApproval(request, decision),
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 群聊

  /// 选附件（S6）：与普通聊天同一套选择器、上限与预算。
  Future<void> _attach() async {
    final room = maxAttachments - _drafts.length;
    if (room <= 0) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('一条消息最多 $maxAttachments 个附件')));
      return;
    }
    final choice = await showPlusPanel(context, files: true);
    if (!mounted || choice is! AttachChoice) return;
    final picker = ref.read(attachmentPickerProvider);
    final PickedAttachments picked;
    try {
      picked = switch (choice.source) {
        AttachSource.gallery => PickedAttachments(await picker.pickImages(limit: room)),
        AttachSource.camera => PickedAttachments([?await picker.takePhoto()]),
        AttachSource.files => await picker.pickFiles(limit: room, heldBytes: totalAttachmentBytes(_drafts)),
      };
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            error.code.contains('denied') || error.code.contains('permission') ? '没有相册或文件的访问权限' : '附件没能读出来：$error',
          ),
        ),
      );
      return;
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('附件没能读出来：$error')));
      return;
    }
    _addDrafts(picked.attachments, problem: picked.problem);
  }

  void _addDrafts(List<DraftAttachment> picked, {String? problem}) {
    final room = maxAttachments - _drafts.length;
    var heldBytes = totalAttachmentBytes(_drafts);
    final ok = <DraftAttachment>[];
    for (final attachment in picked) {
      final reason = attachmentProblem(attachment) ?? attachmentBudgetProblem(heldBytes, attachment);
      if (reason != null) {
        problem ??= reason;
      } else if (ok.length < room) {
        ok.add(attachment);
        heldBytes += attachment.size;
      } else {
        problem ??= '一条消息最多 $maxAttachments 个附件';
      }
    }
    if (ok.isNotEmpty) setState(() => _drafts = [..._drafts, ...ok]);
    if (problem != null && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  void _removeDraft(DraftAttachment attachment) {
    setState(
      () => _drafts = [
        for (final a in _drafts)
          if (a != attachment) a,
      ],
    );
  }

  /// 从父会话（普通聊天）的历史里检索这次要带上的资料。
  ///
  /// 队友的会话里只有群聊的新消息，看不见用户此前贴的方案/仓库/要求；用户
  /// 一句「按前面那个方案做」时，资料只在聊天记录里，这里补上（带消息编号）。
  CollabContextPack _contextFor(String text) {
    final sessionId = widget.parentSessionId;
    if (sessionId == null || sessionId.isEmpty) return const CollabContextPack();
    ChatState? state;
    try {
      state = ref.read(chatProvider(sessionId));
    } on Object {
      state = null;
    }
    if (state == null) return const CollabContextPack();
    final history = <CollabContextMessage>[];
    for (final item in state.items) {
      if (item is UserChatItem) {
        history.add(
          CollabContextMessage(
            id: _contextMessageId(sessionId, item.requestId, item.seq),
            text: item.text,
            role: CollabContextRole.user,
          ),
        );
      } else if (item is AssistantChatItem) {
        history.add(
          CollabContextMessage(
            id: _contextMessageId(sessionId, null, item.seq),
            text: item.text,
            role: CollabContextRole.assistant,
          ),
        );
      }
    }
    return CollabContextPack.build(history: history, currentText: text);
  }

  /// 消息的稳定编号：请求 id 优先，其次会话 + 序号。
  static String _contextMessageId(String sessionId, String? requestId, int? seq) {
    if (requestId != null && requestId.isNotEmpty) return requestId;
    return '$sessionId#${seq ?? 'draft'}';
  }

  Future<void> _send() async {
    final team = _team;
    final text = _draft.text.trim();
    final sending = _drafts;
    // S6：只有附件、没有正文也允许发送。
    if (team == null || (text.isEmpty && sending.isEmpty) || _submitting || team.running.isNotEmpty) return;
    if (team.teammates.length < 2) {
      setState(() => _error = '团队至少需要两位队友，先去成员管理里加两位。');
      return;
    }
    final orchestrator = _orchestrator;
    if (orchestrator == null) {
      setState(() => _error = '还没连上引擎，稍等一下再发。');
      return;
    }
    // 发送前自检（与议会同一条规则）：指代对不上就当场说，别让队友空转。
    final pack = _contextFor(text);
    final facts = CollabTaskFacts.scan(pack.promptBlock.isEmpty ? text : pack.promptBlock);
    final preflight = collabTaskPreflight(goal: text, pack: pack, repo: facts.repo, credentialRef: facts.credentialRef);
    if (preflight.blocking != null) {
      setState(() => _error = preflight.blocking);
      return;
    }
    _draft.clear();
    setState(() => _drafts = const []);
    ref.read(conversationModeProvider.notifier).clearDraft(ConversationMode.team, _hostKey, team.id);
    _lastBeatAt = DateTime.now();
    setState(() {
      _submitting = true;
      _error = preflight.notes.isEmpty ? null : preflight.notes.first;
    });
    _armWaitTicker();
    // 刚发出去的话要看得见：无条件回底并恢复跟随（用户往上翻的是旧消息，
    // 自己刚说的那句一定要在视野里）。
    _transcript.jumpToBottom();
    try {
      // 记下「这件事」（目标、资料编号、仓库/分支、队友、任务图）：
      // 切走页面或重启后说「继续」，靠它接上，不重复派活。
      final taskId = 't${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
      _taskId = taskId;
      unawaited(
        ref
            .read(collabTaskProvider.notifier)
            .upsert(
              collabTaskFromPack(
                id: taskId,
                conversationId: team.id,
                kind: 'team',
                goal: text.isEmpty ? '（附件）' : text,
                pack: pack,
                memberIds: [for (final mate in team.teammates) mate.id],
                items: [
                  for (final task in team.run?.tasks ?? const [])
                    CollabTaskItem(
                      id: task.id,
                      title: task.title,
                      owner: team.mate(task.ownerId)?.name ?? task.ownerId,
                      deps: task.deps,
                      status: switch (task.status) {
                        TeamTaskStatus.done => CollabTaskStage.done,
                        TeamTaskStatus.failed => CollabTaskStage.failed,
                        TeamTaskStatus.cancelled => CollabTaskStage.cancelled,
                        TeamTaskStatus.running || TeamTaskStatus.reviewing => CollabTaskStage.running,
                        _ => CollabTaskStage.planning,
                      },
                      result: task.result,
                    ),
                ],
              ),
            ),
      );
      await orchestrator.send(
        team.id,
        text,
        context: pack.promptBlock,
        attachments: [for (final a in sending) CollabAttachment(name: a.name, bytes: a.bytes, mediaType: a.mediaType)],
      );
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _error = '$error';
          _submitting = false;
        });
        // 发送失败：把话与附件都放回输入框，不丢字、不丢文件。
        if (_draft.text.isEmpty) {
          _draft.text = text;
          _draft.selection = TextSelection.collapsed(offset: text.length);
          _saveDraft(text);
        }
        if (_drafts.isEmpty) setState(() => _drafts = sending);
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
      _invalidateHistory();
    }
  }

  /// 应用被杀/引擎断开后从落盘的任务图继续：已完成的不会重跑。
  Future<void> _resumeRun(TeamState team) async {
    final orchestrator = _orchestrator;
    if (orchestrator == null) {
      setState(() => _error = '还没连上引擎，稍等一下再继续。');
      return;
    }
    setState(() => _submitting = true);
    _lastBeatAt = DateTime.now();
    try {
      await orchestrator.resumeRun(team.id);
    } on Object catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// 正在触发 / 等待构建的 task。
  String? _buildingTaskId;

  /// 打开凭据面板；保存成功后任务条上的「配置」会消失（下次构建读到新 token）。
  Future<void> _configureCredential() async {
    final changed = await showGitHubCredentialSheet(context);
    if (!mounted || !changed) return;
    setState(() {});
  }

  /// 触发仓库里的 Actions，真实结果写回任务（失败也写，不伪造成功）。
  Future<void> _triggerBuild(CollabTaskContext task) async {
    setState(() => _buildingTaskId = task.id);
    try {
      final result = await ref
          .read(collabDeliveryProvider)
          .triggerBuild(repo: task.repo, branch: task.branch, interval: const Duration(seconds: 5));
      if (!mounted) return;
      final updated = collabTaskWithDelivery(task, result);
      await _app.read(collabTaskProvider.notifier).patch(task.id, (current) => updated);
      if (mounted) setState(() => _error = result.error);
    } on Object catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _buildingTaskId = null);
    }
  }

  /// 资料编号：复制到剪贴板（原文已经在任务条里展开了）。
  void _copySourceId(String id) {
    Clipboard.setData(ClipboardData(text: id));
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('已复制消息编号 $id')));
  }

  /// 停止这一轮。
  ///
  /// 团队侧 `cancel` 是**真取消**：清调度队列、取消子会话、把未完成任务标
  /// 取消、已完成的成果保留，并落盘一条系统消息。这里只负责把 UI 状态
  /// 跟它对齐——运行中始终可点、点一次就进入「取消中…」、完成后回发送态。
  Future<void> _stop() async {
    if (_stopping) return;
    final team = _team;
    final orchestrator = _orchestrator;
    if (team == null || orchestrator == null) return;

    setState(() => _stopping = true);
    try {
      await orchestrator.cancel(team.id);
      final next = await orchestrator.load(team.id);
      if (!mounted) return;
      setState(() {
        if (next != null) _team = next;
        _stopping = false;
      });
      if (next != null) _armWaitTicker();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _stopping = false;
        _error = '停止失败：$error';
      });
    }
  }

  Future<void> _respond(String eventId, ApprovalDecision decision) async {
    final inbox = _inbox;
    if (inbox == null) return;
    try {
      await inbox.decide(eventId, decision);
    } on Object catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  void _insertMention(Teammate mate) {
    final text = _draft.text;
    final separator = text.isEmpty || text.endsWith(' ') ? '' : ' ';
    _draft.text = '$text$separator@${mate.name} ';
    _draft.selection = TextSelection.collapsed(offset: _draft.text.length);
    _saveDraft(_draft.text);
    setState(() {});
  }

  Future<void> _export() async {
    final team = _team;
    final store = _store;
    if (team == null || store == null) return;
    try {
      await store.writeMarkdown(team);
      await shareMarkdownFile(fileName: '团队-${team.displayTitle}.md', content: team.toMarkdown());
    } on Object catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  /// 点名字看这位队友的配置。
  ///
  /// 不直接跳进他的子会话——那是执行任务用的内部会话，提示词里塞着群聊背景
  /// 和角色说明，当普通聊天打开会让人以为自己在跟模型对话。这里只展示成员
  /// 信息，主记录仍是群聊。
  Future<void> _openMateInfo(TeamState team, String mateId) async {
    final mate = team.mate(mateId);
    if (mate == null) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CollabAvatar(brand: brandOf(mate.provider, mate.model), size: 36),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(mate.name, style: theme.textTheme.titleMedium),
                          const SizedBox(height: 2),
                          Text(
                            '${brandLabel(brandOf(mate.provider, mate.model))} · ${shortModelName(mate.model)}',
                            style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    if (mate.readOnly) CollabModeBadge(label: '只读', color: theme.colorScheme.outline),
                    if (team.leadId == mate.id) CollabModeBadge(label: '主管', color: theme.colorScheme.primary),
                  ],
                ),
                if (mate.brief.trim().isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(mate.brief, style: theme.textTheme.bodyMedium),
                ],
                const SizedBox(height: 16),
                Text(
                  '他收到的任务背景只属于这个群聊；这里不单独打开他的执行会话。',
                  style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.outline),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonal(
                    onPressed: () {
                      Navigator.of(sheetContext).pop();
                      unawaited(_openMembers());
                    },
                    child: const Text('在成员管理里编辑'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _rename() async {
    final team = _team;
    if (team == null) return;
    final controller = TextEditingController(text: team.title);
    final next = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('会话名称'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text), child: const Text('保存')),
        ],
      ),
    );
    controller.dispose();
    if (next == null || next.trim().isEmpty || !mounted) return;
    final orchestrator = _orchestrator;
    if (orchestrator != null) {
      await orchestrator.rename(team.id, next.trim());
    } else {
      // 引擎还没连上：标题先落本地，连上后编排器读到的就是新标题。
      final updated = team.copyWith(title: next.trim(), updatedAt: DateTime.now());
      await _store?.save(updated);
      if (mounted) setState(() => _team = updated);
    }
    _invalidateHistory();
  }

  Future<void> _newTeam() async {
    final store = _store;
    if (store == null) return;
    final team = await _createLocal(store);
    if (!mounted) return;
    setState(() {
      _team = team;
      _error = null;
    });
    _seenMessages.clear();
    _remember(team);
    _restoreDraft(team);
    _invalidateHistory();
  }

  // ---------------------------------------------------------------------------
  // 成员管理

  Future<void> _openMembers() async {
    // v3 · 7.2：空会话不是「点了没反应」——先建一条团队，再进成员配置流程。
    TeamState team;
    final existing = _team;
    if (existing != null) {
      team = existing;
    } else {
      final store = _store;
      if (store == null) {
        if (mounted) setState(() => _error = '团队仓库还没准备好，稍等一下再改成员。');
        return;
      }
      team = await _createLocal(store);
      if (!mounted) return;
      setState(() {
        _team = team;
        _loading = false;
      });
      _remember(team);
    }
    await showTeamMembersSheet(
      context,
      team: team,
      onSave: (mates, leadId) async {
        final orchestrator = _orchestrator;
        if (orchestrator == null) {
          if (mounted) setState(() => _error = '还没连上引擎，稍等一下再改成员。');
          return;
        }
        // 逐个应用：改过的队友用 updateMate，新加的用 addMate，少掉的 removeMate。
        final current = await orchestrator.load(team.id) ?? team;
        final byId = {for (final mate in mates) mate.id: mate};
        for (final mate in mates) {
          final existing = current.mate(mate.id);
          if (existing == null) {
            await orchestrator.addMate(team.id, mate);
          } else if (existing != mate) {
            await orchestrator.updateMate(team.id, mate);
          }
        }
        for (final existing in current.teammates) {
          if (!byId.containsKey(existing.id)) await orchestrator.removeMate(team.id, existing.id);
        }
        final after = await orchestrator.load(team.id) ?? current;
        if (after.leadId != leadId) await orchestrator.setLead(team.id, leadId);
        final latest = await orchestrator.load(team.id) ?? after;
        if (mounted) setState(() => _team = latest);
        _invalidateHistory();
      },
    );
  }

  Future<void> _openSettings() async {
    final team = _team;
    if (team == null) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final current = _team;
          if (current == null) return const SizedBox.shrink();
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text('团队设置', style: Theme.of(context).textTheme.titleMedium),
                ),
                SwitchListTile(
                  value: current.exclusiveWrite,
                  title: const Text('可写的队友排队执行'),
                  subtitle: const Text('同一时刻只让一个人动文件；只读顾问不受影响'),
                  onChanged: (on) async {
                    await _orchestrator?.setExclusiveWrite(current.id, on);
                    setSheetState(() {});
                  },
                ),
                ListTile(
                  leading: const Icon(AppIcons.history),
                  title: const Text('定时唤醒'),
                  subtitle: Text(
                    current.wakeMinutes == null ? '到点自动在群里催一句，让队友接着干' : '每 ${_wakeLabel(current.wakeMinutes!)} 催一次',
                  ),
                  trailing: DropdownButton<int?>(
                    value: current.wakeMinutes,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: null, child: Text('关')),
                      DropdownMenuItem(value: 5, child: Text('5 分钟')),
                      DropdownMenuItem(value: 10, child: Text('10 分钟')),
                      DropdownMenuItem(value: 30, child: Text('30 分钟')),
                      DropdownMenuItem(value: 60, child: Text('1 小时')),
                    ],
                    onChanged: (value) async {
                      await _orchestrator?.setWake(current.id, value);
                      setSheetState(() {});
                    },
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          );
        },
      ),
    );
  }

  static String _wakeLabel(int minutes) => minutes >= 60 && minutes % 60 == 0 ? '${minutes ~/ 60} 小时' : '$minutes 分钟';

  // ---------------------------------------------------------------------------
  // 界面

  @override
  Widget build(BuildContext context) {
    // 引擎晚到/换连接：界面早就出来了，连上后自己补上编排器和运行状态。
    ref.listen(readListLiveConnectionProvider, (previous, next) {
      if (next == null) return;
      if (previous == null || !identical(previous.client, next.client)) _onConnectionChanged();
    });
    // 继承用的预设缓存保持存活，开会话时同步可读。
    ref.listen(agentPresetsProvider, (_, _) {});
    ref.listen(permissionStateProvider(widget.parentSessionId), (_, _) {});
    final theme = Theme.of(context);
    final team = _team;
    _publishHeader(team);
    _publishChrome(team);
    // 只提供消息区：输入栏、横幅、错误行由宿主统一渲染。
    return _loading
        ? Center(
            child: switch (RenderSnapshots.recentTeam()) {
              final restore? => RestorePreview(snapshot: restore, restoring: true),
              null => Text(
                '正在恢复上次的团队…',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            },
          )
        : team == null
        ? const SizedBox.shrink()
        : team.teammates.isEmpty
        ? _onboarding(team)
        : _buildChat(team);
  }

  /// 把横幅 / 错误行 / 输入栏配置发布给宿主（宿主只渲染一个输入栏）。
  void _publishChrome(TeamState? team) {
    final publish = widget.onChrome;
    if (publish == null) return;
    final chrome = CollabChrome(
      banners: [
        if (_inbox?.pending.isNotEmpty ?? false)
          for (final approval in _inbox!.pending)
            CollabApprovalBanner(
              key: ValueKey('team-approval-${approval.eventId}'),
              icon: AppIcons.approval,
              approval: approval,
              onDecide: (decision) => _respond(approval.eventId, decision),
            ),
      ],
      error: _error == null ? null : _errorRow(_error!),
      // 插件 `/命令` 落到主管（没有就任一已有队友的子会话）；一个都没有时
      // 不指定，插件会要求先打开对话（V5.0.3 · P0 · 3.4）。
      pluginSessionId: team == null
          ? null
          : (team.leadId == null ? null : team.sessions[team.leadId]) ?? team.sessions.values.firstOrNull,
      composer: CollabComposerSpec(
        controller: _draft,
        focusNode: widget.composerFocus,
        // 后台还有队友在答（切走再回来）：仍显示停止键，不能重复发。
        running: team?.running.isNotEmpty ?? false,
        submitting: _submitting,
        stopping: _stopping,
        hint: '给团队发送消息…',
        onSend: _send,
        onStop: _stop,
        onChanged: _saveDraft,
        enabled: team != null,
        sendable: (team?.teammates.length ?? 0) >= 2 || _drafts.isNotEmpty,
        leading: _composerLeading(team),
        hasAttachments: _drafts.isNotEmpty,
        tray: _drafts.isEmpty ? null : ComposerTray(items: _drafts, onRemove: _removeDraft),
        trayIdentity: _drafts,
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) publish(chrome);
    });
  }

  /// 运行中每秒刷新副标题里的等待秒数；没有队友在跑就停。
  void _armWaitTicker() {
    final running = _submitting || (_team?.running.isNotEmpty ?? false);
    if (!running) {
      _waitTicker?.cancel();
      _waitTicker = null;
      return;
    }
    _waitTicker ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (!_submitting && (_team?.running.isEmpty ?? true)) {
        _waitTicker?.cancel();
        _waitTicker = null;
        return;
      }
      _publishHeader(_team);
    });
  }

  /// 把标题/状态/菜单动作发布给统一顶栏（帧后写，避免构建中通知）。
  void _publishHeader(TeamState? team) {
    final notifier = widget.header;
    if (notifier == null) return;
    final running = team?.running.isNotEmpty ?? false;
    final waited = DateTime.now().difference(_lastBeatAt).inSeconds;
    final info = CollabHeaderInfo(
      title: team?.displayTitle ?? '团队',
      subtitle:
          ['${team?.teammates.length ?? 0} 位队友', if (team?.lead case final lead?) '主管 ${lead.name}'].join(' · ') +
          (running && waited >= 8 ? ' · 已等待 $waited 秒' : ''),
      busy: _submitting || running,
      onTitleTap: team == null ? null : _rename,
      onNew: _newTeam,
      actions: [
        CollabMenuAction(
          key: 'team-members',
          label: '管理成员',
          icon: AppIcons.team,
          onTap: _openMembers,
          enabled: team != null,
          disabledReason: '先新建一条团队会话',
        ),
        CollabMenuAction(
          key: 'team-settings',
          label: '团队设置',
          onTap: _openSettings,
          enabled: team != null,
          disabledReason: '先新建一条团队会话',
        ),
        CollabMenuAction(
          key: 'team-export',
          label: '导出 Markdown',
          onTap: _export,
          enabled: team != null && team.messages.isNotEmpty,
          disabledReason: team == null ? '还没有团队会话' : '还没有可导出的消息',
        ),
        // 全局入口：没有会话时也要能打开历史。
        CollabMenuAction(
          key: 'team-history',
          label: '历史对话',
          icon: AppIcons.history,
          onTap: () => switchTab(context, RootTab.history),
          scope: CollabMenuScope.global,
        ),
      ],
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && notifier.value != info) notifier.value = info;
    });
  }

  /// 输入栏上方的一行错误（与议会在同一个位置、同一组留白）。
  Widget _errorRow(String message) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(message, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
          ),
          TextButton(
            key: const ValueKey('team-retry'),
            onPressed: () {
              setState(() => _error = null);
              unawaited(_bootEngine());
            },
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }

  /// 输入栏左侧：附件 + 点名（@ 成员）。与普通聊天的 ＋ 键同一个位置。
  Widget _composerLeading(TeamState? team) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      AttachButton(onPressed: team == null || _submitting ? null : _attach),
      if (team != null && team.teammates.isNotEmpty)
        PopupMenuButton<Teammate>(
          key: const ValueKey('team-mention'),
          tooltip: '点名',
          icon: const Icon(AppIcons.mention, size: 20),
          onSelected: _insertMention,
          itemBuilder: (_) => [for (final mate in team.teammates) PopupMenuItem(value: mate, child: Text(mate.name))],
        ),
    ],
  );

  /// 首次进来还没有队友：聊天区里一块紧凑的初始化面板，加完就地回到聊天。
  Widget _onboarding(TeamState team) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.team, size: 38, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text('先加两位队友', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              '每位队友各用各的模型、各记各的上下文。发消息时 @ 谁，谁回答；不点名就大家一起答。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
            FilledButton.tonalIcon(
              key: const ValueKey('team-onboarding-add'),
              onPressed: _openMembers,
              icon: const Icon(AppIcons.add, size: 18),
              label: const Text('添加队友'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChat(TeamState team) {
    final messages = team.messages;
    // 正在说的那一位：严格串行下同一时刻只会有一位（底层也由统一调度保证）。
    final active = [
      for (final id in team.running)
        if (team.activity[id] case final activity? when activity.isActive) id,
    ];
    final liveId = active.firstOrNull;
    _recordSnapshot(team);
    // 任务图与任务目标不进聊天时间线，只留在任务工作台；聊天里是正常消息流。
    final items = <ConversationTranscriptItem>[for (final msg in messages) _item(team, msg)];
    if (liveId != null) items.add(_liveItem(team, liveId, team.activity[liveId]!));
    if (items.isEmpty) return _emptyChat(team);
    // 与普通聊天、议会共用同一条时间线：滚动、跟随、展开、位置恢复只有一份实现。
    return ConversationTranscript(
      key: ValueKey('team-timeline-${team.id}'),
      items: items,
      controller: _transcript,
      initialOffset: ref.read(conversationModeProvider).scrollOf(ConversationMode.team, _hostKey, team.id),
      onOffsetChanged: (offset) =>
          ref.read(conversationModeProvider.notifier).saveScroll(ConversationMode.team, _hostKey, team.id, offset),
    );
  }

  /// 把这一屏写进冷启动快照：标题、成员数、最后几条正文。
  void _recordSnapshot(TeamState team) {
    final lines = <SnapshotLine>[];
    for (final msg in team.messages) {
      if (msg.text.trim().isEmpty) continue;
      final mine = msg.role == TeamMsgRole.user;
      final mate = msg.teammateId == null ? null : team.mate(msg.teammateId!);
      lines.add(
        SnapshotLine(
          mine: mine,
          author: mine ? '' : (mate?.name ?? (msg.role == TeamMsgRole.system ? '系统' : '队友')),
          text: msg.text,
        ),
      );
    }
    if (lines.isEmpty) return;
    RenderSnapshots.record(
      RenderSnapshot.team(
        id: team.id,
        title: team.title.trim().isEmpty ? '团队' : team.title.trim(),
        subtitle: '${team.teammates.length} 位队友',
        lines: lines,
      ),
    );
  }

  /// 一位队友正在跑的那一行：头像、名字、真实阶段，正文边收边长。
  /// 一位队友正在跑的那一条：身份、真实阶段、正文边收边长。
  ConversationTranscriptItem _liveItem(TeamState team, String mateId, CollabActivity activity) {
    final mate = team.mate(mateId);
    final brand = mate == null ? ModelBrand.other : brandOf(mate.provider, mate.model);
    final thinking = activity.phase == CollabActivityPhase.thinking;
    // 一个字都还没到时不建 ThinkingPill，只留一行真实等待状态。
    final waitingOnly = thinking && activity.reasoning.trim().isEmpty;
    return TranscriptMessageItem(
      id: 'live-${team.id}-$mateId',
      authorId: mateId,
      brand: brand,
      name: mate?.name ?? '队友',
      model: mate == null ? null : '${brandLabel(brand)} · ${shortModelName(mate.model)}',
      text: activity.text,
      // 重试时（attempt > 1）即使还没到正文，也要讲清「第一次超时，正在重试」，
      // 不能只给一行等待秒数（V5.0.2 · P1 · 6）。
      status: (waitingOnly && !activity.isRetry) ? null : activity.label,
      statusColor: Theme.of(context).colorScheme.primary,
      streaming: true,
      thinking: thinking,
      thoughtSummary: activity.thoughtSummary,
      reasoning: activity.reasoning,
      tools: activity.tools,
      toolName: activity.toolName,
      waitingSince: thinking ? activity.startedAt : null,
    );
  }

  Widget _emptyChat(TeamState team) {
    final theme = Theme.of(context);
    final names = [for (final mate in team.teammates) mate.name].join('、');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.team, size: 38, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text(
              '$names 都在群里了。',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              '直接说事，或者 @ 其中一位。',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  /// 一条落盘消息 → 统一记录。用户、队友、系统提示各走各的渲染，
  /// 但都挂在同一条时间线上。
  ConversationTranscriptItem _item(TeamState team, TeamMsg msg) {
    final animate = !_seenMessages.contains(msg.id);
    _seenMessages.add(msg.id);
    if (msg.role == TeamMsgRole.system) {
      return TranscriptNoteItem(id: 'team-msg-${msg.id}', text: msg.text);
    }
    if (msg.role == TeamMsgRole.user) {
      return TranscriptUserItem(id: 'team-msg-${msg.id}', text: msg.text, animate: animate);
    }

    final mate = msg.teammateId == null ? null : team.mate(msg.teammateId!);
    final handoff = msg.handoffTo == null ? null : team.mate(msg.handoffTo!);
    // 失败消息只显示真实状态与原始错误（可展开），不把「没答上来」当正文。
    final failure = msg.failure;
    final text = msg.failed ? '' : (handoff == null ? msg.text : '${msg.text}\n\n> 交给 ${handoff.name} 接着做');
    final brand = mate == null ? ModelBrand.other : brandOf(mate.provider, mate.model);
    return TranscriptMessageItem(
      id: 'team-msg-${msg.id}',
      authorId: mate?.id ?? msg.teammateId ?? 'team',
      brand: brand,
      name: mate?.name ?? '队友',
      text: text,
      failed: msg.failed,
      status: failure == null ? null : '失败：${failure.label}',
      statusColor: failure == null ? null : Theme.of(context).colorScheme.error,
      failureDetail: msg.failed ? msg.text : '',
      animate: animate,
      model: mate == null ? null : '${brandLabel(brand)} · ${shortModelName(mate.model)}',
      // 落盘的公开思考与工具轨迹：历史里照样能展开看。
      reasoning: msg.reasoning,
      tools: msg.tools,
      onNameTap: mate == null ? null : () => _openMateInfo(team, mate.id),
    );
  }
}
