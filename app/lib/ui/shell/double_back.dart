// 川水 V5.0.4 · P0 · 6：手机端「再按一次返回退出」的判定。
//
// 只做纯逻辑，时间来源可注入：widget 测试里 DateTime.now() 不随 pump 前进，
// 如果把它写死在 State 里，「超过 2 秒不再算连按」这条就测不到。
//
// 规则：
// - 第一次按：记下时间，返回 false（调用方只提示，不退出）；
// - [window] 内第二次：返回 true（调用方真的退出），并清掉状态；
// - 超时由调用方的计时器调 [reset]（切后台、换标签、退出后也调）。

class DoubleBackGuard {
  DoubleBackGuard({this.window = const Duration(seconds: 2), DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// 两次返回之间允许的最大间隔。
  final Duration window;

  final DateTime Function() _clock;

  DateTime? _at;

  /// 现在是否已经在等第二次返回。
  bool get armed => _at != null;

  /// 按一次返回。返回 true 表示这次应当退出应用。
  bool press() {
    final now = _clock();
    final last = _at;
    if (last != null && now.difference(last) < window) {
      _at = null;
      return true;
    }
    _at = now;
    return false;
  }

  /// 清掉计时（切后台、换标签、超时、真的退出之后）。
  void reset() => _at = null;
}
