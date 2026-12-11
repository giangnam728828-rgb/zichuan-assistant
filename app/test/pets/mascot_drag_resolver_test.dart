// P0-2 D1/D3 — the constrained drag resolver, as pure geometry.
//
// These cases are the contract of `MascotDragResolver`; they never touch a
// director, a runtime or a widget. The device trace that motivated them (52 %
// of drag samples refused, 2.8 s frozen while crossing the other actor) is the
// regression this file locks down.
import 'dart:ui';

import 'package:dsh_app/pets/mascot/mascot_drag_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

/// The chat band: 400×300 stage above the composer, 64×72 actor → the legal
/// foot region is [32, 72] – [368, 300].
const Rect _band = Rect.fromLTRB(0, 0, 400, 300);
const Rect _legalFoot = Rect.fromLTRB(32, 72, 368, 300);

MascotDragResolver _resolver({
  List<Rect> forbidden = const <Rect>[],
  Rect? other,
  bool Function(Offset foot)? canPushTo,
  int maxIterations = 4,
}) => MascotDragResolver(
  bounds: _legalFoot,
  drawWidthPx: 64,
  drawHeightPx: 72,
  forbidden: forbidden,
  otherRect: other,
  canPushTo: canPushTo,
  maxIterations: maxIterations,
);

/// The body box a foot point would draw (same rule as the resolver).
Rect _boxAt(Offset foot) => Rect.fromLTRB(foot.dx - 32, foot.dy - 72, foot.dx + 32, foot.dy);

void _expectLegal(Offset foot, {List<Rect> forbidden = const [], Rect? other}) {
  final box = _boxAt(foot);
  expect(foot.dx, greaterThanOrEqualTo(_legalFoot.left - 0.01), reason: 'foot must stay in the legal foot region');
  expect(foot.dx, lessThanOrEqualTo(_legalFoot.right + 0.01));
  expect(foot.dy, greaterThanOrEqualTo(_legalFoot.top - 0.01));
  expect(foot.dy, lessThanOrEqualTo(_legalFoot.bottom + 0.01));
  expect(box.left, greaterThanOrEqualTo(_band.left - 0.01), reason: 'body must not leave the band');
  expect(box.right, lessThanOrEqualTo(_band.right + 0.01));
  expect(box.top, greaterThanOrEqualTo(_band.top - 0.01));
  expect(box.bottom, lessThanOrEqualTo(_band.bottom + 0.01));
  for (final f in forbidden) {
    expect(box.overlaps(f), isFalse, reason: 'body must never overlap a control rect: $f');
  }
  if (other != null) {
    expect(box.overlaps(other), isFalse, reason: 'bodies must never overlap');
  }
}

