// 协作子会话的预设与权限（V5.0.3 · P0 · 3.5）。
//
// 议会席位 / 团队队友默认继承普通聊天当前生效的 AgentPreset 与
// PermissionPreset，并且都在模型开始运行之前落地：
// - 席位自己的配置优先于继承值；
// - 只读队友永远强制 read-only，不会因为继承父会话拿到写权限；
// - 权限没应用成功就明确失败，不静默退回权限未知的环境。

import 'package:dsh_app/council/collab_models.dart';
import 'package:dsh_app/council/collab_orchestrator.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

final class _StubCarrier extends DshCarrier {
  @override
  String get kind => 'memory';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(
    String endpoint,
    Map<String, Object?> args, {
    Duration? timeout,
  }) async => RpcError(
    DshRemoteException('gateway/invocation-unavailable', 'no $endpoint'),
  );

  @override
  Future<DshMuxLink> openLink(MuxOptions options) =>
      throw UnsupportedError('no streams');

  @override
  Future<void> close() async {}
}

/// 只记录 setup 调用的客户端：不连网络。
final class _SetupClient extends DshClient {
  _SetupClient() : super.withCarrier(_StubCarrier());

  final created = <String?>[];
  final permissions = <String>[];
  final models = <String>[];
  final trace = <String>[];
  bool permissionOk = true;

  @override
  Future<SessionCreated> createSession({
    String? cwd,
    String? workspaceId,
    String? agentPreset,
    String? sessionId,
  }) async {
    final id = 's${created.length}';
    created.add(agentPreset);
    trace.add('create:$id:${agentPreset ?? '-'}');
    return SessionCreated(id, agentPreset);
  }

  @override
  Future<CommandResult> setPermissionPreset(
    String sessionId,
    String preset,
  ) async {
    permissions.add('$sessionId:$preset');
    trace.add('permission:$preset');
    return CommandResult(
      'c1',
      permissionOk,
      permissionOk ? null : 'permission preset rejected',
    );
  }

  @override
  Future<ModelSelection> setModel(
    String sessionId, {
    required String provider,
    required String model,
    String? reasoningEffort,
  }) async {
    models.add('$sessionId:$model');
    trace.add('model:$model');
    return ModelSelection(
      provider: provider,
      model: model,
      reasoningEffort: reasoningEffort,
    );
  }
}

SeatSpec _seat({
  String id = 'seat0',
  String? agentPreset,
  String? permissionPreset,
  bool readOnly = false,
}) => SeatSpec(
  id: id,
  provider: 'deepseek',
  model: 'flash',
  agentPreset: agentPreset,
  permissionPreset: permissionPreset,
  readOnly: readOnly,
);

void main() {
  test('继承普通聊天的 AgentPreset 与 PermissionPreset，权限先于模型落地', () async {
    final client = _SetupClient();
    final driver = DshCollabDriver(
      client,
      defaults: () => const CollabSessionDefaults(
        agentPreset: 'standard',
        permissionPreset: 'workspace-write',
      ),
    );

    final id = await driver.openSession(_seat());

    expect(id, 's0');
    expect(client.created, ['standard']);
    expect(client.permissions, ['s0:workspace-write']);
    expect(client.models, ['s0:flash']);
    // 先建会话、再权限、最后模型：权限必须在模型开始运行之前。
    expect(client.trace, [
      'create:s0:standard',
      'permission:workspace-write',
      'model:flash',
    ]);
  });

  test('席位自己的配置优先于继承值', () async {
    final client = _SetupClient();
    final driver = DshCollabDriver(
      client,
      defaults: () => const CollabSessionDefaults(
        agentPreset: 'standard',
        permissionPreset: 'workspace-write',
      ),
    );

    await driver.openSession(
      _seat(agentPreset: 'cordis', permissionPreset: 'read-only'),
    );

    expect(client.created, ['cordis']);
    expect(client.permissions, ['s0:read-only']);
  });

  test('只读队友永远强制 read-only，不继承父会话的写权限', () async {
    final client = _SetupClient();
    final driver = DshCollabDriver(
      client,
      defaults: () =>
          const CollabSessionDefaults(permissionPreset: 'danger-full-access'),
    );

    await driver.openSession(_seat(readOnly: true));

    expect(client.permissions, ['s0:read-only']);
  });

  test('权限没应用成功就明确失败，不静默退回默认环境', () async {
    final client = _SetupClient()..permissionOk = false;
    final driver = DshCollabDriver(
      client,
      defaults: () =>
          const CollabSessionDefaults(permissionPreset: 'workspace-write'),
    );

    await expectLater(driver.openSession(_seat()), throwsA(isA<StateError>()));
    // 权限没落地，模型不得开始（没有 setModel 调用）。
    expect(client.models, isEmpty);
  });

  test('没有继承值也没有自己的配置：保留 Host 默认，不凭空写入权限', () async {
    final client = _SetupClient();
    final driver = DshCollabDriver(client);

    await driver.openSession(_seat());

    expect(client.created, [null]);
    expect(client.permissions, isEmpty);
    expect(client.models, ['s0:flash']);
  });

  test('旧会话没有权限字段：落盘再读仍是 null，不覆盖用户现有配置', () {
    final seat = _seat();
    expect(seat.permissionPreset, isNull);
    expect(seat.readOnly, isFalse);
    final back = SeatSpec.fromJson(seat.toJson());
    expect(back.permissionPreset, isNull);
    expect(back.readOnly, isFalse);
    expect(back.agentPreset, isNull);
  });
}
