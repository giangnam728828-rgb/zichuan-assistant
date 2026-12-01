// 普通聊天、议会、团队共用的一套会话骨架。
//
// 之前三套页面各画各的：聊天用 ChatScreen / ChatList / Composer，议会和团队
// 用 CollabHeader / CollabUserBubble / CollabMessage / CollabComposer。结果是
// 同一个 App 里三种「聊天」的手感各不相同。
//
// 这里把三种模式真正共用的那几件抽出来，并且**直接复用普通聊天已有的部件**：
// - 用户消息就是 [UserBubble]（长按菜单、凭据遮挡、引用块都跟着走）；
// - 助手正文就是 [MarkdownBody]（和 AssistantMessage 同一套参数：流式、
//   reveal、不选中、修裸 dsh-ui），只是外面多一行身份（头像 + 名字 + 模型）；
// - 输入栏直接用普通聊天的 [Composer]，附件/语音等 Host 专属件通过扩展槽留空；
// - 顶栏是普通聊天那条透明行的高度、字号、状态点和右侧键位。
//
// 议会与团队只提供数据（谁说的、什么模型、跑到哪一步），不再自己画一套。

import 'package:flutter/material.dart';

import '../../providers/provider_brand_icon.dart';
import '../composer.dart';
import '../../theme/motion.dart';
import '../model_brand_mark.dart';
import '../render/markdown_body.dart';
import '../widgets/user_bubble.dart';

/// 顶栏高度：与 `ChatHeader.barHeight` 一致（不含状态栏）。
const double conversationHeaderHeight = 56;

/// 我说的一句话：直接用普通聊天的 [UserBubble]。
class ConversationUserMessage extends StatelessWidget {
  const ConversationUserMessage({
    super.key,
    required this.text,
    this.animate = true,
  });

  final String text;

  /// 切回一条已有会话时传 false：历史消息直接站在原位，不重播进场。
  final bool animate;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      child: EnterOnce(
        enabled: animate,
        child: Align(
          alignment: Alignment.centerRight,
          child: UserBubble(text: text),
        ),
      ),
    );
  }
}

/// 一条模型/队友消息：身份行（品牌图 + 名字 + 模型）+ 普通聊天的裸排正文。
///
/// 正文与 `AssistantMessage` 用的是同一个 [MarkdownBody] 配置，所以代码块、
/// 引用、表格、流式 reveal 的手感都一致；身份行只是群聊必需的「谁说的」。
class ConversationAssistantMessage extends StatelessWidget {
  const ConversationAssistantMessage({
    super.key,
    required this.brand,
    required this.name,
    required this.text,
    this.body,
    this.model,
    this.badge,
    this.status,
    this.statusColor,
    this.failed = false,
    this.streaming = false,
    this.emptyLabel,
    this.onNameTap,
    this.prelude,
    this.footer,
    this.animate = true,
  });

  final ModelBrand brand;
  final String name;
  final String text;

  /// 结构化正文（主席裁决卡）。给了就不再用 [text] 画 Markdown。
  final Widget? body;

  /// 「DeepSeek · V4 Pro」这一行；空则不画。
  final String? model;
  final Widget? badge;

  /// 「正在思考…」「已作答」「失败：…」。
  final String? status;
  final Color? statusColor;
  final bool failed;

  /// 正文还在长（给 MarkdownBody 的流式参数）。
  final bool streaming;

  /// 还没有正文时占位的一句话。
  final String? emptyLabel;
  final VoidCallback? onNameTap;

  /// 正文之前的思考区 / 真实等待状态（V5.0.2 · P0 · 5）。
  ///
  /// 与普通聊天同序：ThinkingPill（或没有公开思考时的等待行）排在 Markdown
  /// 正文**之前**，不再通过 footer 甩到答案后面。
  final Widget? prelude;
  final Widget? footer;

