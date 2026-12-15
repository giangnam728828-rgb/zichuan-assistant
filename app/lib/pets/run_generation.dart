// Run identity and generation authority for overlay clips (Rev.4.2 §7.1).
//
// The authority is a root Provider with no dynamic dependencies: business
// state is pushed in by the binding provider through [RunGenerationAuthority.observe].
// It never watches or listens to other providers, so its instance and counter
// stay stable for the lifetime of the ProviderContainer.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'clip_identity.dart';
import 'pet_mood.dart' show PetRun;
import 'pet_state.dart' show PetTarget;

/// Canonical identity of one running conversation instance.
@immutable
class RunInstanceKey {
  const RunInstanceKey._({
    required this.hostKind,
    required this.hostId,
    required this.sessionId,
    required this.rootSessionId,
    this.attemptId,
    this.observedSinceMs,
  });

  final String hostKind;
  final String hostId;
  final String sessionId;
  final String rootSessionId;
  final String? attemptId;

  /// `PetRun.since` in milliseconds; only part of the canonical key when
  /// [attemptId] is absent.
  final int? observedSinceMs;

  /// Canonical string used for equality: a JSON array so separators inside
  /// field values cannot collide.
  String get canonical => jsonEncode([
    hostKind,
    hostId,
    sessionId,
    rootSessionId,
    attemptId ?? '',
    attemptId == null ? (observedSinceMs?.toString() ?? '') : '',
  ]);

  /// Builds a key from raw parts; required fields must be non-empty strings.
  static RunInstanceKey? tryCreate({
    required String? hostKind,
    required String? hostId,
    required String? sessionId,
    required String? rootSessionId,
    String? attemptId,
    int? observedSinceMs,
  }) {
    if (hostKind == null || hostKind.isEmpty) return null;
    if (hostId == null || hostId.isEmpty) return null;
    if (sessionId == null || sessionId.isEmpty) return null;
    if (rootSessionId == null || rootSessionId.isEmpty) return null;
    final attempt = attemptId == null || attemptId.isEmpty ? null : attemptId;
    return RunInstanceKey._(
      hostKind: hostKind,
      hostId: hostId,
      sessionId: sessionId,
      rootSessionId: rootSessionId,
      attemptId: attempt,
      observedSinceMs: observedSinceMs,
    );
  }

  /// Resolves the key for [target] from [runs], preferring a top-level run
  /// over a subagent run on the same host and session.
  ///
  /// Current `PetRun` has no attemptId, so the `since` branch is used.
  static RunInstanceKey? fromTarget(PetTarget? target, List<PetRun> runs) {
    if (target == null) return null;
    PetRun? match;
    for (final run in runs) {
      if (run.host != target.host || run.sessionId != target.sessionId) continue;
      if (!run.subagent) {
        match = run;
        break;
      }
      match ??= run;
    }
    if (match == null) return null;
    return tryCreate(
      hostKind: match.host.kind.name,
      hostId: match.host.id,
      sessionId: match.sessionId,
      rootSessionId: match.root,
      attemptId: null,
      observedSinceMs: match.since?.millisecondsSinceEpoch,
    );
  }

  @override
  bool operator ==(Object other) => other is RunInstanceKey && other.canonical == canonical;

  @override
  int get hashCode => canonical.hashCode;

  @override
  String toString() => 'RunInstanceKey($canonical)';
}

/// Owns the monotonic run generation for the overlay lane.
///
/// Generation starts at 1; the first observed key moves it to 2; a changed
/// key increments it; the same key leaves it untouched; no run keeps it.
/// On saturation the authority fails closed: [saturated] becomes true and no
/// new generation is issued (the last key is kept unchanged).
class RunGenerationAuthority {
  RunGenerationAuthority() : _generation = 1, _lastKey = null, _saturated = false;

  @visibleForTesting
  RunGenerationAuthority.injected({int generation = 1, RunInstanceKey? lastKey, bool saturated = false})
    : assert(generation >= 1 && generation <= clipCounterMax),
      _generation = generation {
    _lastKey = lastKey;
    _saturated = saturated;
  }

  int _generation;
  RunInstanceKey? _lastKey;
  bool _saturated = false;
  String? _lastDiagnostic;

  /// Current generation (`1..clipCounterMax`).
  int get current => _generation;

  /// Key the current generation was assigned to.
  RunInstanceKey? get currentKey => _lastKey;

  /// Whether a required increment hit `clipCounterMax`.
  bool get saturated => _saturated;

  /// Last diagnostic code: `noRun` or `generationSaturated`.
  String? get lastDiagnostic => _lastDiagnostic;

  /// Observes the current [target] and [runs].
  ///
  /// Missing target, missing matching run or missing key fields keep the
  /// authority unchanged and record `noRun`.
  void observe(PetTarget? target, List<PetRun> runs) {
    final key = RunInstanceKey.fromTarget(target, runs);
    if (key == null) {
      _lastDiagnostic = 'noRun';
      return;
    }
    if (_lastKey == key) return;
    if (_generation >= clipCounterMax) {
      _saturated = true;
      _lastDiagnostic = 'generationSaturated';
      return;
    }
    _generation += 1;
    _lastKey = key;
  }
}

/// Root, non-autoDispose provider with zero `watch`/`listen` calls.
final runGenerationAuthorityProvider = Provider<RunGenerationAuthority>((ref) => RunGenerationAuthority());
