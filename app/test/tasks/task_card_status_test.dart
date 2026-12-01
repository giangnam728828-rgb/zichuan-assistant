// V5.0.4 · P1 · 8：任务工作台不再重复状态文字。
//
// 三个已知的重复：
// - 议会完成时 currentStep 就是「已完成」，卡片又拼一次阶段 → 「已完成 · 已完成」；
// - 团队没拆子任务时 currentStep 是「任务图 0/0」；
// - 失败时步骤里已经写了原因，阶段又补一个「已失败」。

import 'package:dsh_app/collab/collab_task_context.dart';
import 'package:dsh_app/ui/tasks/task_center_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart' show loadTestFonts, testApp;

final _now = DateTime(2026, 11, 30, 12);

final class _FixedTasks extends CollabTaskNotifier {
  _FixedTasks(this.tasks);

  final Map<String, CollabTaskContext> tasks;

  @override
  Map<String, CollabTaskContext> build() => tasks;
}

/// 卡片里的文字：分组标题也含阶段名，断言必须限定在卡片内。
Finder _inCard(String text) => find.descendant(of: find.byType(Card), matching: find.textContaining(text));

Future<void> _pump(WidgetTester tester, List<CollabTaskContext> tasks) async {
  await tester.pumpWidget(
    testApp(
      const TaskCenterPage(),
      overrides: [collabTaskProvider.overrideWith(() => _FixedTasks({for (final task in tasks) task.id: task}))],
    ),
  );
  await tester.pump();
}

CollabTaskContext _task({
  required String id,
  required String kind,
  CollabTaskStage stage = CollabTaskStage.done,
  String step = '',
  List<CollabTaskItem> items = const [],
  String? failure,
}) => CollabTaskContext(
  id: id,
  conversationId: 'conv-$id',
  kind: kind,
  goal: '把这一版改到能上线',
  stage: stage,
  currentStep: step,
  items: items,
  failure: failure,
  createdAt: _now,
  updatedAt: _now,
);

void main() {
  setUpAll(loadTestFonts);

  testWidgets('议会完成：阶段只说一次', (tester) async {
    await _pump(tester, [
      _task(id: 'c1', kind: 'council', stage: CollabTaskStage.done, step: '已完成'),
    ]);

    expect(_inCard('已完成'), findsOneWidget, reason: '不能再出现「已完成 · 已完成」');
    expect(_inCard('已完成 · 已完成'), findsNothing);
  });

  testWidgets('团队没有子任务：不显示 0/0', (tester) async {
    await _pump(tester, [
      _task(id: 't1', kind: 'team', stage: CollabTaskStage.planning, step: '主管在安排'),
    ]);

    expect(_inCard('0/0'), findsNothing);
    expect(_inCard('任务图'), findsNothing);
    expect(_inCard('主管在安排'), findsOneWidget);
    expect(_inCard('规划中'), findsOneWidget);
  });

  testWidgets('有子任务：进度只出现一次，阶段照常', (tester) async {
    await _pump(tester, [
      _task(
        id: 't2',
        kind: 'team',
        stage: CollabTaskStage.running,
        step: '任务图 2/3 · 审查中',
        items: [
          CollabTaskItem(id: 'a', title: '读代码', owner: '研究员', status: CollabTaskStage.done),
          CollabTaskItem(id: 'b', title: '改实现', owner: '实现者', status: CollabTaskStage.done),
          CollabTaskItem(id: 'c', title: '审查', owner: '审查者', status: CollabTaskStage.running),
        ],
      ),
    ]);

    expect(_inCard('2/3'), findsOneWidget);
    expect(_inCard('进行中'), findsOneWidget);
    expect(_inCard('负责人 审查者'), findsOneWidget);
  });

  testWidgets('失败：原因保留，阶段不重复', (tester) async {
    await _pump(tester, [
      _task(
        id: 'c2',
        kind: 'council',
        stage: CollabTaskStage.failed,
        step: '失败：审计没过',
        failure: '审计没过',
      ),
    ]);

    expect(_inCard('失败：审计没过'), findsOneWidget);
    expect(_inCard('已失败'), findsNothing, reason: '阶段与原因说的是同一件事');
  });

  testWidgets('展开后仍保留完整目标与子任务', (tester) async {
    await _pump(tester, [
      _task(
        id: 't3',
        kind: 'team',
        stage: CollabTaskStage.running,
        step: '任务图 1/1',
        items: [CollabTaskItem(id: 'a', title: '读代码', owner: '研究员', status: CollabTaskStage.running)],
      ),
    ]);

    await tester.tap(find.byKey(const ValueKey('task-open')).first);
    await tester.pump(const Duration(milliseconds: 260));
    expect(find.text('完整目标'), findsOneWidget);
    expect(find.text('子任务'), findsOneWidget);
    expect(find.textContaining('读代码'), findsWidgets);
  });
}
