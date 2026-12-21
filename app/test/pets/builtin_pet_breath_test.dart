// The built-in 知川桌宠's V2 idle and its original procedural breath:
// V2 idles are real 40-frame images, so the drawn 1 % contraction from the
// single-still days stays off (`breathing` false) — the art carries its own
// breathing. What is checked here: the old procedural breath is not layered
// on top, the idle frames play, and playback obeys Reduce Motion, TickerMode,
// the app lifecycle and the stage's pause without moving the foot, hit box or
// saved place.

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

/// The whole stage, for the checks that need the real perch and drag.
Future<void> pumpStage(WidgetTester tester, {required PetPack pack, double position = 0.4}) async {
  usePhoneView(tester);
  await warmSheets(tester, pack, [
    pack.animFor(PetStateName.idle),
    pack.reaction('drag') ?? pack.animFor(PetStateName.idle),
  ]);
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

  group('V2 idle replaces the procedural breath', () {
    test('the clip is declared, the art is multi-frame, old characters stay out', () {
      expect(pack.visual?.clips.containsKey(PetOverlayClip.idleBreath), isTrue);
      expect(pack.animFor(PetStateName.idle).frames, hasLength(39));
      expect(deepy.visual, isNull);
      expect(girl.visual, isNull);
      expect(girl.visual, isNull);
    });

    testWidgets('the procedural contraction stays off; real frames carry the motion', (tester) async {
      final state = await pumpSprite(tester, pack: pack);
      expect(state.breathing, isFalse);
      expect(state.breathScale, 1.0);
      final frames = <int>[state.frame];
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        frames.add(state.frame);
        expect(state.breathScale, 1.0);
      }
      expect(frames, [for (var i = 0; i <= 8; i++) i]);
    });

    testWidgets('the idle loops through all 39 cells (3.9 s per cycle) without a procedural scale', (tester) async {
      final state = await pumpSprite(tester, pack: pack);
      final anim = pack.animFor(PetStateName.idle);
      expect(anim.durationMs, 3900);
      // Walk one full cycle in 100 ms steps; the 39th step wraps to cell 0.
      for (var i = 0; i < 38; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(state.frame, 38);
      await tester.pump(const Duration(milliseconds: 100));
      expect(state.frame, 0, reason: 'one full loop wraps at 3.9 s');
      expect(state.breathing, isFalse);
    });
  });

  group('when it holds still', () {
    testWidgets('Reduce Motion: the first frame only, nothing moves', (tester) async {
      final state = await pumpSprite(tester, pack: pack, reduced: true);
      expect(state.breathing, isFalse);
      expect(state.breathScale, 1.0);
      await tester.pump(const Duration(seconds: 3));
      expect(state.frame, 0);
      expect(state.breathScale, 1.0);
    });

    testWidgets('TickerMode off: no frame advances', (tester) async {
      final state = await pumpSprite(tester, pack: pack, tickerOn: false);
      expect(state.breathing, isFalse);
      await tester.pump(const Duration(seconds: 2));
      expect(state.frame, 0);
    });

    testWidgets('hidden in the background: frozen, and no catch-up on return', (tester) async {
      final state = await pumpSprite(tester, pack: pack);
      await tester.pump(const Duration(milliseconds: 250));
      expect(state.frame, 3);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      for (final s in [AppLifecycleState.paused, AppLifecycleState.detached]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump(const Duration(minutes: 5));
      expect(state.frame, 3, reason: 'no catch-up while away');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(state.frame, 4);
    });

    testWidgets('paused by the stage (fully hidden): frozen', (tester) async {
      final state = await pumpSprite(tester, pack: pack, paused: true);
      expect(state.breathing, isFalse);
      await tester.pump(const Duration(seconds: 2));
      expect(state.frame, 0);
    });

    testWidgets('an old character does not get a procedural breath', (tester) async {
      final state = await pumpSprite(tester, pack: deepy);
      expect(state.breathing, isFalse);
      expect(state.breathScale, 1.0);
      await tester.pump(const Duration(milliseconds: 600));
      expect(state.breathScale, 1.0);
    });
  });

  group('on the real stage', () {
    testWidgets('the idle rotation starts on the primary, loops full frames, and leaves the place alone', (
      tester,
    ) async {
      await pumpStage(tester, pack: pack, position: 0.4);
      final sprite = tester.state<PetSpriteState>(find.byType(PetSprite));
      expect(sprite.breathing, isFalse);
      expect(petLayer(tester).playing?.name, 'idle_breath_blink');

      final before = container.read(petPrefsProvider).position;
      final perchBefore = petLayer(tester).perch;
      final canvasBefore = petCanvas(tester);
      final boxBefore = pack.hitBoxFor(pack.animations['idle_breath_blink']!);

      // Through one full idle loop (3.9 s): frame 0 → 38 → 0, nothing moved.
      for (var i = 0; i < 39; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(sprite.frame, 0);
      expect(container.read(petPrefsProvider).position, before);
      expect(petLayer(tester).perch, perchBefore);
      expect(petCanvas(tester), canvasBefore);
      expect(pack.hitBoxFor(pack.animations['idle_breath_blink']!), boxBefore);
    });

    testWidgets('a drag plays drag_follow, then returns to the idle loop at rest', (tester) async {
      await pumpStage(tester, pack: pack, position: 0.4);
      final body = petCanvas(tester);
      final gesture = await tester.startGesture(body.center);
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(12, 0));
        await tester.pump();
      }
      expect(petLayer(tester).playing?.name, 'drag_follow_right');
      final held = tester.state<PetSpriteState>(find.byType(PetSprite));
      expect(held.breathing, isFalse);
      expect(held.breathScale, 1.0);

      await gesture.up();
      await tester.pump();
      for (var droplet = 0; droplet < 12; droplet++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(petLayer(tester).playing?.name, 'idle_breath_blink');
    });
  });
}
