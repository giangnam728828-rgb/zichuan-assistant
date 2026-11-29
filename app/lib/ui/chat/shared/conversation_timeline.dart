// 会话时间线：普通聊天、团队、议会**唯一**的滚动容器。
//
// v4 之前是两套容器：聊天是居中锚定的 `CustomScrollView`（上翻不动、流式
// 只往下长），议会/团队是 `CollabTimeline` 的正序 `ListView`。两套各有自己
// 的贴底容差、底部留白、渐隐长度和位置恢复规则，同一个 App 里同一个动作的
// 手感不一样。
//
// 这里收成一个 [ConversationTimeline]：
// - [ConversationTimeline.rows]：正序行（协作两种模式），容器自己治理
//   「贴底跟随、上翻不抢滚动、位置恢复、底部留白」；
// - [ConversationTimeline.slivers]：外部 slivers（普通聊天的居中锚定双段
//   结构），治理仍由聊天自己管（它多一层流体滑行与按住的判定），但滚动视图、
//   渐隐、键盘行为、滚动条配置走同一份。
//
// 两种形态共用同一套常量和同一张 [EdgeFade]：贴底容差 48dp、底部呼吸位
// 14dp、顶部渐隐默认 24dp。这些数字以前分散在三个文件里。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../theme/edge_fade.dart';
import '../../theme/motion.dart';
import 'conversation_workspace.dart';
import 'follow_scroll.dart';

/// 时间线里的一行（协作模式传进来）。
///
/// [key] 必须稳定（消息 id / 任务 id）：否则流式增量会重建整行，也会把
/// 滑动位置和淡入重播搞乱。
class TimelineRow {
  const TimelineRow({required this.key, required this.child, this.bottomGap = 0});

  final Key key;
  final Widget child;

  /// 这一行后面额外的空隙（任务卡、裁决卡这类块状内容用）。
  final double bottomGap;
}

/// 旧的协作行类型。议会/团队页仍在用这个名字；等价于 [TimelineRow]。
typedef CollabTimelineRow = TimelineRow;

/// 会话时间线。见文件头。
class ConversationTimeline extends StatefulWidget {
  /// 正序行：最后一行就是「最新的内容」，容器治理贴底与跟随。
  const ConversationTimeline.rows({
    super.key,
    required this.rows,
    this.empty,
    this.footer,
    this.composerHeight,
    this.controller,
    this.initialOffset,
    this.onOffsetChanged,
    this.onPinnedChanged,
    this.topFade = defaultTopFade,
    this.bottomFade = defaultRowBottomFade,
    this.horizontalPadding = 12,
    this.followOnNewRows = true,
  }) : slivers = null,
       physics = null,
       center = null,
       anchor = 0,
       topHold = 0,
       bottom = null,
       bottomTail = 0,
       onScroll = null,
       onMetrics = null,
       governed = true,
       overscrollDisabled = false,
       keyboardDismissBehavior = ScrollViewKeyboardDismissBehavior.onDrag;

  /// 外部 slivers：容器只提供滚动视图与渐隐，贴底判定由调用方负责。
  const ConversationTimeline.slivers({
    super.key,
    required this.slivers,
    this.controller,
    this.physics,
    this.center,
    this.anchor = 0,
    this.empty,
    this.topFade = defaultTopFade,
    this.topHold = 0,
    this.bottom,
    this.bottomTail = EdgeFade.defaultBottomTail,
    this.onScroll,
    this.onMetrics,
    this.onPinnedChanged,
    this.overscrollDisabled = true,
    this.keyboardDismissBehavior = ScrollViewKeyboardDismissBehavior.manual,
  }) : rows = null,
       footer = null,
       composerHeight = null,
       initialOffset = null,
       onOffsetChanged = null,
       horizontalPadding = 0,
       bottomFade = 0,
       followOnNewRows = false,
       governed = false;

  /// 正序行；只在 [ConversationTimeline.rows] 里有值。
  final List<TimelineRow>? rows;

  /// 外部 slivers；只在 [ConversationTimeline.slivers] 里有值。
  final List<Widget>? slivers;

  /// 没有任何行时显示的内容（空会话引导）。
  final Widget? empty;

  /// 列表末尾（输入栏之上）的常驻内容，例如「正在召集成员…」的一行。
  final Widget? footer;

  /// 输入栏实测高度。行数模式只用它触发重建（视口高度变化）。
  final ValueListenable<double>? composerHeight;

  final ScrollController? controller;
  final ScrollPhysics? physics;
  final Key? center;
  final double anchor;

  /// 顶部渐隐长度（与普通聊天一致：滚到顶栏下面时字自己淡掉）。
  final double topFade;

