// A stand-in for android/.../pet/PetOverlayPlugin.kt on `dsh/pet_overlay`.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeOverlayNative {
  FakeOverlayNative({
    this.platform = 'android',
    this.permission = 'denied',
    this.enabled = false,
    this.alwaysShow = false,
    this.snoozed = false,
    this.paused = false,
    this.locked = false,
    this.sdk = 35,
    this.manufacturer = 'vivo',
    this.opens = true,
    this.companionFallback = false,
    this.statusVersion = 0,
    this.windowEpoch = 0,
    this.activeClipToken,
    this.clipClockRunning = false,
    this.companionRendering = false,
    this.windowAttached = false,
  });

  static const channel = MethodChannel('dsh/pet_overlay');

  /// Sentinel returned when the Dart side answered nothing (no handler).
  static const Object noReply = Object();

  final String platform;
  String permission;
  bool enabled;
  bool alwaysShow;
  bool snoozed;
  bool paused;
  bool locked;
  int sdk;
  String manufacturer;

  /// What requestPermission / openAppDetails answer (the settings page opened).
  bool opens;

  /// The companion gave up and the pixel pet is filling in.
  bool companionFallback;

  /// Six-key clip status contract fields.
  int statusVersion;
  int windowEpoch;
  String? activeClipToken;
  bool clipClockRunning;
  bool companionRendering;
  bool windowAttached;

  /// `status` never answers when true.
  bool statusHangs = false;

  /// `status` throws this error when set.
  PlatformException? statusError;

  /// When set, `status` waits for this completer before answering.
  Completer<void>? statusCompleter;

  /// One gate per upcoming `status` request (consumed FIFO before statusCompleter).
  final List<Completer<void>> statusGateQueue = <Completer<void>>[];

  /// Keys removed from the status map (simulates an old native side).
  final Set<String> omitStatusKeys = {};

  /// Raw overrides applied after the standard map (simulates type errors).
  final Map<String, Object?> statusPatch = {};

  final calls = <MethodCall>[];

  List<String> get methods => [for (final c in calls) c.method];

  Map<String, Object?> get status {
    final map = <String, Object?>{
      'platform': platform,
      'enabled': enabled,
      'alwaysShow': alwaysShow,
      'permission': permission,
      'canDraw': permission == 'granted' || permission == 'blocked',
      'accessibility': permission == 'accessibility',
      'snoozed': snoozed,
      'userPaused': paused,
      'positionLocked': locked,
      'showing': false,
      'sdk': sdk,
      'manufacturer': manufacturer,
      if (companionFallback) 'companionFallback': true,
      'statusVersion': statusVersion,
      'windowEpoch': windowEpoch,
      'activeClipToken': activeClipToken,
      'clipClockRunning': clipClockRunning,
      'companionRendering': companionRendering,
      'windowAttached': windowAttached,
    };
    for (final key in omitStatusKeys) {
      map.remove(key);
    }
    map.addAll(statusPatch);
    return map;
  }

  TestDefaultBinaryMessenger get _messenger => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void install() {
    _messenger.setMockMethodCallHandler(channel, _handle);
    addTearDown(() => _messenger.setMockMethodCallHandler(channel, null));
  }

  Future<Object?> _handle(MethodCall call) async {
    calls.add(call);
    final args = call.arguments is Map ? call.arguments as Map : const {};
    switch (call.method) {
      case 'push' || 'reloadPack':
        return null;
      case 'setEnabled':
        enabled = args['enabled'] == true;
        return status;
      case 'setAlwaysShow':
        alwaysShow = args['on'] == true;
        return status;
      case 'unsnooze':
        snoozed = false;
        return status;
      case 'setPaused':
        paused = args['on'] == true;
        return status;
      case 'setPositionLocked':
        locked = args['on'] == true;
        return status;
      case 'status':
        if (statusGateQueue.isNotEmpty) {
          await statusGateQueue.removeAt(0).future;
        }
        if (statusError != null) throw statusError!;
        if (statusHangs) return Completer<Object?>().future;
        if (statusCompleter != null) await statusCompleter!.future;
        return status;
      case 'permissionStatus':
        return status;
      case 'configureCompanion':
        return status;
      case 'requestPermission' || 'openAppDetails':
        return opens;
    }
    throw MissingPluginException(call.method);
  }

  /// A status event from the native side (the pet's menu, a permission found out).
  Future<void> emitStatus() => _messenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMethodCall(MethodCall('status', status)),
    (_) {},
  );

  /// 「宠物设置」 tapped in the floating pet's menu.
  Future<void> emitOpenSettings() => _messenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMethodCall(const MethodCall('openSettings')),
    (_) {},
  );

  /// Delivers a native→Dart call and decodes the reply: the success payload,
  /// [noReply] when nothing answered, or throws `PlatformException` for an
  /// error envelope.
  Future<Object?> _callFromNative(String method, Object? arguments) async {
    final completer = Completer<Object?>();
    await _messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method, arguments)),
      (data) {
        if (data == null) {
          if (!completer.isCompleted) completer.complete(noReply);
          return;
        }
        try {
          completer.complete(channel.codec.decodeEnvelope(data));
        } on PlatformException catch (error, stack) {
          completer.completeError(error, stack);
        }
      },
    );
    return completer.future;
  }

  /// `onClipDone` from native.
  Future<Object?> emitClipDone(Object? payload) => _callFromNative('onClipDone', payload);

  /// `requestClip` from native; resolves to the decoded success envelope or
  /// throws `PlatformException` for an error envelope.
  Future<Object?> emitRequestClip(Object? payload) => _callFromNative('requestClip', payload);

  /// `onClipRequestSettled` from native.
  Future<Object?> emitSettled(Object? payload) => _callFromNative('onClipRequestSettled', payload);
}

/// No native side at all (desktop, plain widget tests).
void removeOverlayNative() {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(FakeOverlayNative.channel, (call) async => throw MissingPluginException(call.method));
  addTearDown(() => m.setMockMethodCallHandler(FakeOverlayNative.channel, null));
}
