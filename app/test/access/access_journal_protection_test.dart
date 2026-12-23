// Stage 1 (P0-1): corrupt Journal raw protection, verified backups, capacity,
// conditional clear and begin/finish bypass prevention.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/access_apply_state.dart';
import 'package:dsh_app/state/access_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/settings/system_access_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import '../shell/golden_harness.dart';
import 'support.dart';

const _activePlatformKey = 'flutter.${AccessApplyJournal.prefsKey}';
const _indexPlatformKey = 'flutter.${AccessApplyJournal.corruptBackupIndexKey}';
const _legacyBackupPlatformKey = 'flutter.${AccessApplyJournal.corruptBackupKey}';

class _FaultPrefsPlatform extends InMemorySharedPreferencesStore {
  _FaultPrefsPlatform(super.data) : super.withData();

  final writes = <String>[];
  final removes = <String>[];
  bool Function(String key)? failSet;
  bool Function(String key)? silentSet;
  final throwSet = <String>{};
  bool failRemove = false;
  bool throwRemove = false;
  final silentRemove = <String>{};
  Future<void> Function(String key)? beforeSet;
  Future<void> Function(String key)? beforeRemove;

  int getAllCalls = 0;
  int throwOnGetAllCall = -1;
  Future<void> Function(int call)? onGetAll;

  @override
  Future<Map<String, Object>> getAll() => _readAll(GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')));

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) => _readAll(parameters);

  Future<Map<String, Object>> _readAll(GetAllParameters parameters) async {
    getAllCalls++;
    final call = getAllCalls;
    final hook = onGetAll;
    if (hook != null) await hook(call);
    if (call == throwOnGetAllCall) throw StateError('injected getAll failure at call $call');
    return super.getAllWithParameters(parameters);
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    writes.add(key);
    await beforeSet?.call(key);
    if (throwSet.contains(key)) throw StateError('injected set throw');
    if (failSet?.call(key) ?? false) return false;
    if (silentSet?.call(key) ?? false) return true; // reported true, backend unchanged
    return super.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) async {
    removes.add(key);
    await beforeRemove?.call(key);
    if (throwRemove) throw StateError('injected remove throw');
    if (failRemove) return false;
    if (silentRemove.contains(key)) return true; // reported true, backend unchanged
    return super.remove(key);
  }

  Future<bool> directBackendSet(String unprefixedKey, Object value) =>
      super.setValue('String', _pk(unprefixedKey), value);

  Future<bool> directBackendRemove(String unprefixedKey) => super.remove(_pk(unprefixedKey));
}

_FaultPrefsPlatform _installPrefs(Map<String, Object> values) {
  final previous = SharedPreferencesStorePlatform.instance;
  final platform = _FaultPrefsPlatform({for (final entry in values.entries) 'flutter.${entry.key}': entry.value});
  SharedPreferencesStorePlatform.instance = platform;
  SharedPreferences.resetStatic();
  addTearDown(() {
    platform.onGetAll = null;
    SharedPreferencesStorePlatform.instance = previous;
    SharedPreferences.resetStatic();
  });
  return platform;
}

AccessApplyJournal _journal({String id = 'op-1', List<String> features = const ['files']}) => AccessApplyJournal(
  operationId: id,
  createdAt: 1,
  updatedAt: 2,
  features: features,
  skipped: const [],
  ops: {if (features.contains('files')) AccessApplyOpKind.files: const AccessApplyOp(kind: AccessApplyOpKind.files)},
);

String _jsonJournal(String id) => jsonEncode(_journal(id: id).toJson());

