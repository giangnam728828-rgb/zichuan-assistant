// Stage 5: selection persistence serialization/failure/timeout consistency and
// Dart container/process rebuild recovery + lifecycle resume.
// NOTE: tests here are Dart/widget level; they NEVER claim Android Activity
// destroy/recreate or vivo X300 Pro physical-device verification.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/phone/phone_channel.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/access_apply_state.dart';
import 'package:dsh_app/state/access_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/bounded_timeouts.dart';
import 'package:dsh_app/state/phone_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/onboarding/access_step.dart';
import 'package:dsh_app/ui/settings/system_access_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import '../pets/overlay/fake_overlay_native.dart';
import '../phone/support.dart';
import '../shell/golden_harness.dart';
import 'support.dart';

const _pkSel = 'flutter.${AccessSetupController.prefsKey}';
const _selKey = AccessSetupController.prefsKey;

class _SelPrefsPlatform extends InMemorySharedPreferencesStore {
  _SelPrefsPlatform(super.data) : super.withData();

  int stringSetAttempts = 0;
  int stringSetCallToFail = -1;
  int stringSetCallToThrow = -1;
  int stringSetCallSilent = -1;
  Completer<void>? stringSetGate;
  bool failRemove = false;
  bool throwRemove = false;
  bool silentRemove = false;

  @override
  Future<Map<String, Object>> getAll() =>
      super.getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')));

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (valueType == 'String' && key == _pkSel) {
      stringSetAttempts++;
      final n = stringSetAttempts;
      final gate = stringSetGate;
      if (gate != null) await gate.future;
      if (n == stringSetCallToThrow) throw StateError('injected selection set throw');
      if (n == stringSetCallToFail) return false;
      if (n == stringSetCallSilent) return true; // backend unchanged
    }
    return super.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) async {
    if (key == _pkSel) {
      if (throwRemove) throw StateError('injected selection remove throw');
      if (failRemove) return false;
      if (silentRemove) return true;
    }
    return super.remove(key);
  }

  Future<String?> groundTruthRaw() async {
    final map = await super.getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')));
    return map[_pkSel] as String?;
  }
}

_SelPrefsPlatform _installSelPrefs([Map<String, Object> values = const {}]) {
  final previous = SharedPreferencesStorePlatform.instance;
  final platform = _SelPrefsPlatform({for (final e in values.entries) 'flutter.${e.key}': e.value});
  SharedPreferencesStorePlatform.instance = platform;
  SharedPreferences.resetStatic();
  addTearDown(() {
    platform.stringSetGate?.complete();
    SharedPreferencesStorePlatform.instance = previous;
    SharedPreferences.resetStatic();
  });
  return platform;
}

