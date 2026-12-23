// Live widget tests for UNKNOWN overlay status and timeout reconciliation.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/access_apply_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/access_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/settings/system_access_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support.dart';

class _Settings extends FakeSettings {
  _Settings() : super(const AppSettings(loaded: true));

  int calls = 0;
  Completer<void>? hold;

  bool get phoneStorage => state.phoneStorage;

  @override
  Future<void> setPhoneStorage(bool value) async {
    calls++;
    final gate = hold;
    if (gate != null) await gate.future;
    state = state.copyWith(phoneStorage: value);
  }
}

class _UnknownReadings extends AccessReadingsController {
  static const _r = AccessReadings(vendor: 'vivo', overlayUnknown: true);

  @override
  Future<AccessReadings> build() async => _r;

  @override
  Future<AccessReadings> refresh() async {
    state = const AsyncData(_r);
    return _r;
  }
}

Future<void> _frames(WidgetTester tester, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('vivo UNKNOWN is a distinct state, neither on nor off', () {
    const readings = AccessReadings(vendor: 'vivo', overlayUnknown: true);
    expect(accessStateOf(AccessItem.overlay, readings, const {}), AccessState.unconfirmed);
    expect(AccessState.unconfirmed.settled, isFalse);
    expect(readings.granted(AccessItem.overlay), isNull);
  });

  testWidgets('a vivo UNKNOWN overlay is shown as 暂无法确认', (tester) async {
    SharedPreferences.setMockInitialValues({});
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: const SystemAccessPage(),
        brightness: Brightness.light,
        overrides: [
          accessReadingsProvider.overrideWith(_UnknownReadings.new),
          operatingSystemProvider.overrideWithValue('android'),
        ],
      ),
    );
    await _frames(tester);
    expect(find.text('允许显示在其他应用上层'), findsOneWidget);
    expect(find.text('暂无法确认'), findsOneWidget);
  });

  testWidgets('A-05 retry while the timed-out write is still in flight never replays', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = _Settings()..hold = Completer<void>();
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
          accessDriverProvider.overrideWithValue(FakeAccessDriver(readingsWith(offPhone, storage: true))),
        ],
      ),
    );
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    final apply = c.read(accessApplyProvider.notifier);
    final acceptance = apply.begin(
      features: {AccessFeature.files},
      skipped: {},
      readings: readingsWith(offPhone, storage: true),
    );
    await tester.pump();
    expect(await acceptance.durable, isTrue);

    await _frames(tester, 55);
    expect(settings.calls, 1);
    expect(settings.hold!.isCompleted, isFalse);
    expect(c.read(accessApplyProvider).journal!.ops[AccessApplyOpKind.files]!.state, AccessApplyOpState.outcomeUnknown);

    await apply.retryNow();
    expect(settings.calls, 1, reason: 'the original call is still in flight');

    settings.hold!.complete();
    await _frames(tester, 10);
    await apply.retryNow();
    await tester.pump();
    expect(settings.phoneStorage, isTrue);
    expect(settings.calls, 1, reason: 'reconciled from real state, never replayed');
    expect(c.read(accessApplyProvider).hasPending, isFalse);
  });
  testWidgets('a damaged journal is shown as recoverable and retry keeps the original selection', (tester) async {
    const broken = '{bad journal';
    SharedPreferences.setMockInitialValues({
      AccessApplyJournal.prefsKey: broken,
      AccessSetupController.prefsKey: jsonEncode({
        'features': ['voice'],
        'skipped': [],
      }),
    });
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: const SystemAccessPage(),
        brightness: Brightness.light,
        overrides: [
          accessReadingsProvider.overrideWith(_UnknownReadings.new),
          operatingSystemProvider.overrideWithValue('android'),
        ],
      ),
    );
    await _frames(tester);
    expect(find.text('设置记录异常'), findsOneWidget);
    expect(find.text('已保留你的原始选择，点重试可重新开始'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('access-apply-retry')));
    await _frames(tester, 12);
    expect(find.text('设置记录异常'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AccessApplyJournal.corruptBackupKey), broken);
    expect(prefs.getString(AccessApplyJournal.prefsKey), isNull);
    expect(prefs.containsKey(AccessSetupController.prefsKey), isTrue);
  });

  test('A-11 a failed read reports unknown, never a stale off', () async {
    final driver = FlakyAccessDriver(offPhone)..failures = 1;
    final c = ProviderContainer(overrides: [accessDriverProvider.overrideWithValue(driver)]);
    addTearDown(c.dispose);
    final failed = await c.read(accessReadingsProvider.future);
    expect(failed.storage, isNull);
    expect(failed.mic, isNull);
    final recovered = await c.read(accessReadingsProvider.notifier).refresh();
    expect(recovered.storage, isFalse);
  });

  testWidgets('A-10 viewport change and return from settings keep UNKNOWN visible', (tester) async {
    SharedPreferences.setMockInitialValues({});
    usePhoneSurface(tester);
    tester.view.physicalSize = const Size(820, 1280);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      goldenApp(
        home: const SystemAccessPage(),
        brightness: Brightness.light,
        overrides: [
          accessReadingsProvider.overrideWith(_UnknownReadings.new),
          operatingSystemProvider.overrideWithValue('android'),
        ],
      ),
    );
    await _frames(tester);
    expect(find.text('暂无法确认'), findsOneWidget);
    tester.view.physicalSize = const Size(1280, 820);
    await tester.pump();
    await awayAndBack(tester);
    expect(find.text('暂无法确认'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
