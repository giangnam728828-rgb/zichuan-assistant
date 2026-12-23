// Stage 4 (P0-4): single-owner serial coordination, operationId ownership,
// late Future/write/clear protection, dependency graph and lifecycle bounds.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/pets/overlay_channel.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/access_apply_state.dart';
import 'package:dsh_app/state/access_state.dart';
import 'package:dsh_app/state/phone_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/system_actions_state.dart';
import 'package:dsh_app/ui/settings/system_access_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../phone/support.dart';
import '../shell/golden_harness.dart';
import 'support.dart';

class _CoordStore implements AccessApplyProtectedStore {
  _CoordStore([this.raw]);

  String? raw;
  final Map<String, String> backups = <String, String>{};
  final List<String> events = <String>[];
  final List<AccessApplyJournal> writeAttempts = <AccessApplyJournal>[];
  final List<String> committedRaws = <String>[];

  int? hangWriteNumber;
  Completer<void>? writeGate;
  bool writeGateReturnsFalse = false;
  Future<void> Function(AccessApplyJournal journal)? beforeWriteCommit;

  bool Function(AccessApplyJournal journal)? failWriteWhen;
  bool Function(AccessApplyJournal journal)? throwWriteWhen;

  Completer<void>? clearGate;
  bool clearReturnsLateSuccess = false;
  Future<void> Function()? beforeClearCommit;
  bool failClear = false;
  bool throwClear = false;

  Completer<JournalRecord>? firstReadGate;
  bool _usedReadGate = false;
  bool failBackup = false;

  void injectExternalRaw(String value) {
    raw = value; // external write bypassing controller, synchronous
  }

  @override
  Future<JournalRecord> readRecord() async {
    final gate = firstReadGate;
    if (gate != null && !_usedReadGate) {
      _usedReadGate = true;
      await gate.future;
    }
    return AccessApplyJournal.read(raw);
  }

  @override
  Future<StoreMutationResult> writeOwned(
    AccessApplyJournal journal, {
    String? expectedRaw,
    bool createIfMissing = false,
  }) async {
    writeAttempts.add(journal);
    final attemptNo = writeAttempts.length;
    events.add('writeStart:${journal.operationId}:$attemptNo');

    final gate = (hangWriteNumber == attemptNo) ? writeGate : null;
    if (gate != null) {
      await gate.future;
      if (writeGateReturnsFalse) {
        events.add('writeLateFalse:${journal.operationId}');
        return StoreMutationResult.failure('write_false', raw);
      }
    }
    await beforeWriteCommit?.call(journal);

    // Synchronous CAS + commit block (no await below): atomic on this isolate.
    if (throwWriteWhen?.call(journal) ?? false) throw StateError('injected write throw');
    if (failWriteWhen?.call(journal) ?? false) return StoreMutationResult.failure('write_false', raw);
    if (createIfMissing && raw != null) {
      return StoreMutationResult.failure('active_not_missing', raw);
    }
    if (!createIfMissing && (expectedRaw == null || raw != expectedRaw)) {
      return StoreMutationResult.failure('active_changed', raw);
    }
    final current = AccessApplyJournal.read(raw);
    if (current.status == JournalRecordStatus.corrupt && raw != null) {
      return StoreMutationResult.failure('active_corrupt_unprotected', raw);
    }
    if (current.status == JournalRecordStatus.valid && current.journal!.operationId != journal.operationId) {
      return StoreMutationResult.failure('other_operation_owns_slot', raw);
    }
    final nextRaw = jsonEncode(journal.toJson());
    raw = nextRaw;
    committedRaws.add(nextRaw);
    events.add('writeCommit:${journal.operationId}:$attemptNo');
    return StoreMutationResult.success('verified', nextRaw);
  }

  @override
  Future<StoreMutationResult> clearOwned({required String operationId, required String expectedRaw}) async {
    events.add('clearStart:$operationId');
    await beforeClearCommit?.call();
    final gate = clearGate;
    if (gate != null) {
      await gate.future;
      if (clearReturnsLateSuccess) {
        // Late platform removal: only remove if current raw is still expected raw!
        if (raw == expectedRaw) {
          raw = null;
          events.add('clearLateCommit:$operationId');
          return StoreMutationResult.success('cleared_verified', null);
        }
      }
      return StoreMutationResult.failure('clear_late_false', raw);
    }
    if (throwClear) throw StateError('injected clear throw');
    if (failClear) return StoreMutationResult.failure('clear_false', raw);
    if (raw == null) return StoreMutationResult.success('already_missing', null);
    if (raw != expectedRaw) return StoreMutationResult.failure('active_changed', raw);
    final rec = AccessApplyJournal.read(raw);
    if (rec.status != JournalRecordStatus.valid || rec.journal!.operationId != operationId) {
      return StoreMutationResult.failure('operation_mismatch', raw);
    }
    raw = null;
    events.add('clearCommit:$operationId');
    return StoreMutationResult.success('cleared_verified', null);
  }

