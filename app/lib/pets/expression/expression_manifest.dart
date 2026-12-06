// 双角色表情素材的清单（PET-ASSET-1 产物，PET-PREVIEW-1 消费）。
//
// 运行时的一切都从这里读：角色、表情文件、统一显示高度、工作状态到表情的
// 映射、点击反应、双人场景。代码里不硬编码图片路径，也不猜某个状态「大概」
// 该用哪张图——清单缺一项就是清单的错误，在加载阶段抛出来（见 validate）。
//
// 清单由 tooling/pets/expression_pipeline.py 从两张原始联系表生成；本文件只
// 负责解析与校验，不改写任何素材。

import 'dart:convert';

import 'package:flutter/services.dart';

import '../pet_state.dart';

/// 两位既有女性角色。顺序与 MascotActorId 一致（A 温柔安静，B 活泼好奇）。
enum ExpressionActorId {
  a,
  b;

  String get wire => name;

  static ExpressionActorId? tryParse(String? name) {
    for (final id in values) {
      if (id.name == name) return id;
    }
    return null;
  }
}

/// 一张表情图，及它在原始联系表里的来源。
class PetExpression {
  const PetExpression({
    required this.actorId,
    required this.id,
    required this.file,
    required this.emotion,
    required this.sourceSheet,
    required this.cropRect,
    required this.outputSize,
    required this.alphaBounds,
    required this.anchorX,
    required this.anchorY,
    required this.displayHeight,
    required this.primary,
    required this.enabled,
  });

  final ExpressionActorId actorId;

  /// 例如 `neutral_01`。
  final String id;

  /// 相对清单所在目录的路径，例如 `a/neutral_01.png`。
  final String file;
  final String emotion;

  /// `expression-sheet-01` / `expression-sheet-02`。
  final String sourceSheet;

  /// 原图裁切框 `[x, y, w, h]`（母版坐标）；仅溯源用。
  final List<int> cropRect;

  /// 输出画布 `[w, h]`。
  final List<int> outputSize;

  /// 输出图上不透明像素的包围盒 `[x, y, w, h]`；用于对齐与验收。
  final List<int> alphaBounds;

  /// 锚点：角色落点相对图片宽高的比例（0.5, 1.0 = 底边中点）。
  final double anchorX;
  final double anchorY;

  /// 统一显示高度，逻辑像素（标准字号下）。
  final double displayHeight;

  /// 同一角色同一情绪的首选 / 备选。
  final bool primary;
  final bool enabled;

  /// 宽高比（宽 / 高），渲染时按统一高度算宽度。
  double get aspect => outputSize[0] / outputSize[1];

  Map<String, Object?> toJson() => {
    'actorId': actorId.wire,
    'expressionId': id,
    'file': file,
    'emotion': emotion,
    'sourceSheet': sourceSheet,
    'cropRect': cropRect,
    'outputSize': outputSize,
    'alphaBounds': alphaBounds,
    'anchor': {'x': anchorX, 'bottom': anchorY},
    'displayHeight': displayHeight,
    'role': primary ? 'primary' : 'alternate',
    'enabled': enabled,
  };
}

/// 一位角色的表情与映射。
class ExpressionActor {
  ExpressionActor({
    required this.id,
    required this.displayName,
    required this.personality,
    required this.expressions,
    required Map<PetStateName, List<String>> states,
    required Map<String, List<String>> reactions,
  }) : states = Map.unmodifiable(states),
       reactions = Map.unmodifiable(reactions);

  final ExpressionActorId id;
  final String displayName;

  /// `gentle` / `lively`，与 MascotPersonality 同名。
  final String personality;
  final List<PetExpression> expressions;

  /// 工作状态 → 表情候选（至少一项，全部存在且 enabled）。
  final Map<PetStateName, List<String>> states;

  /// `tap` / `longPress` → 表情候选。
  final Map<String, List<String>> reactions;

  final Map<String, PetExpression> _byId = {};

  PetExpression? byId(String id) => _byId[id];

  /// 某个状态该用的表情（清单已保证非空）。
  List<String> expressionsFor(PetStateName state) => states[state] ?? const [];

  /// 某次交互反应该用的表情；没有配置时为空。
  List<String> reactionsFor(String gesture) => reactions[gesture] ?? const [];

  List<PetExpression> get enabledExpressions => [
    for (final e in expressions)
      if (e.enabled) e,
  ];

  /// 内部：建立索引（解析后调用一次）。
  void index() {
    _byId
      ..clear()
      ..addEntries(expressions.map((e) => MapEntry(e.id, e)));
  }
}

/// 一个双人场景：沿用仓库原有的双人图集（pack.json 的动画名）。
class PairScene {
  const PairScene({
    required this.key,
    required this.anim,
    required this.durationMs,
    required this.idle,
    required this.intimate,
    this.forState,
  });

