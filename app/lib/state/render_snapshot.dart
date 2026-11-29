// 冷启动渲染快照：把「上次看到的那一屏」写成一个几 KB 的小文件，进程起
// 来的第一帧就能画出来，不用等会话索引、store 读盘和状态机重放。
//
// 为什么不是直接把 store 里的快照读出来画：
// - 团队/议会的完整快照要 JSON 解析 + 规范化 + 迁移，几十到几百毫秒；
// - 聊天的消息列表在 Host 上，冷启动根本没有本地副本；
// - 第一帧需要的只是「标题 + 最后几行字」，其余细节可以等真实状态到达。
//
// 所以这里只存渲染用的最小集合：[RenderSnapshotMode]、标题、副标题、最多
// [RenderSnapshot.maxLines] 行纯文本。恢复后由真实数据无缝替换；预览只是一
// 层「先给你看看上次停在哪」的临时画面。
//
// 写入节流 [RenderSnapshots.throttle]（默认 1.2s），并且内容指纹没变就不写：
// 流式增量每帧都会调用 [RenderSnapshots.record]，落盘不能跟着每帧走。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// 快照属于哪种会话。
enum RenderSnapshotMode { chat, team, council }

/// 快照里的一行：谁说的、说了什么（已截断）。
@immutable
class SnapshotLine {
  const SnapshotLine({required this.mine, required this.text, this.author = ''});

  /// true：用户自己说的（右侧气泡）。
  final bool mine;

  /// 发言者名字（队友/席位模型名）；用户行为空。
  final String author;

  final String text;

  Map<String, Object?> toJson() => {'mine': mine, if (author.isNotEmpty) 'author': author, 'text': text};

  static SnapshotLine? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final text = raw['text'];
    if (text is! String || text.trim().isEmpty) return null;
    return SnapshotLine(
      mine: raw['mine'] == true,
      author: raw['author'] is String ? raw['author'] as String : '',
      text: text,
    );
  }
}

/// 一屏的渲染快照。
@immutable
class RenderSnapshot {
  const RenderSnapshot({
    required this.mode,
    required this.id,
    required this.title,
    required this.lines,
    required this.savedAt,
    this.subtitle = '',
  });

  /// 从聊天的消息流构造：只留纯文本，最后 [maxLines] 条，每条 [maxChars] 字。
  factory RenderSnapshot.chat({
    required String id,
    required String title,
    required Iterable<SnapshotLine> lines,
    DateTime? savedAt,
  }) => RenderSnapshot(
    mode: RenderSnapshotMode.chat,
    id: id,
    title: title,
    lines: _trim(lines),
    savedAt: savedAt ?? DateTime.now(),
  );

  factory RenderSnapshot.team({
    required String id,
    required String title,
    required String subtitle,
    required Iterable<SnapshotLine> lines,
    DateTime? savedAt,
  }) => RenderSnapshot(
    mode: RenderSnapshotMode.team,
    id: id,
    title: title,
    subtitle: subtitle,
    lines: _trim(lines),
    savedAt: savedAt ?? DateTime.now(),
  );

  factory RenderSnapshot.council({
    required String id,
    required String title,
    required String subtitle,
    required Iterable<SnapshotLine> lines,
    DateTime? savedAt,
  }) => RenderSnapshot(
    mode: RenderSnapshotMode.council,
    id: id,
    title: title,
    subtitle: subtitle,
    lines: _trim(lines),
    savedAt: savedAt ?? DateTime.now(),
  );

  final RenderSnapshotMode mode;
  final String id;
  final String title;
  final String subtitle;
  final List<SnapshotLine> lines;
  final DateTime savedAt;

  /// 最多留几行。
  static const maxLines = 12;

  /// 每一行最多几个字：够看清「上次说到哪」，又不至于把整篇回答抄进快照。
  static const maxChars = 400;

  /// 超过这个天数就不再提示「上次的对话」：一周前的残影没有意义。
  static const staleAfter = Duration(days: 7);

  bool get isStale => DateTime.now().difference(savedAt) > staleAfter;

  /// 至少有一行可读的内容。只有标题的快照没有预览价值。
  bool get hasLines => lines.isNotEmpty;

  static List<SnapshotLine> _trim(Iterable<SnapshotLine> lines) {
    final kept = <SnapshotLine>[];
    for (final line in lines) {
      final text = line.text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
      if (text.isEmpty) continue;
      kept.add(
        SnapshotLine(
          mine: line.mine,
          author: line.author,
          text: text.length <= maxChars ? text : '${text.substring(0, maxChars)}…',
        ),
      );
    }
    if (kept.length <= maxLines) return List.unmodifiable(kept);
    return List.unmodifiable(kept.sublist(kept.length - maxLines));
  }

  Map<String, Object?> toJson() => {
    'v': 1,
    'mode': mode.name,
    'id': id,
    'title': title,
    'subtitle': subtitle,
    'savedAt': savedAt.toIso8601String(),
    'lines': [for (final line in lines) line.toJson()],
  };

