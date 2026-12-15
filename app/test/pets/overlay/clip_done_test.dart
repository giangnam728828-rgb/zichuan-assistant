// Strict `onClipDone` parsing (Rev.4.2 §7.5, P18/P19).

import 'package:dsh_app/pets/clip_done.dart';
import 'package:dsh_app/pets/clip_identity.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _done({Object? token = 'ov-1-1', Object? generation = 2, Object? reason = 'natural'}) => {
  'clipToken': token,
  'runGeneration': generation,
  'reason': reason,
};

Matcher _invalidDone() => throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'invalid_clip_done'));

void main() {
  group('ClipDone.parse', () {
    test('parses a natural done (P18)', () {
      final done = ClipDone.parse(_done());
      expect(done.clipToken, 'ov-1-1');
      expect(done.runGeneration, 2);
      expect(done.reason, ClipDoneReason.natural);
      expect(done.identity, ClipIdentity.tryCreate('ov-1-1', 2));
    });

    test('parses a cancelled done', () {
      final done = ClipDone.parse(_done(token: 'ov-4-7', generation: 9, reason: 'cancelled'));
      expect(done.clipToken, 'ov-4-7');
      expect(done.runGeneration, 9);
      expect(done.reason, ClipDoneReason.cancelled);
    });

    test('accepts generation 1 and Long.MAX', () {
      expect(ClipDone.parse(_done(generation: 1)).runGeneration, 1);
      expect(ClipDone.parse(_done(generation: clipCounterMax)).runGeneration, clipCounterMax);
    });

    test('keeps the token verbatim', () {
      final done = ClipDone.parse(_done(token: 'OV-1-\u00e9'));
      expect(done.clipToken, 'OV-1-\u00e9');
    });

    test('rejects a non-map payload', () {
      for (final raw in <Object?>[
        null,
        'natural',
        2,
        <Object?>['ov-1-1', 2, 'natural'],
      ]) {
        expect(() => ClipDone.parse(raw), _invalidDone());
      }
    });

    test('rejects a missing key', () {
      for (final key in ['clipToken', 'runGeneration', 'reason']) {
        final map = _done()..remove(key);
        expect(() => ClipDone.parse(map), _invalidDone(), reason: 'missing $key');
      }
    });

    test('rejects an extra key', () {
      final map = _done()..['extra'] = 1;
      expect(() => ClipDone.parse(map), _invalidDone());
    });

    test('rejects blank, empty and over-long tokens (P19)', () {
      expect(() => ClipDone.parse(_done(token: '')), _invalidDone());
      expect(() => ClipDone.parse(_done(token: ' ')), _invalidDone());
      expect(() => ClipDone.parse(_done(token: 'ov\t1')), _invalidDone());
      expect(() => ClipDone.parse(_done(token: 'ov\u00a01')), _invalidDone());
      expect(() => ClipDone.parse(_done(token: 'x' * 257)), _invalidDone());
    });

    test('rejects non-string tokens', () {
      expect(() => ClipDone.parse(_done(token: 1)), _invalidDone());
      expect(() => ClipDone.parse(_done(token: null)), _invalidDone());
    });

    test('rejects non-int or out-of-range generations (P19)', () {
      for (final generation in <Object?>[null, '2', 2.0, 2.5, true, 0, -1, clipCounterMax + 1]) {
        expect(() => ClipDone.parse(_done(generation: generation)), _invalidDone(), reason: '$generation');
      }
    });

    test('rejects unknown, empty and non-string reasons', () {
      for (final reason in <Object?>['ok', 'NATURAL', '', null, 1]) {
        expect(() => ClipDone.parse(_done(reason: reason)), _invalidDone(), reason: '$reason');
      }
    });

    test('toMap round-trips with exactly three keys', () {
      final done = ClipDone.parse(_done(token: 'ov-2-3', generation: 5, reason: 'cancelled'));
      final map = done.toMap();
      expect(map.keys.toList(), ['clipToken', 'runGeneration', 'reason']);
      expect(map, {'clipToken': 'ov-2-3', 'runGeneration': 5, 'reason': 'cancelled'});
      expect(ClipDone.parse(map), done);
    });

    test('equality and hashCode follow identity and reason', () {
      final a = ClipDone.parse(_done());
      final b = ClipDone.parse(_done());
      final c = ClipDone.parse(_done(reason: 'cancelled'));
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(c));
    });
  });
}
