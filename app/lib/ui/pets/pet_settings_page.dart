// 设置 › 主题 › 宠物 (docs/design/pets.md §2.1): which pet (with live
// previews), its size, quiet mode, and the out-of-app overlay's group.
// Entry: [PetEntryTile] on the 主题 page.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../pets/mascot/mascot_runtime_provider.dart'
    show mascotDuoEnabledProvider, mascotLabActiveProvider;
import '../../pets/pet_library.dart';
import '../../pets/pet_pack.dart';
import '../../pets/pet_prefs.dart';
import '../../pets/pet_signals.dart';
import '../../pets/pet_state.dart';
import '../../state/android_features.dart';
import '../../state/compose_inbox.dart';
import '../../state/ui_mode_state.dart';
import '../../state/web_target.dart';
import '../../ui_config/ui_skill.dart' show petThemeSkillName;
import '../common/expand_reveal.dart';
import '../settings/index/spots.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../shell/page_frame.dart';
import '../workshop/workshop_screen.dart';
import 'overlay_settings_tile.dart';
import 'pet_custom_size.dart';
import 'pet_picker.dart';
import 'mascot_lab_page.dart';
import 'q_walk_preview_page.dart';

/// 设置 › 宠物: the chosen pet (or 不显示) on the right; opens
/// [PetSettingsPage].
class PetEntryTile extends ConsumerWidget {
  const PetEntryTile({super.key, this.tint = 0});

  /// The hub group's hue.
  final int tint;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(petPrefsProvider.select((p) => p.packId));
    final packName = id == noPetId ? null : ref.watch(petPackProvider(id)).value?.name;
    final name = AppLocale.isEnglish ? petNames[id] ?? packName ?? id : packName ?? petNames[id] ?? id;
    return SettingsTile(
      icon: AppIcons.pet,
      tint: tint,
      spot: SettingsIndex.entry(SettingsPageId.pets),
      value: Text(name),
      onTap: () => PetSettingsPage.open(context),
    );
  }
}