Future<void> _ticks([int n = 30]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<void> _pump(WidgetTester tester, [int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Set<AccessFeature>? _featuresOfRaw(String? raw) {
  if (raw == null) return null;
  final m = jsonDecode(raw) as Map;
  return {for (final n in (m['features'] as List? ?? const [])) AccessFeature.values.asNameMap()[n]!};
}

Future<void> _expectStateMatchesBackend(_SelPrefsPlatform platform, AccessSetup s) async {
  final backend = await platform.groundTruthRaw();
  final expectedFeatures = _featuresOfRaw(backend);
  expect(s.features, expectedFeatures);
  final expectedSkipped = backend == null
      ? const <AccessItem>{}
      : ((jsonDecode(backend)['skipped'] as List?) ?? const []).map((e) => AccessItem.values.asNameMap()[e]!).toSet();
  expect(s.skipped, expectedSkipped);
}

List<Override> _baseOverrides() => [
  settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
  localRuntimeProvider.overrideWith(
    () => FakeRuntime(const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled))),
  ),
  accessDriverProvider.overrideWithValue(FakeAccessDriver(offPhone)),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('selection persistence serialization, bool/readback checks and failure consistency', () {
    test('verified choose / skip / clear keep memory and backend byte-consistent', () async {
      final platform = _installSelPrefs();
      final c = ProviderContainer(overrides: _baseOverrides());
      addTearDown(c.dispose);
      final n = c.read(accessSetupProvider.notifier);
      await _ticks(10);
      await n.choose({AccessFeature.voice, AccessFeature.phone});
      expect(c.read(accessSetupProvider).persistError, isNull);
      await _expectStateMatchesBackend(platform, c.read(accessSetupProvider));

      await n.skip(AccessItem.popup);
      expect(c.read(accessSetupProvider).skipped, {AccessItem.popup});
      await _expectStateMatchesBackend(platform, c.read(accessSetupProvider));

      await n.clear();
      expect(c.read(accessSetupProvider).features, isNull);
      expect(await platform.groundTruthRaw(), isNull);
      expect(c.read(accessSetupProvider).persistError, isNull);
    });

    test('clear remove false, throw and silent non-removal restore state from backend and keep key', () async {
      for (final mode in ['false', 'throw', 'silent']) {
        final platform = _installSelPrefs();
        final c = ProviderContainer(overrides: _baseOverrides());
        final n = c.read(accessSetupProvider.notifier);
        await _ticks(10);
        await n.choose({AccessFeature.voice});
        final before = await platform.groundTruthRaw();
        expect(before, isNotNull);

        platform.failRemove = mode == 'false';
        platform.throwRemove = mode == 'throw';
        platform.silentRemove = mode == 'silent';
        await n.clear(); // never throws

        expect(c.read(accessSetupProvider).features, {AccessFeature.voice}, reason: mode);
        expect(c.read(accessSetupProvider).persistError, isNotNull);
        expect(await platform.groundTruthRaw(), before, reason: '$mode remove failed, raw selection kept');
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        expect(prefs.getString(_selKey), before, reason: 'platform cache also reloaded to backend truth');

        platform.failRemove = false;
        platform.throwRemove = false;
        platform.silentRemove = false;
        await n.clear();
        expect(c.read(accessSetupProvider).features, isNull);
        expect(await platform.groundTruthRaw(), isNull);
        c.dispose();
      }
    });

    test('choose setString=false and setString=true-but-not-stored never pretend new choice saved', () async {
      final platform = _installSelPrefs()..stringSetCallToFail = 2;
      final c = ProviderContainer(overrides: _baseOverrides());
      addTearDown(c.dispose);
      final n = c.read(accessSetupProvider.notifier);
      await _ticks(10);
      await n.choose({AccessFeature.voice});
      expect(c.read(accessSetupProvider).features, {AccessFeature.voice});

      await n.choose({AccessFeature.files}); // call 2 returns false
      expect(c.read(accessSetupProvider).features, {AccessFeature.voice});
      expect(c.read(accessSetupProvider).persistError, 'selection_save_false');
      expect(_featuresOfRaw(await platform.groundTruthRaw()), {AccessFeature.voice});

      platform.stringSetCallSilent = 3;
      await n.choose({AccessFeature.phone}); // call 3 silent true
      expect(c.read(accessSetupProvider).features, {AccessFeature.voice});
      expect(c.read(accessSetupProvider).persistError, 'selection_readback_mismatch');
      expect(_featuresOfRaw(await platform.groundTruthRaw()), {AccessFeature.voice});
    });

    testWidgets('choose write timeout releases caller but NOT queue; second timed-out task never writes after settle', (
      tester,
    ) async {
      final platform = _installSelPrefs();
      final c = ProviderContainer(overrides: _baseOverrides());
      addTearDown(c.dispose);
      final n = c.read(accessSetupProvider.notifier);
      await _pump(tester, 5); // pump fake clock so initial _loadBody timers/microtasks settle
      await n.choose({AccessFeature.voice}); // attempt #1 verified
      expect(platform.stringSetAttempts, 1);

      final gate = Completer<void>();
      platform.stringSetGate = gate; // attempt #2 will block before backend write
      var f1Done = false;
      final f1 = n.choose({AccessFeature.files}).whenComplete(() => f1Done = true);
      await _pump(tester, 50); // > 4s caller bound
      expect(f1Done, isTrue);
      await f1;
      expect(await platform.groundTruthRaw() != null, isTrue);
      expect(_featuresOfRaw(await platform.groundTruthRaw()), {AccessFeature.voice});

      // While write #2 underlying Future is still hung, a second choose also times out
      // and is marked cancelled BEFORE it ever enters body.
      var f2Done = false;
      final f2 = n.choose({AccessFeature.background}).whenComplete(() => f2Done = true);
      await _pump(tester, 50);
      expect(f2Done, isTrue);
      await f2;
      expect(
        platform.stringSetAttempts,
        2,
        reason: 'in-flight #2 entered platform once; queued #3 has NOT started while #2 hangs',
      );

      // Release underlying write #2; first writes files late, second timed-out task is SKIPPED.
      gate.complete();
      platform.stringSetGate = null;
      await _pump(tester, 30);
      expect(
        platform.stringSetAttempts,
        2,
        reason: 'only original #2 write ever ran; timed-out #3 never wrote even after #2 settled',
      );
      final backend = await platform.groundTruthRaw();
      expect(_featuresOfRaw(backend), {AccessFeature.files});
      expect(c.read(accessSetupProvider).features, _featuresOfRaw(backend), reason: 'memory matches actual backend');
      expect(c.read(accessSetupProvider).persistError, isNotNull, reason: 'timeout remains observable');
    });

    test('rapid mixed choose/skip/clear with first-call failure never rolls back over a later success', () async {
      final platform = _installSelPrefs()..stringSetCallToFail = 2; // first choose after seed fails (seed is #1)
      final c = ProviderContainer(overrides: _baseOverrides());
      addTearDown(c.dispose);
      final n = c.read(accessSetupProvider.notifier);
      await _ticks(10);
      await n.choose({AccessFeature.voice}); // #1 seed succeeds
      // Override fault to next call number dynamically:
      platform.stringSetCallToFail = platform.stringSetAttempts + 1;

      await Future.wait([
        n.choose({AccessFeature.files}), // fails
        n.skip(AccessItem.battery),
        n.clear(),
        n.choose({AccessFeature.alerts}),
      ]);
      await _ticks(20);
      final backend = await platform.groundTruthRaw();
      expect(_featuresOfRaw(backend), {AccessFeature.alerts});
      expect(c.read(accessSetupProvider).features, {AccessFeature.alerts});
      expect(c.read(accessSetupProvider).persistError, isNull, reason: 'final successful op clears error flag');
      await _expectStateMatchesBackend(platform, c.read(accessSetupProvider));
    });

    testWidgets('UI shows retry notice and persisted selection (not failed pick) on save/remove failure', (
      tester,
    ) async {
      final seedRaw = jsonEncode({
        'features': ['voice'],
        'skipped': <String>[],
      });
      final platform = _installSelPrefs({AccessSetupController.prefsKey: seedRaw});
      final overrides = _baseOverrides();
      usePhoneSurface(tester);
      await tester.pumpWidget(
        goldenApp(
          home: AccessStepPage(onDone: () {}),
          brightness: Brightness.light,
          overrides: overrides,
        ),
      );
      await _pump(tester, 20);
      final c = ProviderScope.containerOf(tester.element(find.byType(WidgetsApp)));
      final n = c.read(accessSetupProvider.notifier);
      expect(c.read(accessSetupProvider).features, {AccessFeature.voice});

      // 1. Failed setString on skip: SnackBar warns, memory and backend stay {voice}, skipped unchanged.
      platform.stringSetCallToFail = platform.stringSetAttempts + 1;
      await n.skip(AccessItem.battery);
      await _pump(tester, 10);
      expect(find.text('这次选择尚未保存成功，已显示当前实际保存的选择，请重试'), findsOneWidget);
      expect(c.read(accessSetupProvider).features, {AccessFeature.voice});
      expect(c.read(accessSetupProvider).skipped, isNot(contains(AccessItem.battery)));
      expect(_featuresOfRaw(await platform.groundTruthRaw()), {AccessFeature.voice});

      // 2. Failed remove on clear: SnackBar warns again, original persisted choice is NOT reported cleared.
      await tester.pump(const Duration(seconds: 5)); // let first SnackBar dismiss cleanly
      platform.failRemove = true;
      await n.clear();
      await _pump(tester, 10);
      expect(find.text('这次选择尚未保存成功，已显示当前实际保存的选择，请重试'), findsOneWidget);
      expect(c.read(accessSetupProvider).features, {AccessFeature.voice});
      expect(_featuresOfRaw(await platform.groundTruthRaw()), {AccessFeature.voice});
      expect(c.read(accessSetupProvider).persistError, isNotNull);
      expect(tester.takeException(), isNull);
    });

    test('post-acceptance selection remove failure keeps stored key and retry removes without new batch', () async {
      final platform = _installSelPrefs()..failRemove = false;
      final settings = _SettingsCounter();
      final c = ProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => settings),
          localRuntimeProvider.overrideWith(
            () => FakeRuntime(
              const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
            ),
          ),
          accessDriverProvider.overrideWithValue(FakeAccessDriver(readingsWith(offPhone, storage: true))),
        ],
      );
      addTearDown(c.dispose);
      final n = c.read(accessSetupProvider.notifier);
      await _ticks(10);
      await n.choose({AccessFeature.files});

      platform.failRemove = true;
      await n.finish();
      await _ticks(20);
      expect(c.read(accessSetupProvider).selectionCleanupPending, isTrue);
      expect(await platform.groundTruthRaw(), isNotNull, reason: 'remove failed so stored selection remains');
      expect(settings.calls, 1);

      platform.failRemove = false;
      await n.retryPendingSelectionCleanup();
      expect(c.read(accessSetupProvider).selectionCleanupPending, isFalse);
      expect(await platform.groundTruthRaw(), isNull);
      expect(settings.calls, 1, reason: 'cleanup retry never creates a new batch');
    });

    testWidgets('dispose during pending selection write cancels timers and completes caller safely', (tester) async {
      final platform = _installSelPrefs()..stringSetGate = Completer<void>();
      usePhoneSurface(tester);
      await tester.pumpWidget(
        goldenApp(
          home: AccessStepPage(onDone: () {}),
          brightness: Brightness.light,
          overrides: _baseOverrides(),
        ),
      );
      await _pump(tester, 15);
      final c = ProviderScope.containerOf(tester.element(find.byType(WidgetsApp)));
      final n = c.read(accessSetupProvider.notifier);
      var done = false;
      n.choose({AccessFeature.voice}).whenComplete(() => done = true);
      await _pump(tester, 3);
      await tester.pumpWidget(const SizedBox.shrink()); // dispose page/provider scope
      await _pump(tester, 5);
      expect(done, isTrue, reason: 'dispose completes bounded caller future');
      platform.stringSetGate!.complete();
      platform.stringSetGate = null;
      await _pump(tester, 10);
      expect(tester.takeException(), isNull);
    });
  });

  group('BoundedTimeouts standalone semantics (caller timeout never cancels action)', () {
    test(
      'timeout only bounds caller wait; underlying action completes and late value is delivered to internal listener',
      () async {
        final timeouts = BoundedTimeouts();
        addTearDown(timeouts.cancelAll);
        final gate = Completer<String>();
        var underlyingFinished = false;
        final underlying = gate.future.then((v) {
          underlyingFinished = true;
          return v;
        });

        await expectLater(
          timeouts.run(() => underlying, const Duration(milliseconds: 30), () => 'caller-timeout-fallback'),
          completion('caller-timeout-fallback'),
        );
        expect(underlyingFinished, isFalse, reason: 'underlying action is NOT cancelled by BoundedTimeouts');
        gate.complete('late-real-result');
        expect(await underlying, 'late-real-result', reason: 'underlying action runs to completion exactly once');
        expect(underlyingFinished, isTrue);
      },
    );
  });

  group('Dart container/process rebuild recovery (NOT Android Activity recreate) and lifecycle resume', () {
    test('process rebuild normalizes leftover running Journal without repeating applied file setting and ignores dead batch late write', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      // Seed persisted active Journal simulating process killed after files setPhoneStorage landed:
      final persisted = AccessApplyJournal(
        operationId: 'rebuild-batch',
        createdAt: now - 10000,
        updatedAt: now - 5000,
        features: const ['files', 'phone'],
        skipped: const [],
        ops: const {
          AccessApplyOpKind.files: AccessApplyOp(
            kind: AccessApplyOpKind.files,
            state: AccessApplyOpState.running, // crashed mid-op
            attempts: 1,
            updatedAt: 1,
          ),
          AccessApplyOpKind.phoneEnable: AccessApplyOp(
            kind: AccessApplyOpKind.phoneEnable,
            state: AccessApplyOpState.pending,
          ),
          AccessApplyOpKind.phoneConfirmMode: AccessApplyOp(
            kind: AccessApplyOpKind.phoneConfirmMode,
            state: AccessApplyOpState.pending,
          ),
        },
      );
      SharedPreferences.setMockInitialValues({AccessApplyJournal.prefsKey: jsonEncode(persisted.toJson())});
      FakeOverlayNative(permission: 'granted').install();
      final phone = FakePhoneNative(status: phoneStatus(enabled: false))..install();
      final settings = _SettingsCounter(initialStorage: true); // storage side effect ALREADY landed before kill
      final c = ProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => settings),
          phoneChannelProvider.overrideWithValue(PhoneChannel()),
          localRuntimeProvider.overrideWith(
            () => FakeRuntime(
              const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
            ),
          ),
          accessDriverProvider.overrideWithValue(FakeAccessDriver(readingsWith(offPhone, storage: true))),
        ],
      );
      addTearDown(c.dispose);
      c.read(accessApplyProvider);
      await _ticks(80);

      expect(
        settings.calls,
        0,
        reason: 'leftover running files reconciled from real phoneStorage=true, never replayed',
      );
      expect(phone.callsOf('setEnabled').length, 1, reason: 'pending phoneEnable resumed exactly once');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AccessApplyJournal.prefsKey), isNull);
      expect(c.read(accessApplyProvider).hasPending, isFalse);
    });

    test(
      'old container disposed mid-side-effect cannot clear or overwrite Journal after new container rebuild',
      () async {
        SharedPreferences.setMockInitialValues({});
        final c1 = ProviderContainer(overrides: _baseOverrides());
        final c1Apply = c1.read(accessApplyProvider.notifier);
        await _ticks(10);
        final first = c1Apply.begin(features: {AccessFeature.voice}, skipped: const {}); // voice zero ops -> completes
        await first.durable;
        await _ticks(20);

        // Simulate process kill with an unfinished phoneEnable batch persisted:
        final prefs = await SharedPreferences.getInstance();
        final now = DateTime.now().millisecondsSinceEpoch;
        final j = AccessApplyJournal(
          operationId: 'survive-rebuild',
          createdAt: now,
          updatedAt: now,
          features: const ['phone'],
          skipped: const [],
          ops: const {
            AccessApplyOpKind.phoneEnable: AccessApplyOp(
              kind: AccessApplyOpKind.phoneEnable,
              state: AccessApplyOpState.applied,
            ),
            AccessApplyOpKind.phoneConfirmMode: AccessApplyOp(
              kind: AccessApplyOpKind.phoneConfirmMode,
              state: AccessApplyOpState.pending,
            ),
          },
        );
        await prefs.setString(AccessApplyJournal.prefsKey, jsonEncode(j.toJson()));
        SharedPreferences.setMockInitialValues({
          AccessApplyJournal.prefsKey: jsonEncode(j.toJson()),
          PhoneController.confirmPendingKey: PhoneConfirmMode.task.name,
        });
        FakePhoneNative(status: phoneStatus(enabled: true)).install();
        c1.read(phoneProvider);
        c1.dispose(); // process/container 1 dies

        // Container 2 recovers surviving Journal and completes confirmMode from pending key.
        FakePhoneNative(status: phoneStatus(enabled: true)).install();
        final c2 = ProviderContainer(overrides: _baseOverrides());
        addTearDown(c2.dispose);
        c2.read(accessApplyProvider);
        await _ticks(80);
        final prefs2 = await SharedPreferences.getInstance();
        expect(prefs2.getString(AccessApplyJournal.prefsKey), isNull);
        expect(c2.read(accessApplyProvider).hasPending, isFalse);
      },
    );

    test('corrupt active raw and backup survive ProviderContainer destruction/recreation unchanged', () async {
      const broken = '{"schemaVersion":77,"keep":"me-exactly"}';
      SharedPreferences.setMockInitialValues({
        AccessApplyJournal.prefsKey: broken,
        AccessSetupController.prefsKey: jsonEncode({
          'features': ['voice'],
          'skipped': <String>[],
        }),
      });
      final c1 = ProviderContainer(overrides: _baseOverrides());
      c1.read(accessApplyProvider);
      c1.read(accessSetupProvider);
      await _ticks(30);
      expect(c1.read(accessApplyProvider).corrupt, isTrue);
      expect(c1.read(accessApplyProvider).backupProtected, isTrue);
      c1.dispose();

      final c2 = ProviderContainer(overrides: _baseOverrides());
      addTearDown(c2.dispose);
      c2.read(accessApplyProvider);
      c2.read(accessSetupProvider);
      await _ticks(30);
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(prefs.getString(AccessApplyJournal.prefsKey), broken);
      expect(prefs.getString(AccessApplyJournal.corruptBackupKey), broken);
      expect(prefs.getString(AccessSetupController.prefsKey), isNotNull);
      expect(c2.read(accessSetupProvider).features, {AccessFeature.voice});
    });

    testWidgets('SystemAccessPage onResume lifecycle calls resumePending and applies granted permission once', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final driver = FakeAccessDriver(readingsWith(offPhone, storage: false));
      final settings = _SettingsCounter();
      final overrides = [
        settingsProvider.overrideWith(() => settings),
        localRuntimeProvider.overrideWith(
          () => FakeRuntime(
            const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
          ),
        ),
        accessDriverProvider.overrideWithValue(driver),
        operatingSystemProvider.overrideWithValue('android'),
      ];
      usePhoneSurface(tester);
      await tester.pumpWidget(
        goldenApp(home: const SystemAccessPage(), brightness: Brightness.light, overrides: overrides),
      );
      await _pump(tester, 15);
      final c = ProviderScope.containerOf(tester.element(find.byType(WidgetsApp)));
      final apply = c.read(accessApplyProvider.notifier);
      final b = apply.begin(features: {AccessFeature.files}, skipped: const {});
      await b.durable;
      await _pump(tester, 30);
      expect(c.read(accessApplyProvider).hasPending, isTrue);
      expect(settings.calls, 0, reason: 'permission off needs user action, nothing applied');

      // User grants in system settings; returning resumes and applies without tapping retry.
      driver.readings = readingsWith(offPhone, storage: true);
      await awayAndBack(tester);
      await _pump(tester, 30);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AccessApplyJournal.prefsKey), isNull);
      expect(settings.calls, 1);
      expect(c.read(accessApplyProvider).hasPending, isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}

class _SettingsCounter extends FakeSettings {
  _SettingsCounter({bool initialStorage = false}) : super(AppSettings(loaded: true, phoneStorage: initialStorage));

  int calls = 0;

  @override
  Future<void> setPhoneStorage(bool value) async {
    calls++;
    state = state.copyWith(phoneStorage: value);
  }
}
