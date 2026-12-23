import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../phone/phone_channel.dart';
import '../l10n/l10n.dart';
import '../runtime/runtime_bridge.dart';
import '../runtime/runtime_state.dart';
import 'access_apply_journal.dart';
import 'bounded_timeouts.dart';
import 'connection_state.dart';
import 'engine_control.dart';
import 'hosts_state.dart';

export '../phone/phone_channel.dart';

final phoneChannelProvider = Provider<PhoneChannel>((ref) => PhoneChannel());

/// What the phone-control page shows: native status, the app list, the log.
class PhoneState {
  const PhoneState({
    this.status = const PhoneStatus.notReady(),
    this.loaded = false,
    this.policies,
    this.retained = const [],
    this.log = const [],
    this.toggling = false,
    this.disclosureAccepted = false,
  });

  final PhoneStatus status;

  /// False until the first `status` reply (ready or not).
  final bool loaded;

  /// Null until read, or when the native side doesn't answer.
  final PhonePolicies? policies;

  /// Packages the person changed this session: they stay listed after leaving
  /// both lists, so a change can be undone without typing the package again.
  final List<String> retained;

  /// Newest first.
  final List<PhoneLogEntry> log;

  /// The master switch is being flipped.
  final bool toggling;

  /// The 显著披露 was accepted once (persisted).
  final bool disclosureAccepted;

  PhoneState copyWith({
    PhoneStatus? status,
    bool? loaded,
    PhonePolicies? policies,
    List<String>? retained,
    List<PhoneLogEntry>? log,
    bool? toggling,
    bool? disclosureAccepted,
  }) => PhoneState(
    status: status ?? this.status,
    loaded: loaded ?? this.loaded,
    policies: policies ?? this.policies,
    retained: retained ?? this.retained,
    log: log ?? this.log,
    toggling: toggling ?? this.toggling,
    disclosureAccepted: disclosureAccepted ?? this.disclosureAccepted,
  );
}

/// Outcome of flipping the master switch.
class PhoneToggleResult {
  const PhoneToggleResult({required this.ok, this.restarting = false});

  final bool ok;

  /// The local engine is restarting so the plugin mounts or unmounts.
  final bool restarting;
}

enum PendingConfirmStatus { pending, absent, unavailable }

/// Tri-state read of [PhoneController.confirmPendingKey]: never collapses
/// read errors/timeouts or unknown values into [absent].
class PendingConfirmValue {
  const PendingConfirmValue._(this.status, {this.mode, this.reason});

  const PendingConfirmValue.pending(PhoneConfirmMode mode) : this._(PendingConfirmStatus.pending, mode: mode);

  const PendingConfirmValue.absent() : this._(PendingConfirmStatus.absent);

  const PendingConfirmValue.unavailable(String reason) : this._(PendingConfirmStatus.unavailable, reason: reason);

  final PendingConfirmStatus status;
  final PhoneConfirmMode? mode;
  final String? reason;
}

enum PendingConfirmApplyStatus {
  /// Nothing left pending: explicit absent or verified side effect + verified cleanup.
  completed,

  /// Native policy is confirmed at the desired mode, but removing/confirming
  /// removal of the pending key failed or timed out; retry cleanup only.
  sideEffectAppliedCleanupPending,

  /// Pending/policy state unavailable (read error, timeout, unknown enum value).
  unavailable,

  /// Underlying native setPolicies Future is still in flight; never replay it.
  inFlight,

  /// Native write completed/refused and readback proves target mode is not active.
  failed,
}

class PendingConfirmApplyResult {
  const PendingConfirmApplyResult(this.status, {this.mode, this.reason, this.sideEffectApplied = false});

  final PendingConfirmApplyStatus status;
  final PhoneConfirmMode? mode;
  final String? reason;
  final bool sideEffectApplied;

  bool get completed => status == PendingConfirmApplyStatus.completed;
}

class PhoneController extends Notifier<PhoneState> {
  static const disclosureKey = 'phone_disclosure_v1';

  /// First run's 关键步骤先问我 / 全程自动 until the native side has it.
  static const confirmPendingKey = 'phone_confirm_pending';

  StreamSubscription<PhoneStatus>? _sub;
  Future<PendingConfirmApplyResult>? _applyingDetailed;
  Future<bool>? _nativeWriteFuture;

  /// Modes whose native write this controller already attempted; bounds cleanup
  /// retries so an already-applied policy is not rewritten. At most 3 enum values.
  final Set<String> _attemptedNativeWrites = <String>{};
  int? _statusRevision;

