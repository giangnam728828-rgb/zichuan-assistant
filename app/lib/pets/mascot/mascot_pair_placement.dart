// Deterministic pair placement for two identical actors on one surface.
//
// M2-1 review carry-over: `MascotViewport.initialPairPlacement()` used to try
// only four extreme candidates, so a surface whose edges are blocked by UI but
// whose middle is free was wrongly reported as "cannot hold two actors".
// A `null` there must never be read as "the screen is too small" — it has to
// mean "no legal pair exists", which requires an actual search.
//
// Geometry: two identical axis-aligned boxes of (w, h), foot-anchored, are
// clear of each other with a gap of at least `gap` **iff**
//     |dx| >= w + gap   OR   |dy| >= h + gap
// (the other axis is covered by `accepts`). So it is enough to search the two
// axes independently for a free interval long enough to hold the pair.
//
// For a fixed foot row y, the set of blocked foot-x values is a union of
// intervals derived from each forbidden rect, and that union only changes when
// y crosses `rect.top` or `rect.bottom + drawHeight`. Enumerating those
// critical values (plus region ends and midpoints) therefore visits every
// distinct interval structure — exhaustive for axis-aligned rects, fully
// deterministic, and O(#forbidden) in size.

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

class MascotPairPlacement {
  const MascotPairPlacement._();

  /// Smallest clear gap kept between the two draw boxes (surface px).
  static const double defaultMinGapPx = 2.0;

  /// How far inside the band's bottom edge a "bottom first" pair starts.
  ///
  /// The band's bottom edge maps onto the logical world's bottom edge, and both
  /// `Rect.contains` checks (world legality, drag sweep) treat that edge as
  /// EXCLUSIVE — a foot point exactly on it is legal to *stand* on but makes
  /// every drag rejected. One surface pixel of inset keeps the pair legal for
  /// both without touching any boundary rule.
  static const double _bottomInsetPx = 1.0;

  /// Finds two foot points (surface px) where both actors fit legally and
  /// their real draw boxes keep [minGapPx] apart.
  ///
  /// Returns null **only** when no such pair exists on this surface.
  /// [preferBottom] asks for a pair as close to the band's bottom edge as the
  /// constraints allow (and horizontally centred on the band when that stays
  /// legal). It only changes the ORDER candidates are tried in and never
  /// relaxes a constraint: every returned pair still passes the same
  /// `accepts` / clarity checks. Defaults to false so all other callers keep
  /// their previous behaviour.
  static ({Offset a, Offset b})? solve({
    required Rect legalFootBounds,
    required Rect physicalBounds,
    required double drawWidthPx,
    required double drawHeightPx,
    List<Rect> physicalForbidden = const [],
    double minGapPx = defaultMinGapPx,
    bool preferBottom = false,
  }) {
    if (!(drawWidthPx > 0) || !(drawHeightPx > 0)) return null;
    final foot = legalFootBounds;
    if (!(foot.width > _eps) || !(foot.height > _eps)) return null;

    bool accepts(Offset f) => _accepts(f, physicalBounds, drawWidthPx, drawHeightPx, physicalForbidden);

    final ys = _criticalYs(foot, physicalForbidden, drawHeightPx);
    // Bottom first: the actors stand on the perch line, not against the top
    // edge (where a bubble would have nowhere to go). The bottom-most candidate
    // keeps [_bottomInsetPx] of clearance so the half-open edge stays usable.
    final rows = preferBottom
        ? <double>[foot.bottom - _bottomInsetPx, ...ys.reversed.where((y) => y < foot.bottom - _bottomInsetPx - _eps)]
        : ys;
    final xs = _criticalXs(foot, physicalForbidden, drawWidthPx);

    // Free intervals are recomputed per candidate row/column; the sets are small
    // (O(#forbidden)) and this keeps the search obviously correct.
    final xFreeAt = <double, List<(double, double)>>{
      for (final y in {...ys, ...rows}) y: _freeXIntervals(y, foot, physicalForbidden, drawWidthPx, drawHeightPx),
    };
    final yFreeAt = <double, List<(double, double)>>{
      for (final x in xs) x: _freeYIntervals(x, foot, physicalForbidden, drawWidthPx, drawHeightPx),
    };

    final needX = drawWidthPx + minGapPx;
    final needY = drawHeightPx + minGapPx;

    // Horizontal separation with **independent rows**: a diagonal layout where
    // |dx| >= needX is legal even when the two actors sit on different rows.
    // (The old same-row-only scan missed exactly this; review P1-3.)
    for (final y1 in rows) {
      for (final y2 in rows) {
        final pick = _pickPair(xFreeAt[y1]!, xFreeAt[y2]!, needX);
        if (pick == null) continue;
        final a = Offset(pick.$1, y1);
        final b = Offset(pick.$2, y2);
        if (accepts(a) && accepts(b) && _clear(a, b, drawWidthPx, drawHeightPx, minGapPx)) {
          return preferBottom ? _centredOr(a, b, foot, accepts, drawWidthPx, drawHeightPx, minGapPx) : (a: a, b: b);
        }
      }
    }

    // Vertical separation with independent columns.
    for (final x1 in xs) {
      for (final x2 in xs) {
        final pick = _pickPair(yFreeAt[x1]!, yFreeAt[x2]!, needY);
        if (pick == null) continue;
        final a = Offset(x1, pick.$1);
        final b = Offset(x2, pick.$2);
        if (accepts(a) && accepts(b) && _clear(a, b, drawWidthPx, drawHeightPx, minGapPx)) {
          return (a: a, b: b);
        }
      }
    }
    return null;
  }

