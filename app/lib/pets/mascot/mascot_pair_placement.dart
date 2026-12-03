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

  /// Finds two foot points (surface px) where both actors fit legally and
  /// their real draw boxes keep [minGapPx] apart.
  ///
  /// Returns null **only** when no such pair exists on this surface.
  static ({Offset a, Offset b})? solve({
    required Rect legalFootBounds,
    required Rect physicalBounds,
    required double drawWidthPx,
    required double drawHeightPx,
    List<Rect> physicalForbidden = const [],
    double minGapPx = defaultMinGapPx,
  }) {
    if (!(drawWidthPx > 0) || !(drawHeightPx > 0)) return null;
    final foot = legalFootBounds;
    if (!(foot.width > _eps) || !(foot.height > _eps)) return null;

    bool accepts(Offset f) => _accepts(f, physicalBounds, drawWidthPx, drawHeightPx, physicalForbidden);

    // ---- horizontal separation: |dx| >= drawW + gap ----------------------
    for (final y in _criticalYs(foot, physicalForbidden, drawHeightPx)) {
      for (final iv in _freeXIntervals(y, foot, physicalForbidden, drawWidthPx, drawHeightPx)) {
        if (iv.$2 - iv.$1 < drawWidthPx + minGapPx - _eps) continue;
        final a = Offset(iv.$1, y);
        final b = Offset(iv.$1 + drawWidthPx + minGapPx, y);
        if (accepts(a) && accepts(b) && _clear(a, b, drawWidthPx, drawHeightPx, minGapPx)) {
          return (a: a, b: b);
        }
      }
    }

    // ---- vertical separation: |dy| >= drawH + gap ------------------------
    for (final x in _criticalXs(foot, physicalForbidden, drawWidthPx)) {
      for (final iv in _freeYIntervals(x, foot, physicalForbidden, drawWidthPx, drawHeightPx)) {
        if (iv.$2 - iv.$1 < drawHeightPx + minGapPx - _eps) continue;
        final a = Offset(x, iv.$1);
        final b = Offset(x, iv.$1 + drawHeightPx + minGapPx);
        if (accepts(a) && accepts(b) && _clear(a, b, drawWidthPx, drawHeightPx, minGapPx)) {
          return (a: a, b: b);
        }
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
