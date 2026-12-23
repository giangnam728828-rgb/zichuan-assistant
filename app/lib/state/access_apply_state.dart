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
    this.coordinationBlocked = false,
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

  /// Bounded caller wait expired while a store Future is still unsettled. The
  /// serial owner queue is NOT released until that Future settles + readback.
  final bool coordinationBlocked;
  final JournalRecordStatus journalStatus;

  bool get hasJournalIssue =>
      corrupt ||
      journalStatus == JournalRecordStatus.corrupt ||
      journalStatus == JournalRecordStatus.readFailure ||
      journalStatus == JournalRecordStatus.timeout;

  bool get hasPending => hasJournalIssue || clearPending || coordinationBlocked || (journal?.unfinished ?? false);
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
    bool? coordinationBlocked,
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
    coordinationBlocked: coordinationBlocked ?? this.coordinationBlocked,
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

/// Injectable seam for EngineControl.restart so tests can verify result/timeout/
/// exception/late-settle behavior; production delegates unchanged.
final engineRestartProvider = Provider<Future<bool> Function(ProviderContainer)>((ref) => EngineControl.restart);

class _TimerRegistration {
  _TimerRegistration(this.timer, this.onDisposeCancel);
  final Timer timer;
  final void Function() onDisposeCancel;
}

/// Caller-side timers only: cancelling a timer never cancels the underlying
/// Future. Queue tasks await underlying Futures in [_drainStoresAndReconcile].
class _OwnerBounds {
  final Set<_TimerRegistration> _entries = <_TimerRegistration>{};

  _TimerRegistration register(Duration limit, void Function() fire, void Function() disposeCancel) {
    late _TimerRegistration entry;
    final timer = Timer(limit, () {
      _entries.remove(entry);
      fire();
    });
    entry = _TimerRegistration(timer, disposeCancel);
    _entries.add(entry);
    return entry;
  }

  void cancel(_TimerRegistration? entry) {
    if (entry == null) return;
    entry.timer.cancel();
    _entries.remove(entry);
  }

  void cancelAll() {
    final copy = List<_TimerRegistration>.of(_entries);
    _entries.clear();
    for (final e in copy) {
      e.timer.cancel();
      e.onDisposeCancel();
    }
  }
}

class _TaskContext {
  final Completer<Object?> caller = Completer<Object?>();
  final List<Future<void>> underlyingStores = <Future<void>>[];
  final List<_TimerRegistration> storeTimers = <_TimerRegistration>[];
  _TimerRegistration? outerTimer;
  void Function()? abortActiveStoreWait;
  bool timedOut = false;
  bool aborted = false;
  bool hadStoreTimeout = false;
  bool unconfirmedStore = false;
  final Set<String> touchedOperations = <String>{};
}

class _StoreStep<T> {
  const _StoreStep._({this.value, this.timedOut = false, this.failed = false, this.error});
  const _StoreStep.ok(T value) : this._(value: value);
  const _StoreStep.timeout() : this._(timedOut: true);
  const _StoreStep.failed(Object error) : this._(failed: true, error: error);

  final T? value;
  final bool timedOut;
  final bool failed;
  final Object? error;
}

class _RunHandle {
  _RunHandle(this.operationId, this.token, this.auto);

  final String operationId;
  final int token;
  bool auto;
  bool cancelled = false;
  bool started = false;
  final Completer<void> done = Completer<void>();
}

class _RunPlan {
  const _RunPlan(this.run, this.ok);
  final _RunHandle? run;
  final bool ok;
}

class AccessApplyController extends Notifier<AccessApplyState> {
  static const readTimeout = Duration(milliseconds: 2200);
  static const writeTimeout = Duration(seconds: 4);
  static const _maxBackoffMs = 5 * 60 * 1000;

  /// Explicit batch dependency graph (not enum-order coupling): only
  /// phoneConfirmMode requires phoneEnable, and petOverlay requires petDefault.
  /// Independent modules may proceed after unrelated failures, but a non-settled
  /// prerequisite always blocks its dependents.
  static const dependencyGraph = <AccessApplyOpKind, Set<AccessApplyOpKind>>{
    AccessApplyOpKind.files: <AccessApplyOpKind>{},
    AccessApplyOpKind.phoneEnable: <AccessApplyOpKind>{},
    AccessApplyOpKind.phoneConfirmMode: <AccessApplyOpKind>{AccessApplyOpKind.phoneEnable},
    AccessApplyOpKind.systemActions: <AccessApplyOpKind>{},
    AccessApplyOpKind.petDefault: <AccessApplyOpKind>{},
    AccessApplyOpKind.petOverlay: <AccessApplyOpKind>{AccessApplyOpKind.petDefault},
  };

  AccessApplyStore get _store => ref.read(accessApplyStoreProvider);

  /// THE single ordered coordination boundary for all batch state changes and
  /// Journal read/write/clear/recover/begin/retry/resume operations. Internal
  /// bodies run directly on this queue and never call `_owner.enqueue` again.
  final AccessSerialExecutor _owner = AccessSerialExecutor();
  final _OwnerBounds _bounds = _OwnerBounds();
  final _timeouts = BoundedTimeouts();

  /// Per-operationId handles accessed ONLY on `_owner` (single isolate owner).
  /// Different operationIds can never overwrite each other's entry or completer.
  final Map<String, _RunHandle> _scheduledRuns = <String, _RunHandle>{};
  int _runSeq = 0;

  /// 0 or 1: incremented before starting a store Future and decremented only when
  /// that underlying Future settles (never decremented merely by caller timeout).
  int _storeIoInFlight = 0;

  /// Last backend-verified exact active raw and its operationId; CAS input to all
  /// subsequent writes/clears on that operation.
  String? _ownedRaw;
  String? _ownedOperationId;
  final Map<String, String> _persistedByOperation = <String, String>{};
  AccessBatchCoordinationLease? _lease;

  AccessReadings? _providedReadings;
  int _batchSeq = 0;

  Future<void>? _storageInFlight;
  Future<Object>? _confirmInFlight;
  Future<bool>? _systemActionsInFlight;
  Future<void>? _petDefaultInFlight;
  Future<void>? _petOverlayInFlight;

  /// Batches for which engine restart was requested and whose active Journal has
  /// NOT been verified cleared yet. Entries are removed ONLY at verified clear
  /// (slot release), so lifecycle is bounded by unfinished batches and a batch
  /// never restarts twice before clearing.
  final Set<String> _restartedBatches = <String>{};

  /// Underlying restart Future slots: NOT removed on caller timeout, only on settle.
  final Map<String, Future<bool>> _restartInFlight = <String, Future<bool>>{};
  final Map<String, bool> _restartKnownOutcome = <String, bool>{};
  static const restartTimeout = Duration(seconds: 20);

  /// Read-only diagnostic count for lifecycle tests.
  int get trackedRestartedBatchesForTest => _restartedBatches.length;

