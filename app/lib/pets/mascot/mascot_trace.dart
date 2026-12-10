// M3.2-A — lightweight, Lab-only performance trace for the drag /
// release / dock path.
//
// This module records; it never decides. Every probe is a no-op unless
// tracing is enabled, and the buffer is a fixed-capacity ring, so a forgotten
// recording cannot grow memory and a probe can never change behaviour.
//
// Timestamps are monotonic (`Timeline.now`, microseconds) plus the Flutter
// frame timestamp where the probe runs inside a frame callback. Wall-clock
// time is never used to compute a duration. No chat text, filenames, keys,
// account data or any other personal data is ever recorded: events carry
// only actor ids, drag generations, counters and durations.
//
// Disabled cost, stated exactly (see the review fix): each probe call site
// is one boolean read on [MascotTrace.enabled]. `begin` returns a single
// shared no-op span, so no Span object is allocated per call. Probe payloads
// are passed as builders (`data: () => {...}`), so the data Map is only
// constructed while a session is recording — but the builder closure itself
// is still one small allocation per call site. So "disabled = one boolean
// check" is true for the trace machinery; it is NOT a claim of zero
// allocation at the call site. The Lab's timings-only runs measure the real
// overhead on device.

import 'dart:convert';
import 'dart:developer' show Timeline;

import 'package:flutter/scheduler.dart' show FrameTiming, SchedulerBinding;

/// One recorded point: an instant, or one end of a span.
///
/// `tsUs` is monotonic microseconds from [Timeline.now]. `frameTsUs` is the
/// vsync timestamp of the frame the probe ran in, when the probe runs inside
/// a frame callback (null otherwise). `durUs` is set only on a span end.
/// `data` carries only small counters / flags / category names — never
/// positions, text or secrets.
class MascotTraceEvent {
  const MascotTraceEvent({
    required this.seq,
    required this.sessionId,
    required this.tsUs,
    this.frameTsUs,
    required this.name,
    this.actor,
    this.generation,
    this.durUs,
    this.data = const {},
  });

  final int seq;
  final String sessionId;
  final int tsUs;
  final int? frameTsUs;
  final String name;
  final String? actor;
  final int? generation;
  final int? durUs;
  final Map<String, Object?> data;

  Map<String, Object?> toJson() => <String, Object?>{
    'seq': seq,
    'session': sessionId,
    'tsUs': tsUs,
    if (frameTsUs != null) 'frameTsUs': frameTsUs,
    'name': name,
    if (actor != null) 'actor': actor,
    if (generation != null) 'generation': generation,
    if (durUs != null) 'durUs': durUs,
    if (data.isNotEmpty) 'data': data,
  };
}

/// A span that is already finished (tracing off, or a zero-cost probe).
class MascotTraceSpan {
  const MascotTraceSpan._(this._trace, this._id);

  final MascotTrace _trace;
  final int _id;

  /// Closes the span, recording its duration. Safe to call twice; the
  /// second call is a no-op. The [data] builder is only invoked when the
  /// span is real (tracing was on when it began); a no-op span never builds
  /// the map.
  void end({Map<String, Object?> Function()? data}) => _trace._endSpan(_id, data);
}

/// Fixed-capacity ring buffer of [MascotTraceEvent]s for one recording
/// session. A single process-wide instance: the stage, runtime, director,
/// controller and renderer all write here, and the Lab reads it back.
///
/// The loss is observable, not silent: when the ring is full the oldest
/// event is overwritten and [droppedEvents] counts it, so an export can
/// always say whether its earliest events survived (see [bufferStats]).
class MascotTrace {
  MascotTrace._();

  static final MascotTrace instance = MascotTrace._();

  /// The single shared no-op span returned by [begin] while disabled:
  /// no Span object is allocated per call.
  static final MascotTraceSpan _noopSpan = MascotTraceSpan._(instance, -1);

  /// Default capacity: a 5 s drag at 120 Hz is ~600 pointer events; a
  /// release window is a few hundred span events. 8192 leaves ample headroom
  /// without ever growing. The capacity is a bound, not a target — it is
  /// never raised to "fix" a dropped history (the drop is counted instead).
  static const int defaultCapacity = 8192;

  bool _enabled = false;
  String _sessionId = '';
  int _seq = 0;
  List<MascotTraceEvent?> _ring = List<MascotTraceEvent?>.filled(defaultCapacity, null);
  int _head = 0;
  int _count = 0;
  int _total = 0;
  int _dropped = 0;
  int _spanSeq = 0;
  final Map<int, _OpenSpan> _open = {};

  /// True while a recording session is running. Probes check this first.
  bool get enabled => _enabled;

