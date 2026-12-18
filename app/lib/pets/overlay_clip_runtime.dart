// Dart-side clip runtime for the out-of-app overlay (Rev.4.2 §7.2, §7.4,
// §7.8, §7.9, §7.12, §7.17, §10 S5/S9).
//
// S9 adds the raw-origin / shared-processor / waiter identity split, typed
// query results, startup confirmation, Reconciliation cadence and the active
// budget clock, all using one shared _timerSerial timer registry.

import 'dart:async';

import 'package:dsh_app/src/pets/overlay_timeout_runner.dart';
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

/// S9 query cadence constants (Rev.4.2 §7.9).
const Duration clipRawStatusTimeout = Duration(milliseconds: 500);
const Duration clipStartupFirstCheck = Duration(milliseconds: 1000);
const Duration clipStartupRetryCheck = Duration(milliseconds: 500);
const Duration clipStartupMax = Duration(milliseconds: 3000);
const Duration clipReconcileWindow = Duration(milliseconds: 2000);
const Duration clipReconcileQueryInterval = Duration(milliseconds: 500);

/// Injectable monotonic clock source.
abstract interface class ClipClock {
  Duration now();
}

class SystemClipClock implements ClipClock {
  SystemClipClock() : _watch = Stopwatch()..start();

  final Stopwatch _watch;

  @override
  Duration now() => _watch.elapsed;
}

