import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_animation.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/q_sequence_animation.dart';
import 'package:flutter_test/flutter_test.dart';

MascotPlayCommand cmd(
  MascotActorId actor,
  String action,
  MascotFacing facing, {
  bool loop = true,
  double speed = 1,
  void Function()? onDone,
}) => MascotPlayCommand(actor: actor, actionId: action, facing: facing, loop: loop, speed: speed, onDone: onDone);

void main() {
  late QAnimationLibrary library;

  setUpAll(() {
    final raw = File('assets/pets/zichuan-q/manifest.json').readAsStringSync();
    library = QAnimationLibrary.parse(raw);
  });

  group('manifest geometry and directions', () {
    test('the shared manifest exposes A/B walk left and right: 8 frames, 110 ms, loop', () {
      for (final actor in MascotActorId.values) {
        for (final facing in MascotFacing.values) {
          final clip = library.clip(actor, 'walk', facing);
          expect(clip, isNotNull, reason: '$actor/$facing');
          expect(clip!.frames.length, 8);
          expect(clip.frames.every((f) => f.ms == 110), isTrue);
          expect(clip.loop, isTrue);
          expect(clip.totalMs, 880);
          expect(clip.frames.first.asset, startsWith('assets/pets/zichuan-q-${actor.name}/walk_${facing.name}/frame_000'));
        }
      }
      // P2：hitBounds 改为按正式 idle 帧并集计算，不再用 walk 帧并集。
      expect(library.hitBoundsOf(MascotActorId.a), [174, 151, 293, 561]);
      expect(library.hitBoundsOf(MascotActorId.b), [221, 151, 198, 561]);
      expect(library.canvas, (w: 640, h: 720));
      expect(library.anchor, (x: 320, baseline: 712));
    });

    test('turn resolves front_left / front_right for A and B, 6 frames each', () {
      for (final actor in MascotActorId.values) {
        final left = library.clip(actor, 'turn', MascotFacing.left);
        final right = library.clip(actor, 'turn', MascotFacing.right);
        expect(left, isNotNull, reason: '$actor front_left');
        expect(right, isNotNull, reason: '$actor front_right');
        expect(left!.direction, 'front_left');
        expect(right!.direction, 'front_right');
        expect(left.frames.length, 6);
        expect(right.frames.length, 6);
        expect(left.loop, isFalse);
        expect(left.totalMs, 720);
        expect(left.frames.first.asset, contains('/turn/front_left/frame_000.png'));
        expect(right.frames.first.asset, contains('/turn/front_right/frame_000.png'));
      }
    });

    test('the three direction spaces never fall back into each other', () {
      expect(qDirectionFor('walk', MascotFacing.left).wire, 'left');
      expect(qDirectionFor('start_walk', MascotFacing.right).wire, 'right');
      expect(qDirectionFor('turn', MascotFacing.left).wire, 'front_left');
      expect(qDirectionFor('turn', MascotFacing.right).wire, 'front_right');
      expect(qDirectionFor('idle_breathe', MascotFacing.left).wire, 'front');
      expect(qDirectionFor('turn', MascotFacing.left).kind, QDirectionKind.turn);
      expect(qDirectionFor('walk', MascotFacing.left).kind, QDirectionKind.locomotion);

      // A manifest with only `front` walk frames must NOT be used for a
      // left/right request (no cross-space fallback).
      final frontOnly = jsonEncode({
        'canvas': {'w': 640, 'h': 720},
        'anchor': {'x': 320, 'baseline': 712},
        'actors': {
          'a': {
            'actions': {
              'walk': {
                'loop': true,
                'directions': {
                  'front': {
                    'frames': [
                      {'file': 'x/front.png', 'ms': 100, 'alphaBounds': [0, 0, 1, 1]},
                    ],
                  },
                },
              },
            },
          },
        },
      });
      final strict = QAnimationLibrary.parse(frontOnly);
      expect(strict.clip(MascotActorId.a, 'walk', MascotFacing.left), isNull);
      expect(strict.clip(MascotActorId.a, 'walk', MascotFacing.right), isNull);
    });

    test('every QFrameSnapshot keeps the runtime facing behind the turn direction', () {
      var now = 0;
      final c = QSequenceAnimationController(library: library, clock: () => now);
      c.play(cmd(MascotActorId.a, MascotActions.moveTurn, MascotFacing.right, loop: false));
      final snap = c.frameOf(MascotActorId.a)!;
      expect(snap.requestedFacing, MascotFacing.right);
      expect(snap.direction.kind, QDirectionKind.turn);
      expect(snap.direction.wire, 'front_right');
    });
  });

  group('frame progression', () {
    test('advances one frame per 110 ms, loops at 880 ms, and keeps A/B independent', () {
      var now = 1000;
      final c = QSequenceAnimationController(library: library, clock: () => now);
      c.play(cmd(MascotActorId.a, MascotActions.moveWalk, MascotFacing.left));
      c.play(cmd(MascotActorId.b, MascotActions.moveWalk, MascotFacing.right));

      c.advance(now);
      expect(c.frameOf(MascotActorId.a)!.index, 0);
      expect(c.frameOf(MascotActorId.b)!.index, 0);
      expect(c.frameOf(MascotActorId.a)!.clip.direction, 'left');
      expect(c.frameOf(MascotActorId.b)!.clip.direction, 'right');

      now += 110;
      c.advance(now);
      expect(c.frameOf(MascotActorId.a)!.index, 1);
      expect(c.frameOf(MascotActorId.b)!.index, 1);

      // B restarts alone: A keeps its own timeline.
      now += 220;
      c.play(cmd(MascotActorId.b, MascotActions.moveWalk, MascotFacing.right));
      c.advance(now);
      expect(c.frameOf(MascotActorId.a)!.index, 3);
      expect(c.frameOf(MascotActorId.b)!.index, 0);

      // 880 ms from A's start is exactly one loop.
      now = 1000 + 880;
      c.advance(now);
      expect(c.frameOf(MascotActorId.a)!.index, 0);
    });

    test('idle_breathe advances for both actors (4 frames, 200 ms each)', () {
      var now = 0;
      final c = QSequenceAnimationController(library: library, clock: () => now);
      for (final actor in MascotActorId.values) {
        c.play(cmd(actor, MascotActions.idleBreathe, MascotFacing.left));
      }
      for (var step = 0; step < 4; step++) {
        c.advance(step * 200);
        for (final actor in MascotActorId.values) {
          expect(c.frameOf(actor)!.index, step, reason: '$actor step $step');
          expect(c.frameOf(actor)!.direction.wire, 'front');
        }
      }
      c.advance(800);
      for (final actor in MascotActorId.values) {
        expect(c.frameOf(actor)!.index, 0, reason: '$actor loops');
      }
    });

    test('A and B turn in opposite directions on independent timelines', () {
      var now = 0;
      final c = QSequenceAnimationController(library: library, clock: () => now);
      c.play(cmd(MascotActorId.a, MascotActions.moveTurn, MascotFacing.left, loop: false));
      c.play(cmd(MascotActorId.b, MascotActions.moveTurn, MascotFacing.right, loop: false));
      c.advance(0);
      expect(c.frameOf(MascotActorId.a)!.clip.direction, 'front_left');
      expect(c.frameOf(MascotActorId.b)!.clip.direction, 'front_right');

      now = 720;
      c.advance(now);
      expect(c.frameOf(MascotActorId.a)!.index, 5);
      expect(c.frameOf(MascotActorId.b)!.index, 5);
      expect(c.frameOf(MascotActorId.a)!.finished, isTrue);
      expect(c.frameOf(MascotActorId.b)!.finished, isTrue);

      // One actor gets a new command; the other keeps its finished last frame.
      c.play(cmd(MascotActorId.b, MascotActions.idleBreathe, MascotFacing.right));
      c.advance(720);
      expect(c.frameOf(MascotActorId.a)!.index, 5);
      expect(c.frameOf(MascotActorId.a)!.finished, isTrue);
      expect(c.frameOf(MascotActorId.b)!.index, 0);
      expect(c.frameOf(MascotActorId.b)!.finished, isFalse);
    });

    test('speed scales the timeline rather than the stored frame durations', () {
      var now = 0;
      final c = QSequenceAnimationController(library: library, clock: () => now);
      c.play(cmd(MascotActorId.a, MascotActions.moveWalk, MascotFacing.left, speed: 2));
      c.advance(0);
      expect(c.frameOf(MascotActorId.a)!.index, 0);
      now = 54; // 54 * 2 = 108 ms, still inside frame 0
      c.advance(now);
      expect(c.frameOf(MascotActorId.a)!.index, 0);
      now = 55; // 110 ms at 2x → frame 1
      c.advance(now);
      expect(c.frameOf(MascotActorId.a)!.index, 1);
    });
  });

  group('one-shot completion', () {
    test('idle_blink fires onDone once, holds the last frame and stops advancing', () {
      var now = 0;
      var done = 0;
      final c = QSequenceAnimationController(library: library, clock: () => now);
      c.play(cmd(MascotActorId.a, MascotActions.idleBlink, MascotFacing.left, loop: false, onDone: () => done++));
      c.advance(0);
      now = 100;
      c.advance(now);
      now = 200;
      c.advance(now);
      expect(c.frameOf(MascotActorId.a)!.index, 2);
      expect(c.frameOf(MascotActorId.a)!.finished, isFalse);
      expect(done, 0);

      now = 300;
      c.advance(now);
      expect(c.frameOf(MascotActorId.a)!.finished, isTrue);
      expect(done, 1);

      // The frame stays; later advances neither move it nor fire again.
      for (final t in [400, 1000, 100000]) {
        c.advance(t);
        expect(c.frameOf(MascotActorId.a)!.index, 2);
        expect(c.frameOf(MascotActorId.a)!.finished, isTrue);
      }
      expect(done, 1);
    });

    test('start_walk and stop_walk are one-shot and report exactly once', () {
      for (final action in ['start_walk', 'stop_walk']) {
        for (final actor in MascotActorId.values) {
          var now = 0;
          var done = 0;
          final c = QSequenceAnimationController(library: library, clock: () => now);
          c.play(cmd(actor, action, MascotFacing.left, loop: false, onDone: () => done++));
          final total = library.clip(actor, action, MascotFacing.left)!.totalMs;
          c.advance(0);
          now = total - 1;
          c.advance(now);
          expect(done, 0, reason: '$actor/$action before end');
          now = total;
          c.advance(now);
          expect(done, 1, reason: '$actor/$action at end');
          c.advance(total + 5000);
          expect(done, 1, reason: '$actor/$action after end');
          expect(c.frameOf(actor)!.finished, isTrue);
        }
      }
    });

    test('a new command replaces the finished last frame', () {
      var now = 0;
      final c = QSequenceAnimationController(library: library, clock: () => now);
      c.play(cmd(MascotActorId.a, MascotActions.idleBlink, MascotFacing.left, loop: false));
      c.advance(0);
      c.advance(1000);
      expect(c.frameOf(MascotActorId.a)!.finished, isTrue);
      expect(c.frameOf(MascotActorId.a)!.actionId, MascotActions.idleBlink);

      c.play(cmd(MascotActorId.a, MascotActions.moveWalk, MascotFacing.left));
      final replaced = c.frameOf(MascotActorId.a)!;
      expect(replaced.actionId, MascotActions.moveWalk);
      expect(replaced.index, 0);
      expect(replaced.finished, isFalse);
    });

    test('a single-frame non-looping clip finishes immediately and is not advanced again', () {
      final manifest = jsonEncode({
        'canvas': {'w': 640, 'h': 720},
        'anchor': {'x': 320, 'baseline': 712},
        'actors': {
          'a': {
            'actions': {
              'tap': {
                'loop': false,
                'directions': {
                  'front': {
                    'frames': [
                      {'file': 'x/one.png', 'ms': 100, 'alphaBounds': [0, 0, 10, 10]},
                    ],
                  },
                },
              },
            },
          },
        },
      });
      final lib = QAnimationLibrary.parse(manifest);
      var done = 0;
      final c = QSequenceAnimationController(library: lib, clock: () => 0);
      c.play(cmd(MascotActorId.a, 'tap', MascotFacing.left, loop: false, onDone: () => done++));
      c.advance(0);
      expect(done, 1);
      expect(c.frameOf(MascotActorId.a)!.finished, isTrue);
      c.advance(10000);
      expect(done, 1);
    });
  });

  group('loop authority', () {
    test('manifest loop wins for every mapped action', () {
      expect(library.clip(MascotActorId.a, 'idle_breathe', MascotFacing.left)!.loop, isTrue);
      expect(library.clip(MascotActorId.a, 'idle_blink', MascotFacing.left)!.loop, isFalse);
      expect(library.clip(MascotActorId.a, 'start_walk', MascotFacing.left)!.loop, isFalse);
      expect(library.clip(MascotActorId.a, 'stop_walk', MascotFacing.left)!.loop, isFalse);
      expect(library.clip(MascotActorId.a, 'walk', MascotFacing.left)!.loop, isTrue);
      expect(library.clip(MascotActorId.a, 'turn', MascotFacing.left)!.loop, isFalse);
    });

    test('a conflicting command loop value is rejected, never silently ignored', () {
      final c = QSequenceAnimationController(library: library, clock: () => 0);
      expect(
        () => c.play(cmd(MascotActorId.a, MascotActions.idleBreathe, MascotFacing.left, loop: false)),
        throwsArgumentError,
        reason: 'idle_breathe is a manifest loop',
      );
      expect(
        () => c.play(cmd(MascotActorId.a, MascotActions.idleBlink, MascotFacing.left, loop: true)),
        throwsArgumentError,
        reason: 'idle_blink is one-shot',
      );
      expect(c.frames, isEmpty, reason: 'a rejected command must not leave a partial playback');
    });
  });

  group('fallback, pause and teardown', () {
    test('an action with no Q art goes to the fallback instead of reusing walk', () {
      var now = 0;
      final fallback = RecordingMascotAnimationController();
      final c = QSequenceAnimationController(library: library, fallback: fallback, clock: () => now);
      c.play(cmd(MascotActorId.a, MascotActions.workType, MascotFacing.right));
      expect(fallback.played.single.actionId, MascotActions.workType);
      expect(c.frameOf(MascotActorId.a), isNull);
    });

    test('pause freezes the frame; resume continues instead of jumping or replaying', () {
      var now = 1000;
      final c = QSequenceAnimationController(library: library, clock: () => now);
      c.play(cmd(MascotActorId.a, MascotActions.moveWalk, MascotFacing.left));
      c.advance(1000);
      now = 1220; // frame 2
      c.advance(now);
      expect(c.frameOf(MascotActorId.a)!.index, 2);

      c.pause(1220);
      expect(c.isPaused, isTrue);
      c.advance(9000);
      expect(c.frameOf(MascotActorId.a)!.index, 2, reason: 'paused clock must not advance');

      c.resume(9000);
      expect(c.isPaused, isFalse);
      c.advance(9000);
      expect(c.frameOf(MascotActorId.a)!.index, 2, reason: 'resume starts from the frozen frame');
      c.advance(9110);
      expect(c.frameOf(MascotActorId.a)!.index, 3, reason: 'next 110 ms advances one frame');
    });

    test('pause does not revive a finished one-shot', () {
      var now = 0;
      var done = 0;
      final c = QSequenceAnimationController(library: library, clock: () => now);
      c.play(cmd(MascotActorId.a, MascotActions.idleBlink, MascotFacing.left, loop: false, onDone: () => done++));
      c.advance(0);
      c.advance(1000);
      expect(done, 1);
      c.pause(1000);
      c.resume(5000);
      c.advance(9000);
      expect(done, 1);
      expect(c.frameOf(MascotActorId.a)!.index, 2);
      expect(c.frameOf(MascotActorId.a)!.finished, isTrue);
    });

    test('stop and dispose clear frames without throwing or leaving callbacks', () {
      final c = QSequenceAnimationController(library: library, clock: () => 0);
      c.play(cmd(MascotActorId.a, MascotActions.moveWalk, MascotFacing.left));
      c.advance(0);
      expect(c.frameOf(MascotActorId.a), isNotNull);
      c.stop(MascotActorId.a);
      expect(c.frameOf(MascotActorId.a), isNull);

      c.play(cmd(MascotActorId.b, MascotActions.moveWalk, MascotFacing.right));
      c.dispose();
      c.advance(1000);
      expect(c.frames, isEmpty);
      // Play after dispose is a no-op, not a crash.
      c.play(cmd(MascotActorId.b, MascotActions.idleBreathe, MascotFacing.left));
      expect(c.frames, isEmpty);
    });
  });
}
