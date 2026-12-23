// Runs first-run's selected features in the background after 「继续」 has left
// the summary page. Every operation is independent, bounded and recorded in
// [AccessApplyJournal]; a timeout means the native call may still have landed,
// so it is marked `outcomeUnknown` and reconciled from real state before retry.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../pets/overlay_channel.dart';
import '../pets/pet_prefs.dart';
import '../runtime/runtime_bridge.dart' show RuntimePhase;
import '../runtime/runtime_state.dart';
import 'access_apply_journal.dart';
import 'access_state.dart';
import 'bounded_timeouts.dart';
import 'engine_control.dart';
import 'phone_state.dart';
import 'settings_state.dart';
import 'system_actions_state.dart';

export 'access_apply_journal.dart';

const Object _unsetValue = Object();

class AccessApplyState {
  const AccessApplyState({
    this.journal,
    this.running = false,
    this.corrupt = false,
    this.recoverError,
    this.backupProtected = false,
    this.backupKey,
    this.backupSha256,
    this.clearPending = false,
    JournalRecordStatus? journalStatus,
  }) : journalStatus = journalStatus ?? (journal != null ? JournalRecordStatus.valid : JournalRecordStatus.missing);

  final AccessApplyJournal? journal;
  final bool running;

  /// True only for an actually decoded-corrupt active record. Read failures
  /// and timeouts use [journalStatus] so callers never confuse them.
  final bool corrupt;
  final String? recoverError;

  /// True only after a corrupt backup's platform bool AND reload/readback hash
  /// check succeeded. Never set merely because a backup attempt ran.
  final bool backupProtected;
  final String? backupKey;
  final String? backupSha256;

  /// All operations settled, but removing the owned Journal could not be
  /// confirmed. Never presented as completely finished.
  final bool clearPending;
  final JournalRecordStatus journalStatus;

  bool get hasJournalIssue =>
      corrupt ||
      journalStatus == JournalRecordStatus.corrupt ||
      journalStatus == JournalRecordStatus.readFailure ||
      journalStatus == JournalRecordStatus.timeout;

  bool get hasPending => hasJournalIssue || clearPending || (journal?.unfinished ?? false);
  bool get hasProblems => journal?.hasProblems ?? false;
  bool get needsRecoveryAttention => hasPending;

  /// Operations still needing the person: a permission to grant or a retry.
  List<AccessApplyOp> get pendingOps => [
    if (journal case final j?)
      for (final op in j.ops.values)
        if (op.state != AccessApplyOpState.applied && op.state != AccessApplyOpState.unsupported) op,
  ];

  AccessApplyState copyWith({
    Object? journal = _unsetValue,
    bool? running,
    bool? corrupt,
    Object? recoverError = _unsetValue,
    bool? backupProtected,
    Object? backupKey = _unsetValue,
    Object? backupSha256 = _unsetValue,
    bool? clearPending,
    JournalRecordStatus? journalStatus,
  }) => AccessApplyState(
    journal: identical(journal, _unsetValue) ? this.journal : journal as AccessApplyJournal?,
    running: running ?? this.running,
    corrupt: corrupt ?? this.corrupt,
    recoverError: identical(recoverError, _unsetValue) ? this.recoverError : recoverError as String?,
    backupProtected: backupProtected ?? this.backupProtected,
    backupKey: identical(backupKey, _unsetValue) ? this.backupKey : backupKey as String?,
    backupSha256: identical(backupSha256, _unsetValue) ? this.backupSha256 : backupSha256 as String?,
    clearPending: clearPending ?? this.clearPending,
    journalStatus: journalStatus ?? this.journalStatus,
  );
}

/// A journal accepted synchronously by [AccessApplyController.begin]. [durable]
/// completes once the journal has been persisted; only then may the original
/// `onboarding_access` selection be removed.
class AccessApplyAcceptance {
  const AccessApplyAcceptance(this.journal, this.durable);

  final AccessApplyJournal journal;
  final Future<bool> durable;
}

class _Outcome {
  const _Outcome(this.state, {this.error, this.restartNeeded = false, this.engineRestartedElsewhere = false});

  final AccessApplyOpState state;
  final String? error;
  final bool restartNeeded;
  final bool engineRestartedElsewhere;
}

final accessApplyProvider = NotifierProvider<AccessApplyController, AccessApplyState>(AccessApplyController.new);

class AccessApplyController extends Notifier<AccessApplyState> {
  /// Reads (permission/state checks) get a short bound.
  static const readTimeout = Duration(milliseconds: 2200);

  /// Writes and native switches get a little longer.
  static const writeTimeout = Duration(seconds: 4);

  static const _maxBackoffMs = 5 * 60 * 1000;

  AccessApplyStore get _store => ref.read(accessApplyStoreProvider);

  Future<void>? _recovery;
  Future<void>? _run;
  String? _runningId;
  AccessReadings? _providedReadings;
  final _timeouts = BoundedTimeouts();

  /// Serializes control-plane actions (begin after recovery, retry, resume).
  Future<void> _controlTail = Future<void>.value();

  /// Serializes journal writes; a failed snapshot is never cached as durable.
  Future<void> _writeTail = Future<void>.value();
  final Map<String, Future<bool>> _inflightWrites = {};
  String? _persistedKey;

