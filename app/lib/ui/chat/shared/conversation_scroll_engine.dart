// 三种会话**唯一**的聊天滚动引擎（V5.0 · 第一部分）。
//
// 背景：普通聊天（`chat_list.dart`）一直用「居中锚定 + 双段 sliver」的
// `CustomScrollView`，并自带一整套手势治理：手指按下/拖动/松开、`_held`
// 展开锁定、`_followWaiting` 延迟跟随、流式内容的流体滑行（glide）、
// 用户主动滚动优先于程序跟随、顶部边界与历史插入补偿。议会/团队虽然也
// 接到了 `ConversationTimeline`，但那条路径只有一份简化的
// `FollowScrollPhysics`：没有手指跟踪、没有展开锁定、没有流体滑行，
// 也没有真正的锚定结构——同一个 App 里同一个动作手感不同。
//
// 这里把普通聊天那套能力**原样**抽出来，成为一份可复用的引擎：
//
// - [ConversationScrollEngine]：滚动控制器、贴底判定、手势状态机、
//   跟随调度、流体滑行、顶部边界、位置恢复、每条会话独立记住位置。
// - [ConversationViewport]：把引擎接到 `CustomScrollView` + [EdgeFade]
//   上的视图组件；三种会话都用它，不再各自 new 一个滚动视图。
// - [ConversationJumpButton]：「回到底部 / 有新消息」悬浮键（三种会话同一颗）。
//
// 议会/团队不再有第二套滚动实现：它们把消息转成
// `ConversationTranscriptItem`，由 `conversation_transcript.dart` 用本引擎的
// 居中锚定结构渲染（历史在上、本轮在下），因此「上翻不被抢、流式贴底、
// 展开不跳、回来还在原处」与普通聊天逐字一致。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../../l10n/l10n.dart';
import '../../theme/app_icons.dart';
import '../../theme/edge_fade.dart';
import '../../theme/theme.dart';
import '../../common/ui_trace.dart';
import '../../pets/pet_perch.dart' show PetAvoid;
import 'follow_scroll.dart';

/// 顶部可回收的滚动控制器：保留居中锚点，同时去掉视口上方那段「人为留白」。
///
/// 普通聊天原有实现（`_TopBoundedScrollController`）原样搬到这里，并允许
/// 不传边界回调——议会/团队没有「加载更早」的反向段，走默认行为即可。
class TopBoundedScrollController extends ScrollController {
  TopBoundedScrollController({this.leadingBoundary, this.prependCorrection});

  /// 反向段的真实起点（没有就返回 null，交给 Flutter 的估算）。
  final double? Function()? leadingBoundary;

  /// 历史插入后的偏移补偿（没有就返回 0）。
  final double Function()? prependCorrection;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _TopBoundedScrollPosition(
    leadingBoundary: leadingBoundary,
    prependCorrection: prependCorrection,
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
    oldPosition: oldPosition,
    debugLabel: debugLabel,
  );
}

