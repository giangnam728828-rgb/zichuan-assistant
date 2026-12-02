// 互动设置（A5/A6，方案 §9）：走动 / 随机互动 / 亲密动作 / 频率的持久化，
// 重启后恢复，未知值回落默认；默认全开、标准频率。
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProviderContainer> loaded(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.listen(petPrefsProvider, (_, _) {});
    await pumpEventQueue();
    expect(container.read(petPrefsProvider).loaded, isTrue);
    return container;
  }

  test('defaults: strolls, idle moments and affection on, normal pace', () async {
    final prefs = (await loaded({})).read(petPrefsProvider);
    expect(prefs.wander, isTrue);
    expect(prefs.playful, isTrue);
    expect(prefs.affection, isTrue);
    expect(prefs.idlePace, PetIdlePace.normal);
  });

  test('interaction switches and pace survive preference reload', () async {
    final c = await loaded({});
    final controller = c.read(petPrefsProvider.notifier);
    await controller.setWander(false);
    await controller.setPlayful(false);
    await controller.setAffection(false);
    await controller.setIdlePace(PetIdlePace.lively);
    final persisted = await SharedPreferences.getInstance();
    final second = await loaded({
      PetPrefsController.keys.wander: persisted.getBool(PetPrefsController.keys.wander)!,
      PetPrefsController.keys.playful: persisted.getBool(PetPrefsController.keys.playful)!,
      PetPrefsController.keys.affection: persisted.getBool(PetPrefsController.keys.affection)!,
      PetPrefsController.keys.idlePace: persisted.getString(PetPrefsController.keys.idlePace)!,
    });
    final restored = second.read(petPrefsProvider);
    expect(restored.wander, isFalse);
    expect(restored.playful, isFalse);
    expect(restored.affection, isFalse);
    expect(restored.idlePace, PetIdlePace.lively);
    expect(restored.copyWith(wander: true), isNot(restored));
    expect(restored.copyWith(idlePace: PetIdlePace.calm), isNot(restored));
  });

  test('unknown pace name falls back to normal', () async {
    final prefs = (await loaded({PetPrefsController.keys.idlePace: 'future-pace'})).read(petPrefsProvider);
    expect(prefs.idlePace, PetIdlePace.normal);
  });

  test('pace scales: calm doubles, lively compresses', () {
    expect(PetIdlePace.calm.scale, 2.0);
    expect(PetIdlePace.normal.scale, 1.0);
    expect(PetIdlePace.lively.scale, 0.6);
  });
}