  /// 切回一条已有会话时传 false：历史消息不重播进场。
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = failed ? colors.error : brandColorOn(brand, colors);
    final textBody = text.trim();
    final showBody = body != null || textBody.isNotEmpty;
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: EnterOnce(
        enabled: animate,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 8),
              child: ProviderBrandIcon(brand: brand, size: 20, filled: true),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: InkWell(
                          onTap: onNameTap,
                          borderRadius: BorderRadius.circular(4),
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      if (badge != null) ...[const SizedBox(width: 6), badge!],
                      if (model case final line? when line.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            line,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 11,
                              color: colors.onSurfaceVariant.withValues(
                                alpha: 0.72,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  if (prelude case final prelude?) ...[
                    prelude,
                    if (showBody || (status?.isNotEmpty ?? false))
                      const SizedBox(height: 6),
                  ],
                  if (body != null)
                    body!
                  else if (showBody)
                    MarkdownBody(
                      text: textBody,
                      streaming: streaming,
                      reveal: streaming,
                      selectable: false,
                      repairBareViews: true,
                    )
                  else if (emptyLabel case final label? when label.isNotEmpty)
                    Text(
                      label,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  // V5.1 · P0 · 2.1：工具执行记录属于「这一轮做过什么」，
                  // 排在正文之后、完成/失败状态之前；状态是最后一句结论。
                  ?footer,
                  if (status case final line? when line.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (streaming) ...[
                          ConversationStatusDot(color: accent),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(
                            line,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 11,
                              color: statusColor ?? colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
    // 主席裁决 / 主管汇总就是这一条普通助手消息：不再套专属底色与边框。
    // 身份只由名字后面那枚小标签表示，正文排版与普通回答完全一致。
    return content;
  }
}

/// 一条系统提示（队友加入、主席换人、这一轮取消）。
class ConversationSystemNote extends StatelessWidget {
  const ConversationSystemNote({
    super.key,
    required this.text,
    this.error = false,
  });

  final String text;

  /// 失败 / 取消：用错误色，不画成普通提示。
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 32),
      child: Center(
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: theme.textTheme.labelSmall?.copyWith(
            color: error ? theme.colorScheme.error : theme.colorScheme.outline,
          ),
        ),
      ),
    );
  }
}

/// 议会/团队共用的输入栏：**就是普通聊天的 [Composer]**。
///
/// 附件、语音、上下文环这些 Host 专属件不传，就自然不显示；团队的点名按钮
/// 走 [leading]，议会不需要就留空。输入高度、圆角、发送/停止键、焦点动画和
/// 键盘行为都跟聊天完全一致，不再维护第二套外观。
class ConversationComposer extends StatefulWidget {
  const ConversationComposer({
    super.key,
    required this.controller,
    required this.onSend,
    required this.running,
    required this.submitting,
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

  /// 模型确实正在执行：停止键按这个显示。
  final bool running;

  /// 正在提交新消息 / 准备附件：只锁发送，不锁停止。
  final bool submitting;

  /// 已经点过停止，正在等取消结果：键转圈、禁止重复点。
  final bool stopping;

  final String hint;
  final VoidCallback? onStop;
  final Widget? leading;
  final ValueChanged<String>? onChanged;
  final bool enabled;

  /// 输入栏照常可用，但发送键不亮（例如成员不足）。
  final bool sendable;

  /// 已选但未发送的附件托盘（议会/团队复用普通聊天那一块）。
  final Widget? tray;
  final bool hasAttachments;

  /// 插件插入后要回焦的输入框；不传则由 Composer 自己建一个。
  final FocusNode? focusNode;

  @override
  State<ConversationComposer> createState() => _ConversationComposerState();
}

class _ConversationComposerState extends State<ConversationComposer> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(ConversationComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
  }

  void _changed() => widget.onChanged?.call(widget.controller.text);

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 真正的普通聊天输入栏：输入框高度、圆角、发送/停止键、焦点动画、键盘
    // 行为都跟聊天一模一样；议会/团队只通过 leading / tray / modePill 放各自
    // 的功能（附件、@ 队友、议会配置）。
    //
    // maxLines 与普通聊天同一个公式（[Composer.linesFor]）：锁定/横屏/大字号
    // 时两边同时收窄，不会出现「聊天能写 6 行、议会只给 2 行」的错位。
    return Composer(
      controller: widget.controller,
      connected: widget.enabled,
      // 三种状态分开传：运行（决定停止键显不显示）、提交（锁发送）、
      // 停止中（转圈防重复），不再用一个 busy 同时顶三件事。
      running: widget.running,
      busy: widget.submitting,
      stopping: widget.stopping,
      // 协作模式：只要本轮在跑，草稿和附件都挤不掉停止键；提交锁也不拦停止。
      stopWithDraft: true,
      stopWhileBusy: true,
      sessionReady: widget.enabled,
      // 成员不足时输入栏照常可用，只让发送键不亮（方案 8.3）。
      sendable: widget.sendable,
      onSend: widget.onSend,
      onStop: widget.onStop ?? () {},
      placeholder: widget.hint,
      leading: widget.leading,
      tray: widget.tray,
      hasAttachments: widget.hasAttachments,
      focusNode: widget.focusNode,
      maxLines: Composer.linesFor(context),
    );
  }
}

/// 一颗会呼吸的状态点；「减少动态效果」时停在静止帧。
class ConversationStatusDot extends StatefulWidget {
  const ConversationStatusDot({super.key, required this.color, this.size = 6});

  final Color color;
  final double size;

  @override
  State<ConversationStatusDot> createState() => _ConversationStatusDotState();
}

class _ConversationStatusDotState extends State<ConversationStatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: AppMotion.breath,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _breath.stop();
      _breath.value = 0.6;
    } else if (!_breath.isAnimating) {
      _breath.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _breath,
      builder: (context, _) {
        final t =
            0.45 +
            0.55 *
                (AppMotion.reduced(context)
                    ? 1.0
                    : Curves.easeInOut.transform(_breath.value));
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: widget.color.withValues(alpha: t),
          ),
        );
      },
    );
  }
}

/// 首次出现时淡入 + 轻微上移；之后的重建（流式增量、状态变化）不再重播。
class EnterOnce extends StatefulWidget {
  const EnterOnce({super.key, required this.child, this.enabled = true});

  final Widget child;

  /// false：直接呈现（切回旧会话、减少动画），不播这一次的淡入。
  final bool enabled;

  @override
  State<EnterOnce> createState() => _EnterOnceState();
}

class _EnterOnceState extends State<EnterOnce> {
  bool _played = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _played || AppMotion.reduced(context)) {
      _played = true;
      return widget.child;
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.enter,
      onEnd: () {
        if (mounted && !_played) setState(() => _played = true);
      },
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 6 * (1 - t)),
          child: child,
        ),
      ),
      child: widget.child,
    );
  }
}
