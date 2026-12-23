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

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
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
    this.engineRestart,
  });

  static const schemaVersion = 1;
  static const prefsKey = 'access_apply_pending_v1';

  /// Copy of a damaged record, kept before the active slot is ever overwritten
  /// or cleared by an explicit recovery attempt.
  static const corruptBackupKey = 'access_apply_pending_v1.corrupt';
  static const corruptBackupIndexKey = 'access_apply_pending_v1.corrupt.index';
  static const corruptBackupItemPrefix = 'access_apply_pending_v1.corrupt.item.';
  static const defaultMaxCorruptBackups = 16;
  static const defaultMaxCorruptBackupBytes = 1024 * 1024;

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

  /// Optional backward-compatible engine restart marker for schema v1:
  /// pending / succeeded / failed. Absent means no restart owed/tracked.
  final String? engineRestart;

  /// Every operation that still needs another look. `needsUserAction` is kept
  /// so a later permission grant is picked up on resume/retry. An unconfirmed or
  /// failed engine restart also keeps the batch active (never claim done).
  bool get unfinished =>
      ops.values.any((o) => !o.reconciled) || engineRestart == 'pending' || engineRestart == 'failed';

  bool get hasProblems =>
      ops.values.any((o) => o.state == AccessApplyOpState.failed || o.state == AccessApplyOpState.outcomeUnknown);

  bool get running => ops.values.any((o) => o.state == AccessApplyOpState.running);

  AccessApplyJournal copyWith({
    int? updatedAt,
    Map<AccessApplyOpKind, AccessApplyOp>? ops,
    Object? engineRestart = _keep,
  }) => AccessApplyJournal(
    operationId: operationId,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    features: features,
    skipped: skipped,
    ops: ops ?? this.ops,
    engineRestart: identical(engineRestart, _keep) ? this.engineRestart : engineRestart as String?,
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
    if (engineRestart != null) 'engineRestart': engineRestart,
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
    final restartState = raw['engineRestart'];
    if (restartState != null &&
        (restartState is! String || const {'pending', 'succeeded', 'failed'}.contains(restartState) == false)) {
      throw const FormatException('access_apply_pending_v1: engineRestart');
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
      engineRestart: restartState as String?,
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

  /// Classifies a stored record from its exact raw string. Error codes never
  /// include raw JSON snippets or exception payloads (user data stays private).
  static JournalRecord read(String? raw) {
    if (raw == null) return const JournalRecord.missing();
    try {
      return JournalRecord.valid(fromJson(jsonDecode(raw)), raw: raw);
    } catch (error) {
      return JournalRecord.corrupt(raw, _safeCorruptReason(error));
    }
  }

  static String sha256Hex(String value) => sha256.convert(utf8.encode(value)).toString();

  static String _safeCorruptReason(Object error) {
    if (error is FormatException) {
      final message = error.message;
      if (message.startsWith('access_apply_pending_v1:')) return message;
    }
    return 'journal_invalid_json';
  }
}

/// Store-level record status. `readFailure` and `timeout` are never folded into
/// `missing` or `corrupt`: neither path is allowed to write or clear active data.
enum JournalRecordStatus { missing, valid, corrupt, readFailure, timeout }

class JournalRecord {
  const JournalRecord._(
    this.status, {
    this.journal,
    this.raw,
    this.error,
    this.sourceKey = AccessApplyJournal.prefsKey,
  });

  const JournalRecord.missing() : this._(JournalRecordStatus.missing);

  const JournalRecord.valid(AccessApplyJournal journal, {String? raw})
    : this._(JournalRecordStatus.valid, journal: journal, raw: raw);

  const JournalRecord.corrupt(String? raw, String error) : this._(JournalRecordStatus.corrupt, raw: raw, error: error);

  const JournalRecord.readFailure(String error) : this._(JournalRecordStatus.readFailure, error: error);

  const JournalRecord.timeout([String error = 'journal_read_timeout'])
    : this._(JournalRecordStatus.timeout, error: error);

  final JournalRecordStatus status;
  final AccessApplyJournal? journal;
  final String? raw;
  final String? error;
  final String sourceKey;

  String? get rawSha256 {
    final value = raw;
    return value == null ? null : AccessApplyJournal.sha256Hex(value);
  }

  int get rawBytes => raw == null ? 0 : utf8.encode(raw!).length;
}

/// Metadata for one retained corrupt record. The backup value itself is stored
/// verbatim (unparsed string), never re-encoded from a Map.
class CorruptBackupEntry {
  const CorruptBackupEntry({
    required this.key,
    required this.sourceKey,
    required this.backedUpAt,
    required this.reason,
    required this.sha256,
    required this.length,
  });

  final String key;
  final String sourceKey;
  final int backedUpAt;
  final String reason;
  final String sha256;

  /// UTF-8 byte length of the original raw string.
  final int length;

  Map<String, Object?> toJson() => {
    'key': key,
    'sourceKey': sourceKey,
    'backedUpAt': backedUpAt,
    'reason': reason,
    'sha256': sha256,
    'length': length,
  };

  static CorruptBackupEntry fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('backup_entry: type');
    final key = raw['key'];
    final sourceKey = raw['sourceKey'];
    final backedUpAt = raw['backedUpAt'];
    final reason = raw['reason'];
    final digest = raw['sha256'];
    final length = raw['length'];
    if (key is! String || key.isEmpty) throw const FormatException('backup_entry: key');
    if (sourceKey is! String || sourceKey.isEmpty) throw const FormatException('backup_entry: sourceKey');
    if (backedUpAt is! int || backedUpAt < 0) throw const FormatException('backup_entry: backedUpAt');
    if (reason is! String || reason.isEmpty) throw const FormatException('backup_entry: reason');
    if (digest is! String || digest.length != 64 || RegExp(r'[^0-9a-fA-F]').hasMatch(digest)) {
      throw const FormatException('backup_entry: sha256');
    }
    if (length is! int || length < 0) throw const FormatException('backup_entry: length');
    return CorruptBackupEntry(
      key: key,
      sourceKey: sourceKey,
      backedUpAt: backedUpAt,
      reason: reason,
      sha256: digest.toLowerCase(),
      length: length,
    );
  }
}

