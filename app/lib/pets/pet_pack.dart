// The runtime pet pack (`assets/pets/<id>/pack.json` plus one frame grid per
// animation), shared by the chat page's pet layer, the overlay (Kotlin) and
// the converter (`tool/make_pet_pack.py`). Format: `docs/design/pets.md` §3.
// Event and state names follow Clawd on Desk.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'pet_state.dart';
import 'pet_visual.dart';

/// One frame of an animation: cell [i] of the sheet, shown for [ms].
@immutable
class PetFrame {
  const PetFrame(this.i, this.ms);

  final int i;
  final int ms;
}

/// One animation: a grid of cells ([cols] per row) cropped to [box], and
/// the order and time each cell shows.
@immutable
class PetAnimation {
  const PetAnimation({
    required this.name,
    required this.sheet,
    required this.frameWidth,
    required this.frameHeight,
    required this.cols,
    required this.box,
    required this.frames,
    this.loop = true,
  });

  final String name;

  /// File name next to pack.json.
  final String sheet;

  /// One cell, in sheet pixels (= [box] × the pack's scale).
  final int frameWidth;
  final int frameHeight;
  final int cols;

  /// Where a cell sits on the canvas, in art pixels.
  final Rect box;
  final List<PetFrame> frames;
  final bool loop;

  /// One pass, in milliseconds.
  int get durationMs => frames.fold(0, (sum, f) => sum + f.ms);

  /// Where cell [index] sits on the sheet.
  Rect sourceRect(int index) => Rect.fromLTWH(
    ((index % cols) * frameWidth).toDouble(),
    ((index ~/ cols) * frameHeight).toDouble(),
    frameWidth.toDouble(),
    frameHeight.toDouble(),
  );
}

/// A tier of a busy state: from [min] sessions on, play [anim].
@immutable
class PetTier {
  const PetTier(this.min, this.anim);

  final int min;
  final String anim;
}

/// Which way the roam animation looks.
enum PetFacing { left, right, front }

/// A pet: its art and how app states map onto it.
@immutable
class PetPack {
  const PetPack({
    required this.id,
    required this.name,
    required this.canvas,
    required this.anchorX,
    required this.baseline,
    required this.contentBox,
    required this.animations,
    required this.states,
    this.author,
    this.license,
    this.source,
    this.pixelArt = true,
    this.scale = 1,
    this.tiers = const {},
    this.minDisplay = const {},
    this.autoReturn = const {},
    this.playMs = const {},
    this.reactions = const {},
    this.roamAnim,
    this.roamFacing = PetFacing.front,
    this.sleepAfter = const Duration(seconds: 60),
    this.wakeMs,
    this.hitBoxes = const {},
    this.hitBoxByAnim = const {},
    this.idlePool = const [],
    this.idleEvery = const PetEvery(),
    this.idleContinuous = false,
    this.rotationPools = const {},
    this.transitions = const {},
    this.sequences = const {},
    this.bonus = const {},
    this.visual,
    this.visualProblem,
    this.dir,
  });

  /// Folder name under `assets/pets/`, or under the brought pets' folder
  /// (pet_library.dart).
  final String id;

  /// Where a brought pet's sheets are on disk; null for the built-in ones,
  /// which come from the app's assets.
  final String? dir;
  final String name;
  final String? author;
  final String? license;
  final String? source;

  /// Nearest-neighbour, whole-pixel scaling ([FilterQuality.none]).
  final bool pixelArt;

  /// Sheet pixels per art pixel (a large export keeps its own scale).
  final int scale;

  /// The art's canvas, in art pixels.
  final Size canvas;

  /// The foot point in art pixels: the body's centre (also the mirror axis)
  /// and the line the pet stands on.
  final double anchorX;
  final double baseline;

  /// The idle body in art pixels: the hit box and where bubbles sit.
  final Rect contentBox;
  final Map<String, PetAnimation> animations;

  /// State name → its animations ([0] is the main one, the rest variants).
  final Map<String, List<String>> states;

  /// State name → tiers, highest [PetTier.min] first.
  final Map<String, List<PetTier>> tiers;

  /// State name → shortest showing time, ms.
  final Map<String, int> minDisplay;

  /// State name → folds back after this long, ms.
  final Map<String, int> autoReturn;

  /// Animation name → how long a one-off play lasts, ms.
  final Map<String, int> playMs;

