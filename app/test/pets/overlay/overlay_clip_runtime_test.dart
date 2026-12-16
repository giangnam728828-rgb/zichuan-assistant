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

  @override
  Duration now() => value;
}

class _FakeTimerHandle implements ClipTimerHandle {
  _FakeTimerHandle(this.delay, this.callback);

  final Duration delay;
  final void Function() callback;
  bool cancelled = false;
  bool fired = false;

  @override
  void cancel() => cancelled = true;

  void fire() {
    if (cancelled || fired) return;
    fired = true;
    callback();
  }
}

class _FakeTimerScheduler implements ClipTimerScheduler {
  final timers = <_FakeTimerHandle>[];

  @override
  ClipTimerHandle schedule(Duration delay, void Function() callback) {
    final handle = _FakeTimerHandle(delay, callback);
    timers.add(handle);
    return handle;
  }

  Iterable<_FakeTimerHandle> get pending => timers.where((t) => !t.cancelled && !t.fired);

  int get pendingCount => pending.length;

  void fireNext() {
    final handle = pending.first;
    handle.fire();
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
  }) {
    this.native = native ?? FakeOverlayNative(windowAttached: true);
    this.native.install();
    this.pack = pack ?? _pack();
    this.authority = authority ?? RunGenerationAuthority();
    scheduler = _FakeTimerScheduler();
    clock = _FakeClock();
    channel = PetOverlayChannel();
    runtime = OverlayClipRuntime(
      channel,
      this.authority,
      packReader: () => this.pack,
      tokenSequence: tokenSequence,
      clock: clock,
      timerScheduler: scheduler,
    );
    addTearDown(runtime.dispose);
  }

  late final FakeOverlayNative native;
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
      expect(h.scheduler.pendingCount, 0, reason: 'TTL timer must be cancelled on promote');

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

    test('active unconfirmed mismatch stays unconfirmed and matching newer status confirms', () async {
      final h = _Harness();
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started));
      expect((h.runtime.state as ActiveState).startConfirmed, isFalse);

      await h.emitStatus(version: 1, token: 'ov-other', attached: true);
      final suspect = h.runtime.state as ActiveState;
      expect(suspect.startConfirmed, isFalse);
      expect(suspect.startSuspect, isTrue);

      await h.emitStatus(version: 2, token: identity.clipToken, attached: true);
      final confirmed = h.runtime.state as ActiveState;
      expect(confirmed.startConfirmed, isTrue);
      expect(confirmed.startSuspect, isFalse);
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
      expect(h.scheduler.pendingCount, 0);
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
      await h.runtime.handleSettled(
        const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started),
      );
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
        native: FakeOverlayNative(
          statusVersion: 7,
          windowEpoch: 3,
          windowAttached: true,
          companionRendering: false,
        ),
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
      final h = _Harness(
        native: FakeOverlayNative(statusVersion: 7, windowEpoch: 3, windowAttached: true),
      );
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
      final h = _Harness(
        native: FakeOverlayNative(statusVersion: 7, windowEpoch: 3, windowAttached: true),
      );
      h.authority.observe(_target, [_run]);
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(
        const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started),
      );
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
      final h = _Harness(
        native: FakeOverlayNative(statusVersion: 7, windowEpoch: 3, windowAttached: true),
      );
      h.authority.observe(_target, [_run]);
      await h.start();
      final identity = await h.grant(1);
      await h.runtime.handleSettled(
        const ClipSettled(requestId: 1, outcome: ClipSettledOutcome.started),
      );
      await h.emitStatus(version: 8, epoch: 3, token: identity.clipToken, attached: true, companion: false);
      expect(h.runtime.state, isA<ActiveState>());

      h.native.activeClipToken = null;
      await h.emitStatus(version: 9, epoch: 3, attached: true, companion: false);
      expect(h.runtime.lastDiagnostic, 'native_clip_cleared');
      expect(h.runtime.state, isA<NoGrantState>());
    });

    test('MAX statusVersion or windowEpoch triggers the terminal sentinel and rejects grants', () async {
      for (final maxCase in ['status', 'epoch']) {
        final h = _Harness(
          native: FakeOverlayNative(statusVersion: 7, windowEpoch: 3, windowAttached: true),
        );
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
}
