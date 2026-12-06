// 表情预览的测试素材：一份合法清单 + 一个只提供这些 PNG 的资源包。
// 图片本身是 1×1 的合成占位（测试用，不进入 APK，也不是角色素材）。

import 'dart:convert';

import 'package:dsh_app/pets/expression/expression_manifest.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 1×1 透明 PNG。
final Uint8List tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

Map<String, Object?> expressionJson({
  List<String> aExpressions = const ['neutral_01', 'happy_01', 'thinking_01', 'curious_01', 'worried_01'],
  List<String> bExpressions = const ['neutral_01', 'happy_01', 'curious_01', 'surprised_01', 'excited_01', 'worried_01'],
  List<String> aIdle = const ['neutral_01', 'curious_01'],
  List<String> bIdle = const ['neutral_01', 'happy_01'],
  List<String> aTap = const ['happy_01'],
  List<String> bTap = const ['excited_01'],
  String aThinking = 'thinking_01',
  String bThinking = 'curious_01',
  String aWorking = 'thinking_01',
  String bWorking = 'happy_01',
  String aError = 'worried_01',
  String bError = 'worried_01',
  String aNeutral = 'neutral_01',
  String bNeutral = 'neutral_01',
}) {
  Map<String, Object?> expression(String actor, String id) {
    final emotion = id.split('_').first;
    return {
      'expressionId': id,
      'file': '$actor/$id.png',
      'emotion': emotion,
      'sourceSheet': 'expression-sheet-01',
      'cropRect': [0, 0, 341, 384],
      'outputSize': [640, 720],
      'alphaBounds': [20, 20, 600, 690],
      'anchor': {'x': 0.5, 'bottom': 1.0},
      'displayHeight': 72.0,
      'role': id.endsWith('_01') ? 'primary' : 'alternate',
      'enabled': true,
    };
  }

  Map<String, Object?> states({
    required String idle0,
    required String idle1,
    required String thinking,
    required String working,
    required String error,
  }) => {
    'idle': [idle0, idle1],
    'thinking': [thinking],
    'working': [working],
    'juggling': [working],
    'sweeping': [working],
    'notification': [idle1],
    'attention': [idle1],
    'error': [error],
    'carrying': [working],
    'sleeping': [idle0],
    'waking': [idle0],
  };

  return {
    'schema': 1,
    'id': 'zichuan-duo-expressions',
    'version': '0.1.0-test',
    'assetRoot': 'assets/pets/zichuan-duo/expressions',
    'actors': [
      {
        'actorId': 'a',
        'displayName': '知川·A',
        'personality': 'gentle',
        'expressions': [for (final id in aExpressions) expression('a', id)],
        'states': states(
          idle0: aIdle.first,
          idle1: aIdle.last,
          thinking: aThinking,
          working: aWorking,
          error: aError,
        ),
        'reactions': {'tap': aTap},
      },
      {
        'actorId': 'b',
        'displayName': '知川·B',
        'personality': 'lively',
        'expressions': [for (final id in bExpressions) expression('b', id)],
        'states': states(
          idle0: bIdle.first,
          idle1: bIdle.last,
          thinking: bThinking,
          working: bWorking,
          error: bError,
        ),
        'reactions': {'tap': bTap},
      },
    ],
    'pairScenes': [
      {'key': 'chat', 'anim': 'pair-chat', 'durationMs': 120, 'idle': true, 'intimate': false},
      {'key': 'hug', 'anim': 'pair-hug', 'durationMs': 120, 'idle': true, 'intimate': true},
      {'key': 'sleep', 'anim': 'sleep', 'durationMs': 100, 'idle': false, 'intimate': false, 'forState': 'sleeping'},
    ],
  };
}

ExpressionManifest testManifest([Map<String, Object?>? json]) => ExpressionManifest.parse(json ?? expressionJson());

/// 只提供这份清单引用到的 PNG；别的一律当作不存在。
class ExpressionTestBundle extends CachingAssetBundle {
  ExpressionTestBundle(this.files);

  final Map<String, Uint8List> files;

  /// AssetImage resolves density variants through AssetManifest.bin; an empty
  /// manifest means "one asset, scale 1.0", which is all these fixtures need.
  static final ByteData _emptyManifest = StandardMessageCodec().encodeMessage(<String, Object>{})!;

  factory ExpressionTestBundle.forManifest(ExpressionManifest manifest) {
    final files = <String, Uint8List>{};
    for (final actor in manifest.actors.values) {
      for (final e in actor.expressions) {
        files[manifest.fileOf(e)] = tinyPng;
      }
    }
    return ExpressionTestBundle(files);
  }

  @override
  Future<ByteData> load(String key) async {
    if (key == 'AssetManifest.bin') return _emptyManifest;
    final data = files[key];
    if (data == null) throw FlutterError('测试资源包里没有 $key');
    return ByteData.sublistView(data);
  }

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    final data = files[key];
    if (data == null) throw FlutterError('测试资源包里没有 $key');
    return utf8.decode(data);
  }
}
