// Turns a layout's art-pixel geometry into screen geometry. Pure maths: no
// widget, no state, no clock — so the same inputs always give the same rects
// on both hosts, and the Kotlin `LayoutGeometry` can be checked against the
// very same fixtures.
//
// The one invariant that matters: the foot point. Every layout has its own
// canvas and its own anchor, so switching standing → typing must keep the
// foot where it was, or the pet visibly jumps.

import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/foundation.dart';

import 'pet_visual.dart';

@immutable
class PetLayoutGeometry {
  const PetLayoutGeometry({
    required this.layout,
    required this.scale,
    required this.canvas,
    required this.contentBox,
    required this.hitBox,
    required this.foot,
  });

  final PetLayoutId layout;

  /// Art pixels → screen pixels. Driven by the canvas height, so a taller
  /// scene (typing) does not get scaled differently from a short one.
  final double scale;

  /// The whole art canvas on screen. The host window should be this big.
  final Rect canvas;

  /// The part of the canvas the body actually covers. Drawing and alpha
  /// trimming both use it; it never enlarges the touch area.
  final Rect contentBox;

  /// What actually takes touches. Falls back to [contentBox] when the pack
  /// does not declare one.
  final Rect hitBox;

  /// The foot point on screen. Identical across layout changes by design.
  final Offset foot;

  /// Resolves [spec] so that its anchor lands exactly on [footPx].
  static PetLayoutGeometry resolve({
    required PetLayoutSpec spec,
    required PetLayoutId layout,
    required double targetHeightPx,
    required Offset footPx,
  }) {
    final scale = spec.canvas.height <= 0 ? 0.0 : targetHeightPx / spec.canvas.height;
    final left = footPx.dx - spec.anchorX * scale;
    final top = footPx.dy - spec.baseline * scale;
    return PetLayoutGeometry(
      layout: layout,
      scale: scale,
      canvas: Rect.fromLTWH(left, top, spec.canvas.width * scale, spec.canvas.height * scale),
      contentBox: _place(spec.contentBox, left, top, scale),
      hitBox: _place(spec.hitBox, left, top, scale),
      foot: footPx,
    );
  }

  static Rect _place(Rect box, double left, double top, double scale) => Rect.fromLTWH(
    left + box.left * scale,
    top + box.top * scale,
    box.width * scale,
    box.height * scale,
  );

  /// The size the host window should be. Never the content box: trimming the
  /// window to the body would clip a raised arm or a chair leg.
  Size get windowSize => canvas.size;

  /// Where the foot sits inside the canvas, 0..1. Must equal
  /// `anchorX / canvasW` — the check that catches a wrong anchor or a
  /// degenerate canvas.
  double get footXRatio => canvas.width <= 0 ? 0 : (foot.dx - canvas.left) / canvas.width;

  /// Same for the baseline.
  double get footYRatio => canvas.height <= 0 ? 0 : (foot.dy - canvas.top) / canvas.height;

  /// The normalised shape the fixtures compare. Keys are alphabetical so the
  /// JSON is byte-stable across the two languages.
  Map<String, Object?> toMap() => {
    'canvasH': canvas.height,
    'canvasLeft': canvas.left,
    'canvasTop': canvas.top,
    'canvasW': canvas.width,
    'contentH': contentBox.height,
    'contentLeft': contentBox.left,
    'contentTop': contentBox.top,
    'contentW': contentBox.width,
    'footX': foot.dx,
    'footY': foot.dy,
    'hitH': hitBox.height,
    'hitLeft': hitBox.left,
    'hitTop': hitBox.top,
    'hitW': hitBox.width,
    'layout': layout.name,
    'scale': scale,
  };
}
