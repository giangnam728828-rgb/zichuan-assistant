// 议会 / 团队与普通聊天**共用**的消息记录（V5.0 · 第三部分）。
//
// 以前两种协作模式各有一套 `CollabTimelineRow`：页面自己拼「一条消息一个
// Widget」，再交给正序列表。于是滚动、展开、位置恢复都是另一套。这里把
// 消息先转成与渲染无关的 [ConversationTranscriptItem]，再由
// [ConversationTranscript] 用**普通聊天的滚动引擎**（居中锚定 + 双段
// sliver + 手势治理）渲染：
//
// - 历史（当前轮之前）放在反向段：向上翻不会因为流式增长而移位；
// - 当前轮放在正向段：正文变长时贴底跟随，用户上翻就停手；
// - 每条消息一个稳定 id（成员消息是「轮次 + 席位」，不是「第几条」），
//   流式增量只重建变长的那一条；
// - 展开思考 / 工具详情只改这一条的高度，不重播整条入场动画，也不抢滚动；
// - 每条会话独立保存阅读位置，从别的页面回来接着看（不强行跳到底部）。

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../council/collab_models.dart';
import '../../../pets/pet_signals.dart' show petHeadroomProvider;
import '../model_brand_mark.dart';
import '../../collab/collab_kit.dart';
import '../../theme/edge_fade.dart';
import '../../theme/shapes.dart';
import '../widgets/thinking_pill.dart';
import 'conversation_kit.dart';
import 'conversation_scroll_engine.dart';
import 'conversation_workspace.dart';

/// 一条消息记录。渲染无关：议会/团队负责把业务状态翻译成它。
sealed class ConversationTranscriptItem {
  const ConversationTranscriptItem({required this.id});

  /// 稳定主键。同一条消息在流式过程中必须保持不变。
  final String id;

  Key get key => ValueKey<String>(id);
}

/// 用户说的一句话。
final class TranscriptUserItem extends ConversationTranscriptItem {
  const TranscriptUserItem({
    required super.id,
    required this.text,
    this.animate = true,
  });

  final String text;

  /// 历史消息不重播入场。
  final bool animate;
}

/// 一位成员（或主席/主管）的一条消息。
///
/// 正文、思考、工具都挂在**这一条**上：谁说的、想了什么、调了什么，
/// 一眼对得上人，不会混到别人的气泡里。
final class TranscriptMessageItem extends ConversationTranscriptItem {
  const TranscriptMessageItem({
    required super.id,
    required this.authorId,
    required this.name,
    required this.brand,
    required this.text,
    this.model,
    this.body,
    this.badge,
    this.status,
    this.statusColor,
    this.failed = false,
    this.streaming = false,
    this.thinking = false,
    this.thoughtSummary = '',
    this.reasoning = '',
    this.tools = const [],
    this.toolName = '',
    this.failureDetail = '',
    this.waitingSince,
    this.onNameTap,
    this.animate = true,
  });

  /// 席位 / 队友 id（同一轮里唯一）。
  final String authorId;
  final String name;

  /// 模型厂商标记（头像与强调色）。
  final ModelBrand brand;

  /// 正文（Markdown）。[body] 非空时以 [body] 为准。
  final String text;

  /// 「DeepSeek · V4 Pro」这一行；空则不画。
  final String? model;

  /// 结构化正文（主席裁决卡）。给了就不再用 [text] 画 Markdown。
  final Widget? body;

  /// 名字后面的小标签（主席 / 只读）。
  final Widget? badge;

  /// 「已作答」「正在回答…」「失败：…」。
  final String? status;
  final Color? statusColor;
  final bool failed;

  /// 正文还在长（Markdown 走流式 reveal）。
  final bool streaming;

  /// 此刻正在思考（只属于这位成员）。
  final bool thinking;

  /// 提供方公开的思考摘要（优先于 [reasoning]）。
  final String thoughtSummary;

  /// 与普通聊天同源的公开思考正文，喂给同一个 `ThinkingPill`。
  final String reasoning;

  /// 这一轮真实发生过的工具调用。
  final List<CollabToolStep> tools;

  /// 真实工具名（没有就空着，不编）。
  final String toolName;

  /// 失败席位可展开的原始错误（V5.0.3 · P0 · 2.1）；空则不画详情入口。
  /// 画之前会做凭据遮挡，正文仍不伪造。
  final String failureDetail;

  /// 这一轮开始的时间（只用于真实等待秒数）。
  final DateTime? waitingSince;

  /// 点名字看成员资料（团队模式）。
  final VoidCallback? onNameTap;

  final bool animate;
}

/// 一条系统提示（成员接力、「接下来：…」、已取消、失败原因）。
final class TranscriptNoteItem extends ConversationTranscriptItem {
  const TranscriptNoteItem({
    required super.id,
    required this.text,
    this.error = false,
  });

  final String text;

  /// 失败 / 取消：用错误色，不画成普通提示。
  final bool error;
}

