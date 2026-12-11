// The shared activity space (MASCOT-01 §4.2). The world is surface-relative:
// the in-app stage and the floating overlay construct it with different
// bounds and forbidden zones (input row, keyboard, system bars, notch), but
// both speak the same world coordinates, so behavior logic never knows which
// surface it is on.
//
// M2-1 §5.5: `bounds` is fixed for the life of a world (the logical frame a
// Director works in), while the restrictions are the *only* geometric input
// that changes when a surface is re-bound (rotation, keyboard, new perch).
// All updates go through [applySurfaceRestrictions] — never through a second
// setter — so there is exactly one way the walkable area can change.
//
// M2-1 review P1-1: there are two *distinct* kinds of restriction and they
// must not be mixed, because one of them already accounts for the actor's
// size and the other does not:
//   * [MascotSurfaceRestrictions.obstacles] — solid rects in **world units**
//     that the actor's whole body must stay out of. `accepts` expands them by
//     the world footprint (`extent`) before testing. This is the original
//     MASCOT-01 behaviour.
//   * [MascotSurfaceRestrictions.footBlocked] — logical rects where the
//     actor's **position token (foot point)** may not enter. A `MascotViewport`
//     has *already* expanded each physical forbidden rect by the real draw box
//     and inverse-mapped it, so the actor size is applied exactly ONCE.
//     `accepts` tests these by point containment and never expands them again.
//
// Double-expanding a viewport-derived region (bug caught in review) made the
// logic layer keep blocking positions the character had already legally left.

import 'dart:math' as math;
import 'dart:typed_data' show ByteData;
import 'dart:ui' show Offset, Rect, Size;

import 'mascot_actor.dart' show MascotFacing;

/// A typed bundle of surface restrictions for [MascotWorld.applySurfaceRestrictions].
///
/// Exactly one kind is ever populated per surface: either legacy logic-space
/// [obstacles] (body-expanded by the world) or viewport-derived [footBlocked]
/// rects (already body-expanded upstream). Keeping them apart guarantees the
/// actor's draw size is applied once and only once.
class MascotSurfaceRestrictions {
  const MascotSurfaceRestrictions._({
    required this.obstacles,
    required this.footBlocked,
    required this.usesFootPointSemantics,
  });

  /// Solid world-unit obstacles the whole body must avoid (world expands them).
  const MascotSurfaceRestrictions.obstacles(List<Rect> rects)
    : this._(obstacles: rects, footBlocked: const [], usesFootPointSemantics: false);

  /// Logical rects the foot point must not enter, already expanded upstream by
  /// one actor draw box (world does NOT expand them again).
  const MascotSurfaceRestrictions.footBlocked(List<Rect> rects)
    : this._(obstacles: const [], footBlocked: rects, usesFootPointSemantics: true);

  final List<Rect> obstacles;
  final List<Rect> footBlocked;
  final bool usesFootPointSemantics;
}

/// Immutable geometric configuration a production runtime builds its own
/// [MascotWorld] from (v24.22 §6; v24.4/v24.5 single-config route).
///
/// This is deliberately NOT a world: a production runtime must never receive a
/// mutable world instance from outside, so the caller hands over a value and the
/// runtime owns the world it builds. The obstacle list is defensively copied
/// here, so mutating the caller's original list afterwards can reach neither
/// this config nor any world built from it.
class MascotWorldConfig {
  MascotWorldConfig({required this.bounds, List<Rect> forbidden = const [], this.extent = MascotWorld.defaultExtent})
    : _forbidden = List<Rect>.unmodifiable(forbidden);

  /// Logical frame of the world. Fixed for the config's lifetime.
  final Rect bounds;

  /// Initial solid obstacles (legacy MASCOT-01 semantics).
  final List<Rect> _forbidden;

  /// Unmodifiable view of the initial solid obstacles.
  List<Rect> get forbidden => _forbidden;

  /// On-screen footprint of one actor in world units.
  final Size extent;

