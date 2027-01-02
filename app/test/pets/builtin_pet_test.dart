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
import '../support/english_preview.dart';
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
    const animNames = [
      'idle_breath_blink',
      'idle_look_around',
      'idle_soft_sway',
      'thinking_cheek_focus',
      'thinking_look_up',
      'thinking_side_glance',
      'thinking_deep_pause',
      'working_tablet_type',
      'working_tablet_review',
      'working_tablet_confirm',
      'success_celebrate',
      'success_small_nod',
      'error_oops',
      'error_confused_recover',
      'click_wave_hello',
      'click_wink_nod',
      'drag_follow_left',
      'drag_follow_right',
      'wake_up_stretch',
      'trans_idle_to_thinking',
      'trans_thinking_to_working',
      'trans_working_to_success',
      'trans_working_to_idle',
      'acknowledge_gentle',
    ];

    test('loads from rootBundle with the folder name as its id', () async {
      final pack = await builtIn();
      expect(pack.id, 'zichuan-mascot');
      expect(pack.id, defaultPetId);
      expect(pack.name, '知川桌宠');
      expect(pack.canvas, const Size(256, 256));
      expect(pack.pixelArt, isFalse);
      expect(pack.scale, 1);
      expect(pack.anchorX, 128);
      expect(pack.baseline, 236);
      expect(pack.contentBox, const Rect.fromLTWH(55, 21, 146, 215));
      expect(pack.animations.keys, animNames);
      expect(pack.states, {
        'idle': ['idle_breath_blink', 'idle_look_around', 'idle_soft_sway'],
        'thinking': ['thinking_cheek_focus'],
        'working': ['working_tablet_type'],
        'attention': ['success_celebrate', 'success_small_nod'],
        'error': ['error_oops', 'error_confused_recover'],
        'waking': ['wake_up_stretch'],
      });
      // Numbered reaction keys merge into the base: a tap can play either click pose.
      expect(pack.reactions, {
        'tapLeft': ['click_wave_hello', 'click_wink_nod'],
        'tapRight': ['click_wave_hello', 'click_wink_nod'],
        'tickle': ['click_wave_hello', 'click_wink_nod'],
        'dragLeft': ['drag_follow_left'],
        'dragRight': ['drag_follow_right'],
        'drag': ['drag_follow_left'],
        'acknowledge': ['acknowledge_gentle'],
      });
      // Continuous idle rotation, weights 40 / 35 / 25, full loops.
      expect(pack.idleContinuous, isTrue);
      expect(pack.idles.map((i) => i.anim).toList(), ['idle_breath_blink', 'idle_look_around', 'idle_soft_sway']);
      expect(pack.idles.map((i) => i.ms).toList(), [3900, 3900, 3900]);
      expect(pack.idles.map((i) => i.weight).toList(), [40, 35, 25]);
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
      expect(standing.baseline, 236);
      expect(standing.contentBox, const Rect.fromLTWH(55, 21, 146, 215));
      expect(standing.hitBox, const Rect.fromLTWH(58, 21, 140, 215));
      final breath = visual.clips[PetOverlayClip.idleBreath];
      expect(breath, isNotNull);
      expect(breath!.anim, 'idle_breath_blink');
      expect(breath.layout, PetLayoutId.standing);
      expect(breath.overlay, isFalse);
      expect(visual.usable, isTrue);
      expect(visual.clips[PetOverlayClip.tap]?.anim, 'click_wave_hello');
      expect(visual.clips[PetOverlayClip.tap]?.loop, isFalse);
      expect(visual.clips[PetOverlayClip.successEntry]?.anim, 'success_celebrate');
      expect(visual.clips[PetOverlayClip.successEntry]?.loop, isFalse);
      expect(visual.clips[PetOverlayClip.errorEntry]?.anim, 'error_oops');
      expect(visual.clips[PetOverlayClip.errorEntry]?.loop, isFalse);
      expect(visual.states.length, greaterThanOrEqualTo(4));
      // Real frames: a 39-frame idle on a 3-column sheet (13 rows).
      expect(pack.animations['idle_breath_blink']!.frames, hasLength(39));
      expect(pack.animations['idle_breath_blink']!.cols, 3);
      expect((pack.animations['idle_breath_blink']!.frames.length + 2) ~/ 3, 13);
      expect(visual.roam, isFalse);
      expect(pack.roamEnabled, isFalse);
    });

    test('all twenty-four animations match the V3 manifest: frames, grid, ms, loop policy', () async {
      final pack = await builtIn();
      // name → (frames, frame ms, loop), from V3 asset_manifest.json.
      const expected = {
        'idle_breath_blink': (39, 100, true),
        'idle_look_around': (39, 100, true),
        'idle_soft_sway': (39, 100, true),
        'thinking_cheek_focus': (38, 100, true),
        'thinking_look_up': (38, 100, true),
        'thinking_side_glance': (38, 100, true),
        'thinking_deep_pause': (38, 100, true),
        'working_tablet_type': (30, 91, true),
        'working_tablet_review': (30, 91, true),
        'working_tablet_confirm': (30, 91, false),
        'success_celebrate': (25, 83, false),
        'success_small_nod': (25, 83, false),
        'error_oops': (25, 83, false),
        'error_confused_recover': (25, 83, false),
        'click_wave_hello': (21, 83, false),
        'click_wink_nod': (21, 83, false),
        'drag_follow_left': (26, 83, false),
        'drag_follow_right': (26, 83, false),
        'wake_up_stretch': (30, 83, false),
        'trans_idle_to_thinking': (16, 77, false),
        'trans_thinking_to_working': (16, 77, false),
        'trans_working_to_success': (16, 77, false),
        'trans_working_to_idle': (16, 77, false),
        'acknowledge_gentle': (22, 77, false),
      };
      expect(pack.animations.keys.toSet(), expected.keys.toSet());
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
        expect((anim.frames.length + 2) ~/ 3, (count + 2) ~/ 3, reason: name);
      }
      expect([for (final a in pack.animations.values) a.frames.length].fold<int>(0, (s, n) => s + n), 669);
      expect(pack.tiers, isEmpty);
      expect(pack.roamAnim, isNull);
      expect(pack.rotationPools.keys, ['thinking', 'working']);
      expect(pack.rotationPools['thinking']!.anims.map((e) => e.anim), [
        'thinking_cheek_focus',
        'thinking_look_up',
        'thinking_side_glance',
        'thinking_deep_pause',
      ]);
      expect(pack.rotationPools['working']!.anims.map((e) => e.anim), ['working_tablet_type', 'working_tablet_review']);
      expect(pack.transitions, {
        'idle->thinking': 'trans_idle_to_thinking',
        'thinking->working': 'trans_thinking_to_working',
        'working->attention': 'trans_working_to_success',
        'working->idle': 'trans_working_to_idle',
      });
      expect(pack.sequences, {
        'attention': ['success_celebrate', 'success_small_nod'],
      });
      expect(pack.bonus['working']!.anims, ['working_tablet_confirm']);
      expect(pack.bonus['error']!.anims, ['error_confused_recover']);
    });

    test('pack.json on disk is the one that loads, and it sits where pubspec declares it', () {
      final raw = File('assets/pets/zichuan-mascot/pack.json').readAsStringSync();
      expect((jsonDecode(raw) as Map)['id'], 'zichuan-mascot');
      final root = jsonDecode(raw) as Map;
      expect((root['animations'] as Map).keys.toSet(), animNames.toSet());
      for (final sheet in animNames) {
        expect(File('assets/pets/zichuan-mascot/$sheet.png').existsSync(), isTrue, reason: sheet);
      }
      expect(File('assets/pets/zichuan-mascot/extras.png').existsSync(), isFalse);
      expect(
        Directory('assets/pets/zichuan-mascot')
            .listSync()
            .whereType<File>()
            .every((f) => f.path.endsWith('.png') || f.path.endsWith('pack.json')),
        isTrue,
      );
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
        frame.image.dispose();
        codec.dispose();
      }
    });

    test('the idle sheet goes through PetSheets, and it keeps its transparency', () async {
      final pack = await builtIn();
      final anim = pack.animFor(PetStateName.idle);
      PetSheets.enabled = true;
      addTearDown(() {
        PetSheets.instance.clear();
        PetSheets.enabled = false;
      });
      final image = await PetSheets.instance.load(pack, anim, rootBundle);
      final rows = (anim.frames.map((f) => f.i).reduce((a, b) => a > b ? a : b) ~/ anim.cols) + 1;
      expect(image.width, anim.frameWidth * anim.cols);
      expect(image.height, anim.frameHeight * rows);
      expect(image.height, 3328);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      expect(bytes!.lengthInBytes, anim.frameWidth * anim.cols * anim.frameHeight * rows * 4);
      expect(bytes.getUint8(3), 0, reason: 'top-left alpha of cell 0 is 0');
      image.dispose();
    });

    test('the mapped states play their own animations, and the rest fall back to idle', () async {
      final pack = await builtIn();
      final idle = pack.animFor(PetStateName.idle);
      expect(idle.name, 'idle_breath_blink');
      expect(pack.animFor(PetStateName.thinking).name, 'thinking_cheek_focus');
      expect(pack.animFor(PetStateName.working).name, 'working_tablet_type');
      expect(pack.animFor(PetStateName.error).name, 'error_oops');
      expect(pack.animFor(PetStateName.attention).name, 'success_celebrate');
      expect(pack.animFor(PetStateName.waking).name, 'wake_up_stretch');
      for (final state in [
        PetStateName.notification,
        PetStateName.juggling,
        PetStateName.sweeping,
        PetStateName.carrying,
        PetStateName.sleeping,
      ]) {
        expect(pack.animFor(state), same(idle), reason: state.name);
      }
      // Variants and pools.
      expect(pack.variants(PetStateName.thinking), isEmpty);
      expect(pack.variants(PetStateName.working), isEmpty);
      expect(pack.variants(PetStateName.attention).map((a) => a.name), ['success_small_nod']);
      expect(pack.variants(PetStateName.error).map((a) => a.name), ['error_confused_recover']);
      expect(pack.bonusOf(PetStateName.working)!.anims, ['working_tablet_confirm']);
      expect(pack.bonusOf(PetStateName.error)!.chance, 0.5);
      expect(pack.rotationOf('thinking')!.anims, hasLength(4));
      expect(pack.rotationOf('working')!.anims, hasLength(2));
      expect(pack.rotationOf('idle'), isNull);
      expect(pack.sequenceOf('attention').map((a) => a.name), ['success_celebrate', 'success_small_nod']);
      expect(pack.transitionFor('idle', 'thinking'), 'trans_idle_to_thinking');
      expect(pack.transitionFor('thinking', 'working'), 'trans_thinking_to_working');
      expect(pack.transitionFor('working', 'attention'), 'trans_working_to_success');
      expect(pack.transitionFor('working', 'idle'), 'trans_working_to_idle');
      expect(pack.transitionFor('idle', 'idle'), isNull);
      expect(pack.transitionFor('error', 'attention'), isNull);
      for (final state in PetStateName.values) {
        expect(pack.animFor(state, tier: 3), same(pack.animFor(state)), reason: '${state.name} tier 3');
      }
      expect(pack.reaction('tapLeft')?.name, 'click_wave_hello');
      expect(pack.reaction('tapRight')?.name, 'click_wave_hello');
      expect(pack.reaction('tickle')?.name, 'click_wave_hello');
      expect(pack.reaction('drag')?.name, 'drag_follow_left');
      expect(pack.reaction('dragLeft')?.name, 'drag_follow_left');
      expect(pack.reaction('dragRight')?.name, 'drag_follow_right');
      expect(pack.reaction('acknowledge')?.name, 'acknowledge_gentle');
      expect(pack.reaction('annoyed'), isNull);
      expect(pack.roam, same(idle));
      // Every V3 animation has a live use: states, reactions, pools, transitions, sequences, bonus.
      final used = {
        ...pack.states.values.expand((v) => v),
        ...pack.reactions.values.expand((v) => v),
        ...pack.idles.map((i) => i.anim),
        ...pack.rotationPools.values.expand((p) => p.anims.map((e) => e.anim)),
        ...pack.transitions.values,
        ...pack.sequences.values.expand((v) => v),
        ...pack.bonus.values.expand((b) => b.anims),
      };
      expect(used, {
        'idle_breath_blink',
        'idle_look_around',
        'idle_soft_sway',
        'thinking_cheek_focus',
        'thinking_look_up',
        'thinking_side_glance',
        'thinking_deep_pause',
        'working_tablet_type',
        'working_tablet_review',
        'working_tablet_confirm',
        'success_celebrate',
        'success_small_nod',
        'error_oops',
        'error_confused_recover',
        'click_wave_hello',
        'click_wink_nod',
        'drag_follow_left',
        'drag_follow_right',
        'wake_up_stretch',
        'trans_idle_to_thinking',
        'trans_thinking_to_working',
        'trans_working_to_success',
        'trans_working_to_idle',
        'acknowledge_gentle',
      });
      // acknowledge_gentle is a callable reaction only: no business event matches it yet.
      expect(pack.reactions.keys, contains('acknowledge'));
      // Wake length comes from wake_up_stretch: 30 × 83 ms = 2490 ms.
      expect(pack.wakeDuration, 2490);
      // Success chain (1232 + 2075 + 2075 = 5382 ms) behind a boundary wait of up to one working loop
      // (2730 ms) needs 8112 ms worst case: 8600 ms (>= the 5800 floor).
      expect(pack.minDisplay['attention'], 8600);
      expect(pack.autoReturn['attention'], 8600);
      expect(pack.minDisplay['error'], isNull);
      expect(pack.autoReturn['error'], isNull);
    });

    test('the body box and hit box are measured from the V2 art, standing on its baseline', () async {
      final pack = await builtIn();
      final idle = pack.animFor(PetStateName.idle);
      final hit = pack.hitBoxFor(idle);
      expect(hit, const Rect.fromLTWH(58, 21, 140, 215));
      expect(pack.contentBox, const Rect.fromLTWH(55, 21, 146, 215));
      expect(pack.hitBoxes['wide'], const Rect.fromLTWH(55, 21, 146, 215));
      expect(pack.hitBoxes['sleeping'], hit);
      expect(hit.height, greaterThan(100));
      expect(pack.baseline, 236);
      expect(pack.baseline, lessThanOrEqualTo(pack.canvas.height));
      expect(pack.anchorX, 128);
      expect(pack.anchorX, inInclusiveRange(pack.contentBox.left, pack.contentBox.right));
      // One fixed hit box for every animation: no jump on state change.
      for (final anim in pack.animations.values) {
        expect(pack.hitBoxFor(anim), hit, reason: anim.name);
      }
      expect(
        pack.animations.values.map((a) => a.box).reduce((a, b) => a.expandToInclude(b)),
        const Rect.fromLTWH(0, 0, 256, 256),
      );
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

    testWidgets('English picker names the mascot and keeps imported/none labels distinct', (tester) async {
      useEnglish();
      usePhoneView(tester);
      final mascot = (await tester.runAsync(builtIn))!;
      await tester.pumpWidget(
        testApp(
          inEnglish(const PetPicker()),
          overrides: [
            broughtPetsOverride,
            petPackProvider.overrideWith((ref, id) async => id == defaultPetId ? mascot : diskPack(id)),
            petPrefsProvider.overrideWith(() => FixedPetPrefs(const PetPrefs(loaded: true))),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Zichuan Mascot'), findsOneWidget);
      expect(find.text('Imported pet'), findsNothing, reason: 'named imported packs keep their pack name');
      expect(find.text(deepy.name), findsOneWidget);
      expect(find.text(girl.name), findsOneWidget);
      expect(find.text('None'), findsOneWidget);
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
