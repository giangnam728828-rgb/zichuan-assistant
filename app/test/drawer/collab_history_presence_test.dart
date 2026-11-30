// 协作记录在历史抽屉里「不会无故消失」（V5.0.2 · P0）。
//
// 以前的实现只在遍历到普通会话的 DayBlock 时，才把同一天的议会/团队记录
// 塞进那一天。于是「某一天只有一条团队对话、没有任何普通聊天」的那天压根
// 没有 DayBlock——collabHistoryProvider 明明返回了记录，抽屉里却看不到。
//
// 这一组测试全部从**真实 widget 树**读 `SessionTile`，不直接调内部函数：
// 断言的是用户真的能在抽屉里看到那一行。

import 'package:dsh_app/collab/collab_conversations.dart';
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

/// 2026-11-29 是周日：today 11/29、yesterday 11/28、本周一起从 11/23 算。
final _now = DateTime(2026, 11, 29, 12);

SessionSummary _session(String id, DateTime at) => SessionSummary(
  sessionId: id,
  updatedAt: at,
  running: false,
  blank: false,
  agentAvailable: false,
  projections: SessionProjections(1, {'title': '聊天 $id'}),
);

CollabHistoryEntry _entry(
  String id,
  CollabKind kind,
  DateTime at, {
  CollabRunStatus status = CollabRunStatus.done,
}) => CollabHistoryEntry(
  id: id,
  kind: kind,
  title: kind == CollabKind.council ? '议会 $id' : '团队 $id',
  subtitle: '刚刚',
  memberCount: 3,
  createdAt: at,
  updatedAt: at,
  status: status,
);

class _Workspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState(status: WorkspacesStatus.ready);
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required List<SessionSummary> sessions,
  required List<CollabHistoryEntry> collab,
  String? current,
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

/// 列表里从上到下的行标题（按渲染顺序）。
List<String> _titles(WidgetTester tester) => [
  for (final element in find.byType(SessionTile).evaluate()) (element.widget as SessionTile).title,
];

Finder _day(SessionDay day) => find.byKey(ValueKey('day-${day.name}'));

void main() {
  testWidgets('普通聊天一条都没有：团队与议会仍然按日期出现', (tester) async {
    await _pump(
      tester,
      sessions: const [],
      collab: [
        _entry('t1', CollabKind.team, _now.subtract(const Duration(hours: 2))),
        // 8 天前：落在「更早」，那一段本来不会有任何普通会话。
        _entry('c1', CollabKind.council, _now.subtract(const Duration(days: 8))),
      ],
    );

    expect(_day(SessionDay.today), findsOneWidget, reason: '只有团队的那一天也要有分组');
    expect(find.byKey(const ValueKey('collab-team-t1')), findsOneWidget);
    expect(_day(SessionDay.earlier), findsOneWidget, reason: '只有议会的那一天也要有分组');
    expect(find.byKey(const ValueKey('collab-council-c1')), findsOneWidget);
  });

  testWidgets('普通聊天与协作分布在不同日期：全部列表里两边都在', (tester) async {
    await _pump(
      tester,
      sessions: [_session('s1', _now.subtract(const Duration(minutes: 10)))],
      collab: [_entry('t1', CollabKind.team, _now.subtract(const Duration(days: 1, hours: 1)))],
    );

    expect(_day(SessionDay.today), findsOneWidget);
    expect(_day(SessionDay.yesterday), findsOneWidget);
    expect(_titles(tester), containsAll(['聊天 s1', '团队 t1']));
    // 两条记录各归各的天：昨天那一段里没有普通会话。
    final yesterdayTops = tester.getRect(find.byKey(const ValueKey('collab-team-t1'))).top;
    expect(
      yesterdayTops,
      greaterThan(tester.getRect(find.byKey(const ValueKey('session-s1'))).bottom),
      reason: '今天的普通会话在上，昨天的团队在下',
    );
  });

  testWidgets('同一天的普通聊天、议会和团队按更新时间倒序混排', (tester) async {
    await _pump(
      tester,
      sessions: [_session('s1', _now.subtract(const Duration(hours: 1)))],
      collab: [
        _entry('c1', CollabKind.council, _now.subtract(const Duration(minutes: 30))),
        _entry('t1', CollabKind.team, _now.subtract(const Duration(hours: 2))),
      ],
    );

    // 11:30 议会 → 11:00 普通 → 10:00 团队。
    expect(_titles(tester), ['议会 c1', '聊天 s1', '团队 t1']);
  });

  testWidgets('运行中筛选：正在跑的团队与议会都在', (tester) async {
    final container = await _pump(
      tester,
      sessions: [_session('s1', _now.subtract(const Duration(hours: 1)))],
      collab: [
        _entry('t1', CollabKind.team, _now, status: CollabRunStatus.running),
        _entry('c1', CollabKind.council, _now, status: CollabRunStatus.recoverable),
        _entry('t2', CollabKind.team, _now, status: CollabRunStatus.done),
      ],
    );

    container.read(drawerFilterProvider.notifier).set(DrawerFilter.running);
    await tester.pump();

    expect(find.byKey(const ValueKey('collab-team-t1')), findsOneWidget);
    expect(find.byKey(const ValueKey('collab-council-c1')), findsNothing, reason: '可恢复的不算「运行中」');
    expect(find.byKey(const ValueKey('collab-team-t2')), findsNothing);
    expect(find.byKey(const ValueKey('session-s1')), findsNothing, reason: '普通会话没在跑');
  });

  testWidgets('待确认筛选：可恢复的议会不能被当成已完成而丢掉', (tester) async {
    final container = await _pump(
      tester,
      sessions: const [],
      collab: [
        _entry('c1', CollabKind.council, _now, status: CollabRunStatus.recoverable),
        _entry('t1', CollabKind.team, _now, status: CollabRunStatus.done),
      ],
    );

    container.read(drawerFilterProvider.notifier).set(DrawerFilter.pending);
    await tester.pump();

    expect(find.byKey(const ValueKey('collab-council-c1')), findsOneWidget);
    expect(find.byKey(const ValueKey('collab-team-t1')), findsNothing, reason: '已完成的不在待确认里');
  });

  testWidgets('未读筛选：协作记录明确不参与，不静默混进来', (tester) async {
    final container = await _pump(
      tester,
      sessions: const [],
      collab: [_entry('t1', CollabKind.team, _now, status: CollabRunStatus.running)],
    );

    container.read(drawerFilterProvider.notifier).set(DrawerFilter.unread);
    await tester.pump();

    expect(find.byKey(const ValueKey('collab-team-t1')), findsNothing);
    // 普通会话也没有：给的是「没有未读」的空态，而不是一片空白。
    expect(find.byKey(const ValueKey('filter-empty')), findsOneWidget);
  });

  testWidgets('切筛选再切回全部：三类记录都回来，一条不少', (tester) async {
    final container = await _pump(
      tester,
      sessions: [_session('s1', _now.subtract(const Duration(minutes: 5)))],
      collab: [
        _entry('c1', CollabKind.council, _now, status: CollabRunStatus.recoverable),
        _entry('t1', CollabKind.team, _now, status: CollabRunStatus.running),
      ],
    );

    for (final filter in [
      DrawerFilter.running,
      DrawerFilter.pending,
      DrawerFilter.unread,
      DrawerFilter.all,
    ]) {
      container.read(drawerFilterProvider.notifier).set(filter);
      await tester.pump();
    }

    expect(_titles(tester), containsAll(['聊天 s1', '议会 c1', '团队 t1']));
  });
}
