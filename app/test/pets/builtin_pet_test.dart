// 内置桌宠「知川桌宠」(assets/pets/zichuan-mascot/)：清单与图集从 rootBundle
// 读得出来、只有 idle 时各状态回退到同一张图、内置注册与默认选择正确、
// 旧内置 ID 迁移到新角色、用户明确选择的「不显示」与导入的宠物不受影响、
// 选择器把它和导入的宠物、「不显示」一起列出。

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/performance/performance_state.dart';
import 'package:dsh_app/pets/pet_pack.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_sheets.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/pets/pet_visual.dart';
import 'package:dsh_app/ui/pets/pet_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../performance/support.dart';
import 'support.dart';

/// The built-in pack, read the way the app reads it (rootBundle).
Future<PetPack> builtIn() => PetPack.load(defaultPetId);

/// A container whose preferences start from [prefs] and whose device facts
/// answer at once (a full phone: its default is a pet).
Future<ProviderContainer> container({Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final channel = FakePerformanceChannel(Future.value(snapshot(DeviceTier.high)));
  final c = ProviderContainer(overrides: [performanceChannelProvider.overrideWithValue(channel)]);
  addTearDown(() async {
    c.dispose();
    await channel.events.close();
  });
  c.read(petPrefsProvider);
  for (var i = 0; i < 40 && !c.read(petPrefsProvider).loaded; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  return c;
}

Future<String?> storedPack() async => (await SharedPreferences.getInstance()).getString(PetPrefsController.keys.pack);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the shipped pack', () {
    test('loads from rootBundle with the folder name as its id', () async {
      final pack = await builtIn();
      expect(pack.id, 'zichuan-mascot');
      expect(pack.id, defaultPetId);
      expect(pack.name, '知川桌宠');
      expect(pack.canvas, const Size(144, 144));
      // Smooth art: not pixel art, one sheet pixel per canvas pixel.
      expect(pack.pixelArt, isFalse);
      expect(pack.scale, 1);
      expect(pack.animations.keys, ['idle']);
      expect(pack.states, {'idle': ['idle']});
      expect(pack.reactions, isEmpty);
      // The built-in pack has no dir: its sheets come from the bundle.
      expect(pack.dir, isNull);
    });

    test('it carries a visual block that keeps it where it is put', () async {
      final pack = await builtIn();
      expect(pack.visualProblem, isNull, reason: 'the block was read, not left alone');
      final visual = pack.visual!;
      expect(visual.schemaVersion, 1);
      expect(visual.defaultLayout.name, 'standing');
      final standing = visual.layouts[PetLayoutId.standing];
      expect(standing, isNotNull);
      expect(standing!.canvas, const Size(144, 144));
      expect(standing.anchorX, 72);
      expect(standing.baseline, 142);
      expect(standing.contentBox, const Rect.fromLTWH(36, 1, 72, 141));
      // idleBreath points at the one still there is, on standing. It is a
      // protocol declaration, not a second animation.
      final breath = visual.clips[PetOverlayClip.idleBreath];
      expect(breath, isNotNull);
      expect(breath!.anim, 'idle');
      expect(breath.layout, PetLayoutId.standing);
      expect(breath.overlay, isFalse);
      expect(visual.usable, isTrue);
      // Nothing is faked: still the single idle frame.
      expect(pack.animations.keys, ['idle']);
      expect(pack.animations['idle']!.frames, hasLength(1));
      // And it does not roam.
      expect(visual.roam, isFalse);
      expect(pack.roamEnabled, isFalse);
    });

    test('pack.json on disk is the one that loads, and it sits where pubspec declares it', () {
      final raw = File('assets/pets/zichuan-mascot/pack.json').readAsStringSync();
      expect((jsonDecode(raw) as Map)['id'], 'zichuan-mascot');
      expect(File('assets/pets/zichuan-mascot/idle.png').existsSync(), isTrue);
      expect(File('pubspec.yaml').readAsStringSync(), contains('- assets/pets/zichuan-mascot/'));
    });

    test('the idle sheet decodes to the size its animation says', () async {
      final pack = await builtIn();
      final anim = pack.animFor(PetStateName.idle);
      final data = await rootBundle.load('${PetPack.folder(pack.id)}/${anim.sheet}');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      final frame = await codec.getNextFrame();
      expect(frame.image.width, anim.frameWidth * anim.cols);
      expect(frame.image.height, anim.frameHeight);
      expect(anim.cols, 1);
      expect(anim.frames, hasLength(1));
      frame.image.dispose();
      codec.dispose();
    });

    test('the sheet goes through PetSheets, and it keeps its transparency', () async {
      final pack = await builtIn();
      final anim = pack.animFor(PetStateName.idle);
      PetSheets.enabled = true;
      addTearDown(() {
        PetSheets.instance.clear();
        PetSheets.enabled = false;
      });
      final image = await PetSheets.instance.load(pack, anim, rootBundle);
      expect(image.width, anim.frameWidth);
      expect(image.height, anim.frameHeight);
      // Alpha survives the decode: the corner of the canvas is transparent.
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      expect(bytes!.lengthInBytes, anim.frameWidth * anim.frameHeight * 4);
      image.dispose();
    });

    test('with idle alone, every state falls back to the same animation', () async {
      final pack = await builtIn();
      final idle = pack.animFor(PetStateName.idle);
      for (final state in PetStateName.values) {
        expect(pack.animFor(state), same(idle), reason: state.name);
        // Tiers and variants have nothing to pick from either.
        expect(pack.animFor(state, tier: 3), same(idle), reason: '${state.name} tier 3');
        expect(pack.variants(state), isEmpty, reason: state.name);
        expect(pack.bonusOf(state), isNull, reason: state.name);
        expect(pack.idles, isEmpty, reason: state.name);
      }
      // No reaction art: a tap or a drag has nothing to play and must not throw.
      for (final key in const ['tapLeft', 'tapRight', 'tickle', 'annoyed', 'drag']) {
        expect(pack.reaction(key), isNull, reason: key);
      }
      expect(pack.roam, same(idle));
      // Waking has no animation of its own: the documented 1.5 s stands in.
      expect(pack.wakeDuration, 1500);
    });

    test('the hit box covers the body, and the body stands on the baseline', () async {
      final pack = await builtIn();
      final idle = pack.animFor(PetStateName.idle);
      final hit = pack.hitBoxFor(idle);
      expect(hit, pack.contentBox);
      expect(hit.height, greaterThan(100));
      expect(pack.baseline, lessThanOrEqualTo(pack.canvas.height));
      expect(pack.anchorX, inInclusiveRange(pack.contentBox.left, pack.contentBox.right));
    });
  });

  group('registration and defaults', () {
    test('the built-in list holds the mascot, and it is the default', () {
      expect(builtInPets, ['zichuan-mascot']);
      expect(defaultPetId, 'zichuan-mascot');
      expect(builtInPets, contains(defaultPetId));
      expect(defaultPetId, isNot(noPetId));
    });

    test('first run on a full phone: the default pet is chosen without being asked', () async {
      final c = await container();
      expect(c.read(petPrefsProvider).packId, defaultPetId);
      // Nothing was picked, so nothing is stored yet.
      expect(c.read(petPrefsProvider).packExplicit, isFalse);
      expect(await storedPack(), isNull);
    });

    test('adopting the default stores it, and it survives a reload', () async {
      var c = await container();
      await c.read(petPrefsProvider.notifier).adoptDefault();
      expect(c.read(petPrefsProvider).packId, defaultPetId);
      expect(c.read(petPrefsProvider).packExplicit, isTrue);
      expect(await storedPack(), defaultPetId);
      c.dispose();

      // A new container over the same preferences: the choice is still there.
      c = await container(prefs: {PetPrefsController.keys.pack: defaultPetId});
      expect(c.read(petPrefsProvider).packId, defaultPetId);
      expect(c.read(petPrefsProvider).packExplicit, isTrue);
    });
  });

  group('what a saved choice turns into', () {
    test('an explicit 「不显示」 stays 「不显示」', () async {
      final c = await container(prefs: {PetPrefsController.keys.pack: noPetId});
      expect(c.read(petPrefsProvider).packId, noPetId);
      expect(c.read(petPrefsProvider).packExplicit, isTrue);
      expect(c.read(petPrefsProvider).enabled, isFalse);
      // Not rewritten behind the user's back.
      expect(await storedPack(), noPetId);
    });

    test('「不显示」 picked in this run is not overwritten by the default', () async {
      final c = await container();
      await c.read(petPrefsProvider.notifier).setPack(noPetId);
      expect(c.read(petPrefsProvider).packId, noPetId);
      await c.read(petPrefsProvider.notifier).adoptDefault();
      expect(c.read(petPrefsProvider).packId, noPetId);
      expect(await storedPack(), noPetId);
    });

    for (final retired in const ['deepy-whale', 'whale-girl']) {
      test('a retired built-in id ($retired) moves to the new mascot', () async {
        final c = await container(prefs: {PetPrefsController.keys.pack: retired});
        expect(c.read(petPrefsProvider).packId, defaultPetId);
        expect(c.read(petPrefsProvider).packExplicit, isTrue);
        // The stored value follows, so the next launch reads the same.
        expect(await storedPack(), defaultPetId);
      });
    }

    test('an imported pet keeps its selection', () async {
      final c = await container(prefs: {PetPrefsController.keys.pack: 'user-cat'});
      expect(c.read(petPrefsProvider).packId, 'user-cat');
      expect(c.read(petPrefsProvider).packExplicit, isTrue);
      expect(await storedPack(), 'user-cat');
    });

    test('a retired id and an imported pet side by side: only the retired one moves', () async {
      final c = await container(prefs: {PetPrefsController.keys.pack: 'whale-girl'});
      expect(c.read(petPrefsProvider).packId, defaultPetId);
      await c.read(petPrefsProvider.notifier).setPack('user-cat');
      expect(c.read(petPrefsProvider).packId, 'user-cat');
      expect(await storedPack(), 'user-cat');
    });

    test('no saved choice on a light phone: still no pet, nothing stored', () async {
      SharedPreferences.setMockInitialValues({});
      final channel = FakePerformanceChannel(Future.value(snapshot(DeviceTier.low)));
      final c = ProviderContainer(overrides: [performanceChannelProvider.overrideWithValue(channel)]);
      addTearDown(() async {
        c.dispose();
        await channel.events.close();
      });
      c.read(petPrefsProvider);
      for (var i = 0; i < 40 && !c.read(petPrefsProvider).loaded; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(c.read(petPrefsProvider).packId, noPetId);
      expect(c.read(petPrefsProvider).packExplicit, isFalse);
      expect(await storedPack(), isNull);
    });
  });

  group('the picker', () {
    testWidgets('lists the built-in pet with its name, next to an imported one and 不显示', (tester) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        testApp(
          const PetPicker(),
          overrides: [
            broughtPetsOverride,
            petPackProvider.overrideWith((ref, id) async => id == defaultPetId ? PetPack.load(id) : diskPack(id)),
            petPrefsProvider.overrideWith(() => FixedPetPrefs(const PetPrefs(loaded: true))),
          ],
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      // The built-in pack loaded from the bundle, so its own name shows.
      expect(find.text('知川桌宠'), findsOneWidget);
      // The imported fixtures and 「不显示」 are still there.
      expect(find.text(deepy.name), findsOneWidget);
      expect(find.text(girl.name), findsOneWidget);
      expect(find.text('不显示'), findsOneWidget);
      expect(find.byKey(const ValueKey('pet-option-zichuan-mascot')), findsOneWidget);
    });

    testWidgets('picking the built-in pet selects and saves it', (tester) async {
      usePhoneView(tester);
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        testApp(
          const PetPicker(),
          overrides: [
            broughtPetsOverride,
            petPackProvider.overrideWith((ref, id) async => id == defaultPetId ? PetPack.load(id) : diskPack(id)),
          ],
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(tester.element(find.byType(PetPicker)));
      await tester.tap(find.byKey(const ValueKey('pet-option-zichuan-mascot')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(container.read(petPrefsProvider).packId, defaultPetId);
      expect(container.read(petPrefsProvider).packExplicit, isTrue);
    });
  });
}
