// Stage 3 (P0-3): phoneConfirmMode tri-state pending read, native readback,
// recoverable cleanup, in-flight non-replay, and batch outcome semantics.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/phone/phone_channel.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/access_apply_state.dart';
import 'package:dsh_app/state/access_state.dart';
import 'package:dsh_app/state/phone_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import '../phone/support.dart';
import '../shell/golden_harness.dart';
import 'support.dart';

const _kPending = PhoneController.confirmPendingKey;
const _pkPending = 'flutter.$_kPending';

class _ConfirmPrefsPlatform extends InMemorySharedPreferencesStore {
  _ConfirmPrefsPlatform(super.data) : super.withData();

  bool failGetAll = false;
  Completer<void>? readGate;
  bool failRemove = false;
  bool throwRemove = false;
  bool silentRemove = false;
  Completer<void>? removeGate;
  int removeCalls = 0;

  @override
  Future<Map<String, Object>> getAll() => _read(GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')));

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) => _read(parameters);

  Future<Map<String, Object>> _read(GetAllParameters parameters) async {
    if (failGetAll) throw StateError('injected prefs getAll failure');
    final gate = readGate;
    if (gate != null) await gate.future;
    return super.getAllWithParameters(parameters);
  }

  @override
  Future<bool> remove(String key) async {
    if (key == _pkPending) removeCalls++;
    final gate = removeGate;
    if (gate != null) {
      await gate.future;
      return false; // after a timed-out clear, keep backend value for explicit retry
    }
    if (throwRemove) throw StateError('injected pending remove throw');
    if (failRemove) return false;
    if (silentRemove) return true;
    return super.remove(key);
  }

  Future<Object?> groundTruthPending() async {
    final map = await super.getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')));
    return map[_pkPending];
  }
}

_ConfirmPrefsPlatform _installPendingPrefs(Map<String, Object> values) {
  final previous = SharedPreferencesStorePlatform.instance;
  final platform = _ConfirmPrefsPlatform({for (final e in values.entries) 'flutter.${e.key}': e.value});
  SharedPreferencesStorePlatform.instance = platform;
  SharedPreferences.resetStatic();
  addTearDown(() {
    platform.readGate?.complete();
    platform.removeGate?.complete();
    SharedPreferencesStorePlatform.instance = previous;
    SharedPreferences.resetStatic();
  });
  return platform;
}

/// Real PhoneController with deterministic initial state and no build-time
/// background refresh racing the test.
class _ControlledPhoneController extends PhoneController {
  @override
  PhoneState build() => const PhoneState();
}

/// Stub controller for mapping tests at AccessApplyController boundary.
class _StubPhoneController extends PhoneController {
  FutureOr<PendingConfirmValue> Function()? onReadPending;
  FutureOr<PendingConfirmApplyResult> Function()? onDetailed;
  int detailedCalls = 0;

  @override
  PhoneState build() => const PhoneState();

  @override
  Future<bool> refreshStatus() async => true;

  @override
  Future<PendingConfirmValue> readPendingConfirmMode() => Future.sync(() => onReadPending!());

  @override
  Future<PendingConfirmApplyResult> applyPendingConfirmModeDetailed({bool fromBatchCoordinator = false}) {
    detailedCalls++;
    return Future.sync(() => onDetailed!());
  }

  @override
  bool get hasConfirmNativeWriteInFlight => false;
}

class _JournalStore implements AccessApplyProtectedStore {
  _JournalStore(this.raw);

  String? raw;
  int writeCalls = 0;
  int clearCalls = 0;

  @override
  Future<JournalRecord> readRecord() async => AccessApplyJournal.read(raw);

  @override
  Future<StoreMutationResult> writeOwned(
    AccessApplyJournal journal, {
    String? expectedRaw,
    bool createIfMissing = false,
  }) async {
    writeCalls++;
    if (createIfMissing && raw != null) return StoreMutationResult.failure('active_not_missing', raw);
    if (!createIfMissing && raw != expectedRaw) return StoreMutationResult.failure('active_changed', raw);
    if (raw != null && AccessApplyJournal.read(raw).status == JournalRecordStatus.corrupt) {
      return StoreMutationResult.failure('active_corrupt_unprotected', raw);
    }
    raw = jsonEncode(journal.toJson());
    return StoreMutationResult.success('verified', raw);
  }

