// v4.6 · P0-7：历史抽屉里**同时只有一条**是「当前」。
//
// 录屏里的现象：打开议会后，议会行亮了，**之前那条普通聊天也还亮着**。
// 原因不是协作行，是普通行只比了 id：
//
//   current: id == currentSessionProvider
//
// 切到议会时 `currentSessionProvider` 里那个普通会话 id 并不会被清空，于是
// 两行一起高亮。现在普通行也要求「当前是普通会话，且 id 相同」。
//
// 这一组测试逐行读 `SessionTile.current`，不靠颜色，也不只断言「协作行亮
// 了」——必须同时断言另外两类行**没亮**。

import 'package:dsh_app/collab/collab_conversations.dart';
import 'package:dsh_app/state/conversation_mode_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_app/state/session_attention_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/shell/drawer/drawer_list.dart';
import 'package:dsh_app/ui/shell/drawer/session_tile.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support.dart';

final _now = DateTime(2026, 11, 29, 10);

SessionSummary _session(String id, {int minutesAgo = 0}) => SessionSummary(
  sessionId: id,
  updatedAt: _now.subtract(Duration(minutes: minutesAgo)),
  running: false,
  blank: false,
  agentAvailable: false,
  projections: SessionProjections(1, {'title': '聊天 $id'}),
);

CollabHistoryEntry _entry(String id, CollabKind kind) => CollabHistoryEntry(
  id: id,
  kind: kind,
  title: kind == CollabKind.council ? '议会 $id' : '团队 $id',
  subtitle: '刚刚',
  memberCount: 3,
  createdAt: _now,
  updatedAt: _now,
);

class _Workspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState(status: WorkspacesStatus.ready);
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required List<SessionSummary> sessions,
  required String? current,
  required List<CollabHistoryEntry> collab,
}) async {
  SharedPreferences.setMockInitialValues(storedView(const DrawerView(loaded: true)));
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      overrides: [
        drawerScopeProvider.overrideWithValue(DrawerScope(sessions: sessions, bots: const [], scoped: false)),
        workspacesProvider.overrideWith(_Workspaces.new),
        currentSessionProvider.overrideWith(() => FakeCurrentSession(current)),
        pendingInteractionsProvider.overrideWith(() => FixedPending(const {})),
        unreadSessionIdsProvider.overrideWithValue(const {}),
      ],
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 340,
            height: 640,
            child: Consumer(
              builder: (context, ref, _) {
                if (!ref.watch(drawerViewProvider).loaded) return const SizedBox.shrink();
                return DrawerConversationList(
                  now: _now,
                  leading: const SizedBox(height: 44),
                  collabEntries: collab,
                  onOpen: (_) {},
                  onLongPress: (_) {},
                  onOpenCollab: (_) {},
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return ProviderScope.containerOf(tester.element(find.byType(DrawerConversationList)));
}

/// 切到某条协作会话：**记住它**（`idFor` 读的是这张表），再切模式。
///
/// `openExisting` 只发一次性请求，视图消费后才 remember；抽屉读的是记住的
/// id，所以测试里直接写这张表。
void _open(ProviderContainer container, ConversationMode mode, String id) {
  final host = conversationHostKey(container.read(activeHostProvider));
  final notifier = container.read(conversationModeProvider.notifier);
  notifier.setMode(mode);
  switch (mode) {
    case ConversationMode.council:
      notifier.rememberCouncil(host, id);
    case ConversationMode.team:
      notifier.rememberTeam(host, id);
    case ConversationMode.chat:
      break;
  }
}

/// 当前高亮的那几行（按 key 给出，读的是 `SessionTile.current`，不看颜色）。
List<String> _currentKeys(WidgetTester tester) {
  final tiles = tester.widgetList<SessionTile>(find.byType(SessionTile));
  return [
    for (final tile in tiles)
      if (tile.current) '${tile.key}',
  ];
}

void main() {
  testWidgets('打开议会：只有议会行是当前，旧聊天行与团队行都不亮', (tester) async {
    final container = await _pump(
      tester,
      sessions: [_session('A'), _session('B', minutesAgo: 5)],
      current: 'A',
      collab: [_entry('T1', CollabKind.team), _entry('C1', CollabKind.council)],
    );

    // 初始：聊天 A。
    expect(_currentKeys(tester), ['[<\'session-A\'>]']);

    // 打开议会 C1。注意 currentSessionProvider 仍然是 'A'——这正是旧实现
    // 会把 A 一起点亮的那条路径。
    _open(container, ConversationMode.council, 'C1');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final keys = _currentKeys(tester);
    expect(keys, hasLength(1), reason: '同一时刻只能有一条当前会话');
    expect(keys.single, contains('collab-council-C1'));
    expect(keys.single, isNot(contains('session-A')), reason: '旧聊天行必须熄灭');
    expect(keys.single, isNot(contains('collab-team-T1')));
  });

  testWidgets('打开团队：只有团队行是当前', (tester) async {
    final container = await _pump(
      tester,
      sessions: [_session('A')],
      current: 'A',
      collab: [_entry('T1', CollabKind.team), _entry('C1', CollabKind.council)],
    );

    _open(container, ConversationMode.team, 'T1');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final keys = _currentKeys(tester);
    expect(keys, hasLength(1));
    expect(keys.single, contains('collab-team-T1'));
    expect(keys.single, isNot(contains('collab-council-C1')));
  });

  testWidgets('回到普通聊天 B：协作行不再亮，只有 B 亮', (tester) async {
    final container = await _pump(
      tester,
      sessions: [_session('A'), _session('B', minutesAgo: 5)],
      current: 'A',
      collab: [_entry('C1', CollabKind.council)],
    );

    _open(container, ConversationMode.council, 'C1');
    await tester.pump();

    // 切回聊天并选中 B：模式与 id 一起变。
    container.read(conversationModeProvider.notifier).setMode(ConversationMode.chat);
    container.read(currentSessionProvider.notifier).select('B');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final keys = _currentKeys(tester);
    expect(keys, hasLength(1));
    expect(keys.single, contains('session-B'));
    expect(keys.single, isNot(contains('collab-council-C1')));
  });

  testWidgets('依次 A → 议会 C1 → 团队 T1 → B：每一跳都只剩一条', (tester) async {
    final container = await _pump(
      tester,
      sessions: [_session('A'), _session('B', minutesAgo: 5)],
      current: 'A',
      collab: [_entry('T1', CollabKind.team), _entry('C1', CollabKind.council)],
    );

    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }

    Future<void> expectOnly(String fragment) async {
      final keys = _currentKeys(tester);
      expect(keys, hasLength(1), reason: '只应有一条当前会话');
      expect(keys.single, contains(fragment));
    }

    await expectOnly('session-A');

    _open(container, ConversationMode.council, 'C1');
    await settle();
    await expectOnly('collab-council-C1');

    _open(container, ConversationMode.team, 'T1');
    await settle();
    await expectOnly('collab-team-T1');

    container.read(conversationModeProvider.notifier).setMode(ConversationMode.chat);
    container.read(currentSessionProvider.notifier).select('B');
    await settle();
    await expectOnly('session-B');
  });
}