  /// Builds a fresh world that this config shares no mutable state with.
  ///
  /// [MascotWorld] copies the obstacle list again, so two worlds built from the
  /// same config are independent of each other and of the config.
  MascotWorld buildWorld() => MascotWorld(bounds: bounds, forbidden: _forbidden, extent: extent);
}

/// The area two mascots live in. All coordinates are world units — a surface
/// adapter maps them onto its own canvas before drawing.
class MascotWorld {
  MascotWorld({required this.bounds, List<Rect> forbidden = const [], this.extent = defaultExtent})
    : _obstacles = List<Rect>.unmodifiable(forbidden),
      _footBlocked = const [],
      _footPointSemantics = false;

  /// Default on-screen footprint of one actor in world units. Placeholder
  /// until per-character art defines real bounds; pair spacing is derived
  /// from it so two actors never overlap.
  static const Size defaultExtent = Size(56, 72);

  /// Smallest walkable gap kept between the two actors while co-located.
  ///
  /// M2-1 §5.1: raised 48 → 64 (= extent.width + 8). The old 48 was narrower
  /// than one actor's 56-wide footprint, so two actors standing "one spacing
  /// apart" necessarily overlapped by 8 units. This constant is the
  /// **logic-side behaviour margin** only; the authoritative no-overlap check
  /// happens in screen space on the real draw boxes (MascotViewport / §5.4).
  static const double pairSpacing = 64;

  static const double _eps = 1e-9;

  /// Where actors may stand. Nothing is placed outside it, ever.
  ///
  /// Fixed for the world's lifetime: an immutable logical frame. Surface
  /// re-binding changes restrictions, not the logical bounds.
  final Rect bounds;

  /// Solid obstacle rects (legacy MASCOT-01 semantics): the body must avoid.
  List<Rect> _obstacles;

  /// Foot-point-blocked rects (viewport semantics): size already applied.
  List<Rect> _footBlocked;

  /// Whether `accepts` interprets the stored rects as foot-blocked (no box
  /// expansion) rather than as solid obstacles (box expansion).
  bool _footPointSemantics;

  /// Read-only view of the solid obstacles (legacy compatibility).
  List<Rect> get forbidden => _obstacles;

  /// Read-only view of the foot-point-blocked rects (viewport semantics).
  List<Rect> get footBlocked => _footBlocked;

  /// True when this world is driven by a viewport's pre-expanded restrictions.
  bool get usesFootPointSemantics => _footPointSemantics;

  /// On-screen footprint of one actor in world units.
  final Size extent;

  /// The world for the in-app stage: the perch strip area minus composer
  /// overlays. [stageSize] is the stage's logical size.
  factory MascotWorld.forStage(Size stageSize, {EdgeInsetsStage insets = EdgeInsetsStage.zero}) {
    final bounds = Rect.fromLTWH(
      insets.left,
      insets.top,
      math.max(0.0, stageSize.width - insets.left - insets.right),
      math.max(0.0, stageSize.height - insets.top - insets.bottom),
    );
    return MascotWorld(bounds: bounds, forbidden: insets.forbidden);
  }

  /// The world for the floating overlay: nearly the whole screen, minus the
  /// status bar / navigation bar / cutout margins passed as [safe].
  factory MascotWorld.forOverlayScreen(Size screen, {EdgeInsetsStage? safe}) {
    final s = safe ?? EdgeInsetsStage.zero;
    final bounds = Rect.fromLTWH(
      s.left,
      s.top,
      math.max(0.0, screen.width - s.left - s.right),
      math.max(0.0, screen.height - s.top - s.bottom),
    );
    return MascotWorld(bounds: bounds, forbidden: s.forbidden);
  }

