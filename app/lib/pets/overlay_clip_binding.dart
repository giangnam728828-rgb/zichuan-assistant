// Keeps the clip authority and pack baseline in step with business state
// (Rev.4.2 §7.13, §7.17). This provider owns the dynamic listeners; the
// runtime and authority providers themselves stay zero-watch.
//
// The listeners are attached with `ProviderContainer.listen` rather than
// `ref.listen`: Riverpod 3 pauses a provider (and its `ref.listen`
// subscriptions) while it has no external listeners, which would let the
// runtime authorize a request from a stale authority/pack snapshot after the
// Bridge widget is unmounted. Container subscriptions keep observing until
// the provider is disposed, and are closed in `onDispose`.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'overlay_clip_runtime.dart';
import 'pet_mood.dart' show PetSignals;
import 'pet_pack.dart';
import 'pet_signals.dart';
import 'pet_state.dart';
import 'run_generation.dart';

/// Root, non-autoDispose binding provider with zero dynamic `watch` calls.
///
/// Initialization order is fixed: install all listeners first (not
/// immediate), then synchronously read business state/signals once and
/// observe them, then record the initial pack as baseline without treating
/// it as a change.
final overlayClipBindingProvider = Provider<void>((ref) {
  final runtime = ref.read(overlayClipRuntimeProvider);
  final authority = ref.read(runGenerationAuthorityProvider);
  final container = ref.container;
  final subscriptions = <ProviderSubscription<Object?>>[];
  PetPack? packBaseline;

  void syncBusiness() {
    if (!ref.mounted) return;
    final state = container.read(petStateProvider);
    final signals = container.read(petSignalsProvider);
    authority.observe(state.target, signals.runs);
  }

  subscriptions.add(container.listen<PetState>(petStateProvider, (_, _) => syncBusiness(), fireImmediately: false));
  subscriptions.add(container.listen<PetSignals>(petSignalsProvider, (_, _) => syncBusiness(), fireImmediately: false));
  subscriptions.add(
    container.listen<PetPack?>(currentPetPackProvider, (previous, next) {
      if (!ref.mounted) return;
      if (identical(previous, next)) return;
      if (identical(next, packBaseline)) return;
      packBaseline = next;
      runtime.onPackChanged(next);
    }, fireImmediately: false),
  );
  ref.onDispose(() {
    for (final subscription in subscriptions) {
      subscription.close();
    }
    subscriptions.clear();
  });

  syncBusiness();
  packBaseline = container.read(currentPetPackProvider);
});
