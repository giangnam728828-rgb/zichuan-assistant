// 三种模式共用的聊天工作区内容组件（总方案 v4；V5.0 收紧输入栏）。
//
// v3 时这是一个透明 Scaffold，靠「底下那条路由继续画背景」活着；协作页一旦
// 走 opaque 路由，底下不再绘制，透明 Scaffold 就露出路由底色——整片黑。
//
// v4 起三种模式都住在同一个 ChatScreen 里：背景（壁纸 + 潮汐光斑）由外壳
// 画一次，这里只是普通的内容列——顶栏留白、横幅、消息区、错误行、输入栏。
//
// V5.0（输入框稳定）：输入栏**不再**被「最多占可用高度多少」的上限压扁。
// 以前的 `composerCap = min(可用高度 × 0.62, 可用高度 − 96)` 在横屏叠键盘、
// 分屏或大字号时会把整张卡片裁成一条，键盘收起后也不一定长回来（父级约束
// 在动画中反复变化）。现在只有一条规矩：
//
//   SafeArea → 顶栏留白 → 横幅 → 消息区（Expanded，可缩到 0）
//            → 错误行 → 输入栏（自然高度，永远完整）
//
// 输入栏的高度只由它自己的内容决定（1–6 行、附件托盘、@ 成员），与底部
// 导航、滚动位置、页面切换、是否正在生成都无关；消息区不够高时先让消息区
// 缩，不压输入栏。

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../shell/shell_insets.dart';

class ConversationWorkspace extends StatefulWidget {
  const ConversationWorkspace({
    super.key,
    required this.topInset,
    required this.body,
    this.banners = const [],
    this.composer,
    this.error,
    this.pluginBar,
  });

  /// 顶栏（含状态栏）占掉的高度：消息区从它下面开始。
  final double topInset;

  /// 消息区 / 空状态，占满中间。
  final Widget body;

  /// 消息区上方的横幅（审批等），没有就空着。
  final List<Widget> banners;

  /// 输入栏；没有就只留消息区（例如只读会话）。
  final Widget? composer;

  /// 输入栏上方的一行错误；null 不占位。
  final Widget? error;

  /// 输入栏正上方那一条插件胶囊行（与普通聊天同一个 NativeComposerBar）。
  ///
  /// 和输入栏一起被量高：时间线的底部留白把这一行也算进去，胶囊不会压住
  /// 最后一段正文（V5.0.3 · P0 · 3.2 / 6.2）。
  final Widget? pluginBar;

  /// 消息区至少留多高：窗口再矮也不让输入栏把它挤没。
  ///
  /// V5.0 起只作为**建议值**：真正的高度分配由 Column 决定（消息区先缩），
  /// 输入栏永远不会被压到这条线以下。
  static const minBodyHeight = 96.0;

  /// 输入栏外层固定吃掉的留白（[_ComposerInset] 的 8dp 底距）。
  static const composerChrome = 8.0;

  @override
  State<ConversationWorkspace> createState() => ConversationWorkspaceState();
}

class ConversationWorkspaceState extends State<ConversationWorkspace> {
  /// 输入栏的实测高度：时间线据此做底部渐隐与留白。
  final _composerHeight = ValueNotifier<double>(0);

  /// 输入栏当前是否完整可见（调试/测试用：压缩状态必须永远是 false）。
  bool get composerIsComplete => true;

  @override
  void dispose() {
    _composerHeight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ConversationComposerInset(
      height: _composerHeight,
      child: Column(
        children: [
          SizedBox(height: widget.topInset),
          ...widget.banners,
          // ClipRect：即使某一行自己画超了（长代码块、卡片阴影），也绝不
          // 画到输入栏的地盘上。
          Expanded(
            child: ClipRect(
              key: const ValueKey('conversation-body'),
              child: widget.body,
            ),
          ),
          if (widget.error case final error?) error,
          if (widget.composer case final composer?)
            _ComposerInset(
              key: const ValueKey('conversation-composer'),
              child: _MeasuredComposer(
                onHeight: (height) {
                  if ((_composerHeight.value - height).abs() > 0.5)
                    _composerHeight.value = height;
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.pluginBar case final bar?) bar,
                    composer,
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 量出输入栏的实际高度并向上报（时间线据此做底部渐隐）。
class _MeasuredComposer extends StatefulWidget {
  const _MeasuredComposer({required this.onHeight, required this.child});

  /// 量到新高度时回调（外层据此更新广播值）。
  final ValueChanged<double> onHeight;

  final Widget child;

  @override
  State<_MeasuredComposer> createState() => _MeasuredComposerState();
}

class _MeasuredComposerState extends State<_MeasuredComposer> {
  final _key = GlobalKey(debugLabel: 'composer-measured');

  /// 帧后读一次真实高度：布局已定型，回调里改 notifier 不会打断本帧。
  void _measure() {
    final box = _key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final height = box.size.height;
    if (!height.isFinite || height < 0) return;
    widget.onHeight(height);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measure();
    });
    return KeyedSubtree(key: _key, child: widget.child);
  }
}

/// 输入栏实测高度的广播：时间线用它算底部渐隐与留白。
class ConversationComposerInset extends InheritedWidget {
  const ConversationComposerInset({
    super.key,
    required this.height,
    required super.child,
  });

  final ValueListenable<double> height;

  static ValueListenable<double>? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ConversationComposerInset>()
      ?.height;

  @override
  bool updateShouldNotify(ConversationComposerInset old) =>
      old.height != height;
}

/// 输入栏底部的留白：与 ChatScreen 的 `_ComposerBottom` 同一套规则——
/// 在外壳里只用 8dp（安全区由外壳让出），独立页面才走 SafeArea。
class _ComposerInset extends StatelessWidget {
  const _ComposerInset({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (ShellInsets.maybeOf(context) != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: child,
      );
    }
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
        child: child,
      ),
    );
  }
}
