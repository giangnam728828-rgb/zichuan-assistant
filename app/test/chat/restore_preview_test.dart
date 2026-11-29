// 冷启动预览卡片（v4.5 · 遗留项）：标题、相对时间、最后三行、两个动作。
//
// 这张卡片出现在聊天/团队/议会的「恢复中」位置，内容只有纯文本——它的任务
// 是让用户一眼看到「上次停在哪」，不是把会话重画一遍。

import 'package:dsh_app/state/render_snapshot.dart';
import 'package:dsh_app/ui/chat/shared/restore_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

RenderSnapshot _snapshot({int lines = 5, RenderSnapshotMode mode = RenderSnapshotMode.chat}) => RenderSnapshot(
  mode: mode,
  id: 's1',
  title: '重构输入栏',
  subtitle: '3 位队友',
  savedAt: DateTime.now().subtract(const Duration(minutes: 12)),
  lines: [
    for (var i = 0; i < lines; i++)
      SnapshotLine(mine: i.isEven, author: i.isEven ? '' : '研究员', text: '第 $i 条内容'),
  ],
);

void main() {
  test('相对时间：分钟、小时、天', () {
    final now = DateTime(2026, 11, 29, 12);
    String at(Duration ago) => RestorePreview.ago(now.subtract(ago), now: now);
    expect(at(const Duration(seconds: 20)), '刚刚');
    expect(at(const Duration(minutes: 12)), '12 分钟前');
    expect(at(const Duration(hours: 3)), '3 小时前');
    expect(at(const Duration(days: 2)), '2 天前');
  });

  testWidgets('只画最后三行，标题与时间在', (tester) async {
    await tester.pumpWidget(testApp(Scaffold(body: Center(child: RestorePreview(snapshot: _snapshot())))));

    expect(find.byKey(const ValueKey('restore-preview')), findsOneWidget);
    expect(find.textContaining('上次的对话'), findsOneWidget);
    expect(find.textContaining('12 分钟前'), findsOneWidget);
    expect(find.text('重构输入栏'), findsOneWidget);
    // 5 行里只画最后 3 行。
    expect(find.textContaining('第 2 条内容'), findsOneWidget);
    expect(find.textContaining('第 1 条内容'), findsNothing);
    expect(find.byKey(const ValueKey('restore-preview-restoring')), findsOneWidget);
  });

  testWidgets('团队/议会的标题不同', (tester) async {
    await tester.pumpWidget(
      testApp(Scaffold(body: Center(child: RestorePreview(snapshot: _snapshot(mode: RenderSnapshotMode.team))))),
    );
    expect(find.textContaining('上次的团队'), findsOneWidget);
  });

  testWidgets('恢复失败时可点「继续」，也可以关掉', (tester) async {
    var opened = 0;
    var dismissed = 0;
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Center(
            child: RestorePreview(
              snapshot: _snapshot(),
              restoring: false,
              onOpen: () => opened++,
              onDismiss: () => dismissed++,
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('restore-preview-restoring')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('restore-preview-open')));
    await tester.tap(find.byKey(const ValueKey('restore-preview-dismiss')));
    await tester.pump();

    expect(opened, 1);
    expect(dismissed, 1);
  });

  testWidgets('按钮不低于 44dp 触控', (tester) async {
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Center(child: RestorePreview(snapshot: _snapshot(), restoring: false, onOpen: () {})),
        ),
      ),
    );
    final size = tester.getSize(find.byKey(const ValueKey('restore-preview-open')));
    expect(size.height, greaterThanOrEqualTo(44));
  });
}
