// V5.1 · P0 · 2.2：团队失败消息也要保存最后一次 attempt 的思考与工具。
//
// 这里用真事件流（CollabStreamingDriver）跑完整编排，不做字段级假数据：
// 一次失败后重试成功、两次都失败、历史重进，三种情况都要能从落盘消息里
// 展开当时的 reasoning 与 tools；第二次 attempt 不能混进第一次的尾巴。

import 'dart:io';

import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/council/collab_orchestrator.dart';
import 'package:dsh_app/team/team_models.dart';
import 'package:dsh_app/team/team_orchestrator.dart';
import 'package:dsh_app/team/team_store.dart';
import 'package:flutter_test/flutter_test.dart';

const _token = 'ghp_1234567890abcdefghijklmnopqrstuvwxyz';
const _args = '{"path":"lib/main.dart","token":"$_token"}';

Teammate _mate(String id, String name) => Teammate(id: id, name: name, provider: 'deepseek', model: 'pro');

/// 第 [attempt] 次调用：先给思考，再给一次工具调用/返回，最后成功或失败。
final class _TraceDriver implements CollabSessionDriver, CollabStreamingDriver {
  _TraceDriver({this.failures = 1});

  /// 前几次 attempt 失败（0 = 第一次就成功）。
  final int failures;
  var calls = 0;

  @override
  Future<String> openSession(SeatSpec seat, {String? workspaceId}) async => 's-${seat.id}';

  @override
  Future<TurnOutcome> runTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  }) async {
    throw StateError('流式驱动不应该走 runTurn');
  }

  @override
  Stream<CollabTurnEvent> streamTurn(
    String sessionId,
    String text, {
    Duration? timeout,
    List<CollabAttachment> attachments = const [],
  }) async* {
    calls++;
    final attempt = calls;
    yield CollabTurnThought('第$attempt次思考：先看登录页。');
    yield CollabTurnStage('tool', detail: 'read_file', toolStatus: '执行中', toolId: 'call-$attempt', arguments: _args);
    await Future<void>.delayed(const Duration(milliseconds: 2));
    yield CollabTurnStage(
      'tool',
      detail: 'read_file',
      toolStatus: '完成',
      toolId: 'call-$attempt',
      result: '读取成功，token=$_token',
    );
    if (attempt <= failures) {
      yield CollabTurnDone(TurnOutcome(kind: TurnKind.failed, error: '第$attempt次失败'));
      return;
    }
    yield CollabTurnText('第$attempt次回答。');
    yield CollabTurnDone(TurnOutcome(kind: TurnKind.completed, text: '第$attempt次回答。'));
  }

  @override
  Future<void> cancel(String sessionId) async {}
}

void main() {
  Future<TeamOrchestrator> run(_TraceDriver driver) async {
    final dir = await Directory.systemTemp.createTemp('team-trace-');
    addTearDown(() => dir.delete(recursive: true));
    final orchestrator = TeamOrchestrator(driver: driver, store: TeamStore(dir));
    addTearDown(orchestrator.dispose);
    final created = await orchestrator.create(teammates: [_mate('m1', '阿蓝'), _mate('m2', '阿橙')]);
    await orchestrator.send(created.id, '@阿蓝 看看登录页');
    return orchestrator;
  }

  test('正常成功：思考与工具随消息落盘，历史重进还在', () async {
    final driver = _TraceDriver(failures: 0);
    final orchestrator = await run(driver);
    final state = (await orchestrator.store.list()).single;
    final answer = state.messages.where((m) => m.role == TeamMsgRole.teammate).single;

    expect(answer.failed, isFalse);
    expect(answer.reasoning, contains('第1次思考'));
    expect(answer.tools, hasLength(1));
    expect(answer.tools.single.name, 'read_file');
    expect(answer.tools.single.arguments, contains(_token));
    expect(answer.tools.single.result, contains(_token));

    final reloaded = TeamState.fromJson(state.toJson());
    final back = reloaded.messages.where((m) => m.role == TeamMsgRole.teammate).single;
    expect(back.reasoning, contains('第1次思考'));
    expect(back.tools.single.arguments, contains(_token));
  });

  test('首次失败、第二次成功：只落第二次 attempt 的思考与工具', () async {
    final driver = _TraceDriver(failures: 1);
    final orchestrator = await run(driver);
    final state = (await orchestrator.store.list()).single;
    final answers = state.messages.where((m) => m.role == TeamMsgRole.teammate).toList();

    expect(answers, hasLength(1), reason: '失败后重试成功只留最终回答，不额外造失败消息');
    expect(answers.single.text, '第2次回答。');
    expect(answers.single.reasoning, contains('第2次思考'));
    expect(answers.single.reasoning, isNot(contains('第1次思考')));
    expect(answers.single.tools.single.id, 'call-2');
    expect(answers.single.tools.single.arguments, contains(_token));
  });

  test('两次都失败：失败消息保留第二次 attempt 的思考与工具', () async {
    final driver = _TraceDriver(failures: 2);
    final orchestrator = await run(driver);
    final state = (await orchestrator.store.list()).single;
    final failed = state.messages.where((m) => m.role == TeamMsgRole.teammate).single;

    expect(failed.failed, isTrue);
    expect(failed.text, contains('第2次失败'));
    expect(failed.reasoning, contains('第2次思考'));
    expect(failed.reasoning, isNot(contains('第1次思考')));
    expect(failed.tools.single.id, 'call-2');
    expect(failed.tools.single.result, contains(_token));
  });

  test('失败消息历史重进：思考与工具仍可展开', () async {
    final driver = _TraceDriver(failures: 2);
    final orchestrator = await run(driver);
    final state = (await orchestrator.store.list()).single;

    final reloaded = TeamState.fromJson(state.toJson());
    final failed = reloaded.messages.singleWhere((m) => m.failed);
    expect(failed.failure, isNotNull);
    expect(failed.reasoning, contains('第2次思考'));
    expect(failed.tools.single.name, 'read_file');
    expect(failed.tools.single.id, 'call-2');
  });
}
