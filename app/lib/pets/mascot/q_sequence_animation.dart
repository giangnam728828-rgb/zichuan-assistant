// Q 版逐帧动画控制器（MASCOT-01 §6 / P4 / MASCOT-03 接入）。
//
// 行为层只说 actionId + facing；这个控制器把它们解析成 `zichuan-q-*`
// 的逐帧 PNG，按 manifest 的 frameMs 推进，缺动作时交给 fallback
// （旧 PetPack 渲染器），绝不拿 walk 帧冒充 idle。
//
// 它不拥有 Timer、不拥有 Ticker：调用方每帧把 nowMs 传进 [advance]，
// 只有真正在播的 actor 才计算下一帧。这样 A 换帧不会让 B 重绘，暂停/
// 后台时也没有空转。
//
// MASCOT-03 修复了三处契约：
//   * turn 的 manifest 方向是 front_left / front_right，而运行时 facing 只有
//     left / right —— 由 [qDirectionFor] 显式解析，三类方向（walk / turn /
//     front）互不回退。
//   * 一次性动作播完后仍保留末帧，但不再作为活跃播放项推进；onDone 只发一次。
//   * loop 以 manifest 为唯一权威；命令层传入不一致的值会显式报错，不静默忽略。

import 'dart:convert';

import 'mascot_actor.dart';
import 'mascot_ids.dart';
import 'mascot_animation.dart';
import 'mascot_trace.dart';

/// One imported frame: where it is, how long it shows, and its visible box.
class QAnimationFrame {
  const QAnimationFrame({required this.asset, required this.ms, required this.alphaBounds});

  final String asset;
  final int ms;

  /// `[x, y, w, h]` (XYWH) on the 640×720 canvas, measured with **alpha > 0**.
  ///
  /// P2 的导入口径是 `alpha > 0`，不是阈值 10；这是“可见像素包围盒”，
  /// 不是触摸命中框（那是 manifest 的 `hitBounds`，二者不可混用）。
  final List<int> alphaBounds;
}

/// Which manifest direction space an action belongs to.
enum QDirectionKind {
  /// `walk` / `walk_v3` / `start_walk` / `stop_walk`：左右两套真实步态。
  locomotion,

  /// `turn`：`front_left` / `front_right`，表示“正面 → 左/右”的过渡。
  turn,

  /// `idle_*` / `tap` / `touch` / `drag_*` / `wave`：只有正面一套。
  front,
}

/// The manifest direction a clip must be looked up with, plus its source.
///
/// [facing] keeps the runtime facing that produced this direction, so a
/// `front_left` clip never loses the fact that it came from
/// `MascotFacing.left`（任务书 3.1：保留过渡方向的来源）。
class QDirection {
  const QDirection(this.wire, {required this.kind, this.facing});

  final String wire;
  final QDirectionKind kind;
  final MascotFacing? facing;

  @override
  String toString() => 'QDirection($wire, ${kind.name}, facing=${facing?.name})';
}

/// The one place runtime facing is mapped onto manifest direction names.
///
/// The three spaces are deliberately disjoint:
///   * locomotion actions take `left` / `right`;
///   * `turn` takes `front_left` / `front_right`;
///   * front-only actions take `front`.
/// No fallback between them is allowed — a missing direction must surface as a
/// missing clip, never as a wrong pose (任务书 3.1).
QDirection qDirectionFor(String action, MascotFacing facing) => switch (action) {
  'turn' => QDirection(
    facing == MascotFacing.left ? 'front_left' : 'front_right',
    kind: QDirectionKind.turn,
    facing: facing,
  ),
  'walk' || 'walk_v3' || 'start_walk' || 'stop_walk' => QDirection(
    facing.name,
    kind: QDirectionKind.locomotion,
    facing: facing,
  ),
  _ => QDirection('front', kind: QDirectionKind.front, facing: facing),
};

/// One action in one direction for one actor.
class QAnimationClip {
  const QAnimationClip({required this.action, required this.direction, required this.frames, required this.loop});

  final String action;
  final String direction;
  final List<QAnimationFrame> frames;

  /// Manifest-owned playback property (the single authority, see [play]).
  final bool loop;

  int get totalMs => frames.fold(0, (sum, f) => sum + f.ms);
}

/// What one actor shows right now.
class QFrameSnapshot {
  const QFrameSnapshot({
    required this.actor,
    required this.actionId,
    required this.clip,
    required this.index,
    required this.finished,
    required this.requestedFacing,
    required this.direction,
  });

  final MascotActorId actor;

  /// The canonical `MascotActions` ID that asked for this clip.
  final String actionId;
  final QAnimationClip clip;
  final int index;

