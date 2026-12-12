// Where the pet stays (VP §8). One model for both surfaces:
//
// - `floating`: a free 2-D spot on the display's usable area (the out-of-app
//   window). Releasing a drag commits it; nothing snaps, nothing coasts.
// - `perch`: the App's pet stands on a capsule, so only x is the person's;
//   y is resolved from the perch line (`ySource = derived`).
//
// The old keys stay readable: `pet.position` (perch foot share) and the
// overlay's `dockSide` / `dockY`. Migration is one-way and idempotent.

import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'package:flutter/foundation.dart';

enum PetPositionSurface { floating, perch }

enum PetPositionYSource { user, derived }

enum PetPositionOrigin { defaultValue, petPosition, dock, userDrag, layoutRemap }

enum PetPositionMigration { none, pending, done }

@immutable
class PetPosition {
  const PetPosition({
    this.schemaVersion = 1,
    required this.surface,
    required this.normalizedCenterX,
    required this.normalizedCenterY,
    this.ySource = PetPositionYSource.derived,
    required this.restWidthDp,
    required this.restHeightDp,
    this.displayId = 0,
    required this.safeAreaVersion,
    this.origin = PetPositionOrigin.defaultValue,
    this.migrationState = PetPositionMigration.done,
    required this.updatedAt,
  });

  static const supportedSchema = 1;

  final int schemaVersion;
  final PetPositionSurface surface;

  /// The body centre, 0–1 of the reference area (display usable rect for
  /// `floating`, the perch span for `perch`).
  final double normalizedCenterX;
  final double normalizedCenterY;
  final PetPositionYSource ySource;

  /// The rest size this was written at, so a size change keeps the anchor.
  final double restWidthDp;
  final double restHeightDp;

  final int displayId;

  /// `<displayId>:<w>x<h>:<l>,<t>,<r>,<b>`; a change means remap.
  final String safeAreaVersion;

  final PetPositionOrigin origin;
  final PetPositionMigration migrationState;
  final int updatedAt;

  bool get isFloating => surface == PetPositionSurface.floating;

  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'surface': surface.name,
    'normalizedCenterX': normalizedCenterX,
    'normalizedCenterY': normalizedCenterY,
    'ySource': ySource.name,
    'restWidthDp': restWidthDp,
    'restHeightDp': restHeightDp,
    'displayId': displayId,
    'safeAreaVersion': safeAreaVersion,
    'origin': origin.name,
    'migrationState': migrationState.name,
    'updatedAt': updatedAt,
  };

  static PetPosition? fromJson(Object? raw) {
    final m = raw is Map ? raw : null;
    if (m == null) return null;
    final schema = _num(m['schemaVersion'])?.round() ?? supportedSchema;
    if (schema != supportedSchema) return null;
    final surface = PetPositionSurface.values.asNameMap()[m['surface']];
    final nx = _num(m['normalizedCenterX']);
    final ny = _num(m['normalizedCenterY']);
    final w = _num(m['restWidthDp']);
    final h = _num(m['restHeightDp']);
    final version = m['safeAreaVersion'];
    if (surface == null || nx == null || ny == null || w == null || h == null || version is! String) return null;
    return PetPosition(
      surface: surface,
      normalizedCenterX: nx.clamp(0.0, 1.0),
      normalizedCenterY: ny.clamp(0.0, 1.0),
      ySource: PetPositionYSource.values.asNameMap()[m['ySource']] ?? PetPositionYSource.derived,
      restWidthDp: w,
      restHeightDp: h,
      displayId: _num(m['displayId'])?.round() ?? 0,
      safeAreaVersion: version,
      origin: PetPositionOrigin.values.asNameMap()[m['origin']] ?? PetPositionOrigin.defaultValue,
      migrationState: PetPositionMigration.values.asNameMap()[m['migrationState']] ?? PetPositionMigration.done,
      updatedAt: _num(m['updatedAt'])?.round() ?? 0,
    );
  }

  PetPosition copyWith({
    PetPositionSurface? surface,
    double? normalizedCenterX,
    double? normalizedCenterY,
    PetPositionYSource? ySource,
    double? restWidthDp,
    double? restHeightDp,
    int? displayId,
    String? safeAreaVersion,
    PetPositionOrigin? origin,
    PetPositionMigration? migrationState,
    int? updatedAt,
  }) => PetPosition(
    surface: surface ?? this.surface,
    normalizedCenterX: normalizedCenterX ?? this.normalizedCenterX,
    normalizedCenterY: normalizedCenterY ?? this.normalizedCenterY,
    ySource: ySource ?? this.ySource,
    restWidthDp: restWidthDp ?? this.restWidthDp,
    restHeightDp: restHeightDp ?? this.restHeightDp,
    displayId: displayId ?? this.displayId,
    safeAreaVersion: safeAreaVersion ?? this.safeAreaVersion,
    origin: origin ?? this.origin,
    migrationState: migrationState ?? this.migrationState,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  @override
  bool operator ==(Object other) =>
      other is PetPosition &&
      other.surface == surface &&
      other.normalizedCenterX == normalizedCenterX &&
      other.normalizedCenterY == normalizedCenterY &&
      other.ySource == ySource &&
      other.restWidthDp == restWidthDp &&
      other.restHeightDp == restHeightDp &&
      other.displayId == displayId &&
      other.safeAreaVersion == safeAreaVersion &&
      other.origin == origin &&
      other.migrationState == migrationState &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(
    surface,
    normalizedCenterX,
    normalizedCenterY,
    ySource,
    restWidthDp,
    restHeightDp,
    displayId,
    safeAreaVersion,
    origin,
    migrationState,
    updatedAt,
  );

  @override
  String toString() =>
      'PetPosition(${surface.name} ${normalizedCenterX.toStringAsFixed(3)},${normalizedCenterY.toStringAsFixed(3)} ${migrationState.name})';
}

