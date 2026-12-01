import 'dart:ui' show FrameTiming;

import 'package:dsh_app/performance/frame_timing.dart';
import 'package:flutter_test/flutter_test.dart';

/// 一帧，间隔 [gapUs]，Build/Raster 各 [buildUs]/[rasterUs]。
FrameTimingSample frame(int index, {int gapUs = 8333, int buildUs = 3000, int rasterUs = 4000}) {
  final vsync = 1000000 + index * gapUs;
  return FrameTimingSample(vsyncUs: vsync, buildUs: buildUs, rasterUs: rasterUs, spanUs: buildUs + rasterUs);
}

void main() {
  group('实测刷新率', () {
    test('120 Hz 连续 60 帧量出来是 120', () {
      final summary = FrameTimingSummary.of([for (var i = 0; i < 60; i++) frame(i)], declaredHz: 120)!;
      expect(summary.frames, 60);
      expect(summary.measuredHz, closeTo(120, 0.5));
      expect(summary.intervalP50Us, 8333);
      expect(summary.droppedFrames, 0);
      expect(summary.jankFrames, 0);
      expect(summary.reliable, isTrue);
    });

    test('60 Hz 面板不会被声明值抬高', () {
      final summary = FrameTimingSummary.of([for (var i = 0; i < 60; i++) frame(i, gapUs: 16666)], declaredHz: 120)!;
      // 声明 120、实测 60：两个数字都留着，结论看 measuredHz。
      expect(summary.declaredHz, 120);
      expect(summary.measuredHz, closeTo(60, 1));
      // 预算按声明算，于是每一帧都算掉帧——这正是「系统把 App 压在 60」的证据。
      expect(summary.droppedFrames, greaterThan(40));
    });

    test('中途掉一帧按一帧记，连续两次掉帧记两帧', () {
      final samples = <FrameTimingSample>[];
      var vsync = 1000000;
      for (var i = 0; i < 40; i++) {
        final gap = i == 10 || i == 20 ? 16666 : (i == 30 ? 25000 : 8333);
        vsync += gap;
        samples.add(FrameTimingSample(vsyncUs: vsync, buildUs: 3000, rasterUs: 4000, spanUs: 7000));
      }
      final summary = FrameTimingSummary.of(samples, declaredHz: 120)!;
      // i=10、20 各多一个 8333，i=30 多了两个。
      expect(summary.droppedFrames, 4);
      expect(summary.measuredHz, closeTo(120, 0.5));
    });

    test('同一帧的重复回报和长时间空闲都不进间隔统计', () {
      final samples = [
        frame(0),
        // 同帧重复回报
        FrameTimingSample(vsyncUs: 1000000 + 300, buildUs: 3000, rasterUs: 4000, spanUs: 7000),
        frame(1),
        frame(2),
        // 中间退到后台 3 s
        frame(3, gapUs: 3000000),
        frame(4, gapUs: 3000000),
      ];
      final summary = FrameTimingSummary.of(samples, declaredHz: 120)!;
      expect(summary.measuredHz, closeTo(120, 0.5));
      expect(summary.steadyRatio, 1);
    });

    test('帧数太少时不宣布可靠', () {
      final summary = FrameTimingSummary.of([for (var i = 0; i < 5; i++) frame(i)], declaredHz: 120)!;
      expect(summary.reliable, isFalse);
      expect(summary.measuredHz, closeTo(120, 0.5));
    });

    test('只有一帧时没有刷新率可报', () {
      final summary = FrameTimingSummary.of([frame(0)])!;
      expect(summary.frames, 1);
      expect(summary.measuredHz, isNull);
      expect(summary.reliable, isFalse);
    });

    test('没有帧就没有汇总', () {
      expect(FrameTimingSummary.of(const []), isNull);
    });

    test('乱序进来的帧按 vsync 排好再算', () {
      final ordered = [for (var i = 0; i < 30; i++) frame(i)];
      final shuffled = [...ordered]..setAll(0, ordered.reversed.toList());
      final summary = FrameTimingSummary.of(shuffled, declaredHz: 120)!;
      expect(summary.measuredHz, closeTo(120, 0.5));
      expect(summary.windowUs, 29 * 8333);
    });
  });

  group('Build / Raster 分位数', () {
    test('p50 与 p95 取的是排序后的位置，不是平均值', () {
      final samples = <FrameTimingSample>[];
      for (var i = 0; i < 100; i++) {
        samples.add(
          FrameTimingSample(vsyncUs: 1000000 + i * 8333, buildUs: i * 100, rasterUs: i * 200, spanUs: i * 300),
        );
      }
      final summary = FrameTimingSummary.of(samples, declaredHz: 120)!;
      expect(summary.buildP50Us, 5000);
      expect(summary.buildP95Us, 9400);
      expect(summary.rasterP50Us, 10000);
      expect(summary.rasterP95Us, 18800);
      expect(summary.spanP95Us, 28200);
      // 平均值会把长尾摊平：p95 与 p50 的差别就是这一条要守住的。
      expect(summary.buildP95Us, greaterThan(summary.buildP50Us));
    });

    test('超过 1.5 个帧预算的帧单独计数', () {
      final samples = <FrameTimingSample>[];
      for (var i = 0; i < 40; i++) {
        final slow = i >= 30;
        samples.add(
          FrameTimingSample(
            vsyncUs: 1000000 + i * 8333,
            buildUs: slow ? 14000 : 3000,
            rasterUs: slow ? 9000 : 4000,
            spanUs: slow ? 23000 : 7000,
          ),
        );
      }
      final summary = FrameTimingSummary.of(samples, declaredHz: 120)!;
      expect(summary.jankFrames, 10);
      expect(summary.jankFrames, lessThan(summary.frames));
    });
  });

  group('采样窗口', () {
    test('只统计窗口内的帧', () {
      final probe = FrameTimingProbe.instance;
      probe.resetForTest();
      addTearDown(probe.resetForTest);
      // 先喂 30 帧（1 s 前），再喂 30 帧（最近）。
      probe.feedForTest(frames: 30, startUs: 1000000);
      probe.feedForTest(frames: 30, startUs: 5000000);
      final recent = probe.snapshot(window: const Duration(seconds: 1), declaredHz: 120)!;
      expect(recent.frames, 30);
      final all = probe.snapshot(window: const Duration(seconds: 60), declaredHz: 120)!;
      expect(all.frames, 60);
      expect(probe.buffered, 60);
      expect(probe.seen, 60);
    });

    test('环形缓冲有上限，长跑不会涨内存', () {
      final probe = FrameTimingProbe.instance;
      probe.resetForTest();
      addTearDown(probe.resetForTest);
      probe.feedForTest(frames: FrameTimingProbe.capacity + 50);
      expect(probe.buffered, FrameTimingProbe.capacity);
      expect(probe.seen, FrameTimingProbe.capacity + 50);
    });

    test('没有帧时 snapshot 是空的，不是编出来的 60', () {
      final probe = FrameTimingProbe.instance;
      probe.resetForTest();
      addTearDown(probe.resetForTest);
      expect(probe.snapshot(), isNull);
    });

    test('测试环境不登记 timing 回调', () {
      final probe = FrameTimingProbe.instance;
      probe.resetForTest();
      addTearDown(probe.resetForTest);
      probe.attach();
      expect(probe.seen, 0);
    });
  });

  test('toMap 里的键就是诊断导出的字段', () {
    final summary = FrameTimingSummary.of([for (var i = 0; i < 40; i++) frame(i)], declaredHz: 120)!;
    final map = summary.toMap();
    expect(
      map.keys,
      containsAll(['frames', 'measuredHz', 'declaredHz', 'buildP95Us', 'rasterP95Us', 'droppedFrames', 'reliable']),
    );
    expect(map['measuredHz'], isA<double>());
    expect(map['frames'], 40);
  });

  test('引擎给的 FrameTiming 能被原样读出来', () {
    final timing = FrameTiming(
      vsyncStart: 1000,
      buildStart: 1200,
      buildFinish: 4200,
      rasterStart: 4300,
      rasterFinish: 8300,
      rasterFinishWallTime: 8400,
    );
    final sample = FrameTimingSample.of(timing);
    expect(sample.vsyncUs, 1000);
    expect(sample.buildUs, 3000);
    expect(sample.rasterUs, 4000);
    expect(sample.spanUs, 7300);
  });
}
