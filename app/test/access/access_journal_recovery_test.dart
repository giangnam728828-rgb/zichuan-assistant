// Journal recovery, coordination and write-failure behaviour.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/access_apply_state.dart';
import 'package:dsh_app/state/access_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../phone/support.dart';
import '../shell/golden_harness.dart';
import 'support.dart';

class _FailPrefsStore extends InMemorySharedPreferencesStore {
  _FailPrefsStore(Map<String, Object> data) : super.withData(data);

  bool failSetString = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (failSetString) return false;
    return super.setValue(valueType, key, value);
  }
}

class _Settings extends FakeSettings {
  _Settings() : super(const AppSettings(loaded: true));

  int calls = 0;
  bool fail = false;
  Completer<void>? hold;

  bool get phoneStorage => state.phoneStorage;

  @override
  Future<void> setPhoneStorage(bool value) async {
    calls++;
    final gate = hold;
    if (gate != null) await gate.future;
    if (fail) throw StateError('write failed');
    state = state.copyWith(phoneStorage: value);
  }
}

class _Store implements AccessApplyProtectedStore, AccessApplyRawStore {
  String? raw;
  String? backup;
  final backups = <String, String>{};
  int writes = 0;
  bool fail = false;
  bool failClear = false;
  bool failBackup = false;
  bool Function(AccessApplyJournal journal)? failWhen;

  @override
  Future<String?> readRaw() async => raw;

  @override
  Future<AccessApplyJournal?> read() async => AccessApplyJournal.decode(raw);

  @override
  Future<JournalRecord> readRecord() async => AccessApplyJournal.read(raw);

  @override
  Future<StoreMutationResult> writeOwned(
    AccessApplyJournal journal, {
    String? expectedRaw,
    bool createIfMissing = false,
  }) async {
    writes++;
    if (fail || (failWhen?.call(journal) ?? false)) {
      return StoreMutationResult.failure('write_false', raw);
    }
    if (createIfMissing && raw != null) return StoreMutationResult.failure('active_not_missing', raw);
    if (!createIfMissing && raw != expectedRaw) return StoreMutationResult.failure('active_changed', raw);
    final current = AccessApplyJournal.read(raw);
    if (current.status == JournalRecordStatus.corrupt) {
      return StoreMutationResult.failure('active_corrupt_unprotected', raw);
    }
    if (current.status == JournalRecordStatus.valid && current.journal!.operationId != journal.operationId) {
      return StoreMutationResult.failure('other_operation_owns_slot', raw);
    }
    raw = jsonEncode(journal.toJson());
    return StoreMutationResult.success('verified', raw);
  }

  @override
  Future<bool> write(AccessApplyJournal journal) async =>
      (await writeOwned(journal, expectedRaw: raw, createIfMissing: raw == null)).ok;

  @override
  Future<StoreMutationResult> clearOwned({required String operationId, required String expectedRaw}) async {
    final current = AccessApplyJournal.read(raw);
    if (current.status == JournalRecordStatus.missing) return StoreMutationResult.success('already_missing', null);
    if (failClear) return StoreMutationResult.failure('clear_false', raw);
    if (current.status != JournalRecordStatus.valid ||
        current.journal!.operationId != operationId ||
        raw != expectedRaw) {
      return StoreMutationResult.failure('active_changed', raw);
    }
    raw = null;
    return StoreMutationResult.success('cleared_verified', null);
  }

  @override
  Future<bool> clear() async {
    if (raw != null && AccessApplyJournal.read(raw).status == JournalRecordStatus.corrupt) return false;
    raw = null;
    return true;
  }

  @override
  Future<bool> clearIfOperation(String operationId) async =>
      (await clearOwned(operationId: operationId, expectedRaw: raw ?? '')).ok || raw == null;

  @override
  Future<BackupOutcome> backupCorruptRaw(String expectedRaw, {String reason = 'journal_corrupt'}) async {
    if (failBackup) return const BackupOutcome(ok: false, reason: 'backup_write_false', backupCount: 0);
    final hash = AccessApplyJournal.sha256Hex(expectedRaw);
    for (final entry in backups.entries) {
      if (entry.value == expectedRaw) {
        backup ??= entry.value;
        return BackupOutcome(
          ok: true,
          reason: 'already_backed_up',
          backupKey: entry.key,
          sha256: hash,
          alreadyPresent: true,
          backupCount: backups.length,
        );
      }
    }
    final key = backups.isEmpty ? AccessApplyJournal.corruptBackupKey : 'item-$hash';
    backups[key] = expectedRaw;
    backup ??= expectedRaw;
    return BackupOutcome(
      ok: true,
      reason: 'backed_up_and_verified',
      backupKey: key,
      sha256: hash,
      backupCount: backups.length,
    );
  }

