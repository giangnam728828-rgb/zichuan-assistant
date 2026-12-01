// 川水 V4.4 · 底部导航收缩的**唯一判定入口**。
//
// 旧实现（v4.3 及之前）直接在外壳里读 `ScrollUpdateNotification` 的像素差：
// 分不清「用户手指拖动」「程序 animateTo/jumpTo」「流式输出自动跟随」
// 「Markdown 高度变化」「键盘挤压布局」——于是出现「没滑也收」「滑了不收」
// 「流式输出把导航带走」这些反复被反馈的问题。
//
// 这里的规则（对应整改任务书 2.3–2.6）：
//
// 1. **只认带 dragDetails 的滚动事件**：Flutter 只给手指拖动产生的
//    `ScrollUpdateNotification` / `ScrollStartNotification` 带 dragDetails；
//    `animateTo()`、`jumpTo()`、`ScrollPosition.correctPixels()`、流式增长
//    引起的范围变化都不带。程序滚动只更新基线，永不改状态。
// 2. **双阈值迟滞**：往下读累计 24dp 收起；反向累计 12dp 展开。1–3dp 的
//    手指抖动到不了阈值，来回轻扫也不会连续开合（达到阈值后本段手势即结账，
//    要再动 24/12 才会再变一次）。
// 3. **接近底部强制展开（仅限真实手势）**：手指拖到距最新消息 < 48dp
//    （`extentAfter`）时一定展开，不管前面收没收起；回到顶部（overscroll）同理。
//    V5.0.1 收紧：这条判据只能由带 dragDetails 的事件触发。jumpTo / animateTo /
//    贴底跟随 / 位置恢复 / 流式内容长高引起的范围变化都不许把导航拉回来——
//    否则「上翻收起导航、模型继续输出」时导航会自己弹回。
// 4. **键盘**：弹起立刻收起；收起后延迟 120ms 再展开，避开输入法动画。
// 5. **只认最外层、竖向、当前标签**：嵌套列表（横向 chip 行、代码块里的
//    滚动区）不参与；四个根标签（对话/任务/工具/设置）都参与，由外壳在
//    每个页面上单独挂监听、只放行当前标签的通知（V5.0.4 · P0 · 3）。
//
// 控制器只管「目标状态」，动画仍由外壳的一条 [AnimationController] 驱动，
// 所以导航位移、页面抬升、列表留白始终是同一个进度。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;

/// 导航收缩/展开的判定器。纯逻辑（除了展开延迟用的 [Timer]），可直接单测。
class NavigationCollapseController {
  NavigationCollapseController({
    this.collapseAfter = 24,
    this.expandAfter = 12,
    this.bottomZone = 48,
    this.returnDelay = const Duration(milliseconds: 120),
    this.onChange,
  });

  /// 往下读多少 dp 收起。
  final double collapseAfter;

  /// 往回读多少 dp 展开。
  final double expandAfter;

  /// 距列表末尾小于这个距离时强制展开。
  final double bottomZone;

  /// 展开前的延迟（键盘收起、手势结束）。
  final Duration returnDelay;

  /// 目标状态变化时回调：true = 收起，false = 展开。
  final void Function(bool collapsed)? onChange;

  bool _collapsed = false;
  bool _keyboard = false;
  Timer? _return;

  /// 这次收起是键盘引起的，还是手指滚出来的。
  ///
  /// 回前台对账时只处理键盘那一种：手势收起的导航是用户自己选的阅读姿态，
  /// 不能因为切了一次 APP 就弹回来（V5.0.4 · P0 · 7.4）。
  bool _collapsedByKeyboard = false;

  /// 当前目标状态：true = 导航应收起。
  bool get collapsed => _collapsed;

  /// 键盘是否弹起（弹起期间一切手势判定都让位给键盘）。
  bool get keyboardUp => _keyboard;

  /// 是否正被手指拖着（调试/测试用）。
  bool get dragging => _dragging;

  bool _dragging = false;

  /// 本次手势的起点位置，用来在松手时补一次「快速甩动」判定。
  double _gestureStart = 0;

  /// 本次手势内已结算的位移（方向反转时重置）。
  double _down = 0;
  double _up = 0;
  double _lastPixels = 0;

  /// 外壳每次挂到 `NotificationListener<ScrollNotification>` 上。
  ///
  /// 返回 false 让通知继续冒泡（不吞事件）。
  bool handle(ScrollNotification n) {
    // depth 是「跨过几层 viewport」：当前列表自己的 CustomScrollView 已经算
    // 一层（外层 listener 收到时 depth 至少 1），所以 > 1 才是嵌套列表
    // （代码块里的滚动区、卡片里的横向行）。
    if (n.depth > 1) return false;
    if (n.metrics.axis != Axis.vertical) return false;
    final metrics = n.metrics;

    switch (n) {
      case ScrollStartNotification(:final dragDetails):
        _dragging = dragDetails != null;
        _lastPixels = metrics.pixels;
        _gestureStart = metrics.pixels;
        _down = 0;
        _up = 0;
        if (_dragging && _keyboard) {
          // 键盘还开着就拖动列表：先收起键盘由系统处理，导航保持收起。
          _dragging = false;
        }
      case ScrollUpdateNotification(:final dragDetails):
        final delta = metrics.pixels - _lastPixels;
        _lastPixels = metrics.pixels;
        if (dragDetails != null && !_keyboard) {
          _dragging = true;
          _accumulate(delta, metrics);
        }
      // 程序滚动（jumpTo / animateTo / 贴底跟随 / 位置恢复 / 内容高度变化）
      // 与惯性滑行都落到这里：**只更新基线，不碰目标状态**。
      //
      // V5.0.1 · 这里原来会调 _syncBottom()：只要滚动范围变化让 extentAfter
      // 掉进 48dp，已经收起的导航就被强行拉回来——流式输出贴着底长高时，
      // 用户上翻收起的导航会自己弹回来，正是本轮要修的 bug。
      case ScrollEndNotification(:final metrics):
        // 松手：快速甩动可能在拖动阶段还没到 24dp（手指抬起很快），
        // 用整段手势位移补一次。只对真实手势生效，程序滚动 _dragging 为 false。
        if (_dragging && !_atBottom(metrics)) {
          final moved = metrics.pixels - _gestureStart;
          if (moved.abs() >= collapseAfter) {
            _set(moved > 0 ? true : false, immediate: false);
          }
        }
        _dragging = false;
      case OverscrollNotification(:final metrics, :final dragDetails):
        // 拖到顶（看更早内容）：立刻回来。下拉刷新式的顶部回弹也在此。
        if (dragDetails != null && metrics.pixels <= 0) _set(false);
      case UserScrollNotification(direction: ScrollDirection.idle):
        _dragging = false;
      default:
        break;
    }
    return false;
  }

