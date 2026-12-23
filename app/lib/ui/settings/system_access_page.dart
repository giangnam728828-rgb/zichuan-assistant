// 设置 › 系统权限: the list first run walks, all of it, by feature, with where
// each item stands; a row that isn't on opens the same step first run shows.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/access_apply_state.dart';
import '../../state/access_state.dart';
import '../../state/android_features.dart';
import '../access/access_text.dart';
import '../access/access_widgets.dart';
import '../access/system_access_route.dart';
import '../shell/page_frame.dart';
import 'settings_widgets.dart';

/// ```
///   系统权限
///   各项功能用到的系统权限
///   读写手机里的文件
///   ╭ ▢ 允许访问文件                已开启 ╮
///   手机操控
///   ╭ ▢ 打开无障碍                未开启 › ╮
///   │ ▢ 允许通知                  已开启   │
///   ╰ ▢ 允许后台弹出界面          已去设置 › ╯   (vivo, Xiaomi)
///   …
/// ```
///
/// An item two features need (通知) shows under both, with one state.
class SystemAccessPage extends ConsumerStatefulWidget {
  const SystemAccessPage({super.key});

  @override
  ConsumerState<SystemAccessPage> createState() => _SystemAccessPageState();
}

class _SystemAccessPageState extends ConsumerState<SystemAccessPage> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Back from system settings: read everything again and settle any
    // first-run operation that was waiting on a grant.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        unawaited(ref.read(accessReadingsProvider.notifier).refresh());
        unawaited(ref.read(accessApplyProvider.notifier).resumePending());
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(accessReadingsProvider.notifier).refresh());
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final readings = ref.watch(accessReadingsProvider).value;
    final visited = ref.watch(accessVisitedProvider);
    final os = ref.watch(operatingSystemProvider);
    final apply = ref.watch(accessApplyProvider);
    final pendingOps = apply.pendingOps;
    return AppPage.list(
      title: l10n.accessPageTitle,
      subtitle: Text(
        os == 'ohos'
            ? l10n.harmonyAccessSubtitle
            : os == 'ios'
            ? l10n.iosAccessSubtitle
            : l10n.accessPageSubtitle,
      ),
      children: [
        if (apply.needsRecoveryAttention)
          SettingsSection(
            key: const ValueKey('access-apply-pending'),
            children: [
              SettingsTile(
                key: const ValueKey('access-apply-retry'),
                title:
                    apply.journalStatus == JournalRecordStatus.readFailure ||
                        apply.journalStatus == JournalRecordStatus.timeout
                    ? l10n.accessJournalReadUnknown
                    : apply.coordinationBlocked
                    ? l10n.accessJournalCoordinationBlocked
                    : (apply.corrupt || apply.journalStatus == JournalRecordStatus.corrupt)
                    ? l10n.accessJournalCorrupt
                    : l10n.accessFinishFailed,
                subtitle:
                    apply.journalStatus == JournalRecordStatus.readFailure ||
                        apply.journalStatus == JournalRecordStatus.timeout
                    ? l10n.accessJournalReadUnknownHint
                    : apply.coordinationBlocked
                    ? l10n.accessJournalCoordinationBlockedHint
                    : (apply.corrupt || apply.journalStatus == JournalRecordStatus.corrupt)
                    ? (apply.backupProtected ? l10n.accessJournalCorruptHint : l10n.accessJournalUnprotectedHint)
                    : (apply.journal?.engineRestart != null && apply.journal!.engineRestart != 'succeeded')
                    ? l10n.accessEngineRestartRetryHint
                    : (apply.clearPending
                          ? l10n.accessJournalClearPendingHint
                          : (pendingOps.isEmpty ? l10n.accessFinishFailed : _pendingApplyLabel(pendingOps, l10n))),
                value: Text(l10n.commonRetry),
                chevron: false,
                onTap: apply.running ? null : () => unawaited(ref.read(accessApplyProvider.notifier).retryNow()),
              ),
            ],
          ),
        if (readings != null)
          for (final feature in accessFeaturesFor(os))
            if ([
                  for (final item in accessItemsFor(feature, readings.vendor))
                    if (accessStateOf(item, readings, visited) case final state?)
                      AccessItemTile(
                        item: item,
                        state: state,
                        vendor: readings.vendor,
                        onTap: () => unawaited(openAccessItem(context, item)),
                      ),
                ]
                case final rows when rows.isNotEmpty)
              SettingsSection(
                key: ValueKey('access-section-${feature.name}'),
                title: feature.title(l10n),
                children: rows,
              ),
      ],
    );
  }

  String _pendingApplyLabel(List<AccessApplyOp> ops, L10n l10n) {
    final features = <AccessFeature>{
      for (final op in ops)
        switch (op.kind) {
          AccessApplyOpKind.files => AccessFeature.files,
          AccessApplyOpKind.phoneEnable || AccessApplyOpKind.phoneConfirmMode => AccessFeature.phone,
          AccessApplyOpKind.systemActions => AccessFeature.systemActions,
          AccessApplyOpKind.petDefault || AccessApplyOpKind.petOverlay => AccessFeature.pet,
        },
    };
    return [for (final f in features) f.title(l10n)].join(' · ');
  }
}
