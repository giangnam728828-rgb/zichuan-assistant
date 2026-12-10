// MascotStage 接线测试（提交 B）。
//
// 覆盖提交 B 的 Stage 契约：三态判定、无效 viewport 必须清旧绑定、
// 双角色渲染与独立命中、以及离开树时释放租约（stop）。
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_provider.dart';
import 'package:dsh_app/ui/pets/mascot_stage.dart';
import 'package:dsh_app/ui/pets/pet_perch.dart';
import 'package:dsh_app/ui/pets/q_mascot_actor_renderer.dart';
import 'package:dsh_app/ui/pets/pet_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// 让 post-frame 几何采样落地（build → post-frame → rebuild）。
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
  await tester.pump();
}

Widget _host(
  ProviderContainer container, {
  required double stageHeight,
  required double perchHeight,
  // 舞台宽度决定逻辑世界（1600）到物理像素的压缩比。默认 400 时，两个角色
  // 相距 128 逻辑只映射成约 27px，而画框宽 56px —— 两者视觉上重叠，拖拽路径
  // 校验（与另一角色保持间隙）因此必然拒绝任何移动。需要真正拖动时用宽舞台。
  double stageWidth = 400,
}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: stageWidth,
          height: stageHeight,
          child: PetStage(
            child: Column(
              children: [
                const Expanded(child: SizedBox()),
                PetPerch(
                  kind: PerchKind.composer,
                  child: SizedBox(height: perchHeight, width: double.infinity),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

ProviderContainer _container() {
  final container = ProviderContainer(overrides: [mascotDuoEnabledProvider.overrideWithValue(true)]);
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('dev flag（D1）', () {
    test('默认关闭；无 dart-define 时不启用', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(mascotDuoEnabledProvider), isFalse, reason: '没有 --dart-define=mascotDuo 时必须关闭');
    });

    test('provider 暴露不可变 MascotWorldConfig（不暴露可变 World）', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final config = container.read(mascotLogicalWorldProvider);
      expect(config.bounds.width, 1600);
      expect(config.bounds.height, 800);
      // 配置是值对象：改原始列表不影响它（防御性复制在 Config 内验证）。
      expect(config.forbidden, isEmpty);
    });
  });

  group('PetStageController 三态', () {
    testWidgets('没有 perch → noSurface，duoViewportUsable 恒 false', (tester) async {
      final container = _container();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: SizedBox(width: 400, height: 600, child: PetStage(child: SizedBox())),
            ),
          ),
        ),
      );
      await _settle(tester);
      final stage = tester.widget<MascotStage>(find.byType(MascotStage));
      expect(stage.controller.mode, MascotStageMode.noSurface);
      expect(stage.controller.duoViewportUsable, isFalse);
      expect(stage.controller.viewport, isNull);
    });

    testWidgets('perch 上沿不足一个角色高 → viewportUnavailable 且绑定被清空', (tester) async {
      final container = _container();
      await tester.pumpWidget(_host(container, stageHeight: 100, perchHeight: 80));
      await _settle(tester);
      final stage = tester.widget<MascotStage>(find.byType(MascotStage));
      expect(stage.controller.mode, MascotStageMode.viewportUnavailable);
      expect(stage.controller.duoViewportUsable, isFalse);
      expect(container.read(mascotRuntimeProvider).viewport, isNull, reason: 'tryCreate 返回 null 必须清旧绑定');
    });

    testWidgets('perch 足够高 → duoReady，viewport 可用且 runtime 运行', (tester) async {
      final container = _container();
      await tester.pumpWidget(_host(container, stageHeight: 600, perchHeight: 80));
      await _settle(tester);
      final stage = tester.widget<MascotStage>(find.byType(MascotStage));
      expect(stage.controller.mode, MascotStageMode.duoReady);
      expect(stage.controller.duoViewportUsable, isTrue);
      expect(container.read(mascotRuntimeProvider).isRunning, isTrue);
    });

    testWidgets('从可用到不可用：旧 viewport 被清除（不留陈旧绑定）', (tester) async {
      final container = _container();
      await tester.pumpWidget(_host(container, stageHeight: 600, perchHeight: 80));
      await _settle(tester);
      final runtime = container.read(mascotRuntimeProvider);
      expect(runtime.viewport, isNotNull);

      // 换成矮舞台：同一 controller 必须重新采样并清掉旧绑定。
      await tester.pumpWidget(_host(container, stageHeight: 100, perchHeight: 80));
      await _settle(tester);
      final stage = tester.widget<MascotStage>(find.byType(MascotStage));
      expect(stage.controller.mode, MascotStageMode.viewportUnavailable);
      expect(runtime.viewport, isNull, reason: '无效表面必须 bindViewport(null)');
    });
  });

  group('双角色渲染与命中', () {
    testWidgets('duoReady 时两个角色各自成层，画布按 anchor/baseline 落在脚点', (tester) async {
      final container = _container();
      await tester.pumpWidget(_host(container, stageHeight: 600, perchHeight: 80));
      await _settle(tester);
      expect(find.byKey(const ValueKey<String>('mascot-a')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('mascot-b')), findsOneWidget);

      final vp = tester.widget<MascotStage>(find.byType(MascotStage)).controller.viewport!;
      final snap = container.read(mascotRuntimeProvider).lastSnapshot!;
      final rectA = tester.getRect(find.byKey(const ValueKey<String>('mascot-a')));
      final foot = vp.toSurface(snap.actor(MascotActorId.a).position);
      final layout = QMascotLayout.atFoot(foot: foot, canvas: kQDefaultCanvas, anchor: kQDefaultAnchor);
      expect(rectA, layout.rect, reason: '绘制矩形必须等于 Q 画布布局');
      expect(layout.footPoint.dx, closeTo(foot.dx, 1e-6));
      expect(layout.footPoint.dy, closeTo(foot.dy, 1e-6), reason: 'baseline 712 必须落在脚点');
      expect(rectA.width / rectA.height, closeTo(640 / 720, 1e-9), reason: '画布不得被拉伸');
    });

    testWidgets('角色矩形之外不拦截命中（下方内容可点）', (tester) async {
      final container = _container();
      var tapped = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 600,
                child: PetStage(
                  child: Column(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => tapped++,
                          child: const SizedBox.expand(),
                        ),
                      ),
                      PetPerch(
                        kind: PerchKind.composer,
                        child: SizedBox(height: 80, width: double.infinity),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _settle(tester);
      // 点舞台最上方（角色脚下的活动带之上、但角色矩形之外）。
      final vp = tester.widget<MascotStage>(find.byType(MascotStage)).controller.viewport!;
      final snap = container.read(mascotRuntimeProvider).lastSnapshot!;
      final rects = [
        vp.actorRectAt(snap.actor(MascotActorId.a).position),
        vp.actorRectAt(snap.actor(MascotActorId.b).position),
      ];
      final safe = Offset(4, 4);
      for (final r in rects) {
        expect(r.contains(safe), isFalse, reason: '测试点必须落在角色之外');
      }
      await tester.tapAt(safe);
      await tester.pump();
      expect(tapped, 1, reason: '角色之外的点击必须穿透到下方内容');
    });

    testWidgets('拖拽角色转发到 runtime：位置改变且结束不报错', (tester) async {
      final container = _container();
      // 800 宽：角色间距映射为 59.5px（>= 2px 间隙），拖拽路径合法。
      await tester.pumpWidget(_host(container, stageWidth: 800, stageHeight: 600, perchHeight: 80));
      await _settle(tester);
      final runtime = container.read(mascotRuntimeProvider);
      final before = runtime.actorLogicalPosition(MascotActorId.a);

      final center = tester.getCenter(find.byKey(const ValueKey<String>('mascot-a')));
      await tester.dragFrom(center, const Offset(-40, 0));
      await tester.pump();
      await _settle(tester);

      final after = runtime.actorLogicalPosition(MascotActorId.a);
      expect(after, isNot(before), reason: '拖拽必须改变逻辑位置');
      expect(runtime.isRunning, isTrue);
    });
  });

  group('生命周期', () {
    testWidgets('离开树时释放租约：runtime 停止', (tester) async {
      final container = _container();
      await tester.pumpWidget(_host(container, stageHeight: 600, perchHeight: 80));
      await _settle(tester);
      final runtime = container.read(mascotRuntimeProvider);
      expect(runtime.isRunning, isTrue);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: SizedBox())),
        ),
      );
      await tester.pump();
      expect(runtime.isRunning, isFalse, reason: 'Stage 离开必须 stop');
    });

    testWidgets('duo 关闭时不挂 MascotStage（旧路径仍在）', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(_host(container, stageHeight: 600, perchHeight: 80));
      await _settle(tester);
      expect(find.byType(MascotStage), findsNothing);
      expect(find.byType(PetLayer), findsOneWidget, reason: '关闭时必须回退旧单宠路径');
    });
  });
}
