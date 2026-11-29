// 统一的「正序行」时间线容器（V5.0 起跑在同一份滚动引擎上）。
//
// 普通聊天直接用 `ConversationViewport` + 自己的双段 sliver；议会/团队则用
// `ConversationTranscript`（消息记录 → 居中锚定渲染）。这个文件保留一个
// **通用行列表**入口，供测试、诊断页和以后可能的内容流使用：它和上面两处
// 共用 [ConversationScrollEngine]，不再有第二套贴底/跟随实现。
//
// [ConversationTimeline.slivers] 是低层逃生口：只提供滚动视图与渐隐，治理
// 由调用方负责（普通聊天已不再走这条路，直接用 `ConversationViewport`）。

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../theme/edge_fade.dart';
import 'conversation_scroll_engine.dart';
import 'conversation_workspace.dart';

/// 时间线里的一行。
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

/// 旧的协作行类型。等价于 [TimelineRow]。
typedef CollabTimelineRow = TimelineRow;

/// 会话时间线（正序行）。见文件头。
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

  /// 列表末尾（输入栏之上）的常驻内容。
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

  /// 行数模式的底部渐隐长度。
  final double bottomFade;

  /// slivers 模式的底部动态渐隐（输入栏高度）；null 视为 0。
  final ValueListenable<double>? bottom;

  /// slivers 模式在动态高度之外再留的尾巴。
  final double bottomTail;

  final double horizontalPadding;

  /// 新行到达时，如果用户正贴着底部，就跟着滚到底。
  final bool followOnNewRows;

  /// 这条会话上次看到的位置；有就回到那里，没有就贴底。
  final double? initialOffset;

  /// 滚动位置变化（节流 300ms 一次），页面按会话存起来。
  final ValueChanged<double>? onOffsetChanged;

  /// 贴底状态变化。
  final ValueChanged<bool>? onPinnedChanged;

  final bool Function(ScrollNotification notification)? onScroll;
  final bool Function(ScrollMetricsNotification notification)? onMetrics;

  /// 贴底判定容差：小于这个距离就算用户在底部。
  static const pinnedTolerance = 48.0;

  /// 最后一行与视口下沿之间的呼吸位（与普通聊天同一个来源）。
  static const bottomGap = ConversationViewportMetrics.breathing;

  /// 顶部渐隐：只覆盖顶栏底边下面这一小段。
  static const defaultTopFade = 14.0;

  /// 行数模式的底部软边（视口本来就在输入栏上沿）。
  static const defaultRowBottomFade = 6.0;

  /// 这一份是否由容器自己治理贴底。
  final bool governed;

  final bool overscrollDisabled;
  final ScrollViewKeyboardDismissBehavior keyboardDismissBehavior;

  @override
  State<ConversationTimeline> createState() => ConversationTimelineState();
}

class ConversationTimelineState extends State<ConversationTimeline> with SingleTickerProviderStateMixin {
  late final ConversationScrollEngine _engine;
  bool _restored = false;
  int _oldLength = 0;

  @override
  void initState() {
    super.initState();
    _engine = ConversationScrollEngine(
      vsync: this,
      controller: widget.controller,
      followOnNewRows: widget.governed && widget.followOnNewRows,
    );
    _engine.onPinnedChanged = widget.onPinnedChanged;
    _engine.onOffsetChanged = widget.onOffsetChanged;
  }

  @override
  void didUpdateWidget(ConversationTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    _engine.onPinnedChanged = widget.onPinnedChanged;
    _engine.onOffsetChanged = widget.onOffsetChanged;
  }

  @override
  void dispose() {
    _engine.dispose();
    super.dispose();
  }

  /// 「贴底」状态：协作页在流式增量后据此决定要不要跟随。
  bool get isPinnedToBottom => _engine.pinned;

  /// 滚到底部（新建/恢复会话、发送后调用）。
  void jumpToBottom({bool animate = false}) => _engine.jumpToBottom(animate: animate);

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    if (!widget.governed) return _buildSlivers();
    if (rows == null || rows.isEmpty) return widget.empty ?? const SizedBox.shrink();

    if (!_restored) {
      _restored = true;
      _engine.restore(widget.initialOffset);
    } else {
      _engine.onRowsChanged(_oldLength, rows.length);
    }
    _oldLength = rows.length;

    Widget list() => LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.maxHeight;
        final bottomPad = ConversationTimeline.bottomGap;
        _engine.updateGeometry(
          ConversationViewportGeometry(viewport: viewport, anchorPixels: viewport - bottomPad, bottomPad: bottomPad),
        );
        return ConversationViewport(
          engine: _engine,
          topFade: widget.topFade,
          bottom: AlwaysStoppedAnimation<double>(widget.bottomFade),
          jumpBottom: bottomPad + 10,
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(widget.horizontalPadding, 4, widget.horizontalPadding, 0),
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
            const SliverToBoxAdapter(child: SizedBox(height: ConversationTimeline.bottomGap)),
          ],
        );
      },
    );

    final composer = widget.composerHeight ?? ConversationComposerInset.maybeOf(context);
    if (composer == null) return list();
    return ValueListenableBuilder<double>(valueListenable: composer, builder: (context, _, _) => list());
  }

  /// 低层逃生口：只给滚动视图与渐隐，治理归调用方。
  Widget _buildSlivers() {
    final scrollView = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => widget.onMetrics?.call(n) ?? false,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => widget.onScroll?.call(n) ?? false,
        child: CustomScrollView(
          controller: _engine.scroll,
          physics: widget.physics,
          center: widget.center,
          anchor: widget.anchor,
          scrollBehavior: widget.overscrollDisabled
              ? ScrollConfiguration.of(context).copyWith(overscroll: false)
              : null,
          keyboardDismissBehavior: widget.keyboardDismissBehavior,
          slivers: widget.slivers ?? const [],
        ),
      ),
    );
    return EdgeFade(
      top: widget.topFade,
      topHold: widget.topHold,
      bottom: widget.bottom ?? const AlwaysStoppedAnimation<double>(0),
      bottomTail: widget.bottomTail,
      child: scrollView,
    );
  }
}
