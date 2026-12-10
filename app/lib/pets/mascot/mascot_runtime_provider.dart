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

/// Explicit opt-in for an **internal preview APK** built from a release branch
/// (`--dart-define=mascotDuoPreview=true`).
///
/// This is the only path that may turn the duo on in a release build. It exists
/// so a signed, installable preview can show the real A/B stage on a phone.
/// The normal release pipeline never passes it, so a production build stays
/// off by default; `mascotDuo` keeps its debug-only meaning below.
const bool _mascotDuoPreviewFlag = bool.fromEnvironment('mascotDuoPreview', defaultValue: false);

/// D1: the duo is OFF unless a build explicitly opts in.
///
/// Two independent gates, both required for a normal debug build:
///   * [kDebugMode] — a release build is false for `mascotDuo`;
///   * [_mascotDuoBuildFlag] — even a debug build keeps the old single-pet path
///     unless someone asked for the duo on the command line.
///
/// [_mascotDuoPreviewFlag] is a separate, explicit preview-only override for
/// internal release packages; it is never set by the release pipeline.
final mascotDuoEnabledProvider = Provider<bool>(
  (ref) => _mascotDuoPreviewFlag || (kDebugMode && _mascotDuoBuildFlag),
);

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

/// True while the internal Mascot Lab page is open (M3.2-A).
///
/// The chat stage watches this and unmounts its own `MascotStage` while the
/// Lab owns the runtime, so the two stages never fight over one runtime.
/// Defaults to false, so a normal build never sees it.
///
/// The writer is the settings tile that opens the Lab (set on open, clear
/// when the route pops) — NOT the Lab page itself: Riverpod forbids modifying
/// a provider inside a widget lifecycle (initState/dispose), and the Lab page
/// used to do exactly that. The chat stage only reads. The Lab page never
/// touches this flag.
class MascotLabActiveNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  /// The only writer is the Lab page (on open / dispose). `Notifier.state`
  /// is protected in Riverpod 3.x, so writing goes through this method.
  void setActive(bool value) => state = value;
}

final mascotLabActiveProvider =
    NotifierProvider<MascotLabActiveNotifier, bool>(MascotLabActiveNotifier.new);
