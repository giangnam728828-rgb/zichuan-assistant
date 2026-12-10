// M3.2-A — the Mascot Lab page: mode switching, the action inspector, and
// the end-to-end synthetic-drag scenario.
//
// The Lab is a measurement instrument, so these tests pin its wiring: the
// mode switch must really hide the other actor (no decode, no raster), the
// inspector must only offer clips the Manifest actually has, and a preset
// scenario must drive the real gesture path and leave trace events behind.
// The full 5 s scenarios are exercised on the device; the test runs the
// short pending-release scenario to prove the path works.
import 'dart:io';
import 'dart:math' as math;

import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_clock.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_provider.dart';
import 'package:dsh_app/pets/mascot/mascot_trace.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:dsh_app/pets/mascot/q_sequence_animation.dart';
import 'package:dsh_app/ui/pets/mascot_lab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

late QAnimationLibrary library;

class _NoopTimer implements MascotTimer {
  @override
  void cancel() {}
}

/// A runtime that never plans anything: the actors stand still, so the test
/// is deterministic and the drag is the only thing that moves them.
MascotRuntime quietRuntime() {
  final clock = MascotRuntimeClock(
    nowMs: () => DateTime.now().millisecondsSinceEpoch,
    timerFactory: (_, _) => _NoopTimer(),
  );
  return MascotRuntime.forTest(
    config: MascotWorldConfig(bounds: const Rect.fromLTWH(0, 0, 1600, 800)),
    clock: clock,
    nowMs: () => DateTime.now().millisecondsSinceEpoch,
    random: math.Random(1),
    planner: (_) => const MascotBehaviorPlan(decisions: [], nextCheckMs: null),
  );
}

Future<void> pumpLab(WidgetTester tester, MascotRuntime runtime) async {
  // A tall surface: the stage card is pinned at the top and the ListView
  // below it is only ~90 px tall at the default 800x600 size, so the
  // inspector / scenario buttons end up off-screen and untappable. 1800 px
  // keeps the scenario buttons on screen too.
  tester.view.physicalSize = const Size(800, 1800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final container = ProviderContainer(overrides: [mascotRuntimeProvider.overrideWithValue(runtime)]);
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: MascotLabPage()),
    ),
  );
  // The page loads the manifest through the real asset channel, and that
  // response only arrives on real async — the test's fake clock never
  // delivers it, so flush real time first or the stage never mounts.
  // 500 ms leaves room for the fresh (uncached) read plus its UTF-8 decode.
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
  });
  // Let the stage lay out, the perch register, and the runtime seed the pair.
  await tester.pump(const Duration(milliseconds: 16));
  await tester.pump(const Duration(milliseconds: 16));
  await tester.pump(const Duration(milliseconds: 100));
  // One more frame so the first snapshot's setState renders the actors.
  await tester.pump(const Duration(milliseconds: 16));
}

