// 通知标题用成员身份，不用编排提示词（V5.0.3 · P0 · 2.4）。

import 'package:dsh_app/collab/collab_session_book.dart';
import 'package:dsh_app/state/notify_state.dart';
import 'package:flutter_test/flutter_test.dart';

CollabSessionOwner _owner({required CollabSessionKind kind, required String label, String? parentLabel}) =>
    CollabSessionOwner(sessionId: 's1', kind: kind, ownerId: 'o1', label: label, parentLabel: parentLabel);

void main() {
  test('议会的通知标题是「议会 · 成员名」', () {
    expect(collabAlertTitle(_owner(kind: CollabSessionKind.council, label: 'V4 Pro')), '议会 · V4 Pro');
  });

  test('团队的通知标题是「团队 · 队友名」', () {
    expect(collabAlertTitle(_owner(kind: CollabSessionKind.team, label: '小周')), '团队 · 小周');
  });

  test('没有登记或名字为空：退回 Host 标题，不自己编', () {
    expect(collabAlertTitle(null), isNull);
    expect(collabAlertTitle(_owner(kind: CollabSessionKind.council, label: '   ')), isNull);
  });

  test('编排提示词永远不会变成标题', () {
    final title = collabAlertTitle(
      _owner(kind: CollabSessionKind.council, label: 'V4 Pro', parentLabel: '你是议会第 2 位成员，请独立作答：这版要不要上线？'),
    );
    expect(title, '议会 · V4 Pro');
    expect(title, isNot(contains('你是议会')));
    expect(title, isNot(contains('独立作答')));
  });
}
