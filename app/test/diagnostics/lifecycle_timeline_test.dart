import 'package:dsh_app/diagnostics/lifecycle_timeline.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// 前后台时间线（V5.0.5 · P1 · 8）：只记时间，不给结论。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LifecycleTimeline timeline;

  setUp(() {
    timeline = LifecycleTimeline();
  });

  tearDown(() {
    timeline.resetForTest();
    LifecycleTimeline.instance = LifecycleTimeline();
  });

  test('后台/前台各记一条，时间单调递增', () {
    timeline.mark('app.attach');
    timeline.mark('lifecycle.inactive');
    timeline.mark('lifecycle.paused');
    timeline.mark('lifecycle.resumed');
    final kinds = timeline.marks.map((m) => m.kind).toList();
    expect(kinds, ['app.attach', 'lifecycle.inactive', 'lifecycle.paused', 'lifecycle.resumed']);
    for (var i = 1; i < timeline.marks.length; i++) {
      expect(timeline.marks[i].atMs, greaterThanOrEqualTo(timeline.marks[i - 1].atMs));
    }
  });

  test('回到前台后等第一帧，画了就记下耗时', () async {
    timeline.didChangeAppLifecycleState(AppLifecycleState.paused);
    timeline.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(timeline.resumes, 1);
    expect(timeline.waitingForFirstFrame, isTrue);
    // 真帧回调要等引擎排帧；这里直接给一帧，验证记录本身。
    timeline.noteFirstFrameForTest();
    expect(timeline.waitingForFirstFrame, isFalse);
    expect(timeline.lastFirstFrameMs, isNotNull);
    final firstFrame = timeline.marks.lastWhere((m) => m.kind == 'firstFrame');
    expect(firstFrame.data?['sinceResumeMs'], isA<int>());
  });

  test('回来两次就记两次，最后一条是最新那次', () {
    for (var i = 0; i < 2; i++) {
      timeline.didChangeAppLifecycleState(AppLifecycleState.resumed);
      timeline.noteFirstFrameForTest();
    }
    expect(timeline.resumes, 2);
    expect(timeline.marks.where((m) => m.kind == 'firstFrame').length, 2);
  });

  test('容量有上限，长跑不会无限涨', () {
    final small = LifecycleTimeline(capacity: 4);
    for (var i = 0; i < 10; i++) {
      small.mark('step.$i');
    }
    expect(small.marks.length, 4);
    expect(small.marks.last.kind, 'step.9');
  });

  test('导出里的字段就是诊断要读的字段', () {
    timeline.didChangeAppLifecycleState(AppLifecycleState.resumed);
    timeline.noteFirstFrameForTest();
    final map = timeline.toMap();
    expect(map.keys, containsAll(['uptimeMs', 'resumes', 'waitingForFirstFrame', 'events']));
    expect(map['resumes'], 1);
    final events = map['events'] as List;
    expect(events.last, containsPair('kind', 'firstFrame'));
  });

  test('没有回来过就没有首帧耗时，不编一个 0', () {
    timeline.mark('app.attach');
    expect(timeline.lastFirstFrameMs, isNull);
  });
}
