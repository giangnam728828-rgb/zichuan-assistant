// 知川双子的互动行为（A5，方案 §4.2/§4.3/§9）：随机互动只在闲置触发、
// 同一动作不连续播放、走动/随机互动/亲密动作可分别关闭、频率档位生效。
import 'dart:math' as math;

import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_sheets.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/pets/pet_stage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

late TestClock clock;
late ProviderContainer container;
final duo = diskPack('zichuan-duo');

/// The random idle pool's animation names (what an idle extra may play).
final poolNames = {for (final e in duo.idlePool) e.anim};

Future<void> pumpDuo(WidgetTester tester) async {
  usePhoneView(tester);
  await warmSheets(tester, duo, [
    duo.animFor(PetStateName.idle),
    for (final n in poolNames) duo.animations[n]!,
    duo.animations['walk']!,
  ]);
  await tester.pumpWidget(
    testApp(
      const ChatBottomHarness(),
      overrides: petOverrides(pack: duo, clock: clock),
    ),
  );
  container = ProviderScope.containerOf(tester.element(find.byType(ChatBottomHarness)));
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 300));
}

/// Pumps [seconds] one second at a time, keeping the pet awake (a touch every
/// 30s) and collecting each idle extra as it starts: (name, second).
Future<List<(String, int)>> idleExtras(WidgetTester tester, int seconds) async {
  final plays = <(String, int)>[];
  var inExtra = false;
  for (var i = 0; i < seconds; i++) {
    await tester.pump(const Duration(seconds: 1));
    clock.advance(const Duration(seconds: 1));
    if (i % 30 == 0) container.read(petInteractionProvider.notifier).touch();
    final name = petLayer(tester).playing?.name;
    final isExtra = !petLayer(tester).walking && name != null && poolNames.contains(name);
    if (isExtra && !inExtra) plays.add((name, i));
    inExtra = isExtra;
  }
  return plays;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    clock = TestClock();
    PetLayer.random = math.Random(7);
  });
  tearDown(PetSheets.instance.clear);

  test('pack.json 声明亲密动作：拥抱与轻吻', () {
    expect(duo.intimate, {'pair-hug', 'pair-kiss'});
    expect(duo.intimate.every(poolNames.contains), isTrue, reason: '亲密动作应来自随机池');
  });

  testWidgets('随机互动只在闲置播放，同一动作不连续出现', (tester) async {
    await pumpDuo(tester);
    await container.read(petPrefsProvider.notifier).setIdlePace(PetIdlePace.lively);
    await tester.pump();
    final plays = await idleExtras(tester, 400);
    expect(plays.length, greaterThanOrEqualTo(3), reason: '400s 内至少 3 次闲置互动');
    for (var i = 1; i < plays.length; i++) {
      expect(plays[i].$1, isNot(plays[i - 1].$1), reason: '去重：不连续播放同一个动作');
      expect(plays[i].$2 - plays[i - 1].$2, greaterThanOrEqualTo(20), reason: '冷却：两次互动至少间隔 20s');
    }
  });

  testWidgets('忙碌中不插入随机互动：thinking 全程保持 think', (tester) async {
    await pumpDuo(tester);
    await container.read(petPrefsProvider.notifier).setIdlePace(PetIdlePace.lively);
    container.read(testSignalsProvider.notifier).set(PetSignals(
          focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.thinking),
          runs: [const PetRun(HostRef.local, 'a')],
          lastInteraction: clock.now,
        ));
    await tester.pump();
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(seconds: 1));
      clock.advance(const Duration(seconds: 1));
      expect(petLayer(tester).playing!.name, 'think', reason: 'second $i');
    }
  });

  testWidgets('关闭随机互动：闲置小动作完全不播', (tester) async {
    await pumpDuo(tester);
    await container.read(petPrefsProvider.notifier).setIdlePace(PetIdlePace.lively);
    await container.read(petPrefsProvider.notifier).setPlayful(false);
    await tester.pump();
    expect(await idleExtras(tester, 300), isEmpty);
  });

  testWidgets('关闭亲密动作：拥抱与轻吻退出随机池，其余照常', (tester) async {
    await pumpDuo(tester);
    await container.read(petPrefsProvider.notifier).setIdlePace(PetIdlePace.lively);
    await container.read(petPrefsProvider.notifier).setAffection(false);
    await tester.pump();
    final plays = await idleExtras(tester, 500);
    expect(plays.length, greaterThanOrEqualTo(4));
    expect(plays.map((p) => p.$1).toSet().intersection(duo.intimate), isEmpty);
  });

  testWidgets('关闭自由走动：一直站在原地', (tester) async {
    await pumpDuo(tester);
    await container.read(petPrefsProvider.notifier).setWander(false);
    await tester.pump();
    for (var i = 0; i < 360; i++) {
      await tester.pump(const Duration(seconds: 1));
      clock.advance(const Duration(seconds: 1));
      if (i % 30 == 0) container.read(petInteractionProvider.notifier).touch();
      expect(petLayer(tester).walking, isFalse, reason: 'second $i');
    }
  });

  testWidgets('频率「少」：90s 内绝不触发（基准 45s ×2）', (tester) async {
    await pumpDuo(tester);
    await container.read(petPrefsProvider.notifier).setIdlePace(PetIdlePace.calm);
    await tester.pump();
    expect(await idleExtras(tester, 89), isEmpty);
  });
}