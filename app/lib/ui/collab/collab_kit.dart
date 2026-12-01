// 议会与团队共用的聊天部件。
//
// 顶栏已由统一的 ChatHeader 承担（ui/chat/chat_header.dart），这里不再保留
// 协作专用的顶栏外壳；只保留两种协作模式自己的小东西（模式胶囊、成员头像、
// 席位状态文案），以及把协作数据塞进公共部件的适配层。

import 'dart:async';

import 'package:flutter/material.dart';

import '../../council/collab_models.dart';
import '../../l10n/l10n.dart';
import '../chat/model_brand_mark.dart';
import '../chat/secret_mask.dart';
import '../chat/shared/conversation_kit.dart';
import '../chat/widgets/stream_row.dart';
import '../chat/widgets/thinking_pill.dart';
import '../common/smooth_size.dart';
import '../fx/orbs/thinking_orb.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// 模式标识：一枚小胶囊，字是「议会」/「团队」。
class CollabModeBadge extends StatelessWidget {
  const CollabModeBadge({super.key, required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
          height: 1.2,
        ),
      ),
    );
  }
}

/// 我说的一句话：直接用普通聊天的气泡。
class CollabUserBubble extends StatelessWidget {
  const CollabUserBubble({super.key, required this.text, this.animate = true});

  final String text;

  /// 切回旧会话时传 false：历史消息不重播进场。
  final bool animate;

  @override
  Widget build(BuildContext context) =>
      ConversationUserMessage(text: text, animate: animate);
}

/// 一条模型消息：品牌图 + 名字 + 普通聊天的裸排正文 + 一行状态。
class CollabMessage extends StatelessWidget {
  const CollabMessage({
    super.key,
    required this.brand,
    required this.name,
    required this.text,
    this.body,
    this.model,
    this.status,
    this.statusColor,
    this.failed = false,
    this.onNameTap,
    this.streaming = false,
    this.thinking = false,
    this.thoughtSummary = '',
    this.reasoning = '',
    this.tools = const [],
    this.toolName = '',
    this.waitingSince,
    this.trailing,
    this.animate = true,
  });

  final ModelBrand brand;
  final String name;
  final String text;

  /// 结构化正文（主席裁决卡）：给了就不再用 [text] 画 Markdown。
  final Widget? body;

  /// 「DeepSeek · V4 Pro」这一行；空则只显示品牌名。
  final String? model;

  /// 「作答中…」/「失败：…」；空则不画。
  final String? status;
  final Color? statusColor;
  final bool failed;
  final VoidCallback? onNameTap;
  final bool streaming;

  /// 这位成员此刻正在思考（v3 · 3.4：状态属于这条消息自己）。
  final bool thinking;

  /// 提供方公开的用户可见思考摘要；原始 reasoning 不进这里。
  final String thoughtSummary;

  /// 与普通聊天同源的思考正文（reasoning 增量），喂给同一个 ThinkingPill。
  final String reasoning;

  /// 这一轮真实发生过的工具调用（名称与结果都来自事件）。
  final List<CollabToolStep> tools;

  /// 真实工具名（有就显示，不编）。
  final String toolName;

  /// 这一轮**开始**的时间：没有思考正文时用来显示真实等待秒数。
  ///
  /// 只在「真的在等、且一个字都还没到」时用得上（v4.6 · P0-1 · 情况 A）。
  final DateTime? waitingSince;

  /// 名字后面那枚小标签（主席 / 只读）。
  final Widget? trailing;

