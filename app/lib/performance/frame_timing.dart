import 'dart:collection';
import 'dart:io' show Platform;
import 'dart:ui' show FramePhase, FrameTiming, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// 实机帧耗时的只读采样器。
///
/// 为什么要它：V5.0.5 里「流畅度」不能靠观感下结论。这里只做两件事——记下引擎已经
/// 报上来的每一帧，以及在被问到的时候把最近一段窗口算成可复核的数字：
///
///   * 实测刷新率：相邻帧 vsync 间隔的中位数换算，**不采信**系统声明的数值；
///   * Build / Raster：分位数，不是平均值（平均值会把一次 300 ms 的卡顿摊平）；
///   * 掉帧数：间隔超过一个帧预算就按整数倍记，1 帧变 3 帧记 2。
///
/// 它不申请任何帧、不装计时器、不改变调度：`addTimingsCallback` 拿的是引擎已经统计
/// 好的数据，读一次的成本是几条整数拷贝，所以 release 版本里也可以一直开着，
/// 真机验收时导出诊断就能看到数字。
class FrameTimingSample {
  const FrameTimingSample({required this.vsyncUs, required this.buildUs, required this.rasterUs, required this.spanUs});

  /// vsync 时刻，引擎自己的时间轴（微秒）。
  final int vsyncUs;

  /// UI 线程构建耗时。
  final int buildUs;

  /// Raster 线程光栅化耗时。
  final int rasterUs;

  /// vsync 到光栅化结束的总跨度，判断有没有掉帧看的是它。
  final int spanUs;

  factory FrameTimingSample.of(FrameTiming timing) => FrameTimingSample(
    vsyncUs: timing.timestampInMicroseconds(FramePhase.vsyncStart),
    buildUs: timing.buildDuration.inMicroseconds,
    rasterUs: timing.rasterDuration.inMicroseconds,
    spanUs: timing.totalSpan.inMicroseconds,
  );
}

/// 一个观察窗口的汇总。字段全部是「测到的」，没有任何推断值。
@immutable
class FrameTimingSummary {
  const FrameTimingSummary({
    required this.frames,
    required this.windowUs,
    required this.declaredHz,
    required this.measuredHz,
    required this.intervalP50Us,
    required this.buildP50Us,
    required this.buildP95Us,
    required this.rasterP50Us,
    required this.rasterP95Us,
    required this.spanP95Us,
    required this.budgetUs,
    required this.droppedFrames,
    required this.jankFrames,
    required this.steadyRatio,
  });

  /// 窗口里参与统计的帧数。
  final int frames;

  /// 第一帧到最后一帧的跨度。
  final int windowUs;

  /// 系统声明的刷新率（`Display.refreshRate`），可能为空或不准。
  final double? declaredHz;

  /// 实测刷新率：帧间隔中位数换算；帧太少或间隔不连续时为 null。
  final double? measuredHz;

  /// 帧间隔中位数。
  final int intervalP50Us;

  final int buildP50Us;
  final int buildP95Us;
  final int rasterP50Us;
  final int rasterP95Us;
  final int spanP95Us;

  /// 判定掉帧用的帧预算（微秒）：优先按声明刷新率，其次按实测。
  final int budgetUs;

  /// 掉帧数（按整数倍计）。
  final int droppedFrames;

  /// 总跨度超过 1.5 个帧预算的帧数。
  final int jankFrames;

  /// 间隔落在中位数 1.2 倍以内的相邻帧占比：太低说明窗口里根本没有连续绘制，
  /// 这时的「实测刷新率」不能拿来当结论。
  final double steadyRatio;

  bool get reliable => frames >= FrameTimingProbe.minimumFrames && steadyRatio >= 0.8 && measuredHz != null;

  Map<String, Object?> toMap() => {
    'frames': frames,
    'windowMs': windowUs ~/ 1000,
    'declaredHz': declaredHz,
    'measuredHz': measuredHz,
    'intervalP50Us': intervalP50Us,
    'budgetUs': budgetUs,
    'buildP50Us': buildP50Us,
    'buildP95Us': buildP95Us,
    'rasterP50Us': rasterP50Us,
    'rasterP95Us': rasterP95Us,
    'spanP95Us': spanP95Us,
    'droppedFrames': droppedFrames,
    'jankFrames': jankFrames,
    'steadyRatio': steadyRatio,
    'reliable': reliable,
  };

