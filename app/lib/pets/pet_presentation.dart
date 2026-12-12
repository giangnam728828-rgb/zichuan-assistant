// The presentation layer: a pure projection of the existing business state
// (`PetState` / `PetMood` / `PetSignals`) into the six display states, three
// layouts, visual mood and clip (DESKTOP_PET_VISUAL_PROTOCOL.md).
//
// It subscribes to nothing and writes nothing: no HostEvents, no ChatAlert,
// no Session, no second reducer. `PetPresentationController` (a separate
// file) only keeps delivery versions (revision / clip token).

import 'package:flutter/foundation.dart';

import 'pet_mood.dart';
import 'pet_pack.dart';
import 'pet_state.dart';
import 'pet_visual.dart';

/// Which task execution a presentation belongs to. There is no taskId or
/// attemptId in the protocol, and none is invented here.
@immutable
class PetTaskIdentity {
  const PetTaskIdentity({
    required this.host,
    required this.sessionId,
    required this.rootSessionId,
    this.runStartedAtMs,
  });

  final String host;
  final String sessionId;
  final String rootSessionId;

  /// When this run was last seen starting; null with no known run.
  final int? runStartedAtMs;

  String get canonical => '$host|$sessionId|${runStartedAtMs ?? 0}';

  Map<String, Object?> toMap() => {
    'host': host,
    'sessionId': sessionId,
    'rootSessionId': rootSessionId,
    if (runStartedAtMs != null) 'runStartedAtMs': runStartedAtMs,
  };

  @override
  bool operator ==(Object other) => other is PetTaskIdentity && other.canonical == canonical;

  @override
  int get hashCode => canonical.hashCode;

  @override
  String toString() => 'PetTaskIdentity($canonical)';
}

/// One immutable snapshot of what a host should draw.
@immutable
class PetPresentationState {
  const PetPresentationState({
    required this.pet,
    required this.displayState,
    required this.displaySinceMs,
    required this.layout,
    required this.mood,
    required this.overlayClip,
    required this.clipToken,
    required this.clipStartedAtMs,
    required this.taskIdentity,
    required this.runGeneration,
    required this.presentationRevision,
    required this.producerId,
    required this.hostId,
    required this.hostEpoch,
    required this.legacyState,
    required this.legacyTier,
    required this.legacyAnim,
    this.clipDurationMs,
    this.loopPhaseMs,
  });

  final PetState pet;
  final PetDisplayState displayState;
  final int displaySinceMs;
  final PetLayoutId layout;
  final PetVisualMood mood;
  final PetOverlayClip overlayClip;
  final String clipToken;
  final int clipStartedAtMs;
  final int? clipDurationMs;
  final int? loopPhaseMs;
  final PetTaskIdentity? taskIdentity;
  final int runGeneration;
  final int presentationRevision;
  final String producerId;
  final String hostId;
  final int hostEpoch;
  final String legacyState;
  final int legacyTier;
  final String? legacyAnim;

  PetPresentationState copyWith({
    PetState? pet,
    PetDisplayState? displayState,
    int? displaySinceMs,
    PetLayoutId? layout,
    PetVisualMood? mood,
    PetOverlayClip? overlayClip,
    String? clipToken,
    int? clipStartedAtMs,
    Object? clipDurationMs = _unset,
    Object? loopPhaseMs = _unset,
    PetTaskIdentity? taskIdentity,
    int? runGeneration,
    int? presentationRevision,
    String? producerId,
    String? hostId,
    int? hostEpoch,
    String? legacyState,
    int? legacyTier,
    Object? legacyAnim = _unset,
  }) => PetPresentationState(
    pet: pet ?? this.pet,
    displayState: displayState ?? this.displayState,
    displaySinceMs: displaySinceMs ?? this.displaySinceMs,
    layout: layout ?? this.layout,
    mood: mood ?? this.mood,
    overlayClip: overlayClip ?? this.overlayClip,
    clipToken: clipToken ?? this.clipToken,
    clipStartedAtMs: clipStartedAtMs ?? this.clipStartedAtMs,
    clipDurationMs: identical(clipDurationMs, _unset) ? this.clipDurationMs : clipDurationMs as int?,
    loopPhaseMs: identical(loopPhaseMs, _unset) ? this.loopPhaseMs : loopPhaseMs as int?,
    taskIdentity: taskIdentity ?? this.taskIdentity,
    runGeneration: runGeneration ?? this.runGeneration,
    presentationRevision: presentationRevision ?? this.presentationRevision,
    producerId: producerId ?? this.producerId,
    hostId: hostId ?? this.hostId,
    hostEpoch: hostEpoch ?? this.hostEpoch,
    legacyState: legacyState ?? this.legacyState,
    legacyTier: legacyTier ?? this.legacyTier,
    legacyAnim: identical(legacyAnim, _unset) ? this.legacyAnim : legacyAnim as String?,
  );

