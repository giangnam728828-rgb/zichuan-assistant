// P0-2 D1/D3 — the constrained drag resolution kernel.
//
// The pre-P0-2 kernel was all-or-nothing: `_validateDragPath` built ONE big
// rect spanning from→to and refused the whole sample when any check failed. Two
// consequences were measured on device (P0 trace, 60 Hz Huawei run):
//
//   * a diagonal sample whose vertical axis pushed into the floor refused the
//     horizontal axis too, so the pet stopped following the finger;
//   * 52 % of the flush samples were refused, and the longest freeze was
//     91 consecutive frames (~2.8 s) while the finger crossed the other actor.
//
// This file replaces that model with a swept-AABB / time-of-impact resolver:
//
//   1. clip the target into the legal foot region — that alone is the
//      "stop at the wall, keep sliding along it" behaviour of D1;
//   2. find the EARLIEST first contact along the requested delta;
//   3. move to the contact point, drop the normal component of the remaining
//      delta and keep the tangential one, so one blocked axis never cancels
//      the other (D1.4/D1.5);
//   4. when the contact is the other actor, try a soft push along the contact
//      normal first and slide only when that push is impossible (D3);
//   5. cap the iterations, so a corner between two zones can never loop (D1.7).
//
// Everything here is in **surface pixels** — the same space as the real
// RenderBox rects the viewport was built from — so the caller converts once
// through `MascotViewport` and the resolver never guesses a scale, never reads
// a clock and never allocates a timer. Same input, same output, always.

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

/// Result of one [MascotDragResolver.resolve] call.
///
/// P0-2 D6: every flag has a counterpart in the `drag.resolve` trace payload,
/// so the Lab can prove which rule produced a frame without recording
/// positions or per-frame spam.
class MascotDragResolution {
  const MascotDragResolution({
    required this.foot,
    required this.requestedFoot,
    required this.otherFoot,
    required this.slidBounds,
    required this.slidForbidden,
    required this.slidOtherActor,
    required this.pushedOther,
    required this.blocked,
    required this.iterations,
  });

  /// Where the foot point ended up.
  final Offset foot;

  /// Where the caller asked it to go, before any clamping.
  final Offset requestedFoot;

  /// The other actor's new foot point when this sample pushed it; null when the
  /// other actor was not moved (no contact, or the push was impossible).
  final Offset? otherFoot;

  /// The request left the activity band and was clipped to it.
  final bool slidBounds;

  /// A forbidden control rect (composer, plugin row, capsule, avoid area)
  /// stopped one component and the tangential one continued.
  final bool slidForbidden;

  /// The other actor stopped one component (pushed or slid past it).
  final bool slidOtherActor;

  /// The other actor really moved out of the way.
  final bool pushedOther;

  /// True when the request could not move the actor at all (no legal space in
  /// either axis). This is the only case that must look like "stuck".
  final bool blocked;

  /// Resolve iterations actually used. Diagnostic only.
  final int iterations;
}

/// One contact between the moving foot point and a blocked zone.
class _Hit {
  const _Hit(this.t, this.axis, this.isOtherActor);

  /// Parametric entry time along the requested delta, in (0, 1].
  final double t;

  /// 0 = the x face was entered (a horizontal wall), 1 = the y face.
  final int axis;

  /// The zone belongs to the other actor (push candidate, D3).
  final bool isOtherActor;
}

/// Constrained resolution of one drag sample (P0-2 D1/D3).
///
/// The geometry mirrors [MascotViewport] exactly:
///   * [bounds] — the legal foot region (`legalFootBounds`), a CLOSED region;
///   * a foot point is blocked by [forbidden] when the body box built from it
///     would overlap the rect, i.e. inside the rect expanded by one draw box;
///   * the other actor blocks the foot region expanded by one draw box **and**
///     [minGapPx], which is the same predicate as `MascotViewport.rectsClear`.
class MascotDragResolver {
  MascotDragResolver({
    required this.bounds,
    required this.drawWidthPx,
    required this.drawHeightPx,
    this.forbidden = const <Rect>[],
    this.otherRect,
    this.minGapPx = 2.0,
    this.maxIterations = 4,
    this.maxPushPx = 72.0,
    this.canPushTo,
  }) : assert(maxIterations >= 1);

  /// Legal foot region (surface px, closed on every edge).
  final Rect bounds;

  final double drawWidthPx;
  final double drawHeightPx;

  /// Real control rects the body must never overlap (surface px).
  final List<Rect> forbidden;

  /// The other actor's draw box right now (surface px), or null.
  final Rect? otherRect;

