import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 后台保活租约（V5.0.5 · P0 · 5）。
///
/// 议会/团队在后台继续跑的前提是进程还在：Android 只能靠前台服务保证这一点，
/// 而前台服务要不要在，取决于「此刻有没有人在干活」。这里就记这一件事——
/// 谁在跑谁挂一份具名租约，最后一个走的把它摘掉；原生侧按名字数量决定
/// 前台服务的起停。
///
/// 只记名字，不记状态：编排器每开一轮挂一次、收尾摘一次，重复挂/摘都无副作用，
/// 页面切走切回来、恢复执行也不会重复开服务。
class ActiveWork {
  ActiveWork({@visibleForTesting MethodChannel? channel}) : _channel = channel ?? const MethodChannel('dsh/app');

  /// 全局实例；测试可整体替换。
  static ActiveWork instance = ActiveWork();

  static const method = 'activeWork';

  final MethodChannel _channel;
  final Set<String> _held = <String>{};

  /// 当前挂着的租约（诊断与测试用）。
  Set<String> get held => Set.unmodifiable(_held);

  bool get isBusy => _held.isNotEmpty;

  /// 挂一份租约。没有原生侧（桌面/测试/旧版本）时静默降级：不保活，但绝不打断运行。
  Future<void> hold(String name) => _set(name, true);

  /// 摘掉一份租约。
  Future<void> release(String name) => _set(name, false);

  /// 进程要退出或状态被重置时清空：原生侧会收到逐条释放。
  Future<void> releaseAll() async {
    for (final name in _held.toList()) {
      await _set(name, false);
    }
  }

  Future<void> _set(String name, bool active) async {
    if (name.trim().isEmpty) return;
    final changed = active ? _held.add(name) : _held.remove(name);
    if (!changed) return;
    try {
      await _channel.invokeMethod<void>(method, {'name': name, 'active': active});
    } catch (_) {
      // 没有原生通道（桌面端/测试/旧版本），或被系统拒绝（前台服务受限）：
      // 结果只能是「不保活」，绝不因此打断正在跑的议会/团队。
    }
  }
}
