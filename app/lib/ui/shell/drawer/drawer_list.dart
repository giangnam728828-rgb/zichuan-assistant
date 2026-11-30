// The drawer's conversation list once it has loaded:
// DS Bot's row, 置顶, the folders (opening and closing in place), then the
// rest by day; or, under a status filter, just the matches. Loading, error
// and empty-host states stay with the drawer (sessions_drawer.dart).

import 'package:dsh_client/dsh_client.dart' show SessionSummary;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../collab/collab_conversations.dart';
import '../../../l10n/l10n.dart';
import '../../../state/conversation_mode_state.dart' show conversationModeProvider;
import '../../../state/drawer_view_state.dart';
import '../../../state/session_attention_state.dart';
import '../../../state/session_created_state.dart';
import '../../../state/workspaces_state.dart';
import '../../common/empty_view.dart';
import '../../collab/conversation_nav.dart' show ConversationKind, currentConversationRef;
import '../../theme/app_icons.dart';
import '../../theme/motion.dart';
import '../sessions_drawer.dart' show sessionTitle;
import 'drawer_actions.dart';
import 'folder_header.dart';
import 'session_tile.dart';

class DrawerConversationList extends ConsumerWidget {
  const DrawerConversationList({
    super.key,
    required this.onOpen,
    required this.onLongPress,
    this.onNewChat,
    this.leading,
    this.now,
    this.collabEntries = const [],
    this.onOpenCollab,
    this.onLongPressCollab,
    this.readOnly = false,
  });

  /// Opens a conversation (and closes the drawer).
  final ValueChanged<String> onOpen;

  /// Closes the drawer after choosing a folder for a new conversation.
  final VoidCallback? onNewChat;

  /// A conversation's actions.
  final void Function(SessionSummary session) onLongPress;

  /// Above everything when nothing is filtered or chosen (DS Bot's row).
  final Widget? leading;

  /// Clock override for the day groups (tests).
  final DateTime? now;
  final bool readOnly;

  /// 协作主会话（议会 / 团队）：作为普通高度的一行混进历史，不再单独成一节。
  final List<CollabHistoryEntry> collabEntries;
  final ValueChanged<CollabHistoryEntry>? onOpenCollab;

  /// 长按协作记录：与普通会话同一套操作面板（详情、重命名、导出、删除）。
  final ValueChanged<CollabHistoryEntry>? onLongPressCollab;

