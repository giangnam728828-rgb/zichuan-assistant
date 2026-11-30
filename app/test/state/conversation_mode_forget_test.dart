// 删除协作会话后的「记忆清理」（V5.0.2 · P0 · 4.5）。
//
// 删掉一条议会/团队之后，模式状态里还留着三样指向它的东西：最后使用的
// id、这条会话的草稿、它的滚动位置。不清的话：切模式回来会去找一个不存在
// 的 id；草稿永远留在存档里；滚动位置也会被下一次同 id 复用。
//
// 这一组只测状态本身，不搭 UI、不碰平台插件。

import 'package:dsh_app/state/conversation_mode_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _host = 'local:local';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  ProviderContainer boot() {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return container;
  }

  test('删除只清自己的草稿、滚动位置与记住的 id，别的会话一个字不动', () {
    final c = boot();
    final n = c.read(conversationModeProvider.notifier);
    n.setMode(ConversationMode.council);
    n.rememberCouncil(_host, 'c1');
    n.saveDraft(ConversationMode.council, _host, 'c1', '要删的那条');
    n.saveDraft(ConversationMode.council, _host, 'c2', '要留的那条');
    n.saveScroll(ConversationMode.council, _host, 'c1', 120);
    n.saveScroll(ConversationMode.council, _host, 'c2', 240);

    n.forgetConversation(ConversationMode.council, _host, 'c1');

    final s = c.read(conversationModeProvider);
    expect(s.councilIdFor(_host), isNull);
    expect(s.draftOf(ConversationMode.council, _host, 'c1'), isEmpty);
    expect(s.scrollOf(ConversationMode.council, _host, 'c1'), isNull);
    expect(s.draftOf(ConversationMode.council, _host, 'c2'), '要留的那条');
    expect(s.scrollOf(ConversationMode.council, _host, 'c2'), 240);
  });

  test('删的正好是当前会话：工作区收到「新建」，不再指向那个 id', () {
    final c = boot();
    final n = c.read(conversationModeProvider.notifier);
    n.setMode(ConversationMode.team);
    n.rememberTeam(_host, 't1');
    final before = c.read(conversationModeProvider).requestNonce;

    n.forgetConversation(ConversationMode.team, _host, 't1');

    final s = c.read(conversationModeProvider);
    expect(s.teamIdFor(_host), isNull);
    expect(s.requestNonce, before + 1, reason: '工作区要重建一次');
    expect(s.createNew, isTrue, reason: '进入空白的新建状态');
  });

  test('删的不是当前会话：只清记忆，工作区不动', () {
    final c = boot();
    final n = c.read(conversationModeProvider.notifier);
    n.setMode(ConversationMode.team);
    n.rememberTeam(_host, 't1');
    final before = c.read(conversationModeProvider).requestNonce;

    n.forgetConversation(ConversationMode.team, _host, 't2');

    final s = c.read(conversationModeProvider);
    expect(s.teamIdFor(_host), 't1', reason: '当前会话还是 t1');
    expect(s.requestNonce, before, reason: '没有任何东西需要重建');
    expect(s.createNew, isFalse);
  });

  test('删议会不影响记住的团队，删团队也不影响议会', () {
    final c = boot();
    final n = c.read(conversationModeProvider.notifier);
    n.rememberCouncil(_host, 'c1');
    n.rememberTeam(_host, 't1');

    n.forgetConversation(ConversationMode.council, _host, 'c1');
    expect(c.read(conversationModeProvider).teamIdFor(_host), 't1');

    n.forgetConversation(ConversationMode.team, _host, 't1');
    expect(c.read(conversationModeProvider).councilIdFor(_host), isNull);
  });

  test('别的主机上的同名 id 不受影响', () {
    final c = boot();
    final n = c.read(conversationModeProvider.notifier);
    n.rememberCouncil('ssh:box', 'c1');
    n.saveDraft(ConversationMode.council, 'ssh:box', 'c1', '另一台机器的草稿');

    n.forgetConversation(ConversationMode.council, _host, 'c1');

    final s = c.read(conversationModeProvider);
    expect(s.councilIdFor('ssh:box'), 'c1');
    expect(s.draftOf(ConversationMode.council, 'ssh:box', 'c1'), '另一台机器的草稿');
  });
}
