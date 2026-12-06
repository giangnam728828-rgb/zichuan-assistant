import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/pets/expression/expression_manifest.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'expression_fixture.dart';

void main() {
  test('合法清单：两位角色、每个状态都有映射', () {
    final manifest = testManifest();
    expect(manifest.actors.keys, containsAll(ExpressionActorId.values));
    for (final actor in manifest.actors.values) {
      expect(actor.states.keys, containsAll(PetStateName.values), reason: '${actor.id.wire} 必须覆盖全部状态');
      for (final state in PetStateName.values) {
        expect(actor.expressionsFor(state), isNotEmpty);
      }
      expect(actor.expressions.first.outputSize, [640, 720]);
      expect(actor.expressions.first.displayHeight, 72);
    }
    expect(manifest.sceneForState(PetStateName.sleeping)?.key, 'sleep');
    expect(manifest.idleScenes.map((s) => s.key), ['chat', 'hug']);
    expect(manifest.actor(ExpressionActorId.a).byId('happy_01')?.emotion, 'happy');
  });

  test('从资源包读取；读不到就抛错', () async {
    final json = expressionJson();
    final bundle = ExpressionTestBundle({
      ExpressionManifest.assetPath: Uint8List.fromList(utf8.encode(jsonEncode(json))),
    });
    final manifest = await ExpressionManifest.load(bundle);
    expect(manifest.actors.length, 2);

    await expectLater(
      ExpressionManifest.load(ExpressionTestBundle({})),
      throwsA(isA<ExpressionManifestException>()),
    );
  });

  test('引用不存在的表情 → 拒绝整份清单', () {
    final json = expressionJson();
    (json['actors'] as List).first['states']['thinking'] = ['nope_01'];
    expect(
      () => ExpressionManifest.parse(json),
      throwsA(
        isA<ExpressionManifestException>().having((e) => e.message, 'message', contains('指向不存在的表情')),
      ),
    );
  });

  test('缺少某个状态的映射 → 拒绝', () {
    final json = expressionJson();
    ((json['actors'] as List).first['states'] as Map).remove('error');
    expect(
      () => ExpressionManifest.parse(json),
      throwsA(isA<ExpressionManifestException>().having((e) => e.message, 'message', contains('error'))),
    );
  });

  test('文件路径必须在该角色目录下', () {
    final json = expressionJson();
    (json['actors'] as List).first['expressions'][0]['file'] = 'b/neutral_01.png';
    expect(
      () => ExpressionManifest.parse(json),
      throwsA(isA<ExpressionManifestException>().having((e) => e.message, 'message', contains('必须在 a/ 下'))),
    );
  });

  test('文件路径不能逃出素材目录', () {
    final json = expressionJson();
    (json['actors'] as List).first['expressions'][0]['file'] = 'a/../../secret.png';
    expect(() => ExpressionManifest.parse(json), throwsA(isA<ExpressionManifestException>()));
  });

  test('同一角色的画布与显示高度必须一致', () {
    final json = expressionJson();
    (json['actors'] as List).first['expressions'][1]['outputSize'] = [600, 700];
    expect(
      () => ExpressionManifest.parse(json),
      throwsA(isA<ExpressionManifestException>().having((e) => e.message, 'message', contains('输出画布不一致'))),
    );
    final json2 = expressionJson();
    (json2['actors'] as List).first['expressions'][1]['displayHeight'] = 80.0;
    expect(
      () => ExpressionManifest.parse(json2),
      throwsA(isA<ExpressionManifestException>().having((e) => e.message, 'message', contains('显示高度不一致'))),
    );
  });

  test('重复的表情 id、越界锚点、未知 forState 都会被拒绝', () {
    final dup = expressionJson(aExpressions: ['neutral_01', 'neutral_01']);
    (dup['actors'] as List).first['states']['idle'] = ['neutral_01'];
    expect(
      () => ExpressionManifest.parse(dup),
      throwsA(isA<ExpressionManifestException>().having((e) => e.message, 'message', contains('id 重复'))),
    );

    final anchor = expressionJson();
    (anchor['actors'] as List).first['expressions'][0]['anchor'] = {'x': 1.4, 'bottom': 1.0};
    expect(
      () => ExpressionManifest.parse(anchor),
      throwsA(isA<ExpressionManifestException>().having((e) => e.message, 'message', contains('anchor.x'))),
    );

    final scene = expressionJson();
    (scene['pairScenes'] as List)[0]['forState'] = 'dancing';
    expect(
      () => ExpressionManifest.parse(scene),
      throwsA(isA<ExpressionManifestException>().having((e) => e.message, 'message', contains('forState'))),
    );
  });

  test('未启用的表情不能出现在映射里', () {
    final json = expressionJson();
    (json['actors'] as List).first['expressions'][2]['enabled'] = false; // thinking_01
    expect(
      () => ExpressionManifest.parse(json),
      throwsA(isA<ExpressionManifestException>().having((e) => e.message, 'message', contains('未启用'))),
    );
  });
}
