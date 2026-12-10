// MASCOT-03 舞台接线测试：真实 Q 角色、Ticker 驱动、A/B 独立时间线、
// 暂停/后台/TickerMode、命中区域与 viewport 重绑。
//
// 用一个最小的舞台宿主（PerchRegistry + PetStageController + MascotStage），
// 不走 PetStage，以便注入固定时钟和已解析的 manifest。
import 'dart:io';

import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_provider.dart';
import 'package:dsh_app/pets/mascot/q_sequence_animation.dart';
import 'package:dsh_app/ui/pets/mascot_stage.dart';
import 'package:dsh_app/ui/pets/pet_perch.dart';
import 'package:dsh_app/ui/pets/q_mascot_actor_renderer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

late QAnimationLibrary library;

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
  await tester.pump();
}

Widget harness(
  ProviderContainer container, {
  required int Function() clock,
  double width = 800,
  double height = 600,
  bool tickerEnabled = true,
}) => UncontrolledProviderScope(
  container: container,
  child: MaterialApp(
    home: Scaffold(
      body: TickerMode(
        enabled: tickerEnabled,
        child: _Harness(clock: clock, width: width, height: height),
      ),
    ),
  ),
);

class _Harness extends StatefulWidget {
  const _Harness({required this.clock, required this.width, required this.height});

  final int Function() clock;
  final double width;
  final double height;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  final PerchRegistry _registry = PerchRegistry();
  final GlobalKey _key = GlobalKey();
  late final PetStageController _controller;

  @override
  void initState() {
    super.initState();
    _controller = PetStageController(
      registry: _registry,
      stageBox: () {
        final object = _key.currentContext?.findRenderObject();
        return object is RenderBox ? object : null;
      },
      logicalBounds: const Rect.fromLTWH(0, 0, 1600, 800),
    )..attach();
  }

  @override
  void dispose() {
    _controller.dispose();
    _registry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PetPerchScope(
    registry: _registry,
    child: SizedBox(
      key: _key,
      width: widget.width,
      height: widget.height,
      child: Stack(
        children: [
          Column(
            children: [
              const Expanded(child: SizedBox.expand()),
              PetPerch(kind: PerchKind.composer, child: SizedBox(height: 80, width: double.infinity)),
            ],
          ),
          Positioned.fill(
            child: MascotStage(controller: _controller, library: library, clock: widget.clock, warmup: false),
          ),
        ],
      ),
    ),
  );
}

ProviderContainer container() {
  final c = ProviderContainer();
  addTearDown(c.dispose);
  return c;
}

MascotStageState stageOf(WidgetTester tester) => tester.state<MascotStageState>(find.byType(MascotStage));

void main() {
  setUpAll(() {
    library = QAnimationLibrary.parse(File('assets/pets/zichuan-q/manifest.json').readAsStringSync());
  });

  testWidgets('real Q art replaces the placeholder: PNG, canvas and hit bounds', (tester) async {
    var now = 1000;
    final c = container();
    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);

    final stage = stageOf(tester);
    expect(stage.mode, MascotStageMode.duoReady);
    expect(stage.library, isNotNull);
    for (final id in MascotActorId.values) {
      final frame = stage.frameOf(id);
      expect(frame, isNotNull, reason: '$id must have a Q frame');
      expect(frame!.frame.asset, startsWith('assets/pets/zichuan-q-${id.name}/idle_breathe/'));
      final image = tester.widgetList<Image>(find.byType(Image)).where((i) {
        final provider = i.image;
        return provider is AssetImage && provider.assetName == frame.frame.asset;
      });
      expect(image, isNotEmpty, reason: '真实 PNG 必须被 Image.asset 加载');
    }

    // 640:720 canvas, not the old 56×72 placeholder.
    final rectA = tester.getRect(find.byKey(const ValueKey<String>('mascot-a')));
    expect(rectA.width / rectA.height, closeTo(640 / 720, 1e-9));
    expect(rectA.height, closeTo(kQMascotCanvasHeight, 1e-9));
    expect(kQMascotCanvasWidth, closeTo(640 / 720 * kQMascotCanvasHeight, 1e-9));
  });