  @override
  AccessApplyState build() {
    final lease = ref.read(accessBatchCoordinationLeaseProvider)..batchOwnsPhoneConfirm = true;
    _lease = lease;
    ref.onDispose(() {
      lease.batchOwnsPhoneConfirm = false;
      _bounds.cancelAll();
      _timeouts.cancelAll();
    });
    // Initial recovery is the first task on `_owner`; every public entry point
    // is also enqueued on `_owner`, so FIFO gives exact causal ordering without
    // awaiting another `_owner` future from inside `_owner`.
    final initial = _submitOnOwner<bool>(
      callerLimit: writeTimeout,
      timeoutValue: () => false,
      onCallerTimeout: () => _markJournalReadTimeoutUi(),
      body: (ctx, completeEarly) async {
        await _recoverStartupBody(ctx);
        return true;
      },
    );
    initial.ignore();
    return const AccessApplyState();
  }

  int get _now => DateTime.now().millisecondsSinceEpoch;

  // ── Single-owner submission and bounded-store machinery ─────────────────────

  Future<T> _submitOnOwner<T>({
    required Duration callerLimit,
    required T Function() timeoutValue,
    required void Function() onCallerTimeout,
    required Future<T> Function(_TaskContext ctx, void Function(T value) completeEarly) body,
  }) {
    final ctx = _TaskContext();
    final outerReg = _bounds.register(
      callerLimit,
      () {
        ctx.timedOut = true;
        ctx.aborted = true;
        ctx.abortActiveStoreWait?.call();
        onCallerTimeout();
        if (!ctx.caller.isCompleted) ctx.caller.complete(timeoutValue());
      },
      () {
        ctx.aborted = true;
        ctx.abortActiveStoreWait?.call();
        if (!ctx.caller.isCompleted) ctx.caller.complete(timeoutValue());
      },
    );
    ctx.outerTimer = outerReg;

    final task = _owner.enqueue(() async {
      T? result;
      Object? error;
      try {
        if (!ctx.timedOut && ref.mounted) {
          result = await body(ctx, (value) {
            if (!ctx.caller.isCompleted) ctx.caller.complete(value);
          });
        }
      } catch (e) {
        error = e;
      }

      _bounds.cancel(outerReg);
      if (!ctx.caller.isCompleted) {
        if (error != null || result == null) {
          onCallerTimeout();
          if (!ctx.caller.isCompleted) ctx.caller.complete(timeoutValue());
        } else {
          ctx.caller.complete(result);
        }
      }
      // Logical result already delivered to caller. The `_owner` queue itself
      // remains occupied until every started underlying store Future settles.
      _syncConfirmLease();
      await _drainStoresAndReconcile(ctx);
      _syncConfirmLease();
    });
    task.ignore();
    return ctx.caller.future.then<T>((value) => value as T);
  }

  Future<_StoreStep<T>> _storeCall<T>(
    _TaskContext ctx,
    Duration limit,
    Future<T> Function() action, {
    required void Function() onTimeoutUi,
  }) {
    final view = Completer<_StoreStep<T>>();
    late final void Function() abortWait;
    late _TimerRegistration reg;
    var settled = false;
    abortWait = () {
      // A caller timed out while this store Future is still pending: queue drain
      // MUST wait for underlying settle and do a fresh readback reconcile.
      ctx.hadStoreTimeout = true;
      if (!view.isCompleted) view.complete(_StoreStep<T>.timeout());
    };

    reg = _bounds.register(
      limit,
      () {
        ctx.hadStoreTimeout = true;
        ctx.aborted = true;
        onTimeoutUi();
        if (!view.isCompleted) view.complete(_StoreStep<T>.timeout());
      },
      () {
        if (!view.isCompleted) view.complete(_StoreStep<T>.timeout());
      },
    );
    ctx.storeTimers.add(reg);
    ctx.abortActiveStoreWait = abortWait;

    final source = Future<T>.sync(action);
    _storeIoInFlight++;
    ctx.underlyingStores.add(source.then<void>((_) {}, onError: (Object _, StackTrace stack) {}));
    source.then(
      (value) {
        if (settled) return;
        settled = true;
        _storeIoInFlight--;
        _bounds.cancel(reg);
        ctx.storeTimers.remove(reg);
        if (identical(ctx.abortActiveStoreWait, abortWait)) ctx.abortActiveStoreWait = null;
        if (!view.isCompleted) view.complete(_StoreStep<T>.ok(value));
      },
      onError: (Object error, StackTrace stack) {
        if (settled) return;
        settled = true;
        _storeIoInFlight--;
        _bounds.cancel(reg);
        ctx.storeTimers.remove(reg);
        if (identical(ctx.abortActiveStoreWait, abortWait)) ctx.abortActiveStoreWait = null;
        if (!view.isCompleted) view.complete(_StoreStep<T>.failed(error));
      },
    );
    return view.future;
  }

  Future<void> _drainStoresAndReconcile(_TaskContext ctx) async {
    for (final timer in List<_TimerRegistration>.of(ctx.storeTimers)) {
      _bounds.cancel(timer);
    }
    ctx.storeTimers.clear();
    ctx.abortActiveStoreWait = null;
    // Non-throwing wrappers: complete only when underlying store Futures settle.
    // This await is INSIDE the `_owner` task, so queue release waits for settle.
    await Future.wait(List<Future<void>>.of(ctx.underlyingStores));

    if (ctx.hadStoreTimeout || ctx.unconfirmedStore) {
      final fresh = await _readStoreUnboundedAfterSettle();
      if (!ref.mounted) return;
      _reconcileSnapshotAfterLateIo(ctx, fresh);
    }
    _syncConfirmLease();
  }

  void _syncConfirmLease() {
    final lease = _lease;
    if (lease == null) return;
    final j = state.journal;
    final confirmOp = j?.ops[AccessApplyOpKind.phoneConfirmMode];
    lease.batchOwnsPhoneConfirm = state.hasJournalIssue || (confirmOp != null && !confirmOp.reconciled);
  }

  Future<JournalRecord> _readStoreUnboundedAfterSettle() async {
    try {
      final store = _store;
      if (store is AccessApplyProtectedStore) return await store.readRecord();
      if (store is AccessApplyRawStore) {
        final raw = await store.readRaw();
        return AccessApplyJournal.read(raw);
      }
      final journal = await store.read();
      return journal == null ? const JournalRecord.missing() : JournalRecord.valid(journal);
    } catch (_) {
      return const JournalRecord.readFailure('journal_read_failed');
    }
  }

