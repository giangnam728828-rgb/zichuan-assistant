// The position model (VP §8): one-shot migration from the two old stores,
// clamping without snapping, and a remap that keeps the normalised centre.

import 'dart:convert';
import 'dart:ui' show Size;

import 'package:dsh_app/pets/pet_position.dart';
import 'package:flutter_test/flutter_test.dart';

const area = PetUsableArea(
  screenWidth: 400,
  screenHeight: 800,
  insetTop: 24,
  insetBottom: 48,
);

void main() {
  group('legacy perch', () {
    test('foot share becomes a centre share with the pack anchor', () {
      final p = PetPositionResolver.fromLegacyPerch(
        footShare: 0.25,
        perchWidth: 400,
        restPx: const Size(30, 40),
        anchorOffsetPx: 20,
        updatedAt: 1,
      );
      expect(p.surface, PetPositionSurface.perch);
      expect(p.normalizedCenterX, closeTo(0.30, 1e-9));
      expect(p.ySource, PetPositionYSource.derived);
      expect(p.migrationState, PetPositionMigration.done);
    });

    test('without the pack the conversion stays pending, never invented', () {
      final p = PetPositionResolver.fromLegacyPerch(
        footShare: 0.25,
        perchWidth: 0,
        restPx: const Size(30, 40),
        updatedAt: 1,
      );
      expect(p.normalizedCenterX, closeTo(0.25, 1e-9));
      expect(p.migrationState, PetPositionMigration.pending);
    });
  });

  group('legacy dock', () {
    test('matches EdgeSnap.position including its 8 dp margin', () {
      final p = PetPositionResolver.fromLegacyDock(
        left: false,
        yFraction: 0.62,
        area: area,
        restPx: const Size(60, 80),
        updatedAt: 7,
      );
      // x = 400 - 0 - 8 - 60 = 332, centre 362.
      expect(p.normalizedCenterX, closeTo(362 / 400, 1e-9));
      // lo = 32, hi = 800 - 48 - 8 - 80 = 664, y = 32 + 632 * .62 = 423.84.
      expect(p.normalizedCenterY, closeTo((423.84 + 40 - 24) / 728, 1e-9));
      expect(p.origin, PetPositionOrigin.dock);
      expect(p.ySource, PetPositionYSource.user);
    });

    test('left edge', () {
      final p = PetPositionResolver.fromLegacyDock(
        left: true,
        yFraction: 0.5,
        area: area,
        restPx: const Size(60, 80),
        updatedAt: 7,
      );
      expect(p.normalizedCenterX, closeTo((8 + 30) / 400, 1e-9));
    });
  });

  group('clamp and remap', () {
    test('a body is kept wholly inside the usable area', () {
      final p = PetPosition(
        surface: PetPositionSurface.floating,
        normalizedCenterX: 0,
        normalizedCenterY: 0,
        restWidthDp: 100,
        restHeightDp: 100,
        safeAreaVersion: area.version,
        updatedAt: 1,
      );
      final c = PetPositionResolver.clamp(p, area, const Size(100, 100));
      expect(c.normalizedCenterX, closeTo(0.125, 1e-9));
      expect(c.normalizedCenterY, closeTo(50 / 728, 1e-9));
    });

    test('rotation keeps the normalised centre and re-clamps', () {
      final p = PetPosition(
        surface: PetPositionSurface.floating,
        normalizedCenterX: 0.9,
        normalizedCenterY: 0.9,
        restWidthDp: 60,
        restHeightDp: 80,
        safeAreaVersion: area.version,
        updatedAt: 1,
      );
      const landscape = PetUsableArea(screenWidth: 800, screenHeight: 400, insetTop: 24, insetBottom: 24);
      final c = PetPositionResolver.clamp(p, landscape, const Size(60, 80));
      expect(c.safeAreaVersion, landscape.version);
      expect(c.normalizedCenterX, closeTo(0.9, 1e-9));
      expect(c.normalizedCenterY, lessThanOrEqualTo(1));
      expect(PetPositionResolver.centerPx(c, landscape).dy, lessThanOrEqualTo(400 - 24 - 40 + 1e-6));
    });

    test('a done position wins over the legacy value', () {
      final stored = PetPositionResolver.defaultFloating(area: area, restPx: const Size(60, 80), updatedAt: 2);
      final m = PetPositionResolver.migrate(
        stored: stored,
        legacyDockSide: 'left',
        legacyDockY: 0.1,
        area: area,
        restPx: const Size(60, 80),
        updatedAt: 3,
      );
      expect(m.normalizedCenterX, closeTo(stored.normalizedCenterX, 1e-9));
    });

    test('a pending perch position is completed when the anchor is known', () {
      final pending = PetPositionResolver.fromLegacyPerch(
        footShare: 0.25,
        perchWidth: 0,
        restPx: const Size(30, 40),
        updatedAt: 1,
      );
      final done = PetPositionResolver.migrate(
        stored: pending,
        legacyPerchWidth: 400,
        legacyAnchorOffsetPx: 20,
        area: area,
        restPx: const Size(30, 40),
        updatedAt: 2,
      );
      expect(done.migrationState, PetPositionMigration.done);
      expect(done.normalizedCenterX, closeTo(0.30, 1e-9));
    });
  });

  group('storage', () {
    test('round-trips', () {
      final p = PetPositionResolver.defaultFloating(area: area, restPx: const Size(60, 80), updatedAt: 9);
      final back = PetPosition.fromJson(jsonDecode(jsonEncode(p.toJson())));
      expect(back, p);
    });

    test('a corrupt or unknown-schema value is ignored', () {
      expect(PetPosition.fromJson(null), isNull);
      expect(PetPosition.fromJson({'schemaVersion': 99, 'surface': 'floating'}), isNull);
      expect(PetPosition.fromJson({'schemaVersion': 1, 'surface': 'nope'}), isNull);
    });
  });
}
