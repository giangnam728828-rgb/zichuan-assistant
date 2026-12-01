// V5.0.4 · P0 · 2：团队页的共享编排器同样不能持有页面级 ref。
//
// 队友的 reasoning 判定会在用户离开团队页之后继续被调用（团队还在跑）。
// 页面销毁后它必须仍然有效，不能抛
// 「Using "ref" when a widget is about to or has been unmounted is unsafe」。

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/collab/collab_conversations.dart';
import 'package:dsh_app/collab/collab_session_book.dart' show collabSessionBookProvider;
import 'package:dsh_app/collab/collab_runtime.dart';
import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/state/read_list_identity.dart';
import 'package:dsh_app/team/team_models.dart';
import 'package:dsh_app/team/team_store.dart';
import 'package:dsh_app/ui/chat/shared/conversation_mode_host.dart';
import 'package:dsh_app/ui/team/team_page.dart';
import 'package:dsh_client/dsh_client.dart'
    show ModelCatalog, ModelInfo, ModelSelection, ProviderGroup, ReasoningEffort;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart' show fakeConnection, testApp;
import '../collab/mode_view_harness.dart';

ModelCatalog _catalog() => const ModelCatalog(
  defaultSelection: ModelSelection(provider: 'deepseek', model: 'flash'),
  routableProviders: ['deepseek'],
  groups: [
    ProviderGroup('deepseek', 'DeepSeek', [
      ModelInfo(
        provider: 'deepseek',
        id: 'flash',
        name: 'V41 Flash',
        efforts: [
          ReasoningEffort('off', 'Off', null),
          ReasoningEffort('high', 'High', null),
        ],
        defaultEffort: 'high',
      ),
      ModelInfo(provider: 'deepseek', id: 'pro', name: 'V4 Pro'),
    ]),
  ],
  failures: [],
);

/// 内存里的团队仓库：widget 测试跑在 fake async 里，不做真实文件 IO。
final class _MemTeamStore extends TeamStore {
  _MemTeamStore() : super(Directory.systemTemp);

  final teams = <String, TeamState>{};

  @override
  Future<void> save(TeamState state) async => teams[state.id] = state;

  @override
  Future<TeamState?> load(String id) async => teams[id];

  @override
  Future<List<TeamState>> list() async => teams.values.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  @override
  Future<void> delete(String id) async => teams.remove(id);

  @override
  Future<void> writeMarkdown(TeamState state) async {}
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  setUp(() => sharedTeamOrchestrator = null);
  tearDown(() => sharedTeamOrchestrator = null);

  testWidgets('团队页面销毁后，共享编排器的 reasoning 判定仍然有效', (tester) async {
    final store = _MemTeamStore();
    final header = ValueNotifier<CollabHeaderInfo?>(null);
    addTearDown(header.dispose);
    // 容器活在页面上方（生产里由根 ProviderScope 提供）：只卸页面。
    var showPage = true;
    late StateSetter rebuild;
    await tester.pumpWidget(
      testApp(
        StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            if (!showPage) return const SizedBox.shrink();
            return ModeViewHarness(
              header: header,
              newLabel: '新团队',
              builder: (chrome) => TeamModeView(header: header, onChrome: chrome),
            );
          },
        ),
        overrides: [
          modelCatalogProvider.overrideWith((ref) async => _catalog()),
          currentModelCatalogProvider.overrideWithValue(_catalog()),
          readListLiveConnectionProvider.overrideWithValue(fakeConnection),
          teamStoreProvider.overrideWith((ref) async => store),
          teamRootProvider.overrideWithValue(() async => Directory.systemTemp),
        ],
      ),
    );
    await _settle(tester);

    final orchestrator = sharedTeamOrchestrator;
    expect(orchestrator, isNotNull, reason: '视图应当自己建了一个共享编排器');

    final container = ProviderScope.containerOf(tester.element(find.byType(TeamModeView)));
    await container.read(modelCatalogProvider.future);
    await tester.pump();

    // 离开团队：整棵页面被销毁，容器与共享编排器都还在。
    rebuild(() => showPage = false);
    await tester.pump();

    const flash = SeatSpec(id: 'mate-0', provider: 'deepseek', model: 'flash');
    const unknown = SeatSpec(id: 'mate-1', provider: 'deepseek', model: 'nope');
    expect(orchestrator!.declaresReasoning, isNotNull);
    expect(
      orchestrator.declaresReasoning!(flash),
      isTrue,
      reason: '目录声明了 reasoning：页面销毁后仍应能判定',
    );
    // 目录里没有这个模型：未知（null），不是「不支持」。
    expect(orchestrator.declaresReasoning!(unknown), isNull);

    // 页面销毁后新会话仍要登记进全局登记表：走应用级容器，不碰页面 ref。
    unawaited(
      Future.sync(
        () => orchestrator.onSession?.call((
          sessionId: 'mate-session',
          label: 'V41 Flash',
          ownerId: 'run-after-dispose',
          parentLabel: '页面已经关掉的团队',
        )),
      ),
    );
    await tester.pump();
    expect(
      container.read(collabSessionBookProvider).containsKey('mate-session'),
      isTrue,
      reason: '页面销毁不影响全局会话登记',
    );
    expect(tester.takeException(), isNull);
  });
}