  /// Reaction name (tapLeft / tapRight / tickle / drag / annoyed / …) → its
  /// animations: one plays as written, several are picked one per play.
  final Map<String, List<String>> reactions;

  final String? roamAnim;

  /// Which way the art looks: walking the other way mirrors it; front-facing
  /// art never mirrors.
  final PetFacing roamFacing;
  final Duration sleepAfter;

  /// How long waking lasts; one pass of its animation when absent.
  final int? wakeMs;

  /// `default` / `wide` / `sleeping` hit boxes, art pixels.
  final Map<String, Rect> hitBoxes;

  /// Animation name → its hit box (from `byAnim`, `wideAnims`, `sleepingAnims`).
  final Map<String, Rect> hitBoxByAnim;

  /// Idle's rotation: each with its play time and weight.
  final List<PetIdle> idlePool;

  /// How often an idle extra plays.
  final PetEvery idleEvery;

  /// True when idle rotates through [idlePool] at each full loop boundary instead
  /// of holding a still frame between occasional extras (`idlePool.continuous`).
  final bool idleContinuous;

  /// State name → its loop-boundary rotation pool (`rotationPools`: thinking's four
  /// poses, working's two scenes). Absent in older packs.
  final Map<String, PetRotationPool> rotationPools;

  /// `"from->to"` → one-shot transition animation (`transitions`). Absent in older packs.
  final Map<String, String> transitions;

  /// State name → the one-shot animations played in order when the state is entered
  /// (`sequences`: attention's celebrate then nod). Absent in older packs.
  final Map<String, List<String>> sequences;

  /// State name → an occasional alternative (attention's extras).
  final Map<String, PetBonus> bonus;

  /// The optional `visual` block (VP §9): three layouts, clips and the
  /// display-state mapping. Null for every pack written before it.
  final PetVisual? visual;

  /// Why a `visual` block was left alone; null when there was none or it was
  /// read. A broken block never half-applies: the pack keeps the old renderer.
  final String? visualProblem;

  /// Old packs keep roaming; a pack with a `visual` block does not unless it
  /// says `roam: true` (a new character stays where it was put).
  bool get roamEnabled => visual?.roam ?? true;

  static const schema = 1;

  /// State names a transition or sequence may name (the overlay's `PetPack.STATES`).
  static const stateNames = {
    'idle',
    'thinking',
    'working',
    'juggling',
    'sweeping',
    'notification',
    'attention',
    'error',
    'carrying',
    'sleeping',
    'waking',
    'roam',
  };

  /// Asset path of the pack's folder.
  static String folder(String id) => 'assets/pets/$id';

  /// The animation for [state] at [tier]: its tier, else its first, else idle's.
  PetAnimation animFor(PetStateName state, {int tier = 0}) {
    if (tier > 0) {
      for (final t in tiers[state.name] ?? const <PetTier>[]) {
        if (tier >= t.min) return animations[t.anim]!;
      }
    }
    if (states[state.name]?.firstOrNull case final name?) return animations[name]!;
    return animations[states['idle']?.firstOrNull] ?? animations.values.first;
  }

  /// Idle's extras: [idlePool], else idle's other animations (two passes,
  /// equally likely).
  List<PetIdle> get idles {
    if (idlePool.isNotEmpty) return idlePool;
    return [
      for (final name in (states['idle'] ?? const <String>[]).skip(1))
        PetIdle(name, ms: playMs[name] ?? animations[name]!.durationMs * 2),
    ];
  }

  /// The rotation pool active for [state], or null when it has none (or its
  /// `continuous` flag is off: the pool is then left to the legacy `states` list).
  PetRotationPool? rotationOf(String state) {
    final pool = rotationPools[state];
    return pool != null && pool.continuous ? pool : null;
  }

  /// The one-shot transition animation when [from] becomes [to], or null.
  String? transitionFor(String from, String to) => from == to ? null : transitions['$from->$to'];

  /// [state]'s ordered one-shot chain (`sequences`), empty when it has none.
  List<PetAnimation> sequenceOf(String state) => [
    for (final name in sequences[state] ?? const <String>[]) animations[name]!,
  ];

