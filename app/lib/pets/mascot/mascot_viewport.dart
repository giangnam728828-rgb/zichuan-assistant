// M2-1 §5 — maps the fixed logical world onto one physical surface.
//
// Two ideas are kept deliberately apart (§5.3):
//   * POSITION mapping — a logical point maps to a *foot point* on the
//     surface, covering the whole physical activity band ("全域适配").
//   * DRAW SIZE — the character's on-screen size comes from the real asset
//     pipeline (drawWidthPx / drawHeightPx), never from the mapping's scale.
//     Squeezing the draw size with min(sx, sy) used to crush the in-chat
//     companion to ≈6×8dp; that is explicitly forbidden.
//
// The foot point is the bottom-centre of the character. Every position this
// viewport hands out keeps the *entire* draw box inside the physical bounds
// and out of the physical forbidden zones (M2-1 review constraints A + B):
//   * legalFootBounds = physicalBounds deflated so one full draw box fits;
//   * toSurface() maps logical → that legal foot region;
//   * toLogical() is the exact inverse of the same transform;
//   * forbiddenLogical() first expands each physical forbidden rect by one
//     draw box (so a foot point whose *body* would overlap is rejected even
//     when the point itself is outside the rect), then inverse-maps it.
//
// When the surface cannot give a genuine two-dimensional foot region (too
// small for one actor, or exactly one-actor-sized so the foot region collapses
// to a line/point), tryCreate() returns null (constraint D): callers must fall
// back safely rather than shrink, overlap, or claim a bogus invertible mapping.

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'mascot_pair_placement.dart';
import 'mascot_world.dart' show MascotWorld;

/// Tolerance used by every boundary test that must accept an *edge* pose.
///
/// P0-DRAG-BOUNDS-1: the activity band and the legal foot region are closed
/// regions — a foot exactly on the floor line means "the body exactly touches
/// the composer's top edge", which is legal. Flutter's `Rect.contains` treats
/// right/bottom as exclusive, so this one documented epsilon replaces the ad-hoc
/// `Offset(0, -1)` compensation that used to paper over the refusal.
const double kMascotGeometryEps = 1e-6;

/// Geometry contract (P0 D4 — the single authority for these five terms):
///
/// * **foot anchor** — the canvas point `(anchor.x, baseline)` (Q default
///   `(320, 712)` of a 640×720 canvas) is where the feet stand. The canvas rows
///   below the baseline (`720 − 712 = 8`) are transparent padding, not body.
/// * **body box** — [actorRectAt]: `drawWidthPx` wide, `drawHeightPx` tall, its
///   **bottom edge on the foot point**. This is the unit every collision test
///   uses; it is not the canvas.
/// * **activity band** ([physicalBounds]) — where the body may be. On the chat
///   page its bottom edge is the perch's top edge (composer / plugin row). The
///   band is **closed**: standing exactly on it is legal.
/// * **legal foot region** ([legalFootBounds]) — the band deflated by one body
///   on the left/right/top; closed on all four sides.
/// * **avoid zones** ([physicalForbidden]) — real control rects (plugin entry,
///   status capsules, jump-to-bottom). They are expanded by one body into
///   foot-blocked rects, and touching one means "no overlap", never a second
///   box expansion.
///
/// Maps one logical world onto one physical surface. Immutable value object:
/// when the surface geometry changes, rebuild and re-bind (§5.2).
class MascotViewport {  MascotViewport._({
    required this.logicalBounds,
    required this.physicalBounds,
    required this.drawWidthPx,
    required this.drawHeightPx,
    required List<Rect> physicalForbidden,
  }) : physicalForbidden = List<Rect>.unmodifiable(physicalForbidden);

  /// Minimum clear gap kept between two actor draw boxes, in surface px (§5.4).
  static const double minPairGapPx = 2.0;

  /// The logical frame the Director works in (e.g. 0,0,1600,800).
  final Rect logicalBounds;

  /// The surface region the **whole draw box** of one actor may occupy.
  final Rect physicalBounds;

