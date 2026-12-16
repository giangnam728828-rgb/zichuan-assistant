// S8: Native six-key status fixture parsed by the strict Dart contract.

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/pets/overlay_channel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sixKeys = [
    'statusVersion',
    'windowEpoch',
    'activeClipToken',
    'clipClockRunning',
    'companionRendering',
    'windowAttached',
  ];

  Map<String, Object?> sharedSample() {
    final file = File('test/fixtures/native_status_sample.json');
    expect(file.existsSync(), isTrue, reason: 'shared Native/Dart fixture must exist');
    return (jsonDecode(file.readAsStringSync()) as Map).cast<String, Object?>();
  }

  group('S8 native six-key status sample', () {
    test('shared sample parses into a complete PetOverlayStatus', () {
      final map = sharedSample();
      expect(map.keys.toSet().containsAll(sixKeys), isTrue);
      final status = PetOverlayStatus.fromMap(map);
      expect(status.hasClipStatusFields, isTrue);
      expect(status.statusVersion, 7);
      expect(status.windowEpoch, 3);
      expect(status.activeClipToken, 'ov-7-1');
      expect(status.clipClockRunning, isTrue);
      expect(status.companionRendering, isFalse);
      expect(status.windowAttached, isTrue);
      expect(status.enabled, isTrue);
      expect(status.permission, PetOverlayPermission.granted);
      expect(status.packKey, 'p@medium');
    });

    test('missing any of the six keys fails closed', () {
      final map = sharedSample();
      for (final key in sixKeys) {
        final missing = Map<String, Object?>.from(map)..remove(key);
        final status = PetOverlayStatus.fromMap(missing);
        expect(status.hasClipStatusFields, isFalse, reason: 'missing $key');
      }
    });

    test('wrong six-key types fail closed', () {
      final map = sharedSample();
      final bad = <String, Object?>{
        'statusVersion': '7',
        'windowEpoch': 3.0,
        'activeClipToken': 1,
        'clipClockRunning': 1,
        'companionRendering': 'false',
        'windowAttached': null,
      };
      for (final entry in bad.entries) {
        final copy = Map<String, Object?>.from(map)..[entry.key] = entry.value;
        expect(PetOverlayStatus.fromMap(copy).hasClipStatusFields, isFalse, reason: entry.key);
      }
    });
  });
}
