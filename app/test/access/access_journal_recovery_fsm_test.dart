// Stage 2 (P0-2): fail-closed recovery state machine. missing / valid / corrupt /
// readFailure / timeout are never conflated, and every write/clear checks its
// return value and ownership.

import 'dart:async';
import 'dart:collection';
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
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import '../shell/golden_harness.dart';
import 'support.dart';

const _pkActive = 'flutter.${AccessApplyJournal.prefsKey}';
const _pkLegacyBackup = 'flutter.${AccessApplyJournal.corruptBackupKey}';

class _BackendPlatform extends InMemorySharedPreferencesStore {
  _BackendPlatform(Map<String, Object> initial) : super.withData(initial);

  bool throwReads = false;
  Completer<void>? readGate;
  int setCallsActive = 0;
  int removeCallsActive = 0;

  @override
  Future<Map<String, Object>> getAll() => _backendRead(GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')));

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) => _backendRead(parameters);

  Future<Map<String, Object>> _backendRead(GetAllParameters parameters) async {
    if (throwReads) throw StateError('injected prefs read failure');
    final gate = readGate;
    if (gate != null) await gate.future;
    return super.getAllWithParameters(parameters);
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == _pkActive) setCallsActive++;
    return super.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) async {
    if (key == _pkActive) removeCallsActive++;
    return super.remove(key);
  }

  Future<String?> groundTruthActive() async {
    final map = await super.getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')));
    return map[_pkActive] as String?;
  }

  Future<String?> groundTruthLegacyBackup() async {
    final map = await super.getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')));
    return map[_pkLegacyBackup] as String?;
  }
}

_BackendPlatform _installBackend(Map<String, Object> values) {
  final previous = SharedPreferencesStorePlatform.instance;
  final platform = _BackendPlatform({for (final e in values.entries) 'flutter.${e.key}': e.value});
  SharedPreferencesStorePlatform.instance = platform;
  SharedPreferences.resetStatic();
  addTearDown(() {
    platform.readGate?.complete();
    SharedPreferencesStorePlatform.instance = previous;
    SharedPreferences.resetStatic();
  });
  return platform;
}

class _FsmStore implements AccessApplyProtectedStore {
  _FsmStore(this.raw);

  String? raw;
  final Map<String, String> backups = {};
  final calls = <String>[];
  final Queue<Future<JournalRecord> Function()> readQueue = Queue<Future<JournalRecord> Function()>();
  bool throwRead = false;
  Completer<JournalRecord>? readCompleter;
  bool failBackup = false;
  int backupCalls = 0;

  bool failClear = false;
  bool throwClear = false;
  Completer<void>? clearGate;
  int clearOwnedCalls = 0;
  int clearProtectedCalls = 0;

  @override
  Future<JournalRecord> readRecord() async {
    calls.add('readRecord');
    if (readQueue.isNotEmpty) return readQueue.removeFirst()();
    if (throwRead) throw StateError('injected read throw');
    final pending = readCompleter;
    if (pending != null) return pending.future;
    return AccessApplyJournal.read(raw);
  }

  @override
  Future<StoreMutationResult> writeOwned(
    AccessApplyJournal journal, {
    String? expectedRaw,
    bool createIfMissing = false,
  }) async {
    calls.add('writeOwned');
    if (createIfMissing && raw != null) return StoreMutationResult.failure('active_not_missing', raw);
    if (!createIfMissing && raw != expectedRaw) return StoreMutationResult.failure('active_changed', raw);
    if (AccessApplyJournal.read(raw ?? '').status == JournalRecordStatus.corrupt && raw != null) {
      return StoreMutationResult.failure('active_corrupt_unprotected', raw);
    }
    raw = jsonEncode(journal.toJson());
    return StoreMutationResult.success('verified', raw);
  }

