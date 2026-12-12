// The visual contract of a pet pack: `pack.json`'s optional `visual` block
// (DESKTOP_PET_VISUAL_PROTOCOL.md §9). It carries the three layouts
// (standing / clipboard / typing), the clips that play on them and the
// display-state mapping. Old packs have none and keep the legacy renderer.
//
// This file is parsing and defaults only; it draws nothing and imports no
// app state. The display-state resolver lives in pet_presentation.dart.

import 'dart:ui' show Rect, Size;

import 'package:flutter/foundation.dart';

/// The three independent scenes a pet can be drawn in.
enum PetLayoutId { standing, clipboard, typing }

/// What the pet is showing, in the presentation layer's vocabulary.
enum PetDisplayState { idle, waiting, start, working, success, error }

/// Visual mood only: never a task result.
enum PetVisualMood { neutral, happy, troubled, focused, shy, sleepy }

/// A visual clip. `none` means "no overlay; play the layout's own loop".
enum PetOverlayClip {
  none,
  tap,
  blink,
  clipboardLoop,
  typingScene,
  successEntry,
  errorEntry,
  sparkle,
  idleBreath,
}

/// The four kinds of `working`, kept apart so thinking never becomes typing.
enum PetWorkingPhase { focus, active, busy, maintenance, stopping }

/// One layout's geometry, in art pixels. Each layout has its own; anchors are
/// never shared with another layout.
@immutable
class PetLayoutSpec {
  const PetLayoutSpec({
    required this.canvas,
    required this.anchorX,
    required this.baseline,
    required this.contentBox,
    required this.hitBox,
  });

  final Size canvas;
  final double anchorX;
  final double baseline;
  final Rect contentBox;
  final Rect hitBox;

  Map<String, Object?> toMap() => {
    'canvas': {'w': canvas.width, 'h': canvas.height},
    'anchor': {'x': anchorX, 'baseline': baseline},
    'contentBox': {'x': contentBox.left, 'y': contentBox.top, 'w': contentBox.width, 'h': contentBox.height},
    'hitBox': {'x': hitBox.left, 'y': hitBox.top, 'w': hitBox.width, 'h': hitBox.height},
  };
}

/// One clip: which animation (a name in `pack.json.animations`) it plays.
@immutable
class PetClipSpec {
  const PetClipSpec({
    required this.anim,
    required this.layout,
    this.loop = true,
    this.ms,
    this.overlay = false,
  });

  final String anim;

  /// Null: usable on any layout (`any`).
  final PetLayoutId? layout;
  final bool loop;

  /// One-shot length; null for a loop.
  final int? ms;

  /// Drawn over the main clip (tap / blink / sparkle).
  final bool overlay;

  Map<String, Object?> toMap() => {
    'anim': anim,
    'layout': layout?.name ?? 'any',
    'loop': loop,
    if (ms != null) 'ms': ms,
    'overlay': overlay,
  };
}

/// One display state's layout / clip / mood.
@immutable
class PetStateRule {
  const PetStateRule({
    required this.layout,
    required this.clip,
    required this.mood,
    this.legacyAnim,
  });

  final PetLayoutId layout;

  /// Null: no new clip; play [legacyAnim] when it is set, else the idle clip.
  final PetOverlayClip? clip;
  final PetVisualMood mood;

  /// The old `pack.json` animation for states outside the new vocabulary
  /// (`sweeping`, `carrying`, `notification`, `sleeping`, `waking`).
  final String? legacyAnim;

  Map<String, Object?> toMap() => {
    'layout': layout.name,
    'clip': clip?.name,
    'mood': mood.name,
    if (legacyAnim != null) 'legacyAnim': legacyAnim,
  };
}

/// Result of reading `visual`: a usable contract, or why it was left alone.
@immutable
class PetVisualParse {
  const PetVisualParse(this.visual, this.problem);

  const PetVisualParse.none() : visual = null, problem = null;
  const PetVisualParse.invalid(this.problem) : visual = null;

  final PetVisual? visual;
  final String? problem;

  bool get ok => visual != null && problem == null;
}

/// A pack's optional visual contract.
@immutable
class PetVisual {
  const PetVisual({
    required this.schemaVersion,
    required this.defaultLayout,
    required this.startMs,
    required this.layouts,
    required this.clips,
    required this.expressions,
    required this.states,
    required this.workingPhases,
    required this.roam,
  });

  static const supportedSchema = 1;

  /// A new character does not roam; only an explicit `roam: true` turns it on.
  static const defaultRoam = false;

  final int schemaVersion;
  final PetLayoutId defaultLayout;

  /// Length of the `start` entry phase, ms.
  final int startMs;

