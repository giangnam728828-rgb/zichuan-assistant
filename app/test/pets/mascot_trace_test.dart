// M3.2-A — the trace ring buffer, spans, export and frame summaries.
//
// The trace is the measurement instrument for the whole round: if it drops
// events, mis-orders them or invents durations, the baseline report is
// worthless. These tests pin the instrument, not the app behaviour.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime.dart';
import 'package:dsh_app/pets/mascot/mascot_runtime_clock.dart';
import 'package:dsh_app/pets/mascot/mascot_trace.dart';
import 'package:dsh_app/pets/mascot/mascot_viewport.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:flutter/scheduler.dart' show FrameTiming;
import 'package:flutter_test/flutter_test.dart';

FrameTiming _frame(int startUs, int buildUs, int rasterUs) => FrameTiming(
  vsyncStart: startUs,
  buildStart: startUs + 100,
  buildFinish: startUs + 100 + buildUs,
  rasterStart: startUs + 200 + buildUs,
  rasterFinish: startUs + 200 + buildUs + rasterUs,
  rasterFinishWallTime: startUs + 300 + buildUs + rasterUs,
);

class _NoopTimer implements MascotTimer {
  @override
  void cancel() {}
}

/// A real runtime with a never-firing clock, so no background tick can
/// interleave with the drag under test. Mirrors the Lab test's quiet
/// runtime, minus the widget harness.
MascotRuntime _dragRuntime() {
  final clock = MascotRuntimeClock(
    nowMs: () => DateTime.now().millisecondsSinceEpoch,
    timerFactory: (_, _) => _NoopTimer(),
  );
  final runtime = MascotRuntime.forTest(
    config: MascotWorldConfig(bounds: const Rect.fromLTWH(0, 0, 1600, 800)),
    clock: clock,
    nowMs: () => DateTime.now().millisecondsSinceEpoch,
    random: math.Random(1),
    planner: (_) => const MascotBehaviorPlan(decisions: [], nextCheckMs: null),
  );
  final vp = MascotViewport.tryCreateFromRects(
    logicalBounds: const Rect.fromLTWH(0, 0, 1600, 800),
    // 1:1 surface scale: with an 800-wide surface the 64px draw rect is
    // 128 logical wide, so the default pair placement (128 apart) touches
    // exactly and every drag is rejected for the pair gap. At 1:1 the same
    // placement leaves a 64px gap, so a short drag validates.
    physicalBounds: const Rect.fromLTWH(0, 0, 1600, 800),
    drawWidthPx: 64,
    drawHeightPx: 72,
  );
  expect(vp, isNotNull);
  runtime.bindViewport(vp);
  runtime.start();
  return runtime;
}

DragToken _startDrag(MascotRuntime runtime) {
  final started = runtime.handleDragStart(MascotActorId.a);
  expect(started, isA<DragStarted>());
  return (started as DragStarted).token;
}