  final String key;

  /// `pack.json` 里的动画名。
  final String anim;
  final int durationMs;

  /// 可进入闲置随机池。
  final bool idle;

  /// 亲密场景：受「允许亲密动作」开关约束。
  final bool intimate;

  /// 固定绑定的工作状态（如 sleeping 用双人睡眠姿势）。
  final PetStateName? forState;
}

/// 解析并校验过的整份清单。
class ExpressionManifest {
  const ExpressionManifest({
    required this.schema,
    required this.id,
    required this.version,
    required this.assetRoot,
    required this.actors,
    required this.pairScenes,
  });

  final int schema;
  final String id;
  final String version;

  /// 素材目录（相对 app 根，Flutter 资源路径）。
  final String assetRoot;
  final Map<ExpressionActorId, ExpressionActor> actors;
  final List<PairScene> pairScenes;

  static const assetPath = 'assets/pets/zichuan-duo/expressions/manifest.json';
  static const supportedSchema = 1;

  ExpressionActor actor(ExpressionActorId id) => actors[id]!;

  /// 某个状态固定绑定的双人场景（目前只有 sleeping）。
  PairScene? sceneForState(PetStateName state) {
    for (final scene in pairScenes) {
      if (scene.forState == state) return scene;
    }
    return null;
  }

  List<PairScene> get idleScenes => [
    for (final s in pairScenes)
      if (s.idle) s,
  ];

  /// 素材文件的完整资源路径。
  String fileOf(PetExpression e) => '$assetRoot/${e.file}';

  /// 读出清单并校验。任何结构 / 引用错误都抛 [ExpressionManifestException]，
  /// 调用方据此回退旧 PetLayer，而不是带着半份清单去渲染。
  static Future<ExpressionManifest> load(
    AssetBundle bundle, {
    String path = assetPath,
  }) async {
    final String raw;
    try {
      raw = await bundle.loadString(path);
    } on Object catch (e) {
      throw ExpressionManifestException('读不到清单 $path: $e');
    }
    final Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException catch (e) {
      throw ExpressionManifestException('清单不是合法 JSON: ${e.message}');
    }
    if (json is! Map<String, Object?>) {
      throw ExpressionManifestException('清单顶层必须是对象');
    }
    return parse(json);
  }

  /// 纯解析入口（单测直接喂 Map）。
  static ExpressionManifest parse(Map<String, Object?> json) {
    final problems = <String>[];
    final schema = _int(json['schema']);
    if (schema != supportedSchema) problems.add('schema 必须是 $supportedSchema，实际 $schema');
    final id = _string(json['id']);
    final version = _string(json['version']);
    final assetRoot = _string(json['assetRoot']);
    if (assetRoot == null || assetRoot.isEmpty) problems.add('assetRoot 缺失');
    if (assetRoot != null && (assetRoot.startsWith('/') || assetRoot.contains('..'))) {
      problems.add('assetRoot 不能是绝对路径或含 ..');
    }

    final actors = <ExpressionActorId, ExpressionActor>{};
    final rawActors = json['actors'];
    if (rawActors is! List || rawActors.isEmpty) {
      problems.add('actors 必须是非空数组');
    } else {
      for (final raw in rawActors) {
        if (raw is! Map<String, Object?>) {
          problems.add('actors 里有一项不是对象');
          continue;
        }
        final actor = _parseActor(raw, problems);
        if (actor == null) continue;
        if (actors.containsKey(actor.id)) {
          problems.add('角色 ${actor.id.wire} 出现了两次');
        } else {
          actors[actor.id] = actor;
        }
      }
    }
    for (final id in ExpressionActorId.values) {
      if (!actors.containsKey(id)) problems.add('缺少角色 ${id.wire}');
    }

    final scenes = <PairScene>[];
    final rawScenes = json['pairScenes'];
    if (rawScenes is! List) {
      problems.add('pairScenes 必须是数组');
    } else {
      final seen = <String>{};
      for (final raw in rawScenes) {
        if (raw is! Map<String, Object?>) {
          problems.add('pairScenes 里有一项不是对象');
          continue;
        }
        final key = _string(raw['key']);
        final anim = _string(raw['anim']);
        final ms = _int(raw['durationMs']);
        if (key == null || key.isEmpty) {
          problems.add('pairScenes 有一项缺 key');
          continue;
        }
        if (!seen.add(key)) problems.add('pairScenes 的 key 重复: $key');
        if (anim == null || anim.isEmpty) problems.add('场景 $key 缺 anim');
        if (ms == null || ms <= 0) problems.add('场景 $key 的 durationMs 必须是正数');
        PetStateName? forState;
        final stateName = _string(raw['forState']);
        if (stateName != null) {
          forState = _stateOf(stateName);
          if (forState == null) problems.add('场景 $key 的 forState 未知: $stateName');
        }
        scenes.add(
          PairScene(
            key: key,
            anim: anim ?? '',
            durationMs: ms ?? 0,
            idle: raw['idle'] == true,
            intimate: raw['intimate'] == true,
            forState: forState,
          ),
        );
      }
    }

    // 映射完整性：每个状态、每位角色都必须有可用候选。
    for (final actor in actors.values) {
      for (final state in PetStateName.values) {
        final list = actor.states[state];
        if (list == null || list.isEmpty) {
          problems.add('角色 ${actor.id.wire} 缺少状态 ${state.name} 的映射');
          continue;
        }
        for (final expressionId in list) {
          final e = actor.byId(expressionId);
          if (e == null) {
            problems.add('角色 ${actor.id.wire} 的状态 ${state.name} 指向不存在的表情 $expressionId');
          } else if (!e.enabled) {
            problems.add('角色 ${actor.id.wire} 的状态 ${state.name} 指向未启用的表情 $expressionId');
          }
        }
      }
      for (final entry in actor.reactions.entries) {
        for (final expressionId in entry.value) {
          final e = actor.byId(expressionId);
          if (e == null) {
            problems.add('角色 ${actor.id.wire} 的反应 ${entry.key} 指向不存在的表情 $expressionId');
          } else if (!e.enabled) {
            problems.add('角色 ${actor.id.wire} 的反应 ${entry.key} 指向未启用的表情 $expressionId');
          }
        }
      }
    }

    if (problems.isNotEmpty) throw ExpressionManifestException(problems.join('\n'));
    return ExpressionManifest(
      schema: schema!,
      id: id ?? 'zichuan-duo-expressions',
      version: version ?? '0',
      assetRoot: assetRoot!,
      actors: Map.unmodifiable(actors),
      pairScenes: List.unmodifiable(scenes),
    );
  }