/// 供页面调用的动作入口（发送后回到底部、新轮次开始）。
class ConversationTranscriptController {
  _ConversationTranscriptState? _state;

  void _attach(_ConversationTranscriptState state) => _state = state;
  void _detach(_ConversationTranscriptState state) {
    if (identical(_state, state)) _state = null;
  }

  /// 平滑回到底部并恢复跟随。
  void jumpToBottom() => _state?.jumpToBottom();

  /// 是否贴在底部（发送前判断用）。
  bool get isPinned => _state?.isPinned ?? true;
}

/// 协作会话的消息记录：普通聊天同一套时间线引擎。
class ConversationTranscript extends ConsumerStatefulWidget {
  const ConversationTranscript({
    super.key,
    required this.items,
    this.controller,
    this.empty,
    this.initialOffset,
    this.onOffsetChanged,
    this.topFade = ConversationViewportMetrics.topFadeExtra,
    this.padding = const EdgeInsets.fromLTRB(0, 4, 0, 0),
    this.showJump = true,
    this.topSlivers = const [],
  });

  final List<ConversationTranscriptItem> items;
  final ConversationTranscriptController? controller;

  /// 没有任何消息时的内容（空会话引导 / 恢复骨架）。
  final Widget? empty;

  /// 这条会话上次看到的位置；null / 0 表示贴底。
  final double? initialOffset;
  final ValueChanged<double>? onOffsetChanged;

  /// 顶部渐隐（视口已经裁在顶栏下方时用默认值；铺满整屏时传顶栏高度 + 16）。
  final double topFade;

  final EdgeInsets padding;

  /// 是否显示「回到底部」键（与普通聊天同一颗、同一个位置公式）。
  final bool showJump;

  /// 列表最上方额外的 sliver（例如「正在恢复更早的回合」）。
  final List<Widget> topSlivers;

  @override
  ConsumerState<ConversationTranscript> createState() =>
      _ConversationTranscriptState();
}

