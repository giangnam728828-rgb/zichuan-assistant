// 旧上游桌宠素材（deepy-whale / whale-girl）已从仓库删除（PET-UPSTREAM
// 清理）。它们仍是最好的 pack 协议样本，所以留下**清单**（
// test/fixtures/pets/*.json：只有结构、没有美术），sheet 在测试进程里
// 合成为纯色块。测试覆盖同一套解析/状态/几何，仓库不含上游美术像素。

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/pets/pet_pack.dart';

/// 取 [id] 的 fixture 清单，生成（或复用缓存的）合成 sheet，返回可加载的包。
PetPack syntheticPack(String id) {
  final json = jsonDecode(File('test/fixtures/pets/$id.json').readAsStringSync()) as Map<String, Object?>;
  // 先不带 dir 解析，拿到每个动画的帧格几何。
  final shape = PetPack.parse(json);
  // 每个测试进程一个目录：并发跑整套测试时，多进程不能抢同一批文件
  // （半写状态会被另一个进程当成完整 PNG 读进去）。
  final dir = Directory('${Directory.systemTemp.path}/dsh-pet-fixture/$pid/$id');

  var complete = dir.existsSync();
  if (complete) {
    for (final anim in shape.animations.values) {
      if (!File('${dir.path}/${anim.sheet}').existsSync()) {
        complete = false;
        break;
      }
    }
  }
  if (!complete) {
    dir.createSync(recursive: true);
    for (final anim in shape.animations.values) {
      final file = File('${dir.path}/${anim.sheet}');
      if (file.existsSync()) continue;
      file.writeAsBytesSync(_sheetBytes(anim, shape));
    }
  }
  return PetPack.parse(json, dir: dir.path);
}

/// 一个动画的平铺图：每格一块不透明纯色，按格序略变，够像素测试区分
/// “整块同色”。尺寸严格按 [PetAnimation.sourceRect] 的网格算法。
Uint8List _sheetBytes(PetAnimation anim, PetPack pack) {
  final cols = anim.cols;
  final rows = (anim.frames.length / cols).ceil();
  final width = anim.frameWidth * cols;
  final height = anim.frameHeight * rows;
  final rgba = Uint8List(width * height * 4);
  final base = anim.name.hashCode & 0x7fffffff;
  for (var y = 0; y < height; y++) {
    final rowCell = y ~/ anim.frameHeight;
    for (var x = 0; x < width; x++) {
      final cell = rowCell * cols + x ~/ anim.frameWidth;
      // 每格一个稳定颜色；alpha 全不透明，像素测试要求有成片可见内容。
      final seed = base + cell * 2654435761;
      final i = (y * width + x) * 4;
      rgba[i] = (seed >> 16) & 0xff;
      rgba[i + 1] = (seed >> 8) & 0xff;
      rgba[i + 2] = seed & 0xff;
      rgba[i + 3] = 0xff;
    }
  }
  return _png(width, height, rgba);
}

/// 最小 PNG 编码（RGBA，逐行 filter 0）。测试不需要颜色管理或交错。
Uint8List _png(int w, int h, Uint8List rgba) {
  List<int> chunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    final length = ByteData(4)..setUint32(0, data.length);
    final crc = ByteData(4)..setUint32(0, _crc32(body));
    return [...length.buffer.asUint8List(), ...body, ...crc.buffer.asUint8List()];
  }

  final header = ByteData(13)
    ..setUint32(0, w)
    ..setUint32(4, h)
    ..setUint8(8, 8)
    ..setUint8(9, 6);
  final raw = Uint8List(h * (w * 4 + 1));
  for (var y = 0; y < h; y++) {
    final dst = y * (w * 4 + 1);
    raw[dst] = 0;
    raw.setRange(dst + 1, dst + 1 + w * 4, rgba, y * w * 4);
  }
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ...chunk('IHDR', header.buffer.asUint8List()),
    ...chunk('IDAT', ZLibCodec(level: 1).encode(raw)),
    ...chunk('IEND', const []),
  ]);
}

int _crc32(List<int> bytes) {
  var crc = 0xffffffff;
  for (final byte in bytes) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  return crc ^ 0xffffffff;
}
