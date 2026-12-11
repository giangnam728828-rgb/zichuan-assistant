// M3.2-A — internal Mascot Lab: the real-device baseline and action test bench.
//
// Only reachable from the settings tile, which itself only appears when
// [mascotDuoEnabledProvider] is true (internal preview builds). There is no
// entry in a release build, and the Lab never touches production behaviour:
// it mounts the real [MascotStage] on the real [MascotRuntime], watches it,
// and records — it never decides anything the runtime would not decide.
//
// What it measures (the M3.2-A questions):
//   * drag-end / dock stutter: the 500 ms around release and arrival, from
//     the trace (pointer -> vsync -> flush -> validate -> publish -> first
//     frame) and from the frame timings;
//   * why A is laggier than B: per-actor frame times, warmup and cache hits,
//     in A-only / B-only / A+B control groups;
//   * whether M3.1's per-frame interpolation and vsync drag merging work on
//     a real device: pending-sample counts, double-validation counts,
//     force-publish counts.
// The Lab never fixes anything. M3.2-B/C start only after the user reviews
// the baseline report built from its exports.
//
// A note on honesty: frame times come from [FrameTiming] (build / raster /
// total), refresh rate from the live display, the device model from the
// app's own native usage bridge (`dsh/usage` -> Build.MODEL). Nothing here
// is assumed from the device model, and no Debug FPS is ever reported as a
// conclusion — the Lab is built to be run on a Profile APK.

import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:io' show File, Platform, ProcessInfo;

import 'package:flutter/gestures.dart'
    show
        GestureBinding,
        PointerDownEvent,
        PointerEvent,
        PointerMoveEvent,
        PointerUpEvent,
        kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show FrameTiming, SchedulerBinding, Ticker;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart' show getTemporaryDirectory;
import 'package:share_plus/share_plus.dart' show Share, XFile;

import '../../pets/mascot/mascot_actor.dart' show MascotFacing, MascotMovementSpec;
import '../../pets/mascot/mascot_animation.dart' show MascotPlayCommand;
import '../../pets/mascot/mascot_ids.dart' show MascotActorId;
import '../../pets/mascot/mascot_runtime_provider.dart' show mascotRuntimeProvider;
import '../../pets/mascot/mascot_snapshot.dart' show MascotSnapshot;
import '../../pets/mascot/mascot_trace.dart'
    show MascotFrameTimings, MascotTrace, MascotTraceEvent, MascotTraceExport, mascotPercentile, summarizeDragEnds;
import '../../pets/mascot/mascot_viewport.dart' show MascotViewport;
import '../../pets/mascot/mascot_visual_position.dart' show mascotVisualPosition;
import '../../pets/mascot/q_sequence_animation.dart'
    show QAnimationClip, QAnimationLibrary, QSequenceAnimationController;
import '../../usage/usage_ledger.dart' show UsageDevice;
import '../../usage/usage_net.dart' show UsageDeviceChannel;
import 'mascot_stage.dart' show MascotStage, PetStageController;
import 'pet_perch.dart' show PerchKind, PerchRegistry, PetPerch, PetPerchScope;
import 'q_mascot_actor_renderer.dart' show QMascotActorRenderer, QMascotLayout, kQMascotCanvasHeight, kQMascotCanvasWidth;

/// Build-time metadata baked in by CI (`--dart-define=...`). 'unknown' when
/// the define was not passed (a local debug build).
const String _labGitSha = String.fromEnvironment('MASCOT_LAB_GIT_SHA', defaultValue: 'unknown');
const String _labAppVersion = String.fromEnvironment('DSH_APP_VERSION', defaultValue: 'unknown');

enum _LabMode { aOnly, bOnly, both }

extension on _LabMode {
  String get label => switch (this) {
    _LabMode.aOnly => 'A 单独',
    _LabMode.bOnly => 'B 单独',
    _LabMode.both => 'A+B 同时',
  };

  Set<MascotActorId>? get visibleActors => switch (this) {
    _LabMode.aOnly => {MascotActorId.a},
    _LabMode.bOnly => {MascotActorId.b},
    _LabMode.both => null,
  };
}

class MascotLabPage extends ConsumerStatefulWidget {
  const MascotLabPage({super.key});

  @override
  ConsumerState<MascotLabPage> createState() => _MascotLabPageState();
}

class _MascotLabPageState extends ConsumerState<MascotLabPage> {
  // Stage plumbing (mirrors the M3.1 motion-test harness).
  final PerchRegistry _registry = PerchRegistry();
  final GlobalKey _stageKey = GlobalKey();
  late final PetStageController _controller;

  // Manifest / library.
  QAnimationLibrary? _library;
  Map<String, dynamic>? _manifest;
  String? _manifestError;

  // Mode / overlay.
  _LabMode _mode = _LabMode.both;
  bool _overlays = true;

  // Recording.
  bool _recording = false;
  bool _timingsOnly = false;
  // Whether the frame-timings callback is currently registered: it is only
  // added in _startRecording, so the stops must not remove it when a page
  // was closed without ever recording (removeTimingsCallback asserts the
  // callback is registered).
  bool _timingsCallbackAdded = false;
  final MascotFrameTimings _timings = MascotFrameTimings();
  // RSS sampling is bounded, like the trace ring and the frame timings:
  // at 250 ms this cap is ~17 minutes; a scenario never reaches it, and
  // any drop is counted in [_rssDropped] instead of growing the list.
  static const int _maxRssSamples = 4096;
  final List<int> _rssSamples = [];
  int _rssDropped = 0;
  int? _rssStart;
  // Running maximum over the whole recording, kept separately from the
  // retained window: the peak must not fall when old samples are dropped
  // (the retained list alone would under-report the peak of a long
  // recording). Updated on every sample, never decreased.
  int _rssPeak = 0;
  Timer? _rssTimer;
  Timer? _diagTimer;
  String _scenario = '';
  String _status = '未开始';
  Map<String, Object?> _lastSummary = const {};
  UsageDevice? _device;

  // Overlay repaint trigger (10 Hz, same cadence as the diagnostics panel).
  final ValueNotifier<int> _overlayTick = ValueNotifier<int>(0);

  bool _scenarioRunning = false;