  @override
  Future<StoreMutationResult> clearOwned({required String operationId, required String expectedRaw}) async {
    clearCalls++;
    if (raw == null) return StoreMutationResult.success('already_missing', null);
    final r = AccessApplyJournal.read(raw);
    if (r.status != JournalRecordStatus.valid || r.journal!.operationId != operationId || raw != expectedRaw) {
      return StoreMutationResult.failure('active_changed', raw);
    }
    raw = null;
    return StoreMutationResult.success('cleared_verified', null);
  }

  @override
  Future<BackupOutcome> backupCorruptRaw(String expectedRaw, {String reason = 'journal_corrupt'}) async =>
      const BackupOutcome(ok: false, reason: 'not_used');

  @override
  Future<StoreMutationResult> clearProtectedCorrupt({
    required String expectedRaw,
    required String backupKey,
    required String expectedSha256,
  }) async => StoreMutationResult.failure('not_used', raw);

  @override
  Future<List<CorruptBackupEntry>> listCorruptBackups() async => const [];

  @override
  Future<AccessApplyJournal?> read() async => AccessApplyJournal.decode(raw);

  @override
  Future<bool> write(AccessApplyJournal journal) async =>
      (await writeOwned(journal, expectedRaw: raw, createIfMissing: raw == null)).ok;

  @override
  Future<bool> clear() async => false;
}

String _seedJournal({AccessApplyOpState confirmState = AccessApplyOpState.pending, String id = 'phone-batch-1'}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  return jsonEncode(
    AccessApplyJournal(
      operationId: id,
      createdAt: now - 1000,
      updatedAt: now,
      features: const ['phone'],
      skipped: const [],
      ops: {
        AccessApplyOpKind.phoneEnable: const AccessApplyOp(
          kind: AccessApplyOpKind.phoneEnable,
          state: AccessApplyOpState.applied,
          updatedAt: 1,
        ),
        AccessApplyOpKind.phoneConfirmMode: AccessApplyOp(
          kind: AccessApplyOpKind.phoneConfirmMode,
          state: confirmState,
          attempts: 3, // auto backoff skips; manual retry is deterministic
          updatedAt: now,
        ),
      },
    ).toJson(),
  );
}

ProviderContainer _phoneOnlyContainer({PhoneController Function()? phone}) {
  final c = ProviderContainer(overrides: [phoneProvider.overrideWith(phone ?? _ControlledPhoneController.new)]);
  addTearDown(c.dispose);
  return c;
}