  /// Native calls that outlived their bounded wait; retries reconcile from real
  /// state and never replay while one of these is still running.
  Future<void>? _storageInFlight;
  Future<Object>? _confirmInFlight;
  Future<bool>? _systemActionsInFlight;
  Future<void>? _petDefaultInFlight;
  Future<void>? _petOverlayInFlight;

  /// One necessary engine restart per batch, ever.
  final Set<String> _restartedBatches = {};

  @override
  AccessApplyState build() {
    ref.onDispose(_timeouts.cancelAll);
    _recovery = _recover();
    return const AccessApplyState();
  }

  int get _now => DateTime.now().millisecondsSinceEpoch;

  Future<T> _serial<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _controlTail = _controlTail.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  // ── Recovery ─────────────────────────────────────────────────────────────────

  Future<void> _recover() async {
    final record = await _readRecord();
    if (!ref.mounted) return;
    switch (record.status) {
      case JournalRecordStatus.missing:
        return;
      case JournalRecordStatus.corrupt:
        // Protect first; only report backupProtected after store readback + hash
        // verification succeeded. Active raw and original selection stay put
        // until the explicit recovery confirms conditional clear.
        final backup = await _backupRaw(record.raw, record.error ?? 'journal_corrupt');
        if (!ref.mounted || state.journal != null) return;
        state = AccessApplyState(
          corrupt: true,
          journalStatus: JournalRecordStatus.corrupt,
          backupProtected: backup.ok,
          backupKey: backup.backupKey,
          backupSha256: backup.sha256,
          recoverError: backup.ok ? (record.error ?? 'journal_corrupt') : backup.reason,
        );
        return;
      case JournalRecordStatus.readFailure:
      case JournalRecordStatus.timeout:
        // Unknown stored state: never back up a guessed value, never delete or
        // write over active data. Surface an explicit retryable unknown state.
        state = AccessApplyState(journalStatus: record.status, recoverError: record.error ?? 'journal_read_failed');
        return;
      case JournalRecordStatus.valid:
        final journal = record.journal!;
        if (state.journal != null) return;
        if (!journal.unfinished) {
          final cleared = await _clearIfOwned(journal.operationId);
          if (!ref.mounted) return;
          if (!cleared) {
            state = AccessApplyState(journal: journal, clearPending: true, recoverError: 'journal_clear_failed');
          }
          return;
        }
        state = AccessApplyState(journal: journal);
        _launch(journal, auto: true, durable: Future<bool>.value(true));
    }
  }

  /// Reads the stored record with explicit status. A caller-side timeout is a
  /// `timeout` record and an exception/read error is `readFailure`, never missing.
  Future<JournalRecord> _readRecord() async {
    final store = _store;
    if (store is AccessApplyProtectedStore) {
      try {
        return await _timeouts.run(() => store.readRecord(), writeTimeout, () => const JournalRecord.timeout());
      } on TimeoutException {
        return const JournalRecord.timeout();
      } catch (_) {
        return const JournalRecord.readFailure('journal_read_failed');
      }
    }
    if (store is AccessApplyRawStore) {
      try {
        final raw = await _timeouts.run(store.readRaw, writeTimeout, () => throw TimeoutException('journal_read'));
        return AccessApplyJournal.read(raw);
      } on TimeoutException {
        return const JournalRecord.timeout();
      } catch (_) {
        return const JournalRecord.readFailure('journal_read_failed');
      }
    }
    try {
      final journal = await _timeouts.run(store.read, writeTimeout, () => throw TimeoutException('journal_read'));
      return journal == null ? const JournalRecord.missing() : JournalRecord.valid(journal);
    } on TimeoutException {
      return const JournalRecord.timeout();
    } catch (_) {
      return const JournalRecord.readFailure('journal_read_failed');
    }
  }

  Future<BackupOutcome> _backupRaw(String? raw, String reason) async {
    if (raw == null) return const BackupOutcome(ok: false, reason: 'no_raw_to_backup');
    final store = _store;
    if (store is AccessApplyProtectedStore) {
      try {
        return await _timeouts.run(
          () => store.backupCorruptRaw(raw, reason: reason),
          writeTimeout,
          () => const BackupOutcome(ok: false, reason: 'backup_timeout'),
        );
      } catch (_) {
        return const BackupOutcome(ok: false, reason: 'backup_exception');
      }
    }
    // A legacy void backup API cannot prove persistence/readback: never trust it
    // as a gate for clearing the active record.
    return const BackupOutcome(ok: false, reason: 'legacy_backup_unverified');
  }

