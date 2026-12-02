// 透明渲染回归（方案 §3/§9 渲染透明度）：运行时图集必须有真实 alpha，
// 且 alpha=0 的像素 RGB 必须归零——straight-alpha 消费者（image 包、
// 导出管线、部分厂商 GL 上传）会用透明像素的残留 RGB 混色，浅色壁纸
// 上表现为角色边缘黑晕（MASCOT-01 修复并在此锁定）。
// 同时锁定：02/03 两个不透明源 GIF 不得混进运行时包。
import 'dart:io';

import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

const _runtimeSheets = <String, (int, int)>{
  // sheet: (frameW, frameH)（cols=3、rows=3 → 3 倍边长）。
  'src-01.png': (512, 341),
  'src-04.png': (512, 341),
  'src-05.png': (510, 339),
  'src-06.png': (512, 341),
  'src-07.png': (510, 338),
  'src-08.png': (512, 341),
  'src-09.png': (512, 341),
  'src-10.png': (512, 341),
};

void main() {
  test('运行时图集齐备：pack.json 引用的 8 张表与磁盘一致', () {
    for (final name in _runtimeSheets.keys) {
      expect(File('assets/pets/zichuan-duo/$name').existsSync(), isTrue, reason: '$name 缺失');
    }
    // 不透明源 GIF 的拼版（02/03）不得进运行时包。
    expect(File('assets/pets/zichuan-duo/src-02.png').existsSync(), isFalse);
    expect(File('assets/pets/zichuan-duo/src-03.png').existsSync(), isFalse);
  });

  for (final entry in _runtimeSheets.entries) {
    test('${entry.key}：真实 alpha、透明像素 RGB 归零、尺寸与 pack 一致', () {
      final bytes = File('assets/pets/zichuan-duo/${entry.key}').readAsBytesSync();
      final image = img.decodePng(bytes);
      expect(image, isNotNull);

      final (frameW, frameH) = entry.value;
      expect(image!.width, frameW * 3, reason: '${entry.key} 宽度应为 3 列拼版');
      expect(image.height, frameH * 3, reason: '${entry.key} 高度应为 3 行拼版');

      final rgba = image.getBytes(order: img.ChannelOrder.rgba);
      var transparent = 0;
      var opaque = 0;
      var dirtyRgb = 0;
      for (var i = 0; i < rgba.length; i += 4) {
        final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2], a = rgba[i + 3];
        if (a == 0) {
          transparent++;
          if (r != 0 || g != 0 || b != 0) dirtyRgb++;
        } else if (a == 255) {
          opaque++;
        }
      }
      expect(transparent, greaterThan(0), reason: '${entry.key} 必须有真实透明像素（透明悬浮窗前提）');
      expect(opaque, greaterThan(0), reason: '${entry.key} 不能是空图');
      expect(dirtyRgb, 0, reason: '${entry.key} 有 $dirtyRgb 个透明像素残留非零 RGB（黑晕根因）');
    });
  }

  test('动作 ID 桥接表覆盖全部规范动作', () {
    for (final action in MascotActions.all) {
      expect(mascotActionToPackAnim[action], isNotNull, reason: '$action 缺少占位桥接');
    }
    expect(mascotActionToPackAnim[MascotActions.pairHug], 'pair-hug');
  });
}