void main() {
  final trace = MascotTrace.instance;

  setUp(() {
    trace.stop();
    trace.clear();
  });

  tearDown(() {
    trace.stop();
    trace.clear();
  });

  test('disabled probes return a shared no-op span and record nothing', () {
    expect(trace.enabled, isFalse);
    final a = trace.begin('drag.validate');
    final b = trace.begin('drag.validate');
    // Review fix: no Span object is allocated per disabled call.
    expect(identical(a, b), isTrue);
    a.end(data: () => {'accepted': true});
    trace.instant('pointer.sample', actor: 'a');
    expect(trace.length, 0);
    expect(trace.events, isEmpty);
  });

  test('a session records instants in order with monotonic timestamps', () {
    trace.startSession();
    trace.instant('pointer.sample', actor: 'a', data: () => {'pendingActors': 1});
    trace.instant('pointer.sample', actor: 'a', data: () => {'pendingActors': 1});
    final events = trace.events;
    expect(events.length, 2);
    expect(events[0].seq, 0);
    expect(events[1].seq, 1);
    expect(events[0].sessionId, events[1].sessionId);
    expect(events[1].tsUs, greaterThanOrEqualTo(events[0].tsUs));
    expect(events[0].name, 'pointer.sample');
    expect(events[0].actor, 'a');
    expect(events[0].data['pendingActors'], 1);
  });

  test('a span records its duration and payload', () {
    trace.startSession();
    final span = trace.begin('drag.validate', actor: 'a', generation: 3, data: () => {'phase': 'end'});
    span.end(data: () => {'accepted': true});
    final events = trace.events;
    expect(events.length, 1);
    expect(events[0].name, 'drag.validate');
    expect(events[0].durUs, isNotNull);
    expect(events[0].durUs, greaterThanOrEqualTo(0));
    expect(events[0].generation, 3);
    expect(events[0].data['phase'], 'end');
    expect(events[0].data['accepted'], true);
  });

  test('ending a span twice records it once', () {
    trace.startSession();
    final span = trace.begin('drag.validate');
    span.end();
    span.end();
    expect(trace.length, 1);
  });

  test('the ring overwrites the oldest events at capacity', () {
    trace.startSession(capacity: 4);
    for (var i = 0; i < 6; i++) {
      trace.instant('e$i');
    }
    final events = trace.events;
    expect(events.length, 4);
    expect(events.map((e) => e.name).toList(), ['e2', 'e3', 'e4', 'e5']);
    expect(events.map((e) => e.seq).toList(), [2, 3, 4, 5]);
  });

  test('the ring counts what it dropped and reports the retained range', () {
    trace.startSession(capacity: 4);
    expect(trace.totalEvents, 0);
    expect(trace.retainedEvents, 0);
    expect(trace.droppedEvents, 0);
    expect(trace.bufferOverflow, isFalse);
    expect(trace.firstRetainedSeq, isNull);
    expect(trace.lastRetainedSeq, isNull);
    for (var i = 0; i < 6; i++) {
      trace.instant('e$i');
    }
    expect(trace.totalEvents, 6);
    expect(trace.retainedEvents, 4);
    expect(trace.droppedEvents, 2);
    expect(trace.bufferOverflow, isTrue);
    expect(trace.firstRetainedSeq, 2);
    expect(trace.lastRetainedSeq, 5);
    final stats = trace.bufferStats;
    expect(stats['capacity'], 4);
    expect(stats['totalEvents'], 6);
    expect(stats['retainedEvents'], 4);
    expect(stats['droppedEvents'], 2);
    expect(stats['overflow'], true);
  });

  test('no overflow when the recording fits the ring', () {
    trace.startSession(capacity: 4);
    trace.instant('a');
    trace.instant('b');
    expect(trace.totalEvents, 2);
    expect(trace.retainedEvents, 2);
    expect(trace.droppedEvents, 0);
    expect(trace.bufferOverflow, isFalse);
    expect(trace.firstRetainedSeq, 0);
    expect(trace.lastRetainedSeq, 1);
  });

  test('starting a new session clears the old one', () {
    trace.startSession();
    trace.instant('old');
    expect(trace.length, 1);
    trace.startSession();
    expect(trace.length, 0);
    trace.instant('new');
    expect(trace.events.single.name, 'new');
  });

  test('drag-end accounting separates Stage-only time from Runtime time', () {
    // One Stage end span (5000–10000 us) with the Runtime end span nested
    // inside it (7000–9000 us). The Stage-only time is 5000 − 2000 = 3000.
    final events = [
      const MascotTraceEvent(seq: 0, sessionId: 's', tsUs: 10000, name: 'drag.end', actor: 'a', generation: 3, durUs: 5000),
      const MascotTraceEvent(seq: 1, sessionId: 's', tsUs: 9000, name: 'drag.end.runtime', generation: 3, durUs: 2000),
    ];
    final summary = summarizeDragEnds(events);
    expect(summary['count'], 1);
    expect(summary['nestedRuntime'], 1);
    expect(summary['unmatchedRuntime'], 0);
    expect((summary['stageUs'] as Map)['maxUs'], 3000);
    expect((summary['runtimeUs'] as Map)['maxUs'], 2000);
    expect((summary['wallUs'] as Map)['maxUs'], 5000);
  });

  test('drag-end accounting without a Runtime span reports Stage = wall', () {
    final events = [
      const MascotTraceEvent(seq: 0, sessionId: 's', tsUs: 10000, name: 'drag.end', actor: 'a', generation: 3, durUs: 5000),
    ];
    final summary = summarizeDragEnds(events);
    expect(summary['count'], 1);
    expect(summary['nestedRuntime'], 0);
    expect((summary['stageUs'] as Map)['maxUs'], 5000);
    expect((summary['runtimeUs'] as Map)['count'], 0);
    expect((summary['wallUs'] as Map)['maxUs'], 5000);
  });

  test('a Runtime span outside any Stage span is still reported, not hidden', () {
    final events = [
      const MascotTraceEvent(seq: 0, sessionId: 's', tsUs: 10000, name: 'drag.end', actor: 'a', generation: 3, durUs: 5000),
      // Starts before the Stage span (a different drag whose Stage span was lost).
      const MascotTraceEvent(seq: 1, sessionId: 's', tsUs: 4000, name: 'drag.end.runtime', generation: 9, durUs: 2000),
    ];
    final summary = summarizeDragEnds(events);
    expect(summary['nestedRuntime'], 0);
    expect(summary['unmatchedRuntime'], 1);
    expect((summary['runtimeUs'] as Map)['maxUs'], 2000);
    expect((summary['stageUs'] as Map)['maxUs'], 5000);
  });

  test('drag.end.runtime span covers the Snapshot publish', () {
    // Regression test for the second-round review: the Runtime span used to
    // end before _publishDragSnapshot, so the publish cost was attributed
    // to the Stage. Spans are recorded when they end, so the publish event
    // must appear in the stream BEFORE the drag span ends — and be contained
    // in it by timestamp.
    final runtime = _dragRuntime();
    final token = _startDrag(runtime);
    trace.startSession();
    final vp = runtime.viewport!;
    final at = runtime.actorLogicalPosition(MascotActorId.a);
    runtime.handleDragEnd(token, vp.toSurface(at));
    final events = trace.events;
    final endIdx = events.indexWhere((e) => e.name == 'drag.end.runtime');
    final pubIdx = events.indexWhere((e) => e.name == 'snapshot.publish');
    expect(endIdx, greaterThanOrEqualTo(0));
    expect(pubIdx, greaterThanOrEqualTo(0));
    expect(pubIdx, lessThan(endIdx));
    final end = events[endIdx];
    final pub = events[pubIdx];
    // A span event's tsUs is its END time (durUs is the length), so the
    // start is tsUs - durUs.
    final endStart = end.tsUs - (end.durUs ?? 0);
    final pubStart = pub.tsUs - (pub.durUs ?? 0);
    expect(pubStart, greaterThanOrEqualTo(endStart));
    expect(pub.tsUs, lessThanOrEqualTo(end.tsUs));
    runtime.dispose();
  });

  test('drag.update.runtime span covers the Snapshot publish', () {
    // The Runtime update span is the complete update cost (Director
    // validation + state + forced publish), not just the validation: the
    // nested `drag.validate` span (phase=update) is the validation alone.
    final runtime = _dragRuntime();
    final token = _startDrag(runtime);
    trace.startSession();
    final vp = runtime.viewport!;
    final from = runtime.actorLogicalPosition(MascotActorId.a);
    runtime.handleDragUpdate(token, vp.toSurface(from + const Offset(20, 0)));
    final events = trace.events;
    final update = events.where((e) => e.name == 'drag.update.runtime').toList();
    expect(update, hasLength(1));
    expect(update.first.data['accepted'], isTrue);
    final updateIdx = events.indexWhere((e) => e.name == 'drag.update.runtime');
    final pubIdx = events.indexWhere((e) => e.name == 'snapshot.publish');
    expect(pubIdx, greaterThanOrEqualTo(0));
    expect(pubIdx, lessThan(updateIdx));
    final span = events[updateIdx];
    final pub = events[pubIdx];
    final spanStart = span.tsUs - (span.durUs ?? 0);
    final pubStart = pub.tsUs - (pub.durUs ?? 0);
    expect(pubStart, greaterThanOrEqualTo(spanStart));
    expect(pub.tsUs, lessThanOrEqualTo(span.tsUs));
    runtime.dispose();
  });

  test('a rejected drag update records accepted=false and publishes nothing', () {
    final runtime = _dragRuntime();
    final token = _startDrag(runtime);
    // End the drag first: the session is gone, so the next update is rejected.
    final vp = runtime.viewport!;
    final at = runtime.actorLogicalPosition(MascotActorId.a);
    runtime.handleDragEnd(token, vp.toSurface(at));
    trace.stop();
    trace.clear();
    trace.startSession();
    runtime.handleDragUpdate(token, vp.toSurface(at + const Offset(20, 0)));
    final events = trace.events;
    final update = events.where((e) => e.name == 'drag.update.runtime').toList();
    expect(update, hasLength(1));
    expect(update.first.data['accepted'], isFalse);
    expect(events.where((e) => e.name == 'snapshot.publish'), isEmpty);
    runtime.dispose();
  });

  test('lastWhere finds the newest matching event without copying', () {
    trace.startSession();
    trace.instant('clip.frame', actor: 'a', data: () => {'index': 0});
    trace.instant('clip.frame', actor: 'b', data: () => {'index': 1});
    trace.instant('clip.frame', actor: 'a', data: () => {'index': 2});
    final lastA = trace.lastWhere('clip.frame', actor: 'a');
    expect(lastA, isNotNull);
    expect(lastA!.data['index'], 2);
    expect(trace.lastWhere('clip.frame', actor: 'b')!.data['index'], 1);
    expect(trace.lastWhere('no.such.event'), isNull);
  });

  test('percentiles are exact on a sorted list', () {
    expect(mascotPercentile([], 0.5), 0);
    expect(mascotPercentile([10], 0.5), 10);
    expect(mascotPercentile([10, 20, 30, 40], 0.5), 30);
    expect(mascotPercentile([10, 20, 30, 40], 0.95), 40);
    expect(mascotPercentile([10, 20, 30, 40], 0.99), 40);
  });

  test('frame timings summarize into p50/p95/p99 and over-budget counts', () {
    final timings = MascotFrameTimings();
    expect(timings.summarize(budgetUs: 16666), {'frames': 0});
    timings.add(_frame(0, 2000, 3000));
    timings.add(_frame(20000, 4000, 5000));
    timings.add(_frame(40000, 20000, 20000));
    final summary = timings.summarize(budgetUs: 16666);
    expect(summary['frames'], 3);
    // Total spans: 5200, 9200, 40200 — one is over the 16666 us budget.
    expect(summary['overBudget'], 1);
    final build = summary['buildUs'] as Map;
    expect(build['p50'], 4000);
    expect(build['p95'], 20000);
    final raster = summary['rasterUs'] as Map;
    expect(raster['p50'], 5000);
  });

  test('frame timings are capped and the drop is counted, not hidden', () {
    final timings = MascotFrameTimings();
    final n = MascotFrameTimings.maxFrames + 5;
    for (var i = 0; i < n; i++) {
      timings.add(_frame(i * 16000, 1000 + i, 1000));
    }
    expect(timings.length, MascotFrameTimings.maxFrames);
    expect(timings.droppedFrames, 5);
    final summary = timings.summarize(budgetUs: 16666);
    expect(summary['frames'], MascotFrameTimings.maxFrames);
    expect(summary['capacity'], MascotFrameTimings.maxFrames);
    expect(summary['droppedFrames'], 5);
    // Oldest-first order survives the ring: the first retained frame is #5.
    expect(timings.frames.first.buildDuration.inMicroseconds, 1005);
  });

  test('JSON export carries metadata, summary, frames, buffer and events', () {
    trace.startSession();
    trace.instant('drag.end', actor: 'a', data: () => {'pendingExisted': true});
    final json = MascotTraceExport.toJsonString(
      events: trace.events,
      frameSummary: const {'frames': 0},
      metadata: const {'gitSha': 'abc', 'deviceModel': 'v2502a'},
      summary: const {'scenario': 'unit'},
      buffer: trace.bufferStats,
    );
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    expect(decoded['format'], 'mascot-lab-trace/1');
    expect((decoded['metadata'] as Map)['gitSha'], 'abc');
    expect((decoded['summary'] as Map)['scenario'], 'unit');
    final buffer = decoded['buffer'] as Map;
    expect(buffer['overflow'], false);
    expect(buffer['totalEvents'], 1);
    expect(buffer['retainedEvents'], 1);
    expect(buffer['droppedEvents'], 0);
    final events = decoded['events'] as List;
    expect(events.length, 1);
    expect((events[0] as Map)['name'], 'drag.end');
    expect(((events[0] as Map)['data'] as Map)['pendingExisted'], true);
  });

  test('JSON export states an overflow explicitly when the ring overwrote', () {
    trace.startSession(capacity: 2);
    trace.instant('a');
    trace.instant('b');
    trace.instant('c');
    final json = MascotTraceExport.toJsonString(
      events: trace.events,
      frameSummary: const {'frames': 0},
      metadata: const {},
      summary: const {},
      buffer: trace.bufferStats,
    );
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    final buffer = decoded['buffer'] as Map;
    expect(buffer['overflow'], true);
    expect(buffer['totalEvents'], 3);
    expect(buffer['retainedEvents'], 2);
    expect(buffer['droppedEvents'], 1);
    expect(buffer['firstRetainedSeq'], 1);
    expect(buffer['lastRetainedSeq'], 2);
    expect((decoded['events'] as List).length, 2);
  });

  test('CSV export has a header and one row per event', () {
    trace.startSession();
    trace.instant('a', actor: 'a');
    trace.instant('b', actor: 'b', data: () => {'x': 1});
    final csv = MascotTraceExport.toCsv(trace.events);
    final lines = csv.trim().split('\n');
    expect(lines[0], 'seq,session,tsUs,frameTsUs,name,actor,generation,durUs,data');
    expect(lines.length, 3);
    expect(lines[1], contains(',a,a,,'));
    expect(lines[2], contains(',b,b,,'));
  });
}