class _TopBoundedScrollPosition extends ScrollPositionWithSingleContext {
  _TopBoundedScrollPosition({
    required this.leadingBoundary,
    required this.prependCorrection,
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  final double? Function()? leadingBoundary;
  final double Function()? prependCorrection;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    // 历史插入：按「同一行」补偿，不估算高度、不打断拖动/惯性。
    final correction = prependCorrection?.call() ?? 0;
    if (correction.abs() > precisionErrorTolerance) {
      correctBy(correction);
      return false;
    }
    if (minScrollExtent == 0) {
      final leading = leadingBoundary?.call();
      if (leading != null && leading.isFinite && leading > 0) {
        minScrollExtent = leading;
        maxScrollExtent = math.max(leading, maxScrollExtent);
      }
    }
    // 首次布局不做尺寸修正：短会话否则会先画一帧旧锚点。
    if (!hasContentDimensions || minScrollExtent == maxScrollExtent) {
      final initial = hasContentDimensions
          ? pixels.clamp(minScrollExtent, maxScrollExtent)
          : maxScrollExtent;
      if (initial != pixels) {
        correctPixels(initial);
        return false;
      }
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

/// 一次视口几何变化需要的信息。
///
/// 普通聊天的锚点是「视口高度 - 底部留白」的比例（输入栏越高锚点越靠上）；
/// 议会/团队用同一条公式，只是底部留白来自输入栏实测高度。两边都调
/// [ConversationScrollEngine.updateGeometry]，于是「输入栏变高、键盘弹起」
/// 时保持阅读位置的行为只有一份实现。
@immutable
class ConversationViewportGeometry {
  const ConversationViewportGeometry({
    required this.viewport,
    required this.anchorPixels,
    required this.bottomPad,
  });

  /// 视口（消息区）高度。
  final double viewport;

  /// 居中锚点在视口里的像素位置（= 视口高度 × anchor）。
  final double anchorPixels;

  /// 锚点以下的留白（输入栏 + 呼吸位）。
  final double bottomPad;

  @override
  bool operator ==(Object other) =>
      other is ConversationViewportGeometry &&
      other.viewport == viewport &&
      other.anchorPixels == anchorPixels &&
      other.bottomPad == bottomPad;

  @override
  int get hashCode => Object.hash(viewport, anchorPixels, bottomPad);
}

/// 三种模式共用的聊天视口几何（普通聊天 / 议会 / 团队同一套数字）。
///
/// 以前这些数各写一份：普通聊天 `bottomInset + 8`、协作时间线在反向段末尾
/// 塞一个 14dp 的 spacer、锚点固定 1.0。数值碰巧接近，但公式不同——改一处
/// 另一处不会跟着动，慢慢就漂开了。现在只在这里定义：
///
/// - 底部留白 = 呼吸 + 宠物抬头空间（消息区已经裁在输入栏上方，不再加
///   输入栏高度）；
/// - 锚点 = 视口高度减去底部留白后的比例，锚点像素就是「最后一条消息的
///   底边」；
/// - 「回到底部」键贴在锚点下方再 12dp；
/// - 顶部渐隐 = 顶栏高度 + 16dp。
abstract final class ConversationViewportMetrics {
  /// 消息区底与输入栏上沿之间的空隙。
  static const gap = 6.0;

  /// 列表末尾再留的一小段：最后一行不贴着渐隐边。
  static const tail = 8.0;

  /// 底部呼吸（空隙 + 尾巴）。
  static const breathing = gap + tail;

  /// 顶部渐隐从顶栏下沿再往下延伸的一段。
  static const topFadeExtra = 16.0;

  /// 「回到底部」键的触控直径（三种模式同一颗键）。
  static const jumpSize = 44.0;

  /// 底部留白：呼吸、回到底部键、宠物抬头空间三者取**最大值**。
  ///
  /// V5.0.3 · P0 · 6.2：至少要让出整颗回到底部键——它的底边、直径，再加
  /// 与正文之间的一段视觉间隔。以前只有 14dp，按钮顶边在 62dp 处，等于压在
  /// 最后约 48dp 的正文上；三种模式现在都从这一个公式取数。
  ///
  /// PET-CHAT-UX-1：这里不再是「基础 + 宠物空间」的相加。相加会让宠物即使
  /// 只露出一小截，也额外叠上 14dp 的呼吸位；而 [headroom] 是「消息底边到
  /// 角色 alpha 可见顶部」的真实距离（已含目标空隙），它本身就能覆盖呼吸位。
  /// 取最大值后：按键可见时与旧布局一致；按键隐藏时把 44dp 还给正文；
  /// 有宠物时不会多留一段。
  static double bottomPad({
    double breathingRoom = breathing,
    double headroom = 0,
  }) => bottomPadFor(
    base: breathingRoom,
    jumpBottom: jumpBottomFor(),
    headroom: headroom,
  );

  /// 给定基础呼吸、按钮离底距离，算出不会被按钮压住的最小底部留白。
  ///
  /// [jumpVisible] false（按钮确实隐藏）时不再为它预留 44dp；按钮可见时
  /// 仍按它真实的底距 + 直径 + 尾巴保护。议会/团队仍按常驻键传 true。
  static double bottomPadFor({
    required double base,
    required double jumpBottom,
    bool jumpVisible = true,
    double headroom = 0,
  }) {
    final jump = jumpVisible ? jumpBottom + jumpSize + tail : 0.0;
    return math.max(math.max(base, jump), headroom);
  }

  /// 锚点比例：锚点像素 = 视口高度 − 底部留白。
  static double anchorFor({
    required double viewport,
    required double bottomPad,
  }) =>
      viewport <= 0 ? 1.0 : ((viewport - bottomPad) / viewport).clamp(0.0, 1.0);

  /// 「回到底部」键离底的距离：输入栏上沿再上 12dp。
  static double jumpBottomFor({double gap = gap}) => gap + 12;

  /// 顶栏下沿对应的渐隐长度。
  static double topFadeFor(double topInset) => topInset + topFadeExtra;
}

/// 聊天滚动引擎。三种会话各持一份，行为完全相同。
///
/// 生命周期：在 `State.initState` 里 `ConversationScrollEngine(vsync: this)`，
/// 在 `dispose` 里 [dispose]。滚动控制器由引擎持有（也可以传入外部控制器，
/// 例如普通聊天的 [TopBoundedScrollController]）。
class ConversationScrollEngine {
  ConversationScrollEngine({
    required TickerProvider vsync,
    ScrollController? controller,
    this.followOnNewRows = true,
  }) : scroll = controller ?? ScrollController() {
    _ownsScroll = controller == null;
    _glide = vsync.createTicker(_onGlide);
  }

  /// 滚动控制器（时间线挂在它上面）。
  final ScrollController scroll;

  /// 新行到达、且用户贴底时是否跟随。
  final bool followOnNewRows;

  bool _ownsScroll = true;
  ScrollPosition? _lastPosition;

  /// 视口贴在底部（决定流式时是否跟随）。
  bool _pinned = true;

  /// 手指刚点过列表里的东西（展开思考、工具详情）：之后行自己长高不算新内容。
  bool _held = false;

  /// 按在列表上的手指数。
  int _fingers = 0;

  /// 通过 `jumpTo` 结束一次拖动时，剩下的手势不再移动内容；这时跟随要等。
  bool get _userHasList =>
      _fingers > 0 ||
      (scroll.hasClients && scroll.position.isScrollingNotifier.value);

  /// 向上翻（手指往下拖或惯性向上）：无论离底多近，都不算「在底部」。
  bool _goingUp = false;

  /// 跟随让位给用户，松手后恢复。
  bool _followWaiting = false;

  /// 下一次跟随强制接管（用户点了回到底部，或刚发出消息）。
  bool _followNow = false;

  /// 流体档：跟随用滑动追上，而不是瞬间贴住。
  bool _fluid = false;
  bool _gliding = false;
  bool _snapNext = false;
  late final Ticker _glide;
  Duration _glideLast = Duration.zero;

  static const _glideSeconds = 0.07;
  static const _glideReach = 240.0;

  /// 边缘渐隐的底部尾巴（普通聊天用）。
  static const fadeTail = 32.0;

  bool _followScheduled = false;

  /// 正在执行「跟随」自己的 jumpTo：这期间产生的滚动通知不代表用户意愿。
  bool _syncing = false;
  Timer? _offsetTimer;

  ConversationViewportGeometry? _geometry;

  /// 可选的存活判定：会话切换后旧引擎的帧回调不该再动新列表。
  bool Function()? alive;

  /// 贴底状态变化（页面据此做别的判断，例如导航）。
  ValueChanged<bool>? onPinnedChanged;

  /// 滚动位置变化（节流 300ms 一次），页面按会话存起来。
  ValueChanged<double>? onOffsetChanged;

  /// 回到底部键是否显示。
  final jumpVisible = ValueNotifier<bool>(false);

  /// 有新消息的角标。
  final hasNew = ValueNotifier<bool>(false);

  /// 居中锚点（供普通聊天的 inline editor reveal 使用）。
  GlobalKey? centerKey;

  /// 顶部安全区（reveal 用）。
  double topInset = 0;

  bool _disposed = false;

  /// 视口是否贴在底部（写入会同步内部计时/提示状态，所以不是裸字段）。
  bool get pinned => _pinned;

  // setter 有副作用（同步跟随计时与提示），不能退化成裸字段。
  // ignore: unnecessary_getters_setters
  set pinned(bool value) => _setPinned(value);

  /// 点开过内容后的「按住」状态：行自己长高不算新内容。
  bool get held => _held;
  set held(bool value) => _held = value;

  /// 下一帧直接贴住（分界刚确定、新会话首次布局）。
  void snapNextFrame() => _snapNext = true;

  /// 手指数量（测试/调试用）。
  int get fingers => _fingers;

  /// 是否正在流体滑行。
  bool get gliding => _gliding;

  /// 当前几何（测试用）。
  ConversationViewportGeometry? get geometry => _geometry;

  bool get _glidable => _fluid && !_snapNext;

  late final ScrollPhysics physics = FollowScrollPhysics(
    () => _pinned && !_held && _fingers == 0,
    glides: () => _glidable,
  );

  void _setPinned(bool value) {
    if (value == _pinned) return;
    _pinned = value;
    onPinnedChanged?.call(value);
  }

  /// 主题给的动效档位（流体滑行只在开启时使用）。
  void setFluid(bool fluid) {
    if (_fluid == fluid) return;
    _fluid = fluid;
    if (!fluid) _stopGlide();
  }

  void _startGlide() {
    _gliding = true;
    if (_glide.isActive) return;
    _glideLast = Duration.zero;
    _glide.start();
  }

  void _stopGlide() {
    _gliding = false;
    if (_glide.isActive) _glide.stop();
  }

  /// 回到最上面（点状态栏）。
  ///
  /// 上面的行是进入视野才测量的，所以顶部可能比一开始估计的更近或更远：
  /// 到了就停，没到就再走一段；手指一碰就交给用户。
  Future<void> goToTop({
    Duration duration = const Duration(milliseconds: 600),
  }) async {
    if (!scroll.hasClients) return;
    _stopGlide();
    _setPinned(false);
    final position = scroll.position;
    void stopAtTop() {
      if (position.pixels < position.minScrollExtent)
        position.jumpTo(position.minScrollExtent);
    }

    scroll.addListener(stopAtTop);
    for (
      var tries = 0;
      tries < 3 &&
          (alive?.call() ?? true) &&
          _fingers == 0 &&
          position.pixels > position.minScrollExtent + 1;
      tries++
    ) {
      if (duration == Duration.zero) {
        position.jumpTo(position.minScrollExtent);
      } else {
        await position.animateTo(
          position.minScrollExtent,
          duration: duration,
          curve: AppMotion.glide,
        );
      }
    }
    if (alive?.call() ?? true) scroll.removeListener(stopAtTop);
  }

  void _onGlide(Duration elapsed) {
    if (_disposed || !scroll.hasClients || !_pinned || _held)
      return _stopGlide();
    if (_userHasList) {
      _followWaiting = true;
      return _stopGlide();
    }
    final seconds =
        (elapsed - _glideLast).inMicroseconds / Duration.microsecondsPerSecond;
    _glideLast = elapsed;
    final p = scroll.position;
    final gap = p.maxScrollExtent - p.pixels;
    if (gap <= 0.5 || gap > _glideReach) {
      if (gap != 0) p.jumpTo(p.maxScrollExtent);
      return _stopGlide();
    }
    p.jumpTo(p.pixels + gap * (1 - math.exp(-seconds / _glideSeconds)));
  }

  /// 立刻落到末尾（调用方保证此刻可以改位置：帧尾或滚动回调里）。
  void _jumpToBottomNow() {
    if (_disposed || !scroll.hasClients) return;
    final p = scroll.position;
    if (p.pixels == p.maxScrollExtent) return;
    _syncing = true;
    try {
      p.jumpTo(p.maxScrollExtent);
    } finally {
      _syncing = false;
    }
    // 这一跳是我们自己发起的：贴底状态不变，否则一次追底就把自己判成
    // 「离开底部」，之后再长高就不追了。
    _setPinned(true);
  }

  bool _atBottom([double slop = 24]) {
    if (!scroll.hasClients) return true;
    final p = scroll.position;
    return p.maxScrollExtent - p.pixels <= slop;
  }

  /// 下一帧贴到底；max 在新内容布局后可能再变，最多追几帧。
  void follow() {
    if (!_pinned) return;
    // 帧尾：布局已经定了，再排一帧只会让「贴底」晚一帧（居中列表上表现为
    // 最后一条被输入栏盖住半行）。这里直接落位。
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.postFrameCallbacks) {
      _jumpToBottomNow();
      return;
    }
    if (_followScheduled) return;
    _followScheduled = true;
    var attempts = 0;
    void step(Duration _) {
      if (_disposed ||
          !scroll.hasClients ||
          !_pinned ||
          !(alive?.call() ?? true)) {
        _followScheduled = false;
        return;
      }
      final p = scroll.position;
      if (_followNow) {
        _followNow = false;
        // 结束正在进行的惯性或拖动。
        p.jumpTo(p.pixels);
      } else if (_userHasList) {
        _followScheduled = false;
        _followWaiting = true;
        return;
      }
      if (uiTraceEnabled && p.pixels != p.maxScrollExtent) {
        uiTrace('scroll-engine', 'follow', {
          'from': p.pixels,
          'to': p.maxScrollExtent,
          'held': _held,
          'attempt': attempts,
        });
      }
      final gap = p.maxScrollExtent - p.pixels;
      if (_glidable && gap > 0 && gap <= _glideReach) {
        _followScheduled = false;
        _startGlide();
        return;
      }
      _snapNext = false;
      _jumpToBottomNow();
      attempts++;
      if (attempts < 4 && scroll.position.pixels < p.maxScrollExtent - 0.5) {
        WidgetsBinding.instance.addPostFrameCallback(step);
      } else {
        _followScheduled = false;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback(step);
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _resumeFollow() {
    if (!_followWaiting || _userHasList) return;
    _followWaiting = false;
    if (!_pinned) return;
    _held = false;
    follow();
  }

  /// 手指按下：列表停在原处，流体滑行立即让位。
  void onPointerDown() {
    _fingers++;
    if (_gliding) {
      _stopGlide();
      _followWaiting = true;
    }
    _held = true;
  }

  /// 手指抬起 / 取消。
  void onPointerUp() {
    if (_fingers > 0) _fingers--;
    _resumeFollow();
  }

  /// 用户明确要求回到底部（点了按钮、按了「回到底部」）。
  ///
  /// [animate]：平滑滚到底（议会/团队与聊天共用同一颗按钮，默认平滑；
  /// 减少动画时直接跳）。
  void jumpToBottom({bool animate = true}) {
    _setPinned(true);
    _goingUp = false;
    _followNow = true;
    _snapNext = true;
    _stopGlide();
    hasNew.value = false;
    jumpVisible.value = false;
    final reduced = _reducedMotion;
    if (!animate || reduced || !scroll.hasClients) {
      follow();
      return;
    }
    final target = scroll.position.maxScrollExtent;
    if (_atBottom(1)) {
      follow();
      return;
    }
    final duration = _motionDuration.inMilliseconds > 0
        ? _motionDuration
        : const Duration(milliseconds: 220);
    unawaited(
      scroll
          .animateTo(target, duration: duration, curve: AppMotion.glide)
          .then<void>((_) {}, onError: (Object _) {})
          .whenComplete(() {
            if (_disposed) return;
            _snapNext = false;
            // 动画期间内容可能又在变（收起中的过程行）：落点会差几十像素，
            // 一旦超过贴底阈值就不再算「在底部」。这里直接落位并重新跟随，
            // 不让「回到最新」停在差一点的地方。
            _setPinned(true);
            _followNow = true;
            _followScheduled = false;
            follow();
          }),
    );
  }

  /// 用户刚发出消息：无论之前翻到哪，都回到底部并恢复跟随。
  void noteSend() {
    _setPinned(true);
    _goingUp = false;
    _followNow = true;
    _snapNext = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) hasNew.value = false;
    });
    follow();
  }

  /// 新内容到达（行数变了）。贴底才跟。
  void onRowsChanged(int oldLength, int newLength) {
    if (!followOnNewRows) return;
    if (oldLength == newLength) return;
    if (_pinned) {
      follow();
    } else if (newLength > oldLength) {
      hasNew.value = true;
    }
  }

  /// 内容尺寸变化（同一条消息变长、展开详情、输入栏变高、键盘弹起）。
  bool handleMetrics(ScrollMetricsNotification n) {
    if (n.depth != 0) return false;
    _consume(n.metrics, _applyMetrics);
    return false;
  }

  void _applyMetrics(ScrollMetrics metrics) {
    // 正文在两帧之间长高：贴底就追。
    //
    // 流体档（普通聊天）近的交给滑行、远的直接跳；非流体档（议会/团队）
    // 不滑行，直接贴住。以前只在流体档跟随，协作时间线于是停在「差一条」
    // 的位置，最后一条被输入栏盖住。
    if (_pinned &&
        !_held &&
        scroll.hasClients &&
        !_userHasList &&
        !_atBottom(0.5)) {
      if (_glidable && _atBottom(_glideReach)) {
        _startGlide();
      } else {
        follow();
      }
    } else if (_pinned &&
        !_held &&
        scroll.hasClients &&
        _userHasList &&
        !_atBottom(_glideReach)) {
      _followWaiting = true;
    }
    // 点开的内容长出了视口：不再算贴底，之后的新内容不把它顶走。
    if (_held && _pinned && !_atBottom()) {
      _setPinned(false);
      if (!jumpVisible.value && !_atBottom(160)) jumpVisible.value = true;
    }
  }

  /// 滚动通知：引擎的全部手势/贴底治理。
  bool handleScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    _consume(n.metrics, (metrics) => _applyScroll(n, metrics));
    return false;
  }

  void _applyScroll(ScrollNotification n, ScrollMetrics metrics) {
    if (_syncing) {
      _saveOffset();
      return;
    }
    if (n is UserScrollNotification) _held = false;
    if (n is UserScrollNotification && n.direction == ScrollDirection.forward) {
      // 手指往下拖 = 往回看：立刻停止跟随，别和用户抢。
      _setPinned(false);
      _goingUp = true;
    } else if (n is UserScrollNotification &&
        n.direction == ScrollDirection.reverse) {
      _goingUp = false;
    } else if (_gliding) {
      // 自己的滑行：仍算跟随，暂时落后不算离开。
    } else if (n is ScrollEndNotification) {
      _goingUp = false;
      if (!_followWaiting || !_pinned) _setPinned(_atBottom());
      scheduleMicrotask(() {
        if (!_disposed) _resumeFollow();
      });
    } else if (n is ScrollUpdateNotification && !_goingUp && !_followWaiting) {
      _setPinned(_atBottom());
    }
    // 离开底部一段才显示；显示后保持到重新贴底，避免阈值处反复闪。
    final far = !_atBottom(jumpVisible.value ? 24 : 160);
    if (jumpVisible.value != far) jumpVisible.value = far;
    if (!far) hasNew.value = false;
    _saveOffset();
  }

  void _saveOffset() {
    if (onOffsetChanged == null) return;
    _offsetTimer ??= Timer(const Duration(milliseconds: 300), () {
      _offsetTimer = null;
      if (_disposed || !scroll.hasClients) return;
      onOffsetChanged!(scroll.position.pixels);
    });
  }

  /// 视口 / 输入栏几何变化。返回是否发生了几何变化（供调用方决定要不要跟随）。
  ///
  /// 行为与普通聊天一致：
  /// - 贴底：跟着新的末尾走；
  /// - 不贴底：把锚点变化折算成偏移修正，正在阅读的内容不动。
  bool updateGeometry(ConversationViewportGeometry next) {
    final previous = _geometry;
    _geometry = next;
    if (previous == null) return false;
    final changed =
        previous.viewport != next.viewport ||
        previous.bottomPad != next.bottomPad;
    if (!changed) return false;
    if (_pinned) {
      follow();
    } else if (scroll.hasClients) {
      // 不打断拖动/惯性：用 correctBy 而不是 jumpTo。
      final shift = next.anchorPixels - previous.anchorPixels;
      if (shift != 0) scroll.position.correctBy(shift);
    }
    return true;
  }

  /// 恢复这条会话上次看到的位置；没有记录就贴底（看到最新一轮）。
  void restore(double? offset) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || !scroll.hasClients) return;
      if (offset case final double value) {
        // 0 是合法位置（居中列表里它可能就是锚点附近）：只有 null 才算
        // 「这条会话没存过位置」，才回到最新。
        final p = scroll.position;
        scroll.jumpTo(value.clamp(p.minScrollExtent, p.maxScrollExtent));
        _setPinned(_atBottom());
      } else {
        _setPinned(true);
        follow();
      }
    });
  }

  /// 冷启动时就贴在末尾：首帧不先画锚点再跳。
  void jumpToEndNow() {
    if (!scroll.hasClients) return;
    final p = scroll.position;
    if (p.pixels != p.maxScrollExtent) p.jumpTo(p.maxScrollExtent);
  }

  /// 把滚动通知/metrics 的消费推迟到布局之后（帧内改 notifier 会标脏别的元素）。
  void _consume(ScrollMetrics metrics, void Function(ScrollMetrics) consume) {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      final position = scroll.hasClients ? scroll.position : null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || !scroll.hasClients) return;
        if (identical(scroll.position, position) && (alive?.call() ?? true))
          consume(scroll.position);
      });
    } else {
      consume(metrics);
    }
  }

  /// 普通聊天：把浮动编辑器的「滚到可见」按真实矩形处理（居中视口少了 anchor）。
  ///
  /// 返回 true 表示已经处理（调用方不再走 Flutter 默认行为）。
  bool revealRect(
    RenderObject target,
    Rect? rect,
    Duration duration,
    Curve curve,
  ) {
    if (!scroll.hasClients) return false;
    final viewport = centerKey?.currentContext?.findRenderObject()?.parent;
    if (viewport is! RenderViewport || !viewport.hasSize) return false;
    if (_fingers > 0 ||
        scroll.position.userScrollDirection != ScrollDirection.idle)
      return true;
    final revealed = MatrixUtils.transformRect(
      target.getTransformTo(viewport),
      rect ?? target.paintBounds,
    );
    final leading = revealed.top - topInset;
    final trailing = revealed.bottom - (_geometry?.anchorPixels ?? 0);
    if (leading < 0 && trailing > 0) return true;
    final shift = trailing > 0 ? trailing : math.min(0.0, leading);
    if (shift.abs() > precisionErrorTolerance) {
      unawaited(
        scroll.position.moveTo(
          scroll.position.pixels + shift,
          duration: duration,
          curve: curve,
        ),
      );
    }
    return true;
  }

  bool get _reducedMotion => _reduce;
  bool _reduce = false;

  /// 由视口在 build 时喂进来：当前是否「减少动态效果」。
  void setReducedMotion(bool value) => _reduce = value;

  Duration get _motionDuration => _duration ?? Duration.zero;
  Duration? _duration;

  /// 由视口在 build 时喂进来：标准动效时长（减少动画时为 0）。
  void setMotionDuration(Duration value) => _duration = value;

  void dispose() {
    _disposed = true;
    _offsetTimer?.cancel();
    _offsetTimer = null;
    _glide.dispose();
    jumpVisible.dispose();
    hasNew.dispose();
    if (_ownsScroll) scroll.dispose();
  }

  /// 当前是否还挂着同一个 position（调试/测试用）。
  ScrollPosition? get position =>
      scroll.hasClients ? scroll.position : _lastPosition;

  /// 记录最后已知 position，供 dispose 后诊断。
  void notePosition() {
    if (scroll.hasClients) _lastPosition = scroll.position;
  }
}