  /// Explicit recovery after the person presses 重试: re-read with typed status,
  /// back up + verify exact bytes, then conditionally clear while proving active
  /// has not changed and the backup is still intact. Every failure retains active.
  Future<void> _recoverCorrupt() async {
    final store = _store;
    if (store is! AccessApplyProtectedStore) {
      if (!ref.mounted) return;
      state = state.copyWith(
        corrupt: true,
        journalStatus: state.corrupt ? JournalRecordStatus.corrupt : state.journalStatus,
        backupProtected: false,
        recoverError: 'legacy_store_unverified',
      );
      return;
    }
    final record = await _readRecord();
    if (!ref.mounted) return;
    switch (record.status) {
      case JournalRecordStatus.readFailure:
      case JournalRecordStatus.timeout:
        state = AccessApplyState(journalStatus: record.status, recoverError: record.error ?? 'journal_read_failed');
        return;
      case JournalRecordStatus.missing:
        if (state.journal == null) {
          state = const AccessApplyState();
        } else {
          state = state.copyWith(running: false, recoverError: 'active_missing_externally');
        }
        return;
      case JournalRecordStatus.valid:
        final journal = record.journal!;
        if (!journal.unfinished) {
          final cleared = await _clearIfOwned(journal.operationId);
          if (!ref.mounted) return;
          state = cleared
              ? const AccessApplyState()
              : AccessApplyState(journal: journal, clearPending: true, recoverError: 'journal_clear_failed');
          return;
        }
        state = AccessApplyState(journal: journal);
        _launch(journal, auto: false, durable: Future<bool>.value(true));
        return;
      case JournalRecordStatus.corrupt:
        final raw = record.raw;
        if (raw == null) {
          state = const AccessApplyState(corrupt: true, recoverError: 'journal_raw_missing');
          return;
        }
        final backup = await _backupRaw(raw, record.error ?? 'journal_corrupt');
        if (!ref.mounted) return;
        if (!backup.ok || backup.backupKey == null || backup.sha256 == null) {
          state = AccessApplyState(
            corrupt: true,
            journalStatus: JournalRecordStatus.corrupt,
            backupProtected: false,
            recoverError: backup.reason,
          );
          return;
        }
        StoreMutationResult cleared;
        try {
          cleared = await _timeouts.run(
            () => store.clearProtectedCorrupt(
              expectedRaw: raw,
              backupKey: backup.backupKey!,
              expectedSha256: backup.sha256!,
            ),
            writeTimeout,
            () => StoreMutationResult.failure('clear_timeout', null, knownActiveState: false),
          );
        } catch (_) {
          cleared = StoreMutationResult.failure('clear_exception', null, knownActiveState: false);
        }
        if (!ref.mounted) return;
        state = cleared.ok
            ? const AccessApplyState()
            : AccessApplyState(
                corrupt: true,
                journalStatus: JournalRecordStatus.corrupt,
                // Backup itself was verified; clear failed or is unconfirmed.
                backupProtected: true,
                backupKey: backup.backupKey,
                backupSha256: backup.sha256,
                clearPending: true,
                recoverError: cleared.reason,
              );
        return;
    }
  }

  // ── Persistence ──────────────────────────────────────────────────────────────

  String _fingerprint(AccessApplyJournal journal) => jsonEncode(journal.toJson());

  /// Persists [journal] in call order. A failed or timed-out write is never
  /// cached: the next attempt queues a real write for the current snapshot,
  /// while an unchanged snapshot that really landed is not written twice.
  Future<bool> _persist(AccessApplyJournal journal) {
    final key = _fingerprint(journal);
    final active = _inflightWrites[key];
    if (active != null) return active;
    if (_persistedKey == key) return Future<bool>.value(true);
    final previous = _writeTail;
    final completer = Completer<bool>();
    final future = completer.future;
    _inflightWrites[key] = future;
    late final Future<void> run;
    run = () async {
      try {
        await previous;
      } catch (_) {}
      var ok = false;
      if (_persistedKey == key) {
        ok = true;
      } else {
        try {
          ok = await _writeStore(journal);
        } catch (_) {
          ok = false;
        }
        if (ok) {
          _persistedKey = key;
        } else if (_persistedKey == key) {
          _persistedKey = null;
        }
      }
      if (!completer.isCompleted) completer.complete(ok);
    }();
    _writeTail = run;
    unawaited(
      run.whenComplete(() {
        if (identical(_inflightWrites[key], future)) _inflightWrites.remove(key);
      }),
    );
    return future;
  }

