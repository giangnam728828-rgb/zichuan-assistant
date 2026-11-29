// 输入栏小条（v4.5 · 遗留项）：44dp、整条可点、不建控制行。
//
// 这一条以前没做，是因为再压就低于 44dp 的触控下限。现在的做法是**只保留
// 一行占位文字**：高度正好 44，点任意位置展开并聚焦，草稿与焦点都由控制器
// 持有，不随高度变化丢失。

import 'package:dsh_app/ui/chat/composer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

Widget _composer({
  required TextEditingController controller,
  bool collapsed = false,
  VoidCallback? onExpand,
}) => testApp(
  Scaffold(
    body: Align(
      alignment: Alignment.bottomCenter,
      child: Composer(
        controller: controller,
        connected: true,
        running: false,
        onSend: () {},
        onStop: () {},
        collapsed: collapsed,
        onExpand: onExpand,
      ),
    ),
  ),
);

void main() {
  testWidgets('收起时正好 44dp，只留一行占位与「展开」', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_composer(controller: controller, collapsed: true));
    await tester.pumpAndSettle();

    final size = tester.getSize(find.byType(Composer));
    expect(size.height, Composer.collapsedHeight, reason: '44dp 是触控下限，也是小条的高度');
    expect(size.height, greaterThanOrEqualTo(44));
    expect(find.byKey(const ValueKey('composer-collapsed')), findsOneWidget);
    expect(find.text('展开'), findsOneWidget);
    // 控制行整行不建：没有 ＋、没有模式胶囊、没有模型键。
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('点小条任意位置都展开', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    var expanded = 0;

    await tester.pumpWidget(_composer(controller: controller, collapsed: true, onExpand: () => expanded++));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('composer-collapsed')));
    await tester.pump();
    expect(expanded, 1);

    // 靠近右边缘也算命中：整条是热区，不是只有文字可点。
    final rect = tester.getRect(find.byKey(const ValueKey('composer-collapsed')));
    await tester.tapAt(Offset(rect.right - 6, rect.center.dy));
    await tester.pump();
    expect(expanded, 2);
  });

  testWidgets('展开态没有小条，输入框在', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_composer(controller: controller));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('composer-collapsed')), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.getSize(find.byType(Composer)).height, greaterThan(Composer.collapsedHeight));
  });

  testWidgets('有托盘时不收成小条（托盘需要完整卡片）', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Composer(
              controller: controller,
              connected: true,
              running: false,
              onSend: () {},
              onStop: () {},
              collapsed: true,
              tray: const Text('附件'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('composer-collapsed')), findsNothing);
    expect(tester.getSize(find.byType(Composer)).height, greaterThan(Composer.collapsedHeight));
  });
}