class BackupOutcome {
  const BackupOutcome({
    required this.ok,
    required this.reason,
    this.backupKey,
    this.sha256,
    this.alreadyPresent = false,
    this.backupCount = 0,
  });

  final bool ok;
  final String reason;
  final String? backupKey;
  final String? sha256;
  final bool alreadyPresent;
  final int backupCount;
}

class StoreMutationResult {
  const StoreMutationResult({
    required this.ok,
    required this.reason,
    this.activeRaw,
    this.activeSha256,
    this.knownActiveState = true,
  });

  final bool ok;
  final String reason;

  /// Exact raw string read back from the backend after the attempt. When
  /// [knownActiveState] is false the active state could not be read back.
  final String? activeRaw;
  final String? activeSha256;
  final bool knownActiveState;

  factory StoreMutationResult.success(String reason, String? activeRaw) => StoreMutationResult(
    ok: true,
    reason: reason,
    activeRaw: activeRaw,
    activeSha256: activeRaw == null ? null : AccessApplyJournal.sha256Hex(activeRaw),
  );

  factory StoreMutationResult.failure(String reason, String? activeRaw, {bool knownActiveState = true}) =>
      StoreMutationResult(
        ok: false,
        reason: reason,
        activeRaw: activeRaw,
        activeSha256: activeRaw == null ? null : AccessApplyJournal.sha256Hex(activeRaw),
        knownActiveState: knownActiveState,
      );
}

/// Single-owner FIFO queue. The queue's internal tail advances ONLY when the
/// underlying action settles; callers may bound their own wait on the returned
/// future without releasing the queue early.
class AccessSerialExecutor {
  Future<void> _tail = Future<void>.value();

  Future<T> enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        final value = await action();
        if (!completer.isCompleted) completer.complete(value);
      } catch (error, stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      }
    });
    return completer.future;
  }
}

/// Persistence seam for the journal. Kept source-compatible for existing test
/// doubles; production recovery uses [AccessApplyProtectedStore].
abstract class AccessApplyStore {
  Future<AccessApplyJournal?> read();
  Future<bool> write(AccessApplyJournal journal);
  Future<bool> clear();
}