void main() {
  setUpAll(() {
    library = QAnimationLibrary.parse(File('assets/pets/zichuan-q/manifest.json').readAsStringSync());
  });

  setUp(() {
    MascotTrace.instance.stop();
    MascotTrace.instance.clear();
  });

  tearDown(() {
    MascotTrace.instance.stop();
    MascotTrace.instance.clear();
  });

  testWidgets('the Lab page renders with both actors', (tester) async {
    await pumpLab(tester, quietRuntime());
    expect(find.text('Mascot Lab（内部）'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('mascot-a')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('mascot-b')), findsOneWidget);
    expect(find.textContaining('未实现'), findsOneWidget);
    expect(find.textContaining('drag_hold'), findsOneWidget);
  });

  testWidgets('A-only mode hides B and B-only hides A', (tester) async {
    await pumpLab(tester, quietRuntime());
    await tester.tap(find.text('A 单独'));
    // The mode switch rebuilds the stage; give it a few frames to settle.
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byKey(const ValueKey<String>('mascot-a')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('mascot-b')), findsNothing);
    // Render-only comparison: B's render layer is hidden, but B still runs
    // in the Runtime — its diagnostics row is still there.
    await tester.scrollUntilVisible(find.textContaining('B ·'), 200);
    expect(find.textContaining('B ·'), findsWidgets);

    await tester.tap(find.text('B 单独'));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byKey(const ValueKey<String>('mascot-a')), findsNothing);
    expect(find.byKey(const ValueKey<String>('mascot-b')), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('A ·'), 200);
    expect(find.textContaining('A ·'), findsWidgets);

    await tester.tap(find.text('A+B 同时'));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byKey(const ValueKey<String>('mascot-a')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('mascot-b')), findsOneWidget);
  });

  int frameIndexOf(WidgetTester tester) {
    final text = tester.widget<Text>(find.textContaining(RegExp(r'帧：\d+/')).first).data!;
    return int.parse(RegExp(r'帧：(\d+)/').firstMatch(text)!.group(1)!);
  }

  testWidgets('the inspector steps one frame at a time while paused', (tester) async {
    await pumpLab(tester, quietRuntime());
    // The A inspector defaults to idle_breathe and starts playing. (The
    // tall surface in pumpLab keeps the inspector on screen, so no scroll
    // is needed — and scrollUntilVisible cannot be used here anyway, since
    // 'idle_breathe' matches several widgets: two dropdowns, two clip lines.)
    expect(find.textContaining('idle_breathe'), findsWidgets);
    await tester.scrollUntilVisible(find.text('暂停').first, 200);
    // Pause first so the ticker cannot advance the frame on its own.
    await tester.tap(find.text('暂停').first);
    await tester.pump();
    final before = frameIndexOf(tester);
    await tester.tap(find.text('单帧 ▶').first);
    await tester.pump();
    final after = frameIndexOf(tester);
    // One frame forward (or a wrap back to 1 at the end of a loop).
    expect(after == before + 1 || after == 1, isTrue, reason: 'before=$before after=$after');
    // Step back returns to the frame we started from.
    await tester.tap(find.text('◀ 单帧').first);
    await tester.pump();
    expect(frameIndexOf(tester), before);
  });

  testWidgets('the pending-release scenario drives the real gesture path', (tester) async {
    final runtime = quietRuntime();
    await pumpLab(tester, runtime);
    // Trace starts empty; the scenario records into it.
    expect(MascotTrace.instance.length, 0);
    await tester.scrollUntilVisible(find.text('A 带 pending 松手'), 200);
    await tester.tap(find.text('A 带 pending 松手'));
    // Drive fake time forward in 16 ms frames until the scenario finishes
    // (2 s drag + 1 s still) or the pump budget runs out.
    var done = false;
    for (var i = 0; i < 400 && !done; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      done = find.textContaining('完成：A 带 pending 松手').evaluate().isNotEmpty;
    }
    expect(done, isTrue, reason: 'the scenario must finish within the pump budget');
    final events = MascotTrace.instance.events;
    // The drag really happened: pointer samples, a flush, a drag end with a
    // pending sample at release (the H1 condition), and frame timings.
    expect(events.where((e) => e.name == 'pointer.sample').length, greaterThan(10));
    // Review fix (item 1): Stage and Runtime end events are separate names,
    // exactly one each, with their own fields.
    expect(events.where((e) => e.name == 'drag.end').length, 1);
    expect(events.where((e) => e.name == 'drag.end.runtime').length, 1);
    final end = events.firstWhere((e) => e.name == 'drag.end');
    expect(end.data['pendingExisted'], isTrue);
    final runtimeEnd = events.firstWhere((e) => e.name == 'drag.end.runtime');
    expect(runtimeEnd.data['sessionMatched'], isTrue);
    // The Runtime internal time must not be mixed into the Stage total:
    // Stage-only = Stage span minus the nested Runtime span.
    final dragEnds = summarizeDragEnds(events);
    expect(dragEnds['nestedRuntime'], 1);
    expect((dragEnds['stageUs'] as Map)['maxUs'], end.durUs! - runtimeEnd.durUs!);
    expect((dragEnds['runtimeUs'] as Map)['maxUs'], runtimeEnd.durUs!);
    expect(events.where((e) => e.name == 'drag.validate').length, greaterThanOrEqualTo(1));
  });
}
