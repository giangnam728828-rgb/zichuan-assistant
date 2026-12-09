import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_animation.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/q_sequence_animation.dart';
import 'package:flutter_test/flutter_test.dart';

/// P2 正式资源包的结构契约：A/B × 全部动作 × 全部方向，167 帧。
///
/// 这里只读 manifest 与磁盘 PNG；像素级 alpha 校验在
/// `tooling/pets/test_q_p2_assets.py` 与 `--verify-p2` 里做。
const _expectedCounts = <String, Map<String, int>>{
  'idle_breathe': {'front': 4},
  'idle_blink': {'front': 3},
  'start_walk': {'left': 4, 'right': 4},
  'stop_walk': {'left': 4, 'right': 4},
  'walk': {'left': 8, 'right': 8},
  'walk_v3': {'left': 8, 'right': 8},
  'turn': {'front_left': 6, 'front_right': 6},
  'tap': {'front': 3},
  'wave': {'front': -1}, // A=5, B=4；下面按角色精确检查
  'touch': {'front': 3},
  'drag_lift': {'front': 3},
  'drag_land': {'front': 3},
};

const _expectedMs = <String, int>{
  'idle_breathe': 200,
  'idle_blink': 100,
  'start_walk': 110,
  'stop_walk': 110,
  'walk': 110,
  'walk_v3': 110,
  'turn': 120,
  'tap': 130,
  'wave': 150,
  'touch': 130,
  'drag_lift': 150,
  'drag_land': 150,
};

const _loop = <String, bool>{
  'idle_breathe': true,
  'idle_blink': false,
  'start_walk': false,
  'stop_walk': false,
  'walk': true,
  'walk_v3': true,
  'turn': false,
  'tap': false,
  'wave': false,
  'touch': false,
  'drag_lift': false,
  'drag_land': false,
};

