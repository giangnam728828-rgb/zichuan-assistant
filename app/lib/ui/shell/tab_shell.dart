// 川水 · 窄屏四标签外壳。
//
// - IndexedStack 懒加载：首次进入才构建，之后保活（切标签不丢状态）。
// - 隐藏标签用 TickerMode 暂停动画；TideGlow 只由最外层 AppBackdrop 画，这里不再放。
// - 四个页面用固定 GlobalKey：宽窄屏切换时搬家而不是重建；同一时刻只有一套布局。
// - 外壳统一做 200ms 淡入 + 8dp 方向位移；减少动画时直接切换。
// - 键盘弹起导航收起，收起后延迟 120ms 再显示，和列表留白用同一条曲线。
// - 滚动收起由 [NavigationCollapseController] 判定：只认手指拖动，程序滚动
//   （流式跟随、animateTo、恢复位置）一律不参与；双阈值迟滞防抖动。
// - 四个根标签的纵向滚动都能收起导航（V5.0.4 · P0 · 3）：监听下沉到每个页面，
//   只让**当前**标签的通知进来，隐藏页的后台重排不会误触。
// - 前后台切换单独处理（V5.0.4 · P0 · 7）：后台期间的键盘 inset 抖动不参与
//   判定，回前台只对账最终位置，不重播收起/展开动画。

import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chat/shared/conversation_transition.dart';
import '../features/all_features_page.dart';
import '../settings/settings_screen.dart';
import '../theme/theme.dart';
import '../../state/conversation_mode_state.dart' show conversationModeProvider;
import '../../state/drawer_view_state.dart' show drawerSelectionProvider;
import '../sessions/sessions_page.dart';
import '../tasks/task_center_page.dart';
import 'bottom_nav.dart';
import 'nav_collapse.dart';
import 'root_tab.dart';
import 'shell_insets.dart';

class TabShell extends ConsumerStatefulWidget {
  const TabShell({super.key, required this.chat, required this.onReselect, this.pageKeys});

  /// 共享的 ChatScreen（含它的 GlobalKey），从外层传进来以便宽窄屏搬家。
  final Widget chat;

  /// 四个页面的固定 key，由外层持有，跨布局复用。
  final Map<RootTab, GlobalKey>? pageKeys;

  final void Function(RootTab tab) onReselect;

  @override
  ConsumerState<TabShell> createState() => _TabShellState();
}

