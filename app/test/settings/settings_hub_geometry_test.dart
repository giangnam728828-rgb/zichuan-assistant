// The regrouped hub, measured: every card 16 from both screen edges, every
// group's icon discs in one column 16 inside the cards, titles in one column,
// group headings on the 24 line, rows 56 tall, the search capsule over the
// 当前配置 card on the same edges; every icon is the same 川青 square.

import 'dart:async';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/pets/pet_pack.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/common/search_capsule.dart';
import 'package:dsh_app/ui/pets/pet_settings_page.dart';
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:dsh_app/ui/settings/settings_widgets.dart';
import 'package:dsh_app/ui/shell/page_frame.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pets/pet_library_test.dart' show packJson;
import '../pets/support.dart' show FixedPetPrefs;
import '../phone/support.dart' show FixedActiveHost, FixedHosts;
import '../shell/golden_harness.dart';

const _tol = 0.6;
const _width = 390.0;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('B4 pet status', () {
    Future<ProviderContainer> showTile(WidgetTester tester, PetPrefs prefs, {Future<PetPack>? load}) async {
      final container = ProviderContainer(
        overrides: [
          petPrefsProvider.overrideWith(() => FixedPetPrefs(prefs)),
          petClockProvider.overrideWithValue(tester.binding.clock.now),
          petPackProvider.overrideWith((ref, id) {
            expect(id, prefs.packId);
            return load ?? Future.error(StateError('no pack'));
          }),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: PetEntryTile())),
        ),
      );
      expect(find.textContaining(prefs.packId), findsNothing);
      expect(find.bySemanticsLabel(RegExp('zichuan-mascot')), findsNothing);
      expect(container.read(petPrefsProvider), same(prefs));
      return container;
    }

    for (final (locale, mascot, none) in const [
      (AppLocale.zhCN, '知川桌宠', '不显示'),
      (AppLocale.en, 'Zichuan Mascot', 'None'),
    ]) {
      testWidgets('built-in name does not need an asset read ($locale)', (tester) async {
        final old = AppLocale.current;
        addTearDown(() => AppLocale.use(old));
        AppLocale.use(locale);
        final c = await showTile(tester, const PetPrefs(loaded: true));
        expect(find.text(mascot), findsOneWidget);
        expect(c.exists(petPackProvider(defaultPetId)), isFalse);
        await c.read(petPrefsProvider.notifier).setPack(noPetId);
        await tester.pump();
        expect(find.text(none), findsOneWidget);
        expect(find.text(mascot), findsNothing);
        expect(c.exists(petPackProvider(noPetId)), isFalse);
      });
    }

    testWidgets('temporary hiding expires without changing the selected pet', (tester) async {
      const duration = Duration(hours: 1);
      final prefs = PetPrefs(loaded: true, hiddenUntil: tester.binding.clock.now().add(duration));
      final c = await showTile(tester, prefs);
      expect(find.text('不显示'), findsOneWidget);
      await tester.pump(duration);
      await tester.pump();
      expect(find.text('知川桌宠'), findsOneWidget);
      expect(c.read(petPrefsProvider), same(prefs));
    });

    for (final name in ['小栗', 'user-cat', defaultPetId, null]) {
      testWidgets('imported pet pending then resolved: $name', (tester) async {
        const prefs = PetPrefs(packId: 'user-cat', loaded: true);
        final load = Completer<PetPack>();
        final c = await showTile(tester, prefs, load: load.future);
        expect(find.text('导入的宠物'), findsOneWidget);
        if (name == null) {
          load.completeError(StateError('missing pack'));
        } else {
          load.complete(PetPack.parse(packJson(id: prefs.packId, name: name)));
        }
        await tester.pumpAndSettle();
        expect(find.text(name == '小栗' ? '小栗' : '导入的宠物'), findsOneWidget);
        expect(find.textContaining(defaultPetId), findsNothing);
        expect(find.textContaining(prefs.packId), findsNothing);
        expect(c.read(petPrefsProvider), same(prefs));
      });
    }
  });

  testWidgets('six groups on one grid', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(_width * 2, 2600 * 2);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      goldenApp(
        home: const SettingsScreen(),
        brightness: Brightness.light,
        overrides: [
          activeHostProvider.overrideWith(() => FixedActiveHost(HostRef.local)),
          hostsProvider.overrideWith(FixedHosts.new),
          localRuntimeProvider.overrideWith(
            () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
          ),
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
        ],
      ),
    );
    await tester.pumpAndSettle();

    final sections = tester.widgetList<SettingsSection>(find.byType(SettingsSection)).toList();
    expect([for (final s in sections) s.title], ['模型与协作', '能力', '外观与交互', '主机与连接', '通用与帮助']);

    final page = tester.widget<AppPage>(find.byType(AppPage));
    expect(page.title, appL10n.commonSettings);
    expect(page.showBack, isFalse);
    expect(find.byTooltip(appL10n.commonBack), findsNothing);
    expect(find.bySemanticsLabel(appL10n.commonBack), findsNothing);
    expect(find.text('模型'), findsOneWidget);
    expect(find.descendant(of: find.byType(SettingsOverview), matching: find.text('模型')), findsOneWidget);
    expect(find.textContaining('zichuan-mascot'), findsNothing);
    expect(
      tester.getBottomLeft(find.byType(SettingsOverview)).dy,
      equals(tester.getTopLeft(find.byType(SettingsSection).first).dy),
    );
    final capsule = tester.getRect(find.byType(SearchCapsuleButton));
    for (final section in find.byType(SettingsSection).evaluate()) {
      final card = tester.getRect(
        find.descendant(of: find.byWidget(section.widget), matching: find.byType(GlassSurface)).first,
      );
      expect(card.left, moreOrLessEquals(16, epsilon: _tol));
      expect(_width - card.right, moreOrLessEquals(16, epsilon: _tol));
      expect(card.left, moreOrLessEquals(capsule.left, epsilon: _tol));
      expect(card.right, moreOrLessEquals(capsule.right, epsilon: _tol));
      final heading = (section.widget as SettingsSection).title!;
      expect(tester.getRect(find.text(heading)).left, moreOrLessEquals(24, epsilon: _tol), reason: heading);
    }

    // Every disc in one column, 16 in; every title in one column.
    for (final disc in find.byType(SettingsIcon).evaluate()) {
      expect(tester.getRect(find.byWidget(disc.widget)).left, moreOrLessEquals(32, epsilon: _tol));
    }
    for (final tile in tester.widgetList<SettingsTile>(find.byType(SettingsTile))) {
      final title = tile.title ?? tile.spot!.title(appL10n);
      // 当前配置卡里也写着「主机」「模型」：只在行的子树里找。
      final label = find.descendant(of: find.byWidget(tile), matching: find.text(title));
      final row = find.ancestor(of: label, matching: find.byType(ConstrainedBox)).first;
      expect(tester.getSize(row).height, SettingsMetrics.hubRowHeight, reason: title);
      expect(
        tester.getRect(label).left,
        moreOrLessEquals(16 + SettingsMetrics.textStart, epsilon: _tol),
        reason: title,
      );
    }
  });

  // B4 验收：系统字号 1.3 倍，浅色与深色都不溢出，整页能滚到底。
  for (final brightness in Brightness.values) {
    testWidgets('1.3x text scrolls to 关于 without overflow (${brightness.name})', (tester) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(_width * 2, 844 * 2);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        goldenApp(
          home: MediaQuery.withClampedTextScaling(
            minScaleFactor: 1.3,
            maxScaleFactor: 1.3,
            child: const SettingsScreen(),
          ),
          brightness: brightness,
          overrides: [
            activeHostProvider.overrideWith(() => FixedActiveHost(HostRef.local)),
            hostsProvider.overrideWith(FixedHosts.new),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
            ),
            settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -4000));
      await tester.pumpAndSettle();
      expect(find.text('关于知川助手'), findsOneWidget);
    });
  }
}