  @override
  Future<void> backupCorrupt() async {
    if (raw != null && AccessApplyJournal.read(raw).status == JournalRecordStatus.corrupt) {
      await backupCorruptRaw(raw!);
    }
  }

  @override
  Future<StoreMutationResult> clearProtectedCorrupt({
    required String expectedRaw,
    required String backupKey,
    required String expectedSha256,
  }) async {
    if (raw == null) return StoreMutationResult.success('already_missing', null);
    if (failClear) return StoreMutationResult.failure('clear_false', raw);
    if (raw != expectedRaw || backupKey.isEmpty || backups[backupKey] != expectedRaw) {
      return StoreMutationResult.failure('backup_or_raw_mismatch', raw);
    }
    if (AccessApplyJournal.sha256Hex(backups[backupKey]!) != expectedSha256) {
      return StoreMutationResult.failure('backup_hash_mismatch', raw);
    }
    raw = null;
    return StoreMutationResult.success('cleared_verified', null);
  }

  @override
  Future<bool> clearCorrupt() async {
    final current = AccessApplyJournal.read(raw);
    if (current.status != JournalRecordStatus.corrupt || raw == null) return false;
    final b = await backupCorruptRaw(raw!);
    if (!b.ok) return false;
    return (await clearProtectedCorrupt(expectedRaw: raw!, backupKey: b.backupKey!, expectedSha256: b.sha256!)).ok;
  }

  @override
  Future<List<CorruptBackupEntry>> listCorruptBackups() async => [
    for (final e in backups.entries)
      CorruptBackupEntry(
        key: e.key,
        sourceKey: AccessApplyJournal.prefsKey,
        backedUpAt: 1,
        reason: 'test',
        sha256: AccessApplyJournal.sha256Hex(e.value),
        length: utf8.encode(e.value).length,
      ),
  ];
}

class _GatedStore extends _Store {
  final gate = Completer<void>();
  bool _first = true;

  @override
  Future<JournalRecord> readRecord() async {
    if (_first) {
      _first = false;
      await gate.future;
    }
    return super.readRecord();
  }

  @override
  Future<String?> readRaw() async {
    final record = await readRecord();
    return record.raw;
  }
}

AccessApplyJournal _journal({
  String id = 'op-1',
  List<String> features = const ['files'],
  Map<AccessApplyOpKind, AccessApplyOp>? ops,
}) => AccessApplyJournal(
  operationId: id,
  createdAt: 1,
  updatedAt: 2,
  features: features,
  skipped: const [],
  ops:
      ops ??
      {
        if (features.contains('files')) AccessApplyOpKind.files: const AccessApplyOp(kind: AccessApplyOpKind.files),
        if (features.contains('phone')) ...{
          AccessApplyOpKind.phoneEnable: const AccessApplyOp(kind: AccessApplyOpKind.phoneEnable),
          AccessApplyOpKind.phoneConfirmMode: const AccessApplyOp(kind: AccessApplyOpKind.phoneConfirmMode),
        },
      },
);