/// Previous raw seam retained so existing fakes still compile. Never used for
/// unverified overwrite/clear by the new controller paths.
abstract interface class AccessApplyRawStore implements AccessApplyStore {
  Future<String?> readRaw();
  Future<bool> clearIfOperation(String operationId);
  Future<void> backupCorrupt();
  Future<bool> clearCorrupt();
}

/// Fail-closed store contract: every write/clear is compare-and-swap on the
/// expected raw version, checks platform bool returns and verifies via reload +
/// readback while holding the same per-SharedPreferences serial lock.
abstract interface class AccessApplyProtectedStore implements AccessApplyStore {
  Future<JournalRecord> readRecord();

  /// Writes [journal] only when active still matches [expectedRaw] (or is
  /// missing when [createIfMissing] is true) and belongs to no other operation.
  /// Never overwrites a corrupt active record.
  Future<StoreMutationResult> writeOwned(
    AccessApplyJournal journal, {
    String? expectedRaw,
    bool createIfMissing = false,
  });

  /// Clears only a valid active Journal with matching operationId and exact
  /// expectedRaw; verifies remove result and post-remove backend reload.
  Future<StoreMutationResult> clearOwned({required String operationId, required String expectedRaw});

  /// Appends (or deduplicates by exact verified content) a damaged raw record
  /// into an auditable multi-record index without overwriting old backups.
  /// Returns ok=true only after record and index both pass reload + readback.
  Future<BackupOutcome> backupCorruptRaw(String expectedRaw, {String reason = 'journal_corrupt'});

  /// Clears a corrupt active record only when active is still [expectedRaw] AND
  /// the referenced backup is still present, indexed and byte/hash identical.
  Future<StoreMutationResult> clearProtectedCorrupt({
    required String expectedRaw,
    required String backupKey,
    required String expectedSha256,
  });

  Future<List<CorruptBackupEntry>> listCorruptBackups();
}

class PrefsAccessApplyStore implements AccessApplyRawStore, AccessApplyProtectedStore {
  const PrefsAccessApplyStore({
    this.maxCorruptBackups = AccessApplyJournal.defaultMaxCorruptBackups,
    this.maxCorruptBackupBytes = AccessApplyJournal.defaultMaxCorruptBackupBytes,
  });

  final int maxCorruptBackups;
  final int maxCorruptBackupBytes;

  static Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();
  static final Expando<AccessSerialExecutor> _serialByPrefs = Expando<AccessSerialExecutor>('prefs_access_apply_store');

  static AccessSerialExecutor _serialFor(SharedPreferences prefs) => _serialByPrefs[prefs] ??= AccessSerialExecutor();

  @override
  Future<JournalRecord> readRecord() async {
    try {
      final prefs = await _prefs;
      return await _serialFor(prefs).enqueue(() async {
        try {
          await prefs.reload();
          return AccessApplyJournal.read(prefs.getString(AccessApplyJournal.prefsKey));
        } catch (_) {
          return const JournalRecord.readFailure('journal_read_failed');
        }
      });
    } catch (_) {
      return const JournalRecord.readFailure('journal_read_failed');
    }
  }

  static Future<String?> _backendActive(SharedPreferences prefs) async {
    await prefs.reload();
    return prefs.getString(AccessApplyJournal.prefsKey);
  }

  static Future<(String?, bool)> _tryActiveAfterFailure(SharedPreferences prefs) async {
    try {
      await prefs.reload();
      return (prefs.getString(AccessApplyJournal.prefsKey), true);
    } catch (_) {
      return (null, false);
    }
  }