/// A display's usable rectangle. Insets are from the screen's edges, matching
/// `EdgeSnap.SafeArea` on the native side.
@immutable
class PetUsableArea {
  const PetUsableArea({
    required this.screenWidth,
    required this.screenHeight,
    this.insetLeft = 0,
    this.insetTop = 0,
    this.insetRight = 0,
    this.insetBottom = 0,
    this.displayId = 0,
  });

  final double screenWidth;
  final double screenHeight;
  final double insetLeft;
  final double insetTop;
  final double insetRight;
  final double insetBottom;
  final int displayId;

  double get left => insetLeft;
  double get top => insetTop;
  double get right => screenWidth - insetRight;
  double get bottom => screenHeight - insetBottom;
  double get width => math.max(1, right - left);
  double get height => math.max(1, bottom - top);

  String get version =>
      '$displayId:${screenWidth.round()}x${screenHeight.round()}:'
      '${insetLeft.round()},${insetTop.round()},${insetRight.round()},${insetBottom.round()}';
}

/// Pure geometry: no widgets, no storage, no channels.
abstract final class PetPositionResolver {
  /// The old overlay's edge margin (`EDGE_DP`), kept only for migration.
  static const edgeMargin = 8.0;

  static Offset centerPx(PetPosition p, PetUsableArea area) =>
      Offset(area.left + p.normalizedCenterX * area.width, area.top + p.normalizedCenterY * area.height);

  /// Keeps the whole body inside the area; never moves it for anything else.
  static PetPosition clamp(PetPosition p, PetUsableArea area, Size restPx) {
    final halfW = restPx.width / 2;
    final halfH = restPx.height / 2;
    final cx = clampDouble(centerPx(p, area).dx, area.left + halfW, area.right - halfW);
    final cy = clampDouble(centerPx(p, area).dy, area.top + halfH, area.bottom - halfH);
    return p.copyWith(
      normalizedCenterX: ((cx - area.left) / area.width).clamp(0.0, 1.0),
      normalizedCenterY: ((cy - area.top) / area.height).clamp(0.0, 1.0),
      restWidthDp: restPx.width,
      restHeightDp: restPx.height,
      displayId: area.displayId,
      safeAreaVersion: area.version,
    );
  }

  /// `pet.position` was the **foot** share of the perch width. With the pack's
  /// anchor offset (`content centre − foot`) it becomes a centre share. Without
  /// the pack the offset is unknown: keep the share and mark the migration
  /// pending, never invent a conversion.
  static PetPosition fromLegacyPerch({
    required double footShare,
    required double perchWidth,
    required Size restPx,
    double? anchorOffsetPx,
    required int updatedAt,
    String? safeAreaVersion,
  }) {
    final share = footShare.clamp(0.0, 1.0);
    final center = anchorOffsetPx == null || perchWidth <= 0
        ? share
        : ((share * perchWidth + anchorOffsetPx) / perchWidth).clamp(0.0, 1.0);
    return PetPosition(
      surface: PetPositionSurface.perch,
      normalizedCenterX: center,
      normalizedCenterY: 0.5,
      ySource: PetPositionYSource.derived,
      restWidthDp: restPx.width,
      restHeightDp: restPx.height,
      safeAreaVersion: safeAreaVersion ?? 'perch',
      origin: PetPositionOrigin.petPosition,
      migrationState: anchorOffsetPx == null || perchWidth <= 0 ? PetPositionMigration.pending : PetPositionMigration.done,
      updatedAt: updatedAt,
    );
  }

