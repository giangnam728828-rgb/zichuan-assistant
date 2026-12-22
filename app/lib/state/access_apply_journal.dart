// Durable record of first-run picks that are still being applied after 「继续」
// has already moved on. Kept apart from `onboarding_access` so navigation never
// depends on slow settings writes, while a killed process can still resume.
//
// The store is SharedPreferences by default; a write that has not confirmed
// (or a failed one) leaves `onboarding_access` in place, so the original picks
// can regenerate the batch on the next launch.

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One independent background operation of the first-run batch.
enum AccessApplyOpKind { files, phoneEnable, phoneConfirmMode, systemActions, petDefault, petOverlay }

/// Lifecycle of one operation. [outcomeUnknown] is used when a timeout means
/// the native call may still have taken effect; it is reconciled from real state
/// before anything is replayed.
enum AccessApplyOpState { pending, running, applied, needsUserAction, failed, outcomeUnknown, unsupported }

class AccessApplyOp {
  const AccessApplyOp({
    required this.kind,
    this.state = AccessApplyOpState.pending,
    this.attempts = 0,
    this.error,
    this.updatedAt = 0,
  });

  final AccessApplyOpKind kind;
  final AccessApplyOpState state;
  final int attempts;
  final String? error;
  final int updatedAt;

  bool get reconciled => state == AccessApplyOpState.applied || state == AccessApplyOpState.unsupported;

  AccessApplyOp copyWith({AccessApplyOpState? state, int? attempts, Object? error = _keep, int? updatedAt}) =>
      AccessApplyOp(
        kind: kind,
        state: state ?? this.state,
        attempts: attempts ?? this.attempts,
        error: identical(error, _keep) ? this.error : error as String?,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'state': state.name,
    'attempts': attempts,
    if (error != null) 'error': error,
    'updatedAt': updatedAt,
  };

  static AccessApplyOp fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('access_apply_pending_v1: op');
    final kind = AccessApplyOpKind.values.asNameMap()[raw['kind']];
    final state = AccessApplyOpState.values.asNameMap()[raw['state']];
    if (kind == null || state == null) throw const FormatException('access_apply_pending_v1: op value');
    return AccessApplyOp(
      kind: kind,
      state: state,
      attempts: raw['attempts'] is int ? raw['attempts'] as int : 0,
      error: raw['error'] is String ? raw['error'] as String : null,
      updatedAt: raw['updatedAt'] is int ? raw['updatedAt'] as int : 0,
    );
  }
}

const _keep = Object();

class AccessApplyJournal {
  const AccessApplyJournal({
    required this.operationId,
    required this.createdAt,
    required this.updatedAt,
    required this.features,
    required this.skipped,
    required this.ops,
  });

  static const schemaVersion = 1;
  static const prefsKey = 'access_apply_pending_v1';

  final String operationId;
  final int createdAt;
  final int updatedAt;
  final List<String> features;
  final List<String> skipped;
  final Map<AccessApplyOpKind, AccessApplyOp> ops;

  /// Every operation that still needs another look. `needsUserAction` is kept
  /// so a later permission grant is picked up on resume/retry.
  bool get unfinished => ops.values.any((o) => !o.reconciled);

  bool get hasProblems =>
      ops.values.any((o) => o.state == AccessApplyOpState.failed || o.state == AccessApplyOpState.outcomeUnknown);

  bool get running => ops.values.any((o) => o.state == AccessApplyOpState.running);

  AccessApplyJournal copyWith({int? updatedAt, Map<AccessApplyOpKind, AccessApplyOp>? ops}) => AccessApplyJournal(
    operationId: operationId,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    features: features,
    skipped: skipped,
    ops: ops ?? this.ops,
  );

  AccessApplyJournal withOp(AccessApplyOp op) => copyWith(ops: {...ops, op.kind: op});

  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'operationId': operationId,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'selectedFeatures': List<String>.unmodifiable(features),
    'skippedItems': List<String>.unmodifiable(skipped),
    'ops': {for (final entry in ops.entries) entry.key.name: entry.value.toJson()},
  };

  static AccessApplyJournal fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('access_apply_pending_v1: root');
    if (raw['schemaVersion'] != schemaVersion) throw const FormatException('access_apply_pending_v1: version');
    final id = raw['operationId'];
    if (id is! String || id.isEmpty) throw const FormatException('access_apply_pending_v1: operationId');
    List<String> strings(Object? value) => [
      if (value is List)
        for (final v in value)
          if (v is String) v,
    ];
    final opsRaw = raw['ops'];
    final ops = <AccessApplyOpKind, AccessApplyOp>{};
    if (opsRaw is Map) {
      for (final entry in opsRaw.entries) {
        final kind = AccessApplyOpKind.values.asNameMap()[entry.key];
        if (kind == null) continue;
        ops[kind] = AccessApplyOp.fromJson(entry.value);
      }
    }
    return AccessApplyJournal(
      operationId: id,
      createdAt: raw['createdAt'] is int ? raw['createdAt'] as int : 0,
      updatedAt: raw['updatedAt'] is int ? raw['updatedAt'] as int : 0,
      features: strings(raw['selectedFeatures']),
      skipped: strings(raw['skippedItems']),
      ops: ops,
    );
  }

  static AccessApplyJournal? decode(String? raw) {
    if (raw == null) return null;
    try {
      return fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }
}

/// Persistence seam for the journal. The default uses SharedPreferences; tests
/// can override [accessApplyStoreProvider] to simulate a hanging or broken write.
abstract class AccessApplyStore {
  Future<AccessApplyJournal?> read();
  Future<bool> write(AccessApplyJournal journal);
  Future<bool> clear();
}

class PrefsAccessApplyStore implements AccessApplyStore {
  const PrefsAccessApplyStore();

  @override
  Future<AccessApplyJournal?> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return AccessApplyJournal.decode(prefs.getString(AccessApplyJournal.prefsKey));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> write(AccessApplyJournal journal) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setString(AccessApplyJournal.prefsKey, jsonEncode(journal.toJson()));
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.remove(AccessApplyJournal.prefsKey);
    } catch (_) {
      return false;
    }
  }
}

final accessApplyStoreProvider = Provider<AccessApplyStore>((ref) => const PrefsAccessApplyStore());