/// 三种会话共用的滚动视图：`CustomScrollView` + `EdgeFade` + 手指跟踪 +
/// 「回到底部」键。调用方只提供 slivers 与锚点。
class ConversationViewport extends StatelessWidget {
  const ConversationViewport({
    super.key,
    required this.engine,
    required this.slivers,
    this.center,
    this.anchor = 1,
    this.topFade = 14,
    this.topHold = 0,
    this.bottom,
    this.bottomTail = 0,
    this.overscrollDisabled = false,
    this.keyboardDismissBehavior = ScrollViewKeyboardDismissBehavior.manual,
    this.footer,
    this.jumpBottom = 12,
    this.jumpRight = 12,
    this.waiting = 0,
    this.avoidPet = false,
    this.onJump,
    this.onScroll,
    this.showJump = false,
  });

  final ConversationScrollEngine engine;
  final List<Widget> slivers;
  final Key? center;
  final double anchor;

  /// 顶部渐隐长度与完全不显示的一段。
  final double topFade;
  final double topHold;

  /// 底部渐隐（普通聊天传 0；需要「铺到输入栏下面」时传输入栏高度）。
  final ValueListenable<double>? bottom;
  final double bottomTail;

  final bool overscrollDisabled;
  final ScrollViewKeyboardDismissBehavior keyboardDismissBehavior;

