// 知川双子在聊天页的舞台行为（A2）：宽幅双人画布站在输入框上沿、
// 键盘上升逐帧贴合、点击穿透到输入框、真实运行状态驱动动作切换。
import 'dart:math' as math;

import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_sheets.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/pets/pet_perch.dart';
import 'package:dsh_app/ui/pets/pet_sprite.dart';
import 'package:dsh_app/ui/pets/pet_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

late TestClock clock;
late ProviderContainer container;
final duo = diskPack('zichuan-duo');

Future<void> pumpDuo(
  WidgetTester tester, {
  PetSize size = PetSize.large,
  HarnessConfig config = const HarnessConfig(),
  VoidCallback? onComposerTap,
  Iterable<String> warm = const [],
}) async {
  usePhoneView(tester);
  await warmSheets(tester, duo, [duo.animFor(PetStateName.idle), for (final n in warm) duo.animations[n]!]);
  await tester.pumpWidget(
    testApp(
      ChatBottomHarness(onComposerTap: onComposerTap),
      overrides: [
        ...petOverrides(pack: duo, clock: clock, size: size),
        harnessConfigProvider.overrideWith(() => HarnessConfigController(config)),
      ],
    ),
  );
  container = ProviderScope.containerOf(tester.element(find.byType(ChatBottomHarness)));
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 300));
}

Rect composerRect(WidgetTester tester) => tester.getRect(find.byType(Composer));

double footY(WidgetTester tester, PetSize size) =>
    petCanvas(tester).top + duo.baseline * petScaleOn(tester, duo, size);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    clock = TestClock();
    PetLayer.random = math.Random(7);
  });
  tearDown(PetSheets.instance.clear);

  testWidgets('双人站在输入框上沿，身份是 zichuan-duo', (tester) async {
    await pumpDuo(tester);
    expect(petLayer(tester).perch, PerchKind.composer);
    expect((footY(tester, PetSize.large) - composerRect(tester).top).abs(), lessThanOrEqualTo(0.5));
    final sprite = tester.widget<PetSprite>(find.byType(PetSprite));
    expect(sprite.pack.id, 'zichuan-duo');
    expect(sprite.anim.name, 'idle');
    expect(container.read(petLayerShownProvider), isTrue);
  });

  testWidgets('键盘逐帧上升：脚线始终贴着输入框上沿', (tester) async {
    await pumpDuo(tester);
    for (var inset = 0.0; inset <= 320; inset += 40) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset * tester.view.devicePixelRatio);
      await tester.pump();
      expect((footY(tester, PetSize.large) - composerRect(tester).top).abs(), lessThanOrEqualTo(0.5),
          reason: 'inset $inset');
    }
    tester.view.resetViewInsets();
  });

  testWidgets('点输入框：事件穿透，不被角色挡住', (tester) async {
    var taps = 0;
    await pumpDuo(tester, onComposerTap: () => taps++);
    final composer = composerRect(tester);
    // 脚线下方 3px、远离默认站位（1/4 处）与右端按钮：落在输入框本体。
    await tester.tapAt(Offset(composer.left + composer.width * 0.75, composer.top + 3));
    await tester.pump(const Duration(milliseconds: 500));
    expect(taps, 1);
  });

  testWidgets('运行状态驱动动作：thinking → think，working → work，回到 idle', (tester) async {
    await pumpDuo(tester, warm: ['think', 'work']);
    expect(petLayer(tester).playing!.name, 'idle');

    container.read(testSignalsProvider.notifier).set(PetSignals(
          focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.thinking),
          runs: [const PetRun(HostRef.local, 'a')],
          lastInteraction: clock.now,
        ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(petLayer(tester).playing!.name, 'think');

    container.read(testSignalsProvider.notifier).set(PetSignals(
          focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.working),
          runs: [const PetRun(HostRef.local, 'a')],
          lastInteraction: clock.now,
        ));
    await tester.pump();
    clock.advance(const Duration(milliseconds: 1100));
    await tester.pump(const Duration(milliseconds: 1100));
    expect(petLayer(tester).playing!.name, 'work');

    container.read(testSignalsProvider.notifier).set(PetSignals(lastInteraction: clock.now));
    await tester.pump();
    clock.advance(const Duration(milliseconds: 1100));
    await tester.pump(const Duration(milliseconds: 1100));
    expect(petLayer(tester).playing!.name, 'idle');
  });

  testWidgets('运行条出现：双人跳上去，宽画布仍在两端之内', (tester) async {
    await pumpDuo(tester, config: const HarnessConfig(strip: true));
    expect(petLayer(tester).perch, PerchKind.strip);
    final strip = tester.getRect(find.byKey(const ValueKey('strip')));
    expect((footY(tester, PetSize.large) - strip.top).abs(), lessThanOrEqualTo(0.5));
    final canvas = petCanvas(tester);
    final s = petScaleOn(tester, duo, PetSize.large);
    expect(canvas.left + duo.contentBox.right * s, lessThanOrEqualTo(strip.right + 0.5));
    expect(canvas.left + duo.contentBox.left * s, greaterThanOrEqualTo(strip.left - 0.5));
  });
}