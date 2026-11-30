// 默认标题取第一句话的短版本（V5.0.2 · P1 · 4.2）。
//
// 以前团队直接把第一条用户消息的全文当标题：历史里一行占两行，删除弹层
// 被标题顶到屏幕外。现在只在**显示**时截断，聊天记录与发给模型的文本都不动。

import 'package:dsh_app/collab/collab_conversations.dart';
import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/team/team_models.dart';
import 'package:flutter_test/flutter_test.dart';

const _long =
    '请帮我审查一下这个仓库的滚动引擎实现，重点看三处：一是程序滚动时会不会把已经收起的底部导航重新拉回来，'
    '二是三种模式的视口几何是不是真的共用一套，三是发送消息之后有没有多个动画同时抢位置。'
    '审查完给我一份清单，按严重程度排序，并指出每一处的具体文件和行号。';

TeamState _team(List<TeamMsg> messages, {String title = ''}) => TeamState(
  id: 't1',
  teammates: const [],
  title: title,
  messages: messages,
  createdAt: DateTime(2026, 11, 30),
  updatedAt: DateTime(2026, 11, 30),
);

TeamMsg _ask(String text) =>
    TeamMsg(id: 'm1', role: TeamMsgRole.user, text: text, at: DateTime(2026, 11, 30));

void main() {
  test('短标题原样返回，不加省略号', () {
    expect(collabTitleFrom('看下这个'), '看下这个');
    expect(collabTitleFrom('  前后有空格  '), '前后有空格');
  });

  test('长标题截到上限，以省略号收尾', () {
    final title = collabTitleFrom(_long);
    expect(title.runes.length, lessThanOrEqualTo(49), reason: '上限 48 + 一个省略号');
    expect(title, endsWith('…'));
    expect(_long.startsWith(title.substring(0, title.length - 1)), isTrue, reason: '必须是原文的前缀');
  });

  test('在句末标点处断，不把一句话切一半', () {
    // 第 42 个字符是「，」：36..48 之间最后一个分句点，标题应停在这里。
    const text =
        '请帮我审查一下这个仓库的滚动引擎实现，重点看三处：一是程序滚动时会不会把导航拉回来，二是三种模式的几何是不是共用一套，三是发送后有没有多个动画抢位置。';
    final title = collabTitleFrom(text);
    final body = title.endsWith('…') ? title.substring(0, title.length - 1) : title;
    expect('。！？；，、：'.contains(body[body.length - 1]), isTrue, reason: '截断点要紧跟标点：$title');
    expect(body, endsWith('拉回来，'));
  });

  test('多行输入只取第一行', () {
    expect(collabTitleFrom('第一行是标题\n第二行是正文，很长很长很长'), '第一行是标题');
  });

  test('团队默认标题用短版本；原文一个字都不改', () {
    final team = _team([_ask(_long)]);
    expect(team.displayTitle.runes.length, lessThanOrEqualTo(49));
    expect(team.messages.single.text, _long, reason: '聊天记录里的原文不动');
  });

  test('自定义标题不被截断，也不会被自动覆盖', () {
    const mine = '我自己的名字——很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长';
    final team = _team([_ask(_long)], title: mine);
    expect(team.displayTitle, mine);
  });

  test('没有用户发言时仍是「新团队」', () {
    expect(_team(const []).displayTitle, '新团队');
  });

  test('议会默认标题同样取短版本', () {
    final conversation = CouncilConversation(
      id: 'c1',
      seats: const [SeatSpec(id: 's1', provider: 'p', model: 'm')],
      turns: [CouncilTurn(runId: 'r1', question: _long, at: DateTime(2026, 11, 30))],
      createdAt: DateTime(2026, 11, 30),
      updatedAt: DateTime(2026, 11, 30),
    );
    expect(conversation.displayTitle.runes.length, lessThanOrEqualTo(49));
    expect(conversation.turns.single.question, _long);
  });
}
