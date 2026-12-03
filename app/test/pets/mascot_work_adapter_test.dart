// 业务状态适配器测试（M2-1 §4.4）：
// PetState → MascotWorkState / 业务上下文 / 一次性信号。
import 'package:dsh_app/pets/mascot/mascot_behavior.dart';
import 'package:dsh_app/pets/mascot/mascot_work_state_adapter.dart';
import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:flutter_test/flutter_test.dart';

PetEvent _event(PetEventKind kind) => PetEvent(
  kind: kind,
  host: HostRef.local,
  sessionId: 's1',
  key: 'k1',
  at: DateTime.fromMillisecondsSinceEpoch(1000),
);

void main() {
  group('状态映射表（11 个 PetStateName 全覆盖）', () {
    test('每个状态都映射到预期相位', () {
      const expected = {
        PetStateName.idle: MascotWorkPhase.idle,
        PetStateName.waking: MascotWorkPhase.idle,
        PetStateName.thinking: MascotWorkPhase.thinking,
        PetStateName.working: MascotWorkPhase.working,
        PetStateName.juggling: MascotWorkPhase.working,
        PetStateName.sweeping: MascotWorkPhase.working,
        PetStateName.carrying: MascotWorkPhase.working,
        PetStateName.notification: MascotWorkPhase.notification,
        PetStateName.attention: MascotWorkPhase.celebrating,
        PetStateName.error: MascotWorkPhase.error,
        PetStateName.sleeping: MascotWorkPhase.sleeping,
      };
      expect(expected.length, PetStateName.values.length, reason: '映射表必须覆盖全部状态');
      for (final entry in expected.entries) {
        expect(MascotWorkStateAdapter.phaseFor(entry.key), entry.value, reason: '${entry.key.name} 映射错误');
      }
    });

    test('睡眠/通知/错误/完成语义不被抹平', () {
      expect(MascotWorkStateAdapter.phaseFor(PetStateName.sleeping), MascotWorkPhase.sleeping);
      expect(MascotWorkStateAdapter.phaseFor(PetStateName.notification), MascotWorkPhase.notification);
      expect(MascotWorkStateAdapter.phaseFor(PetStateName.error), MascotWorkPhase.error);
      expect(MascotWorkStateAdapter.phaseFor(PetStateName.attention), MascotWorkPhase.celebrating);
    });
  });

  group('workSeq：只有语义变化才递增', () {
    test('相同状态重复到达不递增、不产生新状态', () {
      final adapter = MascotWorkStateAdapter();
      final first = adapter.adapt(const PetState(state: PetStateName.idle));
      expect(first, isNotNull);
      expect(first!.sequence, 1);
      expect(adapter.adapt(const PetState(state: PetStateName.idle)), isNull, reason: '同状态不应重复推送');
      expect(adapter.workSeq, 1);
    });

    test('状态变化递增', () {
      final adapter = MascotWorkStateAdapter();
      adapter.adapt(const PetState(state: PetStateName.idle));
      final next = adapter.adapt(const PetState(state: PetStateName.working, tier: 1));
      expect(next, isNotNull);
      expect(next!.phase, MascotWorkPhase.working);
      expect(next.sequence, 2);
    });

    test('tier 变化（同相位）也视为语义变化', () {
      final adapter = MascotWorkStateAdapter();
      adapter.adapt(const PetState(state: PetStateName.working, tier: 1));
      final next = adapter.adapt(const PetState(state: PetStateName.working, tier: 2));
      expect(next, isNotNull);
      expect(next!.sequence, 2);
    });

    test('气泡出现/消失视为语义变化', () {
      final adapter = MascotWorkStateAdapter();
      adapter.adapt(const PetState(state: PetStateName.idle));
      final withBubble = adapter.adapt(
        PetState(
          state: PetStateName.idle,
          bubble: PetBubble(
            id: 'b1',
            kind: PetBubbleKind.done,
            target: const PetTarget(HostRef.local, 's1'),
            count: 1,
            until: DateTime.fromMillisecondsSinceEpoch(9999),
          ),
        ),
      );
      expect(withBubble, isNotNull);
      expect(withBubble!.sequence, 2);
    });

    test('nextWorkSeq 严格单调递增', () {
      final adapter = MascotWorkStateAdapter();
      final a = adapter.nextWorkSeq();
      final b = adapter.nextWorkSeq();
      expect(b, greaterThan(a));
    });
  });

  group('业务上下文保留', () {
    test('tier/active/foreground/quiet/reduceMotion/canStop/size 被保留', () {
      final adapter = MascotWorkStateAdapter();
      adapter.adapt(
        const PetState(
          state: PetStateName.working,
          tier: 3,
          active: true,
          foreground: false,
          quiet: true,
          reduceMotion: true,
          canStop: true,
          size: PetSize.large,
          bodyHeight: 40,
          packId: 'zichuan-duo',
        ),
      );
      final ctx = adapter.context;
      expect(ctx.tier, 3);
      expect(ctx.active, isTrue);
      expect(ctx.foreground, isFalse);
      expect(ctx.quiet, isTrue);
      expect(ctx.reduceMotion, isTrue);
      expect(ctx.canStop, isTrue);
      expect(ctx.size, PetSize.large);
      expect(ctx.bodyHeight, 40);
      expect(ctx.packId, 'zichuan-duo');
    });
  });

  group('一次性信号只来自真实事件源（5 种）', () {
    test('done/failed/stopped/approval/question 全部有映射', () {
      expect(MascotWorkStateAdapter.signalFor(_event(PetEventKind.done))!.kind, MascotSignalKind.taskCompleted);
      expect(MascotWorkStateAdapter.signalFor(_event(PetEventKind.failed))!.kind, MascotSignalKind.taskFailed);
      expect(MascotWorkStateAdapter.signalFor(_event(PetEventKind.stopped))!.kind, MascotSignalKind.taskStopped);
      expect(MascotWorkStateAdapter.signalFor(_event(PetEventKind.approval))!.kind, MascotSignalKind.approvalWaiting);
      expect(MascotWorkStateAdapter.signalFor(_event(PetEventKind.question))!.kind, MascotSignalKind.approvalWaiting);
    });
  });
}
