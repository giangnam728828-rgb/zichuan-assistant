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
}) =>
    MascotPlayCommand(actor: actor, actionId: action, facing: facing, loop: loop, speed: speed, onDone: onDone);

void main() {
  late QAnimationLibrary library;

  setUpAll(() {
    final raw = File('assets/pets/zichuan-q/manifest.json').readAsStringSync();
    library = QAnimationLibrary.parse(raw);
  });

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

  test('a non-looping clip fires onDone once and holds the last frame', () {
    final manifest = jsonEncode({
      'canvas': {'w': 640, 'h': 720},
      'anchor': {'x': 320, 'baseline': 712},
      'actors': {
        'a': {
          'hitBounds': [10, 10, 100, 200],
          'actions': {
            'idle_breathe': {
              'loop': false,
              'directions': {
                'front': {
                  'frames': [
                    {'file': 'zichuan-q-a/idle/frame_000.png', 'ms': 100, 'alphaBounds': [10, 10, 100, 200]},
                    {'file': 'zichuan-q-a/idle/frame_001.png', 'ms': 100, 'alphaBounds': [10, 10, 100, 200]},
                  ],
                },
              },
            },
          },
        },
      },
    });
    final custom = QAnimationLibrary.parse(manifest);
    var now = 0;
    var done = 0;
    final c = QSequenceAnimationController(library: custom, clock: () => now);
    c.play(cmd(MascotActorId.a, MascotActions.idleBreathe, MascotFacing.left, loop: false, onDone: () => done++));
    c.advance(0);
    expect(c.frameOf(MascotActorId.a)!.index, 0);
    now = 100;
    c.advance(now);
    expect(c.frameOf(MascotActorId.a)!.index, 1);
    expect(c.frameOf(MascotActorId.a)!.finished, isFalse);
    now = 250;
    c.advance(now);
    expect(c.frameOf(MascotActorId.a)!.index, 1);
    expect(c.frameOf(MascotActorId.a)!.finished, isTrue);
    expect(done, 1);
    // More advances do not fire again.
    now = 500;
    c.advance(now);
    expect(done, 1);
  });

  test('an action with no Q art goes to the fallback instead of reusing walk', () {
    var now = 0;
    final fallback = RecordingMascotAnimationController();
    final c = QSequenceAnimationController(library: library, fallback: fallback, clock: () => now);
    c.play(cmd(MascotActorId.a, MascotActions.workType, MascotFacing.right));
    expect(fallback.played.single.actionId, MascotActions.workType);
    expect(c.frameOf(MascotActorId.a), isNull);
  });

  test('stop and dispose clear frames without throwing', () {
    var now = 0;
    final c = QSequenceAnimationController(library: library, clock: () => now);
    c.play(cmd(MascotActorId.a, MascotActions.moveWalk, MascotFacing.left));
    c.advance(0);
    expect(c.frameOf(MascotActorId.a), isNotNull);
    c.stop(MascotActorId.a);
    expect(c.frameOf(MascotActorId.a), isNull);
    c.play(cmd(MascotActorId.b, MascotActions.moveWalk, MascotFacing.right));
    c.dispose();
    c.advance(1000);
    expect(c.frames, isEmpty);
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
}
