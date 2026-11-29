// 冷启动预览：把上次那一屏的最后几行先画出来。
//
// 聊天、团队、议会共用一张卡片（[RestorePreview]）：同一个位置、同一种排版、
// 同一句「上次的对话 · 12 分钟前」。真实会话恢复后由页面把它换掉；恢复失败
// 或用户不想等时，卡片本身可以点「继续」直接打开。
//
// 这里只用纯文本，不渲染 Markdown：预览是一层临时画面，没必要为它再拉一遍
// 渲染管线，也不该在冷启动时引发字体/代码块的额外布局。

import 'package:flutter/material.dart';

import '../../../state/render_snapshot.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';

/// 一张「上次停在这里」的卡片。
class RestorePreview extends StatelessWidget {
  const RestorePreview({super.key, required this.snapshot, this.onOpen, this.onDismiss, this.restoring = true});

  final RenderSnapshot snapshot;

  /// 点「继续」：直接打开这条会话。
  final VoidCallback? onOpen;

  /// 点「不用了」：只关掉这张卡片，不改任何会话。
  final VoidCallback? onDismiss;

  /// true：底下写「正在恢复…」；false：写成可点的「继续上次的对话」。
  final bool restoring;

  /// 卡片里最多画几行。
  static const visibleLines = 3;

  static String titleOf(RenderSnapshotMode mode) => switch (mode) {
    RenderSnapshotMode.chat => '上次的对话',
    RenderSnapshotMode.team => '上次的团队',
    RenderSnapshotMode.council => '上次的议会',
  };

  /// 「12 分钟前」这种相对时间。冷启动的第一眼只需要「多久以前」。
  static String ago(DateTime at, {DateTime? now}) {
    final delta = (now ?? DateTime.now()).difference(at);
    if (delta.inSeconds < 60) return '刚刚';
    if (delta.inMinutes < 60) return '${delta.inMinutes} 分钟前';
    if (delta.inHours < 24) return '${delta.inHours} 小时前';
    return '${delta.inDays} 天前';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lines = snapshot.lines.length <= visibleLines
        ? snapshot.lines
        : snapshot.lines.sublist(snapshot.lines.length - visibleLines);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          key: const ValueKey('restore-preview'),
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: AppShape.radiusMd,
            border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(AppIcons.history, size: 15, color: colors.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${titleOf(snapshot.mode)} · ${ago(snapshot.savedAt)}',
                      key: const ValueKey('restore-preview-title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (onDismiss != null)
                    InkWell(
                      key: const ValueKey('restore-preview-dismiss'),
                      onTap: onDismiss,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(AppIcons.close, size: 15, color: colors.onSurfaceVariant),
                      ),
                    ),
                ],
              ),
              if (snapshot.title.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  snapshot.title.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(height: 8),
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 24,
                        child: Text(
                          line.mine ? '我' : (line.author.trim().isEmpty ? '·' : line.author.trim()),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 11,
                            color: line.mine ? colors.primary : colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          line.text.replaceAll('\n', ' '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurface),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 2),
              Row(
                children: [
                  if (restoring) ...[
                    SizedBox.square(
                      dimension: 11,
                      child: CircularProgressIndicator(strokeWidth: 1.4, color: colors.primary),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '正在恢复…',
                      key: const ValueKey('restore-preview-restoring'),
                      style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ] else if (onOpen != null)
                    TextButton(
                      key: const ValueKey('restore-preview-open'),
                      onPressed: onOpen,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(44, 44),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('继续上次的对话'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