  void _reconcileSnapshotAfterLateIo(_TaskContext ctx, JournalRecord fresh) {
    switch (fresh.status) {
      case JournalRecordStatus.valid:
        final j = fresh.journal!;
        _ownedRaw = fresh.raw;
        _ownedOperationId = j.operationId;
        _persistedByOperation[j.operationId] = _fingerprint(j);
        if (ctx.touchedOperations.contains(j.operationId) || state.journal?.operationId == j.operationId) {
          state = AccessApplyState(
            journal: j,
            running: false,
            journalStatus: JournalRecordStatus.valid,
            clearPending: !j.unfinished,
            recoverError: j.unfinished ? 'journal_settled_after_timeout' : 'journal_clear_pending',
          );
        }
        return;
      case JournalRecordStatus.missing:
        for (final opId in ctx.touchedOperations) {
          _persistedByOperation.remove(opId);
          _restartedBatches.remove(opId);
        }
        if (_ownedOperationId == null || ctx.touchedOperations.contains(_ownedOperationId)) {
          _ownedRaw = null;
          _ownedOperationId = null;
        }
        if (state.journal == null || ctx.touchedOperations.contains(state.journal!.operationId)) {
          state = const AccessApplyState();
        }
        return;
      case JournalRecordStatus.corrupt:
        for (final opId in ctx.touchedOperations) {
          _persistedByOperation.remove(opId);
        }
        _ownedRaw = null;
        if (state.journal == null || ctx.touchedOperations.contains(state.journal!.operationId)) {
          state = const AccessApplyState(corrupt: true, journalStatus: JournalRecordStatus.corrupt);
        }
        return;
      case JournalRecordStatus.readFailure:
      case JournalRecordStatus.timeout:
        for (final opId in ctx.touchedOperations) {
          _persistedByOperation.remove(opId);
        }
        _ownedRaw = null;
        if (state.journal == null || ctx.touchedOperations.contains(state.journal!.operationId)) {
          state = AccessApplyState(journalStatus: fresh.status, recoverError: fresh.error ?? 'journal_read_failed');
        }
        return;
    }
  }

  String _fingerprint(AccessApplyJournal journal) => jsonEncode(journal.toJson());

  // ── Store primitives (all called directly on `_owner`) ──────────────────────

  Future<JournalRecord> _readStoreInOwner(_TaskContext ctx) async {
    final step = await _storeCall<JournalRecord>(
      ctx,
      writeTimeout,
      _readStoreUnboundedAfterSettle,
      onTimeoutUi: _markJournalReadTimeoutUi,
    );
    if (step.timedOut) return const JournalRecord.timeout();
    if (step.failed || step.value == null) return const JournalRecord.readFailure('journal_read_failed');
    return step.value!;
  }

  Future<bool> _persistInOwner(_TaskContext ctx, AccessApplyJournal journal, {required bool createIfMissing}) async {
    if (ctx.aborted || !ref.mounted) return false;
    if (state.hasJournalIssue) return false;
    ctx.touchedOperations.add(journal.operationId);

    var allowCreate = createIfMissing;
    String? expectedRaw = createIfMissing ? null : (_ownedOperationId == journal.operationId ? _ownedRaw : null);
    if (!allowCreate && expectedRaw == null) {
      final current = await _readStoreInOwner(ctx);
      if (ctx.aborted) return false;
      if (current.status == JournalRecordStatus.missing) {
        allowCreate = true;
        expectedRaw = null;
      } else if (current.status == JournalRecordStatus.valid &&
          current.journal!.operationId == journal.operationId &&
          current.raw != null) {
        expectedRaw = current.raw;
      } else {
        return false;
      }
    }

    final store = _store;
    final step = await _storeCall<StoreMutationResult>(ctx, writeTimeout, () {
      if (store is AccessApplyProtectedStore) {
        return store.writeOwned(journal, expectedRaw: expectedRaw, createIfMissing: allowCreate);
      }
      return store
          .write(journal)
          .then(
            (ok) => StoreMutationResult(
              ok: ok,
              reason: ok ? 'legacy_write' : 'write_false',
              activeRaw: ok ? jsonEncode(journal.toJson()) : null,
              knownActiveState: ok,
            ),
          );
    }, onTimeoutUi: () => _markWriteBlockedUi(journal.operationId));

    if (step.timedOut) return false;
    if (step.failed || step.value == null) {
      _persistedByOperation.remove(journal.operationId);
      if (state.journal?.operationId == journal.operationId) {
        state = state.copyWith(running: false, recoverError: 'journal_write_exception');
      }
      return false;
    }

    final res = step.value!;
    if (!res.knownActiveState) ctx.unconfirmedStore = true;
    final actualRaw = res.knownActiveState ? res.activeRaw : null;
    if (res.knownActiveState) {
      final actualRecord = AccessApplyJournal.read(actualRaw);
      if (actualRecord.status == JournalRecordStatus.valid && actualRaw != null) {
        _ownedRaw = actualRaw;
        _ownedOperationId = actualRecord.journal!.operationId;
      } else if (actualRaw == null && _ownedOperationId == journal.operationId) {
        _ownedRaw = null;
        _ownedOperationId = null;
      }
    }

    if (res.ok) {
      _persistedByOperation[journal.operationId] = _fingerprint(journal);
      return true;
    }

    // Never cache a failed snapshot as durable; adopt actual store ownership when
    // conflict shows another active/corrupt record so memory never masks it.
    _persistedByOperation.remove(journal.operationId);
    final rawAfter = res.knownActiveState ? res.activeRaw : null;
    if (rawAfter != null) {
      final recAfter = AccessApplyJournal.read(rawAfter);
      if (recAfter.status == JournalRecordStatus.corrupt) {
        state = const AccessApplyState(
          corrupt: true,
          journalStatus: JournalRecordStatus.corrupt,
          recoverError: 'journal_corrupt',
        );
        return false;
      }
      if (recAfter.status == JournalRecordStatus.valid &&
          (res.reason == 'other_operation_owns_slot' ||
              res.reason == 'active_not_missing' ||
              res.reason == 'active_changed' ||
              res.reason == 'active_corrupt_unprotected')) {
        if (state.journal == null || state.journal!.operationId != recAfter.journal!.operationId) {
          state = AccessApplyState(
            journal: recAfter.journal,
            running: false,
            clearPending: !recAfter.journal!.unfinished,
            recoverError: res.reason,
          );
        }
        return false;
      }
    }
    if (state.journal?.operationId == journal.operationId) {
      state = state.copyWith(running: false, recoverError: res.reason);
    }
    return false;
  }

