// M2-1 第一步：MascotViewport 坐标映射与真实绘制框的不变量测试。
//
// 对应审计文档 docs/mascot-02-audit.md §5.6 的七条数学不变量，以及本轮复审
// 追加的四条约束：
//   A. 位置映射保证**整个角色**在可见区域内（脚点法，非直接把中心映射到边缘）；
//   B. 禁区先按真实绘制框扩张、再逆映射（中心在禁区外、身体压进去也要拒绝）；
//   C. 屏幕空间双人碰撞覆盖**初始站位**与互动候选位（真实框 + 2px 间距）；
//   D. 放不下时返回不可用 / null，绝不缩小、越界或重叠来掩盖空间不足。
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_viewport.dart';
import 'package:dsh_app/pets/mascot/mascot_world.dart';
import 'package:flutter_test/flutter_test.dart';

/// 测试台：逻辑世界 1600×800，表面活动带 (0,100)–(1000,500)，角色真实绘制 56×72。
const Rect _logical = Rect.fromLTWH(0, 0, 1600, 800);
const Rect _physical = Rect.fromLTRB(0, 100, 1000, 500);
const double _drawW = 56;
const double _drawH = 72;

MascotViewport _vp({List<Rect> forbidden = const []}) {
  final vp = MascotViewport.tryCreateFromRects(
    logicalBounds: _logical,
    physicalBounds: _physical,
    drawWidthPx: _drawW,
    drawHeightPx: _drawH,
    physicalForbidden: forbidden,
  );
  expect(vp, isNotNull, reason: '测试台表面应当可用');
  return vp!;
}

