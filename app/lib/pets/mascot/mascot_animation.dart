// Animation interface (MASCOT-01 §6). The behavior layer speaks action IDs;
// this interface is the ONLY place that turns an action ID into pictures.
// Swapping the placeholder pose sheets for production per-character art —
// or a skeletal engine later — means writing another [MascotAnimationController],
// not touching behavior, interaction or the director (方案 §6 的统一接口).

import 'mascot_actor.dart';
import 'mascot_ids.dart';

/// What a renderer is asked to play for one actor.
class MascotPlayCommand {
  const MascotPlayCommand({
    required this.actor,
    required this.actionId,
    required this.facing,
    required this.loop,
    required this.speed,
    this.onDone,
  });

  final MascotActorId actor;

  /// Canonical action ID (see [MascotActions]); resolve to engine resources
  /// in the controller implementation, never in callers.
  final String actionId;
  final MascotFacing facing;

  /// Loop until replaced, or play once and report through [onDone].
  final bool loop;
  final double speed;

  /// Fired when a non-looping action finished (may be null).
  final void Function()? onDone;
}

/// The animation seam between behavior state and pictures.
abstract class MascotAnimationController {
  /// Starts (or replaces) the action for one actor. Pair actions are simply
  /// played per actor with the same action ID — alignment is the director's
  /// job, already guaranteed by the interaction session's meeting spots.
  void play(MascotPlayCommand command);

  /// Stops one actor's action (pause / hide / dispose paths).
  void stop(MascotActorId actor);

  /// Releases controllers, textures and timers. Idempotent.
  void dispose();
}

/// Records commands instead of drawing — the reference consumer for tests
/// and the simplest possible adapter skeleton for new surfaces.
class RecordingMascotAnimationController implements MascotAnimationController {
  final List<MascotPlayCommand> played = [];
  final List<MascotActorId> stopped = [];
  var disposed = false;

  @override
  void play(MascotPlayCommand command) => played.add(command);

  @override
  void stop(MascotActorId actor) => stopped.add(actor);

  @override
  void dispose() => disposed = true;
}

/// Maps canonical action IDs to the current zichuan-duo pack animation
/// names (the placeholder pose sheets). Pack-level resolution stays with the
/// existing [PetPack]-based renderers; this function is the documented
/// bridge until production per-character art replaces the pair sheets.
String mascotActionToPackAnimName(String actionId) => mascotActionToPackAnim[actionId] ?? 'idle';
