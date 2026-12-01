// V5.0.5 · P1 · 10：非对话页的底部导航也只保留一个圆角矩形模块。
//
// V5.0.4 曾经把任务 / 工具 / 设置页的导航传成 `bare: true`：那个参数的语义
// 是「不画玻璃底板」，结果把导航自己的圆角矩形表面也一起删掉了，只剩四个
// 漂浮图标。这一轮恢复非对话页导航的玻璃表面，同时保证：
// - 模块仍然只有一个（没有在导航外面再垫一层色板/卡片）；
// - 高度、触控区、四个标签、选中指示器都还在；
// - 对话页完全不变（本轮冻结）。

import 'package:dsh_app/ui/shell/bottom_nav.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/shell/root_tab.dart';
import 'package:dsh_app/ui/shell/shell_insets.dart';
import 'package:dsh_app/ui/theme/glass.dart';
import 'package:dsh_app/ui/theme/surfaces.dart' show GlassTier;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show loadTestFonts, mockClipboard, pumpFrames;
import 'adaptive/support.dart';

ProviderContainer _c(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(HomeShell)));

Finder _surfaces() => find.descendant(of: find.byType(BottomNav), matching: find.byType(GlassSurface));

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    freezeClocks();
  });
  tearDown(thawClocks);

  for (final tab in RootTab.values) {
    testWidgets('${tab.name} 页：底部只有一个圆角矩形导航模块', (tester) async {
      useWindow(tester, const Size(390, 844));
      mockClipboard(tester);
      await tester.pumpWidget(homeApp());
      await pumpFrames(tester, 8);

      _c(tester).read(rootTabProvider.notifier).select(tab);
      await pumpFrames(tester, 8);
      expect(_c(tester).read(rootTabProvider), tab);

      // 只有一个表面：非对话页不能只剩图标，也不能在外面再套第二张大卡片。
      expect(_surfaces(), findsOneWidget, reason: '导航模块本身必须存在，且只能有一个');
      final surface = tester.widget<GlassSurface>(_surfaces());
      expect(surface.bare, isFalse, reason: '${tab.name} 页的导航需要自己的玻璃表面');
      expect(surface.tier, GlassTier.chrome);

      final glass = tester.getSize(_surfaces());
      expect(glass.height, ShellMetrics.navHeight);
      final target = tester.getSize(find.descendant(of: find.byType(BottomNav), matching: find.byType(InkWell)).first);
      expect(target.height, greaterThanOrEqualTo(ShellMetrics.minTapTarget));

      // 四个标签文字都在（图标 + 文字这一条完整保留）。
      for (final label in ['对话', '任务', '工具', '设置']) {
        expect(find.descendant(of: find.byType(BottomNav), matching: find.text(label)), findsOneWidget);
      }
    });
  }

  testWidgets('对话页：导航材质与高度保持原样（本轮冻结）', (tester) async {
    useWindow(tester, const Size(390, 844));
    mockClipboard(tester);
    await tester.pumpWidget(homeApp());
    await pumpFrames(tester, 8);

    expect(_c(tester).read(rootTabProvider), RootTab.chat);
    final surface = tester.widget<GlassSurface>(_surfaces());
    expect(surface.bare, isFalse);
    expect(surface.tier, GlassTier.chrome);
    expect(tester.getSize(_surfaces()).height, ShellMetrics.navHeight);
  });
}
