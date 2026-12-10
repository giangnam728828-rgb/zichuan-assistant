// 内部试播：P1 walk 批次（A/B 各左右 8 帧）在真实尺寸下的循环预览。
//
// 只在 `--dart-define=qWalkPreview=true` 的构建里挂到宠物设置页；不接
// MascotRuntime、不移动、不吸边、不开放漫游。它只回答一个问题：
// 8 帧 / 110ms 在手机实际尺寸下看起来是否连续。

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 编译期开关：普通包为 false，设置页不出现入口。
const bool qWalkPreviewEnabled = bool.fromEnvironment('qWalkPreview', defaultValue: false);

class QWalkPreviewPage extends StatefulWidget {
  const QWalkPreviewPage({super.key});

  @override
  State<QWalkPreviewPage> createState() => _QWalkPreviewPageState();
}

class _QWalkPreviewPageState extends State<QWalkPreviewPage> {
  static const _frameMs = 110;
  static const _frames = 8;
  static const _sets = <({String actor, String direction, String label})>[
    (actor: 'a', direction: 'left', label: 'A · 棕发 · 左'),
    (actor: 'a', direction: 'right', label: 'A · 棕发 · 右'),
    (actor: 'b', direction: 'left', label: 'B · 银蓝 · 左'),
    (actor: 'b', direction: 'right', label: 'B · 银蓝 · 右'),
  ];

  int _set = 0;
  int _frame = 0;
  bool _playing = true;
  /// 内部对比：false = 冻结 walk-v2（默认），true = 候选 walk-v3。
  /// 这里只是预览入口，正式映射仍由 QActionProjector 固定为 walk-v2。
  bool _v3 = false;
  Timer? _timer;
  Map<String, dynamic>? _manifest;

  @override
  void initState() {
    super.initState();
    _loadManifest();
    _start();
  }

  Future<void> _loadManifest() async {
    try {
      final raw = await rootBundle.loadString('assets/pets/zichuan-q/manifest.json');
      final json = jsonDecode(raw);
      if (mounted && json is Map<String, dynamic>) setState(() => _manifest = json);
    } catch (_) {
      // 试播页不因清单缺失而崩；hitBounds 只是辅助线。
    }
  }

  void _start() {
    _timer?.cancel();
    if (!_playing) return;
    _timer = Timer.periodic(const Duration(milliseconds: _frameMs), (_) {
      if (!mounted) return;
      setState(() => _frame = (_frame + 1) % _frames);
    });
  }

  void _toggle() {
    setState(() => _playing = !_playing);
    if (_playing) {
      _start();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String get _asset {
    final actor = _sets[_set].actor;
    final direction = _sets[_set].direction;
    final folder = _v3 ? 'walk_v3/$direction' : 'walk_$direction';
    return 'assets/pets/zichuan-q-$actor/$folder/frame_${_frame.toString().padLeft(3, '0')}.png';
  }

  Rect? get _hitBounds {
    final actors = _manifest?['actors'];
    if (actors is! Map) return null;
    final hit = (actors[_sets[_set].actor] as Map?)?['hitBounds'];
    if (hit is! Map) return null;
    final x = (hit['x'] as num?)?.toDouble();
    final y = (hit['y'] as num?)?.toDouble();
    final w = (hit['w'] as num?)?.toDouble();
    final h = (hit['h'] as num?)?.toDouble();
    if (x == null || y == null || w == null || h == null) return null;
    return Rect.fromLTWH(x, y, w, h);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Q 版走路试播（内部）')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
            Text(
              'P1 walk 批次 · 8 帧 · 110ms · 循环 880ms\n'
              '只验证连续性和实际尺寸；不接行为、不移动、不开放漫游。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < _sets.length; i++)
                  ChoiceChip(
                    label: Text(_sets[i].label),
                    selected: _set == i,
                    onSelected: (_) => setState(() {
                      _set = i;
                      _frame = 0;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                ChoiceChip(
                  label: const Text('walk-v2（正式默认）'),
                  selected: !_v3,
                  onSelected: (_) => setState(() {
                    _v3 = false;
                    _frame = 0;
                  }),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('walk-v3（候选对比）'),
                  selected: _v3,
                  onSelected: (_) => setState(() {
                    _v3 = true;
                    _frame = 0;
                  }),
                ),
              ],
            ),
            const SizedBox(height: 16),
            AspectRatio(
              aspectRatio: 640 / 720,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const CustomPaint(painter: _CheckerPainter()),
                      Image.asset(_asset, gaplessPlayback: true, filterQuality: FilterQuality.medium),
                      if (_hitBounds case final hit?)
                        IgnorePointer(child: CustomPaint(painter: _HitPainter(hit))),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                IconButton.filledTonal(
                  onPressed: _toggle,
                  icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Slider(
                    value: _frame.toDouble(),
                    max: (_frames - 1).toDouble(),
                    divisions: _frames - 1,
                    label: '帧 ${_frame + 1}/$_frames',
                    onChanged: (v) {
                      _timer?.cancel();
                      _timer = null;
                      setState(() {
                        _playing = false;
                        _frame = v.round();
                      });
                    },
                  ),
                ),
                Text('${_frame + 1}/$_frames'),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'canvas 640×720 · anchor (320, 712) · $_frameMs ms/帧'
              '${_hitBounds == null ? '' : ' · hitBounds ${_hitBounds!.left.toInt()},${_hitBounds!.top.toInt()} '
                  '${_hitBounds!.width.toInt()}×${_hitBounds!.height.toInt()}'}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Text(
              '验收看三件事：\n'
              '1. 脚步是否左右交替、没有单张平移；\n'
              '2. 循环接缝（007→000）发梢是否突然收缩；\n'
              '3. 在 640×720 实际缩放后是否清楚。',
              style: theme.textTheme.bodySmall,
            ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CheckerPainter extends CustomPainter {
  const _CheckerPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const step = 12.0;
    final light = Paint()..color = const Color(0xFFEDEDED);
    final dark = Paint()..color = const Color(0xFFD8D8D8);
    for (var y = 0.0; y < size.height; y += step) {
      for (var x = 0.0; x < size.width; x += step) {
        final odd = ((x / step).floor() + (y / step).floor()).isOdd;
        canvas.drawRect(Rect.fromLTWH(x, y, step, step), odd ? dark : light);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CheckerPainter oldDelegate) => false;
}


class _HitPainter extends CustomPainter {
  const _HitPainter(this.hit);

  final Rect hit;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 640;
    final rect = Rect.fromLTWH(hit.left * k, hit.top * k, hit.width * k, hit.height * k);
    canvas.drawRect(
      rect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = const Color(0x99E53935),
    );
  }

  @override
  bool shouldRepaint(covariant _HitPainter oldDelegate) => oldDelegate.hit != hit;
}