  static ExpressionActor? _parseActor(Map<String, Object?> json, List<String> problems) {
    final id = ExpressionActorId.tryParse(_string(json['actorId']));
    if (id == null) {
      problems.add('actorId 未知: ${json['actorId']}');
      return null;
    }
    final displayName = _string(json['displayName']) ?? id.wire;
    final personality = _string(json['personality']) ?? 'gentle';
    if (personality != 'gentle' && personality != 'lively') {
      problems.add('角色 ${id.wire} 的 personality 必须是 gentle 或 lively');
    }
    final rawExpressions = json['expressions'];
    final expressions = <PetExpression>[];
    if (rawExpressions is! List || rawExpressions.isEmpty) {
      problems.add('角色 ${id.wire} 没有表情');
    } else {
      final seen = <String>{};
      double? height;
      List<int>? canvas;
      for (final raw in rawExpressions) {
        if (raw is! Map<String, Object?>) {
          problems.add('角色 ${id.wire} 的表情里有一项不是对象');
          continue;
        }
        final e = _parseExpression(id, raw, problems);
        if (e == null) continue;
        if (!seen.add(e.id)) problems.add('角色 ${id.wire} 的表情 id 重复: ${e.id}');
        height ??= e.displayHeight;
        if ((e.displayHeight - height).abs() > 0.01) {
          problems.add('角色 ${id.wire} 的表情显示高度不一致: ${e.id} = ${e.displayHeight}, 其余 $height');
        }
        canvas ??= e.outputSize;
        if (canvas[0] != e.outputSize[0] || canvas[1] != e.outputSize[1]) {
          problems.add('角色 ${id.wire} 的输出画布不一致: ${e.id} = ${e.outputSize}, 其余 $canvas');
        }
        expressions.add(e);
      }
    }

    final states = <PetStateName, List<String>>{};
    final rawStates = json['states'];
    if (rawStates is! Map<String, Object?>) {
      problems.add('角色 ${id.wire} 的 states 必须是对象');
    } else {
      for (final entry in rawStates.entries) {
        final state = _stateOf(entry.key);
        if (state == null) {
          problems.add('角色 ${id.wire} 的 states 有未知状态: ${entry.key}');
          continue;
        }
        states[state] = _stringList(entry.value, '角色 ${id.wire} 状态 ${entry.key}', problems);
      }
    }

    final reactions = <String, List<String>>{};
    final rawReactions = json['reactions'];
    if (rawReactions != null) {
      if (rawReactions is! Map<String, Object?>) {
        problems.add('角色 ${id.wire} 的 reactions 必须是对象');
      } else {
        for (final entry in rawReactions.entries) {
          if (entry.key != 'tap' && entry.key != 'longPress') {
            problems.add('角色 ${id.wire} 的 reactions 有不支持的手势: ${entry.key}');
          }
          reactions[entry.key] = _stringList(entry.value, '角色 ${id.wire} 反应 ${entry.key}', problems);
        }
      }
    }

    final actor = ExpressionActor(
      id: id,
      displayName: displayName,
      personality: personality,
      expressions: List.unmodifiable(expressions),
      states: states,
      reactions: reactions,
    )..index();
    return actor;
  }