  /// 顶部完全不显示的一段。
  final double topHold;

  /// 行数模式的底部渐隐长度。视口已停在输入栏上沿，只留 8dp 软边，
  /// 不再按输入栏高度整段淡化（否则最后 150–250dp 的合法正文会消失）。
  final double bottomFade;

  /// slivers 模式的底部动态渐隐（输入栏高度）；null 视为 0。
  final ValueListenable<double>? bottom;

  /// slivers 模式在动态高度之外再留的尾巴。
  final double bottomTail;

  final double horizontalPadding;

  /// 新行到达时，如果用户正贴着底部，就跟着滚到底。
  final bool followOnNewRows;

  /// 这条会话上次看到的位置（v4.2 · P0-D）。有就回到那里，没有就贴底。
  final double? initialOffset;

  /// 滚动位置变化（节流 300ms 一次），页面按会话存起来。
  final ValueChanged<double>? onOffsetChanged;

  /// 贴底状态变化（聊天页据此收起/展开输入栏）。
  final ValueChanged<bool>? onPinnedChanged;

  /// 外部通知钩子（聊天自管治理时用）。
  final bool Function(ScrollNotification notification)? onScroll;
  final bool Function(ScrollMetricsNotification notification)? onMetrics;

  /// 贴底判定容差：小于这个距离就算用户在底部。
  static const pinnedTolerance = 48.0;

  /// 最后一行与视口下沿之间的呼吸位。
  static const bottomGap = 14.0;

  /// 顶部渐隐：只覆盖顶栏底边下面这一小段。
  ///
  /// v4.6 · P0-8：以前是 24dp，正文离顶栏还有二十几 dp 就开始发灰；现在
  /// 收到 14dp——文字真正滑进顶栏覆盖带才淡，离开就 100% 可读。
  static const defaultTopFade = 14.0;

  /// 行数模式的底部软边（6dp：视口本来就停在输入栏上沿，不需要长尾）。
  static const defaultRowBottomFade = 6.0;

  /// 这一份是否由容器自己治理贴底（协作模式）。
  final bool governed;

  final bool overscrollDisabled;
  final ScrollViewKeyboardDismissBehavior keyboardDismissBehavior;

  @override
  State<ConversationTimeline> createState() => ConversationTimelineState();
}

class ConversationTimelineState extends State<ConversationTimeline> {
  late ScrollController _scroll = widget.controller ?? ScrollController();
  bool _ownsController = false;

  /// 用户是否贴在底部。往上翻历史时为 false：新内容不再抢滚动。
  bool _pinned = true;

  bool _restored = false;
  Timer? _offsetTimer;

