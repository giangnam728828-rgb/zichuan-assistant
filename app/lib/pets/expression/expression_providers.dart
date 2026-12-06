// 双角色表情预览的开关与清单加载（PET-PREVIEW-1 §3.4）。
//
// 编译期开关，默认关闭：普通 Release 构建不带这段预览，正式用户接触不到还
// 没验收的功能；只有显式 `--dart-define=petDuoPreview=true` 的内部预览包才
// 会打开。旧 PetLayer 始终保留为回退路径——清单缺失、解析失败或引用了不存
// 在的图片时，预览不接管画面，页面照旧用旧桌宠。

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'expression_manifest.dart';

/// `--dart-define=petDuoPreview=true`；默认 false。
const bool _petDuoPreviewBuildFlag = bool.fromEnvironment('petDuoPreview', defaultValue: false);

/// 本安装包是否编入了双角色表情预览。
final petExpressionPreviewEnabledProvider = Provider<bool>((ref) => _petDuoPreviewBuildFlag);

/// 加载失败的原因（诊断用；预览已回退，界面不受影响）。
class ExpressionDiagnostics {
  String? manifestError;

  void clear() => manifestError = null;
}

final expressionDiagnosticsProvider = Provider<ExpressionDiagnostics>((ref) => ExpressionDiagnostics());

/// 读清单并逐个确认图片存在。任何一步失败都返回 null：调用方回退旧桌面宠。
final expressionManifestProvider = FutureProvider<ExpressionManifest?>((ref) async {
  if (!_petDuoPreviewBuildFlag) return null;
  try {
    final manifest = await ExpressionManifest.load(rootBundle);
    await _verifyFiles(manifest, rootBundle);
    ref.read(expressionDiagnosticsProvider).clear();
    return manifest;
  } on Object catch (e) {
    ref.read(expressionDiagnosticsProvider).manifestError = '$e';
    debugPrint('pet expression preview unavailable: $e');
    return null;
  }
});

/// 每个被启用表情引用的文件都真实存在、且不是空文件。
Future<void> _verifyFiles(ExpressionManifest manifest, AssetBundle bundle) async {
  final seen = <String>{};
  for (final actor in manifest.actors.values) {
    for (final expression in actor.expressions) {
      if (!expression.enabled) continue;
      final path = manifest.fileOf(expression);
      if (!seen.add(path)) continue;
      final data = await bundle.load(path);
      if (data.lengthInBytes == 0) {
        throw ExpressionManifestException('素材是空文件: $path');
      }
    }
  }
}
