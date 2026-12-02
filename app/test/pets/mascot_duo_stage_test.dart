// 占位舞台 Widget 冒烟测试：全部状态下都能渲染出两个角色占位。
// 不做 golden（平台敏感，CI 门槛排除 golden），占位图形不是美术验收。
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_director.dart';
import 'package:dsh_app/pets/mascot/mascot_snapshot.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:dsh_app/ui/pets/mascot_duo_stage.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

MascotSnapshot _snapshotOf(MascotWorkPhase phase, int sequence) {
  final director = MascotDirector(
    world: MascotWorld(bounds: const Rect.fromLTRB(0, 0, 420, 260)),
    planner: (ctx) => MascotBehaviorPlan(decisions: const [], nextCheckMs: null),
  );
  director.tick(0);
  director.applyWork(MascotWorkState(phase: phase, sequence: sequence));
  return director.tick(1000);
}

void main() {
  const worldSize = Size(420, 260);

  testWidgets('闲置、忙碌、睡眠占位画面都能渲染', (tester) async {
    final frames = <MascotSnapshot>[
      _snapshotOf(MascotWorkPhase.idle, 1),
      _snapshotOf(MascotWorkPhase.working, 2),
      _snapshotOf(MascotWorkPhase.sleeping, 3),
    ];

    for (final snapshot in frames) {
      await tester.pumpWidget(MascotSnapshotStage(snapshot: snapshot, worldSize: worldSize));
      expect(find.byType(MascotSnapshotStage), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('同一 Widget 里换快照不抛异常（渲染消费新状态）', (tester) async {
    await tester.pumpWidget(MascotSnapshotStage(snapshot: _snapshotOf(MascotWorkPhase.idle, 1), worldSize: worldSize));
    await tester.pumpWidget(
      MascotSnapshotStage(snapshot: _snapshotOf(MascotWorkPhase.working, 2), worldSize: worldSize),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('占位世界尺寸参数被接受（世界坐标 ≠ 画布坐标也能渲染）', (tester) async {
    await tester.pumpWidget(
      MascotSnapshotStage(
        snapshot: _snapshotOf(MascotWorkPhase.idle, 1),
        worldSize: const Size(840, 520), // 2 倍世界，验证缩放路径
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
