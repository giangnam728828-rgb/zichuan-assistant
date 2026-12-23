// The new 继续 contract: navigation is synchronous and unconditional; optional
// settings are a durable, bounded, retryable background batch; timeouts are
// reconciled from real state and never replay blindly.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/access_apply_journal.dart';
import 'package:dsh_app/state/access_apply_state.dart';
import 'package:dsh_app/state/access_state.dart';
import 'package:dsh_app/state/phone_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/onboarding/access_step.dart';
import 'package:dsh_app/ui/settings/system_access_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pets/overlay/fake_overlay_native.dart';
import '../phone/support.dart';
import '../shell/golden_harness.dart';
import 'support.dart';

const _primary = ValueKey('access-primary');
const _done = ValueKey('access-summary-done');

Future<void> _frames(WidgetTester tester, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pump(
  WidgetTester tester,
  Widget home,
  FakeAccessDriver driver, {
  List<Override> overrides = const [],
}) async {
  usePhoneSurface(tester);
  await tester.pumpWidget(
    goldenApp(home: home, brightness: Brightness.light, overrides: [...accessOverrides(driver), ...overrides]),
  );
  await _frames(tester);
}

/// A driver whose reads never complete.
class _HangingDriver extends FakeAccessDriver {
  _HangingDriver(super.readings);

  final Completer<AccessReadings> never = Completer<AccessReadings>();

  @override
  Future<AccessReadings> read() {
    reads++;
    return never.future;
  }
}

/// Settings whose 访问手机文件 write can be held or made to fail.
class _ToggleSettings extends FakeSettings {
  _ToggleSettings() : super(const AppSettings(loaded: true));

  Completer<void>? hold;
  bool fail = false;
  int calls = 0;

  bool _stored = false;
  bool get phoneStorage => _stored;

  @override
  Future<void> setPhoneStorage(bool value) async {
    calls++;
    if (hold != null) await hold!.future;
    if (fail) throw StateError('write failed');
    _stored = value;
    state = state.copyWith(phoneStorage: value);
  }
}

/// A journal store whose writes never confirm.
class _HangingStore implements AccessApplyStore {
  int writes = 0;

  @override
  Future<AccessApplyJournal?> read() async => null;

  @override
  Future<bool> write(AccessApplyJournal journal) {
    writes++;
    return Completer<bool>().future;
  }

  @override
  Future<bool> clear() async => true;
}

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).last);
  await tester.tap(find.text(text).last);
  await _frames(tester);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a silent permission read never leaves the step loading forever', (tester) async {
    var done = 0;
    await _pump(tester, AccessStepPage(onDone: () => done++), _HangingDriver(offPhone));
    await _tapText(tester, '语音输入');
    await tester.ensureVisible(find.byKey(_primary));
    await tester.tap(find.byKey(_primary));
    // Initial readings still silent: bounded fallback reaches the walk, then
    // the summary, within the read bounds (never an endless loading scaffold).
    await _frames(tester, 60);
    expect(find.byKey(_done), findsOneWidget);
    await tester.ensureVisible(find.byKey(_done));
    await tester.tap(find.byKey(_done));
    await tester.pump();
    expect(done, 1);
    await _frames(tester, 10);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a hanging setting write does not stop 继续; timeout is outcomeUnknown and retry reconciles', (
    tester,
  ) async {
    final settings = _ToggleSettings()..hold = Completer<void>();
    var done = 0;
    await _pump(
      tester,
      AccessStepPage(onDone: () => done++),
      FakeAccessDriver(readingsWith(offPhone, storage: true)),
      overrides: [
        settingsProvider.overrideWith(() => settings),
        localRuntimeProvider.overrideWith(() => FakeEngine(RuntimePhase.installed)),
      ],
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    await container.read(accessSetupProvider.notifier).choose({AccessFeature.files});
    await _frames(tester, 20);
    expect(find.byKey(_done), findsOneWidget);
    await tester.ensureVisible(find.byKey(_done));
    await tester.tap(find.byKey(_done));
    await tester.pump();
    expect(done, 1, reason: 'navigation is not blocked by a held write');
    await _frames(tester, 2);
    expect(container.read(accessApplyProvider).hasPending, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(AccessSetupController.prefsKey), isFalse);

    // Past the write bound: the op is now outcomeUnknown, not failed/replayed.
    await _frames(tester, 55);
    final pending = container.read(accessApplyProvider).journal!.ops[AccessApplyOpKind.files]!;
    expect(pending.state, AccessApplyOpState.outcomeUnknown);
    expect(settings.phoneStorage, isFalse);
    expect(settings.calls, 1);

    // The held write later lands; retry reconciles from real state without
    // replaying the write.
    settings.hold!.complete();
    await _frames(tester, 10);
    expect(settings.phoneStorage, isTrue);
    await container.read(accessApplyProvider.notifier).retryNow();
    await _frames(tester, 5);
    expect(settings.calls, 1, reason: 'already applied: never replayed');
    expect(container.read(accessApplyProvider).hasPending, isFalse);
    expect(prefs.containsKey(AccessApplyJournal.prefsKey), isFalse);
  });

  testWidgets('a journal write that never confirms still navigates and keeps the original selection', (tester) async {
    final store = _HangingStore();
    var done = 0;
    await _pump(
      tester,
      AccessStepPage(onDone: () => done++),
      FakeAccessDriver(readingsWith(offPhone, mic: true)),
      overrides: [accessApplyStoreProvider.overrideWithValue(store)],
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    await container.read(accessSetupProvider.notifier).choose({AccessFeature.voice});
    await _frames(tester, 20);
    await tester.ensureVisible(find.byKey(_done));
    await tester.tap(find.byKey(_done));
    await tester.pump();
    expect(done, 1);
    await _frames(tester, 60); // past the journal write timeout
    expect(store.writes, greaterThan(0));
    final prefs = await SharedPreferences.getInstance();
    // Not durable: the original picks stay so the next launch can regenerate.
    expect(prefs.containsKey(AccessSetupController.prefsKey), isTrue);
    expect(tester.takeException(), isNull);

    // Disposing the page while the background task is still pending is safe.
    await tester.pumpWidget(const SizedBox.shrink());
    await _frames(tester, 10);
    expect(tester.takeException(), isNull);
  });

  testWidgets('double 继续 navigates once; a disposed page takes no further callbacks', (tester) async {
    var done = 0;
    await _pump(tester, AccessStepPage(onDone: () => done++), FakeAccessDriver(readingsWith(offPhone, mic: true)));
    final container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    await container.read(accessSetupProvider.notifier).choose({AccessFeature.voice});
    await _frames(tester, 20);
    await tester.ensureVisible(find.byKey(_done));
    await tester.tap(find.byKey(_done));
    await tester.tap(find.byKey(_done), warnIfMissed: false);
    await tester.pump();
    expect(done, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await _frames(tester, 10);
    expect(done, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('restart recovery uses the journal, drops stale selection, and skips applied ops', (tester) async {
    SharedPreferences.setMockInitialValues({
      AccessSetupController.prefsKey: jsonEncode({
        'features': ['files', 'phone'],
        'skipped': [],
      }),
      AccessApplyJournal.prefsKey: jsonEncode(
        AccessApplyJournal(
          operationId: 'op-recovered',
          createdAt: 1,
          updatedAt: 0,
          features: const ['files', 'phone'],
          skipped: const [],
          ops: {
            AccessApplyOpKind.files: const AccessApplyOp(
              kind: AccessApplyOpKind.files,
              state: AccessApplyOpState.applied,
            ),
            AccessApplyOpKind.phoneEnable: const AccessApplyOp(kind: AccessApplyOpKind.phoneEnable),
            AccessApplyOpKind.phoneConfirmMode: const AccessApplyOp(kind: AccessApplyOpKind.phoneConfirmMode),
          },
        ).toJson(),
      ),
    });
    final phone = FakePhoneNative(status: phoneStatus(enabled: false))..install();
    FakeOverlayNative(permission: 'granted')..install();
    final settings = _ToggleSettings();
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: const SizedBox(),
        brightness: Brightness.light,
        overrides: [
          settingsProvider.overrideWith(() => settings),
          localRuntimeProvider.overrideWith(
            () => FakeRuntime(
              const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
            ),
          ),
          accessDriverProvider.overrideWithValue(FakeAccessDriver(offPhone)),
        ],
      ),
    );
    await _frames(tester, 20);
    final c = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    c.read(accessApplyProvider);
    c.read(accessSetupProvider);
    await _frames(tester, 20);
    // files was already applied: its write is not repeated.
    expect(settings.calls, 0);
    expect(settings.phoneStorage, isFalse);
    expect(phone.methods, contains('setEnabled'));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(AccessSetupController.prefsKey), isFalse);
    expect(prefs.containsKey(AccessApplyJournal.prefsKey), isFalse);
    expect(c.read(accessApplyProvider).hasPending, isFalse);
  });

  testWidgets('a corrupt journal is kept as recoverable state; the original selection stays', (tester) async {
    const broken = '{not valid json';
    SharedPreferences.setMockInitialValues({
      AccessSetupController.prefsKey: jsonEncode({
        'features': ['voice'],
        'skipped': [],
      }),
      AccessApplyJournal.prefsKey: broken,
    });
    await _pump(tester, AccessStepPage(onDone: () {}), FakeAccessDriver(readingsWith(offPhone, mic: true)));
    final c = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    c.read(accessApplyProvider);
    await _frames(tester, 4);
    expect(c.read(accessSetupProvider).features, {AccessFeature.voice});
    expect(c.read(accessApplyProvider).corrupt, isTrue, reason: 'must not be treated as done');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AccessApplyJournal.prefsKey), broken);
    expect(prefs.getString(AccessApplyJournal.corruptBackupKey), broken);
    expect(prefs.containsKey(AccessSetupController.prefsKey), isTrue);
  });

  testWidgets('background failures are visible in 系统权限 with a retry that applies', (tester) async {
    SharedPreferences.setMockInitialValues({
      AccessApplyJournal.prefsKey: jsonEncode(
        AccessApplyJournal(
          operationId: 'op-failed',
          createdAt: DateTime.now().millisecondsSinceEpoch,
          updatedAt: 0,
          features: const ['files'],
          skipped: const [],
          ops: {
            AccessApplyOpKind.files: AccessApplyOp(
              kind: AccessApplyOpKind.files,
              state: AccessApplyOpState.failed,
              attempts: 2,
              error: 'storage_write_failed',
              updatedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          },
        ).toJson(),
      ),
    });
    final settings = _ToggleSettings();
    await _pump(
      tester,
      const SystemAccessPage(),
      FakeAccessDriver(readingsWith(offPhone, storage: true)),
      overrides: [
        settingsProvider.overrideWith(() => settings),
        localRuntimeProvider.overrideWith(() => FakeEngine(RuntimePhase.installed)),
      ],
    );
    expect(find.byKey(const ValueKey('access-apply-pending')), findsOneWidget);
    expect(find.text('没能完成设置'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('access-apply-retry')));
    await _frames(tester, 20);
    expect(settings.phoneStorage, isTrue);
    expect(find.byKey(const ValueKey('access-apply-pending')), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(AccessApplyJournal.prefsKey), isFalse);
  });

  testWidgets(
    'a hung pending-confirm write never replays while native Future is in flight; readback + cleanup settles once',
    (tester) async {
      const target = PhoneConfirmMode.always;
      SharedPreferences.setMockInitialValues({PhoneController.confirmPendingKey: target.name});
      final phone = FakePhoneNative(
        status: phoneStatus(enabled: true),
        policies: {...defaultPolicies(), 'confirmMode': PhoneConfirmMode.ask.name},
      )..install();
      final gate = Completer<bool>();
      var setPoliciesCalls = 0;
      phone.onSetPolicies = (args) async {
        setPoliciesCalls++;
        final ok = await gate.future;
        if (ok) phone.policies = {...phone.policies, ...args};
        return ok;
      };
      usePhoneSurface(tester);
      await tester.pumpWidget(
        goldenApp(
          home: const SizedBox(),
          brightness: Brightness.light,
          overrides: [
            settingsProvider.overrideWith(() => _ToggleSettings()),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(
                const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.notInstalled)),
              ),
            ),
          ],
        ),
      );
      final c = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
      final phoneState = c.read(phoneProvider.notifier);

      var firstDone = false;
      bool? firstResult;
      phoneState.applyPendingConfirmMode().then((v) {
        firstDone = true;
        firstResult = v;
      });
      await _frames(tester, 50); // beyond the 4s native write bound
      expect(firstDone, isTrue);
      expect(firstResult, isFalse, reason: 'unconfirmed side effect is not complete');
      expect(setPoliciesCalls, 1);
      expect(phoneState.hasConfirmNativeWriteInFlight, isTrue, reason: 'underlying native write is still pending');

      PendingConfirmApplyResult? secondResult;
      phoneState.applyPendingConfirmModeDetailed().then((r) => secondResult = r);
      await _frames(tester, 10);
      expect(secondResult, isNotNull);
      expect(secondResult!.status, PendingConfirmApplyStatus.inFlight);
      expect(secondResult!.completed, isFalse);
      expect(setPoliciesCalls, 1, reason: 'never replay native setPolicies while original Future is in flight');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PhoneController.confirmPendingKey), target.name, reason: 'pending key kept');

      // The original native write finally lands: readback now proves side effect.
      gate.complete(true);
      await _frames(tester, 15);
      expect(phoneState.hasConfirmNativeWriteInFlight, isFalse);

      var thirdDone = false;
      bool? thirdResult;
      phoneState.applyPendingConfirmMode().then((v) {
        thirdDone = true;
        thirdResult = v;
      });
      await _frames(tester, 20);
      expect(thirdDone, isTrue);
      expect(thirdResult, isTrue, reason: 'readback confirmed side effect and verified pending cleanup');
      expect(setPoliciesCalls, 1, reason: 'already effective policy is never written twice');
      await prefs.reload();
      expect(prefs.getString(PhoneController.confirmPendingKey), isNull);
      expect(phone.policies['confirmMode'], target.name);
      expect(tester.takeException(), isNull);
    },
  );
}