  /// The list's padding: rows' edges on the drawer's 10 line.
  static const padding = EdgeInsets.fromLTRB(10, 4, 10, 16);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final blocks = watchDrawerBlocks(ref, now: now);
    if (blocks == null) return const SizedBox.shrink();
    final selection = ref.watch(drawerSelectionProvider);
    final selecting = !readOnly && selection != null;
    final filter = ref.watch(drawerFilterProvider);
    final pending = ref.watch(pendingInteractionsProvider);
    final unread = ref.watch(unreadSessionIdsProvider);
    final pinned = ref.watch(workspacesProvider.select((s) => s.pinnedSessionIds)).toSet();
    final sort = ref.watch(drawerViewProvider.select((v) => v.sort));
    if (!readOnly && sort == DrawerSort.created) {
      final ids = [
        for (final block in blocks)
          for (final s in block.items) s.sessionId,
      ];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) ref.read(sessionCreatedProvider.notifier).ensure(ids);
      });
    }
    // 和分组用同一个「现在」，否则跨午夜时同一行会被算到不同的一天。
    final clock = now ?? ref.watch(drawerClockProvider)();
    final selectionNotifier = ref.read(drawerSelectionProvider.notifier);

    // 当前打开的是哪一条协作主会话：和普通会话用同一个「类型 + id」判断，
    // 点击后高亮必须立刻出现（v4.3 · P0-G · 8.3）。
    //
    // 这里必须 watch：切到议会/团队时 currentSessionProvider 不变，只有模式
    // 状态变了；不 watch 的话抽屉不重建，高亮会停在上一条（v4.6 · P0-7）。
    // 只挑模式与协作 id，不 watch 整个状态——草稿每敲一个字都在变。
    ref.watch(conversationModeProvider.select((s) => (s.mode, s.councilIds, s.teamIds)));
    final currentRef = currentConversationRef(ref);
    // 普通会话也必须看类型（v4.6 · P0-7）。
    //
    // 以前只比 id：打开议会时 currentSessionProvider 里那个普通会话 id 不会
    // 被清空，于是「议会行高亮、旧聊天行也高亮」两行同时发绿。现在只有
    // 「当前是普通会话，且 id 相同」才算当前。
    bool isCurrentNormal(String id) =>
        currentRef?.kind == ConversationKind.normal && currentRef?.conversationId == id;

    Widget collabTile(CollabHistoryEntry entry) {
      final isCurrent = switch ((currentRef?.kind, currentRef?.conversationId)) {
        (ConversationKind.team, final id) => entry.kind == CollabKind.team && id == entry.id,
        (ConversationKind.council, final id) => entry.kind == CollabKind.council && id == entry.id,
        _ => false,
      };
      return SessionTile(
        key: ValueKey('collab-${entry.kind.name}-${entry.id}'),
        title: entry.title,
        kindTag: collabKindLabel(entry.kind),
        // 运行状态沿用普通会话的两种表达：在跑 = 呼吸点，其余不打扰。
        running: entry.status == CollabRunStatus.running,
        current: isCurrent,
        selecting: false,
        selected: false,
        onTap: () => onOpenCollab?.call(entry),
        onLongPress: readOnly ? null : () => onLongPressCollab?.call(entry),
      );
    }

    Widget tile(SessionSummary s, {bool inFolder = false}) {
      final id = s.sessionId;
      return SessionTile(
        key: ValueKey('session-$id'),
        title: sessionTitle(s),
        running: s.running,
        current: isCurrentNormal(id),
        pending: readOnly ? null : pending[id],
        unread: !readOnly && unread.contains(id),
        pinned: inFolder && pinned.contains(id),
        indent: inFolder ? SessionTile.folderIndent : 0,
        selecting: selecting,
        selected: selection?.contains(id) ?? false,
        onTap: selecting ? () => selectionNotifier.toggle(id) : () => onOpen(id),
        onLongPress: readOnly
            ? null
            : selecting
            ? () => selectionNotifier.toggle(id)
            : () => onLongPress(s),
      );
    }

    // Keep only builders for off-screen rows: preparing a title and a tile for
    // every conversation makes even a selection change scale with the history.
    final rows = <({Key key, WidgetBuilder builder})>[];
    void add(Key key, WidgetBuilder builder) => rows.add((key: key, builder: builder));
    void addSessions(List<SessionSummary> items) {
      for (final s in items) {
        add(ValueKey('session-${s.sessionId}'), (_) => tile(s));
      }
    }

    // 状态筛选也要看协作记录（V5.0.2 · P0 · 3.2）。
    //
    // 以前 `drawerBlocks` 只筛普通会话，FilteredBlock 里根本没有协作记录，
    // 于是「运行中」看不到正在跑的团队、「待确认」也看不到可恢复的议会——
    // 记录不是被过滤掉，是压根没进筛选。这里给协作一份明确规则，不再静默消失。
    bool matchesFilter(CollabHistoryEntry entry) => switch (filter) {
      DrawerFilter.all => true,
      // 「运行中」= 这一刻真的在跑；可恢复的不算在跑，它在「待确认」里。
      DrawerFilter.running => entry.status == CollabRunStatus.running,
      // 「待确认」= 有一轮没跑完、等人接着跑（running / recoverable）。
      // 不能把可恢复的当成已完成而丢掉。
      DrawerFilter.pending => entry.resumable,
      // 协作会话没有「未读」这个维度：明确不参与，而不是随机漏。
      DrawerFilter.unread => false,
    };
    final matchingCollab = [
      for (final entry in collabEntries)
        if (matchesFilter(entry)) entry,
    ];

    final showLeading = leading != null && filter == DrawerFilter.all && !selecting;
    if (showLeading) {
      const key = ValueKey('leading');
      add(key, (_) => KeyedSubtree(key: key, child: leading!));
    }

    // 日期分组：普通会话与协作记录进同一个日期桶（V5.0.2 · P0 · 3.1）。
    //
    // 以前只有在遍历到普通会话的 DayBlock 时才把同一天的协作记录塞进去，
    // 于是「某一天只有一条团队对话、没有任何普通聊天」的那一天没有 DayBlock，
    // 协作记录就没有插入位置——collabHistoryProvider 明明返回了它，抽屉里却
    // 看不到。现在先按天收集两边的记录，再统一输出：某一天只有议会/团队也
    // 会生成分组。
    final createdAt = sort == DrawerSort.created ? ref.watch(sessionCreatedProvider) : const <String, DateTime>{};
    DateTime keyOf(SessionSummary s) =>
        sort == DrawerSort.created ? (createdAt[s.sessionId] ?? s.updatedAt) : s.updatedAt;
    final ordinaryByDay = <SessionDay, List<SessionSummary>>{};
    for (final block in blocks) {
      if (block is DayBlock) ordinaryByDay[block.day] = block.items;
    }
    var daysWritten = false;
    void writeDays() {
      if (daysWritten) return;
      daysWritten = true;
      for (final day in SessionDay.values) {
        final ordinary = ordinaryByDay[day] ?? const <SessionSummary>[];
        final collab = [
          for (final entry in matchingCollab)
            if (sessionDayOf(entry.updatedAt, clock) == day) entry,
        ];
        if (ordinary.isEmpty && collab.isEmpty) continue;
        final key = ValueKey('day-${day.name}');
        add(key, (_) => DrawerEyebrow(sessionDayLabels[day]!, key: key));
        // 同一天里按更新时间逐条穿插，不再把协作记录堆成另一段。
        final merged = <({DateTime at, Key key, WidgetBuilder builder})>[
          for (final s in ordinary)
            (
              at: keyOf(s),
              key: ValueKey('session-${s.sessionId}'),
              builder: ((_) => tile(s)),
            ),
          for (final entry in collab)
            (
              at: entry.updatedAt,
              key: ValueKey('collab-${entry.kind.name}-${entry.id}'),
              builder: ((_) => collabTile(entry)),
            ),
        ]..sort((a, b) => b.at.compareTo(a.at));
        for (final row in merged) {
          add(row.key, row.builder);
        }
      }
    }

    var foldersLabelled = false;
    for (final block in blocks) {
      switch (block) {
        case FilteredBlock(filter: final matching, :final items) when items.isEmpty && matchingCollab.isEmpty:
          const key = ValueKey('filter-empty');
          add(key, (_) => _FilterEmpty(matching, key: key));
        case FilteredBlock(:final items):
          // 同一屏里普通会话与协作记录也按时间倒序混排，不分成两段。
          final merged = <({DateTime at, Key key, WidgetBuilder builder})>[
            for (final s in items)
              (
                at: keyOf(s),
                key: ValueKey('session-${s.sessionId}'),
                builder: ((_) => tile(s)),
              ),
            for (final entry in matchingCollab)
              (
                at: entry.updatedAt,
                key: ValueKey('collab-${entry.kind.name}-${entry.id}'),
                builder: ((_) => collabTile(entry)),
              ),
          ]..sort((a, b) => b.at.compareTo(a.at));
          for (final row in merged) {
            add(row.key, row.builder);
          }
        case PinnedBlock(:final items):
          const key = ValueKey('pinned-label');
          add(key, (_) => DrawerEyebrow(l10n.commonPin, key: key));
          addSessions(items);
        case FolderBlock(:final folder, :final items):
          if (!foldersLabelled) {
            foldersLabelled = true;
            const key = ValueKey('folders-label');
            add(key, (_) => DrawerEyebrow(l10n.shellFolders, key: key));
          }
          final headerKey = ValueKey('folder-${folder.id}');
          add(
            headerKey,
            (_) => DrawerFolderHeader(
              key: headerKey,
              folder: folder,
              count: items.length,
              onTap: () => ref.read(drawerViewProvider.notifier).toggleCollapsed(folder.id),
              onLongPress: () {
                if (!readOnly) folderActionsFlow(context, ref, folder, onNewChat: onNewChat);
              },
            ),
          );
          final bodyKey = ValueKey('folder-body-${folder.id}');
          add(
            bodyKey,
            (_) => DrawerFolderBody(
              key: bodyKey,
              open: !folder.collapsed,
              childrenBuilder: () => [for (final s in items) tile(s, inFolder: true)],
            ),
          );
        case DayBlock():
          writeDays();
      }
    }
    // 普通会话一条都没有（或全在文件夹/置顶里）：协作记录仍要按天出现。
    // 状态筛选是平铺的，不按天分组——那里已经由 FilteredBlock 混排过一次。
    if (filter == DrawerFilter.all) writeDays();
    // Preserve keyed row/folder state when pinning, sorting or hiding the
    // leading row changes indices. A new filter still starts at the top.
    final indices = {for (var i = 0; i < rows.length; i++) rows[i].key: i};
    return ListView.builder(
      key: ValueKey(filter),
      physics: AppMotion.scrollPhysics(context),
      padding: padding,
      itemCount: rows.length,
      itemBuilder: (context, index) => rows[index].builder(context),
      findChildIndexCallback: (key) => indices[key],
    );
  }
}

/// A status filter with no matches.
class _FilterEmpty extends StatelessWidget {
  const _FilterEmpty(this.filter, {super.key});

  final DrawerFilter filter;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (icon, title) = switch (filter) {
      DrawerFilter.running => (AppIcons.running, l10n.shellNoRunningChats),
      DrawerFilter.pending => (AppIcons.toConfirm, l10n.shellNoPendingChats),
      DrawerFilter.unread => (AppIcons.allRead, l10n.shellNoUnreadChats),
      DrawerFilter.all => (AppIcons.chat, l10n.shellNoChatsYet),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 56),
      child: EmptyView(compact: true, icon: icon, title: title),
    );
  }
}
