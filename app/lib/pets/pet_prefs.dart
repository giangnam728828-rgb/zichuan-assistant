// 宠物设置 (docs/design/pets.md §2.1, §7), kept in SharedPreferences like the
// other appearance settings: which pet (or none), its size, quiet mode, where
// it stands, and 「藏起来 1 小时」. The overlay keeps its own switches natively.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../performance/performance_state.dart';
import 'pet_library.dart';
import 'pet_state.dart';

/// 知川双子：用户确认形象 v1.1 的双角色内置包（assets/pets/zichuan-duo/，
/// 由 tool/make_zichuan_duo_pack.py 从 assets/mascot/animation/ 生成）。
/// 上游鲸鱼美术仍按许可排除；导入包不受影响。
const builtInPets = <String>['zichuan-duo'];

/// The dual companion ships as the default; 「不显示」 remains an explicit choice.
const defaultPetId = 'zichuan-duo';

/// Explicit choice for the existing Android overlay. Pixel remains the default.
enum PetOverlayRenderer {
  pixel,
  companion;

  static PetOverlayRenderer fromName(String? value) => values.asNameMap()[value] ?? pixel;
}

/// 「取景」 for the companion in the overlay, as the stage reads `floatZoom`
/// and `floatY` (app/assets/companion/stage.js): her model stands 2 tall
/// around 0, the camera looks at `y` and magnifies by `zoom`.
enum PetOverlayFraming {
  /// The whole of her, with a little room around ([PetPrefs]' defaults).
  full(zoom: 0.9, y: 0),

  /// Twice as close and looking half-way up: her upper half fills what the
  /// whole of her did. A first guess from the numbers above, not tuned on a phone.
  half(zoom: 1.8, y: 0.5);

  const PetOverlayFraming({required this.zoom, required this.y});

  final double zoom;
  final double y;

  /// The preset [prefs] holds; anything else (set some other way) reads as [full].
  static PetOverlayFraming of(PetPrefs prefs) =>
      prefs.floatZoom == half.zoom && prefs.floatY == half.y ? half : full;
}

/// 「随机互动频率」: scales the pack's own idle interval (方案 §4.2/§9).
/// The pack stays the source of the base rhythm; this only stretches or
/// compresses it, so a calm phone and a lively one share the same art.
enum PetIdlePace {
  /// 少：间隔 ×2，最长到 5 分钟。
  calm(2.0),

  /// 标准：包自己的间隔（双子 45–150s）。
  normal(1.0),

  /// 多：间隔 ×0.6，最短不低于 20s。
  lively(0.6);

  const PetIdlePace(this.scale);

  final double scale;

  static PetIdlePace fromName(String? value) => values.asNameMap()[value] ?? normal;
}

@immutable
class PetPrefs {
  const PetPrefs({
    this.packId = defaultPetId,
    this.packExplicit = true,
    // 知川双子是宽幅双人画布：medium（30dp 高）下整对只有 ~47dp 宽，
    // 存在感太弱。新装默认 large；已保存的选择不受影响。
    this.size = PetSize.large,
    this.customHeight = 30,
    this.quiet = false,
    this.wander = true,
    this.playful = true,
    this.affection = true,
    this.idlePace = PetIdlePace.normal,
    this.position = defaultPosition,
    this.hiddenUntil,
    this.overlayRenderer = PetOverlayRenderer.pixel,
    this.floatZoom = 0.9,
    this.floatY = 0,
    this.loaded = false,
  });

  /// Where a new pet stands: a quarter along its perch, clear of the
  /// jump-to-bottom key on the right.
  static const defaultPosition = 0.25;

  /// The chosen pet, or [noPetId] (「不显示」).
  final String packId;
  final bool packExplicit;
  final PetSize size;

  /// 自定义's body height, dp, within [PetSize.customMin]–[PetSize.customMax].
  /// Kept while a preset is chosen, so going back to 自定义 finds it again.
  final double customHeight;

  /// The body height to draw at, dp.
  double get bodyHeight => size == PetSize.custom ? customHeight : size.bodyHeight;

  /// 「安静模式」: moves only, no bubbles.
  final bool quiet;

  /// 「允许自由走动」: idle strolls along the perch (方案 §9 互动设置).
  final bool wander;

  /// 「允许随机互动」: the pack's idle extras (chat, stretch, …) play at all.
  final bool playful;

  /// 「允许亲密动作」: idle extras the pack marks `intimate` (hug, kiss) join
  /// the pool. Off keeps them out; a deliberate tickle still works.
  final bool affection;

  /// 「随机互动频率」: scales the pack's idle interval.
  final PetIdlePace idlePace;

  /// Where its foot stands along its perch, as a share of the perch's width.
  final double position;

  /// 「藏起来 1 小时」 until then.
  final DateTime? hiddenUntil;
  final PetOverlayRenderer overlayRenderer;
  final double floatZoom;
  final double floatY;
  final bool loaded;