  /// [state]'s occasional alternative: its `bonus`, else its other
  /// animations at one in three.
  PetBonus? bonusOf(PetStateName state) {
    if (bonus[state.name] case final b?) return b;
    // An explicit `bonus` block (even one that lists only some states) decides;
    // only a pack with none falls back to the state list's extras.
    if (bonus.isNotEmpty || state == PetStateName.idle) return null;
    final names = (states[state.name] ?? const <String>[]).skip(1).toList();
    return names.isEmpty ? null : PetBonus(names, chance: 1 / 3);
  }

  /// A state's other animations (idle's are played now and then).
  List<PetAnimation> variants(PetStateName state) => [
    for (final name in (states[state.name] ?? const <String>[]).skip(1)) animations[name]!,
  ];

  /// [key]'s fixed animation: the first variant (drag, a lone tap reaction).
  PetAnimation? reaction(String key) => animations[reactions[key]?.firstOrNull];

  /// [key]'s animation for this play: one of its variants, picked with [random].
  PetAnimation? reactionOutOf(String key, math.Random random) {
    final names = reactions[key];
    if (names == null || names.isEmpty) return null;
    return animations[names.length == 1 ? names.first : names[random.nextInt(names.length)]];
  }

  PetAnimation get roam => animations[roamAnim] ?? animFor(PetStateName.idle);

  /// How long a one-off play of [anim] lasts: its playMs, else one pass.
  int playOf(PetAnimation anim) => playMs[anim.name] ?? anim.durationMs;

  /// What a touch hits while [anim] plays, art pixels.
  Rect hitBoxFor(PetAnimation anim) => hitBoxByAnim[anim.name] ?? hitBoxes['default'] ?? contentBox;

  /// Mirror [roam] when walking right ([right]) or left.
  bool mirrorWalking({required bool right}) => switch (roamFacing) {
    PetFacing.left => right,
    PetFacing.right => !right,
    PetFacing.front => false,
  };

  /// Waking's length: wakeMs, else one pass of its animation (1.5 s without one).
  int get wakeDuration {
    if (wakeMs case final ms?) return ms;
    final anim = animations[states['waking']?.firstOrNull];
    final length = anim?.durationMs ?? 0;
    return length > 0 ? length : 1500;
  }

