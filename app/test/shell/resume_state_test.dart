// V5.0.4 · P0 · 7：从其他 APP 切回来，页面不跳、滚动位置不变。
//
// 复现路径：进后台时系统会改键盘 inset / 安全区，回前台时这些值再抖回来。
// 如果导航把这类抖动当成「键盘收起」，_reveal 会播一次 240ms 的展开动画，
// 页面底部空间跟着变，正在读的消息被推走。
//
// 这里验证：后台期间的 inset 变化不参与判定；回前台只对账最终位置；
// 阅读位置（中间 / 贴底）保持；键盘仍然开着时导航保持收起。

import 'package:dsh_app/state/conversation_mode_state.dart' show ConversationMode, conversationModeProvider;
import 'package:dsh_app/ui/chat/chat_list.dart';
import 'package:dsh_app/ui/shell/bottom_nav.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show loadTestFonts, mockClipboard, pumpFrames;
import 'adaptive/support.dart';

double _navOpacity(WidgetTester tester) => tester
    .widget<Opacity>(find.descendant(of: find.byType(BottomNav), matching: find.byType(Opacity)).first)
    .opacity;

ScrollPosition _chatScroll(WidgetTester tester) => tester
    .state<ScrollableState>(find.descendant(of: find.byType(ChatList), matching: find.byType(Scrollable)).first)
    .position;

Future<void> _background(WidgetTester tester) async {
  for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
  }
}

Future<void> _foreground(WidgetTester tester) async {
  for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
  }
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    freezeClocks();
  });
  tearDown(thawClocks);

  testWidgets('停在中间阅读：切出去再回来，位置不变', (tester) async {
    useWindow(tester, const Size(390, 600));
    mockClipboard(tester);
    await tester.pumpWidget(homeApp(session: 's1'));
    await pumpFrames(tester, 8);

    // 往上翻到历史里（离开底部）。
    await tester.drag(find.byType(ChatList), const Offset(0, 200));
    await pumpFrames(tester, 12);
    final before = _chatScroll(tester).pixels;
    expect(before, lessThan(_chatScroll(tester).maxScrollExtent - 24), reason: '确实离开了底部');

    await _background(tester);
    // 后台期间系统把 inset 抖成 0（或又恢复）都无所谓：判定被冻结。
    await _foreground(tester);
    await tester.pump(const Duration(milliseconds: 260)); // 等 180ms 对账
    await pumpFrames(tester, 6);

    expect(_chatScroll(tester).pixels, closeTo(before, 0.51), reason: '阅读位置不能被抢走');
  });

  testWidgets('贴底阅读：切回来仍然贴着最新消息', (tester) async {
    useWindow(tester, const Size(390, 600));
    mockClipboard(tester);
    await tester.pumpWidget(homeApp(session: 's1'));
    await pumpFrames(tester, 8);

    expect(_chatScroll(tester).pixels, closeTo(_chatScroll(tester).maxScrollExtent, 0.51));

    await _background(tester);
    await _foreground(tester);
    await tester.pump(const Duration(milliseconds: 260));
    await pumpFrames(tester, 6);

    expect(
      _chatScroll(tester).pixels,
      closeTo(_chatScroll(tester).maxScrollExtent, 0.51),
      reason: '贴底用户继续跟随最新内容',
    );
  });

  testWidgets('键盘开着切出去、回来时键盘还开着：导航保持收起，位置不跳', (tester) async {
    useWindow(tester, const Size(390, 844));
    mockClipboard(tester);
    await tester.pumpWidget(homeApp(session: 's1'));
    await pumpFrames(tester, 8);

    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 2);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump(const Duration(milliseconds: 320));
    expect(_navOpacity(tester), lessThan(0.2), reason: '键盘弹起时导航让位');
    final before = _chatScroll(tester).pixels;

    await _background(tester);
    await _foreground(tester);
    await tester.pump(const Duration(milliseconds: 260));
    await pumpFrames(tester, 6);

    expect(_navOpacity(tester), lessThan(0.2), reason: '键盘还在：导航不应该弹回来');
    expect(_chatScroll(tester).pixels, closeTo(before, 0.51));
  });

  testWidgets('键盘开着切出去、回来时已收起：导航直接落位，不播展开动画', (tester) async {
    useWindow(tester, const Size(390, 844));
    mockClipboard(tester);
    await tester.pumpWidget(homeApp(session: 's1'));
    await pumpFrames(tester, 8);

    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 2);
    await tester.pump(const Duration(milliseconds: 320));
    expect(_navOpacity(tester), lessThan(0.2));

    await _background(tester);
    // 后台里键盘被系统收掉（inset 归零）。
    tester.view.resetViewInsets();
    await tester.pump();
    await _foreground(tester);
    await tester.pump(const Duration(milliseconds: 260)); // 180ms 对账 + 一帧
    await pumpFrames(tester, 2);

    // 对账是直接落位：如果还在播 240ms 的展开动画，这一刻只会到一半。
    expect(_navOpacity(tester), greaterThan(0.8), reason: '回来只同步最终位置，不重播动画');
  });

  testWidgets('议会模式下切出去再回来：页面不重建、不抛 Ref 错误、位置不变', (tester) async {
    useWindow(tester, const Size(390, 700));
    mockClipboard(tester);
    await tester.pumpWidget(homeApp(session: 's1'));
    await pumpFrames(tester, 8);
    _c(tester).read(conversationModeProvider.notifier).setMode(ConversationMode.council);
    await pumpFrames(tester, 10);
    expect(tester.takeException(), isNull);

    await _background(tester);
    await _foreground(tester);
    await tester.pump(const Duration(milliseconds: 260));
    await pumpFrames(tester, 6);

    expect(tester.takeException(), isNull, reason: '共享编排器的回调不能再碰已销毁页面的 ref');
    expect(_c(tester).read(conversationModeProvider).mode, ConversationMode.council, reason: '回来还在议会');
    expect(_navOpacity(tester), greaterThan(0.8));
  });
}

ProviderContainer _c(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(HomeShell)));