  @override
  Future<StoreMutationResult> writeOwned(
    AccessApplyJournal journal, {
    String? expectedRaw,
    bool createIfMissing = false,
  }) async {
    try {
      final prefs = await _prefs;
      return await _serialFor(prefs).enqueue(() async {
        final String? currentRaw;
        try {
          currentRaw = await _backendActive(prefs);
        } catch (_) {
          return StoreMutationResult.failure('active_read_failed', null, knownActiveState: false);
        }
        if (createIfMissing) {
          if (currentRaw != null) {
            return StoreMutationResult.failure('active_not_missing', currentRaw);
          }
        } else {
          if (expectedRaw == null || currentRaw != expectedRaw) {
            return StoreMutationResult.failure('active_changed', currentRaw);
          }
        }

        if (currentRaw != null) {
          final existing = AccessApplyJournal.read(currentRaw);
          if (existing.status == JournalRecordStatus.corrupt) {
            return StoreMutationResult.failure('active_corrupt_unprotected', currentRaw);
          }
          if (existing.status != JournalRecordStatus.valid || existing.journal!.operationId != journal.operationId) {
            return StoreMutationResult.failure('other_operation_owns_slot', currentRaw);
          }
        }

        final nextRaw = jsonEncode(journal.toJson());
        if (currentRaw == nextRaw) {
          // Already byte-identical on the reloaded backend.
          return StoreMutationResult.success('already_durable', currentRaw);
        }

        bool ok;
        try {
          ok = await prefs.setString(AccessApplyJournal.prefsKey, nextRaw);
        } catch (_) {
          final (after, known) = await _tryActiveAfterFailure(prefs);
          return StoreMutationResult.failure('write_exception', after, knownActiveState: known);
        }
        if (!ok) {
          final (after, known) = await _tryActiveAfterFailure(prefs);
          return StoreMutationResult.failure('write_false', after, knownActiveState: known);
        }
        try {
          await prefs.reload();
          final readback = prefs.getString(AccessApplyJournal.prefsKey);
          final hashOk =
              readback != null && AccessApplyJournal.sha256Hex(readback) == AccessApplyJournal.sha256Hex(nextRaw);
          if (readback == null || readback != nextRaw || !hashOk) {
            return StoreMutationResult.failure('write_readback_mismatch', readback);
          }
          return StoreMutationResult.success('verified', readback);
        } catch (_) {
          return StoreMutationResult.failure('write_readback_failed', null, knownActiveState: false);
        }
      });
    } catch (_) {
      return StoreMutationResult.failure('store_unavailable', null, knownActiveState: false);
    }
  }

  @override
  Future<StoreMutationResult> clearOwned({required String operationId, required String expectedRaw}) async {
    try {
      final prefs = await _prefs;
      return await _serialFor(prefs).enqueue(() async {
        final String? currentRaw;
        try {
          currentRaw = await _backendActive(prefs);
        } catch (_) {
          return StoreMutationResult.failure('active_read_failed', null, knownActiveState: false);
        }
        if (currentRaw == null) return StoreMutationResult.success('already_missing', null);
        if (currentRaw != expectedRaw) {
          return StoreMutationResult.failure('active_changed', currentRaw);
        }
        final record = AccessApplyJournal.read(currentRaw);
        if (record.status != JournalRecordStatus.valid || record.journal!.operationId != operationId) {
          return StoreMutationResult.failure(
            record.status == JournalRecordStatus.corrupt ? 'active_corrupt_unprotected' : 'operation_mismatch',
            currentRaw,
          );
        }
        return _removeVerified(prefs, currentRaw);
      });
    } catch (_) {
      return StoreMutationResult.failure('store_unavailable', null, knownActiveState: false);
    }
  }

  static Future<StoreMutationResult> _removeVerified(SharedPreferences prefs, String expectedActive) async {
    bool removed;
    try {
      removed = await prefs.remove(AccessApplyJournal.prefsKey);
    } catch (_) {
      final (after, known) = await _tryActiveAfterFailure(prefs);
      return StoreMutationResult.failure('clear_exception', after, knownActiveState: known);
    }
    try {
      await prefs.reload();
      final after = prefs.getString(AccessApplyJournal.prefsKey);
      if (removed && after == null) return StoreMutationResult.success('cleared_verified', null);
      return StoreMutationResult.failure(removed ? 'clear_readback_failed' : 'clear_false', after);
    } catch (_) {
      return StoreMutationResult.failure('clear_readback_failed', null, knownActiveState: false);
    }
  }

  static String _safeBackupReason(String reason) =>
      RegExp(r'^[a-zA-Z0-9_:. -]{1,80}$').hasMatch(reason) ? reason : 'journal_corrupt';