  /// What the content (not the clock, not the host) is. Used to decide whether
  /// a new presentation revision is warranted.
  String get contentKey => [
    displayState.name,
    layout.name,
    mood.name,
    overlayClip.name,
    legacyState,
    legacyTier,
    legacyAnim ?? '',
    runGeneration,
    taskIdentity?.canonical ?? '',
    pet.packId,
    pet.size.name,
    pet.bodyHeight,
    pet.quiet,
    pet.reduceMotion,
    pet.active,
    pet.canStop,
    pet.bubble?.id ?? '',
  ].join('|');

  /// The channel payload: every legacy field keeps its meaning, the new
  /// vocabulary rides in `presentation`.
  Map<String, Object?> toMap() => {
    ...pet.toMap(),
    'presentation': {
      'schemaVersion': 1,
      'displayState': displayState.name,
      'displaySinceMs': displaySinceMs,
      'layout': layout.name,
      'mood': mood.name,
      'overlayClip': overlayClip.name,
      'clipToken': clipToken,
      'clipStartedAtMs': clipStartedAtMs,
      'clipDurationMs': ?clipDurationMs,
      'loopPhaseMs': ?loopPhaseMs,
      'taskIdentity': ?taskIdentity?.toMap(),
      'runGeneration': runGeneration,
      'presentationRevision': presentationRevision,
      'producerId': producerId,
      'hostId': hostId,
      'hostEpoch': hostEpoch,
      'legacyState': legacyState,
      'legacyTier': legacyTier,
      'legacyAnim': ?legacyAnim,
      'flags': {
        'quiet': pet.quiet,
        'reduceMotion': pet.reduceMotion,
        'foreground': pet.foreground,
        'active': pet.active,
        'canStop': pet.canStop,
      },
    },
  };

  @override
  bool operator ==(Object other) =>
      other is PetPresentationState &&
      other.pet == pet &&
      other.displayState == displayState &&
      other.displaySinceMs == displaySinceMs &&
      other.layout == layout &&
      other.mood == mood &&
      other.overlayClip == overlayClip &&
      other.clipToken == clipToken &&
      other.clipStartedAtMs == clipStartedAtMs &&
      other.clipDurationMs == clipDurationMs &&
      other.loopPhaseMs == loopPhaseMs &&
      other.taskIdentity == taskIdentity &&
      other.runGeneration == runGeneration &&
      other.presentationRevision == presentationRevision &&
      other.producerId == producerId &&
      other.hostId == hostId &&
      other.hostEpoch == hostEpoch &&
      other.legacyState == legacyState &&
      other.legacyTier == legacyTier &&
      other.legacyAnim == legacyAnim;

  @override
  int get hashCode => Object.hash(
    pet,
    displayState,
    displaySinceMs,
    layout,
    mood,
    overlayClip,
    clipToken,
    clipStartedAtMs,
    clipDurationMs,
    loopPhaseMs,
    taskIdentity,
    runGeneration,
    presentationRevision,
    producerId,
    hostId,
    hostEpoch,
    legacyState,
    legacyTier,
    legacyAnim,
  );
}

const Object _unset = Object();

/// The result of one projection, before delivery versions are attached.
@immutable
class PetPresentationDraft {
  const PetPresentationDraft({
    required this.displayState,
    required this.phase,
    required this.layout,
    required this.mood,
    required this.overlayClip,
    required this.legacyAnim,
    required this.taskIdentity,
    required this.runGeneration,
    required this.displaySinceMs,
  });