  /// Pair gap kept between the two bodies (matches `MascotViewport`).
  final double minGapPx;

  /// Hard cap on resolve iterations (D1.7). Four is enough for both corners of
  /// a two-wall pocket; the cap is what makes the loop provably finite.
  final int maxIterations;

  /// Furthest a soft push may move the other actor in one sample (D3 safe cap).
  final double maxPushPx;

  /// Optional authority check for the pushed actor's candidate foot point
  /// (the director passes `world.accepts` here, so the logical kernel stays the
  /// single legal authority). Null means "geometry only".
  final bool Function(Offset foot)? canPushTo;

  static const double _eps = 1e-4;
  static const double _stopEps = 1e-3;

  double get _halfW => drawWidthPx / 2.0;

  /// Foot-point zone whose **open interior** may not hold the foot when the
  /// body must not overlap [rect].
  Rect footZoneFor(Rect rect) =>
      Rect.fromLTRB(rect.left - _halfW, rect.top, rect.right + _halfW, rect.bottom + drawHeightPx);

  /// Foot-point zone blocked by the other actor, including the pair gap.
  ///
  /// This is the exact negation of `MascotViewport.rectsClear`: the two boxes
  /// are clear when at least one axis has `gap >= minGapPx`, so the blocked set
  /// is the rectangle below, open on every edge.
  Rect otherZoneFor(Rect rect) => Rect.fromLTRB(
    rect.left - _halfW - minGapPx,
    rect.top - minGapPx,
    rect.right + _halfW + minGapPx,
    rect.bottom + drawHeightPx + minGapPx,
  );

  /// Resolves `from → target`, sliding along contacts instead of refusing.
  MascotDragResolution resolve({required Offset from, required Offset target}) {
    final start = _clampToBounds(from);
    var goal = target;
    var position = start;
    var otherBox = otherRect;
    // "The request left the band" is measured once: it is the only thing the
    // caller needs to know about the band from this sample.
    final slidBounds = (_clampToBounds(target) - target).distance > _stopEps;
    var slidForbidden = false;
    var slidOther = false;
    var pushed = false;
    Offset? otherFoot = otherBox == null ? null : _footOf(otherBox);
    var iterations = 0;

    while (iterations < maxIterations) {
      iterations++;
      final clipped = _clampToBounds(goal);
      final delta = clipped - position;
      if (delta.distance <= _stopEps) break;

      _Hit? hit;
      for (final rect in forbidden) {
        final candidate = _hit(footZoneFor(rect), position, delta);
        if (candidate != null && (hit == null || candidate.t < hit.t)) hit = candidate;
      }
      if (otherBox != null) {
        final candidate = _hit(otherZoneFor(otherBox), position, delta);
        if (candidate != null && (hit == null || candidate.t < hit.t)) {
          hit = _Hit(candidate.t, candidate.axis, true);
        }
      }

      if (hit == null) {
        position = clipped;
        break;
      }

      // Move to the contact point, then step back a hair so the foot point is
      // strictly outside the zone (the resolver must never leave the actor half
      // a pixel inside a control it just hit).
      final travelled = delta * hit.t;
      position = position + travelled - delta * (1e-3 / delta.distance);
      if (hit.isOtherActor) {
        final normal = _normal(hit.axis, delta);
        final pushedBox = _tryPush(position, delta * (1 - hit.t), otherBox!, normal);
        if (pushedBox != null) {
          otherBox = pushedBox;
          otherFoot = _footOf(pushedBox);
          pushed = true;
          slidOther = true;
          // The obstacle moved: let the same sample use the freed space.
          continue;
        }
        slidOther = true;
        // Only the part of the sample that is LEFT after the contact can
        // continue; sliding the whole delta again would double the movement.
        final remaining = delta * (1 - hit.t);
        final tangential = _without(remaining, normal);
        if (tangential.distance <= _stopEps) break;
        goal = position + tangential;
        continue;
      }

      slidForbidden = true;
      final remaining = delta * (1 - hit.t);
      final tangential = _without(remaining, _normal(hit.axis, delta));
      if (tangential.distance <= _stopEps) break;
      goal = position + tangential;
    }

    // Last line of defence: the final point must be clear. If an iteration
    // landed on a numerical edge, walk back toward the start until it is.
    var foot = _clampToBounds(position);
    for (var i = 0; i < 4 && !_isClear(foot, otherBox); i++) {
      foot = Offset((foot.dx + start.dx) / 2, (foot.dy + start.dy) / 2);
    }
    if (!_isClear(foot, otherBox)) foot = start;

    final requestedDelta = (target - start).distance;
    final movedDelta = (foot - start).distance;
    final blocked = requestedDelta > _stopEps && movedDelta <= _stopEps;
    return MascotDragResolution(
      foot: foot,
      requestedFoot: target,
      otherFoot: pushed ? otherFoot : null,
      slidBounds: slidBounds,
      slidForbidden: slidForbidden,
      slidOtherActor: slidOther,
      pushedOther: pushed,
      blocked: blocked,
      iterations: iterations,
    );
  }