  static List<CorruptBackupEntry> _parseIndexRaw(String? indexRaw, SharedPreferences prefs) {
    final entries = <CorruptBackupEntry>[];
    if (indexRaw != null) {
      final decoded = jsonDecode(indexRaw);
      if (decoded is! List) throw const FormatException('backup_index: root');
      final seenKeys = <String>{};
      for (final item in decoded) {
        final entry = CorruptBackupEntry.fromJson(item);
        if (!seenKeys.add(entry.key)) throw const FormatException('backup_index: duplicate key');
        entries.add(entry);
      }
    }
    // Verify every indexed backup still exists with its exact hash/byte length.
    for (final entry in entries) {
      final value = prefs.getString(entry.key);
      if (value == null ||
          utf8.encode(value).length != entry.length ||
          AccessApplyJournal.sha256Hex(value) != entry.sha256) {
        throw StateError('indexed backup record missing or changed');
      }
    }
    // Include a pre-existing legacy backup that predates the index; never overwrite it.
    final legacy = prefs.getString(AccessApplyJournal.corruptBackupKey);
    if (legacy != null && !entries.any((e) => e.key == AccessApplyJournal.corruptBackupKey)) {
      entries.insert(
        0,
        CorruptBackupEntry(
          key: AccessApplyJournal.corruptBackupKey,
          sourceKey: AccessApplyJournal.prefsKey,
          backedUpAt: 0,
          reason: 'legacy_corrupt_backup',
          sha256: AccessApplyJournal.sha256Hex(legacy),
          length: utf8.encode(legacy).length,
        ),
      );
    }
    return entries;
  }

