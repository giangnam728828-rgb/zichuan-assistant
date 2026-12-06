// CHAT-SPACING-1：聊天消息间距的真实测量。
//
// 不靠读代码里的数字宣布完成：每一条断言都取两个相邻行的 RenderBox，量它们
// 在屏幕上的实际间隙。跨轮 24 → 16 的调整只改这一处，同轮 / 过程行 / 卡片 /
// 脚注保持原值。

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/sample_chat.dart';

ChatState _state(List<ChatItem> items) => ChatState(
  items: items,
  running: false,
  loading: false,
  title: 'spacing',
);

Future<ChatHarness> _open(WidgetTester tester, ChatState state) async {
  usePhoneView(tester);
  final harness = ChatHarness(
    session: 's1',
    states: {'s1': state},
    settings: const AppSettings(loaded: true, apiKey: testKey, foldCompletedTurns: false),
  );
  await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
  await pumpFrames(tester, 40);
  return harness;
}

/// The blank space a row keeps above its content. ChatList puts the inter-row
/// gap in the *lower* row's top padding, so the whitespace between two rows is
/// `next.top + next.topPadding - previous.bottom`.
double _topPadding(WidgetTester tester, String key) {
  final row = find.byKey(ValueKey(key));
  final animated = find.descendant(of: row, matching: find.byType(AnimatedPadding));
  if (animated.evaluate().isNotEmpty) {
    final p = tester.widget<AnimatedPadding>(animated.first).padding;
    if (p is EdgeInsets) return p.top;
  }
  final containers = tester.widgetList<Container>(
    find.descendant(of: row, matching: find.byType(Container)),
  );
  for (final c in containers) {
    final p = c.padding;
    if (p is EdgeInsets && p.left == 16 && p.right == 16) return p.top;
  }
  return 0;
}

double _gap(WidgetTester tester, String above, String below) {
  final a = tester.getRect(find.byKey(ValueKey(above)));
  final b = tester.getRect(find.byKey(ValueKey(below)));
  return b.top + _topPadding(tester, below) - a.bottom;
}

void main() {
  testWidgets('跨轮用户消息 16dp；同轮 8dp；连续过程行 0dp', (tester) async {
    await _open(
      tester,
      _state([
        user(1, '第一轮的问题'),
        assistant(2, '第一轮的回答。'),
        user(3, '第二轮的问题'),
        assistant(4, '', reasoning: '先读一下登录控制器，确认重复提交的路径。', streaming: true),
        tool('call-read', 'read', {'file_path': '/root/workspace/app/lib/auth/login_controller.dart'}, result: 'ok'),
        assistant(5, '第二轮的回答。'),
        user(6, '第三轮的问题'),
      ]),
    );

    // 上一轮回答 → 下一条用户消息：本轮从 24 收到 16。
    expect(_gap(tester, 'a2', 'u3'), closeTo(16, 0.5), reason: '跨轮（回答 → 用户）');
    // 用户消息 → 同一轮的思考：保持 8。
    expect(_gap(tester, 'u3', 'd4'), closeTo(8, 0.5), reason: '同轮（用户 → 思考）');
    // 思考 → 工具调用：两条过程行之间不加间距。
    expect(_gap(tester, 'd4', 'tcall-read'), closeTo(0, 0.5), reason: '连续过程行');
    // 工具结果 → 助手正文：保持 8。
    expect(_gap(tester, 'tcall-read', 'a5'), closeTo(8, 0.5), reason: '工具 → 正文');
    // 本轮回答 → 下一条用户消息：同样是 16。
    expect(_gap(tester, 'a5', 'u6'), closeTo(16, 0.5), reason: '跨轮（回答 → 用户）');
  });

  testWidgets('同轮连续用户消息仍是 8dp', (tester) async {
    await _open(
      tester,
      _state([
        user(1, '第一条'),
        user(2, '紧接着的第二条'),
        assistant(3, '回答。'),
      ]),
    );
    expect(_gap(tester, 'u1', 'u2'), closeTo(8, 0.5));
  });

  testWidgets('错误提示到下一条用户消息：只保留跨轮 16dp', (tester) async {
    await _open(
      tester,
      _state([
        user(1, '跑一下测试'),
        NoticeChatItem(seq: 2, kind: 'error', text: '命令失败：exit code 1'),
        user(3, '那先看日志'),
      ]),
    );
    expect(find.byKey(const ValueKey('n2')), findsOneWidget);
    expect(_gap(tester, 'n2', 'u3'), closeTo(16, 0.5));
  });

  testWidgets('消息流式增长时既有行不跳动', (tester) async {
    final harness = await _open(
      tester,
      _state([
        user(1, '第一轮'),
        assistant(2, '已经完成的回答。'),
        user(3, '第二轮'),
      ]),
    );
    final before = tester.getRect(find.byKey(const ValueKey('a2')));
    // 新一轮开始流式输出：只在下方向上长，历史行位置不变。
    harness.controllers['s1']!.emit(ChatState(
      items: [
        user(1, '第一轮'),
        assistant(2, '已经完成的回答。'),
        user(3, '第二轮'),
      ],
      running: true,
      loading: false,
      title: 'spacing',
    ));
    await pumpFrames(tester, 20);
    final after = tester.getRect(find.byKey(const ValueKey('a2')));
    expect(after.top, closeTo(before.top, 0.5));
  });
}
