import 'dart:collection';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// 一条时间线事件：什么时候、发生了什么、带了什么数字。
@immutable
class LifecycleMark {
  const LifecycleMark(this.kind, this.atMs, [this.data]);

  /// 事件名（`lifecycle.resumed`、`firstFrame`、`hold.acquire` 之类）。
  final String kind;

  /// 从 App 启动（第一次访问本对象）算起的毫秒数。
  final int atMs;

  /// 附带的数字，不放任何用户内容。
  final Map<String, Object?>? data;

  Map<String, Object?> toMap() => {'kind': kind, 'atMs': atMs, ...?data};
}

/// 前后台切换的时间线（V5.0.5 · P1 · 8）。
///
/// 闪屏只能靠设备日志定位：这里记下每次 `lifecycle` 变化、回来之后第一帧的延迟，
/// 以及启动/恢复时关键节点的耗时。**只记时间与计数**，不含页面内容与用户输入。
///
/// 它不申请帧、不装计时器：`addPostFrameCallback` 只在下一次真实帧里回调，
/// 所以「回来之后有没有画」本身就是证据——没有 `firstFrame` 事件就是没画。
class LifecycleTimeline extends WidgetsBindingObserver {
  LifecycleTimeline({@visibleForTesting Stopwatch? clock, this.capacity = 64})
    : _clock = clock ?? (Stopwatch()..start());

  /// 全局实例；测试可整体替换。
  static LifecycleTimeline instance = LifecycleTimeline();

  /// 只留最近多少条，App 长跑也不会涨内存。
  final int capacity;

  final Stopwatch _clock;
  final Queue<LifecycleMark> _marks = ListQueue<LifecycleMark>();
  final Stopwatch _sinceResume = Stopwatch();
  bool _attached = false;
  bool _frameWaiting = false;
  int _resumes = 0;

  bool get attached => _attached;

  bool get waitingForFirstFrame => _frameWaiting;

  int get resumes => _resumes;

  List<LifecycleMark> get marks => List<LifecycleMark>.unmodifiable(_marks);

  /// 登记一次。绑定就绪后才能调（`DshApp.initState`）。
  void attach() {
    if (_attached) return;
    _attached = true;
    WidgetsBinding.instance.addObserver(this);
    mark('app.attach');
  }

  @visibleForTesting
  void detach() {
    if (!_attached) return;
    _attached = false;
    WidgetsBinding.instance.removeObserver(this);
  }

  void mark(String kind, [Map<String, Object?>? data]) {
    _marks.addLast(LifecycleMark(kind, _clock.elapsedMilliseconds, data));
    while (_marks.length > capacity) {
      _marks.removeFirst();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    mark('lifecycle.${state.name}');
    if (state == AppLifecycleState.resumed) {
      _resumes++;
      _sinceResume
        ..reset()
        ..start();
      _awaitFirstFrame();
    }
  }

  void _awaitFirstFrame() {
    if (_frameWaiting) return;
    _frameWaiting = true;
    // 不排帧：只有真的画出下一帧才会有这个回调。
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _frameWaiting = false;
      mark('firstFrame', {'sinceResumeMs': _sinceResume.elapsedMilliseconds});
    });
  }

  /// 诊断导出用：事件表 + 一句能直接读的现状。
  Map<String, Object?> toMap() => {
    'uptimeMs': _clock.elapsedMilliseconds,
    'resumes': _resumes,
    'waitingForFirstFrame': _frameWaiting,
    'events': [for (final mark in _marks) mark.toMap()],
  };

  /// 最近一次「回到前台 → 第一帧」的耗时；没画过就是 null。
  int? get lastFirstFrameMs {
    for (final mark in _marks.toList().reversed) {
      if (mark.kind == 'firstFrame') return mark.data?['sinceResumeMs'] as int?;
    }
    return null;
  }

  @visibleForTesting
  void resetForTest() {
    detach();
    _marks.clear();
    _sinceResume.reset();
    _frameWaiting = false;
    _resumes = 0;
  }

  @visibleForTesting
  void noteFirstFrameForTest() {
    _frameWaiting = false;
    mark('firstFrame', {'sinceResumeMs': _sinceResume.elapsedMilliseconds});
  }
}
