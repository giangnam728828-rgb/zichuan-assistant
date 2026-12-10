// M3.2-A — the trace ring buffer, spans, export and frame summaries.
//
// The trace is the measurement instrument for the whole round: if it drops
// events, mis-orders them or invents durations, the baseline report is
// worthless. These tests pin the instrument, not the app behaviour.
import 'dart:convert';

import 'package:dsh_app/pets/mascot/mascot_trace.dart';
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

  test('disabled probes record nothing', () {
    expect(trace.enabled, isFalse);
    trace.instant('pointer.sample', actor: 'a');
    trace.begin('drag.validate').end();
    expect(trace.length, 0);
    expect(trace.events, isEmpty);
  });

  test('a session records instants in order with monotonic timestamps', () {
    trace.startSession();
    trace.instant('pointer.sample', actor: 'a', data: {'pendingActors': 1});
    trace.instant('pointer.sample', actor: 'a', data: {'pendingActors': 1});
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
    final span = trace.begin('drag.validate', actor: 'a', generation: 3, data: {'phase': 'end'});
    span.end(data: {'accepted': true});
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

  test('starting a new session clears the old one', () {
    trace.startSession();
    trace.instant('old');
    expect(trace.length, 1);
    trace.startSession();
    expect(trace.length, 0);
    trace.instant('new');
    expect(trace.events.single.name, 'new');
  });

  test('lastWhere finds the newest matching event without copying', () {
    trace.startSession();
    trace.instant('clip.frame', actor: 'a', data: {'index': 0});
    trace.instant('clip.frame', actor: 'b', data: {'index': 1});
    trace.instant('clip.frame', actor: 'a', data: {'index': 2});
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

  test('JSON export carries metadata, summary, frames and events', () {
    trace.startSession();
    trace.instant('drag.end', actor: 'a', data: {'pendingExisted': true});
    final json = MascotTraceExport.toJsonString(
      events: trace.events,
      frameSummary: const {'frames': 0},
      metadata: const {'gitSha': 'abc', 'deviceModel': 'v2502a'},
      summary: const {'scenario': 'unit'},
    );
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    expect(decoded['format'], 'mascot-lab-trace/1');
    expect((decoded['metadata'] as Map)['gitSha'], 'abc');
    expect((decoded['summary'] as Map)['scenario'], 'unit');
    final events = decoded['events'] as List;
    expect(events.length, 1);
    expect((events[0] as Map)['name'], 'drag.end');
    expect(((events[0] as Map)['data'] as Map)['pendingExisted'], true);
  });

  test('CSV export has a header and one row per event', () {
    trace.startSession();
    trace.instant('a', actor: 'a');
    trace.instant('b', actor: 'b', data: {'x': 1});
    final csv = MascotTraceExport.toCsv(trace.events);
    final lines = csv.trim().split('\n');
    expect(lines[0], 'seq,session,tsUs,frameTsUs,name,actor,generation,durUs,data');
    expect(lines.length, 3);
    expect(lines[1], contains(',a,a,,'));
    expect(lines[2], contains(',b,b,,'));
  });
}
