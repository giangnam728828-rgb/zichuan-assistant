// Clip identity and token sequence boundaries (Rev.4.2 §7.1).

import 'package:dsh_app/pets/clip_identity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ClipIdentity.tryCreate', () {
    test('accepts a token and generation inside the bounds', () {
      final identity = ClipIdentity.tryCreate('ov-1-1', 2);
      expect(identity, isNotNull);
      expect(identity!.clipToken, 'ov-1-1');
      expect(identity.runGeneration, 2);
    });

    test('accepts token length 1 and 256, generation 1 and Long.MAX', () {
      final shortest = ClipIdentity.tryCreate('a', 1);
      final longest = ClipIdentity.tryCreate('x' * 256, clipCounterMax);
      expect(shortest, isNotNull);
      expect(shortest!.runGeneration, 1);
      expect(longest, isNotNull);
      expect(longest!.clipToken.length, 256);
      expect(longest.runGeneration, clipCounterMax);
    });

    test('rejects an empty token and tokens longer than 256', () {
      expect(ClipIdentity.tryCreate('', 2), isNull);
      expect(ClipIdentity.tryCreate('x' * 257, 2), isNull);
    });

    test('rejects every Unicode whitespace character', () {
      const whitespace = <int>[
        0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, //
        0x85, 0xA0, 0x1680, 0x2000, 0x2003, 0x200A, //
        0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF,
      ];
      for (final unit in whitespace) {
        final token = 'ov${String.fromCharCode(unit)}1';
        expect(ClipIdentity.tryCreate(token, 2), isNull, reason: 'U+${unit.toRadixString(16).toUpperCase()}');
      }
      expect(ClipIdentity.tryCreate('  ', 2), isNull);
      expect(ClipIdentity.tryCreate('\t\n', 2), isNull);
    });

    test('keeps the token verbatim: no trim, lower-casing or normalisation', () {
      final upper = ClipIdentity.tryCreate('OV-1-1', 2)!;
      final lower = ClipIdentity.tryCreate('ov-1-1', 2)!;
      expect(upper.clipToken, 'OV-1-1');
      expect(upper, isNot(lower));
      expect(upper.hashCode, isNot(lower.hashCode));

      final nfc = ClipIdentity.tryCreate('\u00e9', 2)!;
      final nfd = ClipIdentity.tryCreate('e\u0301', 2)!;
      expect(nfd.clipToken, 'e\u0301');
      expect(nfd.clipToken.length, 2);
      expect(nfd, isNot(nfc));
    });

    test('rejects non-string tokens', () {
      expect(ClipIdentity.tryCreate(null, 2), isNull);
      expect(ClipIdentity.tryCreate(1, 2), isNull);
      expect(ClipIdentity.tryCreate(<String, Object?>{}, 2), isNull);
      expect(ClipIdentity.tryCreate(['ov-1-1'], 2), isNull);
    });

    test('rejects non-int generations', () {
      expect(ClipIdentity.tryCreate('ov-1-1', null), isNull);
      expect(ClipIdentity.tryCreate('ov-1-1', '2'), isNull);
      expect(ClipIdentity.tryCreate('ov-1-1', 2.0), isNull);
      expect(ClipIdentity.tryCreate('ov-1-1', true), isNull);
    });

    test('rejects out-of-range generations', () {
      expect(ClipIdentity.tryCreate('ov-1-1', 0), isNull);
      expect(ClipIdentity.tryCreate('ov-1-1', -1), isNull);
      expect(ClipIdentity.tryCreate('ov-1-1', clipCounterMax + 1), isNull);
    });

    test('equality and toMap use the exact two fields', () {
      final a = ClipIdentity.tryCreate('ov-1-1', 2)!;
      final b = ClipIdentity.tryCreate('ov-1-1', 2)!;
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a.toMap(), {'clipToken': 'ov-1-1', 'runGeneration': 2});
      expect(a.toMap().keys, ['clipToken', 'runGeneration']);
    });
  });

  group('ClipTokenSequence', () {
    test('issues ov-runtime-seq tokens monotonically from 1', () {
      final sequence = ClipTokenSequence();
      final r = sequence.runtimeInstance;
      expect(r, greaterThan(0));
      expect(sequence.currentSeq, 0);
      expect(sequence.tryNext(), 'ov-$r-1');
      expect(sequence.tryNext(), 'ov-$r-2');
      expect(sequence.tryNext(), 'ov-$r-3');
      expect(sequence.currentSeq, 3);
    });

    test('two sequences never share a runtime prefix', () {
      final first = ClipTokenSequence();
      final second = ClipTokenSequence();
      expect(second.runtimeInstance, greaterThan(first.runtimeInstance));
      expect(first.tryNext(), isNot(second.tryNext()));
    });

    test('fails closed at the sequence ceiling without wrapping or reuse', () {
      final sequence = ClipTokenSequence.injected(runtimeInstance: 7, seq: clipCounterMax - 1);
      final last = sequence.tryNext();
      expect(last, 'ov-7-$clipCounterMax');
      expect(sequence.tryNext(), isNull);
      expect(sequence.tryNext(), isNull);
      expect(sequence.currentSeq, clipCounterMax);
    });

    test('fails closed when injected at Long.MAX sequence', () {
      final sequence = ClipTokenSequence.injected(runtimeInstance: 7, seq: clipCounterMax);
      expect(sequence.tryNext(), isNull);
      expect(sequence.currentSeq, clipCounterMax);
    });

    test('fails closed when the runtime instance is saturated', () {
      final sequence = ClipTokenSequence.injected(runtimeInstance: clipCounterMax);
      expect(sequence.tryNext(), isNull);
      expect(sequence.tryNext(), isNull);
    });

    test('rejects a non-positive injected runtime instance', () {
      final sequence = ClipTokenSequence.injected(runtimeInstance: 0);
      expect(sequence.tryNext(), isNull);
    });

    test('many tokens stay unique and strictly increasing', () {
      final sequence = ClipTokenSequence.injected(runtimeInstance: 3);
      final tokens = [for (var i = 0; i < 100; i++) sequence.tryNext()!];
      expect(tokens.toSet().length, 100);
      expect(tokens.first, 'ov-3-1');
      expect(tokens.last, 'ov-3-100');
    });
  });
}
