// Dev probe for the dual-companion mascot architecture (MASCOT-01).
// Run: flutter run -t lib/dev/mascot_probe_main.dart
//
// A frame-driven MascotDirector renders into the placeholder stage. This is
// the runnable architecture prototype: A/B own positions/facings/actions,
// wander autonomously by personality, meet up for pair interactions, and
// busy work interrupts everything — all from the shared behavior core.

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../pets/mascot/mascot_behavior.dart';
import '../pets/mascot/mascot_director.dart';
import '../pets/mascot/mascot_ids.dart';
import '../pets/mascot/mascot_snapshot.dart';
import '../pets/mascot/mascot_world.dart';
import '../ui/pets/mascot_duo_stage.dart';

void main() => runApp(const _MascotProbeApp());

class _MascotProbeApp extends StatelessWidget {
  const _MascotProbeApp();

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      title: 'mascot probe',
      color: const Color(0xFF10151D),
      builder: (_, _) => const MascotProbeView(),
    );
  }
}

class MascotProbeView extends StatefulWidget {
  const MascotProbeView({super.key});

  @override
  State<MascotProbeView> createState() => _MascotProbeViewState();
}

class _MascotProbeViewState extends State<MascotProbeView> with SingleTickerProviderStateMixin {
  final MascotDirector _director = MascotDirector(world: MascotWorld.forStage(const Size(420, 260)));
  late MascotSnapshot _snapshot;
  Ticker? _ticker;
  Duration _lastElapsed = Duration.zero;
  int _simMs = 0;

  @override
  void initState() {
    super.initState();
    _snapshot = _director.tick(0);
    _ticker = createTicker(_onTick)..start();
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _lastElapsed).inMilliseconds.clamp(0, 64);
    _lastElapsed = elapsed;
    _simMs += dt;
    // 每约 30 秒切换一次工作相位，演示业务状态联动与互动中断。
    final cycle = _simMs ~/ 30000;
    final phase = switch (cycle % 4) {
      1 => MascotWorkPhase.working,
      2 => MascotWorkPhase.thinking,
      _ => MascotWorkPhase.idle,
    };
    _director.applyWork(MascotWorkState(phase: phase, sequence: cycle + 1));
    if (mounted) setState(() => _snapshot = _director.tick(_simMs));
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF10151D),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MascotSnapshotStage(
              snapshot: _snapshot,
              worldSize: const Size(420, 260),
              backgroundColor: const Color(0xFF17202B),
            ),
            const SizedBox(height: 12),
            Text(
              '${_director.workPhase.name} · '
              'A ${_snapshot.actor(MascotActorId.a).state.name} / '
              'B ${_snapshot.actor(MascotActorId.b).state.name}',
              style: const TextStyle(color: Color(0xFFB9C4D4), fontSize: 12),
              textDirection: TextDirection.ltr,
            ),
          ],
        ),
      ),
    );
  }
}
