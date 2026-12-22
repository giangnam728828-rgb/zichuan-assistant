// 继续 on the first-run summary never waits for the phone: a failed or silent
// permission read still leaves the page at once, and a broken navigation
// callback says so with 重试 instead of locking the button.

import 'package:dsh_app/state/access_apply_journal.dart';
import 'package:dsh_app/state/access_apply_state.dart';
import 'package:dsh_app/state/access_state.dart';
import 'package:dsh_app/ui/onboarding/access_step.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import '../support/english_preview.dart';
import 'support.dart';

Future<void> _frames(WidgetTester tester, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

const _done = ValueKey('access-summary-done');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a failed permission read still leaves at once and finishes in the background', (tester) async {
    final driver = FlakyAccessDriver(
      offPhone,
      answer: (item, r) => item == AccessItem.mic ? readingsWith(r, mic: true) : r,
    );
    var done = 0;
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: AccessStepPage(onDone: () => done++),
        brightness: Brightness.light,
        overrides: accessOverrides(driver),
      ),
    );
    await _frames(tester);
    final c = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    await c.read(accessSetupProvider.notifier).choose({AccessFeature.voice});
    await _frames(tester);
    await tester.tap(find.byKey(const ValueKey('access-primary')));
    await _frames(tester, 20);
    expect(find.byKey(_done), findsOneWidget, reason: 'the walk is over: the summary');

    driver.failures = 1;
    await tester.ensureVisible(find.byKey(_done));
    await tester.tap(find.byKey(_done));
    expect(done, 1, reason: 'navigation does not wait for a reading');
    await _frames(tester);
    expect(find.text('没能完成设置'), findsNothing);
    expect(tester.takeException(), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(AccessSetupController.prefsKey), isFalse);
    expect(prefs.containsKey(AccessApplyJournal.prefsKey), isFalse);
    // Voice has no setting operation; nothing stays pending.
    expect(c.read(accessApplyProvider).hasPending, isFalse);
  });

  testWidgets('a broken navigation callback offers 重试 and never locks 继续', (tester) async {
    var fail = true;
    var done = 0;
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: AccessStepPage(
          onDone: () {
            if (fail) throw StateError('navigation failed');
            done++;
          },
        ),
        brightness: Brightness.light,
        overrides: accessOverrides(FakeAccessDriver(readingsWith(offPhone, mic: true))),
      ),
    );
    await _frames(tester);
    final c = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    await c.read(accessSetupProvider.notifier).choose({AccessFeature.voice});
    await _frames(tester, 20);
    if (find.byKey(_done).evaluate().isEmpty) {
      await tester.tap(find.byKey(const ValueKey('access-primary')));
      await _frames(tester, 20);
    }
    expect(find.byKey(_done), findsOneWidget);

    await tester.ensureVisible(find.byKey(_done));
    await tester.tap(find.byKey(_done));
    await _frames(tester);
    expect(done, 0);
    expect(find.text('没能完成设置'), findsOneWidget);
    expect(tester.takeException(), isNull);

    fail = false;
    await tester.tap(find.widgetWithText(SnackBarAction, '重试'));
    await _frames(tester);
    expect(done, 1, reason: '重试 runs navigation again');
    expect(c.read(accessSetupProvider).features, {AccessFeature.voice});
  });

  testWidgets('…in English too', (tester) async {
    useEnglish();
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: inEnglish(AccessStepPage(onDone: () => throw StateError('navigation failed'))),
        brightness: Brightness.light,
        overrides: accessOverrides(FakeAccessDriver(readingsWith(offPhone, mic: true))),
      ),
    );
    await _frames(tester);
    final c = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    await c.read(accessSetupProvider.notifier).choose({AccessFeature.voice});
    await _frames(tester, 20);
    if (find.byKey(_done).evaluate().isEmpty) {
      await tester.tap(find.byKey(const ValueKey('access-primary')));
      await _frames(tester, 20);
    }
    await tester.ensureVisible(find.byKey(_done));
    await tester.tap(find.byKey(_done));
    await _frames(tester);
    expect(find.text('Couldn’t finish setup'), findsOneWidget);
    expect(find.widgetWithText(SnackBarAction, 'Retry'), findsOneWidget);
    // The notice goes by itself; the button works again.
    await _frames(tester, 60);
    expect(find.text('Couldn’t finish setup'), findsNothing);
    await tester.tap(find.byKey(_done));
    await _frames(tester);
    expect(tester.takeException(), isNull);
  });
}
