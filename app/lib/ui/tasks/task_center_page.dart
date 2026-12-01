// 任务工作台（v3 · 第四步）。
//
// 从底部「任务」标签进入。数据完全来自现有 collabTaskProvider 与
// CollabTaskContext——不另建一套任务数据库。主聊天区不再展示任务详情卡片，
// 所有目标、子任务、测试与构建结果都集中在这里。
//
// 任务卡片点开的是**原会话**（按 kind + conversationId），不是新建一条。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../collab/collab_task_context.dart';
import '../collab/conversation_nav.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// 顶部七档：与方案 4.2 一致的分组。
const _sections = <CollabTaskStage>[
  CollabTaskStage.running,
  CollabTaskStage.planning,
  CollabTaskStage.waiting,
  CollabTaskStage.testing,
  CollabTaskStage.building,
  CollabTaskStage.failed,
  CollabTaskStage.cancelled,
  CollabTaskStage.done,
];

final class _Group {
  const _Group({required this.stage, required this.tasks});

  final CollabTaskStage stage;
  final List<CollabTaskContext> tasks;
}

class TaskCenterPage extends ConsumerStatefulWidget {
  const TaskCenterPage({super.key});

  @override
  ConsumerState<TaskCenterPage> createState() => _TaskCenterPageState();
}

class _TaskCenterPageState extends ConsumerState<TaskCenterPage> {
  final _open = <String>{};

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(collabTaskProvider);
    final theme = Theme.of(context);
    final ordered = tasks.values.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final groups = [
      for (final stage in _sections)
        _Group(
          stage: stage,
          tasks: [
            for (final task in ordered)
              if (task.stage == stage) task,
          ],
        ),
    ];

