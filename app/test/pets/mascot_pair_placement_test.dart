// 确定性双人站位求解器测试（M2-1 第二步，解决第一步遗留限制）。
//
// 关键契约：`solve` 返回 null 只能意味着「这个表面上不存在任何合法双人布局」，
// 不能是「我试的几个候选没命中」。本文件用复审给出的 400×200 反例钉死这一点。
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_pair_placement.dart';
import 'package:flutter_test/flutter_test.dart';

const double _w = 56;
const double _h = 72;

/// 由物理活动区推出合法脚点区（与 MascotViewport 同口径）。
Rect _footOf(Rect physical) =>
    Rect.fromLTWH(physical.left + _w / 2, physical.top + _h, physical.width - _w, physical.height - _h);

({Offset a, Offset b})? _solve(Rect physical, {List<Rect> forbidden = const []}) => MascotPairPlacement.solve(
  legalFootBounds: _footOf(physical),
  physicalBounds: physical,
  drawWidthPx: _w,
  drawHeightPx: _h,
  physicalForbidden: forbidden,
);

Rect _boxOf(Offset foot) => Rect.fromLTRB(foot.dx - _w / 2, foot.dy - _h, foot.dx + _w / 2, foot.dy);

double _gapOf(Rect a, Rect b) {
  final gx = a.right <= b.left ? b.left - a.right : (b.right <= a.left ? a.left - b.right : 0.0);
  final gy = a.bottom <= b.top ? b.top - a.bottom : (b.bottom <= a.top ? a.top - b.bottom : 0.0);
  return gx > gy ? gx : gy;
}

bool _legal(Offset foot, Rect physical, List<Rect> forbidden) {
  final box = _boxOf(foot);
  if (box.left < physical.left - 1e-6 ||
      box.top < physical.top - 1e-6 ||
      box.right > physical.right + 1e-6 ||
      box.bottom > physical.bottom + 1e-6) {
    return false;
  }
  for (final f in forbidden) {
    if (box.overlaps(f)) return false;
  }
  return true;
}