  /// 一次**真实手指拖动**增量。程序滚动永远不进这里。
  void _accumulate(double delta, ScrollMetrics metrics) {
    if (delta > 0) {
      _down += delta;
      _up = 0;
    } else if (delta < 0) {
      _up += -delta;
      _down = 0;
    }
    // 已经贴着最新消息：导航本来就该在，不再判「往下读」——否则手指拖到
    // 底部的同一帧里会先收起再展开，动画抖一下。
    if (_atBottom(metrics)) {
      if (_collapsed) _set(false, immediate: true);
      return;
    }
    if (!_collapsed && _down >= collapseAfter) {
      _set(true);
    } else if (_collapsed && _up >= expandAfter) {
      _set(false);
    }
  }

  /// 视口是否已经贴着最新内容（`extentAfter` 进入底区）。
  ///
  /// 只有真实手势能拿它做决定；程序滚动一律不看。
  bool _atBottom(ScrollMetrics metrics) {
    if (_keyboard) return false;
    if (!metrics.hasContentDimensions) return false;
    return metrics.extentAfter <= bottomZone;
  }

  /// 键盘开合。弹起立刻收起；收起延迟 [returnDelay] 再展开。
  void setKeyboard(bool up) {
    if (up == _keyboard) return;
    _keyboard = up;
    _dragging = false;
    if (up) {
      _return?.cancel();
      final was = _collapsed;
      _set(true, byKeyboard: true);
      if (was) return; // 本来就是手指收起的：别把原因记到键盘头上
    } else {
      _scheduleExpand();
    }
  }

  /// APP 进后台：冻结手势判定，但**不改目标状态**，也不排展开定时器。
  ///
  /// 后台期间系统会临时改键盘 inset；如果照常走 [setKeyboard]，导航会在
  /// 回前台时先展开再收起，页面跟着上下跳（V5.0.4 · P0 · 7.4）。
  void suspend() {
    _return?.cancel();
    _return = null;
    _dragging = false;
    _down = 0;
    _up = 0;
  }

  /// 回前台的一次性对账：只认键盘的最终状态，直接落位，不播动画。
  void syncForResume(bool keyboardUp) {
    _return?.cancel();
    _return = null;
    _dragging = false;
    _down = 0;
    _up = 0;
    if (keyboardUp) {
      _keyboard = true;
      if (!_collapsed) {
        _set(true, immediate: true, byKeyboard: true);
      } else {
        _collapsedByKeyboard = true;
      }
      return;
    }
    _keyboard = false;
    // 键盘收起：只有「当初是键盘把它收起来的」才跟着展开；
    // 用户上翻收起的那一次保持收起，位置不跳。
    if (_collapsed && _collapsedByKeyboard) _set(false, immediate: true);
  }

  /// 换标签 / 换会话 / 新建对话 / 点「回到底部」：立即展开，并清掉手势残留。
  void reset() {
    _dragging = false;
    _down = 0;
    _up = 0;
    _return?.cancel();
    _set(false, immediate: true);
  }

  /// 用户明确要求回到底部（点了按钮）：立刻展开，不等 120ms。
  void revealNow() => reset();

  void _scheduleExpand() {
    _return?.cancel();
    _return = Timer(returnDelay, () {
      if (_keyboard) return;
      _set(false, immediate: true);
    });
  }

  void _set(bool want, {bool immediate = false, bool byKeyboard = false}) {
    if (want) {
      // 想收起：取消还没到点的展开，别在 120ms 后自己弹回来。
      _return?.cancel();
      if (_collapsed) return;
      _collapsed = true;
      _collapsedByKeyboard = byKeyboard;
      // 结算：本段手势已经改变过状态，要再动一个完整阈值才会再变。
      _down = 0;
      _up = 0;
      onChange?.call(true);
      return;
    }
    if (!_collapsed) {
      _return?.cancel();
      return;
    }
    if (!immediate) {
      // 展开走统一的延迟：手势刚停、键盘刚收时不立刻弹回来。
      _scheduleExpand();
      return;
    }
    _return?.cancel();
    _collapsed = false;
    _collapsedByKeyboard = false;
    _down = 0;
    _up = 0;
    onChange?.call(false);
  }

  void dispose() {
    _return?.cancel();
    _return = null;
  }
}
