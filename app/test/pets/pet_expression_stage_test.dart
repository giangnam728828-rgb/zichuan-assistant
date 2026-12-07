// 第一批双角色表情预览：真的挂到聊天页舞台上，量位置、点角色、切状态、
// 播双人场景、退出页面。

import 'package:dsh_app/pets/expression/expression_manifest.dart';
import 'package:dsh_app/pets/expression/expression_providers.dart';
import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_sheets.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/pets/pet_expression_stage.dart';
import 'package:dsh_app/ui/pets/pet_sprite.dart';
import 'package:dsh_app/ui/pets/pet_stage.dart' show PetLayer;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'expression_fixture.dart';
import 'support.dart';

late TestClock clock;
late ProviderContainer container;
final duo = diskPack('zichuan-duo');

Future<void> pumpPreview(
  WidgetTester tester, {
  ExpressionManifest? manifest,
  HarnessConfig config = const HarnessConfig(),
}) async {
  usePhoneView(tester);
  final m = manifest ?? testManifest();
  PetSheets.enabled = true;
  await warmSheets(tester, duo, [
    duo.animFor(PetStateName.idle),
    duo.animations['pair-chat']!,
    duo.animations['sleep']!,
  ]);
  await tester.pumpWidget(
    testApp(
      DefaultAssetBundle(
        bundle: ExpressionTestBundle.forManifest(m),
        child: const ChatBottomHarness(),
      ),
      overrides: [
        ...petOverrides(pack: duo, clock: clock),
        petExpressionPreviewEnabledProvider.overrideWithValue(true),
        expressionManifestProvider.overrideWith((ref) async => m),
        harnessConfigProvider.overrideWith(() => HarnessConfigController(config)),
      ],
    ),
  );
  container = ProviderScope.containerOf(tester.element(find.byType(ChatBottomHarness)));
  for (var i = 0; i < 6; i++) {
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 400));
}

PetExpressionDuoPreviewState preview(WidgetTester tester) =>
    tester.state<PetExpressionDuoPreviewState>(find.byType(PetExpressionDuoPreview));

String? assetOf(WidgetTester tester, String actor) {
  final finder = find.byKey(ValueKey('pet-expression-$actor'));
  if (finder.evaluate().isEmpty) return null;
  ImageProvider provider = tester.widget<Image>(finder).image;
  while (provider is ResizeImage) {
    provider = provider.imageProvider;
  }
  return (provider as AssetImage).assetName;
}

