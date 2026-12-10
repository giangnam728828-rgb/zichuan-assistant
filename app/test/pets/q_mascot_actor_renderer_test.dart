// QMascotActorRenderer：真实 PNG、640×720 等比、anchor/baseline 与 hitBounds
// 的坐标转换。素材来自 P2 正式包，不 mock 图片路径。
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/pets/mascot/mascot_actor.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/mascot/q_sequence_animation.dart';
import 'package:dsh_app/ui/pets/q_mascot_actor_renderer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

late QAnimationLibrary library;

QFrameSnapshot frameFor(
  MascotActorId actor,
  String action,
  MascotFacing facing, {
  int index = 0,
}) {
  final clip = library.clip(actor, action, facing)!;
  return QFrameSnapshot(
    actor: actor,
    actionId: action,
    clip: clip,
    index: index,
    finished: false,
    requestedFacing: facing,
    direction: qDirectionFor(action, facing),
  );
}

QMascotLayout layoutAt(Offset foot) =>
    QMascotLayout.atFoot(foot: foot, canvas: library.canvas, anchor: library.anchor);

Widget host(Widget child, {VoidCallback? onBelow}) => MaterialApp(
  home: Scaffold(
    body: Stack(
      children: [
        if (onBelow != null)
          Positioned.fill(
            child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onBelow, child: const SizedBox.expand()),
          ),
        child,
      ],
    ),
  ),
);

