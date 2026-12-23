// Stage 5 A-07: engine restart result/timeout/late-settle gates. Journal is
// never cleared and UI never claims complete until restart is confirmed and
// succeeded state persisted.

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
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../shell/golden_harness.dart';
import 'support.dart';

class _RestartStore implements AccessApplyProtectedStore {
  String? raw;
  bool failClear = false;
  final List<String?> engineMarkers = <String?>[];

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
    if (raw != null && AccessApplyJournal.read(raw).status == JournalRecordStatus.corrupt) {
      return StoreMutationResult.failure('active_corrupt_unprotected', raw);
    }
    raw = jsonEncode(journal.toJson());
    engineMarkers.add(journal.engineRestart);
    return StoreMutationResult.success('verified', raw);
  }

  @override
  Future<StoreMutationResult> clearOwned({required String operationId, required String expectedRaw}) async {
    if (failClear) return StoreMutationResult.failure('clear_false', raw);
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
      const BackupOutcome(ok: false, reason: 'unused');

  @override
  Future<StoreMutationResult> clearProtectedCorrupt({
    required String expectedRaw,
    required String backupKey,
    required String expectedSha256,
  }) async => StoreMutationResult.failure('unused', raw);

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

class _Settings extends FakeSettings {
  _Settings() : super(const AppSettings(loaded: true, phoneStorage: false));

  int calls = 0;

  @override
  Future<void> setPhoneStorage(bool value) async {
    calls++;
    state = state.copyWith(phoneStorage: value);
  }
}

class _SafeEngine extends FakeEngine {
  _SafeEngine() : super(RuntimePhase.running);

  @override
  LocalRuntimeState build() => const LocalRuntimeState(
    loaded: true,
    status: RuntimeStatus(phase: RuntimePhase.running, mode: EngineMode.safe),
  );
}

List<Override> _overrides({
  required AccessApplyStore store,
  required Future<bool> Function(ProviderContainer container) restart,
  LocalRuntimeController Function()? engine,
  _Settings? settings,
}) => [
  accessApplyStoreProvider.overrideWithValue(store),
  settingsProvider.overrideWith(() => settings ?? _Settings()),
  engineRestartProvider.overrideWithValue(restart),
  localRuntimeProvider.overrideWith(
    engine ??
        () => FakeRuntime(const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.running))),
  ),
  accessDriverProvider.overrideWithValue(FakeAccessDriver(readingsWith(offPhone, storage: true))),
  operatingSystemProvider.overrideWithValue('android'),
];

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