  /// A non-looping clip reached its last frame and fired `onDone`.
  final bool finished;

  /// Runtime facing at the moment the command was issued.
  final MascotFacing requestedFacing;

  /// The resolved manifest direction (and which space it belongs to).
  final QDirection direction;

  QAnimationFrame get frame => clip.frames[index];
}

/// Every actor's clips, parsed from `assets/pets/zichuan-q/manifest.json`.
///
/// Shape: `actors.{a,b}.actions.{action}.directions.{left,right,front,
/// front_left,front_right}.frames[]`.
class QAnimationLibrary {
  QAnimationLibrary._(this._clips, this._hitBounds, this.canvas, this.anchor);

  final Map<MascotActorId, Map<String, Map<String, QAnimationClip>>> _clips;
  final Map<MascotActorId, List<int>> _hitBounds;
  final ({int w, int h}) canvas;
  final ({int x, int baseline}) anchor;

  /// Actors that have at least one clip.
  Iterable<MascotActorId> get actors => _clips.keys;

  /// Stable per-actor touch box `[x, y, w, h]` — not a per-frame alphaBounds.
  List<int>? hitBoundsOf(MascotActorId actor) => _hitBounds[actor];

  /// Resolves one action for one facing through [qDirectionFor].
  ///
  /// Strict: no `front` fallback for a locomotion/turn action and no
  /// cross-direction guessing. A missing entry means “this clip does not
  /// exist”, and the caller must fall back safely.
  QAnimationClip? clip(MascotActorId actor, String action, MascotFacing facing) {
    final byAction = _clips[actor]?[action];
    if (byAction == null) return null;
    return byAction[qDirectionFor(action, facing).wire];
  }

  /// Whether the actor has any direction of [action] (used by the projector to
  /// decide between “play it” and “safe base idle fallback”).
  bool hasAction(MascotActorId actor, String action) => _clips[actor]?[action] != null;

  /// Parses the shared manifest. Throws [FormatException] on a malformed one;
  /// an actor/action with no frames is skipped rather than trusted.
  factory QAnimationLibrary.fromManifest(Map<String, dynamic> manifest, {String assetRoot = 'assets/pets'}) {
    final actorsRaw = manifest['actors'];
    if (actorsRaw is! Map) throw const FormatException('zichuan-q manifest: missing actors');
    final canvasRaw = manifest['canvas'];
    final anchorRaw = manifest['anchor'];
    if (canvasRaw is! Map || anchorRaw is! Map) {
      throw const FormatException('zichuan-q manifest: missing canvas/anchor');
    }
    final canvas = (w: (canvasRaw['w'] as num?)?.toInt() ?? 0, h: (canvasRaw['h'] as num?)?.toInt() ?? 0);
    final anchor = (
      x: (anchorRaw['x'] as num?)?.toInt() ?? 0,
      baseline: (anchorRaw['baseline'] as num?)?.toInt() ?? 0,
    );
    if (canvas.w <= 0 || canvas.h <= 0) throw const FormatException('zichuan-q manifest: bad canvas');

    final clips = <MascotActorId, Map<String, Map<String, QAnimationClip>>>{};
    final hits = <MascotActorId, List<int>>{};
    for (final entry in actorsRaw.entries) {
      final actorName = entry.key;
      if (actorName is! String) continue;
      final actor = MascotActorId.values.where((a) => a.name == actorName).firstOrNull;
      if (actor == null) continue;
      final actorRaw = entry.value;
      if (actorRaw is! Map) continue;
      final hit = _box(actorRaw['hitBounds']);
      if (hit != null) hits[actor] = hit;
      final actionsRaw = actorRaw['actions'];
      if (actionsRaw is! Map) continue;
      for (final actionEntry in actionsRaw.entries) {
        final actionName = actionEntry.key;
        if (actionName is! String) continue;
        final actionRaw = actionEntry.value;
        if (actionRaw is! Map) continue;
        final directionsRaw = actionRaw['directions'];
        if (directionsRaw is! Map) continue;
        final loop = actionRaw['loop'] != false;
        for (final dirEntry in directionsRaw.entries) {
          final dirName = dirEntry.key;
          if (dirName is! String) continue;
          final dirRaw = dirEntry.value;
          if (dirRaw is! Map) continue;
          final framesRaw = dirRaw['frames'];
          if (framesRaw is! List) continue;
          final frames = <QAnimationFrame>[];
          for (final f in framesRaw) {
            if (f is! Map) continue;
            final file = f['file'];
            final ms = (f['ms'] as num?)?.toInt();
            final bounds = _box(f['alphaBounds']);
            if (file is! String || ms == null || ms <= 0 || bounds == null) continue;
            frames.add(
              QAnimationFrame(
                asset: '$assetRoot/${file.replaceFirst(RegExp(r'^/+'), '')}',
                ms: ms,
                alphaBounds: bounds,
              ),
            );
          }
          if (frames.isEmpty) continue;
          clips.putIfAbsent(actor, () => {}).putIfAbsent(actionName, () => {})[dirName] = QAnimationClip(
            action: actionName,
            direction: dirName,
            frames: frames,
            loop: loop,
          );
        }
      }
    }
    if (clips.isEmpty) throw const FormatException('zichuan-q manifest: no usable clips');
    return QAnimationLibrary._(clips, hits, canvas, anchor);
  }

