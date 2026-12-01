// 协作正文的帧同步合并器（V5.0.5 · P0 · 4）。
//
// 议会/团队以前各有两层固定 Timer：数据层 40ms、页面 32ms。两层叠起来，
// 120Hz 屏幕上正文也只有 25 次/秒左右，看起来是一跳一跳的。这里不再猜
// 「一帧多少毫秒」，而是直接挂到 Flutter 的帧回调：
//
// - 同一帧内到达多少条 delta，都只保留**最新一份完整快照**；
// - 这一帧开始前（transient callback 阶段）交给页面一次 setState，所以
//   60Hz 屏幕每帧一次、120Hz 屏幕每帧一次，不再被固定 Timer 限死；
// - 没有新数据就不排帧，不触发无意义刷新；
// - 终态、错误、取消、工具结束走 [push] 的 `immediate`，立即上屏。
//
// 只做「什么时候通知界面」，不碰内容：数据在到达时已经完整写进快照。

import 'package:flutter/scheduler.dart';

/// 把高频更新合并到屏幕帧：一帧最多一次 [onFlush]。
class FrameCoalescer<T extends Object> {
  FrameCoalescer({required this.onFlush});

  /// 真正把最新快照交给界面（通常是 setState）。
  final void Function(T value) onFlush;

  T? _pending;
  bool _hasPending = false;
  int? _frameCallback;
  bool _disposed = false;

  /// 有没有还没上屏的快照（测试与「结束时补发」用）。
  bool get hasPending => _hasPending;

  /// 推入一份最新快照。
  ///
  /// [immediate]：终态、错误、取消、工具结束等低频但关键的状态，立即刷新，
  /// 不等下一帧的普通增量窗口。
  void push(T value, {bool immediate = false}) {
    if (_disposed) return;
    _pending = value;
    _hasPending = true;
    if (immediate) {
      flush();
      return;
    }
    _frameCallback ??= SchedulerBinding.instance.scheduleFrameCallback((_) {
      _frameCallback = null;
      flush();
    });
  }

  /// 立即把待上屏的最新快照交出去；没有待处理就什么也不做。
  void flush() {
    final id = _frameCallback;
    if (id != null) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(id);
      _frameCallback = null;
    }
    if (!_hasPending || _disposed) return;
    final value = _pending;
    _pending = null;
    _hasPending = false;
    if (value != null) onFlush(value);
  }

  /// 页面销毁：撤掉还没跑的帧回调，之后任何 push 都不再生效。
  void dispose() {
    _disposed = true;
    _hasPending = false;
    _pending = null;
    final id = _frameCallback;
    if (id != null) SchedulerBinding.instance.cancelFrameCallbackWithId(id);
    _frameCallback = null;
  }
}
