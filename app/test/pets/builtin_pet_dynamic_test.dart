// The V2 知川桌宠 pack: twenty state animations driven by the app's own state,
// clicks and drags from the real gesture layer, continuous idle rotation, and
// frame playback that obeys reduced motion, TickerMode and the app lifecycle.

import 'dart:math' as math;

import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_pack.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_sheets.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/pets/pet_sprite.dart';
import 'package:dsh_app/ui/pets/pet_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

late TestClock clock;
late ProviderContainer container;

Future<PetPack> mascot() => PetPack.load(defaultPetId);

double scaleOn(WidgetTester tester, PetPack pack, [PetSize size = PetSize.medium]) =>
    petScale(pack, size, tester.view.devicePixelRatio);

Rect bodyRect(WidgetTester tester, PetPack pack) {
  final s = scaleOn(tester, pack);
  final box = pack.hitBoxFor(pack.animations['idle']!);
  final canvas = petCanvas(tester);
  return Rect.fromLTRB(
    canvas.left + box.left * s,
    canvas.top + box.top * s,
    canvas.left + box.right * s,
    canvas.top + math.min(box.bottom, pack.baseline) * s,
  );
}

void setSignals({PetFocus? focus, List<PetRun> runs = const [], List<PetPending> pending = const []}) {
  container
      .read(testSignalsProvider.notifier)
      .set(PetSignals(lastInteraction: clock.now, focus: focus, runs: runs, pending: pending));
}