  // Bounded waits for first-run's background application. These are explicit
  // per-operation limits, not a blanket timeout on every phone channel call.
  static const _statusTimeout = Duration(milliseconds: 2200);
  static const _writeTimeout = Duration(seconds: 4);
  final _timeouts = BoundedTimeouts();

  PhoneChannel get _channel => ref.read(phoneChannelProvider);

  Future<PhonePolicies?> _getPoliciesBounded() async {
    try {
      return await _timeouts.run(() => _channel.getPolicies(), _statusTimeout, () => null);
    } catch (_) {
      return null;
    }
  }

  @override
  PhoneState build() {
    ref.onDispose(() {
      _timeouts.cancelAll();
      _sub?.cancel();
    });
    unawaited(_loadDisclosure());
    unawaited(refresh());
    return const PhoneState();
  }

  Future<void> _loadDisclosure() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final accepted = prefs.getBool(disclosureKey) ?? false;
      if (ref.mounted && accepted) {
        state = state.copyWith(disclosureAccepted: true);
      }
    } catch (_) {
      // No preferences backend: ask again next time, which is the safe side.
    }
  }

  /// Status, app list and recent log, all at once.
  Future<bool> refresh() async {
    final ready = await refreshStatus();
    if (!ref.mounted || !ready) return false;
    await Future.wait([refreshPolicies(), refreshLog()]);
    return ready;
  }

  /// True only when this read supplies an accepted, ready native snapshot.
  Future<bool> refreshStatus() async {
    final revisionAtRequest = _statusRevision;
    PhoneStatus status;
    try {
      status = await _timeouts.run(
        () => _channel.status(),
        _statusTimeout,
        () => const PhoneStatus.notReady('timeout'),
      );
    } catch (_) {
      status = const PhoneStatus.notReady();
    }
    if (!ref.mounted) return false;
    if (!status.ready) {
      if (_statusRevision != revisionAtRequest) return false;
      if (_statusRevision != null) {
        // A transport failure is not evidence that the last task ended.
        state = state.copyWith(status: state.status.copyWith(ready: false, error: status.error), loaded: true);
      } else {
        _apply(status);
      }
      return false;
    }
    final accepted = _apply(status);
    if (accepted) {
      // Only now: activating the event stream with no native side reports an error.
      _sub ??= _channel.statusChanges.listen(_apply, onError: (_) {});
    }
    return accepted;
  }

  bool _apply(PhoneStatus status) {
    if (!ref.mounted) return false;
    final revision = status.statusRevision;
    if (status.statusRevisionPresent && revision == null) return false;
    final previous = _statusRevision;
    if (previous != null && (revision == null || revision <= previous)) return false;
    if (revision != null) _statusRevision = revision;
    final taskEnded = state.status.task.active && !status.task.active;
    state = state.copyWith(status: status, loaded: true);
    if (taskEnded) unawaited(refreshLog());
    return true;
  }

  Future<void> refreshPolicies() async {
    final policies = await _getPoliciesBounded();
    if (!ref.mounted) return;
    if (policies == null) {
      final current = state.policies;
      if (current != null) {
        state = state.copyWith(policies: current.withLocalOcrEnabled(null));
      }
      return;
    }
    state = state.copyWith(policies: policies);
    // A first-run choice the native side didn't take yet goes in now.
    final pending = await _pendingConfirmMode();
    if (pending.status == PendingConfirmStatus.pending && ref.mounted && !isConfirmPendingOwnedByBatch) {
      unawaited(applyPendingConfirmMode());
    }
  }

  Future<void> refreshLog({int limit = 50}) async {
    final log = await _channel.actionLog(limit: limit);
    if (!ref.mounted) return;
    final sorted = [...log];
    if (sorted.every((e) => e.time != null)) {
      sorted.sort((a, b) => b.time!.compareTo(a.time!));
    }
    state = state.copyWith(log: List.unmodifiable(sorted));
  }

  Future<void> acceptDisclosure() async {
    state = state.copyWith(disclosureAccepted: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(disclosureKey, true);
    } catch (_) {}
  }

  /// Flips 「手机操控」, then restarts a running local engine so the phone plugin
  /// mounts or unmounts (tools are fixed per DSH launch). In safe mode nothing
  /// loads plugins anyway: turning on is refused, turning off needs no restart.
  Future<PhoneToggleResult> setEnabled(bool enabled) async {
    if (state.toggling) return const PhoneToggleResult(ok: false);
    final runtime = ref.read(localRuntimeProvider).status;
    if (enabled && runtime.inSafeMode) {
      return const PhoneToggleResult(ok: false);
    }
    state = state.copyWith(toggling: true);
    try {
      bool ok;
      try {
        ok = await _timeouts.run(
          () => _channel.setEnabled(enabled),
          _writeTimeout,
          () => throw TimeoutException('phone_enable'),
        );
      } on TimeoutException {
        // The native switch may still land. Read the real status before
        // deciding; never replay blindly from here.
        await refreshStatus();
        if (!ref.mounted) return const PhoneToggleResult(ok: false);
        final s = state.status;
        if (s.ready && s.enabled == enabled) return _acceptToggle(enabled);
        return const PhoneToggleResult(ok: false);
      } catch (_) {
        ok = false;
      }
      if (!ok) return const PhoneToggleResult(ok: false);
      if (!ref.mounted) return const PhoneToggleResult(ok: true);
      return _acceptToggle(enabled);
    } finally {
      if (ref.mounted) state = state.copyWith(toggling: false);
    }
  }

  PhoneToggleResult _acceptToggle(bool enabled) {
    state = state.copyWith(status: state.status.copyWith(enabled: enabled));
    var restarting = false;
    final now = ref.read(localRuntimeProvider).status;
    if (!now.inSafeMode && (now.phase == RuntimePhase.running || now.phase == RuntimePhase.starting)) {
      restarting = true;
      unawaited(EngineControl.restart(ref.container));
    }
    unawaited(refreshStatus());
    return PhoneToggleResult(ok: true, restarting: restarting);
  }

  Future<bool> openAccessibilitySettings() => _channel.openAccessibilitySettings();

  Future<PhoneResult> grantSecureSettings() => _thenRefresh(_channel.grantSecureSettings());

  Future<bool> openAppDetails() => _channel.openAppDetails();

  Future<ScreenTestResult> testScreen() => _channel.testScreen();

  Future<bool> stopTask({int? taskId}) async {
    final id = taskId ?? (state.status.taskProtocol == 1 ? state.status.task.id : null);
    if (state.status.taskProtocol == 1 && id == null) return false;
    final ok = await _channel.stopTask(taskId: id);
    unawaited(refreshStatus());
    return ok;
  }

  Future<bool> retryTaskCleanup(int taskId) async {
    final ok = await _channel.retryTaskCleanup(taskId);
    unawaited(refreshStatus());
    return ok;
  }

  Future<bool> acknowledgeTaskInterruption(String batchToken) async {
    final ok = await _channel.acknowledgeTaskInterruption(batchToken);
    await refreshStatus();
    return ok;
  }

  Future<bool> retryTaskInterruptionStorage() async {
    final ok = await _channel.retryTaskInterruptionStorage();
    await refreshStatus();
    return ok;
  }

  Future<bool> resumeTask(int taskId) async {
    final ok = await _channel.resumeTask(taskId);
    unawaited(refreshStatus());
    return ok;
  }

  Future<bool> pauseTask(int taskId, bool paused) async {
    final ok = await _channel.pauseTask(taskId, paused);
    unawaited(refreshStatus());
    return ok;
  }

  Future<PhoneResult> setBackgroundMode(PhoneBackgroundMode mode) => _thenRefresh(_channel.setBackgroundMode(mode));

  Future<PhoneResult> setBackgroundViewport(PhoneBackgroundViewport preset) =>
      _thenRefresh(_channel.setBackgroundViewport(preset));

  Future<PhoneResult> setBackgroundParallelLimit(int limit) async {
    final result = await _channel.setBackgroundParallelLimit(limit);
    if (ref.mounted) await refreshStatus();
    return result;
  }

  Future<bool> setBackgroundPreview(bool enabled) => _thenRefresh(_channel.setBackgroundPreview(enabled));

  /// Refused before any channel call when the native side doesn't offer [mode].
  Future<PhoneResult> setPrivilegedMode(PhonePrivilegedMode mode) =>
      _ifSupported(mode, () => _channel.setPrivilegedMode(mode));

  /// Only an explicit keep choice; rebuilding or refreshing never writes it.
  Future<PhoneResult> setBackgroundKeep(PhonePrivilegedMode mode, bool enabled) =>
      _ifSupported(mode, () => _channel.setBackgroundKeep(mode, enabled));

  /// Only an explicit tap: refresh, build and status events never prepare root.
  Future<PhoneResult> prepareRoot() => _ifSupported(PhonePrivilegedMode.root, _channel.prepareRoot);

  Future<PhoneResult> _ifSupported(PhonePrivilegedMode mode, Future<PhoneResult> Function() action) =>
      state.status.background.supportedModes.contains(mode)
      ? _thenRefresh(action())
      : Future.value(PhoneResult(false, appL10n.phonePrivilegedUpgrade));

  /// The old Shizuku choice asks whichever provider serves the shared API now, Sui included.
  Future<bool> requestPrivilegedPermission(PhonePrivilegedMode mode) {
    final background = state.status.background;
    if (mode != PhonePrivilegedMode.shizuku && mode != PhonePrivilegedMode.sui) return Future.value(false);
    if (!background.supportedModes.contains(mode)) return Future.value(false);
    final provider = mode == PhonePrivilegedMode.sui ? 'sui' : background.shizuku.provider;
    return provider == null ? requestShizukuPermission() : _thenRefresh(_channel.requestPrivilegedPermission(provider));
  }

  Future<bool> requestShizukuPermission() => _thenRefresh(_channel.requestShizukuPermission());

  Future<PhoneResult> adbStartPairing() => _thenRefresh(_channel.adbStartPairing());

  Future<PhoneResult> adbPair(String code, {int? port}) => _thenRefresh(_channel.adbPair(code, port: port));

  Future<PhoneResult> adbConnect({int? port}) => _thenRefresh(_channel.adbConnect(port: port));

  /// Changes one app's rule; false when the native side refused (nothing changes).
  Future<bool> setRule(String package, AppRule rule) async {
    final current = state.policies;
    if (current == null) return false;
    final next = current.withRule(package, rule);
    final ok = await _channel.setPolicies(next);
    if (!ok || !ref.mounted) return false;
    state = state.copyWith(
      policies: _acceptedPolicyWrite(next),
      retained: state.retained.contains(package) ? state.retained : [...state.retained, package],
    );
    return true;
  }

  /// 始终允许: the switch and the app list, written together. False when the
  /// native side refused (nothing changes).
  Future<bool> setAlwaysAllow({required bool enabled, required List<String> packages}) async {
    final current = state.policies;
    if (current == null) return false;
    final next = current.withAlwaysAllow(enabled: enabled, packages: packages);
    final ok = await _channel.setPolicies(next);
    if (!ok || !ref.mounted) return false;
    state = state.copyWith(policies: _acceptedPolicyWrite(next));
    return true;
  }

  /// 每次都询问 / 本任务免确认 / 始终免确认; false when the native side refused
  /// (nothing changes). Written, it also settles a first-run choice still
  /// pending: the latest word wins.
  Future<bool> setConfirmMode(PhoneConfirmMode mode) async {
    final current = state.policies;
    if (current == null) return false;
    final next = current.withConfirmMode(mode);
    bool ok;
    try {
      ok = await _timeouts.run(
        () => _channel.setPolicies(next),
        _writeTimeout,
        () => throw TimeoutException('phone_confirm'),
      );
    } on TimeoutException {
      // The native write may still have landed: read policies back once.
      final readback = await _getPoliciesBounded();
      if (!ref.mounted || readback == null || readback.confirmMode != mode) return false;
      state = state.copyWith(policies: _acceptedPolicyWrite(next));
      await _clearPendingConfirmMode();
      return true;
    } catch (_) {
      return false;
    }
    if (!ok || !ref.mounted) return false;
    state = state.copyWith(policies: _acceptedPolicyWrite(next));
    await _clearPendingConfirmMode();
    return true;
  }

  // The old setter writes these fields. Preserve newer read-only settings,
  // unlocks and OCR state rather than restoring the pre-await object.
  PhonePolicies? _acceptedPolicyWrite(PhonePolicies written) {
    final current = state.policies;
    if (current == null) return null;
    return PhonePolicies(
      denyPackages: written.denyPackages,
      confirmEveryWritePackages: written.confirmEveryWritePackages,
      alwaysAllowEnabled: written.alwaysAllowEnabled,
      alwaysAllowPackages: written.alwaysAllowPackages,
      confirmMode: written.confirmMode,
      labels: current.labels,
      defaultDeny: current.defaultDeny,
      defaultConfirm: current.defaultConfirm,
      unlocks: current.unlocks,
      localOcrEnabled: current.localOcrEnabled,
    );
  }

  Future<bool> setLocalOcrEnabled(bool enabled) async {
    if (state.policies?.localOcrEnabled == null) return false;
    final ok = await _channel.setLocalOcrEnabled(enabled);
    if (!ref.mounted) return ok;
    final readback = await _channel.getPolicies();
    if (!ref.mounted) return ok;
    final current = state.policies;
    if (current != null) {
      state = state.copyWith(policies: current.withLocalOcrEnabled(readback?.localOcrEnabled));
    }
    return ok;
  }

  /// First run's 关键步骤先问我 / 全程自动, through the same `setPolicies` as
  /// 设置 › 手机操控 › 确认方式. Kept (`phone_confirm_pending`) until written:
  /// with the native side not answering yet, or a write that failed, it goes
  /// in on the next read of the policies (the summary's 继续, the app's next
  /// start, opening 设置 › 手机操控). True once written.
  Future<bool> chooseConfirmMode(PhoneConfirmMode mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = await prefs.setString(confirmPendingKey, mode.name);
      if (!stored) return false;
    } catch (_) {
      // No preferences backend: this one attempt is all there is.
      return _applyPending(mode);
    }
    // Let an earlier in-flight apply settle, then read the latest pending choice.
    final earlier = _applyingDetailed;
    if (earlier != null) {
      try {
        await earlier;
      } catch (_) {}
    }
    return applyPendingConfirmMode();
  }

  /// True only when this completes with explicit [PendingConfirmStatus.absent]
  /// or after native policy readback AND pending-key removal both verified.
  Future<bool> applyPendingConfirmMode({bool fromBatchCoordinator = false}) async {
    final result = await applyPendingConfirmModeDetailed(fromBatchCoordinator: fromBatchCoordinator);
    return result.completed;
  }

  /// Detailed tri-state-aware apply with native policy readback and recoverable
  /// pending-cleanup semantics. Concurrent callers share one coordination slot;
  /// native setPolicies has its own underlying-in-flight slot that is NOT
  /// released on a caller timeout (only when the native Future settles).
  Future<PendingConfirmApplyResult> applyPendingConfirmModeDetailed({bool fromBatchCoordinator = false}) {
    final active = _applyingDetailed;
    if (active != null) return active;
    late final Future<PendingConfirmApplyResult> run;
    run = _applyPendingConfirmModeGuarded(fromBatchCoordinator: fromBatchCoordinator).whenComplete(() {
      if (identical(_applyingDetailed, run)) _applyingDetailed = null;
    });
    _applyingDetailed = run;
    return run;
  }

  /// True when AccessApplyController currently owns an unfinished
  /// phoneConfirmMode (or unresolved Journal issue). Container-local lease, so
  /// custom/non-prefs Journal stores and races are all respected.
  bool get isConfirmPendingOwnedByBatch => ref.read(accessBatchCoordinationLeaseProvider).batchOwnsPhoneConfirm;

  bool get hasConfirmNativeWriteInFlight => _nativeWriteFuture != null;
  bool get isApplyingConfirmPending => _applyingDetailed != null;

  Future<PendingConfirmApplyResult> _applyPendingConfirmModeGuarded({required bool fromBatchCoordinator}) async {
    try {
      final pending = await _pendingConfirmMode();
      if (pending.status == PendingConfirmStatus.absent) {
        return const PendingConfirmApplyResult(PendingConfirmApplyStatus.completed, reason: 'explicit_absent');
      }
      if (pending.status == PendingConfirmStatus.unavailable) {
        return PendingConfirmApplyResult(
          PendingConfirmApplyStatus.unavailable,
          reason: pending.reason ?? 'pending_read_unavailable',
        );
      }
      final mode = pending.mode!;
      if (!fromBatchCoordinator && ref.read(accessBatchCoordinationLeaseProvider).batchOwnsPhoneConfirm) {
        return const PendingConfirmApplyResult(
          PendingConfirmApplyStatus.unavailable,
          reason: 'owned_by_batch_coordinator',
        );
      }
      if (ref.mounted && (!state.status.ready || state.policies == null)) {
        await refreshStatus();
        if (!ref.mounted || !state.status.ready) {
          return const PendingConfirmApplyResult(
            PendingConfirmApplyStatus.unavailable,
            reason: 'phone_policy_not_ready',
          );
        }
      }
      if (!ref.mounted) {
        return const PendingConfirmApplyResult(PendingConfirmApplyStatus.unavailable, reason: 'controller_disposed');
      }

      // Always read native policy from channel before deciding whether to write.
      var policies = await _getPoliciesBounded();
      if (!ref.mounted || policies == null) {
        return PendingConfirmApplyResult(
          PendingConfirmApplyStatus.unavailable,
          mode: mode,
          reason: 'policy_read_unavailable',
        );
      }
      state = state.copyWith(policies: policies);

      // Never replay while a previous native write Future is still unsettled and
      // readback cannot yet confirm the target policy. If readback already equals
      // target, side effect is verified and we only finish cleanup below.
      if (policies.confirmMode != mode && _nativeWriteFuture != null) {
        return PendingConfirmApplyResult(
          PendingConfirmApplyStatus.inFlight,
          mode: mode,
          reason: 'native_write_in_flight',
        );
      }

      // Fresh explicit user choice writes once even if native default happens to
      // equal it (e.g. default ask). After a write was attempted for this choice
      // and cleanup failed, subsequent retries only retry cleanup (policy is
      // re-verified on every pass above).
      final shouldWrite = policies.confirmMode != mode || !_attemptedNativeWrites.contains(mode.name);
      if (shouldWrite && _nativeWriteFuture == null) {
        _attemptedNativeWrites.add(mode.name);
        final next = policies.withConfirmMode(mode);
        final call = _startNativeWrite(next);
        bool ok;
        try {
          ok = await _timeouts.run(() => call, _writeTimeout, () => throw TimeoutException('pending_confirm_write'));
        } on TimeoutException {
          // Caller stops waiting, but _nativeWriteFuture stays until underlying settles.
          return PendingConfirmApplyResult(
            PendingConfirmApplyStatus.inFlight,
            mode: mode,
            reason: 'phone_confirm_write_timeout',
          );
        } catch (_) {
          ok = false;
        }

        // Underlying settled (ok or false): read back native policy to decide.
        final readback = await _getPoliciesBounded();
        if (!ref.mounted || readback == null) {
          return PendingConfirmApplyResult(
            PendingConfirmApplyStatus.unavailable,
            mode: mode,
            reason: 'policy_readback_unavailable',
          );
        }
        state = state.copyWith(policies: readback);
        policies = readback;
        if (policies.confirmMode != mode) {
          return PendingConfirmApplyResult(
            PendingConfirmApplyStatus.failed,
            mode: mode,
            reason: ok ? 'policy_readback_mismatch' : 'phone_confirm_write_refused',
          );
        }
      }

      // Native policy verified at desired mode: finish/confirm pending cleanup
      // without repeating the native side effect on later retries.
      final cleaned = await _clearPendingForModeVerified(mode);
      if (cleaned.completed) _attemptedNativeWrites.remove(mode.name);
      return cleaned;
    } catch (_) {
      return const PendingConfirmApplyResult(PendingConfirmApplyStatus.unavailable, reason: 'pending_apply_exception');
    }
  }

  Future<bool> _startNativeWrite(PhonePolicies next) {
    final existing = _nativeWriteFuture;
    if (existing != null) return existing;
    late final Future<bool> tracked;
    final raw = Future<bool>.sync(() => _channel.setPolicies(next))
        .then<bool>((value) => value, onError: (Object error, StackTrace stack) => false);
    tracked = raw.whenComplete(() {
      if (identical(_nativeWriteFuture, tracked)) _nativeWriteFuture = null;
    });
    _nativeWriteFuture = tracked;
    return tracked;
  }

  /// Removes confirmPendingKey only when current value is still [mode.name]
  /// (a newer choice must never be deleted), checking remove bool and reload.
  Future<PendingConfirmApplyResult> _clearPendingForModeVerified(PhoneConfirmMode mode) async {
    try {
      return await _timeouts.run(
        () => _clearPendingForModeBody(mode),
        _writeTimeout,
        () => PendingConfirmApplyResult(
          PendingConfirmApplyStatus.sideEffectAppliedCleanupPending,
          mode: mode,
          sideEffectApplied: true,
          reason: 'pending_clear_timeout',
        ),
      );
    } catch (_) {
      return PendingConfirmApplyResult(
        PendingConfirmApplyStatus.sideEffectAppliedCleanupPending,
        mode: mode,
        sideEffectApplied: true,
        reason: 'pending_clear_exception',
      );
    }
  }

  Future<PendingConfirmApplyResult> _clearPendingForModeBody(PhoneConfirmMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final current = prefs.getString(confirmPendingKey);
    if (current == null) {
      return PendingConfirmApplyResult(
        PendingConfirmApplyStatus.completed,
        mode: mode,
        sideEffectApplied: true,
        reason: 'policy_verified_pending_absent',
      );
    }
    if (current != mode.name) {
      return PendingConfirmApplyResult(
        PendingConfirmApplyStatus.sideEffectAppliedCleanupPending,
        mode: mode,
        sideEffectApplied: true,
        reason: 'pending_choice_changed',
      );
    }
    bool removed;
    try {
      removed = await prefs.remove(confirmPendingKey);
    } catch (_) {
      try {
        await prefs.reload();
      } catch (_) {}
      return PendingConfirmApplyResult(
        PendingConfirmApplyStatus.sideEffectAppliedCleanupPending,
        mode: mode,
        sideEffectApplied: true,
        reason: 'pending_clear_exception',
      );
    }
    try {
      await prefs.reload();
      final after = prefs.getString(confirmPendingKey);
      if (removed && after == null) {
        return PendingConfirmApplyResult(
          PendingConfirmApplyStatus.completed,
          mode: mode,
          sideEffectApplied: true,
          reason: 'applied_and_cleaned_verified',
        );
      }
      return PendingConfirmApplyResult(
        PendingConfirmApplyStatus.sideEffectAppliedCleanupPending,
        mode: mode,
        sideEffectApplied: true,
        reason: removed ? 'pending_clear_readback_mismatch' : 'pending_clear_false',
      );
    } catch (_) {
      return PendingConfirmApplyResult(
        PendingConfirmApplyStatus.sideEffectAppliedCleanupPending,
        mode: mode,
        sideEffectApplied: true,
        reason: 'pending_clear_readback_failed',
      );
    }
  }

  Future<bool> _applyPending(PhoneConfirmMode mode) async {
    if (state.policies == null) {
      await refreshStatus();
      if (!ref.mounted || !state.status.ready) return false;
      final policies = await _getPoliciesBounded();
      if (!ref.mounted || policies == null) return false;
      state = state.copyWith(policies: policies);
    }
    return setConfirmMode(mode);
  }

  /// Public tri-state pending reader for the batch controller and tests.
  Future<PendingConfirmValue> readPendingConfirmMode() => _pendingConfirmMode();

  Future<PendingConfirmValue> _pendingConfirmMode() async {
    try {
      return await _timeouts.run(
        () async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.reload();
          final raw = prefs.getString(confirmPendingKey);
          if (raw == null) return const PendingConfirmValue.absent();
          final mode = PhoneConfirmMode.values.asNameMap()[raw];
          if (mode == null) return const PendingConfirmValue.unavailable('pending_unknown_value');
          return PendingConfirmValue.pending(mode);
        },
        _statusTimeout,
        () => const PendingConfirmValue.unavailable('pending_read_timeout'),
      );
    } catch (_) {
      return const PendingConfirmValue.unavailable('pending_read_failed');
    }
  }

  Future<void> _clearPendingConfirmMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(confirmPendingKey)) await prefs.remove(confirmPendingKey);
    } catch (_) {}
  }

  /// 解除限制: lifts or restores one hard rule. Lifting is refused while any
  /// task may act (read afresh; native refuses it too): the agent driving the
  /// phone must not widen its own reach. False when refused or the native side
  /// said no (nothing changes).
  Future<bool> setUnlock(PhoneUnlock unlock, bool on) async {
    if (state.policies == null) return false;
    if (on) {
      await refreshStatus();
      if (!ref.mounted || state.status.anyTaskBusy) return false;
    }
    final ok = await _channel.setUnlock(unlock, on);
    if (!ok || !ref.mounted) return false;
    final current = state.policies;
    if (current != null) state = state.copyWith(policies: current.withUnlock(unlock, on));
    return true;
  }

  Future<T> _thenRefresh<T>(Future<T> call) async {
    final result = await call;
    if (ref.mounted) unawaited(refreshStatus());
    return result;
  }

  Future<bool> setSkillSavePrompt(bool enabled) => _thenRefresh(_channel.setSkillSavePrompt(enabled));
}