  /// Id of the running session ('' when no session ever started).
  String get sessionId => _sessionId;

  /// Number of events currently held (<= capacity).
  int get length => _count;

  /// Events ever pushed in this session, including ones since overwritten.
  int get totalEvents => _total;

  /// Events currently held in the ring (same as [length]).
  int get retainedEvents => _count;

  /// Events overwritten because the ring was full. 0 means the recording
  /// is complete — nothing was lost.
  int get droppedEvents => _dropped;

  /// True when at least one event was overwritten (same as droppedEvents > 0).
  bool get bufferOverflow => _dropped > 0;

  /// Sequence number of the oldest retained event, or null when empty.
  int? get firstRetainedSeq => _count == 0 ? null : _ring[(_head - _count) % _ring.length]?.seq;

  /// Sequence number of the newest retained event, or null when empty.
  int? get lastRetainedSeq => _count == 0 ? null : _ring[(_head - 1) % _ring.length]?.seq;

  /// The buffer counters for export: capacity, total / retained / dropped
  /// counts, the retained sequence range, and whether an overwrite happened.
  Map<String, Object?> get bufferStats => <String, Object?>{
    'capacity': _ring.length,
    'totalEvents': _total,
    'retainedEvents': _count,
    'droppedEvents': _dropped,
    'firstRetainedSeq': firstRetainedSeq,
    'lastRetainedSeq': lastRetainedSeq,
    'overflow': _dropped > 0,
  };

  /// Starts a new session, clearing the buffer. Safe to call while a
  /// session is running (the old one is discarded).
  void startSession({int capacity = defaultCapacity}) {
    _sessionId = 'lab-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}-${_seq}';
    _seq = 0;
    _spanSeq = 0;
    _open.clear();
    _ring = List<MascotTraceEvent?>.filled(capacity, null);
    _head = 0;
    _count = 0;
    _total = 0;
    _dropped = 0;
    _enabled = true;
  }

  /// Stops recording. The buffer is kept so the Lab can export it.
  void stop() {
    _enabled = false;
    _open.clear();
  }

  /// Clears the buffer without starting a session.
  void clear() {
    _ring = List<MascotTraceEvent?>.filled(_ring.length, null);
    _head = 0;
    _count = 0;
    _seq = 0;
    _total = 0;
    _dropped = 0;
    _open.clear();
  }

  /// All held events, oldest first.
  List<MascotTraceEvent> get events {
    final out = <MascotTraceEvent>[];
    for (var i = 0; i < _count; i++) {
      final e = _ring[(_head - _count + i) % _ring.length];
      if (e != null) out.add(e);
    }
    return out;
  }

  /// The most recent event with this [name] (and [actor], when given),
  /// scanning backwards without copying the buffer. Used by the Lab's live
  /// panel to show the latest frame index per actor.
  MascotTraceEvent? lastWhere(String name, {String? actor}) {
    final n = _ring.length;
    for (var back = 0; back < _count; back++) {
      final e = _ring[(_head - 1 - back) % n];
      if (e != null && e.name == name && (actor == null || e.actor == actor)) return e;
    }
    return null;
  }

  /// Records an instant event. No-op (one boolean read) when disabled; the
  /// [data] builder is only invoked while recording, so the map is never
  /// built for a session that is not running.
  void instant(
    String name, {
    String? actor,
    int? generation,
    Map<String, Object?> Function()? data,
  }) {
    if (!_enabled) return;
    _push(
      MascotTraceEvent(
        seq: _seq++,
        sessionId: _sessionId,
        tsUs: Timeline.now,
        frameTsUs: _frameTsUs(),
        name: name,
        actor: actor,
        generation: generation,
        data: data?.call() ?? const {},
      ),
    );
  }

  /// Opens a span. Returns the shared no-op span when disabled (no Span
  /// object is allocated). The [data] builder is only invoked while
  /// recording, so the map is never built for a session that is not running.
  MascotTraceSpan begin(
    String name, {
    String? actor,
    int? generation,
    Map<String, Object?> Function()? data,
  }) {
    if (!_enabled) return _noopSpan;
    final id = _spanSeq++;
    _open[id] = _OpenSpan(
      name: name,
      actor: actor,
      generation: generation,
      startUs: Timeline.now,
      frameTsUs: _frameTsUs(),
      data: data?.call() ?? const {},
    );
    return MascotTraceSpan._(this, id);
  }

