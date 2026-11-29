// 议会/团队在统一聊天工作区里的宿主（总方案 v4 · 三；V5.0 重构）。
//
// ChatScreen 是唯一的聊天根页面；这里按当前模式把对应的业务视图放进同一套
// 背景、顶栏和布局里。视图只负责数据与内容（消息、发送、成员、运行恢复）。
//
// V5.0 的关键变化：**输入栏不再由模式视图创建**。
//
// 以前议会与团队各自在 `build()` 里返回一整块 `ConversationWorkspace`
// （含输入栏），外面套 `AnimatedSwitcher`。切模式时旧视图淡出、新视图淡入，
// 输入框是**两个不同的 State**：焦点丢了、草稿要重新读盘、两张卡片在半透明
// 里叠着移动——看起来就是「输入框闪一下、缩一下」。
//
// 现在：
// - [ConversationModeHost] 自己持有唯一一份 `ConversationWorkspace` +
//   唯一一个输入栏（每个模式各一条常驻的 `TextEditingController`）；
// - 模式视图只提供**消息区**，并把「横幅 / 错误行 / 输入栏配置」发布成
//   [CollabChrome]；
// - 切模式时只有消息区做一次淡入，输入框原地不动、焦点与草稿都在；
// - 冷启动 / 打开历史会话不播放转场（状态连续优先）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/conversation_mode_state.dart';
import '../../../state/hosts_state.dart';
import '../../council/council_page.dart';
import '../../team/team_page.dart';
import '../../collab/collab_kit.dart';
import 'conversation_transition.dart';
import 'conversation_workspace.dart';

/// ⋯ 菜单里的一项（成员管理、导出、设置……）。
class CollabMenuAction {
  const CollabMenuAction({
    required this.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.enabled = true,
    this.disabledReason,
    this.scope = CollabMenuScope.current,
  });

  final String key;
  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  /// false：菜单里仍显示（让用户知道功能在哪），但点击无效并说明原因。
  final bool enabled;
  final String? disabledReason;

  /// global：不依赖当前会话（历史、模型管理、设置）。
  final CollabMenuScope scope;
}

/// 菜单项是否需要当前会话。
enum CollabMenuScope { global, current }

/// 协作视图发布给统一顶栏的信息。
class CollabHeaderInfo {
  const CollabHeaderInfo({
    required this.title,
    required this.subtitle,
    this.busy = false,
    this.failed = false,
    this.onTitleTap,
    this.onNew,
    this.actions = const [],
  });

  final String title;
  final String subtitle;

  /// 有回合/队友在跑：状态点走 busy。
  final bool busy;

  /// 最近一次运行失败：状态点走 error。
  final bool failed;

  final VoidCallback? onTitleTap;

  /// 「新对话」键：新建一条当前模式的会话。
  final VoidCallback? onNew;

  /// ⋯ 菜单内容（成员管理排第一）。
  final List<CollabMenuAction> actions;

  /// 只比数据与菜单项：回调是每次构建的新闭包，不参与比较，
  /// 顶栏因此不会为同一份信息反复重建。
  @override
  bool operator ==(Object other) =>
      other is CollabHeaderInfo &&
      other.title == title &&
      other.subtitle == subtitle &&
      other.busy == busy &&
      other.failed == failed &&
      (other.onTitleTap != null) == (onTitleTap != null) &&
      (other.onNew != null) == (onNew != null) &&
      other.actions.length == actions.length &&
      _sameActions(other.actions, actions);

  static bool _sameActions(List<CollabMenuAction> a, List<CollabMenuAction> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i].key != b[i].key || a[i].label != b[i].label || a[i].enabled != b[i].enabled) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    title,
    subtitle,
    busy,
    failed,
    onTitleTap != null,
    onNew != null,
    Object.hashAll([for (final action in actions) Object.hash(action.key, action.label)]),
  );
}

