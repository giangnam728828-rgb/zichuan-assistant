// 统一时间线（v4.5 · 遗留项）：聊天、团队、议会共用同一个容器。
//
// 原来聊天是居中锚定的 `CustomScrollView`，协作是 `CollabTimeline` 的
// `ListView`：贴底容差、底部留白、渐隐长度各写一份。这里锁住合并后的约定：
// - 只有 `ConversationTimeline` 这一个滚动容器（协作的薄壳也走它）；
// - 行数模式自己治理贴底：同一条消息变长仍贴底、上翻后不抢滚动；
// - 两种形态共用同一套渐隐参数（行数模式底部 8dp 软边、顶栏段压透明）；
// - 空状态、位置恢复仍然可用。

import 'package:dsh_app/ui/chat/shared/conversation_timeline.dart';
import 'package:dsh_app/ui/collab/collab_timeline.dart';
import 'package:dsh_app/ui/theme/edge_fade.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child) => ProviderScope(child: MaterialApp(home: Scaffold(body: SizedBox(height: 300, child: child))));

Widget _rows({required ScrollController controller, required double height}) => _host(
  ConversationTimeline.rows(
    controller: controller,
    rows: [
      TimelineRow(key: const ValueKey('row-1'), child: Container(height: height, color: const Color(0xFF223344))),
    ],
  ),
);

void main() {
  testWidgets('行数模式：同一条消息变长仍贴底', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_rows(controller: controller, height: 600));
    await tester.pumpAndSettle();
    expect(controller.position.maxScrollExtent, greaterThan(0));
    expect(controller.position.pixels, closeTo(controller.position.maxScrollExtent, 0.5));

    await tester.pumpWidget(_rows(controller: controller, height: 900));
    await tester.pumpAndSettle();
    expect(controller.position.pixels, closeTo(controller.position.maxScrollExtent, 0.5));
  });

  testWidgets('行数模式：上翻看历史时内容变长不抢滚动', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_rows(controller: controller, height: 900));
    await tester.pumpAndSettle();
    controller.jumpTo(0);
    await tester.pumpAndSettle();

    await tester.pumpWidget(_rows(controller: controller, height: 1200));
    await tester.pumpAndSettle();
    expect(controller.position.pixels, 0);
  });

  testWidgets('行数模式：底部只留 8dp 软边，顶部用统一容差', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_rows(controller: controller, height: 600));
    await tester.pumpAndSettle();

    final fade = tester.widget<EdgeFade>(find.byType(EdgeFade));
    expect(fade.bottomTail, 0, reason: '视口已停在输入栏上沿，不该再留 48dp 的尾巴');
    expect((fade.bottom as AlwaysStoppedAnimation<double>).value, ConversationTimeline.defaultRowBottomFade);
    expect(fade.top, ConversationTimeline.defaultTopFade);
    expect(ConversationTimeline.pinnedTolerance, 48);
  });

  testWidgets('行数模式：空状态不建滚动视图', (tester) async {
    await tester.pumpWidget(
      _host(
        const ConversationTimeline.rows(
          rows: [],
          empty: Center(child: Text('还没有消息', key: ValueKey('timeline-empty'))),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('timeline-empty')), findsOneWidget);
    expect(find.byType(CustomScrollView), findsNothing);
  });

  testWidgets('行数模式：恢复上次的位置', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _host(
        ConversationTimeline.rows(
          controller: controller,
          initialOffset: 120,
          rows: [
            TimelineRow(key: const ValueKey('row-1'), child: Container(height: 1200)),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.position.pixels, closeTo(120, 0.5));
  });

  testWidgets('slivers 模式：外部治理，容器只提供滚动视图与渐隐', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    var scrolled = 0;

    await tester.pumpWidget(
      _host(
        ConversationTimeline.slivers(
          controller: controller,
          center: const ValueKey('center'),
          topFade: 96,
          topHold: 48,
          bottom: const AlwaysStoppedAnimation<double>(0),
          onScroll: (_) {
            scrolled++;
            return false;
          },
          slivers: [
            SliverToBoxAdapter(child: SizedBox(height: 800, key: const ValueKey('sliver-body'))),
            const SliverToBoxAdapter(key: ValueKey('center'), child: SizedBox(height: 10)),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    final fade = tester.widget<EdgeFade>(find.byType(EdgeFade));
    expect(fade.top, 96);
    expect(fade.topHold, 48);
    expect(fade.bottomTail, EdgeFade.defaultBottomTail);

    controller.jumpTo(120);
    await tester.pump();
    expect(scrolled, greaterThan(0), reason: '外部钩子仍要收到滚动通知');
  });

  testWidgets('CollabTimeline 是统一容器的薄壳', (tester) async {
    await tester.pumpWidget(
      _host(
        CollabTimeline(
          rows: [CollabTimelineRow(key: const ValueKey('collab-row'), child: Container(height: 600))],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ConversationTimeline), findsOneWidget);
    expect(find.byKey(const ValueKey('collab-row')), findsOneWidget);
  });
}
