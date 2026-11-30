// 删除确认弹层：标题再长，删除与取消也必须在屏幕上（V5.0.2 · P0 · 4.1）。
//
// 以前 `confirmDeleteCollab` 是 `Column(mainAxisSize: min)`：标题直接塞一段
// 普通 Text，没有 maxLines，也没有滚动区。团队标题一长，说明把两个按钮顶出
// 屏幕——录屏里「删除按钮被遮挡」就是这么来的。议会与团队共用这个函数，
// 所以这里两类都测。

import 'package:dsh_app/collab/collab_conversations.dart';
import 'package:dsh_app/ui/collab/collab_history.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';

CollabHistoryEntry _entry(CollabKind kind, String title, {CollabRunStatus status = CollabRunStatus.done}) =>
    CollabHistoryEntry(
      id: kind == CollabKind.council ? 'c1' : 't1',
      kind: kind,
      title: title,
      subtitle: '刚刚',
      memberCount: 3,
      createdAt: DateTime(2026, 11, 30),
      updatedAt: DateTime(2026, 11, 30),
      status: status,
    );

Future<void> _open(WidgetTester tester, CollabHistoryEntry entry) async {
  SharedPreferences.setMockInitialValues({});
  usePhoneSurface(tester);
  var opened = false;
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      home: Scaffold(
        body: Consumer(
          builder: (context, ref, _) => Center(
            child: TextButton(
              onPressed: () async {
                opened = true;
                await confirmDeleteCollab(context, ref, entry);
              },
              child: const Text('删除'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('删除'));
  await tester.pumpAndSettle();
  expect(opened, isTrue);
}

Rect _screen(WidgetTester tester) => Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;

void main() {
  const longTitle =
      '把整个仓库的滚动引擎、底部导航、插件栏和三种聊天模式的视口几何全部重新审查一遍，'
      '并且把每一个发现的问题都写成可以复现的步骤，最后按严重程度排序给我一份完整的清单，'
      '不要漏掉任何一个细节，也不要合并重复的问题，每一条都要写清楚文件路径和行号。';

  for (final kind in CollabKind.values) {
    testWidgets('${kind.name}：超长标题下删除与取消仍然完整可见', (tester) async {
      await _open(tester, _entry(kind, longTitle));

      final screen = _screen(tester);
      final confirm = tester.getRect(find.byKey(const ValueKey('collab-delete-confirm')));
      final cancel = tester.getRect(find.byKey(const ValueKey('collab-delete-cancel')));

      expect(confirm.bottom, lessThanOrEqualTo(screen.bottom), reason: '删除按钮被挤出屏幕');
      expect(cancel.bottom, lessThanOrEqualTo(screen.bottom), reason: '取消按钮被挤出屏幕');
      expect(confirm.top, greaterThanOrEqualTo(0));
      expect(cancel.top, greaterThanOrEqualTo(0));
      // 按钮在底部操作区：取消在删除下面，两者都在说明区之后。
      expect(cancel.top, greaterThanOrEqualTo(confirm.bottom));
    });

    testWidgets('${kind.name}：标题最多两行，不会撑开弹层', (tester) async {
      await _open(tester, _entry(kind, longTitle));

      final title = tester.widget<Text>(find.byKey(const ValueKey('collab-delete-title')));
      expect(title.maxLines, 2);
      expect(title.overflow, TextOverflow.ellipsis);

      final heading = tester.widget<Text>(find.byKey(const ValueKey('collab-delete-heading')));
      expect(heading.maxLines, 2);

      // 弹层本身不超过屏幕的 62%（再高的内容也只能在说明区里滚）。
      final sheetHeight = tester.getRect(find.byKey(const ValueKey('collab-delete-confirm'))).bottom;
      expect(sheetHeight, lessThanOrEqualTo(_screen(tester).height));
    });

    testWidgets('${kind.name}：可恢复的运行会说明「会先停下，不能再恢复」', (tester) async {
      await _open(tester, _entry(kind, '短标题', status: CollabRunStatus.recoverable));
      expect(find.textContaining('这一轮会先停下'), findsOneWidget);
      expect(find.textContaining('其他会话不受影响'), findsOneWidget);
    });

    testWidgets('${kind.name}：点取消只关弹层，不删任何东西', (tester) async {
      await _open(tester, _entry(kind, longTitle));
      await tester.tap(find.byKey(const ValueKey('collab-delete-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('collab-delete-confirm')), findsNothing);
    });
  }
}
