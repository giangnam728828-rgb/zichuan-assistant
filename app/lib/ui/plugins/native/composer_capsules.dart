// The capsule row above the composer — ui.json's `composer.quickActions`
// (docs/design/plugin-seams.md §10.2) and the plugins' `composer.actions`
// (docs/design/native-plugins.md §3.3) in one row. ui.json's come first and in
// its order; plugins add up to two each, up to eight in all. A tap puts text in
// the composer or does what the capsule says; nothing is ever sent by it. The
// row steps aside while a reply is generating (the activity strip takes the
// place). Last, outside the eight, 「插件」 opens the conversation's plugin
// sheet (chat_plugins_sheet.dart) while it has something. The chat's own
// pills (「自动允许中」, 「完全权限」, the generation mode) lead the row, pinned
// while the capsules scroll. [NativeComposerBar] lays them out in the
// composer's single plugin row (V5.0.1 · 阶段 E) next to a plugin's status
// line — one row above the composer, not two.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshGoScope;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../ui_config/ui_config_model.dart';
import '../../common/edge_fade.dart';
import '../../theme/theme.dart';
import 'native_taps.dart';
import 'plugin_bar_metrics.dart';

/// One capsule.
@immutable
class CapsuleItem {
  const CapsuleItem({required this.id, required this.label, this.icon, this.source, this.busyKey, required this.onTap});

  /// Stable across rebuilds (`ui:2`, `<package>#<id>`).
  final String id;
  final String label;
  final IconData? icon;

  /// The plugin it comes from (read out with the label).
  final String? source;

  /// The control whose work it shows ([nativeControlKey]); null for one
  /// that never waits.
  final String? busyKey;
  final VoidCallback onTap;
}

/// Capsule geometry, shared with the geometry tests.
abstract final class CapsuleMetrics {
  static const height = PluginBarMetrics.height;

  /// Left and right of the content, equal on both sides.
  static const inset = 12.0;
  static const icon = 16.0;
  static const iconGap = 6.0;

  /// Between capsules.
  static const gap = PluginBarMetrics.gap;

  /// Between the row and the composer (the row's own rhythm now).
  static const below = PluginBarMetrics.below;

  /// A capsule's widest label: longer names end in an ellipsis rather than
  /// pushing their neighbours out of reach.
  static const labelMax = 148.0;
}

/// A glass capsule: an optional icon and a label, the same air left and
/// right, the height of the row. At work, its content gives way to a small
/// ring in the middle: the capsule keeps its size, nothing moves.
class ComposerCapsule extends ConsumerWidget {
  const ComposerCapsule({super.key, required this.item});

  final CapsuleItem item;