  /// 切回旧会话时传 false：历史消息不重播进场。
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final config = model ?? _modelLine(brand, name);
    // 思考正文：公开摘要优先，其次是与普通聊天同源的 reasoning。
    final thought = thoughtSummary.trim().isNotEmpty
        ? thoughtSummary
        : reasoning;
    final hasThought = thought.trim().isNotEmpty;
    // 情况 A / D：真的在等，但一个字都还没到 —— 只有一行真实状态，
    // **不**建 ThinkingPill（那会画出一个空的三行窗口，正是录屏里那块空白）。
    final waitingOnly = thinking && !hasThought;
    // 思考区排在正文之前（V5.0.2 · P0 · 5）：与普通聊天同序，不甩到 footer。
    final prelude = hasThought
        ? ThinkingPill(
            reasoning: thought,
            active: thinking,
            streaming: streaming,
          )
        : waitingOnly
        ? CollabWaitingLine(since: waitingSince)
        : null;
    final footer = <Widget>[
      // 工具轨迹挂在这位成员自己的消息下面：谁调的、调了什么、成没成，
      // 一眼对得上人（v4.3 · P0-C · 4.3）。绝不编造工具名。
      if (tools.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: CollabToolTrace(tools: tools),
        ),
    ];
    return ConversationAssistantMessage(
      brand: brand,
      name: name,
      text: text,
      body: body,
      model: config,
      badge: trailing,
      status: status,
      statusColor: statusColor,
      failed: failed,
      streaming: streaming,
      onNameTap: onNameTap,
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

  /// 名字下面那行小字由调用方给的 `status` 决定，这里只标品牌名。
  static String? _modelLine(ModelBrand brand, String name) {
    final label = brandLabel(brand);
    return label.isEmpty || label == name ? null : label;
  }
}

/// 一位成员的工具调用轨迹：每行一次真实调用，状态跟着事件走。
///
/// v4.6 · P0-3：与普通聊天的工具行对齐到「可展开」这一层——点一下才摊开
/// 真实入参与真实返回，默认只有一行。没有的参数与返回一个字都不写。
class CollabToolTrace extends StatefulWidget {
  const CollabToolTrace({super.key, required this.tools, this.limit = 4});

  final List<CollabToolStep> tools;

  /// 最多画几行：更早的收成一句「另有 N 次调用」，不刷屏。
  final int limit;

  @override
  State<CollabToolTrace> createState() => _CollabToolTraceState();
}

class _CollabToolTraceState extends State<CollabToolTrace> {
  /// 展开了哪几行（按 callId）。
  final _open = <String>{};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tools = widget.tools;
    if (tools.isEmpty) return const SizedBox.shrink();
    final shown = tools.length <= widget.limit
        ? tools
        : tools.sublist(tools.length - widget.limit);
    final hidden = tools.length - shown.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hidden > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              '另有 $hidden 次工具调用',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.outline,
                fontSize: 11,
              ),
            ),
          ),
        for (final step in shown) _row(context, step),
      ],
    );
  }

  Widget _row(BuildContext context, CollabToolStep step) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final failed = step.status == CollabToolStatus.failed;
    final open = _open.contains(step.id);
    final ink = failed ? colors.error : colors.onSurfaceVariant;
    // 折叠状态也会显示工具名/错误标签：错误原文常带 token，必须在这里就遮。
    final label = maskSecrets(step.label.trim(), mark: '•');
    final head = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            switch (step.status) {
              CollabToolStatus.calling => AppIcons.tool,
              CollabToolStatus.done => AppIcons.done,
              CollabToolStatus.failed => AppIcons.info,
            },
            size: 12,
            color: ink,
          ),
        ),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            label,
            key: ValueKey('collab-tool-${step.id}'),
            maxLines: open ? 3 : 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 11,
              color: ink,
            ),
          ),
        ),
        if (step.hasDetail) ...[
          const SizedBox(width: 4),
          StreamChevron(open: open),
        ],
      ],
    );
    if (!step.hasDetail) {
      return Padding(padding: const EdgeInsets.only(bottom: 2), child: head);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            key: ValueKey('collab-tool-toggle-${step.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(
              () => open ? _open.remove(step.id) : _open.add(step.id),
            ),
            child: Semantics(button: true, expanded: open, child: head),
          ),
          // 高度过渡与工具详情一致（220–280ms），减少动画时直接展开。
          SmoothSize(
            duration: AppMotion.of(context, AppMotion.standard),
            alignment: AlignmentDirectional.topStart,
            child: open
                ? Padding(
                    padding: const EdgeInsets.only(left: 17, top: 4, bottom: 4),
                    child: _detail(context, step),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _detail(BuildContext context, CollabToolStep step) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // 三条原文都只在展示层遮挡：模型入参、工具返回、错误详情都可能夹带
    // 凭据；原始 CollabToolStep 不动，下一次执行/落盘仍是原文（V5.1 · P0 · 3）。
    final arguments = maskSecrets(step.arguments.trim(), mark: '•');
    final result = maskSecrets(step.result.trim(), mark: '•');
    final detail = maskSecrets(step.detail.trim(), mark: '•');
    final mono = theme.textTheme.bodySmall?.copyWith(
      fontFamily: 'monospace',
      fontSize: 11.5,
      height: 1.45,
      color: colors.onSurfaceVariant,
    );
    Widget block(String title, String body, {Color? tint}) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              color: colors.outline,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 2),
          Text(body, style: tint == null ? mono : mono?.copyWith(color: tint)),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 参数来自 tool/call 的原文；流式时可能不完整，如实展示（仅遮凭据）。
        if (arguments.isNotEmpty) block('参数', arguments),
        if (result.isNotEmpty) block('结果', _clip(result)),
        if (detail.isNotEmpty)
          block(
            step.status == CollabToolStatus.failed ? '错误' : '说明',
            detail,
            tint: colors.error,
          ),
      ],
    );
  }

  /// 结果可能很长：详情里只放前一段，够看清返回了什么，又不把消息撑成几屏。
  static String _clip(String text) {
    const max = 1200;
    if (text.length <= max) return text;
    return '${text.substring(0, max)}\n…（还有 ${text.length - max} 个字符）';
  }
}