void main() {
  group('D1 边界：一个方向非法不得否决另一个方向', () {
    test('贴住底边同时向下 + 向右：只停纵向，横向继续', () {
      final r = _resolver().resolve(from: const Offset(150, 300), target: const Offset(210, 360));
      expect(r.foot.dy, closeTo(300, 0.01), reason: '纵向被底边挡住');
      expect(r.foot.dx, closeTo(210, 0.01), reason: '横向必须继续 —— 这是 P0-2 的关键验收');
      expect(r.slidBounds, isTrue);
      expect(r.blocked, isFalse);
    });

    test('贴住左边界仍可上下移动', () {
      final r = _resolver().resolve(from: const Offset(32, 150), target: const Offset(-40, 240));
      expect(r.foot.dx, closeTo(32, 0.01));
      expect(r.foot.dy, closeTo(240, 0.01));
    });

    test('贴住右边界仍可上下移动（向上）', () {
      final r = _resolver().resolve(from: const Offset(368, 240), target: const Offset(420, 120));
      expect(r.foot.dx, closeTo(368, 0.01));
      expect(r.foot.dy, closeTo(120, 0.01));
    });

    test('只往禁区里推（横纵都不敢）时才是真阻塞', () {
      final r = _resolver().resolve(from: const Offset(200, 300), target: const Offset(200, 360));
      expect(r.foot, const Offset(200, 300));
      expect(r.blocked, isTrue, reason: '唯一允许“看起来卡住”的情形');
    });

    test('越界目标被夹回合法脚区，身体永不越界', () {
      final r = _resolver().resolve(from: const Offset(200, 200), target: const Offset(-500, 900));
      _expectLegal(r.foot);
      expect(r.foot.dx, closeTo(_legalFoot.left, 0.01));
      expect(r.foot.dy, closeTo(_legalFoot.bottom, 0.01));
    });
  });

  group('D2 禁区：滑到接触面，不整体冻结', () {
    const wall = Rect.fromLTRB(200, 60, 240, 300);

    test('横向推进停在墙面，身体贴住但不进入', () {
      final r = _resolver(forbidden: const [wall])
          .resolve(from: const Offset(100, 200), target: const Offset(320, 200));
      expect(r.foot.dx, closeTo(wall.left - 32, 0.5), reason: '右缘贴住禁区左缘');
      expect(r.foot.dy, closeTo(200, 0.01));
      expect(r.slidForbidden, isTrue);
      _expectLegal(r.foot, forbidden: const [wall]);
    });

    test('对角线撞禁区：切向继续（沿墙面下滑）', () {
      final r = _resolver(forbidden: const [wall])
          .resolve(from: const Offset(140, 120), target: const Offset(260, 240));
      expect(r.foot.dx, closeTo(wall.left - 32, 0.5));
      expect(r.foot.dy, greaterThan(121), reason: '切向分量必须兑现，不得整段拒绝');
      _expectLegal(r.foot, forbidden: const [wall]);
    });

    test('贴着禁区顶边下方的整行平移：不被判成碰撞', () {
      // 与 world.accepts（Rect.contains，含上/左边缘）同语义：身体底边正好压在
      // 控件顶边是“接触”，所以真正能整行平移的脚点在这条线下方一点。
      const shelf = Rect.fromLTRB(0, 200, 400, 300);
      final shelfZone = Rect.fromLTRB(-32, 200, 432, 372);
      expect(shelfZone.contains(const Offset(200, 200)), isTrue, reason: '顶边属于禁区');
      final r = _resolver(forbidden: const [shelf])
          .resolve(from: const Offset(100, 199.5), target: const Offset(300, 199.5));
      expect(r.foot.dx, closeTo(300, 0.01), reason: '整行平移必须走通');
      expect(r.slidForbidden, isFalse);
      _expectLegal(r.foot, forbidden: const [shelf]);
    });

    test('目标正好压在禁区顶边：停在接触线，不越界也不整段拒绝', () {
      const shelf = Rect.fromLTRB(0, 200, 400, 300);
      final r = _resolver(forbidden: const [shelf])
          .resolve(from: const Offset(100, 199.0), target: const Offset(300, 200.0));
      expect(r.foot.dy, lessThan(200.0), reason: '不得落到禁区顶边上');
      expect(r.foot.dx, closeTo(300, 0.6), reason: '横向仍必须兑现');
      _expectLegal(r.foot, forbidden: const [shelf]);
    });

    test('两个禁区夹成角：迭代有上限且不穿透', () {
      const left = Rect.fromLTRB(0, 60, 160, 300);
      const right = Rect.fromLTRB(240, 60, 400, 300);
      final r = _resolver(forbidden: const [left, right])
          .resolve(from: const Offset(200, 120), target: const Offset(200, 300));
      expect(r.iterations, lessThanOrEqualTo(4));
      _expectLegal(r.foot, forbidden: const [left, right]);
    });
  });

  group('D3 软推动', () {
    Rect otherAt(Offset foot) => _boxAt(foot);

    test('对方有空间：被推开，两个身体保持间隙', () {
      final other = otherAt(const Offset(260, 300));
      final r = _resolver(other: other).resolve(from: const Offset(120, 300), target: const Offset(340, 300));
      expect(r.pushedOther, isTrue);
      expect(r.otherFoot, isNotNull);
      final pushed = _boxAt(r.otherFoot!);
      expect(pushed.overlaps(other), isFalse, reason: '对方必须真的让开');
      expect(_boxAt(r.foot).overlaps(pushed), isFalse);
      _expectLegal(r.foot);
      _expectLegal(r.otherFoot!);
    });

    test('对方背后没空间：不推、不穿透（纯横向只能停下）', () {
      final other = otherAt(const Offset(368, 300)); // 身体右缘 = 400 = 活动带右缘
      final r = _resolver(other: other).resolve(from: const Offset(120, 300), target: const Offset(320, 300));
      expect(r.pushedOther, isFalse, reason: '推不动就不许推');
      expect(_boxAt(r.foot).overlaps(other), isFalse, reason: '绝不穿透');
      expect(r.foot.dx, lessThan(320), reason: '挡住就是挡住，绝不进入对方身体');
    });

    test('对方背后没空间但有切向分量：自己沿对方边缘滑开', () {
      final other = otherAt(const Offset(368, 300));
      final r = _resolver(other: other).resolve(from: const Offset(200, 240), target: const Offset(320, 200));
      expect(r.pushedOther, isFalse);
      expect(r.foot.dy, lessThan(240), reason: '切向（向上）必须继续，不能整段拒绝');
      expect(
        _boxAt(r.foot).overlaps(_boxAt(other.center.dx == 368 ? const Offset(368, 300) : const Offset(368, 300))),
        isFalse,
      );
    });

    test('推动许可由外部权威（world.accepts）否决时退回滑动', () {
      final other = otherAt(const Offset(260, 300));
      final r = _resolver(
        other: other,
        canPushTo: (_) => false,
      ).resolve(from: const Offset(120, 300), target: const Offset(340, 300));
      expect(r.pushedOther, isFalse);
      expect(_boxAt(r.foot).overlaps(other), isFalse);
    });

    test('竖直接触：从上往下压，对方被向下推开（有空间时）', () {
      final other = otherAt(const Offset(200, 240));
      final r = _resolver(other: other).resolve(from: const Offset(200, 150), target: const Offset(200, 240));
      expect(r.pushedOther, isTrue);
      final pushed = _boxAt(r.otherFoot!);
      expect(r.otherFoot!.dy, greaterThan(240), reason: '对方真的被往下推开了');
      expect(pushed.top, greaterThan(other.top), reason: '被推开的方向必须是远离我们的方向');
      expect(_boxAt(r.foot).overlaps(pushed), isFalse);
      _expectLegal(r.foot);
      _expectLegal(r.otherFoot!);
    });
  });

  group('确定性与收敛', () {
    test('同输入同输出，迭代次数有上限', () {
      const forbidden = [Rect.fromLTRB(200, 60, 240, 300)];
      final a = _resolver(forbidden: forbidden).resolve(from: const Offset(140, 120), target: const Offset(260, 240));
      final b = _resolver(forbidden: forbidden).resolve(from: const Offset(140, 120), target: const Offset(260, 240));
      expect(a.foot, b.foot);
      expect(a.iterations, b.iterations);
      expect(a.iterations, lessThanOrEqualTo(4));
    });

    test('一整段斜向拖动始终合法（逐样本不穿透）', () {
      const forbidden = [Rect.fromLTRB(220, 60, 260, 300)];
      final other = _boxAt(const Offset(320, 200));
      var foot = const Offset(60, 120);
      for (var i = 0; i < 40; i++) {
        final target = Offset(foot.dx + 8, foot.dy + 5);
        final r = _resolver(forbidden: forbidden, other: other).resolve(from: foot, target: target);
        foot = r.foot;
        _expectLegal(foot, forbidden: forbidden);
      }
      expect(foot.dx, greaterThan(60), reason: '拖动必须向前推进');
    });

    test('fling 的直线段在首个接触处被切断', () {
      const forbidden = [Rect.fromLTRB(240, 60, 400, 300)];
      final r = _resolver(forbidden: forbidden);
      final fraction = r.firstHitFraction(from: const Offset(100, 200), to: const Offset(340, 200));
      expect(fraction, lessThan(1.0));
      final stopped = Offset(100 + (340 - 100) * fraction, 200);
      _expectLegal(stopped, forbidden: forbidden);
      expect(r.freeDistance(from: const Offset(100, 200), to: const Offset(340, 200)), closeTo(240 * fraction, 0.5));
    });
  });
}
