// OverlayClipRuntime S5 behavior: request serial / malformed classification,
// provisional -> active/reconciliation transitions, status gating, terminal
// sentinel and teardown (Rev.4.2 §7.12, §7.17, T33–T36/T38/T39/T41/T43–T47/
// T49/T53/T55).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/pets/clip_done.dart';
import 'package:dsh_app/pets/clip_identity.dart';
import 'package:dsh_app/pets/clip_protocol.dart';
import 'package:dsh_app/pets/overlay_channel.dart';
import 'package:dsh_app/pets/overlay_clip_runtime.dart';
import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_pack.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/pets/run_generation.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_overlay_native.dart';

class _FakeClock implements ClipClock {
  Duration value = Duration.zero;
  int calls = 0;
  final Set<int> throwOnCalls = <int>{};

  @override
  Duration now() {
    calls++;
    if (throwOnCalls.remove(calls)) throw StateError('injected clock failure #$calls');
    return value;
  }
}

class _FakeTimerHandle implements ClipTimerHandle {
  _FakeTimerHandle(this.delay, this.callback, this._scheduler);

  final Duration delay;
  final void Function() callback;
  final _FakeTimerScheduler _scheduler;
  bool cancelled = false;
  bool fired = false;

  @override
  void cancel() {
    _scheduler._cancelAttempt(this);
  }

  void fire() {
    if (cancelled || fired) return;
    fired = true;
    callback();
  }

  /// Deliberately invokes a stale/cancelled callback to prove serial guards.
  void forceFire() {
    fired = true;
    callback();
  }
}

class _FakeTimerScheduler implements ClipTimerScheduler {
  final timers = <_FakeTimerHandle>[];
  int scheduleCalls = 0;
  int cancelCalls = 0;
  final Set<int> failScheduleCalls = <int>{};
  final Set<int> failCancelCalls = <int>{};

  @override
  ClipTimerHandle schedule(Duration delay, void Function() callback) {
    scheduleCalls++;
    if (failScheduleCalls.contains(scheduleCalls)) {
      throw StateError('injected schedule failure #$scheduleCalls');
    }
    final handle = _FakeTimerHandle(delay, callback, this);
    timers.add(handle);
    return handle;
  }

  void _cancelAttempt(_FakeTimerHandle handle) {
    cancelCalls++;
    if (failCancelCalls.contains(cancelCalls)) {
      throw StateError('injected cancel failure #$cancelCalls');
    }
    handle.cancelled = true;
  }

  Iterable<_FakeTimerHandle> get pending => timers.where((t) => !t.cancelled && !t.fired);

  int get pendingCount => pending.length;

  void fireNext() {
    final handle = pending.first;
    handle.fire();
  }

  _FakeTimerHandle? pendingWithDelay(Duration delay) {
    for (final handle in pending) {
      if (handle.delay == delay) return handle;
    }
    return null;
  }

  bool fireDelay(Duration delay) {
    final handle = pendingWithDelay(delay);
    if (handle == null) return false;
    handle.fire();
    return true;
  }
}

