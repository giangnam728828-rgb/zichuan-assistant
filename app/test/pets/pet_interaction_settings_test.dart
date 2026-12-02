// 互动设置区（A6，方案 §9）：设置页上的走动/随机互动/亲密动作开关与频率
// 档位真实写回偏好；关闭随机互动后，亲密动作与频率行随之收起。
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_sheets.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/ui/pets/pet_settings_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

void main() {
  final duo = diskPack('zichuan-duo');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(PetSheets.instance.clear);

  Future<ProviderContainer> page(WidgetTester tester) async {
    await warmSheets(tester, duo, [duo.animFor(PetStateName.idle)]);
    usePhoneView(tester);
    await tester.pumpWidget(
      testApp(
        const PetSettingsPage(),
        overrides: [
          broughtPetsOverride,
          petClockProvider.overrideWithValue(TestClock().call),
          petPackProvider.overrideWith((ref, id) async => diskPack(id)),
          petPrefsProvider.overrideWith(() => FixedPetPrefs(PetPrefs(loaded: true, packId: duo.id))),
        ],
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return ProviderScope.containerOf(tester.element(find.byType(PetSettingsPage)));
  }

  testWidgets('开关写回偏好：走动 / 随机互动 / 亲密动作', (tester) async {
    final container = await page(tester);
    expect(container.read(petPrefsProvider).wander, isTrue);

    await tester.ensureVisible(find.text('允许自由走动'));
    await tester.pump(); // ensureVisible 零时长跳滚：先落一帧再点。
    await tester.tap(find.text('允许自由走动'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(petPrefsProvider).wander, isFalse);

    await tester.ensureVisible(find.text('允许亲密动作'));
    await tester.pump();
    await tester.tap(find.text('允许亲密动作'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(petPrefsProvider).affection, isFalse);

    await tester.ensureVisible(find.text('允许随机互动'));
    await tester.pump();
    await tester.tap(find.text('允许随机互动'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(petPrefsProvider).playful, isFalse);
    // 随机互动关了，亲密动作与频率行收起（ExpandReveal 动画走完）。
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('允许亲密动作'), findsNothing);
    expect(find.text('随机互动频率'), findsNothing);
  });

  testWidgets('频率档位写回偏好', (tester) async {
    final container = await page(tester);
    expect(container.read(petPrefsProvider).idlePace, PetIdlePace.normal);
    await tester.ensureVisible(find.text('随机互动频率'));
    await tester.pump();
    await tester.tap(find.text('低频'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(petPrefsProvider).idlePace, PetIdlePace.calm);
    await tester.tap(find.text('高频'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(petPrefsProvider).idlePace, PetIdlePace.lively);
  });
}