// What sits between the conversation and the composer for plugins and ui.json —
// one row (V5.0.1 · 阶段 E): the chat's own pills, the capsules, and a plugin's
// status line, all 30dp high over the input. Before this there were two rows
// (capsules 34 + 8, status line 36 + 6): 84dp of chrome before a plugin had
// anything to say.
//
// The capsules hold the left (they are what a tap aims at) and scroll sideways
// when they don't fit; the status line sits at the right end inside a hard
// share of the row, so its text can change every few seconds — or rotate
// between plugins — without moving a single capsule. Nothing is behind a second
// tap: every capsule is exactly as reachable as before.
//
// The row folds away while a reply generates (the activity strip takes its
// place) and takes no room at all when there is nothing to draw.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_state.dart';
import '../../../ui_config/ui_config_model.dart';
import '../../../ui_config/ui_config_state.dart';
import '../../pets/pet_perch.dart';
import '../../theme/app_icons.dart';
import 'chat_plugins_sheet.dart';
import 'composer_capsules.dart';
import 'composer_strip.dart';
import 'native_capability_scope.dart';
import 'plugin_bar_metrics.dart';
import 'rise_reveal.dart';

class NativeComposerBar extends ConsumerStatefulWidget {
  const NativeComposerBar({
    super.key,
    required this.sessionId,
    required this.visible,
    this.leading,
    this.strip = true,
    this.capsules = true,
  });

  /// The conversation on screen; null on the new-chat screen.
  final String? sessionId;

  /// False while a reply generates.
  final bool visible;

  /// The chat's own pills, pinned at the row's start while the capsules
  /// scroll.
  final Widget? leading;

  /// Draws the status line in the same row; false where the caller wants the
  /// capsules only.
  final bool strip;

  /// Draws the capsules (ui.json's and the plugins'); false for a read-only
  /// conversation, whose row is the status line alone.
  final bool capsules;

  @override
  ConsumerState<NativeComposerBar> createState() => _NativeComposerBarState();
}

class _NativeComposerBarState extends ConsumerState<NativeComposerBar> {
  /// The last capsules and pills shown: they stay while the row folds away.
  List<CapsuleItem> _last = const [];
  Widget? _lastLeading;
  bool _lastStrip = false;

  @override
  void didUpdateWidget(NativeComposerBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A reply ended: the agent may have installed or switched a plugin.
    if (!oldWidget.visible && widget.visible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) rereadNativeContributions(ref);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(nativePluginsSyncProvider, (_, _) {});
    final quick = ref.watch(uiOverridesProvider.select((o) => o.config.quickActions)) ?? const <UiQuickAction>[];
    final plugins = ref.watch(nativeComposerActionsProvider);
    final hidePluginCapsule = ref.watch(uiHiddenProvider(UiHideItem.pluginCapsule));
    final session = widget.sessionId;
    final items = widget.capsules
        ? [
            ...composerCapsules(context, ref, sessionId: session, quick: quick, plugins: plugins),
            if (!hidePluginCapsule && session != null && ref.watch(chatPluginsHaveContentProvider(session)))
              CapsuleItem(
                id: chatPluginsCapsuleId,
                label: context.l10n.plugslotsChatEntry,
                icon: AppIcons.plugin,
                onTap: () => unawaited(showChatPluginsSheet(context, sessionId: session)),
              ),
          ]
        : const <CapsuleItem>[];
    final leading = widget.leading;
    // The status chip says nothing until a plugin's line has text; the row
    // still opens for it, or every plugin line would wait for a capsule.
    final hasStrip = widget.strip && ref.watch(nativeStripsProvider).isNotEmpty;
    final open = widget.visible && (items.isNotEmpty || leading != null || hasStrip);
    if (open) {
      _last = items;
      _lastLeading = leading;
      _lastStrip = hasStrip;
    }
    // The chip keeps its place while the row sinks; it drops the moment no
    // plugin line has anything to say.
    final strip = widget.strip && (_lastStrip || hasStrip)
        ? ComposerStripSlot(sessionId: session, visible: open)
        : null;
    final nothing = _last.isEmpty && _lastLeading == null && strip == null;
    return NativeCapabilityScope(
      child: RiseReveal(
        open: open,
        // The status chip's plugin keeps its live subscription through a
        // reply; the row itself is offstage, so nothing is measured or drawn.
        keepAlive: true,
        child: nothing
            ? const SizedBox(width: double.infinity)
            : PetPerch(
                // The chat page's pet stands on the row's top edge, above the
                // capsules (never on them); not while the row sinks.
                kind: PerchKind.plugin,
                active: open,
                child: _Row(open: open, leading: _lastLeading, items: _last, strip: strip),
              ),
      ),
    );
  }
}

/// The row itself: pills, the scrolling capsules, the status chip.
class _Row extends StatelessWidget {
  const _Row({required this.open, required this.leading, required this.items, required this.strip});

  /// False while the row sinks (a reply is generating): its controls are not
  /// on screen and must not keep blocking the pet.
  final bool open;
  final Widget? leading;
  final List<CapsuleItem> items;
  final Widget? strip;

  @override
  Widget build(BuildContext context) {
    final leading = this.leading;
    final strip = this.strip;
    return Padding(
      padding: const EdgeInsets.only(bottom: PluginBarMetrics.below),
      child: SizedBox(
        height: PluginBarMetrics.height,
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (leading != null) ...[
                // PET-CHAT-UX-1：左侧插件入口的真实点击面登记为禁区，
                // 角色不得站在它上面（只登记按钮本身，不扩到整行）。
                PetAvoid(active: open, child: leading),
                if (items.isNotEmpty || strip != null) const SizedBox(width: PluginBarMetrics.gap),
              ],
              // The band reaches 12 past its own edge (a capsule slides out
              // under the screen's gutter, its glass shadow never cut). The gap
              // before the status chip is wider than that reach, so even a
              // half-scrolled capsule ends inside the fade and never under the
              // chip's glass.
              if (items.isNotEmpty)
                Expanded(
                  // 可横向滚动的胶囊带：整条都是真实点击/拖拽面，不能只量
                  // 可见文字。角色必须让开这一条。
                  child: PetAvoid(active: open, child: ComposerCapsuleRow(items: items)),
                ),
              if (strip != null) ...[
                if (items.isNotEmpty) const SizedBox(width: CapsuleMetrics.gap + 8),
                PetAvoid(
                  active: open,
                  child: ConstrainedBox(
                    // A hard share of the row: the chip's text changes on its
                    // own clock, the capsules' place must not. Alone in the row
                    // it may use all of it.
                    constraints: BoxConstraints(
                      maxWidth: items.isEmpty ? constraints.maxWidth : constraints.maxWidth * PluginBarMetrics.stripShare,
                    ),
                    child: strip,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
