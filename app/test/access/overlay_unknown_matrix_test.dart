// Stage 5: Overlay UNKNOWN matrix across native channel -> PetOverlayStatus ->
// SystemAccessDriver -> batch state/UI, plus in-flight and lifecycle resume.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/pets/overlay_channel.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/access_apply_state.dart';
import 'package:dsh_app/state/access_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/settings/system_access_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pets/overlay/fake_overlay_native.dart';
import '../phone/support.dart';
import '../shell/golden_harness.dart';
import 'support.dart';

const _overlayChannel = MethodChannel('dsh/pet_overlay');

class _OverlayStub extends PetOverlayController {
  _OverlayStub(this.initial);

  PetOverlayStatus initial;
  PetOverlayStatus? afterTurnOn;
  Completer<void>? turnGate;
  int turnCalls = 0;

  @override
  PetOverlayStatus build() => initial;

  void push(PetOverlayStatus next) {
    initial = next;
    state = next;
  }

  @override
  Future<void> turnOn() async {
    turnCalls++;
    final gate = turnGate;
    if (gate != null) await gate.future;
    if (afterTurnOn != null) push(afterTurnOn!);
  }
}

class _PetPrefsFixed extends PetPrefsController {
  int adoptCalls = 0;
  @override
  PetPrefs build() => const PetPrefs(packExplicit: true, loaded: true);

  @override
  Future<void> adoptDefault() async {
    adoptCalls++;
  }
}

String _seedPetJournal() {
  final now = DateTime.now().millisecondsSinceEpoch;
  return jsonEncode(
    AccessApplyJournal(
      operationId: 'pet-overlay-matrix',
      createdAt: now - 1000,
      updatedAt: now,
      features: const ['pet'],
      skipped: const [],
      ops: const {
        AccessApplyOpKind.petDefault: AccessApplyOp(
          kind: AccessApplyOpKind.petDefault,
          state: AccessApplyOpState.applied,
          updatedAt: 1,
        ),
        // attempts=2 in backoff so startup auto pass skips; manual retry runs.
        AccessApplyOpKind.petOverlay: AccessApplyOp(
          kind: AccessApplyOpKind.petOverlay,
          state: AccessApplyOpState.pending,
          attempts: 2,
          updatedAt: 9999999999999,
        ),
      },
    ).toJson(),
  );
}