  bool get enabled => packId != noPetId;

  bool hiddenAt(DateTime now) => hiddenUntil != null && hiddenUntil!.isAfter(now);

  PetPrefs copyWith({
    String? packId,
    bool? packExplicit,
    PetSize? size,
    double? customHeight,
    bool? quiet,
    bool? wander,
    bool? playful,
    bool? affection,
    PetIdlePace? idlePace,
    double? position,
    DateTime? hiddenUntil,
    bool clearHidden = false,
    PetOverlayRenderer? overlayRenderer,
    double? floatZoom,
    double? floatY,
    bool? loaded,
  }) => PetPrefs(
    packId: packId ?? this.packId,
    packExplicit: packExplicit ?? this.packExplicit,
    size: size ?? this.size,
    customHeight: customHeight ?? this.customHeight,
    quiet: quiet ?? this.quiet,
    wander: wander ?? this.wander,
    playful: playful ?? this.playful,
    affection: affection ?? this.affection,
    idlePace: idlePace ?? this.idlePace,
    position: position ?? this.position,
    hiddenUntil: clearHidden ? null : (hiddenUntil ?? this.hiddenUntil),
    overlayRenderer: overlayRenderer ?? this.overlayRenderer,
    floatZoom: floatZoom ?? this.floatZoom,
    floatY: floatY ?? this.floatY,
    loaded: loaded ?? this.loaded,
  );

  @override
  bool operator ==(Object other) =>
      other is PetPrefs &&
      other.packId == packId &&
      other.packExplicit == packExplicit &&
      other.size == size &&
      other.customHeight == customHeight &&
      other.quiet == quiet &&
      other.wander == wander &&
      other.playful == playful &&
      other.affection == affection &&
      other.idlePace == idlePace &&
      other.position == position &&
      other.hiddenUntil == hiddenUntil &&
      other.overlayRenderer == overlayRenderer &&
      other.floatZoom == floatZoom &&
      other.floatY == floatY &&
      other.loaded == loaded;

  @override
  int get hashCode => Object.hashAll([packId, packExplicit, size, customHeight, quiet, wander, playful,
      affection, idlePace, position, hiddenUntil, overlayRenderer, floatZoom, floatY, loaded]);
}

class PetPrefsController extends Notifier<PetPrefs> {
  static const keys = (
    pack: 'pet.pack',
    size: 'pet.size',
    customHeight: 'pet.custom_height',
    quiet: 'pet.quiet',
    wander: 'pet.wander',
    playful: 'pet.playful',
    affection: 'pet.affection',
    idlePace: 'pet.idle_pace',
    position: 'pet.position',
    hidden: 'pet.hidden_until',
    renderer: 'pet.overlay_renderer',
    framing: 'pet.overlay_framing',
  );

  late Future<void> _loaded;

