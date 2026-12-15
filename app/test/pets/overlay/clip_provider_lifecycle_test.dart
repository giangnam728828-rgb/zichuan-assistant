// Provider ownership, initialization order and lifecycle (Rev.4.2 §7.17,
// T43/T44/T45/T54). These tests use real ProviderContainer/ProviderScope and
// the production PetOverlayBridge.

import 'dart:async';

import 'package:dsh_app/pets/clip_protocol.dart';
import 'package:dsh_app/pets/overlay_channel.dart';
import 'package:dsh_app/pets/overlay_clip_binding.dart';
import 'package:dsh_app/pets/overlay_clip_runtime.dart';
import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_overlay_bridge.dart';
import 'package:dsh_app/pets/pet_pack.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/pets/run_generation.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_overlay_native.dart';

class _StateController extends Notifier<PetState> {
  @override
  PetState build() => const PetState();

  void put(PetState next) => state = next;
}

class _SignalsController extends Notifier<PetSignals> {
  @override
  PetSignals build() => PetSignals(lastInteraction: DateTime.fromMillisecondsSinceEpoch(0));

  void put(PetSignals next) => state = next;
}

class _PackController extends Notifier<PetPack?> {
  @override
  PetPack? build() => null;

  void put(PetPack? next) => state = next;
}

final _testState = NotifierProvider<_StateController, PetState>(_StateController.new);
final _testSignals = NotifierProvider<_SignalsController, PetSignals>(_SignalsController.new);
final _testPack = NotifierProvider<_PackController, PetPack?>(_PackController.new);

class _CountingAuthority extends RunGenerationAuthority {
  int observeCalls = 0;

  @override
  void observe(PetTarget? target, List<PetRun> runs) {
    observeCalls++;
    super.observe(target, runs);
  }
}

PetPack _pack({String id = 'p', int durationMs = 2000}) {
  PetAnimation anim(String name) => PetAnimation(
    name: name,
    sheet: 'sheet.png',
    frameWidth: 64,
    frameHeight: 64,
    cols: 1,
    box: const Rect.fromLTWH(0, 0, 64, 64),
    frames: [PetFrame(0, durationMs)],
  );
  return PetPack(
    id: id,
    name: id,
    canvas: const Size(64, 64),
    anchorX: 32,
    baseline: 60,
    contentBox: const Rect.fromLTWH(16, 16, 32, 32),
    animations: {'react-left': anim('react-left'), 'react-right': anim('react-right')},
    states: const {
      'idle': ['react-left'],
    },
    reactions: const {
      'tapLeft': ['react-left'],
      'tapRight': ['react-right'],
    },
  );
}

Map<String, Object?> _statusMap({
  int statusVersion = 0,
  int windowEpoch = 0,
  String? activeClipToken,
  bool clipClockRunning = false,
  bool companionRendering = false,
  bool windowAttached = true,
}) => {
  'platform': 'android',
  'enabled': true,
  'permission': 'granted',
  'showing': false,
  'statusVersion': statusVersion,
  'windowEpoch': windowEpoch,
  'activeClipToken': activeClipToken,
  'clipClockRunning': clipClockRunning,
  'companionRendering': companionRendering,
  'windowAttached': windowAttached,
};

const _target = PetTarget(HostRef.local, 's1');
final _run = PetRun(HostRef.local, 's1', since: DateTime.fromMillisecondsSinceEpoch(1000));

class _ProviderHarness {
  _ProviderHarness({FakeOverlayNative? native, PetState? state, PetSignals? signals, PetPack? pack})
    : native = native ?? FakeOverlayNative(windowAttached: true) {
    this.native.install();
    channel = PetOverlayChannel();
    authority = _CountingAuthority();
    container = ProviderContainer(
      overrides: [
        petOverlayChannelProvider.overrideWithValue(channel),
        runGenerationAuthorityProvider.overrideWithValue(authority),
        petStateProvider.overrideWith((ref) => ref.watch(_testState)),
        petSignalsProvider.overrideWith((ref) => ref.watch(_testSignals)),
        currentPetPackProvider.overrideWith((ref) => ref.watch(_testPack)),
      ],
    );
    if (state != null) container.read(_testState.notifier).put(state);
    if (signals != null) container.read(_testSignals.notifier).put(signals);
    if (pack != null) container.read(_testPack.notifier).put(pack);
  }

