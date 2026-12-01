// V5.1 · P0 · 3：工具详情的每一条原文路径都要遮挡凭据。
//
// 工具名/错误标签（折叠态）、参数、返回、错误详情都可能带 token；这里把
// 四种路径同时摆出来，确认原始值一个字都不在界面上，而普通代码不被误遮。

import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/ui/collab/collab_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart' show testApp;

const _token = 'ghp_1234567890abcdefghijklmnopqrstuvwxyz';
const _masked = 'ghp_1234';

void main() {
  testWidgets('折叠态名称/错误、参数、返回、错误详情都不出现原始 token', (tester) async {
    final tool = CollabToolStep(
      id: 'call-1',
      name: 'http_request',
      status: CollabToolStatus.failed,
      detail: '请求被拒绝：Authorization: Bearer $_token',
      arguments: '{"url":"https://example.test","token":"$_token"}',
      result: 'upstream said: $_token is invalid',
    );

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: SingleChildScrollView(child: CollabToolTrace(tools: [tool])),
        ),
      ),
    );
    await tester.pump();

    // 折叠态：错误标签本身已经带 token。
    expect(find.textContaining(_token), findsNothing);
    expect(find.textContaining(_masked), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('collab-tool-toggle-call-1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));

    // 展开后的参数、返回、错误三块都不能漏。
    expect(find.textContaining(_token), findsNothing);
    expect(find.textContaining(_masked), findsWidgets);
  });

  testWidgets('普通代码文本不被过度遮挡', (tester) async {
    const code = 'if (token == null) return; // sk- is a prefix, not a key';
    final tool = const CollabToolStep(
      id: 'call-2',
      name: 'read_file',
      status: CollabToolStatus.done,
      arguments: code,
      result: 'done',
    );

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: SingleChildScrollView(child: CollabToolTrace(tools: [tool])),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('collab-tool-toggle-call-2')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));

    expect(find.text(code), findsOneWidget);
  });
}
