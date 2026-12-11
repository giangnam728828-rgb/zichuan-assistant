// M3.1 §1.1 / §1.2 — stage motion and drag cadence.
//
// Uses a runtime with a fake clock and a deterministic planner, so the move
// spec, the tick and the renderer all share one time base.
import 'dart:io';
import 'dart:math' as math;

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_clock.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_provider.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:dsh_app/pets/mascot/q_sequence_animation.dart';
import 'package:dsh_app/ui/pets/mascot_stage.dart';
import 'package:dsh_app/ui/pets/pet_perch.dart';
import 'package:dsh_app/ui/pets/q_mascot_actor_renderer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

late QAnimationLibrary library;

class _NoopTimer implements MascotTimer {
  @override
  void cancel() {}
}

/// A runtime that moves A once, then stays quiet.
MascotRuntime runtimeWithMove({required int Function() now, required Offset target}) {
  var planned = false;
  final clock = MascotRuntimeClock(nowMs: now, timerFactory: (_, _) => _NoopTimer());
  return MascotRuntime.forTest(
    config: MascotWorldConfig(bounds: const Rect.fromLTWH(0, 0, 1600, 800)),
    clock: clock,
    nowMs: now,
    random: math.Random(1),
    planner: (ctx) {
      if (planned) return const MascotBehaviorPlan(decisions: [], nextCheckMs: null);
      planned = true;
      return MascotBehaviorPlan(
        decisions: [
          MascotDecision(
            actor: MascotActorId.a,
            targetPosition: target,
            action: MascotActions.moveWalk,
            facing: MascotFacing.right,
            state: MascotActorState.moving,
            markActionTime: true,
          ),
        ],
        nextCheckMs: null,
      );
    },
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
    home: Scaffold(
      body: _Harness(clock: clock),
    ),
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
              PetPerch(kind: PerchKind.composer, child: SizedBox(height: 80, width: double.infinity)),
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

Rect canvasRectOf(WidgetTester tester, MascotActorId id) =>
    tester.getRect(find.byKey(ValueKey<String>('mascot-${id.name}')));

void main() {
  setUpAll(() {
    library = QAnimationLibrary.parse(File('assets/pets/zichuan-q/manifest.json').readAsStringSync());
  });

  testWidgets('a walking actor is drawn between its endpoints, not at the sparse tick position', (tester) async {
    var now = 100000;
    final runtime = runtimeWithMove(now: () => now, target: const Offset(1100, 760));
    final c = ProviderContainer(overrides: [mascotRuntimeProvider.overrideWithValue(runtime)]);
    addTearDown(c.dispose);

    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);
    final stage = stageOf(tester);
    final move = runtime.actorMovement(MascotActorId.a);
    expect(move, isNotNull, reason: 'planner must have started a walk');

    final mid = move!.departMs + ((move.etaMs - move.departMs) * 0.5).round();
    now = mid;
    await tester.pump(const Duration(milliseconds: 16));

    final expected = move.positionAt(mid);
    expect(stage.visualPositionOf(MascotActorId.a), expected);
    // Not standing at either endpoint.
    expect((stage.visualPositionOf(MascotActorId.a) - move.from).distance, greaterThan(10));
    expect((stage.visualPositionOf(MascotActorId.a) - move.to).distance, greaterThan(10));

    // The same position reaches the picture through the viewport.
    final vp = stage.viewport!;
    final rect = canvasRectOf(tester, MascotActorId.a);
    final layout = QMascotLayout.atFoot(foot: vp.toSurface(expected), canvas: library.canvas, anchor: library.anchor);
    expect(rect.left, closeTo(layout.rect.left, 0.01));
    expect(rect.top, closeTo(layout.rect.top, 0.01));
  });

  testWidgets('arrival lands exactly on the target and never jumps back', (tester) async {
    var now = 200000;
    final runtime = runtimeWithMove(now: () => now, target: const Offset(1000, 700));
    final c = ProviderContainer(overrides: [mascotRuntimeProvider.overrideWithValue(runtime)]);
    addTearDown(c.dispose);
    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);
    final stage = stageOf(tester);
    final move = runtime.actorMovement(MascotActorId.a)!;

    var lastX = double.negativeInfinity;
    for (var t = move.departMs; t <= move.etaMs; t += 1000) {
      now = t;
      await tester.pump(const Duration(milliseconds: 16));
      final x = stage.visualPositionOf(MascotActorId.a).dx;
      expect(x, greaterThanOrEqualTo(lastX - 0.001), reason: 'walking must not jump backwards at $t');
      lastX = x;
    }
    now = move.etaMs;
    await tester.pump(const Duration(milliseconds: 16));
    expect(stage.visualPositionOf(MascotActorId.a), move.to);

    now = move.etaMs + 5000;
    await tester.pump(const Duration(milliseconds: 16));
    expect(stage.visualPositionOf(MascotActorId.a), move.to, reason: 'no overshoot after arrival');
  });

  testWidgets('grabbing a walking actor starts from the frame the user sees', (tester) async {
    var now = 300000;
    final runtime = runtimeWithMove(now: () => now, target: const Offset(1050, 700));
    final c = ProviderContainer(overrides: [mascotRuntimeProvider.overrideWithValue(runtime)]);
    addTearDown(c.dispose);
    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);
    final stage = stageOf(tester);
    final move = runtime.actorMovement(MascotActorId.a)!;
    now = move.departMs + ((move.etaMs - move.departMs) * 0.5).round();
    await tester.pump(const Duration(milliseconds: 16));
    final before = stage.visualPositionOf(MascotActorId.a);
    final beforeB = stage.visualPositionOf(MascotActorId.b);

    final rect = canvasRectOf(tester, MascotActorId.a);
    final grab = Offset(rect.center.dx, rect.center.dy + 10);
    final gesture = await tester.startGesture(grab);
    await gesture.moveBy(const Offset(0, -30));
    await tester.pump(const Duration(milliseconds: 16));
    final after = stage.visualPositionOf(MascotActorId.a);
    expect((after - before).distance, lessThan(80), reason: 'follows the finger, not a teleport');
    expect((after - move.from).distance, greaterThan(100), reason: 'must not snap back to the move start');
    await gesture.up();
    await tester.pump();

    // A's excursion must not move B at all.
    expect(stage.visualPositionOf(MascotActorId.b), beforeB);
  });

  testWidgets('a five-second drag follows the finger without queueing samples', (tester) async {
    var now = 500000;
    final runtime = runtimeWithMove(now: () => now, target: const Offset(1050, 700));
    final c = ProviderContainer(overrides: [mascotRuntimeProvider.overrideWithValue(runtime)]);
    addTearDown(c.dispose);
    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);
    final stage = stageOf(tester);
    final rect = canvasRectOf(tester, MascotActorId.a);
    final gesture = await tester.startGesture(Offset(rect.center.dx, rect.center.dy + 10));
    await gesture.moveBy(const Offset(0, -30));
    await tester.pump(const Duration(milliseconds: 16));

    var maxPending = 0;
    for (var frame = 0; frame < 300; frame++) {
      // Two pointer samples per vsync, as a 120 Hz digitizer on a 60 Hz frame.
      await gesture.moveBy(const Offset(1, 0));
      await gesture.moveBy(const Offset(1, 0));
      maxPending = math.max(maxPending, stage.pendingDragUpdates);
      now += 16;
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(maxPending, lessThanOrEqualTo(1), reason: 'pointer events must never pile up');
    expect(stage.pendingDragUpdates, 0);
    expect((stage.visualPositionOf(MascotActorId.a) - stage.visualPositionOf(MascotActorId.b)).distance,
        greaterThan(50), reason: 'A must stay clear of B during the whole drag');
    await gesture.up();
    await tester.pump();
  });

  testWidgets('a pointer burst keeps only the newest sample and is consumed once per frame', (tester) async {
    var now = 400000;
    final runtime = runtimeWithMove(now: () => now, target: const Offset(1050, 700));
    final c = ProviderContainer(overrides: [mascotRuntimeProvider.overrideWithValue(runtime)]);
    addTearDown(c.dispose);
    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);
    final stage = stageOf(tester);
    final rect = canvasRectOf(tester, MascotActorId.a);
    final gesture = await tester.startGesture(Offset(rect.center.dx, rect.center.dy + 10));
    await gesture.moveBy(const Offset(0, -30));
    await tester.pump(const Duration(milliseconds: 16));
    expect(stage.pendingDragUpdates, 0, reason: 'the trigger frame already consumed its sample');

    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(6, 0));
    }
    expect(stage.pendingDragUpdates, 1, reason: 'a burst must collapse to one pending sample');

    final before = stage.visualPositionOf(MascotActorId.a);
    await tester.pump(const Duration(milliseconds: 16));
    final after = stage.visualPositionOf(MascotActorId.a);
    expect(stage.pendingDragUpdates, 0);
    expect((after - before).distance, greaterThan(10), reason: 'the newest sample must move the actor');
    await gesture.up();
    await tester.pump();
  });

  testWidgets('P0: a frame runs exactly one visual pass, however many samples it merged', (tester) async {
    var now = 600000;
    final runtime = runtimeWithMove(now: () => now, target: const Offset(1050, 700));
    final c = ProviderContainer(overrides: [mascotRuntimeProvider.overrideWithValue(runtime)]);
    addTearDown(c.dispose);
    await tester.pumpWidget(harness(c, clock: () => now));
    await settle(tester);
    final stage = stageOf(tester);
    final rect = canvasRectOf(tester, MascotActorId.a);
    final gesture = await tester.startGesture(Offset(rect.center.dx, rect.center.dy + 10));
    await gesture.moveBy(const Offset(0, -30));
    await tester.pump(const Duration(milliseconds: 16));

    final passesBefore = stage.visualPasses;
    final posBefore = stage.visualPositionOf(MascotActorId.a);
    // Four pointer samples inside one vsync: merged into one, rendered once.
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(const Offset(4, 0));
    }
    now += 16;
    await tester.pump(const Duration(milliseconds: 16));

    expect(stage.visualPasses - passesBefore, lessThanOrEqualTo(1),
        reason: 'P0 D1: 一帧最多一次视觉 pass（旧实现每个快照都会再跑一遍）');
    expect(stage.visualPositionOf(MascotActorId.a), isNot(posBefore),
        reason: '合并后的最新采样必须仍然到达画面');
    expect(stage.pendingDragUpdates, 0);
    await gesture.up();
    await tester.pump();
  });
}
