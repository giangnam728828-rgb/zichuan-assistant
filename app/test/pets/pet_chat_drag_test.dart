// PET-CHAT-UX-1 step 4：A/B 独立拖拽。
//
// 这里锁的是手势语义，不是「位置变了」：抓在身体哪一点，那一点就一直在
// 手指下；拖 A 不会重置 B 的动作/位置/移动计划；非法落点保持最后合法位置。

import 'package:dsh_app/pets/expression/expression_manifest.dart';
import 'package:dsh_app/pets/expression/expression_providers.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/pets/pet_expression_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'expression_fixture.dart';
import 'support.dart';

Future<void> _open(WidgetTester tester) async {
  usePhoneView(tester);
  final clock = TestClock();
  final duo = diskPack('zichuan-duo');
  final m = testManifest();
  await warmSheets(tester, duo, [duo.animFor(PetStateName.idle)]);
  await tester.pumpWidget(
    testApp(
      DefaultAssetBundle(
        bundle: ExpressionTestBundle.forManifest(m),
        child: const ChatBottomHarness(),
      ),
      overrides: [
        ...petOverrides(pack: duo, clock: clock),
        petExpressionPreviewEnabledProvider.overrideWithValue(true),
        expressionManifestProvider.overrideWith((ref) async => m),
      ],
    ),
  );
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

PetExpressionDuoPreviewState _preview(WidgetTester tester) =>
    tester.state<PetExpressionDuoPreviewState>(find.byType(PetExpressionDuoPreview));

/// Press inside the opaque body, move, and let the runtime publish.
Future<void> _dragBy(WidgetTester tester, ExpressionActorId id, Offset delta, {Offset? grabAt}) async {
  final preview = _preview(tester);
  final visible = preview.visibleRectOf(id)!;
  final start = grabAt == null ? visible.center : Offset(visible.left + grabAt.dx, visible.top + grabAt.dy);
  final gesture = await tester.startGesture(start);
  await tester.pump(const Duration(milliseconds: 20));
  const steps = 6;
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy(delta / steps.toDouble());
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pump(const Duration(milliseconds: 30));
}

void main() {
  testWidgets('抓在身体上部拖动：首帧不瞬移，抓取点始终在手指下', (tester) async {
    await _open(tester);
    final before = _preview(tester).actorRectOf(ExpressionActorId.a)!;
    // Grab the hair (near the visible top), not the foot.
    const grab = Offset(20, 8);
    final start = Offset(before.left + grab.dx, before.top + grab.dy);
    const delta = Offset(-24, -18);
    await _dragBy(tester, ExpressionActorId.a, delta, grabAt: grab);
    final after = _preview(tester).actorRectOf(ExpressionActorId.a)!;
    expect(after.topLeft.dx - before.topLeft.dx, closeTo(delta.dx, 1.5), reason: 'x 跟随手指');
    expect(after.topLeft.dy - before.topLeft.dy, closeTo(delta.dy, 1.5), reason: 'y 跟随手指，不跳到脚点');
    // The exact grabbed point is still under the finger.
    expect(after.left + grab.dx, closeTo(start.dx + delta.dx, 1.5));
    expect(after.top + grab.dy, closeTo(start.dy + delta.dy, 1.5));
  });

  testWidgets('拖 A 不重置 B：位置/动作/朝向/移动计划都不变', (tester) async {
    await _open(tester);
    final runtime = _preview(tester).runtime;
    final bBefore = runtime.lastSnapshot!.actor(MascotActorId.b);
    final bFootBefore = _preview(tester).actorRectOf(ExpressionActorId.b)!.topLeft;
    await _dragBy(tester, ExpressionActorId.a, const Offset(30, -16));
    final bAfter = runtime.lastSnapshot!.actor(MascotActorId.b);
    expect(bAfter.position, bBefore.position);
    expect(bAfter.currentAction, bBefore.currentAction);
    expect(bAfter.state, bBefore.state);
    expect(bAfter.facing, bBefore.facing);
    expect(bAfter.targetPosition, bBefore.targetPosition);
    expect(bAfter.movement, bBefore.movement);
    expect(bAfter.lastActionMs, bBefore.lastActionMs);
    expect(_preview(tester).actorRectOf(ExpressionActorId.b)!.topLeft, bFootBefore);
  });

  testWidgets('拖 B 反向同样成立：A 不被重置', (tester) async {
    await _open(tester);
    final runtime = _preview(tester).runtime;
    final aBefore = runtime.lastSnapshot!.actor(MascotActorId.a);
    await _dragBy(tester, ExpressionActorId.b, const Offset(-26, -12));
    final aAfter = runtime.lastSnapshot!.actor(MascotActorId.a);
    expect(aAfter.position, aBefore.position);
    expect(aAfter.currentAction, aBefore.currentAction);
    expect(aAfter.state, aBefore.state);
    expect(aAfter.facing, aBefore.facing);
    expect(aAfter.movement, aBefore.movement);
  });

  testWidgets('向下拖进 Composer：非法落点被拒绝，身体不压输入框', (tester) async {
    await _open(tester);
    final before = _preview(tester).actorRectOf(ExpressionActorId.a)!;
    await _dragBy(tester, ExpressionActorId.a, const Offset(0, 120));
    final after = _preview(tester).actorRectOf(ExpressionActorId.a)!;
    final composer = tester.getRect(find.byType(Composer));
    expect(after.bottom, lessThanOrEqualTo(composer.top + 0.5), reason: '脚点不能越过 Composer 上沿');
    expect(after, before, reason: '整段路径都非法时停留在起点');
  });

  testWidgets('拖拽中页面销毁：事务取消、runtime 停止、不留异常', (tester) async {
    await _open(tester);
    final preview = _preview(tester);
    final visible = preview.visibleRectOf(ExpressionActorId.a)!;
    final gesture = await tester.startGesture(visible.center);
    await gesture.moveBy(const Offset(-20, -10));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(preview.runtime.isRunning, isFalse);
    expect(preview.runtime.lastSnapshot, isNotNull);
  });
}