  /// Parses pack.json. A pack that fails its checks throws [FormatException]
  /// (a broken pack is not loaded at all).
  factory PetPack.parse(Map<String, Object?> json, {String? dir}) {
    if (json['schema'] != schema) throw const FormatException('pack.json: schema');
    final id = _string(json['id']);
    if (id == null || id.isEmpty) throw const FormatException('pack.json: id');
    final canvasJson = _map(json['canvas']);
    final w = _num(canvasJson['w']);
    final h = _num(canvasJson['h']);
    if (w == null || h == null || w <= 0 || h <= 0) throw const FormatException('pack.json: canvas');
    final scale = _num(json['scale'])?.round() ?? 1;
    if (scale <= 0) throw const FormatException('pack.json: scale');
    final anchor = _map(json['anchor']);
    final contentBox = _rect(json['contentBox']);
    if (contentBox == null) throw const FormatException('pack.json: contentBox');

    final animations = <String, PetAnimation>{};
    for (final MapEntry(:key, :value) in _map(json['animations']).entries) {
      final a = _map(value);
      final sheet = _string(a['sheet']);
      final fw = _num(a['frameW'])?.round();
      final fh = _num(a['frameH'])?.round();
      final cols = _num(a['cols'])?.round();
      final box = _rect(a['box']);
      final frames = [
        for (final f in _list(a['frames']))
          if (_map(f) case final m when _num(m['i']) != null && _num(m['ms']) != null)
            PetFrame(_num(m['i'])!.round(), _num(m['ms'])!.round()),
      ];
      if (sheet == null || fw == null || fh == null || cols == null || box == null) {
        throw FormatException('pack.json: animation $key');
      }
      if (fw <= 0 || fh <= 0 || cols <= 0 || frames.isEmpty || frames.any((f) => f.i < 0 || f.ms <= 0)) {
        throw FormatException('pack.json: frames of $key');
      }
      animations[key] = PetAnimation(
        name: key,
        sheet: sheet,
        frameWidth: fw,
        frameHeight: fh,
        cols: cols,
        box: box,
        frames: frames,
        loop: a['loop'] != false,
      );
    }
    if (animations.isEmpty) throw const FormatException('pack.json: animations');

    // Optional: an old pack has none, a new one carries its three layouts
    // and clips here. A broken block is kept as a problem string, never as a
    // half-applied layout.
    final visualParse = PetVisual.parse(json['visual'], animations: animations.keys.toSet());

    String known(Object? name, String where) {
      if (name is String && animations.containsKey(name)) return name;
      throw FormatException('pack.json: $where → $name');
    }

    /// Reaction name → its animations. `tickle2`, `tickle3`… (a number after
    /// a plain name this map already has) are further alternatives: older apps
    /// read only the plain name and ignore the rest, so a shared pack still
    /// works there while this one picks among all of them.
    Map<String, List<String>> reactionMap(Object? raw) {
      final map = <String, List<String>>{};
      for (final MapEntry(:key, :value) in _map(raw).entries) {
        final names = [
          for (final name in value is List ? value : [value]) known(name, 'reactions.$key'),
        ];
        if (names.isNotEmpty) map[key] = names;
      }
      for (final key in map.keys.toList()) {
        final match = RegExp(r'^(.*?)(\d+)$').firstMatch(key);
        final base = match?.group(1);
        // From 2 on: `tickle` is the first, `tickle2` the second.
        if (base == null || !map.containsKey(base) || int.parse(match!.group(2)!) < 2) continue;
        final extra = map.remove(key)!;
        map.update(base, (names) => [...names, ...extra]);
      }
      return map;
    }

    final states = <String, List<String>>{
      for (final MapEntry(:key, :value) in _map(json['states']).entries)
        key: [for (final name in _list(value)) known(name, 'states.$key')],
    }..removeWhere((_, v) => v.isEmpty);
    if (!states.containsKey('idle')) throw const FormatException('pack.json: states.idle');

    final tiers = <String, List<PetTier>>{
      for (final MapEntry(:key, :value) in _map(json['tiers']).entries)
        key: [
          for (final t in _list(value))
            PetTier((_num(_map(t)['min']) ?? 1).round(), known(_map(t)['anim'], 'tiers.$key')),
        ]..sort((a, b) => b.min.compareTo(a.min)),
    }..removeWhere((_, v) => v.isEmpty);

    final timings = _map(json['timings']);
    Map<String, int> ms(Object? raw) => {
      for (final MapEntry(:key, :value) in _map(raw).entries)
        if (_num(value) case final v? when v > 0) key: v.round(),
    };
    final roam = _map(json['roam']);
    final sleep = _map(json['sleep']);
    final hits = _map(json['hitBoxes']);
    final hitBoxes = <String, Rect>{
      for (final k in const ['default', 'wide', 'sleeping']) k: ?_rect(hits[k]),
    };
    final hitBoxByAnim = <String, Rect>{
      for (final name in _list(hits['wideAnims']).whereType<String>()) name: ?hitBoxes['wide'],
      for (final name in _list(hits['sleepingAnims']).whereType<String>()) name: ?hitBoxes['sleeping'],
      for (final MapEntry(:key, :value) in _map(hits['byAnim']).entries) key: ?_rect(value),
    };
    final pool = json['idlePool'];
    final poolMap = _map(pool);
    final idlePool = [
      for (final item in pool is List ? pool : _list(poolMap['anims']))
        if (_map(item) case final m)
          PetIdle(
            known(m['anim'], 'idlePool'),
            ms: (_num(m['ms']) ?? 0).round(),
            weight: (_num(m['weight']) ?? 1).clamp(0, 1000).toDouble(),
          ),
    ];
    final every = _map(poolMap['everyMs']);
    final idleContinuous = poolMap['continuous'] == true;

    // Optional V3 extensions: rotation pools, state transitions and one-shot
    // sequences. Every reference must name an animation the pack has; a looping
    // rotation entry and a one-shot transition/sequence are enforced here so
    // Dart and Kotlin refuse the same broken packs.
    if (json.containsKey('rotationPools') && json['rotationPools'] is! Map) {
      throw const FormatException('pack.json: rotationPools');
    }
    final rotationPools = <String, PetRotationPool>{};
    for (final MapEntry(:key, :value) in _map(json['rotationPools']).entries) {
      final m = _map(value);
      final items = <PetRotationItem>[];
      for (final item in _list(m['anims'])) {
        final im = _map(item);
        final name = known(im['anim'], 'rotationPools.$key');
        final weight = _num(im['weight']) ?? 1;
        if (weight < 1 || weight != weight.roundToDouble()) {
          throw FormatException('pack.json: rotationPools.$key weight');
        }
        if (!animations[name]!.loop) throw FormatException('pack.json: rotationPools.$key → $name is not a loop');
        items.add(PetRotationItem(name, weight: weight));
      }
      if (items.isEmpty) throw FormatException('pack.json: rotationPools.$key');
      final handoff = m['handoff'] == null ? 'loop_boundary' : _string(m['handoff']);
      if (handoff != 'loop_boundary') throw FormatException('pack.json: rotationPools.$key handoff');
      if (m['continuous'] != null && m['continuous'] is! bool) {
        throw FormatException('pack.json: rotationPools.$key continuous');
      }
      if (m['avoidImmediateRepeat'] != null && m['avoidImmediateRepeat'] is! bool) {
        throw FormatException('pack.json: rotationPools.$key avoidImmediateRepeat');
      }
      rotationPools[key] = PetRotationPool(
        anims: items,
        continuous: m['continuous'] != false,
        handoff: handoff!,
        avoidImmediateRepeat: m['avoidImmediateRepeat'] != false,
      );
    }
    if (json.containsKey('transitions') && json['transitions'] is! Map) {
      throw const FormatException('pack.json: transitions');
    }
    final transitions = <String, String>{};
    for (final MapEntry(:key, :value) in _map(json['transitions']).entries) {
      final parts = key.split('->');
      if (parts.length != 2 ||
          !PetPack.stateNames.contains(parts[0]) ||
          !PetPack.stateNames.contains(parts[1]) ||
          parts[0] == parts[1]) {
        throw FormatException('pack.json: transitions.$key');
      }
      final anim = known(value, 'transitions.$key');
      if (animations[anim]!.loop) throw FormatException('pack.json: transitions.$key is not a one-shot');
      transitions[key] = anim;
    }
    if (json.containsKey('sequences') && json['sequences'] is! Map) {
      throw const FormatException('pack.json: sequences');
    }
    final sequences = <String, List<String>>{};
    for (final MapEntry(:key, :value) in _map(json['sequences']).entries) {
      if (!PetPack.stateNames.contains(key) || value is! List) throw FormatException('pack.json: sequences.$key');
      final names = <String>[];
      for (final raw in value) {
        final name = known(raw, 'sequences.$key');
        if (animations[name]!.loop) throw FormatException('pack.json: sequences.$key → $name is not a one-shot');
        names.add(name);
      }
      if (names.isEmpty) throw FormatException('pack.json: sequences.$key');
      sequences[key] = names;
    }

    final bonus = <String, PetBonus>{
      for (final MapEntry(:key, :value) in _map(json['bonus']).entries)
        key: PetBonus([
          for (final name in _list(_map(value)['anims'])) known(name, 'bonus.$key'),
        ], chance: (_num(_map(value)['chance']) ?? 0).clamp(0, 1).toDouble()),
    }..removeWhere((_, b) => b.anims.isEmpty || b.chance <= 0);
    final faces = _string(roam['faces']) ?? _string(roam['facing']);

    return PetPack(
      id: id,
      name: _string(json['name']) ?? id,
      author: _string(json['author']),
      license: _string(json['license']),
      source: _string(json['source']),
      pixelArt: json['pixelArt'] != false,
      scale: scale,
      canvas: Size(w, h),
      anchorX: _num(anchor['x']) ?? w / 2,
      baseline: _num(anchor['baseline']) ?? h,
      contentBox: contentBox,
      animations: animations,
      states: states,
      tiers: tiers,
      minDisplay: ms(timings['minDisplay']),
      autoReturn: ms(timings['autoReturn']),
      playMs: ms(timings['playMs']),
      reactions: reactionMap(json['reactions']),
      roamAnim: roam['anim'] == null ? null : known(roam['anim'], 'roam'),
      // An explicit `flip: false` keeps front-facing art unmirrored.
      roamFacing: roam['flip'] == false ? PetFacing.front : PetFacing.values.asNameMap()[faces] ?? PetFacing.front,
      sleepAfter: Duration(milliseconds: (_num(sleep['afterMs']) ?? 60000).round()),
      wakeMs: _num(timings['wakeMs'])?.round(),
      hitBoxes: hitBoxes,
      hitBoxByAnim: hitBoxByAnim,
      idlePool: idlePool,
      idleEvery: PetEvery(
        mean: (_num(every['mean']) ?? 120000).round(),
        min: (_num(every['min']) ?? 45000).round(),
        max: (_num(every['max']) ?? 300000).round(),
      ),
      idleContinuous: idleContinuous,
      rotationPools: rotationPools,
      transitions: transitions,
      sequences: sequences,
      bonus: bonus,
      visual: visualParse.visual,
      visualProblem: visualParse.problem,
      dir: dir,
    );
  }

