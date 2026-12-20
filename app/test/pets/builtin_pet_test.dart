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
      expect(pack.canvas, const Size(256, 256));
      // Smooth art: not pixel art, one sheet pixel per canvas pixel.
      expect(pack.pixelArt, isFalse);
      expect(pack.scale, 1);
      expect(pack.animations.keys, ['idle', 'click', 'drag_follow', 'thinking', 'working', 'success', 'error']);
      expect(pack.states, {
        'idle': ['idle'],
        'thinking': ['thinking'],
        'working': ['working'],
        'error': ['error'],
        'attention': ['success'],
      });
      expect(pack.reactions, {
        'tapLeft': ['click'],
        'tapRight': ['click'],
        'tickle': ['click'],
        'drag': ['drag_follow'],
      });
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
      expect(standing!.canvas, const Size(256, 256));
      expect(standing.anchorX, 128);
      expect(standing.baseline, 244);
      expect(standing.contentBox, const Rect.fromLTWH(24, 20, 208, 224));
      // idleBreath points at the six-frame idle on standing.
      final breath = visual.clips[PetOverlayClip.idleBreath];
      expect(breath, isNotNull);
      expect(breath!.anim, 'idle');
      expect(breath.layout, PetLayoutId.standing);
      expect(breath.overlay, isFalse);
      expect(visual.usable, isTrue);
      expect(visual.clips[PetOverlayClip.tap]?.anim, 'click');
      expect(visual.clips[PetOverlayClip.tap]?.loop, isFalse);
      expect(visual.clips[PetOverlayClip.successEntry]?.anim, 'success');
      expect(visual.clips[PetOverlayClip.errorEntry]?.anim, 'error');
      expect(visual.states.length, greaterThanOrEqualTo(4));
      // Real frames now: six idle frames on a 3-column sheet.
      expect(pack.animations['idle']!.frames, hasLength(6));
      expect(pack.animations['idle']!.cols, 3);
      // And it does not roam.
      expect(visual.roam, isFalse);
      expect(pack.roamEnabled, isFalse);
    });

    test('every state plays its own sheet with the manifest frame count, fps and loop policy', () async {
      final pack = await builtIn();
      // frame count, frame ms, loop — from the supplied manifest.json.
      const expected = {
        'idle': (6, 250, true),
        'click': (4, 143, false),
        'drag_follow': (6, 125, true),
        'thinking': (5, 250, true),
        'working': (5, 200, true),
        'success': (5, 125, false),
        'error': (5, 250, true),
      };
      for (final MapEntry(key: name, value: (count, ms, loop)) in expected.entries) {
        final anim = pack.animations[name]!;
        expect(anim.sheet, '$name.png');
        expect(anim.frameWidth, 256);
        expect(anim.frameHeight, 256);
        expect(anim.cols, 3);
        expect(anim.box, const Rect.fromLTWH(0, 0, 256, 256));
        expect(anim.frames, hasLength(count), reason: name);
        expect([for (final f in anim.frames) f.i], [for (var i = 0; i < count; i++) i], reason: name);
        expect([for (final f in anim.frames) f.ms], everyElement(ms), reason: name);
        expect(anim.loop, loop, reason: name);
        expect(anim.durationMs, count * ms, reason: name);
      }
      // No fake extras animation, no random idle pool, no bonus/roam.
      expect(pack.animations.containsKey('extras'), isFalse);
      expect(pack.idles, isEmpty);
      expect(pack.tiers, isEmpty);
      expect(pack.bonus, isEmpty);
      expect(pack.roamAnim, isNull);
    });

    test('pack.json on disk is the one that loads, and it sits where pubspec declares it', () {
      final raw = File('assets/pets/zichuan-mascot/pack.json').readAsStringSync();
      expect((jsonDecode(raw) as Map)['id'], 'zichuan-mascot');
      const sheets = ['idle', 'click', 'drag_follow', 'thinking', 'working', 'success', 'error'];
      for (final sheet in sheets) {
        expect(File('assets/pets/zichuan-mascot/$sheet.png').existsSync(), isTrue, reason: sheet);
      }
      expect(File('assets/pets/zichuan-mascot/extras.png').existsSync(), isFalse);
      expect(File('pubspec.yaml').readAsStringSync(), contains('- assets/pets/zichuan-mascot/'));
    });

    test('every sheet decodes to the grid its animation says', () async {
      final pack = await builtIn();
      for (final anim in pack.animations.values) {
        final data = await rootBundle.load('${PetPack.folder(pack.id)}/${anim.sheet}');
        final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
        final frame = await codec.getNextFrame();
        final last = anim.frames.map((f) => f.i).reduce((a, b) => a > b ? a : b);
        final rows = (last ~/ anim.cols) + 1;
        expect(frame.image.width, anim.frameWidth * anim.cols, reason: anim.name);
        expect(frame.image.height, anim.frameHeight * rows, reason: anim.name);
        expect(frame.image.height, 512, reason: 'two rows for every state');
        frame.image.dispose();
        codec.dispose();
      }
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
      expect(image.width, anim.frameWidth * anim.cols);
      expect(image.height, anim.frameHeight * 2);
      // Alpha survives the decode: the corner of every cell is transparent.
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      expect(bytes!.lengthInBytes, anim.frameWidth * anim.cols * anim.frameHeight * 2 * 4);
      expect(bytes.getUint8(3), 0, reason: 'top-left alpha of cell 0 is 0');
      image.dispose();
    });

    test('the mapped states play their own animations, and the rest fall back to idle', () async {
      final pack = await builtIn();
      final idle = pack.animFor(PetStateName.idle);
      expect(idle.name, 'idle');
      expect(pack.animFor(PetStateName.thinking).name, 'thinking');
      expect(pack.animFor(PetStateName.working).name, 'working');
      expect(pack.animFor(PetStateName.error).name, 'error');
      // A finished turn is attention; its success plays once at the state.
      expect(pack.animFor(PetStateName.attention).name, 'success');
      for (final state in [
        PetStateName.notification,
        PetStateName.juggling,
        PetStateName.sweeping,
        PetStateName.carrying,
        PetStateName.sleeping,
        PetStateName.waking,
      ]) {
        expect(pack.animFor(state), same(idle), reason: state.name);
      }
      for (final state in PetStateName.values) {
        expect(pack.animFor(state, tier: 3), same(pack.animFor(state)), reason: '${state.name} tier 3');
        expect(pack.variants(state), isEmpty, reason: state.name);
        expect(pack.bonusOf(state), isNull, reason: state.name);
      }
      expect(pack.idles, isEmpty);
      // Click and drag reactions exist; annoyed does not.
      expect(pack.reaction('tapLeft')?.name, 'click');
      expect(pack.reaction('tapRight')?.name, 'click');
      expect(pack.reaction('tickle')?.name, 'click');
      expect(pack.reaction('drag')?.name, 'drag_follow');
      expect(pack.reaction('annoyed'), isNull);
      // Only the mapped states ever draw; extras is never selected.
      expect(pack.roam, same(idle));
      expect(
        {...pack.states.values.expand((v) => v), ...pack.reactions.values.expand((v) => v)},
        {'idle', 'thinking', 'working', 'error', 'success', 'click', 'drag_follow'},
      );
      // Waking has no animation of its own: the documented 1.5 s stands in.
      expect(pack.wakeDuration, 1500);
    });

    test('the hit box covers the body, and the body stands on the baseline', () async {
      final pack = await builtIn();
      final idle = pack.animFor(PetStateName.idle);
      final hit = pack.hitBoxFor(idle);
      expect(hit, pack.contentBox);
      expect(hit, const Rect.fromLTWH(24, 20, 208, 224));
      expect(hit.height, greaterThan(100));
      expect(pack.baseline, lessThanOrEqualTo(pack.canvas.height));
      expect(pack.baseline, 244);
      expect(pack.anchorX, 128);
      expect(pack.anchorX, inInclusiveRange(pack.contentBox.left, pack.contentBox.right));
      // The same fixed hit box is used for every animation: no jump on state change.
      for (final anim in [
        for (final n in ['click', 'drag_follow', 'thinking', 'working', 'success', 'error']) pack.animations[n]!,
      ]) {
        expect(pack.hitBoxFor(anim), hit, reason: anim.name);
      }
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