  static RenderSnapshot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    RenderSnapshotMode? mode;
    for (final candidate in RenderSnapshotMode.values) {
      if (candidate.name == raw['mode']) {
        mode = candidate;
        break;
      }
    }
    final id = raw['id'];
    if (mode == null || id is! String || id.isEmpty) return null;
    final lines = <SnapshotLine>[];
    for (final line in (raw['lines'] as List? ?? const [])) {
      final parsed = SnapshotLine.fromJson(line);
      if (parsed != null) lines.add(parsed);
    }
    return RenderSnapshot(
      mode: mode,
      id: id,
      title: raw['title'] is String ? raw['title'] as String : '',
      subtitle: raw['subtitle'] is String ? raw['subtitle'] as String : '',
      lines: List.unmodifiable(lines),
      savedAt: DateTime.tryParse(raw['savedAt'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  /// 内容指纹：id、行数、最后一行的长度与首尾。流式增量里绝大多数帧都
  /// 落在这个指纹上，用来跳过重复写盘。
  String get fingerprint =>
      '${mode.name}|$id|${lines.length}|${lines.isEmpty ? '' : '${lines.last.text.length}:${lines.last.text.hashCode}'}';
}

/// 单文件快照存储：写 tmp 再 rename，断电不会写坏。
class RenderSnapshotStore {
  RenderSnapshotStore(this.file);

  final File file;

  /// 同步读：只在启动路径上调用一次，文件通常 < 8KB。
  RenderSnapshot? readSync() {
    try {
      if (!file.existsSync()) return null;
      final raw = jsonDecode(file.readAsStringSync());
      return RenderSnapshot.fromJson(raw);
    } catch (_) {
      // 半截文件、手工改坏、没有权限：都当作没有快照，绝不能挡住启动。
      return null;
    }
  }

  Future<void> write(RenderSnapshot snapshot) async {
    final dir = file.parent;
    if (!await dir.exists()) await dir.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(snapshot.toJson()), flush: true);
    await tmp.rename(file.path);
  }

  Future<void> clear() async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 删不掉不影响下次覆盖写。
    }
  }
}

/// 进程级的快照入口。
///
/// 启动时 [install] 一次（同步读），页面直接读 [current]；会话更新时
/// [record] 节流写盘。测试可以 [installForTest] 到临时目录。
abstract final class RenderSnapshots {
  /// 当前快照（启动时同步读入，进程内始终是最新一份的渲染摘要）。
  static RenderSnapshot? current;

  static RenderSnapshotStore? _store;
  static Timer? _timer;
  static RenderSnapshot? _pending;
  static String? _lastFingerprint;
  static bool _writing = false;

  /// 写盘节流：流式增量期间最多每 1.2s 落一次。
  static const throttle = Duration(milliseconds: 1200);

  static bool get installed => _store != null;

  /// 同步安装（启动路径）：读失败就当作没有快照。
  static void install(RenderSnapshotStore store) {
    _store = store;
    current = store.readSync();
    _lastFingerprint = current?.fingerprint;
  }

  /// 便捷入口：`<support>/render-snapshot.json`。
  static void installAt(Directory support) =>
      install(RenderSnapshotStore(File('${support.path}/render-snapshot.json')));

  /// 上一次停在的聊天会话（7 天内、有正文）。
  static RenderSnapshot? recentChat() {
    final snapshot = current;
    if (snapshot == null || snapshot.mode != RenderSnapshotMode.chat) return null;
    if (snapshot.isStale || !snapshot.hasLines) return null;
    return snapshot;
  }

  /// 上一次停在的团队会话。
  static RenderSnapshot? recentTeam() => _recent(RenderSnapshotMode.team);

  /// 上一次停在的议会会话。
  static RenderSnapshot? recentCouncil() => _recent(RenderSnapshotMode.council);

  static RenderSnapshot? _recent(RenderSnapshotMode mode) {
    final snapshot = current;
    if (snapshot == null || snapshot.mode != mode) return null;
    if (snapshot.isStale || !snapshot.hasLines) return null;
    return snapshot;
  }

  /// 记录一次渲染状态。内容没变直接返回；变了进入节流窗口，窗口结束时写盘。
  ///
  /// [force]：会话切走/进入后台时立刻落盘，不吃节流。
  static void record(RenderSnapshot snapshot, {bool force = false}) {
    // 没有安装存储（测试、受限环境）就不记：内存快照的用途是「下次启动读回
    // 来」，写不进去时留着它只会污染同一进程里后续页面的首帧。
    if (_store == null) return;
    final fingerprint = snapshot.fingerprint;
    if (!force && fingerprint == _lastFingerprint) return;
    _lastFingerprint = fingerprint;
    current = snapshot;
    _pending = snapshot;
    if (force) {
      unawaited(flush());
      return;
    }
    _timer ??= Timer(throttle, () {
      _timer = null;
      unawaited(flush());
    });
  }

  /// 立即写盘（没有待写的就什么也不做）。
  static Future<void> flush() async {
    final store = _store;
    final pending = _pending;
    if (store == null || pending == null || _writing) return;
    _writing = true;
    _pending = null;
    try {
      await store.write(pending);
    } catch (_) {
      // 写不进去（空间满、只读）：下次有更新再试，不影响渲染。
    } finally {
      _writing = false;
    }
  }

  /// 清掉快照（退出登录、换 Host、用户在预览上选「不用了」）。
  static Future<void> clear() async {
    _timer?.cancel();
    _timer = null;
    _pending = null;
    current = null;
    _lastFingerprint = null;
    await _store?.clear();
  }

  @visibleForTesting
  static void resetForTest() {
    _timer?.cancel();
    _timer = null;
    _pending = null;
    _writing = false;
    _store = null;
    current = null;
    _lastFingerprint = null;
  }
}