  /// The working ring.
  static const ring = 14.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.labelMedium?.copyWith(color: colors.onSurface, fontWeight: FontWeight.w500);
    final source = item.source;
    final key = item.busyKey;
    final work = key == null ? null : ref.watch(nativeWorkOfProvider(key));
    final busy = work != null;
    // At work on a deferred result: a tap drops it.
    final cancel = work?.cancel;
    final duration = AppMotion.of(context, AppMotion.quick);
    final l10n = context.l10n;
    return Semantics(
      button: true,
      label: busy ? '${item.label} ${work.label ?? l10n.plugslotsWorking}' : item.label,
      hint: cancel != null
          ? l10n.plugslotsTapToCancel
          : source == null
          ? null
          : l10n.plugslotsFromPlugin(source),
      excludeSemantics: true,
      child: GlassSurface(
        tier: GlassTier.chrome,
        stadium: true,
        grouped: true,
        onTap: busy ? cancel : item.onTap,
        child: SizedBox(
          height: CapsuleMetrics.height,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedOpacity(
                opacity: busy ? 0 : 1,
                duration: duration,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: CapsuleMetrics.inset),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (item.icon case final icon?) ...[
                        Icon(icon, size: CapsuleMetrics.icon, color: colors.onSurfaceVariant),
                        const SizedBox(width: CapsuleMetrics.iconGap),
                      ],
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: CapsuleMetrics.labelMax),
                        child: Text(
                          item.label,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: style,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              AnimatedOpacity(
                opacity: busy ? 1 : 0,
                duration: duration,
                child: SizedBox.square(
                  key: busy ? const ValueKey('capsule-ring') : null,
                  dimension: ring,
                  child: busy
                      ? CircularProgressIndicator(strokeWidth: 1.6, color: colors.onSurfaceVariant)
                      : const SizedBox.shrink(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The capsules of the composer's plugin row, scrolling sideways when they
/// don't fit, fading at the edge that has more.
///
/// The first capsule lines up with the composer's edge, but the scrolling
/// band reaches [bleed] further on each side (the screen's gutter) and
/// [shadowRoom] above and below, so the glass shadows are never cut and
/// capsules slide out under the screen's edge, not the composer's. The row's
/// height and the chat's own pills come from [NativeComposerBar], which lays
/// the capsules, the pills and a plugin's status line side by side in one
/// row.
class ComposerCapsuleRow extends StatelessWidget {
  const ComposerCapsuleRow({super.key, required this.items, this.leftBleed = 12, this.rightBleed = 12});

  final List<CapsuleItem> items;

  /// How far the band reaches past the row on each side: under the screen's
  /// gutter it may (12), next to a pinned pill or a plugin's status line it
  /// must not (0) — a capsule sliding out from under the pill is right, one
  /// sliding over the status line is not.
  final double leftBleed;
  final double rightBleed;

  /// The chrome glass shadow's reach (blur 24, offset 8).
  static const shadowRoom = PluginBarMetrics.shadowRoom;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final extra = leftBleed + rightBleed;
      return OverflowBox(
        // The overflow is taken on the side(s) that have room, and the band's
        // own padding gives it back, so the first capsule stays on the
        // composer's edge.
        alignment: extra == 0 ? Alignment.center : Alignment(2 * leftBleed / extra - 1, 0),
        minWidth: constraints.maxWidth + extra,
        maxWidth: constraints.maxWidth + extra,
        minHeight: PluginBarMetrics.height + 2 * shadowRoom,
        maxHeight: PluginBarMetrics.height + 2 * shadowRoom,
        child: BackdropGroup(
          child: HorizontalEdgeFade(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(leftBleed, shadowRoom, rightBleed, shadowRoom),
              child: Row(
                children: [
                  for (final (i, item) in items.indexed) ...[
                    if (i > 0) const SizedBox(width: CapsuleMetrics.gap),
                    ComposerCapsule(key: ValueKey(item.id), item: item),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// The capsules of the composer on screen, in order: ui.json's (commands
/// only with a conversation open), then each plugin's switched-on ones, at
/// most [NativeLimits.capsulesTotal].
List<CapsuleItem> composerCapsules(
  BuildContext context,
  WidgetRef ref, {
  required String? sessionId,
  required List<UiQuickAction> quick,
  required List<NativeAction> plugins,
}) {
  final items = <CapsuleItem>[];
  for (final (i, q) in quick.indexed) {
    if (q.action is UiCommandAction && sessionId == null) continue;
    items.add(CapsuleItem(id: 'ui:$i', label: q.label, onTap: () => unawaited(runUiAction(context, ref, q.action))));
  }
  for (final a in plugins) {
    if (items.length >= NativeLimits.capsulesTotal) break;
    items.add(
      CapsuleItem(
        id: '${a.package}#${a.id}',
        label: a.label,
        icon: a.icon,
        source: ref.read(nativePluginTitleProvider(a.package)),
        busyKey: a.effects.isEmpty ? nativeControlKey(a.package, a.surface, a.id) : null,
        onTap: () => unawaited(runNativeAction(context, ref, a, scope: DshGoScope(sessionId: sessionId))),
      ),
    );
  }
  return items.length > NativeLimits.capsulesTotal ? items.sublist(0, NativeLimits.capsulesTotal) : items;
}
