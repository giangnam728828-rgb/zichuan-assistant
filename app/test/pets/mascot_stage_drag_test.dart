// P0-2 — 聊天页几何下的拖动集成测试。
//
// 这里不是 Mascot Lab 的固定场景：舞台由真实的 `PerchRegistry` + `PetPerch`
// （输入框 = composer、插件胶囊行 = plugin）搭出，`MascotStage` 用真实
// `PetStageController` 采样真实 RenderBox 矩形，手势走真实 GestureDetector。
// 覆盖：输入框上沿横拖、插件栏附近横拖、贴底斜拖、A 与 B 接触时拖动、
// 普通松手与快速甩动两种结果。
import 'dart:io';
import 'dart:math' as math;

import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_clock.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_provider.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:dsh_app/pets/mascot/q_sequence_animation.dart';
import 'package:dsh_app/ui/pets/mascot_stage.dart';
import 'package:dsh_app/ui/pets/pet_perch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

late QAnimationLibrary library;

class _NoopTimer implements MascotTimer {
  @override
  void cancel() {}
}

/// A runtime that never plans on its own: every move in this file is either a
/// drag or a fling, so the assertions are about the drag kernel only.
MascotRuntime quietRuntime({required int Function() now}) {
  final clock = MascotRuntimeClock(nowMs: now, timerFactory: (_, _) => _NoopTimer());
  return MascotRuntime.forTest(
    config: MascotWorldConfig(bounds: const Rect.fromLTWH(0, 0, 1600, 800)),
    clock: clock,
    nowMs: now,
    random: math.Random(1),
    planner: (_) => const MascotBehaviorPlan(decisions: [], nextCheckMs: null),
  );
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
  await tester.pump();
}

Widget harness(ProviderContainer container, {required int Function() clock}) => UncontrolledProviderScope(
  container: container,
  child: MaterialApp(
    home: Scaffold(body: _Harness(clock: clock)),
  ),
);

class _Harness extends StatefulWidget {
  const _Harness({required this.clock});
  final int Function() clock;
  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  final PerchRegistry registry = PerchRegistry();
  final GlobalKey key = GlobalKey();
  late final PetStageController controller;

  @override
  void initState() {
    super.initState();
    controller = PetStageController(
      registry: registry,
      stageBox: () {
        final object = key.currentContext?.findRenderObject();
        return object is RenderBox ? object : null;
      },
      logicalBounds: const Rect.fromLTWH(0, 0, 1600, 800),
    )..attach();
  }