/// The stage with the sheets a test actually draws warmed ahead (real decode).
Future<void> pumpStage(
  WidgetTester tester, {
  required PetPack pack,
  double position = 0.4,
  PetSize size = PetSize.medium,
  List<String> warm = const [],
}) async {
  usePhoneView(tester);
  await warmSheets(tester, pack, [pack.animFor(PetStateName.idle), for (final name in warm) pack.animations[name]!]);
  await tester.pumpWidget(
    testApp(
      const ChatBottomHarness(),
      overrides: [
        ...petOverrides(pack: pack, clock: clock, position: position, size: size),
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

Future<PetSpriteState> pumpSprite(
  WidgetTester tester, {
  required PetPack pack,
  required PetAnimation anim,
  bool reduced = false,
  bool tickerOn = true,
  bool paused = false,
  bool still = false,
  VoidCallback? onEnd,
}) async {
  await warmSheets(tester, pack, [anim]);
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: TickerMode(
          enabled: tickerOn,
          child: PetSprite(
            pack: pack,
            anim: anim,
            scale: petScale(pack, PetSize.medium, tester.view.devicePixelRatio),
            paused: paused,
            still: still,
            onEnd: onEnd,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return tester.state<PetSpriteState>(find.byType(PetSprite));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    PetSheets.instance.clear();
    PetSheets.enabled = false;
  });

  late PetPack pack;
  setUpAll(() async => pack = await mascot());
  setUp(() {
    clock = TestClock();
    PetLayer.random = math.Random(7);
  });

  group('real state events drive the real animations', () {
    testWidgets('idle → thinking → working → attention (success, full 1.66 s) → idle', (tester) async {
      await pumpStage(tester, pack: pack, warm: ['thinking', 'thinking_b_deep_pause', 'working', 'working_b_inspect']);
      expect(petLayer(tester).playing?.name, 'idle');
      expect(pack.minDisplay['attention'], 1800);
      expect(pack.autoReturn['attention'], 1800);
      expect(pack.animations['success']!.durationMs, 1660);
      expect(pack.animations['success']!.loop, isFalse);
      expect(pack.animations['success_b_gentle_relief']!.durationMs, 1494);

      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.thinking),
      );
      await tester.pump();
      await tester.pump();
      expect(petLayer(tester).playing?.name, anyOf('thinking', 'thinking_b_deep_pause'));

      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.working),
      );
      await tester.pump();
      await tester.pump();
      expect(petLayer(tester).playing?.name, anyOf('working', 'working_b_inspect'));

      // Workings hold their minDisplay (1 s) before stepping down to idle.
      setSignals();
      await tester.pump();
      clock.advance(const Duration(milliseconds: 1000));
      await tester.pump(const Duration(milliseconds: 1001));
      await tester.pump();
      expect(petLayer(tester).playing?.name, 'idle');

      container
          .read(petEventBusProvider)
          .add(
            PetEvent(
              kind: PetEventKind.done,
              host: HostRef.local,
              sessionId: 'a',
              key: 'turn',
              title: '修复登录重复提交',
              at: clock.now,
              bubble: false,
            ),
          );
      await tester.pump();
      // doneHold is 1.5 s before a finish celebrates.
      clock.advance(const Duration(milliseconds: 1500));
      await tester.pump(const Duration(milliseconds: 1501));
      await tester.pump();
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.attention);
      expect(petLayer(tester).playing?.name, anyOf('success', 'success_b_gentle_relief'));

      // 1.2 s in: still the finish, not cut back to idle (the old 625 ms did cut it).
      clock.advance(const Duration(milliseconds: 1200));
      await tester.pump(const Duration(milliseconds: 1201));
      await tester.pump();
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.attention);
      expect(petLayer(tester).playing?.name, anyOf('success', 'success_b_gentle_relief'));

      // After its 1.8 s hold the finish is over and the idle loop is back.
      clock.advance(const Duration(milliseconds: 601));
      await tester.pump(const Duration(milliseconds: 602));
      await tester.pump();
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.idle);
      expect(petLayer(tester).playing?.name, 'idle');
    });

    testWidgets('a failed turn: error plays 2 s and holds its last frame until cleared', (tester) async {
      await pumpStage(tester, pack: pack, warm: ['error', 'error_b_confused']);
      expect(pack.animations['error']!.durationMs, 2000);
      expect(pack.animations['error']!.loop, isFalse);
      container
          .read(petEventBusProvider)
          .add(
            PetEvent(
              kind: PetEventKind.failed,
              host: HostRef.local,
              sessionId: 'a',
              key: 'turn',
              title: '修复登录重复提交',
              at: clock.now,
              bubble: false,
            ),
          );
      await tester.pump();
      await tester.pump();
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.error);
      final shown = petLayer(tester).playing?.name;
      expect(shown, anyOf('error', 'error_b_confused'));

      // Past the 2 s animation: the error state is still here, holding the same pose.
      clock.advance(const Duration(milliseconds: 2200));
      await tester.pump(const Duration(milliseconds: 2201));
      await tester.pump();
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.error);
      expect(petLayer(tester).playing?.name, shown);

      // The reducer's 4.8 s autoReturn clears the real error state; then idle is back.
      clock.advance(const Duration(milliseconds: 2601));
      await tester.pump(const Duration(milliseconds: 2602));
      await tester.pump();
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.idle);
      expect(petLayer(tester).playing?.name, 'idle');
    });

    testWidgets('waking plays welcome once (1.494 s) and then returns to idle', (tester) async {
      await pumpStage(tester, pack: pack, warm: ['welcome']);
      expect(pack.animFor(PetStateName.waking).name, 'welcome');
      expect(pack.animations['welcome']!.loop, isFalse);
      expect(pack.wakeDuration, 1494);

      clock.advance(const Duration(seconds: 61));
      container.read(petMoodProvider(PetScope.global).notifier).refresh();
      await tester.pump();
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.sleeping);

      await tester.tapAt(bodyRect(tester, pack).center);
      container.read(petMoodProvider(PetScope.global).notifier).refresh();
      await tester.pump();
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.waking);
      expect(petLayer(tester).playing?.name, 'welcome');

      clock.advance(const Duration(milliseconds: 1494));
      container.read(petMoodProvider(PetScope.global).notifier).refresh();
      await tester.pump();
      await tester.pump();
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.idle);
      expect(petLayer(tester).playing?.name, 'idle');
    });

    testWidgets('switching every state keeps the canvas, foot line, hit box and saved place still', (tester) async {
      await pumpStage(tester, pack: pack, position: 0.35);
      final canvas = petCanvas(tester);
      final saved = container.read(petPrefsProvider).position;
      final s = scaleOn(tester, pack);
      final body = bodyRect(tester, pack);

      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.thinking),
      );
      await tester.pump();
      await tester.pump();
      expect(petCanvas(tester), canvas);
      expect(container.read(petPrefsProvider).position, saved);
      expect(bodyRect(tester, pack), body);
      expect(petLayer(tester).playing?.name, anyOf('thinking', 'thinking_b_deep_pause'));

      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.working),
      );
      await tester.pump();
      await tester.pump();
      expect(petCanvas(tester), canvas);
      expect(container.read(petPrefsProvider).position, saved);
      expect(bodyRect(tester, pack), body);
      expect(petLayer(tester).playing?.name, anyOf('working', 'working_b_inspect'));

      container
          .read(petEventBusProvider)
          .add(
            PetEvent(
              kind: PetEventKind.failed,
              host: HostRef.local,
              sessionId: 'a',
              key: 'turn',
              at: clock.now,
              bubble: false,
            ),
          );
      await tester.pump();
      await tester.pump();
      expect(petCanvas(tester), canvas);
      expect(container.read(petPrefsProvider).position, saved);
      expect(bodyRect(tester, pack), body);
      expect(petLayer(tester).playing?.name, anyOf('error', 'error_b_confused'));
      expect((canvas.top + pack.baseline * s - body.bottom).abs(), lessThanOrEqualTo(0.5));
    });
  });

  group('click and drag', () {
    testWidgets('a tap plays click once and returns to idle', (tester) async {
      await pumpStage(tester, pack: pack, warm: ['click', 'click_b_wink']);
      await tester.tapAt(bodyRect(tester, pack).center);
      await tester.pump();
      final name = petLayer(tester).playing?.name;
      expect(name, anyOf('click', 'click_b_wink'));
      // One pass (18×67 = 1206 ms / 16×83 = 1328 ms), then back to the state animation.
      await tester.pump(const Duration(milliseconds: 1400));
      expect(petLayer(tester).playing?.name, 'idle');
    });

    testWidgets('a drag plays drag_follow, never click, and returns to idle on release', (tester) async {
      await pumpStage(tester, pack: pack, warm: ['drag_follow', 'click', 'click_b_wink']);
      expect(petLayer(tester).playing?.name, 'idle');
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      // No click at panStart.
      expect(petLayer(tester).playing?.name, 'idle');
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(12, 0));
        await tester.pump();
      }
      expect(petLayer(tester).playing?.name, 'drag_follow');
      await gesture.up();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(petLayer(tester).playing?.name, 'idle', reason: 'no click after a drag');
    });

    testWidgets('fast drag starts at once and holds drag_follow to the left too', (tester) async {
      await pumpStage(tester, pack: pack, warm: ['drag_follow']);
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      await gesture.moveBy(const Offset(-70, 0));
      await tester.pump();
      expect(petLayer(tester).playing?.name, 'drag_follow');
      await gesture.up();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(petLayer(tester).playing?.name, 'idle');
    });

    testWidgets('dragging wins over thinking and working, and hands back to the state on release', (tester) async {
      await pumpStage(
        tester,
        pack: pack,
        warm: ['drag_follow', 'thinking', 'thinking_b_deep_pause', 'working', 'working_b_inspect'],
      );
      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.thinking),
      );
      await tester.pump();
      await tester.pump();
      expect(petLayer(tester).playing?.name, anyOf('thinking', 'thinking_b_deep_pause'));

      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await gesture.moveBy(const Offset(12, 0));
        await tester.pump();
      }
      expect(petLayer(tester).playing?.name, 'drag_follow');

      // The state moves to working mid-drag: the drag still holds the hand.
      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.working),
      );
      await tester.pump();
      await tester.pump();
      expect(petLayer(tester).playing?.name, 'drag_follow');

      await gesture.up();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        petLayer(tester).playing?.name,
        anyOf('working', 'working_b_inspect'),
        reason: 'release returns to the real task state',
      );
    });

    testWidgets('a pointer cancel leaves drag_follow and saves nothing', (tester) async {
      await pumpStage(tester, pack: pack, position: 0.5, warm: ['drag_follow']);
      final before = container.read(petPrefsProvider).position;
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(15, 0));
        await tester.pump();
      }
      expect(petLayer(tester).playing?.name, 'drag_follow');
      await gesture.cancel();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(container.read(petPrefsProvider).position, before);
      expect(petLayer(tester).playing?.name, 'idle');
    });
  });

  group('continuous idle rotation', () {
    testWidgets('every full loop hands over to another idle, never the same twice', (tester) async {
      await pumpStage(tester, pack: pack, warm: ['idle_b_double_blink', 'idle_c_daydream_sway']);
      expect(petLayer(tester).playing?.name, 'idle');
      // Still the first loop before its 4 s boundary.
      await tester.pump(const Duration(milliseconds: 3000));
      expect(petLayer(tester).playing?.name, 'idle');
      await tester.pump(const Duration(milliseconds: 1100));
      expect(petLayer(tester).playing?.name, anyOf('idle_b_double_blink', 'idle_c_daydream_sway'));

      var current = petLayer(tester).playing!.name;
      final seen = <String>['idle', current];
      final changes = <(int, String)>[];
      var elapsed = 0;
      for (var step = 1; step <= 200; step++) {
        await tester.pump(const Duration(milliseconds: 100));
        elapsed += 100;
        final name = petLayer(tester).playing!.name;
        if (name != current) {
          expect(name, isNot(seen.last), reason: 'no immediate repeat at $elapsed ms');
          changes.add((elapsed, name));
          seen.add(name);
          current = name;
        }
      }
      expect(seen.toSet(), {'idle', 'idle_b_double_blink', 'idle_c_daydream_sway'});
      expect(changes.length, greaterThanOrEqualTo(3));
      // Every change comes after a whole loop of the previous action (4 000 / 4 400 ms).
      for (var i = 1; i < changes.length; i++) {
        final delta = changes[i].$1 - changes[i - 1].$1;
        expect(
          delta,
          anyOf(inInclusiveRange(3900, 4000), inInclusiveRange(4300, 4400)),
          reason: 'change $i at ${changes[i].$1}',
        );
      }
      expect(seen.toSet(), {'idle', 'idle_b_double_blink', 'idle_c_daydream_sway'});
    });

    testWidgets('the rotation stops while a drag owns the pet and resumes after', (tester) async {
      await pumpStage(tester, pack: pack, warm: ['idle_b_double_blink', 'idle_c_daydream_sway', 'drag_follow']);
      await tester.pump(const Duration(milliseconds: 4010));
      expect(petLayer(tester).playing?.name, anyOf('idle_b_double_blink', 'idle_c_daydream_sway'));

      // Holding it pauses the idle rotation at the drag pose.
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump();
      expect(petLayer(tester).playing?.name, 'drag_follow');
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(petLayer(tester).playing?.name, 'idle', reason: 'restart from the neutral idle at rest');
    });
  });

  group('frame playback and lifecycle', () {
    testWidgets('idle plays 40 cells at 10 fps and loops', (tester) async {
      final anim = pack.animFor(PetStateName.idle);
      final sprite = await pumpSprite(tester, pack: pack, anim: anim);
      expect(sprite.shown?.name, 'idle');
      expect(sprite.frame, 0);
      for (var i = 1; i <= 39; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(sprite.frame, i);
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(sprite.frame, 0, reason: 'loop wraps back to the first cell');
    });

    testWidgets('success plays once (1.66 s) and holds its last cell, then reports its end', (tester) async {
      var ended = 0;
      final anim = pack.animations['success']!;
      final sprite = await pumpSprite(tester, pack: pack, anim: anim, onEnd: () => ended++);
      for (var i = 0; i < 19; i++) {
        await tester.pump(const Duration(milliseconds: 83));
      }
      expect(sprite.frame, 19, reason: 'the last of twenty cells');
      await tester.pump(const Duration(milliseconds: 83));
      expect(sprite.frame, 19, reason: 'a one-shot holds its last frame');
      expect(ended, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(ended, 1, reason: 'it does not restart');
    });

    testWidgets('error holds its last cell for as long as it is shown', (tester) async {
      var ended = 0;
      final anim = pack.animations['error']!;
      final sprite = await pumpSprite(tester, pack: pack, anim: anim, onEnd: () => ended++);
      for (var i = 0; i < 19; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(sprite.frame, 19);
      await tester.pump(const Duration(milliseconds: 100));
      expect(ended, 1);
      await tester.pump(const Duration(seconds: 5));
      expect(sprite.frame, 19, reason: 'still the last frame until the state changes');
      expect(ended, 1, reason: 'never replayed');
    });

    testWidgets('Reduce Motion: the first cell only, nothing moves', (tester) async {
      final sprite = await pumpSprite(tester, pack: pack, anim: pack.animFor(PetStateName.idle), reduced: true);
      await tester.pump(const Duration(seconds: 3));
      expect(sprite.frame, 0);
      expect(sprite.breathing, isFalse);
    });

    testWidgets('TickerMode off: no frames advance', (tester) async {
      final sprite = await pumpSprite(tester, pack: pack, anim: pack.animFor(PetStateName.idle), tickerOn: false);
      await tester.pump(const Duration(seconds: 2));
      expect(sprite.frame, 0);
    });

    testWidgets('hidden in the background: frozen, and no catch-up on return', (tester) async {
      final sprite = await pumpSprite(tester, pack: pack, anim: pack.animFor(PetStateName.idle));
      await tester.pump(const Duration(milliseconds: 250));
      expect(sprite.frame, 2);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      for (final state in [AppLifecycleState.paused, AppLifecycleState.detached]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(minutes: 10));
      expect(sprite.frame, 2, reason: 'no catch-up while away');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(sprite.frame, 3, reason: 'carries on from where it stopped');
    });

    testWidgets('paused by the stage: frozen', (tester) async {
      final sprite = await pumpSprite(tester, pack: pack, anim: pack.animFor(PetStateName.idle), paused: true);
      await tester.pump(const Duration(seconds: 2));
      expect(sprite.frame, 0);
    });
  });
}