final phoneProvider = NotifierProvider<PhoneController, PhoneState>(PhoneController.new);

/// Why phone control can't work right now; null when nothing stands in the way.
enum PhoneBlocker {
  /// The native module didn't answer: 未就绪.
  notReady,

  /// The local engine runs (or will start) the rescue profile, which loads no plugins.
  safeMode,

  /// The chat is on a remote host; phone tools exist only in the local engine.
  remoteHost,
}

final phoneBlockerProvider = Provider<PhoneBlocker?>((ref) {
  final phone = ref.watch(phoneProvider.select((s) => (s.loaded, s.status.ready)));
  if (phone.$1 && !phone.$2) return PhoneBlocker.notReady;
  if (ref.watch(localRuntimeProvider.select((s) => s.status.inSafeMode))) {
    return PhoneBlocker.safeMode;
  }
  if (!ref.watch(activeHostProvider).isLocal) return PhoneBlocker.remoteHost;
  return null;
});

/// A first-run 确认方式 still pending ([PhoneController.chooseConfirmMode]) is
/// written once the home shell is up; the policies' next read tries again.
final phoneConfirmPendingProvider = Provider<void>((ref) {
  unawaited(() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(PhoneController.confirmPendingKey) == null) return;
    } catch (_) {
      return;
    }
    if (!ref.mounted) return;
    if (ref.read(accessBatchCoordinationLeaseProvider).batchOwnsPhoneConfirm) return;
    await ref.read(phoneProvider.notifier).applyPendingConfirmMode();
  }());
});