  /// Replace the surface restrictions after a geometry change.
  ///
  /// M2-1 §5.5: the single entry point for updating the walkable area. It
  /// deliberately does **not** touch [bounds] — the logical frame never moves
  /// when a surface is re-bound, so actor identity, positions and behaviour
  /// sequences survive rotation / keyboard / perch changes untouched.
  ///
  /// Pass [MascotSurfaceRestrictions.footBlocked] for viewport-derived rects
  /// (already sized) or [MascotSurfaceRestrictions.obstacles] for legacy solid
  /// rects. The lists are copied, so the caller may reuse its own list.
  void applySurfaceRestrictions(MascotSurfaceRestrictions restrictions) {
    _obstacles = List<Rect>.unmodifiable(restrictions.obstacles);
    _footBlocked = List<Rect>.unmodifiable(restrictions.footBlocked);
    _footPointSemantics = restrictions.usesFootPointSemantics;
  }

  /// The actor's real footprint rectangle at [position], centre-anchored,
  /// built from this world's placeholder [extent].
  ///
  /// Logic-side helper. Screen-space truth (real draw box, foot anchoring,
  /// forbidden expansion) lives in `MascotViewport`; this exists so pure
  /// logic tests — and the pair-spacing regression test — stay viewport-free.
  Rect footprintAt(Offset position) => Rect.fromCenter(center: position, width: extent.width, height: extent.height);

  /// True when the actor at [position] is on legal ground.
  ///
  /// In legacy mode ([MascotSurfaceRestrictions.obstacles]) the whole
  /// footprint must sit inside [bounds] and off every obstacle — the actor size
  /// is applied here. In foot-point mode (viewport-derived) the position token
  /// must sit inside [bounds] and outside every pre-expanded [footBlocked] rect
  /// — no second box expansion, so a size already accounted for upstream is
  /// never counted twice (M2-1 review P1-1).
  bool accepts(Offset position) {
    if (_footPointSemantics) {
      if (!_inClosedBounds(position)) return false;
      for (final b in _footBlocked) {
        if (b.contains(position)) return false;
      }
      return true;
    }
    final foot = footprintAt(position);
    if (!bounds.contains(foot.topLeft) || !bounds.contains(foot.bottomRight)) return false;
    for (final f in _obstacles) {
      if (foot.overlaps(f)) return false;
    }
    return true;
  }

  /// Closed-interval bounds test for the foot-point token (P0-DRAG-BOUNDS-1).
  ///
  /// The surface deflates the draw box before [bounds] is chosen, so the
  /// boundary itself means "the body exactly touches the surface edge" — a legal
  /// pose. `Rect.contains` treats right/bottom as exclusive, which made the
  /// floor row (the composer's top edge) unreachable and refused every drag
  /// along it. Forbidden rects deliberately keep the half-open rule: they were
  /// expanded by one whole body, so touching one is "no overlap".
  bool _inClosedBounds(Offset p) =>
      p.dx >= bounds.left - _eps &&
      p.dx <= bounds.right + _eps &&
      p.dy >= bounds.top - _eps &&
      p.dy <= bounds.bottom + _eps;

  /// True when the **whole segment** [from] → [to] is on legal ground
  /// (v24.22 §3).
  ///
  /// This is a continuous test, never a sampler: a fixed-step sampler can walk
  /// straight through a thin forbidden strip between two samples, and a missed
  /// collision is not a "close enough" result — it is a wrong one.
  ///
  /// The boundary semantics follow [accepts] exactly, and they differ per mode:
  ///   * foot-point mode: the position token is legal on the **closed** bounds
  ///     (P0-DRAG-BOUNDS-1 — the floor row of a surface maps onto
  ///     `bounds.bottom`, and `Rect.contains` excludes it, which used to refuse
  ///     every drag along the composer's top edge), and a foot-blocked rect is
  ///     rejected only in its **open interior** (it was already expanded by one
  ///     body upstream, so touching it means "no overlap");
  ///   * legacy obstacle mode tests the footprint with [Rect.overlaps], which is
  ///     a strict intersection, so **all four** edges are exclusive.
  ///
  /// Touching an edge exactly is therefore legal in both modes, and crossing it
  /// is not.
  bool acceptsSegment(Offset from, Offset to) {
    if (_footPointSemantics) {
      // The position token must stay inside bounds and out of every
      // pre-expanded foot-blocked rect for the entire segment. The rect test is
      // the strict interior, i.e. exactly what `contains` means in [accepts],
      // so a path that grazes a blocked rect's edge is not refused while every
      // sample of it is legal.
      if (!_inClosedBounds(from) || !_inClosedBounds(to)) return false;
      for (final b in _footBlocked) {
        if (_segmentHits(from, to, b, strictAllEdges: true)) return false;
      }
      return true;
    }
    // Legacy mode: the actor's whole footprint travels along the segment, which
    // is the same test as sweeping the obstacles outwards by half the footprint
    // and testing the centre path against them.
    final halfW = extent.width / 2;
    final halfH = extent.height / 2;
    final allowed = Rect.fromLTRB(bounds.left + halfW, bounds.top + halfH, bounds.right - halfW, bounds.bottom - halfH);
    if (!allowed.contains(from) || !allowed.contains(to)) return false;
    for (final f in _obstacles) {
      final expanded = Rect.fromLTRB(f.left - halfW, f.top - halfH, f.right + halfW, f.bottom + halfH);
      // Footprint-vs-obstacle overlap is a strict intersection, so all four
      // edges of the expanded rect are exclusive here.
      if (_segmentHits(from, to, expanded, strictAllEdges: true)) return false;
    }
    return true;
  }

