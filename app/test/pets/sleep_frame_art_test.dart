// PET-SLEEP-ART-1：睡眠帧顶部残片的素材侧回归。
//
// 睡眠格 = src-04.png 的第 8 帧 (1024, 682, 512, 341)。上一格（headpat 第 5 帧）
// 的手伸出了自己的行底，落在这格顶部 6 行里；缩放后看起来像一条粉色细线。
// tooling/pets/clean_sleep_frame.py 只清掉了这 497 个孤立像素。这里锁定结果：
//   * 睡眠格顶部 12 行完全透明；
//   * 睡眠角色本体仍在（从第 92 行开始）；
//   * 上一格底边仍有内容，说明没有误删相邻帧。

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('睡眠帧顶部残片已清除，相邻帧与角色本体未受影响', (tester) async {
    // 图片解码走真实异步，必须放在 runAsync 里，否则 fake async 会一直等。
    final counts = await tester.runAsync(() async {
      final bytes = File('assets/pets/zichuan-duo/src-04.png').readAsBytesSync();
      final codec = await ui.instantiateImageCodec(bytes);
      final image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final raw = data!.buffer.asUint8List();
      final stride = image.width * 4;
      int alphaAt(int x, int y) => raw[y * stride + x * 4 + 3];

      const x0 = 1024, y0 = 682, w = 512, h = 341;
      var topAlpha = 0;
      for (var y = 0; y < 12; y++) {
        for (var x = 0; x < w; x++) {
          topAlpha += alphaAt(x0 + x, y0 + y);
        }
      }
      var bodyAlpha = 0;
      for (var x = 0; x < w; x++) {
        bodyAlpha += alphaAt(x0 + x, y0 + 92);
      }
      var aboveAlpha = 0;
      for (var x = 0; x < w; x++) {
        aboveAlpha += alphaAt(x0 + x, 681);
      }
      var bottomAlpha = 0;
      for (var x = 0; x < w; x++) {
        bottomAlpha += alphaAt(x0 + x, y0 + h - 20);
      }
      final size = (image.width, image.height);
      image.dispose();
      codec.dispose();
      return (size: size, top: topAlpha, body: bodyAlpha, above: aboveAlpha, bottom: bottomAlpha);
    });

    expect(counts!.size, (1536, 1023));
    expect(counts.top, 0, reason: '睡眠格顶部仍有残片（先运行 tooling/pets/clean_sleep_frame.py）');
    expect(counts.body, greaterThan(0), reason: '不能把角色头发一起裁掉');
    expect(counts.above, greaterThan(0), reason: '相邻帧的底边不能被误删');
    expect(counts.bottom, greaterThan(0));
  });
}