  @override
  void dispose() {
    controller.dispose();
    registry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PetPerchScope(
    registry: registry,
    child: SizedBox(
      key: key,
      width: 800,
      height: 600,
      child: Stack(
        children: [
          Column(
            children: [
              const Expanded(child: SizedBox.expand()),
              // 插件胶囊行：真实控件，位于活动带内。
              PetPerch(
                kind: PerchKind.plugin,
                active: true,
                child: SizedBox(
                  height: 44,
                  width: double.infinity,
                  child: Container(color: const Color(0x22000000)),
                ),
              ),
              // 输入框：整个舞台的地板。
              PetPerch(
                kind: PerchKind.composer,
                child: SizedBox(
                  height: 80,
                  width: double.infinity,
                  child: Container(color: const Color(0x3300FF00)),
                ),
              ),
            ],
          ),
          Positioned.fill(
            child: MascotStage(controller: controller, library: library, clock: widget.clock, warmup: false),
          ),
        ],
      ),
    ),
  );
}

MascotStageState stageOf(WidgetTester tester) => tester.state<MascotStageState>(find.byType(MascotStage));

/// Global point of an actor's foot (bottom-centre of its drawn canvas).
Offset footGlobal(WidgetTester tester, MascotActorId id) {
  final stage = stageOf(tester);
  final vp = stage.viewport!;
  final foot = vp.toSurface(stage.visualPositionOf(id));
  return tester.getTopLeft(find.byType(MascotStage)) + foot;
}

/// A grab point inside the body: a little above the feet.
Offset grabGlobal(WidgetTester tester, MascotActorId id) => footGlobal(tester, id) - const Offset(0, 24);

void main() {
  setUpAll(() {
    library = QAnimationLibrary.parse(File('assets/pets/zichuan-q/manifest.json').readAsStringSync());
  });

  group('聊天页几何', () {
    testWidgets('插件栏与输入框都进入了禁区集合（D2）', (tester) async {
      var now = 100000;
      final runtime = quietRuntime(now: () => now);
      final c = ProviderContainer(overrides: [mascotRuntimeProvider.overrideWithValue(runtime)]);
      addTearDown(c.dispose);
      await tester.pumpWidget(harness(c, clock: () => now));
      await settle(tester);

      final stage = stageOf(tester);
      expect(stage.mode, MascotStageMode.duoReady);
      final vp = stage.viewport!;
      final forbidden = vp.physicalForbidden;
      // 插件行与输入框的矩形都必须是真实禁区（不再是“只有 avoids”）。
      final pluginTop = 600 - 80 - 44;
      expect(forbidden.any((r) => (r.top - pluginTop).abs() < 0.5), isTrue, reason: '插件胶囊行必须作为真实矩形进入禁区：$forbidden');
      runtime.dispose();
    });

    testWidgets('输入框上沿水平拖动：角色跟着手指走，不停在底边', (tester) async {
      var now = 200000;
      final runtime = quietRuntime(now: () => now);
      final c = ProviderContainer(overrides: [mascotRuntimeProvider.overrideWithValue(runtime)]);
      addTearDown(c.dispose);
      await tester.pumpWidget(harness(c, clock: () => now));
      await settle(tester);
      final stage = stageOf(tester);
      final startX = stage.visualPositionOf(MascotActorId.a).dx;

      final gesture = await tester.startGesture(grabGlobal(tester, MascotActorId.a));
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 16));
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(12, 0));
        now += 16;
        await tester.pump(const Duration(milliseconds: 16));
      }
      final movedX = stage.visualPositionOf(MascotActorId.a).dx;
      expect(movedX, greaterThan(startX + 60), reason: '每一帧都要跟上手指，不能冻在底边行');

      // 贴住输入框顶边继续横拖：底边不动、横向继续。
      final floorRow = stage.visualPositionOf(MascotActorId.a).dy;
      await gesture.moveBy(const Offset(30, 40));
      now += 16;
      await tester.pump(const Duration(milliseconds: 16));
      expect(stage.visualPositionOf(MascotActorId.a).dy, closeTo(floorRow, 0.01), reason: '不得进入输入框');
      expect(stage.visualPositionOf(MascotActorId.a).dx, greaterThan(movedX + 10), reason: '斜着往下也必须保留横向');

      await gesture.up();
      await tester.pump();
      runtime.dispose();
    });

    testWidgets('插件栏附近水平拖动不会被整段冻结', (tester) async {
      var now = 300000;
      final runtime = quietRuntime(now: () => now);
      final c = ProviderContainer(overrides: [mascotRuntimeProvider.overrideWithValue(runtime)]);
      addTearDown(c.dispose);
      await tester.pumpWidget(harness(c, clock: () => now));
      await settle(tester);
      final stage = stageOf(tester);
      final vp = stage.viewport!;
      final pluginRect = vp.physicalForbidden.firstWhere((r) => r.height > 40);

      final gesture = await tester.startGesture(grabGlobal(tester, MascotActorId.a));
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 16));
      // 往上顶进插件栏：身体顶边只能停在栏底。
      await gesture.moveBy(Offset(0, -pluginRect.height - 40));
      now += 16;
      await tester.pump(const Duration(milliseconds: 16));
      final body = vp.actorRectAt(stage.visualPositionOf(MascotActorId.a));
      expect(body.top, greaterThanOrEqualTo(pluginRect.bottom - 0.5), reason: '不得压进插件栏');

      // 贴着栏底横拖：仍然要动。
      final x0 = stage.visualPositionOf(MascotActorId.a).dx;
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(14, 0));
        now += 16;
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(stage.visualPositionOf(MascotActorId.a).dx, greaterThan(x0 + 30), reason: '贴边横拖不得冻结');
      await gesture.up();
      await tester.pump();
      runtime.dispose();
    });

    testWidgets('A 与 B 接触时拖动：软推动，不穿透，不冻结', (tester) async {
      var now = 400000;
      final runtime = quietRuntime(now: () => now);
      final c = ProviderContainer(overrides: [mascotRuntimeProvider.overrideWithValue(runtime)]);
      addTearDown(c.dispose);
      await tester.pumpWidget(harness(c, clock: () => now));
      await settle(tester);
      final stage = stageOf(tester);
      final vp = stage.viewport!;
      final bStart = stage.visualPositionOf(MascotActorId.b);
      final aStart = stage.visualPositionOf(MascotActorId.a);

      // 把 A 一路推向 B。
      final gesture = await tester.startGesture(grabGlobal(tester, MascotActorId.a));
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 16));
      for (var i = 0; i < 20; i++) {
        await gesture.moveBy(const Offset(24, 0));
        now += 16;
        await tester.pump(const Duration(milliseconds: 16));
      }
      final a = stage.visualPositionOf(MascotActorId.a);
      final b = stage.visualPositionOf(MascotActorId.b);
      expect(a.dx, greaterThan(aStart.dx + 50), reason: 'A 必须真的往前走');
      expect(b.dx, greaterThanOrEqualTo(bStart.dx - 0.01), reason: 'B 只能被推开，不能被推回去');
      final aRect = vp.actorRectAt(a);
      final bRect = vp.actorRectAt(b);
      expect(aRect.overlaps(bRect), isFalse, reason: '任何一帧都不允许穿透');
      await gesture.up();
      await tester.pump();
      runtime.dispose();
    });

    testWidgets('普通松手立即落地，快速甩动延续一段惯性', (tester) async {
      var now = 500000;
      final runtime = quietRuntime(now: () => now);
      final c = ProviderContainer(overrides: [mascotRuntimeProvider.overrideWithValue(runtime)]);
      addTearDown(c.dispose);
      await tester.pumpWidget(harness(c, clock: () => now));
      await settle(tester);

      // 慢放：位移小、速度低于阈值 → 立即落地。
      var gesture = await tester.startGesture(grabGlobal(tester, MascotActorId.a));
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 16));
      for (var i = 0; i < 3; i++) {
        await gesture.moveBy(const Offset(2, 0));
        now += 120;
        await tester.pump(const Duration(milliseconds: 120));
      }
      await gesture.up();
      expect(runtime.actorMovement(MascotActorId.a), isNull, reason: '普通松手没有惯性');

      // 快甩：大步长 + 短帧时 → 速度超过阈值。
      now += 1000;
      await tester.pump(const Duration(milliseconds: 16));
      gesture = await tester.startGesture(grabGlobal(tester, MascotActorId.a));
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 16));
      for (var i = 0; i < 4; i++) {
        await gesture.moveBy(const Offset(60, 0));
        now += 8;
        await tester.pump(const Duration(milliseconds: 8));
      }
      await gesture.up();
      final fling = runtime.actorMovement(MascotActorId.a);
      expect(fling, isNotNull, reason: '快速甩动必须交给 runtime 一段惯性移动');

      // 惯性结束后落地且位置合法。
      now = fling!.etaMs + 1;
      await tester.pump(const Duration(milliseconds: 16));
      expect(runtime.actorMovement(MascotActorId.a), isNull);
      expect(stageOf(tester).viewport!.acceptsLogical(runtime.actorLogicalPosition(MascotActorId.a)), isTrue);
      runtime.dispose();
    });
  });
}