  final PetDisplayState displayState;
  final PetWorkingPhase? phase;
  final PetLayoutId layout;
  final PetVisualMood mood;
  final PetOverlayClip overlayClip;
  final String? legacyAnim;
  final PetTaskIdentity? taskIdentity;
  final int runGeneration;
  final int displaySinceMs;

  String get contentKey => [
    displayState.name,
    layout.name,
    mood.name,
    overlayClip.name,
    legacyAnim ?? '',
    runGeneration,
    taskIdentity?.canonical ?? '',
  ].join('|');
}

/// Projects business state onto the visual protocol. Pure: same inputs, same
/// outputs; no timers, no reads outside the arguments.
class PetPresentationAdapter {
  const PetPresentationAdapter({this.attentionIsDoneOnly = true});

  /// The guard from VP §4.2: in the baseline reducer `attention` has exactly
  /// one producer (a done turn). If that ever stops being true, flip this and
  /// `attention` falls back to `working` instead of claiming Success.
  final bool attentionIsDoneOnly;

  static const _busy = {
    PetStateName.thinking,
    PetStateName.working,
    PetStateName.juggling,
    PetStateName.sweeping,
    PetStateName.carrying,
  };

  static const _resting = {PetStateName.idle, PetStateName.sleeping, PetStateName.waking};

  PetPresentationDraft project({
    required PetState pet,
    required PetMood mood,
    required PetSignals signals,
    required PetPack? pack,
    required DateTime now,
    PetDisplayState? previousDisplay,
    int? previousSinceMs,
  }) {
    final shown = mood.shown;
    final target = pet.target;
    final freshError = shown == PetStateName.error || mood.flash?.state == PetStateName.error;
    final waiting = shown == PetStateName.notification;
    final sticky = target != null && mood.unseen[target]?.kind == PetBubbleKind.failed;

    PetDisplayState display;
    if (freshError) {
      display = PetDisplayState.error;
    } else if (waiting) {
      display = PetDisplayState.waiting;
    } else if (sticky && _resting.contains(shown)) {
      display = PetDisplayState.error;
    } else if (shown == PetStateName.attention) {
      display = attentionIsDoneOnly ? PetDisplayState.success : PetDisplayState.working;
    } else if (_busy.contains(shown)) {
      display = PetDisplayState.working;
    } else {
      display = PetDisplayState.idle;
    }

    final phase = _phaseOf(shown);
    var displaySinceMs = now.millisecondsSinceEpoch;
    if (previousDisplay != null) {
      if (previousDisplay == display && previousSinceMs != null) {
        displaySinceMs = previousSinceMs;
      } else if (display == PetDisplayState.working && previousDisplay == PetDisplayState.start && previousSinceMs != null) {
        // Still inside the entry phase: keep showing it until its own clock
        // runs out (the controller arms that timer; the adapter only reads it).
        final left = previousSinceMs + _startMs(pack) - displaySinceMs;
        if (left > 0) display = PetDisplayState.start;
        displaySinceMs = previousSinceMs;
      } else if (display == PetDisplayState.working && previousDisplay != PetDisplayState.working) {
        // First frame of work: open the entry phase.
        display = PetDisplayState.start;
      }
    }

    final visual = pack?.visual;
    final rule = visual?.ruleOf(display, phase: phase);
    final layout = rule?.layout ?? _defaultLayout(display);
    // A rule that exists but names no clip means "play nothing new": its
    // legacy animation carries the state (sweeping / carrying).
    final clip = rule != null ? (rule.clip ?? PetOverlayClip.none) : _defaultClip(display);
    final moodOfPet = rule?.mood ?? _defaultMood(display);
    final legacyAnim = rule?.legacyAnim ?? _legacyAnimOf(shown, display);

    final identity = _identityOf(signals, target);

    return PetPresentationDraft(
      displayState: display,
      phase: phase,
      layout: layout,
      mood: moodOfPet,
      overlayClip: clip,
      legacyAnim: legacyAnim,
      taskIdentity: identity,
      runGeneration: generationOf(identity),
      displaySinceMs: displaySinceMs,
    );
  }

  int _startMs(PetPack? pack) => pack?.visual?.startMs ?? 400;