  /// Reads `assets/pets/<id>/pack.json` from [bundle].
  static Future<PetPack> load(String id, [AssetBundle? bundle]) async {
    final raw = await (bundle ?? rootBundle).loadString('${folder(id)}/pack.json');
    final json = jsonDecode(raw);
    if (json is! Map<String, Object?>) throw const FormatException('pack.json');
    return PetPack.parse(json);
  }

  static String? _string(Object? v) => v is String ? v : null;
  static double? _num(Object? v) {
    if (v is! num) return null;
    final number = v.toDouble();
    if (!number.isFinite) throw const FormatException('pack.json: non-finite number');
    return number;
  }

  static Map<String, Object?> _map(Object? v) =>
      v is Map ? {for (final MapEntry(:key, :value) in v.entries) '$key': value} : const {};
  static List<Object?> _list(Object? v) => v is List ? v : const [];
  static Rect? _rect(Object? v) {
    final m = _map(v);
    final x = _num(m['x']), y = _num(m['y']), w = _num(m['w']), h = _num(m['h']);
    if (x == null || y == null || w == null || h == null || w <= 0 || h <= 0) return null;
    return Rect.fromLTWH(x, y, w, h);
  }
}

/// One entry of idle's rotation.
@immutable
class PetIdle {
  const PetIdle(this.anim, {required this.ms, this.weight = 1});

