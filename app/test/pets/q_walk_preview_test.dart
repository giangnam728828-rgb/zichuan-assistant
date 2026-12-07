import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dsh_app/ui/pets/q_walk_preview_page.dart';

void main() {
  test('the preview entry stays out of normal builds', () {
    expect(qWalkPreviewEnabled, isFalse);
  });

  testWidgets('cycles the eight imported frames and stops on dispose', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: QWalkPreviewPage()));

    expect(find.text('Q 版走路试播（内部）'), findsOneWidget);
    expect(find.text('1/8'), findsOneWidget);
    final first = tester.widget<Image>(find.byType(Image));
    expect((first.image as AssetImage).assetName,
        'assets/pets/zichuan-q-a/walk_left/frame_000.png');

    await tester.pump(const Duration(milliseconds: 110));
    expect(find.text('2/8'), findsOneWidget);
    final second = tester.widget<Image>(find.byType(Image));
    expect((second.image as AssetImage).assetName,
        'assets/pets/zichuan-q-a/walk_left/frame_001.png');

    // 8 帧循环：再走 7 帧回到 000。
    await tester.pump(const Duration(milliseconds: 110 * 7));
    expect(find.text('1/8'), findsOneWidget);

    // 切换方向后从 000 开始，路径随角色/方向变化。
    await tester.tap(find.text('B · 银蓝 · 右'));
    await tester.pump();
    expect(find.text('1/8'), findsOneWidget);
    final b = tester.widget<Image>(find.byType(Image));
    expect((b.image as AssetImage).assetName,
        'assets/pets/zichuan-q-b/walk_right/frame_000.png');

    // dispose 必须取消 Timer，否则测试结束会报 pending timer。
    await tester.pumpWidget(const SizedBox());
  });
}
