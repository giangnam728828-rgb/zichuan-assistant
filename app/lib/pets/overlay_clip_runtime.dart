// Dart-side clip runtime for the out-of-app overlay (Rev.4.2 §7.2, §7.4,
// §7.8, §7.9, §7.12, §7.17, §10 S5).
//
// S5 scope: request serial / three-way malformed classification, provisional
// grant + TTL -> Reconciliation skeleton, status version gating and terminal
// sentinel handling, Provider ownership and disposable teardown. S9 adds the
// startup-confirm query cadence, budget clocks, health checks and the
// reconciliation query schedule.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'clip_done.dart';
import 'clip_identity.dart';
import 'clip_protocol.dart';
import 'overlay_channel.dart';
import 'pet_pack.dart';
import 'pet_signals.dart' show currentPetPackProvider;
import 'run_generation.dart';

/// Lifetime of a provisional grant before it becomes a reconciliation record.
const Duration clipGrantConfirmTtl = Duration(milliseconds: 600);

/// Outer wait cap for a request's status check (shares the channel query slot).
const Duration clipEnsureStatusTimeout = Duration(milliseconds: 80);

/// Native pending grace + delivery slack added to the reaction duration.
const int clipPendingGraceMs = 2000;
const int clipDeliverySlackMs = 500;

/// Injectable monotonic clock source (S5 stores timestamps; S9 uses it for
/// running budget/pause accounting).
abstract interface class ClipClock {
  Duration now();
}

class SystemClipClock implements ClipClock {
  SystemClipClock() : _watch = Stopwatch()..start();

  final Stopwatch _watch;

  @override
  Duration now() => _watch.elapsed;
}

/// Injectable timer handle / scheduler so tests control TTL expiry without
/// sleeping or adding dependencies.
abstract interface class ClipTimerHandle {
  void cancel();
}

abstract interface class ClipTimerScheduler {
  ClipTimerHandle schedule(Duration delay, void Function() callback);
}

class _SystemTimerHandle implements ClipTimerHandle {
  _SystemTimerHandle(this._timer);

  final Timer _timer;

  @override
  void cancel() => _timer.cancel();
}

class SystemClipTimerScheduler implements ClipTimerScheduler {
  const SystemClipTimerScheduler();

  @override
  ClipTimerHandle schedule(Duration delay, void Function() callback) => _SystemTimerHandle(Timer(delay, callback));
}

/// State exposed for diagnostics and tests.
sealed class OverlayClipState {
  const OverlayClipState();
}

final class NoGrantState extends OverlayClipState {
  const NoGrantState();
}

final class ProvisionalState extends OverlayClipState {
  const ProvisionalState({
    required this.requestId,
    required this.identity,
    required this.durationMs,
    required this.budgetMs,
    required this.baselineVersion,
    required this.createdAt,
  });

  final int requestId;
  final ClipIdentity identity;
  final int durationMs;
  final int budgetMs;
  final int? baselineVersion;
  final Duration createdAt;
}

final class ActiveState extends OverlayClipState {
  const ActiveState({
    required this.requestId,
    required this.identity,
    required this.durationMs,
    required this.budgetMs,
    required this.startConfirmed,
    required this.startBaselineVersion,
    required this.createdAt,
    this.startSuspect = false,
  });

  final int requestId;
  final ClipIdentity identity;
  final int durationMs;
  final int budgetMs;
  final bool startConfirmed;
  final int startBaselineVersion;
  final bool startSuspect;
  final Duration createdAt;

  ActiveState copyWith({bool? startConfirmed, bool? startSuspect}) => ActiveState(
    requestId: requestId,
    identity: identity,
    durationMs: durationMs,
    budgetMs: budgetMs,
    startConfirmed: startConfirmed ?? this.startConfirmed,
    startBaselineVersion: startBaselineVersion,
    createdAt: createdAt,
    startSuspect: startSuspect ?? this.startSuspect,
  );
}

final class ReconciliationState extends OverlayClipState {
  const ReconciliationState({
    required this.requestId,
    required this.identity,
    required this.durationMs,
    required this.budgetMs,
    required this.baselineVersion,
    required this.createdAt,
  });

