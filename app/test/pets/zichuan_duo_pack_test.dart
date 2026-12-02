// 知川双子内置包（A1）：pack.json 与生成清单一致、图集真实透明、
// 状态映射齐全、随机互动低频受限，且精灵能正常播放/暂停/恢复。
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/pets/mascot_asset_catalog.dart';
import 'package:dsh_app/pets/pet_library.dart' show isUserPet;
import 'package:dsh_app/pets/pet_pack.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_sheets.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/ui/pets/pet_sprite.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support.dart';

Map<String, Object?> _json() =>
    jsonDecode(File('assets/pets/zichuan-duo/pack.json').readAsStringSync()) as Map<String, Object?>;

/// PNG IHDR: width/height at bytes 16..23, big-endian.
(int, int) _pngSize(File f) {
  final b = f.readAsBytesSync();
  int u32(int o) => (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
  return (u32(16), u32(20));
}

void main() {
  final duo = diskPack('zichuan-duo');

  group('内置注册', () {
    test('zichuan-duo 是内置默认包', () {
      expect(builtInPets, contains('zichuan-duo'));
      expect(defaultPetId, 'zichuan-duo');
      expect(isUserPet('zichuan-duo'), isFalse);
    });
  });

  group('pack.json', () {
    test('身份、画布与脚线', () {
      expect(duo.id, 'zichuan-duo');
      expect(duo.name, '知川双子');
      expect(duo.pixelArt, isFalse, reason: '高质量 2D 动漫，不是像素风');
      expect(duo.scale, 1);
      expect(duo.canvas, const Size(512, 341));
      expect(duo.baseline, 341);
      expect(duo.contentBox.width, greaterThan(0));
      expect(duo.contentBox.height, greaterThan(0));
      expect(duo.contentBox.right, lessThanOrEqualTo(512));
      expect(duo.contentBox.bottom, lessThanOrEqualTo(341));
    });

    test('状态映射齐全：待机/思考/工作/完成/出错/询问/睡眠', () {
      expect(duo.animFor(PetStateName.idle).name, 'idle');
      expect(duo.animFor(PetStateName.thinking).name, 'think');
      expect(duo.animFor(PetStateName.working).name, 'work');
      expect(duo.animFor(PetStateName.juggling).name, 'work');
      expect(duo.animFor(PetStateName.attention).name, 'cheer');
      expect(duo.animFor(PetStateName.error).name, 'confused');
      expect(duo.animFor(PetStateName.notification).name, 'ask');
      expect(duo.animFor(PetStateName.sleeping).name, 'sleep');
      // 未写的状态回落 idle 主动画。
      expect(duo.animFor(PetStateName.sweeping).name, 'idle');
    });

    test('每段动画帧号合法、时长为正、box 在画布内', () {
      final dragName = duo.reaction('drag')?.name;
      for (final anim in duo.animations.values) {
        expect(anim.frames, isNotEmpty, reason: anim.name);
        for (final f in anim.frames) {
          expect(f.i, inInclusiveRange(0, 8), reason: '${anim.name} frame ${f.i}');
          expect(f.ms, greaterThanOrEqualTo(1), reason: anim.name);
        }
        expect(anim.box.left, greaterThanOrEqualTo(0), reason: anim.name);
        expect(anim.box.right, lessThanOrEqualTo(512), reason: anim.name);
        if (anim.name == dragName) {
          // 拎起姿势故意上移出画布：held 窗口向上长出容纳它
          // （与 Kotlin PetFramesTest.everyDragPixelIsInsideTheHeldFrame 同一契约）。
          expect(anim.box.top, lessThan(0), reason: anim.name);
          expect(anim.box.bottom, lessThanOrEqualTo(341), reason: anim.name);
        } else {
          expect(anim.box.top, greaterThanOrEqualTo(0), reason: anim.name);
          expect(anim.box.bottom, lessThanOrEqualTo(341), reason: anim.name);
        }
      }
    });

    test('图集文件齐全、尺寸合规、无未引用图集', () {
      final json = _json();
      final anims = json['animations']! as Map<String, Object?>;
      final used = <String>{};
      for (final a in anims.values) {
        final m = a! as Map<String, Object?>;
        final sheet = m['sheet']! as String;
        used.add(sheet);
        final f = File('assets/pets/zichuan-duo/$sheet');
        expect(f.existsSync(), isTrue, reason: sheet);
        final (w, h) = _pngSize(f);
        expect(w, lessThanOrEqualTo(4096), reason: sheet);
        expect(h, lessThanOrEqualTo(4096), reason: sheet);
        expect(w * h * 4, lessThanOrEqualTo(16 * 1024 * 1024), reason: sheet);
        expect(f.lengthSync(), lessThanOrEqualTo(8 * 1024 * 1024), reason: sheet);
        expect(w, (m['frameW']! as int) * (m['cols']! as int), reason: sheet);
      }
      final onDisk = Directory('assets/pets/zichuan-duo')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.png'))
          .map((f) => f.uri.pathSegments.last)
          .toSet();
      expect(onDisk.difference(used), isEmpty, reason: '每张图集都应被动画引用');
    });

    test('运行时图集含真实透明像素（逐像素核验 idle 图集）', () {
      final decoded = img.decodePng(File('assets/pets/zichuan-duo/src-04.png').readAsBytesSync())!;
      var sawTransparent = false;
      for (final px in decoded) {
        if (px.a < 255) {
          sawTransparent = true;
          break;
        }
      }
      expect(sawTransparent, isTrue, reason: '透明悬浮窗前提：真实 alpha，不是透明索引');
    });

    test('随机双人互动：45–150s 间隔，拥抱/轻吻低频', () {
      final json = _json();
      final pool = json['idlePool']! as Map<String, Object?>;
      final every = pool['everyMs']! as Map<String, Object?>;
      expect(every['min'], 45000);
      expect(every['max'], 150000);
      expect(every['mean'], inInclusiveRange(45000, 150000));
      final anims = (pool['anims']! as List).cast<Map<String, Object?>>();
      final weight = {for (final a in anims) a['anim']! as String: a['weight']! as int};
      expect(weight.keys, containsAll(['pair-hug', 'pair-kiss']));
      final maxOther = weight.entries
          .where((e) => e.key != 'pair-hug' && e.key != 'pair-kiss')
          .map((e) => e.value)
          .fold<int>(0, (a, b) => a > b ? a : b);
      expect(weight['pair-hug'], lessThanOrEqualTo(maxOther));
      expect(weight['pair-kiss'], lessThanOrEqualTo(weight['pair-hug']!));
      for (final a in anims) {
        expect(duo.animations.containsKey(a['anim']), isTrue, reason: '${a['anim']} 必须存在');
      }
    });

    test('游走与触摸反应都指向存在的动画', () {
      final json = _json();
      final roam = json['roam']! as Map<String, Object?>;
      expect(duo.animations.containsKey(roam['anim']), isTrue);
      final reactions = json['reactions']! as Map<String, Object?>;
      for (final key in ['tapLeft', 'tapRight', 'tickle', 'drag']) {
        expect(duo.animations.containsKey(reactions[key]), isTrue, reason: key);
      }
    });
  });

  group('素材清单（MascotAssetCatalog）', () {
    test('10 个源、8 个运行时；02/03 不透明且仅参考', () {
      expect(mascotAssetCatalog.length, 10);
      expect(mascotAssetCatalog.where((e) => e.runtime).length, 8);
      for (final e in mascotAssetCatalog) {
        expect(e.frames, 9);
        expect(e.loop, isTrue);
        expect(File(e.source).existsSync(), isTrue, reason: e.source);
        if (e.id == '02' || e.id == '03') {
          expect(e.hasTransparency, isFalse, reason: '不透明 GIF 不得进透明悬浮窗');
          expect(e.runtime, isFalse);
        } else {
          expect(e.hasTransparency, isTrue, reason: e.id);
          expect(e.runtime, isTrue);
        }
      }
    });

    test('清单与 pack.json 的帧几何一致', () {
      final json = _json();
      final anims = json['animations']! as Map<String, Object?>;
      final bySheet = {
        for (final e in mascotAssetCatalog.where((e) => e.runtime)) 'src-${e.id}.png': e,
      };
      for (final a in anims.values) {
        final m = a! as Map<String, Object?>;
        final e = bySheet[m['sheet']]!;
        expect(m['frameW'], e.frameW);
        expect(m['frameH'], e.frameH);
        for (final f in (m['frames']! as List).cast<Map<String, Object?>>()) {
          expect(f['i'], lessThan(e.frames));
        }
      }
    });
  });

  group('播放', () {
    tearDown(PetSheets.instance.clear);

    testWidgets('idle 播放、暂停、恢复', (tester) async {
      final source = duo.animFor(PetStateName.idle);
      // 长标称帧：假时间驱动 Timer，不依赖真实 Stopwatch（同 pet_sprite_pause_test）。
      final anim = PetAnimation(
        name: 'duo-idle-test',
        sheet: source.sheet,
        frameWidth: source.frameWidth,
        frameHeight: source.frameHeight,
        cols: source.cols,
        box: source.box,
        frames: [for (final f in source.frames) PetFrame(f.i, const Duration(minutes: 1).inMilliseconds)],
        loop: true,
      );
      await warmSheets(tester, duo, [anim]);
      Future<void> show({bool paused = false}) => tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Center(
                  child: PetSprite(pack: duo, anim: anim, scale: 0.1, paused: paused),
                ),
              ),
            ),
          );
      await show();
      await tester.pump(const Duration(minutes: 1));
      final state = tester.state<PetSpriteState>(find.byType(PetSprite));
      expect(state.frame, 1);
      await show(paused: true);
      await tester.pump(const Duration(minutes: 4));
      expect(state.frame, 1, reason: '暂停必须停帧');
      await show();
      await tester.pump(const Duration(minutes: 1));
      expect(state.frame, 2, reason: '恢复后继续播放');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}