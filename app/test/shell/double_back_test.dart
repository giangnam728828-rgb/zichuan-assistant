// V5.0.4 · P0 · 6：手机端「再按一次返回退出」。
//
// - 第一次返回只提示，不退出、不动会话、不清草稿；
// - 2 秒内第二次退出；
// - 超过 2 秒重新计数（用可注入时钟单测，widget 里的 pump 不会推进
//   DateTime.now()）；
// - 任务在跑时保留退出确认；
// - 切后台后必须重新完整双击。

import 'package:dsh_app/state/conversation_mode_state.dart';
import 'package:dsh_app/state/drawer_view_state.dart' show drawerScopeProvider, DrawerScope;
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/shell/bottom_nav.dart';
import 'package:dsh_app/ui/shell/double_back.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/shell/root_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show loadTestFonts, mockClipboard, pumpFrames, testApp;
import 'adaptive/support.dart';

ProviderContainer _c(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(HomeShell)));

/// 拦截 SystemNavigator.pop：这是「真的退出应用」的唯一出口。
List<MethodCall> _captureExit(WidgetTester tester) {
  final calls = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    calls.add(call);
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return calls;
}

int _exits(List<MethodCall> calls) => calls.where((c) => c.method == 'SystemNavigator.pop').length;

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    freezeClocks();
  });
  tearDown(thawClocks);

  group('判定器', () {
    test('2 秒内第二次才算连按', () {
      var now = DateTime(2026, 11, 30, 12);
      final guard = DoubleBackGuard(clock: () => now);

      expect(guard.press(), isFalse);
      expect(guard.armed, isTrue);
      now = now.add(const Duration(milliseconds: 900));
      expect(guard.press(), isTrue, reason: '2 秒内的第二次');
      expect(guard.armed, isFalse, reason: '退出后状态要清掉');
    });

    test('超过 2 秒重新计数', () {
      var now = DateTime(2026, 11, 30, 12);
      final guard = DoubleBackGuard(clock: () => now);

      expect(guard.press(), isFalse);
      now = now.add(const Duration(milliseconds: 2100));
      expect(guard.press(), isFalse, reason: '超时后这一下只是新的第一次');
      now = now.add(const Duration(milliseconds: 300));
      expect(guard.press(), isTrue);
    });

    test('reset 之后要重新双击', () {
      var now = DateTime(2026, 11, 30, 12);
      final guard = DoubleBackGuard(clock: () => now);
      guard.press();
      guard.reset();
      now = now.add(const Duration(milliseconds: 200));
      expect(guard.press(), isFalse);
    });
  });

  testWidgets('对话页第一次返回不退出，只提示；第二次退出', (tester) async {
    useWindow(tester, const Size(390, 844));
    mockClipboard(tester);
    final calls = _captureExit(tester);
    await tester.pumpWidget(homeApp(session: 's2'));
    await pumpFrames(tester, 8);

    await _back(tester);
    expect(find.byType(HomeShell), findsOneWidget);
    expect(_exits(calls), 0, reason: '第一次返回不能退出');
    expect(find.text('再按一次返回退出'), findsOneWidget);
    expect(_c(tester).read(rootTabProvider), RootTab.chat);

    await _back(tester);
    expect(_exits(calls), 1, reason: '2 秒内第二次才退出');
  });

  testWidgets('议会模式同样需要两次返回', (tester) async {
    useWindow(tester, const Size(390, 844));
    mockClipboard(tester);
    final calls = _captureExit(tester);
    await tester.pumpWidget(homeApp(session: 's2'));
    await pumpFrames(tester, 8);
    _c(tester).read(conversationModeProvider.notifier).setMode(ConversationMode.council);
    await pumpFrames(tester, 8);

    await _back(tester);
    expect(_exits(calls), 0);
    expect(find.text('再按一次返回退出'), findsOneWidget);
    await _back(tester);
    expect(_exits(calls), 1);
  });

  testWidgets('团队模式同样需要两次返回', (tester) async {
    useWindow(tester, const Size(390, 844));
    mockClipboard(tester);
    final calls = _captureExit(tester);
    await tester.pumpWidget(homeApp(session: 's2'));
    await pumpFrames(tester, 8);
    _c(tester).read(conversationModeProvider.notifier).setMode(ConversationMode.team);
    await pumpFrames(tester, 8);

    await _back(tester);
    expect(_exits(calls), 0);
    await _back(tester);
    expect(_exits(calls), 1);
  });

  testWidgets('任务页第一次返回回对话，不退出；回到对话后再双击才退', (tester) async {
    useWindow(tester, const Size(390, 844));
    mockClipboard(tester);
    final calls = _captureExit(tester);
    await tester.pumpWidget(homeApp(session: 's2'));
    await pumpFrames(tester, 8);

    _c(tester).read(rootTabProvider.notifier).select(RootTab.tasks);
    await pumpFrames(tester, 8);
    expect(_c(tester).read(rootTabProvider), RootTab.tasks);

    await _back(tester);
    expect(_c(tester).read(rootTabProvider), RootTab.chat, reason: '非对话标签先回对话');
    expect(_exits(calls), 0);
    expect(find.text('再按一次返回退出'), findsNothing, reason: '回对话这一步不算第一次返回');

    await _back(tester);
    expect(_exits(calls), 0, reason: '回到对话后的第一下仍只提示');
    await _back(tester);
    expect(_exits(calls), 1);
  });

  testWidgets('抽屉打开时第一次返回只关抽屉', (tester) async {
    useWindow(tester, const Size(390, 844));
    mockClipboard(tester);
    final calls = _captureExit(tester);
    await tester.pumpWidget(homeApp(session: 's2'));
    await pumpFrames(tester, 8);
    await openDrawerBySwipe(tester);
    expect(find.byType(BottomNav), findsOneWidget);

    await _back(tester);
    expect(_exits(calls), 0, reason: '第一次只关抽屉');
    // 抽屉关掉后底部导航仍在，应用也还在。
    expect(find.byType(HomeShell), findsOneWidget);
  });

  testWidgets('任务在跑时双击返回弹确认，不直接退出', (tester) async {
    useWindow(tester, const Size(390, 844));
    mockClipboard(tester);
    final calls = _captureExit(tester);
    // 直接给外壳一份「当前会话正在跑」的列表：运行保护读的是它。
    await tester.pumpWidget(
      testApp(
        HomeShell(chatBuilder: (openDrawer) => ChatScreen(onOpenDrawer: openDrawer, backdrop: false)),
        overrides: [
          ...homeOverrides(session: 's1'),
          drawerScopeProvider.overrideWithValue(
            DrawerScope(sessions: sampleSessions(), bots: const [], scoped: false),
          ),
        ],
      ),
    );
    await pumpFrames(tester, 8);

    // 有任务在跑：返回不退出、也不弹「再按一次」，直接给现有的确认框。
    await _back(tester);
    await pumpFrames(tester, 4);
    expect(_exits(calls), 0, reason: '有任务在跑时必须先确认');
    expect(find.text('仍然退出'), findsOneWidget, reason: '保留现有的运行中确认框');
    expect(find.text('再按一次返回退出'), findsNothing);

    // 用户明确选择仍然退出：这时才真的退出。
    await tester.tap(find.text('仍然退出'));
    await tester.pump();
    expect(_exits(calls), 1);
  });

  testWidgets('从后台回来要重新完整双击', (tester) async {
    useWindow(tester, const Size(390, 844));
    mockClipboard(tester);
    final calls = _captureExit(tester);
    await tester.pumpWidget(homeApp(session: 's2'));
    await pumpFrames(tester, 8);

    await _back(tester);
    expect(_exits(calls), 0);

    // 切后台再回来：上一次「已按一次」作废。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpFrames(tester, 4);

    await _back(tester);
    expect(_exits(calls), 0, reason: '恢复后的第一下只是新的第一次');
    await _back(tester);
    expect(_exits(calls), 1);
  });
}