void main() {
  setUp(() => clock = TestClock());

  testWidgets('两位角色分开显示：不重叠、底边同在输入框上沿', (tester) async {
    await pumpPreview(tester);
    expect(find.byType(PetExpressionDuoPreview), findsOne);
    final a = tester.getRect(find.byKey(const ValueKey('pet-expression-a')));
    final b = tester.getRect(find.byKey(const ValueKey('pet-expression-b')));
    expect(a.right, lessThanOrEqualTo(b.left), reason: 'A 在左、B 在右，不重叠');
    expect(a.bottom, closeTo(b.bottom, 0.5), reason: '统一基线');
    final composer = tester.getRect(find.byType(Composer));
    expect(a.bottom, closeTo(composer.top, 1.5), reason: '站在输入框上沿');
    expect(assetOf(tester, 'a'), contains('a/neutral_01.png'));
    expect(assetOf(tester, 'b'), contains('b/neutral_01.png'));
  });

  testWidgets('有活动条时站在活动条上沿，不再站在输入框上', (tester) async {
    await pumpPreview(tester, config: const HarnessConfig(strip: true));
    final a = tester.getRect(find.byKey(const ValueKey('pet-expression-a')));
    final b = tester.getRect(find.byKey(const ValueKey('pet-expression-b')));
    final strip = tester.getRect(find.byKey(const ValueKey('strip')));
    expect(a.bottom, closeTo(b.bottom, 0.5), reason: '统一基线');
    expect(a.bottom, closeTo(strip.top, 1.5), reason: 'PET-ANCHOR-1：站在活动条上沿');
    expect(a.bottom, lessThan(tester.getRect(find.byType(Composer)).top - 1),
        reason: '不再贴在输入框上');
  });

  testWidgets('只有 Dock 时站在 Dock 上沿', (tester) async {
    await pumpPreview(tester, config: const HarnessConfig(dock: true));
    final a = tester.getRect(find.byKey(const ValueKey('pet-expression-a')));
    final dock = tester.getRect(find.byKey(const ValueKey('dock')));
    expect(a.bottom, closeTo(dock.top, 1.5), reason: 'PET-ANCHOR-1：站在 Dock 上沿');
    expect(a.bottom, lessThan(tester.getRect(find.byType(Composer)).top - 1));
  });

  testWidgets('aside 模式：即使有活动条也只站输入框', (tester) async {
    await pumpPreview(tester, config: const HarnessConfig(strip: true, dock: true, aside: true));
    final a = tester.getRect(find.byKey(const ValueKey('pet-expression-a')));
    final composer = tester.getRect(find.byType(Composer));
    expect(a.bottom, closeTo(composer.top, 1.5), reason: '横屏打字只认 Composer');
  });

  testWidgets('点击 A 只改 A，点击 B 只改 B', (tester) async {
    await pumpPreview(tester);
    final a0 = assetOf(tester, 'a');
    final b0 = assetOf(tester, 'b');
    await tester.tap(find.byKey(const ValueKey('pet-expression-a')));
    await tester.pump();
    expect(assetOf(tester, 'a'), contains('a/happy_01.png'));
    expect(assetOf(tester, 'b'), b0, reason: 'B 保持原表情');
    // 临时反应到点后回到 idle。
    await tester.pump(const Duration(milliseconds: 1900));
    expect(assetOf(tester, 'a'), a0);

    await tester.tap(find.byKey(const ValueKey('pet-expression-b')));
    await tester.pump();
    expect(assetOf(tester, 'b'), contains('b/excited_01.png'));
    expect(assetOf(tester, 'a'), a0, reason: 'A 不受 B 影响');
    await tester.pump(const Duration(milliseconds: 2300));
    expect(assetOf(tester, 'b'), b0);
  });

  testWidgets('工作状态驱动两人不同的表情', (tester) async {
    await pumpPreview(tester);
    container.read(testSignalsProvider.notifier).set(
      PetSignals(
        lastInteraction: clock.now,
        focus: const PetFocus(host: HostRef.local, sessionId: 'a', activity: PetActivity.thinking),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(assetOf(tester, 'a'), contains('a/thinking_01.png'));
    expect(assetOf(tester, 'b'), contains('b/curious_01.png'));
    expect(preview(tester).faceOf(ExpressionActorId.a), 'a:thinking_01');
    expect(preview(tester).faceOf(ExpressionActorId.b), 'b:curious_01');
  });

  testWidgets('双人场景：暂时收起两张独立图，播完恢复', (tester) async {
    await pumpPreview(tester);
    preview(tester).engine.playPairScene('chat');
    await tester.pump();
    expect(find.byKey(const ValueKey('pet-expression-a')), findsNothing);
    expect(find.byKey(const ValueKey('pet-expression-b')), findsNothing);
    expect(find.byType(PetSprite), findsOne);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('pet-expression-a')), findsOne);
    expect(find.byKey(const ValueKey('pet-expression-b')), findsOne);
  });

  testWidgets('退出页面：没有残留计时器，也不抛异常', (tester) async {
    await pumpPreview(tester);
    preview(tester).engine.tap(ExpressionActorId.a);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('清单不可用时不接管：旧 PetLayer 保留回退', (tester) async {
    usePhoneView(tester);
    await warmSheets(tester, duo);
    await tester.pumpWidget(
      testApp(
        const ChatBottomHarness(),
        overrides: [
          ...petOverrides(pack: duo, clock: clock),
          petExpressionPreviewEnabledProvider.overrideWithValue(true),
          expressionManifestProvider.overrideWith((ref) async => null),
        ],
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(find.byType(PetExpressionDuoPreview), findsNothing);
    expect(find.byType(PetLayer), findsOne);
  });

  test('小 / 中 / 大 / 自定义尺寸都按同一条 alphaBounds 公式', () {
    final m = testManifest();
    final expression = m.actor(ExpressionActorId.a).expressions.first;
    for (final (size, custom, expectedHeight) in [
      (PetSize.small, 30.0, 52.8),
      (PetSize.medium, 30.0, 72.0),
      (PetSize.large, 30.0, 96.0),
      (PetSize.custom, 48.0, 115.2),
    ]) {
      final prefs = PetPrefs(packId: duo.id, size: size, customHeight: custom, loaded: true);
      final h = expressionDisplayHeight(expression, prefs);
      expect(h, closeTo(expectedHeight, 0.01), reason: '$size');
      final duoSize = expressionDuoSize(m, prefs);
      expect(duoSize.height, closeTo(expectedHeight, 0.01), reason: '$size 的舞台 footprint');
      expect(duoSize.width, closeTo(expectedHeight * expression.aspect, 0.01));
    }
  });

  testWidgets('A/B alphaBounds 不同：headroom 取可见顶部更高的一人', (tester) async {
    final json = expressionJson();
    final actors = json['actors']! as List<Object?>;
    final b = actors[1]! as Map<String, Object?>;
    for (final e in b['expressions']! as List<Object?>) {
      (e! as Map<String, Object?>)['alphaBounds'] = [20, 8, 600, 700];
    }
    final m = testManifest(json);
    await pumpPreview(tester, manifest: m);
    final state = preview(tester);
    final bRect = state.actorRectOf(ExpressionActorId.b)!;
    final bVisibleTop = bRect.top + 8 / 720 * bRect.height;
    final composerTop = tester.getRect(find.byType(Composer)).top;
    expect(state.lastHeadroom, closeTo(composerTop - bVisibleTop + 10, 0.6));
    // A's own visible top is lower; the higher one (B) is the constraint.
    final aRect = state.actorRectOf(ExpressionActorId.a)!;
    final aVisibleTop = aRect.top + 20 / 720 * aRect.height;
    expect(bVisibleTop, lessThan(aVisibleTop));
  });

  testWidgets('App 退到后台：runtime 停止；回来：重新启动', (tester) async {
    await pumpPreview(tester);
    final runtime = preview(tester).runtime;
    expect(runtime.isRunning, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(runtime.isRunning, isFalse, reason: '后台不再调度');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(runtime.isRunning, isTrue, reason: '回来恢复同一个 runtime');
  });
}
