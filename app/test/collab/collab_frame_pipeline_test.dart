// V5.0.5 · P0 · 4：协作正文只有一层帧同步，不再有 40ms + 32ms 双层 Timer。
//
// 这是一条源码级回归：一旦有人把固定 Timer 加回数据层或页面层，测试直接
// 失败。行为层面的「一帧一次、最后一份」由 collab_frame_updates_test 覆盖。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('数据层不再有 collabActivityThrottle / 固定 40ms 合并窗口', () {
    final source = File('lib/collab/collab_activity.dart').readAsStringSync();
    expect(source, isNot(contains('collabActivityThrottle')));
    expect(source, isNot(contains('Duration(milliseconds: 40)')));
    expect(source, isNot(contains('Timer(')), reason: '数据层不应自己造帧时钟');
  });

  test('议会与团队页面只有帧同步合并，不再有 32ms Timer', () {
    for (final path in ['lib/ui/council/council_page.dart', 'lib/ui/team/team_page.dart']) {
      final source = File(path).readAsStringSync();
      expect(source, isNot(contains('Duration(milliseconds: 32)')), reason: path);
      expect(source, contains('FrameCoalescer'), reason: path);
    }
  });

  test('编排器的模型调用仍然严格串行（峰值 1）', () {
    final source = File('lib/council/collab_orchestrator.dart').readAsStringSync();
    expect(source, contains('ModelCallGate.workersPerChannel'));
    expect(source, contains('Future.wait([for (var i = 0; i < maxWorkers; i++) worker()])'));
  });
}