  final int requestId;
  final ClipIdentity identity;
  final int durationMs;
  final int budgetMs;
  final int? baselineVersion;
  final Duration createdAt;
}

final class DisposedState extends OverlayClipState {
  const DisposedState();
}

class _RuntimeStatusQuery {
  const _RuntimeStatusQuery({required this.future, required this.invalidationSerial});

  final Future<PetOverlayStatus> future;
  final int invalidationSerial;
}

class _RequestOp {
  _RequestOp({required this.serial, required this.requestId, required this.request, required this.packGeneration});

  final int serial;
  final int requestId;
  final ClipRequestValid request;
  final int packGeneration;
  String? earlyOutcome;
}

/// Core clip lifecycle coordinator for one runtime instance (one container).
class OverlayClipRuntime {
  OverlayClipRuntime(
    this._channel,
    this._authority, {
    required this.packReader,
    ClipTokenSequence? tokenSequence,
    ClipClock? clock,
    ClipTimerScheduler? timerScheduler,
  }) : _tokenSequence = tokenSequence ?? ClipTokenSequence(),
       _clock = clock ?? SystemClipClock(),
       _timerScheduler = timerScheduler ?? const SystemClipTimerScheduler();

  final PetOverlayChannel _channel;
  final RunGenerationAuthority _authority;
  final PetPack? Function() packReader;
  final ClipTokenSequence _tokenSequence;
  final ClipClock _clock;
  final ClipTimerScheduler _timerScheduler;

  OverlayClipState _state = const NoGrantState();
  _RequestOp? _currentOp;
  int _requestSerial = 0;
  int _lastSeenRequestId = 0;
  int _packGeneration = 0;
  bool _disposed = false;
  bool _saturated = false;
  bool _started = false;
  int? _lastAppliedVersion;
  int? _lastWindowEpoch;
  PetOverlayStatus? _latestStatus;
  PetOverlayStatus? _lastAcceptedStatus;
  PetOverlayStatus? _legacyStatus;
  bool _statusAuthorized = false;
  int _statusInvalidationSerial = 0;
  _RuntimeStatusQuery? _activeStatusQuery;
  String? _lastDiagnostic;

  int _timerSerial = 0;
  ClipTimerHandle? _stateTimer;
  int _initialQuerySerial = 0;
  Future<void>? _initialQuery;
  StreamSubscription<PetOverlayStatus>? _statusSubscription;
  StreamSubscription<ClipDone>? _doneSubscription;
  bool _ownsRequestHandler = false;
  bool _ownsSettledHandler = false;

  OverlayClipState get state => _state;
  bool get isDisposed => _disposed;
  bool get saturated => _saturated;
  int get lastSeenRequestId => _lastSeenRequestId;
  int? get lastAppliedVersion => _lastAppliedVersion;
  int? get lastWindowEpoch => _lastWindowEpoch;
  int get packGeneration => _packGeneration;
  PetOverlayStatus? get latestStatus => _latestStatus;
  PetOverlayStatus? get legacyStatus => _legacyStatus;
  bool get statusAuthorized => _statusAuthorized;
  String? get lastDiagnostic => _lastDiagnostic;
  int get requestSerial => _requestSerial;
  ClipTokenSequence get tokenSequence => _tokenSequence;

  @visibleForTesting
  Future<void> get initialStatusQuery => _initialQuery ?? Future<void>.value();