/// Legacy-only launches keep the original cancel-all watcher. Modern stops are
/// native and session-scoped; without an atomic host run-cancel protocol they
/// refuse further phone calls but do not claim to stop host reasoning. Mixed
/// launches never borrow legacy cancel-all to cancel another modern session.
final phoneStopWatcherProvider = Provider<void>((ref) {
  final channel = ref.watch(phoneChannelProvider);
  StreamSubscription<PhoneStatus>? sub;
  var disposed = false;
  int? statusRevision;
  bool acceptStatus(PhoneStatus status) {
    if (!status.ready) return false;
    final revision = status.statusRevision;
    if (status.statusRevisionPresent && revision == null) return false;
    final previous = statusRevision;
    if (previous != null && (revision == null || revision <= previous)) return false;
    if (revision != null) statusRevision = revision;
    return true;
  }

  ref.onDispose(() {
    disposed = true;
    unawaited(sub?.cancel());
  });
  unawaited(() async {
    final status = await channel.status();
    // No native side (tests, an older build): nothing to watch.
    if (disposed || !acceptStatus(status)) return;
    var userStopped = status.task.stopped && (status.task.stopSource == null || status.task.stopSource == 'USER');
    var active = status.task.active;
    var launch = status.callerCapability?.launch;
    // iOS reports its authenticated singleton owner on task, without Android's task list.
    var modernSeen =
        status.callerCapability?.modernSeen == true ||
        status.task.ownerSessionId != null ||
        status.tasks.any((task) => task.sessionId != null);
    var versioned = status.taskProtocol == 1 || launch != null;
    sub = channel.statusChanges.listen((s) {
      if (disposed || !acceptStatus(s)) return;
      final capability = s.callerCapability;
      final previousLaunch = launch;
      if (capability != null && previousLaunch != null && capability.launch < previousLaunch) return;
      final modernTasks = s.task.ownerSessionId != null || s.tasks.any((task) => task.sessionId != null);
      if (capability != null && (previousLaunch == null || capability.launch > previousLaunch)) {
        launch = capability.launch;
        modernSeen = (previousLaunch == null && modernSeen) || capability.modernSeen || modernTasks;
        versioned = true;
        userStopped = s.task.stopped && (s.task.stopSource == null || s.task.stopSource == 'USER');
        active = s.task.active;
        return; // A new launch is a baseline, not a stop edge.
      }
      modernSeen = modernSeen || capability?.modernSeen == true || modernTasks;
      versioned = versioned || s.taskProtocol == 1 || capability != null;
      // Session-aware native owns targeted stopping. The host API has no atomic
      // expected-run cancellation, so never cancel a later turn or every conversation.
      // Native also reports a stop when the screen goes off or the service leaves while no
      // phone task runs. That interrupted nothing, so it must not end the conversations
      // (1.0.14 lost native's own "only a running task stops" check: #848, #926, #968).
      // Newer native says so itself, decided as it stopped. Status pushes are re-sampled, not
      // queued, so the neighbouring snapshots can miss a task that just began or just ended;
      // they are only the fallback for a native that doesn't report it.
      final interrupted = s.task.interrupted ?? (active || s.task.active);
      // Ambient interruption stops phone work, not every conversation on the host.
      final userStop = s.task.stopped && (s.task.stopSource == null || s.task.stopSource == 'USER');
      if (userStop && !userStopped && interrupted && !modernSeen && (capability != null || !versioned)) {
        unawaited(_cancelLocalTurns(ref));
      }
      // A later ambient source in the same hold must not re-arm cancel-all.
      userStopped = s.task.stopped && (userStopped || userStop);
      active = s.task.active;
    }, onError: (_) {});
  }());
});

Future<void> _cancelLocalTurns(Ref ref) async {
  final client = ref.read(localConnectionProvider).value?.client;
  if (client == null) return;
  try {
    for (final s in await client.listSessions()) {
      if (s.running) {
        await client.cancel(s.sessionId).catchError((Object _) {});
      }
    }
  } catch (_) {
    // The engine may be restarting; nothing left to stop then.
  }
}