void main() {
  group('构造与不可用状态（约束 D）', () {
    test('足够大的表面构造成功且 isUsable', () {
      expect(_vp().isUsable, isTrue);
    });

    test('宽度不足一个角色 → tryCreate 返回 null，绝不缩小硬塞', () {
      final vp = MascotViewport.tryCreateFromRects(
        logicalBounds: _logical,
        physicalBounds: const Rect.fromLTRB(0, 0, _drawW - 1, 300),
        drawWidthPx: _drawW,
        drawHeightPx: _drawH,
      );
      expect(vp, isNull);
    });

    test('高度不足一个角色 → 返回 null', () {
      final vp = MascotViewport.tryCreateFromRects(
        logicalBounds: _logical,
        physicalBounds: const Rect.fromLTRB(0, 0, 800, _drawH - 1),
        drawWidthPx: _drawW,
        drawHeightPx: _drawH,
      );
      expect(vp, isNull);
    });

    test('绘制尺寸非正 → 不可用', () {
      final vp = MascotViewport.tryCreateFromRects(
        logicalBounds: _logical,
        physicalBounds: _physical,
        drawWidthPx: 0,
        drawHeightPx: _drawH,
      );
      expect(vp, isNull);
    });

    test('从 MascotWorld 构造：逻辑界取自 world.bounds', () {
      final world = MascotWorld(bounds: _logical);
      final vp = MascotViewport.tryCreate(
        world: world,
        physicalBounds: _physical,
        drawWidthPx: _drawW,
        drawHeightPx: _drawH,
      );
      expect(vp, isNotNull);
      expect(vp!.logicalBounds, _logical);
    });
  });

  group('不变量 1：映射覆盖全域且精确可逆（约束 A）', () {
    test('任意逻辑点映射后落在合法脚点区内，且整框在物理界内', () {
      final vp = _vp();
      final foot = vp.legalFootBounds;
      const samples = [
        Offset(0, 0),
        Offset(1600, 0),
        Offset(0, 800),
        Offset(1600, 800),
        Offset(800, 400),
        Offset(123, 456),
        Offset(1599.9, 0.1),
      ];
      for (final p in samples) {
        final s = vp.toSurface(p);
        expect(s.dx, greaterThanOrEqualTo(foot.left - 1e-6), reason: '$p 脚点 x 越过左界');
        expect(s.dx, lessThanOrEqualTo(foot.right + 1e-6), reason: '$p 脚点 x 越过右界');
        expect(s.dy, greaterThanOrEqualTo(foot.top - 1e-6), reason: '$p 脚点 y 越过上界');
        expect(s.dy, lessThanOrEqualTo(foot.bottom + 1e-6), reason: '$p 脚点 y 越过下界');

        final r = vp.actorRectAt(p);
        expect(r.left, greaterThanOrEqualTo(_physical.left - 1e-6), reason: '$p 整框左越界');
        expect(r.top, greaterThanOrEqualTo(_physical.top - 1e-6), reason: '$p 整框上越界');
        expect(r.right, lessThanOrEqualTo(_physical.right + 1e-6), reason: '$p 整框右越界');
        expect(r.bottom, lessThanOrEqualTo(_physical.bottom + 1e-6), reason: '$p 整框下越界');
      }
    });

    test('toLogical 是 toSurface 的精确逆运算（±1e-6）', () {
      final vp = _vp();
      for (final p in const [Offset(0, 0), Offset(1600, 800), Offset(800, 400), Offset(321, 654)]) {
        final back = vp.toLogical(vp.toSurface(p));
        expect(back.dx, closeTo(p.dx, 1e-6));
        expect(back.dy, closeTo(p.dy, 1e-6));
      }
    });
  });

  group('不变量 2：禁区按真实绘制框扩张（约束 B）', () {
    const forbiddenRect = Rect.fromLTRB(400, 400, 600, 500);

    test('中心在禁区外、但身体压进禁区的脚点必须被拒绝（证明扩张必要）', () {
      final vp = _vp(forbidden: const [forbiddenRect]);
      // (380,450)：x=380 在禁区 [400,600] 之外，但 56 宽的框 [352,408] 会压进去。
      final logical = vp.toLogical(const Offset(380, 450));
      expect(vp.acceptsLogical(logical), isFalse, reason: '身体压进禁区必须拒绝，不能只看中心点');

      // 同一脚点若只做「未扩张」逆映射，会落在禁区矩形之外而被误放行——扩张正是为了堵住它。
      final naiveRect = Rect.fromLTRB(
        vp.toLogical(const Offset(400, 400)).dx,
        vp.toLogical(const Offset(400, 400)).dy,
        vp.toLogical(const Offset(600, 500)).dx,
        vp.toLogical(const Offset(600, 500)).dy,
      );
      expect(naiveRect.contains(logical), isFalse, reason: '该点未落在未扩张矩形内，说明仅逆映射会漏判');
    });

    test('forbiddenLogical 覆盖的全部逻辑点都被拒绝', () {
      final vp = _vp(forbidden: const [forbiddenRect]);
      final logicals = vp.forbiddenLogical();
      expect(logicals, hasLength(1));
      final f = logicals.first;
      final probes = [f.center, Offset(f.left + 1, f.top + 1), Offset(f.right - 1, f.bottom - 1)];
      for (final p in probes) {
        expect(vp.acceptsLogical(p), isFalse, reason: '禁区扩张矩形内的点 $p 不应被接受');
      }
    });

    test('远离禁区的点正常可用', () {
      final vp = _vp(forbidden: const [forbiddenRect]);
      expect(vp.acceptsLogical(vp.toLogical(const Offset(100, 200))), isTrue);
    });
  });

  group('不变量 3：屏幕空间双人碰撞（约束 C）', () {
    test('meetingSpotsFor 产出的两点：真实框不重叠且留 ≥2px', () {
      final vp = _vp();
      final spots = vp.meetingSpotsFor(const Offset(600, 400), const Offset(1000, 400));
      expect(spots, isNotNull);
      final ra = vp.actorRectAt(spots!.a);
      final rb = vp.actorRectAt(spots.b);
      expect(ra.overlaps(rb), isFalse, reason: '两角色真实框不得重叠');
      expect(MascotViewport.rectsClear(ra, rb), isTrue, reason: '两框至少留 2px');
    });

    test('旧参数 56×72 + 间距 48 必须判为重叠（回归反例，防退回）', () {
      const ra = Rect.fromLTWH(0, 0, 56, 72);
      const rb48 = Rect.fromLTWH(48, 0, 56, 72);
      expect(MascotViewport.rectsClear(ra, rb48), isFalse, reason: '48 < 宽 56，必然重叠 8');
      const rb64 = Rect.fromLTWH(64, 0, 56, 72);
      expect(MascotViewport.rectsClear(ra, rb64), isTrue, reason: '64 ≥ 宽 56 + 间距，应当清晰');
    });

    test('初始站位也走同一套真实框校验（非只检查会面点）', () {
      final vp = _vp();
      final pair = vp.initialPairPlacement();
      expect(pair, isNotNull, reason: '宽裕表面上应能摆下两人');
      expect(vp.pairFits(pair!.a, pair.b), isTrue);
      expect(vp.actorRectAt(pair.a).overlaps(vp.actorRectAt(pair.b)), isFalse);
    });

    test('120×200 确能放下两人（候选按脚点区实际边界生成，P2-1）', () {
      // 脚点区 = (28,72)–(92,200)，宽 64 ≥ 56+2，两人站最左/最右恰好放得下。
      final vp = MascotViewport.tryCreateFromRects(
        logicalBounds: _logical,
        physicalBounds: const Rect.fromLTRB(0, 0, 120, 200),
        drawWidthPx: _drawW,
        drawHeightPx: _drawH,
      );
      expect(vp, isNotNull);
      final pair = vp!.initialPairPlacement();
      expect(pair, isNotNull, reason: '固定比例采样会误拒此区域，实际能放下');
      expect(vp.pairFits(pair!.a, pair.b), isTrue);
      final ra = vp.actorRectAt(pair.a);
      final rb = vp.actorRectAt(pair.b);
      expect(ra.overlaps(rb), isFalse, reason: '两人真实框不得重叠');
      expect(MascotViewport.rectsClear(ra, rb), isTrue, reason: '至少留 2px');
    });

    test('物理区恰好等于角色宽度 → 脚点区零宽，判为不可用（P1-2）', () {
      final vp = MascotViewport.tryCreateFromRects(
        logicalBounds: _logical,
        physicalBounds: const Rect.fromLTRB(0, 100, _drawW, 500),
        drawWidthPx: _drawW,
        drawHeightPx: _drawH,
      );
      expect(vp, isNull, reason: '零宽脚点区无法可逆映射，必须拒绝');
    });

    test('物理区恰好等于角色高度 → 脚点区零高，判为不可用（P1-2）', () {
      final vp = MascotViewport.tryCreateFromRects(
        logicalBounds: _logical,
        physicalBounds: const Rect.fromLTRB(0, 0, 1000, _drawH),
        drawWidthPx: _drawW,
        drawHeightPx: _drawH,
      );
      expect(vp, isNull);
    });

    test('两维都恰好等于角色尺寸 → 脚点区退化为点，判为不可用（P1-2）', () {
      final vp = MascotViewport.tryCreateFromRects(
        logicalBounds: _logical,
        physicalBounds: const Rect.fromLTRB(0, 0, _drawW, _drawH),
        drawWidthPx: _drawW,
        drawHeightPx: _drawH,
      );
      expect(vp, isNull);
    });

    test('逻辑界零宽/零高 → 不可逆，判为不可用（P1-2）', () {
      final zeroW = MascotViewport.tryCreateFromRects(
        logicalBounds: const Rect.fromLTWH(0, 0, 0, 800),
        physicalBounds: _physical,
        drawWidthPx: _drawW,
        drawHeightPx: _drawH,
      );
      expect(zeroW, isNull);
      final zeroH = MascotViewport.tryCreateFromRects(
        logicalBounds: const Rect.fromLTWH(0, 0, 1600, 0),
        physicalBounds: _physical,
        drawWidthPx: _drawW,
        drawHeightPx: _drawH,
      );
      expect(zeroH, isNull);
    });

    test('可用但只够一人（60×100）→ initialPairPlacement 返回 null（约束 D）', () {
      final vp = MascotViewport.tryCreateFromRects(
        logicalBounds: _logical,
        physicalBounds: const Rect.fromLTRB(0, 0, 60, 100),
        drawWidthPx: _drawW,
        drawHeightPx: _drawH,
      );
      expect(vp, isNotNull, reason: '脚点区 4×28 仍为正面积，viewport 可用');
      expect(vp!.initialPairPlacement(), isNull, reason: '两人在 60×100 内横竖都会重叠，必须返回 null');
    });
  });

  group('不变量 4：绘制框不出界、不压禁区', () {
    test('所有被接受的逻辑点，真实框都完整在物理界内且不压禁区', () {
      final vp = _vp(forbidden: const [Rect.fromLTRB(700, 420, 820, 500)]);
      var accepted = 0;
      for (var x = 0.0; x <= 1600; x += 37) {
        for (var y = 0.0; y <= 800; y += 29) {
          final p = Offset(x, y);
          if (!vp.acceptsLogical(p)) continue;
          accepted++;
          final r = vp.actorRectAt(p);
          expect(r.left, greaterThanOrEqualTo(_physical.left - 1e-6));
          expect(r.top, greaterThanOrEqualTo(_physical.top - 1e-6));
          expect(r.right, lessThanOrEqualTo(_physical.right + 1e-6));
          expect(r.bottom, lessThanOrEqualTo(_physical.bottom + 1e-6));
          for (final f in vp.physicalForbidden) {
            expect(r.overlaps(f), isFalse, reason: '被接受的 $p 压到了禁区 $f');
          }
        }
      }
      expect(accepted, greaterThan(0), reason: '应有大量合法点');
    });
  });

  group('不变量 5：表面变化只换映射，逻辑坐标零重置', () {
    test('同一逻辑点在两套表面上逆映射都回到原值，仅屏幕落点不同', () {
      final portrait = _vp();
      final landscape = MascotViewport.tryCreateFromRects(
        logicalBounds: _logical,
        physicalBounds: const Rect.fromLTRB(0, 40, 2000, 900),
        drawWidthPx: _drawW,
        drawHeightPx: _drawH,
      )!;
      const p = Offset(800, 400);
      expect(portrait.toLogical(portrait.toSurface(p)).dx, closeTo(p.dx, 1e-6));
      expect(landscape.toLogical(landscape.toSurface(p)).dx, closeTo(p.dx, 1e-6));
      // 屏幕落点确实随表面变化（映射变了），但逻辑身份没变。
      expect(portrait.toSurface(p), isNot(equals(landscape.toSurface(p))));
    });
  });

  group('不变量 6：聊天↔悬浮切换，行为字段一致（仅派生量不同）', () {
    test('两个不同表面下同一逻辑点保持同一逻辑坐标', () {
      final chat = _vp();
      final overlay = MascotViewport.tryCreateFromRects(
        logicalBounds: _logical,
        physicalBounds: const Rect.fromLTRB(0, 96, 1080, 2280),
        drawWidthPx: _drawW,
        drawHeightPx: _drawH,
      )!;
      const actors = [Offset(640, 300), Offset(960, 500)];
      for (final p in actors) {
        // 各自与原始 p 比较（不是左右同一表达式自比较）。
        expect(chat.toLogical(chat.toSurface(p)).dx, closeTo(p.dx, 1e-6), reason: '聊天表面逆映射 dx');
        expect(chat.toLogical(chat.toSurface(p)).dy, closeTo(p.dy, 1e-6), reason: '聊天表面逆映射 dy');
        expect(overlay.toLogical(overlay.toSurface(p)).dx, closeTo(p.dx, 1e-6), reason: '悬浮表面逆映射 dx');
        expect(overlay.toLogical(overlay.toSurface(p)).dy, closeTo(p.dy, 1e-6), reason: '悬浮表面逆映射 dy');
        // 派生量（真实框）随表面不同，但逻辑位置相同。
        expect(chat.actorRectAt(p), isNot(equals(overlay.actorRectAt(p))));
      }
    });
  });

  group('不变量 7：映射解析精确性与确定性（黄金值）', () {
    test('逻辑四角精确映射到合法脚点区的四角', () {
      final vp = _vp();
      final foot = vp.legalFootBounds;
      expect(vp.toSurface(const Offset(0, 0)).dx, closeTo(foot.left, 1e-9));
      expect(vp.toSurface(const Offset(0, 0)).dy, closeTo(foot.top, 1e-9));
      expect(vp.toSurface(const Offset(1600, 800)).dx, closeTo(foot.right, 1e-9));
      expect(vp.toSurface(const Offset(1600, 800)).dy, closeTo(foot.bottom, 1e-9));
    });

    test('黄金值：中心点映射到脚点区中心', () {
      final vp = _vp();
      final s = vp.toSurface(const Offset(800, 400));
      expect(s.dx, closeTo(500, 1e-9));
      expect(s.dy, closeTo(336, 1e-9));
    });

    test('同一输入重复调用结果恒定（可预测，供双端插值对齐）', () {
      final vp = _vp();
      const p = Offset(432, 288);
      final a = vp.toSurface(p);
      final b = vp.toSurface(p);
      expect(a, equals(b));
      expect(vp.actorRectAt(p), equals(vp.actorRectAt(p)));
    });
  });

  group('跨层：viewport 禁区 → world.applySurfaceRestrictions → world.accepts（P1-1）', () {
    test('footBlocked 语义下跨层判定与 viewport 一致，且不二次扩张', () {
      const fr = Rect.fromLTRB(400, 400, 600, 500);
      final vp = _vp(forbidden: const [fr]);
      final world = MascotWorld(bounds: _logical);
      world.applySurfaceRestrictions(MascotSurfaceRestrictions.footBlocked(vp.forbiddenLogical()));
      expect(world.usesFootPointSemantics, isTrue);

      // 网格一致性：两层对同一逻辑点的判定必须相同。
      var compared = 0;
      for (var x = 20.0; x < 1600; x += 53) {
        for (var y = 20.0; y < 800; y += 47) {
          final p = Offset(x, y);
          expect(world.accepts(p), vp.acceptsLogical(p), reason: '跨层判定不一致 @ $p');
          compared++;
        }
      }
      expect(compared, greaterThan(100));

      // 关键反例：脚点在扩张区外，但 56×72 的 body 会压进物理禁区。
      const p = Offset(570, 700);
      expect(vp.acceptsLogical(p), isTrue, reason: 'viewport 认为该脚点合法');
      expect(world.accepts(p), isTrue, reason: 'foot-point 语义：尺寸只算一次，应放行');

      // 若误把它当作 obstacle（再按 56×72 扩张一次）就会误拒——正是本次修掉的 bug。
      final legacy = MascotWorld(bounds: _logical)
        ..applySurfaceRestrictions(MascotSurfaceRestrictions.obstacles(vp.forbiddenLogical()));
      expect(legacy.accepts(p), isFalse, reason: '旧 obstacle 路径会二次扩张而误拒，反证 foot-point 语义必要');
    });
  });

  group('初始站位委托确定性求解器（第二步遗留修复）', () {
    test('边缘被挡、中央可放两人时不再误返回 null', () {
      final vp = MascotViewport.tryCreateFromRects(
        logicalBounds: _logical,
        physicalBounds: const Rect.fromLTRB(0, 0, 400, 200),
        drawWidthPx: _drawW,
        drawHeightPx: _drawH,
        physicalForbidden: const [
          Rect.fromLTRB(0, 0, 50, 200),
          Rect.fromLTRB(350, 0, 400, 200),
          Rect.fromLTRB(0, 0, 400, 20),
          Rect.fromLTRB(0, 180, 400, 200),
        ],
      );
      expect(vp, isNotNull);
      final pair = vp!.initialPairPlacement();
      expect(pair, isNotNull, reason: '中央明明放得下，旧四候选会误判为 null');
      expect(vp.pairFits(pair!.a, pair.b), isTrue);
      expect(vp.actorRectAt(pair.a).overlaps(vp.actorRectAt(pair.b)), isFalse);
    });

    test('求得的站位与 viewport 自己的合法性判定一致', () {
      final vp = _vp(forbidden: const [Rect.fromLTRB(700, 420, 820, 500)]);
      final pair = vp.initialPairPlacement();
      expect(pair, isNotNull);
      expect(vp.acceptsLogical(pair!.a), isTrue);
      expect(vp.acceptsLogical(pair.b), isTrue);
    });
  });
}