Future<void> _ticks([int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

ProviderContainer _container({
  required AccessApplyStore store,
  AccessReadings readings = offPhone,
  _Settings? settings,
  FakeEngine? engine,
}) {
  final c = ProviderContainer(
    overrides: [
      accessApplyStoreProvider.overrideWithValue(store),
      settingsProvider.overrideWith(() => settings ?? _Settings()),
      localRuntimeProvider.overrideWith(
        engine != null
            ? () => engine
            : () => FakeRuntime(
                const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
              ),
      ),
      accessDriverProvider.overrideWithValue(FakeAccessDriver(readings)),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a damaged journal is a recoverable state; raw record and selection stay', () async {
    const broken = '{not valid json';
    final store = _Store()..raw = broken;
    SharedPreferences.setMockInitialValues({
      AccessSetupController.prefsKey: jsonEncode({
        'features': ['voice'],
        'skipped': [],
      }),
    });
    final c = _container(store: store);
    c.read(accessApplyProvider);
    c.read(accessSetupProvider);
    await _ticks();
    expect(c.read(accessApplyProvider).corrupt, isTrue);
    expect(c.read(accessApplyProvider).hasPending, isTrue);
    expect(store.raw, broken, reason: 'raw is not deleted while recovering');
    expect(store.backup, broken);
    expect(c.read(accessSetupProvider).features, {AccessFeature.voice});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(AccessSetupController.prefsKey), isTrue);

    await c.read(accessApplyProvider.notifier).retryNow();
    await _ticks();
    expect(c.read(accessApplyProvider).corrupt, isFalse);
    expect(store.raw, isNull, reason: 'explicit retry releases the slot after keeping a copy');
    expect(store.backup, broken);
    expect(prefs.containsKey(AccessSetupController.prefsKey), isTrue);
  });

  test('A-01 a failed write is retried in the same process and succeeds', () async {
    final store = _Store()..fail = true;
    final settings = _Settings();
    SharedPreferences.setMockInitialValues({
      AccessSetupController.prefsKey: jsonEncode({
        'features': ['files'],
        'skipped': [],
      }),
    });
    final c = _container(store: store, settings: settings, readings: readingsWith(offPhone, storage: true));
    c.read(accessApplyProvider);
    c.read(accessSetupProvider);
    await _ticks();

    final first = c
        .read(accessApplyProvider.notifier)
        .begin(features: {AccessFeature.files}, skipped: {}, readings: readingsWith(offPhone, storage: true));
    expect(await first.durable, isFalse);
    expect(settings.calls, 0);

    store.fail = false;
    await c.read(accessApplyProvider.notifier).retryNow();
    await _ticks();
    expect(store.writes, greaterThanOrEqualTo(2));
    expect(settings.phoneStorage, isTrue);
    expect(settings.calls, 1);
    expect(c.read(accessApplyProvider).hasPending, isFalse);
  });

  test('A-09 a failed finish can be submitted again and only one batch runs', () async {
    final store = _Store()..fail = true;
    final settings = _Settings();
    SharedPreferences.setMockInitialValues({
      AccessSetupController.prefsKey: jsonEncode({
        'features': ['files'],
        'skipped': [],
      }),
    });
    final c = _container(store: store, settings: settings, readings: readingsWith(offPhone, storage: true));
    c.read(accessApplyProvider);
    c.read(accessSetupProvider);
    await _ticks();

    await c.read(accessSetupProvider.notifier).finish();
    expect(settings.calls, 0);
    expect(store.raw, isNull, reason: 'nothing became durable');

    store.fail = false;
    await c.read(accessSetupProvider.notifier).finish();
    await _ticks();
    expect(settings.phoneStorage, isTrue);
    expect(settings.calls, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(AccessSetupController.prefsKey), isFalse);

    await c.read(accessSetupProvider.notifier).finish();
    await _ticks();
    expect(settings.calls, 1, reason: 'a durable batch is never created twice');
  });

  test('A-12 a failed running intent stops the side effect', () async {
    final store = _Store()..failWhen = ((j) => j.ops.values.any((o) => o.state == AccessApplyOpState.running));
    final settings = _Settings();
    final c = _container(store: store, settings: settings, readings: readingsWith(offPhone, storage: true));
    c.read(accessApplyProvider);
    await _ticks();
    final acceptance = c
        .read(accessApplyProvider.notifier)
        .begin(features: {AccessFeature.files}, skipped: {}, readings: readingsWith(offPhone, storage: true));
    expect(await acceptance.durable, isTrue);
    await _ticks();
    expect(settings.calls, 0, reason: 'no side effect before the running intent is durable');
    final op = c.read(accessApplyProvider).journal!.ops[AccessApplyOpKind.files]!;
    expect(op.error, 'journal_intent_write_failed');
    expect(c.read(accessApplyProvider).running, isFalse);
  });

  test('A-12 a failed result write stops the next operation', () async {
    final phone = FakePhoneNative(status: phoneStatus(enabled: false))..install();
    final store = _Store()..failWhen = ((j) => j.ops[AccessApplyOpKind.files]?.state == AccessApplyOpState.applied);
    final settings = _Settings();
    final c = _container(store: store, settings: settings, readings: readingsWith(offPhone, storage: true));
    c.read(accessApplyProvider);
    await _ticks();
    final acceptance = c
        .read(accessApplyProvider.notifier)
        .begin(
          features: {AccessFeature.files, AccessFeature.phone},
          skipped: {},
          readings: readingsWith(offPhone, storage: true),
        );
    expect(await acceptance.durable, isTrue);
    await _ticks();
    expect(settings.phoneStorage, isTrue);
    expect(phone.methods, isNot(contains('setEnabled')), reason: 'next operation must not start');
    final journal = c.read(accessApplyProvider).journal!;
    expect(journal.ops[AccessApplyOpKind.files]?.error, 'journal_result_write_failed');
    expect(journal.ops[AccessApplyOpKind.phoneEnable]?.state, AccessApplyOpState.pending);
    expect(c.read(accessApplyProvider).running, isFalse);
  });

  test('A-03 begin during a slow recovery never overwrites the older batch', () async {
    final store = _GatedStore()..raw = jsonEncode(_journal(id: 'old').toJson());
    final c = _container(store: store, readings: offPhone);
    c.read(accessApplyProvider);
    await _ticks(2);
    final acceptance = c.read(accessApplyProvider.notifier).begin(features: {AccessFeature.voice}, skipped: {});
    store.gate.complete();
    expect(await acceptance.durable, isFalse);
    await _ticks();
    expect(c.read(accessApplyProvider).journal?.operationId, 'old');
    expect(AccessApplyJournal.operationIdOf(store.raw), 'old');
  });

  test('A-03 cleanup only clears the journal it owns', () async {
    SharedPreferences.setMockInitialValues({AccessApplyJournal.prefsKey: jsonEncode(_journal(id: 'new').toJson())});
    const store = PrefsAccessApplyStore();
    expect(await store.clearIfOperation('old'), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AccessApplyJournal.prefsKey), isNotNull);
    expect(await store.clearIfOperation('new'), isTrue);
    expect(prefs.getString(AccessApplyJournal.prefsKey), isNull);
  });

  test('A-03 automatic recovery respects backoff; manual retry does not', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final store = _Store()
      ..raw = jsonEncode(
        _journal(
          ops: {
            AccessApplyOpKind.files: AccessApplyOp(
              kind: AccessApplyOpKind.files,
              state: AccessApplyOpState.pending,
              attempts: 2,
              updatedAt: now,
            ),
          },
        ).toJson(),
      );
    final settings = _Settings();
    final c = _container(store: store, settings: settings, readings: readingsWith(offPhone, storage: true));
    c.read(accessApplyProvider);
    await _ticks();
    expect(settings.calls, 0, reason: 'auto restore within backoff does not replay');
    await c.read(accessApplyProvider.notifier).retryNow();
    await _ticks();
    expect(settings.calls, 1, reason: 'manual retry bypasses backoff');
    expect(settings.phoneStorage, isTrue);
  });

  test('A-07 repeated enable does not repeat setEnabled or engine restart', () async {
    final phone = FakePhoneNative(status: phoneStatus(enabled: false))..install();
    final engine = FakeEngine(RuntimePhase.starting);
    final store = _Store();
    final c = _container(store: store, readings: offPhone, engine: engine);
    c.read(accessApplyProvider);
    await _ticks();
    final apply = c.read(accessApplyProvider.notifier);
    final first = apply.begin(features: {AccessFeature.phone}, skipped: {});
    expect(await first.durable, isTrue);
    await _ticks(30);
    expect(phone.callsOf('setEnabled').length, 1);
    expect(engine.starts.length, 1);
    expect(engine.stops, 1);

    final second = apply.begin(features: {AccessFeature.phone}, skipped: {});
    expect(await second.durable, isTrue);
    await _ticks(30);
    expect(phone.callsOf('setEnabled').length, 1, reason: 'already enabled');
    expect(engine.starts.length, 1, reason: 'single necessary restart');
  });

  test('A-11 concurrent retryNow on a backoff journal applies only once', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final store = _Store()
      ..raw = jsonEncode(
        _journal(
          ops: {
            AccessApplyOpKind.files: AccessApplyOp(
              kind: AccessApplyOpKind.files,
              state: AccessApplyOpState.pending,
              attempts: 2,
              updatedAt: now,
            ),
          },
        ).toJson(),
      );
    final settings = _Settings();
    final c = _container(store: store, settings: settings, readings: readingsWith(offPhone, storage: true));
    c.read(accessApplyProvider);
    await _ticks();
    expect(settings.calls, 0);
    final apply = c.read(accessApplyProvider.notifier);
    await Future.wait([apply.retryNow(), apply.retryNow(), apply.retryNow()]);
    await _ticks();
    expect(settings.calls, 1);
    expect(settings.phoneStorage, isTrue);
  });
  test('A-12 failed selection saves do not pretend success and keep the old choice', () async {
    final store = _FailPrefsStore({
      'flutter.${AccessSetupController.prefsKey}': jsonEncode({
        'features': ['voice'],
        'skipped': [],
      }),
    });
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferences.resetStatic();
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(accessSetupProvider);
    await _ticks();
    expect(c.read(accessSetupProvider).features, {AccessFeature.voice});

    store.failSetString = true;
    await c.read(accessSetupProvider.notifier).choose({AccessFeature.files});
    expect(c.read(accessSetupProvider).features, {AccessFeature.voice});

    await c.read(accessSetupProvider.notifier).skip(AccessItem.popup);
    expect(c.read(accessSetupProvider).skipped, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AccessSetupController.prefsKey), contains('voice'));
  });
}
