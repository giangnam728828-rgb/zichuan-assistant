// 快照编解码 + 状态同步契约（方案 §4.5/§9）：应用内与悬浮层消费同一份
// 状态数据；坏载荷显式拒绝而不是静默渲染垃圾。
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_director.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/mascot_snapshot.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:flutter_test/flutter_test.dart';

MascotSnapshot _sampleSnapshot({bool withPair = true}) {
  // 无操作 planner：快照样本不掺入默认行为，完全由本测试驱动。
  final director = MascotDirector(
    world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300)),
    planner: (ctx) => MascotBehaviorPlan(decisions: const [], nextCheckMs: null),
  );
  director.tick(0);
  if (withPair) {
    director.stopActor(MascotActorId.b, const Offset(300, 150));
    // 直接通过协调器造一场会话，保证快照带 pair 数据。
    final session = director.coordinator.begin(
      initiator: director.actor(MascotActorId.b),
      receiver: director.actor(MascotActorId.a),
      actionId: MascotActions.pairHug,
      world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300)),
      nowMs: 1000,
    );
    assert(session != null);
  }
  return director.tick(1000);
}

void main() {
  group('编码 → 解码往返', () {
    test('快照完整往返：演员、工作状态、互动一致', () {
      final original = _sampleSnapshot();
      final wire = MascotSnapshotCodec.encode(original);
      expect(wire['v'], mascotSnapshotWireVersion);
      expect(wire['actors'], isA<Map>(), reason: 'a/b 两个演员都在线上');
      expect((wire['actors'] as Map).keys.toSet(), {'a', 'b'});

      final decoded = MascotSnapshotCodec.decode(wire);
      expect(decoded.sequence, original.sequence);
      expect(decoded.work, original.work);
      expect(decoded.actor(MascotActorId.a), original.actor(MascotActorId.a));
      expect(decoded.actor(MascotActorId.b), original.actor(MascotActorId.b));
      expect(decoded.interaction, original.interaction);
      expect(decoded.capturedMs, original.capturedMs);
    });

    test('无互动快照不携带 pair 键，往返后 interaction 为 null', () {
      final original = _sampleSnapshot(withPair: false);
      final wire = MascotSnapshotCodec.encode(original);
      expect(wire.containsKey('pair'), isFalse);
      expect(MascotSnapshotCodec.decode(wire).interaction, isNull);
    });

    test('互动目标位与朝向在线上保留（悬浮层可正确对齐两人）', () {
      final wire = MascotSnapshotCodec.encode(_sampleSnapshot());
      final pair = wire['pair']! as Map<String, Object?>;
      expect(pair['action'], MascotActions.pairHug);
      expect(pair['initiator'], 'b');
      expect(pair['receiver'], 'a');
      expect(pair['initiatorX'], isA<num>());
      expect(pair['initiatorFacing'], isNotNull);
      final decoded = MascotSnapshotCodec.decode(wire);
      expect(
        (decoded.interaction!.initiatorTarget - decoded.interaction!.receiverTarget).distance,
        closeTo(MascotWorld.pairSpacing, 0.01),
      );
    });
  });

  group('坏载荷显式拒绝', () {
    Map<String, Object?> validWire() => MascotSnapshotCodec.encode(_sampleSnapshot());

    test('版本不符拒绝', () {
      final wire = validWire()..['v'] = 99;
      expect(() => MascotSnapshotCodec.decode(wire), throwsFormatException);
    });

    test('缺少演员拒绝', () {
      final wire = validWire()
        ..['actors'] = <String, Object?>{'a': (validWire()['actors']! as Map<String, Object?>)['a']};
      expect(() => MascotSnapshotCodec.decode(wire), throwsFormatException);
    });

    test('未知动作拒绝', () {
      final wire = validWire();
      final actors = Map<String, Object?>.of(wire['actors']! as Map<String, Object?>);
      final a = Map<String, Object?>.of(actors['a']! as Map<String, Object?>)..['action'] = 'dance_macarena';
      actors['a'] = a;
      wire['actors'] = actors;
      expect(() => MascotSnapshotCodec.decode(wire), throwsFormatException);
    });

    test('NaN 坐标拒绝', () {
      final wire = validWire();
      final actors = Map<String, Object?>.of(wire['actors']! as Map<String, Object?>);
      final b = Map<String, Object?>.of(actors['b']! as Map<String, Object?>)..['x'] = double.nan;
      actors['b'] = b;
      wire['actors'] = actors;
      expect(() => MascotSnapshotCodec.decode(wire), throwsFormatException);
    });

    test('pair 槽位放单人动作拒绝', () {
      final wire = validWire()
        ..['pair'] = <String, Object?>{
          'initiator': 'b',
          'receiver': 'a',
          'action': 'move_walk',
          'initiatorX': 1.0,
          'initiatorY': 1.0,
          'receiverX': 2.0,
          'receiverY': 2.0,
          'initiatorFacing': 'right',
          'receiverFacing': 'left',
          'startedMs': 0,
          'phase': 'performing',
        };
      expect(() => MascotSnapshotCodec.decode(wire), throwsFormatException);
    });
  });

  group('两个表面消费同一份数据', () {
    test('同一份编码分别解码出的两个快照相等（应用内 / 悬浮层各自取数）', () {
      final snapshot = _sampleSnapshot();
      final wire = MascotSnapshotCodec.encode(snapshot);
      final forInApp = MascotSnapshotCodec.decode(wire);
      final forOverlay = MascotSnapshotCodec.decode(wire);
      expect(forInApp.actor(MascotActorId.a), forOverlay.actor(MascotActorId.a));
      expect(forInApp.actor(MascotActorId.b), forOverlay.actor(MascotActorId.b));
      expect(forInApp.interaction, forOverlay.interaction);
      expect(forInApp.work, forOverlay.work);
    });

    test('工作状态推进后，两个表面重新取数拿到一致的新状态', () {
      final director = MascotDirector(world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 400, 300)));
      director.tick(0);
      director.applyWork(const MascotWorkState(phase: MascotWorkPhase.working, sequence: 4));
      final wire = MascotSnapshotCodec.encode(director.tick(1000));
      final forInApp = MascotSnapshotCodec.decode(wire);
      final forOverlay = MascotSnapshotCodec.decode(wire);
      expect(forInApp.work.phase, MascotWorkPhase.working);
      expect(forOverlay.work.phase, MascotWorkPhase.working);
      expect(forInApp.actor(MascotActorId.a).state, MascotActorState.working);
      expect(forOverlay.actor(MascotActorId.b).state, MascotActorState.working);
    });
  });
}
