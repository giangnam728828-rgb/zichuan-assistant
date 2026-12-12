// Delivery of the presentation layer: keeps the two versions that belong to a
// producer (presentation revision, clip token) and arms the one visual timer
// the adapter cannot own (the `start` entry phase). It never reduces business
// state: it watches the same providers the pet already uses.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'pet_mood.dart';
import 'pet_pack.dart';
import 'pet_presentation.dart';
import 'pet_signals.dart';
import 'pet_state.dart';
import 'pet_visual.dart';

class PetPresentationController extends Notifier<PetPresentationState> {
  PetPresentationController(this.scope);

  final PetScope scope;

  final _revisions = PresentationRevisionTracker();
  final _clips = ClipTokenSequence();
  final _producerId = 'dart-${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';

  PetPresentationState? _last;
  Timer? _startTimer;
  Timer? _tapTimer;

  String? _tapToken;
  int _tapUntil = 0;
  int _tapStarted = 0;

  @override
  PetPresentationState build() {
    ref.onDispose(() {
      _startTimer?.cancel();
      _tapTimer?.cancel();
    });

    final now = ref.watch(petClockProvider)();
    final pet = scope == PetScope.global
        ? ref.watch(petStateProvider)
        : ref.watch(petScopedStateProvider(scope));
    final mood = ref.watch(petMoodProvider(scope));
    final signals = ref.watch(petSignalsProvider);
    final pack = ref.watch(currentPetPackProvider);

    final draft = const PetPresentationAdapter().project(
      pet: pet,
      mood: mood,
      signals: signals,
      pack: pack,
      now: now,
      previousDisplay: _last?.displayState,
      previousSinceMs: _last?.displaySinceMs,
    );

    final tapActive = _tapToken != null && now.millisecondsSinceEpoch < _tapUntil && _last?.displayState == draft.displayState;
    final clip = tapActive ? PetOverlayClip.tap : draft.overlayClip;
    final revision = _revisions.observe('${draft.contentKey}|${clip.name}');

    var token = _last?.clipToken ?? '';
    var started = _last?.clipStartedAtMs ?? now.millisecondsSinceEpoch;
    final replaced =
        _last == null ||
        tapActive != (_last?.overlayClip == PetOverlayClip.tap) ||
        clip != _last?.overlayClip ||
        draft.displayState != _last?.displayState ||
        draft.runGeneration != _last?.runGeneration;
    if (replaced) {
      token = tapActive ? _tapToken! : _clips.next(producerId: _producerId, revision: revision, clip: clip);
      started = tapActive ? _tapStarted : now.millisecondsSinceEpoch;
      if (!tapActive) {
        _tapToken = null;
        _tapTimer?.cancel();
      }
    }

    final next = PetPresentationState(
      pet: pet,
      displayState: draft.displayState,
      displaySinceMs: draft.displaySinceMs,
      layout: draft.layout,
      mood: draft.mood,
      overlayClip: clip,
      clipToken: token,
      clipStartedAtMs: started,
      clipDurationMs: _durationOf(pack, clip, tapActive: tapActive),
      taskIdentity: draft.taskIdentity,
      runGeneration: draft.runGeneration,
      presentationRevision: revision,
      producerId: _producerId,
      hostId: 'stage',
      hostEpoch: 0,
      legacyState: pet.state.name,
      legacyTier: pet.tier,
      legacyAnim: draft.legacyAnim,
    );
    _last = next;
    _armStart(next, pack, now);
    return next;
  }

  int? _durationOf(PetPack? pack, PetOverlayClip clip, {required bool tapActive}) {
    if (tapActive) return 600;
    final spec = pack?.visual?.clipOf(clip);
    if (spec == null) return null;
    if (spec.loop) return null;
    return spec.ms;
  }

  /// `start` is a visual entry phase: it ends on its own clock, never on a
  /// clip callback and never on a business event.
  void _armStart(PetPresentationState state, PetPack? pack, DateTime now) {
    _startTimer?.cancel();
    _startTimer = null;
    if (state.displayState != PetDisplayState.start) return;
    final end = state.displaySinceMs + (pack?.visual?.startMs ?? 400);
    var wait = end - now.millisecondsSinceEpoch;
    if (wait < 0) wait = 0;
    _startTimer = Timer(Duration(milliseconds: wait + 1), () {
      if (ref.mounted) ref.invalidateSelf();
    });
  }

  /// A tap was recognised: a visual overlay only, never a business action.
  void noteTap() {
    final current = state;
    if (current.legacyState == PetStateName.sleeping.name || current.legacyState == PetStateName.waking.name) {
      return;
    }
    final now = ref.read(petClockProvider)();
    final revision = _revisions.observe('${current.contentKey}|tap');
    final token = _clips.next(producerId: _producerId, revision: revision, clip: PetOverlayClip.tap);
    _tapToken = token;
    _tapStarted = now.millisecondsSinceEpoch;
    _tapUntil = _tapStarted + 600;
    _tapTimer?.cancel();
    _tapTimer = Timer(const Duration(milliseconds: 600), () {
      if (_tapToken != token) return;
      _tapToken = null;
      if (ref.mounted) ref.invalidateSelf();
    });
    state = current.copyWith(
      overlayClip: PetOverlayClip.tap,
      clipToken: token,
      clipStartedAtMs: _tapStarted,
      clipDurationMs: 600,
      presentationRevision: revision,
    );
  }

  /// The host reports the tap clip finished (or was cancelled). A late call
  /// with an old token changes nothing.
  void endTap(String token) {
    if (_tapToken == null || _tapToken != token) return;
    _tapToken = null;
    _tapTimer?.cancel();
    if (ref.mounted) ref.invalidateSelf();
  }
}

/// What one scope of the app should draw. The overlay uses `global`.
final petPresentationProvider = NotifierProvider.family<PetPresentationController, PetPresentationState, PetScope>(
  PetPresentationController.new,
);

/// The overlay's snapshot (the one pushed over `dsh/pet_overlay`).
final petGlobalPresentationProvider = Provider<PetPresentationState>(
  (ref) => ref.watch(petPresentationProvider(PetScope.global)),
);
