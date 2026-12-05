// MascotStage 接线测试（提交 B）。
//
// 覆盖提交 B 的 Stage 契约：三态判定、无效 viewport 必须清旧绑定、
// 双角色渲染与独立命中、以及离开树时释放租约（stop）。
import 'dart:ui' show Rect, Size;

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_provider.dart';
import 'package:dsh_app/pets/mascot/mascot_viewport.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:dsh_app/pets/pet_mood.dart' show PetMood, PetScope;
import 'package:dsh_app/pets/pet_pack.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/hosts_state.dart' show HostRef;
import 'package:dsh_app/ui/pets/pet_bubble.dart' show PetBubbleView;
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/state/ui_mode_state.dart';
import 'package:dsh_app/ui/pets/mascot_stage.dart';
import 'package:dsh_app/ui/pets/pet_perch.dart';
import 'package:dsh_app/ui/pets/pet_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'support.dart' show testApp;

/// Minimal pack: the duo draws placeholders, but the page contracts still follow
/// the old visibility rule "a pack must be available".
const _idle = PetAnimation(
  name: 'idle',
  sheet: 'fixture.png',
  frameWidth: 1,
  frameHeight: 1,
  cols: 3,
  box: Rect.fromLTWH(0, 0, 1, 1),
  frames: [PetFrame(0, 60000), PetFrame(1, 60000), PetFrame(2, 60000)],
);
const _stubPack = PetPack(
  id: 'stage-test',
  name: 'Stage test',
  canvas: Size(1, 1),
  anchorX: 0.5,
  baseline: 1,
  contentBox: Rect.fromLTWH(0, 0, 1, 1),
  animations: {'idle': _idle},
  states: {
    'idle': ['idle'],
  },
);

class _LoadedPrefs extends PetPrefsController {
  @override
  PetPrefs build() => const PetPrefs(loaded: true);
}

final _bubble = PetBubble(
  id: 'b1',
  kind: PetBubbleKind.done,
  target: PetTarget(HostRef.local, 's1'),
  until: DateTime(2030),
  title: '会话',
);

/// A mood that already carries a bubble; dismissing it goes through the REAL
/// controller, so the widget must disappear exactly as in production.
class _BubbleMood extends PetMoodController {
  _BubbleMood(this._bubble) : super(PetScope.global);

  final PetBubble _bubble;

  @override
  PetMood build() => PetMood(shown: PetStateName.idle, since: DateTime(2026), bubble: _bubble);
}

class _DisabledPrefs extends PetPrefsController {
  @override
  PetPrefs build() => const PetPrefs(packId: noPetId, loaded: true);
}

