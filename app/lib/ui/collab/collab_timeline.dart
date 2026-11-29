// 议会与团队共用的聊天时间线——**容器实现已合并到
// [ConversationTimeline]**（`ui/chat/shared/conversation_timeline.dart`）。
//
// 这里保留 `CollabTimeline` 这个名字和构造参数，只把工作转交给统一容器：
// 议会/团队页面与既有测试不需要改 import；两条「群聊」从此和普通聊天共用
// 同一个滚动视图、同一张 [EdgeFade]、同一套贴底与位置恢复规则（v4.5 · 遗留
// 项「统一时间线」）。
//
// 新代码请直接用 `ConversationTimeline.rows`。

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../chat/shared/conversation_timeline.dart';

// 页面只 import 这一个文件：行类型跟着一起导出，免得每个调用点再改 import。
export '../chat/shared/conversation_timeline.dart' show CollabTimelineRow, TimelineRow;

/// 协作时间线（薄壳）。见文件头。
class CollabTimeline extends StatelessWidget {
  const CollabTimeline({
    super.key,
    required this.rows,
    this.empty,
    this.composerHeight,
    this.topFade = ConversationTimeline.defaultTopFade,
    this.horizontalPadding = 12,
    this.controller,
    this.followOnNewRows = true,
    this.footer,
    this.initialOffset,
    this.onOffsetChanged,
  });

  /// 从上到下的行；最后一行就是「最新的内容」。
  final List<CollabTimelineRow> rows;

  /// 没有任何行时显示的内容（空会话引导）。
  final Widget? empty;

  /// 输入栏实测高度：视口高度变化时重建，贴底的用户重新贴住末尾。
  final ValueListenable<double>? composerHeight;

  /// 顶部渐隐长度（与普通聊天一致）。
  final double topFade;

  final double horizontalPadding;

  /// 外部想控制滚动位置时可以传进来（议会恢复会话后停在最新一轮）。
  final ScrollController? controller;

  /// 新行到达时，如果用户正贴着底部，就跟着滚到底。
  final bool followOnNewRows;

  /// 列表末尾（输入栏之上）的常驻内容。
  final Widget? footer;

  /// 这条会话上次看到的位置（v4.2 · P0-D）。
  final double? initialOffset;

  /// 滚动位置变化（节流 300ms 一次）。
  final ValueChanged<double>? onOffsetChanged;

  /// 贴底判定容差：与统一容器同一个数。
  static const pinnedTolerance = ConversationTimeline.pinnedTolerance;

  @override
  Widget build(BuildContext context) => ConversationTimeline.rows(
    rows: rows,
    empty: empty,
    composerHeight: composerHeight,
    controller: controller,
    topFade: topFade,
    horizontalPadding: horizontalPadding,
    followOnNewRows: followOnNewRows,
    footer: footer,
    initialOffset: initialOffset,
    onOffsetChanged: onOffsetChanged,
  );
}