  /// Continuous segment-vs-rect intersection test (no sampling).
  ///
  /// With [strictAllEdges] the rect behaves as the open set
  /// `(left, right) × (top, bottom)` (matching [Rect.overlaps]); otherwise it
  /// behaves as `[left, right) × [top, bottom)` (matching [Rect.contains]).
  bool _segmentHits(Offset from, Offset to, Rect r, {required bool strictAllEdges}) {
    final dx = to.dx - from.dx;
    final dy = to.dy - from.dy;

    // Liang–Barsky against the CLOSED rect first: this narrows the parameter
    // range to the part of the segment that can possibly be inside.
    var tMin = 0.0;
    var tMax = 1.0;
    bool clip(double p, double q) {
      if (p == 0) return q >= 0; // parallel to this edge and outside it
      final t = q / p;
      if (p < 0) {
        if (t > tMax) return false;
        if (t > tMin) tMin = t;
      } else {
        if (t < tMin) return false;
        if (t < tMax) tMax = t;
      }
      return true;
    }

    if (!clip(-dx, from.dx - r.left)) return false;
    if (!clip(dx, r.right - from.dx)) return false;
    if (!clip(-dy, from.dy - r.top)) return false;
    if (!clip(dy, r.bottom - from.dy)) return false;
    if (tMin > tMax) return false;

    // Degenerate overlap (the segment only touches the closed rect at one
    // point): ask the rect itself, with the semantics of the current mode.
    if (tMin == tMax) {
      final p = Offset(from.dx + dx * tMin, from.dy + dy * tMin);
      return strictAllEdges ? p.dx > r.left && p.dx < r.right && p.dy > r.top && p.dy < r.bottom : r.contains(p);
    }

    // A non-degenerate stretch of the segment lies inside the closed rect. It
    // misses the exclusive edges only when the whole stretch sits exactly on
    // one of them, which requires the segment to be parallel to that edge.
    if (dx == 0) {
      if (strictAllEdges ? (from.dx <= r.left || from.dx >= r.right) : from.dx >= r.right) return false;
    }
    if (dy == 0) {
      if (strictAllEdges ? (from.dy <= r.top || from.dy >= r.bottom) : from.dy >= r.bottom) return false;
    }
    return true;
  }

  /// Pull [position] back inside the bounds (used for drag release, not for
  /// proposals — proposals reject instead of clamp).
  Offset clamp(Offset position) {
    final halfW = extent.width / 2;
    final halfH = extent.height / 2;
    final x = position.dx.clamp(bounds.left + halfW, math.max(bounds.left + halfW, bounds.right - halfW)).toDouble();
    final y = position.dy.clamp(bounds.top + halfH, math.max(bounds.top + halfH, bounds.bottom - halfH)).toDouble();
    return Offset(x, y);
  }

