// 冷启动渲染快照（v4.5 · 遗留项）：裁剪、落盘、进程级入口与过期规则。
//
// 快照是「启动第一帧」读的东西，两条硬约束：
// - 体积小：最多 12 行、每行 400 字（再多就变成把整篇回答抄下来）；
// - 读不炸：文件缺、半截、手工改坏，一律当作没有，绝不能挡住启动。

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/state/render_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

RenderSnapshot _chat({int lines = 3, DateTime? at, String id = 's1'}) => RenderSnapshot.chat(
  id: id,
  title: '上次的标题',
  savedAt: at,
  lines: [
    for (var i = 0; i < lines; i++) SnapshotLine(mine: i.isEven, text: '第 $i 行'),
  ],
);

void main() {
  setUp(RenderSnapshots.resetForTest);
  tearDown(RenderSnapshots.resetForTest);

  test('裁剪：只留最后 12 行，超长行截断加省略号', () {
    final snapshot = RenderSnapshot.chat(
      id: 's1',
      title: 't',
      lines: [
        for (var i = 0; i < 20; i++) SnapshotLine(mine: false, text: 'line $i'),
        SnapshotLine(mine: false, text: 'x' * 500),
      ],
    );
    expect(snapshot.lines.length, RenderSnapshot.maxLines);
    expect(snapshot.lines.last.text.length, RenderSnapshot.maxChars + 1);
    expect(snapshot.lines.last.text.endsWith('…'), isTrue);
    expect(snapshot.lines.first.text, 'line 9', reason: '前面的行被裁掉，保留最近的');
  });

  test('裁剪：空行与纯空白不占位置', () {
    final snapshot = RenderSnapshot.chat(
      id: 's1',
      title: 't',
      lines: const [
        SnapshotLine(mine: true, text: '   '),
        SnapshotLine(mine: true, text: '有内容'),
      ],
    );
    expect(snapshot.lines.length, 1);
    expect(snapshot.hasLines, isTrue);
  });

  test('JSON 往返：模式、作者、时间都保留', () {
    final original = RenderSnapshot.team(
      id: 't1',
      title: '迁移',
      subtitle: '3 位队友',
      lines: const [SnapshotLine(mine: false, author: '研究员', text: '结论是 A')],
      savedAt: DateTime.parse('2026-11-29T07:00:00Z'),
    );
    final restored = RenderSnapshot.fromJson(jsonDecode(jsonEncode(original.toJson())));
    expect(restored, isNotNull);
    expect(restored!.mode, RenderSnapshotMode.team);
    expect(restored.id, 't1');
    expect(restored.subtitle, '3 位队友');
    expect(restored.lines.single.author, '研究员');
    expect(restored.savedAt, original.savedAt);
  });

  test('坏 JSON / 缺字段：当作没有快照', () {
    expect(RenderSnapshot.fromJson(null), isNull);
    expect(RenderSnapshot.fromJson({'mode': 'nope', 'id': 'x'}), isNull);
    expect(RenderSnapshot.fromJson({'mode': 'chat'}), isNull);
  });

  test('store：同步读写一个文件', () async {
    final dir = await Directory.systemTemp.createTemp('snapshot-test');
    addTearDown(() => dir.delete(recursive: true));
    final store = RenderSnapshotStore(File('${dir.path}/render-snapshot.json'));

    expect(store.readSync(), isNull);
    await store.write(_chat(lines: 2));
    final loaded = store.readSync();
    expect(loaded, isNotNull);
    expect(loaded!.lines.length, 2);
    expect(loaded.title, '上次的标题');
  });

  test('store：半截文件不抛异常', () async {
    final dir = await Directory.systemTemp.createTemp('snapshot-bad');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/render-snapshot.json');
    await file.writeAsString('{"mode":"chat","id":"s1"');
    expect(RenderSnapshotStore(file).readSync(), isNull);
  });

  test('进程级：install 后 recentChat 给回上一次的聊天', () async {
    final dir = await Directory.systemTemp.createTemp('snapshot-install');
    addTearDown(() => dir.delete(recursive: true));
    final store = RenderSnapshotStore(File('${dir.path}/render-snapshot.json'));
    await store.write(_chat(lines: 4));

    RenderSnapshots.install(store);
    final recent = RenderSnapshots.recentChat();
    expect(recent, isNotNull);
    expect(recent!.id, 's1');
    expect(RenderSnapshots.recentTeam(), isNull, reason: '模式不符');
  });

  test('进程级：超过 7 天或没有正文的不提示', () async {
    final dir = await Directory.systemTemp.createTemp('snapshot-stale');
    addTearDown(() => dir.delete(recursive: true));
    final store = RenderSnapshotStore(File('${dir.path}/render-snapshot.json'));

    await store.write(_chat(at: DateTime.now().subtract(const Duration(days: 8))));
    RenderSnapshots.install(store);
    expect(RenderSnapshots.recentChat(), isNull);

    await store.write(_chat(lines: 0));
    RenderSnapshots.install(store);
    expect(RenderSnapshots.recentChat(), isNull);
  });

  test('进程级：record 去重 + flush 落到盘上', () async {
    final dir = await Directory.systemTemp.createTemp('snapshot-record');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/render-snapshot.json');
    RenderSnapshots.install(RenderSnapshotStore(file));

    RenderSnapshots.record(_chat(lines: 2));
    await RenderSnapshots.flush();
    expect(file.existsSync(), isTrue);

    // 同样内容再记一次：指纹没变，不产生新的待写。
    RenderSnapshots.record(_chat(lines: 2));
    await RenderSnapshots.flush();
    expect(RenderSnapshots.current!.lines.length, 2);

    RenderSnapshots.record(_chat(lines: 5));
    expect(RenderSnapshots.current!.lines.length, 5, reason: '内存里的最新值立刻生效');
    await RenderSnapshots.flush();
    expect(RenderSnapshotStore(file).readSync()!.lines.length, 5);
  });
}