Future<void> _ticks([int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<void> _until(bool Function() condition, {int maxTicks = 200}) async {
  for (var i = 0; i < maxTicks; i++) {
    if (condition()) return;
    await Future<void>.delayed(Duration.zero);
  }
  if (!condition()) throw StateError('condition not reached within $maxTicks ticks');
}

class _Settings extends FakeSettings {
  _Settings() : super(const AppSettings(loaded: true));

  int calls = 0;

  @override
  Future<void> setPhoneStorage(bool value) async {
    calls++;
    state = state.copyWith(phoneStorage: value);
  }
}

ProviderContainer _plainContainer({AccessApplyStore? store, _Settings? settings}) {
  final c = ProviderContainer(
    overrides: [
      if (store != null) accessApplyStoreProvider.overrideWithValue(store),
      settingsProvider.overrideWith(() => settings ?? _Settings()),
      localRuntimeProvider.overrideWith(
        () =>
            FakeRuntime(const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled))),
      ),
      accessDriverProvider.overrideWithValue(FakeAccessDriver(readingsWith(offPhone, storage: true))),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

String _pk(String unprefixed) => 'flutter.$unprefixed';

class _HangingClearStore implements AccessApplyProtectedStore {
  _HangingClearStore(this.raw);

  String? raw;
  final backups = <String, String>{};
  bool hangClear = false;
  Completer<void> clearGate = Completer<void>();

  @override
  Future<JournalRecord> readRecord() async => AccessApplyJournal.read(raw);

  @override
  Future<StoreMutationResult> writeOwned(
    AccessApplyJournal journal, {
    String? expectedRaw,
    bool createIfMissing = false,
  }) async {
    if (createIfMissing && raw != null) return StoreMutationResult.failure('active_not_missing', raw);
    if (!createIfMissing && raw != expectedRaw) return StoreMutationResult.failure('active_changed', raw);
    raw = jsonEncode(journal.toJson());
    return StoreMutationResult.success('verified', raw);
  }

  @override
  Future<StoreMutationResult> clearOwned({required String operationId, required String expectedRaw}) async {
    if (raw == null) return StoreMutationResult.success('already_missing', null);
    if (raw != expectedRaw) return StoreMutationResult.failure('active_changed', raw);
    raw = null;
    return StoreMutationResult.success('cleared_verified', null);
  }

  @override
  Future<BackupOutcome> backupCorruptRaw(String expectedRaw, {String reason = 'journal_corrupt'}) async {
    final hash = AccessApplyJournal.sha256Hex(expectedRaw);
    final key = backups.isEmpty ? AccessApplyJournal.corruptBackupKey : 'bk-$hash';
    final existing = backups[key];
    if (existing != null && existing != expectedRaw) {
      return const BackupOutcome(ok: false, reason: 'backup_key_conflict');
    }
    backups[key] = expectedRaw;
    return BackupOutcome(ok: true, reason: 'verified', backupKey: key, sha256: hash, backupCount: backups.length);
  }

  @override
  Future<StoreMutationResult> clearProtectedCorrupt({
    required String expectedRaw,
    required String backupKey,
    required String expectedSha256,
  }) async {
    final key = backupKey;
    if (backups[key] != expectedRaw) return StoreMutationResult.failure('backup_not_verified', raw);
    if (hangClear) await clearGate.future;
    if (raw == null) return StoreMutationResult.success('already_missing', null);
    if (raw != expectedRaw) return StoreMutationResult.failure('active_changed', raw);
    raw = null;
    return StoreMutationResult.success('cleared_verified', null);
  }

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

class _BackedFixture {
  _BackedFixture(this.platform, this.prefs, this.store, this.raw, this.backup);
  final _FaultPrefsPlatform platform;
  final SharedPreferences prefs;
  final PrefsAccessApplyStore store;
  final String raw;
  final BackupOutcome backup;
}

Future<_BackedFixture> _backedFixture({
  String raw = '{broken-active',
  PrefsAccessApplyStore store = const PrefsAccessApplyStore(),
}) async {
  final platform = _installPrefs({AccessApplyJournal.prefsKey: raw});
  final prefs = await SharedPreferences.getInstance();
  final backup = await store.backupCorruptRaw(raw);
  expect(backup.ok, isTrue, reason: 'precondition backup must succeed: ${backup.reason}');
  return _BackedFixture(platform, prefs, store, raw, backup);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PrefsAccessApplyStore protected read and write CAS', () {
    test('readRecord distinguishes missing, valid, corrupt, readFailure and never leaks raw into reason', () async {
      final platform = _installPrefs({});
      const store = PrefsAccessApplyStore();
      expect((await store.readRecord()).status, JournalRecordStatus.missing);

      final prefs = await SharedPreferences.getInstance();
      final validRaw = _jsonJournal('valid-1');
      await prefs.setString(AccessApplyJournal.prefsKey, validRaw);
      final valid = await store.readRecord();
      expect(valid.status, JournalRecordStatus.valid);
      expect(valid.raw, validRaw);
      expect(valid.rawSha256, AccessApplyJournal.sha256Hex(validRaw));
      expect(valid.journal!.operationId, 'valid-1');

      const broken = '{"schemaVersion":999,"operationId":"super-secret-user-payload"}';
      await prefs.setString(AccessApplyJournal.prefsKey, broken);
      final corrupt = await store.readRecord();
      expect(corrupt.status, JournalRecordStatus.corrupt);
      expect(corrupt.raw, broken);
      expect(corrupt.error, isNot(contains('super-secret-user-payload')));
      expect(corrupt.rawSha256, AccessApplyJournal.sha256Hex(broken));
      expect(corrupt.sourceKey, AccessApplyJournal.prefsKey);

      platform.throwOnGetAllCall = platform.getAllCalls + 1;
      final failed = await store.readRecord();
      expect(failed.status, JournalRecordStatus.readFailure);
      expect(failed.raw, isNull);
      platform.throwOnGetAllCall = -1;
      final after = await store.readRecord();
      expect(after.status, JournalRecordStatus.corrupt);
      expect(after.raw, broken, reason: 'read failure never cleared or rewrote active');
    });

    test('writeOwned refuses corrupt/other-op overwrite, checks CAS and verifies backend readback', () async {
      _installPrefs({AccessApplyJournal.prefsKey: _jsonJournal('op-a')});
      const store = PrefsAccessApplyStore();
      final prefs = await SharedPreferences.getInstance();
      final initialRaw = (await store.readRecord()).raw!;

      final stale = await store.writeOwned(_journal(id: 'op-a').copyWith(updatedAt: 10), expectedRaw: 'stale');
      expect(stale.ok, isFalse);
      expect(stale.reason, 'active_changed');
      expect(prefs.getString(AccessApplyJournal.prefsKey), initialRaw);

      final platform = SharedPreferencesStorePlatform.instance as _FaultPrefsPlatform;
      platform.failSet = (k) => k == _activePlatformKey;
      final next = AccessApplyJournal(
        operationId: 'op-a',
        createdAt: 1,
        updatedAt: 9,
        features: const ['files'],
        skipped: const [],
        ops: const {
          AccessApplyOpKind.files: AccessApplyOp(kind: AccessApplyOpKind.files, state: AccessApplyOpState.applied),
        },
      );
      final falseWrite = await store.writeOwned(next, expectedRaw: initialRaw);
      expect(falseWrite.ok, isFalse);
      expect(falseWrite.reason, 'write_false');
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), initialRaw);

      platform.failSet = null;
      platform.throwSet.add(_activePlatformKey);
      final throwWrite = await store.writeOwned(next, expectedRaw: initialRaw);
      expect(throwWrite.ok, isFalse);
      expect(throwWrite.reason, 'write_exception');
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), initialRaw);

      platform.throwSet.clear();
      platform.silentSet = (k) => k == _activePlatformKey;
      final silentWrite = await store.writeOwned(next, expectedRaw: initialRaw);
      expect(silentWrite.ok, isFalse);
      expect(silentWrite.reason, 'write_readback_mismatch');
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), initialRaw);
      platform.silentSet = null;

      final okWrite = await store.writeOwned(next, expectedRaw: initialRaw);
      expect(okWrite.ok, isTrue);
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), jsonEncode(next.toJson()));

      await prefs.setString(AccessApplyJournal.prefsKey, 'corrupt-raw');
      final overCorrupt = await store.writeOwned(next, expectedRaw: 'corrupt-raw');
      expect(overCorrupt.ok, isFalse);
      expect(overCorrupt.reason, 'active_corrupt_unprotected');
      expect(prefs.getString(AccessApplyJournal.prefsKey), 'corrupt-raw');

      final otherRaw = _jsonJournal('other-op');
      await prefs.setString(AccessApplyJournal.prefsKey, otherRaw);
      final overOther = await store.writeOwned(next, expectedRaw: otherRaw);
      expect(overOther.ok, isFalse);
      expect(overOther.reason, 'other_operation_owns_slot');
      expect(prefs.getString(AccessApplyJournal.prefsKey), otherRaw);
    });

    test('clearOwned enforces operation and exact raw and checks remove bool/throw/readback', () async {
      final fixturePlatform = _installPrefs({});
      const store = PrefsAccessApplyStore();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(AccessApplyJournal.prefsKey, _jsonJournal('owner-a'));
      final storedRaw = prefs.getString(AccessApplyJournal.prefsKey)!;

      final wrongOp = await store.clearOwned(operationId: 'other-op', expectedRaw: storedRaw);
      expect(wrongOp.ok, isFalse);
      expect(prefs.getString(AccessApplyJournal.prefsKey), storedRaw);

      fixturePlatform.failRemove = true;
      final falseRemove = await store.clearOwned(operationId: 'owner-a', expectedRaw: storedRaw);
      expect(falseRemove.ok, isFalse);
      expect(falseRemove.reason, 'clear_false');
      expect(prefs.getString(AccessApplyJournal.prefsKey), storedRaw);

      fixturePlatform.failRemove = false;
      fixturePlatform.silentRemove.add(_activePlatformKey);
      final silentRemove = await store.clearOwned(operationId: 'owner-a', expectedRaw: storedRaw);
      expect(silentRemove.ok, isFalse);
      expect(silentRemove.reason, 'clear_readback_failed');
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), storedRaw);
    });

    test('external active change between read and backend clear is caught and new record survives', () async {
      final platform = _installPrefs({AccessApplyJournal.prefsKey: _jsonJournal('A')});
      const store = PrefsAccessApplyStore();
      final rawA = (await store.readRecord()).raw!;
      final rawB = _jsonJournal('B');
      var injected = false;
      platform.onGetAll = (call) async {
        if (!injected) {
          injected = true;
          await platform.directBackendSet(AccessApplyJournal.prefsKey, rawB);
        }
      };
      final result = await store.clearOwned(operationId: 'A', expectedRaw: rawA);
      expect(result.ok, isFalse);
      expect(result.reason, 'active_changed');
      expect(platform.removes, isEmpty, reason: 'CAS mismatch must stop before platform remove');
      expect((await store.readRecord()).raw, rawB);
    });

    test('two store instances share serial lock so a gated clear never deletes a following write', () async {
      _installPrefs({AccessApplyJournal.prefsKey: _jsonJournal('A')});
      const storeA = PrefsAccessApplyStore();
      const storeB = PrefsAccessApplyStore();
      final rawA = (await storeA.readRecord()).raw!;
      final gate = Completer<void>();
      var removeEntered = false;
      final prefsPlatform = SharedPreferencesStorePlatform.instance as _FaultPrefsPlatform;
      prefsPlatform.beforeRemove = (key) async {
        if (key == _activePlatformKey && !removeEntered) {
          removeEntered = true;
          await gate.future;
        }
      };

      final clearFuture = storeA.clearOwned(operationId: 'A', expectedRaw: rawA);
      await _until(() => removeEntered);
      var writeBDone = false;
      final writeB = storeB.writeOwned(_journal(id: 'B'), createIfMissing: true).whenComplete(() => writeBDone = true);
      await _ticks(20);
      expect(writeBDone, isFalse, reason: 'B write waits behind A atomic read-check-clear lock');

      gate.complete();
      expect((await clearFuture).ok, isTrue);
      expect((await writeB).ok, isTrue);
      final finalRecord = await storeB.readRecord();
      expect(finalRecord.status, JournalRecordStatus.valid);
      expect(finalRecord.journal!.operationId, 'B', reason: 'B written after A clear remains active');
    });
  });

  group('PrefsAccessApplyStore corrupt backup and protected clear', () {
    test('setString=false during backup is reported and active stays byte-identical', () async {
      const raw = '{broken-json';
      final platform = _installPrefs({AccessApplyJournal.prefsKey: raw});
      const store = PrefsAccessApplyStore();
      platform.failSet = (k) => k == _legacyBackupPlatformKey;
      final result = await store.backupCorruptRaw(raw);
      expect(result.ok, isFalse);
      expect(result.reason, 'backup_write_false');
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), raw);
      expect(prefs.getString(AccessApplyJournal.corruptBackupKey), isNull);
      expect(prefs.containsKey(AccessApplyJournal.corruptBackupIndexKey), isFalse);
    });

    test('backup setString throw is reported and queue is usable on retry', () async {
      const raw = '{throw-backup';
      final platform = _installPrefs({AccessApplyJournal.prefsKey: raw});
      const store = PrefsAccessApplyStore();
      platform.throwSet.add(_legacyBackupPlatformKey);
      final failed = await store.backupCorruptRaw(raw);
      expect(failed.ok, isFalse);
      expect(failed.reason, 'backup_write_exception');
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), raw);

      platform.throwSet.clear();
      final retried = await store.backupCorruptRaw(raw);
      expect(retried.ok, isTrue);
      expect(prefs.getString(AccessApplyJournal.corruptBackupKey), raw);
    });

    test('backup setString=true with unchanged backend fails readback and retry succeeds later', () async {
      const raw = '{silent-write-fail';
      final platform = _installPrefs({AccessApplyJournal.prefsKey: raw});
      const store = PrefsAccessApplyStore();
      platform.silentSet = (k) => k == _legacyBackupPlatformKey;
      final failed = await store.backupCorruptRaw(raw);
      expect(failed.ok, isFalse);
      expect(failed.reason, 'backup_readback_mismatch');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AccessApplyJournal.prefsKey), raw);
      expect(prefs.getString(AccessApplyJournal.corruptBackupKey), isNull);

      platform.silentSet = null;
      final retried = await store.backupCorruptRaw(raw);
      expect(retried.ok, isTrue);
      expect(prefs.getString(AccessApplyJournal.corruptBackupKey), raw);
    });

    test('backup post-write reload throw fails closed; interrupted backup is deduplicated on retry', () async {
      const raw = '{reload-throw-backup';
      final platform = _installPrefs({AccessApplyJournal.prefsKey: raw});
      const store = PrefsAccessApplyStore();
      await store.readRecord(); // warm SharedPreferences instance
      platform.throwOnGetAllCall = platform.getAllCalls + 2; // initial reload passes, post-write reload throws
      final failed = await store.backupCorruptRaw(raw);
      expect(failed.ok, isFalse);
      expect(failed.reason, 'backup_readback_failed');
      platform.throwOnGetAllCall = -1;
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), raw, reason: 'active untouched');

      final retried = await store.backupCorruptRaw(raw);
      expect(retried.ok, isTrue);
      expect(retried.alreadyPresent, isTrue, reason: 'existing raw record reused, never overwritten');
      final cleared = await store.clearProtectedCorrupt(
        expectedRaw: raw,
        backupKey: retried.backupKey!,
        expectedSha256: retried.sha256!,
      );
      expect(cleared.ok, isTrue);
      expect(prefs.getString(AccessApplyJournal.prefsKey), isNull);
      expect(prefs.getString(AccessApplyJournal.corruptBackupKey), raw);
    });

    test('index write failure leaves active intact and unique backup item is indexed on retry', () async {
      const raw1 = '{first-corrupt';
      const raw2 = 'second corrupt utf8 数据';
      final platform = _installPrefs({AccessApplyJournal.prefsKey: raw1});
      const store = PrefsAccessApplyStore();
      platform.failSet = (k) => k == _indexPlatformKey;
      final firstFail = await store.backupCorruptRaw(raw1, reason: 'journal_invalid_json');
      expect(firstFail.ok, isFalse);
      expect(firstFail.reason, 'index_write_failed');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AccessApplyJournal.prefsKey), raw1);
      expect(prefs.getString(AccessApplyJournal.corruptBackupKey), raw1);

      platform.failSet = null;
      final firstRetry = await store.backupCorruptRaw(raw1);
      expect(firstRetry.ok, isTrue);
      expect(firstRetry.alreadyPresent, isTrue);
      platform.failSet = (k) => k == _indexPlatformKey;

      await prefs.setString(AccessApplyJournal.prefsKey, raw2);
      final secondFail = await store.backupCorruptRaw(raw2);
      expect(secondFail.ok, isFalse);
      expect(prefs.getString(AccessApplyJournal.prefsKey), raw2);
      expect(prefs.getString(AccessApplyJournal.corruptBackupKey), raw1, reason: 'first backup never overwritten');
      final secondKey = '${AccessApplyJournal.corruptBackupItemPrefix}${AccessApplyJournal.sha256Hex(raw2)}';
      expect(prefs.getString(secondKey), raw2, reason: 'content-addressed raw survives interrupted index write');

      platform.failSet = null;
      final secondRetry = await store.backupCorruptRaw(raw2);
      expect(secondRetry.ok, isTrue);
      expect(secondRetry.backupKey, secondKey);
      expect((await store.listCorruptBackups()).length, 2);
      expect(prefs.getString(secondKey), raw2);

      final cleared = await store.clearProtectedCorrupt(
        expectedRaw: raw2,
        backupKey: secondKey,
        expectedSha256: AccessApplyJournal.sha256Hex(raw2),
      );
      expect(cleared.ok, isTrue);
      expect(prefs.getString(AccessApplyJournal.prefsKey), isNull);
      expect(prefs.getString(AccessApplyJournal.corruptBackupKey), raw1);
      expect(prefs.getString(secondKey), raw2);
    });

    test('multi-record metadata records key, source, time, safe reason, sha256 and UTF-8 byte length', () async {
      const raw1 = '{"schemaVersion":99,"op":"未知版本"}';
      final fixture = await _backedFixture(raw: raw1);
      final entries1 = await fixture.store.listCorruptBackups();
      expect(entries1, hasLength(1));
      final e1 = entries1.single;
      expect(e1.key, AccessApplyJournal.corruptBackupKey);
      expect(e1.sourceKey, AccessApplyJournal.prefsKey);
      expect(e1.backedUpAt, greaterThan(0));
      expect(e1.reason, isNotEmpty);
      expect(e1.sha256, AccessApplyJournal.sha256Hex(raw1));
      expect(e1.length, utf8.encode(raw1).length);

      const raw2 = '{"ops":"错误字段类型"}';
      await fixture.prefs.setString(AccessApplyJournal.prefsKey, raw2);
      final b2 = await fixture.store.backupCorruptRaw(raw2, reason: 'journal_invalid_json');
      expect(b2.ok, isTrue);
      expect(b2.backupKey, isNot(e1.key));
      final entries2 = await fixture.store.listCorruptBackups();
      expect(entries2, hasLength(2));
      expect(fixture.prefs.getString(e1.key), raw1);
      expect(fixture.prefs.getString(b2.backupKey!), raw2);
      for (final entry in entries2) {
        final value = fixture.prefs.getString(entry.key)!;
        expect(entry.sha256, AccessApplyJournal.sha256Hex(value));
        expect(entry.length, utf8.encode(value).length);
        expect(entry.sourceKey, AccessApplyJournal.prefsKey);
      }
    });

    test('record-count and byte capacity limits never evict old backups and dedup still works', () async {
      _installPrefs({AccessApplyJournal.prefsKey: '{c1'});
      const store = PrefsAccessApplyStore(maxCorruptBackups: 2);
      final prefs = await SharedPreferences.getInstance();
      expect((await store.backupCorruptRaw('{c1')).ok, isTrue);
      await prefs.setString(AccessApplyJournal.prefsKey, '{c2');
      expect((await store.backupCorruptRaw('{c2')).ok, isTrue);

      await prefs.setString(AccessApplyJournal.prefsKey, '{c3');
      final third = await store.backupCorruptRaw('{c3');
      expect(third.ok, isFalse);
      expect(third.reason, 'backup_capacity_exceeded');
      expect(prefs.getString(AccessApplyJournal.prefsKey), '{c3');
      final dup = await store.backupCorruptRaw('{c2');
      expect(dup.ok, isTrue);
      expect(dup.alreadyPresent, isTrue);
      expect((await store.listCorruptBackups()), hasLength(2));
      expect(prefs.getString(AccessApplyJournal.corruptBackupKey), '{c1');

      _installPrefs({AccessApplyJournal.prefsKey: 'bad-a'});
      const byteStore = PrefsAccessApplyStore(maxCorruptBackupBytes: 8);
      final prefs2 = await SharedPreferences.getInstance();
      expect((await byteStore.backupCorruptRaw('bad-a')).ok, isTrue);
      await prefs2.setString(AccessApplyJournal.prefsKey, 'bad-b');
      final overBytes = await byteStore.backupCorruptRaw('bad-b');
      expect(overBytes.ok, isFalse);
      expect(overBytes.reason, 'backup_capacity_exceeded');
      expect(prefs2.getString(AccessApplyJournal.prefsKey), 'bad-b');
    });

    test('clearProtectedCorrupt refuses when active changed or backup removed, without deleting active', () async {
      final changed = await _backedFixture(raw: '{original-corrupt');
      await changed.prefs.setString(AccessApplyJournal.prefsKey, '{external-new-corrupt');
      final r1 = await changed.store.clearProtectedCorrupt(
        expectedRaw: changed.raw,
        backupKey: changed.backup.backupKey!,
        expectedSha256: changed.backup.sha256!,
      );
      expect(r1.ok, isFalse);
      expect(r1.reason, 'active_changed');
      expect(changed.prefs.getString(AccessApplyJournal.prefsKey), '{external-new-corrupt');

      final missingBackup = await _backedFixture(raw: '{backup-deleted-test');
      await missingBackup.prefs.remove(AccessApplyJournal.corruptBackupKey);
      await missingBackup.prefs.reload();
      final r2 = await missingBackup.store.clearProtectedCorrupt(
        expectedRaw: missingBackup.raw,
        backupKey: missingBackup.backup.backupKey!,
        expectedSha256: missingBackup.backup.sha256!,
      );
      expect(r2.ok, isFalse);
      expect(missingBackup.prefs.getString(AccessApplyJournal.prefsKey), missingBackup.raw);
    });

    test('clearProtectedCorrupt checks remove false, throw and post-remove reload value', () async {
      final f1 = await _backedFixture(raw: '{clear-false');
      f1.platform.failRemove = true;
      final r1 = await f1.store.clearProtectedCorrupt(
        expectedRaw: f1.raw,
        backupKey: f1.backup.backupKey!,
        expectedSha256: f1.backup.sha256!,
      );
      expect(r1.ok, isFalse);
      expect(r1.reason, 'clear_false');
      expect(f1.prefs.getString(AccessApplyJournal.prefsKey), f1.raw);

      final f2 = await _backedFixture(raw: '{clear-throw');
      f2.platform.throwRemove = true;
      final r2 = await f2.store.clearProtectedCorrupt(
        expectedRaw: f2.raw,
        backupKey: f2.backup.backupKey!,
        expectedSha256: f2.backup.sha256!,
      );
      expect(r2.ok, isFalse);
      expect(r2.reason, 'clear_exception');
      expect(f2.prefs.getString(AccessApplyJournal.prefsKey), f2.raw);

      final f3 = await _backedFixture(raw: '{clear-readback-mismatch');
      f3.platform.silentRemove.add(_activePlatformKey);
      final r3 = await f3.store.clearProtectedCorrupt(
        expectedRaw: f3.raw,
        backupKey: f3.backup.backupKey!,
        expectedSha256: f3.backup.sha256!,
      );
      expect(r3.ok, isFalse);
      expect(r3.reason, 'clear_readback_failed');
      await f3.prefs.reload();
      expect(f3.prefs.getString(AccessApplyJournal.prefsKey), f3.raw);
    });
  });

  group('controller corrupt protection, UI copy and begin/finish gates', () {
    testWidgets('backup failure shows unprotected copy; verified backup + retry clears active only', (tester) async {
      const broken = '{not-valid-ui-json';
      final platform = _installPrefs({
        AccessApplyJournal.prefsKey: broken,
        AccessSetupController.prefsKey: jsonEncode({
          'features': ['voice'],
          'skipped': [],
        }),
      });
      platform.failSet = (k) => k == _legacyBackupPlatformKey;
      usePhoneSurface(tester);
      await tester.pumpWidget(
        goldenApp(
          home: const SystemAccessPage(),
          brightness: Brightness.light,
          overrides: [
            operatingSystemProvider.overrideWithValue('android'),
            accessDriverProvider.overrideWithValue(FakeAccessDriver(readingsWith(offPhone, storage: true))),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(
                const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
              ),
            ),
            settingsProvider.overrideWith(_Settings.new),
          ],
        ),
      );
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final prefs = await SharedPreferences.getInstance();
      expect(find.text('尚未完成保护，原记录仍保留，请重试'), findsOneWidget);
      expect(find.text('已保留你的原始选择，点重试可重新开始'), findsNothing);
      final c = ProviderScope.containerOf(tester.element(find.byType(WidgetsApp)));
      expect(c.read(accessApplyProvider).corrupt, isTrue);
      expect(c.read(accessApplyProvider).backupProtected, isFalse);
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), broken);
      expect(prefs.getString(AccessApplyJournal.corruptBackupKey), isNull);

      await tester.tap(find.byKey(const ValueKey('access-apply-retry')));
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(c.read(accessApplyProvider).corrupt, isTrue);
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), broken);

      platform.failSet = null;
      await tester.tap(find.byKey(const ValueKey('access-apply-retry')));
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(c.read(accessApplyProvider).corrupt, isFalse);
      expect(find.byKey(const ValueKey('access-apply-pending')), findsNothing);
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), isNull);
      expect(prefs.getString(AccessApplyJournal.corruptBackupKey), broken);
      expect(prefs.containsKey(AccessSetupController.prefsKey), isTrue, reason: 'original selection survives');
      expect(tester.takeException(), isNull);
    });

    test('concurrent begin and finish during corrupt state never overwrite raw, memory or selection', () async {
      const broken = '{"schemaVersion":42,"payload":"private-corrupt-bytes"}';
      final platform = _installPrefs({
        AccessApplyJournal.prefsKey: broken,
        AccessSetupController.prefsKey: jsonEncode({
          'features': ['voice'],
          'skipped': [],
        }),
      });
      final c = _plainContainer();
      final apply = c.read(accessApplyProvider.notifier);
      c.read(accessSetupProvider);
      await _ticks(30);
      expect(c.read(accessApplyProvider).corrupt, isTrue);
      expect(c.read(accessApplyProvider).backupProtected, isTrue);

      final beforeWrites = platform.writes.where((k) => k == _activePlatformKey).length;
      final b1 = apply.begin(features: {AccessFeature.files}, skipped: const {});
      final b2 = apply.begin(features: {AccessFeature.voice}, skipped: const {});
      expect(await Future.wait([b1.durable, b2.durable]), [isFalse, isFalse]);

      c.read(accessSetupProvider.notifier).beginFinish();
      await c.read(accessSetupProvider.notifier).finish();
      await _ticks(20);
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), broken);
      expect(c.read(accessApplyProvider).journal, isNull, reason: 'memory journal not replaced by refused begin');
      expect(c.read(accessApplyProvider).corrupt, isTrue);
      expect(prefs.getString(AccessSetupController.prefsKey), isNotNull);
      expect(platform.writes.where((k) => k == _activePlatformKey).length, beforeWrites);

      // Explicit recovery releases slot only after verified backup and clear.
      await apply.retryNow();
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), isNull);
      expect(prefs.getString(AccessApplyJournal.corruptBackupKey), broken);

      // Preserved original selection can now run cleanly on the released slot.
      await c.read(accessSetupProvider.notifier).finish();
      await _ticks(30);
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), isNull);
      expect(prefs.containsKey(AccessSetupController.prefsKey), isFalse);
      expect(c.read(accessApplyProvider).hasPending, isFalse);
    });

    testWidgets('clear timeout keeps active and leaves a usable recovery path after underlying settles', (
      tester,
    ) async {
      final store = _HangingClearStore('{hanging-clear')..hangClear = true;
      await tester.pumpWidget(
        goldenApp(
          home: const SizedBox(),
          brightness: Brightness.light,
          overrides: [
            accessApplyStoreProvider.overrideWithValue(store),
            settingsProvider.overrideWith(_Settings.new),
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
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(scoped.read(accessApplyProvider).corrupt, isTrue);

      var done = false;
      final retry = scoped.read(accessApplyProvider.notifier).retryNow().whenComplete(() => done = true);
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(done, isTrue, reason: 'bounded caller timeout completed retry future');
      await retry;
      expect(scoped.read(accessApplyProvider).corrupt, isTrue);
      expect(store.raw, '{hanging-clear');

      store.hangClear = false;
      store.clearGate.complete();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // Now run an explicit retry on the settled store: slot clears cleanly.
      final retry2 = scoped.read(accessApplyProvider.notifier).retryNow();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await retry2;
      expect(store.raw, isNull);
      expect(scoped.read(accessApplyProvider).corrupt, isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}