  late final FakeOverlayNative native;
  late final PetOverlayChannel channel;
  late final _CountingAuthority authority;
  late final ProviderContainer container;

  void dispose() => container.dispose();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('T54 Provider ownership and initialization', () {
    test('runtime and authority identities stay stable across business updates', () async {
      final h = _ProviderHarness(
        state: const PetState(target: _target),
        signals: PetSignals(lastInteraction: DateTime.fromMillisecondsSinceEpoch(0), runs: [_run]),
        pack: _pack(),
      );
      addTearDown(h.dispose);
      final runtime = h.container.read(overlayClipRuntimeProvider);
      final authority = h.authority;
      h.container.read(overlayClipBindingProvider);
      await runtime.initialStatusQuery;

      expect(identical(h.container.read(overlayClipRuntimeProvider), runtime), isTrue);
      expect(identical(h.container.read(runGenerationAuthorityProvider), authority), isTrue);
      expect(authority.observeCalls, 1, reason: 'initial synchronous observe exactly once');
      expect(authority.current, 2);

      h.container.read(_testState.notifier).put(const PetState(target: PetTarget(HostRef.local, 's2')));
      h.container
          .read(_testSignals.notifier)
          .put(
            PetSignals(
              lastInteraction: DateTime.fromMillisecondsSinceEpoch(0),
              runs: [PetRun(HostRef.local, 's2', since: DateTime.fromMillisecondsSinceEpoch(2000))],
            ),
          );
      await pumpEventQueue();
      expect(identical(h.container.read(overlayClipRuntimeProvider), runtime), isTrue);
      expect(identical(h.container.read(runGenerationAuthorityProvider), authority), isTrue);
      expect(authority.current, 3);
      expect(runtime.isDisposed, isFalse);
    });

    test('initial pack is only a baseline; a real pack change notifies once', () async {
      final first = _pack(id: 'a');
      final h = _ProviderHarness(
        state: const PetState(target: _target),
        pack: first,
      );
      addTearDown(h.dispose);
      final runtime = h.container.read(overlayClipRuntimeProvider);
      await runtime.initialStatusQuery;
      h.container.read(overlayClipBindingProvider);
      expect(runtime.packGeneration, 0, reason: 'initial pack baseline must not call onPackChanged');

      final second = _pack(id: 'b');
      h.container.read(_testPack.notifier).put(second);
      await pumpEventQueue();
      expect(runtime.packGeneration, 1, reason: 'pack change must notify exactly once');

      h.container.read(_testState.notifier).put(const PetState(state: PetStateName.working));
      await pumpEventQueue();
      expect(runtime.packGeneration, 1);
    });

    test('late initial status query does not override an already applied event', () async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final gate = Completer<void>();
      final staleStatus = _statusMap(statusVersion: 0);
      messenger.setMockMethodCallHandler(FakeOverlayNative.channel, (call) async {
        if (call.method == 'status') {
          await gate.future;
          return staleStatus;
        }
        throw MissingPluginException(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(FakeOverlayNative.channel, null));

      final channel = PetOverlayChannel();
      final container = ProviderContainer(
        overrides: [
          petOverlayChannelProvider.overrideWithValue(channel),
          petStateProvider.overrideWith((ref) => const PetState()),
          petSignalsProvider.overrideWith((ref) => PetSignals(lastInteraction: DateTime.fromMillisecondsSinceEpoch(0))),
          currentPetPackProvider.overrideWithValue(null),
        ],
      );
      addTearDown(container.dispose);
      final runtime = container.read(overlayClipRuntimeProvider);

      // A newer event (version 2) arrives while the initial query is pending.
      await messenger.handlePlatformMessage(
        FakeOverlayNative.channel.name,
        FakeOverlayNative.channel.codec.encodeMethodCall(MethodCall('status', _statusMap(statusVersion: 2))),
        (_) {},
      );
      await pumpEventQueue();
      expect(runtime.lastAppliedVersion, 2);

      gate.complete();
      await runtime.initialStatusQuery;
      expect(runtime.lastAppliedVersion, 2);
      expect(runtime.latestStatus!.statusVersion, 2);
    });

    test('requestClip handler is installed synchronously when the runtime provider is created', () async {
      final h = _ProviderHarness(
        state: const PetState(target: _target),
        signals: PetSignals(lastInteraction: DateTime.fromMillisecondsSinceEpoch(0), runs: [_run]),
        pack: _pack(),
      );
      addTearDown(h.dispose);
      final runtime = h.container.read(overlayClipRuntimeProvider);
      expect(runtime.isDisposed, isFalse);
      // Do not read the binding yet: the runtime's own handler must already work.
      final reply = await h.native.emitRequestClip(const {
        'requestId': 1,
        'kind': 'tapLeft',
        'animation': 'react-left',
        'durationMs': 2000,
      });
      expect(reply, isA<Map>());
      expect((reply as Map)['accept'], isTrue);
      expect(runtime.state, isA<ProvisionalState>());
    });

    test('dispose clears runtime state, unregisters handlers and ignores late callbacks', () async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final gate = Completer<void>();
      messenger.setMockMethodCallHandler(FakeOverlayNative.channel, (call) async {
        if (call.method == 'status') {
          await gate.future;
          return _statusMap(statusVersion: 1);
        }
        throw MissingPluginException(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(FakeOverlayNative.channel, null));

      final channel = PetOverlayChannel();
      final container = ProviderContainer(
        overrides: [
          petOverlayChannelProvider.overrideWithValue(channel),
          petStateProvider.overrideWith((ref) => const PetState()),
          petSignalsProvider.overrideWith((ref) => PetSignals(lastInteraction: DateTime.fromMillisecondsSinceEpoch(0))),
          currentPetPackProvider.overrideWithValue(null),
        ],
      );
      final runtime = container.read(overlayClipRuntimeProvider);
      container.read(overlayClipBindingProvider);
      container.dispose();
      expect(runtime.isDisposed, isTrue);
      expect(runtime.state, isA<DisposedState>());

      gate.complete();
      await pumpEventQueue();
      expect(runtime.state, isA<DisposedState>());
      expect(runtime.latestStatus, isNull);
      await runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      expect(runtime.state, isA<DisposedState>());
    });
  });

  group('T43 Bridge mount/unmount keeps runtime alive', () {
    testWidgets('unmounted bridge never authorizes from a stale binding snapshot; remount keeps identity', (
      tester,
    ) async {
      final native = FakeOverlayNative(windowAttached: true)..install();
      final channel = PetOverlayChannel();
      final authority = _CountingAuthority();
      final pack = _pack();
      final show = ValueNotifier<bool>(true);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            petOverlayChannelProvider.overrideWithValue(channel),
            runGenerationAuthorityProvider.overrideWithValue(authority),
            petStateProvider.overrideWith((ref) => ref.watch(_testState)),
            petSignalsProvider.overrideWith((ref) => ref.watch(_testSignals)),
            currentPetPackProvider.overrideWith((ref) => ref.watch(_testPack)),
            petOverlayBridgeProvider.overrideWith((ref) {}),
          ],
          child: ValueListenableBuilder<bool>(
            valueListenable: show,
            builder: (_, visible, _) => visible ? const PetOverlayBridge() : const SizedBox.shrink(),
          ),
        ),
      );
      final container = ProviderScope.containerOf(tester.element(find.byType(PetOverlayBridge)));
      container.read(_testState.notifier).put(const PetState(target: PetTarget(HostRef.local, 's1')));
      container
          .read(_testSignals.notifier)
          .put(
            PetSignals(
              lastInteraction: DateTime.fromMillisecondsSinceEpoch(0),
              runs: [PetRun(HostRef.local, 's1', since: DateTime.fromMillisecondsSinceEpoch(1000))],
            ),
          );
      container.read(_testPack.notifier).put(pack);
      await tester.pump();
      final runtime = container.read(overlayClipRuntimeProvider);
      await runtime.initialStatusQuery;
      expect(authority.current, 2);

      final firstReply = await native.emitRequestClip(const {
        'requestId': 1,
        'kind': 'tapLeft',
        'animation': 'react-left',
        'durationMs': 2000,
      });
      final firstGrant = firstReply as Map;
      expect(firstGrant['accept'], isTrue);
      expect(firstGrant['runGeneration'], 2);
      final firstToken = firstGrant['clipToken'] as String;

      show.value = false;
      await tester.pump();
      expect(runtime.isDisposed, isFalse);
      expect(container.read(overlayClipRuntimeProvider), same(runtime));

      // A new run/target arrives while the bridge is unmounted.
      container.read(_testState.notifier).put(const PetState(target: PetTarget(HostRef.local, 's2')));
      container
          .read(_testSignals.notifier)
          .put(
            PetSignals(
              lastInteraction: DateTime.fromMillisecondsSinceEpoch(0),
              runs: [PetRun(HostRef.local, 's2', since: DateTime.fromMillisecondsSinceEpoch(2000))],
            ),
          );
      await tester.pump();
      expect(authority.current, 3);
      expect(authority.saturated, isFalse);

      // A request arriving while unmounted must use the fresh generation, not a stale snapshot.
      final unmountedReply = await native.emitRequestClip(const {
        'requestId': 2,
        'kind': 'tapLeft',
        'animation': 'react-left',
        'durationMs': 2000,
      });
      final unmountedGrant = unmountedReply as Map;
      expect(unmountedGrant['accept'], isTrue);
      expect(unmountedGrant['runGeneration'], 3);
      final unmountedToken = unmountedGrant['clipToken'] as String;
      expect(unmountedToken, isNot(firstToken));
      expect(runtime.isDisposed, isFalse);
      expect(container.read(overlayClipRuntimeProvider), same(runtime));

      show.value = true;
      await tester.pump();
      expect(container.read(overlayClipRuntimeProvider), same(runtime));
      expect(authority.current, 3);
      final remountedReply = await native.emitRequestClip(const {
        'requestId': 3,
        'kind': 'tapRight',
        'animation': 'react-right',
        'durationMs': 2000,
      });
      final remountedGrant = remountedReply as Map;
      expect(remountedGrant['accept'], isTrue);
      expect(remountedGrant['runGeneration'], 3);
      expect(remountedGrant['clipToken'], isNot(unmountedToken));
      expect(runtime.isDisposed, isFalse);
      show.dispose();
    });

    testWidgets('unmounting and remounting PetOverlayBridge does not recreate or dispose runtime', (tester) async {
      final native = FakeOverlayNative(windowAttached: true)..install();
      final channel = PetOverlayChannel();
      final authority = _CountingAuthority();
      final pack = _pack();
      final show = ValueNotifier<bool>(true);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            petOverlayChannelProvider.overrideWithValue(channel),
            runGenerationAuthorityProvider.overrideWithValue(authority),
            petStateProvider.overrideWith((ref) => ref.watch(_testState)),
            petSignalsProvider.overrideWith((ref) => ref.watch(_testSignals)),
            currentPetPackProvider.overrideWith((ref) => ref.watch(_testPack)),
            petOverlayBridgeProvider.overrideWith((ref) {}),
          ],
          child: ValueListenableBuilder<bool>(
            valueListenable: show,
            builder: (_, visible, _) => visible ? const PetOverlayBridge() : const SizedBox.shrink(),
          ),
        ),
      );
      final container = ProviderScope.containerOf(tester.element(find.byType(PetOverlayBridge)));
      container.read(_testState.notifier).put(const PetState(target: _target));
      container
          .read(_testSignals.notifier)
          .put(PetSignals(lastInteraction: DateTime.fromMillisecondsSinceEpoch(0), runs: [_run]));
      container.read(_testPack.notifier).put(pack);
      await tester.pump();
      final runtime = container.read(overlayClipRuntimeProvider);
      await runtime.initialStatusQuery;
      expect(runtime.isDisposed, isFalse);