ProviderContainer _batchContainer({
  required _OverlayStub overlayStub,
  required FakeAccessDriver driver,
  _PetPrefsFixed? petPrefs,
}) {
  final c = ProviderContainer(
    overrides: [
      settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
      localRuntimeProvider.overrideWith(
        () =>
            FakeRuntime(const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled))),
      ),
      accessDriverProvider.overrideWithValue(driver),
      petOverlayProvider.overrideWith(() => overlayStub),
      petPrefsProvider.overrideWith(() => petPrefs ?? _PetPrefsFixed()),
      operatingSystemProvider.overrideWithValue('android'),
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

Future<void> _pump(WidgetTester tester, [int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SystemAccessDriver native boundary mapping chain', () {
    for (final tc in [
      ('granted', true, false, AccessState.on),
      ('denied', false, false, AccessState.off),
      ('unknown', null, true, AccessState.unconfirmed),
    ]) {
      test('native permission=${tc.$1} maps through PetOverlayChannel to AccessReadings state=${tc.$4}', () async {
        SharedPreferences.setMockInitialValues({});
        FakePhoneNative(status: phoneStatus(enabled: true)).install();
        FakeOverlayNative(permission: tc.$1, enabled: true).install();
        final c = ProviderContainer(overrides: [operatingSystemProvider.overrideWithValue('android')]);
        addTearDown(c.dispose);

        final r = await c.read(accessDriverProvider).read().timeout(const Duration(seconds: 10));
        expect(r.overlay, tc.$2);
        expect(r.overlayUnknown, tc.$3);
        expect(accessStateOf(AccessItem.overlay, r, const {}), tc.$4);
        if (tc.$1 == 'unknown') {
          expect(r.granted(AccessItem.overlay), isNull, reason: 'UNKNOWN is never reported as granted true/false');
        }
      });
    }

    test('native null status reply maps to overlay=null (unavailable), NOT explicit false denial', () async {
      SharedPreferences.setMockInitialValues({});
      FakePhoneNative(status: phoneStatus(enabled: true)).install();
      final channel = const MethodChannel('dsh/pet_overlay');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        return null; // native returned null
      });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
      );

      final c = ProviderContainer(overrides: [operatingSystemProvider.overrideWithValue('android')]);
      addTearDown(c.dispose);
      final r = await c.read(accessDriverProvider).read().timeout(const Duration(seconds: 10));
      expect(r.overlay, isNull);
      expect(r.overlayUnknown, isFalse);
      expect(r.granted(AccessItem.overlay), isNull);
    });

    test('native PlatformException maps to overlay=null (unavailable), NOT explicit false', () async {
      SharedPreferences.setMockInitialValues({});
      FakePhoneNative(status: phoneStatus(enabled: true)).install();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_overlayChannel, (
        call,
      ) async {
        throw PlatformException(code: 'native_unavailable');
      });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          _overlayChannel,
          null,
        ),
      );

      final c = ProviderContainer(overrides: [operatingSystemProvider.overrideWithValue('android')]);
      addTearDown(c.dispose);
      final r = await c.read(accessDriverProvider).read().timeout(const Duration(seconds: 10));
      expect(r.overlay, isNull);
      expect(r.overlayUnknown, isFalse);
    });

    testWidgets('native status hang / read timeout maps to null (never off), with no lingering widget timers', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      FakePhoneNative(status: phoneStatus(enabled: true)).install();
      final gate = Completer<Object?>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_overlayChannel, (
        call,
      ) async {
        if (call.method == 'status' || call.method == 'permissionStatus') return gate.future;
        return null;
      });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          _overlayChannel,
          null,
        ),
      );

      final c = ProviderContainer(overrides: [operatingSystemProvider.overrideWithValue('android')]);
      addTearDown(c.dispose);
      AccessReadings? result;
      c.read(accessDriverProvider).read().then((r) => result = r);
      await _pump(tester, 30); // past 2.2s SystemAccessDriver readTimeout
      expect(result, isNotNull);
      expect(result!.overlay, isNull);
      expect(result!.overlayUnknown, isFalse);
      expect(result!.granted(AccessItem.overlay), isNull);

      gate.complete(null);
      await _pump(tester, 45); // also past channel 4s internal timeout cleanup
      expect(tester.takeException(), isNull);
    });
  });

  group('batch petOverlay state matrix', () {
    test('explicit denied maps to needsUserAction (not applied, not outcomeUnknown), Journal kept', () async {
      SharedPreferences.setMockInitialValues({AccessApplyJournal.prefsKey: _seedPetJournal()});
      final overlay = _OverlayStub(const PetOverlayStatus(enabled: false, permission: PetOverlayPermission.denied));
      final driver = FakeAccessDriver(const AccessReadings(overlay: false, overlayUnknown: false));
      final c = _batchContainer(overlayStub: overlay, driver: driver);
      final apply = c.read(accessApplyProvider.notifier);
      c.read(accessApplyProvider);
      await _ticks(20);
      await apply.retryNow();
      await _ticks(10);

      final prefs = await SharedPreferences.getInstance();
      final j = AccessApplyJournal.read(prefs.getString(AccessApplyJournal.prefsKey)).journal!;
      expect(j.ops[AccessApplyOpKind.petOverlay]!.state, AccessApplyOpState.needsUserAction);
      expect(j.unfinished, isTrue);
      expect(overlay.turnCalls, 0);
    });

    test('UNKNOWN never marked applied or needsUserAction and active Journal retained on repeated retries', () async {
      SharedPreferences.setMockInitialValues({AccessApplyJournal.prefsKey: _seedPetJournal()});
      final overlay = _OverlayStub(const PetOverlayStatus(enabled: true, permission: PetOverlayPermission.unknown));
      final driver = FakeAccessDriver(const AccessReadings(overlay: null, overlayUnknown: true));
      final c = _batchContainer(overlayStub: overlay, driver: driver);
      final apply = c.read(accessApplyProvider.notifier);
      c.read(accessApplyProvider);
      await _ticks(20);

      for (var i = 0; i < 3; i++) {
        await apply.retryNow();
        await _ticks(10);
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(AccessApplyJournal.prefsKey);
        expect(raw, isNotNull, reason: 'UNKNOWN batch never cleared on retry $i');
        final op = AccessApplyJournal.read(raw).journal!.ops[AccessApplyOpKind.petOverlay]!;
        expect(op.state, AccessApplyOpState.outcomeUnknown);
        expect(op.state, isNot(AccessApplyOpState.applied));
        expect(op.state, isNot(AccessApplyOpState.needsUserAction));
        expect(c.read(accessApplyProvider).hasPending, isTrue);
      }
    });

    test('native null/unavailable never treated as applied even when overlay.enabled==true', () async {
      SharedPreferences.setMockInitialValues({AccessApplyJournal.prefsKey: _seedPetJournal()});
      final overlay = _OverlayStub(
        const PetOverlayStatus(native: false, enabled: true, permission: PetOverlayPermission.granted),
      );
      final driver = FakeAccessDriver(const AccessReadings(overlay: null, overlayUnknown: false));
      final c = _batchContainer(overlayStub: overlay, driver: driver);
      final apply = c.read(accessApplyProvider.notifier);
      c.read(accessApplyProvider);
      await _ticks(20);
      await apply.retryNow();
      await _ticks(10);

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(AccessApplyJournal.prefsKey);
      expect(raw, isNotNull);
      final op = AccessApplyJournal.read(raw).journal!.ops[AccessApplyOpKind.petOverlay]!;
      expect(op.state, AccessApplyOpState.outcomeUnknown);
      expect(op.error, 'overlay_permission_unavailable');
    });

    testWidgets(
      'UNKNOWN UI shows 暂无法确认 and pending banner; after permission granted resume/retry completes without petDefault replay',
      (tester) async {
        SharedPreferences.setMockInitialValues({AccessApplyJournal.prefsKey: _seedPetJournal()});
        final overlay = _OverlayStub(const PetOverlayStatus(enabled: true, permission: PetOverlayPermission.unknown));
        final driver = FakeAccessDriver(const AccessReadings(overlay: null, overlayUnknown: true));
        final petPrefs = _PetPrefsFixed();
        final List<Override> overrides = [
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          localRuntimeProvider.overrideWith(
            () => FakeRuntime(
              const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
            ),
          ),
          accessDriverProvider.overrideWithValue(driver),
          petOverlayProvider.overrideWith(() => overlay),
          petPrefsProvider.overrideWith(() => petPrefs),
          operatingSystemProvider.overrideWithValue('android'),
        ];
        usePhoneSurface(tester);
        await tester.pumpWidget(
          goldenApp(home: const SystemAccessPage(), brightness: Brightness.light, overrides: overrides),
        );
        await _pump(tester, 30);
        final c = ProviderScope.containerOf(tester.element(find.byType(WidgetsApp)));
        c.read(accessApplyProvider);
        await _pump(tester, 15);
        await c.read(accessApplyProvider.notifier).retryNow();
        await _pump(tester, 20);

        expect(find.text('暂无法确认'), findsOneWidget);
        expect(find.byKey(const ValueKey('access-apply-pending')), findsOneWidget);

        // Native now reports granted & working -> manual retry reconciles to applied.
        overlay.push(const PetOverlayStatus(enabled: true, permission: PetOverlayPermission.granted));
        driver.readings = const AccessReadings(overlay: true, overlayUnknown: false);
        await c.read(accessApplyProvider.notifier).retryNow();
        await _pump(tester, 20);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(AccessApplyJournal.prefsKey), isNull);
        expect(petPrefs.adoptCalls, 0, reason: 'already-applied petDefault is never repeated');
        expect(find.byKey(const ValueKey('access-apply-pending')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('turnOn in-flight timeout never replays turnOn on retry until original settles and readback verifies', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({AccessApplyJournal.prefsKey: _seedPetJournal()});
      final gate = Completer<void>();
      final overlay = _OverlayStub(const PetOverlayStatus(enabled: false, permission: PetOverlayPermission.granted))
        ..turnGate = gate
        ..afterTurnOn = const PetOverlayStatus(enabled: true, permission: PetOverlayPermission.granted);
      final driver = FakeAccessDriver(const AccessReadings(overlay: true, overlayUnknown: false));
      await tester.pumpWidget(
        goldenApp(
          home: const SizedBox(),
          brightness: Brightness.light,
          overrides: [
            accessDriverProvider.overrideWithValue(driver),
            petOverlayProvider.overrideWith(() => overlay),
            petPrefsProvider.overrideWith(_PetPrefsFixed.new),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(
                const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
              ),
            ),
          ],
        ),
      );
      final scoped = ProviderScope.containerOf(tester.element(find.byType(WidgetsApp)));
      scoped.read(accessApplyProvider);
      await _pump(tester, 15);
      final apply = scoped.read(accessApplyProvider.notifier);

      final r1 = apply.retryNow();
      await _pump(tester, 95); // past 8s overlay turnOn timeout
      await r1;
      expect(overlay.turnCalls, 1);
      expect(
        scoped.read(accessApplyProvider).journal?.ops[AccessApplyOpKind.petOverlay]?.state,
        AccessApplyOpState.outcomeUnknown,
      );

      final r2 = apply.retryNow();
      await _pump(tester, 30);
      await r2;
      expect(overlay.turnCalls, 1, reason: 'in-flight turnOn is never replayed');

      gate.complete();
      await _pump(tester, 20);
      await apply.retryNow();
      await _pump(tester, 20);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AccessApplyJournal.prefsKey), isNull);
      expect(overlay.turnCalls, 1, reason: 'readback working state confirmed without another turnOn');
    });
  });
}