  /// Fraction of `from → to` that is free before the first contact, in [0, 1].
  ///
  /// Used by the fling (D4): a flick travels one straight segment, so the
  /// endpoint is cut at the first wall, control or actor it would touch. No
  /// sliding here on purpose — the coast is one deterministic segment.
  double firstHitFraction({required Offset from, required Offset to}) {
    final start = _clampToBounds(from);
    final delta = to - start;
    if (delta.distance <= _stopEps) return 0.0;
    var best = _boundsExitFraction(start, delta);
    for (final rect in forbidden) {
      final hit = _hit(footZoneFor(rect), start, delta);
      if (hit != null && hit.t < best) best = hit.t;
    }
    if (otherRect != null) {
      final hit = _hit(otherZoneFor(otherRect!), start, delta);
      if (hit != null && hit.t < best) best = hit.t;
    }
    return best.clamp(0.0, 1.0);
  }

  /// Distance of `from → to` that stays legal, clamped to the requested length.
  double freeDistance({required Offset from, required Offset to}) {
    final t = firstHitFraction(from: from, to: to);
    return (to - _clampToBounds(from)).distance * t;
  }

  // -- internals -------------------------------------------------------------

  Offset _clampToBounds(Offset p) =>
      Offset(p.dx.clamp(bounds.left, bounds.right), p.dy.clamp(bounds.top, bounds.bottom));

  Offset _footOf(Rect box) => Offset(box.center.dx, box.bottom);

  static Offset _normal(int axis, Offset delta) {
    if (axis == 0) return Offset(delta.dx >= 0 ? -1 : 1, 0);
    return Offset(0, delta.dy >= 0 ? -1 : 1);
  }

  static Offset _without(Offset delta, Offset normal) {
    final dot = delta.dx * normal.dx + delta.dy * normal.dy;
    return delta - normal * dot;
  }

  bool _insideOpen(Rect zone, Offset p) =>
      p.dx > zone.left + _eps && p.dx < zone.right - _eps && p.dy > zone.top + _eps && p.dy < zone.bottom - _eps;

  /// Forbidden zones use `Rect.contains` semantics on purpose: the logical
  /// kernel (`MascotWorld.accepts` → `footBlocked.contains`) is the legal
  /// authority and it treats the left/top edge as blocked. The two kernels must
  /// agree, otherwise a legal-looking pose is bisected back by half an actor
  /// width on the next frame.
  bool _insideForbidden(Rect zone, Offset p) => zone.contains(p);

  bool _isClear(Offset foot, Rect? otherBox) {
    if (foot.dx < bounds.left - _eps || foot.dx > bounds.right + _eps) return false;
    if (foot.dy < bounds.top - _eps || foot.dy > bounds.bottom + _eps) return false;
    for (final rect in forbidden) {
      if (_insideForbidden(footZoneFor(rect), foot)) return false;
    }
    if (otherBox != null && _insideOpen(otherZoneFor(otherBox), foot)) return false;
    return true;
  }

