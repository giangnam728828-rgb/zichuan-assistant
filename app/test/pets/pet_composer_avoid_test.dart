// PET-CHAT-UX-1 step 2：插件行三个真实交互面必须进入同一份禁区数据，
// 并由舞台控制器原样传给唯一 MascotViewport；A/B 的绘制矩形、可见矩形、
// 命中矩形都不得与它们（以及 Composer）相交。

import 'package:dsh_app/pets/expression/expression_manifest.dart';
import 'package:dsh_app/pets/expression/expression_providers.dart';
import 'package:dsh_app/pets/mascot/mascot_ids.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/plugins/native/native_model.dart';
import 'package:dsh_app/plugins/native/native_state.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/plugins/native/composer_capsules.dart';
import 'package:dsh_app/ui/plugins/native/composer_strip.dart';
import 'package:dsh_app/ui/plugins/native/native_composer_bar.dart';
import 'package:dsh_app/ui/pets/pet_expression_stage.dart';
import 'package:dsh_app/ui/pets/pet_perch.dart';
import 'package:dsh_app/ui/pets/pet_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'expression_fixture.dart';
import 'support.dart';

void main() {
  testWidgets('插件行左/中/右三个控件都登记为禁区，viewport 原样收到；A/B 不压控件', (tester) async {
    usePhoneView(tester);
    final clock = TestClock();
    final duo = diskPack('zichuan-duo');
    final m = testManifest();
    await warmSheets(tester, duo, [duo.animFor(PetStateName.idle)]);
    await tester.pumpWidget(
      testApp(
        DefaultAssetBundle(
          bundle: ExpressionTestBundle.forManifest(m),
          child: const _PluginRowHarness(),
        ),
        overrides: [
          ...petOverrides(pack: duo, clock: clock),
          petExpressionPreviewEnabledProvider.overrideWithValue(true),
          expressionManifestProvider.overrideWith((ref) async => m),
          nativeComposerActionsProvider.overrideWithValue(const [
            NativeAction(
              package: 'demo',
              surface: NativeSurface.composerActions,
              id: 'tidy',
              label: '整理',
            ),
          ]),
          nativeStripsProvider.overrideWithValue(const [
            NativeStrip(package: 'demo', id: 'link', text: '已连接', tappable: true),
          ]),
        ],
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final preview = tester.state<PetExpressionDuoPreviewState>(find.byType(PetExpressionDuoPreview));
    final stageBox = tester.renderObject(find.byType(PetStage)) as RenderBox;
    final registry = tester.widget<PetPerchScope>(find.byType(PetPerchScope)).registry;
    final avoids = registry.avoids(stageBox);
    final leading = tester.getRect(find.byKey(const ValueKey('avoid-leading')));
    final capsule = tester.getRect(find.byType(ComposerCapsuleRow));
    final strip = tester.getRect(find.byType(ComposerStrip));

    // The capsule band is the whole row's middle share; the bar itself is the
    // outer box, so assert the capsule avoid sits inside it rather than equal.
    expect(avoids.length, greaterThanOrEqualTo(3), reason: 'leading + capsules + strip');
    expect(avoids.any((r) => _same(r, leading)), isTrue, reason: '左侧插件入口');
    expect(avoids.any((r) => _same(r, capsule)), isTrue, reason: '中间胶囊带');
    expect(avoids.any((r) => _same(r, strip)), isTrue, reason: '右侧状态胶囊');

    final vp = preview.viewport!;
    for (final r in avoids) {
      expect(vp.physicalForbidden.any((f) => _same(f, r)), isTrue, reason: 'viewport 必须拿到同一个 Rect: $r');
    }

    final composer = tester.getRect(find.byType(Composer));
    for (final id in ExpressionActorId.values) {
      final actor = preview.actorRectOf(id)!;
      final visible = preview.visibleRectOf(id)!;
      final hit = preview.hitRectOf(id)!;
      for (final r in [...avoids, composer]) {
        expect(actor.overlaps(r), isFalse, reason: '$id 绘制矩形压到了 $r');
        expect(visible.overlaps(r), isFalse, reason: '$id 可见矩形压到了 $r');
        expect(hit.overlaps(r), isFalse, reason: '$id 命中矩形压到了 $r');
      }
    }

    // The two busts stand on the plugin row's top edge, not over its controls.
    for (final id in ExpressionActorId.values) {
      expect(preview.visibleRectOf(id)!.bottom, lessThanOrEqualTo(leading.top + 0.5));
    }

    final minVisibleTop = [
      for (final id in ExpressionActorId.values) preview.visibleRectOf(id)!.top,
    ].reduce((a, b) => a < b ? a : b);
    expect(preview.lastHeadroom, closeTo(composer.top - minVisibleTop + 10, 0.6));
    expect(preview.lastHeadroom, greaterThan(70), reason: '抬到插件行上方后，列表要为整段高度让位');

    // The left plugin entry is reachable: the pet's transparent canvas is not
    // allowed to eat the tap.
    final tapsBefore = (tester.state<_PluginRowHarnessState>(find.byType(_PluginRowHarness))).taps;
    await tester.tap(find.byKey(const ValueKey('avoid-leading')));
    await tester.pump();
    expect((tester.state<_PluginRowHarnessState>(find.byType(_PluginRowHarness))).taps, tapsBefore + 1);

    // The runtime's own actor boxes agree with what this test measured.
    final snap = preview.runtime.lastSnapshot!;
    for (final id in MascotActorId.values) {
      expect(vp.acceptsLogical(snap.actor(id).position), isTrue, reason: '$id 逻辑位置在 viewport 中合法');
    }

    // Keyboard / rotation: the real perch moves, the ONE viewport is rebuilt.
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.view.resetPhysicalSize);
    final topBefore = preview.perchSpot!.rect.top;
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(preview.perchSpot!.rect.top, lessThan(topBefore), reason: '键盘弹起，Composer 上移');
    expect(preview.viewport!.physicalBounds.bottom, closeTo(preview.perchSpot!.rect.top, 0.6));
    tester.view.viewInsets = const FakeViewPadding();
    tester.view.physicalSize = const Size(844, 390) * tester.view.devicePixelRatio;
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(preview.viewport!.physicalBounds.width, closeTo(844, 0.6), reason: '横屏后按新舞台宽度重建');

    // The row folds away while a reply generates: its keep-outs go with it.
    final harness = tester.state<_PluginRowHarnessState>(find.byType(_PluginRowHarness));
    harness.setVisible(false);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(registry.avoids(stageBox), isEmpty, reason: '插件行收起后不再留禁区');
    harness.setVisible(true);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(registry.avoids(stageBox).length, greaterThanOrEqualTo(3), reason: '展开后重新登记');
  });
}

bool _same(Rect a, Rect b) =>
    (a.left - b.left).abs() < 0.5 &&
    (a.top - b.top).abs() < 0.5 &&
    (a.right - b.right).abs() < 0.5 &&
    (a.bottom - b.bottom).abs() < 0.5;

class _PluginRowHarness extends StatefulWidget {
  const _PluginRowHarness();

  @override
  State<_PluginRowHarness> createState() => _PluginRowHarnessState();
}

class _PluginRowHarnessState extends State<_PluginRowHarness> {
  var taps = 0;
  var visible = true;

  void setVisible(bool value) => setState(() => visible = value);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: PetStage(
        child: Column(
          children: [
            const Expanded(child: SizedBox()),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  NativeComposerBar(
                    sessionId: 's1',
                    visible: visible,
                    leading: GestureDetector(
                      key: const ValueKey('avoid-leading'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => taps++),
                      child: const SizedBox(
                        width: 48,
                        height: 30,
                        child: ColoredBox(color: Color(0xFF334455)),
                      ),
                    ),
                  ),
                  Composer(
                    controller: TextEditingController(),
                    connected: true,
                    running: false,
                    onSend: () {},
                    onStop: () {},
                    leading: const SizedBox(width: 40, height: 40),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
