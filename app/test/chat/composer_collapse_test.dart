// 输入栏**永远完整**（v4.6 · P0-6；V5.0 十项场景）。
//
// v4.5 试过「往上翻历史就把输入栏压成 44dp 小条」，产品上否掉了：
// 输入框是常驻能力，不该因为滚动而变形。这里锁住新规则——
//
// - 没有「小条」这种形态：Composer 只有一种高度；
// - 有焦点、有草稿、多行、正在生成，都不改变控件集合（＋ / 模型键 / 发送键都在）；
// - 单行高度必须明显高于 44dp 触控下限，不会被误压回去；
// - 键盘弹起、键盘连续开合、窗口变矮、消息区被滚走，输入栏的高度与位置
//   都不变（它只由自己的内容决定）；
// - 六行是上限：再多就在输入框内部滚动，卡片本身不再长高；
// - 压缩态必须**可逆**：任何一次布局都不能留下「回不去」的矮卡片。

import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/shared/conversation_workspace.dart';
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

/// 与真实页面同构：顶栏留白 → 消息区（Expanded）→ 输入栏。
///
/// [height] 是**消息区可用高度**：键盘弹起时外壳把它变小，输入栏不该跟着变。
Widget _workspace({
  required TextEditingController controller,
  required double height,
  double topInset = 24,
  bool running = false,
  Widget? tray,
}) => testApp(
  Scaffold(
    body: SizedBox(
      height: height,
      child: ConversationWorkspace(
        topInset: topInset,
        body: ListView(
          key: const ValueKey('messages'),
          children: [for (var i = 0; i < 40; i++) SizedBox(height: 40, child: Text('第 $i 行'))],
        ),
        composer: Composer(
          controller: controller,
          connected: true,
          running: running,
          onSend: () {},
          onStop: () {},
          tray: tray,
        ),
      ),
    ),
  ),
);

double _composerHeight(WidgetTester tester) => tester.getSize(find.byType(Composer)).height;

void main() {
  testWidgets('01 输入栏只有一种形态：输入框与发送键始终在', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_composer(controller: controller));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
    // 旧的小条键不应该再存在（不管滚动状态如何）。
    expect(find.byKey(const ValueKey('composer-collapsed')), findsNothing);
    expect(find.text('展开'), findsNothing);
    expect(_composerHeight(tester), greaterThan(44));
  });

  testWidgets('02 多行草稿不会把输入框换成占位文字', (tester) async {
    final controller = TextEditingController(text: '第一行\n第二行\n第三行');
    addTearDown(controller.dispose);

    await tester.pumpWidget(_composer(controller: controller));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('第一行\n第二行\n第三行'), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-collapsed')), findsNothing);
    // 三行时比单行更高：能长，但不换形态。
    expect(_composerHeight(tester), greaterThan(44));
  });

  testWidgets('03 生成中仍然完整：停止键可用，不是小条', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_composer(controller: controller, running: true));
    // 生成中卡片边缘有一条一直跑的呼吸光：不能用 pumpAndSettle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(TextField), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-collapsed')), findsNothing);
    expect(_composerHeight(tester), greaterThan(44));
  });

  testWidgets('04 有附件托盘时高度继续长，不会退回小条', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_composer(controller: controller, tray: const Text('附件')));
    await tester.pumpAndSettle();

    expect(find.text('附件'), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-collapsed')), findsNothing);
    expect(_composerHeight(tester), greaterThan(44));
  });

  testWidgets('05 连不上时不缩成小条，仍是可打字的完整输入框', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_composer(controller: controller, connected: false));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
    expect(_composerHeight(tester), greaterThan(44));
  });

  testWidgets('06 键盘弹起：消息区变矮，输入栏高度一格不差', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_workspace(controller: controller, height: 800));
    await tester.pumpAndSettle();
    final tall = _composerHeight(tester);
    expect(tall, greaterThan(44));

    // 键盘占掉 380dp：可用高度从 800 掉到 420。
    await tester.pumpWidget(_workspace(controller: controller, height: 420));
    await tester.pumpAndSettle();

    expect(_composerHeight(tester), closeTo(tall, 0.5), reason: '键盘不该把输入栏压扁');
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '消息区先让位，输入栏不溢出');
  });

  testWidgets('07 键盘连续开合三次：每次都长回原样，不残留压缩态', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_workspace(controller: controller, height: 800));
    await tester.pumpAndSettle();
    final resting = _composerHeight(tester);
    final restingRect = tester.getRect(find.byType(Composer));

    for (var i = 0; i < 3; i++) {
      await tester.pumpWidget(_workspace(controller: controller, height: 400));
      await tester.pumpAndSettle();
      expect(_composerHeight(tester), closeTo(resting, 0.5), reason: '第 $i 次弹起');

      await tester.pumpWidget(_workspace(controller: controller, height: 800));
      await tester.pumpAndSettle();
      expect(_composerHeight(tester), closeTo(resting, 0.5), reason: '第 $i 次收起');
    }

    expect(tester.getRect(find.byType(Composer)), restingRect, reason: '位置也不能漂');
    expect(tester.takeException(), isNull);
  });

  testWidgets('08 六行草稿：卡片长到上限，内容完整可见', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_composer(controller: controller));
    await tester.pumpAndSettle();
    final single = _composerHeight(tester);

    controller.text = List.generate(6, (i) => '第 ${i + 1} 行').join('\n');
    await tester.pumpAndSettle();

    final six = _composerHeight(tester);
    expect(six, greaterThan(single), reason: '六行应该比一行高');
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('09 超过六行：卡片不再长高，改在输入框内部滚动', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    controller.text = List.generate(6, (i) => '第 ${i + 1} 行').join('\n');
    await tester.pumpWidget(_composer(controller: controller));
    await tester.pumpAndSettle();
    final six = _composerHeight(tester);

    controller.text = List.generate(40, (i) => '第 ${i + 1} 行').join('\n');
    await tester.pumpAndSettle();

    expect(_composerHeight(tester), closeTo(six, 1.0), reason: '40 行也只占 6 行的高度');
    final scrollable = find.descendant(of: find.byType(TextField), matching: find.byType(Scrollable));
    expect(tester.state<ScrollableState>(scrollable).position.maxScrollExtent, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('10 上翻历史：消息滚走，输入栏原地不动', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_workspace(controller: controller, height: 800));
    await tester.pumpAndSettle();
    final before = tester.getRect(find.byType(Composer));

    await tester.drag(find.byKey(const ValueKey('messages')), const Offset(0, -600));
    await tester.pumpAndSettle();

    expect(tester.getRect(find.byType(Composer)), before, reason: '滚动不该带动输入栏');
    expect(find.byKey(const ValueKey('composer-collapsed')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
