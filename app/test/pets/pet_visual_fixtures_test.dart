// Shared visual-protocol fixtures, read by both this test and the Kotlin
// `PetVisualFixturesTest`. One physical copy of each JSON file, two parsers:
// if the two ends ever disagree on a field, one of the two tests goes red.
//
// The expected files are the contract, not "whatever Dart happens to emit":
// they were written from the protocol table and reviewed by hand.

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/pets/pet_visual.dart';
import 'package:flutter_test/flutter_test.dart';

/// The animation names every fixture may reference. Both ends pass exactly
/// this set, so a fixture can never fail on one side for a missing name.
const _animations = <String>{
  'idle_a',
  'blink_a',
  'tap_a',
  'clipboard_loop',
  'typing_loop',
  'success_a',
  'error_a',
  'sparkle_a',
  'sweep_a',
  'notify_a',
};

Map<String, Object?> _ruleJson(PetStateRule r) => {
  'layout': r.layout.name,
  'clip': r.clip?.name,
  'mood': r.mood.name,
  'legacyAnim': r.legacyAnim,
};

/// The normalised shape both ends compare against. Insertion order is fixed
/// by the literal below, so the JSON is byte-stable.
Map<String, Object?> _normalize(PetVisualParse parsed) {
  final v = parsed.visual;
  if (v == null) return {'ok': false};
  return {
    'ok': true,
    'schemaVersion': v.schemaVersion,
    'defaultLayout': v.defaultLayout.name,
    'startMs': v.startMs,
    'roam': v.roam,
    'layouts': {
      for (final e in v.layouts.entries)
        e.key.name: {
          'canvasW': e.value.canvas.width,
          'canvasH': e.value.canvas.height,
          'anchorX': e.value.anchorX,
          'baseline': e.value.baseline,
          'contentBox': [
            e.value.contentBox.left,
            e.value.contentBox.top,
            e.value.contentBox.width,
            e.value.contentBox.height,
          ],
          'hitBox': [
            e.value.hitBox.left,
            e.value.hitBox.top,
            e.value.hitBox.width,
            e.value.hitBox.height,
          ],
        },
    },
    'clips': {
      for (final e in v.clips.entries)
        e.key.name: {
          'anim': e.value.anim,
          'layout': e.value.layout?.name,
          'loop': e.value.loop,
          'ms': e.value.ms,
          'overlay': e.value.overlay,
        },
    },
    'expressions': {for (final e in v.expressions.entries) e.key.name: e.value},
    'states': {for (final e in v.states.entries) e.key.name: _ruleJson(e.value)},
    'workingPhases': {
      for (final e in v.workingPhases.entries) e.key.name: _ruleJson(e.value),
    },
  };
}

/// Deep compare with a numeric tolerance: Kotlin stores boxes as `Float`, so
/// the two ends can differ in the last few bits of a coordinate and still
/// describe the same geometry.
void _expectDeep(Object? actual, Object? expected, String path) {
  if (expected is num && actual is num) {
    expect(
      (actual.toDouble() - expected.toDouble()).abs(),
      lessThan(1e-6),
      reason: '$path: $actual != $expected',
    );
    return;
  }
  if (expected is Map) {
    expect(actual, isA<Map>(), reason: '$path: not a map');
    final a = actual as Map;
    expect(
      a.keys.map((k) => '$k').toSet(),
      expected.keys.map((k) => '$k').toSet(),
      reason: '$path: key sets differ',
    );
    for (final key in expected.keys) {
      _expectDeep(a['$key'], expected[key], '$path.$key');
    }
    return;
  }
  if (expected is List) {
    expect(actual, isA<List>(), reason: '$path: not a list');
    final a = actual as List;
    expect(a.length, expected.length, reason: '$path: length');
    for (var i = 0; i < expected.length; i++) {
      _expectDeep(a[i], expected[i], '$path[$i]');
    }
    return;
  }
  expect(actual, expected, reason: path);
}

void main() {
  final root = Directory('test/fixtures/pet_visual');
  final expectedDir = Directory('${root.path}/expected');

  test('the fixture set is the agreed one', () {
    expect(root.existsSync(), isTrue, reason: 'run from app/');
    final names = root
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .map((f) => f.uri.pathSegments.last)
        .toList()
      ..sort();
    expect(names, [
      'fractional.json',
      'full_three_layouts.json',
      'minimal.json',
      'missing_optional.json',
      'schema_2.json',
      'string_number.json',
      'unknown_clip.json',
      'unknown_layout.json',
      'wrong_types.json',
      'zero_size_box.json',
    ]);
  });

  for (final file in root.listSync().whereType<File>()) {
    if (!file.path.endsWith('.json')) continue;
    final name = file.uri.pathSegments.last;
    test('$name parses to the agreed shape', () {
      final raw = jsonDecode(file.readAsStringSync());
      final parsed = PetVisual.parse(raw, animations: _animations);
      final actual = _normalize(parsed);

      final expectedFile = File('${expectedDir.path}/$name');
      expect(expectedFile.existsSync(), isTrue, reason: 'missing expected/$name');
      final expected = jsonDecode(expectedFile.readAsStringSync());
      _expectDeep(actual, expected, name);
    });
  }

  group('the rules that bit us before', () {
    test('a fractional millisecond rounds, never truncates', () {
      final parsed = PetVisual.parse(
        jsonDecode(File('${root.path}/fractional.json').readAsStringSync()),
        animations: _animations,
      );
      expect(parsed.visual!.startMs, 401);
      expect(parsed.visual!.clips[PetOverlayClip.idleBreath]!.ms, 401);
      // 133.5 is exactly the tie that `toInt()` and `round()` disagree on.
      expect(parsed.visual!.clips[PetOverlayClip.tap]!.ms, 134);
    });

    test('a fractional canvas keeps its decimals', () {
      final parsed = PetVisual.parse(
        jsonDecode(File('${root.path}/fractional.json').readAsStringSync()),
        animations: _animations,
      );
      final spec = parsed.visual!.layouts[PetLayoutId.standing]!;
      expect(spec.canvas.width, closeTo(640.6, 1e-9));
      expect(spec.canvas.height, closeTo(720.4, 1e-9));
      expect(spec.anchorX, closeTo(320.5, 1e-9));
      expect(spec.baseline, closeTo(712.25, 1e-9));
    });

    test('a number written as a string is not a number', () {
      final parsed = PetVisual.parse(
        jsonDecode(File('${root.path}/string_number.json').readAsStringSync()),
        animations: _animations,
      );
      expect(parsed.visual, isNull, reason: 'the whole block is refused, not half-applied');
    });

    test('roam must be a real boolean', () {
      final parsed = PetVisual.parse(
        jsonDecode(File('${root.path}/wrong_types.json').readAsStringSync()),
        animations: _animations,
      );
      expect(parsed.visual!.roam, isFalse);
    });

    test('an old pack without a visual block is untouched', () {
      final parsed = PetVisual.parse(null, animations: _animations);
      expect(parsed.visual, isNull);
      expect(parsed.problem, isNull, reason: 'no block is not a problem');
    });
  });
}
