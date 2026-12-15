// Strict `onClipDone` message parsing (Rev.4.2 §7.5).
//
// The native side sends exactly three keys: clipToken, runGeneration and
// reason. Anything else is a protocol error; callers see a PlatformException
// so the channel answers with an error envelope.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'clip_identity.dart';

enum ClipDoneReason {
  natural,
  cancelled;

  static ClipDoneReason? tryParse(Object? raw) => switch (raw) {
    'natural' => ClipDoneReason.natural,
    'cancelled' => ClipDoneReason.cancelled,
    _ => null,
  };
}

@immutable
class ClipDone {
  const ClipDone({required this.identity, required this.reason});

  final ClipIdentity identity;
  final ClipDoneReason reason;

  String get clipToken => identity.clipToken;
  int get runGeneration => identity.runGeneration;

  /// Parses an `onClipDone` payload; throws `PlatformException(
  /// code: 'invalid_clip_done')` for any shape, type, range or reason error.
  static ClipDone parse(Object? raw) {
    if (raw is! Map) throw _invalid();
    if (raw.length != 3 ||
        !raw.containsKey('clipToken') ||
        !raw.containsKey('runGeneration') ||
        !raw.containsKey('reason')) {
      throw _invalid();
    }
    final identity = ClipIdentity.tryCreate(raw['clipToken'], raw['runGeneration']);
    final reason = ClipDoneReason.tryParse(raw['reason']);
    if (identity == null || reason == null) throw _invalid();
    return ClipDone(identity: identity, reason: reason);
  }

  Map<String, Object?> toMap() => {'clipToken': clipToken, 'runGeneration': runGeneration, 'reason': reason.name};

  @override
  bool operator ==(Object other) => other is ClipDone && other.identity == identity && other.reason == reason;

  @override
  int get hashCode => Object.hash(identity, reason);

  @override
  String toString() => 'ClipDone($clipToken, gen $runGeneration, ${reason.name})';
}

PlatformException _invalid() => PlatformException(code: 'invalid_clip_done', message: 'invalid clip done payload');