  /// A random walkable target, or null when this world admits no walkable
  /// point at all.
  ///
  /// M2-1 review P2-2: the old fallback returned the clamped centre **without
  /// validating it**, so a pathological surface could hand the behaviour layer
  /// an illegal target. Now the random phase is followed by a deterministic
  /// nearest-walkable sweep, and failure is reported as null instead of a
  /// guess — callers must fall back to a quiet action.
  Offset? proposeTarget(math.Random random, {Offset? near, double radius = 160}) {
    for (var attempt = 0; attempt < 12; attempt++) {
      final angle = random.nextDouble() * math.pi * 2;
      final distance = radius * (0.35 + 0.65 * random.nextDouble());
      final candidate = clamp(
        Offset(
          (near?.dx ?? bounds.center.dx) + math.cos(angle) * distance,
          (near?.dy ?? bounds.center.dy) + math.sin(angle) * distance * 0.6,
        ),
      );
      if (accepts(candidate)) return candidate;
    }
    return nearestWalkable(near ?? bounds.center);
  }

  /// The closest position to [p] that [accepts] returns true for, or null when
  /// **no** legal position exists.
  ///
  /// M2-1 review P2-1: the previous expanding-ring sampler could miss a narrow
  /// but real free pocket. This version is exhaustive for axis-aligned rects:
  ///
  /// * the feasible set is `allowed` minus a union of axis-aligned rects, so its
  ///   boundary is made of horizontal/vertical segments whose endpoints have
  ///   coordinates drawn from `{allowed edges} ∪ {block edges}`;
  /// * the nearest point from `p` therefore lies on such a segment — either the
  ///   perpendicular projection (covered by the x-sweep and y-sweep) or a corner
  ///   (covered by the full cross product of candidate x/y values).
  ///
  /// Hence a non-null result always satisfies [accepts], and null means the
  /// feasible set is genuinely empty (not "sampling missed it").
  ///
  /// Half-open edges (review round 4, P2): [Rect.contains] treats right/bottom
  /// as exclusive, so a legal region can be *open* along an edge — the closest
  /// legal point to `p` may then sit one representable double away from an
  /// edge that is itself illegal (e.g. a block's `left` edge is blocked while
  /// `left - ulp` is legal). Candidate coordinates therefore include the
  /// adjacent representable values of every edge, and the result is the
  /// closest **representable** legal point: when the continuous infimum is not
  /// attainable, "close enough to the limit" is the honest contract, not
  /// "the mathematical minimum".
  Offset? nearestWalkable(Offset p) {
    final halfW = extent.width / 2;
    final halfH = extent.height / 2;

    // In foot-point mode the position token itself must avoid the rects; in
    // obstacle mode the actor's whole footprint must avoid them, which is the
    // same test after expanding each obstacle by half the footprint.
    final Rect allowed;
    final List<Rect> blocks;
    if (_footPointSemantics) {
      allowed = bounds;
      blocks = _footBlocked;
    } else {
      allowed = Rect.fromLTRB(bounds.left + halfW, bounds.top + halfH, bounds.right - halfW, bounds.bottom - halfH);
      blocks = [
        for (final f in _obstacles) Rect.fromLTRB(f.left - halfW, f.top - halfH, f.right + halfW, f.bottom + halfH),
      ];
    }
    if (allowed.width < 0 || allowed.height < 0) return null;

    // The authority is [accepts]; never re-implement its boundary rules here.
    // (A hand-rolled copy diverged once already: dart:ui's Rect.contains treats
    // the right/bottom edge as EXCLUSIVE, so `<= allowed.right` admitted points
    // that accepts() rejects — the outward boundary of a surface is not legal.)
    bool legal(Offset c) => accepts(c);

    final start = Offset(
      p.dx.clamp(allowed.left, allowed.right).toDouble(),
      p.dy.clamp(allowed.top, allowed.bottom).toDouble(),
    );
    if (legal(start)) return start;

    final xs = <double>{allowed.left, allowed.right, start.dx};
    final ys = <double>{allowed.top, allowed.bottom, start.dy};
    for (final b in blocks) {
      xs
        ..add(b.left)
        ..add(b.right);
      ys
        ..add(b.top)
        ..add(b.bottom);
    }
    // Coordinates to sweep. Midpoints matter: with inclusive containment
    // (foot rects) a legal pocket can be an OPEN interval whose own boundary
    // coordinates are all blocked, so edge-only candidates would miss it.
    // The ULP neighbours matter for the same reason in the other direction: on
    // a half-open edge the legal point can be *arbitrarily* close to a blocked
    // coordinate, so sampling only edges/midpoints can return a point hundreds
    // of units away when one ULP would do (review round 4, P2).
    //
    // P0-DRAG-BOUNDS-1: the outer bounds are now closed, so `accepts` tolerates a
    // hair outside them; the search must NOT. Candidates are filtered on the
    // exact bound, otherwise the nearest "legal" point to any input becomes a
    // -5e-324 sliver just outside the surface instead of the real pocket.
    List<double> axes(Set<double> raw, double lo, double hi) {
      final base = raw.where((v) => v >= lo && v <= hi).toList()..sort();
      final withMids = <double>[...base];
      for (var i = 0; i + 1 < base.length; i++) {
        final gap = base[i + 1] - base[i];
        if (gap > _eps) withMids.add(base[i] + gap / 2);
      }
      final expanded = <double>[];
      for (final v in withMids) {
        expanded
          ..add(_nextDown(v))
          ..add(v)
          ..add(_nextUp(v));
      }
      expanded.sort();
      // The ULP neighbours are for blocked-rect edges only. A neighbour of a
      // surface edge would sit outside the world, and `accepts` now tolerates a
      // hair outside, so it must be dropped here (P0-DRAG-BOUNDS-1).
      return [
        for (final v in expanded)
          if (v >= lo && v <= hi) v,
      ];
    }

    final xsIn = axes(xs, allowed.left, allowed.right);
    final ysIn = axes(ys, allowed.top, allowed.bottom);

    Offset? best;
    var bestDistance = double.infinity;
    void consider(Offset candidate) {
      if (!legal(candidate)) return;
      // Distance is measured from the ORIGINAL input, not from the clamped
      // `start` (review P2-1 round 4): when p lies outside the allowed area the
      // two metrics can rank two legal pockets differently, and the contract is
      // "closest to p".
      final d = (candidate - p).distance;
      if (d < bestDistance - 1e-9) {
        bestDistance = d;
        best = candidate;
      }
    }

    for (final x in xsIn) {
      consider(Offset(x, start.dy));
    }
    for (final y in ysIn) {
      consider(Offset(start.dx, y));
    }
    for (final x in xsIn) {
      for (final y in ysIn) {
        consider(Offset(x, y));
      }
    }
    return best;
  }

