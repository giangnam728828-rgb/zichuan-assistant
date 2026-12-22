// Runs first-run's selected features in the background after 「继续」 has left
// the summary page. Every operation is independent, bounded and recorded in
// [AccessApplyJournal]; a timeout means the native call may still have landed,
// so it is marked `outcomeUnknown` and reconciled from real state before retry.

import 'dart:async';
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

class AccessApplyState {
  const AccessApplyState({this.journal, this.running = false});

  final AccessApplyJournal? journal;
  final bool running;

  bool get hasPending => journal?.unfinished ?? false;
  bool get hasProblems => journal?.hasProblems ?? false;

  /// Operations still needing the person: a permission to grant or a retry.
  List<AccessApplyOp> get pendingOps => [
    if (journal case final j?)
      for (final op in j.ops.values)
        if (op.state != AccessApplyOpState.applied && op.state != AccessApplyOpState.unsupported) op,
  ];

  AccessApplyState copyWith({AccessApplyJournal? journal, bool? running}) =>
      AccessApplyState(journal: journal ?? this.journal, running: running ?? this.running);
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

  Future<void>? _run;
  String? _runningId;
  Future<bool>? _durable;
  String? _durableId;
  AccessReadings? _providedReadings;
  final _timeouts = BoundedTimeouts();

  @override
  AccessApplyState build() {
    ref.onDispose(_timeouts.cancelAll);
    unawaited(_recover());
    return const AccessApplyState();
  }

  int get _now => DateTime.now().millisecondsSinceEpoch;

  Future<void> _recover() async {
    final journal = await _readStore();
    if (!ref.mounted || state.journal != null) return;
    if (journal == null) return;
    if (!journal.unfinished) {
      // Nothing left to do: remove a completed leftover.
      unawaited(_clearStore());
      return;
    }
    state = AccessApplyState(journal: journal);
    _launch(journal, auto: true);
  }

