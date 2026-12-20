// The dynamic 知川桌宠 pack: real state animations driven by the app's own
// state, click and drag reactions from the real gesture layer, and frame
// playback that obeys Reduced Motion, TickerMode and the app lifecycle.

import 'dart:math' as math;

import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_pack.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_sheets.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/pets/pet_sprite.dart';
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
  final box = pack.hitBoxFor(pack.animFor(PetStateName.idle));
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

Future<void> pumpStage(
  WidgetTester tester, {
  required PetPack pack,
  double position = 0.4,
  PetSize size = PetSize.medium,
}) async {
  usePhoneView(tester);
  await warmSheets(tester, pack);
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
  setUp(() => clock = TestClock());

  group('real state events drive the real animations', () {
    testWidgets('idle → thinking → working → success (once) → idle', (tester) async {
      await pumpStage(tester, pack: pack);
      expect(petLayer(tester).playing?.name, 'idle');

      // A real conversation thinking.
      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.thinking),
      );
      await tester.pump();
      await tester.pump();
      expect(petLayer(tester).playing?.name, 'thinking');

      // A real tool runs / the reply streams: working.
      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.working),
      );
      await tester.pump();
      await tester.pump();
      expect(petLayer(tester).playing?.name, 'working');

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
      expect(petLayer(tester).playing?.name, 'success', reason: 'done → attention → success');

      // One pass of success (5 × 125 ms = 625 ms), then the pet is idle again.
      clock.advance(const Duration(milliseconds: 625));
      await tester.pump(const Duration(milliseconds: 626));
      await tester.pump();
      expect(petLayer(tester).playing?.name, 'idle', reason: 'success plays once, then idle');

      // No state was left behind.
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.idle);
    });

    testWidgets('a failed turn shows error, and it returns to idle after its hold', (tester) async {
      await pumpStage(tester, pack: pack);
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
      expect(petLayer(tester).playing?.name, 'error');
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.error);

      clock.advance(const Duration(milliseconds: 4800));
      await tester.pump(const Duration(milliseconds: 4801));
      await tester.pump();
      expect(petLayer(tester).playing?.name, 'idle');
    });

    testWidgets('switching every state keeps the canvas, foot line, hit box and saved place still', (tester) async {
      await pumpStage(tester, pack: pack, position: 0.35);
      final canvas = petCanvas(tester);
      final saved = container.read(petPrefsProvider).position;
      final s = scaleOn(tester, pack);
      final body = bodyRect(tester, pack);

      void stillStable(String state) {
        expect(petCanvas(tester), canvas, reason: state);
        expect(container.read(petPrefsProvider).position, saved, reason: state);
        expect(bodyRect(tester, pack), body, reason: state);
        expect(petLayer(tester).playing?.name, state);
      }

      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.thinking),
      );
      await tester.pump();
      await tester.pump();
      stillStable('thinking');

      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.working),
      );
      await tester.pump();
      await tester.pump();
      stillStable('working');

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
      stillStable('error');
      expect((canvas.top + pack.baseline * s - body.bottom).abs(), lessThanOrEqualTo(0.5));
    });
  });

  group('click and drag', () {
    testWidgets('a tap plays click once and returns to idle', (tester) async {
      await pumpStage(tester, pack: pack);
      await tester.tapAt(bodyRect(tester, pack).center);
      await tester.pump();
      expect(petLayer(tester).playing?.name, 'click');
      // 4 × 143 ms = 572 ms, then back to the state animation.
      await tester.pump(const Duration(milliseconds: 600));
      expect(petLayer(tester).playing?.name, 'idle');
    });

    testWidgets('a drag plays drag_follow, never click, and returns to idle on release', (tester) async {
      await pumpStage(tester, pack: pack);
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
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
      await pumpStage(tester, pack: pack);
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
      await pumpStage(tester, pack: pack);
      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.thinking),
      );
      await tester.pump();
      await tester.pump();
      expect(petLayer(tester).playing?.name, 'thinking');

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
      expect(petLayer(tester).playing?.name, 'working', reason: 'release returns to the real task state');
    });

    testWidgets('a pointer cancel leaves drag_follow and saves nothing', (tester) async {
      await pumpStage(tester, pack: pack, position: 0.5);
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

  group('frame playback and lifecycle', () {
    testWidgets('idle plays 6 cells at 4 fps and loops', (tester) async {
      final anim = pack.animFor(PetStateName.idle);
      final sprite = await pumpSprite(tester, pack: pack, anim: anim);
      expect(sprite.shown?.name, 'idle');
      var frames = <int>[sprite.frame];
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 250));
        frames.add(sprite.frame);
      }
      // Six steps through a six-frame loop: walks 0..5 and wraps to 0.
      expect(frames.sublist(0, 6), [0, 1, 2, 3, 4, 5]);
      expect(frames.last, 0, reason: 'loop wraps back to the first cell');
    });

    testWidgets('success plays once and holds its last cell, then reports its end', (tester) async {
      var ended = 0;
      final anim = pack.animFor(PetStateName.attention);
      final sprite = await pumpSprite(tester, pack: pack, anim: anim, onEnd: () => ended++);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 125));
      }
      expect(sprite.frame, 4, reason: 'the last of five cells');
      await tester.pump(const Duration(milliseconds: 125));
      expect(sprite.frame, 4, reason: 'a one-shot holds its last frame');
      expect(ended, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(ended, 1, reason: 'it does not restart');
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
      expect(sprite.frame, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      for (final state in [AppLifecycleState.paused, AppLifecycleState.detached]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(minutes: 10));
      expect(sprite.frame, 1, reason: 'no catch-up while away');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));
      // Back at the frame it stopped on, at most one step on — not ten minutes' worth.
      expect(sprite.frame, 2);
    });

    testWidgets('paused by the stage: frozen', (tester) async {
      final sprite = await pumpSprite(tester, pack: pack, anim: pack.animFor(PetStateName.idle), paused: true);
      await tester.pump(const Duration(seconds: 2));
      expect(sprite.frame, 0);
    });

    testWidgets('only the idle clip breathes procedurally; another state does not', (tester) async {
      final idle = await pumpSprite(tester, pack: pack, anim: pack.animFor(PetStateName.idle));
      expect(idle.breathing, isTrue);
      final thinking = await pumpSprite(tester, pack: pack, anim: pack.animFor(PetStateName.thinking));
      await tester.pump(const Duration(milliseconds: 600));
      expect(thinking.breathing, isFalse, reason: 'real state frames carry their own motion');
      expect(thinking.breathScale, 1.0);
    });
  });
}
