// The presentation projection (VP §2–§6): six display states, the two
// evidence chains, the layouts, and the delivery versions that must not be
// confused with one another.

import 'dart:convert';

import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_pack.dart';
import 'package:dsh_app/pets/pet_presentation.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/pets/pet_visual.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:flutter_test/flutter_test.dart';

final t0 = DateTime(2026, 12, 13, 0, 30);
const local = HostRef.local;
const target = PetTarget(local, 's1');

const _animations = {
  'idle_a',
  'blink_a',
  'tap_a',
  'clip_idle',
  'type_idle',
  'happy_in',
  'sad_in',
  'sparkle',
  'expr_neutral',
  'expr_happy',
  'expr_troubled',
  'expr_focused',
  'expr_shy',
  'expr_sleepy',
  'sweeping',
  'carrying',
  'notification',
  'sleeping',
  'waking',
  'attention',
};

const _visualJson = '''
{
  "schemaVersion": 1,
  "defaultLayout": "standing",
  "presentation": {"startMs": 400},
  "layouts": {
    "standing": {"canvas": {"w": 640, "h": 720}, "anchor": {"x": 320, "baseline": 712},
                 "contentBox": {"x": 158, "y": 152, "w": 324, "h": 560},
                 "hitBox": {"x": 158, "y": 152, "w": 324, "h": 560}},
    "clipboard": {"canvas": {"w": 700, "h": 720}, "anchor": {"x": 350, "baseline": 712},
                  "contentBox": {"x": 120, "y": 140, "w": 400, "h": 572}},
    "typing": {"canvas": {"w": 900, "h": 720}, "anchor": {"x": 450, "baseline": 712},
               "contentBox": {"x": 200, "y": 120, "w": 500, "h": 592}}
  },
  "clips": {
    "idleBreath": {"layout": "standing", "anim": "idle_a", "loop": true},
    "blink": {"layout": "standing", "anim": "blink_a", "loop": false, "ms": 180, "overlay": true},
    "tap": {"layout": "any", "anim": "tap_a", "loop": false, "ms": 600, "overlay": true},
    "clipboardLoop": {"layout": "clipboard", "anim": "clip_idle", "loop": true},
    "typingScene": {"layout": "typing", "anim": "type_idle", "loop": true},
    "successEntry": {"layout": "standing", "anim": "happy_in", "loop": false, "ms": 1200},
    "errorEntry": {"layout": "standing", "anim": "sad_in", "loop": false, "ms": 800},
    "sparkle": {"layout": "standing", "anim": "sparkle", "loop": false, "ms": 900, "overlay": true}
  },
  "expressions": {"neutral": "expr_neutral", "happy": "expr_happy", "troubled": "expr_troubled",
                  "focused": "expr_focused", "shy": "expr_shy", "sleepy": "expr_sleepy"},
  "stateMapping": {
    "idle": {"layout": "standing", "clip": "idleBreath", "mood": "neutral"},
    "waiting": {"layout": "standing", "clip": "idleBreath", "mood": "neutral", "legacyAnim": "notification"},
    "start": {"layout": "standing", "clip": "idleBreath", "mood": "focused"},
    "working": {
      "default": {"layout": "typing", "clip": "typingScene", "mood": "focused"},
      "focus": {"layout": "clipboard", "clip": "clipboardLoop", "mood": "focused"},
      "busy": {"layout": "typing", "clip": "typingScene", "mood": "focused"},
      "maintenance": {"layout": "standing", "clip": null, "mood": "neutral", "legacyAnim": "sweeping"}
    },
    "success": {"layout": "standing", "clip": "successEntry", "mood": "happy"},
    "error": {"layout": "standing", "clip": "errorEntry", "mood": "troubled"}
  }
}
''';

PetVisual visual() => PetVisual.parse(jsonDecode(_visualJson), animations: _animations).visual!;

Map<String, Object?> _animation(String name) => {
  'sheet': '$name.png',
  'frameW': 324,
  'frameH': 560,
  'cols': 1,
  'box': {'x': 158, 'y': 152, 'w': 324, 'h': 560},
  'frames': [
    {'i': 0, 'ms': 1000},
  ],
};

PetPack pack({PetVisual? withVisual}) => PetPack.parse({
  'schema': 1,
  'id': 'test-pet',
  'name': '知川',
  'canvas': {'w': 640, 'h': 720},
  'anchor': {'x': 320, 'baseline': 712},
  'contentBox': {'x': 158, 'y': 152, 'w': 324, 'h': 560},
  'animations': {for (final name in _animations) name: _animation(name)},
  'states': {
    'idle': ['idle_a'],
  },
  if (withVisual != null) 'visual': jsonDecode(_visualJson),
});