  /// Reads a JSON string (the same bytes as the bundled manifest).
  factory QAnimationLibrary.parse(String json, {String assetRoot = 'assets/pets'}) {
    final decoded = jsonDecode(json);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('zichuan-q manifest: not an object');
    }
    return QAnimationLibrary.fromManifest(decoded, assetRoot: assetRoot);
  }

  /// `[x,y,w,h]` (XYWH) or `{x,y,w,h}` (manifest hitBounds).
  static List<int>? _box(Object? raw) {
    if (raw is List && raw.length == 4) {
      final out = <int>[];
      for (final v in raw) {
        if (v is! num) return null;
        out.add(v.toInt());
      }
      return out;
    }
    if (raw is Map) {
      final x = (raw['x'] as num?)?.toInt();
      final y = (raw['y'] as num?)?.toInt();
      final w = (raw['w'] as num?)?.toInt();
      final h = (raw['h'] as num?)?.toInt();
      if (x == null || y == null || w == null || h == null) return null;
      return [x, y, w, h];
    }
    return null;
  }
}

/// Canonical action → Q clip action. Only actions with art exist here; the
/// rest fall through to the fallback renderer on purpose.
///
/// `walk` stays frozen walk-v2 until a real-device review accepts walk-v3;
/// [qWalkV3Action] is exposed for internal comparison screens only.
const mascotActionToQAction = <String, String>{
  MascotActions.moveWalk: 'walk',
  MascotActions.idleBreathe: 'idle_breathe',
  MascotActions.idleBlink: 'idle_blink',
  MascotActions.moveTurn: 'turn',
};

/// Internal comparison action; never the default mapping (任务书 6.1).
const qWalkV3Action = 'walk_v3';

class _Playback {
  _Playback({required this.command, required this.clip, required this.startedAt}) : doneFired = false;

  final MascotPlayCommand command;
  final QAnimationClip clip;
  int startedAt;
  bool doneFired;

  /// Playback time already consumed before a pause, in clip milliseconds.
  int frozenElapsed = 0;

  int get speedPercent => (command.speed * 100).round().clamp(1, 1000);
}

/// Plays `zichuan-q` clips for both actors; anything without art goes to
/// [fallback] (the existing pack renderer) instead of showing a wrong pose.
class QSequenceAnimationController implements MascotAnimationController {
  QSequenceAnimationController({required this.library, this.fallback, int Function()? clock})
    : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final QAnimationLibrary library;
  final MascotAnimationController? fallback;
  final int Function() _clock;

  final Map<MascotActorId, _Playback> _playing = {};
  final Map<MascotActorId, QFrameSnapshot> _shown = {};
  var _disposed = false;
  var _paused = false;

  /// The frame each actor shows now; absent while it is on the fallback.
  Map<MascotActorId, QFrameSnapshot> get frames => Map.unmodifiable(_shown);

  QFrameSnapshot? frameOf(MascotActorId actor) => _shown[actor];

  bool get isPaused => _paused;

  @override
  void play(MascotPlayCommand command) {
    if (_disposed) return;
    final qAction = mascotActionToQAction[command.actionId] ?? command.actionId;
    final clip = library.clip(command.actor, qAction, command.facing);
    if (clip == null) {
      MascotTrace.instance.instant(
        'clip.play.missing',
        actor: command.actor.wire,
        data: () => {'action': qAction, 'facing': command.facing.name},
      );
      _playing.remove(command.actor);
      _shown.remove(command.actor);
      fallback?.play(command);
      return;
    }
    // One authority, one explicit conflict rule (任务书 3.3): the manifest owns
    // `loop`; a command that disagrees is a programming error, never silently
    // ignored.
    if (command.loop != clip.loop) {
      throw ArgumentError.value(
        command.loop,
        'command.loop',
        'loop mismatch for ${command.actionId} (${clip.action}/${clip.direction}): '
            'manifest declares ${clip.loop}',
      );
    }
    fallback?.stop(command.actor);
    _playing[command.actor] = _Playback(command: command, clip: clip, startedAt: _clock());
    // M3.2-A: the clip-switch instant — the moment the new clip's first
    // frame is requested. The renderer records when it is actually drawn.
    MascotTrace.instance.instant(
      'clip.play',
      actor: command.actor.wire,
      data: () => {'action': qAction, 'facing': command.facing.name, 'loop': clip.loop, 'frames': clip.frames.length},
    );
    _shown[command.actor] = QFrameSnapshot(
      actor: command.actor,
      actionId: command.actionId,
      clip: clip,
      index: 0,
      finished: false,
      requestedFacing: command.facing,
      direction: qDirectionFor(qAction, command.facing),
    );
  }