  /// Distance between two actors (center to center).
  double distance(Offset a, Offset b) => (a - b).distance;

  /// Where two actors stand to interact: symmetric spots around the midpoint,
  /// spaced [pairSpacing] apart, both clamped walkable. Returns null when the
  /// clamped spots would collide (surface too small for a pair action).
  ///
  /// This is the **logic-side** meeting proposal; it guarantees the behaviour
  /// margin [pairSpacing] but cannot know the real on-screen draw box. The
  /// viewport must re-validate the resulting spots against the real actor
  /// rectangles (§5.4) before an interaction is allowed to proceed.
  ({Offset a, Offset b, MascotFacing facingA, MascotFacing facingB})? meetingSpots(Offset pa, Offset pb) {
    final mid = Offset((pa.dx + pb.dx) / 2, (pa.dy + pb.dy) / 2);
    final half = pairSpacing / 2;
    var spotA = clamp(Offset(mid.dx - half, mid.dy));
    var spotB = clamp(Offset(mid.dx + half, mid.dy));
    // The clamps can fold the two spots together on a tiny surface; nudge
    // apart once, then give up rather than let the actors overlap.
    if ((spotA - spotB).distance < pairSpacing * 0.8) {
      spotA = Offset(spotA.dx - half, spotA.dy);
      spotB = Offset(spotB.dx + half, spotB.dy);
    }
    // M2-1 review P2-3: validate BOTH spots on the normal path too. Previously
    // only the "nudged apart" branch checked them, so an obstacle sitting
    // between two legal stands could still produce an illegal meeting point.
    if (!accepts(spotA) || !accepts(spotB)) return null;
    return (
      a: spotA,
      b: spotB,
      facingA: MascotFacing.towards(spotA, spotB),
      facingB: MascotFacing.towards(spotB, spotA),
    );
  }
}

