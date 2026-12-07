// PET-CHAT-UX-1 step 1：在真实 ChatScreen 布局里量「最后一条消息底边 →
// 角色 alpha 可见顶部」。不读源码常量：RenderBox 实际位置说话。
//
// 两种内容高度（历史轮折叠 / 展开）都必须得到同一个目标空隙；回到底部键
// 真的显示时，最后一条消息仍要停在它的真实点击区之上。

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/pets/expression/expression_manifest.dart';
import 'package:dsh_app/pets/expression/expression_providers.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/shared/conversation_scroll_engine.dart';
import 'package:dsh_app/ui/pets/pet_expression_stage.dart';
import 'package:dsh_app/ui/pets/pet_perch.dart';
import 'package:dsh_app/ui/pets/pet_stage.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';
import '../chat/support/sample_chat.dart';
import 'support.dart';

const _gapTarget = 10.0;

List<ChatItem> _conversation({required int turns}) => [
  for (var i = 0; i < turns; i++) ...[
    user(i * 10 + 1, '第 $i 轮的问题：帮我看一下登录流程，别重复提交。'),
    assistant(
      i * 10 + 2,
      '先读登录控制器，确认重复提交的路径。\n\n${'检查请求前的禁用状态、返回后的恢复、异常分支。' * 3}',
      reasoning: '先读一下登录控制器，确认重复提交的路径。',
    ),
    tool('call-$i', 'read', {'file_path': '/root/workspace/app/lib/auth/login_controller.dart'}, result: 'ok'),
    assistant(i * 10 + 3, '结论 $i：按钮在请求返回前保持禁用，重复点击不会再发第二次请求。'),
  ],
];

Future<PetExpressionDuoPreviewState> _open(
  WidgetTester tester, {
  required bool folded,
}) async {
  usePhoneView(tester);
  final clock = TestClock();
  final duo = diskPack('zichuan-duo');
  final m = ExpressionManifest.parse(
    jsonDecode(File('assets/pets/zichuan-duo/expressions/manifest.json').readAsStringSync()) as Map<String, Object?>,
  );
  await warmSheets(tester, duo, [duo.animFor(PetStateName.idle)]);
  final state = ChatState(loading: false, items: _conversation(turns: 6));
  final harness = ChatHarness(
    session: 's1',
    states: {'s1': state},
    settings: AppSettings(loaded: true, apiKey: testKey, foldCompletedTurns: folded),
    extra: [
      ...petOverrides(pack: duo, clock: clock),
      petExpressionPreviewEnabledProvider.overrideWithValue(true),
      expressionManifestProvider.overrideWith((ref) async => m),
    ],
  );
  await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
  await pumpFrames(tester, 40);
  return tester.state<PetExpressionDuoPreviewState>(find.byType(PetExpressionDuoPreview));
}

/// The last visible reply (the newest assistant row).
Rect _lastReply(WidgetTester tester, int turns) => tester.getRect(find.byKey(ValueKey('a${(turns - 1) * 10 + 3}')));

double _visibleTop(PetExpressionDuoPreviewState preview) {
  final a = preview.visibleRectOf(ExpressionActorId.a)!;
  final b = preview.visibleRectOf(ExpressionActorId.b)!;
  return a.top < b.top ? a.top : b.top;
}

void main() {
  testWidgets('历史轮折叠：消息底边到角色可见顶部的空隙 = 目标值', (tester) async {
    final preview = await _open(tester, folded: true);
    final last = _lastReply(tester, 6);
    final gap = _visibleTop(preview) - last.bottom;
    expect(gap, closeTo(_gapTarget, 1.5), reason: '折叠后不应再多留一段看不见的按钮区');
    expect(preview.lastHeadroom, greaterThan(0));
  });

  testWidgets('历史轮展开：同一个目标空隙，不因内容变高而变', (tester) async {
    final preview = await _open(tester, folded: false);
    final last = _lastReply(tester, 6);
    final gap = _visibleTop(preview) - last.bottom;
    expect(gap, closeTo(_gapTarget, 1.5), reason: '展开后同样只留目标空隙');
  });

  testWidgets('回到底部键显示：真实点击区进入禁区，点它回到底部后空隙恢复', (tester) async {
    final preview = await _open(tester, folded: true);
    // Scroll away from the bottom so the jump key really shows.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
    await pumpFrames(tester, 20);
    final jump = tester.getRect(find.byType(ConversationJumpButton));
    final stageBox = tester.renderObject(find.byType(PetStage)) as RenderBox;
    final registry = tester.widget<PetPerchScope>(find.byType(PetPerchScope)).registry;
    expect(
      registry.avoids(stageBox).any((r) => (r.left - jump.left).abs() < 0.5 && (r.bottom - jump.bottom).abs() < 0.5),
      isTrue,
      reason: '按钮可见时它的真实点击区必须是禁区',
    );
    for (final id in ExpressionActorId.values) {
      expect(preview.actorRectOf(id)!.overlaps(jump), isFalse, reason: '$id 不压回到底部键');
    }
    // Clicking it must still work (the pet's transparent canvas may not eat it).
    await tester.tap(find.byType(ConversationJumpButton));
    await pumpFrames(tester, 30);
    final last = _lastReply(tester, 6);
    expect(_visibleTop(preview) - last.bottom, closeTo(_gapTarget, 1.5), reason: '回到底部后恢复目标空隙');
  });
}