  @override
  void initState() {
    super.initState();
    _controller =
        PetStageController(
          registry: _registry,
          stageBox: () {
            final object = _stageKey.currentContext?.findRenderObject();
            return object is RenderBox ? object : null;
          },
          logicalBounds: const Rect.fromLTWH(0, 0, 1600, 800),
        )..attach();
    _controller.setActorSize(const Size(kQMascotCanvasWidth, kQMascotCanvasHeight));
    _loadManifest();
    _loadDevice();
    _diagTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      // Only the overlay repaint and the diagnostics card refresh at 10 Hz,
      // both driven by this notifier. The page itself must NOT setState here:
      // that rebuilt the whole page (stage, inspector, scenario, trace cards)
      // ten times a second for no reason. The diagnostics card subscribes
      // to the notifier where it is built; the overlay painter repaints on it.
      _overlayTick.value++;
    });
  }

  @override
  void dispose() {
    _stopRecordingQuietly();
    _diagTimer?.cancel();
    _controller.dispose();
    _registry.dispose();
    _overlayTick.dispose();
    super.dispose();
  }

  Future<void> _loadManifest() async {
    try {
      // cache: false: the manifest is > 50 KB, so the cached loadString goes
      // through a compute isolate, and the cached Future created under one
      // widget test's fake clock never completes in a later test of the same
      // file (the stage then never mounts). A fresh read is reliable, and
      // the Lab is opened rarely enough that re-reading is free.
      final raw = await rootBundle.loadString(
        'assets/pets/zichuan-q/manifest.json',
        cache: false,
      );
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) throw const FormatException('manifest is not an object');
      final library = QAnimationLibrary.fromManifest(json);
      if (mounted) setState(() {
        _manifest = json;
        _library = library;
      });
    } catch (e) {
      if (mounted) setState(() => _manifestError = e.toString());
    }
  }

  Future<void> _loadDevice() async {
    final device = await const UsageDeviceChannel().read();
    if (mounted) setState(() => _device = device);
  }

  double _refreshRateHz() {
    final displays = WidgetsBinding.instance.platformDispatcher.displays;
    if (displays.isEmpty) return 60;
    final rate = displays.first.refreshRate;
    return rate > 0 ? rate : 60;
  }

  int _nowMs() => DateTime.now().millisecondsSinceEpoch;

  // -- recording -----------------------------------------------------------

  void _startRecording({required String scenario, bool timingsOnly = false}) {
    _timingsOnly = timingsOnly;
    _scenario = scenario;
    _rssSamples.clear();
    _rssDropped = 0;
    _rssStart = null;
    _rssPeak = 0;
    _timings.clear();
    if (!timingsOnly) MascotTrace.instance.startSession();
    SchedulerBinding.instance.addTimingsCallback(_onFrameTiming);
    _timingsCallbackAdded = true;
    _rssTimer?.cancel();
    _rssStart = ProcessInfo.currentRss;
    _rssPeak = _rssStart!;
    _rssSamples.add(_rssStart!);
    _rssTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (_rssSamples.length >= _maxRssSamples) {
        _rssSamples.removeAt(0);
        _rssDropped++;
      }
      final rss = ProcessInfo.currentRss;
      _rssSamples.add(rss);
      if (rss > _rssPeak) _rssPeak = rss;
    });
    setState(() {
      _recording = true;
      _status = '录制中：$scenario';
    });
  }

  void _onFrameTiming(List<FrameTiming> timings) {
    for (final t in timings) {
      _timings.add(t);
    }
  }

  void _stopRecordingQuietly() {
    if (_timingsCallbackAdded) {
      SchedulerBinding.instance.removeTimingsCallback(_onFrameTiming);
      _timingsCallbackAdded = false;
    }
    _rssTimer?.cancel();
    _rssTimer = null;
    if (_recording && !_timingsOnly) MascotTrace.instance.stop();
    _recording = false;
  }

  /// Stops the recording and builds the summary shown in the UI and in the
  /// export. Returns the summary.
  Map<String, Object?> _stopRecording() {
    if (_timingsCallbackAdded) {
      SchedulerBinding.instance.removeTimingsCallback(_onFrameTiming);
      _timingsCallbackAdded = false;
    }
    _rssTimer?.cancel();
    _rssTimer = null;
    if (!_timingsOnly) MascotTrace.instance.stop();
    final summary = _buildSummary();
    setState(() {
      _recording = false;
      _lastSummary = summary;
    });
    return summary;
  }

  Map<String, Object?> _buildSummary() {
    final budgetUs = (1000000 / _refreshRateHz()).round();
    final frames = _timings.summarize(budgetUs: budgetUs);
    final out = <String, Object?>{
      'scenario': _scenario,
      'mode': _mode.label,
      // Review fix: A-only / B-only only hide the other actor's RENDER
      // layer. The hidden actor still runs in the Runtime and the Q
      // controller — this is a render-only comparison, never a claim of
      // full per-actor cost isolation.
      'comparison': 'render-only',
      'timingsOnly': _timingsOnly,
      'frames': frames,
      // The peak is the running maximum over the whole recording, kept
      // separately from the retained samples: dropping old samples must
      // not lower it. `start` is the true first sample for the same
      // reason; `end` is the most recent sample.
      'rssBytes': {
        'start': _rssStart ?? 0,
        'end': _rssSamples.isEmpty ? 0 : _rssSamples.last,
        'peak': _rssPeak,
        'droppedSamples': _rssDropped,
      },
    };
    if (_timingsOnly) return out;
    final events = MascotTrace.instance.events;
    int count(String name, {String? actor}) =>
        events.where((e) => e.name == name && (actor == null || e.actor == actor)).length;
    List<int> durs(String name) {
      final ds = events.where((e) => e.name == name && e.durUs != null).map((e) => e.durUs!).toList()..sort();
      return ds;
    }

    Map<String, Object?> spanStats(String name) {
      final ds = durs(name);
      return {
        'count': ds.length,
        'p50us': mascotPercentile(ds, 0.5),
        'p95us': mascotPercentile(ds, 0.95),
        'maxUs': ds.isEmpty ? 0 : ds.last,
      };
    }

    final rejected = events
        .where((e) => e.name == 'drag.validate.rejected')
        .map((e) => '${e.data['phase']}:${e.data['reason']}')
        .toList();
    out['trace'] = {
      'events': events.length,
      // Review fix: the ring counters state explicitly whether the earliest
      // events survived — a recording that overflowed says so here.
      'buffer': MascotTrace.instance.bufferStats,
      'pointerSamples': count('pointer.sample'),
      'dragFlush': spanStats('drag.flush'),
      'dragUpdate': spanStats('drag.update.runtime'),
      'dragValidate': spanStats('drag.validate'),
      // Review fix: Stage total and Runtime internal time are counted
      // separately (Stage-only = Stage span minus the nested Runtime span)
      // and never added together. See summarizeDragEnds.
      'dragEnd': summarizeDragEnds(events),
      'snapshotPublish': spanStats('snapshot.publish'),
      'stageTick': spanStats('stage.tick'),
      'stagePump': spanStats('stage.pump'),
      'stageSnapshot': spanStats('stage.snapshot'),
      'stageAnimation': spanStats('stage.animation'),
      'doubleValidatedReleases': events
          .where((e) => e.name == 'drag.end' && e.data['pendingExisted'] == true)
          .length,
      'noChangeVisualPublishes': events
          .where((e) => e.name == 'stage.visuals' && e.data['changedActors'] == 0)
          .length,
      'validateRejected': rejected,
      'clipPlay': count('clip.play'),
      'clipPlayMissing': count('clip.play.missing'),
      'clipWarmupRequests': count('clip.warmup.request'),
      'clipWarmupComplete': count('clip.warmup.complete'),
      'moveArrived': count('move.arrived'),
    };
    return out;
  }

  Map<String, Object?> _metadata() => {
    'gitSha': _labGitSha,
    'appVersion': _labAppVersion,
    'deviceMaker': _device?.maker ?? '',
    'deviceModel': _device?.model ?? '',
    'deviceSdk': _device?.sdk ?? 0,
    'deviceRom': _device?.rom ?? '',
    'osVersion': Platform.operatingSystemVersion,
    'refreshRateHz': _refreshRateHz(),
    'mode': _mode.label,
    // Render-only comparison: A-only / B-only hide only the other actor's
    // render layer; the hidden actor still runs. Never read this export as
    // a full per-actor cost isolation.
    'comparison': 'render-only',
    'scenario': _scenario,
    'date': DateTime.now().toIso8601String(),
  };

  Future<void> _export({required bool csv}) async {
    final dir = await getTemporaryDirectory();
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '').replaceAll('.', '_');
    final events = _timingsOnly ? const <MascotTraceEvent>[] : MascotTrace.instance.events;
    final budgetUs = (1000000 / _refreshRateHz()).round();
    final frameSummary = _timings.summarize(budgetUs: budgetUs);
    final content = csv
        ? MascotTraceExport.toCsv(events)
        : MascotTraceExport.toJsonString(
            events: events,
            frameSummary: frameSummary,
            metadata: _metadata(),
            summary: _lastSummary,
            // Timings-only runs record no trace: the buffer is empty by
            // construction, not "unknown". Otherwise the live ring counters.
            buffer: _timingsOnly
                ? const {
                    'capacity': MascotTrace.defaultCapacity,
                    'totalEvents': 0,
                    'retainedEvents': 0,
                    'droppedEvents': 0,
                    'firstRetainedSeq': null,
                    'lastRetainedSeq': null,
                    'overflow': false,
                  }
                : MascotTrace.instance.bufferStats,
          );
    final file = File('${dir.path}/mascot-lab-$stamp.${csv ? 'csv' : 'json'}');
    await file.writeAsString(content);
    await Share.shareXFiles([XFile(file.path)], text: 'Mascot Lab $_scenario', subject: 'Mascot Lab trace');
    if (mounted) setState(() => _status = '已导出：${file.path}');
  }

  // -- scenarios -----------------------------------------------------------
  //
  // Scenarios drive the REAL gesture path: synthetic pointer events go
  // through GestureBinding, exactly like a finger, so the stage's
  // GestureDetector, the vsync flush and the runtime see the same input a
  // user produces. Events are spread over real time (16 ms apart); injecting
  // them all at once would collapse them into a single pending sample and
  // prove nothing.

  /// A press point inside the actor's hit region, in global coordinates,
  /// for pointer injection. The draw-box centre (not the foot) is used: the
  /// foot sits on the box's bottom edge and the hit box need not include it.
  Offset? _actorPressGlobal(MascotActorId actor) {
    final runtime = ref.read(mascotRuntimeProvider);
    final vp = _controller.viewport;
    final box = _stageKey.currentContext?.findRenderObject();
    if (vp == null || box is! RenderBox || !box.attached) return null;
    final snap = runtime.lastSnapshot;
    if (snap == null) return null;
    final visual = mascotVisualPosition(snap.actor(actor), _nowMs());
    return box.localToGlobal(vp.actorRectAt(visual).center);
  }

  /// The legal foot area in stage coordinates (the room the feet may stand
  /// in), for clamping drag targets.
  Rect? _legalFootStage() {
    final vp = _controller.viewport;
    if (vp == null) return null;
    final b = vp.legalFootBounds;
    return Rect.fromPoints(vp.toSurface(b.topLeft), vp.toSurface(b.bottomRight));
  }

  void _inject(PointerEvent event) {
    GestureBinding.instance.handlePointerEvent(event);
  }

  Duration _pointerTs(int baseUs, int offsetUs) => Duration(microseconds: baseUs + offsetUs);

  /// Drags one actor along a stage-space path for [durationMs], then stays
  /// still for 1 s after release (the task's protocol).
  Future<void> _runDragScenario({
    required String name,
    required MascotActorId actor,
    required List<Offset> pathStage,
    required int durationMs,
    bool releaseWithPending = false,
  }) async {
    if (_scenarioRunning) return;
    _scenarioRunning = true;
    try {
      await _runDragScenarioInner(
        name: name,
        actor: actor,
        pathStage: pathStage,
        durationMs: durationMs,
        releaseWithPending: releaseWithPending,
      );
    } finally {
      _scenarioRunning = false;
    }
  }

  /// The drag itself, without the re-entrancy guard — [_runMixed] holds the
  /// guard while it waits for B, then runs this directly.
  Future<void> _runDragScenarioInner({
    required String name,
    required MascotActorId actor,
    required List<Offset> pathStage,
    required int durationMs,
    bool releaseWithPending = false,
  }) async {
    // No try/finally here: the caller owns the re-entrancy guard.
    final pressGlobal = _actorPressGlobal(actor);
      final box = _stageKey.currentContext?.findRenderObject();
      if (pressGlobal == null || box is! RenderBox || !box.attached) {
        setState(() => _status = '舞台未就绪：找不到角色位置');
        return;
      }
      final stageOrigin = box.localToGlobal(Offset.zero);
      Offset toGlobal(Offset stage) => stageOrigin + stage;
      // The path is given in stage coordinates relative to the press point;
      // resolve it to absolute stage points first.
      final pressStage = box.globalToLocal(pressGlobal);
      final points = [for (final p in pathStage) pressStage + p];
      _startRecording(scenario: name);
      const pointer = 1;
      final baseUs = Timeline.now;
      var clockUs = 0;
      _inject(
        PointerDownEvent(
          pointer: pointer,
          position: toGlobal(points.first),
          buttons: kPrimaryButton,
          timeStamp: _pointerTs(baseUs, clockUs),
        ),
      );
      final steps = (durationMs / 16).round().clamp(1, 10000);
      for (var i = 1; i <= steps; i++) {
        final t = i / steps;
        final pos = _pathAt(points, t);
        clockUs += 16000;
        _inject(
          PointerMoveEvent(
            pointer: pointer,
            position: toGlobal(pos),
            buttons: kPrimaryButton,
            timeStamp: _pointerTs(baseUs, clockUs),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      final last = toGlobal(points.last);
      if (releaseWithPending) {
        // One more move and the release in the same frame: the pending sample
        // must still exist when _endDrag runs — the H1 condition.
        clockUs += 16000;
        _inject(
          PointerMoveEvent(
            pointer: pointer,
            position: last,
            buttons: kPrimaryButton,
            timeStamp: _pointerTs(baseUs, clockUs),
          ),
        );
        _inject(PointerUpEvent(pointer: pointer, position: last, timeStamp: _pointerTs(baseUs, clockUs)));
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 16));
        clockUs += 16000;
        _inject(PointerUpEvent(pointer: pointer, position: last, timeStamp: _pointerTs(baseUs, clockUs)));
      }
      // Stay still 1 s after release (the task's protocol).
      await Future<void>.delayed(const Duration(seconds: 1));
      _stopRecording();
      setState(() => _status = '完成：$name');
  }

  static Offset _pathAt(List<Offset> points, double t) {
    if (points.length == 1) return points.first;
    final span = t * (points.length - 1);
    final i = span.floor().clamp(0, points.length - 2);
    final local = span - i;
    return Offset.lerp(points[i], points[i + 1], local)!;
  }

  /// A 5 s slow drag: a short straight line from the foot.
  Future<void> _runSlowDrag(MascotActorId actor) {
    final label = actor == MascotActorId.a ? 'A 慢速拖动 5 秒' : 'B 慢速拖动 5 秒';
    return _runDragScenario(
      name: label,
      actor: actor,
      pathStage: const [Offset.zero, Offset(120, 0)],
      durationMs: 5000,
    );
  }

  /// A 5 s fast drag: the full legal width and back, twice.
  Future<void> _runFastDrag(MascotActorId actor) {
    final legal = _legalFootStage();
    final vp = _controller.viewport;
    final label = actor == MascotActorId.a ? 'A 快速拖动 5 秒' : 'B 快速拖动 5 秒';
    if (legal == null || vp == null) {
      setState(() => _status = '舞台未就绪：无合法区域');
      return Future<void>.value();
    }
    final runtime = ref.read(mascotRuntimeProvider);
    final snap = runtime.lastSnapshot;
    if (snap == null) {
      setState(() => _status = '舞台未就绪：无快照');
      return Future<void>.value();
    }
    final foot = vp.toSurface(mascotVisualPosition(snap.actor(actor), _nowMs()));
    final left = legal.left + 8 - foot.dx;
    final right = legal.right - 8 - foot.dx;
    return _runDragScenario(
      name: label,
      actor: actor,
      pathStage: [Offset.zero, Offset(left, 0), Offset(right, 0), Offset(left, 0), Offset(right, 0)],
      durationMs: 5000,
    );
  }

  /// Continuous direction changes mid-drag: a triangle wave, 5 s.
  Future<void> _runDirectionChanges(MascotActorId actor) {
    final label = actor == MascotActorId.a ? 'A 连续变向拖动 5 秒' : 'B 连续变向拖动 5 秒';
    return _runDragScenario(
      name: label,
      actor: actor,
      pathStage: const [
        Offset.zero,
        Offset(80, 0),
        Offset(-40, 0),
        Offset(80, 0),
        Offset(-40, 0),
        Offset(80, 0),
        Offset(0, 0),
      ],
      durationMs: 5000,
    );
  }

  /// Drag to the legal-area edge, then release.
  Future<void> _runEdgeDrag(MascotActorId actor) {
    final legal = _legalFootStage();
    final label = actor == MascotActorId.a ? 'A 拖到边缘后松手' : 'B 拖到边缘后松手';
    if (legal == null) {
      setState(() => _status = '舞台未就绪：无合法区域');
      return Future<void>.value();
    }
    final runtime = ref.read(mascotRuntimeProvider);
    final snap = runtime.lastSnapshot;
    final vp = _controller.viewport;
    if (snap == null || vp == null) {
      setState(() => _status = '舞台未就绪：无快照');
      return Future<void>.value();
    }
    final foot = vp.toSurface(mascotVisualPosition(snap.actor(actor), _nowMs()));
    return _runDragScenario(
      name: label,
      actor: actor,
      pathStage: [Offset.zero, Offset(legal.right - 4 - foot.dx, 0)],
      durationMs: 3000,
    );
  }

  /// Release while a pointer sample is still pending (the H1 condition).
  Future<void> _runPendingRelease(MascotActorId actor) {
    final label = actor == MascotActorId.a ? 'A 带 pending 松手' : 'B 带 pending 松手';
    return _runDragScenario(
      name: label,
      actor: actor,
      pathStage: const [Offset.zero, Offset(100, 0)],
      durationMs: 2000,
      releaseWithPending: true,
    );
  }

  /// Waits for the next autonomous move of [actor], then records the 500 ms
  /// around its arrival (ETA). If no move starts within 30 s, reports that
  /// honestly instead of inventing one.
  Future<void> _runAutoMove(MascotActorId actor) async {
    if (_scenarioRunning) return;
    _scenarioRunning = true;
    final label = actor == MascotActorId.a ? 'A 自动移动并停靠' : 'B 自动移动并停靠';
    try {
      final runtime = ref.read(mascotRuntimeProvider);
      _startRecording(scenario: label);
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      MascotMovementSpec? move;
      while (DateTime.now().isBefore(deadline)) {
        move = runtime.actorMovement(actor);
        if (move != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (move == null) {
        _stopRecording();
        setState(() => _status = '未观察到自主移动（30 秒内无 move）：$label');
        return;
      }
      final etaMs = move.etaMs;
      final arrivedAt = DateTime.now().add(Duration(milliseconds: etaMs - _nowMs() + 1000));
      while (DateTime.now().isBefore(arrivedAt)) {
        if (runtime.actorMovement(actor) == null) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      await Future<void>.delayed(const Duration(seconds: 1));
      _stopRecording();
      setState(() => _status = '完成：$label（已捕获 ETA 前后 500ms）');
    } finally {
      _scenarioRunning = false;
    }
  }

  /// A drags while B is mid-walk: the A+B interference control.
  Future<void> _runMixed() async {
    if (_scenarioRunning) return;
    _scenarioRunning = true;
    try {
      final runtime = ref.read(mascotRuntimeProvider);
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (DateTime.now().isBefore(deadline)) {
        if (runtime.actorMovement(MascotActorId.b) != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      // Whether or not B happened to be walking, drag A for 5 s with B live.
      // The inner runner: this method already holds the re-entrancy guard.
      await _runDragScenarioInner(
        name: 'A 拖动 + B 同时活动 5 秒',
        actor: MascotActorId.a,
        pathStage: const [Offset.zero, Offset(120, 0)],
        durationMs: 5000,
      );
      setState(() => _status = '完成：A 拖动 + B 同时活动 5 秒');
    } finally {
      _scenarioRunning = false;
    }
  }

  // -- UI ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mascot Lab（内部）')),
      body: Column(
        children: [
          _buildStageCard(context),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
              children: [
                _buildInspectorCard(context),
                // The diagnostics card is the only card that needs the 10 Hz
                // refresh (it reads live snapshot/positions). It subscribes
                // to the overlay tick so only this subtree rebuilds; the
                // rest of the page is untouched by the timer.
                ValueListenableBuilder<int>(
                  valueListenable: _overlayTick,
                  builder: (context, _, _) => _buildDiagnosticsCard(context),
                ),
                _buildScenarioCard(context),
                _buildTraceCard(context),
                const SizedBox(height: 8),
                const Text(
                  '仅内部预览构建可见。Lab 只记录、不改行为；导出文件不含聊天正文、'
                  '文件名、密钥或账号信息。帧时间以 Profile 构建为准，Debug 的 FPS 不作结论。',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStageCard(BuildContext context) {
    final runtime = ref.read(mascotRuntimeProvider);
    final vp = _controller.viewport;
    final snap = runtime.lastSnapshot;
    final library = _library;
    return Card(
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('舞台', style: TextStyle(fontWeight: FontWeight.bold)),
                ChoiceChip(
                  label: const Text('A 单独'),
                  selected: _mode == _LabMode.aOnly,
                  onSelected: (_) => setState(() => _mode = _LabMode.aOnly),
                ),
                ChoiceChip(
                  label: const Text('B 单独'),
                  selected: _mode == _LabMode.bOnly,
                  onSelected: (_) => setState(() => _mode = _LabMode.bOnly),
                ),
                ChoiceChip(
                  label: const Text('A+B 同时'),
                  selected: _mode == _LabMode.both,
                  onSelected: (_) => setState(() => _mode = _LabMode.both),
                ),
                FilterChip(
                  label: const Text('叠加线'),
                  selected: _overlays,
                  onSelected: (v) => setState(() => _overlays = v),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              '仅渲染层对照：A 单独 / B 单独只隐藏另一方的渲染层，隐藏角色仍在 Runtime 与 Q 控制器里推进——不是完整角色运行成本的隔离。',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 8),
            PetPerchScope(
              registry: _registry,
              child: SizedBox(
                key: _stageKey,
                height: 300,
                width: double.infinity,
                child: Stack(
                  children: [
                    Column(
                      children: [
                        const Expanded(child: SizedBox.expand()),
                        PetPerch(
                          kind: PerchKind.composer,
                          child: const SizedBox(height: 56, width: double.infinity),
                        ),
                      ],
                    ),
                    if (library != null)
                      Positioned.fill(
                        child: MascotStage(
                          controller: _controller,
                          library: library,
                          warmup: true,
                          visibleActors: _mode.visibleActors,
                        ),
                      ),
                    if (_overlays && vp != null && snap != null && library != null)
                      Positioned.fill(
                        // The overlay is only lines drawn on top of the
                        // stage. It must never take part in hit testing: a
                        // bare CustomPaint claims every hit inside its
                        // bounds, which would swallow all taps and drags
                        // meant for the actors underneath.
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _LabOverlayPainter(
                              viewport: vp,
                              snapshot: snap,
                              library: library,
                              nowMs: _nowMs(),
                              tick: _overlayTick,
                            ),
                          ),
                        ),
                      ),
                    if (_manifestError != null)
                      Positioned.fill(
                        child: Center(child: Text('Manifest 加载失败：$_manifestError')),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text('状态：$_status', style: const TextStyle(fontSize: 13)),
            if (_device != null)
              Text(
                '设备：${_device!.maker} ${_device!.model} · SDK ${_device!.sdk} · ${_device!.rom} · '
                '${Platform.operatingSystemVersion} · 刷新率 ${_refreshRateHz().toStringAsFixed(0)} Hz',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
          ],
        ),
      ),
    );
  }

  List<String> _actionsFor(MascotActorId actor) {
    final actions = _manifest?['actors']?[actor.name]?['actions'];
    if (actions is! Map) return const [];
    return [for (final k in actions.keys) if (k is String) k]..sort();
  }

  List<String> _directionsFor(MascotActorId actor, String action) {
    final dirs = _manifest?['actors']?[actor.name]?['actions']?[action]?['directions'];
    if (dirs is! Map) return const [];
    return [for (final k in dirs.keys) if (k is String) k]..sort();
  }

  Widget _buildInspectorCard(BuildContext context) {
    final library = _library;
    if (library == null) {
      return const Card(child: ListTile(title: Text('动作检查：Manifest 加载中…')));
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('动作检查（独立控制器，只列 Manifest 有的 clip）', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            _LabClipInspector(
              actor: MascotActorId.a,
              library: library,
              actions: _actionsFor(MascotActorId.a),
              directionsFor: (action) => _directionsFor(MascotActorId.a, action),
            ),
            const Divider(),
            _LabClipInspector(
              actor: MascotActorId.b,
              library: library,
              actions: _actionsFor(MascotActorId.b),
              directionsFor: (action) => _directionsFor(MascotActorId.b, action),
            ),
            const SizedBox(height: 4),
            const Text(
              '未实现（Manifest 无此 clip）：drag_hold、tap_prepare、tap_recover',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  String _fmtOffset(Offset o) => '(${o.dx.toStringAsFixed(1)}, ${o.dy.toStringAsFixed(1)})';

  Widget _buildDiagnosticsCard(BuildContext context) {
    final runtime = ref.read(mascotRuntimeProvider);
    final vp = _controller.viewport;
    final snap = runtime.lastSnapshot;
    final library = _library;
    final now = _nowMs();
    final rows = <Widget>[];
    if (vp == null || snap == null || library == null) {
      rows.add(const Text('舞台未就绪：等 viewport 与首帧快照'));
    } else {
      rows.add(Text('viewport：合法脚区 ${vp.legalFootBounds} · 禁区 ${vp.physicalForbidden.length} 处'));
      for (final id in MascotActorId.values) {
        final actor = snap.actor(id);
        final logical = runtime.actorLogicalPosition(id);
        final visual = mascotVisualPosition(actor, now);
        final move = runtime.actorMovement(id);
        final rect = vp.actorRectAt(logical);
        final lastFrame = MascotTrace.instance.lastWhere('clip.frame', actor: id.wire);
        final progress = move == null
            ? '—'
            : '${((now - move.departMs) / (move.etaMs - move.departMs) * 100).clamp(0, 100).toStringAsFixed(0)}%';
        final speed = move == null || move.etaMs <= move.departMs
            ? '—'
            : '${((move.to - move.from).distance / (move.etaMs - move.departMs) * 1000).toStringAsFixed(0)} px/s';
        rows.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${id.wire.toUpperCase()} · ${actor.state.name} · ${actor.currentAction} · ${actor.facing.name}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text('逻辑 ${_fmtOffset(logical)} · 视觉 ${_fmtOffset(visual)} · 脚点 ${_fmtOffset(vp.toSurface(logical))}'),
                Text('画布 ${rect.left.toStringAsFixed(0)},${rect.top.toStringAsFixed(0)} ${rect.width.toStringAsFixed(0)}×${rect.height.toStringAsFixed(0)} · hitBounds ${library.hitBoundsOf(id)}'),
                Text(
                  move == null
                      ? '移动：无'
                      : '移动：${_fmtOffset(move.from)} → ${_fmtOffset(move.to)} · depart ${move.departMs} · eta ${move.etaMs} · 进度 $progress · 速度 $speed',
                ),
                Text(
                  lastFrame == null
                      ? '帧：无记录（先开始录制）'
                      : '帧：${lastFrame.data['action']} #${lastFrame.data['index']} · ${lastFrame.data['frameMs']}ms/帧 · finished=${lastFrame.data['finished']}',
                ),
              ],
            ),
          ),
        );
      }
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('运动与几何诊断（10 Hz 刷新）', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            ...rows,
          ],
        ),
      ),
    );
  }

  Widget _buildScenarioCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('操作场景（真实手势，预设轨迹可重复）', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _scenarioButton('A 慢拖 5s', () => _runSlowDrag(MascotActorId.a)),
                _scenarioButton('B 慢拖 5s', () => _runSlowDrag(MascotActorId.b)),
                _scenarioButton('A 快拖 5s', () => _runFastDrag(MascotActorId.a)),
                _scenarioButton('B 快拖 5s', () => _runFastDrag(MascotActorId.b)),
                _scenarioButton('A 变向拖 5s', () => _runDirectionChanges(MascotActorId.a)),
                _scenarioButton('B 变向拖 5s', () => _runDirectionChanges(MascotActorId.b)),
                _scenarioButton('A 拖到边缘', () => _runEdgeDrag(MascotActorId.a)),
                _scenarioButton('B 拖到边缘', () => _runEdgeDrag(MascotActorId.b)),
                _scenarioButton('A 带 pending 松手', () => _runPendingRelease(MascotActorId.a)),
                _scenarioButton('B 带 pending 松手', () => _runPendingRelease(MascotActorId.b)),
                _scenarioButton('A 自动移动停靠', () => _runAutoMove(MascotActorId.a)),
                _scenarioButton('B 自动移动停靠', () => _runAutoMove(MascotActorId.b)),
                _scenarioButton('A 拖 + B 同时活动', _runMixed),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              title: const Text('对照：关闭 trace 事件，只记帧时间'),
              subtitle: const Text('同一场景跑两次，对比埋点本身的开销'),
              value: _timingsOnly,
              onChanged: _recording
                  ? null
                  : (v) => setState(() {
                      _timingsOnly = v;
                      if (v) _status = '对照模式：下次场景只记帧时间';
                    }),
              contentPadding: EdgeInsets.zero,
            ),
            const Text(
              '页面滚动 / 键盘：Lab 的舞台固定在页首，滚动下方控制区时舞台不动，'
              '位置应不变；Lab 内无输入框，键盘场景不适用。',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _scenarioButton(String label, Future<void> Function() run) {
    return OutlinedButton(
      onPressed: _scenarioRunning || _recording ? null : run,
      child: Text(label),
    );
  }

  Widget _buildTraceCard(BuildContext context) {
    final summary = _lastSummary;
    final frames = summary['frames'] as Map<String, Object?>?;
    final trace = summary['trace'] as Map<String, Object?>?;
    final dragEnd = trace?['dragEnd'] as Map<String, Object?>?;
    final dragStage = dragEnd?['stageUs'] as Map<String, Object?>?;
    final dragRuntime = dragEnd?['runtimeUs'] as Map<String, Object?>?;
    final dragWall = dragEnd?['wallUs'] as Map<String, Object?>?;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Trace 与导出', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  onPressed: _recording ? null : () => _startRecording(scenario: '手动录制'),
                  child: const Text('开始录制'),
                ),
                ElevatedButton(
                  onPressed: _recording ? () => _stopRecording() : null,
                  child: const Text('停止录制'),
                ),
                OutlinedButton(
                  onPressed: _recording
                      ? null
                      : () {
                          MascotTrace.instance.clear();
                          _timings.clear();
                          setState(() {
                            _lastSummary = const {};
                            _status = '已清空';
                          });
                        },
                  child: const Text('清空'),
                ),
                OutlinedButton(
                  onPressed: _recording ? null : () => _export(csv: false),
                  child: const Text('导出 JSON'),
                ),
                OutlinedButton(
                  onPressed: _recording ? null : () => _export(csv: true),
                  child: const Text('导出 CSV'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('录制：${_recording ? '进行中（${_scenario}）' : '未在录制'} · 事件 ${MascotTrace.instance.length} 条'),
            if (frames != null)
              Text(
                // summarize() returns only {'frames': 0} when no frame
                // timings were collected (e.g. a recording stopped before
                // any frame arrived) — the percentile maps are absent then,
                // so don't cast them.
                frames['buildUs'] == null
                    ? '帧：${frames['frames']} 帧 · 暂无帧时间记录'
                    : '帧：${frames['frames']} 帧 · 超预算 ${frames['overBudget']}（${frames['overBudgetPct']}%）· '
                        'build P50/P95 ${_us((frames['buildUs'] as Map)['p50'])}/${_us((frames['buildUs'] as Map)['p95'])} · '
                        'raster P50/P95 ${_us((frames['rasterUs'] as Map)['p50'])}/${_us((frames['rasterUs'] as Map)['p95'])} · '
                        'total P50/P95 ${_us((frames['totalUs'] as Map)['p50'])}/${_us((frames['totalUs'] as Map)['p95'])}',
              ),
            if (trace != null)
              Text(
                '拖动：validate ${(trace['dragValidate'] as Map)['count']} 次 · '
                '重复验证松手 ${(trace['doubleValidatedReleases'])} 次 · '
                '无变化发布 ${(trace['noChangeVisualPublishes'])} 次 · '
                '拒绝 ${((trace['validateRejected'] as List).join(', '))}',
              ),
            if (dragEnd != null && dragStage != null && dragRuntime != null && dragWall != null)
              Text(
                // Stage 自身耗时已扣掉嵌套的 Runtime 内部耗时，两者分别统计、
                // 不相加；墙钟是 Stage span 的总时长（含 Runtime 调用）。
                '松手：Stage 自身 P50/P95 ${_us(dragStage['p50us'])}/${_us(dragStage['p95us'])} · '
                'Runtime 内部 P50/P95 ${_us(dragRuntime['p50us'])}/${_us(dragRuntime['p95us'])} · '
                '墙钟 P50 ${_us(dragWall['p50us'])} · '
                '嵌套 ${dragEnd['nestedRuntime']}/${dragEnd['count']} 次',
              ),
          ],
        ),
      ),
    );
  }

  String _us(Object? v) => v is num ? '${(v / 1000).toStringAsFixed(1)}ms' : '—';
}

/// Lab-only overlay: canvas border, anchor/baseline, hitBounds, foot point,
/// logical / visual / target positions, and the A/B activity envelopes.
///
/// Drawn only on the Lab stage, never in the normal preview. The painter
/// repaints on [tick] (10 Hz) and always returns true from [shouldRepaint]:
/// this is a diagnostic view, not a production frame.
class _LabOverlayPainter extends CustomPainter {
  _LabOverlayPainter({
    required this.viewport,
    required this.snapshot,
    required this.library,
    required this.nowMs,
    required this.tick,
  }) : super(repaint: tick);

  final MascotViewport viewport;
  final MascotSnapshot snapshot;
  final QAnimationLibrary library;
  final int nowMs;
  final ValueNotifier<int> tick;

  @override
  void paint(Canvas canvas, Size size) {
    final boundsPaint = Paint()
      ..color = Colors.grey
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final legalPaint = Paint()
      ..color = Colors.green
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final forbiddenPaint = Paint()
      ..color = Colors.red.withValues(alpha: 0.25)
      ..style = PaintingStyle.fill;
    canvas.drawRect(viewport.physicalBounds, boundsPaint);
    final legal = viewport.legalFootBounds;
    canvas.drawRect(
      Rect.fromPoints(viewport.toSurface(legal.topLeft), viewport.toSurface(legal.bottomRight)),
      legalPaint,
    );
    for (final f in viewport.physicalForbidden) {
      canvas.drawRect(f, forbiddenPaint);
    }
    for (final id in MascotActorId.values) {
      final actor = snapshot.actor(id);
      final logical = actor.position;
      final visual = mascotVisualPosition(actor, nowMs);
      final rect = viewport.actorRectAt(logical);
      final foot = viewport.toSurface(logical);
      final visualFoot = viewport.toSurface(visual);
      final color = id == MascotActorId.a ? Colors.blue : Colors.orange;
      final boxPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      canvas.drawRect(rect, boxPaint);
      final hit = library.hitBoundsOf(id);
      if (hit != null) {
        final layout = QMascotLayout.inRect(rect: rect, canvas: library.canvas, anchor: library.anchor);
        canvas.drawRect(
          layout.hitRectLocal(hit),
          Paint()
            ..color = Colors.purple
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
      // Baseline: the foot line across the draw box.
      canvas.drawLine(
        Offset(rect.left, foot.dy),
        Offset(rect.right, foot.dy),
        Paint()
          ..color = color.withValues(alpha: 0.6)
          ..strokeWidth = 1,
      );
      // Logical foot (filled) vs visual foot (hollow): the gap between them
      // is the interpolation lag M3.1 introduced.
      canvas.drawCircle(foot, 4, Paint()..color = color);
      canvas.drawCircle(
        visualFoot,
        4,
        Paint()
          ..color = Colors.amber
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      final move = actor.movement;
      if (move != null) {
        final target = viewport.toSurface(move.to);
        final cross = Paint()
          ..color = color
          ..strokeWidth = 2;
        canvas.drawLine(target + const Offset(-6, 0), target + const Offset(6, 0), cross);
        canvas.drawLine(target + const Offset(0, -6), target + const Offset(0, 6), cross);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LabOverlayPainter oldDelegate) => true;
}

/// One actor's action inspector: play / pause / single-frame step / 0.5x / 1x
/// / replay, on its OWN [QSequenceAnimationController] — it never touches the
/// runtime, so inspecting a clip cannot move the real stage.
///
/// Time is driven explicitly: the controller's clock is pinned to 0, so
/// `play()` always starts at 0 and `advance(t)` is the clip timeline. The
/// ticker advances the playhead by real elapsed time; stepping moves the
/// playhead by exactly one frame duration (divided by the speed).
class _LabClipInspector extends StatefulWidget {
  const _LabClipInspector({
    required this.actor,
    required this.library,
    required this.actions,
    required this.directionsFor,
  });

  final MascotActorId actor;
  final QAnimationLibrary library;
  final List<String> actions;
  final List<String> Function(String action) directionsFor;

  @override
  State<_LabClipInspector> createState() => _LabClipInspectorState();
}

class _LabClipInspectorState extends State<_LabClipInspector> with SingleTickerProviderStateMixin {
  late QSequenceAnimationController _controller;
  late Ticker _ticker;
  Duration _lastTick = Duration.zero;
  int _playheadMs = 0;
  double _speed = 1;
  bool _playing = false;
  String? _action;
  String? _directionKey;
  MascotFacing _facing = MascotFacing.right;

  @override
  void initState() {
    super.initState();
    // Pinned clock: play() always starts at 0; advance(t) is the timeline.
    _controller = QSequenceAnimationController(library: widget.library, clock: () => 0);
    _ticker = createTicker(_onTick);
    _action = widget.actions.contains('idle_breathe') ? 'idle_breathe' : (widget.actions.isEmpty ? null : widget.actions.first);
    _resolveDirection();
    if (_action != null) _play();
  }

  @override
  void didUpdateWidget(covariant _LabClipInspector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      _controller.dispose();
      // The library is stable for the page's lifetime; this only guards a
      // hot reload. Re-create on the new library.
      _controller = QSequenceAnimationController(library: widget.library, clock: () => 0);
      _playheadMs = 0;
      if (_action != null) _play();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _controller.dispose();
    super.dispose();
  }

  QAnimationClip? get _clip {
    final action = _action;
    if (action == null) return null;
    return widget.library.clip(widget.actor, action, _facing);
  }

  /// Picks the facing whose resolved direction matches [_directionKey].
  /// Returns false when no facing resolves to it. The fallback shows what
  /// the current facing actually resolves to, instead of displaying a
  /// direction the inspector cannot play.
  bool _resolveDirection() {
    final action = _action;
    if (action == null) return false;
    final keys = widget.directionsFor(action);
    if (keys.isEmpty) return false;
    _directionKey ??= keys.first;
    for (final facing in MascotFacing.values) {
      final clip = widget.library.clip(widget.actor, action, facing);
      if (clip != null && clip.direction == _directionKey) {
        _facing = facing;
        return true;
      }
    }
    final clip = widget.library.clip(widget.actor, action, _facing);
    if (clip != null && keys.contains(clip.direction)) {
      _directionKey = clip.direction;
      return true;
    }
    return false;
  }

  void _play() {
    final action = _action;
    final clip = _clip;
    if (action == null || clip == null) return;
    _playheadMs = 0;
    _controller.play(
      MascotPlayCommand(
        actor: widget.actor,
        actionId: action,
        facing: _facing,
        loop: clip.loop,
        speed: _speed,
      ),
    );
    _controller.advance(0);
    _lastTick = Duration.zero;
    _ticker.stop();
    _ticker.start();
    setState(() => _playing = true);
  }

  void _onTick(Duration elapsed) {
    final delta = elapsed - _lastTick;
    _lastTick = elapsed;
    if (delta.inMilliseconds <= 0) return;
    _playheadMs += delta.inMilliseconds;
    _controller.advance(_playheadMs);
    if (mounted) setState(() {});
  }

  void _pause() {
    _ticker.stop();
    _controller.pause(_playheadMs);
    setState(() => _playing = false);
  }

  void _resume() {
    _controller.resume(_playheadMs);
    _lastTick = Duration.zero;
    _ticker.stop();
    _ticker.start();
    setState(() => _playing = true);
  }

  void _stepForward() {
    final clip = _clip;
    final frame = _controller.frameOf(widget.actor);
    if (clip == null || frame == null) return;
    if (_playing) _pause();
    final stepMs = (clip.frames[frame.index].ms / _speed).round();
    _playheadMs += stepMs;
    _controller.advance(_playheadMs);
    setState(() {});
  }

  void _stepBack() {
    final clip = _clip;
    final frame = _controller.frameOf(widget.actor);
    if (clip == null || frame == null || frame.index == 0) return;
    if (_playing) _pause();
    final stepMs = (clip.frames[frame.index - 1].ms / _speed).round();
    _playheadMs = (_playheadMs - stepMs).clamp(0, 1 << 30).toInt();
    // Re-play from the start: a finished one-shot has left the active set,
    // so only a fresh play can show an earlier frame.
    final action = _action;
    if (action == null) return;
    _controller.play(
      MascotPlayCommand(
        actor: widget.actor,
        actionId: action,
        facing: _facing,
        loop: clip.loop,
        speed: _speed,
      ),
    );
    _controller.advance(_playheadMs);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final action = _action;
    final clip = _clip;
    final frame = _controller.frameOf(widget.actor);
    final directions = action == null ? const <String>[] : widget.directionsFor(action);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('${widget.actor.wire.toUpperCase()}', style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButton<String>(
                isExpanded: true,
                value: action,
                hint: const Text('选择动作'),
                items: [
                  for (final a in widget.actions)
                    DropdownMenuItem(value: a, child: Text(a, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() {
                    _action = v;
                    _directionKey = null;
                    _resolveDirection();
                  });
                  _play();
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButton<String>(
                isExpanded: true,
                value: _directionKey,
                hint: const Text('方向'),
                items: [
                  for (final d in directions)
                    DropdownMenuItem(value: d, child: Text(d, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() {
                    _directionKey = v;
                    _resolveDirection();
                  });
                  _play();
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 128,
              height: 144,
              color: Colors.black12,
              child: clip == null
                  ? const Center(child: Text('无 clip'))
                  : QMascotActorRenderer(
                      actor: widget.actor,
                      layout: QMascotLayout.inRect(
                        rect: const Offset(0, 0) & const Size(128, 144),
                        canvas: widget.library.canvas,
                        anchor: widget.library.anchor,
                      ),
                      frame: frame,
                      hitBounds: widget.library.hitBoundsOf(widget.actor),
                      warmup: true,
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    clip == null
                        ? 'clip：缺失'
                        : 'clip：${clip.action} / ${clip.direction} · ${clip.frames.length} 帧 · loop=${clip.loop}',
                  ),
                  Text(
                    frame == null
                        ? '帧：—'
                        : '帧：${frame.index + 1}/${clip?.frames.length} · ${clip?.frames[frame.index].ms}ms/帧 · finished=${frame.finished}',
                  ),
                  Text('朝向：${_facing.name} · 速度：${_speed}× · ${_playing ? '播放中' : '已暂停'}'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: clip == null ? null : (_playing ? _pause : _resume),
                        child: Text(_playing ? '暂停' : '播放'),
                      ),
                      OutlinedButton(onPressed: clip == null ? null : _stepBack, child: const Text('◀ 单帧')),
                      OutlinedButton(onPressed: clip == null ? null : _stepForward, child: const Text('单帧 ▶')),
                      OutlinedButton(
                        onPressed: clip == null
                            ? null
                            : () {
                                setState(() => _speed = _speed == 1 ? 0.5 : 1);
                                _play();
                              },
                        child: Text(_speed == 1 ? '切 0.5×' : '切 1×'),
                      ),
                      OutlinedButton(onPressed: clip == null ? null : _play, child: const Text('重播')),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