/// 输入栏配置：由模式视图发布，宿主负责渲染**同一个** `CollabComposer`。
///
/// 只比「会改变外观/可用性」的字段：流式正文每 40ms 变一次，回调闭包与
/// 托盘里的列表对象都不参与比较，否则整块工作区会跟着每个增量重建。
class CollabComposerSpec {
  const CollabComposerSpec({
    required this.controller,
    required this.onSend,
    this.running = false,
    this.submitting = false,
    this.stopping = false,
    this.hint = '说点什么',
    this.onStop,
    this.leading,
    this.onChanged,
    this.enabled = true,
    this.sendable = true,
    this.tray,
    this.trayIdentity,
    this.hasAttachments = false,
  });

  final TextEditingController controller;
  final VoidCallback onSend;

  /// 本轮正在执行：停止键常驻。
  final bool running;

  /// 正在提交新消息 / 准备附件：只锁发送。
  final bool submitting;

  /// 已经请求停止：转圈防重复。
  final bool stopping;

  final String hint;
  final VoidCallback? onStop;
  final Widget? leading;
  final ValueChanged<String>? onChanged;
  final bool enabled;
  final bool sendable;
  final Widget? tray;

  /// 托盘内容的身份（通常是 drafts 列表对象）：增删附件时必须重建。
  final Object? trayIdentity;
  final bool hasAttachments;

  bool sameAs(CollabComposerSpec? other) =>
      other != null &&
      identical(other.controller, controller) &&
      other.running == running &&
      other.submitting == submitting &&
      other.stopping == stopping &&
      other.hint == hint &&
      other.enabled == enabled &&
      other.sendable == sendable &&
      other.hasAttachments == hasAttachments &&
      (other.onStop != null) == (onStop != null) &&
      (other.onChanged != null) == (onChanged != null) &&
      (other.leading != null) == (leading != null) &&
      (other.tray != null) == (tray != null) &&
      identical(other.trayIdentity, trayIdentity);

  Widget build() => CollabComposer(
    controller: controller,
    running: running,
    submitting: submitting,
    stopping: stopping,
    hint: hint,
    onSend: onSend,
    onStop: onStop,
    onChanged: onChanged,
    enabled: enabled,
    sendable: sendable,
    leading: leading,
    tray: tray,
    hasAttachments: hasAttachments,
  );
}

/// 模式视图发布给宿主的一整块「输入栏之外的界面」。
class CollabChrome {
  const CollabChrome({this.banners = const [], this.error, this.composer});

  const CollabChrome.empty() : banners = const [], error = null, composer = null;

  /// 消息区上方的横幅（审批等）。
  final List<Widget> banners;

  /// 输入栏上方的一行错误。
  final Widget? error;

  /// 输入栏配置；null 时只留消息区（会话还在恢复）。
  final CollabComposerSpec? composer;

  bool sameAs(CollabChrome? other) =>
      other != null &&
      other.banners.length == banners.length &&
      (other.error != null) == (error != null) &&
      ((other.composer == null) == (composer == null)) &&
      (composer == null || composer!.sameAs(other.composer));
}

/// 按当前模式把议会/团队视图放进聊天工作区。
class ConversationModeHost extends ConsumerStatefulWidget {
  const ConversationModeHost({
    super.key,
    required this.mode,
    required this.header,
    required this.topInset,
    this.parentSessionId,
  });

  /// 只会是 council / team；chat 由 ChatScreen 自己渲染。
  final ConversationMode mode;

  /// 视图 → 顶栏的信息通道（ChatScreen 持有并监听）。
  final ValueNotifier<CollabHeaderInfo?> header;

  /// 顶栏（含状态栏）高度：内容从它下面开始。
  final double topInset;

  /// 这一页所在的普通聊天会话 id：议会/团队发消息时从这里检索此前的资料。
  final String? parentSessionId;

  @override
  ConsumerState<ConversationModeHost> createState() => _ConversationModeHostState();
}

class _ConversationModeHostState extends ConsumerState<ConversationModeHost> {
  /// 每个模式一块 chrome；输入栏与草稿在模式之间**不重建**。
  final _chrome = <ConversationMode, ValueNotifier<CollabChrome>>{
    ConversationMode.council: ValueNotifier(const CollabChrome.empty()),
    ConversationMode.team: ValueNotifier(const CollabChrome.empty()),
  };