  void _endSpan(int id, Map<String, Object?> Function()? data) {
    if (id < 0) return;
    final open = _open.remove(id);
    if (open == null || !_enabled) return;
    final now = Timeline.now;
    _push(
      MascotTraceEvent(
        seq: _seq++,
        sessionId: _sessionId,
        tsUs: now,
        frameTsUs: _frameTsUs(),
        name: open.name,
        actor: open.actor,
        generation: open.generation,
        durUs: now - open.startUs,
        data: {...open.data, ...(data?.call() ?? const {})},
      ),
    );
  }

  void _push(MascotTraceEvent event) {
    _total++;
    if (_count == _ring.length) _dropped++;
    _ring[_head] = event;
    _head = (_head + 1) % _ring.length;
    if (_count < _ring.length) _count++;
  }

  static int? _frameTsUs() {
    try {
      final ts = SchedulerBinding.instance.currentFrameTimeStamp;
      return ts.inMicroseconds;
    } catch (_) {
      return null;
    }
  }
}

class _OpenSpan {
  const _OpenSpan({
    required this.name,
    required this.actor,
    required this.generation,
    required this.startUs,
    required this.frameTsUs,
    required this.data,
  });

  final String name;
  final String? actor;
  final int? generation;
  final int startUs;
  final int? frameTsUs;
  final Map<String, Object?> data;
}

/// Frame-timing collection for one recording window.
///
/// Registered on [SchedulerBinding.addTimingsCallback] only while a scenario
/// is recording, so the callback itself never taxes normal use. Durations
/// come from [FrameTiming] (build / raster / vsync overhead / total span),
/// never from wall-clock sampling.
///
/// The list is a bounded ring ([maxFrames]): older frames are dropped and
/// counted in [droppedFrames], never kept by growing the list.
class MascotFrameTimings {
  /// Hard cap on held frame timings. At 120 Hz this is ~2.3 minutes; a 5 s
  /// scenario is ~600 frames, so a normal recording never reaches it.
  static const int maxFrames = 16384;

  final List<FrameTiming?> _ring = List<FrameTiming?>.filled(maxFrames, null);
  int _head = 0;
  int _count = 0;
  int _dropped = 0;

  /// Frames collected so far (<= [maxFrames]).
  int get length => _count;

  /// Frames dropped because the ring was full. 0 in a normal recording.
  int get droppedFrames => _dropped;

  void add(FrameTiming timing) {
    if (_count == maxFrames) _dropped++;
    _ring[_head] = timing;
    _head = (_head + 1) % maxFrames;
    if (_count < maxFrames) _count++;
  }

  void clear() {
    _ring.fillRange(0, maxFrames, null);
    _head = 0;
    _count = 0;
    _dropped = 0;
  }

  /// Held frames, oldest first.
  List<FrameTiming> get frames {
    final out = <FrameTiming>[];
    for (var i = 0; i < _count; i++) {
      final f = _ring[(_head - _count + i) % maxFrames];
      if (f != null) out.add(f);
    }
    return List<FrameTiming>.unmodifiable(out);
  }

  /// Percentiles (µs) over the collected frames. Empty when nothing was
  /// collected. `droppedFrames` says whether the window is complete.
  Map<String, Object?> summarize({required int budgetUs}) {
    final held = frames;
    if (held.isEmpty) return const {'frames': 0};
    int p(List<int> sorted, double q) {
      if (sorted.isEmpty) return 0;
      final i = ((sorted.length - 1) * q).round().clamp(0, sorted.length - 1);
      return sorted[i];
    }

    final build = held.map((f) => f.buildDuration.inMicroseconds).toList()..sort();
    final raster = held.map((f) => f.rasterDuration.inMicroseconds).toList()..sort();
    final total = held.map((f) => f.totalSpan.inMicroseconds).toList()..sort();
    final over = total.where((t) => t > budgetUs).length;
    return <String, Object?>{
      'frames': held.length,
      'capacity': maxFrames,
      'droppedFrames': _dropped,
      'budgetUs': budgetUs,
      'overBudget': over,
      'overBudgetPct': held.isEmpty ? 0 : (over * 1000 ~/ held.length) / 10,
      'buildUs': {'p50': p(build, 0.5), 'p95': p(build, 0.95), 'p99': p(build, 0.99)},
      'rasterUs': {'p50': p(raster, 0.5), 'p95': p(raster, 0.95), 'p99': p(raster, 0.99)},
      'totalUs': {'p50': p(total, 0.5), 'p95': p(total, 0.95), 'p99': p(total, 0.99)},
    };
  }
}

/// Percentile over an already-sorted list (shared by the Lab summary).
int mascotPercentile(List<int> sorted, double q) {
  if (sorted.isEmpty) return 0;
  final i = ((sorted.length - 1) * q).round().clamp(0, sorted.length - 1);
  return sorted[i];
}