class _TabShellState extends ConsumerState<TabShell> with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _reveal = AnimationController(vsync: this, duration: AppMotion.standard, value: 1);

  /// 标签切换的淡入：时长与曲线跟聊天模式切换同一套规格
  /// （[ConversationTransition]）。减少动画时由 build 直接呈现，不跑这条。
  late final AnimationController _switch = AnimationController(
    vsync: this,
    // 字段初始化时还读不到 MediaQuery：先用标准档，didChangeDependencies
    // 里按当前动效档位校准（减少动画 → 0）。
    duration: AppMotion.standard,
  );

  /// 已构建过的标签（懒加载）。
  final Set<RootTab> _built = {RootTab.chat};

  /// 首次进入才构建。
  final Map<RootTab, GlobalKey> _keys = {
    for (final tab in RootTab.values) tab: GlobalKey(debugLabel: 'tab:${tab.name}'),
  };

  Timer? _warm;
  RootTab _last = RootTab.chat;

  /// 上一次停留的标签：只用来决定这一帧要不要方向位移（对话页不位移）。
  RootTab? _fromTab;
  double _direction = 1;

  /// 收缩判定（v4.4 · S1）：只认手指拖动，双阈值迟滞，接近底部强制展开。
  ///
  /// 动画仍然只有一条 [_reveal]：导航位移、页面抬升、列表留白共用它，
  /// 不会出现两个控制器抢同一段底部几何。
  late final _nav = NavigationCollapseController(onChange: _onNavChanged);

  /// APP 是否在前台（V5.0.4 · P0 · 7）。
  ///
  /// 切出去时系统会改窗口 inset / 键盘状态；这些抖动不能当成「用户收起
  /// 键盘」，否则回前台时导航会先弹回来再收回去，页面跟着上下跳。
  bool _awake = true;

  /// 回前台后的对账定时器与「还有一次对账没做」。
  Timer? _resumeSync;
  bool _resumePending = false;

  /// 对账期间为 true：只落最终位置，不播收起/展开动画。
  bool _quiet = false;

  bool get _reduce => MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  bool get _compact => MediaQuery.sizeOf(context).height < ShellMetrics.compactHeight;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _switch.value = 1;
    // 首帧后空闲预热其余三页：保留懒加载的启动速度，第一次切换也不白屏。
    _warm = Timer(const Duration(seconds: 1), () {
      if (mounted) {
        setState(() => _built.addAll(RootTab.values));
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 后台/刚回前台时 MediaQuery 会先抖一两次（键盘 inset 0 ↔ 真实值）：
    // 这段窗口里不参与判定，等对账时一次性落位（V5.0.4 · P0 · 7.4）。
    if (_awake) _syncKeyboard(MediaQuery.viewInsetsOf(context).bottom > 0);
    // 系统「移除动画」/ 用户关动画是异步翻的：时长跟着调，切换才不会拖一条
    // 半透明的尾巴。
    final duration = ConversationTransition.tabDuration(context);
    if (_switch.duration != duration) _switch.duration = duration;
  }

  @override
  void didUpdateWidget(TabShell old) {
    super.didUpdateWidget(old);
    if (_awake) _syncKeyboard(MediaQuery.of(context).viewInsets.bottom > 0);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final awake = state == AppLifecycleState.resumed;
    if (awake == _awake) return;
    _awake = awake;
    if (!awake) {
      // 进后台：冻结判定（不展开、不收起），记下当前几何供回前台对账。
      _resumeSync?.cancel();
      _resumeSync = null;
      _resumePending = true;
      _nav.suspend();
      _traceLifecycle('pause');
      return;
    }
    // 回前台：先等系统的 insets 稳定（键盘可能还在恢复），再一次性对账。
    _traceLifecycle('resume-pending');
    _resumeSync?.cancel();
    _resumeSync = Timer(const Duration(milliseconds: 180), () {
      if (!mounted || !_awake || !_resumePending) return;
      _resumePending = false;
      _reconcileAfterResume();
    });
  }

  /// 回前台的一次性对账：键盘状态只认最终值，导航直接落到该在的位置。
  ///
  /// - 键盘没变：保留进入后台前的进度，不重播动画；
  /// - 键盘变了：只同步最终位置（0 或 1），不让页面在恢复瞬间被一段
  ///   240ms 的展开动画推一次（V5.0.4 · P0 · 7.4）。
  void _reconcileAfterResume() {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    _quiet = true;
    try {
      _nav.syncForResume(keyboard);
      _reveal.value = _nav.collapsed ? 0 : 1;
    } finally {
      _quiet = false;
    }
    _traceLifecycle('resume');
  }

  /// 前后台诊断：只打几何与状态，不含任何消息正文（V5.0.4 · P0 · 7.2）。
  void _traceLifecycle(String phase) {
    if (!kDebugMode || !mounted) return;
    final media = MediaQuery.maybeOf(context);
    debugPrint(
      '[resume] $phase'
      ' tab=${ref.read(rootTabProvider).name}'
      ' mode=${ref.read(conversationModeProvider).mode.name}'
      ' size=${media?.size.width.toStringAsFixed(1)}x${media?.size.height.toStringAsFixed(1)}'
      ' viewInsets=${media?.viewInsets.bottom.toStringAsFixed(1)}'
      ' padding=${media?.padding.bottom.toStringAsFixed(1)}'
      ' reveal=${_reveal.value.toStringAsFixed(3)}'
      ' collapsed=${_nav.collapsed} keyboard=${_nav.keyboardUp}',
    );
  }

  /// 目标状态变了才动动画：收起立刻、展开已在控制器里等过 120ms。
  ///
  /// V5.0：键盘弹起时**直接落位**，不再播 240ms 的收起动画。键盘本身有一段
  /// 系统动画（Scaffold 按 viewInsets 缩内容），两层同时改同一段底部空间时，
  /// 输入框会先被抬起再被放下——看起来就是「输入框跳一下」。现在只有键盘
  /// 一层在动；导航在键盘动画开始前就已经让开。
  void _onNavChanged(bool collapsed) {
    if (!mounted) return;
    if (_quiet) {
      // 对账期间：不播动画，直接给最终位置。
      _reveal.value = collapsed ? 0 : 1;
      return;
    }
    if (collapsed) {
      if (_nav.keyboardUp) {
        _reveal.value = 0;
      } else {
        _reveal.reverse();
      }
    } else {
      _reveal.forward();
    }
  }

  /// 给每个根页单独挂的滚动入口。
  ///
  /// V5.0.4 · P0 · 3：以前外壳用一个全局监听 + 标签白名单，只让对话 / 历史
  /// 参与，任务 / 工具 / 设置的通知被主动丢掉了。现在监听下沉到每个页面：
  /// 只要它**此刻是这个标签**，纵向拖动就进同一个判定器；隐藏页（IndexedStack
  /// 里保活）的后台重排、程序滚动仍然进不来。
  Widget _withNavScroll(RootTab page, RootTab current, Widget child) {
    return NotificationListener<ScrollNotification>(
      onNotification: (n) => page == current ? _nav.handle(n) : false,
      child: child,
    );
  }

  void _syncKeyboard(bool up) => _nav.setKeyboard(up);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _resumeSync?.cancel();
    _warm?.cancel();
    _nav.dispose();
    _reveal.dispose();
    _switch.dispose();
    super.dispose();
  }

  void _onTabChanged(RootTab tab, {required bool reduce}) {
    // build 里直接改集合：这一帧本来就会重建，不需要 setState。
    _built.add(tab);
    if (tab == _last) return;
    // 真的换了标签才归零：手势残量与收起状态都重来，免得拿上一个标签的
    // 位置判方向（任务书 2.6「新对话 / 换会话时导航正常显示」）。
    // 不能放在上面的 return 之前——每次 build（角标刷新等）都 reset 会把
    // 一次手势的累计位移清掉，滚动就再也判不出来了。
    _nav.reset();
    // 真正离开历史标签：那里的多选跟着结束（预热不算，因为预热不改变 _last）。
    if (_last == RootTab.history) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(drawerSelectionProvider.notifier).end();
      });
    }
    _direction = tab.index >= _last.index ? 1 : -1;
    _fromTab = _last;
    _last = tab;
    // 换标签时导航直接回到展开位：不让「导航展开」和「页面淡入」同时推
    // 同一段底部空间（输入框会跟着上下走两次）。
    _reveal.value = 1;
    if (reduce) {
      _switch.value = 1;
    } else {
      // 在下一帧启动，避免在 build 中改 AnimationController。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _switch.value = 0;
        _switch.forward();
      });
    }
  }

  Widget _page(RootTab tab) {
    final keys = widget.pageKeys ?? _keys;
    return switch (tab) {
      RootTab.chat => KeyedSubtree(key: keys[RootTab.chat], child: widget.chat),
      RootTab.tasks => KeyedSubtree(key: keys[RootTab.tasks], child: const TaskCenterPage()),
      // 抽屉里的历史仍走这个隐藏标签；底部导航不再出现它。
      RootTab.history => KeyedSubtree(key: keys[RootTab.history], child: const SessionsPage()),
      RootTab.tools => KeyedSubtree(key: keys[RootTab.tools], child: const AllFeaturesPage()),
      RootTab.settings => KeyedSubtree(key: keys[RootTab.settings], child: const SettingsScreen()),
    };
  }

  @override
  Widget build(BuildContext context) {
    final tab = ref.watch(rootTabProvider);
    final reduce = _reduce;
    final compact = _compact;
    _onTabChanged(tab, reduce: reduce);

    final direction = _direction;
    final safeBottom = MediaQuery.paddingOf(context).bottom;

    return ShellInsets(
      progress: _reveal,
      hasComposer: tab == RootTab.chat,
      compact: compact,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 四页统一动画：200ms 淡入 + 8dp 方向位移；隐藏标签暂停 ticker。
          // AnimatedBuilder 必须监听：只读一次 _switch.value 会在切换后永久停在该值。
          // 内容整块抬到导航上方（padding 跟随 _reveal 连续变），输入栏才不会被盖住。
          AnimatedBuilder(
            animation: Listenable.merge([_switch, _reveal]),
            builder: (context, child) {
              final fade = reduce ? 1.0 : _switch.value.clamp(0.0, 1.0);
              // 与 ShellInsets 同一个公式：抬页面和列表留白不会各算一份漂开。
              final lift = ShellMetrics.extentAt(_reveal.value, safeBottom: safeBottom);
              // 对话页有常驻输入栏：换标签时只淡入，不做方向位移——输入框
              // 横着挪 8dp 再回来，是最容易被看成「抖一下」的一段。
              final shift = tab == RootTab.chat || _fromTab == RootTab.chat ? 0.0 : ConversationTransition.shift;
              return Padding(
                padding: EdgeInsets.only(bottom: lift),
                child: Opacity(
                  opacity: fade,
                  child: Transform.translate(
                    offset: Offset(reduce ? 0 : (1 - fade) * shift * direction, 0),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // 淡入时 Opacity 会开一个离屏层:层里没有背景,输入栏的玻璃
                        // 模糊就采到透明,两侧透出一块灰。垫一层与外壳同源的背景,
                        // 玻璃才采得到真背景;淡入结束(不再有离屏层)立刻撤掉,光斑照旧。
                        if (fade < 1) const BackdropFill() else const SizedBox.shrink(),
                        child ?? const SizedBox.shrink(),
                      ],
                    ),
                  ),
                ),
              );
            },
            child: IndexedStack(
              index: tab.index,
              children: [
                for (final t in RootTab.values)
                  TickerMode(
                    enabled: t == tab,
                    child: _built.contains(t) ? _withNavScroll(t, tab, _page(t)) : const SizedBox.shrink(),
                  ),
              ],
            ),
          ),
          // 底部导航：随键盘/滚动动画连续收起/展开，底部间距 = 安全区 + 8dp。
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: BottomNav(
              reveal: _reveal,
              compact: compact,
              // 四个根页统一：底部只有一个圆角矩形导航模块。任务 / 工具 /
              // 设置不再走 bare（那会把模块本身的玻璃底板也去掉，只剩几个
              // 漂浮图标）；对话页本轮冻结，保持原样（V5.0.5 · P1 · 10）。
              onReselect: widget.onReselect,
            ),
          ),
        ],
      ),
    );
  }
}