  Future<bool> _clearOwnedInOwner(_TaskContext ctx, String operationId, {String? expectedRaw}) async {
    if (ctx.aborted || !ref.mounted) return false;
    ctx.touchedOperations.add(operationId);
    var raw = expectedRaw ?? (_ownedOperationId == operationId ? _ownedRaw : null);
    if (raw == null) {
      final current = await _readStoreInOwner(ctx);
      if (ctx.aborted || current.status == JournalRecordStatus.missing) {
        if (current.status == JournalRecordStatus.missing) {
          _persistedByOperation.remove(operationId);
          _restartedBatches.remove(operationId);
          return true;
        }
        return false;
      }
      if (current.status != JournalRecordStatus.valid ||
          current.journal!.operationId != operationId ||
          current.raw == null) {
        return false;
      }
      raw = current.raw;
    }

    final store = _store;
    final step = await _storeCall<StoreMutationResult>(ctx, writeTimeout, () {
      if (store is AccessApplyProtectedStore) {
        return store.clearOwned(operationId: operationId, expectedRaw: raw!);
      }
      if (store is AccessApplyRawStore) {
        return store
            .clearIfOperation(operationId)
            .then(
              (ok) => StoreMutationResult(
                ok: ok,
                reason: ok ? 'legacy_conditional_clear' : 'clear_false',
                activeRaw: ok ? null : raw,
              ),
            );
      }
      return Future<StoreMutationResult>.value(StoreMutationResult.failure('legacy_clear_unsupported', raw));
    }, onTimeoutUi: () => _markClearBlockedUi(operationId));

    if (step.timedOut || step.failed || step.value == null) return false;
    final res = step.value!;
    if (!res.knownActiveState) ctx.unconfirmedStore = true;
    if (res.ok) {
      _persistedByOperation.remove(operationId);
      _restartedBatches.remove(operationId);
      _restartKnownOutcome.remove(operationId);
      if (_ownedOperationId == operationId || res.activeRaw == null) {
        _ownedRaw = res.activeRaw;
        if (res.activeRaw == null) _ownedOperationId = null;
      }
      return true;
    }
    if (res.knownActiveState) {
      final rec = AccessApplyJournal.read(res.activeRaw);
      if (rec.status == JournalRecordStatus.valid) {
        _ownedRaw = res.activeRaw;
        _ownedOperationId = rec.journal!.operationId;
        if (rec.journal!.operationId != operationId && ref.mounted) {
          state = AccessApplyState(journal: rec.journal, running: false, recoverError: 'other_operation_owns_slot');
        }
      }
    }
    return false;
  }

  // ── Timeout UI markers (pure state, never touch store) ──────────────────────

  void _markJournalReadTimeoutUi() {
    if (!ref.mounted) return;
    if (state.hasJournalIssue && state.journalStatus != JournalRecordStatus.timeout) return;
    state = AccessApplyState(
      journal: state.journal,
      running: false,
      journalStatus: JournalRecordStatus.timeout,
      recoverError: 'journal_read_timeout',
    );
  }

  void _markWriteBlockedUi(String operationId) {
    if (!ref.mounted) return;
    if (state.journal != null && state.journal!.operationId != operationId) return;
    state = AccessApplyState(
      journal: state.journal,
      running: false,
      journalStatus: state.journalStatus,
      corrupt: state.corrupt,
      backupProtected: state.backupProtected,
      backupKey: state.backupKey,
      backupSha256: state.backupSha256,
      clearPending: state.clearPending,
      coordinationBlocked: true,
      recoverError: 'journal_write_timeout',
    );
  }

  void _markClearBlockedUi(String operationId) {
    if (!ref.mounted) return;
    if (state.journal != null && state.journal!.operationId != operationId) return;
    state = state.copyWith(
      running: false,
      clearPending: true,
      coordinationBlocked: true,
      recoverError: 'journal_clear_timeout',
    );
  }

  void _markControlTimeoutUi() {
    if (!ref.mounted) return;
    state = state.copyWith(
      running: false,
      coordinationBlocked: _storeIoInFlight > 0,
      recoverError: _storeIoInFlight > 0 ? 'coordination_blocked' : 'coordination_timeout',
    );
  }

  // ── Startup and corrupt recovery (bodies run on `_owner`) ────────────────────

  Future<void> _recoverStartupBody(_TaskContext ctx) async {
    final record = await _readStoreInOwner(ctx);
    if (!ref.mounted || ctx.aborted) return;
    switch (record.status) {
      case JournalRecordStatus.missing:
        _ownedRaw = null;
        _ownedOperationId = null;
        if (state.journal == null && !state.hasJournalIssue) {
          state = const AccessApplyState();
        }
        return;
      case JournalRecordStatus.corrupt:
        final store = _store;
        BackupOutcome? backup;
        if (store is AccessApplyProtectedStore && record.raw != null) {
          final raw = record.raw!;
          final step = await _storeCall<BackupOutcome>(
            ctx,
            writeTimeout,
            () => store.backupCorruptRaw(raw, reason: record.error ?? 'journal_corrupt'),
            onTimeoutUi: () => _markWriteBlockedUi(''),
          );
          if (step.value != null && !step.failed) backup = step.value;
        } else {
          backup = const BackupOutcome(ok: false, reason: 'legacy_backup_unverified');
        }
        if (!ref.mounted || ctx.aborted) return;
        final b = backup ?? const BackupOutcome(ok: false, reason: 'backup_failed');
        state = AccessApplyState(
          corrupt: true,
          journalStatus: JournalRecordStatus.corrupt,
          backupProtected: b.ok,
          backupKey: b.backupKey,
          backupSha256: b.sha256,
          recoverError: b.ok ? (record.error ?? 'journal_corrupt') : b.reason,
        );
        return;
      case JournalRecordStatus.readFailure:
      case JournalRecordStatus.timeout:
        if (!state.hasJournalIssue || state.journalStatus == record.status) {
          state = AccessApplyState(journalStatus: record.status, recoverError: record.error ?? 'journal_read_failed');
        }
        return;
      case JournalRecordStatus.valid:
        final journal = record.journal!;
        if (state.journal != null && state.journal!.operationId != journal.operationId) return;
        _ownedRaw = record.raw;
        _ownedOperationId = journal.operationId;
        if (!journal.unfinished) {
          state = AccessApplyState(journal: journal, clearPending: true, recoverError: 'journal_clear_pending');
          final cleared = await _clearOwnedInOwner(ctx, journal.operationId, expectedRaw: record.raw);
          if (!ref.mounted) return;
          state = cleared
              ? const AccessApplyState()
              : AccessApplyState(
                  journal: journal,
                  clearPending: true,
                  coordinationBlocked: ctx.hadStoreTimeout,
                  recoverError: ctx.hadStoreTimeout ? 'journal_clear_timeout' : 'journal_clear_failed',
                );
          return;
        }
        state = AccessApplyState(journal: journal);
        _scheduleRunInOwner(journal, auto: true);
        return;
    }
  }