  @override
  Future<StoreMutationResult> clearOwned({required String operationId, required String expectedRaw}) async {
    calls.add('clearOwned');
    clearOwnedCalls++;
    if (throwClear) throw StateError('injected clearOwned throw');
    if (clearGate != null) {
      await clearGate!.future;
      return StoreMutationResult.failure('clear_late_false', raw);
    }
    if (failClear) return StoreMutationResult.failure('clear_false', raw);
    if (raw == null) return StoreMutationResult.success('already_missing', null);
    final record = AccessApplyJournal.read(raw);
    if (record.status != JournalRecordStatus.valid ||
        record.journal!.operationId != operationId ||
        raw != expectedRaw) {
      return StoreMutationResult.failure('active_changed', raw);
    }
    raw = null;
    return StoreMutationResult.success('cleared_verified', null);
  }

  @override
  Future<BackupOutcome> backupCorruptRaw(String expectedRaw, {String reason = 'journal_corrupt'}) async {
    calls.add('backupCorruptRaw');
    backupCalls++;
    if (failBackup) return const BackupOutcome(ok: false, reason: 'backup_write_false');
    for (final e in backups.entries) {
      if (e.value == expectedRaw) {
        return BackupOutcome(
          ok: true,
          reason: 'already_backed_up',
          backupKey: e.key,
          sha256: AccessApplyJournal.sha256Hex(expectedRaw),
          alreadyPresent: true,
          backupCount: backups.length,
        );
      }
    }
    final key = backups.isEmpty ? AccessApplyJournal.corruptBackupKey : 'bk-${backups.length}';
    backups[key] = expectedRaw;
    return BackupOutcome(
      ok: true,
      reason: 'verified',
      backupKey: key,
      sha256: AccessApplyJournal.sha256Hex(expectedRaw),
      backupCount: backups.length,
    );
  }