  @override
  PetPrefs build() {
    ref.listen(performanceDefaultsProvider.select((p) => p.petEnabled), (_, next) {
      if (!state.packExplicit) state = state.copyWith(packId: next ? defaultPetId : noPetId);
    });
    _loaded = _load();
    return const PetPrefs(packExplicit: false);
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      await performanceReady(ref);
      if (!ref.mounted) return;
      final storedPack = prefs.getString(keys.pack);
      // Earlier versions bundled two upstream mascots. Retire their saved
      // selections during upgrade; imported user packs remain untouched.
      final legacyBundledPack = storedPack == 'deepy-whale' || storedPack == 'whale-girl';
      final pack = legacyBundledPack ? noPetId : storedPack;
      if (legacyBundledPack) await prefs.setString(keys.pack, noPetId);
      // A brought pet stays chosen; removing it here picks the default
      // (UserPetsController.remove).
      final explicit = pack == noPetId || builtInPets.contains(pack) || (pack != null && isUserPet(pack));
      final hidden = prefs.getInt(keys.hidden);
      var zoom = 0.9, y = 0.0;
      try {
        final framing = jsonDecode(prefs.getString(keys.framing) ?? '{}');
        if (framing is Map) {
          final z = framing['zoom'], offset = framing['y'];
          if (z is num && z.isFinite && z > 0 && z <= 4) zoom = z.toDouble();
          if (offset is num && offset.isFinite && offset >= -1 && offset <= 1) y = offset.toDouble();
        }
      } on FormatException {
        // A corrupt framing preference cannot change the renderer default.
      }
      state = PetPrefs(
        packId: explicit
            ? pack!
            : ref.read(performanceDefaultsProvider).petEnabled
            ? defaultPetId
            : noPetId,
        packExplicit: explicit,
        size: PetSize.fromName(prefs.getString(keys.size) ?? PetSize.large.name),
        customHeight: _customHeight(prefs.getDouble(keys.customHeight)),
        quiet: prefs.getBool(keys.quiet) ?? false,
        wander: prefs.getBool(keys.wander) ?? true,
        playful: prefs.getBool(keys.playful) ?? true,
        affection: prefs.getBool(keys.affection) ?? true,
        idlePace: PetIdlePace.fromName(prefs.getString(keys.idlePace)),
        position: (prefs.getDouble(keys.position) ?? PetPrefs.defaultPosition).clamp(0.0, 1.0),
        hiddenUntil: hidden == null ? null : DateTime.fromMillisecondsSinceEpoch(hidden),
        overlayRenderer: PetOverlayRenderer.fromName(prefs.getString(keys.renderer)),
        floatZoom: zoom,
        floatY: y,
        loaded: true,
      );
    } catch (_) {
      // No preferences backend (tests): defaults.
      if (ref.mounted) state = state.copyWith(loaded: true);
    }
  }

  /// Applies once the stored values are in, so a late load can't undo a change.
  Future<void> _save(PetPrefs Function(PetPrefs) apply, Future<void> Function(SharedPreferences) write) async {
    await _loaded;
    if (!ref.mounted) return;
    state = apply(state);
    try {
      await write(await SharedPreferences.getInstance());
    } catch (_) {
      // Kept for this run only.
    }
  }

  /// A pet, or [noPetId]. Choosing one also brings a hidden pet back.
  Future<void> setPack(String id) =>
      _save((s) => s.copyWith(packId: id, packExplicit: true, clearHidden: true), (p) async {
        await p.setString(keys.pack, id);
        await p.remove(keys.hidden);
      });

  /// The pet changed for the person, not by them (theirs is being removed):
  /// unlike [setPack], 「藏起来 1 小时」 stays as it was.
  Future<void> replacePack(String id) =>
      _save((s) => s.copyWith(packId: id, packExplicit: true), (p) => p.setString(keys.pack, id));

  /// First run's 「桌宠与悬浮窗」 was picked: the default pet, unless a pet
  /// (or 「不显示」) was chosen already. Without it a light phone, whose
  /// default is no pet, would turn on 「App 外显示」 with nothing to show.
  Future<void> adoptDefault() async {
    await _loaded;
    if (!ref.mounted || state.packExplicit) return;
    await setPack(defaultPetId);
  }

  Future<void> setSize(PetSize v) => _save((s) => s.copyWith(size: v), (p) => p.setString(keys.size, v.name));

  /// 自定义's height, dp; clamped to its range.
  Future<void> setCustomHeight(double dp) {
    final h = _customHeight(dp);
    return _save((s) => s.copyWith(customHeight: h), (p) => p.setDouble(keys.customHeight, h));
  }

  static double _customHeight(double? dp) =>
      dp == null || !dp.isFinite ? 30 : dp.clamp(PetSize.customMin, PetSize.customMax).toDouble();
  Future<void> setQuiet(bool v) => _save((s) => s.copyWith(quiet: v), (p) => p.setBool(keys.quiet, v));
  Future<void> setWander(bool v) => _save((s) => s.copyWith(wander: v), (p) => p.setBool(keys.wander, v));
  Future<void> setPlayful(bool v) => _save((s) => s.copyWith(playful: v), (p) => p.setBool(keys.playful, v));
  Future<void> setAffection(bool v) => _save((s) => s.copyWith(affection: v), (p) => p.setBool(keys.affection, v));
  Future<void> setIdlePace(PetIdlePace v) =>
      _save((s) => s.copyWith(idlePace: v), (p) => p.setString(keys.idlePace, v.name));
  Future<void> setOverlayRenderer(PetOverlayRenderer value) =>
      _save((s) => s.copyWith(overlayRenderer: value), (p) => p.setString(keys.renderer, value.name));

  /// Model-relative framing, kept together in one preference. The default is
  /// full-body; it does not inherit the room's camera or gestures.
  Future<void> setOverlayFraming({required double zoom, required double y}) {
    if (!zoom.isFinite || zoom <= 0 || zoom > 4 || !y.isFinite || y < -1 || y > 1) {
      throw ArgumentError('Invalid companion framing');
    }
    return _save((s) => s.copyWith(floatZoom: zoom, floatY: y),
        (p) => p.setString(keys.framing, jsonEncode({'zoom': zoom, 'y': y})));
  }
  Future<void> setPosition(double v) {
    final x = v.clamp(0.0, 1.0);
    return _save((s) => s.copyWith(position: x), (p) => p.setDouble(keys.position, x));
  }

  /// 「藏起来 1 小时」.
  Future<void> hideUntil(DateTime until) =>
      _save((s) => s.copyWith(hiddenUntil: until), (p) => p.setInt(keys.hidden, until.millisecondsSinceEpoch));

  Future<void> unhide() => _save((s) => s.copyWith(clearHidden: true), (p) => p.remove(keys.hidden));
}

final petPrefsProvider = NotifierProvider<PetPrefsController, PetPrefs>(PetPrefsController.new);