  @override
  Future<BackupOutcome> backupCorruptRaw(String expectedRaw, {String reason = 'journal_corrupt'}) async {
    events.add('backup');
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
    events.add('clearProtectedCorrupt');
    await beforeClearCommit?.call();
    if (raw == null) return StoreMutationResult.success('already_missing', null);
    if (raw != expectedRaw || backups[backupKey] != expectedRaw) {
      return StoreMutationResult.failure('active_changed', raw);
    }
    raw = null;
    events.add('clearProtectedCommit');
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
  Future<bool> clear() async {
    events.add('UNCONDITIONAL_CLEAR');
    return false;
  }
}

class _Settings extends FakeSettings {
  _Settings({bool phoneStorage = false}) : super(AppSettings(loaded: true, phoneStorage: phoneStorage));
  int calls = 0;
  bool fail = false;
  Completer<void>? hold;

  @override
  Future<void> setPhoneStorage(bool value) async {
    calls++;
    final gate = hold;
    if (gate != null) await gate.future;
    if (fail) throw StateError('storage write failed');
    state = state.copyWith(phoneStorage: value);
  }
}

class _PetPrefs extends PetPrefsController {
  bool failAdopt = false;
  int adoptCalls = 0;

  @override
  PetPrefs build() => const PetPrefs(packExplicit: false, loaded: true);

  @override
  Future<void> adoptDefault() async {
    adoptCalls++;
    if (!failAdopt) state = state.copyWith(packExplicit: true);
  }
}

class _PetOverlay extends PetOverlayController {
  int turnOnCalls = 0;

  @override
  PetOverlayStatus build() => const PetOverlayStatus(permission: PetOverlayPermission.granted);

  @override
  Future<void> turnOn() async {
    turnOnCalls++;
    state = const PetOverlayStatus(enabled: true, permission: PetOverlayPermission.granted);
  }
}

class _SystemActions extends SystemActionsController {
  int setCalls = 0;

  @override
  SystemActionsState build() => const SystemActionsState(loaded: true);

  @override
  Future<bool> setEnabled(bool enabled) async {
    setCalls++;
    state = state.copyWith(enabled: enabled);
    return true;
  }
}

AccessApplyJournal _j({
  String id = 'op',
  List<String> features = const ['files'],
  Map<AccessApplyOpKind, AccessApplyOp>? ops,
  int attempts = 0,
  int? updatedAt,
}) {
  final now = updatedAt ?? DateTime.now().millisecondsSinceEpoch;
  final kinds = AccessApplyJournal.kindsForFeatures(features);
  return AccessApplyJournal(
    operationId: id,
    createdAt: now - 1000,
    updatedAt: now,
    features: features,
    skipped: const [],
    ops:
        ops ??
        {
          for (final k in AccessApplyOpKind.values)
            if (kinds.contains(k)) k: AccessApplyOp(kind: k, attempts: attempts, updatedAt: attempts > 0 ? now : 0),
        },
  );
}

List<Override> _overrides({
  required AccessApplyStore store,
  _Settings? settings,
  FakePhoneNative? phone,
  LocalRuntimeController? engine,
  AccessReadings? readings,
  List<Override> extra = const [],
}) => [
  accessApplyStoreProvider.overrideWithValue(store),
  settingsProvider.overrideWith(() => settings ?? _Settings()),
  phoneProvider.overrideWith(() => PhoneController()),
  if (phone != null) phoneChannelProvider.overrideWithValue(PhoneChannel()),
  localRuntimeProvider.overrideWith(
    () =>
        engine ??
        FakeRuntime(const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled))),
  ),
  accessDriverProvider.overrideWithValue(FakeAccessDriver(readings ?? readingsWith(offPhone, storage: true))),
  petPrefsProvider.overrideWith(_PetPrefs.new),
  petOverlayProvider.overrideWith(_PetOverlay.new),
  systemActionsProvider.overrideWith(_SystemActions.new),
  ...extra,
];

ProviderContainer _container(List<Override> overrides) {
  final c = ProviderContainer(overrides: overrides);
  addTearDown(c.dispose);
  return c;
}