  /// Character draw size on this surface, taken from the real asset pipeline.
  final double drawWidthPx;
  final double drawHeightPx;

  /// Surface forbidden rects (input row, system bars, notch…), in surface px.
  final List<Rect> physicalForbidden;

  /// Build from a [MascotWorld] (whose `bounds` is the logical frame) plus the
  /// surface geometry and the real draw size.
  ///
  /// Returns null when the surface cannot hold one full actor (constraint D).
  static MascotViewport? tryCreate({
    required MascotWorld world,
    required Rect physicalBounds,
    required double drawWidthPx,
    required double drawHeightPx,
    List<Rect> physicalForbidden = const [],
  }) => tryCreateFromRects(
    logicalBounds: world.bounds,
    physicalBounds: physicalBounds,
    drawWidthPx: drawWidthPx,
    drawHeightPx: drawHeightPx,
    physicalForbidden: physicalForbidden,
  );

  /// Direct builder from bare rects (tests, and surfaces with no world yet).
  static MascotViewport? tryCreateFromRects({
    required Rect logicalBounds,
    required Rect physicalBounds,
    required double drawWidthPx,
    required double drawHeightPx,
    List<Rect> physicalForbidden = const [],
  }) {
    final vp = MascotViewport._(
      logicalBounds: logicalBounds,
      physicalBounds: physicalBounds,
      drawWidthPx: drawWidthPx,
      drawHeightPx: drawHeightPx,
      physicalForbidden: physicalForbidden,
    );
    return vp.isUsable ? vp : null;
  }

  /// True when this viewport is a genuine two-dimensional mapping.
  ///
  /// M2-1 review P1-2: it is not enough that one actor *fits*. The legal foot
  /// region must have **positive area on both axes**, otherwise `toSurface`
  /// collapses every logical point onto a single foot point and `toLogical`
  /// cannot be its inverse — yet the viewport would still claim to be usable.
  /// A surface exactly one actor wide/tall (foot region zero-width/height) is
  /// therefore rejected; callers get null and must fall back safely.
  ///
  /// The logical frame must also be non-degenerate: a zero-width/height logical
  /// world cannot be a reversible mapping either.
  bool get isUsable {
    if (!(drawWidthPx > 0) || !(drawHeightPx > 0)) return false;
    if (!(logicalBounds.width > _eps) || !(logicalBounds.height > _eps)) return false;
    final f = legalFootBounds;
    return f.width > _eps && f.height > _eps;
  }

  /// Region the foot point (bottom-centre) may occupy so the whole draw box
  /// stays inside [physicalBounds].
  Rect get legalFootBounds {
    final halfW = drawWidthPx / 2.0;
    final left = physicalBounds.left + halfW;
    final right = physicalBounds.right - halfW;
    final top = physicalBounds.top + drawHeightPx;
    final bottom = physicalBounds.bottom;
    return Rect.fromLTWH(left, top, math.max(0.0, right - left), math.max(0.0, bottom - top));
  }

  /// Closed-interval test for a surface foot point (P0-DRAG-BOUNDS-1).
  ///
  /// The legal foot region includes its edges: its bottom edge is the floor the
  /// actor is supposed to stand on.
  bool containsFootPoint(Offset footPx) {
    final f = legalFootBounds;
    return footPx.dx >= f.left - kMascotGeometryEps &&
        footPx.dx <= f.right + kMascotGeometryEps &&
        footPx.dy >= f.top - kMascotGeometryEps &&
        footPx.dy <= f.bottom + kMascotGeometryEps;
  }

  /// Map a logical point to a **foot point** on the surface.
  ///
  /// The logical frame is stretched over [legalFootBounds] per axis, so every
  /// logical point — the four corners included — lands at a foot position where
  /// the whole draw box is inside the physical bounds.
  Offset toSurface(Offset logical) {
    final foot = legalFootBounds;
    return Offset(
      _lerp(logical.dx, logicalBounds.left, logicalBounds.right, foot.left, foot.right),
      _lerp(logical.dy, logicalBounds.top, logicalBounds.bottom, foot.top, foot.bottom),
    );
  }