  static PetWorkingPhase? _phaseOf(PetStateName shown) => switch (shown) {
    PetStateName.thinking => PetWorkingPhase.focus,
    PetStateName.working => PetWorkingPhase.active,
    PetStateName.juggling => PetWorkingPhase.busy,
    PetStateName.sweeping || PetStateName.carrying => PetWorkingPhase.maintenance,
    _ => null,
  };

  static PetLayoutId _defaultLayout(PetDisplayState display) => switch (display) {
    PetDisplayState.working => PetLayoutId.typing,
    _ => PetLayoutId.standing,
  };

  static PetOverlayClip _defaultClip(PetDisplayState display) => switch (display) {
    PetDisplayState.working => PetOverlayClip.typingScene,
    PetDisplayState.success => PetOverlayClip.successEntry,
    PetDisplayState.error => PetOverlayClip.errorEntry,
    _ => PetOverlayClip.idleBreath,
  };

  static PetVisualMood _defaultMood(PetDisplayState display) => switch (display) {
    PetDisplayState.success => PetVisualMood.happy,
    PetDisplayState.error => PetVisualMood.troubled,
    PetDisplayState.working || PetDisplayState.start => PetVisualMood.focused,
    _ => PetVisualMood.neutral,
  };

  /// States outside the new vocabulary keep their old animation, so a pack's
  /// sweeping / carrying / sleeping art is never replaced by a wrong one.
  static String? _legacyAnimOf(PetStateName shown, PetDisplayState display) {
    if (shown == PetStateName.attention && display == PetDisplayState.success) return null;
    return switch (shown) {
      PetStateName.sweeping => 'sweeping',
      PetStateName.carrying => 'carrying',
      PetStateName.notification => 'notification',
      PetStateName.sleeping => 'sleeping',
      PetStateName.waking => 'waking',
      PetStateName.attention => 'attention',
      _ => null,
    };
  }

  /// The run behind [target], with the start time the reducer recorded. A
  /// conversation with no running edge has no execution instance (0).
  static PetTaskIdentity? _identityOf(PetSignals signals, PetTarget? target) {
    if (target == null) return null;
    PetRun? run;
    for (final r in signals.runs) {
      if (!r.subagent && r.host == target.host && r.sessionId == target.sessionId) {
        run = r;
        break;
      }
    }
    return PetTaskIdentity(
      host: target.host.encode(),
      sessionId: target.sessionId,
      rootSessionId: run?.root ?? target.sessionId,
      runStartedAtMs: run?.since?.millisecondsSinceEpoch,
    );
  }

  /// FNV-1a 64 over `host|session|runStartedAt`. 0 with no run: never invent an
  /// execution instance from a conversation that is not running.
  static int generationOf(PetTaskIdentity? identity) {
    final started = identity?.runStartedAtMs;
    if (identity == null || started == null) return 0;
    const prime = 0x100000001b3;
    final mask = BigInt.parse('ffffffffffffffff', radix: 16);
    var hash = BigInt.parse('cbf29ce484222325', radix: 16) & mask;
    for (final unit in identity.canonical.codeUnits) {
      hash = (hash ^ BigInt.from(unit)) & mask;
      hash = (hash * BigInt.from(prime)) & mask;
    }
    return hash.toSigned(64).toInt();
  }
}

/// Monotonic delivery revision. It changes only when the content does; a
/// producer attach starts a new tracker (revision back to 1).
class PresentationRevisionTracker {
  int _revision = 0;
  String? _key;

  int get revision => _revision;

  int observe(String key) {
    if (_key == key) return _revision;
    _key = key;
    _revision++;
    return _revision;
  }

  void reset() {
    _revision = 0;
    _key = null;
  }
}

/// Clip instance names. Every start / replacement / cancel asks for a new one,
/// so a late callback can be recognised and dropped.
class ClipTokenSequence {
  int _n = 0;

  String next({required String producerId, required int revision, required PetOverlayClip clip}) =>
      '$producerId-$revision-${clip.name}-${++_n}';

  /// A callback may act only if it carries the clip instance still showing.
  static bool accepts(String? active, String? incoming) => active != null && active == incoming;

  void reset() => _n = 0;
}