  final String anim;

  /// How long it plays when picked, ms (0: one pass).
  final int ms;
  final double weight;
}

/// One entry of a rotation pool: [anim] at [weight].
@immutable
class PetRotationItem {
  const PetRotationItem(this.anim, {this.weight = 1});

  final String anim;
  final double weight;
}

/// A state's loop-boundary rotation (`rotationPools`): each animation plays one
/// full loop, then the next is handed over at the shared neutral pose.
@immutable
class PetRotationPool {
  const PetRotationPool({
    required this.anims,
    this.continuous = true,
    this.handoff = 'loop_boundary',
    this.avoidImmediateRepeat = true,
  });

  final List<PetRotationItem> anims;

  /// False: the pool is not run; the state keeps its legacy `states` list.
  final bool continuous;

  /// Only `loop_boundary` is supported (never an alpha crossfade).
  final String handoff;

  /// Never pick the animation that just finished when another one is in the pool.
  final bool avoidImmediateRepeat;

  /// One weighted pick ([last] is what just played, when [avoidImmediateRepeat]).
  PetRotationItem pick(String? last, math.Random random) {
    final candidates = avoidImmediateRepeat ? anims.where((e) => e.anim != last).toList() : anims.toList();
    final pool = candidates.isEmpty ? anims : candidates;
    final total = pool.fold<double>(0, (sum, e) => sum + e.weight);
    if (total <= 0) return pool.last;
    var r = random.nextDouble() * total;
    for (final item in pool) {
      r -= item.weight;
      if (r < 0) return item;
    }
    return pool.last;
  }
}

/// An occasional alternative for a state (`bonus`): [anims] at [chance].
@immutable
class PetBonus {
  const PetBonus(this.anims, {required this.chance});

  final List<String> anims;
  final double chance;
}

/// A random interval: [min] plus an exponential wait averaging [mean] − [min],
/// capped at [max] (ms).
@immutable
class PetEvery {
  const PetEvery({this.mean = 120000, this.min = 45000, this.max = 300000});

  final int mean;
  final int min;
  final int max;

  /// One draw, from a uniform [u] in [0, 1).
  Duration draw(double u) {
    final extra = -(mean - min) * math.log(1 - u.clamp(0.0, 0.999999));
    return Duration(milliseconds: math.min(max, min + extra.round()));
  }
}