  /// Exact inverse of [toSurface].
  Offset toLogical(Offset footPx) {
    final foot = legalFootBounds;
    return Offset(
      _lerp(footPx.dx, foot.left, foot.right, logicalBounds.left, logicalBounds.right),
      _lerp(footPx.dy, foot.top, foot.bottom, logicalBounds.top, logicalBounds.bottom),
    );
  }

  /// The real draw box of an actor standing at [logical], foot-anchored (the
  /// bottom-centre of the box sits on the mapped foot point).
  Rect actorRectAt(Offset logical) {
    final f = toSurface(logical);
    final halfW = drawWidthPx / 2.0;
    return Rect.fromLTRB(f.dx - halfW, f.dy - drawHeightPx, f.dx + halfW, f.dy);
  }

  /// Logical **foot-point forbidden** zones.
  ///
  /// Each physical forbidden rect is first expanded by one actor draw box (the
  /// *body*, not just the foot point, must stay out), then inverse-mapped into
  /// logical units. The result means exactly: **the actor's position token (foot
  /// point) may not enter these rects**.
  ///
  /// Because the actor size is already baked in here, these rects must be handed
  /// to [MascotWorld] via `MascotSurfaceRestrictions.footBlocked`, which tests
  /// them by point containment and does **not** expand them a second time
  /// (M2-1 review P1-1). Passing them as ordinary obstacles would double-count
  /// the draw box and over-block legal ground.
  List<Rect> forbiddenLogical() {
    final halfW = drawWidthPx / 2.0;
    final out = <Rect>[];
    for (final f in physicalForbidden) {
      // Foot points whose draw box would intersect `f`:
      //   x ∈ (f.left − halfW, f.right + halfW)
      //   y ∈ (f.top,          f.bottom + drawHeightPx)  // the box grows upward
      final footBlock = Rect.fromLTRB(f.left - halfW, f.top, f.right + halfW, f.bottom + drawHeightPx);
      final tl = toLogical(footBlock.topLeft);
      final br = toLogical(footBlock.bottomRight);
      out.add(
        Rect.fromLTRB(math.min(tl.dx, br.dx), math.min(tl.dy, br.dy), math.max(tl.dx, br.dx), math.max(tl.dy, br.dy)),
      );
    }
    return out;
  }

  /// True when an actor at [logical] has its whole draw box inside the physical
  /// bounds and clear of every physical forbidden rect.
  bool acceptsLogical(Offset logical) {
    if (!isUsable) return false;
    final r = actorRectAt(logical);
    if (r.left < physicalBounds.left - _eps ||
        r.top < physicalBounds.top - _eps ||
        r.right > physicalBounds.right + _eps ||
        r.bottom > physicalBounds.bottom + _eps) {
      return false;
    }
    for (final f in physicalForbidden) {
      if (r.overlaps(f)) return false;
    }
    return true;
  }

  /// True when both actors can stand at [logicalA] / [logicalB] with their real
  /// draw boxes separated by at least [minPairGapPx] and not overlapping.
  ///
  /// This is the authoritative screen-space collision check (§5.4). It applies
  /// to *any* pair of stand positions — initial stand spots included, not only
  /// interaction meeting spots.
  bool pairFits(Offset logicalA, Offset logicalB) {
    if (!isUsable) return false;
    if (!acceptsLogical(logicalA) || !acceptsLogical(logicalB)) return false;
    return rectsClear(actorRectAt(logicalA), actorRectAt(logicalB));
  }

  /// Two rects are clear when they do not overlap and keep [minPairGapPx].
  static bool rectsClear(Rect a, Rect b) {
    if (a.overlaps(b)) return false;
    final gapX = a.right <= b.left ? b.left - a.right : (b.right <= a.left ? a.left - b.right : 0.0);
    final gapY = a.bottom <= b.top ? b.top - a.bottom : (b.bottom <= a.top ? a.top - b.bottom : 0.0);
    return math.max(gapX, gapY) >= minPairGapPx - _eps;
  }

