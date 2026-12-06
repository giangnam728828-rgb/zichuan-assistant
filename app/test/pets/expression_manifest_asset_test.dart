// 随包的表情素材：清单能解析、映射完整、每张图都在。
// 素材由 tooling/pets/expression_pipeline.py 生成；这里防止「改了清单忘了带图」
// 或「把一张图删了但映射还指着它」进到 APK。

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/pets/expression/expression_manifest.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:flutter_test/flutter_test.dart';

(int, int) pngSize(File file) {
  final bytes = file.readAsBytesSync();
  expect(bytes.length, greaterThan(24));
  expect(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10], reason: '${file.path} 不是 PNG');
  final data = ByteData.sublistView(Uint8List.fromList(bytes.sublist(16, 24)));
  return (data.getUint32(0), data.getUint32(4));
}

void main() {
  test('随包清单：两位角色各 13 张，全部文件存在且尺寸统一', () {
    final manifestFile = File('assets/pets/zichuan-duo/expressions/manifest.json');
    expect(manifestFile.existsSync(), isTrue, reason: '先运行 tooling/pets/expression_pipeline.py');
    final manifest = ExpressionManifest.parse(
      jsonDecode(manifestFile.readAsStringSync()) as Map<String, Object?>,
    );
    expect(manifest.actors.length, 2);
    for (final actor in manifest.actors.values) {
      expect(actor.expressions, hasLength(13), reason: '${actor.id.wire} 应有 13 个候选');
      expect(actor.states.keys, containsAll(PetStateName.values));
      for (final state in PetStateName.values) {
        expect(actor.expressionsFor(state), isNotEmpty, reason: '${actor.id.wire}/${state.name}');
      }
      for (final expression in actor.expressions) {
        final file = File('${manifest.assetRoot}/${expression.file}');
        expect(file.existsSync(), isTrue, reason: expression.file);
        expect(file.lengthSync(), greaterThan(1000), reason: '${expression.file} 太小');
        final (w, h) = pngSize(file);
        expect([w, h], expression.outputSize, reason: expression.file);
      }
      // 统一显示高度与画布，运行时按同一基线摆放。
      expect(actor.expressions.map((e) => e.displayHeight).toSet(), {72.0});
      expect(actor.expressions.map((e) => e.outputSize.join('x')).toSet(), {'640x720'});
    }
  });

  test('pubspec 声明了表情目录（Flutter 的目录条目不递归子目录）', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final dir in [
      'assets/pets/zichuan-duo/expressions/',
      'assets/pets/zichuan-duo/expressions/a/',
      'assets/pets/zichuan-duo/expressions/b/',
    ]) {
      expect(pubspec.contains('- $dir'), isTrue, reason: '缺 $dir，图不会进 APK');
    }
  });

  test('两张原图仍是最初的尺寸（没有被覆盖或重压缩）', () {
    final s1 = File('../artwork/pets/zichuan-duo/source/A_B_expression_sheet_01_1024x1536.png');
    final s2 = File('../artwork/pets/zichuan-duo/source/A_B_expression_sheet_02_1536x1024.png');
    expect(pngSize(s1), (1024, 1536));
    expect(pngSize(s2), (1536, 1024));
  });
}