/// 一条系统提示（队友加入/离开、主席换了人）。
class CollabSystemNote extends StatelessWidget {
  const CollabSystemNote({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => ConversationSystemNote(text: text);
}

/// 议会/团队共用的输入栏：与普通聊天同一块玻璃、同一颗发送键。
class CollabComposer extends StatelessWidget {
  const CollabComposer({
    super.key,
    required this.controller,
    required this.onSend,
    required this.running,
    this.submitting = false,
    this.stopping = false,
    this.hint = '说点什么',
    this.onStop,
    this.leading,
    this.onChanged,
    this.enabled = true,
    this.sendable = true,
    this.tray,
    this.hasAttachments = false,
    this.focusNode,
  });

  final TextEditingController controller;
  final VoidCallback onSend;

  /// 本轮正在执行：停止键常驻，不受草稿与附件影响。
  final bool running;

  /// 正在提交/准备附件：只锁发送。
  final bool submitting;

  /// 已经请求停止：转圈、禁止重复点。
  final bool stopping;
  final String hint;
  final VoidCallback? onStop;
  final Widget? leading;
  final ValueChanged<String>? onChanged;
  final bool enabled;

  /// 成员不足时输入栏照常，只让发送键不亮。
  final bool sendable;

  /// 已选但未发送的附件托盘（与普通聊天同一块）。
  final Widget? tray;

  /// 有附件时发送键在正文为空时也亮（S6：只发附件也允许）。
  final bool hasAttachments;

  /// 插件把文字插进草稿后要回焦的那一个输入框（普通聊天同款）。
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return ConversationComposer(
      controller: controller,
      onSend: onSend,
      running: running,
      submitting: submitting,
      stopping: stopping,
      hint: hint,
      onStop: onStop,
      leading: leading,
      onChanged: onChanged,
      enabled: enabled,
      sendable: sendable,
      tray: tray,
      hasAttachments: hasAttachments,
      focusNode: focusNode,
    );
  }
}

/// 席位/队友行的头像：品牌图 + 淡底圆。
class CollabAvatar extends StatelessWidget {
  const CollabAvatar({super.key, required this.brand, this.size = 32});

  final ModelBrand brand;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = brandColorOn(brand, Theme.of(context).colorScheme);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      alignment: Alignment.center,
      child: BrandGlyph(brand: brand, size: size * 0.54, color: color),
    );
  }
}

/// 只有「在等」、还没有任何思考正文时的那一行（v4.6 · P0-1 · 情况 A / D）。
///
/// 录屏里那块空白就是从这里来的：以前只要 `thinking == true` 就建
/// `ThinkingPill`，而 pill 的实时窗口固定三行高——一个字都没到的时候，它
/// 画出的就是一个空的三行框。这里只画**一行**真实状态：
///
/// ```
/// ⚛ 正在思考 · 已等待 12 秒
/// ```
///
/// 秒数来自这一轮真正的开始时间，没有任何编造的内容。思考正文一到，
/// `CollabMessage` 就换成与普通聊天同一个 `ThinkingPill`。
class CollabWaitingLine extends StatefulWidget {
  const CollabWaitingLine({super.key, required this.since});

  /// 这一轮开始的时间；没有就不报秒数，只说「思考中」。
  final DateTime? since;

  @override
  State<CollabWaitingLine> createState() => _CollabWaitingLineState();
}