  /// Installs channel handlers/subscriptions and starts the single initial
  /// status query. Call once, synchronously after provider `onDispose` hook
  /// registration.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    _channel.setClipRequestHandler(handleRequest);
    _ownsRequestHandler = true;
    _channel.setClipSettledHandler(handleSettled);
    _ownsSettledHandler = true;
    _statusSubscription = _channel.statusChanges.listen(applyStatus);
    _doneSubscription = _channel.clipDoneEvents.listen(handleDone);
    final serial = ++_initialQuerySerial;
    final query = _runInitialStatusQuery(serial);
    _initialQuery = query;
    unawaited(query);
  }

  Future<void> _runInitialStatusQuery(int serial) async {
    try {
      final query = _startOrJoinStatusQuery();
      final status = await query.future;
      if (_disposed || serial != _initialQuerySerial) return;
      if (query.invalidationSerial != _statusInvalidationSerial) return;
      if (status.native) applyStatus(status, fromQuery: true);
    } catch (_) {
      // Initial status failure leaves latestStatus null; requests retry later.
    }
  }

  _RuntimeStatusQuery _startOrJoinStatusQuery() {
    final existing = _activeStatusQuery;
    if (existing != null) return existing;
    late final _RuntimeStatusQuery query;
    final future = _channel.statusWithTimeout().whenComplete(() {
      if (identical(_activeStatusQuery, query)) _activeStatusQuery = null;
    });
    query = _RuntimeStatusQuery(future: future, invalidationSerial: _statusInvalidationSerial);
    _activeStatusQuery = query;
    return query;
  }

  /// Three-way request classification (stale / new candidate / unproven)
  /// followed by status check and strategy validation.
  Future<ClipReply> handleRequest(ClipRequestMessage message) async {
    if (_disposed) return const ClipReject();
    final requestId = message.requestId;
    if (requestId == null) {
      throw PlatformException(code: 'invalid_clip_request');
    }
    if (requestId <= _lastSeenRequestId) {
      // Stale probe: zero state change even when the rest is malformed.
      return const ClipReject();
    }

    // Provable new candidate: supersedes the old request/state synchronously.
    _requestSerial++;
    _lastSeenRequestId = requestId;
    _currentOp = null;
    _clearStateAndTimers();
    if (message is! ClipRequestValid) {
      _lastDiagnostic = 'invalid_clip_request';
      throw PlatformException(code: 'invalid_clip_request');
    }

    final op = _RequestOp(
      serial: _requestSerial,
      requestId: requestId,
      request: message,
      packGeneration: _packGeneration,
    );
    _currentOp = op;
    try {
      final statusReady = await _ensureStatus();
      if (!_isCurrent(op)) return const ClipReject();
      if (!statusReady) {
        _rejectCurrentOp(op, 'status_unavailable');
        return const ClipReject();
      }
      if (op.earlyOutcome == 'fallback') {
        _rejectCurrentOp(op, 'early_settle_fallback');
        return const ClipReject();
      }
      final status = _latestStatus;
      if (status == null || !status.hasClipStatusFields) {
        _rejectCurrentOp(op, 'status_fields_missing');
        return const ClipReject();
      }
      if (_saturated || status.statusVersion == clipCounterMax || status.windowEpoch == clipCounterMax) {
        _rejectCurrentOp(op, 'clip_saturated');
        return const ClipReject();
      }
      if (!status.windowAttached || status.companionRendering) {
        _rejectCurrentOp(op, status.companionRendering ? 'companion_rendering' : 'window_detached');
        return const ClipReject();
      }
      if (_authority.saturated) {
        _rejectCurrentOp(op, 'clip_generation_saturated');
        return const ClipReject();
      }
      final pack = packReader();
      if (pack == null || !_matchesPack(pack, op.request)) {
        _rejectCurrentOp(op, 'pack_mismatch');
        return const ClipReject();
      }
      final token = _tokenSequence.tryNext();
      if (token == null) {
        _rejectCurrentOp(op, 'clip_token_saturated');
        return const ClipReject();
      }
      final identity = ClipIdentity.tryCreate(token, _authority.current);
      if (identity == null) {
        _rejectCurrentOp(op, 'clip_generation_saturated');
        return const ClipReject();
      }
      if (!_isCurrent(op)) return const ClipReject();
      // Atomic state creation: no await between the checks above and here.
      _currentOp = null;
      final provisional = ProvisionalState(
        requestId: op.requestId,
        identity: identity,
        durationMs: op.request.durationMs,
        budgetMs: op.request.durationMs + clipPendingGraceMs + clipDeliverySlackMs,
        baselineVersion: _lastAppliedVersion,
        createdAt: _clock.now(),
      );
      _state = provisional;
      _armTtlTimer(provisional);
      _lastDiagnostic = 'clip_grant_created';
      return ClipGrant(identity);
    } catch (_) {
      if (_isCurrent(op)) {
        _rejectCurrentOp(op, 'clip_request_failed');
        throw PlatformException(code: 'clip_request_failed');
      }
      return const ClipReject();
    }
  }

  Future<bool> _ensureStatus() async {
    final current = _latestStatus;
    if (_statusAuthorized && current != null && current.hasClipStatusFields && !_isTerminal(current)) return true;
    final query = _startOrJoinStatusQuery();
    PetOverlayStatus result;
    try {
      result = await query.future.timeout(
        clipEnsureStatusTimeout,
        onTimeout: () => const PetOverlayStatus.unavailable(),
      );
    } catch (_) {
      result = const PetOverlayStatus.unavailable();
    }
    if (_disposed) return false;
    if (query.invalidationSerial != _statusInvalidationSerial) return false;
    if (result.native) applyStatus(result, fromQuery: true);
    final latest = _latestStatus;
    return _statusAuthorized && latest != null && latest.hasClipStatusFields && !_isTerminal(latest);
  }

  bool _matchesPack(PetPack pack, ClipRequestValid request) {
    if (!(pack.reactions[request.kind.name]?.contains(request.animation) ?? false)) return false;
    final animation = pack.animations[request.animation];
    return animation != null && animation.durationMs == request.durationMs;
  }

  bool _isTerminal(PetOverlayStatus status) =>
      status.hasClipStatusFields && (status.statusVersion == clipCounterMax || status.windowEpoch == clipCounterMax);

  void _rejectCurrentOp(_RequestOp op, String diagnostic) {
    if (!_isCurrent(op)) return;
    _currentOp = null;
    _clearStateAndTimers();
    _lastDiagnostic = diagnostic;
  }

  bool _isCurrent(_RequestOp op) =>
      !_disposed &&
      identical(_currentOp, op) &&
      op.serial == _requestSerial &&
      op.packGeneration == _packGeneration &&
      !_saturated;

  /// Handles `onClipRequestSettled` (started/fallback).
  Future<void> handleSettled(ClipSettled settled) async {
    if (_disposed) return;
    final op = _currentOp;
    if (op != null && op.requestId == settled.requestId) {
      if (settled.outcome == ClipSettledOutcome.fallback) {
        op.earlyOutcome = 'fallback';
      }
      // An early `started` before the grant is impossible; ignore it.
      return;
    }
    final state = _state;
    if (state is ProvisionalState && state.requestId == settled.requestId) {
      if (settled.outcome == ClipSettledOutcome.started) {
        _promoteToActiveUnconfirmed(state);
      } else {
        _clearStateAndTimers();
        _lastDiagnostic = 'settled_fallback';
      }
      return;
    }
    if (state is ReconciliationState && state.requestId == settled.requestId) {
      if (settled.outcome == ClipSettledOutcome.started) {
        _promoteToActiveUnconfirmed(
          ProvisionalState(
            requestId: state.requestId,
            identity: state.identity,
            durationMs: state.durationMs,
            budgetMs: state.budgetMs,
            baselineVersion: state.baselineVersion,
            createdAt: state.createdAt,
          ),
        );
        _lastDiagnostic = 'clip_settle_after_ttl';
      } else {
        _clearStateAndTimers();
        _lastDiagnostic = 'clip_reconcile_settled_fallback';
      }
      return;
    }
    if (state is ActiveState && state.requestId == settled.requestId) {
      if (settled.outcome == ClipSettledOutcome.fallback) {
        _clearStateAndTimers();
        _lastDiagnostic = 'native_clip_settled_fallback';
      }
      return; // repeated started is idempotent
    }
  }

  void _promoteToActiveUnconfirmed(ProvisionalState provisional) {
    _clearStateTimer();
    _state = ActiveState(
      requestId: provisional.requestId,
      identity: provisional.identity,
      durationMs: provisional.durationMs,
      budgetMs: provisional.budgetMs,
      startConfirmed: false,
      startBaselineVersion: _lastAppliedVersion ?? provisional.baselineVersion ?? 0,
      createdAt: _clock.now(),
    );
  }

  /// Handles a parsed `onClipDone` event.
  void handleDone(ClipDone done) {
    if (_disposed) return;
    final state = _state;
    final identity = switch (state) {
      ProvisionalState(:final identity) => identity,
      ActiveState(:final identity) => identity,
      ReconciliationState(:final identity) => identity,
      _ => null,
    };
    if (identity == null) return;
    if (identity.runGeneration != done.runGeneration) return;
    if (identity.clipToken != done.clipToken) return;
    _clearStateAndTimers();
    _lastDiagnostic = 'clip_done_${done.reason.name}';
  }

  /// Applies a parsed status snapshot (event or query result).
  void applyStatus(PetOverlayStatus status, {bool fromQuery = false}) {
    if (_disposed) return;
    if (_saturated) return;
    if (!status.hasClipStatusFields) {
      _legacyStatus = status;
      _statusAuthorized = false;
      _latestStatus = null;
      _statusInvalidationSerial++;
      _currentOp = null;
      _clearStateAndTimers();
      _lastDiagnostic = 'status_fields_missing';
      return;
    }
    if (_isTerminal(status)) {
      _saturated = true;
      _lastAppliedVersion = clipCounterMax;
      _lastWindowEpoch = status.windowEpoch;
      _latestStatus = status;
      _lastAcceptedStatus = status;
      _currentOp = null;
      _clearStateAndTimers();
      _lastDiagnostic = status.statusVersion == clipCounterMax ? 'status_saturated' : 'window_epoch_saturated';
      return;
    }
    final applied = _lastAppliedVersion;
    if (applied != null) {
      if (status.statusVersion < applied) return;
      if (status.statusVersion == applied) {
        final sameContent = _lastAcceptedStatus == status;
        if (!sameContent) {
          _lastDiagnostic = 'status_version_conflict';
          return;
        }
        if (_statusAuthorized && _latestStatus == status) return; // idempotent duplicate
        if (fromQuery && !_statusAuthorized) {
          // A fresh query (started after the last invalidation) re-confirms
          // the complete snapshot at the same version.
          _latestStatus = status;
          _statusAuthorized = true;
          _lastDiagnostic = 'status_reconfirmed';
        }
        return;
      }
    }
    final epoch = _lastWindowEpoch;
    if (epoch != null) {
      if (status.windowEpoch < epoch) {
        _lastDiagnostic = 'window_epoch_regression';
        return;
      }
      if (status.windowEpoch > epoch) {
        _clearStateAndTimers();
        _lastDiagnostic = 'window_epoch_changed';
      }
    }
    _lastAppliedVersion = status.statusVersion;
    _lastWindowEpoch = status.windowEpoch;
    _latestStatus = status;
    _lastAcceptedStatus = status;
    _statusAuthorized = true;

    if (!status.windowAttached) {
      _clearStateAndTimers();
      _lastDiagnostic = 'window_detached';
      return;
    }
    if (status.companionRendering) {
      _clearStateAndTimers();
      _lastDiagnostic = 'companion_takeover';
      return;
    }

    final state = _state;
    if (state is ProvisionalState) {
      if (status.activeClipToken == state.identity.clipToken) {
        _clearStateTimer();
        _state = ActiveState(
          requestId: state.requestId,
          identity: state.identity,
          durationMs: state.durationMs,
          budgetMs: state.budgetMs,
          startConfirmed: true,
          startBaselineVersion: status.statusVersion,
          createdAt: _clock.now(),
        );
        _lastDiagnostic = 'clip_grant_confirmed_by_status';
      }
    } else if (state is ActiveState) {
      if (state.startConfirmed) {
        if (status.activeClipToken != state.identity.clipToken) {
          _clearStateAndTimers();
          _lastDiagnostic = 'native_clip_cleared';
        }
      } else if (status.statusVersion > state.startBaselineVersion) {
        if (status.activeClipToken == state.identity.clipToken) {
          _state = state.copyWith(startConfirmed: true, startSuspect: false);
          _lastDiagnostic = 'clip_start_confirmed';
        } else {
          _state = state.copyWith(startSuspect: true);
        }
      }
    } else if (state is ReconciliationState) {
      if (status.activeClipToken == state.identity.clipToken) {
        _state = ActiveState(
          requestId: state.requestId,
          identity: state.identity,
          durationMs: state.durationMs,
          budgetMs: state.budgetMs,
          startConfirmed: true,
          startBaselineVersion: status.statusVersion,
          createdAt: _clock.now(),
        );
        _lastDiagnostic = 'clip_reconcile_adopted';
      } else {
        _clearStateAndTimers();
        _lastDiagnostic = 'clip_reconcile_absent';
      }
    }
    // fromQuery is accepted for S5 API parity; version gating is identical.
  }

  /// Called by the binding when the chosen pack object actually changes.
  void onPackChanged(PetPack? pack) {
    if (_disposed) return;
    _packGeneration++;
    _currentOp = null;
    _clearStateAndTimers();
    _lastDiagnostic = 'pack_changed';
  }

  void _armTtlTimer(ProvisionalState provisional) {
    _cancelTimers();
    final serial = _timerSerial;
    late final ClipTimerHandle handle;
    handle = _timerScheduler.schedule(clipGrantConfirmTtl, () {
      if (_disposed || serial != _timerSerial || !identical(_stateTimer, handle)) return;
      _stateTimer = null;
      final current = _state;
      if (current is! ProvisionalState ||
          current.requestId != provisional.requestId ||
          current.identity != provisional.identity ||
          _saturated) {
        return;
      }
      _state = ReconciliationState(
        requestId: current.requestId,
        identity: current.identity,
        durationMs: current.durationMs,
        budgetMs: current.budgetMs,
        baselineVersion: _lastAppliedVersion ?? current.baselineVersion,
        createdAt: _clock.now(),
      );
      _lastDiagnostic = 'clip_reconcile_started';
    });
    _stateTimer = handle;
  }

  void _clearStateTimer() {
    _timerSerial++;
    _stateTimer?.cancel();
    _stateTimer = null;
  }

  void _cancelTimers() => _clearStateTimer();

  void _clearStateAndTimers() {
    _cancelTimers();
    if (!_disposed) _state = const NoGrantState();
  }

  /// Full teardown: cancels timers/subscriptions, clears state, unregisters
  /// the channel handlers this runtime installed. Later callbacks are no-ops.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _requestSerial++;
    _timerSerial++;
    _initialQuerySerial++;
    _stateTimer?.cancel();
    _stateTimer = null;
    _currentOp = null;
    _state = const DisposedState();
    _latestStatus = null;
    _lastAcceptedStatus = null;
    _legacyStatus = null;
    _statusAuthorized = false;
    _activeStatusQuery = null;
    final statusSub = _statusSubscription;
    _statusSubscription = null;
    final doneSub = _doneSubscription;
    _doneSubscription = null;
    if (statusSub != null) unawaited(statusSub.cancel());
    if (doneSub != null) unawaited(doneSub.cancel());
    if (_ownsRequestHandler) {
      _channel.setClipRequestHandler(null);
      _ownsRequestHandler = false;
    }
    if (_ownsSettledHandler) {
      _channel.setClipSettledHandler(null);
      _ownsSettledHandler = false;
    }
    _lastDiagnostic = 'disposed';
  }
}

/// Root, non-autoDispose provider with zero dynamic `watch`/`listen` calls.
final overlayClipRuntimeProvider = Provider<OverlayClipRuntime>((ref) {
  final channel = ref.read(petOverlayChannelProvider);
  final authority = ref.read(runGenerationAuthorityProvider);
  final runtime = OverlayClipRuntime(channel, authority, packReader: () => ref.read(currentPetPackProvider));
  ref.onDispose(runtime.dispose);
  runtime.start();
  return runtime;
});