  /// True when [other] describes the same surface geometry (bounds, draw size
  /// and forbidden set). Re-binding an identical geometry must be a no-op: it
  /// must not interrupt an interaction that is currently playing
  /// (M2-1 review P1-1).
  bool sameGeometryAs(MascotViewport other) {
    if (logicalBounds != other.logicalBounds) return false;
    if (physicalBounds != other.physicalBounds) return false;
    if (drawWidthPx != other.drawWidthPx || drawHeightPx != other.drawHeightPx) return false;
    if (physicalForbidden.length != other.physicalForbidden.length) return false;
    for (var i = 0; i < physicalForbidden.length; i++) {
      if (physicalForbidden[i] != other.physicalForbidden[i]) return false;
    }
    return true;
  }

  /// A pair of non-overlapping initial stand spots, or null when **no** legal
  /// pair of positions exists on this surface.
  ///
  /// M2-1 review carry-over: this delegates to [MascotPairPlacement], a
  /// deterministic interval search over the actual legal foot region. The old
  /// four-extreme-candidate version could wrongly return null when UI blocked
  /// the edges but the middle was free; therefore `null` now means "provably
  /// no pair", never "my candidates missed".
  ({Offset a, Offset b})? initialPairPlacement() {
    if (!isUsable) return null;
    final px = MascotPairPlacement.solve(
      legalFootBounds: legalFootBounds,
      physicalBounds: physicalBounds,
      drawWidthPx: drawWidthPx,
      drawHeightPx: drawHeightPx,
      physicalForbidden: physicalForbidden,
      minGapPx: minPairGapPx,
    );
    if (px == null) return null;
    return (a: toLogical(px.a), b: toLogical(px.b));
  }

  /// The chat page's pair placement: A left, B right, on the **lowest legal
  /// row** (the floor), stepping up only when a real control blocks the body.
  ///
  /// [initialPairPlacement] deliberately searches the whole legal foot region
  /// and returns the first fit from the top — correct for an arbitrary surface,
  /// wrong for a chat: the busts must stand on the composer / plugin row, not
  /// float at the top of the screen. This method keeps the same deterministic
  /// interval search but walks rows from the floor upwards and tries the
  /// familiar 30 % / 70 % split first, then slides each actor within the free
  /// intervals of that row.
  ///
  /// Returns **surface** foot points (bottom-centre), or null when no legal
  /// pair exists on this surface.
  ({Offset a, Offset b})? chatPairPlacement({double leftShare = 0.30, double rightShare = 0.70}) {
    if (!isUsable) return null;
    final foot = legalFootBounds;
    if (foot.width < drawWidthPx * 2 + minPairGapPx) return null;

    // A foot row is free for a given x when the actor box [y-h, y] does not
    // overlap any forbidden rect. The set of legal rows only changes at these
    // boundaries, so they are the complete candidate set (plus the floor).
    final rows = <double>{foot.bottom};
    for (final f in physicalForbidden) {
      rows.add(f.top);
      rows.add(f.bottom + drawHeightPx);
    }
    final candidates = [
      for (final y in rows)
        if (y >= foot.top - _eps && y <= foot.bottom + _eps) y.clamp(foot.top, foot.bottom).toDouble(),
    ]..sort((a, b) => b.compareTo(a));

    for (final y in candidates) {
      final pair = _pairAtRow(y, foot, leftShare, rightShare);
      if (pair != null) return pair;
    }
    return null;
  }

