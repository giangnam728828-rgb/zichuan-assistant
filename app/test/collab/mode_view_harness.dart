// 模式视图的测试脚手架：视图不再自带顶栏（顶栏是统一的 ChatHeader），
// 这里用一条最小的「标题 + 状态 + 成员键 + ⋯」代替，动作与生产一致：
// 成员键直接触发第一个菜单动作，⋯ 里是其余动作和「新会话」。
//
// V5.0 起输入栏也归宿主：视图只发 [CollabChrome]，由这里用**同一个**
// [ConversationWorkspace] 渲染（与 ConversationModeHost 完全同构），
// 测试因此仍然能在真实位置找到输入框、横幅与错误行。

import 'package:dsh_app/ui/chat/shared/conversation_mode_host.dart';
import 'package:dsh_app/ui/chat/shared/conversation_workspace.dart';
import 'package:flutter/material.dart';

class ModeViewHarness extends StatefulWidget {
  const ModeViewHarness({super.key, required this.header, required this.builder, this.newLabel = '新会话'});

  final ValueNotifier<CollabHeaderInfo?> header;

  /// 建视图：把 [onChrome] 交给它，视图据此发布输入栏 / 横幅 / 错误行。
  final Widget Function(ValueChanged<CollabChrome> onChrome) builder;

  final String newLabel;

  @override
  State<ModeViewHarness> createState() => _ModeViewHarnessState();
}

class _ModeViewHarnessState extends State<ModeViewHarness> {
  CollabChrome _chrome = const CollabChrome.empty();

  void _publish(CollabChrome next) {
    if (_chrome.sameAs(next)) return;
    setState(() => _chrome = next);
  }

  @override
  Widget build(BuildContext context) {
    // 视图不再自带 Scaffold（生产里由 ChatScreen 提供）；测试脚手架补上。
    return Scaffold(
      body: Column(
        children: [
          ValueListenableBuilder<CollabHeaderInfo?>(
            valueListenable: widget.header,
            builder: (context, info, _) {
              final actions = info?.actions ?? const <CollabMenuAction>[];
              return SizedBox(
                height: 60,
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(info?.title ?? '', key: const ValueKey('harness-title')),
                          Text(info?.subtitle ?? '', key: const ValueKey('harness-subtitle')),
                        ],
                      ),
                    ),
                    if (actions.isNotEmpty)
                      IconButton(
                        key: ValueKey(actions.first.key),
                        onPressed: actions.first.onTap,
                        icon: const Icon(Icons.group),
                      ),
                    PopupMenuButton<VoidCallback>(
                      tooltip: '更多',
                      onSelected: (fn) => fn(),
                      itemBuilder: (_) => [
                        for (final action in actions.skip(1))
                          PopupMenuItem(value: action.onTap, child: Text(action.label)),
                        if (info?.onNew case final onNew?)
                          PopupMenuItem(value: onNew, child: Text(widget.newLabel)),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
          Expanded(
            child: ConversationWorkspace(
              // 顶栏留白在这里就是上面那条 60dp 的头。
              topInset: 0,
              banners: _chrome.banners,
              error: _chrome.error,
              composer: _chrome.composer?.build(),
              body: widget.builder(_publish),
            ),
          ),
        ],
      ),
    );
  }
}
