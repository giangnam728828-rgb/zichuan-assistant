// 插件动作的目标（V5.0.3 · P0 · 3.3）。
//
// 协作输入框接管时，ui.json 的快捷动作只能落在议会/团队自己的草稿与会话上：
// 这一位还没开会话就提示「先打开对话」，不能静默回落到普通聊天的父会话。

import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/plugins/native/native_taps.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// 一个只记字的协作输入框宿主：sessionId 为空表示「还没开子会话」。
final class _Host implements NativeComposerHost {
  _Host({this.sessionId});

  @override
  String? sessionId;

  String typed = '';

  @override
  Object get draftOwner => this;

  @override
  String get draft => typed;

  @override
  void insert(String text) => typed += text;

  @override
  BuildContext? get context => null;
}

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container,
  _Host host,
  void Function(BuildContext context, WidgetRef ref) onTap,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Consumer(
          builder: (context, ref, _) => NativeComposerScope(
            host: host,
            ref: ref,
            child: Builder(
              builder: (inner) => GestureDetector(onTap: () => onTap(inner, ref), child: const Text('tap')),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('tap'));
  await tester.pump();
}

void main() {
  testWidgets('协作输入框没有会话：发送动作只进协作草稿，不碰父会话', (tester) async {
    final host = _Host();
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(currentSessionProvider.notifier).select('parent');

    await _pump(tester, container, host, (context, ref) => runUiAction(context, ref, const UiSendAction('插一句')));

    expect(host.typed, '插一句', reason: '动作要落在协作自己的草稿里');
    expect(container.read(composerInsertProvider), isNull, reason: '没有会话时不能把插入请求发给普通聊天');
  });

  testWidgets('协作输入框已有会话：发送动作同样只进协作草稿', (tester) async {
    final host = _Host(sessionId: 'seat-session');
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(currentSessionProvider.notifier).select('parent');

    await _pump(tester, container, host, (context, ref) => runUiAction(context, ref, const UiSendAction('再插一句')));

    expect(host.typed, '再插一句');
    expect(container.read(composerInsertProvider), isNull);
  });
}