  final Map<PetLayoutId, PetLayoutSpec> layouts;
  final Map<PetOverlayClip, PetClipSpec> clips;
  final Map<PetVisualMood, String> expressions;
  final Map<PetDisplayState, PetStateRule> states;
  final Map<PetWorkingPhase, PetStateRule> workingPhases;
  final bool roam;

  /// The standing layout and the idle clip are required: without them a pack
  /// cannot draw a pet at all (VP §9.4).
  bool get usable =>
      layouts.containsKey(PetLayoutId.standing) && clips.containsKey(PetOverlayClip.idleBreath);

  /// [id]'s geometry, falling back to the default layout (never null when
  /// [usable]).
  PetLayoutSpec? layoutOf(PetLayoutId id) => layouts[id] ?? layouts[defaultLayout];

  PetClipSpec? clipOf(PetOverlayClip id) => clips[id];

  PetStateRule ruleOf(PetDisplayState state, {PetWorkingPhase? phase}) {
    if (state == PetDisplayState.working && phase != null) {
      return workingPhases[phase] ?? states[PetDisplayState.working] ?? _fallback(PetDisplayState.working);
    }
    return states[state] ?? _fallback(state);
  }

  static PetStateRule _fallback(PetDisplayState state) => switch (state) {
    PetDisplayState.idle => const PetStateRule(layout: PetLayoutId.standing, clip: PetOverlayClip.idleBreath, mood: PetVisualMood.neutral),
    PetDisplayState.waiting => const PetStateRule(
      layout: PetLayoutId.standing,
      clip: PetOverlayClip.idleBreath,
      mood: PetVisualMood.neutral,
      legacyAnim: 'notification',
    ),
    PetDisplayState.start => const PetStateRule(
      layout: PetLayoutId.standing,
      clip: PetOverlayClip.idleBreath,
      mood: PetVisualMood.focused,
    ),
    PetDisplayState.working => const PetStateRule(
      layout: PetLayoutId.typing,
      clip: PetOverlayClip.typingScene,
      mood: PetVisualMood.focused,
    ),
    PetDisplayState.success => const PetStateRule(
      layout: PetLayoutId.standing,
      clip: PetOverlayClip.successEntry,
      mood: PetVisualMood.happy,
    ),
    PetDisplayState.error => const PetStateRule(
      layout: PetLayoutId.standing,
      clip: PetOverlayClip.errorEntry,
      mood: PetVisualMood.troubled,
    ),
  };

  /// Reads the optional `visual` block of a pack. Unknown or broken blocks are
  /// left to the legacy renderer with a short reason, never half-applied.
  static PetVisualParse parse(Object? raw, {required Set<String> animations}) {
    if (raw == null) return const PetVisualParse.none();
    final map = _map(raw);
    if (map.isEmpty) return const PetVisualParse.invalid('visual: not an object');
    final schema = _int(map['schemaVersion']) ?? supportedSchema;
    if (schema != supportedSchema) return PetVisualParse.invalid('visual: schema $schema');

    final layouts = <PetLayoutId, PetLayoutSpec>{};
    for (final MapEntry(:key, :value) in _map(map['layouts']).entries) {
      final id = PetLayoutId.values.asNameMap()[key];
      final spec = _layout(value);
      if (id == null || spec == null) return PetVisualParse.invalid('visual: layout $key');
      layouts[id] = spec;
    }
    if (!layouts.containsKey(PetLayoutId.standing)) return const PetVisualParse.invalid('visual: standing');

    final clips = <PetOverlayClip, PetClipSpec>{};
    for (final MapEntry(:key, :value) in _map(map['clips']).entries) {
      final id = PetOverlayClip.values.asNameMap()[key];
      final m = _map(value);
      final anim = _string(m['anim']);
      if (id == null || anim == null || !animations.contains(anim)) {
        return PetVisualParse.invalid('visual: clip $key');
      }
      final layoutName = _string(m['layout']);
      final layout = layoutName == null || layoutName == 'any' ? null : PetLayoutId.values.asNameMap()[layoutName];
      if (layoutName != null && layoutName != 'any' && layout == null) {
        return PetVisualParse.invalid('visual: clip $key layout');
      }
      final ms = _int(m['ms']);
      if (ms != null && ms <= 0) return PetVisualParse.invalid('visual: clip $key ms');
      clips[id] = PetClipSpec(
        anim: anim,
        layout: layout,
        loop: m['loop'] != false,
        ms: ms,
        overlay: m['overlay'] == true,
      );
    }
    final idle = clips[PetOverlayClip.idleBreath];
    if (idle == null) return const PetVisualParse.invalid('visual: idleBreath');
    if (idle.layout == null || idle.layout != PetLayoutId.standing) {
      // The idle loop must live on standing; otherwise nothing draws at rest.
      return const PetVisualParse.invalid('visual: idleBreath layout');
    }
    for (final entry in clips.entries) {
      final layout = entry.value.layout;
      if (layout != null && !layouts.containsKey(layout)) {
        return PetVisualParse.invalid('visual: clip ${entry.key.name} has no layout');
      }
    }

    final expressions = <PetVisualMood, String>{};
    for (final MapEntry(:key, :value) in _map(map['expressions']).entries) {
      final mood = PetVisualMood.values.asNameMap()[key];
      final anim = _string(value);
      if (mood == null || anim == null || !animations.contains(anim)) {
        return PetVisualParse.invalid('visual: expression $key');
      }
      expressions[mood] = anim;
    }

    final states = <PetDisplayState, PetStateRule>{};
    final working = <PetWorkingPhase, PetStateRule>{};
    final rawStates = _map(map['stateMapping']);
    for (final state in PetDisplayState.values) {
      final rawRule = rawStates[state.name];
      if (state == PetDisplayState.working && rawRule is Map) {
        for (final phase in PetWorkingPhase.values) {
          final r = _rule(rawRule[phase.name], animations, layouts, phase == PetWorkingPhase.maintenance ? 'sweeping' : null);
          if (r != null) working[phase] = r;
        }
        final d = _rule(rawRule['default'], animations, layouts, null);
        if (d != null) states[state] = d;
        continue;
      }
      final r = _rule(rawRule, animations, layouts, state == PetDisplayState.waiting ? 'notification' : null);
      if (r != null) states[state] = r;
    }

    final presentation = _map(map['presentation']);
    final startMs = (_int(presentation['startMs']) ?? 400).clamp(80, 5000);

    return PetVisualParse(
      PetVisual(
        schemaVersion: schema,
        defaultLayout: PetLayoutId.values.asNameMap()[_string(map['defaultLayout'])] ?? PetLayoutId.standing,
        startMs: startMs,
        layouts: Map.unmodifiable(layouts),
        clips: Map.unmodifiable(clips),
        expressions: Map.unmodifiable(expressions),
        states: Map.unmodifiable(states),
        workingPhases: Map.unmodifiable(working),
        roam: map['roam'] == true,
      ),
      null,
    );
  }

