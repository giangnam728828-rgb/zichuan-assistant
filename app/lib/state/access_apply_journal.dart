// Durable record of first-run picks that are still being applied after 「继续」
// has already moved on. Kept apart from `onboarding_access` so navigation never
// depends on slow settings writes, while a killed process can still resume.
//
// The store is SharedPreferences by default; a write that has not confirmed
// (or a failed one) leaves `onboarding_access` in place, so the original picks
// can regenerate the batch on the next launch.
//
// The record is validated strictly: a damaged or incomplete journal is a
// recoverable error, never "nothing left to do". The original raw record and
// the original selection stay until recovery succeeds.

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

  static AccessApplyOp fromJson(Object? raw, {String? key}) {
    if (raw is! Map) throw const FormatException('access_apply_pending_v1: op');
    final kind = AccessApplyOpKind.values.asNameMap()[raw['kind']];
    final state = AccessApplyOpState.values.asNameMap()[raw['state']];
    if (kind == null || state == null) throw const FormatException('access_apply_pending_v1: op value');
    if (key != null && key != kind.name) throw const FormatException('access_apply_pending_v1: op key');
    final attempts = raw['attempts'];
    if (attempts is! int || attempts < 0) throw const FormatException('access_apply_pending_v1: op attempts');
    final updatedAt = raw['updatedAt'];
    if (updatedAt is! int) throw const FormatException('access_apply_pending_v1: op updatedAt');
    final error = raw['error'];
    if (error != null && error is! String) throw const FormatException('access_apply_pending_v1: op error');
    return AccessApplyOp(kind: kind, state: state, attempts: attempts, error: error as String?, updatedAt: updatedAt);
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

  /// Copy of a damaged record, kept before the active slot is ever overwritten
  /// or cleared by an explicit recovery attempt.
  static const corruptBackupKey = 'access_apply_pending_v1.corrupt';

  /// Names accepted from `access_state.dart` enums. Kept here so validation does
  /// not depend on the UI/state layer; a test guards these against drift.
  static const featureNames = {'files', 'pet', 'phone', 'background', 'voice', 'alerts', 'systemActions'};
  static const itemNames = {
    'mic',
    'storage',
    'notifications',
    'battery',
    'vendorBackground',
    'autostart',
    'accessibility',
    'popup',
    'overlay',
  };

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

  /// Operations a valid journal for [features] must carry.
  static Set<AccessApplyOpKind> kindsForFeatures(Iterable<String> features) {
    final set = <AccessApplyOpKind>{};
    if (features.contains('files')) set.add(AccessApplyOpKind.files);
    if (features.contains('phone')) {
      set.add(AccessApplyOpKind.phoneEnable);
      set.add(AccessApplyOpKind.phoneConfirmMode);
    }
    if (features.contains('systemActions')) set.add(AccessApplyOpKind.systemActions);
    if (features.contains('pet')) {
      set.add(AccessApplyOpKind.petDefault);
      set.add(AccessApplyOpKind.petOverlay);
    }
    return set;
  }

  static AccessApplyJournal fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('access_apply_pending_v1: root');
    if (raw['schemaVersion'] != schemaVersion) throw const FormatException('access_apply_pending_v1: version');
    final id = raw['operationId'];
    if (id is! String || id.isEmpty) throw const FormatException('access_apply_pending_v1: operationId');
    final createdAt = raw['createdAt'];
    if (createdAt is! int || createdAt < 0) {
      throw const FormatException('access_apply_pending_v1: createdAt');
    }
    final updatedAt = raw['updatedAt'];
    if (updatedAt is! int || updatedAt < 0) {
      throw const FormatException('access_apply_pending_v1: updatedAt');
    }

    List<String> names(String key, Set<String> allowed) {
      final value = raw[key];
      if (value is! List) throw FormatException('access_apply_pending_v1: $key');
      final out = <String>[];
      for (final entry in value) {
        if (entry is! String || !allowed.contains(entry)) {
          throw FormatException('access_apply_pending_v1: $key value');
        }
        if (out.contains(entry)) throw FormatException('access_apply_pending_v1: $key duplicate');
        out.add(entry);
      }
      return out;
    }

    final features = names('selectedFeatures', featureNames);
    final skipped = names('skippedItems', itemNames);
    final opsRaw = raw['ops'];
    if (opsRaw is! Map) throw const FormatException('access_apply_pending_v1: ops');
    final ops = <AccessApplyOpKind, AccessApplyOp>{};
    for (final entry in opsRaw.entries) {
      final key = entry.key;
      if (key is! String) throw const FormatException('access_apply_pending_v1: ops key');
      final kind = AccessApplyOpKind.values.asNameMap()[key];
      if (kind == null) throw const FormatException('access_apply_pending_v1: ops kind');
      ops[kind] = AccessApplyOp.fromJson(entry.value, key: key);
    }
    final expected = kindsForFeatures(features);
    if (ops.length != opsRaw.length) throw const FormatException('access_apply_pending_v1: ops duplicate');
    if (ops.length != expected.length || !expected.every(ops.containsKey)) {
      throw const FormatException('access_apply_pending_v1: ops mismatch');
    }
    return AccessApplyJournal(
      operationId: id,
      createdAt: createdAt,
      updatedAt: updatedAt,
      features: features,
      skipped: skipped,
      ops: ops,
    );
  }

  /// Legacy decode: null for missing or damaged. Prefer [read] where damaged
  /// records must be distinguished from an absent one.
  static AccessApplyJournal? decode(String? raw) {
    if (raw == null) return null;
    try {
      return fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  /// The operation id in a raw record, even when the rest is malformed.
  static String? operationIdOf(String? raw) {
    if (raw == null) return null;
    try {
      final value = jsonDecode(raw);
      if (value is Map && value['operationId'] is String) return value['operationId'] as String;
    } catch (_) {}
    return null;
  }

  /// Classifies a stored record: missing, valid, or damaged.
  static JournalRecord read(String? raw) {
    if (raw == null) return const JournalRecord.missing();
    try {
      return JournalRecord.valid(fromJson(jsonDecode(raw)));
    } catch (error) {
      return JournalRecord.corrupt(raw, error.toString());
    }
  }
}

enum JournalRecordStatus { missing, valid, corrupt }

class JournalRecord {
  const JournalRecord._(this.status, {this.journal, this.raw, this.error});

  const JournalRecord.missing() : this._(JournalRecordStatus.missing);

  factory JournalRecord.valid(AccessApplyJournal journal) =>
      JournalRecord._(JournalRecordStatus.valid, journal: journal);

  const JournalRecord.corrupt(String? raw, String error) : this._(JournalRecordStatus.corrupt, raw: raw, error: error);

  final JournalRecordStatus status;
  final AccessApplyJournal? journal;
  final String? raw;
  final String? error;
}

/// Persistence seam for the journal. The default uses SharedPreferences; tests
/// can override [accessApplyStoreProvider] to simulate a hanging or broken write.
abstract class AccessApplyStore {
  Future<AccessApplyJournal?> read();
  Future<bool> write(AccessApplyJournal journal);
  Future<bool> clear();
}

/// Optional stronger contract: raw inspection, conditional clear, and keeping
/// a damaged record before anything overwrites it.
abstract interface class AccessApplyRawStore implements AccessApplyStore {
  Future<String?> readRaw();
  Future<bool> clearIfOperation(String operationId);
  Future<void> backupCorrupt();
  Future<bool> clearCorrupt();
}

class PrefsAccessApplyStore implements AccessApplyRawStore {
  const PrefsAccessApplyStore();

  static Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  @override
  Future<AccessApplyJournal?> read() async => AccessApplyJournal.decode(await readRaw());

  @override
  Future<String?> readRaw() async => (await _prefs).getString(AccessApplyJournal.prefsKey);

  @override
  Future<bool> write(AccessApplyJournal journal) async {
    try {
      final prefs = await _prefs;
      await _keepDamaged(prefs);
      return await prefs.setString(AccessApplyJournal.prefsKey, jsonEncode(journal.toJson()));
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> clear() async {
    try {
      final prefs = await _prefs;
      return await prefs.remove(AccessApplyJournal.prefsKey);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> clearIfOperation(String operationId) async {
    try {
      final prefs = await _prefs;
      final raw = prefs.getString(AccessApplyJournal.prefsKey);
      if (raw == null) return true;
      final record = AccessApplyJournal.read(raw);
      if (record.status == JournalRecordStatus.valid && record.journal!.operationId != operationId) return false;
      if (record.status == JournalRecordStatus.corrupt) return false;
      return await prefs.remove(AccessApplyJournal.prefsKey);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> backupCorrupt() async {
    try {
      final prefs = await _prefs;
      await _keepDamaged(prefs);
    } catch (_) {}
  }

  @override
  Future<bool> clearCorrupt() async {
    try {
      final prefs = await _prefs;
      final raw = prefs.getString(AccessApplyJournal.prefsKey);
      if (raw == null) return true;
      if (AccessApplyJournal.read(raw).status != JournalRecordStatus.corrupt) return false;
      await _keepDamaged(prefs);
      return await prefs.remove(AccessApplyJournal.prefsKey);
    } catch (_) {
      return false;
    }
  }

  /// Copies a damaged active record to the backup slot before it can be lost.
  static Future<void> _keepDamaged(SharedPreferences prefs) async {
    final raw = prefs.getString(AccessApplyJournal.prefsKey);
    if (raw == null) return;
    if (AccessApplyJournal.read(raw).status != JournalRecordStatus.corrupt) return;
    await prefs.setString(AccessApplyJournal.corruptBackupKey, raw);
  }
}

final accessApplyStoreProvider = Provider<AccessApplyStore>((ref) => const PrefsAccessApplyStore());