  testWidgets('idle_breathe advances over time for both actors', (tester) async {
    var now = 1000;
    final c = container();
    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);
    final stage = stageOf(tester);
    expect(stage.frameOf(MascotActorId.a)!.index, 0);

    now += 200;
    await tester.pump(const Duration(milliseconds: 200));
    expect(stage.frameOf(MascotActorId.a)!.index, 1);
    expect(stage.frameOf(MascotActorId.b)!.index, 1);

    now += 200;
    await tester.pump(const Duration(milliseconds: 200));
    expect(stage.frameOf(MascotActorId.a)!.index, 2);
    expect(stage.frameOf(MascotActorId.b)!.index, 2);
  });

  testWidgets('tapping A plays tap; a canvas corner tap passes through and plays nothing', (tester) async {
    var now = 1000;
    final c = container();
    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);
    final stage = stageOf(tester);
    final rectA = tester.getRect(find.byKey(const ValueKey<String>('mascot-a')));
    final hit = library.hitBoundsOf(MascotActorId.a)!;
    final scale = rectA.width / 640;

    // Body centre (inside hitBounds).
    await tester.tapAt(rectA.topLeft + Offset((hit[0] + hit[2] / 2) * scale, (hit[1] + hit[3] / 2) * scale));
    await tester.pump();
    expect(stage.frameOf(MascotActorId.a)!.actionId, 'tap');
    expect(stage.frameOf(MascotActorId.b)!.actionId, isNot('tap'), reason: '点 A 不能误触 B');

    // Finish the tap, then tap a transparent canvas corner.
    now += 400;
    await tester.pump(const Duration(milliseconds: 400));
    expect(stage.frameOf(MascotActorId.a)!.actionId, 'idle_breathe');
    await tester.tapAt(rectA.topLeft + const Offset(2, 2));
    await tester.pump();
    expect(stage.frameOf(MascotActorId.a)!.actionId, 'idle_breathe', reason: '透明角不触发角色');
  });

  testWidgets('dragging A does not reset B’s clip or timeline', (tester) async {
    var now = 1000;
    final c = container();
    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);
    final stage = stageOf(tester);

    now += 200;
    await tester.pump(const Duration(milliseconds: 200));
    final before = stage.frameOf(MascotActorId.b)!;
    expect(before.index, 1);

    final rectA = tester.getRect(find.byKey(const ValueKey<String>('mascot-a')));
    await tester.dragFrom(rectA.center, const Offset(-40, 0));
    await tester.pump();
    await settle(tester);

    final after = stage.frameOf(MascotActorId.b)!;
    expect(identical(before.clip, after.clip), isTrue, reason: 'B 的 clip 不能被 A 的拖动重建');
    expect(after.index, greaterThanOrEqualTo(before.index), reason: 'B 的时间线继续，不回 0 重播');
    expect(stage.frameOf(MascotActorId.a)!.actionId, anyOf('drag_lift', 'drag_land', 'idle_breathe'));
  });

  testWidgets('pausing the app freezes frames; resuming continues from the same frame', (tester) async {
    var now = 1000;
    final c = container();
    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);
    final stage = stageOf(tester);
    now += 200;
    await tester.pump(const Duration(milliseconds: 200));
    final index = stage.frameOf(MascotActorId.a)!.index;
    expect(index, 1);

    // 合法的状态机路径：resumed → inactive → hidden → paused。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    now += 800;
    await tester.pump(const Duration(milliseconds: 800));
    expect(stage.frameOf(MascotActorId.a)!.index, index, reason: '后台不得推进帧');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    now += 200;
    await tester.pump(const Duration(milliseconds: 200));
    expect(stage.frameOf(MascotActorId.a)!.index, index + 1, reason: '恢复从冻结帧继续，不跳帧');
  });

  testWidgets('TickerMode off freezes frames and resumes without replaying', (tester) async {
    var now = 1000;
    final c = container();
    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);
    final stage = stageOf(tester);
    expect(stage.frameOf(MascotActorId.a)!.index, 0);

    await tester.pumpWidget(harness(c, clock: () => now, tickerEnabled: false));
    await tester.pump();
    now += 600;
    await tester.pump(const Duration(milliseconds: 600));
    expect(stage.frameOf(MascotActorId.a)!.index, 0, reason: '不可见时不推进');

    await tester.pumpWidget(harness(c, clock: () => now));
    await tester.pump();
    now += 200;
    await tester.pump(const Duration(milliseconds: 200));
    expect(stage.frameOf(MascotActorId.a)!.index, 1, reason: '恢复后继续，不重播');
  });

  testWidgets('removing the stage leaves no ticker or runtime lease behind', (tester) async {
    var now = 1000;
    final c = container();
    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);
    final runtime = c.read(mascotRuntimeProvider);
    expect(runtime.isRunning, isTrue);

    await tester.pumpWidget(
      UncontrolledProviderScope(container: c, child: const MaterialApp(home: Scaffold(body: SizedBox()))),
    );
    await tester.pump();
    expect(runtime.isRunning, isFalse);
    expect(tester.binding.transientCallbackCount, 0, reason: 'Ticker 必须释放');
  });

  testWidgets('a viewport resize keeps the pair identity instead of resetting to centre', (tester) async {
    var now = 1000;
    final c = container();
    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);
    final runtime = c.read(mascotRuntimeProvider);
    final before = runtime.actorLogicalPosition(MascotActorId.a);

    await tester.pumpWidget(harness(c, clock: () => now, height: 560));
    await settle(tester);
    final after = runtime.actorLogicalPosition(MascotActorId.a);
    expect((after.dx - before.dx).abs(), lessThan(80), reason: '不能跳回逻辑中心');
    expect(runtime.isRunning, isTrue);
    expect(stageOf(tester).mode, MascotStageMode.duoReady);
  });

  testWidgets('the release-safe duo gate stays off by default (MascotStage not mounted)', (tester) async {
    final c = container();
    // No --dart-define=mascotDuo in the test build.
    expect(c.read(mascotDuoEnabledProvider), isFalse);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: c, child: const MaterialApp(home: Scaffold(body: SizedBox()))),
    );
    expect(find.byType(MascotStage), findsNothing);
  });
}