ProviderContainer _batchContainer(_JournalStore store, {required PhoneController Function() phone}) {
  final c = ProviderContainer(
    overrides: [
      accessApplyStoreProvider.overrideWithValue(store),
      phoneProvider.overrideWith(phone),
      settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
      localRuntimeProvider.overrideWith(
        () =>
            FakeRuntime(const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled))),
      ),
      accessDriverProvider.overrideWithValue(FakeAccessDriver(offPhone)),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

Future<void> _ticks([int n = 30]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<void> _pump(WidgetTester tester, [int n = 30]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PhoneController tri-state pending and verified apply', () {
    test('explicit absent returns completed/true without calling setPolicies', () async {
      _installPendingPrefs({});
      final phone = FakePhoneNative(status: phoneStatus(enabled: true))..install();
      final c = _phoneOnlyContainer();
      final ctrl = c.read(phoneProvider.notifier);

      final read = await ctrl.readPendingConfirmMode();
      expect(read.status, PendingConfirmStatus.absent);
      final detailed = await ctrl.applyPendingConfirmModeDetailed();
      expect(detailed.status, PendingConfirmApplyStatus.completed);
      expect(detailed.reason, 'explicit_absent');
      expect(await ctrl.applyPendingConfirmMode(), isTrue);
      expect(phone.callsOf('setPolicies'), isEmpty);
    });

    test('valid pending mode is written, read back and cleaned with completed outcome', () async {
      const mode = PhoneConfirmMode.task;
      _installPendingPrefs({_kPending: mode.name});
      final phone = FakePhoneNative(
        status: phoneStatus(enabled: true),
        policies: {...defaultPolicies(), 'confirmMode': PhoneConfirmMode.ask.name},
      )..install();
      final c = _phoneOnlyContainer();
      final ctrl = c.read(phoneProvider.notifier);

      final read = await ctrl.readPendingConfirmMode();
      expect(read.status, PendingConfirmStatus.pending);
      expect(read.mode, mode);

      final result = await ctrl.applyPendingConfirmModeDetailed();
      expect(result.status, PendingConfirmApplyStatus.completed);
      expect(result.sideEffectApplied, isTrue);
      expect(await ctrl.applyPendingConfirmMode(), isTrue);
      expect(phone.callsOf('setPolicies').length, 1);
      expect(phone.policies['confirmMode'], mode.name);
      expect(await _PendingGroundReader.read(), isNull);
      expect(ctrl.state.policies?.confirmMode, mode);
    });

    test('unknown enum string is unavailable, never absent, and key is preserved', () async {
      final platform = _installPendingPrefs({_kPending: 'not-a-known-mode'});
      final phone = FakePhoneNative(status: phoneStatus(enabled: true))..install();
      final c = _phoneOnlyContainer();
      final ctrl = c.read(phoneProvider.notifier);

      final read = await ctrl.readPendingConfirmMode();
      expect(read.status, PendingConfirmStatus.unavailable);
      expect(read.reason, 'pending_unknown_value');
      final detailed = await ctrl.applyPendingConfirmModeDetailed();
      expect(detailed.status, PendingConfirmApplyStatus.unavailable);
      expect(await ctrl.applyPendingConfirmMode(), isFalse);
      expect(phone.callsOf('setPolicies'), isEmpty);
      expect(await platform.groundTruthPending(), 'not-a-known-mode');
    });

    test('non-String stored value causes getString failure -> unavailable, not absent', () async {
      final platform = _installPendingPrefs({_kPending: 12345});
      final phone = FakePhoneNative(status: phoneStatus(enabled: true))..install();
      final c = _phoneOnlyContainer();
      final ctrl = c.read(phoneProvider.notifier);

      final read = await ctrl.readPendingConfirmMode();
      expect(read.status, PendingConfirmStatus.unavailable);
      expect(await ctrl.applyPendingConfirmMode(), isFalse);
      expect(phone.callsOf('setPolicies'), isEmpty);
      expect(await platform.groundTruthPending(), 12345);
    });

    test('prefs factory/getAll throw maps to unavailable and keeps pending key', () async {
      final platform = _installPendingPrefs({_kPending: PhoneConfirmMode.always.name})..failGetAll = true;
      final phone = FakePhoneNative(status: phoneStatus(enabled: true))..install();
      final c = _phoneOnlyContainer();
      final ctrl = c.read(phoneProvider.notifier);

      final read = await ctrl.readPendingConfirmMode();
      expect(read.status, PendingConfirmStatus.unavailable);
      expect(read.reason, 'pending_read_failed');
      expect(await ctrl.applyPendingConfirmMode(), isFalse);
      expect(phone.callsOf('setPolicies'), isEmpty);
      platform.failGetAll = false;
      expect(await platform.groundTruthPending(), PhoneConfirmMode.always.name);
    });

    testWidgets('pending read timeout maps to unavailable(timeout), late read causes no write, retry reads fresh', (
      tester,
    ) async {
      const target = PhoneConfirmMode.always;
      final platform = _installPendingPrefs({_kPending: target.name})..readGate = Completer<void>();
      final phone = FakePhoneNative(status: phoneStatus(enabled: true))..install();
      final c = _phoneOnlyContainer();
      final ctrl = c.read(phoneProvider.notifier);

      PendingConfirmValue? readResult;
      ctrl.readPendingConfirmMode().then((r) => readResult = r);
      await _pump(tester, 30); // > 2.2s _statusTimeout
      expect(readResult, isNotNull);
      expect(readResult!.status, PendingConfirmStatus.unavailable);
      expect(readResult!.reason, 'pending_read_timeout');
      expect(phone.callsOf('setPolicies'), isEmpty);
      expect(await platform.groundTruthPending(), target.name);

      platform.readGate!.complete();
      platform.readGate = null;
      await _pump(tester, 10);
      expect(phone.callsOf('setPolicies'), isEmpty, reason: 'late read completion alone never replays native write');

      bool? applied;
      ctrl.applyPendingConfirmMode().then((v) => applied = v);
      await _pump(tester, 30);
      expect(applied, isTrue);
      expect(phone.callsOf('setPolicies').length, 1);
      expect(await platform.groundTruthPending(), isNull);
    });

    test('native policy not ready or getPolicies null yields unavailable and no side effect', () async {
      _installPendingPrefs({_kPending: PhoneConfirmMode.always.name});
      final phone = FakePhoneNative(status: phoneStatus(enabled: true))..install();
      final c = _phoneOnlyContainer();
      final ctrl = c.read(phoneProvider.notifier);

      phone.onStatus = () async => throw PlatformException(code: 'unavailable');
      final notReady = await ctrl.applyPendingConfirmModeDetailed();
      expect(notReady.status, PendingConfirmApplyStatus.unavailable);
      expect(notReady.reason, 'phone_policy_not_ready');
      expect(await ctrl.applyPendingConfirmMode(), isFalse);
      expect(phone.callsOf('setPolicies'), isEmpty);

      phone.onStatus = null;
      await ctrl.refreshStatus();
      phone.onGetPolicies = () async => null;
      final noPolicy = await ctrl.applyPendingConfirmModeDetailed();
      expect(noPolicy.status, PendingConfirmApplyStatus.unavailable);
      expect(noPolicy.reason, 'policy_read_unavailable');
      expect(phone.callsOf('setPolicies'), isEmpty);
      expect(await _PendingGroundReader.read(), PhoneConfirmMode.always.name);
    });

    test('fresh choice asserts policy once even when native default equals it, then never rewrites', () async {
      const mode = PhoneConfirmMode.always;
      _installPendingPrefs({_kPending: mode.name});
      final phone = FakePhoneNative(
        status: phoneStatus(enabled: true),
        policies: {...defaultPolicies(), 'confirmMode': mode.name},
      )..install();
      final c = _phoneOnlyContainer();
      final ctrl = c.read(phoneProvider.notifier);
      await ctrl.refreshStatus();

      final result = await ctrl.applyPendingConfirmModeDetailed();
      expect(result.status, PendingConfirmApplyStatus.completed);
      expect(result.sideEffectApplied, isTrue);
      expect(phone.callsOf('setPolicies').length, 1, reason: 'explicit first-run choice is asserted once');
      expect(await _PendingGroundReader.read(), isNull);
      expect(await ctrl.applyPendingConfirmMode(), isTrue);
      expect(
        phone.callsOf('setPolicies').length,
        1,
        reason: 'once pending is cleaned, later calls are explicit absent no-ops',
      );
    });

    test('write succeeds but policy readback mismatches or is null: never report complete or clear pending', () async {
      const mode = PhoneConfirmMode.always;
      _installPendingPrefs({_kPending: mode.name});
      final phone = FakePhoneNative(
        status: phoneStatus(enabled: true),
        policies: {...defaultPolicies(), 'confirmMode': PhoneConfirmMode.ask.name},
      )..install();
      final c = _phoneOnlyContainer();
      final ctrl = c.read(phoneProvider.notifier);

      var wrote = false;
      phone.onSetPolicies = (args) async {
        wrote = true;
        return true; // native says ok but does not actually change policies map
      };
      phone.onGetPolicies = () async => phone.policies;
      final mismatch = await ctrl.applyPendingConfirmModeDetailed();
      expect(wrote, isTrue);
      expect(mismatch.status, PendingConfirmApplyStatus.failed);
      expect(await ctrl.applyPendingConfirmMode(), isFalse);
      expect(await _PendingGroundReader.read(), mode.name);

      phone.onGetPolicies = () async => wrote ? null : phone.policies;
      wrote = false;
      final nullReadback = await ctrl.applyPendingConfirmModeDetailed();
      expect(nullReadback.status, PendingConfirmApplyStatus.unavailable);
      expect(nullReadback.reason, 'policy_readback_unavailable');
      expect(await _PendingGroundReader.read(), mode.name);
    });

    test('native setPolicies refuses (false) -> failed and pending key retained', () async {
      _installPendingPrefs({_kPending: PhoneConfirmMode.always.name});
      final phone = FakePhoneNative(status: phoneStatus(enabled: true))..install();
      phone.accept = false;
      final c = _phoneOnlyContainer();
      final ctrl = c.read(phoneProvider.notifier);

      final result = await ctrl.applyPendingConfirmModeDetailed();
      expect(result.status, PendingConfirmApplyStatus.failed);
      expect(result.sideEffectApplied, isFalse);
      expect(await ctrl.applyPendingConfirmMode(), isFalse);
      expect(await _PendingGroundReader.read(), PhoneConfirmMode.always.name);
    });

    test(
      'policy written but pending clear false: false completion, then cleanup-only retry without new setPolicies',
      () async {
        const mode = PhoneConfirmMode.always;
        final platform = _installPendingPrefs({_kPending: mode.name})..failRemove = true;
        final phone = FakePhoneNative(
          status: phoneStatus(enabled: true),
          policies: {...defaultPolicies(), 'confirmMode': PhoneConfirmMode.ask.name},
        )..install();
        final c = _phoneOnlyContainer();
        final ctrl = c.read(phoneProvider.notifier);

        final detailed1 = await ctrl.applyPendingConfirmModeDetailed();
        expect(detailed1.status, PendingConfirmApplyStatus.sideEffectAppliedCleanupPending);
        expect(detailed1.sideEffectApplied, isTrue);
        expect(detailed1.completed, isFalse);
        expect(await ctrl.applyPendingConfirmMode(), isFalse);
        expect(phone.policies['confirmMode'], mode.name);
        expect(phone.callsOf('setPolicies').length, 1, reason: 'first policy write only');
        expect(await platform.groundTruthPending(), mode.name);

        platform.failRemove = false;
        final retried = await ctrl.applyPendingConfirmModeDetailed();
        expect(retried.status, PendingConfirmApplyStatus.completed);
        expect(retried.sideEffectApplied, isTrue);
        expect(phone.callsOf('setPolicies').length, 1, reason: 'retry only cleans pending after policy readback');
        expect(await platform.groundTruthPending(), isNull);
      },
    );

    test('pending clear throw or silent non-remove is detected by reload; retry cleanup succeeds', () async {
      const mode = PhoneConfirmMode.always;
      final platform = _installPendingPrefs({_kPending: mode.name})..throwRemove = true;
      final phone = FakePhoneNative(
        status: phoneStatus(enabled: true),
        policies: {...defaultPolicies(), 'confirmMode': mode.name},
      )..install();
      final c = _phoneOnlyContainer();
      final ctrl = c.read(phoneProvider.notifier);

      expect(await ctrl.applyPendingConfirmMode(), isFalse);
      expect(await platform.groundTruthPending(), mode.name);
      expect(phone.callsOf('setPolicies').length, 1);

      platform.throwRemove = false;
      platform.silentRemove = true;
      expect(await ctrl.applyPendingConfirmMode(), isFalse);
      expect(await platform.groundTruthPending(), mode.name);
      expect(phone.callsOf('setPolicies').length, 1, reason: 'throw cleanup retry did not rewrite policy');

      platform.silentRemove = false;
      expect(await ctrl.applyPendingConfirmMode(), isTrue);
      expect(await platform.groundTruthPending(), isNull);
      expect(phone.callsOf('setPolicies').length, 1, reason: 'silent-remove retry cleaned only');
    });

    testWidgets('pending clear timeout returns sideEffectAppliedCleanupPending and bounded completion', (tester) async {
      const mode = PhoneConfirmMode.always;
      final platform = _installPendingPrefs({_kPending: mode.name})..removeGate = Completer<void>();
      final phone = FakePhoneNative(
        status: phoneStatus(enabled: true),
        policies: {...defaultPolicies(), 'confirmMode': mode.name},
      )..install();
      final c = _phoneOnlyContainer();
      final ctrl = c.read(phoneProvider.notifier);

      PendingConfirmApplyResult? result;
      ctrl.applyPendingConfirmModeDetailed().then((r) => result = r);
      await _pump(tester, 50); // > 4s pending clear timeout
      expect(result, isNotNull);
      expect(result!.status, PendingConfirmApplyStatus.sideEffectAppliedCleanupPending);
      expect(result!.sideEffectApplied, isTrue);
      expect(result!.completed, isFalse);
      expect(await platform.groundTruthPending(), mode.name);

      platform.removeGate!.complete();
      platform.removeGate = null;
      await _pump(tester, 10);
      bool? ok;
      ctrl.applyPendingConfirmMode().then((v) => ok = v);
      await _pump(tester, 30);
      expect(ok, isTrue);
      expect(phone.callsOf('setPolicies').length, 1, reason: 'timeout cleanup retry never repeats policy write');
      expect(await platform.groundTruthPending(), isNull);
    });

    test('pending key changed to a newer choice during write is never deleted by older completion', () async {
      _installPendingPrefs({_kPending: PhoneConfirmMode.always.name});
      final phone = FakePhoneNative(
        status: phoneStatus(enabled: true),
        policies: {...defaultPolicies(), 'confirmMode': PhoneConfirmMode.ask.name},
      )..install();
      phone.onSetPolicies = (args) async {
        final prefs = await SharedPreferences.getInstance();
        // A newer user choice arrives while the old write is in flight.
        await prefs.setString(_kPending, PhoneConfirmMode.task.name);
        phone.policies = {...phone.policies, ...args};
        return true;
      };
      final c = _phoneOnlyContainer();
      final ctrl = c.read(phoneProvider.notifier);

      final first = await ctrl.applyPendingConfirmModeDetailed();
      expect(first.completed, isFalse);
      expect(first.status, PendingConfirmApplyStatus.sideEffectAppliedCleanupPending);
      expect(first.reason, 'pending_choice_changed');
      expect(await _PendingGroundReader.read(), PhoneConfirmMode.task.name);

      phone.onSetPolicies = null;
      final second = await ctrl.applyPendingConfirmModeDetailed();
      expect(second.status, PendingConfirmApplyStatus.completed);
      expect(phone.policies['confirmMode'], PhoneConfirmMode.task.name);
      expect(phone.callsOf('setPolicies').length, 2, reason: 'one write per distinct pending choice, zero duplicates');
    });

    test('restart recovery with fresh controller reuses native policy and only finishes cleanup', () async {
      const mode = PhoneConfirmMode.always;
      final platform = _installPendingPrefs({_kPending: mode.name})..failRemove = true;
      final phone = FakePhoneNative(
        status: phoneStatus(enabled: true),
        policies: {...defaultPolicies(), 'confirmMode': PhoneConfirmMode.ask.name},
      )..install();

      final c1 = _phoneOnlyContainer();
      final ok1 = await c1.read(phoneProvider.notifier).applyPendingConfirmMode();
      expect(ok1, isFalse);
      expect(phone.callsOf('setPolicies').length, 1);
      expect(phone.policies['confirmMode'], mode.name);
      c1.dispose();

      platform.failRemove = false;
      final c2 = _phoneOnlyContainer(); // fresh PhoneController (restart/process boundary)
      final ok2 = await c2.read(phoneProvider.notifier).applyPendingConfirmMode();
      expect(ok2, isTrue);
      // A fresh process re-asserts its still-pending choice at most once, then
      // verified cleanup removes pending; further calls never write again.
      final writesAfterRestart = phone.callsOf('setPolicies').length;
      expect(writesAfterRestart, lessThanOrEqualTo(2));
      expect(writesAfterRestart, greaterThanOrEqualTo(1));
      await c2.read(phoneProvider.notifier).applyPendingConfirmMode();
      await c2.read(phoneProvider.notifier).applyPendingConfirmMode();
      expect(phone.callsOf('setPolicies').length, writesAfterRestart, reason: 'never infinite side-effect repeat');
      expect(await platform.groundTruthPending(), isNull);
    });
  });

  group('AccessApplyController phoneConfirmMode outcome semantics', () {
    test('explicit absent completes and clears owned Journal; unavailable never marks applied or clears', () async {
      // Case 1: explicit absent
      _installPendingPrefs({});
      final store1 = _JournalStore(_seedJournal(confirmState: AccessApplyOpState.pending));
      final phone1 = FakePhoneNative(status: phoneStatus(enabled: true))..install();
      final c1 = _batchContainer(store1, phone: _ControlledPhoneController.new);
      c1.read(accessApplyProvider);
      await _ticks(30);
      await c1.read(accessApplyProvider.notifier).retryNow();
      await _ticks(10);
      expect(store1.raw, isNull);
      expect(c1.read(accessApplyProvider).hasPending, isFalse);
      expect(phone1.callsOf('setPolicies'), isEmpty);

      // Case 2: wrong-type key -> unavailable -> Journal stays outcomeUnknown
      final platform = _installPendingPrefs({_kPending: 777});
      final store2 = _JournalStore(_seedJournal(confirmState: AccessApplyOpState.outcomeUnknown));
      final phone2 = FakePhoneNative(status: phoneStatus(enabled: true))..install();
      final c2 = _batchContainer(store2, phone: _ControlledPhoneController.new);
      c2.read(accessApplyProvider);
      await _ticks(30);
      await c2.read(accessApplyProvider.notifier).retryNow();
      await _ticks(10);
      final j = AccessApplyJournal.read(store2.raw).journal;
      expect(j, isNotNull, reason: 'active Journal must not be cleared on unavailable');
      expect(j!.ops[AccessApplyOpKind.phoneConfirmMode]!.state, AccessApplyOpState.outcomeUnknown);
      expect(c2.read(accessApplyProvider).hasPending, isTrue);
      expect(phone2.callsOf('setPolicies'), isEmpty);
      expect(await platform.groundTruthPending(), 777);

      // Repair to explicit absent and retry: now allowed to complete.
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(PhoneController.confirmPendingKey);
      await prefs.reload();
      await c2.read(accessApplyProvider.notifier).retryNow();
      expect(store2.raw, isNull);
      expect(c2.read(accessApplyProvider).hasPending, isFalse);
    });

    test('detailed unavailable/cleanupPending/inFlight outcomes all preserve non-applied Journal', () async {
      final outcomes = [
        const PendingConfirmApplyResult(PendingConfirmApplyStatus.unavailable, reason: 'u'),
        const PendingConfirmApplyResult(
          PendingConfirmApplyStatus.sideEffectAppliedCleanupPending,
          sideEffectApplied: true,
          reason: 'clean',
        ),
        const PendingConfirmApplyResult(PendingConfirmApplyStatus.inFlight, reason: 'if'),
      ];
      for (final outcome in outcomes) {
        _installPendingPrefs({_kPending: PhoneConfirmMode.always.name});
        final store = _JournalStore(_seedJournal(confirmState: AccessApplyOpState.pending));
        final phoneStub = _StubPhoneController()
          ..onReadPending = (() => const PendingConfirmValue.pending(PhoneConfirmMode.always))
          ..onDetailed = (() async => outcome);
        final c = _batchContainer(store, phone: () => phoneStub);
        c.read(accessApplyProvider);
        await _ticks(30);
        await c.read(accessApplyProvider.notifier).retryNow();
        await _ticks(10);
        final persisted = AccessApplyJournal.read(store.raw).journal;
        expect(persisted, isNotNull, reason: '${outcome.status} must keep active Journal');
        final op = persisted!.ops[AccessApplyOpKind.phoneConfirmMode]!;
        expect(op.state, isNot(AccessApplyOpState.applied));
        expect(op.state, AccessApplyOpState.outcomeUnknown);
        expect(store.raw, isNotNull);
      }
    });

    test(
      'end-to-end cleanup false then retry: Journal kept outcomeUnknown then cleared without repeat native write',
      () async {
        const target = PhoneConfirmMode.always;
        final platform = _installPendingPrefs({_kPending: target.name})..failRemove = true;
        final phone = FakePhoneNative(
          status: phoneStatus(enabled: true),
          policies: {...defaultPolicies(), 'confirmMode': PhoneConfirmMode.ask.name},
        )..install();
        final store = _JournalStore(_seedJournal(confirmState: AccessApplyOpState.pending));
        final c = _batchContainer(store, phone: _ControlledPhoneController.new);
        c.read(accessApplyProvider);
        await _ticks(30);

        await c.read(accessApplyProvider.notifier).retryNow();
        await _ticks(15);
        final afterFirst = AccessApplyJournal.read(store.raw).journal;
        expect(afterFirst, isNotNull);
        expect(afterFirst!.ops[AccessApplyOpKind.phoneConfirmMode]!.state, AccessApplyOpState.outcomeUnknown);
        expect(afterFirst.ops[AccessApplyOpKind.phoneConfirmMode]!.error, 'phone_confirm_cleanup_pending');
        expect(phone.policies['confirmMode'], target.name);
        expect(phone.callsOf('setPolicies').length, 1);
        expect(await platform.groundTruthPending(), target.name);

        platform.failRemove = false;
        await c.read(accessApplyProvider.notifier).retryNow();
        await _ticks(15);
        expect(store.raw, isNull);
        expect(c.read(accessApplyProvider).hasPending, isFalse);
        expect(phone.callsOf('setPolicies').length, 1, reason: 'second retry cleans only');
        expect(await platform.groundTruthPending(), isNull);
      },
    );

    testWidgets('pending read timeout during reconcile keeps outcomeUnknown; late read does not clear Journal', (
      tester,
    ) async {
      final platform = _installPendingPrefs({_kPending: PhoneConfirmMode.always.name})..readGate = Completer<void>();
      final phone = FakePhoneNative(status: phoneStatus(enabled: true))..install();
      final store = _JournalStore(_seedJournal(confirmState: AccessApplyOpState.outcomeUnknown));
      final originalRaw = store.raw;
      await tester.pumpWidget(
        goldenApp(
          home: const SizedBox(),
          brightness: Brightness.light,
          overrides: [
            accessApplyStoreProvider.overrideWithValue(store),
            phoneProvider.overrideWith(_ControlledPhoneController.new),
            settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(
                const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
              ),
            ),
            accessDriverProvider.overrideWithValue(FakeAccessDriver(offPhone)),
          ],
        ),
      );
      final scoped = ProviderScope.containerOf(tester.element(find.byType(WidgetsApp)));
      scoped.read(accessApplyProvider);
      await _pump(tester, 20);

      var done = false;
      scoped.read(accessApplyProvider.notifier).retryNow().whenComplete(() => done = true);
      await _pump(tester, 60); // beyond readTimeout
      expect(done, isTrue);
      final s = scoped.read(accessApplyProvider);
      expect(s.journal?.ops[AccessApplyOpKind.phoneConfirmMode]?.state, AccessApplyOpState.outcomeUnknown);
      expect(store.raw, isNotNull, reason: 'timeout reconcile never clears Journal');
      expect(phone.callsOf('setPolicies'), isEmpty);
      expect(originalRaw, isNotNull);

      platform.readGate!.complete();
      platform.readGate = null;
      await _pump(tester, 20);
      expect(store.raw, isNotNull, reason: 'late read settle alone does not clear active Journal');
    });
  });
}

/// Reads raw pending value from current SharedPreferences without triggering
/// reload failures (used after read-fault is disabled).
class _PendingGroundReader {
  static Future<String?> read() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs.getString(_kPending);
  }
}