class _ConversationTranscriptState extends ConsumerState<ConversationTranscript>
    with SingleTickerProviderStateMixin {
  late final _engine = ConversationScrollEngine(vsync: this);
  final _centerKey = GlobalKey();

  Map<String, int> _index = const {};
  int _oldLength = 0;
  bool _restored = false;

  /// 哪些行已经出现过（只有新行播入场，滚回来不重播）。
  final _seen = <String>{};

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
    _engine.onOffsetChanged = (offset) => widget.onOffsetChanged?.call(offset);
  }

  @override
  void didUpdateWidget(ConversationTranscript old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller?._detach(this);
      widget.controller?._attach(this);
    }
    _engine.onOffsetChanged = (offset) => widget.onOffsetChanged?.call(offset);
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    _engine.dispose();
    super.dispose();
  }

  /// 发送后回到底部（用户刚发出消息：不再停在旧位置）。
  void jumpToBottom() => _engine.noteSend();

  bool get isPinned => _engine.pinned;

  /// 整条记录都在**反向段**（锚点之前）：`pixels = 0` 就是「最新一条贴在
  /// 输入栏上沿」，不需要滚动到某个算出来的末尾。
  ///
  /// 为什么不像普通聊天那样把当前轮放进正向段：
  /// - 正向段里的高度是 SliverList 估出来的（最后一条常常还没构建），
  ///   「贴底」会停在差一条的位置——议会最后一条裁决因此被输入栏切掉；
  /// - 协作消息是整条替换（不是逐字追加一行的尾部），反向段里高度变化时
  ///   底部固定、内容向上长，正是「贴着底看它变长」；
  /// - 新消息插在锚点处（视口下方外侧），上翻阅读的人不会被推走。

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.isEmpty) {
      return widget.empty ?? const SizedBox.shrink();
    }
    final split = items.length;
    _index = {for (var i = 0; i < items.length; i++) items[i].id: i};

    if (!_restored) {
      _restored = true;
      // 恢复一条已有会话：历史消息直接站在原位，不重播入场。
      _seen.addAll(items.map((item) => item.id));
      // 0 是旧几何下的「贴底」（那时 bottomPad = 0）：按「没存过」处理，
      // 直接回到最新一条；存过中间位置的照旧恢复。
      final offset = widget.initialOffset;
      _engine.restore(offset == null || offset <= 0 ? null : offset);
    } else {
      _engine.onRowsChanged(_oldLength, items.length);
    }
    _oldLength = items.length;

    // 输入栏实测高度（ConversationWorkspace 量的）在这里被消费：高度一变
    // 视口就变，几何跟着重算并保持贴底。底部留白**不再**叠加输入栏高度——
    // 消息区已经裁在输入栏上方，再加一次会把最后一条顶到半空。
    final composerInset = ConversationComposerInset.maybeOf(context);
    // 宠物站在输入栏上沿时要让出的高度：与普通聊天读同一个 provider，
    // 不是各模式自己传一个数（传参一定会有一边忘了传）。
    final headroom = ref.watch(petHeadroomProvider);
    Widget buildList() => LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.maxHeight;
        // 与普通聊天同一个公式：底部呼吸 + 宠物抬头空间。
        final bottomPad = ConversationViewportMetrics.bottomPad(
          headroom: headroom,
        );
        final anchor = ConversationViewportMetrics.anchorFor(
          viewport: viewport,
          bottomPad: bottomPad,
        );
        final anchorPixels = viewport * anchor;
        _engine.updateGeometry(
          ConversationViewportGeometry(
            viewport: viewport,
            anchorPixels: anchorPixels,
            bottomPad: bottomPad,
          ),
        );

        return ConversationViewport(
          engine: _engine,
          center: _centerKey,
          anchor: anchor,
          topFade: widget.topFade,
          // 与普通聊天同一套渐隐：底部软边、顶部遮挡、贴边不拉伸。
          bottom: const AlwaysStoppedAnimation<double>(0),
          bottomTail: EdgeFade.defaultBottomTail,
          overscrollDisabled: true,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
          jumpBottom: ConversationViewportMetrics.jumpBottomFor(),
          jumpRight:
              math.max(
                0.0,
                (constraints.maxWidth - AppSpace.readingWidth) / 2,
              ) +
              AppSpace.floatInset,
          showJump: widget.showJump,
          slivers: [
            ...widget.topSlivers,
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                widget.padding.left,
                widget.padding.top,
                widget.padding.right,
                0,
              ),
              // 反向段：i = 0 是最靠近锚点的那条（最新）。
              sliver: SliverList(
                key: const ValueKey('transcript-before'),
                delegate: SliverChildBuilderDelegate(
                  (context, i) => _row(items[split - 1 - i]),
                  childCount: split,
                  findChildIndexCallback: (key) {
                    final i = key is ValueKey<String>
                        ? _index[key.value]
                        : null;
                    return i == null || i >= split ? null : split - 1 - i;
                  },
                ),
              ),
            ),
            // 锚点本身：0 高度。锚点像素与普通聊天同一个公式（视口 − 留白）。
            SliverToBoxAdapter(key: _centerKey, child: const SizedBox.shrink()),
            // 锚点以下的底部呼吸，与普通聊天的 bottomPad 是同一个数。
            SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
          ],
        );
      },
    );

    if (composerInset == null) return buildList();
    return ValueListenableBuilder<double>(
      valueListenable: composerInset,
      builder: (context, _, _) => buildList(),
    );
  }

  /// 一条记录。稳定 key + 稳定的 widget 结构：流式增量只重建这一条。
  Widget _row(ConversationTranscriptItem item) {
    final fresh = !_seen.contains(item.id);
    if (fresh) {
      _seen.add(item.id);
      // 数据被替换（换了一场会话）时清掉不再存在的 id，避免集合无限长。
      if (_seen.length > _index.length * 2)
        _seen.retainWhere(_index.containsKey);
    }
    final animate = fresh && _engine.pinned;
    final child = switch (item) {
      TranscriptUserItem() => ConversationUserMessage(
        text: item.text,
        animate: animate && item.animate,
      ),
      TranscriptMessageItem() => _message(item, animate && item.animate),
      TranscriptNoteItem() => ConversationSystemNote(
        text: item.text,
        error: item.error,
      ),
    };
    return KeyedSubtree(key: item.key, child: child);
  }

  Widget _message(TranscriptMessageItem item, bool animate) {
    final thought = item.thoughtSummary.trim().isNotEmpty
        ? item.thoughtSummary
        : item.reasoning;
    final hasThought = thought.trim().isNotEmpty;
    final waitingOnly = item.thinking && !hasThought;
    // 思考区排在正文之前（V5.0.2 · P0 · 5）：和普通聊天同一顺序，不再甩到
    // footer 里落到答案后面。正文开始输出后 ThinkingPill 自己折回摘要，
    // 仍停在正文上方。
    final prelude = hasThought
        ? ThinkingPill(
            reasoning: thought,
            active: item.thinking,
            streaming: item.streaming,
          )
        : waitingOnly
        ? CollabWaitingLine(since: item.waitingSince)
        : null;
    // 工具轨迹留在正文之后：它描述这一轮真正做过什么，是结果的一部分。
    final footer = <Widget>[
      if (item.failureDetail.trim().isNotEmpty)
        CollabFailureDetail(label: '', detail: item.failureDetail),
      if (item.tools.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: CollabToolTrace(tools: item.tools),
        ),
    ];
    return ConversationAssistantMessage(
      brand: item.brand,
      name: item.name,
      text: item.text,
      body: item.body,
      model: item.model,
      badge: item.badge,
      status: item.status,
      statusColor: item.statusColor,
      failed: item.failed,
      streaming: item.streaming,
      animate: animate,
      prelude: prelude,
      footer: footer.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: footer,
              ),
            ),
    );
  }
}
