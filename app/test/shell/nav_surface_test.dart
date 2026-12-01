// V5.0.4 · P1 · 4：非对话页的底部导航只留图标与文字，不再垫一整块玻璃。
//
// 对话页完全保留原来的 chrome 玻璃（填充、描边、投影）。其余三个根标签
// 用同一颗 BottomNav 的 bare 样式：没有底板，但高度、触控区、角标、
// 选中指示器都还在。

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

GlassSurface _surface(WidgetTester tester) => tester.widget<GlassSurface>(
  find.descendant(of: find.byType(BottomNav), matching: find.byType(GlassSurface)).first,
);

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    freezeClocks();
  });
  tearDown(thawClocks);

  testWidgets('对话页：导航保留原有玻璃底板', (tester) async {
    useWindow(tester, const Size(390, 844));
    mockClipboard(tester);
    await tester.pumpWidget(homeApp());
    await pumpFrames(tester, 8);

    expect(_c(tester).read(rootTabProvider), RootTab.chat);
    expect(_surface(tester).bare, isFalse, reason: '对话页的导航材质本轮冻结，保持原样');
    expect(_surface(tester).tier, GlassTier.chrome);
  });

  for (final tab in [RootTab.tasks, RootTab.tools, RootTab.settings]) {
    testWidgets('${tab.name} 页：导航只有图标和文字，没有底板', (tester) async {
      useWindow(tester, const Size(390, 844));
      mockClipboard(tester);
      await tester.pumpWidget(homeApp());
      await pumpFrames(tester, 8);

      _c(tester).read(rootTabProvider.notifier).select(tab);
      await pumpFrames(tester, 8);
      expect(_c(tester).read(rootTabProvider), tab);

      expect(_surface(tester).bare, isTrue, reason: '非对话页不要整块玻璃底色');

      // 高度与触控区不变：玻璃本体仍是 56dp，单个标签至少 48dp。
      final glass = tester.getSize(
        find.descendant(of: find.byType(BottomNav), matching: find.byType(GlassSurface)).first,
      );
      expect(glass.height, ShellMetrics.navHeight);
      final target = tester.getSize(
        find.descendant(of: find.byType(BottomNav), matching: find.byType(InkWell)).first,
      );
      expect(target.height, greaterThanOrEqualTo(ShellMetrics.minTapTarget));

      // 四个标签文字都在（图标 + 文字这一条完整保留）。
      for (final label in ['对话', '任务', '工具', '设置']) {
        expect(find.descendant(of: find.byType(BottomNav), matching: find.text(label)), findsOneWidget);
      }
    });
  }
}