  /// 贴底跟随：内容高度一变就在同一次布局里贴住末尾（包括同一条消息里的
  /// 正文增长、代码块/表格变高、输入栏高度变化）。v4.3 · P0-D · 5.3。
  late final _physics = FollowScrollPhysics(() => _pinned, glides: () => false);

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _scroll.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(ConversationTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _scroll.removeListener(_onScroll);
      if (_ownsController) _scroll.dispose();
      _ownsController = widget.controller == null;
      _scroll = widget.controller ?? ScrollController();
      _scroll.addListener(_onScroll);
    }
    if (!widget.governed || !widget.followOnNewRows) return;
    final oldLength = oldWidget.rows?.length ?? 0;
    final newLength = widget.rows?.length ?? 0;
    if (oldLength != newLength && _pinned) {
      // 行数变了（新消息/新状态行）且用户在底部：下一帧跟到底。行数没变但
      // 正文变长的情况由 [_physics] 在同一次布局里处理。
      _scheduleFollow();
    }
  }

  @override
  void dispose() {
    _offsetTimer?.cancel();
    _scroll.removeListener(_onScroll);
    if (_ownsController) _scroll.dispose();
    super.dispose();
  }

  void _setPinned(bool pinned) {
    if (pinned == _pinned) return;
    _pinned = pinned;
    widget.onPinnedChanged?.call(pinned);
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (widget.governed) {
      final distance = position.maxScrollExtent - position.pixels;
      _setPinned(distance <= ConversationTimeline.pinnedTolerance);
    }
    // 节流：滚动每一帧都写 provider 会让整棵树重建。
    if (widget.onOffsetChanged != null) {
      _offsetTimer ??= Timer(const Duration(milliseconds: 300), () {
        _offsetTimer = null;
        if (!mounted || !_scroll.hasClients) return;
        widget.onOffsetChanged!(_scroll.position.pixels);
      });
    }
  }

  /// 「贴底」状态：协作页在流式增量后据此决定要不要跟随。
  bool get isPinnedToBottom => _pinned;

  /// 滚到底部（新建/恢复会话、发送后调用）。
  void jumpToBottom({bool animate = false}) {
    _setPinned(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (animate && !AppMotion.reduced(context)) {
        _scroll.animateTo(target, duration: AppMotion.standard, curve: Curves.easeOutCubic);
      } else {
        _scroll.jumpTo(target);
      }
    });
  }

  void _scheduleFollow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (_pinned) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  /// 内容尺寸变了（同一条消息变长、代码块/表格展开、输入栏变高、键盘弹起）：
  /// 贴着底部就补一次，保证最后一行始终在可见区域里。
  bool _handleMetrics(ScrollMetricsNotification notification) {
    if (widget.onMetrics?.call(notification) ?? false) return true;
    if (!widget.governed || !widget.followOnNewRows || !_pinned) return false;
    if (!_scroll.hasClients) return false;
    final target = notification.metrics.maxScrollExtent;
    if (target <= 0) return false;
    if ((_scroll.position.pixels - target).abs() <= 0.5) return false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || !_pinned) return;
      final end = _scroll.position.maxScrollExtent;
      if ((_scroll.position.pixels - end).abs() <= 0.5) return;
      _scroll.jumpTo(end);
    });
    return false;
  }

  bool _handleScroll(ScrollNotification notification) => widget.onScroll?.call(notification) ?? false;

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    if (widget.governed && !_restored) {
      _restored = true;
      final remembered = widget.initialOffset;
      if (remembered != null && remembered > 0) {
        // 回到上次看的位置（P0-D）；越界由 clamp 兜住。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scroll.hasClients) return;
          final max = _scroll.position.maxScrollExtent;
          _scroll.jumpTo(remembered.clamp(0.0, max));
        });
      } else {
        // 没有记录：恢复旧会话时看到的是最新一轮，而不是列表顶。
        _scheduleFollow();
      }
    }
    if (widget.governed && (rows == null || rows.isEmpty)) {
      return widget.empty ?? const SizedBox.shrink();
    }

    final slivers = widget.slivers ?? _rowSlivers(rows ?? const []);
    final scrollView = NotificationListener<ScrollMetricsNotification>(
      onNotification: _handleMetrics,
      child: NotificationListener<ScrollNotification>(
        onNotification: _handleScroll,
        child: CustomScrollView(
          controller: _scroll,
          physics: widget.physics ?? _physics,
          center: widget.center,
          anchor: widget.anchor,
          // Material's stretch indicator moves the painted first row even while
          // clamping physics holds its pixels.
          scrollBehavior: widget.overscrollDisabled
              ? ScrollConfiguration.of(context).copyWith(overscroll: false)
              : null,
          keyboardDismissBehavior: widget.keyboardDismissBehavior,
          slivers: slivers,
        ),
      ),
    );

    Widget faded() => EdgeFade(
      top: widget.topFade,
      topHold: widget.topHold,
      bottom: widget.governed
          ? AlwaysStoppedAnimation<double>(widget.bottomFade)
          : (widget.bottom ?? const AlwaysStoppedAnimation<double>(0)),
      bottomTail: widget.governed ? 0 : widget.bottomTail,
      child: scrollView,
    );
    if (!widget.governed) return faded();
    final composer = widget.composerHeight ?? ConversationComposerInset.maybeOf(context);
    if (composer == null) return faded();
    // 输入栏高度变化（多行、附件托盘、键盘）时重建一次：视口高度跟着变，
    // 贴底的用户由物理规则重新贴住末尾。
    return ValueListenableBuilder<double>(valueListenable: composer, builder: (context, _, _) => faded());
  }

  /// 把正序行拼成 slivers。左右留白与底部呼吸位统一在这里，页面不再各写一份。
  List<Widget> _rowSlivers(List<TimelineRow> rows) => [
    SliverPadding(
      padding: EdgeInsets.fromLTRB(
        widget.horizontalPadding,
        4,
        widget.horizontalPadding,
        ConversationTimeline.bottomGap,
      ),
      sliver: SliverList(
        key: const ValueKey('conversation-timeline-list'),
        delegate: SliverChildBuilderDelegate((context, index) {
          if (index >= rows.length) {
            return Padding(
              key: const ValueKey('conversation-timeline-footer'),
              padding: const EdgeInsets.only(top: 6),
              child: widget.footer,
            );
          }
          final row = rows[index];
          return Padding(
            key: row.key,
            padding: EdgeInsets.only(bottom: row.bottomGap),
            child: row.child,
          );
        }, childCount: rows.length + (widget.footer == null ? 0 : 1)),
      ),
    ),
  ];
}