  static PetStateRule? _rule(Object? raw, Set<String> animations, Map<PetLayoutId, PetLayoutSpec> layouts, String? defaultLegacy) {
    final m = _map(raw);
    if (m.isEmpty) return null;
    final layoutName = _string(m['layout']);
    final layout = layoutName == null ? PetLayoutId.standing : PetLayoutId.values.asNameMap()[layoutName];
    if (layout == null) return null;
    final clipName = _string(m['clip']);
    final clip = clipName == null || clipName == 'none' ? null : PetOverlayClip.values.asNameMap()[clipName];
    if (clipName != null && clipName != 'none' && clip == null) return null;
    final mood = PetVisualMood.values.asNameMap()[_string(m['mood'])] ?? PetVisualMood.neutral;
    final legacy = _string(m['legacyAnim']) ?? defaultLegacy;
    if (legacy != null && !animations.contains(legacy)) return null;
    // A layout that is not declared falls back to standing, as the protocol's
    // default table says; never to an undeclared anchor.
    final resolved = layouts.containsKey(layout) ? layout : PetLayoutId.standing;
    return PetStateRule(layout: resolved, clip: clip, mood: mood, legacyAnim: legacy);
  }

  static PetLayoutSpec? _layout(Object? raw) {
    final m = _map(raw);
    final canvas = _map(m['canvas']);
    final w = _num(canvas['w']), h = _num(canvas['h']);
    final anchor = _map(m['anchor']);
    final ax = _num(anchor['x']), baseline = _num(anchor['baseline']);
    final content = _rect(m['contentBox']);
    final hit = _rect(m['hitBox']);
    if (w == null || h == null || w <= 0 || h <= 0) return null;
    if (ax == null || baseline == null) return null;
    final box = content;
    if (box == null) return null;
    // The hit box may be omitted: the body box is the safe default.
    return PetLayoutSpec(
      canvas: Size(w, h),
      anchorX: ax.clamp(0, w).toDouble(),
      baseline: baseline.clamp(0, h).toDouble(),
      contentBox: box,
      hitBox: hit ?? box,
    );
  }

  static Map<String, Object?> _map(Object? v) =>
      v is Map ? {for (final MapEntry(:key, :value) in v.entries) '$key': value} : const {};
  static String? _string(Object? v) => v is String && v.isNotEmpty ? v : null;
  static int? _int(Object? v) => v is num && v.isFinite ? v.round() : null;
  static double? _num(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
  static Rect? _rect(Object? v) {
    final m = _map(v);
    final x = _num(m['x']), y = _num(m['y']), w = _num(m['w']), h = _num(m['h']);
    if (x == null || y == null || w == null || h == null || w <= 0 || h <= 0) return null;
    return Rect.fromLTWH(x, y, w, h);
  }
}
