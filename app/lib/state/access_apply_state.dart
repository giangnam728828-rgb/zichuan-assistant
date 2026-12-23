// Runs first-run's selected features in the background after 「继续」 has left
// the summary page. Every operation is independent, bounded and recorded in
// [AccessApplyJournal]; a timeout means the native call may still have landed,
// so it is marked `outcomeUnknown` and reconciled from real state before retry.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

class AccessApplyState {
  const AccessApplyState({this.journal, this.running = false, this.corrupt = false, this.recoverError});

  final AccessApplyJournal? journal;
  final bool running;

  /// The stored journal is damaged or unreadable. It is not "done": the raw
  /// record and the original onboarding selection are kept for recovery.
  final bool corrupt;
  final String? recoverError;

  bool get hasPending => corrupt || (journal?.unfinished ?? false);
  bool get hasProblems => journal?.hasProblems ?? false;

  /// Operations still needing the person: a permission to grant or a retry.
  List<AccessApplyOp> get pendingOps => [
    if (journal case final j?)
      for (final op in j.ops.values)
        if (op.state != AccessApplyOpState.applied && op.state != AccessApplyOpState.unsupported) op,
  ];

  AccessApplyState copyWith({AccessApplyJournal? journal, bool? running, bool? corrupt, String? recoverError}) =>
      AccessApplyState(
        journal: journal ?? this.journal,
        running: running ?? this.running,
        corrupt: corrupt ?? this.corrupt,
        recoverError: recoverError ?? this.recoverError,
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
  Future<bool>? _confirmInFlight;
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
        await _backupCorrupt();
        if (!ref.mounted || state.journal != null) return;
        state = AccessApplyState(corrupt: true, recoverError: record.error ?? 'journal_corrupt');
        return;
      case JournalRecordStatus.valid:
        final journal = record.journal!;
        if (state.journal != null) return;
        if (!journal.unfinished) {
          await _clearIfOwned(journal.operationId);
          return;
        }
        state = AccessApplyState(journal: journal);
        _launch(journal, auto: true, durable: Future<bool>.value(true));
    }
  }

  /// Reads the stored record, distinguishing a missing record from a damaged
  /// one. A failed read is treated as damaged (recoverable), never as done.
  Future<JournalRecord> _readRecord() async {
    final store = _store;
    if (store is AccessApplyRawStore) {
      try {
        final raw = await _timeouts.run(store.readRaw, writeTimeout, () => throw TimeoutException('journal_read'));
        return AccessApplyJournal.read(raw);
      } catch (_) {
        return const JournalRecord.corrupt(null, 'journal_read_failed');
      }
    }
    try {
      final journal = await _timeouts.run(store.read, writeTimeout, () => throw TimeoutException('journal_read'));
      return journal == null ? const JournalRecord.missing() : JournalRecord.valid(journal);
    } catch (_) {
      return const JournalRecord.corrupt(null, 'journal_read_failed');
    }
  }

  Future<void> _backupCorrupt() async {
    final store = _store;
    if (store is AccessApplyRawStore) {
      try {
        await store.backupCorrupt();
      } catch (_) {}
    }
  }

  Future<JournalRecord?> _rereadForCorruptRetry() async {
    final store = _store;
    if (store is AccessApplyRawStore) {
      try {
        final raw = await _timeouts.run(store.readRaw, writeTimeout, () => throw TimeoutException('journal_read'));
        return AccessApplyJournal.read(raw);
      } catch (_) {
        return const JournalRecord.corrupt(null, 'journal_read_failed');
      }
    }
    return null;
  }

  /// Explicit recovery after the person presses 重试 on a damaged record: first
  /// re-check the raw record, keep a copy, and only then release the slot so
  /// the preserved original selection can create a fresh batch.
  Future<void> _recoverCorrupt() async {
    final store = _store;
    final record = await _rereadForCorruptRetry();
    if (!ref.mounted) return;
    if (record != null && record.status == JournalRecordStatus.valid && record.journal != null) {
      final journal = record.journal!;
      if (!journal.unfinished) {
        await _clearIfOwned(journal.operationId);
        if (ref.mounted) state = const AccessApplyState();
        return;
      }
      state = AccessApplyState(journal: journal);
      _launch(journal, auto: false, durable: Future<bool>.value(true));
      return;
    }
    if (store is AccessApplyRawStore) {
      final raw = await store.readRaw().catchError((_) => null);
      if (raw != null) await _backupCorrupt();
      final cleared = await store.clearCorrupt().catchError((_) => false);
      if (!ref.mounted) return;
      state = cleared
          ? const AccessApplyState()
          : const AccessApplyState(corrupt: true, recoverError: 'journal_clear_failed');
      return;
    }
    try {
      await store.clear();
      if (ref.mounted) state = const AccessApplyState();
    } catch (_) {
      if (ref.mounted) state = const AccessApplyState(corrupt: true, recoverError: 'journal_clear_failed');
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
    try {
      return await _timeouts.run(() => _store.write(journal), writeTimeout, () => false);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _clearIfOwned(String operationId) async {
    final store = _store;
    if (store is AccessApplyRawStore) {
      try {
        return await _timeouts.run(() => store.clearIfOperation(operationId), writeTimeout, () => false);
      } catch (_) {
        return false;
      }
    }
    try {
      final current = await _timeouts.run(() => store.read(), writeTimeout, () => null);
      if (current != null && current.operationId != operationId) return false;
      return await _timeouts.run(() => store.clear(), writeTimeout, () => false);
    } catch (_) {
      return false;
    }
  }

  // ── Acceptance and coordination ──────────────────────────────────────────────

  /// Accepts the batch synchronously. Navigation never awaits anything here.
  AccessApplyAcceptance begin({
    required Set<AccessFeature> features,
    required Set<AccessItem> skipped,
    AccessReadings? readings,
  }) {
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
    final now = _now;
    final featureNames = [for (final f in features) f.name];
    final kinds = AccessApplyJournal.kindsForFeatures(featureNames);
    final ops = <AccessApplyOpKind, AccessApplyOp>{
      for (final kind in AccessApplyOpKind.values)
        if (kinds.contains(kind)) kind: AccessApplyOp(kind: kind, updatedAt: now),
    };
    final journal = AccessApplyJournal(
      operationId: '$now-${features.length}-${skipped.length}-${identityHashCode(this)}',
      createdAt: now,
      updatedAt: now,
      features: featureNames,
      skipped: [for (final i in skipped) i.name],
      ops: ops,
    );
    final durable = _startNew(journal, readings: readings);
    return AccessApplyAcceptance(journal, durable);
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
  Future<void> retryNow() async {
    final recovery = _recovery;
    if (recovery != null) {
      try {
        await recovery;
      } catch (_) {}
    }
    await _serial(() async {
      if (!ref.mounted) return;
      if (state.corrupt) {
        await _recoverCorrupt();
        return;
      }
      final journal = state.journal;
      if (journal == null || !journal.unfinished) return;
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
        _setJournal(journal, running: false);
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
        if (_confirmInFlight != null) return null;
        final pending = await _pendingConfirmModeName();
        if (pending == null) return const _Outcome(AccessApplyOpState.applied);
        return const _Outcome(AccessApplyOpState.pending);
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

  Future<String?> _pendingConfirmModeName() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(PhoneController.confirmPendingKey);
    } catch (_) {
      return null;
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
    final pending = await _pendingConfirmModeName();
    if (pending == null) return const _Outcome(AccessApplyOpState.applied);
    if (_confirmInFlight != null) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'phone_confirm_in_flight');
    }
    late final Future<bool> call;
    call = ref.read(phoneProvider.notifier).applyPendingConfirmMode().whenComplete(() {
      if (identical(_confirmInFlight, call)) _confirmInFlight = null;
    });
    _confirmInFlight = call;
    final (ok, timedOut, _) = await _attempt<bool>(() => call, writeTimeout * 2);
    if (await _pendingConfirmModeName() == null) return const _Outcome(AccessApplyOpState.applied);
    if (ok == true) return const _Outcome(AccessApplyOpState.applied);
    if (timedOut || _confirmInFlight != null) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'phone_confirm_timeout');
    }
    return const _Outcome(AccessApplyOpState.failed, error: 'phone_confirm_failed');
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