PetPack _pack({int durationMs = 2000}) {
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
    id: 'p',
    name: 'p',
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

const _target = PetTarget(HostRef.local, 's1');
final _run = PetRun(HostRef.local, 's1', since: DateTime.fromMillisecondsSinceEpoch(1000));

class _Harness {
  _Harness({
    FakeOverlayNative? native,
    PetPack? pack,
    RunGenerationAuthority? authority,
    ClipTokenSequence? tokenSequence,
    PetOverlayChannel? channel,
    PetOverlayTimeoutRunner? timeoutRunner,
  }) {
    this.native = native ?? FakeOverlayNative(windowAttached: true);
    this.native.install();
    this.pack = pack ?? _pack();
    this.authority = authority ?? RunGenerationAuthority();
    scheduler = _FakeTimerScheduler();
    clock = _FakeClock();
    this.channel = channel ?? PetOverlayChannel();
    this.timeoutRunner = timeoutRunner;
    runtime = OverlayClipRuntime(
      this.channel,
      this.authority,
      packReader: () => this.pack,
      tokenSequence: tokenSequence,
      clock: clock,
      timerScheduler: scheduler,
      timeoutRunner: timeoutRunner,
    );
    addTearDown(runtime.dispose);
  }

  late final FakeOverlayNative native;
  PetOverlayTimeoutRunner? timeoutRunner;
  PetPack? pack;
  late final RunGenerationAuthority authority;
  late final _FakeTimerScheduler scheduler;
  late final _FakeClock clock;
  late final PetOverlayChannel channel;
  late final OverlayClipRuntime runtime;

  Future<void> start({bool awaitInitial = true}) async {
    runtime.start();
    if (awaitInitial) await runtime.initialStatusQuery;
  }

  ClipRequestValid req(int id, {String kind = 'tapLeft', String animation = 'react-left', int durationMs = 2000}) {
    final message = parseClipRequest({'requestId': id, 'kind': kind, 'animation': animation, 'durationMs': durationMs});
    expect(message, isA<ClipRequestValid>());
    return message as ClipRequestValid;
  }

  Future<ClipIdentity> grant(int id) async {
    final reply = await runtime.handleRequest(req(id));
    expect(reply, isA<ClipGrant>());
    return (reply as ClipGrant).identity;
  }

  Future<void> emitStatus({int? version, int? epoch, String? token, bool? attached, bool? companion}) async {
    if (version != null) native.statusVersion = version;
    if (epoch != null) native.windowEpoch = epoch;
    if (token != null) native.activeClipToken = token;
    if (attached != null) native.windowAttached = attached;
    if (companion != null) native.companionRendering = companion;
    await native.emitStatus();
    await pumpEventQueue();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OverlayClipRuntime request handling', () {
    test('valid request grants a provisional identity and arms the 600ms TTL', () async {
      final h = _Harness();
      h.authority.observe(_target, [_run]);
      await h.start();

      final reply = await h.runtime.handleRequest(h.req(1));
      expect(reply, isA<ClipGrant>());
      final grant = reply as ClipGrant;
      expect(grant.runGeneration, 2);
      expect(grant.clipToken, startsWith('ov-'));
      expect(ClipIdentity.tryCreate(grant.clipToken, grant.runGeneration), isNotNull);
      final state = h.runtime.state;
      expect(state, isA<ProvisionalState>());
      final provisional = state as ProvisionalState;
      expect(provisional.requestId, 1);
      expect(provisional.identity, grant.identity);
      expect(provisional.durationMs, 2000);
      expect(provisional.budgetMs, 4500);
      expect(provisional.baselineVersion, 0);
      expect(h.scheduler.pendingCount, 1);
      expect(h.scheduler.pending.single.delay, const Duration(milliseconds: 600));
      expect(h.runtime.lastSeenRequestId, 1);
    });

    test('settle started promotes to active unconfirmed and a newer matching status confirms it', () async {
      final h = _Harness();
      h.authority.observe(_target, [_run]);
      await h.start();
      final identity = await h.grant(1);

      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      final active = h.runtime.state as ActiveState;
      expect(active.startConfirmed, isFalse);
      expect(active.startBaselineVersion, 0);
      // TTL is cancelled and S9 startup confirmation arms cadence (+1000ms) + hard deadline (+3000ms).
      expect(h.scheduler.pendingCount, 2, reason: 'TTL timer must be replaced by startup timers');
      expect(
        h.scheduler.pending.map((t) => t.delay),
        containsAll([const Duration(milliseconds: 1000), const Duration(milliseconds: 3000)]),
      );

      await h.emitStatus(version: 1, token: identity.clipToken);
      final confirmed = h.runtime.state as ActiveState;
      expect(confirmed.startConfirmed, isTrue);
      expect(confirmed.identity, identity);
    });

    test('provisional matching status confirms without a settle started', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.emitStatus(version: 1, token: identity.clipToken, attached: true);
      final active = h.runtime.state as ActiveState;
      expect(active.startConfirmed, isTrue);
      expect(active.identity, identity);
      expect(h.scheduler.pendingCount, 0);
    });

    test('active does not consume status clock/budget state in S5 (no timers)', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.emitStatus(version: 1, token: identity.clipToken);
      expect(h.runtime.state, isA<ActiveState>());
      expect(h.scheduler.pendingCount, 0);
      // Status silence does not clear an active clip (T41 base).
      await pumpEventQueue();
      expect(h.runtime.state, isA<ActiveState>());
    });

    test('settle fallback clears the provisional and cancels its TTL', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.fallback));
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.scheduler.pendingCount, 0);
    });

    test('early settle fallback is recorded and prevents provisional creation (T33)', () async {
      final h = _Harness(native: FakeOverlayNative(windowAttached: true));
      final gate = Completer<void>();
      h.native.statusCompleter = gate;
      h.runtime.start();

      final pending = h.runtime.handleRequest(h.req(1));
      await pumpEventQueue();
      expect(h.runtime.requestSerial, 1);
      expect(h.runtime.state, isA<NoGrantState>());
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.fallback));
      gate.complete();

      final reply = await pending;
      expect(reply, isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.scheduler.pendingCount, 0);
    });

    test('an impossible early started is ignored and the request still grants', () async {
      final h = _Harness();
      final gate = Completer<void>();
      h.native.statusCompleter = gate;
      h.runtime.start();

      final pending = h.runtime.handleRequest(h.req(1));
      await pumpEventQueue();
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      gate.complete();

      final reply = await pending;
      expect(reply, isA<ClipGrant>());
      expect(h.runtime.state, isA<ProvisionalState>());
    });

    test('new valid request supersedes the old provisional and its timer', () async {
      final h = _Harness();
      await h.start();
      final first = await h.grant(1);
      final oldTimer = h.scheduler.timers.single;
      final second = await h.grant(2);
      expect(second, isNot(first));
      final provisional = h.runtime.state as ProvisionalState;
      expect(provisional.requestId, 2);
      expect(provisional.identity, second);
      expect(oldTimer.cancelled, isTrue);
      expect(h.scheduler.pendingCount, 1);
      expect(h.runtime.lastSeenRequestId, 2);
    });

    test('T49: concurrent requests resolve in reverse order and the stale op writes nothing', () async {
      final h = _Harness();
      final gate = Completer<void>();
      h.native.statusCompleter = gate;
      h.runtime.start();

      final first = h.runtime.handleRequest(h.req(1));
      final second = h.runtime.handleRequest(h.req(2));
      await pumpEventQueue();
      gate.complete();
      final replies = await Future.wait([first, second]);
      expect(replies[0], isA<ClipReject>());
      expect(replies[1], isA<ClipGrant>());
      final provisional = h.runtime.state as ProvisionalState;
      expect(provisional.requestId, 2);
      expect(provisional.identity, (replies[1] as ClipGrant).identity);
      expect(h.runtime.lastSeenRequestId, 2);
      expect(h.scheduler.pendingCount, 1);
    });

    test('requestId Long.MAX is accepted once and later ids are stale', () async {
      final h = _Harness();
      await h.start();
      final reply = await h.runtime.handleRequest(h.req(clipCounterMax));
      expect(reply, isA<ClipGrant>());
      final stateBefore = h.runtime.state;
      final serialBefore = h.runtime.requestSerial;
      expect(await h.runtime.handleRequest(h.req(clipCounterMax - 1)), isA<ClipReject>());
      expect(identical(h.runtime.state, stateBefore), isTrue);
      expect(h.runtime.requestSerial, serialBefore);
      expect(h.runtime.lastSeenRequestId, clipCounterMax);
    });

    test('T39: no status available -> ensureStatus timeout rejects without ghosts', () async {
      final h = _Harness();
      final gate = Completer<void>();
      h.native.statusCompleter = gate;
      h.runtime.start();

      final watch = Stopwatch()..start();
      final reply = await h.runtime.handleRequest(h.req(1));
      watch.stop();
      expect(reply, isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.scheduler.pendingCount, 0);
      expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(60));
      gate.complete();
      await pumpEventQueue();
    });

    test('policy rejects unknown animation, duration mismatch and missing pack', () async {
      final h = _Harness();
      await h.start();
      expect(await h.runtime.handleRequest(h.req(1, animation: 'unknown-anim')), isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());

      expect(await h.runtime.handleRequest(h.req(2, durationMs: 1999)), isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());

      h.pack = null;
      expect(await h.runtime.handleRequest(h.req(3)), isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());
    });

    test('pack change clears state and increments packGeneration', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      h.runtime.onPackChanged(_pack());
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.packGeneration, 1);
      expect(h.scheduler.pendingCount, 0);
    });
  });

  group('OverlayClipRuntime malformed classification (T53)', () {
    test('stale malformed id <= lastSeen is a zero-write reject', () async {
      final h = _Harness();
      await h.start();
      await h.grant(3);
      final stateBefore = h.runtime.state;
      final serialBefore = h.runtime.requestSerial;
      final timer = h.scheduler.timers.single;

      final stale = parseClipRequest({'requestId': 1, 'kind': 'bad'});
      expect(stale, isA<ClipRequestMalformed>());
      final reply = await h.runtime.handleRequest(stale);
      expect(reply, isA<ClipReject>());
      expect(identical(h.runtime.state, stateBefore), isTrue);
      expect(h.runtime.requestSerial, serialBefore);
      expect(h.runtime.lastSeenRequestId, 3);
      expect(timer.cancelled, isFalse);
      expect(h.scheduler.pendingCount, 1);
    });

    test('new candidate malformed clears old state, updates lastSeen and throws', () async {
      final h = _Harness();
      await h.start();
      await h.grant(2);
      final serialBefore = h.runtime.requestSerial;
      final malformed = parseClipRequest({
        'requestId': 3,
        'kind': 'tickle',
        'animation': 'react-left',
        'durationMs': 2000,
      });
      expect(malformed, isA<ClipRequestMalformed>());

      await expectLater(
        h.runtime.handleRequest(malformed),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'invalid_clip_request')),
      );
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.lastSeenRequestId, 3);
      expect(h.runtime.requestSerial, serialBefore + 1);
      expect(h.scheduler.pendingCount, 0);
    });

    test('unproven malformed changes neither serial, lastSeen nor timers', () async {
      final h = _Harness();
      await h.start();
      await h.grant(2);
      final stateBefore = h.runtime.state;
      final serialBefore = h.runtime.requestSerial;
      final timer = h.scheduler.timers.single;

      for (final payload in <Object?>[
        {'requestId': '1', 'kind': 'tapLeft', 'animation': 'react-left', 'durationMs': 2000},
        'not a map',
      ]) {
        final message = parseClipRequest(payload);
        expect(message, isA<ClipRequestMalformed>());
        expect(message.requestId, isNull);
        await expectLater(
          h.runtime.handleRequest(message),
          throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'invalid_clip_request')),
        );
      }
      expect(identical(h.runtime.state, stateBefore), isTrue);
      expect(h.runtime.requestSerial, serialBefore);
      expect(h.runtime.lastSeenRequestId, 2);
      expect(timer.cancelled, isFalse);
      expect(h.scheduler.pendingCount, 1);
    });
  });

  group('OverlayClipRuntime status gating', () {
    test('low version is ignored and same version different content is rejected', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.emitStatus(version: 2, token: identity.clipToken, attached: true);
      final applied = h.runtime.latestStatus!;
      expect(applied.statusVersion, 2);
      expect(h.runtime.state, isA<ActiveState>());

      // Lower version with windowAttached=false / companion=true must not take effect.
      await h.emitStatus(version: 1, attached: false, companion: true);
      expect(h.runtime.latestStatus!.statusVersion, 2);
      expect(h.runtime.state, isA<ActiveState>());

      // Same version with different content is a protocol violation.
      h.native.statusVersion = 2;
      h.native.windowAttached = false;
      h.native.statusPatch['showing'] = true;
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.latestStatus!.windowAttached, isTrue);
      expect(h.runtime.state, isA<ActiveState>());
    });

    test('windowEpoch change, windowAttached=false and companionRendering clear state', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.emitStatus(version: 1, token: identity.clipToken);
      expect(h.runtime.state, isA<ActiveState>());

      await h.emitStatus(version: 2, epoch: 1, token: identity.clipToken);
      expect(h.runtime.state, isA<NoGrantState>());

      final identity2 = await h.grant(2);
      await h.emitStatus(version: 3, token: identity2.clipToken);
      expect(h.runtime.state, isA<ActiveState>());
      await h.emitStatus(version: 4, attached: false);
      expect(h.runtime.state, isA<NoGrantState>());

      await h.emitStatus(version: 5, attached: true);
      final identity3 = await h.grant(3);
      await h.emitStatus(version: 6, token: identity3.clipToken, attached: true, companion: false);
      expect(h.runtime.state, isA<ActiveState>());
      await h.emitStatus(version: 7, companion: true);
      expect(h.runtime.state, isA<NoGrantState>());
    });

    test('active unconfirmed mismatch marks suspect and matching newer status confirms', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      expect((h.runtime.state as ActiveState).startConfirmed, isFalse);

      // Keep the immediate suspect query in flight while the newer matching event arrives.
      final suspectGate = Completer<void>();
      h.native.statusGateQueue.add(suspectGate);
      await h.emitStatus(version: 1, token: 'ov-other', attached: true);
      final suspect = h.runtime.state as ActiveState;
      expect(suspect.startConfirmed, isFalse);
      expect(suspect.startSuspect, isTrue);

      await h.emitStatus(version: 2, token: identity.clipToken, attached: true);
      final confirmed = h.runtime.state as ActiveState;
      expect(confirmed.startConfirmed, isTrue);
      expect(confirmed.startSuspect, isFalse);
      suspectGate.complete();
      await pumpEventQueue();
      expect(h.runtime.state, isA<ActiveState>());
    });

    test('windowEpoch regression rejects the whole snapshot', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.emitStatus(version: 1, epoch: 2, token: identity.clipToken);
      expect(h.runtime.latestStatus!.windowEpoch, 2);
      await h.emitStatus(version: 2, epoch: 1);
      expect(h.runtime.latestStatus!.windowEpoch, 2);
      expect(h.runtime.latestStatus!.statusVersion, 1);
    });

    test('missing six-key fields fail-closed clears an existing state', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      expect(h.runtime.state, isA<ProvisionalState>());
      h.native.omitStatusKeys.add('windowAttached');
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.scheduler.pendingCount, 0);
    });

    test('terminal MAX/MAX sentinel clears state, saturates and rejects later requests (T55)', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.emitStatus(version: 1, token: identity.clipToken);
      expect(h.runtime.state, isA<ActiveState>());

      await h.emitStatus(version: clipCounterMax, token: null);
      expect(h.runtime.saturated, isTrue);
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.lastAppliedVersion, clipCounterMax);
      expect(h.scheduler.pendingCount, 0);
      await expectLater(h.runtime.handleRequest(h.req(2)), completion(isA<ClipReject>()));
      expect(h.runtime.state, isA<NoGrantState>());
    });

    test('windowEpoch MAX also triggers the terminal sentinel', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      await h.emitStatus(version: 1, epoch: clipCounterMax);
      expect(h.runtime.saturated, isTrue);
      expect(h.runtime.state, isA<NoGrantState>());
    });
  });

  group('OverlayClipRuntime ttl/reconciliation and completion', () {
    test('provisional TTL moves to reconciliation skeleton without budget/ghost active', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      expect(h.runtime.state, isA<ProvisionalState>());
      h.scheduler.fireNext();
      final reconcile = h.runtime.state;
      expect(reconcile, isA<ReconciliationState>());
      final r = reconcile as ReconciliationState;
      expect(r.requestId, 1);
      expect(r.identity, identity);
      expect(r.durationMs, 2000);
      expect(r.budgetMs, 4500);
      // S9 reconciliation arms cadence at t=0 and the 2000ms hard deadline; no budget timer.
      expect(h.scheduler.pendingCount, 2);
      expect(h.scheduler.pending.map((t) => t.delay), containsAll([Duration.zero, const Duration(milliseconds: 2000)]));
    });

    test('reconciliation accepts matching settle started, status and done', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      h.scheduler.fireNext();
      expect(h.runtime.state, isA<ReconciliationState>());

      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      expect(h.runtime.state, isA<ActiveState>());
      expect((h.runtime.state as ActiveState).startConfirmed, isFalse);

      final h2 = _Harness();
      await h2.start();
      final token2 = await h2.grant(1);
      h2.scheduler.fireNext();
      await h2.emitStatus(version: 1, token: token2.clipToken, attached: true);
      final active = h2.runtime.state as ActiveState;
      expect(active.startConfirmed, isTrue);

      final h3 = _Harness();
      await h3.start();
      final token3 = await h3.grant(1);
      h3.scheduler.fireNext();
      expect(h3.runtime.state, isA<ReconciliationState>());
      h3.runtime.handleDone(ClipDone(identity: token3, reason: ClipDoneReason.natural));
      expect(h3.runtime.state, isA<NoGrantState>());
    });

    test('reconciliation leaves on fallback or absent token', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      h.scheduler.fireNext();
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.fallback));
      expect(h.runtime.state, isA<NoGrantState>());

      final h2 = _Harness();
      await h2.start();
      await h2.grant(1);
      h2.scheduler.fireNext();
      await h2.emitStatus(version: 1, token: null);
      expect(h2.runtime.state, isA<NoGrantState>());
    });

    test('matching onClipDone clears active; mismatched generation/token is a no-op', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      expect(h.runtime.state, isA<ActiveState>());

      h.runtime.handleDone(
        ClipDone(
          identity: ClipIdentity.tryCreate(identity.clipToken, identity.runGeneration + 1)!,
          reason: ClipDoneReason.natural,
        ),
      );
      expect(h.runtime.state, isA<ActiveState>());
      h.runtime.handleDone(ClipDone(identity: identity, reason: ClipDoneReason.natural));
      expect(h.runtime.state, isA<NoGrantState>());
    });
  });

  group('OverlayClipRuntime ownership and overflow', () {
    test('authority saturation rejects grant (T46)', () async {
      final h = _Harness(authority: RunGenerationAuthority.injected(saturated: true));
      await h.start();
      final reply = await h.runtime.handleRequest(h.req(1));
      expect(reply, isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());
    });

    test('token sequence saturation rejects grant (T47)', () async {
      final h = _Harness(tokenSequence: ClipTokenSequence.injected(runtimeInstance: 1, seq: clipCounterMax));
      await h.start();
      final reply = await h.runtime.handleRequest(h.req(1));
      expect(reply, isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.scheduler.pendingCount, 0);
    });

    test('dispose clears handlers/timers and late callbacks cannot write (T44)', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      final timer = h.scheduler.timers.single;
      h.runtime.dispose();
      expect(h.runtime.isDisposed, isTrue);
      expect(h.runtime.state, isA<DisposedState>());
      expect(timer.cancelled, isTrue);
      expect(h.scheduler.pendingCount, 0);

      h.runtime.applyStatus(PetOverlayStatus.fromMap(h.native.status));
      h.runtime.handleDone(ClipDone(identity: ClipIdentity.tryCreate('ov-1-1', 2)!, reason: ClipDoneReason.natural));
      expect(h.runtime.state, isA<DisposedState>());
      expect(await h.runtime.handleRequest(h.req(2)), isA<ClipReject>());
      expect(h.runtime.state, isA<DisposedState>());
    });

    test('late initial query after dispose does not write (T54/T44)', () async {
      final h = _Harness();
      final gate = Completer<void>();
      h.native.statusCompleter = gate;
      h.runtime.start();
      h.runtime.dispose();
      gate.complete();
      await pumpEventQueue();
      expect(h.runtime.latestStatus, isNull);
      expect(h.runtime.state, isA<DisposedState>());
    });

    test('a new runtime gets a new token prefix and old callbacks do not touch it (T45)', () async {
      final first = _Harness();
      await first.start();
      final firstIdentity = await first.grant(1);
      final firstRuntime = first.runtime;
      firstRuntime.dispose();

      final second = _Harness();
      await second.start();
      final secondIdentity = await second.grant(1);
      expect(secondIdentity.clipToken, isNot(firstIdentity.clipToken));
      first.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.fallback));
      expect(second.runtime.state, isA<ProvisionalState>());
    });
  });

  group('status six-key invalidation authorization', () {
    test('complete status then missing key rejects a new request', () async {
      final h = _Harness();
      await h.start();
      expect(h.runtime.statusAuthorized, isTrue);
      h.native.omitStatusKeys.add('windowAttached');
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.statusAuthorized, isFalse);
      expect(h.runtime.latestStatus, isNull);
      expect(await h.runtime.handleRequest(h.req(1)), isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.scheduler.pendingCount, 0);
    });

    test('complete status then wrong key type rejects a new request', () async {
      final h = _Harness();
      await h.start();
      h.native.statusPatch['windowAttached'] = 'yes';
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.statusAuthorized, isFalse);
      expect(h.runtime.latestStatus, isNull);
      expect(await h.runtime.handleRequest(h.req(1)), isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());
    });

    test('missing six-key status invalidates the cache even without provisional/active state', () async {
      final h = _Harness();
      await h.start();
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.statusAuthorized, isTrue);
      h.native.omitStatusKeys.add('companionRendering');
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.statusAuthorized, isFalse);
      expect(h.runtime.latestStatus, isNull);
      // A request must perform a fresh query (the fake still omits the key) and reject.
      expect(await h.runtime.handleRequest(h.req(1)), isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());
    });

    test('missing six-key status clears an existing provisional and blocks the next request', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      expect(h.runtime.state, isA<ProvisionalState>());
      h.native.omitStatusKeys.add('clipClockRunning');
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.scheduler.pendingCount, 0);
      expect(await h.runtime.handleRequest(h.req(2)), isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());
    });

    test('missing six-key status clears an existing active and blocks the next request', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.emitStatus(version: 1, token: identity.clipToken, attached: true);
      expect(h.runtime.state, isA<ActiveState>());
      h.native.omitStatusKeys.add('statusVersion');
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.state, isA<NoGrantState>());
      expect(await h.runtime.handleRequest(h.req(2)), isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());
    });

    test('a complete status restores authorization for a new request', () async {
      final h = _Harness();
      await h.start();
      h.native.omitStatusKeys.add('windowAttached');
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.statusAuthorized, isFalse);

      h.native.omitStatusKeys.clear();
      final reply = await h.runtime.handleRequest(h.req(1));
      expect(reply, isA<ClipGrant>());
      expect(h.runtime.statusAuthorized, isTrue);
      expect(h.runtime.latestStatus, isNotNull);
      expect(h.runtime.state, isA<ProvisionalState>());
    });

    test('a newer complete status event also restores authorization', () async {
      final h = _Harness();
      await h.start();
      h.native.omitStatusKeys.add('windowAttached');
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.statusAuthorized, isFalse);

      h.native.omitStatusKeys.clear();
      await h.emitStatus(version: 1, attached: true, companion: false);
      expect(h.runtime.statusAuthorized, isTrue);
      expect(await h.runtime.handleRequest(h.req(1)), isA<ClipGrant>());
    });

    test('a request waiting on status fails when a six-key-invalid event arrives (race)', () async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final gate = Completer<void>();
      final completeStatus = {
        'platform': 'android',
        'enabled': true,
        'permission': 'granted',
        'showing': false,
        'statusVersion': 1,
        'windowEpoch': 0,
        'activeClipToken': null,
        'clipClockRunning': false,
        'companionRendering': false,
        'windowAttached': true,
      };
      messenger.setMockMethodCallHandler(FakeOverlayNative.channel, (call) async {
        if (call.method == 'status') {
          await gate.future;
          return completeStatus;
        }
        throw MissingPluginException(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(FakeOverlayNative.channel, null));

      final channel = PetOverlayChannel();
      final runtime = OverlayClipRuntime(
        channel,
        RunGenerationAuthority(),
        packReader: () => _pack(),
        timerScheduler: _FakeTimerScheduler(),
      );
      addTearDown(runtime.dispose);
      runtime.start();

      final pending = runtime.handleRequest(
        parseClipRequest(const {'requestId': 1, 'kind': 'tapLeft', 'animation': 'react-left', 'durationMs': 2000})
            as ClipRequestValid,
      );
      await pumpEventQueue();

      // Six-key-missing event arrives while both the initial query and the request wait.
      await messenger.handlePlatformMessage(
        FakeOverlayNative.channel.name,
        FakeOverlayNative.channel.codec.encodeMethodCall(const MethodCall('status', {'showing': false})),
        (_) {},
      );
      await pumpEventQueue();
      gate.complete();

      expect(await pending, isA<ClipReject>());
      await runtime.initialStatusQuery;
      expect(runtime.state, isA<NoGrantState>());
      expect(runtime.statusAuthorized, isFalse);
      expect(runtime.latestStatus, isNull);
    });

    test('an older query result finishing after invalidation cannot restore authorization (race)', () async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final gate = Completer<void>();
      final completeStatus = {
        'platform': 'android',
        'enabled': true,
        'permission': 'granted',
        'showing': false,
        'statusVersion': 1,
        'windowEpoch': 0,
        'activeClipToken': null,
        'clipClockRunning': false,
        'companionRendering': false,
        'windowAttached': true,
      };
      messenger.setMockMethodCallHandler(FakeOverlayNative.channel, (call) async {
        if (call.method == 'status') {
          await gate.future;
          return completeStatus;
        }
        throw MissingPluginException(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(FakeOverlayNative.channel, null));

      final channel = PetOverlayChannel();
      final runtime = OverlayClipRuntime(
        channel,
        RunGenerationAuthority(),
        packReader: () => _pack(),
        timerScheduler: _FakeTimerScheduler(),
      );
      addTearDown(runtime.dispose);
      runtime.start();
      await pumpEventQueue();

      await messenger.handlePlatformMessage(
        FakeOverlayNative.channel.name,
        FakeOverlayNative.channel.codec.encodeMethodCall(const MethodCall('status', {'showing': false})),
        (_) {},
      );
      await pumpEventQueue();
      expect(runtime.statusAuthorized, isFalse);

      gate.complete();
      await runtime.initialStatusQuery;
      expect(runtime.statusAuthorized, isFalse);
      expect(runtime.latestStatus, isNull);

      // A new request starts a fresh query (the old one was discarded) and
      // may be granted only after that new complete status arrives.
      final granted = await runtime.handleRequest(
        parseClipRequest(const {'requestId': 1, 'kind': 'tapLeft', 'animation': 'react-left', 'durationMs': 2000})
            as ClipRequestValid,
      );
      expect(granted, isA<ClipGrant>());
      expect(runtime.statusAuthorized, isTrue);
    });

    test('same-version same-content query can re-confirm after invalidation', () async {
      final h = _Harness();
      await h.start();
      final original = h.runtime.latestStatus!;
      h.native.omitStatusKeys.add('windowEpoch');
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.statusAuthorized, isFalse);

      h.native.omitStatusKeys.clear();
      // The fake returns the same version/content snapshot for the fresh query.
      final reply = await h.runtime.handleRequest(h.req(1));
      expect(reply, isA<ClipGrant>());
      expect(h.runtime.statusAuthorized, isTrue);
      expect(h.runtime.latestStatus!.statusVersion, original.statusVersion);
      expect(h.runtime.latestStatus, original);
    });

    test('same-version different-content query does not restore authorization', () async {
      final h = _Harness();
      await h.start();
      await h.emitStatus(version: 1, attached: true);
      expect(h.runtime.statusAuthorized, isTrue);

      h.native.omitStatusKeys.add('windowAttached');
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.statusAuthorized, isFalse);

      final different = PetOverlayStatus.fromMap({
        'platform': 'android',
        'statusVersion': 1,
        'windowEpoch': 0,
        'activeClipToken': null,
        'clipClockRunning': false,
        'companionRendering': false,
        'windowAttached': true,
        'showing': true,
      });
      h.runtime.applyStatus(different, fromQuery: true);
      expect(h.runtime.statusAuthorized, isFalse);
      expect(h.runtime.latestStatus, isNull);
      expect(h.runtime.lastDiagnostic, 'status_version_conflict');
    });

    test('a lower-version late query result cannot override an accepted higher version', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.emitStatus(version: 3, token: identity.clipToken, attached: true);
      expect(h.runtime.lastAppliedVersion, 3);

      final stale = PetOverlayStatus.fromMap({
        'platform': 'android',
        'statusVersion': 2,
        'windowEpoch': 0,
        'activeClipToken': null,
        'clipClockRunning': false,
        'companionRendering': false,
        'windowAttached': true,
        'showing': true,
      });
      h.runtime.applyStatus(stale, fromQuery: true);
      expect(h.runtime.lastAppliedVersion, 3);
      expect(h.runtime.latestStatus!.statusVersion, 3);
      expect(h.runtime.latestStatus!.activeClipToken, identity.clipToken);
    });

    test('six-key invalidation does not break the MAX terminal saturation rule', () async {
      final h = _Harness();
      await h.start();
      await h.emitStatus(version: clipCounterMax);
      expect(h.runtime.saturated, isTrue);
      expect(h.runtime.lastAppliedVersion, clipCounterMax);
      final terminal = h.runtime.latestStatus!;

      h.native.omitStatusKeys.add('windowAttached');
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.saturated, isTrue);
      expect(h.runtime.lastAppliedVersion, clipCounterMax);
      expect(h.runtime.latestStatus, terminal);
      expect(await h.runtime.handleRequest(h.req(1)), isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());
    });
  });

  group('S8 native six-key status authorization', () {
    test('shared Native fixture values authorize a real OverlayClipRuntime Grant', () async {
      final file = File('test/fixtures/native_status_sample.json');
      expect(file.existsSync(), isTrue);
      final sample = (jsonDecode(file.readAsStringSync()) as Map).cast<String, Object?>();
      final h = _Harness(
        native: FakeOverlayNative(
          statusVersion: sample['statusVersion'] as int,
          windowEpoch: sample['windowEpoch'] as int,
          activeClipToken: sample['activeClipToken'] as String?,
          clipClockRunning: sample['clipClockRunning'] as bool,
          companionRendering: sample['companionRendering'] as bool,
          windowAttached: sample['windowAttached'] as bool,
        ),
      );
      h.authority.observe(_target, [_run]);
      await h.start();
      expect(h.runtime.latestStatus!.hasClipStatusFields, isTrue);
      expect(h.runtime.statusAuthorized, isTrue);
      final reply = await h.runtime.handleRequest(h.req(1));
      expect(reply, isA<ClipGrant>());
      final grant = reply as ClipGrant;
      expect(grant.runGeneration, 2);
      expect(grant.clipToken, startsWith('ov-'));
      expect(h.runtime.state, isA<ProvisionalState>());
    });

    test('complete six-key status grants, confirms active state and onClipDone clears it', () async {
      final h = _Harness(
        native: FakeOverlayNative(
          statusVersion: 7,
          windowEpoch: 3,
          windowAttached: true,
          companionRendering: false,
          activeClipToken: null,
          clipClockRunning: false,
        ),
      );
      h.authority.observe(_target, [_run]);
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      expect(h.runtime.state, isA<ActiveState>());

      await h.emitStatus(version: 8, epoch: 3, token: identity.clipToken, attached: true, companion: false);
      final active = h.runtime.state as ActiveState;
      expect(active.startConfirmed, isTrue);
      expect(h.runtime.lastDiagnostic, 'clip_start_confirmed');

      await h.native.emitClipDone({
        'clipToken': identity.clipToken,
        'runGeneration': identity.runGeneration,
        'reason': 'natural',
      });
      await pumpEventQueue();
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.lastDiagnostic, 'clip_done_natural');
      expect(h.runtime.latestStatus!.activeClipToken, identity.clipToken);
    });

    test('same statusVersion with different content is rejected and keeps the accepted snapshot', () async {
      final h = _Harness(
        native: FakeOverlayNative(statusVersion: 7, windowEpoch: 3, windowAttached: true, companionRendering: false),
      );
      h.authority.observe(_target, [_run]);
      await h.start();
      expect(h.runtime.latestStatus!.paused, isFalse);

      // Same version 7, different content (userPaused changes): must not overwrite.
      h.native.paused = true;
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.lastDiagnostic, 'status_version_conflict');
      expect(h.runtime.latestStatus!.paused, isFalse);
      expect(h.runtime.latestStatus!.statusVersion, 7);
      expect(await h.grant(1), isA<ClipIdentity>());
    });

    test('statusVersion and windowEpoch regression are rejected', () async {
      final h = _Harness(native: FakeOverlayNative(statusVersion: 7, windowEpoch: 3, windowAttached: true));
      await h.start();
      await h.emitStatus(version: 6, epoch: 3, attached: true);
      expect(h.runtime.latestStatus!.statusVersion, 7);
      expect(h.runtime.lastAppliedVersion, 7);

      await h.emitStatus(version: 8, epoch: 2, attached: true);
      expect(h.runtime.lastDiagnostic, 'window_epoch_regression');
      expect(h.runtime.latestStatus!.statusVersion, 7);
      expect(h.runtime.latestStatus!.windowEpoch, 3);
    });

    test('windowEpoch advance clears active state and old token is not re-authorized', () async {
      final h = _Harness(native: FakeOverlayNative(statusVersion: 7, windowEpoch: 3, windowAttached: true));
      h.authority.observe(_target, [_run]);
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      await h.emitStatus(version: 8, epoch: 3, token: identity.clipToken, attached: true, companion: false);
      expect(h.runtime.state, isA<ActiveState>());

      // New window epoch with the old token: old active clip must be cleared, never re-adopted.
      await h.emitStatus(version: 9, epoch: 4, token: identity.clipToken, attached: true, companion: false);
      expect(h.runtime.lastDiagnostic, 'window_epoch_changed');
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.latestStatus!.windowEpoch, 4);

      // A fresh request gets a new identity; no revival of the old token.
      final next = await h.grant(2);
      expect(next.clipToken, isNot(identity.clipToken));
    });

    test('higher statusVersion without the active token clears Active state', () async {
      final h = _Harness(native: FakeOverlayNative(statusVersion: 7, windowEpoch: 3, windowAttached: true));
      h.authority.observe(_target, [_run]);
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      await h.emitStatus(version: 8, epoch: 3, token: identity.clipToken, attached: true, companion: false);
      expect(h.runtime.state, isA<ActiveState>());

      h.native.activeClipToken = null;
      await h.emitStatus(version: 9, epoch: 3, attached: true, companion: false);
      expect(h.runtime.lastDiagnostic, 'native_clip_cleared');
      expect(h.runtime.state, isA<NoGrantState>());
    });

    test('MAX statusVersion or windowEpoch triggers the terminal sentinel and rejects grants', () async {
      for (final maxCase in ['status', 'epoch']) {
        final h = _Harness(native: FakeOverlayNative(statusVersion: 7, windowEpoch: 3, windowAttached: true));
        h.authority.observe(_target, [_run]);
        await h.start();
        if (maxCase == 'status') {
          await h.emitStatus(version: clipCounterMax, epoch: 3, attached: true);
          expect(h.runtime.lastDiagnostic, 'status_saturated');
        } else {
          await h.emitStatus(version: 8, epoch: clipCounterMax, attached: true);
          expect(h.runtime.lastDiagnostic, 'window_epoch_saturated');
        }
        expect(h.runtime.saturated, isTrue);
        expect(h.runtime.state, isA<NoGrantState>());
        expect(await h.runtime.handleRequest(h.req(1)), isA<ClipReject>());
        expect(h.runtime.state, isA<NoGrantState>());
      }
    });
  });

  group('S9 typed results and timeout runner contracts', () {
    test('ProcessedQueryResult factories validate legal sets at runtime (no assert)', () {
      expect(ProcessedQueryResult.applied(StatusApplyResult.accepted).kind, ProcessedQueryKind.applied);
      expect(ProcessedQueryResult.applied(StatusApplyResult.reconfirmed).applyResult, StatusApplyResult.reconfirmed);
      expect(ProcessedQueryResult.rejected(StatusApplyResult.rejectedStale, reason: 'stale').reason, 'stale');
      expect(
        ProcessedQueryResult.rejected(StatusApplyResult.rejectedConflict).applyResult,
        StatusApplyResult.rejectedConflict,
      );
      expect(
        ProcessedQueryResult.rejected(StatusApplyResult.rejectedEpochRegression).kind,
        ProcessedQueryKind.rejected,
      );
      expect(
        ProcessedQueryResult.rejected(StatusApplyResult.ignoredDuplicate).applyResult,
        StatusApplyResult.ignoredDuplicate,
      );
      expect(
        ProcessedQueryResult.stateChanged(StatusApplyResult.failClosedMissing).kind,
        ProcessedQueryKind.stateChanged,
      );
      expect(
        ProcessedQueryResult.stateChanged(StatusApplyResult.terminalSaturated).applyResult,
        StatusApplyResult.terminalSaturated,
      );
      final failed = ProcessedQueryResult.queryFailed('status_unavailable');
      expect(failed.kind, ProcessedQueryKind.queryFailed);
      expect(failed.applyResult, isNull);
      expect(failed.code, 'status_unavailable');
      expect(ProcessedQueryResult.deadline().kind, ProcessedQueryKind.deadline);
      expect(ProcessedQueryResult.chainError('apply_exception').applyResult, isNull);
    });

    test('illegal ProcessedQueryResult combinations throw ArgumentError without assert', () {
      expect(() => ProcessedQueryResult.applied(StatusApplyResult.rejectedStale), throwsArgumentError);
      expect(() => ProcessedQueryResult.applied(StatusApplyResult.failClosedMissing), throwsArgumentError);
      expect(() => ProcessedQueryResult.applied(StatusApplyResult.ignoredDuplicate), throwsArgumentError);
      expect(() => ProcessedQueryResult.stateChanged(StatusApplyResult.accepted), throwsArgumentError);
      expect(() => ProcessedQueryResult.stateChanged(StatusApplyResult.rejectedConflict), throwsArgumentError);
      expect(() => ProcessedQueryResult.rejected(StatusApplyResult.accepted), throwsArgumentError);
      expect(() => ProcessedQueryResult.rejected(StatusApplyResult.failClosedMissing), throwsArgumentError);
      expect(() => ProcessedQueryResult.queryFailed(''), throwsArgumentError);
      expect(() => ProcessedQueryResult.chainError(''), throwsArgumentError);
    });

    test('QueryWaiterOutcome variants remain distinct', () {
      final value = QueryWaiterOutcome.value(ProcessedQueryResult.deadline());
      expect(value.kind, QueryWaiterOutcomeKind.value);
      expect(value.result!.kind, ProcessedQueryKind.deadline);
      expect(QueryWaiterOutcome.callerTimeout().kind, QueryWaiterOutcomeKind.callerTimeout);
      expect(QueryWaiterOutcome.familyDeadline().kind, QueryWaiterOutcomeKind.familyDeadline);
      expect(QueryWaiterOutcome.familySuperseded().kind, QueryWaiterOutcomeKind.familySuperseded);
      expect(QueryWaiterOutcome.disposed().kind, QueryWaiterOutcomeKind.disposed);
    });

    test('caller timeout is isolated from raw processor and never releases the raw slot', () async {
      final manualRunner = _ManualTimeoutRunner();
      final h = _Harness(timeoutRunner: manualRunner.runner);
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.runtime.start();
      await pumpEventQueue();
      final runner = manualRunner;
      expect(h.runtime.queryCounters['runtimeSharedQueryCreates'], 1);
      expect(h.runtime.queryCounters['queryWaiterEntryCount'], 1);

      final pending = h.runtime.handleRequest(h.req(1));
      await pumpEventQueue();
      expect(h.runtime.queryCounters['runtimeJoins'], 1);
      expect(h.runtime.queryCounters['queryWaiterEntryCount'], 2);
      expect(runner.pendingCount, 1);
      runner.fireNext(); // 80ms caller timeout only.
      expect(await pending, isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());
      // Raw processor and Channel slot are still alive; timeout did not cancel or release them.
      expect(h.channel.hasInFlightRawQuery, isTrue);
      expect(h.runtime.hasActiveQueryProcessor, isTrue);

      h.native.statusVersion = 1;
      h.native.windowAttached = true;
      gate.complete();
      await pumpEventQueue();
      // The shared processor still applies exactly once after the caller timed out.
      expect(h.runtime.latestStatus?.statusVersion, 1);
      expect(h.channel.hasInFlightRawQuery, isFalse);
      expect(h.runtime.hasActiveQueryProcessor, isFalse);
      expect(h.runtime.queryCounters['rawReuses'], 0);
    });
  });

  group('S9 A5 counters and query identity', () {
    test('A5 path A: initial + tap1 join, tap2 cache hit', () async {
      final h = _Harness();
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.runtime.start();
      await pumpEventQueue();
      expect(h.runtime.queryCounters, containsPair('runtimeSharedQueryCreates', 1));
      expect(h.runtime.queryCounters['queryWaiterEntryCount'], 1);

      final first = h.runtime.handleRequest(h.req(1));
      await pumpEventQueue();
      expect(h.runtime.queryCounters['runtimeJoins'], 1);
      expect(h.runtime.queryCounters['queryWaiterEntryCount'], 2);
      h.native.windowAttached = true;
      gate.complete();
      expect(await first, isA<ClipGrant>());
      await pumpEventQueue();

      final second = await h.runtime.handleRequest(h.req(2));
      expect(second, isA<ClipGrant>());
      final c = h.runtime.queryCounters;
      expect(c['externalCallerCount'], 2);
      expect(c['queryWaiterEntryCount'], 2);
      expect(c['runtimeSharedQueryCreates'], 1);
      expect(c['runtimeJoins'], 1);
      expect(c['channelWrapperCreates'], 1);
      expect(c['rawSlotCreates'], 1);
      expect(c['outboundCount'], 1);
      expect(c['cacheHits'], 1);
      expect(c['rawReuses'], 0);
      expect(c['schedulerQueryAttemptCount'], 0);
      expect(c['skipCount'], 0);
    });

    test('A5 path B1: initial settles unauthorized; tap1 creates Q2; tap2 joins Q2', () async {
      final h = _Harness();
      h.native.omitStatusKeys.add('windowAttached');
      await h.start();
      await pumpEventQueue();
      expect(h.runtime.statusAuthorized, isFalse);
      h.native.omitStatusKeys.clear();

      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      final first = h.runtime.handleRequest(h.req(1));
      final second = h.runtime.handleRequest(h.req(2));
      await pumpEventQueue();
      gate.complete();
      await Future.wait([first, second]);
      final c = h.runtime.queryCounters;
      expect(c['externalCallerCount'], 2);
      expect(c['queryWaiterEntryCount'], 3);
      expect(c['runtimeSharedQueryCreates'], 2);
      expect(c['runtimeJoins'], 1);
      expect(c['channelWrapperCreates'], 2);
      expect(c['rawSlotCreates'], 2);
      expect(c['outboundCount'], 2);
      expect(c['cacheHits'], 0);
      expect(c['rawReuses'], 0);
      expect(c['skipCount'], 0);
    });

    test('A5 path B2: Q2 completes unauthorized, tap2 creates Q3', () async {
      final h = _Harness();
      h.native.omitStatusKeys.add('windowAttached');
      await h.start();
      await pumpEventQueue();
      final first = await h.runtime.handleRequest(h.req(1));
      expect(first, isA<ClipReject>());
      await pumpEventQueue();
      h.native.omitStatusKeys.clear();
      final second = await h.runtime.handleRequest(h.req(2));
      expect(second, isA<ClipGrant>());
      final c = h.runtime.queryCounters;
      expect(c['externalCallerCount'], 2);
      expect(c['queryWaiterEntryCount'], 3);
      expect(c['runtimeSharedQueryCreates'], 3);
      expect(c['runtimeJoins'], 0);
      expect(c['channelWrapperCreates'], 3);
      expect(c['rawSlotCreates'], 3);
      expect(c['outboundCount'], 3);
      expect(c['cacheHits'], 0);
      expect(c['rawReuses'], 0);
    });

    test('A5 path B3: tap1 creates Q2 and grants, tap2 cache hits', () async {
      final h = _Harness();
      h.native.omitStatusKeys.add('windowAttached');
      await h.start();
      await pumpEventQueue();
      h.native.omitStatusKeys.clear();
      expect(await h.runtime.handleRequest(h.req(1)), isA<ClipGrant>());
      expect(await h.runtime.handleRequest(h.req(2)), isA<ClipGrant>());
      final c = h.runtime.queryCounters;
      expect(c['externalCallerCount'], 2);
      expect(c['queryWaiterEntryCount'], 2);
      expect(c['runtimeSharedQueryCreates'], 2);
      expect(c['runtimeJoins'], 0);
      expect(c['channelWrapperCreates'], 2);
      expect(c['rawSlotCreates'], 2);
      expect(c['outboundCount'], 2);
      expect(c['cacheHits'], 1);
      expect(c['rawReuses'], 0);
      expect(c['skipCount'], 0);
    });

    test('A5 path B4: wrapper timeout leaves raw busy; new caller does not register or extend deadline', () async {
      final h = _Harness(channel: _ShortTimeoutChannel(const Duration(milliseconds: 20)));
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.runtime.start();
      await pumpEventQueue();
      // The raw origin deadline is 500ms; move the monotonic clock past it before wrapper timeout.
      h.clock.value = const Duration(milliseconds: 501);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await pumpEventQueue();
      expect(h.channel.hasInFlightRawQuery, isTrue);
      expect(h.runtime.hasActiveQueryProcessor, isFalse);
      expect(h.runtime.latestStatus, isNull);

      final reply = await h.runtime.handleRequest(h.req(1));
      expect(reply, isA<ClipReject>());
      final c = h.runtime.queryCounters;
      expect(c['externalCallerCount'], 1);
      expect(c['queryWaiterEntryCount'], 1);
      expect(c['runtimeSharedQueryCreates'], 1);
      expect(c['runtimeJoins'], 0);
      expect(c['channelWrapperCreates'], 1);
      expect(c['rawSlotCreates'], 1);
      expect(c['outboundCount'], 1);
      expect(c['rawReuses'], 0);
      expect(c['skipCount'], 0);

      // Raw only clears the slot when it really settles; the old late status never writes back.
      h.native.statusVersion = 5;
      gate.complete();
      await pumpEventQueue();
      expect(h.channel.hasInFlightRawQuery, isFalse);
      expect(h.runtime.latestStatus, isNull);
      expect(h.runtime.queryCounters['lateRawDiscards'], greaterThanOrEqualTo(1));
    });

    test('raw deadline equality and -1/+1 tick follow now >= deadlineAt convention (S22)', () async {
      for (final entry in <(int, bool)>[(499, true), (500, false), (501, false)]) {
        final h = _Harness();
        final gate = Completer<void>();
        h.native.statusGateQueue.add(gate);
        h.runtime.start();
        await pumpEventQueue();
        final pending = h.runtime.handleRequest(h.req(1));
        await pumpEventQueue();
        h.clock.value = Duration(milliseconds: entry.$1);
        h.native.windowAttached = true;
        gate.complete();
        final reply = await pending;
        if (entry.$2) {
          expect(reply, isA<ClipGrant>(), reason: 'deadline-1');
          expect(h.runtime.latestStatus, isNotNull);
        } else {
          expect(reply, isA<ClipReject>(), reason: 'now=$entry');
          expect(h.runtime.latestStatus, isNull);
        }
      }
    });

    test('status event V2 before query V1 rejects stale V1 and accepts V3 (S23)', () async {
      final h = _Harness();
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.runtime.start();
      await pumpEventQueue();

      h.native.statusVersion = 2;
      h.native.windowAttached = true;
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.latestStatus?.statusVersion, 2);
      expect(h.runtime.statusAuthorized, isTrue);

      h.native.statusVersion = 1;
      gate.complete();
      await pumpEventQueue();
      expect(h.runtime.latestStatus?.statusVersion, 2);
      expect(h.runtime.lastAppliedVersion, 2);

      h.native.statusVersion = 3;
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.latestStatus?.statusVersion, 3);
      expect(h.runtime.lastAppliedVersion, 3);
    });

    test('six-key invalidation after pending raw rejects old raw result (S21)', () async {
      final h = _Harness();
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.runtime.start();
      await pumpEventQueue();
      h.native.omitStatusKeys.add('windowAttached');
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.statusAuthorized, isFalse);
      h.native.omitStatusKeys.clear();
      h.native.statusVersion = 1;
      gate.complete();
      await pumpEventQueue();
      expect(h.runtime.latestStatus, isNull);
      expect(h.runtime.statusAuthorized, isFalse);
      expect(h.runtime.queryCounters['lateRawDiscards'], greaterThanOrEqualTo(1));
    });

    test('stale request op cannot be polluted by a late raw that still updates the global snapshot (S2)', () async {
      final h = _Harness();
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.runtime.start();
      await pumpEventQueue();
      final first = h.runtime.handleRequest(h.req(1));
      final second = h.runtime.handleRequest(h.req(2));
      await pumpEventQueue();
      h.native.windowAttached = true;
      gate.complete();
      final replies = await Future.wait([first, second]);
      expect(replies[0], isA<ClipReject>());
      expect(replies[1], isA<ClipGrant>());
      final state = h.runtime.state as ProvisionalState;
      expect(state.requestId, 2);
      expect(h.runtime.latestStatus, isNotNull);
    });

    test('query failed does not clear an existing Active state (S3)', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      h.native.statusError = PlatformException(code: 'boom');
      h.clock.value = const Duration(milliseconds: 1000);
      expect(h.scheduler.fireDelay(const Duration(milliseconds: 1000)), isTrue);
      await pumpEventQueue();
      expect(h.runtime.state, isA<ActiveState>());
      expect((h.runtime.state as ActiveState).identity, identity);
      expect(h.runtime.diagnosticJournal.any((d) => d.startsWith('query_failed:')), isTrue);
    });
  });

  group('S9 timer registry, startup confirmation, reconciliation and budget', () {
    test('TM01/TM02: TTL moves to reconciliation with shared serial transaction and preserved hard deadline', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      expect(h.runtime.activeTimerSlots, {'provisionalTtl'});
      final serialAfterTtl = h.runtime.timerSerial;
      expect(h.scheduler.pending.single.delay, clipGrantConfirmTtl);
      h.clock.value = clipGrantConfirmTtl;
      h.scheduler.fireDelay(clipGrantConfirmTtl);
      expect(h.runtime.state, isA<ReconciliationState>());
      expect(h.runtime.activeTimerSlots, {'reconcileCadence', 'reconcileHardDeadline'});
      expect(h.runtime.timerSerial, serialAfterTtl + 1);
      expect(h.scheduler.pendingWithDelay(Duration.zero), isNotNull);
      expect(h.scheduler.pendingWithDelay(clipReconcileWindow), isNotNull);
    });

    test('TM03/TM05: reconcile cadence re-arms with one serial bump and hard deadline keeps absolute dueAt', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      h.clock.value = clipGrantConfirmTtl;
      h.scheduler.fireDelay(clipGrantConfirmTtl);
      expect(h.runtime.state, isA<ReconciliationState>());
      final hard = h.scheduler.pendingWithDelay(clipReconcileWindow)!;
      final serialBefore = h.runtime.timerSerial;
      h.clock.value = const Duration(milliseconds: 600);
      expect(h.scheduler.fireDelay(Duration.zero), isTrue);
      await pumpEventQueue();
      expect(h.runtime.timerSerial, serialBefore + 1);
      expect(h.runtime.queryCounters['cadenceTickCount'], 1);
      // Hard dueAt was 600+2000=2600, now clock=600 => rebuilt delay remains 2000 (not reset).
      expect(h.scheduler.pendingWithDelay(clipReconcileWindow), isNotNull);
      expect(h.scheduler.pendingWithDelay(const Duration(milliseconds: 500)), isNotNull);
      hard.forceFire(); // old hard callback is stale
      expect(h.runtime.state, isA<ReconciliationState>());
    });

    test('TM04: reconcile cadence skips while raw in-flight and keeps hard deadline', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      h.clock.value = clipGrantConfirmTtl;
      h.scheduler.fireDelay(clipGrantConfirmTtl);
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.clock.value = const Duration(milliseconds: 600);
      h.scheduler.fireDelay(Duration.zero);
      await pumpEventQueue();
      expect(h.channel.hasInFlightRawQuery, isTrue);
      final outbound = h.runtime.queryCounters['outboundCount'];
      final attempts = h.runtime.queryCounters['schedulerQueryAttemptCount'];
      final skipBefore = h.runtime.queryCounters['skipCount']!;
      h.clock.value = const Duration(milliseconds: 1100);
      expect(h.scheduler.fireDelay(const Duration(milliseconds: 500)), isTrue);
      await pumpEventQueue();
      expect(h.runtime.queryCounters['outboundCount'], outbound);
      expect(h.runtime.queryCounters['schedulerQueryAttemptCount'], attempts);
      expect(h.runtime.queryCounters['skipCount'], skipBefore + 1);
      expect(h.runtime.activeTimerSlots.contains('reconcileHardDeadline'), isTrue);
      gate.complete();
      await pumpEventQueue();
    });

    test('TM06: reconcile hard deadline exits family, clears timers and stale callbacks are no-op', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.clock.value = clipGrantConfirmTtl;
      h.scheduler.fireDelay(clipGrantConfirmTtl);
      h.clock.value = const Duration(milliseconds: 600);
      final cadence = h.scheduler.pendingWithDelay(Duration.zero)!;
      final hard = h.scheduler.pendingWithDelay(clipReconcileWindow)!;
      h.scheduler.fireDelay(Duration.zero);
      await pumpEventQueue();
      h.clock.value = const Duration(milliseconds: 2600);
      // Hard handle was rebuilt by cadence re-arm with dueAt=2600; its delay at clock600 was 2000.
      expect(h.scheduler.fireDelay(clipReconcileWindow), isTrue);
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.lastDiagnostic, 'clip_reconcile_expired');
      expect(h.scheduler.pendingCount, 0);
      expect(h.runtime.activeTimerSlots, isEmpty);
      cadence.forceFire();
      hard.forceFire();
      expect(h.runtime.state, isA<NoGrantState>());
    });

    test('TM07: settle started from reconciliation promotes Active unconfirmed and arms startup timers', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      h.clock.value = clipGrantConfirmTtl;
      h.scheduler.fireDelay(clipGrantConfirmTtl);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      expect(h.runtime.state, isA<ActiveState>());
      expect((h.runtime.state as ActiveState).startConfirmed, isFalse);
      expect(h.runtime.lastDiagnostic, 'clip_settle_after_ttl');
      expect(h.runtime.activeTimerSlots, {'startupCadence', 'startupHardDeadline'});
      expect(h.scheduler.pendingWithDelay(clipStartupFirstCheck), isNotNull);
      expect(h.scheduler.pendingWithDelay(clipStartupMax), isNotNull);
    });

    test('T50: startup cadence confirms matching status and converts timers to budget in one transaction', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      h.clock.value = const Duration(milliseconds: 1000);
      expect(h.scheduler.fireDelay(const Duration(milliseconds: 1000)), isTrue);
      await pumpEventQueue();
      expect(h.runtime.queryCounters['cadenceTickCount'], 1);
      expect(h.runtime.activeTimerSlots, {'startupCadence', 'startupHardDeadline'});

      h.native.statusVersion = 1;
      h.native.activeClipToken = identity.clipToken;
      h.native.clipClockRunning = true;
      h.native.windowAttached = true;
      final serialBefore = h.runtime.timerSerial;
      h.clock.value = const Duration(milliseconds: 1500);
      expect(h.scheduler.fireDelay(const Duration(milliseconds: 500)), isTrue);
      await pumpEventQueue();
      final active = h.runtime.state as ActiveState;
      expect(active.startConfirmed, isTrue);
      expect(active.remainingMs, 4500);
      expect(h.runtime.lastDiagnostic, 'clip_start_confirmed');
      expect(h.runtime.timerSerial, greaterThan(serialBefore));
      expect(h.runtime.activeTimerSlots, {'activeBudget'});
      expect(h.scheduler.pendingWithDelay(const Duration(milliseconds: 4500)), isNotNull);
    });

    test('T50: startup cadence is capped at four queries and hard deadline clears unconfirmed Active', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      var clockMs = 0;
      for (var i = 0; i < 4; i++) {
        clockMs += i == 0 ? 1000 : 500;
        h.clock.value = Duration(milliseconds: clockMs);
        final delay = Duration(milliseconds: i == 0 ? 1000 : 500);
        expect(h.scheduler.fireDelay(delay), isTrue);
        await pumpEventQueue();
      }
      expect(h.runtime.queryCounters['cadenceTickCount'], 4);
      expect(h.runtime.queryCounters['schedulerQueryAttemptCount'], 4);
      expect(h.runtime.activeTimerSlots, {'startupHardDeadline'});
      // Hard deadline dueAt is entry+3000; last rebuilt at clock 2000 => delay 1000.
      expect(h.scheduler.pendingWithDelay(const Duration(milliseconds: 1000)), isNotNull);
      h.clock.value = const Duration(milliseconds: 3000);
      expect(h.scheduler.fireDelay(const Duration(milliseconds: 1000)), isTrue);
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.lastDiagnostic, 'clip_start_unconfirmed');
      expect(h.runtime.activeTimerSlots, isEmpty);
    });

    test('T50: unconfirmed mismatch triggers suspect query; same mismatch query clears Active', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      h.native.statusVersion = 1;
      h.native.activeClipToken = 'ov-other';
      h.native.windowAttached = true;
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.lastDiagnostic, 'native_clip_not_started');
      expect(identity.clipToken, isNot('ov-other'));
      expect(h.runtime.activeTimerSlots, isEmpty);
    });

    test('S29: same-family suspect coalesces onto in-flight startup query without new outbound/attempt', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.clock.value = const Duration(milliseconds: 1000);
      expect(h.scheduler.fireDelay(const Duration(milliseconds: 1000)), isTrue);
      await pumpEventQueue();
      final outbound = h.runtime.queryCounters['outboundCount'];
      final attempts = h.runtime.queryCounters['schedulerQueryAttemptCount'];
      final waiterEntries = h.runtime.queryCounters['queryWaiterEntryCount'];
      expect(h.runtime.hasActiveQueryProcessor, isTrue);

      h.native.statusVersion = 1;
      h.native.activeClipToken = 'ov-other';
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.queryCounters['outboundCount'], outbound);
      expect(h.runtime.queryCounters['schedulerQueryAttemptCount'], attempts);
      expect(h.runtime.queryCounters['queryWaiterEntryCount'], waiterEntries);
      expect(h.runtime.state, isA<ActiveState>());
      expect((h.runtime.state as ActiveState).startSuspect, isTrue);

      h.native.statusVersion = 2;
      h.native.activeClipToken = identity.clipToken;
      h.native.clipClockRunning = true;
      gate.complete();
      await pumpEventQueue();
      expect(h.runtime.state, isA<ActiveState>());
      expect((h.runtime.state as ActiveState).startConfirmed, isTrue);
    });

    test('startup hard deadline invalidates in-flight query and late result cannot revive Active', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.clock.value = const Duration(milliseconds: 1000);
      h.scheduler.fireDelay(const Duration(milliseconds: 1000));
      await pumpEventQueue();
      expect(h.runtime.hasActiveQueryProcessor, isTrue);
      h.clock.value = const Duration(milliseconds: 3000);
      // Startup hard timer was rebuilt by cadence re-arm; its dueAt is 3000, delay at 1000 was 2000.
      expect(h.scheduler.fireDelay(const Duration(milliseconds: 2000)), isTrue);
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.lastDiagnostic, 'clip_start_unconfirmed');
      expect(h.runtime.activeTimerSlots, isEmpty);
      h.native.statusVersion = 2;
      h.native.activeClipToken = identity.clipToken;
      h.native.clipClockRunning = true;
      gate.complete();
      await pumpEventQueue();
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.activeTimerSlots, isEmpty);
    });

    test('startup cadence schedule failure keeps hard deadline (TF01)', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      h.scheduler.failScheduleCalls.add(h.scheduler.scheduleCalls + 2); // hard first, cadence second
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      expect(h.runtime.lastDiagnostic, 'startup_cadence_schedule_failed');
      expect(h.runtime.state, isA<ActiveState>());
      expect(h.runtime.activeTimerSlots, {'startupHardDeadline'});
      expect(h.scheduler.pendingWithDelay(clipStartupMax), isNotNull);
      h.clock.value = clipStartupMax;
      expect(h.scheduler.fireDelay(clipStartupMax), isTrue);
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.lastDiagnostic, 'clip_start_unconfirmed');
    });

    test('startup hard deadline schedule failure clears Active immediately (TF02)', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      h.scheduler.failScheduleCalls.add(h.scheduler.scheduleCalls + 1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.lastDiagnostic, 'startup_deadline_schedule_failed');
      expect(h.runtime.activeTimerSlots, isEmpty);
      expect(h.scheduler.pendingCount, 0);
    });

    test('TTL schedule failure clears Provisional and rejects the grant (T33-S16)', () async {
      final h = _Harness();
      await h.start();
      h.scheduler.failScheduleCalls.add(h.scheduler.scheduleCalls + 1);
      final reply = await h.runtime.handleRequest(h.req(1));
      expect(reply, isA<ClipReject>());
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.lastDiagnostic, 'ttl_schedule_failed');
      expect(h.runtime.activeTimerSlots, isEmpty);
      expect(h.scheduler.pendingCount, 0);
    });

    test('reconcile cadence/hard deadline schedule failures follow policy (TF03/TF04)', () async {
      // TF03: cadence fails, hard remains and still expires family.
      final h = _Harness();
      await h.start();
      await h.grant(1);
      h.scheduler.failScheduleCalls.add(h.scheduler.scheduleCalls + 2);
      h.clock.value = clipGrantConfirmTtl;
      h.scheduler.fireDelay(clipGrantConfirmTtl);
      expect(h.runtime.lastDiagnostic, 'reconcile_cadence_schedule_failed');
      expect(h.runtime.state, isA<ReconciliationState>());
      expect(h.runtime.activeTimerSlots, {'reconcileHardDeadline'});
      h.clock.value = const Duration(milliseconds: 2600);
      expect(h.scheduler.fireDelay(clipReconcileWindow), isTrue);
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.lastDiagnostic, 'clip_reconcile_expired');

      // TF04: hard fails => family clear immediately.
      final h2 = _Harness();
      await h2.start();
      await h2.grant(1);
      h2.scheduler.failScheduleCalls.add(h2.scheduler.scheduleCalls + 1);
      h2.clock.value = clipGrantConfirmTtl;
      h2.scheduler.fireDelay(clipGrantConfirmTtl);
      expect(h2.runtime.state, isA<NoGrantState>());
      expect(h2.runtime.lastDiagnostic, 'reconcile_deadline_schedule_failed');
      expect(h2.runtime.activeTimerSlots, isEmpty);
      expect(h2.scheduler.pendingCount, 0);
    });

    test('TF05: reconcile cadence re-arm failure keeps original hard dueAt and one serial bump', () async {
      final h = _Harness();
      await h.start();
      await h.grant(1);
      h.clock.value = clipGrantConfirmTtl;
      h.scheduler.fireDelay(clipGrantConfirmTtl);
      final oldHard = h.scheduler.pendingWithDelay(clipReconcileWindow)!;
      final serialBefore = h.runtime.timerSerial;
      h.clock.value = const Duration(milliseconds: 600);
      h.scheduler.failScheduleCalls.add(h.scheduler.scheduleCalls + 2);
      expect(h.scheduler.fireDelay(Duration.zero), isTrue);
      await pumpEventQueue();
      expect(h.runtime.lastDiagnostic, 'reconcile_cadence_schedule_failed');
      expect(h.runtime.timerSerial, serialBefore + 1);
      expect(h.runtime.state, isA<ReconciliationState>());
      expect(h.runtime.activeTimerSlots, {'reconcileHardDeadline'});
      expect(h.scheduler.pendingWithDelay(clipReconcileWindow), isNotNull);
      oldHard.forceFire();
      expect(h.runtime.state, isA<ReconciliationState>());
      h.clock.value = const Duration(milliseconds: 2600);
      expect(h.scheduler.fireDelay(clipReconcileWindow), isTrue);
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.lastDiagnostic, 'clip_reconcile_expired');
    });

    test('reconcile branches: adopt, absent, done, fallback and hard expiry with late query', () async {
      // adopt
      final adopt = _Harness();
      await adopt.start();
      final id = await adopt.grant(1);
      adopt.clock.value = clipGrantConfirmTtl;
      adopt.scheduler.fireDelay(clipGrantConfirmTtl);
      adopt.native.statusVersion = 1;
      adopt.native.activeClipToken = id.clipToken;
      adopt.native.windowAttached = true;
      adopt.scheduler.fireDelay(Duration.zero);
      await pumpEventQueue();
      expect(adopt.runtime.state, isA<ActiveState>());
      expect(adopt.runtime.lastDiagnostic, 'clip_reconcile_adopted');
      expect(adopt.runtime.activeTimerSlots, isEmpty);

      // absent
      final absent = _Harness();
      await absent.start();
      await absent.grant(1);
      absent.clock.value = clipGrantConfirmTtl;
      absent.scheduler.fireDelay(clipGrantConfirmTtl);
      absent.native.statusVersion = 1;
      absent.native.activeClipToken = null;
      absent.scheduler.fireDelay(Duration.zero);
      await pumpEventQueue();
      expect(absent.runtime.state, isA<NoGrantState>());
      expect(absent.runtime.lastDiagnostic, 'clip_reconcile_absent');
      expect(absent.runtime.activeTimerSlots, isEmpty);

      // done
      final done = _Harness();
      await done.start();
      final doneId = await done.grant(1);
      done.clock.value = clipGrantConfirmTtl;
      done.scheduler.fireDelay(clipGrantConfirmTtl);
      done.runtime.handleDone(ClipDone(identity: doneId, reason: ClipDoneReason.natural));
      expect(done.runtime.state, isA<NoGrantState>());
      expect(done.runtime.lastDiagnostic, 'clip_reconcile_done');
      expect(done.runtime.activeTimerSlots, isEmpty);

      // fallback
      final fallback = _Harness();
      await fallback.start();
      await fallback.grant(1);
      fallback.clock.value = clipGrantConfirmTtl;
      fallback.scheduler.fireDelay(clipGrantConfirmTtl);
      await fallback.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.fallback));
      expect(fallback.runtime.state, isA<NoGrantState>());
      expect(fallback.runtime.lastDiagnostic, 'clip_reconcile_settled_fallback');
      expect(fallback.runtime.activeTimerSlots, isEmpty);

      // hard expiry with in-flight query; late result discarded by origin family deadline
      final late = _Harness();
      await late.start();
      final lateId = await late.grant(1);
      late.clock.value = clipGrantConfirmTtl;
      late.scheduler.fireDelay(clipGrantConfirmTtl);
      final gate = Completer<void>();
      late.native.statusGateQueue.add(gate);
      late.clock.value = const Duration(milliseconds: 600);
      late.scheduler.fireDelay(Duration.zero);
      await pumpEventQueue();
      late.clock.value = const Duration(milliseconds: 2600);
      late.scheduler.fireDelay(clipReconcileWindow);
      expect(late.runtime.state, isA<NoGrantState>());
      expect(late.runtime.lastDiagnostic, 'clip_reconcile_expired');
      late.native.statusVersion = 2;
      late.native.activeClipToken = lateId.clipToken;
      gate.complete();
      await pumpEventQueue();
      expect(late.runtime.state, isA<NoGrantState>());
      expect(late.runtime.latestStatus?.statusVersion, isNot(2));
      expect(late.runtime.queryCounters['lateRawDiscards'], greaterThanOrEqualTo(1));
    });

    test(
      'TM12-16: Active budget only runs when confirmed && seven clock conditions, pauses/resumes without reset',
      () async {
        final h = _Harness();
        await h.start();
        final identity = await h.grant(1);
        await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
        // Unconfirmed + status clock true must not arm budget.
        h.native.statusVersion = 1;
        h.native.activeClipToken = identity.clipToken;
        h.native.clipClockRunning = true;
        h.native.windowAttached = true;
        h.native.companionRendering = false;
        // Confirm via event? That confirms. Instead first test unconfirmed state timers before matching status.
        expect(h.runtime.activeTimerSlots, {'startupCadence', 'startupHardDeadline'});
        await h.native.emitStatus();
        await pumpEventQueue();
        expect(h.runtime.state, isA<ActiveState>());
        expect((h.runtime.state as ActiveState).startConfirmed, isTrue);
        expect(h.runtime.activeTimerSlots, {'activeBudget'});
        expect(h.scheduler.pendingWithDelay(const Duration(milliseconds: 4500)), isNotNull);

        // Pause after 1000ms: remaining 3500, timer removed.
        h.clock.value = const Duration(milliseconds: 1000);
        h.native.statusVersion = 2;
        h.native.clipClockRunning = false;
        await h.native.emitStatus();
        await pumpEventQueue();
        var active = h.runtime.state as ActiveState;
        expect(active.remainingMs, 3500);
        expect(h.runtime.activeTimerSlots, isEmpty);
        expect(h.scheduler.pendingCount, 0);

        // Resume at 5000ms: remaining stays 3500, timer armed with 3500 (no reset to 4500).
        h.clock.value = const Duration(milliseconds: 5000);
        h.native.statusVersion = 3;
        h.native.clipClockRunning = true;
        await h.native.emitStatus();
        await pumpEventQueue();
        active = h.runtime.state as ActiveState;
        expect(active.remainingMs, 3500);
        expect(h.runtime.activeTimerSlots, {'activeBudget'});
        expect(h.scheduler.pendingWithDelay(const Duration(milliseconds: 3500)), isNotNull);
        final statusCallsBeforeExpire = h.runtime.queryCounters['outboundCount'];

        // Budget expiry is local only: no new status/outbound or TIMEOUT Channel event.
        h.clock.value = const Duration(milliseconds: 8500);
        expect(h.scheduler.fireDelay(const Duration(milliseconds: 3500)), isTrue);
        expect(h.runtime.state, isA<NoGrantState>());
        expect(h.runtime.lastDiagnostic, 'clip_budget_expired');
        expect(h.runtime.activeTimerSlots, isEmpty);
        expect(h.runtime.queryCounters['outboundCount'], statusCallsBeforeExpire);
      },
    );

    test(
      'TF06-A: startup->budget transition is one serial transaction; cancel throw only records diagnostic',
      () async {
        final h = _Harness();
        await h.start();
        final identity = await h.grant(1);
        await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
        final oldCadence = h.scheduler.pendingWithDelay(clipStartupFirstCheck)!;
        final oldHard = h.scheduler.pendingWithDelay(clipStartupMax)!;
        h.native.statusVersion = 1;
        h.native.activeClipToken = identity.clipToken;
        h.native.clipClockRunning = true;
        h.native.windowAttached = true;
        h.scheduler.failCancelCalls.add(h.scheduler.cancelCalls + 1);
        final serialBefore = h.runtime.timerSerial;
        await h.native.emitStatus();
        await pumpEventQueue();
        final active = h.runtime.state as ActiveState;
        expect(active.startConfirmed, isTrue);
        expect(h.runtime.timerSerial, serialBefore + 1);
        expect(h.runtime.activeTimerSlots, {'activeBudget'});
        expect(h.runtime.cleanupDiagnostics, contains('timer_cancel_error'));
        expect(h.scheduler.pendingWithDelay(const Duration(milliseconds: 4500)), isNotNull);
        oldCadence.forceFire();
        oldHard.forceFire();
        expect(h.runtime.state, isA<ActiveState>());
        expect((h.runtime.state as ActiveState).startConfirmed, isTrue);
        expect(h.runtime.activeTimerSlots, {'activeBudget'});
      },
    );

    test('TF06-B: budget schedule failure expires locally with no Channel TIMEOUT', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      h.native.statusVersion = 1;
      h.native.activeClipToken = identity.clipToken;
      h.native.clipClockRunning = true;
      h.native.windowAttached = true;
      final outboundBefore = h.runtime.queryCounters['outboundCount'];
      h.scheduler.failScheduleCalls.add(h.scheduler.scheduleCalls + 1);
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.lastDiagnostic, 'budget_schedule_failed');
      expect(h.runtime.activeTimerSlots, isEmpty);
      expect(h.scheduler.pendingCount, 0);
      expect(h.runtime.queryCounters['outboundCount'], outboundBefore);
    });

    test('TF07: dispose continues cleanup after timer cancel throw and is idempotent', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      final cadence = h.scheduler.pendingWithDelay(clipStartupFirstCheck)!;
      final hard = h.scheduler.pendingWithDelay(clipStartupMax)!;
      h.scheduler.failCancelCalls.add(h.scheduler.cancelCalls + 1);
      h.runtime.dispose();
      expect(h.runtime.state, isA<DisposedState>());
      expect(h.runtime.activeTimerSlots, isEmpty);
      expect(h.runtime.cleanupDiagnostics, contains('timer_cancel_error'));
      cadence.forceFire();
      hard.forceFire();
      expect(h.runtime.state, isA<DisposedState>());
      expect(h.runtime.isDisposed, isTrue);
      // Channel handler was unregistered; late messages cannot grant.
      final reply = await h.native.emitRequestClip(const {
        'requestId': 99,
        'kind': 'tapLeft',
        'animation': 'react-left',
        'durationMs': 2000,
      });
      expect(reply, {'accept': false});
      h.runtime.dispose(); // idempotent
      await h.native.emitStatus();
      await pumpEventQueue();
      expect(h.runtime.latestStatus, isNull);
      expect(identity.clipToken, isNotEmpty);
    });

    test(
      'S18/S19: dispose with raw in-flight keeps Channel slot until real settle; late settle writes nothing',
      () async {
        final h = _Harness();
        final gate = Completer<void>();
        h.native.statusGateQueue.add(gate);
        h.runtime.start();
        await pumpEventQueue();
        expect(h.channel.hasInFlightRawQuery, isTrue);
        h.runtime.dispose();
        expect(h.runtime.state, isA<DisposedState>());
        expect(h.channel.hasInFlightRawQuery, isTrue);
        h.native.statusVersion = 7;
        h.native.windowAttached = true;
        gate.complete();
        await pumpEventQueue();
        expect(h.channel.hasInFlightRawQuery, isFalse);
        expect(h.runtime.latestStatus, isNull);
        expect(h.runtime.state, isA<DisposedState>());
      },
    );

    test('S8: scheduler tick with raw busy after wrapper timeout skips without new raw', () async {
      final h = _Harness(channel: _ShortTimeoutChannel(const Duration(milliseconds: 20)));
      await h.start();
      await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.native.statusVersion = 1;
      h.native.activeClipToken = 'ov-other';
      h.native.windowAttached = true;
      // Trigger suspect query which will leave Channel raw busy after wrapper timeout.
      await h.native.emitStatus();
      await pumpEventQueue();
      // Wait short wrapper timeout so Runtime processor ends while Channel raw stays busy.
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await pumpEventQueue();
      expect(h.channel.hasInFlightRawQuery, isTrue);
      expect(h.runtime.hasActiveQueryProcessor, isFalse);
      final outbound = h.runtime.queryCounters['outboundCount'];
      final attempts = h.runtime.queryCounters['schedulerQueryAttemptCount'];
      final skipBefore = h.runtime.queryCounters['skipCount']!;
      h.clock.value = const Duration(milliseconds: 1000);
      expect(h.scheduler.fireDelay(clipStartupFirstCheck), isTrue);
      await pumpEventQueue();
      expect(h.runtime.queryCounters['outboundCount'], outbound);
      expect(h.runtime.queryCounters['schedulerQueryAttemptCount'], attempts);
      expect(h.runtime.queryCounters['skipCount'], skipBefore + 1);
      expect(h.runtime.activeTimerSlots.contains('startupHardDeadline'), isTrue);
      gate.complete();
      await pumpEventQueue();
    });

    test('pack change, windowEpoch change and MAX clear budgets/timers and stale callbacks are no-op', () async {
      Future<(_Harness, ClipIdentity)> confirmedActive() async {
        final h = _Harness();
        await h.start();
        final identity = await h.grant(1);
        await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
        h.native.statusVersion = 1;
        h.native.activeClipToken = identity.clipToken;
        h.native.clipClockRunning = true;
        h.native.windowAttached = true;
        await h.native.emitStatus();
        await pumpEventQueue();
        expect(h.runtime.activeTimerSlots, {'activeBudget'});
        return (h, identity);
      }

      final (packHarness, _) = await confirmedActive();
      final packTimer = packHarness.scheduler.pendingWithDelay(const Duration(milliseconds: 4500))!;
      packHarness.runtime.onPackChanged(_pack());
      expect(packHarness.runtime.state, isA<NoGrantState>());
      expect(packHarness.runtime.activeTimerSlots, isEmpty);
      packTimer.forceFire();
      expect(packHarness.runtime.state, isA<NoGrantState>());

      final (epochHarness, epochId) = await confirmedActive();
      final epochTimer = epochHarness.scheduler.pendingWithDelay(const Duration(milliseconds: 4500))!;
      epochHarness.native.statusVersion = 2;
      epochHarness.native.windowEpoch = 1;
      epochHarness.native.activeClipToken = epochId.clipToken;
      epochHarness.native.clipClockRunning = true;
      await epochHarness.native.emitStatus();
      await pumpEventQueue();
      expect(epochHarness.runtime.state, isA<NoGrantState>());
      expect(epochHarness.runtime.lastDiagnostic, 'window_epoch_changed');
      expect(epochHarness.runtime.activeTimerSlots, isEmpty);
      epochTimer.forceFire();
      expect(epochHarness.runtime.state, isA<NoGrantState>());

      final (maxHarness, maxId) = await confirmedActive();
      final maxTimer = maxHarness.scheduler.pendingWithDelay(const Duration(milliseconds: 4500))!;
      maxHarness.native.statusVersion = clipCounterMax;
      maxHarness.native.activeClipToken = maxId.clipToken;
      await maxHarness.native.emitStatus();
      await pumpEventQueue();
      expect(maxHarness.runtime.saturated, isTrue);
      expect(maxHarness.runtime.state, isA<NoGrantState>());
      expect(maxHarness.runtime.activeTimerSlots, isEmpty);
      maxTimer.forceFire();
      expect(maxHarness.runtime.state, isA<NoGrantState>());
    });
  });

  test('S4: raw query missing six keys with valid gates fail-closes once and cannot authorize later', () async {
    final h = _Harness();
    final gate = Completer<void>();
    h.native.statusGateQueue.add(gate);
    h.runtime.start();
    await pumpEventQueue();
    h.native.omitStatusKeys.add('activeClipToken');
    gate.complete();
    await pumpEventQueue();
    expect(h.runtime.latestStatus, isNull);
    expect(h.runtime.statusAuthorized, isFalse);
    expect(h.runtime.lastDiagnostic, 'status_fields_missing');
    expect(await h.runtime.handleRequest(h.req(1)), isA<ClipReject>());
    // Restoring a complete newer status re-authorizes a later request.
    h.native.omitStatusKeys.clear();
    h.native.statusVersion = 1;
    await h.native.emitStatus();
    await pumpEventQueue();
    expect(h.runtime.statusAuthorized, isTrue);
    expect(await h.runtime.handleRequest(h.req(2)), isA<ClipGrant>());
  });

  test('S10: two callers with independent 80ms waits join one raw; one timeout does not cancel the other', () async {
    final manual = _ManualTimeoutRunner();
    final h = _Harness(timeoutRunner: manual.runner);
    final gate = Completer<void>();
    h.native.statusGateQueue.add(gate);
    h.runtime.start();
    await pumpEventQueue();
    final first = h.runtime.handleRequest(h.req(1));
    final second = h.runtime.handleRequest(h.req(2));
    await pumpEventQueue();
    expect(manual.pendingCount, 2);
    expect(h.runtime.queryCounters['runtimeJoins'], 2);
    expect(h.runtime.queryCounters['runtimeSharedQueryCreates'], 1);
    manual.fireNext(); // only the first caller times out.
    await pumpEventQueue();
    expect(h.channel.hasInFlightRawQuery, isTrue);
    expect(h.runtime.hasActiveQueryProcessor, isTrue);
    h.native.windowAttached = true;
    h.native.statusVersion = 1;
    gate.complete();
    final replies = await Future.wait([first, second]);
    expect(replies[0], isA<ClipReject>());
    expect(replies[1], isA<ClipGrant>());
    expect(h.runtime.state, isA<ProvisionalState>());
    expect((h.runtime.state as ProvisionalState).requestId, 2);
    expect(h.runtime.latestStatus?.statusVersion, 1);
  });

  test(
    'S26: caller joins old machine raw while family exits; global snapshot applies, old family waiter skips',
    () async {
      final h = _Harness();
      await h.start();
      final first = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.clock.value = const Duration(milliseconds: 1000);
      expect(h.scheduler.fireDelay(clipStartupFirstCheck), isTrue);
      await pumpEventQueue();
      expect(h.runtime.hasActiveQueryProcessor, isTrue);

      // New request supersedes old state/family while the old machine-family raw is still pending.
      h.native.statusVersion = 2;
      h.native.windowAttached = true;
      h.native.activeClipToken = null;
      final reply = await h.runtime.handleRequest(h.req(2));
      expect(reply, isA<ClipGrant>());
      expect((reply as ClipGrant).identity.clipToken, isNot(first.clipToken));
      // Old raw returns newer valid snapshot; global apply happens, old family continuation is skipped.
      gate.complete();
      await pumpEventQueue();
      expect(h.runtime.latestStatus?.statusVersion, 2);
      expect(h.runtime.state, isA<ProvisionalState>());
      expect((h.runtime.state as ProvisionalState).requestId, 2);
      expect(h.runtime.queryCounters['waiterFamilySuperseded'], greaterThanOrEqualTo(1));
    },
  );
  group('S14 applyStatus compute/commit boundary', () {
    test('clock failure before apply leaves active unconfirmed state and all side effects unchanged', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      final stateBefore = h.runtime.state;
      final latestBefore = h.runtime.latestStatus;
      final versionBefore = h.runtime.lastAppliedVersion;
      final authBefore = h.runtime.statusAuthorized;
      final serialBefore = h.runtime.timerSerial;
      final timersBefore = h.runtime.activeTimerSlots;
      final countersBefore = h.runtime.queryCounters;
      final schedulesBefore = h.scheduler.scheduleCalls;
      final cancelsBefore = h.scheduler.cancelCalls;
      final nativeBefore = h.native.calls.length;
      final journalBefore = h.runtime.diagnosticJournal;
      h.clock.throwOnCalls.add(h.clock.calls + 1);

      expect(
        () => h.runtime.applyStatus(
          PetOverlayStatus(
            windowAttached: true,
            statusVersion: 1,
            windowEpoch: 0,
            activeClipToken: 'ov-other',
            hasClipStatusFields: true,
          ),
        ),
        throwsA(isA<StateError>()),
      );
      expect(identical(h.runtime.state, stateBefore), isTrue);
      expect(identical(h.runtime.latestStatus, latestBefore), isTrue);
      expect(h.runtime.lastAppliedVersion, versionBefore);
      expect(h.runtime.statusAuthorized, authBefore);
      expect(h.runtime.timerSerial, serialBefore);
      expect(h.runtime.activeTimerSlots, timersBefore);
      expect(h.runtime.queryCounters, countersBefore);
      expect(h.scheduler.scheduleCalls, schedulesBefore);
      expect(h.scheduler.cancelCalls, cancelsBefore);
      expect(h.native.calls.length, nativeBefore);
      expect(h.runtime.diagnosticJournal, journalBefore);
      expect((h.runtime.state as ActiveState).identity.clipToken, identity.clipToken);
      expect((h.runtime.state as ActiveState).startSuspect, isFalse);
    });

    test('apply-owned timer changes reuse preflight time rather than reading clock after writes', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      h.clock.throwOnCalls.add(h.clock.calls + 2);
      final result = h.runtime.applyStatus(
        PetOverlayStatus(
          windowAttached: true,
          statusVersion: 1,
          windowEpoch: 0,
          activeClipToken: identity.clipToken,
          clipClockRunning: true,
          hasClipStatusFields: true,
        ),
      );
      expect(result, StatusApplyResult.accepted);
      expect((h.runtime.state as ActiveState).startConfirmed, isTrue);
      expect(h.runtime.activeTimerSlots, {'activeBudget'});
      expect(h.clock.throwOnCalls, contains(h.clock.calls + 1));
    });

    test('suspect transition starts one suspect query using the apply clock without a second read', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      final activeBefore = h.runtime.state as ActiveState;
      expect(activeBefore.startConfirmed, isFalse);
      expect(activeBefore.startSuspect, isFalse);
      expect(h.runtime.lastAppliedVersion, 0);

      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      final clockCallsBefore = h.clock.calls;
      final countersBefore = h.runtime.queryCounters;
      final serialBefore = h.runtime.timerSerial;
      final timersBefore = h.runtime.activeTimerSlots;
      final nativeCallsBefore = h.native.calls.length;
      final journalLengthBefore = h.runtime.diagnosticJournal.length;

      // The apply compute read succeeds; any second clock read throws.
      h.clock.throwOnCalls.add(clockCallsBefore + 2);

      final status = PetOverlayStatus(
        windowAttached: true,
        statusVersion: 1,
        windowEpoch: 0,
        activeClipToken: 'ov-other',
        hasClipStatusFields: true,
      );
      final result = h.runtime.applyStatus(status);
      expect(result, StatusApplyResult.accepted);

      // Exactly one clock read: the suspect query creation reused the apply clock.
      expect(h.clock.calls, clockCallsBefore + 1);
      expect(h.clock.throwOnCalls, contains(clockCallsBefore + 2));

      final active = h.runtime.state as ActiveState;
      expect(active.identity.clipToken, identity.clipToken);
      expect(active.startConfirmed, isFalse);
      expect(active.startSuspect, isTrue);
      expect(h.runtime.latestStatus?.statusVersion, 1);
      expect(h.runtime.lastAppliedVersion, 1);
      expect(h.runtime.statusAuthorized, isTrue);
      expect(h.runtime.lastDiagnostic, 'clip_start_suspect');
      expect(h.runtime.diagnosticJournal.length, journalLengthBefore + 1);
      expect(h.runtime.timerSerial, serialBefore);
      expect(h.runtime.activeTimerSlots, timersBefore);

      // Formal suspect scheduler create path: one processor, one waiter, one raw/outbound.
      expect(h.runtime.hasActiveQueryProcessor, isTrue);
      expect(h.channel.hasInFlightRawQuery, isTrue);
      expect(h.native.calls.length, nativeCallsBefore + 1);
      expect(h.native.methods.last, 'status');
      expect(h.runtime.queryCounters['suspectPending'], 1);
      expect(h.runtime.queryCounters['suspectResendCount'], countersBefore['suspectResendCount']! + 1);
      expect(h.runtime.queryCounters['schedulerQueryAttemptCount'], countersBefore['schedulerQueryAttemptCount']! + 1);
      expect(h.runtime.queryCounters['runtimeSharedQueryCreates'], countersBefore['runtimeSharedQueryCreates']! + 1);
      expect(h.runtime.queryCounters['channelWrapperCreates'], countersBefore['channelWrapperCreates']! + 1);
      expect(h.runtime.queryCounters['rawSlotCreates'], countersBefore['rawSlotCreates']! + 1);
      expect(h.runtime.queryCounters['outboundCount'], countersBefore['outboundCount']! + 1);
      expect(h.runtime.queryCounters['queryWaiterEntryCount'], countersBefore['queryWaiterEntryCount']! + 1);
      expect(h.runtime.queryCounters['runtimeJoins'], countersBefore['runtimeJoins']);
      expect(h.runtime.queryCounters['skipCount'], countersBefore['skipCount']);
      expect(h.runtime.queryCounters['externalCallerCount'], countersBefore['externalCallerCount']);
      expect(h.runtime.queryCounters['waiterFamilyDeadlines'], 0);
      expect(h.runtime.queryCounters['waiterFamilySuperseded'], 0);

      // Clear the unused throw sentinel; the suspect raw settles with a newer matching status.
      expect(h.clock.throwOnCalls.remove(clockCallsBefore + 2), isTrue);
      final outboundAfterSuspect = h.runtime.queryCounters['outboundCount'];
      final createsAfterSuspect = h.runtime.queryCounters['runtimeSharedQueryCreates'];
      final attemptsAfterSuspect = h.runtime.queryCounters['schedulerQueryAttemptCount'];
      final waitersAfterSuspect = h.runtime.queryCounters['queryWaiterEntryCount'];
      h.native.statusVersion = 2;
      h.native.activeClipToken = identity.clipToken;
      h.native.windowAttached = true;
      h.clock.value = const Duration(milliseconds: 300);
      gate.complete();
      await pumpEventQueue();

      final confirmed = h.runtime.state as ActiveState;
      expect(confirmed.startConfirmed, isTrue);
      expect(confirmed.startSuspect, isFalse);
      expect(h.runtime.latestStatus?.statusVersion, 2);
      expect(h.runtime.hasActiveQueryProcessor, isFalse);
      expect(h.channel.hasInFlightRawQuery, isFalse);
      expect(h.runtime.activeTimerSlots, isEmpty);
      expect(h.runtime.queryCounters['suspectPending'], 0);
      expect(h.runtime.queryCounters['outboundCount'], outboundAfterSuspect);
      expect(h.runtime.queryCounters['runtimeSharedQueryCreates'], createsAfterSuspect);
      expect(h.runtime.queryCounters['schedulerQueryAttemptCount'], attemptsAfterSuspect);
      expect(h.runtime.queryCounters['queryWaiterEntryCount'], waitersAfterSuspect);
      expect(h.runtime.queryCounters['waiterFamilyDeadlines'], 0);
      expect(h.runtime.queryCounters['waiterFamilySuperseded'], 0);
    });

    test('query apply clock exception becomes chainError with zero business writes', () async {
      final h = _Harness();
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.runtime.start();
      await pumpEventQueue();
      final countersBefore = h.runtime.queryCounters;
      final timerSerialBefore = h.runtime.timerSerial;
      final stateBefore = h.runtime.state;
      final diagnosticBefore = h.runtime.diagnosticJournal;

      // Processor entry reads once; the following apply compute clock read throws.
      h.clock.throwOnCalls.add(h.clock.calls + 2);
      h.native.statusVersion = 1;
      h.native.windowAttached = true;
      gate.complete();
      await h.runtime.initialStatusQuery;

      expect(identical(h.runtime.state, stateBefore), isTrue);
      expect(h.runtime.latestStatus, isNull);
      expect(h.runtime.lastAppliedVersion, isNull);
      expect(h.runtime.statusAuthorized, isFalse);
      expect(h.runtime.timerSerial, timerSerialBefore);
      expect(h.runtime.queryCounters, countersBefore);
      expect(h.runtime.diagnosticJournal.length, diagnosticBefore.length + 1);
      expect(h.runtime.diagnosticJournal.last, startsWith('chain_error:apply_exception:'));
    });
  });

  group('T33-S25b ordinary-origin raw + reconcile scheduler waiter', () {
    test('ordinary raw settles before its own deadline and consumes reconcile continuation', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);

      h.clock.value = clipGrantConfirmTtl;
      expect(h.scheduler.fireDelay(clipGrantConfirmTtl), isTrue);
      expect(h.runtime.state, isA<ReconciliationState>());
      final cadenceAtEntry = h.scheduler.pendingWithDelay(Duration.zero)!;
      final hardAtEntry = h.scheduler.pendingWithDelay(clipReconcileWindow)!;

      final rawGate = Completer<void>();
      h.native.statusGateQueue.add(rawGate);
      h.clock.value = const Duration(milliseconds: 1900);
      final ordinaryWaiterFuture = h.runtime.createOrdinaryEnsureQueryForTesting();
      expect(ordinaryWaiterFuture, isNotNull);
      expect(h.runtime.hasActiveQueryProcessor, isTrue);
      expect(h.channel.hasInFlightRawQuery, isTrue);

      h.clock.value = const Duration(milliseconds: 2150);
      cadenceAtEntry.fire();
      await pumpEventQueue();
      expect(h.runtime.queryCounters['cadenceTickCount'], 1);
      expect(h.runtime.queryCounters['runtimeJoins'], 1);
      expect(h.runtime.queryCounters['schedulerQueryAttemptCount'], 0);
      expect(h.runtime.queryCounters['outboundCount'], 2);
      final rearmedCadence = h.scheduler.pendingWithDelay(Duration.zero)!;
      final rearmedHard = h.scheduler.pendingWithDelay(const Duration(milliseconds: 450))!;

      h.native.statusVersion = 1;
      h.native.activeClipToken = identity.clipToken;
      h.native.windowAttached = true;
      h.native.clipClockRunning = false;
      h.clock.value = const Duration(milliseconds: 2300);
      rawGate.complete();
      final ordinaryOutcome = await ordinaryWaiterFuture!;
      await pumpEventQueue();

      expect(ordinaryOutcome.kind, QueryWaiterOutcomeKind.value);
      expect(ordinaryOutcome.result?.kind, ProcessedQueryKind.applied);
      expect(h.runtime.latestStatus?.statusVersion, 1);
      expect(h.runtime.state, isA<ActiveState>());
      expect((h.runtime.state as ActiveState).startConfirmed, isTrue);
      expect(h.runtime.activeTimerSlots, isEmpty);
      expect(h.channel.hasInFlightRawQuery, isFalse);
      expect(h.runtime.queryCounters['runtimeSharedQueryCreates'], 2);
      expect(h.runtime.queryCounters['channelWrapperCreates'], 2);
      expect(h.runtime.queryCounters['rawSlotCreates'], 2);
      expect(h.runtime.queryCounters['outboundCount'], 2);
      expect(h.runtime.queryCounters['queryWaiterEntryCount'], 3);
      expect(h.runtime.queryCounters['runtimeJoins'], 1);
      expect(h.runtime.queryCounters['schedulerQueryAttemptCount'], 0);
      expect(h.runtime.queryCounters['skipCount'], 0);
      expect(h.runtime.queryCounters['rawReuses'], 0);
      expect(h.runtime.queryCounters['waiterFamilyDeadlines'], 0);
      expect(h.runtime.queryCounters['waiterFamilySuperseded'], 0);

      cadenceAtEntry.forceFire();
      hardAtEntry.forceFire();
      rearmedCadence.forceFire();
      rearmedHard.forceFire();
      expect(h.runtime.state, isA<ActiveState>());
      expect(h.runtime.queryCounters['outboundCount'], 2);
      expect(h.runtime.activeTimerSlots, isEmpty);
    });

    test('ordinary raw returns after reconcile family deadline but before raw deadline', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);

      h.clock.value = clipGrantConfirmTtl;
      expect(h.scheduler.fireDelay(clipGrantConfirmTtl), isTrue);
      expect(h.runtime.state, isA<ReconciliationState>());
      final cadenceAtEntry = h.scheduler.pendingWithDelay(Duration.zero)!;
      final hardAtEntry = h.scheduler.pendingWithDelay(clipReconcileWindow)!;

      final rawGate = Completer<void>();
      h.native.statusGateQueue.add(rawGate);
      h.clock.value = const Duration(milliseconds: 2120);
      final ordinaryWaiterFuture = h.runtime.createOrdinaryEnsureQueryForTesting();
      expect(ordinaryWaiterFuture, isNotNull);
      expect(h.channel.hasInFlightRawQuery, isTrue);

      h.clock.value = const Duration(milliseconds: 2150);
      cadenceAtEntry.fire();
      await pumpEventQueue();
      expect(h.runtime.queryCounters['runtimeJoins'], 1);
      final rearmedCadence = h.scheduler.pendingWithDelay(Duration.zero)!;
      final rearmedHard = h.scheduler.pendingWithDelay(const Duration(milliseconds: 450))!;

      h.clock.value = const Duration(milliseconds: 2600);
      rearmedHard.fire();
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.activeTimerSlots, isEmpty);
      expect(h.channel.hasInFlightRawQuery, isTrue);

      h.native.statusVersion = 1;
      h.native.activeClipToken = identity.clipToken;
      h.native.windowAttached = true;
      h.clock.value = const Duration(milliseconds: 2610);
      rawGate.complete();
      final ordinaryOutcome = await ordinaryWaiterFuture!;
      await pumpEventQueue();

      expect(ordinaryOutcome.kind, QueryWaiterOutcomeKind.value);
      expect(ordinaryOutcome.result?.kind, ProcessedQueryKind.applied);
      expect(h.runtime.latestStatus?.statusVersion, 1);
      expect(h.runtime.statusAuthorized, isTrue);
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.activeTimerSlots, isEmpty);
      expect(h.channel.hasInFlightRawQuery, isFalse);
      expect(h.runtime.queryCounters['runtimeSharedQueryCreates'], 2);
      expect(h.runtime.queryCounters['channelWrapperCreates'], 2);
      expect(h.runtime.queryCounters['rawSlotCreates'], 2);
      expect(h.runtime.queryCounters['outboundCount'], 2);
      expect(h.runtime.queryCounters['queryWaiterEntryCount'], 3);
      expect(h.runtime.queryCounters['runtimeJoins'], 1);
      expect(h.runtime.queryCounters['schedulerQueryAttemptCount'], 0);
      expect(h.runtime.queryCounters['skipCount'], 0);
      expect(h.runtime.queryCounters['rawReuses'], 0);
      expect(h.runtime.queryCounters['waiterFamilyDeadlines'], 1);
      expect(h.runtime.queryCounters['waiterFamilySuperseded'], 0);
      expect(h.runtime.diagnosticJournal.any((entry) => entry.startsWith('family_waiter_deadline:reconcile:')), isTrue);

      cadenceAtEntry.forceFire();
      hardAtEntry.forceFire();
      rearmedCadence.forceFire();
      rearmedHard.forceFire();
      expect(h.runtime.state, isA<NoGrantState>());
      expect(h.runtime.queryCounters['outboundCount'], 2);
      expect(h.runtime.activeTimerSlots, isEmpty);
    });
  });

  group('S14 processor completion clock failures', () {
    test('processor entry clock exception completes caller waiter as chainError', () async {
      final h = _Harness();
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.runtime.start();
      await pumpEventQueue();
      final stateBefore = h.runtime.state;
      final serialBefore = h.runtime.timerSerial;
      final outboundBefore = h.runtime.queryCounters['outboundCount'];
      h.clock.throwOnCalls.add(h.clock.calls + 1);
      h.native.statusVersion = 1;
      h.native.windowAttached = true;
      gate.complete();

      await h.runtime.initialStatusQuery;
      expect(identical(h.runtime.state, stateBefore), isTrue);
      expect(h.runtime.latestStatus, isNull);
      expect(h.runtime.timerSerial, serialBefore);
      expect(h.runtime.queryCounters['outboundCount'], outboundBefore);
      expect(h.runtime.hasActiveQueryProcessor, isFalse);
      expect(
        h.runtime.diagnosticJournal.any((entry) => entry.startsWith('chain_error:completion_clock_before:')),
        isTrue,
      );
    });

    test('completion clock exception after apply does not strand waiter or undo snapshot', () async {
      final h = _Harness();
      final gate = Completer<void>();
      h.native.statusGateQueue.add(gate);
      h.runtime.start();
      await pumpEventQueue();
      h.clock.throwOnCalls.add(h.clock.calls + 3);
      h.native.statusVersion = 1;
      h.native.windowAttached = true;
      gate.complete();

      await h.runtime.initialStatusQuery;
      expect(h.runtime.latestStatus?.statusVersion, 1);
      expect(h.runtime.statusAuthorized, isTrue);
      expect(h.runtime.hasActiveQueryProcessor, isFalse);
      expect(
        h.runtime.diagnosticJournal.any((entry) => entry.startsWith('chain_error:completion_clock_after:')),
        isTrue,
      );
    });
  });

  group('S14 status input computation failures', () {
    test('status getter exception occurs before version or authorization writes', () async {
      final h = _Harness();
      await h.start();
      final stateBefore = h.runtime.state;
      final latestBefore = h.runtime.latestStatus;
      final versionBefore = h.runtime.lastAppliedVersion;
      final epochBefore = h.runtime.lastWindowEpoch;
      final authorizedBefore = h.runtime.statusAuthorized;
      final timerSerialBefore = h.runtime.timerSerial;
      final timersBefore = h.runtime.activeTimerSlots;
      final countersBefore = h.runtime.queryCounters;

      expect(() => h.runtime.applyStatus(_ThrowingStatusVersion()), throwsA(isA<StateError>()));
      expect(identical(h.runtime.state, stateBefore), isTrue);
      expect(identical(h.runtime.latestStatus, latestBefore), isTrue);
      expect(h.runtime.lastAppliedVersion, versionBefore);
      expect(h.runtime.lastWindowEpoch, epochBefore);
      expect(h.runtime.statusAuthorized, authorizedBefore);
      expect(h.runtime.timerSerial, timerSerialBefore);
      expect(h.runtime.activeTimerSlots, timersBefore);
      expect(h.runtime.queryCounters, countersBefore);
    });

    test('accepted snapshot equality exception occurs before duplicate handling writes', () async {
      final h = _Harness();
      await h.start();
      final accepted = _ThrowingEqualityStatus();
      expect(h.runtime.applyStatus(accepted), StatusApplyResult.accepted);
      final latestBefore = h.runtime.latestStatus;
      final versionBefore = h.runtime.lastAppliedVersion;
      final epochBefore = h.runtime.lastWindowEpoch;
      final authorizedBefore = h.runtime.statusAuthorized;
      final timerSerialBefore = h.runtime.timerSerial;
      final countersBefore = h.runtime.queryCounters;
      final journalBefore = h.runtime.diagnosticJournal;

      expect(
        () => h.runtime.applyStatus(
          PetOverlayStatus(windowAttached: true, statusVersion: 1, windowEpoch: 0, hasClipStatusFields: true),
        ),
        throwsA(isA<StateError>()),
      );
      expect(identical(h.runtime.latestStatus, latestBefore), isTrue);
      expect(h.runtime.lastAppliedVersion, versionBefore);
      expect(h.runtime.lastWindowEpoch, epochBefore);
      expect(h.runtime.statusAuthorized, authorizedBefore);
      expect(h.runtime.timerSerial, timerSerialBefore);
      expect(h.runtime.queryCounters, countersBefore);
      expect(h.runtime.diagnosticJournal, journalBefore);
    });
  });

  test('S14 query apply failure is observable as QueryWaiterOutcome.value(chainError)', () async {
    final capture = _CapturingTimeoutRunner();
    final h = _Harness(timeoutRunner: capture.runner);
    final gate = Completer<void>();
    h.native.statusGateQueue.add(gate);
    h.runtime.start();
    await pumpEventQueue();

    final request = h.runtime.handleRequest(h.req(1));
    await pumpEventQueue();
    // Raw processor entry reads once; apply preflight is the next read.
    h.clock.throwOnCalls.add(h.clock.calls + 2);
    h.native.statusVersion = 1;
    h.native.windowAttached = true;
    gate.complete();

    await request;
    await h.runtime.initialStatusQuery;
    expect(capture.outcome?.kind, QueryWaiterOutcomeKind.value);
    expect(capture.outcome?.result?.kind, ProcessedQueryKind.chainError);
    expect(capture.outcome?.result?.code, 'apply_exception');
    expect(h.runtime.latestStatus, isNull);
    expect(h.runtime.lastAppliedVersion, isNull);
    expect(h.runtime.statusAuthorized, isFalse);
    expect(h.runtime.hasActiveQueryProcessor, isFalse);
  });
}