  Future<void> _recoverCorruptBody(_TaskContext ctx) async {
    if (ctx.aborted || !ref.mounted) return;
    final store = _store;
    final record = await _readStoreInOwner(ctx);
    if (!ref.mounted || ctx.aborted) return;
    switch (record.status) {
      case JournalRecordStatus.readFailure:
      case JournalRecordStatus.timeout:
        state = AccessApplyState(journalStatus: record.status, recoverError: record.error ?? 'journal_read_failed');
        return;
      case JournalRecordStatus.missing:
        state = state.journal == null
            ? const AccessApplyState()
            : state.copyWith(running: false, clearPending: false, recoverError: 'active_missing_externally');
        return;
      case JournalRecordStatus.valid:
        final journal = record.journal!;
        _ownedRaw = record.raw;
        _ownedOperationId = journal.operationId;
        if (!journal.unfinished) {
          state = AccessApplyState(journal: journal, clearPending: true, recoverError: 'journal_clear_pending');
          final cleared = await _clearOwnedInOwner(ctx, journal.operationId, expectedRaw: record.raw);
          if (!ref.mounted) return;
          state = cleared
              ? const AccessApplyState()
              : AccessApplyState(
                  journal: journal,
                  clearPending: true,
                  coordinationBlocked: ctx.hadStoreTimeout,
                  recoverError: ctx.hadStoreTimeout ? 'journal_clear_timeout' : 'journal_clear_failed',
                );
          return;
        }
        state = AccessApplyState(journal: journal);
        _scheduleRunInOwner(journal, auto: false);
        return;
      case JournalRecordStatus.corrupt:
        if (store is! AccessApplyProtectedStore || record.raw == null) {
          state = const AccessApplyState(corrupt: true, recoverError: 'legacy_store_unverified');
          return;
        }
        final raw = record.raw!;
        final backupStep = await _storeCall<BackupOutcome>(
          ctx,
          writeTimeout,
          () => store.backupCorruptRaw(raw, reason: record.error ?? 'journal_corrupt'),
          onTimeoutUi: () => _markWriteBlockedUi(''),
        );
        if (!ref.mounted || ctx.aborted) return;
        final backup = backupStep.value;
        if (backupStep.timedOut ||
            backupStep.failed ||
            backup == null ||
            !backup.ok ||
            backup.backupKey == null ||
            backup.sha256 == null) {
          state = AccessApplyState(
            corrupt: true,
            journalStatus: JournalRecordStatus.corrupt,
            backupProtected: false,
            recoverError: backup?.reason ?? 'backup_failed',
          );
          return;
        }
        final clearStep = await _storeCall<StoreMutationResult>(
          ctx,
          writeTimeout,
          () => store.clearProtectedCorrupt(
            expectedRaw: raw,
            backupKey: backup.backupKey!,
            expectedSha256: backup.sha256!,
          ),
          onTimeoutUi: _markCorruptClearTimeoutUi,
        );
        if (!ref.mounted || ctx.aborted) return;
        final cleared = clearStep.value;
        if (!clearStep.timedOut && !clearStep.failed && cleared != null && cleared.ok) {
          state = const AccessApplyState();
          return;
        }
        state = AccessApplyState(
          corrupt: true,
          journalStatus: JournalRecordStatus.corrupt,
          backupProtected: true,
          backupKey: backup.backupKey,
          backupSha256: backup.sha256,
          clearPending: true,
          recoverError: cleared?.reason ?? 'journal_clear_failed',
        );
        return;
    }
  }

  void _markCorruptClearTimeoutUi() {
    if (!ref.mounted) return;
    state = state.copyWith(
      corrupt: true,
      journalStatus: JournalRecordStatus.corrupt,
      running: false,
      clearPending: true,
      coordinationBlocked: true,
      recoverError: 'journal_clear_timeout',
    );
  }

  // ── Public entry points (all enqueue onto the single `_owner` queue) ─────────

