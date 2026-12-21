// The V3 mascot pack (24 clips): state transitions, rotation pools, the
// success chain, drag direction, continuous idle and frame playback.

import 'dart:math' as math;

import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_pack.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_sheets.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/pets/pet_drag_direction.dart';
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

/// A random source fixed to one double and one index: 0.99 never rolls a bonus
/// and picks the last weighted candidate; 0.0 always rolls a bonus and the first.
class FixedRandom implements math.Random {
  FixedRandom({this.value = 0.99, this.index = 0});

  final double value;
  final int index;

  @override
  double nextDouble() => value;

  @override
  int nextInt(int max) => max <= 0 ? 0 : index % max;

  @override
  bool nextBool() => false;
}

Future<void> pumpStage(
  WidgetTester tester, {
  required PetPack pack,
  double position = 0.4,
  PetSize size = PetSize.medium,
  List<String> warm = const [],
}) async {
  usePhoneView(tester);
  await warmSheets(tester, pack, [pack.animFor(PetStateName.idle), for (final n in warm) pack.animations[n]!]);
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

/// Lets the post-frame state callback and its rebuild happen.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

/// Advances the test clock and the fake-async timers together.
Future<void> advance(WidgetTester tester, int ms) async {
  clock.advance(Duration(milliseconds: ms));
  await tester.pump(Duration(milliseconds: ms));
  await tester.pump(const Duration(milliseconds: 3));
  await tester.pump();
}

String nameOf(WidgetTester tester) => petLayer(tester).playing?.name ?? 'none';

const thinkingNames = ['thinking_cheek_focus', 'thinking_look_up', 'thinking_side_glance', 'thinking_deep_pause'];
const workingNames = ['working_tablet_type', 'working_tablet_review'];
const idleNames = ['idle_breath_blink', 'idle_look_around', 'idle_soft_sway'];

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
    PetLayer.random = FixedRandom();
  });

  group('state director', () {
    testWidgets('idle -> transition -> thinking -> boundary -> transition -> working -> success chain', (tester) async {
      await pumpStage(tester, pack: pack);
      PetLayer.random = FixedRandom();
      expect(nameOf(tester), 'idle_breath_blink');
      expect(pack.animations['trans_idle_to_thinking']!.durationMs, 1232);
      expect(pack.animations['trans_thinking_to_working']!.durationMs, 1232);
      expect(pack.animations['trans_working_to_success']!.durationMs, 1232);
      expect(pack.animations['success_celebrate']!.durationMs, 2075);
      expect(pack.animations['success_small_nod']!.durationMs, 2075);
      expect(pack.minDisplay['attention'], 8600);
      expect(pack.autoReturn['attention'], 8600);

      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.thinking),
      );
      await settle(tester);
      expect(nameOf(tester), 'trans_idle_to_thinking');

      await advance(tester, 1232);
      expect(nameOf(tester), anyOf(thinkingNames));
      final thinkingStarted = nameOf(tester);

      // working arrives mid-loop: the thinking loop finishes at its neutral pose first.
      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.working),
      );
      await settle(tester);
      expect(nameOf(tester), thinkingStarted, reason: 'waits for the loop boundary');
      await advance(tester, 3700);
      expect(nameOf(tester), thinkingStarted);
      await advance(tester, 120);
      expect(nameOf(tester), 'trans_thinking_to_working');

      await advance(tester, 1232);
      expect(nameOf(tester), anyOf(workingNames));
    });

    testWidgets('success waits for working boundary, plays the full chain, and holds 8600 ms', (tester) async {
      await pumpStage(tester, pack: pack);
      PetLayer.random = FixedRandom();
      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'b', activity: PetActivity.working),
      );
      await settle(tester);
      expect(nameOf(tester), anyOf(workingNames));
      final workingStarted = nameOf(tester);

      container
          .read(petEventBusProvider)
          .add(
            PetEvent(
              kind: PetEventKind.done,
              host: HostRef.local,
              sessionId: 'a',
              key: 'turn',
              title: 'ok',
              at: clock.now,
              bubble: false,
            ),
          );
      await tester.pump();
      clock.advance(const Duration(milliseconds: 1400));
      await tester.pump(const Duration(milliseconds: 1401));
      expect(container.read(petScopedStateProvider(PetScope.global)).state, isNot(PetStateName.attention));
      clock.advance(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 151));
      await tester.pump();
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.attention);
      expect(nameOf(tester), workingStarted, reason: 'waits for the working loop boundary');
      await advance(tester, 1130);
      expect(nameOf(tester), workingStarted);
      await advance(tester, 60);
      expect(nameOf(tester), 'trans_working_to_success');
      await advance(tester, 1232);
      expect(nameOf(tester), 'success_celebrate');
      await advance(tester, 2075);
      expect(nameOf(tester), 'success_small_nod');
      await advance(tester, 2075);
      expect(nameOf(tester), 'success_small_nod');
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.attention);
      // attention needs 8600 ms from its entry (working set at t=0).
      await advance(tester, 1700);
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.attention);
      await advance(tester, 400);
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.working);
      expect(nameOf(tester), anyOf(workingNames));
    });

    testWidgets('attention from idle skips the working transition and plays the chain only', (tester) async {
      await pumpStage(tester, pack: pack);
      PetLayer.random = FixedRandom();
      container
          .read(petEventBusProvider)
          .add(
            PetEvent(
              kind: PetEventKind.done,
              host: HostRef.local,
              sessionId: 'a',
              key: 'turn',
              at: clock.now,
              bubble: false,
            ),
          );
      await tester.pump();
      await advance(tester, 1500);
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.attention);
      expect(nameOf(tester), 'success_celebrate', reason: 'no trans_working_to_success from a standing pose');
      await advance(tester, 2075);
      expect(nameOf(tester), 'success_small_nod');
      await advance(tester, 2075);
      expect(nameOf(tester), 'success_small_nod');
      await advance(tester, 3000);
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.attention);
    });

    testWidgets('error plays one 2075 ms reaction, holds its last frame, and clears to idle', (tester) async {
      await pumpStage(tester, pack: pack);
      PetLayer.random = FixedRandom();
      expect(pack.animations['error_oops']!.durationMs, 2075);
      expect(pack.animations['error_oops']!.loop, isFalse);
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
      await settle(tester);
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.error);
      final shown = nameOf(tester);
      expect(shown, 'error_oops');
      await advance(tester, 2200);
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.error);
      expect(nameOf(tester), shown, reason: 'holds the last frame until the state clears');
      await advance(tester, 2601);
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.idle);
      expect(nameOf(tester), 'idle_breath_blink');
    });

    testWidgets('waking plays wake_up_stretch once (2490 ms) and returns to idle', (tester) async {
      await pumpStage(tester, pack: pack);
      expect(pack.animFor(PetStateName.waking).name, 'wake_up_stretch');
      expect(pack.animations['wake_up_stretch']!.loop, isFalse);
      expect(pack.wakeDuration, 2490);
      clock.advance(const Duration(seconds: 61));
      container.read(petMoodProvider(PetScope.global).notifier).refresh();
      await tester.pump();
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.sleeping);
      await tester.tapAt(bodyRect(tester, pack).center);
      container.read(petMoodProvider(PetScope.global).notifier).refresh();
      await settle(tester);
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.waking);
      expect(nameOf(tester), 'wake_up_stretch');
      await advance(tester, 2490);
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.idle);
      expect(nameOf(tester), 'idle_breath_blink');
    });

    testWidgets('switching states keeps canvas, foot line and saved place still', (tester) async {
      await pumpStage(tester, pack: pack, position: 0.35);
      final canvas = petCanvas(tester);
      final saved = container.read(petPrefsProvider).position;
      final body = bodyRect(tester, pack);
      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.thinking),
      );
      await settle(tester);
      expect(petCanvas(tester), canvas);
      expect(container.read(petPrefsProvider).position, saved);
      expect(bodyRect(tester, pack), body);
      expect(nameOf(tester), 'trans_idle_to_thinking');
      await advance(tester, 1232);
      expect(nameOf(tester), anyOf(thinkingNames));
      expect(petCanvas(tester), canvas);
      expect(container.read(petPrefsProvider).position, saved);
      expect(bodyRect(tester, pack), body);
      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.working),
      );
      await settle(tester);
      await advance(tester, 3800);
      await advance(tester, 1232);
      expect(nameOf(tester), anyOf(workingNames));
      expect(petCanvas(tester), canvas);
      expect(bodyRect(tester, pack), body);
    });

    testWidgets('error preempts the success chain and stale chain timers never write it back', (tester) async {
      await pumpStage(tester, pack: pack);
      PetLayer.random = FixedRandom();
      container
          .read(petEventBusProvider)
          .add(
            PetEvent(
              kind: PetEventKind.done,
              host: HostRef.local,
              sessionId: 'a',
              key: 'turn',
              at: clock.now,
              bubble: false,
            ),
          );
      await tester.pump();
      await advance(tester, 1500);
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.attention);
      expect(nameOf(tester), 'success_celebrate');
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
      await settle(tester);
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.error);
      expect(nameOf(tester), 'error_oops');
      // Past the old celebrate / nod timers: still the error, never a late success step.
      await advance(tester, 2200);
      expect(container.read(petScopedStateProvider(PetScope.global)).state, PetStateName.error);
      expect(nameOf(tester), 'error_oops');
    });
  });

  group('rotation pools', () {
    testWidgets('thinking rotates its four poses at loop boundaries, never repeating', (tester) async {
      await pumpStage(tester, pack: pack);
      PetLayer.random = math.Random(1);
      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.thinking),
      );
      await settle(tester);
      await advance(tester, 1232);
      var current = nameOf(tester);
      final seen = <String>{current};
      expect(thinkingNames, contains(current));
      var loops = 0;
      while (seen.length < 4 && loops < 16) {
        await advance(tester, 3800);
        final next = nameOf(tester);
        expect(next, isNot(current), reason: 'loop $loops changes the pose');
        expect(thinkingNames, contains(next));
        seen.add(next);
        current = next;
        loops++;
      }
      expect(loops, lessThanOrEqualTo(16));
      expect(seen, thinkingNames.toSet(), reason: 'all four poses appear in 3+ rounds');
    });

    testWidgets('working alternates its two loops at loop boundaries', (tester) async {
      await pumpStage(tester, pack: pack);
      PetLayer.random = FixedRandom();
      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.working),
      );
      await settle(tester);
      final first = nameOf(tester);
      expect(workingNames, contains(first));
      await advance(tester, 2730);
      final second = nameOf(tester);
      expect(workingNames, contains(second));
      expect(second, isNot(first));
      await advance(tester, 2730);
      expect(nameOf(tester), first);
    });

    testWidgets('a one-shot confirm bonus returns to the working loop', (tester) async {
      await pumpStage(tester, pack: pack);
      // 0.0 always rolls the bonus and picks the first candidate.
      PetLayer.random = FixedRandom(value: 0.0);
      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.working),
      );
      await settle(tester);
      expect(nameOf(tester), 'working_tablet_confirm');
      expect(pack.animations['working_tablet_confirm']!.durationMs, 2730);
      await advance(tester, 2730);
      expect(nameOf(tester), 'working_tablet_type', reason: 'one-shot bonus ends and the pool takes over');
      await advance(tester, 2730);
      expect(nameOf(tester), 'working_tablet_review');
    });
  });

  group('click and drag', () {
    testWidgets('a tap plays one click once and returns to idle', (tester) async {
      await pumpStage(tester, pack: pack);
      PetLayer.random = FixedRandom();
      await tester.tapAt(bodyRect(tester, pack).center);
      await tester.pump();
      expect(nameOf(tester), 'click_wave_hello');
      expect(pack.animations['click_wave_hello']!.durationMs, 1743);
      await advance(tester, 1800);
      expect(nameOf(tester), 'idle_breath_blink');
    });

    testWidgets('drag right plays drag_follow_right one-shot, holds its last frame, releases to idle', (tester) async {
      await pumpStage(tester, pack: pack);
      final duration = pack.animations['drag_follow_right']!.durationMs;
      expect(duration, 2158);
      expect(pack.animations['drag_follow_right']!.loop, isFalse);
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await gesture.moveBy(const Offset(12, 0));
        await tester.pump();
      }
      expect(nameOf(tester), 'drag_follow_right');
      await advance(tester, 2500);
      expect(nameOf(tester), 'drag_follow_right', reason: 'held on the last frame while the finger stays');
      await gesture.up();
      await settle(tester);
      expect(nameOf(tester), 'idle_breath_blink');
    });

    testWidgets('drag left plays drag_follow_left and flips only past the hysteresis', (tester) async {
      await pumpStage(tester, pack: pack);
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      await gesture.moveBy(const Offset(-40, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(-1, 0));
      await tester.pump();
      expect(nameOf(tester), 'drag_follow_left');
      // Back to +4: past zero but inside the hysteresis (8 dp), still left.
      await gesture.moveBy(const Offset(45, 0));
      await tester.pump();
      expect(nameOf(tester), 'drag_follow_left');
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump();
      expect(nameOf(tester), 'drag_follow_right');
      await gesture.up();
      await settle(tester);
      expect(nameOf(tester), 'idle_breath_blink');
    });

    testWidgets('dragging wins over a new state and release resumes the latest state', (tester) async {
      await pumpStage(tester, pack: pack);
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      await gesture.moveBy(const Offset(36, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(1, 0));
      await tester.pump();
      expect(nameOf(tester), 'drag_follow_right');
      setSignals(
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.thinking),
      );
      await settle(tester);
      expect(nameOf(tester), 'drag_follow_right', reason: 'the hold outranks the state');
      await gesture.up();
      await settle(tester);
      expect(nameOf(tester), 'trans_idle_to_thinking', reason: 'resumes the state that holds now, not the drag start');
      await advance(tester, 1232);
      expect(nameOf(tester), anyOf(thinkingNames));
    });

    testWidgets('a pointer cancel leaves the drag and saves nothing', (tester) async {
      await pumpStage(tester, pack: pack, position: 0.5);
      final before = container.read(petPrefsProvider).position;
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(15, 0));
        await tester.pump();
      }
      expect(nameOf(tester), 'drag_follow_right');
      await gesture.cancel();
      await settle(tester);
      expect(container.read(petPrefsProvider).position, before);
      expect(nameOf(tester), 'idle_breath_blink');
    });
  });

  group('continuous idle rotation', () {
    testWidgets('every full loop hands over to another idle, never the same twice', (tester) async {
      await pumpStage(tester, pack: pack);
      PetLayer.random = FixedRandom();
      expect(nameOf(tester), 'idle_breath_blink');
      await advance(tester, 3000);
      expect(nameOf(tester), 'idle_breath_blink');
      await advance(tester, 1000);
      expect(nameOf(tester), anyOf('idle_look_around', 'idle_soft_sway'));
      var current = nameOf(tester);
      final seen = <String>['idle_breath_blink', current];
      final changes = <(int, String)>[];
      var elapsed = 0;
      for (var step = 1; step <= 200; step++) {
        await tester.pump(const Duration(milliseconds: 100));
        elapsed += 100;
        final n = nameOf(tester);
        if (n != current) {
          expect(n, isNot(seen.last), reason: 'no immediate repeat at $elapsed ms');
          changes.add((elapsed, n));
          seen.add(n);
          current = n;
        }
      }
      expect(seen.toSet(), idleNames.toSet());
      expect(changes.length, greaterThanOrEqualTo(3));
      for (var i = 1; i < changes.length; i++) {
        final delta = changes[i].$1 - changes[i - 1].$1;
        expect(delta, inInclusiveRange(3800, 4000), reason: 'change $i at ${changes[i].$1}');
      }
    });

    testWidgets('the rotation stops while a drag owns the pet and resumes after', (tester) async {
      await pumpStage(tester, pack: pack);
      PetLayer.random = FixedRandom();
      await advance(tester, 3910);
      expect(nameOf(tester), anyOf('idle_look_around', 'idle_soft_sway'));
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      await gesture.moveBy(const Offset(30, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(1, 0));
      await tester.pump();
      expect(nameOf(tester), 'drag_follow_right');
      await advance(tester, 500);
      expect(nameOf(tester), 'drag_follow_right');
      await gesture.up();
      await settle(tester);
      expect(nameOf(tester), 'idle_breath_blink', reason: 'restart from the neutral idle at rest');
    });
  });

  group('frame playback and lifecycle', () {
    testWidgets('idle plays 39 cells at 10 fps and loops', (tester) async {
      final anim = pack.animFor(PetStateName.idle);
      final sprite = await pumpSprite(tester, pack: pack, anim: anim);
      expect(sprite.shown?.name, 'idle_breath_blink');
      expect(sprite.frame, 0);
      for (var i = 1; i <= 38; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(sprite.frame, i);
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(sprite.frame, 0, reason: 'loop wraps back to the first cell');
    });

    testWidgets('success_celebrate plays once (2075 ms) and holds its last cell, then reports its end', (tester) async {
      var ended = 0;
      final anim = pack.animations['success_celebrate']!;
      final sprite = await pumpSprite(tester, pack: pack, anim: anim, onEnd: () => ended++);
      for (var i = 0; i < 24; i++) {
        await tester.pump(const Duration(milliseconds: 83));
      }
      expect(sprite.frame, 24, reason: 'the last of twenty-five cells');
      await tester.pump(const Duration(milliseconds: 83));
      expect(sprite.frame, 24, reason: 'a one-shot holds its last frame');
      expect(ended, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(ended, 1, reason: 'it does not restart');
    });

    testWidgets('error_oops holds its last cell for as long as it is shown', (tester) async {
      var ended = 0;
      final anim = pack.animations['error_oops']!;
      final sprite = await pumpSprite(tester, pack: pack, anim: anim, onEnd: () => ended++);
      for (var i = 0; i < 24; i++) {
        await tester.pump(const Duration(milliseconds: 83));
      }
      expect(sprite.frame, 24);
      await tester.pump(const Duration(milliseconds: 83));
      expect(ended, 1);
      await tester.pump(const Duration(seconds: 5));
      expect(sprite.frame, 24, reason: 'still the last frame until the state changes');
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

  group('drag direction rule', () {
    test('dead zone then hysteresis', () {
      expect(petDragDirection(0, 0), 0);
      expect(petDragDirection(11.9, 0), 0);
      expect(petDragDirection(12, 0), 1);
      expect(petDragDirection(-12, 0), -1);
      expect(petDragDirection(5, 1), 1);
      expect(petDragDirection(-7.9, 1), 1);
      expect(petDragDirection(-8, 1), -1);
      expect(petDragDirection(7.9, -1), -1);
      expect(petDragDirection(8, -1), 1);
    });
  });
}