  /// Best legal A/B feet on the horizontal line [y]: the requested shares
  /// first, then the nearest legal positions in the free x intervals.
  ({Offset a, Offset b})? _pairAtRow(double y, Rect foot, double leftShare, double rightShare) {
    final halfW = drawWidthPx / 2;
    final need = drawWidthPx + minPairGapPx;

    // Free x intervals for the actor box at this row.
    var intervals = <(double, double)>[(foot.left, foot.right)];
    for (final f in physicalForbidden) {
      final bodyTop = y - drawHeightPx;
      final overlaps = y > f.top + _eps && bodyTop < f.bottom - _eps;
      if (!overlaps) continue;
      final a = f.left - halfW;
      final b = f.right + halfW;
      final next = <(double, double)>[];
      for (final iv in intervals) {
        if (b <= iv.$1 + _eps || a >= iv.$2 - _eps) {
          next.add(iv);
          continue;
        }
        if (a > iv.$1 + _eps) next.add((iv.$1, math.min(a, iv.$2)));
        if (b < iv.$2 - _eps) next.add((math.max(b, iv.$1), iv.$2));
      }
      intervals = next;
      if (intervals.isEmpty) return null;
    }

    final desiredA = (physicalBounds.left + physicalBounds.width * leftShare).clamp(foot.left, foot.right).toDouble();
    final desiredB = (physicalBounds.left + physicalBounds.width * rightShare).clamp(foot.left, foot.right).toDouble();

    (double, double)? best;
    var bestCost = double.infinity;
    void consider(double xa, double xb) {
      if (xb - xa < need - _eps) return;
      if (xa < foot.left - _eps || xb > foot.right + _eps) return;
      final cost = (xa - desiredA).abs() + (xb - desiredB).abs();
      if (cost < bestCost) {
        bestCost = cost;
        best = (xa, xb);
      }
    }

    // The shares themselves, when both land in free intervals.
    final clampedA = _nearestInIntervals(desiredA, intervals);
    final clampedB = _nearestInIntervals(desiredB, intervals);
    if (clampedA != null && clampedB != null) consider(clampedA, clampedB);

    // Then the interval edges (a control in the middle leaves free pockets on
    // either side; the pair may have to move into them).
    for (final iv in intervals) {
      for (final other in intervals) {
        consider(iv.$1, other.$2);
        consider(iv.$1, other.$1);
        consider(iv.$2, other.$2);
      }
    }
    final picked = best;
    if (picked == null) return null;
    return (a: Offset(picked.$1, y), b: Offset(picked.$2, y));
  }

  static double? _nearestInIntervals(double x, List<(double, double)> intervals) {
    for (final iv in intervals) {
      if (x >= iv.$1 - _eps && x <= iv.$2 + _eps) return x.clamp(iv.$1, iv.$2).toDouble();
    }
    // Not inside any free pocket: snap to the closest edge.
    double? best;
    var bestDistance = double.infinity;
    for (final iv in intervals) {
      for (final v in [iv.$1, iv.$2]) {
        final d = (v - x).abs();
        if (d < bestDistance) {
          bestDistance = d;
          best = v;
        }
      }
    }
    return best;
  }

  /// Screen-space-validated interaction meeting spots around the midpoint of
  /// the two logical positions. Returns null when the real draw boxes cannot be
  /// placed without overlap (surface too small, or forbidden in the way).
  ({Offset a, Offset b})? meetingSpotsFor(Offset logicalA, Offset logicalB) {
    if (!isUsable) return null;
    final sa = toSurface(logicalA);
    final sb = toSurface(logicalB);
    final foot = legalFootBounds;
    final midX = (sa.dx + sb.dx) / 2.0;
    final half = (drawWidthPx + minPairGapPx) / 2.0;
    final y = ((sa.dy + sb.dy) / 2.0).clamp(foot.top, foot.bottom).toDouble();
    final aPx = Offset((midX - half).clamp(foot.left, foot.right).toDouble(), y);
    final bPx = Offset((midX + half).clamp(foot.left, foot.right).toDouble(), y);
    final a = toLogical(aPx);
    final b = toLogical(bPx);
    if (!pairFits(a, b)) return null;
    return (a: a, b: b);
  }

  static double _lerp(double v, double s0, double s1, double t0, double t1) {
    if (s1 <= s0) return t0;
    final p = (v - s0) / (s1 - s0);
    return t0 + p * (t1 - t0);
  }

  static const double _eps = 1e-6;
}
