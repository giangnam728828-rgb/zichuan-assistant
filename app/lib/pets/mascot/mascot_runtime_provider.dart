// Application-level wiring for the mascot runtime (M2-1 §4.1).
//
// Deliberately a plain `Provider` (NOT autoDispose), the same shape as
// `petOverlayBridgeProvider`: whatever keeps the overlay fed keeps the mascot
// runtime alive, so rebuilding a page can never spawn a second behaviour brain.
// Mounting this in the shell is a later sub-stage (lifecycle unification); this
// step only proves instance stability with provider tests.

import 'dart:ui' show Rect;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'mascot_runtime.dart';
import 'mascot_world.dart';

/// D1: the duo is OFF in production until real art lands and is accepted.
///
/// Step 2 keeps this hard-coded false: no settings key is introduced yet (that
/// belongs to the stage/settings sub-stage), so nothing can switch the duo on
/// by accident and the old single-pet path stays authoritative.
final mascotDuoEnabledProvider = Provider<bool>((ref) => false);

/// The fixed logical world every surface maps from (audit §5.1: 1600×800).
final mascotLogicalWorldProvider = Provider<MascotWorld>(
  (ref) => MascotWorld(bounds: const Rect.fromLTWH(0, 0, 1600, 800)),
);

/// The one and only runtime for the app.
final mascotRuntimeProvider = Provider<MascotRuntime>((ref) {
  final runtime = MascotRuntime(config: MascotWorldConfig(bounds: ref.watch(mascotLogicalWorldProvider).bounds));
  ref.onDispose(runtime.dispose);
  return runtime;
});
