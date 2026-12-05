// Application-level wiring for the mascot runtime (M2-1 §4.1).
//
// Deliberately a plain `Provider` (NOT autoDispose), the same shape as
// `petOverlayBridgeProvider`: whatever keeps the overlay fed keeps the mascot
// runtime alive, so rebuilding a page can never spawn a second behaviour brain.
// Mounting this in the shell is a later sub-stage (lifecycle unification); this
// step only proves instance stability with provider tests.

import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'mascot_runtime.dart';
import 'mascot_world.dart';

/// Compile-time opt-in for the duo (`--dart-define=mascotDuo=true`).
const bool _mascotDuoBuildFlag = bool.fromEnvironment('mascotDuo', defaultValue: false);

/// D1: the duo is OFF unless a debug build explicitly opts in.
///
/// Two independent gates, both required (v24.22 §6, Stage sub-stage):
///   * [kDebugMode] — a release build is **always** false, no matter what the
///     define says;
///   * [_mascotDuoBuildFlag] — even a debug build keeps the old single-pet path
///     unless someone asked for the duo on the command line.
///
/// So the placeholder duo renderer can never be on in production by default.
final mascotDuoEnabledProvider = Provider<bool>((ref) => kDebugMode && _mascotDuoBuildFlag);

/// The fixed logical world every surface maps from (audit §5.1: 1600×800).
///
/// An immutable [MascotWorldConfig], not a world instance: the runtime builds
/// its own world from it, so holding this provider's value gives nobody a way
/// to mutate the geometry a running duo uses.
final mascotLogicalWorldProvider = Provider<MascotWorldConfig>(
  (ref) => MascotWorldConfig(bounds: const Rect.fromLTWH(0, 0, 1600, 800)),
);

/// The one and only runtime for the app.
final mascotRuntimeProvider = Provider<MascotRuntime>((ref) {
  final runtime = MascotRuntime(config: ref.watch(mascotLogicalWorldProvider));
  ref.onDispose(runtime.dispose);
  return runtime;
});
