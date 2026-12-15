// Strict `requestClip` / `onClipRequestSettled` / grant-reject structures
// (Rev.4.2 §7.2–§7.4). Parsing validates shape, types and numeric ranges only;
// pack ownership and duration matching are strategy checks (S5).

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'clip_identity.dart';

/// Longest accepted animation name.
const int clipRequestAnimationMaxLength = 128;

/// Bounds for `durationMs` in a clip request.
const int clipRequestDurationMinMs = 1;
const int clipRequestDurationMaxMs = 600000;

enum ClipRequestKind { tapLeft, tapRight }

/// Result of parsing a `requestClip` payload. Never throws: malformed payloads
/// keep a provable `requestId` (when present) and the original raw value so
/// the runtime can run its stale/new/unproven classification.
@immutable
sealed class ClipRequestMessage {
  const ClipRequestMessage();

  /// Original payload, preserved verbatim.
  Object? get raw;

  /// Strict int requestId in `1..clipCounterMax`, only when provable.
  int? get requestId;
}

@immutable
final class ClipRequestValid extends ClipRequestMessage {
  const ClipRequestValid({
    required this.requestId,
    required this.kind,
    required this.animation,
    required this.durationMs,
    required this.raw,
  });

  @override
  final int requestId;
  final ClipRequestKind kind;
  final String animation;
  final int durationMs;
  @override
  final Object? raw;
}

@immutable
final class ClipRequestMalformed extends ClipRequestMessage {
  const ClipRequestMalformed({required this.requestId, required this.raw});

  @override
  final int? requestId;
  @override
  final Object? raw;
}

int? _provableRequestId(Object? raw) {
  if (raw is! Map) return null;
  final value = raw['requestId'];
  if (value is! int || value < 1 || value > clipCounterMax) return null;
  return value;
}

/// Parses a `requestClip` payload into a [ClipRequestValid] or
/// [ClipRequestMalformed].
ClipRequestMessage parseClipRequest(Object? raw) {
  final requestId = _provableRequestId(raw);
  if (raw is! Map) return ClipRequestMalformed(requestId: null, raw: raw);
  final valid =
      requestId != null &&
      raw.length == 4 &&
      raw.containsKey('requestId') &&
      raw.containsKey('kind') &&
      raw.containsKey('animation') &&
      raw.containsKey('durationMs') &&
      _isValidAnimation(raw['animation']) &&
      raw['durationMs'] is int &&
      (raw['durationMs'] as int) >= clipRequestDurationMinMs &&
      (raw['durationMs'] as int) <= clipRequestDurationMaxMs &&
      ClipRequestKind.values.asNameMap().containsKey(raw['kind']);
  if (!valid) return ClipRequestMalformed(requestId: requestId, raw: raw);
  return ClipRequestValid(
    requestId: requestId,
    kind: ClipRequestKind.values.asNameMap()[raw['kind'] as String]!,
    animation: raw['animation'] as String,
    durationMs: raw['durationMs'] as int,
    raw: raw,
  );
}

bool _isValidAnimation(Object? raw) {
  if (raw is! String || raw.isEmpty || raw.length > clipRequestAnimationMaxLength) return false;
  return !_isBlank(raw);
}

bool _isBlank(String value) {
  for (final unit in value.codeUnits) {
    if (!_isWhitespace(unit)) return false;
  }
  return true;
}

bool _isWhitespace(int unit) {
  if (unit <= 0x20) return unit == 0x20 || (unit >= 0x09 && unit <= 0x0D);
  if (unit < 0x85) return false;
  return unit == 0x85 ||
      unit == 0xA0 ||
      unit == 0x1680 ||
      (unit >= 0x2000 && unit <= 0x200A) ||
      unit == 0x2028 ||
      unit == 0x2029 ||
      unit == 0x202F ||
      unit == 0x205F ||
      unit == 0x3000 ||
      unit == 0xFEFF;
}

enum ClipSettledOutcome { started, fallback }

@immutable
class ClipSettled {
  const ClipSettled({required this.requestId, required this.outcome});

  final int requestId;
  final ClipSettledOutcome outcome;

  /// Parses `onClipRequestSettled`; throws `PlatformException(code:
  /// 'invalid_clip_settled')` for any shape/type/value error.
  static ClipSettled parse(Object? raw) {
    if (raw is! Map || raw.length != 2 || !raw.containsKey('requestId') || !raw.containsKey('outcome')) {
      throw _invalidSettled();
    }
    final requestId = raw['requestId'];
    final outcome = switch (raw['outcome']) {
      'started' => ClipSettledOutcome.started,
      'fallback' => ClipSettledOutcome.fallback,
      _ => null,
    };
    if (requestId is! int || requestId < 1 || requestId > clipCounterMax || outcome == null) {
      throw _invalidSettled();
    }
    return ClipSettled(requestId: requestId, outcome: outcome);
  }

  Map<String, Object?> toMap() => {'requestId': requestId, 'outcome': outcome.name};

  @override
  bool operator ==(Object other) => other is ClipSettled && other.requestId == requestId && other.outcome == outcome;

  @override
  int get hashCode => Object.hash(requestId, outcome);
}

PlatformException _invalidSettled() =>
    PlatformException(code: 'invalid_clip_settled', message: 'invalid clip settled payload');

/// Reply to `requestClip`: a grant (exact 3 keys) or a reject (exact 1 key).
@immutable
sealed class ClipReply {
  const ClipReply();

  Map<String, Object?> toMap();
}

@immutable
final class ClipGrant extends ClipReply {
  const ClipGrant(this.identity);

  final ClipIdentity identity;

  /// Builds a grant from raw token/generation, or null when identity is
  /// invalid (blank token, bad generation, wrong types).
  static ClipGrant? tryCreate(Object? clipToken, Object? runGeneration) {
    final identity = ClipIdentity.tryCreate(clipToken, runGeneration);
    return identity == null ? null : ClipGrant(identity);
  }

  String get clipToken => identity.clipToken;
  int get runGeneration => identity.runGeneration;

  @override
  Map<String, Object?> toMap() => {
    'accept': true,
    'clipToken': identity.clipToken,
    'runGeneration': identity.runGeneration,
  };

  @override
  bool operator ==(Object other) => other is ClipGrant && other.identity == identity;

  @override
  int get hashCode => Object.hash('grant', identity);
}

@immutable
final class ClipReject extends ClipReply {
  const ClipReject();

  @override
  Map<String, Object?> toMap() => {'accept': false};

  @override
  bool operator ==(Object other) => other is ClipReject;

  @override
  int get hashCode => 'reject'.hashCode;
}