  /// 每个模式一条常驻草稿（切换模式不丢焦点、不丢字）。
  final _drafts = <ConversationMode, TextEditingController>{
    ConversationMode.council: TextEditingController(),
    ConversationMode.team: TextEditingController(),
  };

  ConversationMode? _lastMode;
  Duration _switch = Duration.zero;

  @override
  void dispose() {
    for (final notifier in _chrome.values) {
      notifier.dispose();
    }
    for (final controller in _drafts.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _publish(ConversationMode mode, CollabChrome next) {
    final notifier = _chrome[mode];
    if (notifier == null || notifier.value.sameAs(next)) return;
    notifier.value = next;
  }

  @override
  Widget build(BuildContext context) {
    // 只订阅请求相关字段：草稿变化不触发工作区重建。
    final request = ref.watch(
      conversationModeProvider.select((s) => (s.requestNonce, s.openId, s.openRunId, s.createNew)),
    );
    final hostKey = conversationHostKey(ref.watch(activeHostProvider));
    final mode = widget.mode;

    // 只有「模式真的换了」才做一次淡入；冷启动、打开历史会话、新建会话
    // 都直接呈现（状态连续优先，输入框更不该跟着滑一下）。
    //
    // 每次构建都要重新判断：`_switch` 若只赋值一次就一直是非零，之后打开
    // 历史会话、新建会话、恢复运行都会白白淡入一次。
    _switch = _lastMode != null && _lastMode != mode ? ConversationTransition.duration(context) : Duration.zero;
    _lastMode = mode;

    final key = ValueKey('${mode.name}-$hostKey-${request.$1}');
    final remembered = ref.read(conversationModeProvider).idFor(mode, hostKey);
    final Widget view = switch (mode) {
      ConversationMode.council => CouncilModeView(
        key: key,
        header: widget.header,
        topInset: widget.topInset,
        parentSessionId: widget.parentSessionId,
        draftController: _drafts[mode],
        onChrome: (chrome) => _publish(mode, chrome),
        conversationId: request.$2 ?? (request.$4 || request.$3 != null ? null : remembered),
        runId: request.$3,
        createNew: request.$4,
        resumeLatest: !request.$4 && request.$2 == null && request.$3 == null,
      ),
      ConversationMode.team => TeamModeView(
        key: key,
        header: widget.header,
        topInset: widget.topInset,
        parentSessionId: widget.parentSessionId,
        draftController: _drafts[mode],
        onChrome: (chrome) => _publish(mode, chrome),
        teamId: request.$2 ?? (request.$4 ? null : remembered),
        createNew: request.$4,
        resumeLatest: !request.$4 && request.$2 == null,
      ),
      ConversationMode.chat => const SizedBox.shrink(),
    };

    return ValueListenableBuilder<CollabChrome>(
      valueListenable: _chrome[mode]!,
      builder: (context, chrome, _) {
        // 模式视图要等本地登记表读完才发第一份 chrome。这一帧如果先不画
        // 输入栏，切过来时输入框会“晚一帧才出现”，连带消息区高度跳一下。
        // 用常驻草稿控制器先占住位置：同一张卡、同一个高度，只是先禁用。
        final composer =
            chrome.composer ??
            CollabComposerSpec(
              controller: _drafts[mode]!,
              submitting: true,
              enabled: false,
              sendable: false,
              hint: '正在打开…',
              onSend: () {},
            );
        return ConversationWorkspace(
          topInset: widget.topInset,
          banners: chrome.banners,
          error: chrome.error,
          composer: composer.build(),
          body: ConversationTransition.reduced(context)
              ? view
              : AnimatedSwitcher(
                  // 只在模式切换时给时长；其余情况 0 —— 不播入场，也不拖半透明尾巴。
                  duration: _switch,
                  switchInCurve: ConversationTransition.curveIn,
                  switchOutCurve: ConversationTransition.curveOut,
                  // 输入框在宿主里，永远不在切换层里。
                  transitionBuilder: (child, animation) =>
                      ConversationTransition.mode(context: context, animation: animation, child: child),
                  child: view,
                ),
        );
      },
    );
  }
}