/// Drag-end accounting for one recording.
///
/// The Stage "drag.end" span wraps the whole Stage-side end flow, and the
/// Runtime "drag.end.runtime" span is nested synchronously inside it. The
/// two are reported separately and never added together:
///   * `stageUs` — Stage's OWN end work: the Stage span duration minus the
///     nested Runtime span duration (clamped at 0);
///   * `runtimeUs` — the Runtime internal end duration;
///   * `wallUs` — the Stage span duration (the wall-clock total of the
///     Stage end flow, which contains the Runtime call).
/// `nestedRuntime` counts Stage spans that contained a Runtime span;
/// `unmatchedRuntime` counts Runtime spans found outside any Stage span
/// (e.g. the Stage span was lost to a buffer overflow) — they are still
/// reported in `runtimeUs`, never silently dropped.
Map<String, Object?> summarizeDragEnds(List<MascotTraceEvent> events) {
  final stage = events.where((e) => e.name == 'drag.end' && e.durUs != null).toList();
  final runtime = events.where((e) => e.name == 'drag.end.runtime' && e.durUs != null).toList();
  final stageOnly = <int>[];
  final wall = <int>[];
  final used = <MascotTraceEvent>{};
  var nested = 0;
  for (final s in stage) {
    final sStart = s.tsUs - s.durUs!;
    final sEnd = s.tsUs;
    MascotTraceEvent? inner;
    for (final r in runtime) {
      if (used.contains(r)) continue;
      final rStart = r.tsUs - r.durUs!;
      final rEnd = r.tsUs;
      final genOk = s.generation == null || r.generation == null || s.generation == r.generation;
      if (genOk && rStart >= sStart && rEnd <= sEnd) {
        inner = r;
        break;
      }
    }
    if (inner != null) {
      nested++;
      used.add(inner);
    }
    stageOnly.add((s.durUs! - (inner?.durUs ?? 0)).clamp(0, s.durUs!));
    wall.add(s.durUs!);
  }

  Map<String, Object?> stats(List<int> ds) {
    final sorted = List<int>.from(ds)..sort();
    return <String, Object?>{
      'count': sorted.length,
      'p50us': mascotPercentile(sorted, 0.5),
      'p95us': mascotPercentile(sorted, 0.95),
      'maxUs': sorted.isEmpty ? 0 : sorted.last,
    };
  }

  return <String, Object?>{
    'count': stage.length,
    'stageUs': stats(stageOnly),
    'runtimeUs': stats(runtime.map((r) => r.durUs!).toList()),
    'wallUs': stats(wall),
    'nestedRuntime': nested,
    'unmatchedRuntime': runtime.length - used.length,
  };
}

/// Serializes one recording (events + frame stats + metadata) for export.
/// The caller supplies the metadata: git SHA, app version, device, Android
/// version, refresh rate, mode, scenario and date. Nothing personal is ever
/// added here. The [buffer] counters (see [MascotTrace.bufferStats]) state
/// explicitly whether the ring overwrote any events, so a reader can tell
/// whether the earliest events survived.
class MascotTraceExport {
  static Map<String, Object?> toJson({
    required List<MascotTraceEvent> events,
    required Map<String, Object?> frameSummary,
    required Map<String, Object?> metadata,
    required Map<String, Object?> summary,
    required Map<String, Object?> buffer,
  }) => <String, Object?>{
    'format': 'mascot-lab-trace/1',
    'metadata': metadata,
    'summary': summary,
    'frames': frameSummary,
    'buffer': buffer,
    'events': [for (final e in events) e.toJson()],
  };

  static String toJsonString({
    required List<MascotTraceEvent> events,
    required Map<String, Object?> frameSummary,
    required Map<String, Object?> metadata,
    required Map<String, Object?> summary,
    required Map<String, Object?> buffer,
  }) =>
      const JsonEncoder.withIndent('  ').convert(
        toJson(events: events, frameSummary: frameSummary, metadata: metadata, summary: summary, buffer: buffer),
      );

  static String toCsv(List<MascotTraceEvent> events) {
    final b = StringBuffer('seq,session,tsUs,frameTsUs,name,actor,generation,durUs,data\n');
    String cell(Object? v) {
      if (v == null) return '';
      final s = v.toString().replaceAll('"', '""');
      return s.contains(',') || s.contains('"') || s.contains('\n') ? '"$s"' : s;
    }

    for (final e in events) {
      b.writeln(
        [
          e.seq,
          e.sessionId,
          e.tsUs,
          e.frameTsUs,
          e.name,
          e.actor,
          e.generation,
          e.durUs,
          e.data.isEmpty ? '' : jsonEncode(e.data),
        ].map(cell).join(','),
      );
    }
    return b.toString();
  }
}
