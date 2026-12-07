// 三种模式共用同一套聊天视口（V5.0.1 · 阶段 C）。
//
// 这里锁的不是「看起来差不多」，而是可验证的几何：
// - 底部留白、锚点、浮动键位置、顶部渐隐都来自 [ConversationViewportMetrics]
//   一处定义，普通聊天与议会/团队不会各写一份；
// - 协作时间线渲染出来的「最后一条底边到消息区底」就是那个留白；
// - 消息本体用的就是普通聊天那几个部件（用户气泡 / 助手正文 / 系统提示）。

import 'package:dsh_app/ui/chat/model_brand_mark.dart';
import 'package:dsh_app/ui/chat/shared/conversation_kit.dart';
import 'package:dsh_app/ui/chat/shared/conversation_scroll_engine.dart';
import 'package:dsh_app/ui/chat/shared/conversation_transcript.dart';
import 'package:dsh_app/ui/theme/shapes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart' show testApp;

List<ConversationTranscriptItem> _items() => const [
  TranscriptUserItem(id: 'q-1', text: '这个方案要不要上线？'),
  TranscriptMessageItem(
    id: 'seat-1-a',
    authorId: 'a',
    name: '甲',
    brand: ModelBrand.deepseek,
    text: '先看灰度数据。',
    model: 'V4 Pro',
  ),
  TranscriptMessageItem(
    id: 'verdict-1',
    authorId: 'a',
    name: '甲',
    brand: ModelBrand.deepseek,
    text: '结论：可以上线，但要限流。',
    badge: Text('主席'),
  ),
];

void main() {
  group('聊天视口几何只有一处定义', () {
    test('底部留白 = 普通聊天的「空隙 + 尾巴」，且至少让出整颗回到底部键', () {
      // 普通聊天：bottomInset(6) + AppSpace.sm(8)。这条断言把两边的数绑死，
      // 以后谁改了单边，这里先红。
      expect(ConversationViewportMetrics.breathing, 6 + AppSpace.sm);
      // V5.0.3 · P0 · 6.2：44dp 的浮动键不许压在正文上，留白至少覆盖
      // 键的底距 + 直径 + 与正文的视觉间隔。
      final pad = ConversationViewportMetrics.bottomPad();
      final jumpTop =
          ConversationViewportMetrics.jumpBottomFor() +
          ConversationViewportMetrics.jumpSize;
      expect(pad, greaterThanOrEqualTo(jumpTop));
      expect(pad, closeTo(jumpTop + ConversationViewportMetrics.tail, 1e-9));
    });

    test('普通聊天带输入栏高度时也用同一个按钮安全区', () {
      // chat_list 的 bottomExtent 分支：底部留白 = max(基础, 键顶 + 间隔)。
      final pad = ConversationViewportMetrics.bottomPadFor(
        base: 100,
        jumpBottom: 112,
      );
      expect(
        pad,
        closeTo(
          112 +
              ConversationViewportMetrics.jumpSize +
              ConversationViewportMetrics.tail,
          1e-9,
        ),
      );
      // 基础已经更高时不缩回去。
      final tall = ConversationViewportMetrics.bottomPadFor(
        base: 400,
        jumpBottom: 112,
      );
      expect(tall, 400);
    });

    test('PET-CHAT-UX-1：按钮隐藏时不再预留 44dp；宠物 headroom 只取最大值', () {
      // 没有宠物时调用方仍传 jumpVisible: true，旧几何不变。
      expect(
        ConversationViewportMetrics.bottomPadFor(
          base: 14,
          jumpBottom: 18,
          jumpVisible: true,
        ),
        70,
      );
      // 有宠物且按钮隐藏：只留呼吸位。
      expect(
        ConversationViewportMetrics.bottomPadFor(
          base: 14,
          jumpBottom: 18,
          jumpVisible: false,
        ),
        14,
      );
      // 宠物可见高度大于呼吸位时取宠物 headroom，不再相加。
      expect(
        ConversationViewportMetrics.bottomPadFor(
          base: 14,
          jumpBottom: 18,
          jumpVisible: false,
          headroom: 66.8,
        ),
        66.8,
      );
      // 按钮可见时保护它；宠物更高时才由宠物决定。
      expect(
        ConversationViewportMetrics.bottomPadFor(
          base: 14,
          jumpBottom: 18,
          jumpVisible: true,
          headroom: 66.8,
        ),
        70,
      );
      expect(
        ConversationViewportMetrics.bottomPadFor(
          base: 14,
          jumpBottom: 18,
          jumpVisible: true,
          headroom: 120,
        ),
        120,
      );
    });

    test('锚点 = 视口减去留白', () {
      expect(
        ConversationViewportMetrics.anchorFor(viewport: 600, bottomPad: 14),
        closeTo(586 / 600, 1e-9),
      );
      // 视口为 0（首帧/未布局）时按整屏算，不产生 NaN。
      expect(
        ConversationViewportMetrics.anchorFor(viewport: 0, bottomPad: 14),
        1.0,
      );
    });

    test('浮动键与顶部渐隐用同一组常量', () {
      expect(
        ConversationViewportMetrics.jumpBottomFor(),
        ConversationViewportMetrics.gap + 12,
      );
      expect(
        ConversationViewportMetrics.topFadeFor(56),
        56 + ConversationViewportMetrics.topFadeExtra,
      );
    });
  });

  testWidgets('协作时间线：最后一条底边距消息区底 = 公共留白', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 3.0;
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Column(
            children: [
              Expanded(
                child: ConversationTranscript(
                  items: _items(),
                  // 裁掉顶栏后视口从屏幕顶开始：与 ChatScreen 的消息区一致。
                  padding: EdgeInsets.zero,
                ),
              ),
              const SizedBox(
                height: 80,
                child: ColoredBox(color: Color(0xFF222222)),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    final viewport = tester.getRect(find.byType(ConversationTranscript));
    // 最后一条是主席裁决。
    // 反向段里 i = 0 是最新一条（主席裁决）：widget 树顺序的第一个。
    final last = tester.getRect(
      find.byType(ConversationAssistantMessage).first,
    );
    expect(
      viewport.bottom - last.bottom,
      closeTo(ConversationViewportMetrics.bottomPad(), 1.0),
      reason: '最后一条与输入栏上沿之间的留白必须与普通聊天同一个数，且让出回到底部键',
    );
  });

  testWidgets('协作消息走普通聊天的部件，不另起一套卡片', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 3.0;
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: ConversationTranscript(
            items: _items(),
            padding: EdgeInsets.zero,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    expect(find.byType(ConversationUserMessage), findsOneWidget);
    expect(find.byType(ConversationAssistantMessage), findsNWidgets(2));
    // 主席裁决只用一枚小标签标身份，正文仍是普通助手消息。
    expect(find.text('主席'), findsOneWidget);
    expect(find.textContaining('可以上线'), findsOneWidget);
  });
}