/// Read-only window onto a [MascotWorld] for the behaviour planner
/// (v24.22 §6; v24.5 P2-2).
///
/// The planner may query geometry and ask for proposals, but it cannot mutate
/// the world: [MascotWorld.applySurfaceRestrictions] and every other mutator
/// are simply not reachable through this type. The wrapped world is private and
/// this type is not a [MascotWorld], so a cast cannot recover the real world
/// either — "read-only view" is enforced by the type, not by convention.
class MascotWorldView {
  const MascotWorldView(this._world);

  final MascotWorld _world;

  /// Where actors may stand.
  Rect get bounds => _world.bounds;

  /// On-screen footprint of one actor in world units.
  Size get extent => _world.extent;

  /// The single legality authority (see [MascotWorld.accepts]).
  bool accepts(Offset position) => _world.accepts(position);

  /// The actor's footprint rectangle at [position].
  Rect footprintAt(Offset position) => _world.footprintAt(position);

  /// Pulls [position] back inside the bounds.
  Offset clamp(Offset position) => _world.clamp(position);

  /// Closest legal position to [p], or null when none exists.
  Offset? nearestWalkable(Offset p) => _world.nearestWalkable(p);

  /// A random walkable target, or null when the world admits none.
  Offset? proposeTarget(math.Random random, {Offset? near, double radius = 160}) =>
      _world.proposeTarget(random, near: near, radius: radius);

  /// Distance between two actors (center to center).
  double distance(Offset a, Offset b) => _world.distance(a, b);

  /// Logic-side meeting proposal for two actors.
  ({Offset a, Offset b, MascotFacing facingA, MascotFacing facingB})? meetingSpots(Offset pa, Offset pb) =>
      _world.meetingSpots(pa, pb);
}

/// Insets + forbidden rects of a surface, kept as plain values so the pure
/// world math stays free of Flutter's EdgeInsets (which is fine too, but
/// this keeps the data trivially serializable for the overlay adapter).
class EdgeInsetsStage {
  const EdgeInsetsStage({this.left = 0, this.top = 0, this.right = 0, this.bottom = 0, this.forbidden = const []});

  static const zero = EdgeInsetsStage();

  final double left;
  final double top;
  final double right;
  final double bottom;
  final List<Rect> forbidden;
}

/// The adjacent representable double strictly below [v] (one ULP down).
///
/// [nearestWalkable] needs it because `dart:ui`'s `Rect.contains` excludes the
/// right/bottom edges: the nearest legal point to a blocked coordinate can be
/// the immediately preceding double, and no finite set of "nice" samples can
/// express that.
double _nextDown(double v) {
  if (v.isNaN || v == double.negativeInfinity) return v;
  if (v == 0.0) return -double.minPositive;
  final data = ByteData(8)..setFloat64(0, v);
  final bits = data.getUint64(0);
  data.setUint64(0, v > 0 ? bits - 1 : bits + 1);
  return data.getFloat64(0);
}

/// The adjacent representable double strictly above [v] (one ULP up).
double _nextUp(double v) {
  if (v.isNaN || v == double.infinity) return v;
  if (v == 0.0) return double.minPositive;
  final data = ByteData(8)..setFloat64(0, v);
  final bits = data.getUint64(0);
  data.setUint64(0, v > 0 ? bits + 1 : bits - 1);
  return data.getFloat64(0);
}