    final children = <Widget>[];
    if (ordered.isEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 72, 32, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.queued, size: 38, color: theme.colorScheme.outline),
              const SizedBox(height: 12),
              Text('还没有协作任务', style: theme.textTheme.titleSmall, textAlign: TextAlign.center),
              const SizedBox(height: 4),
              Text(
                '在团队或议会里交代一件事后，目标、进度、测试与构建结果都会集中到这里。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    } else {
      for (final group in groups) {
        if (group.tasks.isEmpty) continue;
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Text(
              '${group.stage.label} · ${group.tasks.length}',
              style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        );
        for (final task in group.tasks) {
          children.add(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _TaskCard(
                task: task,
                expanded: _open.contains(task.id),
                onToggle: () => setState(() {
                  if (_open.contains(task.id)) {
                    _open.remove(task.id);
                  } else {
                    _open.add(task.id);
                  }
                }),
                onOpenConversation: () => _openConversation(context, ref, task),
              ),
            ),
          );
        }
      }
    }

    // 任务和设置/工具一样是底部主标签页：统一的悬浮标题区，不再用一条
    // Material AppBar 把页面压出另一套头部（V5.1 · P1 · 5.1）。
    return AppPage.list(title: '任务工作台', showBack: false, children: children);
  }

  /// 打开原会话：与历史、顶部入口共用同一个类型化入口（v4.2 · P0-C）。
  void _openConversation(BuildContext context, WidgetRef ref, CollabTaskContext task) {
    openConversation(
      context,
      ref,
      ConversationRef(
        kind: task.kind == 'council' ? ConversationKind.council : ConversationKind.team,
        conversationId: task.conversationId,
        title: task.goal,
        runId: task.runId?.toString(),
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({
    required this.task,
    required this.expanded,
    required this.onToggle,
    required this.onOpenConversation,
  });

  final CollabTaskContext task;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onOpenConversation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final total = task.items.length;
    final done = total - task.openCount;
    final owner = _currentOwner(task);
    return Card(
      key: ValueKey('task-card-${task.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const ValueKey('task-open'),
            onTap: onToggle,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          task.kind == 'council' ? '议会' : '团队',
                          style: theme.textTheme.labelSmall?.copyWith(color: colors.primary),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          task.goal.isEmpty ? '（没有标题的任务）' : task.goal,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _subtitle(task, owner: owner, done: done, total: total),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                  ),
                  if (task.repo != null)
                    Text(
                      '${task.repo}${task.branch == null ? '' : ' · ${task.branch}'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  const SizedBox(height: 2),
                  Text(
                    '更新 ${_time(task.updatedAt)}',
                    style: theme.textTheme.labelSmall?.copyWith(color: colors.outline),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: AppMotion.of(context, AppMotion.standard),
            curve: AppMotion.std,
            alignment: AlignmentDirectional.topCenter,
            clipBehavior: Clip.hardEdge,
            child: expanded ? _details(context, task) : const SizedBox(height: 0),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: FilledButton.tonal(
              key: const ValueKey('task-open-conversation'),
              onPressed: onOpenConversation,
              child: const Text('打开原会话'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _details(BuildContext context, CollabTaskContext task) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final small = theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('完整目标', style: theme.textTheme.labelLarge),
          const SizedBox(height: 2),
          _LongText(text: task.goal.isEmpty ? '（无）' : task.goal, style: small, maxLines: 6),
          if (task.sourceMessageIds.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('来源消息：${task.sourceMessageIds.take(6).map((id) => '#$id').join('、')}', style: small),
          ],
          if (task.excerpts.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (final entry in task.excerpts.entries)
              Text('${entry.key} ${entry.value}', maxLines: 3, overflow: TextOverflow.ellipsis, style: small),
          ],
          if (task.process.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('过程记录', style: theme.textTheme.labelLarge),
            for (final step in task.process)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  _processLine(step),
                  style: small?.copyWith(color: step.status == CollabTaskStage.failed ? colors.error : null),
                ),
              ),
          ],
          if (task.items.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('子任务', style: theme.textTheme.labelLarge),
            for (final item in task.items)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${item.status.label} · ${item.title}${item.owner == null ? '' : ' · ${item.owner}'}',
                      style: small,
                    ),
                    if (item.result.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 8, top: 1),
                        child: _LongText(text: item.result, style: small, maxLines: 4),
                      ),
                  ],
                ),
              ),
          ],
          if (task.done.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('已完成：${task.done.join('、')}', style: small),
            ),
          if (task.pending.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('未完成：${task.pending.join('、')}', style: small),
            ),
          if (task.testStatus.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('测试：${task.testStatus}', style: small),
            ),
          if (task.buildStatus.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('构建：${task.buildStatus}', style: small),
            ),
          if (task.commitSha != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Commit ${task.commitSha}', style: small),
            ),
          if (task.runUrl case final url?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Actions $url', style: small),
            ),
          if (task.artifactUrl case final url?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('APK $url', style: small),
            ),
          if (task.result.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _LongText(text: '最终交付：${task.result}', style: small, maxLines: 6),
            ),
          if (task.failure case final failure?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('失败原因：$failure', style: small?.copyWith(color: colors.error)),
            ),
        ],
      ),
    );
  }

  /// 一条过程记录：状态 · 步骤 · 成员 · 模型/工具/重试/耗时，只说真实发生的。
  static String _processLine(CollabTaskProcessStep step) {
    final parts = <String>[
      step.status == CollabTaskStage.done ? '完成' : '失败',
      step.title,
      if (step.owner.trim().isNotEmpty) '· ${step.owner.trim()}',
      if (step.modelCalled && step.model.trim().isNotEmpty) '· ${step.model.trim()}',
      if (!step.modelCalled) '· 未调模型',
      if (step.toolCalls > 0) '· ${step.toolCalls} 次工具',
      if (step.attempts > 1) '· 第 ${step.attempts} 次',
      if (step.durationMs > 0) '· ${(step.durationMs / 1000).toStringAsFixed(1)} 秒',
      if (step.note.trim().isNotEmpty) '· ${step.note.trim()}',
    ];
    return parts.join(' ');
  }

  /// 卡片第二行：负责人 · 当前步骤 · 进度 · 阶段，每样只说一次。
  ///
  /// V5.0.4 · P1 · 8：以前无条件把 currentStep 和 stage.label 拼在一起，
  /// 议会完成时就成了「已完成 · 已完成」；团队没拆子任务时还会出现
  /// 「任务图 0/0」。现在步骤与阶段重复的只留一处，数字只在真有子任务时出现。
  static String _subtitle(CollabTaskContext task, {required String? owner, required int done, required int total}) {
    final stage = task.stage.label;
    final step = task.currentStep.trim();
    // 「已失败」→「失败」、「已完成」→「完成」：步骤用这些词开头时，阶段
    // 已经被它说完了，不再补一遍；步骤本身就是阶段（「已完成」）时反过来
    // 只留阶段，两边都只说一次。
    final bare = stage.startsWith('已') ? stage.substring(1) : stage;
    final stepRepeatsStage =
        step.isNotEmpty && step != stage && (step.startsWith(stage) || (bare.isNotEmpty && step.startsWith(bare)));
    final parts = <String>[
      if (owner != null && owner.trim().isNotEmpty) '负责人 ${owner.trim()}',
      if (step.isNotEmpty && step != stage) step,
      if (total > 0) '$done/$total',
      if (!stepRepeatsStage) stage,
    ];
    return parts.join(' · ');
  }

  static String? _currentOwner(CollabTaskContext task) {
    for (final item in task.items) {
      if (item.isOpen) return item.owner;
    }
    return null;
  }

  static String _time(DateTime at) {
    final local = at.toLocal();
    return '${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }
}

/// 长目标 / 长结果先收成几行，点一下再展开全文。
///
/// 任务卡本身已经很长，长正文如果全部铺开，一张卡就能占几屏，用户既看不到
/// 下一个任务，也找不到「打开原会话」。这里只做展示层截断，原文一字不改。
class _LongText extends StatefulWidget {
  const _LongText({required this.text, required this.style, required this.maxLines});

  final String text;
  final TextStyle? style;
  final int maxLines;

  @override
  State<_LongText> createState() => _LongTextState();
}

class _LongTextState extends State<_LongText> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // 中文按字符数估算：超过 6 行可见宽度才给入口，短文本不凭空多一行按钮。
    final canExpand = widget.text.length > widget.maxLines * 28;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.text,
          maxLines: _open ? null : widget.maxLines,
          overflow: _open ? TextOverflow.visible : TextOverflow.ellipsis,
          style: widget.style,
        ),
        if (canExpand)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: InkWell(
              onTap: () => setState(() => _open = !_open),
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(_open ? '收起' : '展开全文', style: widget.style?.copyWith(color: colors.primary, fontSize: 11)),
              ),
            ),
          ),
      ],
    );
  }
}
