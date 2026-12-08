// Q 版逐帧动画控制器（方案 §6 / P4 的 PNG sequence renderer）。
//
// 行为层只说 actionId + facing；这个控制器把它们解析成 `zichuan-q-*`
// 的逐帧 PNG，按 manifest 的 frameMs 推进，缺动作时交给 fallback
// （旧 PetPack 渲染器），绝不拿 walk 帧冒充 idle。
//
// 它不拥有 Timer、不拥有 Ticker：调用方每帧把 nowMs 传进 [advance]，
// 只有真正在播的 actor 才计算下一帧。这样 A 换帧不会让 B 重绘，暂停/
// 后台时也没有空转。

import 'dart:convert';

import 'mascot_actor.dart';
import 'mascot_ids.dart';
import 'mascot_animation.dart';

/// One imported frame: where it is, how long it shows, and its visible box.
class QAnimationFrame {
  const QAnimationFrame({required this.asset, required this.ms, required this.alphaBounds});

  final String asset;
  final int ms;

  /// `[x, y, w, h]` on the 640×720 canvas, alpha threshold 10 (as imported).
  final List<int> alphaBounds;
}

/// One action in one direction for one actor.
class QAnimationClip {
  const QAnimationClip({
    required this.action,
    required this.direction,
    required this.frames,
    required this.loop,
  });

  final String action;
  final String direction;
  final List<QAnimationFrame> frames;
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
  });

  final MascotActorId actor;

  /// The canonical `MascotActions` ID that asked for this clip.
  final String actionId;
  final QAnimationClip clip;
  final int index;

  /// A non-looping clip reached its last frame and fired `onDone`.
  final bool finished;

  QAnimationFrame get frame => clip.frames[index];
}

/// Every actor's clips, parsed from `assets/pets/zichuan-q/manifest.json`.
///
/// Shape: `actors.{a,b}.actions.{action}.directions.{left,right,front}.frames[]`.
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

  QAnimationClip? clip(MascotActorId actor, String action, MascotFacing facing) {
    final byAction = _clips[actor]?[action];
    if (byAction == null) return null;
    return byAction[facing.name] ?? byAction['front'] ?? (byAction.length == 1 ? byAction.values.first : null);
  }

  /// Parses the shared manifest. Throws [FormatException] on a malformed one;
  /// an actor/action with no frames is skipped rather than trusted.
  factory QAnimationLibrary.fromManifest(
    Map<String, dynamic> manifest, {
    String assetRoot = 'assets/pets',
  }) {
    final actorsRaw = manifest['actors'];
    if (actorsRaw is! Map) throw const FormatException('zichuan-q manifest: missing actors');
    final canvasRaw = manifest['canvas'];
    final anchorRaw = manifest['anchor'];
    if (canvasRaw is! Map || anchorRaw is! Map) {
      throw const FormatException('zichuan-q manifest: missing canvas/anchor');
    }
    final canvas = (
      w: (canvasRaw['w'] as num?)?.toInt() ?? 0,
      h: (canvasRaw['h'] as num?)?.toInt() ?? 0,
    );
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
            frames.add(QAnimationFrame(
              asset: '$assetRoot/${file.replaceFirst(RegExp(r'^/+'), '')}',
              ms: ms,
              alphaBounds: bounds,
            ));
          }
          if (frames.isEmpty) continue;
          clips.putIfAbsent(actor, () => {}).putIfAbsent(actionName, () => {})[dirName] =
              QAnimationClip(action: actionName, direction: dirName, frames: frames, loop: loop);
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

  /// `[x,y,w,h]` (frames.json) or `{x,y,w,h}` (manifest hitBounds).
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
const mascotActionToQAction = <String, String>{
  MascotActions.moveWalk: 'walk',
  MascotActions.idleBreathe: 'idle_breathe',
  MascotActions.idleBlink: 'idle_blink',
  MascotActions.moveTurn: 'turn',
};

class _Playback {
  _Playback({
    required this.command,
    required this.clip,
    required this.startedAt,
  }) : doneFired = false;

  final MascotPlayCommand command;
  final QAnimationClip clip;
  final int startedAt;
  bool doneFired;

  int get speedPercent => (command.speed * 100).round().clamp(1, 1000);
}

/// Plays `zichuan-q` clips for both actors; anything without art goes to
/// [fallback] (the existing pack renderer) instead of showing a wrong pose.
class QSequenceAnimationController implements MascotAnimationController {
  QSequenceAnimationController({
    required this.library,
    this.fallback,
    int Function()? clock,
  }) : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final QAnimationLibrary library;
  final MascotAnimationController? fallback;
  final int Function() _clock;

  final Map<MascotActorId, _Playback> _playing = {};
  final Map<MascotActorId, QFrameSnapshot> _shown = {};
  var _disposed = false;

  /// The frame each actor shows now; absent while it is on the fallback.
  Map<MascotActorId, QFrameSnapshot> get frames => Map.unmodifiable(_shown);

  QFrameSnapshot? frameOf(MascotActorId actor) => _shown[actor];

  @override
  void play(MascotPlayCommand command) {
    if (_disposed) return;
    final qAction = mascotActionToQAction[command.actionId] ?? command.actionId;
    final clip = library.clip(command.actor, qAction, command.facing);
    if (clip == null) {
      _playing.remove(command.actor);
      _shown.remove(command.actor);
      fallback?.play(command);
      return;
    }
    fallback?.stop(command.actor);
    _playing[command.actor] = _Playback(command: command, clip: clip, startedAt: _clock());
    _shown[command.actor] = QFrameSnapshot(
      actor: command.actor,
      actionId: command.actionId,
      clip: clip,
      index: 0,
      finished: false,
    );
  }

  /// Advances every playing actor to [nowMs]. Callers drive this from their
  /// own frame callback; there is no timer inside.
  void advance(int nowMs) {
    if (_disposed) return;
    for (final entry in _playing.entries.toList()) {
      final actor = entry.key;
      final p = entry.value;
      final clip = p.clip;
      if (clip.frames.length == 1) {
        _publish(actor, p, 0, finished: !clip.loop);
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
        var acc = 0;
        var index = 0;
        for (var i = 0; i < clip.frames.length; i++) {
          acc += clip.frames[i].ms;
          if (at < acc) {
            index = i;
            break;
          }
        }
        _publish(actor, p, index, finished: false);
      } else {
        if (scaled >= total) {
          _publish(actor, p, clip.frames.length - 1, finished: true);
        } else {
          var acc = 0;
          var index = 0;
          for (var i = 0; i < clip.frames.length; i++) {
            acc += clip.frames[i].ms;
            if (scaled < acc) {
              index = i;
              break;
            }
          }
          _publish(actor, p, index, finished: false);
        }
      }
    }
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
      );
    }
    if (finished && !p.doneFired) {
      p.doneFired = true;
      p.command.onDone?.call();
    }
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
