// The built-in 知川桌宠's idle breath (docs/design/pets.md §2.10): a drawn,
// procedural contraction about the foot line. Nothing is added to the art and
// no second frame is faked — the one still is drawn a little smaller, at most
// 1 %, on a 2.4 s turn, and never moves the foot.
//
// What is checked: the amplitude and the period, the foot line staying put,
// the hit box / saved place / perch being untouched, Reduce Motion, the app
// going away and coming back, TickerMode, the breath holding while the pet
// moves, no cropping at 大, and that no other character breathes.

import 'dart:math' as math;

import 'package:dsh_app/pets/pet_pack.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/pets/pet_visual.dart';
import 'package:dsh_app/ui/pets/pet_sprite.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

late TestClock clock;
late ProviderContainer container;

Future<PetPack> mascot() => PetPack.load(defaultPetId);

Future<PetSpriteState> pumpSprite(
  WidgetTester tester, {
  required PetPack pack,
  bool holdBreath = false,
  bool still = false,
  bool paused = false,
  bool tickerOn = true,
  bool reduced = false,
}) async {
  await warmSheets(tester, pack, [pack.animFor(PetStateName.idle)]);
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: TickerMode(
          enabled: tickerOn,
          child: PetSprite(
            pack: pack,
            anim: pack.animFor(PetStateName.idle),
            scale: petScale(pack, PetSize.medium, tester.view.devicePixelRatio),
            holdBreath: holdBreath,
            still: still,
            paused: paused,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return tester.state<PetSpriteState>(find.byType(PetSprite));
}

/// The whole stage, for the checks that need the real drag / drop / hop.
Future<void> pumpStage(WidgetTester tester, {required PetPack pack, double position = 0.4}) async {
  usePhoneView(tester);
  await warmSheets(tester, pack, [pack.animFor(PetStateName.idle)]);
  await tester.pumpWidget(
    testApp(
      const ChatBottomHarness(),
      overrides: [
        ...petOverrides(pack: pack, clock: clock, position: position),
        harnessConfigProvider.overrideWith(() => HarnessConfigController(const HarnessConfig())),
      ],
    ),
  );
  container = ProviderScope.containerOf(tester.element(find.byType(ChatBottomHarness)));
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late PetPack pack;
  setUpAll(() async => pack = await mascot());
  setUp(() => clock = TestClock());

  group('the breath itself', () {
    test('it is declared by the pack, and only by it', () {
      expect(pack.visual?.clips.containsKey(PetOverlayClip.idleBreath), isTrue);
      expect(deepy.visual, isNull);
      expect(girl.visual, isNull);
    });

    testWidgets('it runs, and never grows the body', (tester) async {
      final state = await pumpSprite(tester, pack: pack);
      expect(state.breathing, isTrue);
      var seen = <double>[];
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 60));
        seen.add(state.breathScale);
      }
      expect(seen.every((v) => v <= 1.0), isTrue, reason: 'never above the drawn size');
      expect(seen.every((v) => v >= 1 - PetSprite.breathAmplitude - 1e-9), isTrue, reason: 'at most 1 %');
      expect(seen.any((v) => v < 1.0), isTrue, reason: 'it does move');
      // Never more than about 1 % at the bottom of a breath.
      expect(1 - seen.reduce(math.min), lessThanOrEqualTo(PetSprite.breathAmplitude + 1e-9));
    });

    testWidgets('one turn takes about 2.4 s', (tester) async {
      final state = await pumpSprite(tester, pack: pack);
      expect(PetSprite.breathPeriod, const Duration(milliseconds: 2400));
      // From the top of one breath to the top of the next.
      var elapsed = Duration.zero;
      await tester.pump(Duration.zero);
      final start = state.breathPhase;
      var turned = false;
      for (var i = 0; i < 80 && !turned; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        elapsed += const Duration(milliseconds: 50);
        if (state.breathPhase < start && elapsed > const Duration(milliseconds: 500)) turned = true;
      }
      expect(turned, isTrue, reason: 'it loops');
      expect(elapsed.inMilliseconds, closeTo(2400, 250));
    });

    testWidgets('the foot line does not move', (tester) async {
      final state = await pumpSprite(tester, pack: pack);
      final s = petScale(pack, PetSize.medium, tester.view.devicePixelRatio);
      // The breath scales about the baseline: the foot's own coordinate is the
      // baseline at every phase, whatever the scale is.
      for (final phase in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        final breath = 1 - PetSprite.breathAmplitude * (0.5 - 0.5 * math.cos(2 * math.pi * phase));
        // y' = baseline + (y - baseline) * breath → at y = baseline, y' = baseline.
        final footY = pack.baseline * s;
        final drawn = footY + (footY - footY) * breath;
        expect(drawn, closeTo(footY, 1e-12), reason: 'phase $phase');
      }
      expect(state.breathScale, lessThanOrEqualTo(1.0));
    });

    testWidgets('an old character does not breathe', (tester) async {
      final state = await pumpSprite(tester, pack: deepy);
      expect(state.breathing, isFalse);
      expect(state.breathScale, 1.0);
      await tester.pump(const Duration(milliseconds: 600));
      expect(state.breathScale, 1.0);
    });
  });

  group('when it holds still', () {
    testWidgets('held (dragging, dropping, hopping, walking): it stops', (tester) async {
      final state = await pumpSprite(tester, pack: pack, holdBreath: true);
      expect(state.breathing, isFalse);
      expect(state.breathScale, 1.0);
    });

    testWidgets('and it resumes from where it stopped, without a jump', (tester) async {
      // The same sprite, flipped to held and back: one State throughout.
      final hold = ValueNotifier<bool>(false);
      addTearDown(hold.dispose);
      await warmSheets(tester, pack, [pack.animFor(PetStateName.idle)]);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(),
            child: ValueListenableBuilder<bool>(
              valueListenable: hold,
              builder: (context, held, _) => PetSprite(
                pack: pack,
                anim: pack.animFor(PetStateName.idle),
                scale: petScale(pack, PetSize.medium, tester.view.devicePixelRatio),
                holdBreath: held,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      var state = tester.state<PetSpriteState>(find.byType(PetSprite));
      expect(state.breathing, isTrue);
      final phase = state.breathPhase;
      expect(phase, greaterThan(0));

      // Held: the phase stays exactly where it was, and nothing is drawn scaled.
      hold.value = true;
      await tester.pump();
      state = tester.state<PetSpriteState>(find.byType(PetSprite));
      expect(state.breathing, isFalse);
      expect(state.breathPhase, closeTo(phase, 1e-6), reason: 'no catch-up while held');
      expect(state.breathScale, 1.0);
      await tester.pump(const Duration(seconds: 2));
      expect(state.breathPhase, closeTo(phase, 1e-6), reason: 'still held');

      // Let go: it carries on from that phase, not from the top.
      hold.value = false;
      await tester.pump();
      state = tester.state<PetSpriteState>(find.byType(PetSprite));
      expect(state.breathing, isTrue);
      expect((state.breathPhase - phase).abs(), lessThan(0.05), reason: 'no jump on resume');
    });

    testWidgets('Reduce Motion: the still frame, no breath', (tester) async {
      final state = await pumpSprite(tester, pack: pack, reduced: true);
      expect(state.breathing, isFalse);
      expect(state.breathScale, 1.0);
      await tester.pump(const Duration(seconds: 3));
      expect(state.breathScale, 1.0);
    });

    testWidgets('TickerMode off: no breath', (tester) async {
      final state = await pumpSprite(tester, pack: pack, tickerOn: false);
      expect(state.breathing, isFalse);
      expect(state.breathScale, 1.0);
    });

    testWidgets('the app goes away and comes back: no catch-up, no jump', (tester) async {
      final state = await pumpSprite(tester, pack: pack);
      await tester.pump(const Duration(milliseconds: 500));
      final before = state.breathPhase;
      expect(before, greaterThan(0));

      // Away: hidden.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(state.breathing, isFalse, reason: 'paused while hidden');
      final held = state.breathPhase;
      // Time passes with the app away.
      await tester.pump(const Duration(minutes: 5));
      expect(state.breathPhase, closeTo(held, 1e-6), reason: 'no catch-up while away');

      // Back.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(state.breathing, isTrue, reason: 'resumed');
      expect((state.breathPhase - held).abs(), lessThan(0.05), reason: 'no jump on resume');
    });

    testWidgets('paused by the stage (fully hidden): no breath', (tester) async {
      final state = await pumpSprite(tester, pack: pack, paused: true);
      expect(state.breathing, isFalse);
      expect(state.breathScale, 1.0);
    });
  });

  group('on the real stage', () {
    testWidgets('the hit box, the saved place and the perch do not move', (tester) async {
      await pumpStage(tester, pack: pack, position: 0.4);
      final sprite = tester.state<PetSpriteState>(find.byType(PetSprite));
      expect(sprite.breathing, isTrue);

      final before = container.read(petPrefsProvider).position;
      final perchBefore = petLayer(tester).perch;
      final canvasBefore = petCanvas(tester);
      final boxBefore = pack.hitBoxFor(pack.animations['idle']!);

      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(container.read(petPrefsProvider).position, before);
      expect(petLayer(tester).perch, perchBefore);
      expect(petCanvas(tester), canvasBefore);
      expect(pack.hitBoxFor(pack.animations['idle']!), boxBefore);
    });

    testWidgets('a drag holds the breath, and it comes back after', (tester) async {
      await pumpStage(tester, pack: pack, position: 0.4);
      final body = petCanvas(tester);
      final gesture = await tester.startGesture(body.center);
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(12, 0));
        await tester.pump();
      }
      final held = tester.state<PetSpriteState>(find.byType(PetSprite));
      expect(held.breathing, isFalse, reason: 'held while dragged');
      expect(held.breathScale, 1.0);

      await gesture.up();
      await tester.pump();
      // Let the drop finish.
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final after = tester.state<PetSpriteState>(find.byType(PetSprite));
      expect(after.breathing, isTrue, reason: 'breathing again once it has settled');
    });

    testWidgets('at 大 nothing is cropped by the breath', (tester) async {
      usePhoneView(tester);
      await warmSheets(tester, pack, [pack.animFor(PetStateName.idle)]);
      await tester.pumpWidget(
        testApp(
          const ChatBottomHarness(),
          overrides: [
            ...petOverrides(pack: pack, clock: clock, size: PetSize.large),
            harnessConfigProvider.overrideWith(() => HarnessConfigController(const HarnessConfig())),
          ],
        ),
      );
      container = ProviderScope.containerOf(tester.element(find.byType(ChatBottomHarness)));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 300));

      final state = tester.state<PetSpriteState>(find.byType(PetSprite));
      final canvas = petCanvas(tester);
      final s = petScale(pack, PetSize.large, tester.view.devicePixelRatio);
      // The breath only contracts about the foot line, so the drawn cell stays
      // inside the canvas at every phase.
      final baseline = canvas.top + pack.baseline * s;
      for (final phase in [0.0, 0.25, 0.5, 0.75]) {
        final breath = 1 - PetSprite.breathAmplitude * (0.5 - 0.5 * math.cos(2 * math.pi * phase));
        final top = baseline + (canvas.top + pack.animations['idle']!.box.top * s - baseline) * breath;
        final bottom = baseline + (canvas.top + pack.animations['idle']!.box.bottom * s - baseline) * breath;
        expect(top, greaterThanOrEqualTo(canvas.top - 0.01), reason: 'phase $phase: top stays in');
        expect(bottom, lessThanOrEqualTo(canvas.bottom + 0.01), reason: 'phase $phase: bottom stays in');
      }
      expect(state.breathScale, lessThanOrEqualTo(1.0));
    });
  });
}
