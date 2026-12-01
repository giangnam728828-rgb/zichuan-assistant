// V5.0.5 · P0 · 4：协作正文由「一层帧同步」合并，不再有固定 Timer。
//
// 这一组测试直接验证合并器：同一帧里推多少份快照都只上屏一次、最后一次；
// 终态/工具结束走立即刷新；没有数据就不排帧。

import 'package:dsh_app/collab/collab_frame_updates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('同一帧内多次 push：只回调一次，且是最新一份', (tester) async {
    final seen = <int>[];
    final frames = FrameCoalescer<int>(onFlush: seen.add);
    for (var i = 0; i < 6; i++) {
      frames.push(i);
    }
    expect(seen, isEmpty, reason: '帧回调之前不能上屏');
    await tester.pump();
    expect(seen, [5], reason: '一帧只能通知一次，且必须是最后一份');
    frames.dispose();
  });

  testWidgets('跨帧连续到达：每一帧各一次，内容连续', (tester) async {
    final seen = <int>[];
    final frames = FrameCoalescer<int>(onFlush: seen.add);
    for (var frame = 0; frame < 3; frame++) {
      frames.push(frame * 10);
      frames.push(frame * 10 + 1);
      await tester.pump();
    }
    expect(seen, [1, 11, 21]);
    frames.dispose();
  });

  testWidgets('立即刷新：不等帧，且撤掉待处理的帧回调', (tester) async {
    final seen = <int>[];
    final frames = FrameCoalescer<int>(onFlush: seen.add);
    frames.push(1);
    frames.push(2, immediate: true);
    expect(seen, [2]);
    await tester.pump();
    expect(seen, [2], reason: '立即刷新之后不能再补发一次');
    frames.dispose();
  });

  testWidgets('没有新数据：不触发刷新', (tester) async {
    final seen = <int>[];
    final frames = FrameCoalescer<int>(onFlush: seen.add);
    await tester.pump();
    await tester.pump();
    expect(seen, isEmpty);
    frames.flush();
    expect(seen, isEmpty);
    frames.dispose();
  });

  testWidgets('push 后立即 dispose：不再上屏，也不留帧回调', (tester) async {
    final seen = <int>[];
    final frames = FrameCoalescer<int>(onFlush: seen.add);
    frames.push(1);
    frames.dispose();
    await tester.pump();
    expect(seen, isEmpty);
    frames.push(2);
    await tester.pump();
    expect(seen, isEmpty);
  });
}
