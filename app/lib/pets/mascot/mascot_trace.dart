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
  /// second call is a no-op.
  void end({Map<String, Object?> data = const {}}) => _trace._endSpan(_id, data);
}

/// Fixed-capacity ring buffer of [MascotTraceEvent]s for one recording
/// session. A single process-wide instance: the stage, runtime, director,
/// controller and renderer all write here, and the Lab reads it back.
class MascotTrace {
  MascotTrace._();

  static final MascotTrace instance = MascotTrace._();

  /// Default capacity: a 5 s drag at 120 Hz is ~600 pointer events; a
  /// release window is a few hundred span events. 8192 leaves ample headroom
  /// without ever growing.
  static const int defaultCapacity = 8192;

  bool _enabled = false;
  String _sessionId = '';
  int _seq = 0;
  List<MascotTraceEvent?> _ring = List<MascotTraceEvent?>.filled(defaultCapacity, null);
  int _head = 0;
  int _count = 0;
  int _spanSeq = 0;
  final Map<int, _OpenSpan> _open = {};

  /// True while a recording session is running. Probes check this first.
  bool get enabled => _enabled;

  /// Id of the running session ('' when no session ever started).
  String get sessionId => _sessionId;

  /// Number of events currently held (<= capacity).
  int get length => _count;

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

  /// Records an instant event. No-op (one boolean read) when disabled.
  void instant(String name, {String? actor, int? generation, Map<String, Object?> data = const {}}) {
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
        data: data,
      ),
    );
  }

  /// Opens a span. Returns a no-op span when disabled.
  MascotTraceSpan begin(String name, {String? actor, int? generation, Map<String, Object?> data = const {}}) {
    // No `const` here: `instance` is a static final, not a constant.
    if (!_enabled) return MascotTraceSpan._(instance, -1);
    final id = _spanSeq++;
    _open[id] = _OpenSpan(
      name: name,
      actor: actor,
      generation: generation,
      startUs: Timeline.now,
      frameTsUs: _frameTsUs(),
      data: data,
    );
    return MascotTraceSpan._(this, id);
  }

  void _endSpan(int id, Map<String, Object?> data) {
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
        data: {...open.data, ...data},
      ),
    );
  }

  void _push(MascotTraceEvent event) {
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
class MascotFrameTimings {
  final List<FrameTiming> _frames = [];

  /// Frames collected so far.
  int get length => _frames.length;

  void add(FrameTiming timing) => _frames.add(timing);

  void clear() => _frames.clear();

  List<FrameTiming> get frames => List<FrameTiming>.unmodifiable(_frames);

  /// Percentiles (µs) over the collected frames. Empty when nothing was
  /// collected.
  Map<String, Object?> summarize({required int budgetUs}) {
    if (_frames.isEmpty) return const {'frames': 0};
    int p(List<int> sorted, double q) {
      if (sorted.isEmpty) return 0;
      final i = ((sorted.length - 1) * q).round().clamp(0, sorted.length - 1);
      return sorted[i];
    }

    final build = _frames.map((f) => f.buildDuration.inMicroseconds).toList()..sort();
    final raster = _frames.map((f) => f.rasterDuration.inMicroseconds).toList()..sort();
    final total = _frames.map((f) => f.totalSpan.inMicroseconds).toList()..sort();
    final over = total.where((t) => t > budgetUs).length;
    return <String, Object?>{
      'frames': _frames.length,
      'budgetUs': budgetUs,
      'overBudget': over,
      'overBudgetPct': _frames.isEmpty ? 0 : (over * 1000 ~/ _frames.length) / 10,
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

/// Serializes one recording (events + frame stats + metadata) for export.
/// The caller supplies the metadata: git SHA, app version, device, Android
/// version, refresh rate, mode, scenario and date. Nothing personal is ever
/// added here.
class MascotTraceExport {
  static Map<String, Object?> toJson({
    required List<MascotTraceEvent> events,
    required Map<String, Object?> frameSummary,
    required Map<String, Object?> metadata,
    required Map<String, Object?> summary,
  }) => <String, Object?>{
    'format': 'mascot-lab-trace/1',
    'metadata': metadata,
    'summary': summary,
    'frames': frameSummary,
    'events': [for (final e in events) e.toJson()],
  };

  static String toJsonString({
    required List<MascotTraceEvent> events,
    required Map<String, Object?> frameSummary,
    required Map<String, Object?> metadata,
    required Map<String, Object?> summary,
  }) =>
      const JsonEncoder.withIndent('  ').convert(
        toJson(events: events, frameSummary: frameSummary, metadata: metadata, summary: summary),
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