  /// Shifts a legal pair horizontally towards the band's centre, keeping it
  /// only when the shifted pair is still legal. Never fabricates clearance.
  static ({Offset a, Offset b}) _centredOr(
    Offset a,
    Offset b,
    Rect foot,
    bool Function(Offset) accepts,
    double drawW,
    double drawH,
    double gap,
  ) {
    final mid = (a.dx + b.dx) / 2;
    final shift = foot.center.dx - mid;
    if (shift.abs() < _eps) return (a: a, b: b);
    final moved = (a: a.translate(shift, 0), b: b.translate(shift, 0));
    if (accepts(moved.a) && accepts(moved.b) && _clear(moved.a, moved.b, drawW, drawH, gap)) {
      return moved;
    }
    return (a: a, b: b);
  }

  /// Picks one value from each interval list that are at least [need] apart.
  ///
  /// Tries "first list's value on the left, second on the right" and the
  /// mirrored case, so callers do not have to consider ordering themselves.
  static (double, double)? _pickPair(List<(double, double)> first, List<(double, double)> second, double need) {
    for (final a in first) {
      for (final b in second) {
        final v1 = a.$1;
        final v2 = math.max(b.$1, v1 + need);
        if (v2 <= b.$2 + _eps) return (v1, v2);
        final w2 = b.$1;
        final w1 = math.max(a.$1, w2 + need);
        if (w1 <= a.$2 + _eps) return (w1, w2);
      }
    }
    return null;
  }

  // -- internals ------------------------------------------------------------

  /// Candidate foot rows: region ends/centre, every place where the blocked-x
  /// interval set changes, plus midpoints between neighbours.
  static List<double> _criticalYs(Rect foot, List<Rect> forbidden, double drawH) {
    final raw = <double>[foot.top, foot.center.dy, foot.bottom];
    for (final f in forbidden) {
      raw.add(f.top);
      raw.add(f.bottom + drawH);
    }
    return _candidates(raw, foot.top, foot.bottom);
  }

  /// Candidate foot columns: region ends/centre, every place where the
  /// blocked-y interval set changes, plus midpoints between neighbours.
  static List<double> _criticalXs(Rect foot, List<Rect> forbidden, double drawW) {
    final raw = <double>[foot.left, foot.center.dx, foot.right];
    for (final f in forbidden) {
      raw.add(f.left - drawW / 2);
      raw.add(f.right + drawW / 2);
    }
    return _candidates(raw, foot.left, foot.right);
  }