/// Injectable timer handle / scheduler so tests control timers without sleeping.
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
    this.remainingMs = 0,
  });

  final int requestId;
  final ClipIdentity identity;
  final int durationMs;
  final int budgetMs;
  final bool startConfirmed;
  final int startBaselineVersion;
  final bool startSuspect;
  final Duration createdAt;
  final int remainingMs;

  ActiveState copyWith({bool? startConfirmed, bool? startSuspect, int? remainingMs}) => ActiveState(
    requestId: requestId,
    identity: identity,
    durationMs: durationMs,
    budgetMs: budgetMs,
    startConfirmed: startConfirmed ?? this.startConfirmed,
    startBaselineVersion: startBaselineVersion,
    createdAt: createdAt,
    startSuspect: startSuspect ?? this.startSuspect,
    remainingMs: remainingMs ?? this.remainingMs,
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

/// Result of one global status apply (S9 typed result layer 1).
enum StatusApplyResult {
  accepted,
  reconfirmed,
  rejectedStale,
  rejectedConflict,
  rejectedEpochRegression,
  ignoredDuplicate,
  failClosedMissing,
  terminalSaturated,
}

/// Result of one raw/shared query processor (S9 typed result layer 2).
enum ProcessedQueryKind { applied, rejected, stateChanged, queryFailed, deadline, chainError }

class ProcessedQueryResult {
  const ProcessedQueryResult._(this.kind, this._statusResult, this._code, this._reason);

  static const Set<StatusApplyResult> _appliedResults = {StatusApplyResult.accepted, StatusApplyResult.reconfirmed};
  static const Set<StatusApplyResult> _stateChangedResults = {
    StatusApplyResult.failClosedMissing,
    StatusApplyResult.terminalSaturated,
  };
  static const Set<StatusApplyResult> _rejectedResults = {
    StatusApplyResult.rejectedStale,
    StatusApplyResult.rejectedConflict,
    StatusApplyResult.rejectedEpochRegression,
    StatusApplyResult.ignoredDuplicate,
  };

  final ProcessedQueryKind kind;
  final StatusApplyResult? _statusResult;
  final String? _code;
  final String? _reason;

  /// Null for queryFailed / deadline / chainError; safe to inspect without `!`.
  StatusApplyResult? get applyResult => _statusResult;
  String? get code => _code;
  String? get reason => _reason;

  factory ProcessedQueryResult.applied(StatusApplyResult result) {
    if (!_appliedResults.contains(result)) {
      throw ArgumentError.value(result, 'result', 'not a valid applied StatusApplyResult');
    }
    return ProcessedQueryResult._(ProcessedQueryKind.applied, result, null, null);
  }

  factory ProcessedQueryResult.rejected(StatusApplyResult result, {String? reason}) {
    if (!_rejectedResults.contains(result)) {
      throw ArgumentError.value(result, 'result', 'not a valid rejected StatusApplyResult');
    }
    return ProcessedQueryResult._(ProcessedQueryKind.rejected, result, null, reason);
  }

  factory ProcessedQueryResult.stateChanged(StatusApplyResult result) {
    if (!_stateChangedResults.contains(result)) {
      throw ArgumentError.value(result, 'result', 'not a valid stateChanged StatusApplyResult');
    }
    return ProcessedQueryResult._(ProcessedQueryKind.stateChanged, result, null, null);
  }

  factory ProcessedQueryResult.queryFailed(String code) {
    if (code.isEmpty) throw ArgumentError.value(code, 'code', 'must not be empty');
    return ProcessedQueryResult._(ProcessedQueryKind.queryFailed, null, code, null);
  }

  factory ProcessedQueryResult.deadline() =>
      const ProcessedQueryResult._(ProcessedQueryKind.deadline, null, 'deadline', null);

  factory ProcessedQueryResult.chainError(String code) {
    if (code.isEmpty) throw ArgumentError.value(code, 'code', 'must not be empty');
    return ProcessedQueryResult._(ProcessedQueryKind.chainError, null, code, null);
  }

  @override
  String toString() => 'ProcessedQueryResult($kind, result=$_statusResult, code=$_code, reason=$_reason)';
}

/// Result delivered to one waiter (S9 typed result layer 3).
enum QueryWaiterOutcomeKind { value, callerTimeout, familyDeadline, familySuperseded, disposed }

class QueryWaiterOutcome {
  const QueryWaiterOutcome._(this.kind, this.result);

  factory QueryWaiterOutcome.value(ProcessedQueryResult result) =>
      QueryWaiterOutcome._(QueryWaiterOutcomeKind.value, result);
  factory QueryWaiterOutcome.callerTimeout() => const QueryWaiterOutcome._(QueryWaiterOutcomeKind.callerTimeout, null);
  factory QueryWaiterOutcome.familyDeadline() =>
      const QueryWaiterOutcome._(QueryWaiterOutcomeKind.familyDeadline, null);
  factory QueryWaiterOutcome.familySuperseded() =>
      const QueryWaiterOutcome._(QueryWaiterOutcomeKind.familySuperseded, null);
  factory QueryWaiterOutcome.disposed() => const QueryWaiterOutcome._(QueryWaiterOutcomeKind.disposed, null);

  final QueryWaiterOutcomeKind kind;
  final ProcessedQueryResult? result;

  @override
  String toString() => 'QueryWaiterOutcome($kind, result=$result)';
}

enum QuerySource { initial, ensure, startupTick, reconcileTick, suspectImmediate }

enum _WaiterRole { caller, scheduler }

enum _JoinKind { create, joinByCaller, joinByScheduler }

enum _FamilyKind { startup, reconcile }

enum _TimerSlot {
  reconcileHardDeadline,
  startupHardDeadline,
  reconcileCadence,
  startupCadence,
  provisionalTtl,
  activeBudget,
  health,
}

class _TimerEntry {
  _TimerEntry({required this.slot, required this.dueAt, required this.action});

  final _TimerSlot slot;
  final Duration dueAt;
  final void Function() action;
  ClipTimerHandle? handle;
}

class _TimerFailure {
  const _TimerFailure(this.slot, this.error);

  final _TimerSlot slot;
  final Object error;
}

class _RawOrigin {
  const _RawOrigin({
    required this.rawQuerySeq,
    required this.channelIdentity,
    required this.runtimeEpoch,
    required this.invalidationSerial,
    required this.processorSeq,
    required this.source,
    required this.createdAt,
    required this.deadlineAt,
    this.familyKind,
    this.familyGeneration,
    this.familyDeadlineAt,
  });

  final int rawQuerySeq;
  final Object channelIdentity;
  final int runtimeEpoch;
  final int invalidationSerial;
  final int processorSeq;
  final QuerySource source;
  final Duration createdAt;
  final Duration deadlineAt;
  final _FamilyKind? familyKind;
  final int? familyGeneration;
  final Duration? familyDeadlineAt;
}

class _QueryWaiter {
  _QueryWaiter({
    required this.waiterSeq,
    required this.role,
    required this.source,
    required this.joinKind,
    this.familyKind,
    this.familyGeneration,
    this.familyDeadlineAt,
  });

  final int waiterSeq;
  final _WaiterRole role;
  final QuerySource source;
  final _JoinKind joinKind;
  final _FamilyKind? familyKind;
  final int? familyGeneration;
  final Duration? familyDeadlineAt;
  final Completer<QueryWaiterOutcome> completer = Completer<QueryWaiterOutcome>();
  bool finished = false;
  QueryWaiterOutcome? outcome;
}

class _QueryProcessor {
  _QueryProcessor({required this.seq, required this.rawQuerySeq, required this.origin});

  final int seq;
  final int rawQuerySeq;
  final _RawOrigin origin;
  final List<_QueryWaiter> waiters = <_QueryWaiter>[];
  bool processed = false;
}

class _RequestOp {
  _RequestOp({required this.serial, required this.requestId, required this.request, required this.packGeneration});

  final int serial;
  final int requestId;
  final ClipRequestValid request;
  final int packGeneration;
  String? earlyOutcome;
}

int _nextRuntimeEpoch = 0;

/// Core clip lifecycle coordinator for one runtime instance (one container).
class OverlayClipRuntime {
  OverlayClipRuntime(
    this._channel,
    this._authority, {
    required this.packReader,
    ClipTokenSequence? tokenSequence,
    ClipClock? clock,
    ClipTimerScheduler? timerScheduler,
    PetOverlayTimeoutRunner? timeoutRunner,
  }) : _tokenSequence = tokenSequence ?? ClipTokenSequence(),
       _clock = clock ?? SystemClipClock(),
       _timerScheduler = timerScheduler ?? const SystemClipTimerScheduler(),
       _injectedTimeoutRunner = timeoutRunner;

  final PetOverlayChannel _channel;
  final RunGenerationAuthority _authority;
  final PetPack? Function() packReader;
  final ClipTokenSequence _tokenSequence;
  final ClipClock _clock;
  final ClipTimerScheduler _timerScheduler;
  final PetOverlayTimeoutRunner? _injectedTimeoutRunner;
  final int _runtimeEpoch = ++_nextRuntimeEpoch;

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
  String? _lastDiagnostic;
  final List<String> _diagnosticJournal = <String>[];
  final List<String> _cleanupDiagnostics = <String>[];

  // ---- query identities ----
  int _processorSeq = 0;
  int _rawQuerySeq = 0;
  int _waiterSeq = 0;
  int _familySeq = 0;
  _QueryProcessor? _activeProcessor;

  // ---- families ----
  int _startupGen = 0;
  bool _startupFamilyActive = false;
  Duration? _startupEntryAt;
  Duration? _startupDeadlineAt;
  int _startupCadenceIndex = 0;
  int _reconcileGen = 0;
  bool _reconcileFamilyActive = false;
  int _reconcileCadenceIndex = 0;
  bool _suspectPending = false;
  bool _suspectQueryInFlight = false;

  // ---- timers ----
  int _timerSerial = 0;
  final Map<_TimerSlot, _TimerEntry> _timers = <_TimerSlot, _TimerEntry>{};

  // ---- budget ----
  Duration? _budgetRunningSince;

  // ---- counters (A5) ----
  int _cadenceTickCount = 0;
  int _queryWaiterEntryCount = 0;
  int _schedulerQueryAttemptCount = 0;
  int _runtimeSharedQueryCreates = 0;
  int _runtimeJoins = 0;
  int _channelWrapperCreates = 0;
  int _rawSlotCreates = 0;
  int _outboundCount = 0;
  int _skipCount = 0;
  int _externalCallerCount = 0;
  int _cacheHits = 0;
  final int _rawReuses = 0;
  int _lateRawDiscards = 0;
  int _suspectResendCount = 0;
  int _waiterFamilyDeadlines = 0;
  int _waiterFamilySuperseded = 0;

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

  @visibleForTesting
  Map<String, int> get queryCounters => Map<String, int>.unmodifiable({
    'cadenceTickCount': _cadenceTickCount,
    'queryWaiterEntryCount': _queryWaiterEntryCount,
    'schedulerQueryAttemptCount': _schedulerQueryAttemptCount,
    'runtimeSharedQueryCreates': _runtimeSharedQueryCreates,
    'runtimeJoins': _runtimeJoins,
    'channelWrapperCreates': _channelWrapperCreates,
    'rawSlotCreates': _rawSlotCreates,
    'outboundCount': _outboundCount,
    'skipCount': _skipCount,
    'externalCallerCount': _externalCallerCount,
    'cacheHits': _cacheHits,
    'rawReuses': _rawReuses,
    'lateRawDiscards': _lateRawDiscards,
    'suspectPending': _suspectPending ? 1 : 0,
    'suspectResendCount': _suspectResendCount,
    'waiterFamilyDeadlines': _waiterFamilyDeadlines,
    'waiterFamilySuperseded': _waiterFamilySuperseded,
  });

  @visibleForTesting
  List<String> get diagnosticJournal => List<String>.unmodifiable(_diagnosticJournal);

  @visibleForTesting
  List<String> get cleanupDiagnostics => List<String>.unmodifiable(_cleanupDiagnostics);

  @visibleForTesting
  int get timerSerial => _timerSerial;

  @visibleForTesting
  Set<String> get activeTimerSlots => Set<String>.unmodifiable(_timers.keys.map((s) => s.name));

  @visibleForTesting
  bool get hasActiveQueryProcessor => _activeProcessor != null;

  /// Creates one ordinary caller-origin ensure query for the S25b integration test.
  /// It deliberately goes through the production _createOrJoin path and changes
  /// no state-machine or family fields directly.
  @visibleForTesting
  Future<QueryWaiterOutcome>? createOrdinaryEnsureQueryForTesting() {
    final waiter = _createOrJoin(source: QuerySource.ensure, role: _WaiterRole.caller, joinKind: _JoinKind.create);
    return waiter?.completer.future;
  }

  void _diag(String value) {
    _lastDiagnostic = value;
    _diagnosticJournal.add(value);
  }

  void _journal(String value) {
    _diagnosticJournal.add(value);
  }

  void _recordCleanupError(String diagnostic) {
    _cleanupDiagnostics.add(diagnostic);
    _diagnosticJournal.add(diagnostic);
    _lastDiagnostic = diagnostic;
  }

  Future<T> _withTimeout<T>(Future<T> source, Duration timeout, FutureOr<T> Function() onTimeout) {
    final injected = _injectedTimeoutRunner;
    if (injected != null) return injected<T>(source, timeout, onTimeout);
    return petOverlayRunWithTimeout<T>(
      source,
      timeout,
      onTimeout,
      onDiagnostic: (diagnostic) => _recordCleanupError(diagnostic),
    );
  }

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
    _statusSubscription = _channel.statusChanges.listen((status) => applyStatus(status));
    _doneSubscription = _channel.clipDoneEvents.listen(handleDone);
    final serial = ++_initialQuerySerial;
    final query = _runInitialStatusQuery(serial);
    _initialQuery = query;
    unawaited(query);
  }

  Future<void> _runInitialStatusQuery(int serial) async {
    final waiter = _createOrJoin(source: QuerySource.initial, role: _WaiterRole.caller, joinKind: _JoinKind.create);
    if (waiter == null) return;
    try {
      final outcome = await waiter.completer.future;
      if (_disposed || serial != _initialQuerySerial) return;
      if (outcome.kind != QueryWaiterOutcomeKind.value) return;
    } catch (_) {
      // Initial status failure leaves latestStatus null; requests retry later.
    }
  }

  // ---- query acquisition / waiters ------------------------------------------------

  _QueryWaiter? _createOrJoin({
    required QuerySource source,
    required _WaiterRole role,
    required _JoinKind joinKind,
    _FamilyKind? familyKind,
    int? familyGeneration,
    Duration? familyDeadlineAt,
    Duration? nowOverride,
  }) {
    if (_disposed) return null;
    final active = _activeProcessor;
    if (active != null) {
      if (role == _WaiterRole.scheduler) {
        final famOk = _canSchedulerJoin(
          active,
          familyKind,
          familyGeneration,
          familyDeadlineAt,
          nowOverride: nowOverride,
        );
        if (!famOk) {
          _skipCount++;
          return null;
        }
        // Same-family scheduler waiter coalesces; no extra waiter/outbound/attempt.
        for (final w in active.waiters) {
          if (!w.finished &&
              w.role == _WaiterRole.scheduler &&
              w.familyKind == familyKind &&
              w.familyGeneration == familyGeneration) {
            if (source == QuerySource.startupTick || source == QuerySource.reconcileTick) {
              _skipCount++;
            }
            return null;
          }
        }
        return _addWaiter(
          active,
          role: role,
          source: source,
          joinKind: _JoinKind.joinByScheduler,
          familyKind: familyKind,
          familyGeneration: familyGeneration,
          familyDeadlineAt: familyDeadlineAt,
        );
      }
      return _addWaiter(active, role: role, source: source, joinKind: _JoinKind.joinByCaller);
    }

    // No active processor: check for a foreign/orphan raw slot in Channel.
    if (_channel.hasInFlightRawQuery) {
      if (role == _WaiterRole.scheduler) {
        _skipCount++;
      } else if (source != QuerySource.initial && source != QuerySource.ensure) {
        _skipCount++;
      }
      return null;
    }

    if (role == _WaiterRole.scheduler &&
        !_canStartSchedulerQuery(source, familyKind, familyGeneration, familyDeadlineAt, nowOverride: nowOverride)) {
      _skipCount++;
      return null;
    }

    return _createProcessorAndWaiter(
      source: source,
      role: role,
      joinKind: _JoinKind.create,
      familyKind: familyKind,
      familyGeneration: familyGeneration,
      familyDeadlineAt: familyDeadlineAt,
      createdAtOverride: nowOverride,
    );
  }

  bool _canSchedulerJoin(
    _QueryProcessor active,
    _FamilyKind? kind,
    int? gen,
    Duration? deadlineAt, {
    Duration? nowOverride,
  }) {
    if (kind == null || gen == null || deadlineAt == null) return false;
    final now = nowOverride ?? _clock.now();
    if (now >= deadlineAt) return false;
    if (!_isFamilyActive(kind, gen)) return false;
    final o = active.origin;
    if (o.familyKind != null && (o.familyKind != kind || o.familyGeneration != gen)) {
      return false;
    }
    return true;
  }

  bool _canStartSchedulerQuery(
    QuerySource source,
    _FamilyKind? kind,
    int? gen,
    Duration? deadlineAt, {
    Duration? nowOverride,
  }) {
    if (kind == null || gen == null || deadlineAt == null) return false;
    final now = nowOverride ?? _clock.now();
    if (now >= deadlineAt) return false;
    if (!_isFamilyActive(kind, gen)) return false;
    if (source == QuerySource.suspectImmediate) {
      final st = _state;
      if (st is! ActiveState || st.startConfirmed || !st.startSuspect) return false;
      return kind == _FamilyKind.startup;
    }
    return true;
  }

  bool _isFamilyActive(_FamilyKind kind, int gen) {
    if (_disposed) return false;
    if (kind == _FamilyKind.startup) {
      if (!_startupFamilyActive || _startupGen != gen) return false;
      final st = _state;
      return st is ActiveState && !st.startConfirmed;
    }
    if (!_reconcileFamilyActive || _reconcileGen != gen) return false;
    return _state is ReconciliationState;
  }

  _QueryWaiter? _addWaiter(
    _QueryProcessor processor, {
    required _WaiterRole role,
    required QuerySource source,
    required _JoinKind joinKind,
    _FamilyKind? familyKind,
    int? familyGeneration,
    Duration? familyDeadlineAt,
  }) {
    final waiter = _QueryWaiter(
      waiterSeq: ++_waiterSeq,
      role: role,
      source: source,
      joinKind: joinKind,
      familyKind: familyKind,
      familyGeneration: familyGeneration,
      familyDeadlineAt: familyDeadlineAt,
    );
    processor.waiters.add(waiter);
    _queryWaiterEntryCount++;
    if (joinKind != _JoinKind.create) _runtimeJoins++;
    if (role == _WaiterRole.scheduler) {
      unawaited(waiter.completer.future.then((outcome) => _recordSchedulerOutcome(waiter, outcome)));
    }
    return waiter;
  }

  void _recordSchedulerOutcome(_QueryWaiter waiter, QueryWaiterOutcome outcome) {
    switch (outcome.kind) {
      case QueryWaiterOutcomeKind.familyDeadline:
        _waiterFamilyDeadlines++;
        _journal('family_waiter_deadline:${waiter.familyKind?.name}:${waiter.familyGeneration}');
      case QueryWaiterOutcomeKind.familySuperseded:
        _waiterFamilySuperseded++;
        _journal('family_waiter_superseded:${waiter.familyKind?.name}:${waiter.familyGeneration}');
      case QueryWaiterOutcomeKind.value:
      case QueryWaiterOutcomeKind.callerTimeout:
      case QueryWaiterOutcomeKind.disposed:
        break;
    }
  }

  _QueryWaiter? _createProcessorAndWaiter({
    required QuerySource source,
    required _WaiterRole role,
    required _JoinKind joinKind,
    _FamilyKind? familyKind,
    int? familyGeneration,
    Duration? familyDeadlineAt,
    Duration? createdAtOverride,
  }) {
    final seq = ++_processorSeq;
    final rawSeq = ++_rawQuerySeq;
    final now = createdAtOverride ?? _clock.now();
    final origin = _RawOrigin(
      rawQuerySeq: rawSeq,
      channelIdentity: _channel,
      runtimeEpoch: _runtimeEpoch,
      invalidationSerial: _statusInvalidationSerial,
      processorSeq: seq,
      source: source,
      createdAt: now,
      deadlineAt: now + clipRawStatusTimeout,
      familyKind: role == _WaiterRole.scheduler ? familyKind : null,
      familyGeneration: role == _WaiterRole.scheduler ? familyGeneration : null,
      familyDeadlineAt: role == _WaiterRole.scheduler ? familyDeadlineAt : null,
    );
    final processor = _QueryProcessor(seq: seq, rawQuerySeq: rawSeq, origin: origin);
    _activeProcessor = processor;
    _runtimeSharedQueryCreates++;
    _channelWrapperCreates++;
    _rawSlotCreates++;
    _outboundCount++;
    if (role == _WaiterRole.scheduler) {
      _schedulerQueryAttemptCount++;
      if (source == QuerySource.suspectImmediate) _suspectResendCount++;
    }
    final waiter = _addWaiter(
      processor,
      role: role,
      source: source,
      joinKind: joinKind,
      familyKind: familyKind,
      familyGeneration: familyGeneration,
      familyDeadlineAt: familyDeadlineAt,
    );
    Future<PetOverlayStatus> raw;
    try {
      // Synchronous raw creation: Channel raw slot was observed empty immediately above.
      raw = _channel.statusWithTimeout();
    } catch (error, stack) {
      _completeProcessor(processor, error: error, stack: stack);
      return waiter;
    }
    raw.then<void>(
      (status) => _completeProcessor(processor, status: status),
      onError: (Object error, StackTrace stack) => _completeProcessor(processor, error: error, stack: stack),
    );
    return waiter;
  }

  Future<QueryWaiterOutcome> _waitCallerWaiter(_QueryWaiter waiter, {required Duration timeout}) {
    final future = waiter.completer.future;
    return _withTimeout<QueryWaiterOutcome>(future, timeout, () {
      final timeoutOutcome = QueryWaiterOutcome.callerTimeout();
      _finishWaiter(waiter, timeoutOutcome);
      return timeoutOutcome;
    });
  }

  void _finishWaiter(_QueryWaiter waiter, QueryWaiterOutcome outcome) {
    if (waiter.finished) return;
    waiter.finished = true;
    waiter.outcome = outcome;
    if (!waiter.completer.isCompleted) waiter.completer.complete(outcome);
  }

  // ---- processor completion / gates -----------------------------------------------

  void _completeProcessor(_QueryProcessor processor, {PetOverlayStatus? status, Object? error, StackTrace? stack}) {
    if (processor.processed) return;
    processor.processed = true;
    if (_disposed) {
      _finishProcessorWaiters(processor, (w) => QueryWaiterOutcome.disposed());
      if (identical(_activeProcessor, processor)) _activeProcessor = null;
      return;
    }
    Duration now;
    try {
      now = _clock.now();
    } catch (clockError) {
      if (identical(_activeProcessor, processor)) _activeProcessor = null;
      final failed = ProcessedQueryResult.chainError('completion_clock_error');
      _journal(
        'chain_error:completion_clock_before:${clockError.runtimeType}:p${processor.seq}/r${processor.rawQuerySeq}',
      );
      _finishProcessorWaiters(processor, (waiter) => QueryWaiterOutcome.value(failed));
      return;
    }
    final authorizedFamilyWaiters = <_QueryWaiter>{};
    ProcessedQueryResult result;
    final origin = processor.origin;

    // Seven gates in priority order (global processor writeback).
    if (origin.runtimeEpoch != _runtimeEpoch || !identical(origin.channelIdentity, _channel)) {
      result = ProcessedQueryResult.rejected(StatusApplyResult.rejectedStale, reason: 'runtime_epoch');
      _lateRawDiscards++;
      _journal('query_rejected:runtime_epoch:p${processor.seq}/r${origin.rawQuerySeq}/${origin.source.name}');
    } else if (origin.invalidationSerial != _statusInvalidationSerial) {
      result = ProcessedQueryResult.rejected(StatusApplyResult.rejectedStale, reason: 'invalidated');
      _lateRawDiscards++;
      _journal('query_rejected:invalidated:p${processor.seq}/r${origin.rawQuerySeq}/${origin.source.name}');
    } else if (processor.seq != _processorSeq || origin.rawQuerySeq != _rawQuerySeq) {
      result = ProcessedQueryResult.rejected(StatusApplyResult.rejectedStale, reason: 'superseded');
      _lateRawDiscards++;
      _journal('query_rejected:superseded:p${processor.seq}/r${origin.rawQuerySeq}/${origin.source.name}');
    } else if (now >= origin.deadlineAt) {
      result = ProcessedQueryResult.deadline();
      _lateRawDiscards++;
      _journal('query_deadline:p${processor.seq}/r${origin.rawQuerySeq}/${origin.source.name}');
    } else if (origin.familyDeadlineAt != null && now >= origin.familyDeadlineAt!) {
      result = ProcessedQueryResult.deadline();
      _lateRawDiscards++;
      _journal('query_family_deadline:p${processor.seq}/r${origin.rawQuerySeq}/${origin.source.name}');
    } else if (error != null) {
      final code = error is PlatformException ? error.code : 'channel_error';
      result = ProcessedQueryResult.queryFailed(code);
      _journal('query_failed:$code:p${processor.seq}/r${origin.rawQuerySeq}/${origin.source.name}');
    } else if (status == null) {
      result = ProcessedQueryResult.queryFailed('status_null');
      _journal('query_failed:status_null:p${processor.seq}/r${origin.rawQuerySeq}/${origin.source.name}');
    } else if (!status.native) {
      if (now >= origin.deadlineAt) {
        result = ProcessedQueryResult.deadline();
        _lateRawDiscards++;
        _journal('query_deadline:p${processor.seq}/r${origin.rawQuerySeq}/${origin.source.name}');
      } else {
        result = ProcessedQueryResult.queryFailed('status_unavailable');
        _journal('query_failed:status_unavailable:p${processor.seq}/r${origin.rawQuerySeq}/${origin.source.name}');
      }
    } else {
      final allowFamily = _processorAllowsFamilyTransitions(processor, now);
      if (allowFamily) {
        for (final waiter in processor.waiters) {
          if (waiter.role == _WaiterRole.scheduler &&
              waiter.familyDeadlineAt != null &&
              now < waiter.familyDeadlineAt! &&
              _isFamilyWaiterCurrent(waiter)) {
            authorizedFamilyWaiters.add(waiter);
          }
        }
      }
      result = _applyQueryStatus(processor, status, allowFamily: allowFamily);
    }

    if (identical(_activeProcessor, processor)) _activeProcessor = null;

    var nowAfter = now;
    var completionClockFailed = false;
    try {
      nowAfter = _clock.now();
    } catch (clockError) {
      completionClockFailed = true;
      _journal(
        'chain_error:completion_clock_after:${clockError.runtimeType}:p${processor.seq}/r${processor.rawQuerySeq}',
      );
    }
    _finishProcessorWaiters(processor, (waiter) {
      if (waiter.role == _WaiterRole.caller) {
        return QueryWaiterOutcome.value(result);
      }
      if (waiter.familyDeadlineAt != null && (completionClockFailed || nowAfter >= waiter.familyDeadlineAt!)) {
        return QueryWaiterOutcome.familyDeadline();
      }
      // A valid continuation consumed by a successful state transition is a value,
      // not a superseded family waiter. Family invalidation before apply still skips it.
      if (authorizedFamilyWaiters.contains(waiter) &&
          (result.kind == ProcessedQueryKind.applied || result.kind == ProcessedQueryKind.stateChanged)) {
        return QueryWaiterOutcome.value(result);
      }
      if (!_isFamilyWaiterCurrent(waiter)) {
        return QueryWaiterOutcome.familySuperseded();
      }
      return QueryWaiterOutcome.value(result);
    });
  }

  bool _isFamilyWaiterCurrent(_QueryWaiter waiter) {
    final kind = waiter.familyKind;
    final gen = waiter.familyGeneration;
    if (kind == null || gen == null) return false;
    return _isFamilyActive(kind, gen);
  }

  void _finishProcessorWaiters(_QueryProcessor processor, QueryWaiterOutcome Function(_QueryWaiter) outcome) {
    final waiters = List<_QueryWaiter>.from(processor.waiters);
    processor.waiters.clear();
    for (final waiter in waiters) {
      _finishWaiter(waiter, outcome(waiter));
    }
  }

  bool _processorAllowsFamilyTransitions(_QueryProcessor processor, Duration now) {
    final origin = processor.origin;
    if (origin.familyKind != null) {
      if (origin.familyDeadlineAt == null || now >= origin.familyDeadlineAt!) return false;
      if (!_isFamilyActive(origin.familyKind!, origin.familyGeneration!)) return false;
      return true;
    }
    final schedulerWaiters = processor.waiters.where((w) => w.role == _WaiterRole.scheduler).toList();
    if (schedulerWaiters.isEmpty) return true;
    for (final waiter in schedulerWaiters) {
      final deadline = waiter.familyDeadlineAt;
      if (deadline != null && now < deadline && _isFamilyWaiterCurrent(waiter)) return true;
    }
    return false;
  }

  ProcessedQueryResult _applyQueryStatus(
    _QueryProcessor processor,
    PetOverlayStatus status, {
    required bool allowFamily,
  }) {
    try {
      final applied = _applyStatusInternal(
        status,
        fromQuery: true,
        source: processor.origin.source,
        allowFamilyTransitions: allowFamily,
      );
      return switch (applied) {
        StatusApplyResult.accepted || StatusApplyResult.reconfirmed => ProcessedQueryResult.applied(applied),
        StatusApplyResult.failClosedMissing ||
        StatusApplyResult.terminalSaturated => ProcessedQueryResult.stateChanged(applied),
        StatusApplyResult.rejectedStale ||
        StatusApplyResult.rejectedConflict ||
        StatusApplyResult.rejectedEpochRegression ||
        StatusApplyResult.ignoredDuplicate => ProcessedQueryResult.rejected(applied),
      };
    } catch (error) {
      _journal(
        'chain_error:apply_exception:${error.runtimeType}:p${processor.seq}/r${processor.rawQuerySeq}/${processor.origin.source.name}',
      );
      return ProcessedQueryResult.chainError('apply_exception');
    }
  }

  Future<bool> _ensureStatus() async {
    final current = _latestStatus;
    if (_statusAuthorized && current != null && current.hasClipStatusFields && !_isTerminal(current)) {
      _cacheHits++;
      return true;
    }
    final waiter = _createOrJoin(
      source: QuerySource.ensure,
      role: _WaiterRole.caller,
      joinKind: _JoinKind.joinByCaller,
    );
    if (waiter == null) return false;
    QueryWaiterOutcome outcome;
    try {
      outcome = await _waitCallerWaiter(waiter, timeout: clipEnsureStatusTimeout);
    } catch (_) {
      return false;
    }
    if (_disposed) return false;
    if (outcome.kind != QueryWaiterOutcomeKind.value) return false;
    final latest = _latestStatus;
    return _statusAuthorized && latest != null && latest.hasClipStatusFields && !_isTerminal(latest);
  }

  /// Three-way request classification (stale / new candidate / unproven)
  /// followed by status check and strategy validation.
  Future<ClipReply> handleRequest(ClipRequestMessage message) async {
    if (_disposed) return const ClipReject();
    _externalCallerCount++;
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
      _diag('invalid_clip_request');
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
      if (!_armTtlTimer(provisional)) {
        return const ClipReject();
      }
      _diag('clip_grant_created');
      return ClipGrant(identity);
    } catch (_) {
      if (_isCurrent(op)) {
        _rejectCurrentOp(op, 'clip_request_failed');
        throw PlatformException(code: 'clip_request_failed');
      }
      return const ClipReject();
    }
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
    _diag(diagnostic);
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
        _promoteToActiveUnconfirmed(
          requestId: state.requestId,
          identity: state.identity,
          durationMs: state.durationMs,
          budgetMs: state.budgetMs,
          baselineVersion: state.baselineVersion,
          diagnostic: null,
        );
      } else {
        _clearStateAndTimers(diagnostic: 'settled_fallback');
      }
      return;
    }
    if (state is ReconciliationState && state.requestId == settled.requestId) {
      if (settled.outcome == ClipSettledOutcome.started) {
        _promoteToActiveUnconfirmed(
          requestId: state.requestId,
          identity: state.identity,
          durationMs: state.durationMs,
          budgetMs: state.budgetMs,
          baselineVersion: state.baselineVersion,
          diagnostic: 'clip_settle_after_ttl',
        );
      } else {
        _clearStateAndTimers(diagnostic: 'clip_reconcile_settled_fallback');
      }
      return;
    }
    if (state is ActiveState && state.requestId == settled.requestId) {
      if (settled.outcome == ClipSettledOutcome.fallback) {
        _clearStateAndTimers(diagnostic: 'native_clip_settled_fallback');
      }
      return; // repeated started is idempotent
    }
  }

  void _promoteToActiveUnconfirmed({
    required int requestId,
    required ClipIdentity identity,
    required int durationMs,
    required int budgetMs,
    int? baselineVersion,
    required String? diagnostic,
  }) {
    final now = _clock.now();
    final baseline = _lastAppliedVersion ?? baselineVersion ?? 0;
    final active = ActiveState(
      requestId: requestId,
      identity: identity,
      durationMs: durationMs,
      budgetMs: budgetMs,
      startConfirmed: false,
      startBaselineVersion: baseline,
      createdAt: now,
      startSuspect: false,
      remainingMs: budgetMs,
    );
    _state = active;
    _budgetRunningSince = null;
    _reconcileFamilyActive = false;
    _suspectPending = false;
    _suspectQueryInFlight = false;
    final gen = ++_familySeq;
    _startupGen = gen;
    _startupFamilyActive = true;
    _startupEntryAt = now;
    _startupDeadlineAt = now + clipStartupMax;
    _startupCadenceIndex = 0;
    if (diagnostic != null) _diag(diagnostic);

    final failures = _mutateTimers(
      remove: {
        _TimerSlot.provisionalTtl,
        _TimerSlot.reconcileCadence,
        _TimerSlot.reconcileHardDeadline,
        _TimerSlot.activeBudget,
      },
      additions: [
        _TimerEntry(
          slot: _TimerSlot.startupCadence,
          dueAt: now + clipStartupFirstCheck,
          action: () => _onStartupCadence(gen, requestId, identity, now + clipStartupMax),
        ),
        _TimerEntry(
          slot: _TimerSlot.startupHardDeadline,
          dueAt: now + clipStartupMax,
          action: () => _onStartupHardDeadline(gen, requestId, identity),
        ),
      ],
    );
    _handleStartupTimerFailures(failures);
  }

  void _handleStartupTimerFailures(List<_TimerFailure> failures) {
    for (final failure in failures) {
      if (failure.slot == _TimerSlot.startupHardDeadline) {
        _clearStateAndTimers(diagnostic: 'startup_deadline_schedule_failed');
        return;
      }
    }
    for (final failure in failures) {
      if (failure.slot == _TimerSlot.startupCadence) {
        _diag('startup_cadence_schedule_failed');
      }
    }
  }

  void _handleReconcileTimerFailures(List<_TimerFailure> failures) {
    for (final failure in failures) {
      if (failure.slot == _TimerSlot.reconcileHardDeadline) {
        _clearStateAndTimers(diagnostic: 'reconcile_deadline_schedule_failed');
        return;
      }
    }
    for (final failure in failures) {
      if (failure.slot == _TimerSlot.reconcileCadence) {
        _diag('reconcile_cadence_schedule_failed');
      }
    }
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
    final diagnostic = state is ReconciliationState ? 'clip_reconcile_done' : 'clip_done_${done.reason.name}';
    _clearStateAndTimers(diagnostic: diagnostic);
  }

  /// Applies a parsed status snapshot (event or query result) and returns the typed result.
  StatusApplyResult applyStatus(PetOverlayStatus status, {bool fromQuery = false}) {
    if (_disposed) return StatusApplyResult.rejectedStale;
    return _applyStatusInternal(status, fromQuery: fromQuery, source: null);
  }

  StatusApplyResult _applyStatusInternal(
    PetOverlayStatus status, {
    required bool fromQuery,
    QuerySource? source,
    bool allowFamilyTransitions = true,
  }) {
    if (_disposed) return StatusApplyResult.rejectedStale;
    if (_saturated) return StatusApplyResult.rejectedStale;

    // Compute phase: cache all snapshot fields and comparisons before the first
    // state mutation. A getter/equality failure therefore cannot half-apply status.
    final hasClipStatusFields = status.hasClipStatusFields;
    if (!hasClipStatusFields) {
      _legacyStatus = status;
      _statusAuthorized = false;
      _latestStatus = null;
      _statusInvalidationSerial++;
      _currentOp = null;
      _clearStateAndTimers(diagnostic: 'status_fields_missing');
      return StatusApplyResult.failClosedMissing;
    }

    final statusVersion = status.statusVersion;
    final windowEpoch = status.windowEpoch;
    final windowAttached = status.windowAttached;
    final companionRendering = status.companionRendering;
    final activeClipToken = status.activeClipToken;
    final clipClockRunning = status.clipClockRunning;
    final terminal = statusVersion == clipCounterMax || windowEpoch == clipCounterMax;

    if (terminal) {
      _saturated = true;
      _lastAppliedVersion = clipCounterMax;
      _lastWindowEpoch = windowEpoch;
      _latestStatus = status;
      _lastAcceptedStatus = status;
      _currentOp = null;
      _clearStateAndTimers(diagnostic: statusVersion == clipCounterMax ? 'status_saturated' : 'window_epoch_saturated');
      return StatusApplyResult.terminalSaturated;
    }

    final applied = _lastAppliedVersion;
    if (applied != null) {
      if (statusVersion < applied) return StatusApplyResult.rejectedStale;
      if (statusVersion == applied) {
        final sameContent = _lastAcceptedStatus == status;
        if (!sameContent) {
          _diag('status_version_conflict');
          return StatusApplyResult.rejectedConflict;
        }
        if (fromQuery && allowFamilyTransitions) {
          final current = _state;
          if (current is ActiveState &&
              !current.startConfirmed &&
              statusVersion > current.startBaselineVersion &&
              activeClipToken != current.identity.clipToken) {
            _clearStateAndTimers(diagnostic: 'native_clip_not_started');
            return StatusApplyResult.accepted;
          }
          if (!_statusAuthorized) {
            _latestStatus = status;
            _statusAuthorized = true;
            _diag('status_reconfirmed');
            return StatusApplyResult.reconfirmed;
          }
        }
        if (_statusAuthorized && _latestStatus == status) return StatusApplyResult.ignoredDuplicate;
        return StatusApplyResult.ignoredDuplicate;
      }
    }

    final epoch = _lastWindowEpoch;
    if (epoch != null && windowEpoch < epoch) {
      _diag('window_epoch_regression');
      return StatusApplyResult.rejectedEpochRegression;
    }

    // This clock read is the final apply-owned compute operation before writes.
    final Duration? applyNow = windowAttached && !companionRendering ? _clock.now() : null;
    final clockRunning = windowAttached && clipClockRunning && !companionRendering;

    // Commit phase begins only after every status getter, comparison and clock read above succeeds.
    if (epoch != null && windowEpoch > epoch) {
      _clearStateAndTimers();
      _diag('window_epoch_changed');
    }
    _lastAppliedVersion = statusVersion;
    _lastWindowEpoch = windowEpoch;
    _latestStatus = status;
    _lastAcceptedStatus = status;
    _statusAuthorized = true;

    if (!windowAttached) {
      _clearStateAndTimers(diagnostic: 'window_detached');
      return StatusApplyResult.accepted;
    }
    if (companionRendering) {
      _clearStateAndTimers(diagnostic: 'companion_takeover');
      return StatusApplyResult.accepted;
    }

    final now = applyNow!;
    if (!allowFamilyTransitions) return StatusApplyResult.accepted;
    final state = _state;
    if (state is ProvisionalState) {
      if (activeClipToken == state.identity.clipToken) {
        _activateConfirmed(
          requestId: state.requestId,
          identity: state.identity,
          durationMs: state.durationMs,
          budgetMs: state.budgetMs,
          startBaselineVersion: statusVersion,
          clockRunning: clockRunning,
          diagnostic: 'clip_grant_confirmed_by_status',
          now: now,
        );
      }
    } else if (state is ActiveState) {
      if (state.startConfirmed) {
        if (activeClipToken != state.identity.clipToken) {
          _clearStateAndTimers(diagnostic: 'native_clip_cleared');
        } else {
          _syncActiveBudget(state, now, clockRunning: clockRunning);
        }
      } else if (statusVersion > state.startBaselineVersion) {
        if (activeClipToken == state.identity.clipToken) {
          _confirmStartupActive(state, now, clockRunning: clockRunning);
        } else if (fromQuery) {
          _clearStateAndTimers(diagnostic: 'native_clip_not_started');
        } else {
          _state = state.copyWith(startSuspect: true);
          _suspectPending = true;
          _diag('clip_start_suspect');
          _maybeStartSuspectQuery(nowOverride: now);
        }
      }
    } else if (state is ReconciliationState) {
      final baseline = state.baselineVersion;
      final newer = baseline == null || statusVersion > baseline;
      if (newer) {
        if (activeClipToken == state.identity.clipToken) {
          _activateConfirmed(
            requestId: state.requestId,
            identity: state.identity,
            durationMs: state.durationMs,
            budgetMs: state.budgetMs,
            startBaselineVersion: statusVersion,
            clockRunning: clockRunning,
            diagnostic: 'clip_reconcile_adopted',
            now: now,
          );
        } else {
          _clearStateAndTimers(diagnostic: 'clip_reconcile_absent');
        }
      }
    }
    return StatusApplyResult.accepted;
  }

  void _confirmStartupActive(ActiveState state, Duration now, {required bool clockRunning}) {
    final confirmed = state.copyWith(startConfirmed: true, startSuspect: false, remainingMs: state.budgetMs);
    _state = confirmed;
    _budgetRunningSince = null;
    _startupFamilyActive = false;
    _suspectPending = false;
    _suspectQueryInFlight = false;
    _diag('clip_start_confirmed');
    final additions = <_TimerEntry>[];
    if (clockRunning) {
      additions.add(
        _TimerEntry(
          slot: _TimerSlot.activeBudget,
          dueAt: now + Duration(milliseconds: confirmed.remainingMs),
          action: () => _onBudgetTimer(confirmed.requestId, confirmed.identity),
        ),
      );
    }
    final failures = _mutateTimers(
      remove: {_TimerSlot.startupCadence, _TimerSlot.startupHardDeadline},
      additions: additions,
      nowOverride: now,
    );
    var budgetFailed = false;
    for (final failure in failures) {
      if (failure.slot == _TimerSlot.activeBudget) budgetFailed = true;
    }
    if (budgetFailed) {
      _expireLocally('budget_schedule_failed');
      return;
    }
    if (clockRunning) _budgetRunningSince = now;
  }

  void _activateConfirmed({
    required int requestId,
    required ClipIdentity identity,
    required int durationMs,
    required int budgetMs,
    required int startBaselineVersion,
    required bool clockRunning,
    required String diagnostic,
    required Duration now,
  }) {
    final active = ActiveState(
      requestId: requestId,
      identity: identity,
      durationMs: durationMs,
      budgetMs: budgetMs,
      startConfirmed: true,
      startBaselineVersion: startBaselineVersion,
      createdAt: now,
      startSuspect: false,
      remainingMs: budgetMs,
    );
    _state = active;
    _budgetRunningSince = null;
    _startupFamilyActive = false;
    _reconcileFamilyActive = false;
    _suspectPending = false;
    _suspectQueryInFlight = false;
    _diag(diagnostic);
    final additions = <_TimerEntry>[];
    if (clockRunning) {
      additions.add(
        _TimerEntry(
          slot: _TimerSlot.activeBudget,
          dueAt: now + Duration(milliseconds: budgetMs),
          action: () => _onBudgetTimer(requestId, identity),
        ),
      );
    }
    final failures = _mutateTimers(
      remove: {
        _TimerSlot.provisionalTtl,
        _TimerSlot.reconcileCadence,
        _TimerSlot.reconcileHardDeadline,
        _TimerSlot.startupCadence,
        _TimerSlot.startupHardDeadline,
      },
      additions: additions,
      nowOverride: now,
    );
    var budgetFailed = false;
    for (final failure in failures) {
      if (failure.slot == _TimerSlot.activeBudget) budgetFailed = true;
    }
    if (budgetFailed) {
      _expireLocally('budget_schedule_failed');
      return;
    }
    if (clockRunning) _budgetRunningSince = now;
  }

  void _syncActiveBudget(ActiveState active, Duration now, {required bool clockRunning}) {
    final running = clockRunning;
    if (running) {
      if (_budgetRunningSince == null) {
        if (active.remainingMs <= 0) {
          _expireLocally('clip_budget_expired');
          return;
        }
        _budgetRunningSince = now;
        final failures = _mutateTimers(
          remove: {_TimerSlot.activeBudget},
          additions: [
            _TimerEntry(
              slot: _TimerSlot.activeBudget,
              dueAt: now + Duration(milliseconds: active.remainingMs),
              action: () => _onBudgetTimer(active.requestId, active.identity),
            ),
          ],
          nowOverride: now,
        );
        for (final failure in failures) {
          if (failure.slot == _TimerSlot.activeBudget) {
            _expireLocally('budget_schedule_failed');
            return;
          }
        }
      }
      return;
    }
    if (_budgetRunningSince != null) {
      final elapsed = now - _budgetRunningSince!;
      final remaining = (active.remainingMs - elapsed.inMilliseconds).clamp(0, active.budgetMs);
      _budgetRunningSince = null;
      if (remaining <= 0) {
        _expireLocally('clip_budget_expired');
        return;
      }
      _state = active.copyWith(remainingMs: remaining);
      _mutateTimers(remove: {_TimerSlot.activeBudget}, nowOverride: now);
    }
  }

  void _onBudgetTimer(int requestId, ClipIdentity identity) {
    if (_disposed) return;
    final state = _state;
    if (state is! ActiveState || state.requestId != requestId || state.identity != identity || !state.startConfirmed) {
      return;
    }
    final since = _budgetRunningSince;
    if (since == null) return;
    final now = _clock.now();
    final elapsed = now - since;
    if (elapsed.inMilliseconds >= state.remainingMs) {
      _expireLocally('clip_budget_expired');
      return;
    }
    // Early wake-up: keep the remaining absolute duration.
    final remaining = state.remainingMs - elapsed.inMilliseconds;
    _state = state.copyWith(remainingMs: remaining);
    _budgetRunningSince = now;
    final failures = _mutateTimers(
      remove: {_TimerSlot.activeBudget},
      additions: [
        _TimerEntry(
          slot: _TimerSlot.activeBudget,
          dueAt: now + Duration(milliseconds: remaining),
          action: () => _onBudgetTimer(requestId, identity),
        ),
      ],
    );
    for (final failure in failures) {
      if (failure.slot == _TimerSlot.activeBudget) {
        _expireLocally('budget_schedule_failed');
        return;
      }
    }
  }

  void _expireLocally(String diagnostic) {
    _clearStateAndTimers(diagnostic: diagnostic);
  }

  void _maybeStartSuspectQuery({Duration? nowOverride}) {
    if (_disposed) return;
    final state = _state;
    if (state is! ActiveState || state.startConfirmed || !state.startSuspect) return;
    if (!_startupFamilyActive) return;
    final kind = _FamilyKind.startup;
    final gen = _startupGen;
    final deadline = _startupDeadlineAt;
    if (deadline == null) return;
    final now = nowOverride ?? _clock.now();
    if (now >= deadline) return;
    if (_suspectQueryInFlight) {
      // A suspect query is already tracked for this episode; cadence may coalesce.
      final active = _activeProcessor;
      if (active == null) {
        _suspectQueryInFlight = false;
      } else {
        return;
      }
    }
    final waiter = _createOrJoin(
      source: QuerySource.suspectImmediate,
      role: _WaiterRole.scheduler,
      joinKind: _JoinKind.joinByScheduler,
      familyKind: kind,
      familyGeneration: gen,
      familyDeadlineAt: deadline,
      nowOverride: now,
    );
    if (waiter != null) {
      _suspectQueryInFlight = true;
      _suspectPending = true;
    } else if (_activeProcessor == null && !_channel.hasInFlightRawQuery) {
      // policy prevented creation (e.g. deadline reached); keep suspect until cadence/hard exit
    }
  }

  // ---- timer registry (shared _timerSerial, absolute dueAt) ------------------------

  int _slotOrder(_TimerSlot slot) => switch (slot) {
    _TimerSlot.reconcileHardDeadline => 0,
    _TimerSlot.startupHardDeadline => 1,
    _TimerSlot.reconcileCadence => 2,
    _TimerSlot.startupCadence => 3,
    _TimerSlot.provisionalTtl => 4,
    _TimerSlot.activeBudget => 5,
    _TimerSlot.health => 6,
  };

  void _cancelHandle(ClipTimerHandle handle) {
    try {
      handle.cancel();
    } catch (_) {
      _recordCleanupError('timer_cancel_error');
    }
  }

  /// One logical timer-set transaction: bump the global serial once, detach old
  /// handles, rebuild all live entries with original absolute dueAt (hard
  /// deadlines first), then cancel the detached old handles best-effort.
  List<_TimerFailure> _mutateTimers({
    Set<_TimerSlot> remove = const <_TimerSlot>{},
    List<_TimerEntry> additions = const <_TimerEntry>[],
    Duration? nowOverride,
  }) {
    final prospective = Map<_TimerSlot, _TimerEntry>.of(_timers);
    for (final slot in remove) {
      prospective.remove(slot);
    }
    for (final entry in additions) {
      prospective[entry.slot] = entry;
    }
    final entries = prospective.values.toList()..sort((a, b) => _slotOrder(a.slot).compareTo(_slotOrder(b.slot)));

    // Pre-read one clock sample per timer, preserving the previous relative
    // scheduling semantics while guaranteeing no clock can throw after mutation.
    final delays = <Duration>[];
    for (final entry in entries) {
      final timerNow = nowOverride ?? _clock.now();
      delays.add(entry.dueAt - timerNow);
    }

    final serial = ++_timerSerial;
    final oldHandles = <ClipTimerHandle>[];
    for (final entry in _timers.values) {
      final handle = entry.handle;
      if (handle != null) oldHandles.add(handle);
      entry.handle = null;
    }
    for (final slot in remove) {
      _timers.remove(slot);
    }
    for (final entry in additions) {
      _timers[entry.slot] = entry;
    }
    // Cancel detached handles after serial bump and logical removal; failures are diagnostics.
    for (final handle in oldHandles) {
      _cancelHandle(handle);
    }
    final failures = <_TimerFailure>[];
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final delay = delays[i];
      try {
        entry.handle = _timerScheduler.schedule(
          delay.isNegative ? Duration.zero : delay,
          () => _onTimerFire(serial, entry),
        );
      } catch (error) {
        _timers.remove(entry.slot);
        entry.handle = null;
        failures.add(_TimerFailure(entry.slot, error));
      }
    }
    return failures;
  }

  void _onTimerFire(int capturedSerial, _TimerEntry entry) {
    if (_disposed || capturedSerial != _timerSerial) return;
    if (!identical(_timers[entry.slot], entry)) return;
    _timers.remove(entry.slot);
    entry.handle = null;
    entry.action();
  }

  List<ClipTimerHandle> _detachAllTimers() {
    _timerSerial++;
    final handles = <ClipTimerHandle>[];
    for (final entry in _timers.values) {
      final handle = entry.handle;
      if (handle != null) handles.add(handle);
      entry.handle = null;
    }
    _timers.clear();
    return handles;
  }

  void _clearStateAndTimers({
    String? diagnostic,
    OverlayClipState nextState = const NoGrantState(),
    bool clearOp = false,
  }) {
    final handles = _detachAllTimers();
    _invalidateFamilies();
    if (clearOp) _currentOp = null;
    if (!_disposed) _state = nextState;
    if (diagnostic != null) _diag(diagnostic);
    for (final handle in handles) {
      _cancelHandle(handle);
    }
  }

  void _invalidateFamilies() {
    _startupFamilyActive = false;
    _reconcileFamilyActive = false;
    _suspectPending = false;
    _suspectQueryInFlight = false;
    _budgetRunningSince = null;
  }

  // ---- TTL / Reconciliation ---------------------------------------------------------

  bool _armTtlTimer(ProvisionalState provisional) {
    _reconcileFamilyActive = false;
    _startupFamilyActive = false;
    _budgetRunningSince = null;
    final gen = ++_familySeq;
    final failures = _mutateTimers(
      remove: {
        _TimerSlot.provisionalTtl,
        _TimerSlot.reconcileCadence,
        _TimerSlot.reconcileHardDeadline,
        _TimerSlot.startupCadence,
        _TimerSlot.startupHardDeadline,
        _TimerSlot.activeBudget,
      },
      additions: [
        _TimerEntry(
          slot: _TimerSlot.provisionalTtl,
          dueAt: _clock.now() + clipGrantConfirmTtl,
          action: () => _onTtlExpired(gen, provisional.requestId, provisional.identity),
        ),
      ],
    );
    for (final failure in failures) {
      if (failure.slot == _TimerSlot.provisionalTtl) {
        _clearStateAndTimers(diagnostic: 'ttl_schedule_failed');
        return false;
      }
    }
    return true;
  }

  void _onTtlExpired(int gen, int requestId, ClipIdentity identity) {
    if (_disposed) return;
    final current = _state;
    if (current is! ProvisionalState || current.requestId != requestId || current.identity != identity || _saturated) {
      return;
    }
    _enterReconciliation(current);
  }

  void _enterReconciliation(ProvisionalState provisional) {
    final now = _clock.now();
    final baseline = _lastAppliedVersion ?? provisional.baselineVersion;
    final reconcile = ReconciliationState(
      requestId: provisional.requestId,
      identity: provisional.identity,
      durationMs: provisional.durationMs,
      budgetMs: provisional.budgetMs,
      baselineVersion: baseline,
      createdAt: now,
    );
    _state = reconcile;
    _budgetRunningSince = null;
    _startupFamilyActive = false;
    _suspectPending = false;
    _suspectQueryInFlight = false;
    final gen = ++_familySeq;
    _reconcileGen = gen;
    _reconcileFamilyActive = true;
    _reconcileCadenceIndex = 0;
    _diag('clip_reconcile_started');
    final failures = _mutateTimers(
      remove: {
        _TimerSlot.provisionalTtl,
        _TimerSlot.startupCadence,
        _TimerSlot.startupHardDeadline,
        _TimerSlot.activeBudget,
        _TimerSlot.reconcileCadence,
        _TimerSlot.reconcileHardDeadline,
      },
      additions: [
        _TimerEntry(
          slot: _TimerSlot.reconcileCadence,
          dueAt: now,
          action: () =>
              _onReconcileCadence(gen, reconcile.requestId, reconcile.identity, now, now + clipReconcileWindow),
        ),
        _TimerEntry(
          slot: _TimerSlot.reconcileHardDeadline,
          dueAt: now + clipReconcileWindow,
          action: () => _onReconcileHardDeadline(gen, reconcile.requestId, reconcile.identity),
        ),
      ],
    );
    _handleReconcileTimerFailures(failures);
  }

  void _onReconcileCadence(int gen, int requestId, ClipIdentity identity, Duration entryAt, Duration deadlineAt) {
    if (_disposed) return;
    if (!_reconcileFamilyActive || _reconcileGen != gen) return;
    final state = _state;
    if (state is! ReconciliationState || state.requestId != requestId || state.identity != identity) return;
    final now = _clock.now();
    if (now >= deadlineAt) return;
    _cadenceTickCount++;
    final index = _reconcileCadenceIndex;
    _reconcileCadenceIndex = index + 1;
    if (index + 1 < 4) {
      final nextDue = entryAt + clipReconcileQueryInterval * (index + 1);
      final failures = _mutateTimers(
        additions: [
          _TimerEntry(
            slot: _TimerSlot.reconcileCadence,
            dueAt: nextDue,
            action: () => _onReconcileCadence(gen, requestId, identity, entryAt, deadlineAt),
          ),
        ],
      );
      for (final failure in failures) {
        if (failure.slot == _TimerSlot.reconcileHardDeadline) {
          _clearStateAndTimers(diagnostic: 'reconcile_deadline_schedule_failed');
          return;
        }
      }
      for (final failure in failures) {
        if (failure.slot == _TimerSlot.reconcileCadence) {
          _diag('reconcile_cadence_schedule_failed');
        }
      }
    }
    _createOrJoin(
      source: QuerySource.reconcileTick,
      role: _WaiterRole.scheduler,
      joinKind: _JoinKind.joinByScheduler,
      familyKind: _FamilyKind.reconcile,
      familyGeneration: gen,
      familyDeadlineAt: deadlineAt,
    );
  }

  void _onReconcileHardDeadline(int gen, int requestId, ClipIdentity identity) {
    if (_disposed) return;
    if (!_reconcileFamilyActive || _reconcileGen != gen) return;
    final state = _state;
    if (state is! ReconciliationState || state.requestId != requestId || state.identity != identity) return;
    _clearStateAndTimers(diagnostic: 'clip_reconcile_expired');
  }

  // ---- startup confirmation ---------------------------------------------------------

  void _onStartupCadence(int gen, int requestId, ClipIdentity identity, Duration deadlineAt) {
    if (_disposed) return;
    if (!_startupFamilyActive || _startupGen != gen) return;
    final state = _state;
    if (state is! ActiveState || state.startConfirmed || state.requestId != requestId || state.identity != identity) {
      return;
    }
    final now = _clock.now();
    if (now >= deadlineAt) return;
    _cadenceTickCount++;
    final index = _startupCadenceIndex;
    _startupCadenceIndex = index + 1;
    if (index + 1 < 4) {
      final entryAt = _startupEntryAt ?? now;
      final nextDue = entryAt + clipStartupFirstCheck + clipStartupRetryCheck * (index + 1);
      final failures = _mutateTimers(
        additions: [
          _TimerEntry(
            slot: _TimerSlot.startupCadence,
            dueAt: nextDue,
            action: () => _onStartupCadence(gen, requestId, identity, deadlineAt),
          ),
        ],
      );
      for (final failure in failures) {
        if (failure.slot == _TimerSlot.startupHardDeadline) {
          _clearStateAndTimers(diagnostic: 'startup_deadline_schedule_failed');
          return;
        }
      }
      for (final failure in failures) {
        if (failure.slot == _TimerSlot.startupCadence) {
          _diag('startup_cadence_schedule_failed');
        }
      }
    }
    _createOrJoin(
      source: QuerySource.startupTick,
      role: _WaiterRole.scheduler,
      joinKind: _JoinKind.joinByScheduler,
      familyKind: _FamilyKind.startup,
      familyGeneration: gen,
      familyDeadlineAt: deadlineAt,
    );
  }

  void _onStartupHardDeadline(int gen, int requestId, ClipIdentity identity) {
    if (_disposed) return;
    if (!_startupFamilyActive || _startupGen != gen) return;
    final state = _state;
    if (state is! ActiveState || state.startConfirmed || state.requestId != requestId || state.identity != identity) {
      return;
    }
    _clearStateAndTimers(diagnostic: 'clip_start_unconfirmed');
  }

  /// Called by the binding when the chosen pack object actually changes.
  void onPackChanged(PetPack? pack) {
    if (_disposed) return;
    _packGeneration++;
    _currentOp = null;
    _clearStateAndTimers(diagnostic: 'pack_changed');
  }

  /// Full teardown: invalidates gates/timers, clears state, unregisters owned
  /// handlers/subscriptions. Every cleanup step is best-effort and runs even if
  /// an earlier cancel throws; later callbacks are no-ops.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _requestSerial++;
    _initialQuerySerial++;
    _invalidateFamilies();

    // Detach timer entries/logical handles first; cancel them after state is safe.
    final timerHandles = _detachAllTimers();

    _currentOp = null;
    _state = const DisposedState();
    _latestStatus = null;
    _lastAcceptedStatus = null;
    _legacyStatus = null;
    _statusAuthorized = false;
    _budgetRunningSince = null;

    final processor = _activeProcessor;
    _activeProcessor = null;
    if (processor != null && !processor.processed) {
      // Never cancel the underlying raw request; just fence all waiters.
      for (final waiter in List<_QueryWaiter>.from(processor.waiters)) {
        _finishWaiter(waiter, QueryWaiterOutcome.disposed());
      }
      processor.waiters.clear();
    }

    for (final handle in timerHandles) {
      try {
        handle.cancel();
      } catch (_) {
        _cleanupDiagnostics.add('timer_cancel_error');
        _diagnosticJournal.add('timer_cancel_error');
      }
    }

    final statusSub = _statusSubscription;
    _statusSubscription = null;
    if (statusSub != null) {
      try {
        unawaited(
          statusSub.cancel().catchError((Object _) {
            _cleanupDiagnostics.add('subscription_cancel_error');
            _diagnosticJournal.add('subscription_cancel_error');
          }),
        );
      } catch (_) {
        _cleanupDiagnostics.add('subscription_cancel_error');
        _diagnosticJournal.add('subscription_cancel_error');
      }
    }
    final doneSub = _doneSubscription;
    _doneSubscription = null;
    if (doneSub != null) {
      try {
        unawaited(
          doneSub.cancel().catchError((Object _) {
            _cleanupDiagnostics.add('subscription_cancel_error');
            _diagnosticJournal.add('subscription_cancel_error');
          }),
        );
      } catch (_) {
        _cleanupDiagnostics.add('subscription_cancel_error');
        _diagnosticJournal.add('subscription_cancel_error');
      }
    }
    if (_ownsRequestHandler) {
      try {
        _channel.setClipRequestHandler(null);
      } catch (_) {
        _cleanupDiagnostics.add('handler_cleanup_error');
        _diagnosticJournal.add('handler_cleanup_error');
      }
      _ownsRequestHandler = false;
    }
    if (_ownsSettledHandler) {
      try {
        _channel.setClipSettledHandler(null);
      } catch (_) {
        _cleanupDiagnostics.add('handler_cleanup_error');
        _diagnosticJournal.add('handler_cleanup_error');
      }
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