  Future<bool> _writeIndexVerified(SharedPreferences prefs, List<CorruptBackupEntry> entries) async {
    final raw = jsonEncode([for (final e in entries) e.toJson()]);
    bool ok;
    try {
      ok = await prefs.setString(AccessApplyJournal.corruptBackupIndexKey, raw);
    } catch (_) {
      try {
        await prefs.reload();
      } catch (_) {}
      return false;
    }
    if (!ok) {
      try {
        await prefs.reload();
      } catch (_) {}
      return false;
    }
    try {
      await prefs.reload();
      return prefs.getString(AccessApplyJournal.corruptBackupIndexKey) == raw;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<BackupOutcome> backupCorruptRaw(String expectedRaw, {String reason = 'journal_corrupt'}) async {
    if (AccessApplyJournal.read(expectedRaw).status != JournalRecordStatus.corrupt) {
      return const BackupOutcome(ok: false, reason: 'active_not_corrupt');
    }
    final wantHash = AccessApplyJournal.sha256Hex(expectedRaw);
    final wantBytes = utf8.encode(expectedRaw).length;
    try {
      final prefs = await _prefs;
      return await _serialFor(prefs).enqueue(() async {
        final List<CorruptBackupEntry> existing;
        try {
          await prefs.reload();
          existing = _parseIndexRaw(prefs.getString(AccessApplyJournal.corruptBackupIndexKey), prefs);
        } on FormatException {
          return const BackupOutcome(ok: false, reason: 'backup_index_corrupt');
        } on StateError {
          return const BackupOutcome(ok: false, reason: 'backup_index_inconsistent');
        } catch (_) {
          return const BackupOutcome(ok: false, reason: 'backup_read_failed');
        }

        // Exact content deduplication: identical raw never creates a duplicate or overwrites.
        for (final entry in existing) {
          if (entry.sha256 == wantHash) {
            final value = prefs.getString(entry.key);
            if (value != expectedRaw) {
              return BackupOutcome(ok: false, reason: 'backup_key_conflict', backupCount: existing.length);
            }
            final persistedIndexRaw = prefs.getString(AccessApplyJournal.corruptBackupIndexKey);
            final alreadyIndexed = persistedIndexRaw != null && _indexRawHasEntry(persistedIndexRaw, entry.key);
            if (!alreadyIndexed) {
              final ok = await _writeIndexVerified(prefs, existing);
              if (!ok) {
                return BackupOutcome(ok: false, reason: 'index_write_failed', backupCount: existing.length);
              }
            }
            return BackupOutcome(
              ok: true,
              reason: 'already_backed_up',
              backupKey: entry.key,
              sha256: wantHash,
              alreadyPresent: true,
              backupCount: existing.length,
            );
          }
        }

        final currentBytes = existing.fold<int>(0, (sum, e) => sum + e.length);
        if (existing.length >= maxCorruptBackups || currentBytes + wantBytes > maxCorruptBackupBytes) {
          return BackupOutcome(ok: false, reason: 'backup_capacity_exceeded', backupCount: existing.length);
        }

        final legacyFree = !prefs.containsKey(AccessApplyJournal.corruptBackupKey) && existing.isEmpty;
        final storageKey = legacyFree
            ? AccessApplyJournal.corruptBackupKey
            : '${AccessApplyJournal.corruptBackupItemPrefix}$wantHash';

        var itemExistedBeforeCall = false;
        if (prefs.containsKey(storageKey)) {
          itemExistedBeforeCall = true;
          final value = prefs.getString(storageKey);
          if (value != expectedRaw) {
            return BackupOutcome(ok: false, reason: 'backup_key_conflict', backupCount: existing.length);
          }
          // Content-addressed item may exist from an interrupted index write: verify and index it.
        } else {
          bool ok;
          try {
            ok = await prefs.setString(storageKey, expectedRaw);
          } catch (_) {
            try {
              await prefs.reload();
            } catch (_) {}
            return BackupOutcome(ok: false, reason: 'backup_write_exception', backupCount: existing.length);
          }
          if (!ok) {
            try {
              await prefs.reload();
            } catch (_) {}
            return BackupOutcome(ok: false, reason: 'backup_write_false', backupCount: existing.length);
          }
          try {
            await prefs.reload();
            final readback = prefs.getString(storageKey);
            if (readback == null || readback != expectedRaw || AccessApplyJournal.sha256Hex(readback) != wantHash) {
              return BackupOutcome(ok: false, reason: 'backup_readback_mismatch', backupCount: existing.length);
            }
          } catch (_) {
            return BackupOutcome(ok: false, reason: 'backup_readback_failed', backupCount: existing.length);
          }
        }

        final entry = CorruptBackupEntry(
          key: storageKey,
          sourceKey: AccessApplyJournal.prefsKey,
          backedUpAt: DateTime.now().millisecondsSinceEpoch,
          reason: _safeBackupReason(reason),
          sha256: wantHash,
          length: wantBytes,
        );
        final nextEntries = [...existing, entry];
        final indexed = await _writeIndexVerified(prefs, nextEntries);
        if (!indexed) {
          return BackupOutcome(ok: false, reason: 'index_write_failed', backupCount: existing.length);
        }
        // Final verification after index reload: both active backup value and index entry agree.
        try {
          await prefs.reload();
          if (prefs.getString(storageKey) != expectedRaw) {
            return BackupOutcome(ok: false, reason: 'backup_final_readback_failed', backupCount: existing.length);
          }
        } catch (_) {
          return BackupOutcome(ok: false, reason: 'backup_final_readback_failed', backupCount: existing.length);
        }
        return BackupOutcome(
          ok: true,
          reason: 'backed_up_and_verified',
          backupKey: storageKey,
          sha256: wantHash,
          alreadyPresent: itemExistedBeforeCall,
          backupCount: nextEntries.length,
        );
      });
    } catch (_) {
      return const BackupOutcome(ok: false, reason: 'store_unavailable');
    }
  }

  static bool _indexRawHasEntry(String raw, String key) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return false;
      return decoded.any((e) => e is Map && e['key'] == key);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<CorruptBackupEntry>> listCorruptBackups() async {
    try {
      final prefs = await _prefs;
      return await _serialFor(prefs).enqueue(() async {
        try {
          await prefs.reload();
          return List<CorruptBackupEntry>.unmodifiable(
            _parseIndexRaw(prefs.getString(AccessApplyJournal.corruptBackupIndexKey), prefs),
          );
        } catch (_) {
          return const <CorruptBackupEntry>[];
        }
      });
    } catch (_) {
      return const <CorruptBackupEntry>[];
    }
  }

  @override
  Future<StoreMutationResult> clearProtectedCorrupt({
    required String expectedRaw,
    required String backupKey,
    required String expectedSha256,
  }) async {
    final wantHash = AccessApplyJournal.sha256Hex(expectedRaw);
    if (expectedSha256 != wantHash) {
      return StoreMutationResult.failure('backup_hash_argument_mismatch', expectedRaw);
    }
    try {
      final prefs = await _prefs;
      return await _serialFor(prefs).enqueue(() async {
        final String? currentRaw;
        final List<CorruptBackupEntry> entries;
        final String? backedRaw;
        try {
          await prefs.reload();
          currentRaw = prefs.getString(AccessApplyJournal.prefsKey);
          entries = _parseIndexRaw(prefs.getString(AccessApplyJournal.corruptBackupIndexKey), prefs);
          backedRaw = prefs.getString(backupKey);
        } catch (_) {
          return StoreMutationResult.failure('clear_precheck_read_failed', null, knownActiveState: false);
        }
        if (currentRaw == null) return StoreMutationResult.success('already_missing', null);
        if (currentRaw != expectedRaw) return StoreMutationResult.failure('active_changed', currentRaw);
        if (AccessApplyJournal.read(currentRaw).status != JournalRecordStatus.corrupt) {
          return StoreMutationResult.failure('active_not_corrupt', currentRaw);
        }
        final indexed = entries.any((e) => e.key == backupKey && e.sha256 == wantHash);
        if (!indexed ||
            backedRaw == null ||
            backedRaw != expectedRaw ||
            AccessApplyJournal.sha256Hex(backedRaw) != wantHash) {
          return StoreMutationResult.failure('backup_not_verified', currentRaw);
        }
        return _removeVerified(prefs, currentRaw);
      });
    } catch (_) {
      return StoreMutationResult.failure('store_unavailable', null, knownActiveState: false);
    }
  }

  // ── Legacy AccessApplyStore / AccessApplyRawStore wrappers ─────────────────
  // Kept so older callers compile; none can clear an unprotected corrupt record.

  @override
  Future<AccessApplyJournal?> read() async => (await readRecord()).journal;

  @override
  Future<String?> readRaw() async {
    final record = await readRecord();
    return record.status == JournalRecordStatus.readFailure ? null : record.raw;
  }

  @override
  Future<bool> write(AccessApplyJournal journal) async {
    final record = await readRecord();
    if (record.status == JournalRecordStatus.corrupt || record.status == JournalRecordStatus.readFailure) {
      return false;
    }
    if (record.status == JournalRecordStatus.valid && record.journal!.operationId != journal.operationId) {
      return false;
    }
    return (await writeOwned(
      journal,
      expectedRaw: record.raw,
      createIfMissing: record.status == JournalRecordStatus.missing,
    )).ok;
  }

  @override
  Future<bool> clear() async {
    final record = await readRecord();
    if (record.status != JournalRecordStatus.valid || record.raw == null) {
      return record.status == JournalRecordStatus.missing;
    }
    return (await clearOwned(operationId: record.journal!.operationId, expectedRaw: record.raw!)).ok;
  }

  @override
  Future<bool> clearIfOperation(String operationId) async {
    final record = await readRecord();
    if (record.status == JournalRecordStatus.missing) return true;
    if (record.status != JournalRecordStatus.valid ||
        record.journal!.operationId != operationId ||
        record.raw == null) {
      return false;
    }
    return (await clearOwned(operationId: operationId, expectedRaw: record.raw!)).ok;
  }

  @override
  Future<void> backupCorrupt() async {
    final record = await readRecord();
    if (record.status == JournalRecordStatus.corrupt && record.raw != null) {
      await backupCorruptRaw(record.raw!, reason: record.error ?? 'journal_corrupt');
    }
  }

  @override
  Future<bool> clearCorrupt() async {
    final record = await readRecord();
    if (record.status == JournalRecordStatus.missing) return true;
    if (record.status != JournalRecordStatus.corrupt || record.raw == null) return false;
    final backup = await backupCorruptRaw(record.raw!, reason: record.error ?? 'journal_corrupt');
    if (!backup.ok || backup.backupKey == null || backup.sha256 == null) return false;
    return (await clearProtectedCorrupt(
      expectedRaw: record.raw!,
      backupKey: backup.backupKey!,
      expectedSha256: backup.sha256!,
    )).ok;
  }
}

final accessApplyStoreProvider = Provider<AccessApplyStore>((ref) => const PrefsAccessApplyStore());

/// Container-local lease ensuring only ONE coordinator applies a batch-owned
/// phoneConfirmMode: either AccessApplyController or legacy background refresh.
class AccessBatchCoordinationLease {
  bool batchOwnsPhoneConfirm = false;
}

final accessBatchCoordinationLeaseProvider = Provider<AccessBatchCoordinationLease>(
  (ref) => AccessBatchCoordinationLease(),
);