Future<void> _pump(WidgetTester tester, [int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final phase in [RuntimePhase.running, RuntimePhase.starting]) {
    test(
      'restart ${phase.name}: Journal stays pending and active until restart Future confirms true, persisted first',
      () async {
        final store = _RestartStore();
        final settings = _Settings();
        final gate = Completer<bool>();
        var restartCalls = 0;
        final engine = FakeEngine(phase);
        final c = ProviderContainer(
          overrides: _overrides(
            store: store,
            settings: settings,
            restart: (_) {
              restartCalls++;
              return gate.future;
            },
            engine: () => engine,
          ),
        );
        addTearDown(c.dispose);
        c.read(accessApplyProvider);
        await _ticks(10);
        final apply = c.read(accessApplyProvider.notifier);
        final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
        expect(await b.durable, isTrue);
        await _until(() => restartCalls == 1);
        await _ticks(10);

        expect(store.raw, isNotNull, reason: 'never clear active Journal before restart confirmed');
        final persistedPending = AccessApplyJournal.read(store.raw).journal!;
        expect(persistedPending.engineRestart, 'pending');
        expect(persistedPending.unfinished, isTrue);
        expect(c.read(accessApplyProvider).hasPending, isTrue);

        gate.complete(true);
        await _pumpNonWidgetUntil(() => store.raw == null, c);
        await apply.whenIdle(b.journal.operationId);
        expect(store.raw, isNull);
        expect(c.read(accessApplyProvider).hasPending, isFalse);
        expect(restartCalls, 1);
        expect(settings.calls, 1);

        // Persisted order: pending before succeeded, and no restart after clear.
        final pIdx = store.engineMarkers.indexOf('pending');
        final sIdx = store.engineMarkers.indexOf('succeeded');
        expect(pIdx, greaterThanOrEqualTo(0));
        expect(sIdx, greaterThan(pIdx));
      },
    );
  }

  test('restart false and exception leave failed retryable state; retry does not repeat applied settings', () async {
    for (final mode in ['false', 'throw']) {
      final store = _RestartStore();
      final settings = _Settings();
      var restartCalls = 0;
      final c = ProviderContainer(
        overrides: _overrides(
          store: store,
          settings: settings,
          restart: (_) async {
            restartCalls++;
            if (restartCalls == 1) {
              if (mode == 'throw') throw StateError('restart failure');
              return false;
            }
            return true;
          },
          engine: () => FakeEngine(RuntimePhase.running),
        ),
      );
      addTearDown(c.dispose);
      c.read(accessApplyProvider);
      await _ticks(10);
      final apply = c.read(accessApplyProvider.notifier);
      final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
      await b.durable;
      await _ticks(30);

      expect(restartCalls, 1);
      expect(store.raw, isNotNull, reason: 'restart failure keeps Journal active');
      final j = AccessApplyJournal.read(store.raw).journal!;
      expect(j.engineRestart, 'failed');
      expect(j.unfinished, isTrue);
      expect(c.read(accessApplyProvider).recoverError, 'engine_restart_failed');
      expect(settings.calls, 1);

      await apply.retryNow();
      await _ticks(20);
      expect(restartCalls, 2, reason: 'explicit retry of failed restart runs once more');
      expect(store.raw, isNull);
      expect(settings.calls, 1, reason: 'already applied files op is never replayed');
    }
  });

  test('notInstalled / installing / installed and safe mode never trigger background restart', () async {
    for (final phase in [RuntimePhase.notInstalled, RuntimePhase.installing, RuntimePhase.installed]) {
      final store = _RestartStore();
      final settings = _Settings();
      var restartCalls = 0;
      final engine = FakeEngine(phase);
      final c = ProviderContainer(
        overrides: _overrides(
          store: store,
          settings: settings,
          restart: (_) async {
            restartCalls++;
            return true;
          },
          engine: () => engine,
        ),
      );
      c.read(accessApplyProvider);
      await _ticks(10);
      final apply = c.read(accessApplyProvider.notifier);
      final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
      await b.durable;
      await apply.whenIdle(b.journal.operationId);
      await _ticks(10);
      expect(restartCalls, 0, reason: phase.name);
      expect(store.raw, isNull);
      expect(settings.calls, 1);
      c.dispose();
    }

    // Safe mode engine is running in rescue profile: do not restart it.
    final store = _RestartStore();
    final settings = _Settings();
    var restartCalls = 0;
    final safeEngine = _SafeEngine();
    final c = ProviderContainer(
      overrides: _overrides(
        store: store,
        settings: settings,
        restart: (_) async {
          restartCalls++;
          return true;
        },
        engine: () => safeEngine,
      ),
    );
    addTearDown(c.dispose);
    c.read(accessApplyProvider);
    await _ticks(10);
    final apply = c.read(accessApplyProvider.notifier);
    final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
    await b.durable;
    await apply.whenIdle(b.journal.operationId);
    await _ticks(10);
    expect(restartCalls, 0);
    expect(safeEngine.stops, 0);
    expect(safeEngine.starts, isEmpty);
    expect(c.read(localRuntimeProvider).status.inSafeMode, isTrue);
    expect(store.raw, isNull, reason: 'setting itself applied; batch may finish without restarting safe mode');
  });

  test('persisted succeeded marker prevents repeat restart when clear fails and is retried', () async {
    final store = _RestartStore()..failClear = true;
    final settings = _Settings();
    var restartCalls = 0;
    final c = ProviderContainer(
      overrides: _overrides(
        store: store,
        settings: settings,
        restart: (_) async {
          restartCalls++;
          return true;
        },
      ),
    );
    addTearDown(c.dispose);
    c.read(accessApplyProvider);
    await _ticks(10);
    final apply = c.read(accessApplyProvider.notifier);
    final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
    await b.durable;
    await apply.whenIdle(b.journal.operationId);
    await _ticks(10);

    expect(store.raw, isNotNull);
    expect(AccessApplyJournal.read(store.raw).journal!.engineRestart, 'succeeded');
    expect(c.read(accessApplyProvider).clearPending, isTrue);
    expect(restartCalls, 1);

    for (var i = 0; i < 3; i++) {
      await apply.retryNow();
    }
    expect(restartCalls, 1, reason: 'succeeded restart is never repeated on clear retry');
    store.failClear = false;
    await apply.retryNow();
    await _ticks(10);
    expect(store.raw, isNull);
    expect(restartCalls, 1);
  });

  testWidgets(
    'restart timeout keeps Journal pending; second retry while in-flight never fires another restart; late true completes once',
    (tester) async {
      final store = _RestartStore();
      final settings = _Settings();
      final gate = Completer<bool>();
      var restartCalls = 0;
      usePhoneSurface(tester);
      await tester.pumpWidget(
        goldenApp(
          home: const SystemAccessPage(),
          brightness: Brightness.light,
          overrides: _overrides(
            store: store,
            settings: settings,
            restart: (_) {
              restartCalls++;
              return gate.future;
            },
            engine: () => FakeEngine(RuntimePhase.running),
          ),
        ),
      );
      final c = ProviderScope.containerOf(tester.element(find.byType(WidgetsApp)));
      c.read(accessApplyProvider);
      await _pump(tester, 10);
      final apply = c.read(accessApplyProvider.notifier);
      final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
      expect(await b.durable, isTrue);
      await _pump(tester, 205); // past 20s restartTimeout

      expect(restartCalls, 1);
      expect(c.read(accessApplyProvider).journal?.engineRestart, 'pending');
      expect(c.read(accessApplyProvider).recoverError, 'engine_restart_timeout');
      expect(c.read(accessApplyProvider).hasPending, isTrue);
      expect(store.raw, isNotNull, reason: 'timeout must not clear Journal before restart confirmed');
      expect(find.text('引擎重启尚未确认完成，原记录仍保留；点重试继续，不会重复已完成设置'), findsOneWidget);

      // Retry while first underlying restart Future is still in flight.
      final retry2 = apply.retryNow();
      await _pump(tester, 15);
      expect(restartCalls, 1, reason: 'in-flight underlying restart is never duplicated');

      gate.complete(true); // late success
      await _pump(tester, 60);
      await retry2;
      await apply.whenIdle(b.journal.operationId);

      expect(restartCalls, 1, reason: 'at most ONE effective restart for this batch');
      expect(store.raw, isNull, reason: 'late confirmed success clears only after persistence');
      expect(c.read(accessApplyProvider).hasPending, isFalse);
      expect(settings.calls, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('restart timeout -> late false stays failed and active; later explicit retry restarts once and clears', (
    tester,
  ) async {
    final store = _RestartStore();
    final settings = _Settings();
    final gate = Completer<bool>();
    var restartCalls = 0;
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: const SystemAccessPage(),
        brightness: Brightness.light,
        overrides: _overrides(
          store: store,
          settings: settings,
          restart: (_) {
            restartCalls++;
            if (restartCalls == 1) return gate.future;
            return Future<bool>.value(true);
          },
          engine: () => FakeEngine(RuntimePhase.running),
        ),
      ),
    );
    final c = ProviderScope.containerOf(tester.element(find.byType(WidgetsApp)));
    c.read(accessApplyProvider);
    await _pump(tester, 10);
    final apply = c.read(accessApplyProvider.notifier);
    final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
    await b.durable;
    await _pump(tester, 205);

    gate.complete(false); // late failure settles
    await _pump(tester, 40);
    expect(restartCalls, 1);
    expect(store.raw, isNotNull, reason: 'late failure never clears active Journal');
    expect(AccessApplyJournal.read(store.raw).journal!.engineRestart, 'failed');
    expect(c.read(accessApplyProvider).hasPending, isTrue);

    await apply.retryNow();
    await _pump(tester, 30);
    expect(restartCalls, 2, reason: 'explicit retry after settled failure invokes one new restart');
    expect(store.raw, isNull);
    expect(settings.calls, 1, reason: 'applied op never replayed');
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpNonWidgetUntil(bool Function() condition, ProviderContainer c) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
