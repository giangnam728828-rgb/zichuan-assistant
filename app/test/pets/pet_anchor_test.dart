// PET-ANCHOR-1：双角色舞台的支撑面优先规则。
//
// 聊天页在输入框上方叠了很多胶囊。旧规则「rect.top 最小者优先」会让 banner
// 或插件胶囊行把桌宠拉到半空。新规则是显式的：有效 ActivityStrip > 有效
// Todo/Goal Dock > Composer；banner / plugin 不再仅凭位置更高而获胜。

import 'package:dsh_app/pets/mascot/mascot_runtime_provider.dart';
import 'package:dsh_app/ui/pets/mascot_stage.dart';
import 'package:dsh_app/ui/pets/pet_perch.dart';
import 'package:dsh_app/ui/pets/pet_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
  await tester.pump();
}

ProviderContainer _container() {
  final container = ProviderContainer(overrides: [mascotDuoEnabledProvider.overrideWithValue(true)]);
  addTearDown(container.dispose);
  return container;
}

/// A chat-bottom lookalike: composer at the bottom, then (upwards) dock, strip,
/// plugin row and banner. [active] flags stand for "actually showing content".
Widget _host(
  ProviderContainer container, {
  bool strip = false,
  bool dock = false,
  bool plugin = false,
  bool banner = false,
  bool aside = false,
  bool stripActive = true,
  bool dockActive = true,
  bool pluginActive = true,
  bool bannerActive = true,
  double composerHeight = 80,
}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 700,
          child: PetStage(
            aside: aside,
            child: Column(
              children: [
                const Expanded(child: SizedBox()),
                if (banner)
                  PetPerch(
                    kind: PerchKind.banner,
                    active: bannerActive,
                    child: const SizedBox(key: ValueKey('banner'), height: 24, width: double.infinity),
                  ),
                if (plugin)
                  PetPerch(
                    kind: PerchKind.plugin,
                    active: pluginActive,
                    child: const SizedBox(key: ValueKey('plugin'), height: 40, width: double.infinity),
                  ),
                if (strip)
                  PetPerch(
                    kind: PerchKind.strip,
                    active: stripActive,
                    child: const SizedBox(key: ValueKey('strip'), height: 32, width: double.infinity),
                  ),
                if (dock)
                  PetPerch(
                    kind: PerchKind.dock,
                    active: dockActive,
                    child: const SizedBox(key: ValueKey('dock'), height: 36, width: double.infinity),
                  ),
                PetPerch(
                  kind: PerchKind.composer,
                  child: SizedBox(key: const ValueKey('composer'), height: composerHeight, width: double.infinity),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('只有 Composer：选择 Composer', (tester) async {
    final container = _container();
    await tester.pumpWidget(_host(container));
    await _settle(tester);
    final stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.composer);
  });

  testWidgets('Composer + Plugin：插件行不把角色拉上去', (tester) async {
    final container = _container();
    await tester.pumpWidget(_host(container, plugin: true));
    await _settle(tester);
    final stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.composer);
    expect(
      stage.controller.spot!.rect.top,
      closeTo(tester.getRect(find.byKey(const ValueKey('composer'))).top, 0.5),
    );
  });

  testWidgets('Composer + Banner：banner 位置更高也不改变支撑面', (tester) async {
    final container = _container();
    await tester.pumpWidget(_host(container, banner: true));
    await _settle(tester);
    final stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.composer);
  });

  testWidgets('Composer + 有效 ActivityStrip：选择 ActivityStrip', (tester) async {
    final container = _container();
    await tester.pumpWidget(_host(container, strip: true));
    await _settle(tester);
    final stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.strip);
    expect(
      stage.controller.spot!.rect.top,
      closeTo(tester.getRect(find.byKey(const ValueKey('strip'))).top, 0.5),
    );
  });

  testWidgets('Composer + 有效 Dock：选择 Dock', (tester) async {
    final container = _container();
    await tester.pumpWidget(_host(container, dock: true));
    await _settle(tester);
    final stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.dock);
  });

  testWidgets('Strip 优先于 Dock；Dock 优先于 Composer', (tester) async {
    final container = _container();
    await tester.pumpWidget(_host(container, strip: true, dock: true));
    await _settle(tester);
    var stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.strip);

    await tester.pumpWidget(_host(container, strip: false, dock: true));
    await _settle(tester);
    stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.dock);
  });

  testWidgets('空 Dock（收回 / 零高度）回退 Composer', (tester) async {
    final container = _container();
    await tester.pumpWidget(_host(container, dock: true, dockActive: false));
    await _settle(tester);
    var stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.composer);

    // 仍在展开动画里但 active=false：同样不参与。
    await tester.pumpWidget(_host(container, dock: true, dockActive: false));
    await _settle(tester);
    stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.composer);
  });

  testWidgets('插件行收起不会引起位置跳动', (tester) async {
    final container = _container();
    await tester.pumpWidget(_host(container, plugin: true));
    await _settle(tester);
    var stage = tester.widget<MascotStage>(find.byType(MascotStage));
    final top = stage.controller.spot!.rect.top;
    expect(stage.controller.spot?.kind, PerchKind.composer);

    await tester.pumpWidget(_host(container, plugin: true, pluginActive: false));
    await _settle(tester);
    stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.composer);
    expect(stage.controller.spot!.rect.top, closeTo(top, 0.5));
  });

  testWidgets('banner 出现 / 消失都不会无条件把角色抬上去', (tester) async {
    final container = _container();
    await tester.pumpWidget(_host(container, banner: false));
    await _settle(tester);
    var stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.composer);
    final top = stage.controller.spot!.rect.top;

    await tester.pumpWidget(_host(container, banner: true));
    await _settle(tester);
    stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.composer);
    expect(stage.controller.spot!.rect.top, closeTo(top, 0.5));

    await tester.pumpWidget(_host(container, banner: false));
    await _settle(tester);
    stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.composer);
  });

  testWidgets('aside 模式：有活动条与 Dock 也只选择 Composer', (tester) async {
    final container = _container();
    await tester.pumpWidget(_host(container, strip: true, dock: true, aside: true));
    await _settle(tester);
    final stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.composer);
  });

  testWidgets('窗口尺寸变化后重新采样：底边仍接所选支撑面上沿', (tester) async {
    final container = _container();
    await tester.pumpWidget(_host(container, dock: true));
    await _settle(tester);
    var stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.dock);
    expect(
      stage.controller.spot!.rect.top,
      closeTo(tester.getRect(find.byKey(const ValueKey('dock'))).top, 0.5),
    );

    await tester.binding.setSurfaceSize(const Size(400, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _settle(tester);
    stage = tester.widget<MascotStage>(find.byType(MascotStage));
    expect(stage.controller.spot?.kind, PerchKind.dock);
    expect(
      stage.controller.spot!.rect.top,
      closeTo(tester.getRect(find.byKey(const ValueKey('dock'))).top, 0.5),
      reason: 'resize 后底边必须跟着新的 Dock 上沿',
    );
  });
}
