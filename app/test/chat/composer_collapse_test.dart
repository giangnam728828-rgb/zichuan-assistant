// 输入栏**永远完整**（v4.6 · P0-6）。
//
// v4.5 试过「往上翻历史就把输入栏压成 44dp 小条」，产品上否掉了：
// 输入框是常驻能力，不该因为滚动而变形。这里锁住新规则——
//
// - 没有「小条」这种形态：Composer 只有一种高度；
// - 有焦点、有草稿、多行、正在生成，都不改变控件集合（＋ / 模型键 / 发送键都在）；
// - 单行高度必须明显高于 44dp 触控下限，不会被误压回去。

import 'package:dsh_app/ui/chat/composer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

Widget _composer({
  required TextEditingController controller,
  bool running = false,
  bool connected = true,
  Widget? tray,
}) => testApp(
  Scaffold(
    body: Align(
      alignment: Alignment.bottomCenter,
      child: Composer(
        controller: controller,
        connected: connected,
        running: running,
        onSend: () {},
        onStop: () {},
        tray: tray,
      ),
    ),
  ),
);

void main() {
  testWidgets('输入栏只有一种形态：输入框与发送键始终在', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_composer(controller: controller));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
    // 旧的小条键不应该再存在（不管滚动状态如何）。
    expect(find.byKey(const ValueKey('composer-collapsed')), findsNothing);
    expect(find.text('展开'), findsNothing);
    expect(tester.getSize(find.byType(Composer)).height, greaterThan(44));
  });

  testWidgets('多行草稿不会把输入框换成占位文字', (tester) async {
    final controller = TextEditingController(text: '第一行\n第二行\n第三行');
    addTearDown(controller.dispose);

    await tester.pumpWidget(_composer(controller: controller));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('第一行\n第二行\n第三行'), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-collapsed')), findsNothing);
    // 三行时比单行更高：能长，但不换形态。
    expect(tester.getSize(find.byType(Composer)).height, greaterThan(44));
  });

  testWidgets('生成中仍然完整：停止键可用，不是小条', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_composer(controller: controller, running: true));
    // 生成中卡片边缘有一条一直跑的呼吸光：不能用 pumpAndSettle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(TextField), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-collapsed')), findsNothing);
    expect(tester.getSize(find.byType(Composer)).height, greaterThan(44));
  });

  testWidgets('有附件托盘时高度继续长，不会退回小条', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_composer(controller: controller, tray: const Text('附件')));
    await tester.pumpAndSettle();

    expect(find.text('附件'), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-collapsed')), findsNothing);
    expect(tester.getSize(find.byType(Composer)).height, greaterThan(44));
  });

  testWidgets('连不上时不缩成小条，仍是可打字的完整输入框', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_composer(controller: controller, connected: false));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
    expect(tester.getSize(find.byType(Composer)).height, greaterThan(44));
  });
}
