// Dart-side identity values for tokenized overlay clips (Rev.4.2 §7.1).
//
// Only Dart creates clip identities; the native side stores and echoes them.
// Values are kept exactly as created: no trim, no lower-casing, no Unicode
// normalisation. Counters are fail-closed: on saturation they return null
// instead of wrapping or reusing an identity.

import 'package:flutter/foundation.dart';

/// Upper bound for generation, requestId, runtime instance and sequence
/// counters (signed 64-bit `Long.MAX_VALUE`).
const int clipCounterMax = 0x7FFFFFFFFFFFFFFF;

/// A validated clip identity: a non-blank token and a positive generation.
@immutable
class ClipIdentity {
  const ClipIdentity._(this.clipToken, this.runGeneration);

  /// Token echoed back by the native side; preserved verbatim.
  final String clipToken;

  /// Run generation, `1..clipCounterMax`.
  final int runGeneration;

  /// Validates [token] and [generation] strictly.
  ///
  /// Returns null if [token] is not a [String] of 1..256 code units, contains
  /// any Unicode whitespace, or if [generation] is not a strict [int] in
  /// `1..clipCounterMax`.
  static ClipIdentity? tryCreate(Object? token, Object? generation) {
    if (token is! String || token.isEmpty || token.length > 256) return null;
    if (_hasWhitespace(token)) return null;
    if (generation is! int || generation < 1 || generation > clipCounterMax) return null;
    return ClipIdentity._(token, generation);
  }

  Map<String, Object?> toMap() => {'clipToken': clipToken, 'runGeneration': runGeneration};

  @override
  bool operator ==(Object other) =>
      other is ClipIdentity && other.clipToken == clipToken && other.runGeneration == runGeneration;

  @override
  int get hashCode => Object.hash(clipToken, runGeneration);

  @override
  String toString() => 'ClipIdentity($clipToken, gen $runGeneration)';
}

bool _hasWhitespace(String value) {
  for (final unit in value.codeUnits) {
    if (_isUnicodeWhitespace(unit)) return true;
  }
  return false;
}

bool _isUnicodeWhitespace(int unit) {
  if (unit <= 0x20) return unit == 0x20 || (unit >= 0x09 && unit <= 0x0D);
  if (unit < 0x85) return false;
  return unit == 0x85 || // NEL
      unit == 0xA0 || // NBSP
      unit == 0x1680 || // ogham space
      (unit >= 0x2000 && unit <= 0x200A) || // en quad .. hair space
      unit == 0x2028 || // line separator
      unit == 0x2029 || // paragraph separator
      unit == 0x202F || // narrow no-break space
      unit == 0x205F || // medium mathematical space
      unit == 0x3000 || // ideographic space
      unit == 0xFEFF; // BOM / zero-width no-break space
}

/// Issues monotonic tokens for one runtime instance.
///
/// Every instance gets a process-wide instance number; tokens are
/// `ov-<runtimeInstance>-<seq>` with `seq` starting at 1. On saturation the
/// sequence fails closed: [tryNext] returns null forever (no wrap, no reuse).
class ClipTokenSequence {
  ClipTokenSequence() : _runtimeInstance = _allocateRuntimeInstance(), _seq = 0;

  @visibleForTesting
  ClipTokenSequence.injected({required int runtimeInstance, int seq = 0})
    : assert(runtimeInstance >= 0),
      assert(seq >= 0),
      _runtimeInstance = runtimeInstance,
      _seq = seq;

  static int _nextRuntimeInstance = 0;

  static int _allocateRuntimeInstance() {
    if (_nextRuntimeInstance >= clipCounterMax) return clipCounterMax;
    return ++_nextRuntimeInstance;
  }

  final int _runtimeInstance;
  int _seq;

  /// Process-wide prefix of this sequence.
  int get runtimeInstance => _runtimeInstance;

  /// Last issued sequence number (0 before the first token).
  int get currentSeq => _seq;

  /// Returns the next fresh token, or null when this sequence is saturated.
  String? tryNext() {
    if (_runtimeInstance <= 0 || _runtimeInstance >= clipCounterMax) return null;
    if (_seq >= clipCounterMax) return null;
    _seq++;
    return 'ov-$_runtimeInstance-$_seq';
  }
}
