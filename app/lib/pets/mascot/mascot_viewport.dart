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
// When the surface is too small for even one actor, tryCreate() returns null
// (constraint D): callers must fall back safely rather than shrink, overlap,
// or let the character leave the band.

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'mascot_world.dart' show MascotWorld;

/// Maps one logical world onto one physical surface. Immutable value object:
/// when the surface geometry changes, rebuild and re-bind (§5.2).
class MascotViewport {
  MascotViewport._({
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

  /// True when at least one full actor draw box fits on this surface.
  bool get isUsable {
    if (!(drawWidthPx > 0) || !(drawHeightPx > 0)) return false;
    if (physicalBounds.width < drawWidthPx) return false;
    if (physicalBounds.height < drawHeightPx) return false;
    return true;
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

  /// Logical forbidden zones: each physical forbidden rect is first expanded by
  /// one actor draw box (the *body*, not just the foot point, must stay out),
  /// then inverse-mapped into logical units.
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

  /// A pair of non-overlapping initial stand spots, or null when the surface
  /// cannot legally hold two actors side by side (constraints C + D).
  ({Offset a, Offset b})? initialPairPlacement() {
    if (!isUsable) return null;
    final c = logicalBounds.center;
    final w = logicalBounds.width;
    final h = logicalBounds.height;
    for (final f in <double>[0.25, 0.2, 0.15, 0.1, 0.05, 0.0]) {
      final a = Offset(c.dx - w * f, c.dy);
      final b = Offset(c.dx + w * f, c.dy);
      if (pairFits(a, b)) return (a: a, b: b);
    }
    // Wide-but-short bands may only separate vertically.
    for (final f in <double>[0.25, 0.15, 0.05]) {
      final a = Offset(c.dx, c.dy - h * f);
      final b = Offset(c.dx, c.dy + h * f);
      if (pairFits(a, b)) return (a: a, b: b);
    }
    return null;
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