class _CollabWaitingLineState extends State<CollabWaitingLine> {
  Timer? _tick;
  int _seconds = 0;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(CollabWaitingLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.since != widget.since) _sync();
  }

  void _sync() {
    final since = widget.since;
    _seconds = since == null ? 0 : _elapsed(since);
    _tick?.cancel();
    _tick = null;
    if (since == null) return;
    // 只在还挂着这一行时每秒走一格；没有真实起点就不排计时器。
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final next = _elapsed(since);
      if (next != _seconds) setState(() => _seconds = next);
    });
  }

  static int _elapsed(DateTime since) {
    final seconds = DateTime.now().difference(since).inSeconds;
    return seconds < 0 ? 0 : seconds;
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final brand = theme.brightness == Brightness.dark
        ? const Color(0xFF4FD1C0)
        : const Color(0xFF0E7C72);
    final label = widget.since == null
        ? l10n.chatThinkingActive
        : l10n.collabWaitingThought(_seconds);
    return Semantics(
      liveRegion: true,
      label: label,
      child: Row(
        key: const ValueKey('collab-waiting'),
        children: [
          SizedBox.square(
            dimension: StreamRow.lead,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: brand.withValues(
                  alpha: theme.brightness == Brightness.dark ? 0.18 : 0.10,
                ),
                shape: Squircle.border(StreamRow.lead * 0.32),
              ),
              child: Center(
                child: ThinkingOrb(
                  state: OrbState.breathing,
                  size: OrbSize.px20,
                  displaySize: 18,
                  ink: OrbInk.tint(brand),
                ),
              ),
            ),
          ),
          const SizedBox(width: StreamRow.gap),
          Text(label, style: StreamRow.label(context)),
        ],
      ),
    );
  }
}

/// 席位状态的一句话（议会消息下面那行）。
///
/// V5.0.3 · P0 · 2.2：失败只说**类别**（拦截 / 缺凭据 / 权限 / 超时 / 断网），
/// 原始错误留给消息下面可展开的详情，不再把一长串后端文本塞进状态行。
(String, Color) seatStatus(CollabRun run, SeatSpec seat, ColorScheme colors) {
  final state = run.seatOf(seat.id);
  final retried = state.attempts > 1 ? '（重试 ${state.attempts - 1} 次后）' : '';
  return switch (state.status) {
    SeatStatus.pending => ('等待中', colors.onSurfaceVariant),
    SeatStatus.running => ('作答中…', colors.primary),
    SeatStatus.answered => ('已作答', colors.onSurfaceVariant),
    SeatStatus.revised => ('已修订', colors.onSurfaceVariant),
    SeatStatus.failed => (
      '失败：${state.failure?.label ?? '未知错误'}$retried',
      colors.error,
    ),
    SeatStatus.timedOut => ('超时$retried', colors.error),
    SeatStatus.cancelled => ('已取消', colors.onSurfaceVariant),
  };
}

/// 失败席位消息下面的一行：类别 + 可展开的原始错误（V5.0.3 · P0 · 2.1）。
///
/// 只在这位成员真的没有答案时出现；原文先做凭据遮挡，展开后可选可复制。
/// 版面与工具轨迹同为「这一轮发生过什么」的补充，不抢正文的位置。
class CollabFailureDetail extends StatefulWidget {
  const CollabFailureDetail({super.key, required this.label, this.detail = ''});

  /// 一句话类别（[CollabFailure.label]）。
  final String label;

  /// Host 给的原始错误；空则不画展开入口。
  final String detail;

  @override
  State<CollabFailureDetail> createState() => _CollabFailureDetailState();
}

class _CollabFailureDetailState extends State<CollabFailureDetail> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final detail = maskSecrets(widget.detail.trim(), mark: '•');
    final hasDetail = detail.isNotEmpty;
    final label = widget.label.trim().isEmpty ? '错误详情' : widget.label;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: hasDetail ? () => setState(() => _open = !_open) : null,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.error, size: 13, color: colors.error),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: colors.error,
                      ),
                    ),
                  ),
                  if (hasDetail) ...[
                    const SizedBox(width: 6),
                    Text(
                      _open ? '收起' : '详情',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    Icon(
                      _open ? Icons.expand_less : Icons.expand_more,
                      size: 14,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_open && hasDetail)
            Container(
              margin: const EdgeInsets.only(top: 2),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: colors.error.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(6),
              ),
              child: SelectableText(
                detail,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  height: 1.45,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