  /// The old dock: an edge + a fraction of the usable height. This is exactly
  /// `EdgeSnap.position` (EdgeSnap.kt:79-85), including its 8 dp margin.
  static PetPosition fromLegacyDock({
    required bool left,
    required double yFraction,
    required PetUsableArea area,
    required Size restPx,
    required int updatedAt,
    double margin = edgeMargin,
  }) {
    final w = restPx.width;
    final h = restPx.height;
    final x = left ? area.left + margin : area.screenWidth - area.insetRight - margin - w;
    final lo = area.top + margin;
    final hi = area.screenHeight - area.insetBottom - margin - h;
    final y = lo + (hi <= lo ? 0.0 : (hi - lo) * yFraction.clamp(0.0, 1.0));
    final cx = x + w / 2;
    final cy = y + h / 2;
    return PetPosition(
      surface: PetPositionSurface.floating,
      normalizedCenterX: ((cx - area.left) / area.width).clamp(0.0, 1.0),
      normalizedCenterY: ((cy - area.top) / area.height).clamp(0.0, 1.0),
      ySource: PetPositionYSource.user,
      restWidthDp: w,
      restHeightDp: h,
      displayId: area.displayId,
      safeAreaVersion: area.version,
      origin: PetPositionOrigin.dock,
      migrationState: PetPositionMigration.done,
      updatedAt: updatedAt,
    );
  }

  static PetPosition defaultFloating({
    required PetUsableArea area,
    required Size restPx,
    required int updatedAt,
  }) => fromLegacyDock(left: false, yFraction: 0.62, area: area, restPx: restPx, updatedAt: updatedAt)
      .copyWith(origin: PetPositionOrigin.defaultValue);

  static PetPosition defaultPerch({
    required Size restPx,
    required int updatedAt,
    String safeAreaVersion = 'perch',
  }) => PetPosition(
    surface: PetPositionSurface.perch,
    normalizedCenterX: 0.25,
    normalizedCenterY: 0.5,
    restWidthDp: restPx.width,
    restHeightDp: restPx.height,
    safeAreaVersion: safeAreaVersion,
    origin: PetPositionOrigin.defaultValue,
    migrationState: PetPositionMigration.done,
    updatedAt: updatedAt,
  );

  /// One-shot migration. [stored] wins when it is done; a pending perch value
  /// is completed once the pack (and so the anchor offset) is known.
  static PetPosition migrate({
    PetPosition? stored,
    double? legacyPerchShare,
    double? legacyAnchorOffsetPx,
    double? legacyPerchWidth,
    String? legacyDockSide,
    double? legacyDockY,
    required PetUsableArea area,
    required Size restPx,
    required int updatedAt,
  }) {
    if (stored != null) {
      if (stored.migrationState != PetPositionMigration.pending) return clamp(stored, area, restPx);
      if (stored.surface == PetPositionSurface.perch && legacyAnchorOffsetPx != null && (legacyPerchWidth ?? 0) > 0) {
        // A pending value was written before the anchor was known, so its
        // normalised value is still the old **foot** share.
        return clamp(
          fromLegacyPerch(
            footShare: stored.normalizedCenterX,
            perchWidth: legacyPerchWidth ?? 1,
            restPx: restPx,
            anchorOffsetPx: legacyAnchorOffsetPx,
            updatedAt: updatedAt,
          ),
          area,
          restPx,
        );
      }
      return clamp(stored, area, restPx);
    }
    if (legacyDockSide != null) {
      return fromLegacyDock(
        left: legacyDockSide == 'left',
        yFraction: legacyDockY ?? 0.62,
        area: area,
        restPx: restPx,
        updatedAt: updatedAt,
      );
    }
    if (legacyPerchShare != null) {
      return fromLegacyPerch(
        footShare: legacyPerchShare,
        perchWidth: legacyPerchWidth ?? 1,
        restPx: restPx,
        anchorOffsetPx: legacyAnchorOffsetPx,
        updatedAt: updatedAt,
      );
    }
    return defaultFloating(area: area, restPx: restPx, updatedAt: updatedAt);
  }
}

double clampDouble(double v, double lo, double hi) => hi <= lo ? lo : math.min(hi, math.max(lo, v));

double? _num(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
