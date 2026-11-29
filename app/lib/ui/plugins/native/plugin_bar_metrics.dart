// The one row of plugin chrome above the composer (V5.0.1 · 阶段 E).
//
// Before: two rows — the capsules (34dp + 8dp) and a plugin's status line
// (36dp + 6dp) — 84dp of chrome over the input before a plugin said anything.
// Now: one row, 30dp, the status line and the capsules side by side. The
// capsules keep the left (they are the things to tap), the status line sits at
// the right end with a hard share of the row so its text can change every few
// seconds without pushing a single capsule sideways.
//
// Nothing here folds anything behind a second tap: every capsule is still one
// tap away, the row scrolls sideways when it doesn't fit.

/// Geometry of the composer's plugin row, shared with the geometry tests.
abstract final class PluginBarMetrics {
  /// The row's height — capsule and status line alike.
  static const height = 30.0;

  /// Between the chat's own pills, the capsules and the status line.
  static const gap = 6.0;

  /// Between the row and the composer.
  static const below = 6.0;

  /// The status line's share of the row at most: its text may change, the
  /// capsules must not move.
  static const stripShare = 0.34;

  /// The chrome glass shadow's reach (blur 24, offset 8).
  static const shadowRoom = 28.0;
}