Map<String, dynamic> _manifest() =>
    jsonDecode(File('assets/pets/zichuan-q/manifest.json').readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> _action(Map<String, dynamic> manifest, String actor, String action) {
  final actors = manifest['actors'] as Map<String, dynamic>;
  final actions = (actors[actor] as Map<String, dynamic>)['actions'] as Map<String, dynamic>;
  return actions[action] as Map<String, dynamic>;
}

Map<String, dynamic> _direction(Map<String, dynamic> action, String direction) =>
    (action['directions'] as Map<String, dynamic>)[direction] as Map<String, dynamic>;

void main() {
  late Map<String, dynamic> manifest;

  setUpAll(() {
    manifest = _manifest();
  });

  test('manifest is versioned and exposes A/B with every formal action', () {
    expect(manifest['schema'], 2);
    expect(manifest['version'], 'p2-2026-12-09-final-cleanup-1');
    expect(manifest['canvas'], {'w': 640, 'h': 720});
    expect(manifest['anchor'], {'x': 320, 'baseline': 712});
    final actors = manifest['actors'] as Map<String, dynamic>;
    expect(actors.keys.toSet(), {'a', 'b'});
    for (final actor in ['a', 'b']) {
      final actions = ((actors[actor] as Map<String, dynamic>)['actions'] as Map<String, dynamic>);
      expect(actions.keys.toSet(), _expectedCounts.keys.toSet(), reason: actor);
    }
  });

  test('every action/direction has the official frame count, ms and loop flag', () {
    for (final actor in ['a', 'b']) {
      for (final entry in _expectedCounts.entries) {
        final action = _action(manifest, actor, entry.key);
        expect(action['loop'], _loop[entry.key], reason: '$actor/${entry.key}/loop');
        for (final dir in entry.value.keys) {
          final clip = _direction(action, dir);
          final frames = clip['frames'] as List;
          final expected = entry.key == 'wave' ? (actor == 'a' ? 5 : 4) : entry.value[dir]!;
          expect(frames.length, expected, reason: '$actor/${entry.key}/$dir');
          expect(clip['frameMs'], List.filled(expected, _expectedMs[entry.key]),
              reason: '$actor/${entry.key}/$dir frameMs');
          for (var i = 0; i < frames.length; i++) {
            final frame = frames[i] as Map<String, dynamic>;
            expect(frame['order'], i);
            expect(frame['ms'], _expectedMs[entry.key]);
          }
        }
      }
    }
  });

  test('idle_blink is one-shot, not a loop; turn keeps front_left/front_right', () {
    for (final actor in ['a', 'b']) {
      expect(_action(manifest, actor, 'idle_blink')['loop'], isFalse);
      expect(_action(manifest, actor, 'idle_blink')['oneShot'], isTrue);
      final turn = _action(manifest, actor, 'turn');
      expect((turn['directions'] as Map).keys.toSet(), {'front_left', 'front_right'});
      expect(turn['directionSemantics'], isNotNull);
    }
  });

  test('all frame files exist and alphaBounds are XYWH inside the 640x720 canvas', () {
    var total = 0;
    for (final actor in ['a', 'b']) {
      for (final actionName in _expectedCounts.keys) {
        final action = _action(manifest, actor, actionName);
        for (final dir in (action['directions'] as Map<String, dynamic>).keys) {
          final frames = _direction(action, dir)['frames'] as List;
          for (final raw in frames) {
            final frame = raw as Map<String, dynamic>;
            final file = frame['file'] as String;
            expect(file, startsWith('zichuan-q-$actor/'));
            expect(File('assets/pets/$file').existsSync(), isTrue, reason: file);
            final b = (frame['alphaBounds'] as List).cast<int>();
            expect(b.length, 4);
            expect(b[2], greaterThan(0), reason: '$file w');
            expect(b[3], greaterThan(0), reason: '$file h');
            expect(b[0], greaterThanOrEqualTo(0));
            expect(b[1], greaterThanOrEqualTo(0));
            // 如果是 LTRB 被误当 XYWH，y+h 会超过 720；这里把口径钉死。
            expect(b[0] + b[2], lessThanOrEqualTo(640), reason: '$file x+w');
            expect(b[1] + b[3], lessThanOrEqualTo(720), reason: '$file y+h');
            total++;
          }
        }
      }
    }
    expect(total, 167);
  });

  test('stable hitBounds is computed from idle frames, not from a walk frame', () {
    for (final actor in ['a', 'b']) {
      final idleBoxes = <List<int>>[];
      for (final actionName in ['idle_breathe', 'idle_blink']) {
        final action = _action(manifest, actor, actionName);
        for (final raw in (_direction(action, 'front')['frames'] as List)) {
          idleBoxes.add(((raw as Map<String, dynamic>)['alphaBounds'] as List).cast<int>());
        }
      }
      final union = [
        idleBoxes.map((b) => b[0]).reduce((a, b) => a < b ? a : b),
        idleBoxes.map((b) => b[1]).reduce((a, b) => a < b ? a : b),
        idleBoxes.map((b) => b[0] + b[2]).reduce((a, b) => a > b ? a : b),
        idleBoxes.map((b) => b[1] + b[3]).reduce((a, b) => a > b ? a : b),
      ];
      final w = union[2] - union[0];
      final h = union[3] - union[1];
      final ix = (w * 0.06).round().clamp(1, w).toInt();
      final iy = (h * 0.02).round().clamp(1, h).toInt();
      final expected = {
        'x': union[0] + ix,
        'y': union[1] + iy,
        'w': w - 2 * ix,
        'h': h - iy,
      };
      final actual = ((manifest['actors'] as Map<String, dynamic>)[actor] as Map<String, dynamic>)['hitBounds'];
      expect(actual, expected, reason: actor);
    }
    expect(((manifest['actors'] as Map<String, dynamic>)['a'] as Map<String, dynamic>)['hitBounds'],
        {'x': 174, 'y': 151, 'w': 293, 'h': 561});
    expect(((manifest['actors'] as Map<String, dynamic>)['b'] as Map<String, dynamic>)['hitBounds'],
        {'x': 221, 'y': 151, 'w': 198, 'h': 561});
  });

  test('QAnimationLibrary reads all clips; walk-v2 and walk-v3 stay separate', () {
    final library = QAnimationLibrary.parse(jsonEncode(manifest));
    for (final actor in MascotActorId.values) {
      expect(library.clip(actor, 'idle_breathe', MascotFacing.left)!.frames.length, 4);
      expect(library.clip(actor, 'idle_blink', MascotFacing.left)!.loop, isFalse);
      expect(library.clip(actor, 'walk', MascotFacing.left)!.frames.length, 8);
      expect(library.clip(actor, 'walk_v3', MascotFacing.left)!.frames.length, 8);
      expect(library.clip(actor, 'walk_v3', MascotFacing.right)!.frames.length, 8);
      expect(library.clip(actor, 'wave', MascotFacing.left)!.frames.length, actor == MascotActorId.a ? 5 : 4);
      expect(library.clip(actor, 'tap', MascotFacing.left)!.frames.length, 3);
    }
    // walk-v2 仍然被 manifest 引用，walk-v3 是独立动作，不覆盖旧资源。
    final aWalk = _direction(_action(manifest, 'a', 'walk'), 'left')['frames'] as List;
    final aV3 = _direction(_action(manifest, 'a', 'walk_v3'), 'left')['frames'] as List;
    expect((aWalk.first as Map)['file'], 'zichuan-q-a/walk_left/frame_000.png');
    expect((aV3.first as Map)['file'], 'zichuan-q-a/walk_v3/left/frame_000.png');
    expect(_action(manifest, 'a', 'walk')['frozen'], isTrue);
    expect(_action(manifest, 'a', 'walk_v3')['runtimeCandidate'], isTrue);
  });

  test('the controller plays a non-looping idle_blink and fires onDone once', () {
    final library = QAnimationLibrary.parse(jsonEncode(manifest));
    var now = 1000;
    var done = 0;
    final c = QSequenceAnimationController(library: library, clock: () => now);
    c.play(MascotPlayCommand(
      actor: MascotActorId.a,
      actionId: MascotActions.idleBlink,
      facing: MascotFacing.left,
      loop: false,
      speed: 1,
      onDone: () => done++,
    ));
    c.advance(now);
    expect(c.frameOf(MascotActorId.a)!.index, 0);
    now += 100;
    c.advance(now);
    expect(c.frameOf(MascotActorId.a)!.index, 1);
    now += 100;
    c.advance(now);
    expect(c.frameOf(MascotActorId.a)!.index, 2);
    now += 200;
    c.advance(now);
    expect(c.frameOf(MascotActorId.a)!.finished, isTrue);
    expect(c.frameOf(MascotActorId.a)!.index, 2);
    expect(done, 1);
  });
}