  /// 滚动视图下方（同一 Stack）的内容，例如普通聊天的浮层。
  final Widget? footer;

  final double jumpBottom;
  final double jumpRight;

  /// 有多少个审批/提问在等（>0 时按钮变成「N 个等待」胶囊）。
  final int waiting;

  /// 宠物站在输入栏上沿：显示按钮时让它让开（普通聊天用）。
  final bool avoidPet;

  /// 自定义回到底部动作；null 用引擎默认。
  final VoidCallback? onJump;

  /// 是否显示「回到底部」悬浮键。
  ///
  /// 默认不显示：普通聊天把它放在 [footer] 这一层（原布局），协作模式没有
  /// 这颗键。显示时才读主题色，也不让隐藏的键无谓地参与构建。
  final bool showJump;

  /// 宿主自己的滚动副作用（顶栏渐隐、加载更早）。
  ///
  /// 在引擎治理**之前**调用：页面读的是原始通知，不看引擎改写后的状态。
  final bool Function(ScrollNotification notification)? onScroll;

  @override
  Widget build(BuildContext context) {
    engine.setFluid(AppMotion.fluid(context));
    engine.setReducedMotion(AppMotion.reduced(context));
    engine.setMotionDuration(AppMotion.of(context, AppMotion.standard));
    engine.topInset = topHold;
    return Stack(
      children: [
        // 撑满：Stack 默认 loose，CustomScrollView 会 shrink-wrap 到内容高度，
        // 空会话因此拿到 0 高度、一条子项都不构建（maxScrollExtent 永远 0）。
        Positioned.fill(
          child: Listener(
            onPointerDown: (_) => engine.onPointerDown(),
            onPointerUp: (_) => engine.onPointerUp(),
            onPointerCancel: (_) => engine.onPointerUp(),
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: engine.handleMetrics,
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  onScroll?.call(notification);
                  return engine.handleScroll(notification);
                },
                child: EdgeFade(
                  top: topFade,
                  topHold: topHold,
                  bottom: bottom ?? const AlwaysStoppedAnimation<double>(0),
                  bottomTail: bottomTail,
                  child: CustomScrollView(
                    controller: engine.scroll,
                    physics: engine.physics,
                    center: center,
                    anchor: anchor,
                    scrollBehavior: overscrollDisabled
                        ? ScrollConfiguration.of(context)
                              .copyWith(overscroll: false)
                        : null,
                    keyboardDismissBehavior: keyboardDismissBehavior,
                    slivers: slivers,
                  ),
                ),
              ),
            ),
          ),
        ),
        ?footer,
        if (showJump)
          Positioned(
            right: jumpRight,
            bottom: jumpBottom,
            child: avoidPet
                ? ValueListenableBuilder<bool>(
                    valueListenable: engine.jumpVisible,
                    builder: (context, visible, child) =>
                        PetAvoid(active: visible, child: child!),
                    child: button,
                  )
                : button,
          ),
      ],
    );
  }

  Widget get button => ConversationJumpButton(
    visible: engine.jumpVisible,
    hasNew: engine.hasNew,
    waiting: waiting,
    onTap: onJump ?? engine.jumpToBottom,
  );
}