  /// Parametric entry time into the open interior of [zone] along `delta`.
  ///
  /// Null means "no interior hit within (0, 1]": either the segment misses, only
  /// grazes an edge, or the point already sits inside (an escape must stay
  /// possible, so an actor that starts inside a zone is never trapped by it).
  _Hit? _hit(Rect zone, Offset p, Offset delta) {
    // Already inside the zone: an actor that a geometry change left inside a
    // blocked region must always be able to walk out of it, so the zone is
    // ignored for this sample instead of pinning it there.
    if (_insideOpen(zone, p) || _insideForbidden(zone, p)) return null;
    var entry = 0.0;
    var exit = double.infinity;
    var axis = -1;
    if (delta.dx.abs() < _eps) {
      if (p.dx <= zone.left + _eps || p.dx >= zone.right - _eps) return null;
    } else {
      final t1 = (zone.left - p.dx) / delta.dx;
      final t2 = (zone.right - p.dx) / delta.dx;
      final lo = math.min(t1, t2);
      final hi = math.max(t1, t2);
      if (lo > entry) {
        entry = lo;
        axis = 0;
      }
      if (hi < exit) exit = hi;
    }
    if (delta.dy.abs() < _eps) {
      if (p.dy <= zone.top + _eps || p.dy >= zone.bottom - _eps) return null;
    } else {
      final t1 = (zone.top - p.dy) / delta.dy;
      final t2 = (zone.bottom - p.dy) / delta.dy;
      final lo = math.min(t1, t2);
      final hi = math.max(t1, t2);
      if (lo > entry) {
        entry = lo;
        axis = 1;
      }
      if (hi < exit) exit = hi;
    }
    if (axis < 0) return null;
    // A zero-length overlap means the ray only grazes a corner: no contact.
    if (exit - entry <= _eps) return null;
    // The contact happens after this sample ends.
    if (entry > 1.0) return null;
    // entry <= 0 means "touching the face and heading in": that is a contact
    // at t = 0, not a hit to ignore — otherwise every sample that starts on a
    // contact would tunnel straight through it.
    return _Hit(entry <= _eps ? 0.0 : entry, axis, false);
  }

  /// Where the straight segment leaves the closed bounds (1.0 when it never does).
  double _boundsExitFraction(Offset start, Offset delta) {
    var best = 1.0;
    if (delta.dx > _eps) {
      best = math.min(best, (bounds.right - start.dx) / delta.dx);
    } else if (delta.dx < -_eps) {
      best = math.min(best, (bounds.left - start.dx) / delta.dx);
    }
    if (delta.dy > _eps) {
      best = math.min(best, (bounds.bottom - start.dy) / delta.dy);
    } else if (delta.dy < -_eps) {
      best = math.min(best, (bounds.top - start.dy) / delta.dy);
    }
    return best.clamp(0.0, 1.0);
  }

  /// Soft push (D3): shove the other actor along `-normal` far enough for the
  /// REST of this sample's movement to fit, but never further than
  /// [maxPushPx], the band or a control rect allows.
  ///
  /// "Far enough for the rest" is what makes the push feel like weight rather
  /// than like a small nudge per frame; [maxPushPx] plus the iteration cap is
  /// what keeps a corner or a crowded row from turning into a slide show.
  /// When no shift at all is legal the contact degrades to a slide, which is
  /// exactly D3's "对方没有空间 → 自己沿边滑动".
  Rect? _tryPush(Offset position, Offset remaining, Rect otherBox, Offset normal) {
    final zone = otherZoneFor(otherBox);
    final foot = _footOf(otherBox);
    final double wanted;
    final Offset direction;
    if (normal.dx.abs() > normal.dy.abs()) {
      direction = Offset(-normal.dx, 0);
      final reach = position.dx + remaining.dx;
      wanted = normal.dx < 0 ? (reach + _eps * 8) - zone.left : zone.right - (reach - _eps * 8);
    } else {
      direction = Offset(0, -normal.dy);
      final reach = position.dy + remaining.dy;
      wanted = normal.dy < 0 ? (reach + _eps * 8) - zone.top : zone.bottom - (reach - _eps * 8);
    }
    var shift = math.min(wanted, maxPushPx);
    if (shift <= _eps) return null;
    // Deterministic halving: the largest legal shift in at most 6 tries.
    for (var i = 0; i < 6; i++) {
      final candidate = foot + direction * shift;
      if (_pushIsLegal(candidate, position)) return _boxAtFoot(candidate);
      shift /= 2;
      if (shift <= _eps) break;
    }
    return null;
  }

  /// A pushed foot point is legal when it stays in the band, clear of every
  /// control rect, passes the caller's authority check and clears our box.
  bool _pushIsLegal(Offset candidateFoot, Offset ourFoot) {
    if (candidateFoot.dx < bounds.left - _eps || candidateFoot.dx > bounds.right + _eps) return false;
    if (candidateFoot.dy < bounds.top - _eps || candidateFoot.dy > bounds.bottom + _eps) return false;
    for (final rect in forbidden) {
      if (_insideForbidden(footZoneFor(rect), candidateFoot)) return false;
    }
    if (canPushTo != null && !canPushTo!(candidateFoot)) return false;
    return !_insideOpen(otherZoneFor(_boxAtFoot(candidateFoot)), ourFoot);
  }

  Rect _boxAtFoot(Offset foot) => Rect.fromLTRB(foot.dx - _halfW, foot.dy - drawHeightPx, foot.dx + _halfW, foot.dy);
}

/// Tolerance used when a coordinate is compared against the band edge.
const double kResolverEps = 1e-6;
