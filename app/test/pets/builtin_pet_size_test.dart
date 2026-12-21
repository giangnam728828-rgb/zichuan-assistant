// The built-in 知川桌宠 at the in-app sizes (docs/design/pets.md §2.10): 22 /
// 30 / 64 dp and 自定义's 15–90 dp, on the layouts the chat page really has —
// portrait and landscape, at several device pixel ratios, with the keyboard up
// and down. What is checked is what a bigger body could break: the canvas, the
// hit box, taps falling through the transparent corners, the foot line, the
// keep-out range, the headroom and the bubble.
//
// The out-of-app overlay uses the same 22 / 30 / 64 dp table in Kotlin
// (PetPack.kt's PetSize), checked against the same expectation there.

import 'dart:math' as math;

import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_pack.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/pets/pet_bubble.dart';
import 'package:dsh_app/ui/pets/pet_picker.dart';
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

/// The chat column with the built-in pet at [size] / [customHeight].
Future<void> pumpAt(
  WidgetTester tester, {
  required PetPack pack,
  PetSize size = PetSize.medium,
  double customHeight = 30,
  double position = PetPrefs.defaultPosition,
  HarnessConfig config = const HarnessConfig(),
  Size? view,
  double dpr = 2,
}) async {
  if (view == null) {
    usePhoneView(tester);
  } else {
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = view * dpr;
    addTearDown(tester.view.reset);
  }
  await warmSheets(tester, pack, [pack.animFor(PetStateName.idle)]);
  await tester.pumpWidget(
    testApp(
      ChatBottomHarness(),
      overrides: [
        // petOverrides has no customHeight, and a provider cannot be overridden
        // twice in one scope, so this is its list with 自定义's height added.
        broughtPetsOverride,
        petClockProvider.overrideWithValue(clock.call),
        petPackProvider.overrideWith((ref, id) async => id == pack.id ? pack : diskPack(id)),
        petPrefsProvider.overrideWith(
          () => FixedPetPrefs(
            PetPrefs(packId: pack.id, size: size, customHeight: customHeight, position: position, loaded: true),
          ),
        ),
        testSignalsProvider.overrideWith(() => TestSignals(PetSignals(lastInteraction: clock.now))),
        petSignalsProvider.overrideWith((ref) {
          final s = ref.watch(testSignalsProvider);
          final touched = ref.watch(petInteractionProvider);
          return PetSignals(
            focus: s.focus,
            viewed: s.viewed,
            runs: s.runs,
            pending: s.pending,
            carrying: s.carrying,
            quiet: s.quiet,
            lastInteraction: touched.isAfter(s.lastInteraction) ? touched : s.lastInteraction,
          );
        }),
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

double scaleAt(WidgetTester tester, PetPack pack, PetSize size, {double customHeight = 30}) =>
    petScale(pack, size, tester.view.devicePixelRatio, customHeight: customHeight);

Rect canvasRect(WidgetTester tester) => petCanvas(tester);

/// The body's hit box on screen, as the stage computes it.
Rect bodyRect(WidgetTester tester, PetPack pack, PetSize size, {double customHeight = 30}) {
  final s = scaleAt(tester, pack, size, customHeight: customHeight);
  final box = pack.hitBoxFor(pack.animFor(PetStateName.idle));
  final canvas = canvasRect(tester);
  return Rect.fromLTRB(
    canvas.left + box.left * s,
    canvas.top + box.top * s,
    canvas.left + box.right * s,
    canvas.top + math.min(box.bottom, pack.baseline) * s,
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late PetPack pack;
  setUpAll(() async => pack = await mascot());
  setUp(() => clock = TestClock());

  group('the in-app sizes are 22 / 30 / 64 dp', () {
    test('the enum says so, and 自定义 still spans 15–90', () {
      expect(PetSize.small.bodyHeight, 22);
      expect(PetSize.medium.bodyHeight, 30);
      expect(PetSize.large.bodyHeight, 64);
      expect(PetSize.customMin, 15.0);
      expect(PetSize.customMax, 90.0);
    });

    test('the drawn body is that tall, at every device pixel ratio', () {
      for (final dpr in [1.5, 2.0, 2.625, 2.75, 3.0, 3.5]) {
        for (final (size, dp) in [(PetSize.small, 22.0), (PetSize.medium, 30.0), (PetSize.large, 64.0)]) {
          final s = petScale(pack, size, dpr);
          // Smooth art: the body height over the content box, as it is.
          expect(pack.contentBox.height * s, closeTo(dp, 0.01), reason: '${size.name} at $dpr×');
        }
        // 自定义's whole range still works.
        for (final dp in [15.0, 22.0, 30.0, 64.0, 90.0]) {
          final s = petScale(pack, PetSize.custom, dpr, customHeight: dp);
          expect(pack.contentBox.height * s, closeTo(dp, 0.01), reason: 'custom $dp at $dpr×');
        }
      }
    });

    test('the three presets are still told apart', () {
      for (final dpr in [1.5, 2.0, 2.75, 3.5]) {
        final s = [for (final size in PetSize.presets) petScale(pack, size, dpr)];
        expect(s[0] < s[1] && s[1] < s[2], isTrue, reason: 'at $dpr×: $s');
      }
    });
  });

  group('at 大 (64 dp) nothing is cut and nothing is mis-hit', () {
    testWidgets('portrait: the foot line is on the composer, the body is whole', (tester) async {
      await pumpAt(tester, pack: pack, size: PetSize.large);
      final composer = tester.getRect(find.byType(Composer));
      final canvas = canvasRect(tester);
      final s = scaleAt(tester, pack, PetSize.large);
      // The foot line sits on the composer's top edge.
      expect((canvas.top + pack.baseline * s - composer.top).abs(), lessThanOrEqualTo(0.5));
      // The canvas is the pack's canvas at this scale: nothing cropped.
      expect(canvas.size.width, closeTo(pack.canvas.width * s, 0.5));
      expect(canvas.size.height, closeTo(pack.canvas.height * s, 0.5));
      // The body stays inside the canvas.
      final body = bodyRect(tester, pack, PetSize.large);
      expect(canvas.contains(body.topLeft), isTrue);
      expect(canvas.contains(body.bottomRight), isTrue);
    });

    testWidgets('portrait: the body is 64 dp tall and its hit box matches it', (tester) async {
      await pumpAt(tester, pack: pack, size: PetSize.large);
      final body = bodyRect(tester, pack, PetSize.large);
      final s = scaleAt(tester, pack, PetSize.large);
      expect(body.height, closeTo(pack.contentBox.height * s, 0.5));
      expect(body.height, closeTo(64, 0.6));
      // Never below the foot line.
      final canvas = canvasRect(tester);
      expect(body.bottom, lessThanOrEqualTo(canvas.top + pack.baseline * s + 0.5));
    });

    testWidgets('portrait: a tap on the transparent corner still falls through', (tester) async {
      var tapped = false;
      await pumpAt(tester, pack: pack, size: PetSize.large);
      // The top-left of the canvas is outside the body's hit box.
      final canvas = canvasRect(tester);
      final body = bodyRect(tester, pack, PetSize.large);
      final corner = Offset(canvas.left + 1, canvas.top + 1);
      expect(body.contains(corner), isFalse, reason: 'the corner is not body');
      // Re-pump with a list tap handler to see where the tap lands.
      await tester.pumpWidget(
        testApp(
          ChatBottomHarness(onListTap: (_) => tapped = true),
          overrides: [
            ...petOverrides(pack: pack, clock: clock, size: PetSize.large),
            harnessConfigProvider.overrideWith(() => HarnessConfigController(const HarnessConfig())),
          ],
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tapAt(corner);
      await tester.pump();
      expect(tapped, isTrue, reason: 'the transparent corner reaches the page');
    });

    testWidgets('portrait: it stays inside the perch ends and out of the keep-out area', (tester) async {
      await pumpAt(tester, pack: pack, size: PetSize.large, position: 0.5, config: const HarnessConfig(avoid: true));
      final composer = tester.getRect(find.byType(Composer));
      final s = scaleAt(tester, pack, PetSize.large);
      final canvas = canvasRect(tester);
      final left = canvas.left + pack.contentBox.left * s;
      final right = canvas.left + pack.contentBox.right * s;
      expect(left, greaterThanOrEqualTo(composer.left + PetMetrics.inset - 0.5));
      expect(right, lessThanOrEqualTo(composer.right - PetMetrics.inset + 0.5));
      // The jump key stays clear of the body.
      final key = tester.getRect(find.byKey(const ValueKey('jump'))).inflate(PetMetrics.avoidGap);
      expect(key.overlaps(bodyRect(tester, pack, PetSize.large)), isFalse);
    });

    testWidgets('portrait: the headroom it reports is the drawn one', (tester) async {
      await pumpAt(tester, pack: pack, size: PetSize.large);
      final s = scaleAt(tester, pack, PetSize.large);
      expect(container.read(petHeadroomProvider), closeTo((pack.baseline - pack.contentBox.top) * s, 0.5));
    });

    testWidgets('portrait: a bubble still lands over its head, inside the page', (tester) async {
      await pumpAt(tester, pack: pack, size: PetSize.large, position: 0);
      container
          .read(petEventBusProvider)
          .add(
            PetEvent(
              kind: PetEventKind.failed,
              host: HostRef.local,
              sessionId: 'other',
              key: 'turn',
              title: '修复登录重复提交',
              at: clock.now,
              bubble: true,
            ),
          );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final bubble = find.byType(PetBubbleView);
      expect(bubble, findsOneWidget);
      final r = tester.getRect(bubble);
      final s = scaleAt(tester, pack, PetSize.large);
      // Over the head: as the stage computes it, the higher of the body box
      // and the state's own cell (which here is the full 256 cell).
      final top = math.min(pack.contentBox.top, pack.animFor(PetStateName.error).box.top);
      final head = canvasRect(tester).top + top * s;
      expect((r.bottom - (head - PetBubbleMetrics.lift)).abs(), lessThanOrEqualTo(0.5));
      // And inside the page.
      expect(r.left, greaterThanOrEqualTo(PetMetrics.bubbleMargin - 0.01));
      expect(
        r.right,
        lessThanOrEqualTo(tester.getRect(find.byType(ChatBottomHarness)).right - PetMetrics.bubbleMargin + 0.01),
      );
    });
  });

  group('the picker\'s preview', () {
    testWidgets('shows the whole mascot, not a cropped one', (tester) async {
      usePhoneView(tester);
      await warmSheets(tester, pack, [pack.animFor(PetStateName.idle)]);
      await tester.pumpWidget(
        testApp(
          const PetPicker(),
          overrides: [
            broughtPetsOverride,
            petPackProvider.overrideWith((ref, id) async => id == pack.id ? pack : diskPack(id)),
            petPrefsProvider.overrideWith(() => FixedPetPrefs(PetPrefs(loaded: true))),
          ],
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      final option = find.byKey(const ValueKey('pet-option-zichuan-mascot'));
      expect(option, findsOneWidget);
      final tile = tester.getRect(option);
      // The preview's own canvas, inside that option's tile.
      final sprite = find.descendant(of: option, matching: find.byType(PetSprite));
      expect(sprite, findsOneWidget);
      final canvas = tester.getRect(sprite);
      expect(tile.contains(canvas.topLeft), isTrue, reason: 'the preview is not cropped by its tile');
      expect(tile.contains(canvas.bottomRight), isTrue, reason: 'the preview is not cropped by its tile');
      // The body it draws sits inside that canvas.
      final s = petScale(pack, PetSize.medium, tester.view.devicePixelRatio);
      final body = Rect.fromLTRB(
        canvas.left + pack.contentBox.left * s,
        canvas.top + pack.contentBox.top * s,
        canvas.left + pack.contentBox.right * s,
        canvas.top + pack.contentBox.bottom * s,
      );
      expect(canvas.contains(body.topLeft), isTrue);
      expect(canvas.contains(body.bottomRight), isTrue);
    });
  });

  group('the same at the other sizes and layouts', () {
    for (final size in PetSize.presets) {
      testWidgets('portrait, ${size.name}: foot on the composer, body whole', (tester) async {
        await pumpAt(tester, pack: pack, size: size);
        final composer = tester.getRect(find.byType(Composer));
        final canvas = canvasRect(tester);
        final s = scaleAt(tester, pack, size);
        expect((canvas.top + pack.baseline * s - composer.top).abs(), lessThanOrEqualTo(0.5));
        expect(canvas.size.height, closeTo(pack.canvas.height * s, 0.5));
        final body = bodyRect(tester, pack, size);
        expect(canvas.contains(body.topLeft), isTrue);
        expect(canvas.contains(body.bottomRight), isTrue);
      });
    }

    for (final dpr in [1.5, 2.625, 3.0, 3.5]) {
      testWidgets('portrait at $dpr×, 大: foot on the composer, body whole', (tester) async {
        await pumpAt(tester, pack: pack, size: PetSize.large, view: const Size(390, 844), dpr: dpr);
        final composer = tester.getRect(find.byType(Composer));
        final canvas = canvasRect(tester);
        final s = scaleAt(tester, pack, PetSize.large);
        expect((canvas.top + pack.baseline * s - composer.top).abs(), lessThanOrEqualTo(0.5));
        expect(canvas.size.height, closeTo(pack.canvas.height * s, 0.5));
      });
    }

    testWidgets('landscape phone, 大: on the composer, inside its ends', (tester) async {
      await pumpAt(tester, pack: pack, size: PetSize.large, view: const Size(915, 412), dpr: 2.625, position: 0.5);
      final composer = tester.getRect(find.byType(Composer));
      final canvas = canvasRect(tester);
      final s = scaleAt(tester, pack, PetSize.large);
      expect((canvas.top + pack.baseline * s - composer.top).abs(), lessThanOrEqualTo(0.5));
      expect(canvas.left + pack.contentBox.left * s, greaterThanOrEqualTo(composer.left + PetMetrics.inset - 0.5));
      expect(canvas.left + pack.contentBox.right * s, lessThanOrEqualTo(composer.right - PetMetrics.inset + 0.5));
    });

    testWidgets('wide window, 大: on the composer, inside its ends', (tester) async {
      await pumpAt(tester, pack: pack, size: PetSize.large, view: const Size(1280, 800), dpr: 2.0, position: 0.5);
      final composer = tester.getRect(find.byType(Composer));
      final canvas = canvasRect(tester);
      final s = scaleAt(tester, pack, PetSize.large);
      expect((canvas.top + pack.baseline * s - composer.top).abs(), lessThanOrEqualTo(0.5));
      expect(canvas.left + pack.contentBox.left * s, greaterThanOrEqualTo(composer.left + PetMetrics.inset - 0.5));
      expect(canvas.left + pack.contentBox.right * s, lessThanOrEqualTo(composer.right - PetMetrics.inset + 0.5));
    });

    testWidgets('every frame while the keyboard rises, 大: the foot stays on the edge', (tester) async {
      await pumpAt(tester, pack: pack, size: PetSize.large);
      for (var inset = 0.0; inset <= 320; inset += 40) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset * tester.view.devicePixelRatio);
        await tester.pump();
        final composer = tester.getRect(find.byType(Composer));
        final canvas = canvasRect(tester);
        final s = scaleAt(tester, pack, PetSize.large);
        expect((canvas.top + pack.baseline * s - composer.top).abs(), lessThanOrEqualTo(0.5), reason: 'inset $inset');
      }
      tester.view.resetViewInsets();
    });

    for (final dp in [15.0, 30.0, 64.0, 90.0]) {
      testWidgets('自定义 at $dp dp: foot on the composer, body whole', (tester) async {
        await pumpAt(tester, pack: pack, size: PetSize.custom, customHeight: dp);
        final composer = tester.getRect(find.byType(Composer));
        final canvas = canvasRect(tester);
        final s = scaleAt(tester, pack, PetSize.custom, customHeight: dp);
        expect((canvas.top + pack.baseline * s - composer.top).abs(), lessThanOrEqualTo(0.5));
        expect(pack.contentBox.height * s, closeTo(dp, 0.6));
        final body = bodyRect(tester, pack, PetSize.custom, customHeight: dp);
        expect(canvas.contains(body.topLeft), isTrue);
        expect(canvas.contains(body.bottomRight), isTrue);
      });
    }
  });
}