  AccessApplyAcceptance begin({
    required Set<AccessFeature> features,
    required Set<AccessItem> skipped,
    AccessReadings? readings,
  }) {
    final placeholder = _newJournal(features, skipped);
    // Fast fail for already-known unresolved corruption/coordination block.
    if (state.hasJournalIssue || state.coordinationBlocked) {
      return AccessApplyAcceptance(placeholder, Future<bool>.value(false));
    }
    final existing = state.journal;
    if (existing != null && existing.unfinished) {
      // Already known unfinished batch: return it and coordinate/resume the SAME
      // batch on `_owner`, never create a new operationId.
      final durable = _submitOnOwner<bool>(
        callerLimit: writeTimeout,
        timeoutValue: () => false,
        onCallerTimeout: _markControlTimeoutUi,
        body: (ctx, completeEarly) async {
          if (ctx.aborted || !ref.mounted) return false;
          final current = state.journal;
          if (current == null || state.hasJournalIssue) return false;
          final ok = await _persistInOwner(ctx, current, createIfMissing: false);
          if (!ref.mounted || ctx.aborted) return false;
          if (ok) {
            state = state.copyWith(running: true, coordinationBlocked: false, recoverError: null);
            _scheduleRunInOwner(current, auto: false);
          }
          return ok;
        },
      );
      return AccessApplyAcceptance(existing, durable);
    }

    final durable = _submitOnOwner<bool>(
      callerLimit: writeTimeout,
      timeoutValue: () => false,
      onCallerTimeout: () => _markWriteBlockedUi(placeholder.operationId),
      body: (ctx, completeEarly) async {
        if (ctx.aborted || !ref.mounted || state.hasJournalIssue || state.coordinationBlocked) return false;
        final current = state.journal;
        if (state.clearPending && current != null && !current.unfinished) {
          return false; // previous completed journal clear must confirm first
        }
        if (current != null && current.unfinished && current.operationId != placeholder.operationId) {
          // An older/recovered unfinished batch owns state: refuse new placeholder
          // and coordinate that existing batch (same operationId dedup).
          final ok = await _persistInOwner(ctx, current, createIfMissing: false);
          if (ok && ref.mounted && !ctx.aborted) {
            _scheduleRunInOwner(current, auto: false);
          }
          return false;
        }
        if (current != null && current.operationId == placeholder.operationId && current.unfinished) {
          return false;
        }

        _providedReadings = readings;
        // Optimistically show this candidate in memory while persisting; store CAS
        // createIfMissing prevents overwriting any active record and adopts truth
        // on conflict. durable=true is completed ONLY after verified persistence.
        state = AccessApplyState(journal: placeholder, running: true);
        final ok = await _persistInOwner(ctx, placeholder, createIfMissing: true);
        if (!ref.mounted || ctx.aborted) return false;
        if (!ok) {
          state = state.copyWith(running: false, coordinationBlocked: ctx.hadStoreTimeout);
          return false;
        }
        state = AccessApplyState(journal: placeholder, running: true);
        completeEarly(true); // durable resolves at persistence, navigation/run continues after
        _scheduleRunInOwner(placeholder, auto: false);
        return true;
      },
    );
    return AccessApplyAcceptance(placeholder, durable);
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

  _RunHandle _scheduleRunInOwner(AccessApplyJournal journal, {required bool auto}) {
    // Called ONLY on `_owner`. Same operationId joins its existing scheduled or
    // running handle (and upgrades auto to manual when explicitly retried).
    final existing = _scheduledRuns[journal.operationId];
    if (existing != null) {
      if (!auto) existing.auto = false;
      return existing;
    }
    final handle = _RunHandle(journal.operationId, ++_runSeq, auto);
    _scheduledRuns[handle.operationId] = handle;
    final task = _owner.enqueue(() async {
      final ctx = _TaskContext();
      try {
        if (!handle.cancelled &&
            ref.mounted &&
            !ctx.aborted &&
            state.journal?.operationId == handle.operationId &&
            !state.hasJournalIssue &&
            !state.clearPending) {
          handle.started = true;
          state = state.copyWith(running: true, coordinationBlocked: false);
          await _runJournalInOwner(ctx, handle, auto: handle.auto);
        }
      } catch (e) {
        if (ref.mounted && state.journal?.operationId == handle.operationId) {
          state = state.copyWith(running: false, recoverError: 'journal_run_exception');
        }
      } finally {
        // Publish logical run completion BEFORE draining any timed-out underlying
        // store futures; _owner stays held for drain until actual settle.
        handle.cancelled = true;
        if (!handle.done.isCompleted) handle.done.complete();
        if (identical(_scheduledRuns[handle.operationId], handle)) {
          _scheduledRuns.remove(handle.operationId);
        }
        await _drainStoresAndReconcile(ctx);
        _syncConfirmLease();
        if (ref.mounted && state.journal?.operationId == handle.operationId && state.running) {
          state = state.copyWith(running: false, coordinationBlocked: _storeIoInFlight > 0);
        }
      }
    });
    task.ignore();
    return handle;
  }

  /// Waits behind previously queued `_owner` tasks (including their runs and
  /// post-timeout drains). Since `_runJournal` runs as an `_owner` task, reaching
  /// this lookup on `_owner` proves earlier scheduled runs for the batch finished.
  Future<void> whenIdle(String operationId) async {
    await _owner.enqueue<void>(() async {});
  }

  Future<void> retryNow() async {
    final plan = await _submitOnOwner<_RunPlan>(
      callerLimit: writeTimeout * 2,
      timeoutValue: () => const _RunPlan(null, false),
      onCallerTimeout: _markControlTimeoutUi,
      body: (ctx, completeEarly) async {
        if (!ref.mounted || ctx.aborted) return const _RunPlan(null, false);
        if (state.hasJournalIssue) {
          await _recoverCorruptBody(ctx);
          return _RunPlan(null, !state.hasJournalIssue || !ctx.aborted);
        }
        final journal = state.journal;
        if (journal == null || (!journal.unfinished && !state.clearPending)) {
          return const _RunPlan(null, true);
        }
        if (!journal.unfinished && state.clearPending) {
          final cleared = await _clearOwnedInOwner(ctx, journal.operationId);
          if (!ref.mounted || ctx.aborted) return const _RunPlan(null, false);
          state = cleared
              ? const AccessApplyState()
              : AccessApplyState(journal: journal, clearPending: true, recoverError: 'journal_clear_failed');
          return _RunPlan(null, cleared);
        }
        final durable = await _persistInOwner(ctx, journal, createIfMissing: false);
        if (!ref.mounted || ctx.aborted || !durable) {
          if (ref.mounted && state.journal?.operationId == journal.operationId && !state.coordinationBlocked) {
            state = state.copyWith(running: false, recoverError: 'journal_write_failed');
          }
          return _RunPlan(null, false);
        }
        state = state.copyWith(running: true, coordinationBlocked: false, recoverError: null);
        final handle = _scheduleRunInOwner(journal, auto: false);
        return _RunPlan(handle, true);
      },
    );
    final handle = plan.run;
    if (handle != null) {
      await handle.done.future.catchError((Object _) {});
    }
  }

  Future<void> resumePending() async {
    final plan = await _submitOnOwner<_RunPlan>(
      callerLimit: writeTimeout * 2,
      timeoutValue: () => const _RunPlan(null, false),
      onCallerTimeout: _markControlTimeoutUi,
      body: (ctx, completeEarly) async {
        if (!ref.mounted || ctx.aborted || state.hasJournalIssue || state.clearPending) {
          return const _RunPlan(null, false);
        }
        final journal = state.journal;
        if (journal == null || !journal.unfinished) return const _RunPlan(null, true);
        final handle = _scheduleRunInOwner(journal, auto: true);
        return _RunPlan(handle, true);
      },
    );
    final handle = plan.run;
    if (handle != null) {
      await handle.done.future.catchError((Object _) {});
    }
  }

  Future<void> recoverCorrupt() async {
    await _submitOnOwner<bool>(
      callerLimit: writeTimeout * 3,
      timeoutValue: () => false,
      onCallerTimeout: _markControlTimeoutUi,
      body: (ctx, completeEarly) async {
        await _recoverCorruptBody(ctx);
        return true;
      },
    );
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

  // ── Journal execution (runs inside one `_owner` task per scheduled handle) ──

  ({Future<bool> future, void Function() close}) _startPhoneRestartObserver() {
    final container = ref.container;
    final done = Completer<bool>();
    var sawStopped = false;
    final sub = container.listen<RuntimePhase>(localRuntimeProvider.select((s) => s.status.phase), (_, next) {
      if (done.isCompleted) return;
      if (next != RuntimePhase.running && next != RuntimePhase.starting && next != RuntimePhase.stopping) {
        sawStopped = true;
      } else if (sawStopped && (next == RuntimePhase.running || next == RuntimePhase.starting)) {
        Future<void>.microtask(() {
          if (!done.isCompleted) done.complete(true);
        });
      }
    });
    return (future: done.future, close: sub.close);
  }

  Future<void> _runJournalInOwner(_TaskContext ctx, _RunHandle handle, {required bool auto}) async {
    if (!ref.mounted) return;
    final provided = _providedReadings;
    _providedReadings = null;
    final initialJournal = state.journal?.operationId == handle.operationId ? state.journal : null;
    if (initialJournal == null) return;
    var journal = initialJournal;

    bool alive() =>
        ref.mounted &&
        !ctx.aborted &&
        !handle.cancelled &&
        identical(_scheduledRuns[handle.operationId], handle) &&
        state.journal?.operationId == handle.operationId &&
        !state.hasJournalIssue;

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
      final ok = await _persistInOwner(ctx, journal, createIfMissing: false);
      if (!alive()) return;
      if (!ok) {
        _setJournal(journal, running: false);
        return;
      }
    }

    ({Future<bool> future, void Function() close})? phoneObserver;
    try {
      var restartEngine = false;
      var phoneRestarted = false;
      final startedAt = _now;
      for (final kind in AccessApplyOpKind.values) {
        if (!alive()) return;
        var op = journal.ops[kind];
        if (op == null || op.reconciled) continue;

        final shouldReconcile =
            op.state == AccessApplyOpState.outcomeUnknown ||
            (!auto && (op.state == AccessApplyOpState.failed || op.state == AccessApplyOpState.needsUserAction));
        if (shouldReconcile) {
          final reconciled = await _reconcile(op, provided);
          if (!alive()) return;
          if (reconciled == null) {
            journal = journal.withOp(op.copyWith(state: AccessApplyOpState.outcomeUnknown, updatedAt: op.updatedAt));
            _setJournal(journal, running: true);
            final ok = await _persistInOwner(ctx, journal, createIfMissing: false);
            if (!alive()) return;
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
            final ok = await _persistInOwner(ctx, journal, createIfMissing: false);
            if (!alive()) return;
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
        }

        if (auto && !_mayRunAuto(op, startedAt)) continue;

        final deps = dependencyGraph[kind] ?? const <AccessApplyOpKind>{};
        final blocked = deps.any((dep) {
          final d = journal.ops[dep];
          return d != null && d.state != AccessApplyOpState.applied && d.state != AccessApplyOpState.unsupported;
        });
        if (blocked) continue;

        final previousAttempts = op.attempts;
        final running = op.copyWith(state: AccessApplyOpState.running, attempts: op.attempts + 1, updatedAt: _now);
        journal = journal.withOp(running);
        _setJournal(journal, running: true);
        final intentOk = await _persistInOwner(ctx, journal, createIfMissing: false);
        if (!alive()) return;
        if (!intentOk) {
          journal = journal.withOp(
            running.copyWith(state: AccessApplyOpState.failed, error: 'journal_intent_write_failed', updatedAt: _now),
          );
          _setJournal(journal, running: false);
          return;
        }

        if (kind == AccessApplyOpKind.phoneEnable && phoneObserver == null) {
          final rt = ref.read(localRuntimeProvider).status;
          final ph = ref.read(phoneProvider);
          if ((rt.phase == RuntimePhase.running || rt.phase == RuntimePhase.starting) &&
              !rt.inSafeMode &&
              !(ph.status.ready && ph.status.enabled)) {
            phoneObserver = _startPhoneRestartObserver();
          }
        }

        final outcome = await _applyOne(op, provided, previousAttempts);
        if (!alive()) return;
        final updated = running.copyWith(state: outcome.state, error: outcome.error, updatedAt: _now);
        journal = journal.withOp(updated);
        _setJournal(journal, running: true);
        final resultOk = await _persistInOwner(ctx, journal, createIfMissing: false);
        if (!alive()) return;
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
      if (!alive()) return;

      // A-07: NEVER clear Journal or report complete before restart is confirmed.
      final afterRestart = await _handleBatchRestartInOwner(
        ctx,
        journal,
        restartEngine: restartEngine,
        phoneRestarted: phoneRestarted,
        phoneObserver: phoneObserver,
        auto: auto,
      );
      if (afterRestart == null || !ref.mounted || handle.cancelled) return;
      journal = afterRestart;

      if (!journal.unfinished) {
        final cleared = await _clearOwnedInOwner(ctx, journal.operationId);
        if (!ref.mounted) return;
        if (!cleared) {
          if (state.journal?.operationId == journal.operationId) {
            state = AccessApplyState(
              journal: journal,
              running: false,
              clearPending: true,
              coordinationBlocked: ctx.hadStoreTimeout,
              recoverError: ctx.hadStoreTimeout ? 'journal_clear_timeout' : 'journal_clear_failed',
            );
          }
          return;
        }
        if (state.journal?.operationId == journal.operationId) {
          state = const AccessApplyState();
        }
      } else {
        if (state.journal?.operationId == journal.operationId) {
          final keepError = journal.engineRestart == 'failed'
              ? (state.recoverError ?? 'engine_restart_failed')
              : (journal.engineRestart == 'pending' ? (state.recoverError ?? 'engine_restart_pending') : null);
          state = AccessApplyState(journal: journal, running: false, recoverError: keepError);
        }
      }
    } finally {
      phoneObserver?.close();
    }
  }

  Future<AccessApplyJournal?> _handleBatchRestartInOwner(
    _TaskContext ctx,
    AccessApplyJournal journal, {
    required bool restartEngine,
    required bool phoneRestarted,
    required ({Future<bool> future, void Function() close})? phoneObserver,
    required bool auto,
  }) async {
    if (journal.engineRestart == 'succeeded') return journal;

    // Path 1: PhoneController's own setEnabled already initiated a restart. Do NOT
    // fire a second restart; verify its stop->start cycle with phase observation.
    if (phoneRestarted) {
      final pendingJ = journal.copyWith(engineRestart: 'pending');
      _setJournal(pendingJ, running: true);
      final okPending = await _persistInOwner(ctx, pendingJ, createIfMissing: false);
      if (!ref.mounted || ctx.aborted || !okPending) {
        if (ref.mounted) _setJournal(pendingJ, running: false);
        return null;
      }
      var confirmed = false;
      if (phoneObserver != null) {
        confirmed = await _timeouts.run(() => phoneObserver.future, restartTimeout, () => false);
      } else {
        final phase = ref.read(localRuntimeProvider).status.phase;
        confirmed = phase == RuntimePhase.running || phase == RuntimePhase.starting;
      }
      if (!ref.mounted || ctx.aborted) return null;
      if (!confirmed) {
        final failedJ = pendingJ.copyWith(engineRestart: 'failed');
        await _persistInOwner(ctx, failedJ, createIfMissing: false);
        if (!ref.mounted) return null;
        state = AccessApplyState(journal: failedJ, running: false, recoverError: 'engine_restart_timeout');
        return null;
      }
      final okJ = pendingJ.copyWith(engineRestart: 'succeeded');
      final okPersist = await _persistInOwner(ctx, okJ, createIfMissing: false);
      if (!ref.mounted || ctx.aborted || !okPersist) {
        if (ref.mounted) _setJournal(okJ, running: false);
        return null;
      }
      _restartedBatches.add(okJ.operationId);
      return okJ;
    }

    final pendingOrFailed = journal.engineRestart == 'pending' || journal.engineRestart == 'failed';
    if (!restartEngine && !pendingOrFailed) return journal;
    final runtime = ref.read(localRuntimeProvider).status;

    // Safe mode rescue profile is never restarted by background settings batch;
    // persisted settings apply on the next normal start.
    if (runtime.inSafeMode) {
      if (journal.engineRestart != null) {
        journal = journal.copyWith(engineRestart: null);
        final okClearMarker = await _persistInOwner(ctx, journal, createIfMissing: false);
        if (!ref.mounted || ctx.aborted || !okClearMarker) return null;
      }
      return journal;
    }

    if (!pendingOrFailed &&
        runtime.phase != RuntimePhase.running &&
        runtime.phase != RuntimePhase.starting &&
        runtime.phase != RuntimePhase.stopping) {
      return journal;
    }

    final opId = journal.operationId;
    // If an earlier restart is still starting/stopping (or underlying Future is
    // still unsettled), never issue a second kill while its outcome is in flight.
    if (pendingOrFailed &&
        (runtime.phase == RuntimePhase.starting || runtime.phase == RuntimePhase.stopping) &&
        !restartEngine) {
      final pendingJ = journal.copyWith(engineRestart: 'pending');
      state = AccessApplyState(journal: pendingJ, running: false, recoverError: 'engine_restart_in_progress');
      return null;
    }

    bool? known; // Never reuse an already consumed settled outcome for a new attempt.
    var timedOut = false;

    // Cross-process recovery: persisted pending from an earlier process with engine
    // now running and no tracked call in this process -> phase readback confirms.
    if (_restartInFlight[opId] == null &&
        journal.engineRestart == 'pending' &&
        runtime.phase == RuntimePhase.running &&
        !restartEngine) {
      known = true;
    }

    if (known == null) {
      final existing = _restartInFlight[opId];
      Future<bool> call;
      if (existing != null) {
        call = existing;
      } else {
        // Persist pending intent before invoking restart; never restart without a
        // durable pending marker.
        final pendingJ = journal.copyWith(engineRestart: 'pending');
        _setJournal(pendingJ, running: true);
        final okIntent = await _persistInOwner(ctx, pendingJ, createIfMissing: false);
        if (!ref.mounted || ctx.aborted || !okIntent) return null;
        journal = pendingJ;

        final restartFn = ref.read(engineRestartProvider);
        late final Future<bool> tracked;
        final rawCall = Future<bool>.sync(() => restartFn(ref.container))
            .then<bool>((v) => v, onError: (Object _, StackTrace stack) => false);
        tracked = rawCall.whenComplete(() {
          if (identical(_restartInFlight[opId], tracked)) _restartInFlight.remove(opId);
        });
        _restartInFlight[opId] = tracked;
        tracked.then((value) {
          _restartKnownOutcome[opId] = value;
          // Late settle after caller timeout: reconcile via `_owner` queue.
          if (ref.mounted) unawaited(_applyLateRestartSettle(opId, value));
        });
        call = tracked;
      }
      final (value, didTimeout, _) = await _attempt<bool>(() => call, restartTimeout);
      known = value;
      timedOut = didTimeout;
    }

    if (!ref.mounted || ctx.aborted) return null;
    if (timedOut || (known == null && _restartInFlight[opId] != null)) {
      final pendingJ = journal.copyWith(engineRestart: 'pending');
      state = AccessApplyState(journal: pendingJ, running: false, recoverError: 'engine_restart_timeout');
      return null;
    }

    if (known != true) {
      _restartKnownOutcome.remove(opId); // allow an explicit user retry after a settled failure
      final failedJ = journal.copyWith(engineRestart: 'failed');
      final okPersist = await _persistInOwner(ctx, failedJ, createIfMissing: false);
      if (!ref.mounted) return null;
      state = AccessApplyState(
        journal: okPersist ? failedJ : journal.copyWith(engineRestart: 'pending'),
        running: false,
        recoverError: okPersist ? 'engine_restart_failed' : 'journal_restart_state_write_failed',
      );
      return null;
    }

    final succeededJ = journal.copyWith(engineRestart: 'succeeded');
    final okPersist = await _persistInOwner(ctx, succeededJ, createIfMissing: false);
    if (!ref.mounted || ctx.aborted || !okPersist) {
      if (ref.mounted) {
        state = AccessApplyState(
          journal: succeededJ,
          running: false,
          recoverError: 'journal_restart_state_write_failed',
        );
      }
      return null;
    }
    _restartedBatches.add(opId);
    _restartKnownOutcome.remove(opId);
    return succeededJ;
  }

  Future<void> _applyLateRestartSettle(String operationId, bool succeeded) async {
    await _submitOnOwner<bool>(
      callerLimit: writeTimeout * 2,
      timeoutValue: () => false,
      onCallerTimeout: _markControlTimeoutUi,
      body: (ctx, completeEarly) async {
        if (!ref.mounted || ctx.aborted) return false;
        final record = await _readStoreInOwner(ctx);
        if (!ref.mounted || ctx.aborted) return false;
        // Never touch a newer operation or non-valid active record.
        if (record.status != JournalRecordStatus.valid ||
            record.journal == null ||
            record.journal!.operationId != operationId) {
          _restartKnownOutcome.remove(operationId);
          return false;
        }
        _ownedRaw = record.raw;
        _ownedOperationId = operationId;
        var j = record.journal!;
        if (j.engineRestart == (succeeded ? 'succeeded' : 'failed')) return false; // already recorded

        if (!succeeded) {
          j = j.copyWith(engineRestart: 'failed');
          await _persistInOwner(ctx, j, createIfMissing: false);
          if (ref.mounted && state.journal?.operationId == operationId) {
            state = AccessApplyState(journal: j, running: false, recoverError: 'engine_restart_failed');
          }
          return false;
        }

        if (j.engineRestart != 'succeeded') {
          j = j.copyWith(engineRestart: 'succeeded');
          final okPersist = await _persistInOwner(ctx, j, createIfMissing: false);
          if (!ref.mounted || ctx.aborted || !okPersist) return false;
        }
        _restartedBatches.add(operationId);
        if (state.journal?.operationId == operationId || state.journal == null) {
          state = AccessApplyState(journal: j, running: false, clearPending: !j.unfinished);
        }
        if (!j.unfinished) {
          final cleared = await _clearOwnedInOwner(ctx, operationId);
          if (ref.mounted && cleared && state.journal?.operationId == operationId) {
            state = const AccessApplyState();
          }
        }
        return true;
      },
    );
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
        if (_petOverlayInFlight != null) return null; // still in-flight: never replay
        final readings = await _readings(provided);
        if (readings?.overlayUnknown == true ||
            overlay.permission == PetOverlayPermission.unknown && readings?.overlay == null) {
          // UNKNOWN is neither granted nor explicitly denied: keep retryable unknown.
          return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_permission_unknown');
        }
        if (readings != null && readings.overlay == null && readings.overlayUnknown != true) {
          return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_permission_unavailable');
        }
        if (readings?.overlay == false) {
          return const _Outcome(AccessApplyOpState.needsUserAction, error: 'overlay_permission_off');
        }
        if (overlay.working) return const _Outcome(AccessApplyOpState.applied);
        if (readings?.overlay == true) return const _Outcome(AccessApplyOpState.pending);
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
    call =
        Future<PendingConfirmApplyResult>.sync(() => phone.applyPendingConfirmModeDetailed(fromBatchCoordinator: true))
            .whenComplete(() {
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
    final readings = await _readings(provided);
    final unknown = readings?.overlayUnknown ?? false;
    final permitted = readings?.overlay;

    if (unknown) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_permission_unknown');
    }
    if (permitted == null) {
      // Native null / unavailable / throw / timeout: never assume granted even if
      // a switch flag says enabled.
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_permission_unavailable');
    }
    if (permitted == false) {
      return const _Outcome(AccessApplyOpState.needsUserAction, error: 'overlay_permission_off');
    }
    if (overlay.working) return const _Outcome(AccessApplyOpState.applied);
    if (_petOverlayInFlight != null) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_enable_in_flight');
    }

    late final Future<void> call;
    call = ref.read(petOverlayProvider.notifier).turnOn().whenComplete(() {
      if (identical(_petOverlayInFlight, call)) _petOverlayInFlight = null;
    });
    _petOverlayInFlight = call;
    final (_, timedOut, failed) = await _attempt<void>(() => call, writeTimeout * 2);
    if (!ref.mounted) return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_disposed');
    final now = ref.read(petOverlayProvider);
    final afterReadings = await _readings(null);
    if (!ref.mounted) return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_disposed');
    if (afterReadings?.overlayUnknown == true || now.permission == PetOverlayPermission.unknown) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_permission_unknown');
    }
    if (now.working && afterReadings?.overlay != false) {
      return const _Outcome(AccessApplyOpState.applied);
    }
    if (timedOut || _petOverlayInFlight != null || failed) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_enable_timeout');
    }
    return const _Outcome(AccessApplyOpState.failed, error: 'overlay_enable_failed');
  }
}