  Future<AccessApplyJournal?> _readStore() async {
    try {
      return await _timeouts.run(() => _store.read(), writeTimeout, () => null);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _writeStore(AccessApplyJournal journal) async {
    try {
      return await _timeouts.run(() => _store.write(journal), writeTimeout, () => false);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _clearStore() async {
    try {
      return await _timeouts.run(() => _store.clear(), writeTimeout, () => false);
    } catch (_) {
      return false;
    }
  }

  /// Accepts the batch synchronously. Navigation never awaits anything here.
  AccessApplyAcceptance begin({
    required Set<AccessFeature> features,
    required Set<AccessItem> skipped,
    AccessReadings? readings,
  }) {
    final existing = state.journal;
    if (existing != null && existing.unfinished) {
      final durable = _durableId == existing.operationId && _durable != null ? _durable! : _writeOnce(existing);
      return AccessApplyAcceptance(existing, durable);
    }
    final now = _now;
    final kinds = <AccessApplyOpKind>{
      if (features.contains(AccessFeature.files)) AccessApplyOpKind.files,
      if (features.contains(AccessFeature.phone)) ...{
        AccessApplyOpKind.phoneEnable,
        AccessApplyOpKind.phoneConfirmMode,
      },
      if (features.contains(AccessFeature.systemActions)) AccessApplyOpKind.systemActions,
      if (features.contains(AccessFeature.pet)) ...{AccessApplyOpKind.petDefault, AccessApplyOpKind.petOverlay},
    };
    final ops = <AccessApplyOpKind, AccessApplyOp>{
      for (final kind in AccessApplyOpKind.values)
        if (kinds.contains(kind)) kind: AccessApplyOp(kind: kind, updatedAt: now),
    };
    final journal = AccessApplyJournal(
      operationId: '$now-${features.length}-${skipped.length}-${identityHashCode(this)}',
      createdAt: now,
      updatedAt: now,
      features: [for (final f in features) f.name],
      skipped: [for (final i in skipped) i.name],
      ops: ops,
    );
    _providedReadings = readings;
    state = AccessApplyState(journal: journal, running: true);
    final durable = _writeOnce(journal);
    _launch(journal, auto: false, durable: durable);
    return AccessApplyAcceptance(journal, durable);
  }

  Future<bool> _writeOnce(AccessApplyJournal journal) {
    if (_durableId == journal.operationId && _durable != null) return _durable!;
    final future = _writeStore(journal);
    _durableId = journal.operationId;
    _durable = future;
    return future;
  }

  void _launch(AccessApplyJournal journal, {required bool auto, Future<bool>? durable}) {
    final existing = _run;
    if (existing != null && _runningId == journal.operationId) {
      if (durable != null) {
        unawaited(durable.then((_) => existing));
      }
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
    final journal = state.journal;
    if (journal == null || !journal.unfinished) return;
    state = state.copyWith(running: true);
    final durable = await _writeOnce(journal);
    if (!durable || !ref.mounted) {
      if (ref.mounted) state = state.copyWith(running: false);
      return;
    }
    _launch(journal, auto: false);
    await whenIdle(journal.operationId);
  }

  /// App resume / startup check: only runs operations whose backoff elapsed.
  Future<void> resumePending() async {
    final journal = state.journal;
    if (journal == null || !journal.unfinished) return;
    _launch(journal, auto: true);
    await whenIdle(journal.operationId);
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

  Future<void> _runJournal(AccessApplyJournal initial, {required bool auto}) async {
    if (!ref.mounted) return;
    // Take the provided readings once for the immediate run only (tests/callers
    // passing the snapshot); recovery reads state fresh.
    final provided = _providedReadings;
    _providedReadings = null;
    var journal = state.journal?.operationId == initial.operationId ? state.journal! : initial;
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
      await _writeStore(journal);
    }
    var restartEngine = false;
    var phoneRestarted = false;
    final startedAt = _now;
    for (final kind in AccessApplyOpKind.values) {
      if (!ref.mounted) return;
      var op = journal.ops[kind];
      if (op == null || op.reconciled) continue;
      if (auto && !_mayRunAuto(op, startedAt)) continue;
      final previousAttempts = op.attempts;
      // Mark running and persist so a kill mid-operation is recognized next launch.
      op = op.copyWith(state: AccessApplyOpState.running, attempts: op.attempts + 1, updatedAt: _now);
      journal = journal.withOp(op);
      _setJournal(journal, running: true);
      await _writeStore(journal);
      // Even if the journal write above timed out, the in-memory journal is
      // authoritative for this process; the original selection is kept.
      final outcome = await _applyOne(op, provided, previousAttempts);
      if (!ref.mounted) return;
      final updated = op.copyWith(state: outcome.state, error: outcome.error, updatedAt: _now);
      journal = journal.withOp(updated);
      _setJournal(journal, running: true);
      await _writeStore(journal);
      if (outcome.restartNeeded) restartEngine = true;
      if (outcome.engineRestartedElsewhere) {
        phoneRestarted = true;
        restartEngine = false;
      }
    }
    if (!ref.mounted) return;
    if (restartEngine && !phoneRestarted) {
      final phase = ref.read(localRuntimeProvider).status.phase;
      if (phase == RuntimePhase.running || phase == RuntimePhase.starting) {
        unawaited(EngineControl.restart(ref.container));
      }
    }
    if (!journal.unfinished) {
      await _clearStore();
      if (ref.mounted && state.journal?.operationId == journal.operationId) {
        state = const AccessApplyState();
      }
    } else {
      _setJournal(journal, running: false);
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
    final (_, timedOut, _) = await _attempt(
      () => ref.read(settingsProvider.notifier).setPhoneStorage(true),
      writeTimeout,
    );
    if (ref.read(settingsProvider).phoneStorage) {
      return const _Outcome(AccessApplyOpState.applied, restartNeeded: true);
    }
    if (timedOut) {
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
    final after = ref.read(phoneProvider).status;
    if (after.ready && after.enabled) {
      return const _Outcome(AccessApplyOpState.applied);
    }
    if (timedOut || !after.ready) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'phone_enable_timeout');
    }
    return const _Outcome(AccessApplyOpState.failed, error: 'phone_enable_failed');
  }

  Future<_Outcome> _applyPhoneConfirmMode() async {
    final (ok, timedOut, _) = await _attempt(
      () => ref.read(phoneProvider.notifier).applyPendingConfirmMode(),
      writeTimeout * 2,
    );
    if (ok == true) return const _Outcome(AccessApplyOpState.applied);
    if (timedOut) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'phone_confirm_timeout');
    }
    return const _Outcome(AccessApplyOpState.failed, error: 'phone_confirm_failed');
  }

  Future<_Outcome> _applySystemActions() async {
    if (ref.read(systemActionsProvider).enabled) return const _Outcome(AccessApplyOpState.applied);
    final (ok, timedOut, _) = await _attempt(
      () => ref.read(systemActionsProvider.notifier).setEnabled(true),
      writeTimeout,
    );
    if (ok == true || ref.read(systemActionsProvider).enabled) {
      return const _Outcome(AccessApplyOpState.applied);
    }
    if (timedOut) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'system_actions_timeout');
    }
    return const _Outcome(AccessApplyOpState.failed, error: 'system_actions_failed');
  }

  Future<_Outcome> _applyPetDefault() async {
    if (ref.read(petPrefsProvider).packExplicit) return const _Outcome(AccessApplyOpState.applied);
    final (ok, timedOut, _) = await _attempt(() async {
      await ref.read(petPrefsProvider.notifier).adoptDefault();
      return true;
    }, writeTimeout);
    if (ok == true || ref.read(petPrefsProvider).packExplicit) {
      return const _Outcome(AccessApplyOpState.applied);
    }
    if (timedOut) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'pet_default_timeout');
    }
    return const _Outcome(AccessApplyOpState.failed, error: 'pet_default_failed');
  }

  Future<_Outcome> _applyPetOverlay(AccessReadings? provided) async {
    final overlay = ref.read(petOverlayProvider);
    if (overlay.working) return const _Outcome(AccessApplyOpState.applied);
    final readings = await _readings(provided);
    final permitted = readings?.overlay;
    if (permitted == false) {
      return const _Outcome(AccessApplyOpState.needsUserAction, error: 'overlay_permission_off');
    }
    if (permitted == null) {
      if (overlay.enabled && overlay.permission.usable) {
        return const _Outcome(AccessApplyOpState.applied);
      }
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_permission_unknown');
    }
    final (_, timedOut, _) = await _attempt(() => ref.read(petOverlayProvider.notifier).turnOn(), writeTimeout * 2);
    final now = ref.read(petOverlayProvider);
    if (now.working) return const _Outcome(AccessApplyOpState.applied);
    if (timedOut) {
      return const _Outcome(AccessApplyOpState.outcomeUnknown, error: 'overlay_enable_timeout');
    }
    return const _Outcome(AccessApplyOpState.failed, error: 'overlay_enable_failed');
  }
}