class _CapturingTimeoutRunner {
  QueryWaiterOutcome? outcome;

  Future<T> call<T>(Future<T> source, Duration timeout, FutureOr<T> Function() onTimeout) async {
    final value = await source;
    if (value is QueryWaiterOutcome) outcome = value;
    return value;
  }

  PetOverlayTimeoutRunner get runner =>
      <T>(source, timeout, onTimeout) => call<T>(source, timeout, onTimeout);
}

class _ThrowingStatusVersion extends PetOverlayStatus {
  _ThrowingStatusVersion() : super(windowAttached: true, statusVersion: 1, windowEpoch: 0, hasClipStatusFields: true);

  @override
  int get statusVersion => throw StateError('injected statusVersion getter failure');
}

class _ThrowingEqualityStatus extends PetOverlayStatus {
  _ThrowingEqualityStatus() : super(windowAttached: true, statusVersion: 1, windowEpoch: 0, hasClipStatusFields: true);

  @override
  bool operator ==(Object other) => throw StateError('injected status equality failure');

  @override
  int get hashCode => 1;
}

class _ShortTimeoutChannel extends PetOverlayChannel {
  _ShortTimeoutChannel(this.shortTimeout);

  final Duration shortTimeout;

  @override
  Future<PetOverlayStatus> statusWithTimeout({Duration timeout = statusQueryTimeout}) =>
      super.statusWithTimeout(timeout: shortTimeout);
}

