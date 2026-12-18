// The Dart side of the floating pet: what goes over `dsh/pet_overlay`, how the
// status reads, and the switch's permission flow (docs/design/pets.md §6.4).

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:dsh_app/pets/clip_done.dart';
import 'package:dsh_app/pets/clip_identity.dart';
import 'package:dsh_app/pets/clip_protocol.dart';
import 'package:dsh_app/pets/overlay_channel.dart';
import 'package:dsh_app/src/pets/overlay_timeout_runner.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_overlay_native.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PetOverlayChannel', () {
    test('push sends the PetState map as interface.md has it', () async {
      final native = FakeOverlayNative()..install();
      final state = PetState(
        state: PetStateName.working,
        tier: 2,
        target: const PetTarget(HostRef.local, 's1'),
        bubble: PetBubble(
          id: 'b1',
          kind: PetBubbleKind.done,
          target: const PetTarget(HostRef.local, 's1'),
          until: DateTime.fromMillisecondsSinceEpoch(1729850000000),
          title: '修复登录',
        ),
        active: true,
        foreground: false,
        packId: 'my-pet',
        size: PetSize.large,
        quiet: false,
        reduceMotion: true,
      );
      await PetOverlayChannel().push(state);
      expect(native.methods, ['push']);
      final args = native.calls.single.arguments as Map;
      expect(args['state'], 'working');
      expect(args['tier'], 2);
      expect(args['packId'], 'my-pet');
      expect(args['size'], 'large');
      expect(args['active'], isTrue);
      expect(args['reduceMotion'], isTrue);
      expect((args['target'] as Map)['sessionId'], 's1');
      final bubble = args['bubble'] as Map;
      expect(bubble['text'], '修复登录 · 做完了');
      expect(bubble['untilMs'], 1729850000000);
      expect(bubble['host'], HostRef.local.encode());
    });

    test('native action calls share the status channel and receive their result', () async {
      final channel = PetOverlayChannel();
      channel.setActionHandler((call) async => {'received': call.method, 'text': (call.arguments as Map)['text']});
      final response = Completer<Object?>();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        channel.channel.name,
        channel.channel.codec.encodeMethodCall(const MethodCall('ask', {'text': 'draft'})),
        (data) => response.complete(channel.channel.codec.decodeEnvelope(data!)),
      );
      expect(await response.future, {'received': 'ask', 'text': 'draft'});
      channel.setActionHandler(null);
    });

    test('a brought pet whose files changed: the overlay is told to read it again', () async {
      final native = FakeOverlayNative()..install();
      await PetOverlayChannel().reloadPack('user-cat');
      expect(native.methods, ['reloadPack']);
      expect(native.calls.single.arguments, {'id': 'user-cat'});
    });

    test('reads the status map', () async {
      FakeOverlayNative(permission: 'blocked', enabled: true, alwaysShow: true, snoozed: true, sdk: 34).install();
      final s = await PetOverlayChannel().status();
      expect(s.native, isTrue);
      expect(s.enabled, isTrue);
      expect(s.alwaysShow, isTrue);
      expect(s.permission, PetOverlayPermission.blocked);
      expect(s.permission.usable, isFalse);
      expect(s.working, isFalse);
      expect(s.snoozed, isTrue);
      expect(s.sdk, 34);
      expect(s.manufacturer, 'vivo');
      expect(PetOverlayPermission.fromName('accessibility').usable, isTrue);
      expect(PetOverlayPermission.fromName('granted').usable, isTrue);
      expect(PetOverlayPermission.fromName('nonsense'), PetOverlayPermission.denied);
    });

    test('reads the diagnostic fields that explain a hidden pet', () {
      final s = PetOverlayStatus.fromMap({
        'enabled': true,
        'alwaysShow': true,
        'permission': 'granted',
        'showing': false,
        'why': 'pack not loaded',
        'errorCode': 'pack_unreadable',
        'usable': true,
        'pack': 'mypet@medium',
        'loadStage': 'failed',
        'host': 'none',
        'windowAttached': false,
      });
      expect(s.why, 'pack not loaded');
      expect(s.errorCode, 'pack_unreadable');
      expect(s.usable, isTrue);
      expect(s.packKey, 'mypet@medium');
      expect(s.loadStage, 'failed');
      expect(s.host, 'none');
      expect(s.windowAttached, isFalse);
      expect(s.working, isTrue, reason: 'the switch is on; the gate is the pack');
    });

    test('companion setup and clear require a native acknowledgement', () async {
      final native = FakeOverlayNative(permission: 'granted')..install();
      final channel = PetOverlayChannel();
      final page = Uri.parse('http://127.0.0.1:4321/${List.filled(32, 'a').join()}/app/index.html?mode=float');
      expect((await channel.configureCompanion(page: page, notice: '她没能出来')).native, isTrue);
      expect(native.calls.last.arguments, {'url': page.toString(), 'notice': '她没能出来'});
      await channel.configureCompanion();
      expect(native.calls.last.arguments, {'url': null, 'notice': null});
      removeOverlayNative();
      await expectLater(
        channel.configureCompanion(page: page, notice: '她没能出来'),
        throwsA(isA<MissingPluginException>()),
      );
    });

    test('old status defaults to pixel and renderer problems survive controller copies', () {
      final old = PetOverlayStatus.fromMap({});
      expect(old.companionRendering, isFalse);
      expect(old.companionFallback, isFalse);
      expect(old.companionProblem, isNull);
      final fallback = PetOverlayStatus.fromMap({
        'companionFallback': true,
        'companionRendering': false,
        'companionProblem': 'companion_context_lost',
      });
      final copied = fallback.copyWith(refused: true);
      expect(copied.companionFallback, isTrue);
      expect(copied.companionProblem, 'companion_context_lost');
      expect(copied, isNot(old));
    });

    test('without the native side nothing throws and nothing is offered', () async {
      removeOverlayNative();
      final channel = PetOverlayChannel();
      await channel.push(const PetState());
      await channel.reloadPack('user-cat');
      expect((await channel.status()).native, isFalse);
      expect((await channel.setEnabled(true)).native, isFalse);
      expect(await channel.requestPermission(), isFalse);
      expect(await channel.openAppDetails(), isFalse);
    });

    test('native status events and 宠物设置 requests reach Dart', () async {
      final native = FakeOverlayNative(permission: 'granted')..install();
      final channel = PetOverlayChannel();
      final statuses = <PetOverlayStatus>[];
      var settings = 0;
      final a = channel.statusChanges.listen(statuses.add);
      final b = channel.settingsRequests.listen((_) => settings++);
      native.snoozed = true;
      await native.emitStatus();
      await native.emitOpenSettings();
      await pumpEventQueue();
      expect(statuses.single.snoozed, isTrue);
      expect(settings, 1);
      await a.cancel();
      await b.cancel();
    });

    test('pause and lock: status keys, methods, and notification-side events', () async {
      final native = FakeOverlayNative(permission: 'granted', paused: true, locked: true)..install();
      final channel = PetOverlayChannel();
      final s = await channel.status();
      expect(s.paused, isTrue);
      expect(s.locked, isTrue);
      expect(s.taskPaused, isFalse, reason: 'Android userPaused 不得读成 iOS taskPaused');
      expect(s.copyWith(refused: true).paused, isTrue);
      expect(s.copyWith(refused: true).locked, isTrue);
      expect((await channel.setPaused(false)).paused, isFalse);
      expect((await channel.setPositionLocked(false)).locked, isFalse);
      // 通知栏动作：原生改状态后经事件同步回 Dart（设置页不显示虚假状态）。
      final statuses = <PetOverlayStatus>[];
      final sub = channel.statusChanges.listen(statuses.add);
      native.paused = true;
      await native.emitStatus();
      await pumpEventQueue();
      expect(statuses.single.paused, isTrue);
      await sub.cancel();
    });
  });

  group('PetOverlayController', () {
    Future<(ProviderContainer, PetOverlayController)> controller(FakeOverlayNative native) async {
      native.install();
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.listen(petOverlayProvider, (_, _) {});
      await pumpEventQueue();
      return (c, c.read(petOverlayProvider.notifier));
    }

    test('turning on with the permission just turns on', () async {
      final native = FakeOverlayNative(permission: 'granted');
      final (c, overlay) = await controller(native);
      await overlay.turnOn();
      expect(c.read(petOverlayProvider).working, isTrue);
      expect(native.methods, isNot(contains('requestPermission')));
    });

    test('the accessibility overlay needs no permission', () async {
      final native = FakeOverlayNative(permission: 'accessibility');
      final (c, overlay) = await controller(native);
      await overlay.turnOn();
      expect(c.read(petOverlayProvider).working, isTrue);
      expect(native.methods, isNot(contains('requestPermission')));
    });

    test('without it: to system settings, back off and 「未授权」 if refused', () async {
      final native = FakeOverlayNative();
      final (c, overlay) = await controller(native);
      await overlay.turnOn();
      expect(native.methods, containsAllInOrder(['setEnabled', 'permissionStatus', 'requestPermission']));
      // Back from settings, still denied: the switch goes back off and the row says 未授权.
      await overlay.refresh();
      final s = c.read(petOverlayProvider);
      expect(s.enabled, isFalse);
      expect(s.refused, isTrue);
      expect(native.enabled, isFalse);
      // Granted on the next try.
      await overlay.turnOn();
      native.permission = 'granted';
      await overlay.refresh();
      expect(c.read(petOverlayProvider).working, isTrue);
      expect(c.read(petOverlayProvider).refused, isFalse);
    });

    test('vivo-style block goes to the app page, not the system list', () async {
      final native = FakeOverlayNative(permission: 'blocked');
      final (_, overlay) = await controller(native);
      await overlay.turnOn();
      expect(native.methods, contains('openAppDetails'));
      expect(native.methods, isNot(contains('requestPermission')));
    });

    test('settings that cannot open count as refused', () async {
      final native = FakeOverlayNative(opens: false);
      final (c, overlay) = await controller(native);
      await overlay.turnOn();
      expect(c.read(petOverlayProvider).enabled, isFalse);
      expect(c.read(petOverlayProvider).refused, isTrue);
    });

    test('一直显示 and 恢复 go through', () async {
      final native = FakeOverlayNative(permission: 'granted', enabled: true, snoozed: true);
      final (c, overlay) = await controller(native);
      await overlay.setAlwaysShow(true);
      expect(c.read(petOverlayProvider).alwaysShow, isTrue);
      await overlay.unsnooze();
      expect(c.read(petOverlayProvider).snoozed, isFalse);
    });

    test('native changes land in the provider', () async {
      final native = FakeOverlayNative(permission: 'granted', enabled: true);
      final (c, _) = await controller(native);
      native.snoozed = true;
      await native.emitStatus();
      await pumpEventQueue();
      expect(c.read(petOverlayProvider).snoozed, isTrue);
    });
  });

  group('PetOverlayStatus six-key clip contract', () {
    test('six strict keys yield hasClipStatusFields and full field values', () {
      final native = FakeOverlayNative(
        statusVersion: 7,
        windowEpoch: 2,
        activeClipToken: 'ov-1-1',
        clipClockRunning: true,
        companionRendering: false,
        windowAttached: true,
      );
      final status = PetOverlayStatus.fromMap(native.status);
      expect(status.hasClipStatusFields, isTrue);
      expect(status.statusVersion, 7);
      expect(status.windowEpoch, 2);
      expect(status.activeClipToken, 'ov-1-1');
      expect(status.clipClockRunning, isTrue);
      expect(status.companionRendering, isFalse);
      expect(status.windowAttached, isTrue);
      expect(status.copyWith(refused: true).hasClipStatusFields, isTrue);
      expect(status.copyWith(refused: true).activeClipToken, 'ov-1-1');
      expect(status.copyWith(refused: true).hashCode, isA<int>());
    });

    test('activeClipToken null with the key present is still a full contract', () {
      final native = FakeOverlayNative(activeClipToken: null, windowAttached: true);
      expect(native.status.containsKey('activeClipToken'), isTrue);
      final status = PetOverlayStatus.fromMap(native.status);
      expect(status.hasClipStatusFields, isTrue);
      expect(status.activeClipToken, isNull);
    });

    test('each missing key makes hasClipStatusFields false (P20)', () {
      const keys = [
        'statusVersion',
        'windowEpoch',
        'activeClipToken',
        'clipClockRunning',
        'companionRendering',
        'windowAttached',
      ];
      for (final key in keys) {
        final native = FakeOverlayNative(activeClipToken: 'ov-1-1', windowAttached: true);
        native.omitStatusKeys.add(key);
        expect(PetOverlayStatus.fromMap(native.status).hasClipStatusFields, isFalse, reason: 'missing $key');
      }
    });

    test('strict types and numeric bounds are required for all six keys', () {
      final badValues = <String, List<Object?>>{
        'statusVersion': [-1, clipCounterMax + 1, 1.5, '1', null],
        'windowEpoch': [-1, clipCounterMax + 1, 1.5, '1', null],
        'activeClipToken': [1, true, <String, Object?>{}],
        'clipClockRunning': [1, 'true', null],
        'companionRendering': [0, 'false', null],
        'windowAttached': [1, 'true', null],
      };
      for (final entry in badValues.entries) {
        for (final value in entry.value) {
          final native = FakeOverlayNative(activeClipToken: 'ov-1-1', windowAttached: true);
          native.statusPatch[entry.key] = value;
          expect(PetOverlayStatus.fromMap(native.status).hasClipStatusFields, isFalse, reason: '${entry.key} = $value');
        }
      }
    });

    test('terminal MAX counters still parse as a valid six-key contract (P28)', () {
      final native = FakeOverlayNative(
        statusVersion: clipCounterMax,
        windowEpoch: clipCounterMax,
        activeClipToken: null,
        clipClockRunning: false,
        companionRendering: false,
        windowAttached: false,
      );
      final status = PetOverlayStatus.fromMap(native.status);
      expect(status.hasClipStatusFields, isTrue);
      expect(status.statusVersion, clipCounterMax);
      expect(status.windowEpoch, clipCounterMax);
    });

    test('a legacy status map without the six keys still reads its old fields', () {
      final status = PetOverlayStatus.fromMap(const {
        'enabled': true,
        'permission': 'granted',
        'userPaused': true,
        'showing': true,
        'windowAttached': true,
        'companionRendering': true,
      });
      expect(status.hasClipStatusFields, isFalse);
      expect(status.enabled, isTrue);
      expect(status.paused, isTrue);
      expect(status.showing, isTrue);
      expect(status.windowAttached, isTrue);
      expect(status.companionRendering, isTrue);
      expect(status.statusVersion, 0);
      expect(status.activeClipToken, isNull);
    });

    test('status equality includes the six clip fields', () {
      final a = PetOverlayStatus.fromMap(FakeOverlayNative(statusVersion: 1).status);
      final b = PetOverlayStatus.fromMap(FakeOverlayNative(statusVersion: 2).status);
      expect(a == b, isFalse);
      final c = PetOverlayStatus.fromMap(FakeOverlayNative(statusVersion: 1).status);
      expect(a == c, isTrue);
      expect(a.hashCode, c.hashCode);
    });
  });

  group('PetOverlayChannel clip protocol dispatch', () {
    test('requestClip valid payload reaches the handler and returns exact grant keys (P01/P02)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      ClipRequestMessage? seen;
      channel.setClipRequestHandler((request) async {
        seen = request;
        return ClipGrant(ClipIdentity.tryCreate('ov-1-1', 2)!);
      });
      final reply = await native.emitRequestClip(const {
        'requestId': 1,
        'kind': 'tapLeft',
        'animation': 'react-left',
        'durationMs': 2000,
      });
      expect(reply, {'accept': true, 'clipToken': 'ov-1-1', 'runGeneration': 2});
      expect((reply as Map).keys.toList(), ['accept', 'clipToken', 'runGeneration']);
      final valid = seen as ClipRequestValid;
      expect(valid.requestId, 1);
      expect(valid.kind, ClipRequestKind.tapLeft);
      expect(valid.animation, 'react-left');
      expect(valid.durationMs, 2000);
      channel.setClipRequestHandler(null);
    });

    test('requestClip accepts tapRight and boundary values (P02/P27)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      final seen = <ClipRequestMessage>[];
      channel.setClipRequestHandler((request) async {
        seen.add(request);
        return const ClipReject();
      });
      await native.emitRequestClip(const {
        'requestId': clipCounterMax,
        'kind': 'tapRight',
        'animation': 'react-right',
        'durationMs': 600000,
      });
      final valid = seen.single as ClipRequestValid;
      expect(valid.requestId, clipCounterMax);
      expect(valid.kind, ClipRequestKind.tapRight);
      expect(valid.animation, 'react-right');
      expect(valid.durationMs, 600000);
      channel.setClipRequestHandler(null);
    });

    test('requestClip malformed with a new id preserves the provable requestId (P03–P06)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      final seen = <ClipRequestMessage>[];
      channel.setClipRequestHandler((request) async {
        seen.add(request);
        return const ClipReject();
      });
      const payloads = <Map<String, Object?>>[
        {'requestId': 3, 'kind': 'tickle', 'animation': 'react-left', 'durationMs': 2000},
        {'requestId': 3, 'kind': 'tapLeft', 'durationMs': 2000},
        {'requestId': 3, 'kind': 'tapLeft', 'animation': 'react-left', 'durationMs': 2000, 'extra': 1},
        {'requestId': 3, 'kind': 'tapLeft', 'animation': 'react-left', 'durationMs': 3.5},
      ];
      for (final payload in payloads) {
        await native.emitRequestClip(payload);
      }
      expect(seen, hasLength(payloads.length));
      for (final message in seen) {
        expect(message, isA<ClipRequestMalformed>());
        expect(message.requestId, 3);
        expect(message.raw, isA<Map>());
      }
      channel.setClipRequestHandler(null);
    });

    test('requestClip with an unprovable id keeps requestId null (P09/P31)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      final seen = <ClipRequestMessage>[];
      channel.setClipRequestHandler((request) async {
        seen.add(request);
        return const ClipReject();
      });
      for (final payload in <Object?>[
        {'requestId': 0, 'kind': 'tapLeft', 'animation': 'react-left', 'durationMs': 2000},
        {'requestId': -1, 'kind': 'tapLeft', 'animation': 'react-left', 'durationMs': 2000},
        {'requestId': '1', 'kind': 'tapLeft', 'animation': 'react-left', 'durationMs': 2000},
        {'kind': 'tapLeft', 'animation': 'react-left', 'durationMs': 2000},
        'not a map',
      ]) {
        await native.emitRequestClip(payload);
      }
      expect(seen, hasLength(5));
      for (final message in seen) {
        expect(message, isA<ClipRequestMalformed>());
        expect(message.requestId, isNull);
      }
      channel.setClipRequestHandler(null);
    });

    test('requestClip accepts old ids as parseable messages (P10/P11/P26)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      final seen = <ClipRequestMessage>[];
      channel.setClipRequestHandler((request) async {
        seen.add(request);
        return const ClipReject();
      });
      for (final id in [1, 2]) {
        await native.emitRequestClip({
          'requestId': id,
          'kind': 'tapLeft',
          'animation': 'react-left',
          'durationMs': 2000,
        });
      }
      expect(seen.map((m) => m.requestId), [1, 2]);
      expect(seen.every((m) => m is ClipRequestValid), isTrue);
      channel.setClipRequestHandler(null);
    });

    test('requestClip shape check leaves pack ownership to S5 (P07/P08)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      final seen = <ClipRequestMessage>[];
      channel.setClipRequestHandler((request) async {
        seen.add(request);
        return const ClipReject();
      });
      await native.emitRequestClip(const {
        'requestId': 4,
        'kind': 'tapLeft',
        'animation': 'unknown-anim',
        'durationMs': 1999,
      });
      final valid = seen.single as ClipRequestValid;
      expect(valid.animation, 'unknown-anim');
      expect(valid.durationMs, 1999);
      channel.setClipRequestHandler(null);
    });

    test('requestClip rejects blank/over-long animation and bad durations as malformed', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      final seen = <ClipRequestMessage>[];
      channel.setClipRequestHandler((request) async {
        seen.add(request);
        return const ClipReject();
      });
      await native.emitRequestClip({'requestId': 5, 'kind': 'tapLeft', 'animation': ' ', 'durationMs': 2000});
      await native.emitRequestClip({'requestId': 6, 'kind': 'tapLeft', 'animation': 'x' * 129, 'durationMs': 2000});
      for (final duration in <Object?>[0, -1, '2000', 2.5, 600001]) {
        await native.emitRequestClip({
          'requestId': 7,
          'kind': 'tapLeft',
          'animation': 'react-left',
          'durationMs': duration,
        });
      }
      expect(seen, hasLength(7));
      expect(seen.every((m) => m is ClipRequestMalformed), isTrue);
      expect(seen.every((m) => m.requestId != null), isTrue);
      channel.setClipRequestHandler(null);
    });

    test('requestClip without a handler answers {accept:false} as success (T18)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      channel.setClipRequestHandler(null);
      final reply = await native.emitRequestClip(const {
        'requestId': 1,
        'kind': 'tapLeft',
        'animation': 'react-left',
        'durationMs': 2000,
      });
      expect(reply, {'accept': false});
      expect((reply as Map).length, 1);
    });

    test('requestClip propagates PlatformException from the handler unchanged (P22)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      channel.setClipRequestHandler((request) async {
        throw PlatformException(code: 'invalid_clip_request');
      });
      await expectLater(
        native.emitRequestClip(const {
          'requestId': 1,
          'kind': 'tapLeft',
          'animation': 'react-left',
          'durationMs': 2000,
        }),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'invalid_clip_request')),
      );
      channel.setClipRequestHandler(null);
    });

    test('requestClip wraps an unknown handler failure as clip_request_failed (T19)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      channel.setClipRequestHandler((request) async => throw StateError('boom'));
      await expectLater(
        native.emitRequestClip(const {
          'requestId': 1,
          'kind': 'tapLeft',
          'animation': 'react-left',
          'durationMs': 2000,
        }),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'clip_request_failed')),
      );
      channel.setClipRequestHandler(null);
    });

    test('grant and reject serialise to exact key sets (P12/P13/P14)', () {
      final identity = ClipIdentity.tryCreate('ov-1-1', 2)!;
      final grant = ClipGrant(identity).toMap();
      expect(grant, {'accept': true, 'clipToken': 'ov-1-1', 'runGeneration': 2});
      expect(grant.keys.toList(), ['accept', 'clipToken', 'runGeneration']);
      expect(const ClipReject().toMap(), {'accept': false});
      expect(const ClipReject().toMap().keys.toList(), ['accept']);
      expect(ClipGrant.tryCreate(' ', 2), isNull);
      expect(ClipGrant.tryCreate('ov-1-1', 0), isNull);
      expect(ClipGrant.tryCreate('ov-1-1', 2.5), isNull);
      expect(ClipGrant.tryCreate('ov-1-1', 2)!.toMap(), grant);
    });

    test('onClipDone valid reaches the stream and answers success (P18)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      final events = <ClipDone>[];
      final sub = channel.clipDoneEvents.listen(events.add);
      final reply = await native.emitClipDone(const {'clipToken': 'ov-1-1', 'runGeneration': 2, 'reason': 'natural'});
      await pumpEventQueue();
      expect(reply, isNull);
      expect(events, hasLength(1));
      expect(events.single.clipToken, 'ov-1-1');
      expect(events.single.runGeneration, 2);
      expect(events.single.reason, ClipDoneReason.natural);
      await sub.cancel();
    });

    test('onClipDone malformed answers an error envelope and emits nothing (P19)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      final events = <ClipDone>[];
      final sub = channel.clipDoneEvents.listen(events.add);
      await expectLater(
        native.emitClipDone(const {'clipToken': ' ', 'runGeneration': 2, 'reason': 'natural'}),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'invalid_clip_done')),
      );
      await pumpEventQueue();
      expect(events, isEmpty);
      await sub.cancel();
    });

    test('onClipRequestSettled valid reaches the handler (P15/P16)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      final seen = <ClipSettled>[];
      channel.setClipSettledHandler((settled) async => seen.add(settled));
      expect(await native.emitSettled(const {'requestId': 1, 'outcome': 'started'}), isNull);
      expect(await native.emitSettled(const {'requestId': 2, 'outcome': 'fallback'}), isNull);
      expect(seen.map((s) => s.requestId), [1, 2]);
      expect(seen.map((s) => s.outcome), [ClipSettledOutcome.started, ClipSettledOutcome.fallback]);
      channel.setClipSettledHandler(null);
    });

    test('onClipRequestSettled malformed answers invalid_clip_settled and calls nobody (P17)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      var calls = 0;
      channel.setClipSettledHandler((settled) async => calls++);
      for (final payload in <Object?>[
        {'requestId': 1, 'outcome': 'ok'},
        {'requestId': 0, 'outcome': 'started'},
        {'requestId': 1},
        {'requestId': 1, 'outcome': 'started', 'extra': 1},
        'not a map',
      ]) {
        await expectLater(
          native.emitSettled(payload),
          throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'invalid_clip_settled')),
        );
      }
      expect(calls, 0);
      channel.setClipSettledHandler(null);
    });

    test('the three clip methods never reach the ordinary actions handler (T28)', () async {
      final native = FakeOverlayNative()..install();
      final channel = PetOverlayChannel();
      final actions = <String>[];
      channel.setActionHandler((call) async {
        actions.add(call.method);
        return null;
      });
      channel.setClipRequestHandler((request) async => const ClipReject());
      channel.setClipSettledHandler((settled) async {});
      final sub = channel.clipDoneEvents.listen((_) {});
      await native.emitClipDone(const {'clipToken': 'ov-1-1', 'runGeneration': 2, 'reason': 'natural'});
      await native.emitRequestClip(const {
        'requestId': 1,
        'kind': 'tapLeft',
        'animation': 'react-left',
        'durationMs': 2000,
      });
      await native.emitSettled(const {'requestId': 1, 'outcome': 'started'});
      expect(actions, isEmpty);
      channel.setActionHandler(null);
      channel.setClipRequestHandler(null);
      channel.setClipSettledHandler(null);
      await sub.cancel();
    });

    test('a channel that never listened answers nothing (T18)', () async {
      FakeOverlayNative.channel.setMethodCallHandler(null);
      final native = FakeOverlayNative()..install();
      final reply = await native.emitClipDone(const {'clipToken': 'ov-1-1', 'runGeneration': 2, 'reason': 'natural'});
      expect(identical(reply, FakeOverlayNative.noReply), isTrue);
    });
  });

  group('PetOverlayChannel.statusWithTimeout', () {
    test('returns the parsed status with the six-key fields', () async {
      final native = FakeOverlayNative(
        statusVersion: 3,
        windowEpoch: 1,
        activeClipToken: 'ov-1-1',
        clipClockRunning: true,
        windowAttached: true,
      )..install();
      final status = await PetOverlayChannel().statusWithTimeout();
      expect(status.native, isTrue);
      expect(status.hasClipStatusFields, isTrue);
      expect(status.statusVersion, 3);
      expect(status.activeClipToken, 'ov-1-1');
      expect(native.methods, ['status']);
    });

    test('default timeout is 500ms and resolves to unavailable without throwing', () async {
      final native = FakeOverlayNative()..install();
      final gate = Completer<void>();
      native.statusCompleter = gate;
      final channel = PetOverlayChannel();
      expect(statusQueryTimeout, const Duration(milliseconds: 500));
      final watch = Stopwatch()..start();
      final status = await channel.statusWithTimeout();
      watch.stop();
      expect(status.native, isFalse);
      expect(status.hasClipStatusFields, isFalse);
      expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(400));
      expect(watch.elapsedMilliseconds, lessThan(2000));
      gate.complete();
      await pumpEventQueue();
    });

    test('custom timeout resolves to unavailable without throwing', () async {
      final native = FakeOverlayNative()..install();
      native.statusHangs = true;
      final status = await PetOverlayChannel().statusWithTimeout(timeout: const Duration(milliseconds: 20));
      expect(status.native, isFalse);
      expect(status.hasClipStatusFields, isFalse);
    });

    test('PlatformException and a missing native side resolve to unavailable', () async {
      final native = FakeOverlayNative();
      native.statusError = PlatformException(code: 'boom');
      native.install();
      final failed = await PetOverlayChannel().statusWithTimeout();
      expect(failed.native, isFalse);

      removeOverlayNative();
      final missing = await PetOverlayChannel().statusWithTimeout();
      expect(missing.native, isFalse);
    });

    test('non-map status payloads resolve to unavailable', () async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(FakeOverlayNative.channel, (call) async => 'not a map');
      addTearDown(() => messenger.setMockMethodCallHandler(FakeOverlayNative.channel, null));
      final status = await PetOverlayChannel().statusWithTimeout();
      expect(status.native, isFalse);
    });

    test('R1: a caller timeout keeps the underlying request in the slot', () async {
      final native = FakeOverlayNative(activeClipToken: 'ov-1-1', windowAttached: true);
      final gate = Completer<void>();
      native.statusCompleter = gate;
      native.install();
      final channel = PetOverlayChannel();

      final first = await channel.statusWithTimeout(timeout: const Duration(milliseconds: 20));
      expect(first.native, isFalse);

      final second = channel.statusWithTimeout(timeout: const Duration(seconds: 5));
      await pumpEventQueue();
      final statusCalls = native.methods.where((m) => m == 'status').length;

      gate.complete();
      final result = await second;
      expect(result.hasClipStatusFields, isTrue);
      expect(statusCalls, 1, reason: 'the timed-out caller must not release the in-flight slot');
    });

    test('R2: after the underlying request finishes a new query starts', () async {
      final native = FakeOverlayNative(statusVersion: 1, activeClipToken: 'ov-1-1', windowAttached: true);
      final gate = Completer<void>();
      native.statusCompleter = gate;
      native.install();
      final channel = PetOverlayChannel();

      final first = channel.statusWithTimeout();
      await pumpEventQueue();
      expect(native.methods.where((m) => m == 'status').length, 1);
      gate.complete();
      final firstStatus = await first;
      expect(firstStatus.statusVersion, 1);

      native.statusCompleter = null;
      native.statusVersion = 2;
      final second = await channel.statusWithTimeout();
      expect(second.statusVersion, 2);
      expect(native.methods.where((m) => m == 'status').length, 2);
    });

    test('R3: concurrent callers share one native request and all receive the result', () async {
      final native = FakeOverlayNative(statusVersion: 4, activeClipToken: 'ov-1-1', windowAttached: true);
      final gate = Completer<void>();
      native.statusCompleter = gate;
      native.install();
      final channel = PetOverlayChannel();

      final first = channel.statusWithTimeout(timeout: const Duration(seconds: 5));
      final second = channel.statusWithTimeout(timeout: const Duration(seconds: 5));
      final third = channel.statusWithTimeout(timeout: const Duration(seconds: 5));
      await pumpEventQueue();
      expect(native.methods.where((m) => m == 'status').length, 1);

      gate.complete();
      final results = await Future.wait([first, second, third]);
      expect(results.every((s) => s.hasClipStatusFields && s.statusVersion == 4), isTrue);
      expect(native.methods.where((m) => m == 'status').length, 1);
    });

    test('R4: an underlying PlatformException releases the slot', () async {
      final native = FakeOverlayNative(statusVersion: 1, windowAttached: true);
      native.statusError = PlatformException(code: 'boom');
      native.install();
      final channel = PetOverlayChannel();

      final failed = await channel.statusWithTimeout();
      expect(failed.native, isFalse);
      expect(native.methods.where((m) => m == 'status').length, 1);

      native.statusError = null;
      final recovered = await channel.statusWithTimeout();
      expect(recovered.hasClipStatusFields, isTrue);
      expect(native.methods.where((m) => m == 'status').length, 2);
    });

    test('R4: a missing native side and non-map results settle and release the slot', () async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var calls = 0;
      messenger.setMockMethodCallHandler(FakeOverlayNative.channel, (call) async {
        calls++;
        if (calls == 1) throw MissingPluginException(call.method);
        if (calls == 2) return 'not a map';
        return {
          'platform': 'android',
          'enabled': true,
          'permission': 'granted',
          'statusVersion': 1,
          'windowEpoch': 0,
          'activeClipToken': null,
          'clipClockRunning': false,
          'companionRendering': false,
          'windowAttached': true,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(FakeOverlayNative.channel, null));
      final channel = PetOverlayChannel();

      expect((await channel.statusWithTimeout()).native, isFalse);
      expect((await channel.statusWithTimeout()).native, isFalse);
      final recovered = await channel.statusWithTimeout();
      expect(recovered.hasClipStatusFields, isTrue);
      expect(calls, 3);
    });

    test('R5: a late underlying result does not pollute a later query', () async {
      final native = FakeOverlayNative(statusVersion: 1, activeClipToken: 'ov-1-1', windowAttached: true);
      final gate = Completer<void>();
      native.statusCompleter = gate;
      native.install();
      final channel = PetOverlayChannel();

      final timedOut = await channel.statusWithTimeout(timeout: const Duration(milliseconds: 20));
      expect(timedOut.native, isFalse);
      expect(native.methods.where((m) => m == 'status').length, 1);

      gate.complete();
      await pumpEventQueue();
      native.statusCompleter = null;
      native.statusVersion = 2;
      final fresh = await channel.statusWithTimeout();
      expect(fresh.statusVersion, 2);
      expect(timedOut.native, isFalse);
      expect(native.methods.where((m) => m == 'status').length, 2);
    });

    test('R6: repeated caller timeouts keep one request; completing it allows recovery', () async {
      final native = FakeOverlayNative(statusVersion: 5, activeClipToken: 'ov-1-1', windowAttached: true);
      final gate = Completer<void>();
      native.statusCompleter = gate;
      native.install();
      final channel = PetOverlayChannel();

      for (var i = 0; i < 3; i++) {
        final status = await channel.statusWithTimeout(timeout: const Duration(milliseconds: 15));
        expect(status.native, isFalse);
      }
      expect(native.methods.where((m) => m == 'status').length, 1);

      gate.complete();
      await pumpEventQueue();
      native.statusCompleter = null;
      final recovered = await channel.statusWithTimeout();
      expect(recovered.statusVersion, 5);
      expect(native.methods.where((m) => m == 'status').length, 2);
    });

    test('R7: callers have independent deadlines on one shared request', () async {
      final native = FakeOverlayNative(statusVersion: 6, activeClipToken: 'ov-1-1', windowAttached: true);
      final gate = Completer<void>();
      native.statusCompleter = gate;
      native.install();
      final channel = PetOverlayChannel();

      final short = channel.statusWithTimeout(timeout: const Duration(milliseconds: 20));
      final long = channel.statusWithTimeout(timeout: const Duration(seconds: 5));
      final shortStatus = await short;
      expect(shortStatus.native, isFalse);
      expect(native.methods.where((m) => m == 'status').length, 1);

      gate.complete();
      final longStatus = await long;
      expect(longStatus.hasClipStatusFields, isTrue);
      expect(longStatus.statusVersion, 6);
      expect(native.methods.where((m) => m == 'status').length, 1);
    });

    test('R8: a permanently hanging request stays shared across timed-out callers', () async {
      final native = FakeOverlayNative()..install();
      native.statusHangs = true;
      final channel = PetOverlayChannel();

      for (var i = 0; i < 3; i++) {
        final status = await channel.statusWithTimeout(timeout: const Duration(milliseconds: 15));
        expect(status.native, isFalse);
      }
      expect(native.methods.where((m) => m == 'status').length, 1);

      final later = await channel.statusWithTimeout(timeout: const Duration(milliseconds: 15));
      expect(later.native, isFalse);
      expect(native.methods.where((m) => m == 'status').length, 1);
    });
  });

  group('S9 PetOverlayTimeoutRunner contract', () {
    test('raw success before timeout wins and cancels its timer', () async {
      final source = Completer<int>();
      late _ZoneTimer timer;
      final future = runZoned(
        () => petOverlayRunWithTimeout(source.future, const Duration(seconds: 1), () => 0),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            timer = _ZoneTimer(callback);
            return timer;
          },
        ),
      );
      source.complete(5);
      expect(await future, 5);
      expect(timer.cancelled, isTrue);
      expect(timer.fired, isFalse);
    });

    test('raw error before timeout is observed without unhandled error', () async {
      final source = Completer<int>();
      final future = runZoned(
        () => petOverlayRunWithTimeout(source.future, const Duration(seconds: 1), () => 0),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) => _ZoneTimer(callback),
        ),
      );
      source.completeError(StateError('raw boom'));
      await expectLater(future, throwsA(isA<StateError>()));
    });

    test('timeout callback returns its value when raw never settles', () async {
      final source = Completer<int>();
      late _ZoneTimer timer;
      final future = runZoned(
        () => petOverlayRunWithTimeout(source.future, const Duration(seconds: 1), () => 42),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            timer = _ZoneTimer(callback);
            return timer;
          },
        ),
      );
      timer.fire();
      expect(await future, 42);
    });

    test('onTimeout throw completes returned Future with that error, no sync escape', () async {
      final source = Completer<int>();
      late _ZoneTimer timer;
      final future = runZoned(
        () =>
            petOverlayRunWithTimeout(source.future, const Duration(seconds: 1), () => throw StateError('timeout boom')),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            timer = _ZoneTimer(callback);
            return timer;
          },
        ),
      );
      timer.fire();
      await expectLater(future, throwsA(isA<StateError>()));
    });

    test('late raw success after timeout is observed and discarded', () async {
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final source = Completer<int>();
        late _ZoneTimer timer;
        final future = runZoned(
          () => petOverlayRunWithTimeout(source.future, const Duration(seconds: 1), () => 7),
          zoneSpecification: ZoneSpecification(
            createTimer: (self, parent, zone, duration, callback) {
              timer = _ZoneTimer(callback);
              return timer;
            },
          ),
        );
        timer.fire();
        expect(await future, 7);
        source.complete(99);
        await pumpEventQueue();
      }, (Object error, StackTrace stack) => errors.add(error));
      expect(errors, isEmpty);
    });

    test('late raw error after timeout is observed and discarded', () async {
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final source = Completer<int>();
        late _ZoneTimer timer;
        final future = runZoned(
          () => petOverlayRunWithTimeout(source.future, const Duration(seconds: 1), () => 8),
          zoneSpecification: ZoneSpecification(
            createTimer: (self, parent, zone, duration, callback) {
              timer = _ZoneTimer(callback);
              return timer;
            },
          ),
        );
        timer.fire();
        expect(await future, 8);
        source.completeError(StateError('late raw error'));
        await pumpEventQueue();
      }, (Object error, StackTrace stack) => errors.add(error));
      expect(errors, isEmpty);
    });

    test('timer cancel success is clean and cancel throw records timer_cancel_failed', () async {
      final diagnostics = <String>[];
      late _ZoneTimer timer;
      final ok = runZoned(
        () => petOverlayRunWithTimeout(Future<int>.value(1), const Duration(seconds: 1), () => 0),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            timer = _ZoneTimer(callback);
            return timer;
          },
        ),
      );
      expect(await ok, 1);
      expect(timer.cancelled, isTrue);
      expect(diagnostics, isEmpty);

      final throwing = runZoned(
        () => petOverlayRunWithTimeout(
          Future<int>.value(2),
          const Duration(seconds: 1),
          () => 0,
          onDiagnostic: diagnostics.add,
        ),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) => _ZoneTimer(callback, cancelThrows: true),
        ),
      );
      expect(await throwing, 2);
      expect(diagnostics, contains('timer_cancel_failed'));
    });

    test('Timer creation throw + onTimeout returning a value completes normally', () async {
      final future = runZoned(
        () => petOverlayRunWithTimeout(Completer<int>().future, const Duration(seconds: 1), () => 77),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) => throw StateError('timer create failed'),
        ),
      );
      expect(await future, 77);
    });

    test('Timer creation throw + onTimeout throw completes future with error', () async {
      final future = runZoned(
        () => petOverlayRunWithTimeout(
          Completer<int>().future,
          const Duration(seconds: 1),
          () => throw ArgumentError('timeout failed too'),
        ),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) => throw StateError('timer create failed'),
        ),
      );
      await expectLater(future, throwsA(isA<ArgumentError>()));
    });

    test('Channel exposes hasInFlightRawQuery and timeout does not clear raw slot', () async {
      final native = FakeOverlayNative(windowAttached: true);
      final gate = Completer<void>();
      native.statusGateQueue.add(gate);
      native.install();
      final channel = PetOverlayChannel();
      expect(channel.hasInFlightRawQuery, isFalse);
      final timedOut = await channel.statusWithTimeout(timeout: const Duration(milliseconds: 15));
      expect(timedOut.native, isFalse);
      expect(channel.hasInFlightRawQuery, isTrue);
      gate.complete();
      await pumpEventQueue();
      expect(channel.hasInFlightRawQuery, isFalse);
    });
  });
}

class _ZoneTimer implements Timer {
  _ZoneTimer(this._callback, {this.cancelThrows = false});

  final void Function() _callback;
  final bool cancelThrows;
  bool cancelled = false;
  bool fired = false;
  bool _active = true;

  void fire() {
    if (!_active || fired) return;
    fired = true;
    _active = false;
    _callback();
  }

  @override
  void cancel() {
    if (cancelThrows) throw StateError('injected cancel failure');
    cancelled = true;
    _active = false;
  }

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}