/// 宠物设置.
class PetSettingsPage extends ConsumerWidget {
  const PetSettingsPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PetSettingsPage()));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final hasOutsideOverlay = ref.watch(androidSystemFeaturesProvider) || ref.watch(operatingSystemProvider) == 'ios';
    final prefs = ref.watch(petPrefsProvider);
    final now = ref.watch(petClockProvider)();
    final hidden = prefs.hiddenAt(now) ? prefs.hiddenUntil : null;
    final notifier = ref.read(petPrefsProvider.notifier);
    return AppPage.list(
      title: l10n.botsPets,
      children: [
        SettingsSection(
          footer: Text(_source(l10n, prefs.packId, ref.watch(petPackProvider(prefs.packId)).value)),
          children: const [PetPicker(importable: true)],
        ),
        // 自己带来的素材：交给新对话里的 AI，用 pet-theme 技能转成宠物包.
        SettingsSection(
          children: [
            SettingsTile(
              spot: Spots.petMake,
              icon: AppIcons.skill,
              title: l10n.botsPetMake,
              subtitle: l10n.botsPetMakeSubtitle,
              onTap: () => _makePet(context),
            ),
          ],
        ),
        // 创意工坊: pets other people made. Only where this build has one to open.
        if (ref.watch(workshopAvailableProvider))
          SettingsSection(
            children: [
              SettingsTile(
                spot: Spots.workshop,
                icon: AppIcons.workshop,
                tinted: false,
                subtitle: l10n.workshopEntrySubtitle,
                onTap: () => unawaited(
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WorkshopScreen())),
                ),
              ),
            ],
          ),
        ExpandReveal(
          open: prefs.enabled,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsSection(
                children: [
                  SettingsSegmentTile<PetSize>(
                    spot: Spots.petSize,
                    segments: [for (final s in PetSize.values) PillSegment(s, s.label)],
                    selected: prefs.size,
                    onChanged: (s) => unawaited(notifier.setSize(s)),
                  ),
                  ExpandReveal(open: prefs.size == PetSize.custom, child: const PetCustomSizePanel()),
                  SettingsSwitchTile(
                    spot: Spots.petQuiet,
                    subtitle: l10n.botsPetQuietSubtitle,
                    value: prefs.quiet,
                    onChanged: (v) => unawaited(notifier.setQuiet(v)),
                  ),
                  if (hidden != null)
                    SettingsTile(
                      title: l10n.botsPetShowNow,
                      value: Text(l10n.botsPetHiddenUntil(_clock(hidden))),
                      chevron: false,
                      onTap: () => unawaited(notifier.unhide()),
                    ),
                ],
              ),
              // 互动（方案 §9）：走动 / 随机互动 / 亲密动作 / 频率，全部持久化。
              SettingsSection(
                children: [
                  SettingsSwitchTile(
                    spot: Spots.petWander,
                    title: l10n.botsPetWander,
                    subtitle: l10n.botsPetWanderSubtitle,
                    value: prefs.wander,
                    onChanged: (v) => unawaited(notifier.setWander(v)),
                  ),
                  SettingsSwitchTile(
                    spot: Spots.petPlayful,
                    title: l10n.botsPetPlayful,
                    subtitle: l10n.botsPetPlayfulSubtitle,
                    value: prefs.playful,
                    onChanged: (v) => unawaited(notifier.setPlayful(v)),
                  ),
                  if (prefs.playful)
                    SettingsSwitchTile(
                      spot: Spots.petAffection,
                      title: l10n.botsPetAffection,
                      subtitle: l10n.botsPetAffectionSubtitle,
                      value: prefs.affection,
                      onChanged: (v) => unawaited(notifier.setAffection(v)),
                    ),
                  if (prefs.playful)
                    SettingsSegmentTile<PetIdlePace>(
                      spot: Spots.petIdlePace,
                      title: l10n.botsPetIdlePace,
                      segments: [
                        PillSegment(PetIdlePace.calm, l10n.botsPetIdlePaceCalm),
                        PillSegment(PetIdlePace.normal, l10n.botsPetIdlePaceNormal),
                        PillSegment(PetIdlePace.lively, l10n.botsPetIdlePaceLively),
                      ],
                      selected: prefs.idlePace,
                      onChanged: (v) => unawaited(notifier.setIdlePace(v)),
                    ),
                ],
              ),
              // App 外显示 (the overlay).
              if (hasOutsideOverlay) const PetOverlaySettingsSection(),
              // 内部试播：只在 --dart-define=qWalkPreview=true 的包里出现。
              if (qWalkPreviewEnabled)
                SettingsSection(
                  children: [
                    SettingsTile(
                      icon: Icons.directions_walk,
                      title: 'Q 版走路试播（内部）',
                      subtitle: 'P1 walk 批次：A/B 各左右 8 帧，只验证循环与尺寸',
                      value: const Text('8 帧 · 110ms'),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => const QWalkPreviewPage()),
                      ),
                    ),
                  ],
                ),
              // M3.2-A Mascot Lab：只在双角色内部预览开启的包里出现（与 Q 走路
              // 试播同一道门）。正式 Release 默认关闭，无设置入口。
              if (ref.watch(mascotDuoEnabledProvider))
                SettingsSection(
                  children: [
                    SettingsTile(
                      icon: Icons.science,
                      title: 'Mascot Lab（内部）',
                      subtitle: 'M3.2-A 实机基线与动作测试台：拖动/停靠 Trace、帧时间、导出',
                      value: const Text('只测量 · 不修体验'),
                      // The Lab page itself must not write this flag in
                      // initState/dispose: Riverpod forbids modifying a
                      // provider during a widget lifecycle (debug guard).
                      // The opener owns the flag instead — set on open,
                      // clear when the route pops. onTap is an event
                      // handler, the approved place to modify a provider.
                      onTap: () async {
                        ref.read(mascotLabActiveProvider.notifier).setActive(true);
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(builder: (_) => const MascotLabPage()),
                        );
                        ref.read(mascotLabActiveProvider.notifier).setActive(false);
                      },
                    ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 「让 AI 做一只宠物」: the skill word waits in a new conversation's composer;
  /// sending it, with a link or files, is the person's call.
  static void _makePet(BuildContext context) {
    final container = ProviderScope.containerOf(context, listen: false);
    Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
    final request = ComposeRequest(text: '/$petThemeSkillName ');
    if (container.read(uiModeProvider).web) {
      // The web home has no native composer: the page opens a new chat with it.
      container.read(webOpenProvider.notifier).request(const DshWebTarget(newSession: true), compose: request);
    } else {
      container.read(composeInboxProvider.notifier).push(request);
    }
  }

  /// Who made the chosen pet, as its pack says (docs/design/pets.md §9), and
  /// how to bring your own.
  static String _source(L10n l10n, String id, PetPack? pack) {
    final made = !isUserPet(id)
        ? l10n.botsPetSource
        : [?pack?.author, ?pack?.license].where((s) => s.trim().isNotEmpty).join(' · ');
    return [if (made.isNotEmpty) made, l10n.botsPetImportHint].join('\n');
  }

  static String _clock(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';
}
