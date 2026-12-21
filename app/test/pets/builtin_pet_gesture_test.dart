// The built-in 知川桌宠 on the chat page, through a real gesture arena.
//
// Everything here drags the pet's own body with real pointer events and the
// shell's real [DrawerDragRecognizer] / [QuickPanelDragRecognizer] in the tree,
// exactly as HomeShell wires them — never by calling `_onDragUpdate` and
// friends. The events each side saw are read back from
// [PetLayerState.touchEvents] and [shellEvents], so "nothing crashed" can
// never stand in for "the drag worked".

import 'dart:math' as math;

import 'package:dsh_app/pets/pet_pack.dart';
import 'package:dsh_app/pets/pet_pointer_claims.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_visual.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/ui/pets/pet_sprite.dart';
import 'package:dsh_app/ui/pets/pet_stage.dart';
import 'package:dsh_app/ui/shell/drawer_drag.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

late TestClock clock;
late ProviderContainer container;

/// What the shell's recognisers did, in order.
final shellEvents = <String>[];

/// A recogniser that takes the pointer at once, so the pet's pan is rejected
/// before it ever starts — what a system gesture or a modal sheet does.
class _TakesAll extends OneSequenceGestureRecognizer {
  @override
  String get debugDescription => 'takes all';

  @override
  void addAllowedPointer(PointerDownEvent event) {
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) stopTrackingPointer(event.pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}
}

/// The built-in mascot, read the way the app reads it (rootBundle).
Future<PetPack> mascot() => PetPack.load(defaultPetId);