      show.value = false;
      await tester.pump();
      expect(runtime.isDisposed, isFalse);
      expect(identical(container.read(overlayClipRuntimeProvider), runtime), isTrue);

      // Business changes while the bridge widget is unmounted still reach the binding.
      final before = authority.observeCalls;
      container.read(_testState.notifier).put(const PetState(target: PetTarget(HostRef.local, 's2')));
      container
          .read(_testSignals.notifier)
          .put(
            PetSignals(
              lastInteraction: DateTime.fromMillisecondsSinceEpoch(0),
              runs: [PetRun(HostRef.local, 's2', since: DateTime.fromMillisecondsSinceEpoch(3000))],
            ),
          );
      await tester.pump();
      expect(authority.observeCalls, greaterThan(before));
      expect(runtime.isDisposed, isFalse);

      show.value = true;
      await tester.pump();
      expect(identical(container.read(overlayClipRuntimeProvider), runtime), isTrue);
      expect(runtime.isDisposed, isFalse);

      // Handler is still attached after remount.
      final reply = await native.emitRequestClip(const {
        'requestId': 1,
        'kind': 'tapLeft',
        'animation': 'react-left',
        'durationMs': 2000,
      });
      expect((reply as Map)['accept'], isTrue);
      show.dispose();
    });
  });
}
