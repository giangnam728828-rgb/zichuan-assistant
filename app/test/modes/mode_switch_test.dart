import 'package:dsh_app/state/app_mode_state.dart';
import 'package:dsh_app/ui/companion/companion_page.dart';
import 'package:dsh_app/ui/modes/mode_switch.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

Widget _app(Widget home) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: withTestFonts(buildLightTheme()),
  locale: const Locale('zh', 'CN'),
  supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: home,
);

void main() {
  testWidgets('历史启动偏好 tavern 已下线：安全回落到工作，不崩溃', (tester) async {
    // 枚举里已无 tavern；历史 SharedPreferences 里的字符串必须回落 work。
    SharedPreferences.setMockInitialValues({AppModeController.key: 'tavern'});
    await tester.pumpWidget(const ProviderScope(child: _AppWithModeLaunch(child: Text('工作首页'))));
    await tester.pumpAndSettle();
    expect(find.text('工作首页'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppModeController.key), 'tavern'); // 回落只在内存，不改写旧值
  });

  testWidgets('启动偏好 companion 照旧进入伙伴小屋', (tester) async {
    SharedPreferences.setMockInitialValues({AppModeController.key: 'companion'});
    await tester.pumpWidget(const ProviderScope(child: _AppWithModeLaunch(child: Text('工作首页'))));
    await tester.pumpAndSettle();
    expect(find.byType(CompanionPage), findsOneWidget);
  });

  testWidgets('work 启动偏好显示首页且不打开任何页面', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const ProviderScope(child: _AppWithModeLaunch(child: Text('工作首页'))));
    await tester.pumpAndSettle();
    expect(find.text('工作首页'), findsOneWidget);
  });

  testWidgets('模式面板只列工作与伙伴；启动偏好正常持久化', (tester) async {
    SharedPreferences.setMockInitialValues({});
    AppMode? opened;
    await tester.pumpWidget(
      ProviderScope(
        child: _app(
          Scaffold(
            body: ModeSheet(current: AppMode.work, onOpen: (mode) => opened = mode),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('mode-row-work')), findsOneWidget);
    expect(find.byKey(const ValueKey('mode-row-companion')), findsOneWidget);
    expect(find.byKey(const ValueKey('mode-row-tavern')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('mode-row-companion')));
    await tester.pumpAndSettle();
    expect(opened, AppMode.companion);

    final container = ProviderScope.containerOf(tester.element(find.byType(ModeSheet)));
    await container.read(appModeProvider.notifier).setStartup(AppMode.companion);
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppModeController.key), 'companion');
  });
}

/// ModeLaunch 需要拿它自己的 MaterialApp 上的 context 推页，单独包一层。
class _AppWithModeLaunch extends StatelessWidget {
  const _AppWithModeLaunch({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => _app(ModeLaunch(child: child));
}