  @override
  Future<StoreMutationResult> clearProtectedCorrupt({
    required String expectedRaw,
    required String backupKey,
    required String expectedSha256,
  }) async {
    calls.add('clearProtectedCorrupt');
    clearProtectedCalls++;
    if (throwClear) throw StateError('injected clearProtected throw');
    final gate = clearGate;
    if (gate != null) {
      await gate.future;
      // Once caller timed out and test clears gate, simulate a failed platform
      // remove so late completion cannot silently erase data behind the UI.
      return StoreMutationResult.failure('clear_late_false', raw);
    }
    if (failClear) return StoreMutationResult.failure('clear_false', raw);
    if (raw == null) return StoreMutationResult.success('already_missing', null);
    if (raw != expectedRaw || backups[backupKey] != expectedRaw) {
      return StoreMutationResult.failure('active_changed_or_backup', raw);
    }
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

/// Delegates to a real PrefsAccessApplyStore while allowing an external write
/// strictly between controller backup and conditional clear.
class _InterleaveStoreProxy implements AccessApplyProtectedStore {
  _InterleaveStoreProxy(this.delegate);

  final PrefsAccessApplyStore delegate;
  Future<void> Function()? beforeProtectedClear;

  @override
  Future<JournalRecord> readRecord() => delegate.readRecord();

  @override
  Future<StoreMutationResult> writeOwned(
    AccessApplyJournal journal, {
    String? expectedRaw,
    bool createIfMissing = false,
  }) => delegate.writeOwned(journal, expectedRaw: expectedRaw, createIfMissing: createIfMissing);

  @override
  Future<StoreMutationResult> clearOwned({required String operationId, required String expectedRaw}) =>
      delegate.clearOwned(operationId: operationId, expectedRaw: expectedRaw);

  @override
  Future<BackupOutcome> backupCorruptRaw(String expectedRaw, {String reason = 'journal_corrupt'}) =>
      delegate.backupCorruptRaw(expectedRaw, reason: reason);

  @override
  Future<StoreMutationResult> clearProtectedCorrupt({
    required String expectedRaw,
    required String backupKey,
    required String expectedSha256,
  }) async {
    await beforeProtectedClear?.call();
    return delegate.clearProtectedCorrupt(
      expectedRaw: expectedRaw,
      backupKey: backupKey,
      expectedSha256: expectedSha256,
    );
  }

  @override
  Future<List<CorruptBackupEntry>> listCorruptBackups() => delegate.listCorruptBackups();

  @override
  Future<AccessApplyJournal?> read() => delegate.read();

  @override
  Future<bool> write(AccessApplyJournal journal) => delegate.write(journal);

  @override
  Future<bool> clear() => delegate.clear();
}

AccessApplyJournal _journal({String id = 'op-1', bool applied = false}) => AccessApplyJournal(
  operationId: id,
  createdAt: 1,
  updatedAt: 2,
  features: const ['files'],
  skipped: const [],
  ops: {
    AccessApplyOpKind.files: AccessApplyOp(
      kind: AccessApplyOpKind.files,
      state: applied ? AccessApplyOpState.applied : AccessApplyOpState.pending,
    ),
  },
);

class _Settings extends FakeSettings {
  _Settings() : super(const AppSettings(loaded: true));

  int calls = 0;

  @override
  Future<void> setPhoneStorage(bool value) async {
    calls++;
    state = state.copyWith(phoneStorage: value);
  }
}

ProviderContainer _containerWithStore(AccessApplyStore store, {_Settings? settings}) {
  final c = ProviderContainer(
    overrides: [
      accessApplyStoreProvider.overrideWithValue(store),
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

Future<void> _ticks([int n = 25]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<void> _pump(WidgetTester tester, [int n = 30]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

List<Override> _uiOverrides(AccessApplyStore store) => [
  accessApplyStoreProvider.overrideWithValue(store),
  operatingSystemProvider.overrideWithValue('android'),
  accessDriverProvider.overrideWithValue(FakeAccessDriver(readingsWith(offPhone, storage: true))),
  settingsProvider.overrideWith(_Settings.new),
  localRuntimeProvider.overrideWith(
    () => FakeRuntime(const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled))),
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('five-state fail-closed recovery', () {
    test('only explicit missing takes no-pending-batch branch; readFailure touches neither backup nor store', () async {
      const broken = '{"broken":"raw"}';
      final missingStore = _FsmStore(null);
      final c1 = _containerWithStore(missingStore);
      c1.read(accessApplyProvider);
      await _ticks();
      expect(c1.read(accessApplyProvider).hasPending, isFalse);
      expect(c1.read(accessApplyProvider).journalStatus, JournalRecordStatus.missing);
      expect(missingStore.calls.where((c) => c != 'readRecord'), isEmpty);

      final store = _FsmStore(broken)..throwRead = true;
      final c = _containerWithStore(store);
      c.read(accessApplyProvider);
      await _ticks();
      final s = c.read(accessApplyProvider);
      expect(s.journalStatus, JournalRecordStatus.readFailure);
      expect(s.corrupt, isFalse);
      expect(s.hasPending, isTrue);
      expect(store.raw, broken);
      expect(store.calls, everyElement('readRecord'));

      final begin = c.read(accessApplyProvider.notifier).begin(features: {AccessFeature.voice}, skipped: const {});
      expect(await begin.durable, isFalse);
      await c.read(accessApplyProvider.notifier).recoverCorrupt();
      expect(store.raw, broken);
      expect(c.read(accessApplyProvider).journalStatus, JournalRecordStatus.readFailure);
      expect(store.backupCalls, 0);
      expect(store.clearProtectedCalls, 0);
      expect(store.clearOwnedCalls, 0);

      // Once the backend answers again, retry re-reads current raw and protects it.
      store.throwRead = false;
      await c.read(accessApplyProvider.notifier).retryNow();
      await _ticks();
      expect(store.raw, isNull);
      expect(store.backups.values.single, broken);
      expect(c.read(accessApplyProvider).hasPending, isFalse);
    });

    test('real SharedPreferences getAll failure maps to readFailure and backend bytes stay untouched', () async {
      const raw = '{"schemaVersion":"wrong-type-secret"}';
      final platform = _installBackend({AccessApplyJournal.prefsKey: raw})..throwReads = true;
      final c = _plainPrefsContainer();
      c.read(accessApplyProvider);
      await _ticks(30);
      final s = c.read(accessApplyProvider);
      expect(s.journalStatus, JournalRecordStatus.readFailure);
      expect(s.corrupt, isFalse);
      expect(platform.setCallsActive, 0);
      expect(platform.removeCallsActive, 0);
      expect(await platform.groundTruthActive(), raw);
      expect(await platform.groundTruthLegacyBackup(), isNull);
      final acc = c.read(accessApplyProvider.notifier).begin(features: {AccessFeature.files}, skipped: const {});
      expect(await acc.durable, isFalse);
      expect(platform.setCallsActive, 0);
    });

    testWidgets(
      'read timeout reports unknown UI, never writes/deletes, and late read result triggers no destructive action',
      (tester) async {
        const broken = '{hung-read-original';
        final store = _FsmStore(broken)..readCompleter = Completer<JournalRecord>();
        usePhoneSurface(tester);
        await tester.pumpWidget(
          goldenApp(home: const SystemAccessPage(), brightness: Brightness.light, overrides: _uiOverrides(store)),
        );
        await _pump(tester, 10);
        expect(store.readCompleter, isNotNull);
        expect(store.backupCalls, 0);
        expect(store.raw, broken);

        await _pump(tester, 45); // cross the 4s bounded read wait
        final c = ProviderScope.containerOf(tester.element(find.byType(WidgetsApp)));
        expect(c.read(accessApplyProvider).journalStatus, JournalRecordStatus.timeout);
        expect(c.read(accessApplyProvider).corrupt, isFalse);
        expect(find.text('暂时无法读取设置记录'), findsOneWidget);
        expect(find.text('恢复状态未知，原记录仍保留，请重试'), findsOneWidget);

        // Underlying read finishes late with corrupt data: timed-out round must not
        // clear, overwrite or convert it into a clean state on its own.
        store.readCompleter!.complete(JournalRecord.corrupt(broken, 'journal_invalid_json'));
        store.readCompleter = null;
        await _pump(tester, 10);
        expect(store.raw, broken);
        expect(store.clearProtectedCalls, 0);
        expect(store.backupCalls, 0);

        // Explicit user retry starts a fresh typed read and runs full protection.
        await tester.tap(find.byKey(const ValueKey('access-apply-retry')));
        await _pump(tester, 30);
        expect(store.raw, isNull);
        expect(store.backups.values.single, broken);
        expect(tester.takeException(), isNull);
      },
    );

    test('unknown schema, wrong root/field types and empty string are corrupt with exact raw retained', () async {
      final badInputs = <String>[
        '',
        'null',
        '[1,2,3]',
        '"string-root"',
        '{"schemaVersion":2,"operationId":"x"}',
        '{"schemaVersion":"1","operationId":"x"}',
        '{"schemaVersion":1,"operationId":123}',
        jsonEncode({
          'schemaVersion': 1,
          'operationId': 'wrong-ops',
          'createdAt': 1,
          'updatedAt': 1,
          'selectedFeatures': ['files'],
          'skippedItems': <String>[],
          'ops': <Object?>[],
        }),
      ];
      for (final raw in badInputs) {
        final store = _FsmStore(raw);
        final c = _containerWithStore(store);
        c.read(accessApplyProvider);
        await _ticks(30);
        expect(c.read(accessApplyProvider).corrupt, isTrue, reason: raw);
        expect(store.raw, raw, reason: 'active raw exact before explicit recovery');
        await c.read(accessApplyProvider.notifier).recoverCorrupt();
        expect(store.raw, isNull);
        expect(store.backups.values.single, raw, reason: 'backup preserves exact raw bytes/string for: $raw');
        expect(c.read(accessApplyProvider).hasPending, isFalse);
      }
    });
  });

  group('conditional clear, version binding and completion cleanup', () {
    test('active changed externally between backup and clear preserves external raw byte-for-byte', () async {
      const original = '{original-external-change-test';
      const external = '{"operationId":"newer-external","schemaVersion":88}';
      final platform = _installBackend({
        AccessApplyJournal.prefsKey: original,
        AccessSetupController.prefsKey: jsonEncode({
          'features': ['voice'],
          'skipped': <String>[],
        }),
      });
      final proxy = _InterleaveStoreProxy(const PrefsAccessApplyStore());
      final c = _containerWithStore(proxy);
      c.read(accessApplyProvider);
      c.read(accessSetupProvider);
      await _ticks(30);
      expect(c.read(accessApplyProvider).backupProtected, isTrue);

      proxy.beforeProtectedClear = () async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(AccessApplyJournal.prefsKey, external);
      };
      await c.read(accessApplyProvider.notifier).recoverCorrupt();
      await _ticks();

      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(
        prefs.getString(AccessApplyJournal.prefsKey),
        external,
        reason: 'newer external active preserved verbatim',
      );
      expect(
        prefs.getString(AccessApplyJournal.corruptBackupKey),
        original,
        reason: 'original corrupt is still backed up',
      );
      expect(
        prefs.getString(AccessSetupController.prefsKey),
        isNotNull,
        reason: 'selection kept because slot not released',
      );
      final state = c.read(accessApplyProvider);
      expect(state.corrupt, isTrue);
      expect(state.recoverError, 'active_changed');
      expect(state.clearPending, isTrue);
      expect(await platform.groundTruthActive(), external);
    });

    test('corrupt clear false / throw / timeout never claim completion; later retry clears cleanly', () async {
      // clear false
      final s1 = _FsmStore('{cf')..failClear = true;
      final c1 = _containerWithStore(s1);
      c1.read(accessApplyProvider);
      await _ticks(20);
      await c1.read(accessApplyProvider.notifier).recoverCorrupt();
      expect(s1.raw, '{cf');
      expect(s1.backups.values.single, '{cf');
      expect(c1.read(accessApplyProvider).corrupt, isTrue);
      expect(c1.read(accessApplyProvider).clearPending, isTrue);
      s1.failClear = false;
      await c1.read(accessApplyProvider.notifier).retryNow();
      expect(s1.raw, isNull);
      expect(c1.read(accessApplyProvider).hasPending, isFalse);

      // clear throw
      final s2 = _FsmStore('{ct')..throwClear = true;
      final c2 = _containerWithStore(s2);
      c2.read(accessApplyProvider);
      await _ticks(20);
      await c2.read(accessApplyProvider.notifier).recoverCorrupt();
      expect(s2.raw, '{ct');
      expect(c2.read(accessApplyProvider).corrupt, isTrue);
      expect(c2.read(accessApplyProvider).clearPending, isTrue);
      s2.throwClear = false;
      await c2.read(accessApplyProvider.notifier).retryNow();
      expect(s2.raw, isNull);
    });

    testWidgets('corrupt clear timeout keeps active and selection; explicit retry after settle succeeds', (
      tester,
    ) async {
      final store = _FsmStore('{clear-timeout')..clearGate = Completer<void>();
      usePhoneSurface(tester);
      await tester.pumpWidget(
        goldenApp(home: const SystemAccessPage(), brightness: Brightness.light, overrides: _uiOverrides(store)),
      );
      await _pump(tester, 20);
      await tester.tap(find.byKey(const ValueKey('access-apply-retry')));
      await _pump(tester, 50);
      final c = ProviderScope.containerOf(tester.element(find.byType(WidgetsApp)));
      expect(c.read(accessApplyProvider).corrupt, isTrue);
      expect(c.read(accessApplyProvider).clearPending, isTrue);
      expect(store.raw, '{clear-timeout');

      store.clearGate!.complete();
      store.clearGate = null;
      await _pump(tester, 10);
      expect(store.raw, '{clear-timeout');

      await tester.tap(find.byKey(const ValueKey('access-apply-retry')));
      await _pump(tester, 30);
      expect(store.raw, isNull);
      expect(store.backups.values.single, '{clear-timeout');
      expect(c.read(accessApplyProvider).hasPending, isFalse);
    });

    for (final mode in ['false', 'throw', 'timeout']) {
      testWidgets('completed Journal clear $mode is shown as not finished and retried without replaying ops', (
        tester,
      ) async {
        final store = _FsmStore(jsonEncode(_journal(id: 'done-$mode', applied: true).toJson()));
        final settings = _Settings();
        if (mode == 'false') store.failClear = true;
        if (mode == 'throw') store.throwClear = true;
        if (mode == 'timeout') store.clearGate = Completer<void>();

        final container = ProviderContainer(
          overrides: [
            accessApplyStoreProvider.overrideWithValue(store),
            settingsProvider.overrideWith(() => settings),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(
                const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
              ),
            ),
            accessDriverProvider.overrideWithValue(FakeAccessDriver(readingsWith(offPhone, storage: true))),
            operatingSystemProvider.overrideWithValue('android'),
          ],
        );
        addTearDown(container.dispose);
        usePhoneSurface(tester);
        await tester.pumpWidget(
          goldenApp(
            home: const SystemAccessPage(),
            brightness: Brightness.light,
            overrides: [
              accessApplyStoreProvider.overrideWithValue(store),
              settingsProvider.overrideWith(() => settings),
              localRuntimeProvider.overrideWith(
                () => FakeRuntime(
                  const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
                ),
              ),
              accessDriverProvider.overrideWithValue(FakeAccessDriver(readingsWith(offPhone, storage: true))),
              operatingSystemProvider.overrideWithValue('android'),
            ],
          ),
        );
        if (mode == 'timeout') {
          await _pump(tester, 60); // past clear timeout (read + clear bounds)
          expect(store.clearGate, isNotNull);
          store.clearGate!.complete();
          store.clearGate = null; // subsequent clear returns clear_false via failClear? no, gate null -> success
        } else {
          await _pump(tester, 30);
        }

        final c = ProviderScope.containerOf(tester.element(find.byType(WidgetsApp)));
        final st = c.read(accessApplyProvider);
        expect(st.journal, isNotNull);
        expect(st.clearPending, isTrue, reason: 'mode=$mode clear must stay visible as unfinished');
        expect(st.hasPending, isTrue);
        expect(find.byKey(const ValueKey('access-apply-pending')), findsOneWidget);
        expect(settings.calls, 0, reason: 'already applied op is never replayed while cleaning journal');
        final rawBeforeRetry = store.raw;
        expect(rawBeforeRetry, isNotNull);

        store.failClear = false;
        store.throwClear = false;
        await tester.tap(find.byKey(const ValueKey('access-apply-retry')));
        await _pump(tester, 40);
        expect(store.raw, isNull, reason: 'explicit retry finishes conditional clear');
        expect(c.read(accessApplyProvider).hasPending, isFalse);
        expect(settings.calls, 0);
      });
    }

    test('repeated failed backups deduplicate records and active stays unchanged until verified clear', () async {
      final store = _FsmStore('{repeated-backup')..failBackup = true;
      final c = _containerWithStore(store);
      c.read(accessApplyProvider);
      await _ticks(20);
      for (var i = 0; i < 3; i++) {
        await c.read(accessApplyProvider.notifier).recoverCorrupt();
      }
      expect(store.raw, '{repeated-backup');
      expect(store.backups, isEmpty);
      expect(c.read(accessApplyProvider).backupProtected, isFalse);

      store.failBackup = false;
      for (var i = 0; i < 3; i++) {
        await c.read(accessApplyProvider.notifier).recoverCorrupt();
      }
      expect(store.backups.length, 1, reason: 'exact-content deduplication prevents backup pile-up');
      expect(store.backups.values.single, '{repeated-backup');
      expect(store.raw, isNull);
    });
  });
}

ProviderContainer _plainPrefsContainer() {
  final c = ProviderContainer(
    overrides: [
      settingsProvider.overrideWith(_Settings.new),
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
