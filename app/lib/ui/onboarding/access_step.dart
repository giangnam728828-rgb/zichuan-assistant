// First run, step 3 of 4 on this phone, while the runtime unpacks
// (docs/design/onboarding-parallel-setup.md): what DSH Go should do, then
// each permission it needs, one at a time, then where they all ended up.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/access_state.dart';
import '../../state/android_features.dart';
import '../access/access_pick_page.dart';
import '../access/access_summary_page.dart';
import '../access/access_walk.dart';
import 'onboarding_scaffold.dart';

/// 想让 DSH Go 帮你做哪些事 → 逐项开启 → 汇总. 跳过 on the first page goes on
/// with nothing changed. The picks are kept until the step is over, so a
/// launch after the app was killed in system settings comes back to the walk.
class AccessStepPage extends ConsumerStatefulWidget {
  const AccessStepPage({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  ConsumerState<AccessStepPage> createState() => _AccessStepPageState();
}

class _AccessStepPageState extends ConsumerState<AccessStepPage> {
  bool _summary = false;
  bool _walkedOnce = false;
  bool _navigated = false;

  Future<void> _walked() async {
    if (_walkedOnce) return;
    _walkedOnce = true;
    AccessReadings readings;
    try {
      // Bounded inside the controller: a silent channel degrades to unknown
      // instead of leaving the walk on a loading scaffold forever.
      readings = await ref.read(accessReadingsProvider.notifier).refresh();
    } catch (_) {
      readings = ref.read(accessReadingsProvider).value ?? const AccessReadings();
    }
    if (!mounted) return;
    final features = ref.read(accessSetupProvider).features ?? const <AccessFeature>{};
    // Nothing to sum up: 系统操作 alone asks the phone for nothing.
    if (accessWalk(features, readings.vendor).isEmpty) return _finish();
    setState(() => _summary = true);
  }

  /// 继续: what was picked is accepted for background application, then the
  /// page leaves on this event/frame. Navigation never waits for permission
  /// reads, setting writes or cleanup; failures stay observable in the journal
  /// and in 设置 › 系统权限, never on this button.
  void _finish() {
    if (_navigated) return;
    // Capture acceptance before navigation, but never let it block leaving.
    try {
      ref.read(accessSetupProvider.notifier).beginFinish();
    } catch (error, stack) {
      debugPrint('access setup: beginFinish failed: $error\n$stack');
    }
    _navigated = true;
    try {
      widget.onDone();
    } catch (error, stack) {
      // A broken navigation callback must not lock the button for good.
      _navigated = false;
      debugPrint('access setup: onDone failed: $error\n$stack');
      if (mounted) {
        final l10n = context.l10n;
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(l10n.accessFinishFailed),
              persist: false,
              duration: const Duration(seconds: 4),
              action: SnackBarAction(label: l10n.commonRetry, onPressed: _finish),
            ),
          );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Surface unconfirmed selection persistence honestly; layout stays unchanged.
    ref.listen<String?>(accessSetupProvider.select((s) => s.persistError), (previous, next) {
      if (next != null && next != previous && context.mounted) {
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(context.l10n.accessSelectionSaveFailed), duration: const Duration(seconds: 4)),
          );
      }
    });
    final setup = ref.watch(accessSetupProvider);
    final readings = ref.watch(accessReadingsProvider).value;
    final features = setup.features;
    final Widget page;
    if (setup.loaded && features == null && !_navigated) {
      // The pick needs nothing from the phone (mobile data, if known, shows when read).
      page = AccessPickPage(
        key: const ValueKey('pick'),
        onPicked: (picked, phoneMode) =>
            unawaited(ref.read(accessSetupProvider.notifier).choose(picked, phoneMode: phoneMode)),
        onSkip: widget.onDone,
      );
    } else if (features == null || readings == null) {
      page = const OnboardingScaffold(key: ValueKey('loading'), children: [SizedBox.shrink()]);
    } else {
      final items = accessWalk(features, readings.vendor);
      page = _summary
          ? AccessSummaryPage(
              key: const ValueKey('summary'),
              items: items,
              voice: features.contains(AccessFeature.voice) && accessVoiceDownloads(ref.watch(operatingSystemProvider)),
              onDone: _finish,
            )
          : AccessWalk(
              key: const ValueKey('walk'),
              items: items,
              vendor: readings.vendor,
              skipped: setup.skipped,
              onSkip: (item) => unawaited(ref.read(accessSetupProvider.notifier).skip(item)),
              onDone: () => unawaited(_walked()),
            );
    }
    return OnboardingSwitcher(child: page);
  }
}