void main() {
  group('400×200 反例（复审指定）：四边被挡、中央仍可放下两人', () {
    const physical = Rect.fromLTRB(0, 0, 400, 200);
    const forbidden = [
      Rect.fromLTRB(0, 0, 50, 200), // 左墙
      Rect.fromLTRB(350, 0, 400, 200), // 右墙
      Rect.fromLTRB(0, 0, 400, 20), // 上墙
      Rect.fromLTRB(0, 180, 400, 200), // 下墙
    ];

    test('中央两点 (84,100)/(142,100) 本身合法且恰好 2px', () {
      const a = Offset(84, 100);
      const b = Offset(142, 100);
      expect(_legal(a, physical, forbidden), isTrue);
      expect(_legal(b, physical, forbidden), isTrue);
      expect(_boxOf(a), const Rect.fromLTRB(56, 28, 112, 100));
      expect(_boxOf(b), const Rect.fromLTRB(114, 28, 170, 100));
      expect(_gapOf(_boxOf(a), _boxOf(b)), closeTo(2.0, 1e-9));
    });

    test('求解器必须找到合法双人布局（旧四候选在此全部失败）', () {
      final pair = _solve(physical, forbidden: forbidden);
      expect(pair, isNotNull, reason: '中央明明放得下，绝不能返回 null');
      expect(_legal(pair!.a, physical, forbidden), isTrue);
      expect(_legal(pair.b, physical, forbidden), isTrue);
      expect(_boxOf(pair.a).overlaps(_boxOf(pair.b)), isFalse);
      expect(_gapOf(_boxOf(pair.a), _boxOf(pair.b)), greaterThanOrEqualTo(2.0 - 1e-6));
    });

    test('确定性：同一输入重复求解结果完全一致', () {
      final first = _solve(physical, forbidden: forbidden);
      final second = _solve(physical, forbidden: forbidden);
      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(first!.a, second!.a);
      expect(first.b, second.b);
    });
  });

  group('常规与边界表面', () {
    test('宽裕表面能找到两人', () {
      final pair = _solve(const Rect.fromLTRB(0, 0, 1000, 400));
      expect(pair, isNotNull);
      expect(_gapOf(_boxOf(pair!.a), _boxOf(pair.b)), greaterThanOrEqualTo(2.0 - 1e-6));
    });

    test('宽度刚好 56+2+56 = 114 时恰好放得下', () {
      final pair = _solve(const Rect.fromLTRB(0, 0, 114, 200));
      expect(pair, isNotNull, reason: '114 宽正好容纳两框加 2px');
      expect(_gapOf(_boxOf(pair!.a), _boxOf(pair.b)), closeTo(2.0, 1e-6));
    });

    test('只够一人的 60×100 返回 null（横竖都放不下）', () {
      expect(_solve(const Rect.fromLTRB(0, 0, 60, 100)), isNull);
    });

    test('退化脚点区返回 null（零宽/零高）', () {
      expect(_solve(const Rect.fromLTRB(0, 0, 56, 300)), isNull);
      expect(_solve(const Rect.fromLTRB(0, 0, 300, 72)), isNull);
    });

    test('非正绘制尺寸返回 null', () {
      final r = MascotPairPlacement.solve(
        legalFootBounds: const Rect.fromLTWH(28, 72, 344, 128),
        physicalBounds: const Rect.fromLTRB(0, 0, 400, 200),
        drawWidthPx: 0,
        drawHeightPx: 72,
      );
      expect(r, isNull);
    });

    test('竖直方向放得下（窄而高）也能求解', () {
      final pair = _solve(const Rect.fromLTRB(0, 0, 80, 300));
      expect(pair, isNotNull, reason: '80 宽放不下两人并排，但竖直 300 高足够');
      expect(_legal(pair!.a, const Rect.fromLTRB(0, 0, 80, 300), const []), isTrue);
      expect(_legal(pair.b, const Rect.fromLTRB(0, 0, 80, 300), const []), isTrue);
    });
  });

  group('对角布局（复审 P1-3）：分离不要求同一行/同一列', () {
    // 300×250、角色 56×72；两块障碍挡住同排/同列的组合，但 (50,100) 与
    // (250,200) 这对**对角**站位完全合法（真实框不碰障碍、间距充足）。
    const physical = Rect.fromLTRB(0, 0, 300, 250);
    const forbidden = [Rect.fromLTRB(0, 100, 200, 180), Rect.fromLTRB(80, 50, 280, 110)];
    const a = Offset(50, 100);
    const b = Offset(250, 200);

    test('审计给的对角两点本身合法且互不重叠', () {
      expect(_legal(a, physical, forbidden), isTrue);
      expect(_legal(b, physical, forbidden), isTrue);
      expect(_boxOf(a).overlaps(_boxOf(b)), isFalse);
      expect(_gapOf(_boxOf(a), _boxOf(b)), greaterThanOrEqualTo(2.0));
    });

    test('求解器必须找到解（旧"同一行/列"实现此处返回 null）', () {
      final pair = _solve(physical, forbidden: forbidden);
      expect(pair, isNotNull, reason: '对角布局合法，返回 null 即违反完备性');
      expect(_legal(pair!.a, physical, forbidden), isTrue);
      expect(_legal(pair.b, physical, forbidden), isTrue);
      expect(_gapOf(_boxOf(pair.a), _boxOf(pair.b)), greaterThanOrEqualTo(2.0 - 1e-6));
    });

    test('暴力网格找不到时求解器才可为 null（小样本对照）', () {
      final surfaces = <(Rect, List<Rect>)>[
        (physical, forbidden),
        (const Rect.fromLTRB(0, 0, 300, 250), const [Rect.fromLTRB(100, 0, 200, 250)]),
        (const Rect.fromLTRB(0, 0, 300, 250), const [Rect.fromLTRB(0, 60, 300, 140)]),
        (const Rect.fromLTRB(0, 0, 220, 200), const [Rect.fromLTRB(80, 0, 140, 200)]),
      ];
      for (final (surface, obstacles) in surfaces) {
        final sol = _solve(surface, forbidden: obstacles);
        final brute = _bruteForce(surface, obstacles);
        if (brute != null) {
          expect(sol, isNotNull, reason: '暴力能找到合法对，求解器不得返回 null：$surface $obstacles');
        }
        if (sol != null) {
          expect(_legal(sol.a, surface, obstacles), isTrue);
          expect(_legal(sol.b, surface, obstacles), isTrue);
          expect(_gapOf(_boxOf(sol.a), _boxOf(sol.b)), greaterThanOrEqualTo(2.0 - 1e-6));
        }
      }
    });
  });
}

/// 粗网格暴力搜索：仅用于「求解器不得漏解」的对照。
({Offset a, Offset b})? _bruteForce(Rect physical, List<Rect> forbidden) {
  final foot = _footOf(physical);
  for (var x1 = foot.left; x1 <= foot.right; x1 += 8) {
    for (var y1 = foot.top; y1 <= foot.bottom; y1 += 8) {
      final a = Offset(x1, y1);
      if (!_legal(a, physical, forbidden)) continue;
      for (var x2 = foot.left; x2 <= foot.right; x2 += 8) {
        for (var y2 = foot.top; y2 <= foot.bottom; y2 += 8) {
          final b = Offset(x2, y2);
          if (!_legal(b, physical, forbidden)) continue;
          if (_boxOf(a).overlaps(_boxOf(b))) continue;
          if (_gapOf(_boxOf(a), _boxOf(b)) >= 2.0 - 1e-6) return (a: a, b: b);
        }
      }
    }
  }
  return null;
}