class _LoadedMode extends UiModeController {
  @override
  UiModeState build() => const UiModeState(loaded: true);
}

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
  final container = ProviderContainer(
    overrides: [
      mascotDuoEnabledProvider.overrideWithValue(true),
      currentPetPackProvider.overrideWithValue(_stubPack),
      petPrefsProvider.overrideWith(_LoadedPrefs.new),
      uiModeProvider.overrideWith(_LoadedMode.new),
    ],
  );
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
    testWidgets('duoReady 时两个角色各自成层，矩形=actorRectAt', (tester) async {
      final container = _container();
      await tester.pumpWidget(_host(container, stageHeight: 600, perchHeight: 80));
      await _settle(tester);
      expect(find.byKey(const ValueKey<String>('mascot-a')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('mascot-b')), findsOneWidget);

      final vp = tester.widget<MascotStage>(find.byType(MascotStage)).controller.viewport!;
      final snap = container.read(mascotRuntimeProvider).lastSnapshot!;
      final rectA = tester.getRect(find.byKey(const ValueKey<String>('mascot-a')));
      expect(rectA, vp.actorRectAt(snap.actor(MascotActorId.a).position), reason: '绘制矩形必须等于 actorRectAt');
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
      // 初始站位在活动带底行：向下是边界，向上才在界内。
      await tester.dragFrom(center, const Offset(0, -40));
      await tester.pump();
      await _settle(tester);

      final after = runtime.actorLogicalPosition(MascotActorId.a);
      expect(after, isNot(before), reason: '拖拽必须改变逻辑位置');
      expect(after.dy, lessThan(before.dy), reason: '必须朝拖动方向（上）移动');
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
  group('B2：页面契约（Avoid / Cover / 发布 / 可见性）', () {
    testWidgets('四项契约：occupied / leading / layerShown / headroom 按双角色几何发布', (tester) async {
      final container = _container();
      await tester.pumpWidget(_host(container, stageHeight: 600, perchHeight: 80));
      await _settle(tester);
      final stage = tester.widget<MascotStage>(find.byType(MascotStage));
      final registry = stage.controller.registry;
      final vp = stage.controller.viewport!;
      expect(registry.occupied.value, PerchKind.composer, reason: '双角色站在 composer 上，活动条必须知道');
      expect(registry.leading.value, isTrue);
      expect(container.read(petLayerShownProvider), isTrue);
      expect(
        container.read(petHeadroomProvider),
        closeTo(vp.drawHeightPx, 0.01),
        reason: 'headroom 必须来自双角色绘制几何（画框高），不是写死值',
      );
    });

    testWidgets('Cover 生效：隐藏双角色、解除绑定、契约归零', (tester) async {
      final container = _container();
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
                        child: Stack(
                          children: [
                            const SizedBox.expand(),
                            // 盖住活动带的遮罩（面板打开）。
                            Positioned.fill(child: PetCover(active: true, child: const SizedBox.expand())),
                          ],
                        ),
                      ),
                      PetPerch(
                        kind: PerchKind.composer,
                        child: const SizedBox(height: 80, width: double.infinity),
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
      final stage = tester.widget<MascotStage>(find.byType(MascotStage));
      final runtime = container.read(mascotRuntimeProvider);
      expect(stage.controller.covered, isTrue);
      expect(stage.controller.presentable, isFalse);
      expect(runtime.viewport, isNull, reason: 'Cover 必须解除旧绑定，不能留下陈旧几何');
      expect(find.byKey(const ValueKey<String>('mascot-a')), findsNothing);
      expect(stage.controller.registry.occupied.value, isNull);
      expect(container.read(petLayerShownProvider), isFalse);
      expect(container.read(petHeadroomProvider), 0);
    });

    testWidgets('Avoid 生效：页面避让区成为 Viewport 物理禁区', (tester) async {
      final container = _container();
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
                        child: Stack(
                          children: [
                            const SizedBox.expand(),
                            Positioned(
                              left: 40,
                              top: 40,
                              child: PetAvoid(active: true, child: const SizedBox(width: 120, height: 60)),
                            ),
                          ],
                        ),
                      ),
                      PetPerch(
                        kind: PerchKind.composer,
                        child: const SizedBox(height: 80, width: double.infinity),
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
      final stage = tester.widget<MascotStage>(find.byType(MascotStage));
      final vp = stage.controller.viewport!;
      expect(stage.controller.avoidRects, isNotEmpty, reason: 'registry.avoids 必须被采样');
      expect(vp.physicalForbidden, isNotEmpty, reason: 'Avoid 必须进入 Viewport 物理禁区');
      expect(vp.forbiddenLogical(), isNotEmpty, reason: '禁区要能反向映射回逻辑世界');
    });

    testWidgets('偏好关闭（不显示）：隐藏并清空契约，不残留 headroom', (tester) async {
      final container = ProviderContainer(
        overrides: [
          mascotDuoEnabledProvider.overrideWithValue(true),
          currentPetPackProvider.overrideWithValue(_stubPack),
          petPrefsProvider.overrideWith(_DisabledPrefs.new),
          uiModeProvider.overrideWith(_LoadedMode.new),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(_host(container, stageHeight: 600, perchHeight: 80));
      await _settle(tester);
      final stage = tester.widget<MascotStage>(find.byType(MascotStage));
      expect(stage.controller.mode, MascotStageMode.duoReady, reason: '几何本身可用');
      expect(container.read(mascotRuntimeProvider).viewport, isNull, reason: '不显示时不得保留绑定');
      expect(find.byKey(const ValueKey<String>('mascot-a')), findsNothing);
      expect(container.read(petHeadroomProvider), 0);
      expect(stage.controller.registry.occupied.value, isNull);
    });

    testWidgets('离开树：契约归零，不残留 headroom / occupied', (tester) async {
      final container = _container();
      await tester.pumpWidget(_host(container, stageHeight: 600, perchHeight: 80));
      await _settle(tester);
      expect(container.read(petHeadroomProvider), greaterThan(0));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: SizedBox())),
        ),
      );
      await tester.pump();
      expect(container.read(petHeadroomProvider), 0);
      expect(container.read(petLayerShownProvider), isFalse);
    });
  });

  group('B2：PetState Scope 单选（strip= focus，其余= global）', () {
    ProviderContainer scopeContainer() {
      final container = ProviderContainer(
        overrides: [
          mascotDuoEnabledProvider.overrideWithValue(true),
          currentPetPackProvider.overrideWithValue(_stubPack),
          petPrefsProvider.overrideWith(_LoadedPrefs.new),
          uiModeProvider.overrideWith(_LoadedMode.new),
          petScopedStateProvider.overrideWith(
            (ref, scope) => PetState(state: scope == PetScope.focus ? PetStateName.sleeping : PetStateName.thinking),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    testWidgets('composer perch → 只有 global 生效（focus 不得覆盖）', (tester) async {
      final container = scopeContainer();
      await tester.pumpWidget(_host(container, stageHeight: 600, perchHeight: 80));
      await _settle(tester);
      final phase = container.read(mascotRuntimeProvider).lastSnapshot!.work.phase;
      expect(phase, MascotWorkPhase.thinking, reason: 'composer 上必须读 global');
    });

    testWidgets('strip perch → 只有 focus 生效', (tester) async {
      final container = scopeContainer();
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
                      PetPerch(
                        kind: PerchKind.strip,
                        child: const SizedBox(height: 40, width: double.infinity),
                      ),
                      const Expanded(child: SizedBox()),
                      PetPerch(
                        kind: PerchKind.composer,
                        child: const SizedBox(height: 80, width: double.infinity),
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
      final phase = container.read(mascotRuntimeProvider).lastSnapshot!.work.phase;
      expect(phase, MascotWorkPhase.sleeping, reason: 'strip 上必须读 focus');
    });
  });

  group('B2：渲染插值（两次 Tick 之间连续移动）', () {
    testWidgets('movement 期间逐帧前进，超过 ETA 精确停在终点', (tester) async {
      var now = 1000;
      const target = Offset(1000, 400);
      final runtime = MascotRuntime.forTest(
        config: MascotWorldConfig(bounds: const Rect.fromLTRB(0, 0, 1600, 800)),
        nowMs: () => now,
        planner: (ctx) {
          final a = ctx.actors[MascotActorId.a]!;
          // 首次绑定会清掉旧 movement（站位已变），所以「移动中」才是已完成派发。
          final needMove = a.movement == null && (a.position - target).distance > 1;
          if (!needMove) return const MascotBehaviorPlan(decisions: [], nextCheckMs: null);
          return const MascotBehaviorPlan(
            decisions: [
              MascotDecision(
                actor: MascotActorId.a,
                targetPosition: target,
                action: MascotActions.moveWalk,
                state: MascotActorState.moving,
              ),
            ],
            nextCheckMs: null,
          );
        },
      );
      addTearDown(runtime.dispose);
      final container = ProviderContainer(
        overrides: [
          mascotDuoEnabledProvider.overrideWithValue(true),
          currentPetPackProvider.overrideWithValue(_stubPack),
          petPrefsProvider.overrideWith(_LoadedPrefs.new),
          uiModeProvider.overrideWith(_LoadedMode.new),
          mascotRuntimeProvider.overrideWithValue(runtime),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(_host(container, stageWidth: 800, stageHeight: 600, perchHeight: 80));
      await _settle(tester);
      final movement = runtime.lastSnapshot!.actor(MascotActorId.a).movement;
      expect(movement, isNotNull, reason: '脚本决策必须产生 MovementSpec');
      final start = tester.getTopLeft(find.byKey(const ValueKey<String>('mascot-a')));
      final end = runtime.viewport!.actorRectAt(movement!.to).topLeft;

      // 走到一半：位置必须在起终点之间（连续移动，而不是停在起点等 ETA）。
      final halfMs = ((movement.etaMs - movement.departMs) * 0.5).round();
      await tester.pump(Duration(milliseconds: halfMs));
      final mid = tester.getTopLeft(find.byKey(const ValueKey<String>('mascot-a')));
      expect(mid, isNot(start), reason: '两次 Tick 之间必须移动');
      expect(mid.dx, greaterThan(start.dx), reason: '朝目标方向前进');
      expect(mid.dx, lessThan(end.dx), reason: '尚未到达，必须还在途中');

      // 越过 ETA：解析插值精确停在终点。
      now = movement.etaMs + 1000;
      await tester.pump(Duration(milliseconds: movement.etaMs - movement.departMs + 500));
      final done = tester.getTopLeft(find.byKey(const ValueKey<String>('mascot-a')));
      expect((done - end).distance, lessThan(0.5), reason: '到达后必须精确停在终点');
    });
  });
  group('B3：Bubble / Menu 复用', () {
    List<Override> overrides({bool withBubble = false}) => [
      mascotDuoEnabledProvider.overrideWithValue(true),
      currentPetPackProvider.overrideWithValue(_stubPack),
      petPrefsProvider.overrideWith(_LoadedPrefs.new),
      uiModeProvider.overrideWith(_LoadedMode.new),
      if (withBubble) petMoodProvider.overrideWith(() => _BubbleMood(_bubble)),
    ];

    Future<ProviderContainer> mountApp(WidgetTester tester, {bool withBubble = true}) async {
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: PetStage(
                child: Column(
                  children: [
                    const Expanded(child: SizedBox()),
                    PetPerch(
                      kind: PerchKind.composer,
                      child: const SizedBox(height: 80, width: double.infinity),
                    ),
                  ],
                ),
              ),
            ),
          ),
          overrides: overrides(withBubble: withBubble),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      return ProviderScope.containerOf(tester.element(find.byType(PetStage)));
    }

    testWidgets('气泡显示在双角色上方，且不超出舞台', (tester) async {
      final container = await mountApp(tester);
      final bubble = find.byType(PetBubbleView);
      expect(bubble, findsOneWidget, reason: 'mood 里的气泡必须被渲染');

      final vp = tester.widget<MascotStage>(find.byType(MascotStage)).controller.viewport!;
      final snap = container.read(mascotRuntimeProvider).lastSnapshot!;
      final tops = [for (final id in MascotActorId.values) vp.actorRectAt(snap.actor(id).position).top];
      final bubbleRect = tester.getRect(bubble);
      expect(bubbleRect.bottom, lessThanOrEqualTo(tops.reduce((a, b) => a < b ? a : b)), reason: '气泡必须在双角色头顶之上');
      expect(bubbleRect.left, greaterThanOrEqualTo(0));
      expect(bubbleRect.right, lessThanOrEqualTo(800));
    });

    testWidgets('点击气泡：关闭并触发 reveal', (tester) async {
      final container = await mountApp(tester);
      expect(find.byType(PetBubbleView), findsOneWidget);
      await tester.tap(find.byType(PetBubbleView));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(PetBubbleView), findsNothing, reason: '点击后气泡必须关闭');
      expect(container.read(petMoodProvider(PetScope.global)).bubble, isNull);
    });

    testWidgets('上滑气泡：关闭且不打开任何东西', (tester) async {
      await mountApp(tester);
      expect(find.byType(PetBubbleView), findsOneWidget);
      await tester.fling(find.byType(PetBubbleView), const Offset(0, -80), 900);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(PetBubbleView), findsNothing, reason: '上滑必须关闭气泡');
    });

    testWidgets('长按 A 与 B 都打开同一个菜单', (tester) async {
      await mountApp(tester, withBubble: false);
      Future<void> openMenu(String key) async {
        await tester.longPress(find.byKey(ValueKey<String>(key)));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 80));
        }
        expect(find.text('换宠物'), findsOneWidget, reason: '长按 $key 必须打开菜单');
        expect(find.text('藏起来 1 小时'), findsOneWidget);
        // 关掉表单，回到舞台。
        await tester.tapAt(const Offset(10, 10));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 80));
        }
      }

      await openMenu('mascot-a');
      await openMenu('mascot-b');
    });
  });
  group('C：窄屏初始站位（360 / 400 / 430dp）', () {
    for (final width in <double>[360, 400, 430]) {
      testWidgets('${width.toInt()}dp：两框合法、不重叠、留出气泡空间', (tester) async {
        final container = _container();
        await tester.pumpWidget(_host(container, stageWidth: width, stageHeight: 600, perchHeight: 80));
        await _settle(tester);

        final stage = tester.widget<MascotStage>(find.byType(MascotStage));
        expect(stage.controller.mode, MascotStageMode.duoReady, reason: '该宽度必须能承载双角色');
        final vp = stage.controller.viewport!;
        final runtime = container.read(mascotRuntimeProvider);
        final a = runtime.actorLogicalPosition(MascotActorId.a);
        final b = runtime.actorLogicalPosition(MascotActorId.b);

        expect(vp.pairFits(a, b), isTrue, reason: '初始站位必须通过 pairFits');
        final ra = vp.actorRectAt(a);
        final rb = vp.actorRectAt(b);
        expect(ra.overlaps(rb), isFalse, reason: '两框不得重叠');
        final gap = ra.right <= rb.left ? rb.left - ra.right : ra.left - rb.right;
        expect(gap, greaterThanOrEqualTo(MascotViewport.minPairGapPx - 1e-6), reason: '间隙至少 2px');

        // 底部优先：不能贴在活动带顶端，头顶要留得下气泡。
        expect(ra.top, greaterThan(100), reason: '角色不得贴顶，必须给气泡留空间');
        expect(rb.top, greaterThan(100));
        expect(ra.bottom, lessThanOrEqualTo(vp.physicalBounds.bottom + 1e-6));
      });
    }
  });
}
