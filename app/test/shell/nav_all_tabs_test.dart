// V5.0.4 · P0 · 3：任务 / 工具 / 设置也能用同一套手势收起底部导航。
//
// 以前外壳按标签白名单过滤，只让对话和历史参与，这三个页面的滚动通知被
// 主动丢掉了。这里逐页验证：向下拖动收起、反向拖动展开，阈值与对话页
// 完全一致（24dp / 12dp，120ms 延迟）。

import 'dart:async';

import 'package:dsh_app/collab/collab_task_context.dart';
import 'package:dsh_app/ui/features/all_features_page.dart';
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:dsh_app/ui/shell/bottom_nav.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/shell/root_tab.dart';
import 'package:dsh_app/ui/tasks/task_center_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show loadTestFonts, mockClipboard, pumpFrames;
import 'adaptive/support.dart';

ProviderContainer _c(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(HomeShell)));

double _navOpacity(WidgetTester tester) => tester
    .widget<Opacity>(find.descendant(of: find.byType(BottomNav), matching: find.byType(Opacity)).first)
    .opacity;

Future<void> _tapTab(WidgetTester tester, RootTab tab) async {
  final label = find.descendant(of: find.byType(BottomNav), matching: find.text(_label(tab)));
  await tester.tap(label);
  await pumpFrames(tester, 8);
}

String _label(RootTab tab) => switch (tab) {
  RootTab.chat => '对话',
  RootTab.tasks => '任务',
  RootTab.tools => '工具',
  RootTab.settings => '设置',
  RootTab.history => '历史',
};

Finder _pageScroll(Type page) =>
    find.descendant(of: find.byType(page), matching: find.byType(Scrollable)).first;

/// 塞一批任务：任务页在测试里默认是空状态，没有可滚的内容。
void _seedTasks(WidgetTester tester) {
  final notifier = _c(tester).read(collabTaskProvider.notifier);
  final now = DateTime(2026, 11, 30, 12);
  for (var i = 0; i < 24; i++) {
    // 落盘走不到也没关系：state 先同步更新，界面立刻有内容。
    unawaited(
      notifier
          .upsert(
            CollabTaskContext(
              id: 'task-$i',
              conversationId: 'conv-$i',
              kind: i.isEven ? 'council' : 'team',
              goal: '第 $i 个交付任务：把这版方案改到能上线',
              currentStep: '成员作答 2/3',
              createdAt: now,
              updatedAt: now.add(Duration(minutes: i)),
            ),
          )
          .catchError((Object _) => throw StateError('ignore')),
    );
  }
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    freezeClocks();
  });
  tearDown(thawClocks);

  testWidgets('任务页：向下拖动收起，反向拖动展开', (tester) async {
    useWindow(tester, const Size(390, 600));
    mockClipboard(tester);
    await tester.pumpWidget(homeApp());
    await pumpFrames(tester, 8);
    _seedTasks(tester);
    await pumpFrames(tester, 4);

    await _tapTab(tester, RootTab.tasks);
    expect(find.byType(TaskCenterPage), findsOneWidget);
    expect(_navOpacity(tester), greaterThan(0.8));

    await tester.drag(_pageScroll(TaskCenterPage), const Offset(0, -160));
    await pumpFrames(tester, 10);
    expect(_navOpacity(tester), lessThan(0.3), reason: '任务页往下读，导航同样让位');

    await tester.drag(_pageScroll(TaskCenterPage), const Offset(0, 80));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 220));
    await pumpFrames(tester, 8);
    expect(_navOpacity(tester), greaterThan(0.8), reason: '往回翻，导航按同一套延迟回来');
  });

  testWidgets('工具页：向下拖动收起', (tester) async {
    useWindow(tester, const Size(390, 560));
    mockClipboard(tester);
    await tester.pumpWidget(homeApp());
    await pumpFrames(tester, 8);

    await _tapTab(tester, RootTab.tools);
    expect(find.byType(AllFeaturesPage), findsOneWidget);

    await tester.drag(_pageScroll(AllFeaturesPage), const Offset(0, -160));
    await pumpFrames(tester, 10);
    expect(_navOpacity(tester), lessThan(0.3), reason: '工具页也要能收起导航');
  });

  testWidgets('设置页：向下拖动收起', (tester) async {
    useWindow(tester, const Size(390, 560));
    mockClipboard(tester);
    await tester.pumpWidget(homeApp());
    await pumpFrames(tester, 8);

    await _tapTab(tester, RootTab.settings);
    expect(find.byType(SettingsScreen), findsOneWidget);

    await tester.drag(_pageScroll(SettingsScreen), const Offset(0, -160));
    await pumpFrames(tester, 10);
    expect(_navOpacity(tester), lessThan(0.3), reason: '设置页也要能收起导航');
  });

  testWidgets('换标签回到展开位：不继承上一页的收起状态', (tester) async {
    useWindow(tester, const Size(390, 600));
    mockClipboard(tester);
    await tester.pumpWidget(homeApp());
    await pumpFrames(tester, 8);
    _seedTasks(tester);
    await pumpFrames(tester, 4);

    await _tapTab(tester, RootTab.tasks);
    await tester.drag(_pageScroll(TaskCenterPage), const Offset(0, -160));
    await pumpFrames(tester, 10);
    expect(_navOpacity(tester), lessThan(0.3));

    // 收起状态下导航本来就点不着（Ignoring pointer 是设计的一部分）：
    // 这里直接用标签状态切回去，只看「换页后是否恢复展开」。
    _c(tester).read(rootTabProvider.notifier).select(RootTab.chat);
    await pumpFrames(tester, 8);
    expect(_navOpacity(tester), greaterThan(0.8), reason: '换页后导航恢复展开');
  });
}