class _ManualTimeoutEntry {
  _ManualTimeoutEntry(this.timeout, this.fire);

  final Duration timeout;
  final void Function() fire;
}

class _ManualTimeoutRunner {
  final List<_ManualTimeoutEntry> entries = <_ManualTimeoutEntry>[];

  int get pendingCount => entries.length;

  void fireNext() {
    final entry = entries.removeAt(0);
    entry.fire();
  }

  Future<T> call<T>(Future<T> source, Duration timeout, FutureOr<T> Function() onTimeout) {
    final result = Completer<T>();
    var done = false;
    source.then<void>(
      (value) {
        if (done) return;
        done = true;
        if (!result.isCompleted) result.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (done) return;
        done = true;
        if (!result.isCompleted) result.completeError(error, stack);
      },
    );
    entries.add(
      _ManualTimeoutEntry(timeout, () {
        if (done) return;
        done = true;
        Future<T>.sync(onTimeout).then(
          (value) {
            if (!result.isCompleted) result.complete(value);
          },
          onError: (Object error, StackTrace stack) {
            if (!result.isCompleted) result.completeError(error, stack);
          },
        );
      }),
    );
    return result.future;
  }

  PetOverlayTimeoutRunner get runner =>
      <T>(source, timeout, onTimeout) => call<T>(source, timeout, onTimeout);
}