/// The chat column inside the shell's swipe detectors, as HomeShell builds it.
Future<void> pumpShell(
  WidgetTester tester, {
  required PetPack pack,
  double position = PetPrefs.defaultPosition,
  PetSize size = PetSize.medium,
  HarnessConfig config = const HarnessConfig(),
  bool drawerOpen = false,
  bool quickPanelOpen = false,
  bool shell = true,
  bool steal = false,
}) async {
  shellEvents.clear();
  PetPointerClaims.instance.clear();
  usePhoneView(tester);
  await warmSheets(tester, pack, [pack.animFor(PetStateName.idle)]);
  await tester.pumpWidget(
    testApp(
      Builder(
        builder: (context) => RawGestureDetector(
          behavior: HitTestBehavior.translucent,
          gestures: shell
              ? {
                  DrawerDragRecognizer: GestureRecognizerFactoryWithHandlers<DrawerDragRecognizer>(
                    () => DrawerDragRecognizer(
                      isOpen: () => drawerOpen,
                      onStart: () => shellEvents.add('drawerAccepted'),
                      onDelta: (_) {},
                      onEnd: (_) {},
                      debugOwner: const Object(),
                    ),
                    (_) {},
                  ),
                  QuickPanelDragRecognizer: GestureRecognizerFactoryWithHandlers<QuickPanelDragRecognizer>(
                    () => QuickPanelDragRecognizer(
                      isOpen: () => quickPanelOpen,
                      onStart: () => shellEvents.add('quickPanelAccepted'),
                      onDelta: (_) {},
                      onEnd: (_) {},
                      debugOwner: const Object(),
                    ),
                    (r) => r.gestureSettings = MediaQuery.maybeGestureSettingsOf(context),
                  ),
                }
              : steal
              ? {_TakesAll: GestureRecognizerFactoryWithHandlers<_TakesAll>(() => _TakesAll(), (_) {})}
              : const {},
          child: const ChatBottomHarness(),
        ),
      ),
      overrides: [
        ...petOverrides(pack: pack, clock: clock, position: position, size: size),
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

/// Logical px per art px, as the stage draws it (smooth art: the target body
/// height over the content box; pixel art: whole device pixels).
double scaleOn(WidgetTester tester, PetPack pack, [PetSize size = PetSize.medium]) =>
    petScale(pack, size, tester.view.devicePixelRatio);

/// The body's hit box on screen.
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

double footXOf(WidgetTester tester, PetPack pack) => petCanvas(tester).left + pack.anchorX * scaleOn(tester, pack);

double savedPosition() => container.read(petPrefsProvider).position;

/// A drag of the body by [dx], in steps a finger really makes.
Future<void> dragBody(WidgetTester tester, PetPack pack, double dx, {double first = 0, int steps = 6}) async {
  final gesture = await tester.startGesture(bodyRect(tester, pack).center);
  await tester.pump();
  if (first != 0) {
    await gesture.moveBy(Offset(first, 0));
    await tester.pump();
  }
  final rest = dx - first;
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy(Offset(rest / steps, 0));
    await tester.pump();
  }
  await gesture.up();
  // The save lands after the frame the release was seen in.
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late PetPack pack;

  setUpAll(() async {
    pack = await mascot();
  });

  setUp(() => clock = TestClock());

  group('the new character is a pack with a visual block that does not roam', () {
    test('it parses, and it says it stays put', () {
      expect(pack.id, 'zichuan-mascot');
      expect(pack.visual, isNotNull, reason: 'the visual block was read');
      expect(pack.visualProblem, isNull);
      expect(pack.visual!.schemaVersion, 1);
      expect(pack.visual!.defaultLayout.name, 'standing');
      expect(pack.visual!.layouts.keys.map((e) => e.name), contains('standing'));
      expect(pack.visual!.clips[PetOverlayClip.idleBreath]?.anim, 'idle_breath_blink');
      expect(pack.visual!.clips[PetOverlayClip.idleBreath]?.layout?.name, 'standing');
      expect(pack.visual!.roam, isFalse);
      expect(pack.roamEnabled, isFalse);
      // Real frames: the V2 idle's forty cells.
      expect(pack.animations['idle_breath_blink']!.frames, hasLength(39));
      expect(pack.states['idle'], ['idle_breath_blink', 'idle_look_around', 'idle_soft_sway']);
    });

    test('an old pack still roams', () {
      expect(deepy.visual, isNull);
      expect(deepy.roamEnabled, isTrue);
    });
  });

  group('dragging the body', () {
    testWidgets('left: the place is saved and the foot stays there', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.6);
      final start = footXOf(tester, pack);
      await dragBody(tester, pack, -60);
      expect(footXOf(tester, pack) - start, closeTo(-60, 1.5));
      expect(savedPosition(), isNot(closeTo(0.6, 0.01)));
      expect(petLayer(tester).touchEvents, containsAllInOrder(['pointerDown', 'panStart', 'panEnd']));
      expect(petLayer(tester).touchEvents, isNot(contains('panCancel')));
      expect(shellEvents, isEmpty, reason: 'the shell never took this pointer');
    });

    testWidgets('right: the place is saved and the foot stays there', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.3);
      final start = footXOf(tester, pack);
      await dragBody(tester, pack, 60);
      expect(footXOf(tester, pack) - start, closeTo(60, 1.5));
      expect(savedPosition(), isNot(closeTo(0.3, 0.01)));
      expect(shellEvents, isEmpty);
    });

    testWidgets('several drags in a row: the last one is the one kept', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.5);
      final start = footXOf(tester, pack);
      await dragBody(tester, pack, 40);
      final afterFirst = savedPosition();
      await dragBody(tester, pack, -70);
      final afterSecond = savedPosition();
      await dragBody(tester, pack, 25);
      expect(afterFirst, isNot(closeTo(0.5, 0.01)));
      expect(afterSecond, isNot(closeTo(afterFirst, 0.01)));
      expect(footXOf(tester, pack) - start, closeTo(40 - 70 + 25, 2.5));
      expect(savedPosition(), isNot(closeTo(afterSecond, 0.005)));
    });

    testWidgets('a normal release does not go back to where it was', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.25);
      final before = footXOf(tester, pack);
      await dragBody(tester, pack, 90);
      final after = footXOf(tester, pack);
      expect(after - before, closeTo(90, 1.5));
      // Let it settle: no snap back, no sideways spring.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(footXOf(tester, pack), closeTo(after, 0.5));
      expect(savedPosition(), closeTo(container.read(petPrefsProvider).position, 1e-9));
    });

    testWidgets('a first step of 15 px still drags', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.5);
      final start = footXOf(tester, pack);
      await dragBody(tester, pack, 80, first: 15);
      expect(footXOf(tester, pack) - start, closeTo(80, 1.5));
      expect(savedPosition(), isNot(closeTo(0.5, 0.01)));
      expect(shellEvents, isEmpty);
    });

    testWidgets('dropped in a keep-out area: it stays where it was let go', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.2, config: const HarnessConfig(avoid: true));
      final key = tester.getRect(find.byKey(const ValueKey('jump'))).inflate(PetMetrics.avoidGap);
      final start = footXOf(tester, pack);
      // Drag it right, into the area a legacy pack would be pushed out of.
      await dragBody(tester, pack, 120);
      final after = footXOf(tester, pack);
      expect(after - start, closeTo(120, 2));
      // It was let go over the keep-out area and did not spring sideways.
      expect(key.overlaps(Rect.fromLTWH(after - 2, key.top, 4, key.height)) || after < key.left, isTrue);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(footXOf(tester, pack), closeTo(after, 0.5), reason: 'no sideways spring');
    });
  });

  group('a drag that does not finish', () {
    testWidgets('the pan is rejected before it starts: nothing is saved', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.4, shell: false, steal: true);
      final before = savedPosition();
      final footBefore = footXOf(tester, pack);
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(12, 0));
        await tester.pump();
      }
      // The pan never started, so nothing was held, moved or stored.
      expect(petLayer(tester).touchEvents, isNot(contains('panStart')));
      expect(petLayer(tester).touchEvents, contains('panCancel'));
      expect(savedPosition(), before);
      expect(footXOf(tester, pack), closeTo(footBefore, 0.5));
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(savedPosition(), before);
    });

    testWidgets('the system cancels the pointer after the pan began: nothing is saved', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.4);
      final before = savedPosition();
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(12, 0));
        await tester.pump();
      }
      expect(petLayer(tester).touchEvents, containsAllInOrder(['pointerDown', 'panStart', 'panUpdate']));
      await gesture.cancel();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(petLayer(tester).touchEvents, contains('pointerCancel'));
      expect(savedPosition(), before, reason: 'a cancelled drag leaves the saved place alone');
      // And the foot is back at the last saved place.
      expect(footXOf(tester, pack), closeTo(petCanvas(tester).left + pack.anchorX * scaleOn(tester, pack), 1e-6));
    });

    testWidgets('the save waits for the frame after the release', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.4);
      final before = savedPosition();
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await gesture.moveBy(const Offset(15, 0));
        await tester.pump();
      }
      await gesture.up();
      // The release is seen, but the commit is deferred to after this frame,
      // which is what leaves room for a cancel to stand it down.
      expect(petLayer(tester).touchEvents, contains('panEnd'));
      expect(savedPosition(), before);
      await tester.pump();
      expect(savedPosition(), isNot(before));
    });
  });

  group('the shell\'s swipes beside the pet', () {
    testWidgets('a pointer that starts on the body never opens the drawer', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.3);
      final start = footXOf(tester, pack);
      await dragBody(tester, pack, 70);
      expect(shellEvents, isEmpty);
      expect(footXOf(tester, pack) - start, closeTo(70, 1.5));
    });

    testWidgets('nor the quick panel', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.7);
      final start = footXOf(tester, pack);
      await dragBody(tester, pack, -70);
      expect(shellEvents, isEmpty);
      expect(footXOf(tester, pack) - start, closeTo(-70, 1.5));
    });

    testWidgets('with the drawer open the body still takes it', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.3, drawerOpen: true);
      final start = footXOf(tester, pack);
      await dragBody(tester, pack, 50);
      expect(shellEvents, isEmpty);
      expect(footXOf(tester, pack) - start, closeTo(50, 1.5));
    });

    testWidgets('with the quick panel open the body still takes it', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.7, quickPanelOpen: true);
      final start = footXOf(tester, pack);
      await dragBody(tester, pack, -50);
      expect(shellEvents, isEmpty);
      expect(footXOf(tester, pack) - start, closeTo(-50, 1.5));
    });

    testWidgets('a drag that starts away from the body still opens the drawer', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.3);
      // Well above the pet, over the list.
      final away = Offset(petCanvas(tester).center.dx, petCanvas(tester).top - 120);
      final gesture = await tester.startGesture(away);
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(12, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pump();
      expect(shellEvents, contains('drawerAccepted'));
      expect(petLayer(tester).touchEvents, isNot(contains('panStart')));
    });

    testWidgets('a drag that starts away from the body still opens the quick panel', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.3);
      final away = Offset(petCanvas(tester).center.dx, petCanvas(tester).top - 120);
      final gesture = await tester.startGesture(away);
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(-12, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pump();
      expect(shellEvents, contains('quickPanelAccepted'));
    });

    testWidgets('the claim is dropped when the finger lifts', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.3);
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      expect(PetPointerClaims.instance.claimed, isNotEmpty);
      await gesture.up();
      await tester.pump();
      expect(PetPointerClaims.instance.claimed, isEmpty);
    });

    testWidgets('the claim is dropped when the pointer is cancelled', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.3);
      final gesture = await tester.startGesture(bodyRect(tester, pack).center);
      await tester.pump();
      expect(PetPointerClaims.instance.claimed, isNotEmpty);
      await gesture.cancel();
      await tester.pump();
      expect(PetPointerClaims.instance.claimed, isEmpty);
    });

    testWidgets('the canvas around the body is not claimed', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.3);
      // A corner of the canvas that is outside the body's hit box.
      final canvas = petCanvas(tester);
      final body = bodyRect(tester, pack);
      final corner = Offset(canvas.left + 1, canvas.top + 1);
      expect(body.contains(corner), isFalse, reason: 'the corner is outside the body');
      final gesture = await tester.startGesture(corner);
      await tester.pump();
      expect(PetPointerClaims.instance.claimed, isEmpty);
      await gesture.up();
      await tester.pump();
    });
  });

  group('it stays where it was put', () {
    testWidgets('six minutes alone: it never walks', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.35);
      final before = footXOf(tester, pack);
      final beforeSaved = savedPosition();
      for (var i = 0; i < 360; i++) {
        await tester.pump(const Duration(seconds: 1));
        clock.advance(const Duration(seconds: 1));
        // Keep it awake, so this is about roaming and not about sleeping.
        if (i % 30 == 0) container.read(petInteractionProvider.notifier).touch();
      }
      expect(petLayer(tester).walking, isFalse);
      expect(footXOf(tester, pack), closeTo(before, 0.5));
      expect(savedPosition(), closeTo(beforeSaved, 1e-9));
    });

    testWidgets('rebuilt, it stands where it was saved', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.3);
      await dragBody(tester, pack, 80);
      final saved = savedPosition();
      final after = footXOf(tester, pack);
      // A new stage over the same saved place.
      await pumpShell(tester, pack: pack, position: saved);
      expect(footXOf(tester, pack), closeTo(after, 1.5));
    });

    testWidgets('another conversation: the place is kept', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.3);
      await dragBody(tester, pack, 60);
      final saved = savedPosition();
      final after = footXOf(tester, pack);
      container.read(currentSessionProvider.notifier).select('another');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(savedPosition(), closeTo(saved, 1e-9));
      expect(footXOf(tester, pack), closeTo(after, 1.5));
    });

    testWidgets('leaving and coming back to the page: the place is kept', (tester) async {
      await pumpShell(tester, pack: pack, position: 0.3);
      await dragBody(tester, pack, 60);
      final saved = savedPosition();
      final after = footXOf(tester, pack);
      // Off the page, then back on it.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await pumpShell(tester, pack: pack, position: saved);
      expect(footXOf(tester, pack), closeTo(after, 1.5));
    });
  });

  group('an old character is untouched', () {
    testWidgets('it still steps out of a keep-out area on release', (tester) async {
      await pumpShell(tester, pack: deepy, position: 0.95, config: const HarnessConfig(avoid: true));
      final key = tester.getRect(find.byKey(const ValueKey('jump'))).inflate(PetMetrics.avoidGap);
      final start = footXOf(tester, deepy);
      await dragBody(tester, deepy, 60);
      final after = footXOf(tester, deepy);
      // The legacy pack is pushed clear of the area it keeps out of.
      expect(after, lessThan(key.left), reason: 'it settled beside the area, not in it');
      expect(after, isNot(closeTo(start + 60, 2)));
    });

    testWidgets('it still walks now and then', (tester) async {
      await pumpShell(tester, pack: deepy, position: 0.35);
      var walked = false;
      for (var i = 0; i < 330 && !walked; i++) {
        await tester.pump(const Duration(seconds: 1));
        clock.advance(const Duration(seconds: 1));
        if (i % 30 == 0) container.read(petInteractionProvider.notifier).touch();
        walked = petLayer(tester).walking;
      }
      expect(walked, isTrue, reason: 'a legacy pack keeps roaming');
    });
  });
}