/// 「回到底部」悬浮键：与普通聊天原来那颗完全一致（三种会话共用）。
class ConversationJumpButton extends StatelessWidget {
  const ConversationJumpButton({
    super.key,
    required this.visible,
    required this.hasNew,
    required this.waiting,
    required this.onTap,
  });

  final ValueListenable<bool> visible;
  final ValueListenable<bool> hasNew;
  final int waiting;
  final VoidCallback onTap;

  static const _size = 44.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final quick = AppMotion.of(context, AppMotion.quick);
    final fluid = AppMotion.fluid(context);

    final pill = GlassSurface(
      key: const ValueKey('waiting'),
      tier: GlassTier.chrome,
      blur: false,
      stadium: true,
      onTap: onTap,
      child: SizedBox(
        height: _size,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.approval, size: 18, color: dsh.warning),
              const SizedBox(width: 8),
              Text(
                l10n.chatWaitingCount(waiting),
                style: AppType.tabular(theme.textTheme.labelLarge!),
              ),
              const SizedBox(width: 4),
              Icon(
                AppIcons.scrollToBottom,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );

    final circle = SizedBox.square(
      key: const ValueKey('jump'),
      dimension: _size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: GlassSurface(
              tier: GlassTier.chrome,
              blur: false,
              circle: true,
              onTap: onTap,
              child: Center(
                child: Icon(
                  AppIcons.scrollToBottom,
                  size: 22,
                  color: colors.onSurface,
                ),
              ),
            ),
          ),
          Positioned(
            top: 2,
            right: 2,
            child: ValueListenableBuilder<bool>(
              valueListenable: hasNew,
              builder: (context, fresh, _) => AnimatedScale(
                scale: fresh ? 1 : 0,
                duration: fluid && fresh ? AppMotion.popCurve.duration : quick,
                curve: fluid && fresh ? AppMotion.popCurve : AppMotion.std,
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: colors.primary,
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.surface, width: 1.5),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    return ValueListenableBuilder<bool>(
      valueListenable: visible,
      builder: (context, show, _) => IgnorePointer(
        ignoring: !show,
        child: AnimatedScale(
          scale: show ? 1 : (fluid ? 0.6 : 0.8),
          duration: fluid && show ? AppMotion.popCurve.duration : quick,
          curve: fluid && show ? AppMotion.popCurve : AppMotion.enter,
          child: AnimatedOpacity(
            opacity: show ? 1 : 0,
            duration: quick,
            child: Semantics(
              button: true,
              label: waiting > 0
                  ? l10n.chatWaitingBackToBottom(waiting)
                  : l10n.chatBackToBottom,
              excludeSemantics: true,
              onTap: onTap,
              child: AnimatedSwitcher(
                duration: quick,
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.centerRight,
                  children: [...previous, ?current],
                ),
                child: waiting > 0 ? pill : circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