Future<void> _ticks([int n = 30]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<void> _until(bool Function() test, {int maxTicks = 300}) async {
  for (var i = 0; i < maxTicks; i++) {
    if (test()) return;
    await Future<void>.delayed(Duration.zero);
  }
  if (!test()) throw StateError('condition not reached');
}

Future<void> _pump(WidgetTester tester, [int n = 30]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<ProviderContainer> _widgetContainer(
  WidgetTester tester,
  List<Override> overrides, {
  Widget home = const SizedBox(),
}) async {
  usePhoneSurface(tester);
  await tester.pumpWidget(goldenApp(home: home, brightness: Brightness.light, overrides: overrides));
  return ProviderScope.containerOf(tester.element(find.byType(WidgetsApp)));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('single-owner concurrency and operationId ownership', () {
    test('begin during slow recover never overwrites old journal and never writes placeholder id', () async {
      final old = _j(id: 'old');
      final store = _CoordStore(jsonEncode(old.toJson()))..firstReadGate = Completer<JournalRecord>();
      final settings = _Settings();
      final c = _container(_overrides(store: store, settings: settings));
      final apply = c.read(accessApplyProvider.notifier);
      final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
      await _ticks(5);
      store.firstReadGate!.complete(AccessApplyJournal.read(store.raw));
      expect(await b.durable, isFalse);
      await _until(() => settings.calls >= 1 || c.read(accessApplyProvider).hasPending == false);
      await apply.whenIdle('old');
      await _ticks(20);

      expect(store.writeAttempts, isNotEmpty);
      expect(store.writeAttempts.every((j) => j.operationId == 'old'), isTrue, reason: 'only old opId written');
      expect(settings.calls, 1);
      expect(store.events, isNot(contains('UNCONDITIONAL_CLEAR')));
    });

    test('three concurrent begins before initial task completes create at most one operationId', () async {
      final store = _CoordStore();
      final settings = _Settings();
      final c = _container(_overrides(store: store, settings: settings));
      final apply = c.read(accessApplyProvider.notifier);
      final b1 = apply.begin(features: {AccessFeature.files}, skipped: const {});
      final b2 = apply.begin(features: {AccessFeature.files}, skipped: const {});
      final b3 = apply.begin(features: {AccessFeature.voice}, skipped: const {});

      final results = await Future.wait([b1.durable, b2.durable, b3.durable]);
      expect(results, [isTrue, isFalse, isFalse]);
      await b1.durable;
      final ids = store.writeAttempts.map((j) => j.operationId).toSet();
      expect(ids.length, 1, reason: 'all persisted writes belong to the single accepted batch');
      await apply.whenIdle(ids.single);
      await _ticks(20);
      expect(settings.calls, 1);
      expect(store.raw, isNull);
      expect(c.read(accessApplyProvider).hasPending, isFalse);
    });

    test('begin + 10 concurrent retryNow + resumePending never duplicate side effects or regress state', () async {
      final store = _CoordStore(jsonEncode(_j(id: 'backoff', attempts: 4).toJson()));
      final settings = _Settings();
      final c = _container(_overrides(store: store, settings: settings));
      final apply = c.read(accessApplyProvider.notifier);
      c.read(accessApplyProvider);
      await _ticks(30);
      expect(settings.calls, 0, reason: 'deep backoff skipped on auto');

      await Future.wait([
        apply.retryNow(),
        apply.retryNow(),
        apply.resumePending(),
        apply.retryNow(),
        ...List.generate(8, (_) => apply.retryNow()),
      ]);
      await _ticks(20);
      expect(settings.calls, 1);
      expect(store.raw, isNull);
      expect(c.read(accessApplyProvider).hasPending, isFalse);
      expect(store.events, isNot(contains('UNCONDITIONAL_CLEAR')));

      // Inspect persisted history: files once applied never re-enters running.
      var seenApplied = false;
      for (final raw in store.committedRaws) {
        final st = AccessApplyJournal.read(raw).journal!.ops[AccessApplyOpKind.files]!.state;
        if (st == AccessApplyOpState.applied) seenApplied = true;
        if (seenApplied) expect(st, isNot(AccessApplyOpState.running));
      }
    });

    test('begin + retryNow during in-flight native side effect keeps side-effect count at one', () async {
      final store = _CoordStore();
      final settings = _Settings()..hold = Completer<void>();
      final c = _container(_overrides(store: store, settings: settings));
      c.read(accessApplyProvider);
      await _ticks(10);
      final apply = c.read(accessApplyProvider.notifier);
      final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
      expect(await b.durable, isTrue);
      await _until(() => settings.calls == 1);

      final futures = <Future<void>>[apply.resumePending(), apply.retryNow(), apply.retryNow()];
      await _ticks(30);
      expect(settings.calls, 1, reason: 'no overlapping native side effect while first is held');
      settings.hold!.complete();
      await Future.wait(futures);
      await _ticks(20);
      expect(settings.calls, 1);
      expect(c.read(accessApplyProvider).hasPending, isFalse);
    });

    test('external newer operation injected before old write commit is neither overwritten nor cleared', () async {
      final store = _CoordStore();
      final settings = _Settings();
      final externalB = _j(id: 'external-B', features: ['voice']);
      final bRaw = jsonEncode(externalB.toJson());
      var injected = false;
      store.beforeWriteCommit = (j) async {
        if (!injected && j.ops.values.any((o) => o.state == AccessApplyOpState.applied)) {
          injected = true;
          store.injectExternalRaw(bRaw);
        }
      };
      final c = _container(_overrides(store: store, settings: settings));
      c.read(accessApplyProvider);
      await _ticks(10);
      final b = c.read(accessApplyProvider.notifier).begin(features: {AccessFeature.files}, skipped: const {});
      await b.durable;
      await _ticks(50);

      expect(injected, isTrue);
      expect(store.raw, bRaw, reason: 'old batch CAS write rejected after newer external B appeared');
      await c.read(accessApplyProvider.notifier).retryNow();
      await _ticks(20);
      expect(store.raw, isNot(bRaw), reason: 'subsequent retry coordinates B itself, never A over B');
      final persisted = AccessApplyJournal.read(store.raw).journal;
      if (persisted != null) expect(persisted.operationId, isNot(''), reason: persisted.operationId);
      // B is a voice-only empty-op batch; once coordinated it may complete and clear cleanly.
      await c.read(accessApplyProvider.notifier).whenIdle(b.journal.operationId);
      expect(store.events, isNot(contains('UNCONDITIONAL_CLEAR')));
    });

    test('A clear paused after read: B appears before release, B remains and controller adopts B', () async {
      final store = _CoordStore(jsonEncode(_j(id: 'A').toJson()));
      final bRaw = jsonEncode(_j(id: 'B').toJson());
      final gate = Completer<void>();
      var clearEntered = false;
      store.beforeClearCommit = () async {
        clearEntered = true;
        await gate.future;
      };
      final c = _container(_overrides(store: store));
      final apply = c.read(accessApplyProvider.notifier);
      c.read(accessApplyProvider);
      // A starts from startup auto run; wait until it reaches conditional clear.
      await _until(() => clearEntered);
      store.injectExternalRaw(bRaw);
      gate.complete();
      await _ticks(40);
      await apply.whenIdle('A');

      expect(store.raw, isNotNull);
      expect(
        c.read(accessApplyProvider).journal?.operationId,
        'B',
        reason: 'memory adopts actual B owner, not stale A',
      );
      expect(store.raw, isNotNull);
      expect(store.events, isNot(contains('clearCommit:A')));
      expect(store.events, isNot(contains('UNCONDITIONAL_CLEAR')));
    });

    test(
      'recoverCorrupt + begin: before release begin refused, after verified release begin succeeds in order',
      () async {
        const broken = '{corrupt-for-ordering';
        final store = _CoordStore(broken);
        final settings = _Settings();
        final c = _container(_overrides(store: store, settings: settings));
        c.read(accessApplyProvider);
        c.read(accessSetupProvider);
        await _ticks(30);
        expect(c.read(accessApplyProvider).corrupt, isTrue);

        // Before release: concurrent begin calls all refused.
        final apply = c.read(accessApplyProvider.notifier);
        final denied = await Future.wait([
          apply.begin(features: {AccessFeature.voice}, skipped: const {}).durable,
          apply.begin(features: {AccessFeature.files}, skipped: const {}).durable,
        ]);
        expect(denied, [isFalse, isFalse]);
        expect(store.raw, broken);

        // A begin submitted while slot is still corrupt is refused; a NEW begin only
        // after verified release succeeds and is persisted after backup.
        final recoverFuture = apply.recoverCorrupt();
        final duringRelease = apply.begin(features: {AccessFeature.files}, skipped: const {});
        await recoverFuture;
        expect(await duringRelease.durable, isFalse);
        final after = apply.begin(features: {AccessFeature.files}, skipped: const {});
        expect(await after.durable, isTrue);
        await apply.whenIdle(after.journal.operationId);
        await _ticks(20);

        final backupIdx = store.events.indexOf('backup');
        final firstNewWriteIdx = store.events.indexWhere(
          (e) => e.startsWith('writeCommit:${after.journal.operationId}'),
        );
        expect(backupIdx, greaterThanOrEqualTo(0));
        expect(firstNewWriteIdx, greaterThan(backupIdx), reason: 'new batch persisted only after verified backup');
        expect(store.backups.values.single, broken);
        expect(settings.calls, 1);
        expect(c.read(accessApplyProvider).hasPending, isFalse);
      },
    );
  });

  group('bounded caller timeout and underlying Future lifecycle', () {
    testWidgets('write timeout -> late success holds queue, reconciles by readback, never repeats side effect', (
      tester,
    ) async {
      // Write #1 initial, #2 running intent, #3 result (applied) hangs until gate.
      final store = _CoordStore()
        ..hangWriteNumber = 3
        ..writeGate = Completer<void>();
      final settings = _Settings();
      final c = await _widgetContainer(tester, _overrides(store: store, settings: settings));
      c.read(accessApplyProvider);
      await _pump(tester, 10);
      final apply = c.read(accessApplyProvider.notifier);
      final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
      expect(await b.durable, isTrue);
      await _pump(tester, 55); // past 4s write timeout on write #3
      await b.durable;

      expect(store.writeAttempts.length, 3);
      expect(settings.calls, 1, reason: 'side effect already applied once before result write hung');
      expect(c.read(accessApplyProvider).coordinationBlocked, isTrue);
      expect(c.read(accessApplyProvider).running, isFalse);

      // While #3 is still unsettled, another retry must NOT start a new store write.
      final retryWhileHung = apply.retryNow();
      await _pump(tester, 30);
      expect(store.writeAttempts.length, 3, reason: 'no later write overtakes unsettled underlying write #3');
      expect(c.read(accessApplyProvider).coordinationBlocked, isTrue);

      // Now release #3: late success lands, drain + readback reconciles, queued retry
      // finishes clearing without replaying files side effect.
      store.writeGate!.complete();
      await _pump(tester, 80);
      await retryWhileHung;
      await apply.whenIdle(b.journal.operationId);

      expect(settings.calls, 1, reason: 'late result write is reconciled, not replayed');
      expect(c.read(accessApplyProvider).coordinationBlocked, isFalse);
      expect(c.read(accessApplyProvider).hasPending, isFalse);
      expect(store.raw, isNull);

      // The committed result snapshot (attempt #3) was committed after running intent
      // and no stale snapshot overwrote it afterwards.
      final hasCommittedAppliedResult = store.committedRaws.any((raw) {
        final j = AccessApplyJournal.read(raw).journal;
        return j != null &&
            j.operationId == b.journal.operationId &&
            j.ops[AccessApplyOpKind.files]!.state == AccessApplyOpState.applied &&
            j.ops[AccessApplyOpKind.files]!.attempts == 1;
      });
      expect(hasCommittedAppliedResult, isTrue);
      final resultCommitIdx = store.events.indexWhere((e) => e.startsWith('writeCommit:${b.journal.operationId}:3'));
      expect(resultCommitIdx, greaterThan(0));
      expect(store.events.where((e) => e.startsWith('writeCommit:')).length, lessThanOrEqualTo(4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('write timeout -> late false reconciles missing, keeps selection and leaves usable queue', (
      tester,
    ) async {
      final store = _CoordStore()
        ..hangWriteNumber = 1
        ..writeGate = Completer<void>()
        ..writeGateReturnsFalse = true;
      final settings = _Settings();
      final c = await _widgetContainer(
        tester,
        _overrides(store: store, settings: settings),
        home: SystemAccessPage(),
      );
      c.read(accessSetupProvider);
      await _pump(tester, 15);
      await c.read(accessSetupProvider.notifier).choose({AccessFeature.files});
      await _pump(tester, 10);

      final b = c.read(accessApplyProvider.notifier).begin(features: {AccessFeature.files}, skipped: const {});
      await _pump(tester, 50);
      expect(await b.durable, isFalse);
      expect(c.read(accessApplyProvider).coordinationBlocked, isTrue);
      expect(find.text('后台设置协调尚未完成'), findsOneWidget);

      store.writeGate!.complete();
      await _pump(tester, 30);
      expect(
        c.read(accessApplyProvider).coordinationBlocked,
        isFalse,
        reason: 'underlying settled + readback verified',
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AccessSetupController.prefsKey), isNotNull, reason: 'original selection preserved');

      // Queue is now usable: a fresh begin succeeds and applies once.
      store.hangWriteNumber = null;
      final b2 = c.read(accessApplyProvider.notifier).begin(features: {AccessFeature.files}, skipped: const {});
      expect(await b2.durable, isTrue);
      await _pump(tester, 40);
      await c.read(accessApplyProvider.notifier).whenIdle(b2.journal.operationId);
      expect(settings.calls, 1);
      expect(store.raw, isNull);
      expect(c.read(accessApplyProvider).hasPending, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('clear timeout -> late failure retains active; later retry clears cleanly', (tester) async {
      final store = _CoordStore()..clearGate = Completer<void>();
      final settings = _Settings();
      final c = await _widgetContainer(
        tester,
        _overrides(store: store, settings: settings),
        home: SystemAccessPage(),
      );
      c.read(accessApplyProvider);
      await _pump(tester, 10);
      final b = c.read(accessApplyProvider.notifier).begin(features: {AccessFeature.files}, skipped: const {});
      expect(await b.durable, isTrue);
      await _pump(tester, 55); // past clear timeout

      expect(store.clearGate, isNotNull);
      expect(c.read(accessApplyProvider).clearPending, isTrue);
      expect(c.read(accessApplyProvider).coordinationBlocked, isTrue);
      expect(store.raw, isNotNull);

      store.clearGate!.complete(); // fake returns clear_late_false, raw stays
      store.clearGate = null;
      await _pump(tester, 30);
      expect(c.read(accessApplyProvider).coordinationBlocked, isFalse);
      expect(c.read(accessApplyProvider).clearPending, isTrue);
      expect(store.raw, isNotNull);
      expect(find.byKey(const ValueKey('access-apply-pending')), findsOneWidget);

      await c.read(accessApplyProvider.notifier).retryNow();
      await _pump(tester, 30);
      expect(store.raw, isNull);
      expect(c.read(accessApplyProvider).hasPending, isFalse);
      expect(settings.calls, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('clear timeout -> late success reconciles active missing and does not clear later batch', (
      tester,
    ) async {
      final store = _CoordStore()
        ..clearGate = Completer<void>()
        ..clearReturnsLateSuccess = true;
      final c = await _widgetContainer(tester, _overrides(store: store, settings: _Settings()));
      c.read(accessApplyProvider);
      await _pump(tester, 10);
      final apply = c.read(accessApplyProvider.notifier);
      final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
      await b.durable;
      await _pump(tester, 55);
      expect(c.read(accessApplyProvider).clearPending, isTrue);

      store.clearGate!.complete();
      store.clearGate = null;
      await _pump(tester, 30);
      expect(c.read(accessApplyProvider).hasPending, isFalse);
      expect(c.read(accessApplyProvider).clearPending, isFalse);
      expect(store.raw, isNull);

      // A new batch B starts only after old late clear fully settled.
      store.clearReturnsLateSuccess = false;
      final bNew = apply.begin(features: {AccessFeature.voice}, skipped: const {});
      expect(await bNew.durable, isTrue);
      await _pump(tester, 30);
      await apply.whenIdle(bNew.journal.operationId);
      expect(bNew.journal.operationId, isNot(b.journal.operationId));
      expect(store.events, isNot(contains('UNCONDITIONAL_CLEAR')));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'permanently hung underlying write fail-closes with visible coordinationBlocked and never queues overtakes',
      (tester) async {
        final store = _CoordStore()
          ..hangWriteNumber = 1
          ..writeGate = Completer<void>();
        final c = await _widgetContainer(
          tester,
          _overrides(store: store, settings: _Settings()),
          home: SystemAccessPage(),
        );
        c.read(accessApplyProvider);
        await _pump(tester, 10);
        final apply = c.read(accessApplyProvider.notifier);
        final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
        await _pump(tester, 60);
        expect(await b.durable, isFalse);
        expect(c.read(accessApplyProvider).coordinationBlocked, isTrue);
        expect(find.text('后台设置协调尚未完成'), findsOneWidget);
        expect(find.text('原记录仍保留；如长时间未恢复，请重试或重启应用后恢复'), findsOneWidget);

        // New begin is immediately refused without enqueuing a write behind hung #1.
        final blockedNew = apply.begin(features: {AccessFeature.voice}, skipped: const {});
        expect(await blockedNew.durable, isFalse);

        // Retry while hung times out bounded and starts NO second underlying write.
        var retryDone = false;
        final retry = apply.retryNow().whenComplete(() => retryDone = true);
        await _pump(tester, 90);
        expect(retryDone, isTrue);
        await retry;
        expect(store.writeAttempts.length, 1, reason: 'only original underlying write ever started');
        expect(c.read(accessApplyProvider).coordinationBlocked, isTrue);

        // Allow hung underlying write to finish late; timed-out queued work never runs.
        store.writeGate!.complete();
        store.hangWriteNumber = null;
        await _pump(tester, 40);
        expect(store.writeAttempts.length, 1, reason: 'timed-out queued tasks never execute after settle');
        expect(c.read(accessApplyProvider).coordinationBlocked, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('failure atomicity, explicit dependencies, backoff and restart lifecycle', () {
    test('store throw on intent and result stops subsequent side effects; cleared fault recovers queue', () async {
      // Intent throw
      final s1 = _CoordStore()..throwWriteWhen = (j) => j.ops.values.any((o) => o.state == AccessApplyOpState.running);
      final settings1 = _Settings();
      final c1 = _container(_overrides(store: s1, settings: settings1));
      c1.read(accessApplyProvider);
      await _ticks(10);
      final b1 = c1.read(accessApplyProvider.notifier).begin(features: {AccessFeature.files}, skipped: const {});
      expect(await b1.durable, isTrue);
      await _ticks(30);
      expect(settings1.calls, 0);
      expect(c1.read(accessApplyProvider).running, isFalse);
      s1.throwWriteWhen = null;
      await c1.read(accessApplyProvider.notifier).retryNow();
      await _ticks(20);
      expect(settings1.calls, 1);
      expect(c1.read(accessApplyProvider).hasPending, isFalse);

      // Result throw stops next operation
      final phone = FakePhoneNative(status: phoneStatus(enabled: false))..install();
      final s2 = _CoordStore()
        ..throwWriteWhen = (j) => j.ops[AccessApplyOpKind.files]?.state == AccessApplyOpState.applied;
      final c2 = _container(_overrides(store: s2, phone: phone));
      c2.read(accessApplyProvider);
      await _ticks(10);
      final b2 = c2
          .read(accessApplyProvider.notifier)
          .begin(features: {AccessFeature.files, AccessFeature.phone}, skipped: const {});
      await b2.durable;
      await _ticks(40);
      expect(phone.callsOf('setEnabled'), isEmpty, reason: 'result write throw stops next phone side effect');
      expect(c2.read(accessApplyProvider).running, isFalse);
      s2.throwWriteWhen = null;
      await c2.read(accessApplyProvider.notifier).retryNow();
      await _ticks(20);
      expect(c2.read(accessApplyProvider).hasPending, isFalse);
    });

    test('explicit six-op dependency matrix blocks dependents, allows independent modules', () async {
      // Verify graph covers all kinds explicitly.
      expect(AccessApplyController.dependencyGraph.keys.toSet(), AccessApplyOpKind.values.toSet());
      expect(AccessApplyController.dependencyGraph[AccessApplyOpKind.phoneConfirmMode], {
        AccessApplyOpKind.phoneEnable,
      });
      expect(AccessApplyController.dependencyGraph[AccessApplyOpKind.petOverlay], {AccessApplyOpKind.petDefault});
      expect(AccessApplyController.dependencyGraph[AccessApplyOpKind.files], isEmpty);
      expect(AccessApplyController.dependencyGraph[AccessApplyOpKind.systemActions], isEmpty);

      final allFeatures = const ['files', 'phone', 'pet', 'systemActions'];
      final journal = _j(id: 'matrix', features: allFeatures);
      final store = _CoordStore(jsonEncode(journal.toJson()));
      final settings = _Settings()..fail = true; // files fails
      final phone = FakePhoneNative(status: phoneStatus(enabled: false))
        ..install()
        ..accept = false; // phoneEnable fails
      SharedPreferences.setMockInitialValues({PhoneController.confirmPendingKey: PhoneConfirmMode.task.name});

      final petPrefs = _PetPrefs()..failAdopt = true;
      final petOverlay = _PetOverlay();
      final sys = _SystemActions();

      final c = ProviderContainer(
        overrides: [
          accessApplyStoreProvider.overrideWithValue(store),
          settingsProvider.overrideWith(() => settings),
          phoneChannelProvider.overrideWithValue(PhoneChannel()),
          localRuntimeProvider.overrideWith(
            () => FakeRuntime(
              const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
            ),
          ),
          accessDriverProvider.overrideWithValue(
            FakeAccessDriver(readingsWith(offPhone, storage: true, overlay: true)),
          ),
          petPrefsProvider.overrideWith(() => petPrefs),
          petOverlayProvider.overrideWith(() => petOverlay),
          systemActionsProvider.overrideWith(() => sys),
        ],
      );
      addTearDown(c.dispose);
      c.read(accessApplyProvider);
      await _ticks(60);

      final j = c.read(accessApplyProvider).journal!;
      expect(j.ops[AccessApplyOpKind.files]!.state, isNot(AccessApplyOpState.applied));
      expect(j.ops[AccessApplyOpKind.phoneEnable]!.state, isNot(AccessApplyOpState.applied));
      // Dependents of failed/unknown prerequisites never executed:
      expect(phone.callsOf('setPolicies'), isEmpty, reason: 'phoneConfirmMode blocked by phoneEnable failure');
      expect(j.ops[AccessApplyOpKind.phoneConfirmMode]!.state, isNot(AccessApplyOpState.applied));
      expect(petPrefs.adoptCalls, greaterThanOrEqualTo(1));
      expect(petOverlay.turnOnCalls, 0, reason: 'petOverlay blocked by petDefault failure');
      expect(j.ops[AccessApplyOpKind.petOverlay]!.state, isNot(AccessApplyOpState.applied));
      // Independent systemActions continued per explicit graph:
      expect(sys.setCalls, 1);
      expect(j.ops[AccessApplyOpKind.systemActions]!.state, AccessApplyOpState.applied);
      expect(store.raw, isNotNull, reason: 'unfinished blocked batch remains active');
    });

    test('all prerequisites satisfied lets all six operations complete and clear once', () async {
      SharedPreferences.setMockInitialValues({PhoneController.confirmPendingKey: PhoneConfirmMode.task.name});
      final store = _CoordStore(
        jsonEncode(_j(id: 'all-ok', features: const ['files', 'phone', 'pet', 'systemActions']).toJson()),
      );
      final settings = _Settings();
      final phone = FakePhoneNative(status: phoneStatus(enabled: false))..install();
      final petPrefs = _PetPrefs();
      final petOverlay = _PetOverlay();
      final sys = _SystemActions();
      final c = ProviderContainer(
        overrides: [
          accessApplyStoreProvider.overrideWithValue(store),
          settingsProvider.overrideWith(() => settings),
          phoneChannelProvider.overrideWithValue(PhoneChannel()),
          localRuntimeProvider.overrideWith(
            () => FakeRuntime(
              const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
            ),
          ),
          accessDriverProvider.overrideWithValue(
            FakeAccessDriver(readingsWith(offPhone, storage: true, overlay: true)),
          ),
          petPrefsProvider.overrideWith(() => petPrefs),
          petOverlayProvider.overrideWith(() => petOverlay),
          systemActionsProvider.overrideWith(() => sys),
        ],
      );
      addTearDown(c.dispose);
      c.read(accessApplyProvider);
      await _ticks(80);
      expect(store.raw, isNull);
      expect(c.read(accessApplyProvider).hasPending, isFalse);
      expect(phone.callsOf('setEnabled').length, 1);
      expect(phone.callsOf('setPolicies').length, 1);
      expect(petPrefs.adoptCalls, 1);
      expect(petOverlay.turnOnCalls, 1);
      expect(sys.setCalls, 1);
    });

    test('auto backoff reconciles outcomeUnknown BEFORE deciding replay and never skips verification', () async {
      // Deep backoff (attempts=5, updatedAt=now): old order skipped reconcile entirely.
      final now = DateTime.now().millisecondsSinceEpoch;
      final j = _j(
        id: 'unknown-backoff',
        features: const ['phone'],
        updatedAt: now,
        ops: {
          AccessApplyOpKind.phoneEnable: AccessApplyOp(
            kind: AccessApplyOpKind.phoneEnable,
            state: AccessApplyOpState.outcomeUnknown,
            attempts: 5,
            updatedAt: now,
            error: 'phone_enable_timeout',
          ),
          AccessApplyOpKind.phoneConfirmMode: const AccessApplyOp(kind: AccessApplyOpKind.phoneConfirmMode),
        },
      );
      final store = _CoordStore(jsonEncode(j.toJson()));
      // Native reports phone ALREADY enabled: reconcile should mark applied without setEnabled replay.
      final phone = FakePhoneNative(status: phoneStatus(enabled: true))..install();
      SharedPreferences.setMockInitialValues({});
      final c = _container(_overrides(store: store, phone: phone));
      c.read(accessApplyProvider);
      await _ticks(60);

      expect(phone.callsOf('status'), isNotEmpty, reason: 'native status readback performed');
      expect(phone.callsOf('setEnabled'), isEmpty, reason: 'already enabled reconciled without replay despite backoff');
      expect(store.raw, isNull, reason: 'reconciled batch completes and clears');
      expect(c.read(accessApplyProvider).hasPending, isFalse);
    });

    test('_restartedBatches lifecycle clears on verified clear and never repeats restart while clear fails', () async {
      final engine = FakeEngine(RuntimePhase.running);
      final store = _CoordStore()..failClear = true;
      final settings = _Settings();
      final c = _container(_overrides(store: store, settings: settings, engine: engine));
      c.read(accessApplyProvider);
      await _ticks(15);
      final apply = c.read(accessApplyProvider.notifier);
      final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
      await b.durable;
      await _until(() => engine.stops >= 1);
      await _ticks(30);

      expect(engine.stops, 1);
      expect(engine.starts.length, 1);
      expect(c.read(accessApplyProvider).clearPending, isTrue);
      expect(apply.trackedRestartedBatchesForTest, 1);

      for (var i = 0; i < 3; i++) {
        await apply.retryNow();
      }
      await _ticks(20);
      expect(engine.stops, 1, reason: 'same unfinished batch never restarts again on clear retry');
      expect(engine.starts.length, 1);
      expect(apply.trackedRestartedBatchesForTest, 1);

      store.failClear = false;
      await apply.retryNow();
      await _ticks(20);
      expect(store.raw, isNull);
      expect(apply.trackedRestartedBatchesForTest, 0, reason: 'tracking entry released on verified slot clear');
    });
  });
}