void main() {
  setUpAll(() {
    library = QAnimationLibrary.parse(File('assets/pets/zichuan-q/manifest.json').readAsStringSync());
  });

  testWidgets('loads the real A and B PNGs from the manifest', (tester) async {
    for (final actor in MascotActorId.values) {
      final frame = frameFor(actor, 'idle_breathe', MascotFacing.left);
      await tester.pumpWidget(
        host(
          Positioned.fromRect(
            rect: layoutAt(const Offset(40, 80)).rect,
            child: QMascotActorRenderer(
              actor: actor,
              layout: layoutAt(const Offset(40, 80)),
              frame: frame,
              hitBounds: library.hitBoundsOf(actor),
              warmup: false,
            ),
          ),
        ),
      );
      final image = tester.widget<Image>(find.byType(Image));
      expect((image.image as AssetImage).assetName, frame.frame.asset);
      expect(frame.frame.asset, startsWith('assets/pets/zichuan-q-${actor.name}/idle_breathe/front/frame_000'));
      expect(File(frame.frame.asset).existsSync(), isTrue);
    }
  });

  testWidgets('switches frames without changing the draw box or its aspect', (tester) async {
    final foot = const Offset(40, 90);
    final layout = layoutAt(foot);
    final first = frameFor(MascotActorId.a, 'walk', MascotFacing.left);
    final second = frameFor(MascotActorId.a, 'walk', MascotFacing.left, index: 3);

    Widget build(QFrameSnapshot f) => host(
      Positioned.fromRect(
        rect: layout.rect,
        child: QMascotActorRenderer(actor: MascotActorId.a, layout: layout, frame: f, warmup: false),
      ),
    );

    await tester.pumpWidget(build(first));
    expect((tester.widget<Image>(find.byType(Image)).image as AssetImage).assetName, first.frame.asset);
    final size1 = tester.getSize(find.byKey(const ValueKey<String>('q-mascot-a')));
    expect(size1.width, closeTo(kQMascotCanvasWidth, 1e-9));
    expect(size1.height, closeTo(kQMascotCanvasHeight, 1e-9));
    expect(size1.width / size1.height, closeTo(640 / 720, 1e-9), reason: '原图比例不得被拉伸');

    await tester.pumpWidget(build(second));
    expect((tester.widget<Image>(find.byType(Image)).image as AssetImage).assetName, second.frame.asset);
    final size2 = tester.getSize(find.byKey(const ValueKey<String>('q-mascot-a')));
    expect(size2, size1, reason: '换帧不得改变显示尺寸');
    expect(tester.widget<Image>(find.byType(Image)).gaplessPlayback, isTrue, reason: '换帧保留旧图，避免闪白');
  });

  testWidgets('anchor 320 / baseline 712 place the canvas exactly on the foot point', (tester) async {
    const foot = Offset(120, 200);
    final layout = layoutAt(foot);
    expect(layout.rect.width, closeTo(64, 1e-9));
    expect(layout.rect.height, closeTo(72, 1e-9));
    expect(layout.footPoint.dx, closeTo(foot.dx, 1e-9));
    expect(layout.footPoint.dy, closeTo(foot.dy, 1e-9));
    expect(layout.rect.center.dx, closeTo(foot.dx, 1e-9), reason: 'anchor.x = 画布水平中心');
    // 8 canvas px of transparent bottom band under the feet (712 → 720).
    expect(layout.bottomPad, closeTo(0.8, 1e-9));

    await tester.pumpWidget(
      host(
        Positioned.fromRect(
          rect: layout.rect,
          child: QMascotActorRenderer(actor: MascotActorId.a, layout: layout, frame: null, warmup: false),
        ),
      ),
    );
    expect(tester.getTopLeft(find.byKey(const ValueKey<String>('q-mascot-a'))), layout.rect.topLeft);
  });

  testWidgets('hitBounds converts with the same scale as the picture', (tester) async {
    final layout = layoutAt(const Offset(60, 120));
    final hitA = layout.hitRectLocal(library.hitBoundsOf(MascotActorId.a)!);
    final hitB = layout.hitRectLocal(library.hitBoundsOf(MascotActorId.b)!);
    // 640-canvas → 64dp box: scale 0.1.
    expect(hitA.left, closeTo(17.4, 1e-9));
    expect(hitA.top, closeTo(15.1, 1e-9));
    expect(hitA.width, closeTo(29.3, 1e-9));
    expect(hitA.height, closeTo(56.1, 1e-9));
    // B is narrower and must not inherit A's box.
    expect(hitB.left, closeTo(22.1, 1e-9));
    expect(hitB.width, closeTo(19.8, 1e-9));
    expect(library.hitBoundsOf(MascotActorId.a), isNot(library.hitBoundsOf(MascotActorId.b)));
  });

  testWidgets('transparent canvas corners do not take touches; the page below does', (tester) async {
    var below = 0;
    var tapped = 0;
    final layout = layoutAt(const Offset(60, 120));
    await tester.pumpWidget(
      host(
        Positioned.fromRect(
          rect: layout.rect,
          child: QMascotActorRenderer(
            actor: MascotActorId.a,
            layout: layout,
            frame: frameFor(MascotActorId.a, 'idle_breathe', MascotFacing.left),
            hitBounds: library.hitBoundsOf(MascotActorId.a),
            warmup: false,
            onTap: () => tapped++,
          ),
        ),
        onBelow: () => below++,
      ),
    );

    // Canvas top-left corner: inside the 64×72 picture box, outside hitBounds.
    await tester.tapAt(layout.rect.topLeft + const Offset(2, 2));
    await tester.pump();
    expect(tapped, 0, reason: '透明角不能拦截');
    expect(below, 1, reason: '必须穿透到底层页面');

    // Body centre: inside hitBounds.
    await tester.tapAt(layout.rect.topLeft + const Offset(32, 40));
    await tester.pump();
    expect(tapped, 1);
    expect(below, 1);
  });

  testWidgets('A and B hit regions are independent and never cross-trigger', (tester) async {
    final a = layoutAt(const Offset(40, 120));
    final b = layoutAt(const Offset(120, 120));
    var tapsA = 0;
    var tapsB = 0;
    await tester.pumpWidget(
      host(
        Stack(
          children: [
            Positioned.fromRect(
              rect: a.rect,
              child: QMascotActorRenderer(
                actor: MascotActorId.a,
                layout: a,
                frame: frameFor(MascotActorId.a, 'idle_breathe', MascotFacing.left),
                hitBounds: library.hitBoundsOf(MascotActorId.a),
                warmup: false,
                onTap: () => tapsA++,
              ),
            ),
            Positioned.fromRect(
              rect: b.rect,
              child: QMascotActorRenderer(
                actor: MascotActorId.b,
                layout: b,
                frame: frameFor(MascotActorId.b, 'idle_breathe', MascotFacing.right),
                hitBounds: library.hitBoundsOf(MascotActorId.b),
                warmup: false,
                onTap: () => tapsB++,
              ),
            ),
          ],
        ),
      ),
    );

    await tester.tapAt(a.rect.topLeft + const Offset(32, 40));
    await tester.pump();
    expect(tapsA, 1);
    expect(tapsB, 0, reason: '点 A 不能误触 B');

    await tester.tapAt(b.rect.topLeft + const Offset(32, 40));
    await tester.pump();
    expect(tapsA, 1);
    expect(tapsB, 1, reason: '点 B 不能误触 A');
  });

  testWidgets('dragging moves the picture and the hit rect by the same delta', (tester) async {
    var start = Offset.zero;
    var updates = 0;
    final layout = layoutAt(const Offset(80, 140));
    await tester.pumpWidget(
      host(
        Positioned.fromRect(
          rect: layout.rect,
          child: QMascotActorRenderer(
            actor: MascotActorId.a,
            layout: layout,
            frame: frameFor(MascotActorId.a, 'walk', MascotFacing.left),
            hitBounds: library.hitBoundsOf(MascotActorId.a),
            warmup: false,
            onPanStart: (d) => start = d.globalPosition,
            onPanUpdate: (d) => updates++,
          ),
        ),
      ),
    );

    final hitBefore = layout.rect.topLeft + layout.hitRectLocal(library.hitBoundsOf(MascotActorId.a)!).topLeft;
    await tester.dragFrom(layout.rect.topLeft + const Offset(32, 40), const Offset(-20, 10));
    await tester.pump();
    expect(start, isNot(Offset.zero));
    expect(updates, greaterThan(0), reason: '拖动事件必须到达 renderer');

    // The stage rebuilds with the new foot; the canvas and hit rect follow it.
    final moved = layoutAt(const Offset(60, 150));
    await tester.pumpWidget(
      host(
        Positioned.fromRect(
          rect: moved.rect,
          child: QMascotActorRenderer(
            actor: MascotActorId.a,
            layout: moved,
            frame: frameFor(MascotActorId.a, 'walk', MascotFacing.left),
            hitBounds: library.hitBoundsOf(MascotActorId.a),
            warmup: false,
          ),
        ),
      ),
    );
    final hitAfter = moved.rect.topLeft + moved.hitRectLocal(library.hitBoundsOf(MascotActorId.a)!).topLeft;
    expect(hitAfter - hitBefore, const Offset(-20, 10), reason: '图片与命中区必须同步平移');
  });

  testWidgets('a null frame draws the safe placeholder instead of disappearing', (tester) async {
    final layout = layoutAt(const Offset(60, 120));
    await tester.pumpWidget(
      host(
        Positioned.fromRect(
          rect: layout.rect,
          child: QMascotActorRenderer(actor: MascotActorId.a, layout: layout, frame: null, warmup: false),
        ),
      ),
    );
    expect(find.byType(Image), findsNothing);
    expect(find.byType(CustomPaint), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a missing PNG falls back to the placeholder, not an empty hole', (tester) async {
    final layout = layoutAt(const Offset(60, 120));
    final clip = QAnimationClip(
      action: 'idle_breathe',
      direction: 'front',
      loop: true,
      frames: const [
        QAnimationFrame(asset: 'assets/pets/zichuan-q-a/__missing__.png', ms: 200, alphaBounds: [0, 0, 1, 1]),
      ],
    );
    await tester.pumpWidget(
      host(
        Positioned.fromRect(
          rect: layout.rect,
          child: QMascotActorRenderer(
            actor: MascotActorId.a,
            layout: layout,
            warmup: false,
            frame: QFrameSnapshot(
              actor: MascotActorId.a,
              actionId: 'idle_breathe',
              clip: clip,
              index: 0,
              finished: false,
              requestedFacing: MascotFacing.left,
              direction: qDirectionFor('idle_breathe', MascotFacing.left),
            ),
            hitBounds: [0, 0, 640, 720],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    expect(find.byType(CustomPaint), findsWidgets, reason: '错误图必须落回占位绘制');
  });

  testWidgets('the manifest canvas values really are 640×720 and anchor (320,712)', (tester) async {
    final raw = jsonDecode(File('assets/pets/zichuan-q/manifest.json').readAsStringSync()) as Map<String, dynamic>;
    expect(raw['canvas'], {'w': 640, 'h': 720});
    expect(raw['anchor'], {'x': 320, 'baseline': 712});
    expect(library.canvas, (w: 640, h: 720));
    expect(library.anchor, (x: 320, baseline: 712));
  });
}