  /// Advances every playing actor to [nowMs]. Callers drive this from their
  /// own frame callback; there is no timer inside.
  void advance(int nowMs) {
    if (_disposed || _paused) return;
    for (final entry in _playing.entries.toList()) {
      final actor = entry.key;
      final p = entry.value;
      final clip = p.clip;
      if (clip.frames.length == 1) {
        _publish(actor, p, 0, finished: !clip.loop);
        // A finished one-shot leaves the active set but keeps its shown frame.
        if (!clip.loop) _playing.remove(actor);
        continue;
      }
      var elapsed = nowMs - p.startedAt;
      if (elapsed < 0) elapsed = 0;
      // speed scales the timeline, not the frame durations themselves.
      final scaled = (elapsed * p.speedPercent) ~/ 100;
      var total = clip.totalMs;
      if (total <= 0) total = 1;
      if (clip.loop) {
        final at = scaled % total;
        _publish(actor, p, _indexAt(clip, at), finished: false);
      } else if (scaled >= total) {
        _publish(actor, p, clip.frames.length - 1, finished: true);
        // 任务书 3.2：末帧继续显示，但不再作为活跃播放项推进。移除后
        // `advance` 不会重复计算它，`_shown` 里的 finished 帧不受影响。
        _playing.remove(actor);
      } else {
        _publish(actor, p, _indexAt(clip, scaled), finished: false);
      }
    }
  }

  static int _indexAt(QAnimationClip clip, int at) {
    var acc = 0;
    for (var i = 0; i < clip.frames.length; i++) {
      acc += clip.frames[i].ms;
      if (at < acc) return i;
    }
    return clip.frames.length - 1;
  }

  void _publish(MascotActorId actor, _Playback p, int index, {required bool finished}) {
    final current = _shown[actor];
    final changed = current == null || current.index != index || current.finished != finished;
    if (changed) {
      _shown[actor] = QFrameSnapshot(
        actor: actor,
        actionId: p.command.actionId,
        clip: p.clip,
        index: index,
        finished: finished,
        requestedFacing: p.command.facing,
        direction: qDirectionFor(p.clip.action, p.command.facing),
      );
      // M3.2-A: frame-index changes (and clip switches) — recorded only when
      // the shown frame actually changes, so a steady frame costs nothing.
      MascotTrace.instance.instant(
        'clip.frame',
        actor: actor.wire,
        data: () => {
          'action': p.clip.action,
          'index': index,
          'frameMs': p.clip.frames[index].ms,
          'finished': finished,
        },
      );
    }
    if (finished && !p.doneFired) {
      p.doneFired = true;
      p.command.onDone?.call();
    }
  }

  /// Freezes every playback timeline at [nowMs].
  ///
  /// Used by the stage for pause / background / invisible / TickerMode off.
  /// A one-shot that already finished is not revived: it left `_playing`, its
  /// last frame stays in `_shown`.
  void pause(int nowMs) {
    if (_disposed || _paused) return;
    for (final p in _playing.values) {
      final elapsed = nowMs - p.startedAt;
      p.frozenElapsed = elapsed <= 0 ? 0 : (elapsed * p.speedPercent) ~/ 100;
    }
    _paused = true;
  }

  /// Resumes from the frozen frame instead of jumping the absolute timeline.
  void resume(int nowMs) {
    if (_disposed || !_paused) return;
    for (final p in _playing.values) {
      p.startedAt = nowMs - (p.frozenElapsed * 100) ~/ p.speedPercent;
    }
    _paused = false;
  }

  @override
  void stop(MascotActorId actor) {
    _playing.remove(actor);
    _shown.remove(actor);
    fallback?.stop(actor);
  }

  @override
  void dispose() {
    _disposed = true;
    _playing.clear();
    _shown.clear();
    fallback?.dispose();
  }
}
