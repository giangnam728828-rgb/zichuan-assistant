// The shared activity space (MASCOT-01 §4.2). The world is surface-relative:
// the in-app stage and the floating overlay construct it with different
// bounds and forbidden zones (input row, keyboard, system bars, notch), but
// both speak the same world coordinates, so behavior logic never knows which
// surface it is on.

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'mascot_actor.dart' show MascotFacing;

/// The area two mascots live in. All coordinates are world units — a surface
/// adapter maps them onto its own canvas before drawing.
class MascotWorld {
  const MascotWorld({required this.bounds, this.forbidden = const [], this.extent = defaultExtent});

  /// Default on-screen footprint of one actor in world units. Placeholder
  /// until per-character art defines real bounds; pair spacing is derived
  /// from it so two actors never overlap.
  static const Size defaultExtent = Size(56, 72);

  /// Smallest walkable gap kept between the two actors while co-located.
  static const double pairSpacing = 48;

  /// Where actors may stand. Nothing is placed outside it, ever.
  final Rect bounds;

  /// Rectangles actors never enter (input row, send button, jump-to-bottom
  /// key, system bars). Positions inside them are rejected, not clamped.
  final List<Rect> forbidden;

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

  /// True when the actor's whole footprint at [position] fits inside the
  /// bounds and out of every forbidden rect.
  bool accepts(Offset position) {
    final foot = Rect.fromCenter(center: position, width: extent.width, height: extent.height);
    if (!bounds.contains(foot.topLeft) || !bounds.contains(foot.bottomRight)) return false;
    for (final f in forbidden) {
      if (foot.overlaps(f)) return false;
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

  /// A random walkable target. Retries a few times to dodge forbidden rects;
  /// falls back to the clamped center if the surface is pathological.
  Offset proposeTarget(math.Random random, {Offset? near, double radius = 160}) {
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
    return clamp(bounds.center);
  }

  /// Distance between two actors (center to center).
  double distance(Offset a, Offset b) => (a - b).distance;

  /// Where two actors stand to interact: symmetric spots around the midpoint,
  /// spaced [pairSpacing] apart, both clamped walkable. Returns null when the
  /// clamped spots would collide (surface too small for a pair action).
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
      if (!accepts(spotA) || !accepts(spotB)) return null;
    }
    return (
      a: spotA,
      b: spotB,
      facingA: MascotFacing.towards(spotA, spotB),
      facingB: MascotFacing.towards(spotB, spotA),
    );
  }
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