  /// Clamp into [lo, hi], sort, dedupe, then add midpoints between neighbours
  /// (a midpoint sits strictly inside a band where the interval set is
  /// constant, so it represents that band).
  static List<double> _candidates(List<double> raw, double lo, double hi) {
    final inside = <double>[];
    for (final v in raw) {
      if (v.isNaN || v.isInfinite) continue;
      inside.add(v.clamp(lo, hi).toDouble());
    }
    inside.sort();
    final uniq = <double>[];
    for (final v in inside) {
      if (uniq.isEmpty || (v - uniq.last).abs() > _eps) uniq.add(v);
    }
    final withMids = <double>[...uniq];
    for (var i = 0; i + 1 < uniq.length; i++) {
      if ((uniq[i + 1] - uniq[i]).abs() > _eps) withMids.add((uniq[i] + uniq[i + 1]) / 2);
    }
    withMids.sort();
    final out = <double>[];
    for (final v in withMids) {
      if (out.isEmpty || (v - out.last).abs() > _eps) out.add(v);
    }
    return out;
  }

  /// Free foot-x intervals at foot row [y].
  ///
  /// A forbidden rect blocks this row when its y-span overlaps the actor box
  /// `[y - drawH, y]`, i.e. `y in (f.top, f.bottom + drawH)` (strict: touching
  /// edges do not overlap).
  static List<(double, double)> _freeXIntervals(double y, Rect foot, List<Rect> forbidden, double drawW, double drawH) {
    var intervals = <(double, double)>[(foot.left, foot.right)];
    for (final f in forbidden) {
      final blocks = y > f.top + _eps && y < f.bottom + drawH - _eps;
      if (!blocks) continue;
      intervals = _subtract(intervals, f.left - drawW / 2, f.right + drawW / 2);
    }
    return intervals;
  }

  /// Free foot-y intervals at foot column [x].
  ///
  /// A forbidden rect blocks this column when its x-span overlaps the actor box
  /// `[x - drawW/2, x + drawW/2]`.
  static List<(double, double)> _freeYIntervals(double x, Rect foot, List<Rect> forbidden, double drawW, double drawH) {
    var intervals = <(double, double)>[(foot.top, foot.bottom)];
    for (final f in forbidden) {
      final blocks = x > f.left - drawW / 2 + _eps && x < f.right + drawW / 2 - _eps;
      if (!blocks) continue;
      intervals = _subtract(intervals, f.top, f.bottom + drawH);
    }
    return intervals;
  }

  static List<(double, double)> _subtract(List<(double, double)> from, double a, double b) {
    if (b <= a) return from;
    final out = <(double, double)>[];
    for (final iv in from) {
      final lo = iv.$1;
      final hi = iv.$2;
      if (b <= lo + _eps || a >= hi - _eps) {
        out.add(iv);
        continue;
      }
      if (a > lo + _eps) out.add((lo, math.min(a, hi)));
      if (b < hi - _eps) out.add((math.max(b, lo), hi));
    }
    return out;
  }

  static bool _accepts(Offset f, Rect pb, double w, double h, List<Rect> forbidden) {
    final box = Rect.fromLTRB(f.dx - w / 2, f.dy - h, f.dx + w / 2, f.dy);
    if (box.left < pb.left - _eps ||
        box.top < pb.top - _eps ||
        box.right > pb.right + _eps ||
        box.bottom > pb.bottom + _eps) {
      return false;
    }
    for (final o in forbidden) {
      if (box.overlaps(o)) return false;
    }
    return true;
  }

  static bool _clear(Offset a, Offset b, double w, double h, double gap) {
    final ra = Rect.fromLTRB(a.dx - w / 2, a.dy - h, a.dx + w / 2, a.dy);
    final rb = Rect.fromLTRB(b.dx - w / 2, b.dy - h, b.dx + w / 2, b.dy);
    if (ra.overlaps(rb)) return false;
    final gx = ra.right <= rb.left ? rb.left - ra.right : (rb.right <= ra.left ? ra.left - rb.right : 0.0);
    final gy = ra.bottom <= rb.top ? rb.top - ra.bottom : (rb.bottom <= ra.top ? ra.top - rb.bottom : 0.0);
    return math.max(gx, gy) >= gap - _eps;
  }

  static const double _eps = 1e-6;
}