  /// [samples] 按 vsync 升序。少于两帧时只能报单帧耗时，刷新率留空。
  static FrameTimingSummary? of(Iterable<FrameTimingSample> samples, {double? declaredHz}) {
    final ordered = samples.toList()..sort((a, b) => a.vsyncUs.compareTo(b.vsyncUs));
    if (ordered.isEmpty) return null;
    final build = [for (final s in ordered) s.buildUs]..sort();
    final raster = [for (final s in ordered) s.rasterUs]..sort();
    final span = [for (final s in ordered) s.spanUs]..sort();
    final deltas = <int>[];
    var steady = 0;
    for (var i = 1; i < ordered.length; i++) {
      final delta = ordered[i].vsyncUs - ordered[i - 1].vsyncUs;
      // 小于 1 ms 是同一帧的重复回报，大于 250 ms 是中间没画（退到后台/长时间空闲），
      // 都不代表刷新节奏。
      if (delta < 1000 || delta > 250000) continue;
      deltas.add(delta);
    }
    final interval = deltas.isEmpty ? null : _percentile([...deltas]..sort(), 0.5);
    if (interval != null) {
      for (final delta in deltas) {
        if (delta <= (interval * 1.2).round()) steady++;
      }
    }
    final measured = interval == null ? null : 1000000 / interval;
    final budget = declaredHz != null && declaredHz > 1 ? (1000000 / declaredHz).round() : interval ?? 16666;
    var dropped = 0;
    if (interval != null) {
      for (final delta in deltas) {
        dropped += (delta / budget).round() - 1;
      }
    }
    return FrameTimingSummary(
      frames: ordered.length,
      windowUs: ordered.last.vsyncUs - ordered.first.vsyncUs,
      declaredHz: declaredHz,
      measuredHz: measured == null ? null : _round1(measured),
      intervalP50Us: interval ?? 0,
      buildP50Us: _percentile(build, 0.5),
      buildP95Us: _percentile(build, 0.95),
      rasterP50Us: _percentile(raster, 0.5),
      rasterP95Us: _percentile(raster, 0.95),
      spanP95Us: _percentile(span, 0.95),
      budgetUs: budget,
      droppedFrames: dropped < 0 ? 0 : dropped,
      jankFrames: ordered.where((s) => s.spanUs > budget * 1.5).length,
      steadyRatio: deltas.isEmpty ? 0 : _round2(steady / deltas.length),
    );
  }

  static int _percentile(List<int> sorted, double p) {
    if (sorted.isEmpty) return 0;
    final index = ((sorted.length - 1) * p).round();
    return sorted[index];
  }

  static double _round1(double value) => (value * 10).roundToDouble() / 10;

  static double _round2(double value) => (value * 100).roundToDouble() / 100;
}

/// 全局唯一的采样器。只保留最近 [capacity] 帧，内存上限固定。
class FrameTimingProbe {
  FrameTimingProbe._();

  static final FrameTimingProbe instance = FrameTimingProbe._();

  /// 10 s @ 120 Hz 的窗口，够看清一次切换，也不会无限涨。
  static const capacity = 1200;

  /// 少于这个帧数的窗口不报刷新率（见 [FrameTimingSummary.reliable]）。
  static const minimumFrames = 20;

  final Queue<FrameTimingSample> _ring = ListQueue<FrameTimingSample>();
  bool _attached = false;
  int _seen = 0;

  /// 测试里没有平台侧，也不该让每个 widget 测试都挂一个 timing 回调。
  static bool get _testing => Platform.environment.containsKey('FLUTTER_TEST');

  /// 只登记一次回调。重复调用无副作用。
  void attach() {
    if (_attached || _testing) return;
    _attached = true;
    SchedulerBinding.instance.addTimingsCallback(_accept);
  }

  void _accept(List<FrameTiming> timings) {
    for (final timing in timings) {
      _add(FrameTimingSample.of(timing));
    }
  }

  void _add(FrameTimingSample sample) {
    _seen++;
    _ring.addLast(sample);
    while (_ring.length > capacity) {
      _ring.removeFirst();
    }
  }

  /// 自 attach 以来一共收到多少帧，用来区分「没采到」和「一帧没画」。
  int get seen => _seen;

  int get buffered => _ring.length;

  /// 最近 [window] 的汇总；窗口里没有帧时返回 null。
  FrameTimingSummary? snapshot({Duration window = const Duration(seconds: 10), double? declaredHz}) {
    if (_ring.isEmpty) return null;
    final cutoff = _ring.last.vsyncUs - window.inMicroseconds;
    final samples = _ring.where((sample) => sample.vsyncUs >= cutoff);
    return FrameTimingSummary.of(samples, declaredHz: declaredHz ?? declaredRefreshRate());
  }

  /// 系统声明的刷新率。读不到就是 null——不猜 60，也不猜 120。
  static double? declaredRefreshRate() {
    try {
      final displays = PlatformDispatcher.instance.displays;
      if (displays.isEmpty) return null;
      // 主屏（id 在多数平台上从 0 开始，其余按声明顺序兜底）。
      final display = displays.reduce((a, b) => a.id <= b.id ? a : b);
      final hz = display.refreshRate;
      return hz > 1 ? hz : null;
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  void addForTest(FrameTimingSample sample) => _add(sample);

  /// 测试用：造一条连续帧序列（间隔 [gapUs]）。
  @visibleForTesting
  void feedForTest({
    required int frames,
    int gapUs = 8333,
    int buildUs = 3000,
    int rasterUs = 4000,
    int startUs = 1000000,
  }) {
    for (var i = 0; i < frames; i++) {
      final vsync = startUs + i * gapUs;
      _add(FrameTimingSample(vsyncUs: vsync, buildUs: buildUs, rasterUs: rasterUs, spanUs: buildUs + rasterUs));
    }
  }

  @visibleForTesting
  void resetForTest() {
    _ring.clear();
    _attached = false;
    _seen = 0;
  }
}