  Future<bool> _writeStore(AccessApplyJournal journal) async {
    final store = _store;
    if (store is AccessApplyProtectedStore) {
      try {
        final current = await _timeouts.run(() => store.readRecord(), readTimeout, () => const JournalRecord.timeout());
        if (current.status != JournalRecordStatus.missing && current.status != JournalRecordStatus.valid) {
          return false;
        }
        final result = await _timeouts.run(
          () => store.writeOwned(
            journal,
            expectedRaw: current.raw,
            createIfMissing: current.status == JournalRecordStatus.missing,
          ),
          writeTimeout,
          () => StoreMutationResult.failure('write_timeout', null, knownActiveState: false),
        );
        return result.ok;
      } catch (_) {
        return false;
      }
    }
    try {
      return await _timeouts.run(() => store.write(journal), writeTimeout, () => false);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _clearIfOwned(String operationId) async {
    final store = _store;
    if (store is AccessApplyProtectedStore) {
      try {
        final current = await _timeouts.run(() => store.readRecord(), readTimeout, () => const JournalRecord.timeout());
        if (current.status == JournalRecordStatus.missing) return true;
        if (current.status != JournalRecordStatus.valid ||
            current.journal!.operationId != operationId ||
            current.raw == null) {
          return false;
        }
        final result = await _timeouts.run(
          () => store.clearOwned(operationId: operationId, expectedRaw: current.raw!),
          writeTimeout,
          () => StoreMutationResult.failure('clear_timeout', null, knownActiveState: false),
        );
        return result.ok;
      } catch (_) {
        return false;
      }
    }
    if (store is AccessApplyRawStore) {
      try {
        return await _timeouts.run(() => store.clearIfOperation(operationId), writeTimeout, () => false);
      } catch (_) {
        return false;
      }
    }
    // A bare AccessApplyStore cannot verify raw ownership atomically: refuse
    // unconditional clear() on the active slot.
    return false;
  }

  // ── Acceptance and coordination ──────────────────────────────────────────────

  /// Accepts the batch synchronously. Navigation never awaits anything here.
  int _batchSeq = 0;

  AccessApplyAcceptance begin({
    required Set<AccessFeature> features,
    required Set<AccessItem> skipped,
    AccessReadings? readings,
  }) {
    if (state.hasJournalIssue) {
      // Corrupt/readFailure/timeout never allow a new batch to replace memory or
      // active storage. A non-persisted placeholder keeps the sync return type.
      final placeholder = _newJournal(features, skipped);
      return AccessApplyAcceptance(placeholder, Future<bool>.value(false));
    }
    final existing = state.journal;
    if (existing != null && existing.unfinished) {
      final durable = _persist(existing);
      // A failed first write stopped the launch; once a retry lands, resume
      // the same batch instead of creating a duplicate operation.
      unawaited(
        durable.then((ok) {
          if (!ok || !ref.mounted) return;
          if (state.journal?.operationId != existing.operationId) return;
          if (_run != null) return;
          _launch(existing, auto: false, durable: Future<bool>.value(true));
        }),
      );
      return AccessApplyAcceptance(existing, durable);
    }
    final journal = _newJournal(features, skipped);
    final durable = _startNew(journal, readings: readings);
    return AccessApplyAcceptance(journal, durable);
  }

  AccessApplyJournal _newJournal(Set<AccessFeature> features, Set<AccessItem> skipped) {
    final now = _now;
    final featureNames = [for (final f in features) f.name];
    final kinds = AccessApplyJournal.kindsForFeatures(featureNames);
    final ops = <AccessApplyOpKind, AccessApplyOp>{
      for (final kind in AccessApplyOpKind.values)
        if (kinds.contains(kind)) kind: AccessApplyOp(kind: kind, updatedAt: now),
    };
    return AccessApplyJournal(
      operationId: '$now-${features.length}-${skipped.length}-${identityHashCode(this)}-${++_batchSeq}',
      createdAt: now,
      updatedAt: now,
      features: featureNames,
      skipped: [for (final i in skipped) i.name],
      ops: ops,
    );
  }

  Future<bool> _startNew(AccessApplyJournal journal, {AccessReadings? readings}) {
    return _serial(() async {
      final recovery = _recovery;
      if (recovery != null) {
        try {
          await recovery;
        } catch (_) {}
      }
      if (!ref.mounted) return false;
      if (state.hasJournalIssue) return false;
      final current = state.journal;
      if (current != null && current.operationId != journal.operationId) {
        // A recovered/older journal owns the slot: never overwrite it.
        return false;
      }
      _providedReadings = readings;
      state = AccessApplyState(journal: journal, running: true);
      final durable = _persist(journal);
      _launch(journal, auto: false, durable: durable);
      return await durable;
    });
  }

  void _launch(AccessApplyJournal journal, {required bool auto, Future<bool>? durable}) {
    final existing = _run;
    if (existing != null) {
      if (_runningId == journal.operationId) {
        if (durable != null) {
          unawaited(durable.then((_) => existing));
        }
        return;
      }
      // Different batch already active: never run two journals at once.
      unawaited(
        existing.catchError((Object _) {}).whenComplete(() {
          if (!ref.mounted) return;
          if (state.journal?.operationId == journal.operationId) {
            _launch(journal, auto: auto);
          }
        }),
      );
      return;
    }
    final ready = durable ?? Future<bool>.value(true);
    late final Future<void> completion;
    completion = ready.then((ok) async {
      if (!ok) {
        if (ref.mounted && state.journal?.operationId == journal.operationId) {
          state = state.copyWith(running: false);
        }
        return;
      }
      await _runJournal(journal, auto: auto);
    });
    _run = completion;
    _runningId = journal.operationId;
    unawaited(
      completion.whenComplete(() {
        if (identical(_run, completion)) {
          _run = null;
          _runningId = null;
        }
      }),
    );
  }

  /// Waits until the batch with [operationId] finishes its current run.
  Future<void> whenIdle(String operationId) async {
    if (_runningId == operationId && _run != null) {
      await _run!.catchError((Object _) {});
    }
  }

  /// Explicit retry from 系统权限 (or a test): ignores backoff, reconciles each
  /// operation from real state before replaying anything.
  /// Explicit public corrupt-record recovery entry (serialized with retryNow).
  Future<void> recoverCorrupt() async {
    final recovery = _recovery;
    if (recovery != null) {
      try {
        await recovery;
      } catch (_) {}
    }
    await _serial(() async {
      if (!ref.mounted) return;
      await _recoverCorrupt();
    });
  }

  Future<void> retryNow() async {
    final recovery = _recovery;
    if (recovery != null) {
      try {
        await recovery;
      } catch (_) {}
    }
    await _serial(() async {
      if (!ref.mounted) return;
      if (state.corrupt ||
          state.journalStatus == JournalRecordStatus.corrupt ||
          state.journalStatus == JournalRecordStatus.readFailure ||
          state.journalStatus == JournalRecordStatus.timeout) {
        await _recoverCorrupt();
        return;
      }
      final journal = state.journal;
      if (journal == null || (!journal.unfinished && !state.clearPending)) return;
      if (!journal.unfinished && state.clearPending) {
        final cleared = await _clearIfOwned(journal.operationId);
        if (!ref.mounted) return;
        state = cleared
            ? const AccessApplyState()
            : AccessApplyState(journal: journal, clearPending: true, recoverError: 'journal_clear_failed');
        return;
      }
      if (_run != null) return;
      state = state.copyWith(running: true);
      final durable = await _persist(journal);
      if (!durable || !ref.mounted) {
        if (ref.mounted) state = state.copyWith(running: false);
        return;
      }
      _launch(journal, auto: false, durable: Future<bool>.value(true));
    });
    final journal = state.journal;
    if (journal != null) await whenIdle(journal.operationId);
  }

  /// App resume / startup check: only runs operations whose backoff elapsed.
  Future<void> resumePending() async {
    final recovery = _recovery;
    if (recovery != null) {
      try {
        await recovery;
      } catch (_) {}
    }
    await _serial(() async {
      if (!ref.mounted) return;
      final journal = state.journal;
      if (journal == null || !journal.unfinished) return;
      if (_run != null && _runningId == journal.operationId) return;
      _launch(journal, auto: true);
    });
    final journal = state.journal;
    if (journal != null) await whenIdle(journal.operationId);
  }

  int _backoffMs(int attempts) {
    if (attempts <= 1) return 0;
    final shift = (attempts - 1).clamp(0, 6);
    return math.min(5000 * (1 << shift), _maxBackoffMs);
  }

  bool _mayRunAuto(AccessApplyOp op, int now) {
    if (op.attempts == 0 || op.updatedAt <= 0) return true;
    final wait = _backoffMs(op.attempts);
    if (wait == 0) return true;
    final elapsed = now - op.updatedAt;
    return elapsed < 0 || elapsed >= wait;
  }

  void _setJournal(AccessApplyJournal journal, {required bool running}) {
    if (!ref.mounted) return;
    state = AccessApplyState(journal: journal, running: running);
  }

  // ── Journal execution ────────────────────────────────────────────────────────

  Future<void> _runJournal(AccessApplyJournal initial, {required bool auto}) async {
    if (!ref.mounted) return;
    // Take the provided readings once for the immediate run only (tests/callers
    // passing the snapshot); recovery reads state fresh.
    final provided = _providedReadings;
    _providedReadings = null;
    var journal = state.journal?.operationId == initial.operationId ? state.journal! : initial;

    // A leftover `running` means the previous process died mid-operation: read
    // the real state before deciding anything, and persist that decision.
    var normalized = journal;
    for (final op in journal.ops.values) {
      if (op.state == AccessApplyOpState.running) {
        normalized = normalized.withOp(
          op.copyWith(state: AccessApplyOpState.outcomeUnknown, error: 'interrupted', updatedAt: _now),
        );
      }
    }
    if (!identical(normalized, journal)) {
      journal = normalized;
      _setJournal(journal, running: true);
      final ok = await _persist(journal);
      if (!ref.mounted) return;
      if (!ok) {
        _setJournal(journal, running: false);
        return;
      }
    }

    var restartEngine = false;
    var phoneRestarted = false;
    final startedAt = _now;
    for (final kind in AccessApplyOpKind.values) {
      if (!ref.mounted) return;
      var op = journal.ops[kind];
      if (op == null || op.reconciled) continue;
      if (auto && !_mayRunAuto(op, startedAt)) continue;

      // A previously unknown outcome is reconciled from real state first.
      if (op.state == AccessApplyOpState.outcomeUnknown) {
        final reconciled = await _reconcile(op, provided);
        if (!ref.mounted) return;
        if (reconciled == null) {
          // Still unknown or the original call is in flight: never replay.
          journal = journal.withOp(op.copyWith(updatedAt: _now));
          _setJournal(journal, running: true);
          final ok = await _persist(journal);
          if (!ref.mounted) return;
          if (!ok) {
            _setJournal(journal, running: false);
            return;
          }
          continue;
        }
        if (reconciled.state != AccessApplyOpState.pending) {
          final settled = op.copyWith(state: reconciled.state, error: reconciled.error, updatedAt: _now);
          journal = journal.withOp(settled);
          _setJournal(journal, running: true);
          final ok = await _persist(journal);
          if (!ref.mounted) return;
          if (!ok) {
            _setJournal(journal, running: false);
            return;
          }
          if (reconciled.restartNeeded) restartEngine = true;
          if (reconciled.engineRestartedElsewhere) {
            phoneRestarted = true;
            restartEngine = false;
          }
          continue;
        }
        // Definitively not applied: replaying is safe below.
      }

      final previousAttempts = op.attempts;
      final running = op.copyWith(state: AccessApplyOpState.running, attempts: op.attempts + 1, updatedAt: _now);
      journal = journal.withOp(running);
      _setJournal(journal, running: true);
      // The running intent must be durable before any side effect.
      final intentOk = await _persist(journal);
      if (!ref.mounted) return;
      if (!intentOk) {
        journal = journal.withOp(
          running.copyWith(state: AccessApplyOpState.failed, error: 'journal_intent_write_failed', updatedAt: _now),
        );
        _setJournal(journal, running: false);
        return;
      }
      final outcome = await _applyOne(op, provided, previousAttempts);
      if (!ref.mounted) return;
      final updated = running.copyWith(state: outcome.state, error: outcome.error, updatedAt: _now);
      journal = journal.withOp(updated);
      _setJournal(journal, running: true);
      // The result must be durable before the next operation starts.
      final resultOk = await _persist(journal);
      if (!ref.mounted) return;
      if (!resultOk) {
        journal = journal.withOp(updated.copyWith(error: 'journal_result_write_failed'));
        _setJournal(journal, running: false);
        return;
      }
      if (outcome.restartNeeded) restartEngine = true;
      if (outcome.engineRestartedElsewhere) {
        phoneRestarted = true;
        restartEngine = false;
      }
    }
    if (!ref.mounted) return;
    if (restartEngine && !phoneRestarted && !_restartedBatches.contains(journal.operationId)) {
      final phase = ref.read(localRuntimeProvider).status.phase;
      if (phase == RuntimePhase.running || phase == RuntimePhase.starting) {
        _restartedBatches.add(journal.operationId);
        unawaited(EngineControl.restart(ref.container));
      }
    }
    if (!journal.unfinished) {
      final cleared = await _clearIfOwned(journal.operationId);
      if (!ref.mounted) return;
      if (!cleared) {
        if (state.journal?.operationId == journal.operationId) {
          state = AccessApplyState(
            journal: journal,
            running: false,
            clearPending: true,
            recoverError: 'journal_clear_failed',
          );
        }
        return;
      }
      if (state.journal?.operationId == journal.operationId) {
        state = const AccessApplyState();
      }
    } else {
      _setJournal(journal, running: false);
    }
  }

  // ── Reconciliation ───────────────────────────────────────────────────────────

  /// Returns a settled outcome (applied/needsUser/failed), a `pending` outcome
  /// when the operation is definitely not applied and may be retried, or null
  /// while the outcome is still unknown or a native call is in flight.
  Future<_Outcome?> _reconcile(AccessApplyOp op, AccessReadings? provided) async {
    switch (op.kind) {
      case AccessApplyOpKind.files:
        if (ref.read(settingsProvider).phoneStorage) return const _Outcome(AccessApplyOpState.applied);
        if (_storageInFlight != null) return null;
        return const _Outcome(AccessApplyOpState.pending);
      case AccessApplyOpKind.phoneEnable:
        if (ref.read(phoneProvider).toggling) return null;
        final phone = ref.read(phoneProvider);
        if (phone.status.ready && phone.status.enabled) return const _Outcome(AccessApplyOpState.applied);
        await _attempt(() => ref.read(phoneProvider.notifier).refreshStatus(), readTimeout);
        if (!ref.mounted) return null;
        final after = ref.read(phoneProvider);
        if (after.status.ready && after.status.enabled) return const _Outcome(AccessApplyOpState.applied);
        if (after.toggling || !after.status.ready) return null;
        return const _Outcome(AccessApplyOpState.pending);
      case AccessApplyOpKind.phoneConfirmMode:
        if (_confirmInFlight != null || ref.read(phoneProvider.notifier).hasConfirmNativeWriteInFlight) return null;
        final pending = await _readPendingConfirmValue();
        if (!ref.mounted) return null;
        switch (pending.status) {
          case PendingConfirmStatus.absent:
            return const _Outcome(AccessApplyOpState.applied);
          case PendingConfirmStatus.unavailable:
            return _Outcome(AccessApplyOpState.outcomeUnknown, error: pending.reason ?? 'phone_confirm_unavailable');
          case PendingConfirmStatus.pending:
            return const _Outcome(AccessApplyOpState.pending);
        }
      case AccessApplyOpKind.systemActions:
        if (_systemActionsInFlight != null) return null;
        if (ref.read(systemActionsProvider).enabled) return const _Outcome(AccessApplyOpState.applied);
        return const _Outcome(AccessApplyOpState.pending);
      case AccessApplyOpKind.petDefault:
        if (_petDefaultInFlight != null) return null;
        if (ref.read(petPrefsProvider).packExplicit) return const _Outcome(AccessApplyOpState.applied);
        return const _Outcome(AccessApplyOpState.pending);
      case AccessApplyOpKind.petOverlay:
        final overlay = ref.read(petOverlayProvider);
        if (overlay.working) return const _Outcome(AccessApplyOpState.applied);
        if (_petOverlayInFlight != null) return null;
        final readings = await _readings(provided);
        if (readings?.overlay == false && readings?.overlayUnknown != true) {
          return const _Outcome(AccessApplyOpState.needsUserAction, error: 'overlay_permission_off');
        }
        if (readings?.overlay == true) return const _Outcome(AccessApplyOpState.pending);
        if (overlay.enabled && overlay.permission == PetOverlayPermission.unknown) {
          return const _Outcome(AccessApplyOpState.applied);
        }
        return null;
    }
  }

  Future<(T?, bool, bool)> _attempt<T>(Future<T> Function() action, Duration limit) async {
    try {
      final value = await _timeouts.run(action, limit, () => throw TimeoutException('bounded'));
      return (value, false, false);
    } on TimeoutException {
      return (null, true, false);
    } catch (_) {
      return (null, false, true);
    }
  }

  Future<AccessReadings?> _readings(AccessReadings? provided) async {
    if (provided != null) return provided;
    try {
      return await _timeouts.run(
        () => ref.read(accessDriverProvider).read(),
        readTimeout,
        () => throw TimeoutException('access_read'),
      );
    } catch (_) {
      return null;
    }
  }

  Future<PendingConfirmValue> _readPendingConfirmValue() async {
    try {
      return await _timeouts.run(
        () => ref.read(phoneProvider.notifier).readPendingConfirmMode(),
        readTimeout,
        () => const PendingConfirmValue.unavailable('pending_read_timeout'),
      );
    } catch (_) {
      return const PendingConfirmValue.unavailable('pending_read_failed');
    }
  }

  Future<_Outcome> _applyOne(AccessApplyOp op, AccessReadings? provided, int previousAttempts) async {
    try {
      return switch (op.kind) {
        AccessApplyOpKind.files => await _applyFiles(provided, previousAttempts),
        AccessApplyOpKind.phoneEnable => await _applyPhoneEnable(),
        AccessApplyOpKind.phoneConfirmMode => await _applyPhoneConfirmMode(),
        AccessApplyOpKind.systemActions => await _applySystemActions(),
        AccessApplyOpKind.petDefault => await _applyPetDefault(),
        AccessApplyOpKind.petOverlay => await _applyPetOverlay(provided),
      };
    } catch (error) {
      return _Outcome(AccessApplyOpState.failed, error: 'exception:${error.runtimeType}');
    }
  }

  Future<_Outcome> _applyFiles(AccessReadings? provided, int previousAttempts) async {
    if (ref.read(settingsProvider).phoneStorage) {
      // Already on: only a previously attempted journal run owed an engine
      // restart for the change; a fresh first run has nothing to change.
      return _Outcome(AccessApplyOpState.applied, restartNeeded: previousAttempts > 0);
    }
    var storage = (await _readings(provided))?.storage;
    if (storage == null) {
      final (granted, _, _) = await _attempt(
        () async => (await ref.read(runtimeBridgeProvider).storageStatus()).granted,
        readTimeout,
      );
      storage = granted;
    }
    if (storage == false) {
      return const _Outcome(AccessApplyOpState.needsUserAction, error: 'storage_permission_off');
    }
    if (storage == null) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'storage_permission_unknown');
    }
    late final Future<void> write;
    write = ref.read(settingsProvider.notifier).setPhoneStorage(true).whenComplete(() {
      if (identical(_storageInFlight, write)) _storageInFlight = null;
    });
    _storageInFlight = write;
    final (_, timedOut, _) = await _attempt<void>(() => write, writeTimeout);
    if (ref.read(settingsProvider).phoneStorage) {
      return const _Outcome(AccessApplyOpState.applied, restartNeeded: true);
    }
    if (timedOut || _storageInFlight != null) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'storage_write_timeout');
    }
    return const _Outcome(AccessApplyOpState.failed, error: 'storage_write_failed');
  }

  Future<_Outcome> _applyPhoneEnable() async {
    final phone = ref.read(phoneProvider);
    if (phone.status.ready && phone.status.enabled) {
      return const _Outcome(AccessApplyOpState.applied);
    }
    if (phone.toggling) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'phone_toggling');
    }
    final (result, timedOut, _) = await _attempt(() => ref.read(phoneProvider.notifier).setEnabled(true), writeTimeout);
    if (result != null && result.ok) {
      return _Outcome(AccessApplyOpState.applied, engineRestartedElsewhere: result.restarting);
    }
    // Reconcile from the real status before deciding it failed.
    await _attempt(() => ref.read(phoneProvider.notifier).refreshStatus(), readTimeout);
    final after = ref.read(phoneProvider);
    if (after.status.ready && after.status.enabled) {
      return const _Outcome(AccessApplyOpState.applied);
    }
    if (timedOut || after.toggling || !after.status.ready) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'phone_enable_timeout');
    }
    return const _Outcome(AccessApplyOpState.failed, error: 'phone_enable_failed');
  }

  Future<_Outcome> _applyPhoneConfirmMode() async {
    final phone = ref.read(phoneProvider.notifier);
    if (_confirmInFlight != null || phone.hasConfirmNativeWriteInFlight) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'phone_confirm_in_flight');
    }
    late final Future<PendingConfirmApplyResult> call;
    call = Future<PendingConfirmApplyResult>.sync(phone.applyPendingConfirmModeDetailed).whenComplete(() {
      if (identical(_confirmInFlight, call)) _confirmInFlight = null;
    });
    _confirmInFlight = call;
    final (result, timedOut, failed) = await _attempt<PendingConfirmApplyResult>(() => call, writeTimeout * 2);
    if (result != null) {
      switch (result.status) {
        case PendingConfirmApplyStatus.completed:
          return const _Outcome(AccessApplyOpState.applied);
        case PendingConfirmApplyStatus.unavailable:
        case PendingConfirmApplyStatus.inFlight:
          return _Outcome(AccessApplyOpState.outcomeUnknown, error: result.reason ?? 'phone_confirm_unavailable');
        case PendingConfirmApplyStatus.sideEffectAppliedCleanupPending:
          return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'phone_confirm_cleanup_pending');
        case PendingConfirmApplyStatus.failed:
          return _Outcome(AccessApplyOpState.failed, error: result.reason ?? 'phone_confirm_failed');
      }
    }
    // Bounded timeout/exception never falls back to "pending==null => applied".
    return _Outcome(
      AccessApplyOpState.outcomeUnknown,
      error: failed ? 'phone_confirm_exception' : (timedOut ? 'phone_confirm_timeout' : 'phone_confirm_unknown'),
    );
  }

  Future<_Outcome> _applySystemActions() async {
    if (ref.read(systemActionsProvider).enabled) return const _Outcome(AccessApplyOpState.applied);
    if (_systemActionsInFlight != null) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'system_actions_in_flight');
    }
    late final Future<bool> call;
    call = ref.read(systemActionsProvider.notifier).setEnabled(true).whenComplete(() {
      if (identical(_systemActionsInFlight, call)) _systemActionsInFlight = null;
    });
    _systemActionsInFlight = call;
    final (ok, timedOut, _) = await _attempt<bool>(() => call, writeTimeout);
    if (ok == true || ref.read(systemActionsProvider).enabled) {
      return const _Outcome(AccessApplyOpState.applied);
    }
    if (timedOut || _systemActionsInFlight != null) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'system_actions_timeout');
    }
    return const _Outcome(AccessApplyOpState.failed, error: 'system_actions_failed');
  }

  Future<_Outcome> _applyPetDefault() async {
    if (ref.read(petPrefsProvider).packExplicit) return const _Outcome(AccessApplyOpState.applied);
    if (_petDefaultInFlight != null) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'pet_default_in_flight');
    }
    late final Future<void> call;
    call = ref.read(petPrefsProvider.notifier).adoptDefault().whenComplete(() {
      if (identical(_petDefaultInFlight, call)) _petDefaultInFlight = null;
    });
    _petDefaultInFlight = call;
    final (_, timedOut, _) = await _attempt<void>(() => call, writeTimeout);
    if (ref.read(petPrefsProvider).packExplicit) {
      return const _Outcome(AccessApplyOpState.applied);
    }
    if (timedOut || _petDefaultInFlight != null) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'pet_default_timeout');
    }
    return const _Outcome(AccessApplyOpState.failed, error: 'pet_default_failed');
  }

  Future<_Outcome> _applyPetOverlay(AccessReadings? provided) async {
    final overlay = ref.read(petOverlayProvider);
    if (overlay.working) return const _Outcome(AccessApplyOpState.applied);
    final readings = await _readings(provided);
    final unknown = readings?.overlayUnknown ?? false;
    final permitted = readings?.overlay;
    if (permitted == false && !unknown) {
      return const _Outcome(AccessApplyOpState.needsUserAction, error: 'overlay_permission_off');
    }
    if (permitted == null && !unknown) {
      if (overlay.enabled && (overlay.permission.usable || overlay.permission == PetOverlayPermission.unknown)) {
        return const _Outcome(AccessApplyOpState.applied);
      }
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_permission_unknown');
    }
    // Unknown vendor status: turning on is enough to enable; the UI still says
    // 「暂无法确认」 until the window is verified.
    if (overlay.enabled && (overlay.permission.usable || overlay.permission == PetOverlayPermission.unknown)) {
      return const _Outcome(AccessApplyOpState.applied);
    }
    if (_petOverlayInFlight != null) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_enable_in_flight');
    }
    late final Future<void> call;
    call = ref.read(petOverlayProvider.notifier).turnOn().whenComplete(() {
      if (identical(_petOverlayInFlight, call)) _petOverlayInFlight = null;
    });
    _petOverlayInFlight = call;
    final (_, timedOut, _) = await _attempt<void>(() => call, writeTimeout * 2);
    final now = ref.read(petOverlayProvider);
    if (now.working) return const _Outcome(AccessApplyOpState.applied);
    if (now.enabled && now.permission == PetOverlayPermission.unknown) {
      return const _Outcome(AccessApplyOpState.applied);
    }
    if (timedOut || _petOverlayInFlight != null) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_enable_timeout');
    }
    return const _Outcome(AccessApplyOpState.failed, error: 'overlay_enable_failed');
  }
}
