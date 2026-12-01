// 议会/团队：思考区排在 Markdown 正文之前（V5.0.2 · P0 · 5）。
//
// 以前协作消息把 ThinkingPill 塞进 footer，于是思考落到答案后面；现在它走
// ConversationAssistantMessage 的 prelude 槽，和普通聊天同序：身份行 →
// 思考 → 正文 → 工具轨迹。这里只锁几何：思考区底边必须不晚于正文顶边。

import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/ui/chat/model_brand_mark.dart';
import 'package:dsh_app/ui/chat/shared/conversation_transcript.dart';
import 'package:dsh_app/ui/chat/widgets/thinking_pill.dart';
import 'package:dsh_app/ui/collab/collab_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart' show testApp;

void main() {
  Future<void> pump(WidgetTester tester, ConversationTranscriptItem item) async {
    tester.view.physicalSize = const Size(390, 844) * 3.0;
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: ConversationTranscript(items: [item], padding: EdgeInsets.zero),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
  }

  testWidgets('有公开思考时：ThinkingPill 排在正文之前', (tester) async {
    await pump(
      tester,
      const TranscriptMessageItem(
        id: 'seat-1',
        authorId: 'a',
        name: '甲',
        brand: ModelBrand.deepseek,
        text: '这是回答正文',
        reasoning: '先想清楚边界条件',
      ),
    );

    final pill = tester.getRect(find.byType(ThinkingPill));
    final body = tester.getRect(find.textContaining('这是回答正文'));
    expect(pill.bottom, lessThanOrEqualTo(body.top), reason: '思考区必须在正文之前，不能落到答案后面');
  });

  testWidgets('只有等待、没有公开思考时：等待行也排在正文之前', (tester) async {
    await pump(
      tester,
      TranscriptMessageItem(
        id: 'seat-1',
        authorId: 'a',
        name: '甲',
        brand: ModelBrand.deepseek,
        text: '这是回答正文',
        thinking: true,
        waitingSince: DateTime(2026, 11, 30, 11, 0),
      ),
    );

    expect(find.byType(CollabWaitingLine), findsOneWidget);
    expect(find.byType(ThinkingPill), findsNothing, reason: '没有公开思考文字时不造思考胶囊');
    final waiting = tester.getRect(find.byType(CollabWaitingLine));
    final body = tester.getRect(find.textContaining('这是回答正文'));
    expect(waiting.bottom, lessThanOrEqualTo(body.top), reason: '等待状态也必须在正文之前');
  });

  testWidgets('工具轨迹仍留在正文之后', (tester) async {
    await pump(
      tester,
      const TranscriptMessageItem(
        id: 'seat-1',
        authorId: 'a',
        name: '甲',
        brand: ModelBrand.deepseek,
        text: '这是回答正文',
        tools: [CollabToolStep(id: 't1', name: 'read_file', status: CollabToolStatus.done)],
      ),
    );

    expect(find.byType(CollabToolTrace), findsOneWidget);
    final body = tester.getRect(find.textContaining('这是回答正文'));
    final trace = tester.getRect(find.byType(CollabToolTrace));
    expect(trace.top, greaterThanOrEqualTo(body.bottom), reason: '工具轨迹属于结果的一部分，留在正文之后');
  });

  testWidgets('完成/失败状态排在工具轨迹之后', (tester) async {
    await pump(
      tester,
      const TranscriptMessageItem(
        id: 'seat-1',
        authorId: 'a',
        name: '甲',
        brand: ModelBrand.deepseek,
        text: '这是回答正文',
        status: '已完成',
        tools: [CollabToolStep(id: 't1', name: 'read_file', status: CollabToolStatus.done)],
      ),
    );

    final trace = tester.getRect(find.byType(CollabToolTrace));
    final status = tester.getRect(find.text('已完成'));
    expect(status.top, greaterThanOrEqualTo(trace.bottom), reason: '状态是这一轮最后一句，不能压在工具记录前面');
  });

  testWidgets('减少动画：思考胶囊不跑持续装饰动画', (tester) async {
    await tester.pumpWidget(
      testApp(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: const Scaffold(body: ThinkingPill(reasoning: '先看边界条件，再决定怎么改。', active: true)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));

    expect(tester.binding.transientCallbackCount, 0, reason: '系统要求减少动画时，思考光球/扫光必须停在静止帧');
  });
}