  static PetExpression? _parseExpression(
    ExpressionActorId actorId,
    Map<String, Object?> json,
    List<String> problems,
  ) {
    final id = _string(json['expressionId']);
    final file = _string(json['file']);
    final emotion = _string(json['emotion']) ?? 'neutral';
    final source = _string(json['sourceSheet']) ?? 'unknown';
    final crop = _intList(json['cropRect']);
    final output = _intList(json['outputSize']);
    final bounds = _intList(json['alphaBounds']);
    final anchor = json['anchor'];
    final height = _double(json['displayHeight']);
    final role = _string(json['role']) ?? 'primary';
    final enabled = json['enabled'] != false;
    if (id == null || id.isEmpty) {
      problems.add('角色 ${actorId.wire} 有一张表情缺 expressionId');
      return null;
    }
    if (file == null || file.isEmpty) {
      problems.add('表情 $id 缺 file');
      return null;
    }
    if (file.startsWith('/') || file.contains('..') || file.contains('\\')) {
      problems.add('表情 $id 的 file 必须是清单目录内的相对路径: $file');
    }
    if (!file.startsWith('${actorId.wire}/')) {
      problems.add('表情 $id 的 file 必须在 ${actorId.wire}/ 下: $file');
    }
    if (crop == null || crop.length != 4) {
      problems.add('表情 $id 的 cropRect 必须是 [x,y,w,h]');
    }
    if (output == null || output.length != 2 || output[0] <= 0 || output[1] <= 0) {
      problems.add('表情 $id 的 outputSize 必须是正数 [w,h]');
    }
    if (bounds == null || bounds.length != 4) {
      problems.add('表情 $id 的 alphaBounds 必须是 [x,y,w,h]');
    }
    if (height == null || height <= 0) {
      problems.add('表情 $id 的 displayHeight 必须是正数');
    }
    if (role != 'primary' && role != 'alternate') {
      problems.add('表情 $id 的 role 必须是 primary 或 alternate');
    }
    double anchorX = 0.5;
    double anchorY = 1.0;
    if (anchor is Map<String, Object?>) {
      anchorX = _double(anchor['x']) ?? 0.5;
      anchorY = _double(anchor['bottom']) ?? 1.0;
      if (anchorX < 0 || anchorX > 1) problems.add('表情 $id 的 anchor.x 必须在 0..1');
      if (anchorY < 0 || anchorY > 1) problems.add('表情 $id 的 anchor.bottom 必须在 0..1');
    } else {
      problems.add('表情 $id 缺 anchor');
    }
    final out = output ?? const [0, 0];
    final ab = bounds ?? const [0, 0, 0, 0];
    if (out[0] > 0 && out[1] > 0 && ab[2] > 0 && ab[3] > 0) {
      if (ab[0] < 0 || ab[1] < 0 || ab[0] + ab[2] > out[0] || ab[1] + ab[3] > out[1]) {
        problems.add('表情 $id 的 alphaBounds 超出 outputSize');
      }
    }
    if (crop == null || output == null || bounds == null || height == null) return null;
    return PetExpression(
      actorId: actorId,
      id: id,
      file: file,
      emotion: emotion,
      sourceSheet: source,
      cropRect: crop,
      outputSize: output,
      alphaBounds: bounds,
      anchorX: anchorX,
      anchorY: anchorY,
      displayHeight: height,
      primary: role != 'alternate',
      enabled: enabled,
    );
  }

  static PetStateName? _stateOf(String name) {
    for (final s in PetStateName.values) {
      if (s.name == name) return s;
    }
    return null;
  }

  static String? _string(Object? v) => v is String ? v : null;

  static int? _int(Object? v) => v is int ? v : (v is num ? v.toInt() : null);

  static double? _double(Object? v) => v is num ? v.toDouble() : null;

  static List<int>? _intList(Object? v) {
    if (v is! List) return null;
    final out = <int>[];
    for (final item in v) {
      if (item is! num) return null;
      out.add(item.toInt());
    }
    return out;
  }

  static List<String> _stringList(Object? v, String where, List<String> problems) {
    if (v is! List) {
      problems.add('$where 必须是字符串数组');
      return const [];
    }
    final out = <String>[];
    for (final item in v) {
      if (item is! String || item.isEmpty) {
        problems.add('$where 里有非字符串项');
        continue;
      }
      out.add(item);
    }
    return out;
  }
}

/// 清单不可用：结构错误、缺字段、或引用了不存在 / 未启用的表情。
class ExpressionManifestException implements Exception {
  ExpressionManifestException(this.message);

  final String message;

  @override
  String toString() => 'ExpressionManifestException: $message';
}
