// V5.0.4 · P0 · 2：议会页的共享编排器不能持有页面级 ref。
//
// 议会把 declaresReasoning / inherited / onSession 交给进程级共享的编排器：
// 这些回调会在页面销毁之后继续被调用（用户切到团队/聊天，议会还在跑）。
// 这里用一个**真实创建**的编排器验证：页面卸载后回调仍然有效，不再抛
// 「Using "ref" when a widget is about to or has been unmounted is unsafe」。

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/collab/collab_conversations.dart';
import 'package:dsh_app/collab/collab_session_book.dart' show collabSessionBookProvider;
import 'package:dsh_client/dsh_client.dart' show ModelCatalog, ModelInfo, ModelSelection, ProviderGroup, ReasoningEffort;
import 'package:dsh_app/collab/collab_runtime.dart';
import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/state/read_list_identity.dart';
import 'package:dsh_app/ui/chat/shared/conversation_mode_host.dart';
import 'package:dsh_app/ui/council/council_page.dart';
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

/// 内存里的会话登记表：widget 测试跑在 fake async 里，不做真实文件 IO。
final class _MemConversationStore extends CouncilConversationStore {
  _MemConversationStore() : super(Directory.systemTemp);

  final conversations = <String, CouncilConversation>{};

  @override
  Future<Map<String, CouncilConversation>> load() async => Map.of(conversations);

  @override
  Future<void> save(Map<String, CouncilConversation> all) async {
    conversations
      ..clear()
      ..addAll(all);
  }

  @override
  Future<void> delete(String id, {Iterable<String> runIds = const []}) async => conversations.remove(id);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  setUp(() => sharedCouncilOrchestrator = null);
  tearDown(() => sharedCouncilOrchestrator = null);

  testWidgets('议会页面销毁后，共享编排器的 reasoning 判定仍然有效', (tester) async {
    final store = _MemConversationStore();
    final header = ValueNotifier<CollabHeaderInfo?>(null);
    addTearDown(header.dispose);
    // 页面挂在一个可替换的宿主里：卸掉页面时 ProviderScope 还在（生产里它
    // 在 HomeShell 之上，活到进程结束），否则容器会跟着被销毁，测的就不是
    // 「页面销毁后回调是否安全」了。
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
              newLabel: '新议会',
              builder: (chrome) => CouncilModeView(header: header, onChrome: chrome),
            );
          },
        ),
        overrides: [
          modelCatalogProvider.overrideWith((ref) async => _catalog()),
          currentModelCatalogProvider.overrideWithValue(_catalog()),
          // 真实连接对象（不会真的发请求）：让视图自己建共享编排器，
          // 而不是走测试注入的那条捷径。
          readListLiveConnectionProvider.overrideWithValue(fakeConnection),
          councilStoreProvider.overrideWith((ref) async => store),
          councilRootProvider.overrideWithValue(() async => Directory.systemTemp),
        ],
      ),
    );
    await _settle(tester);

    final orchestrator = sharedCouncilOrchestrator;
    expect(orchestrator, isNotNull, reason: '视图应当自己建了一个共享编排器');

    // 目录是异步 Provider：先真正加载一次（生产里模型面板早就读过它）。
    final container = ProviderScope.containerOf(tester.element(find.byType(CouncilModeView)));
    await container.read(modelCatalogProvider.future);
    await tester.pump();

    // 离开议会：整棵页面被销毁，容器与共享编排器都还在。
    rebuild(() => showPage = false);
    await tester.pump();

    // 页面没了，编排器还在（切到团队时议会要继续跑）。
    const flash = SeatSpec(id: 'seat0', provider: 'deepseek', model: 'flash');
    const unknown = SeatSpec(id: 'seat1', provider: 'deepseek', model: 'nope');
    expect(orchestrator!.declaresReasoning, isNotNull);
    expect(
      orchestrator.declaresReasoning!(flash),
      isTrue,
      reason: '目录声明了 reasoning：页面销毁后仍应能判定',
    );
    // 目录里没有这个模型：未知（null），不是「不支持」。
    expect(orchestrator.declaresReasoning!(unknown), isNull);

    // 页面销毁之后编排器仍会开新会话：登记回调必须还能完成（走应用级容器），
    // 不能再碰页面 ref，也不能把异常抛回给运行。这里不 await 写盘：登记表在
    // 落盘前就把新条目放进了内存状态，widget 测试里正好能看到。
    unawaited(
      Future.sync(
        () => orchestrator.onSession?.call((
          sessionId: 'seat-session',
          label: 'V41 Flash',
          ownerId: 'run-after-dispose',
          parentLabel: '页面已经关掉的议会',
        )),
      ),
    );
    await tester.pump();
    expect(
      container.read(collabSessionBookProvider).containsKey('seat-session'),
      isTrue,
      reason: '页面销毁不影响全局会话登记',
    );
    expect(tester.takeException(), isNull);
  });
}