PetMood mood(
  PetStateName shown, {
  PetFlash? flash,
  Map<PetTarget, PetUnseen> unseen = const {},
  DateTime? since,
}) => PetMood(shown: shown, since: since ?? t0, flash: flash, unseen: unseen);

PetFlash flash(PetStateName state, {DateTime? until}) =>
    PetFlash(state, until ?? t0.add(const Duration(seconds: 5)), target);

PetState pet({
  PetStateName state = PetStateName.idle,
  int tier = 0,
  PetTarget? at = target,
}) => PetState(state: state, tier: tier, target: at, packId: 'test-pet', bodyHeight: 30);

PetSignals signals({List<PetRun> runs = const []}) => PetSignals(runs: runs, lastInteraction: t0);

PetPresentationDraft project({
  required PetState state,
  required PetMood moodOf,
  PetSignals? signalsOf,
  PetPack? packOf,
  DateTime? now,
  PetDisplayState? previousDisplay,
  int? previousSince,
}) => const PetPresentationAdapter().project(
  pet: state,
  mood: moodOf,
  signals: signalsOf ?? signals(),
  pack: packOf,
  now: now ?? t0,
  previousDisplay: previousDisplay,
  previousSinceMs: previousSince,
);

void main() {
  group('display state priority', () {
    test('error beats a waiting request', () {
      final d = project(state: pet(state: PetStateName.error), moodOf: mood(PetStateName.error, flash: flash(PetStateName.error)));
      expect(d.displayState, PetDisplayState.error);
    });

    test('notification is waiting', () {
      final d = project(state: pet(state: PetStateName.notification), moodOf: mood(PetStateName.notification));
      expect(d.displayState, PetDisplayState.waiting);
      expect(d.overlayClip, PetOverlayClip.idleBreath);
      expect(d.legacyAnim, 'notification');
    });

    test('an unseen failure keeps Error while resting', () {
      final m = mood(
        PetStateName.idle,
        unseen: {target: PetUnseen(PetBubbleKind.failed, t0)},
      );
      expect(project(state: pet(), moodOf: m).displayState, PetDisplayState.error);
      expect(project(state: pet(), moodOf: mood(PetStateName.idle)).displayState, PetDisplayState.idle);
    });

    test('a new run is not hidden by an old unseen failure', () {
      final m = mood(
        PetStateName.working,
        unseen: {target: PetUnseen(PetBubbleKind.failed, t0)},
      );
      expect(project(state: pet(state: PetStateName.working, tier: 1), moodOf: m).displayState, PetDisplayState.working);
    });

    test('attention is Success, and only attention', () {
      expect(project(state: pet(state: PetStateName.attention), moodOf: mood(PetStateName.attention)).displayState, PetDisplayState.success);
      expect(project(state: pet(state: PetStateName.working), moodOf: mood(PetStateName.working)).displayState, PetDisplayState.working);
    });

    test('without the single-producer guard attention falls back to working', () {
      final d = const PetPresentationAdapter(attentionIsDoneOnly: false).project(
        pet: pet(state: PetStateName.attention),
        mood: mood(PetStateName.attention),
        signals: signals(),
        pack: null,
        now: t0,
      );
      expect(d.displayState, PetDisplayState.working);
      expect(d.legacyAnim, 'attention');
    });

    test('stopped, paused and maintenance are never success or error', () {
      for (final s in [PetStateName.idle, PetStateName.thinking, PetStateName.sweeping, PetStateName.carrying]) {
        final d = project(state: pet(state: s), moodOf: mood(s));
        expect(d.displayState, isNot(PetDisplayState.success));
        expect(d.displayState, isNot(PetDisplayState.error));
      }
    });
  });

  group('layouts and legacy animations', () {
    final p = pack(withVisual: visual());

    test('thinking is clipboard, working is typing', () {
      final thinking = project(state: pet(state: PetStateName.thinking), moodOf: mood(PetStateName.thinking), packOf: p);
      final working = project(state: pet(state: PetStateName.working, tier: 1), moodOf: mood(PetStateName.working), packOf: p);
      expect(thinking.layout, PetLayoutId.clipboard);
      expect(thinking.overlayClip, PetOverlayClip.clipboardLoop);
      expect(working.layout, PetLayoutId.typing);
      expect(working.overlayClip, PetOverlayClip.typingScene);
    });

    test('sweeping and carrying keep their old art', () {
      final sweeping = project(state: pet(state: PetStateName.sweeping), moodOf: mood(PetStateName.sweeping), packOf: p);
      expect(sweeping.displayState, PetDisplayState.working);
      expect(sweeping.phase, PetWorkingPhase.maintenance);
      expect(sweeping.legacyAnim, 'sweeping');
      expect(sweeping.overlayClip, PetOverlayClip.none);
    });

    test('sleeping stays idle with its old animation', () {
      final d = project(state: pet(state: PetStateName.sleeping), moodOf: mood(PetStateName.sleeping), packOf: p);
      expect(d.displayState, PetDisplayState.idle);
      expect(d.legacyAnim, 'sleeping');
    });
  });

  group('start entry phase', () {
    test('first working frame opens start', () {
      final d = project(
        state: pet(state: PetStateName.working, tier: 1),
        moodOf: mood(PetStateName.working),
        previousDisplay: PetDisplayState.idle,
      );
      expect(d.displayState, PetDisplayState.start);
    });

    test('start lasts its own clock, then working', () {
      final at = t0.add(const Duration(milliseconds: 100));
      final still = project(
        state: pet(state: PetStateName.working, tier: 1),
        moodOf: mood(PetStateName.working),
        now: at,
        previousDisplay: PetDisplayState.start,
        previousSince: t0.millisecondsSinceEpoch,
      );
      expect(still.displayState, PetDisplayState.start);
      final done = project(
        state: pet(state: PetStateName.working, tier: 1),
        moodOf: mood(PetStateName.working),
        now: t0.add(const Duration(milliseconds: 500)),
        previousDisplay: PetDisplayState.start,
        previousSince: t0.millisecondsSinceEpoch,
      );
      expect(done.displayState, PetDisplayState.working);
    });

    test('a host attaching mid-work does not replay start', () {
      final d = project(state: pet(state: PetStateName.working, tier: 1), moodOf: mood(PetStateName.working));
      expect(d.displayState, PetDisplayState.working);
    });
  });

  group('execution identity', () {
    test('no running edge means no generation', () {
      final d = project(state: pet(state: PetStateName.idle), moodOf: mood(PetStateName.idle));
      expect(d.runGeneration, 0);
      expect(d.taskIdentity?.runStartedAtMs, isNull);
    });

    test('same run is stable, a new run differs', () {
      final run = PetRun(local, 's1', since: t0);
      final a = project(state: pet(state: PetStateName.working), moodOf: mood(PetStateName.working), signalsOf: signals(runs: [run]));
      final b = project(state: pet(state: PetStateName.working), moodOf: mood(PetStateName.working), signalsOf: signals(runs: [run]));
      final c = project(
        state: pet(state: PetStateName.working),
        moodOf: mood(PetStateName.working),
        signalsOf: signals(runs: [PetRun(local, 's1', since: t0.add(const Duration(seconds: 3)))]),
      );
      expect(a.runGeneration, isNot(0));
      expect(a.runGeneration, b.runGeneration);
      expect(a.runGeneration, isNot(c.runGeneration));
    });
  });

  group('delivery versions', () {
    test('revision moves only when the content does', () {
      final tracker = PresentationRevisionTracker();
      expect(tracker.observe('a'), 1);
      expect(tracker.observe('a'), 1);
      expect(tracker.observe('b'), 2);
      expect(tracker.observe('a'), 3);
      tracker.reset();
      expect(tracker.observe('a'), 1);
    });

    test('every clip start gets a new token, and old callbacks are refused', () {
      final seq = ClipTokenSequence();
      final a = seq.next(producerId: 'dart-x', revision: 1, clip: PetOverlayClip.idleBreath);
      final b = seq.next(producerId: 'dart-x', revision: 1, clip: PetOverlayClip.idleBreath);
      expect(a, isNot(b));
      expect(a, contains('idleBreath'));
      expect(ClipTokenSequence.accepts(a, b), isFalse);
      expect(ClipTokenSequence.accepts(a, a), isTrue);
      expect(ClipTokenSequence.accepts(null, a), isFalse);
    });
  });

  group('pack compatibility', () {
    test('a pack without visual keeps roaming and has no new layouts', () {
      final old = pack();
      expect(old.visual, isNull);
      expect(old.visualProblem, isNull);
      expect(old.roamEnabled, isTrue);
    });

    test('a pack with visual is a new character: no roam', () {
      final p = pack(withVisual: visual());
      expect(p.visual, isNotNull);
      expect(p.visual!.usable, isTrue);
      expect(p.roamEnabled, isFalse);
      expect(p.visual!.layoutOf(PetLayoutId.typing)!.canvas.width, 900);
    });
  });
}
