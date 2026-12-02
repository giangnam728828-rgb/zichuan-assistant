#!/usr/bin/env python3
"""知川双子内置桌宠包生成器（A1）。

从 assets/mascot/animation/ 的 10 个源 GIF 生成内置宠物包
assets/pets/zichuan-duo/（pack.json schema 1 + 平铺 PNG 图集），
并输出两份资源清单：
  - assets/mascot/animation/catalog.json（人读 + 验收）
  - lib/pets/mascot_asset_catalog.dart（MascotAssetCatalog，App 内常量）

素材实况：每个 GIF 是 9 个不同姿势的拼版，不是单一动作的平滑循环。
因此运行时动画按动作选帧重组：每个状态只用语义匹配的 1–2 个姿势做
慢速交替（1.2–3.2s/姿势），避免整段 9 帧快放变成幻灯片。
平滑逐帧动画是第二阶段生产素材的事（docs/design/pets.md）。

规则（docs/pets/README.md，rule set revision 3）：
  - 每个 GIF 9 帧 → 3×3 图集；每边 ≤ 4096px；解码缓冲 ≤ 16MiB。
  - 逐帧检查真实 alpha：只有含实际透明像素的 GIF 才进运行时包。
    02/03 两个不透明 GIF 只作为动作参考，catalog 里标记 opaque。
  - 所有帧统一贴回 512×341 画布：水平居中、脚线对齐底边。
  - alpha=0 的像素 RGB 一并归零（MASCOT-01）：GIF 调色板残留的非零 RGB
    会在双线性过滤（pixelArt=false → 双端 isFilterBitmap=true）下渗进
    角色边缘，浅色壁纸/白底上出现黑边暗晕——悬浮窗黑边问题的素材侧
    根因。归零不改变任何可见像素。

用法：python3 app/tool/make_zichuan_duo_pack.py [--repo-root <path>]
依赖：Pillow。生成物提交进仓库；CI 不重跑本脚本。
"""

import argparse
import json
import sys
from pathlib import Path

from PIL import Image, ImageSequence

CANVAS_W, CANVAS_H = 512, 341
COLS = 3  # 9 帧 → 3×3

# 源 GIF 编号 → 文件名 / 参考用途。02、03 无透明像素，仅参考。
SOURCES = {
    "01": "01_双人互动_坐着思考工作拥抱庆祝.gif",
    "02": "02_日常活动_走动拥抱工作.gif",
    "03": "03_放松与拥抱_休息互动.gif",
    "04": "04_基础待机_坐姿与表情.gif",
    "05": "05_陪伴场景_聊天与拥抱.gif",
    "06": "06_庆祝动作_挥手与击掌气氛.gif",
    "07": "07_双人动作_走动与拥抱.gif",
    "08": "08_双人互动_拥抱思考庆祝.gif",
    "09": "09_表情动作_思考工作微笑.gif",
    "10": "10_温馨日常_靠肩休息与饮品.gif",
}
OPAQUE = {"02", "03"}

# 运行时动画：名字 → (源GIF, [(帧, ms)], 用途)。
# 姿势语义见 assets/mascot/animation/catalog.json 的 poses 字段。
ANIMS = {
    # 待机：安静并坐 → 双托腮 → 微笑，慢速交替。
    "idle":      ("04", [(0, 2600), (4, 2600), (1, 2200)], "idle 主循环：并坐、托腮、微笑"),
    # 思考：托腮 + "?"，偶尔回到安静坐姿。
    "think":     ("09", [(2, 2800), (0, 1400)], "thinking：托腮思考"),
    # 工作：看笔记本（灵感灯泡），间歇抬头。
    "work":      ("01", [(4, 3000), (0, 1200)], "working/juggling：并肩看笔记本工作"),
    # 完成庆祝：双臂欢呼两个姿势交替。
    "cheer":     ("01", [(8, 1500), (1, 1500)], "attention：任务完成庆祝"),
    # 困惑：A托腮 B"?"，低强度。
    "confused":  ("01", [(2, 2600), (0, 1600)], "error：困惑、担心（低强度）"),
    # 询问/等待：两人一起 "?" 张望。
    "ask":       ("08", [(3, 2600), (0, 1600)], "notification：等待用户确认/回答"),
    # 跑动：单姿势跑步帧，位移由舞台插值。
    "walk":      ("01", [(3, 480)], "roam：安全区域内并肩小跑"),
    # 拎起反应：复用跑动姿势，放置盒上移 DRAG_LIFT，使held窗口向上长出（Kotlin PetFramesTest 要求拖拽像素超出rest）。
    "react-drag": ("01", [(3, 480)], "drag 反应：被拎起的并肩小跑，放置盒上移"),
    # 打招呼：挥手 → 剪刀手。
    "greet":     ("09", [(1, 1300), (8, 1500)], "点击回应：挥手打招呼"),
    # 聊天贴近：头靠头 + 爱心，回到并坐。
    "pair-chat": ("10", [(1, 2600), (0, 2000)], "闲置互动：靠近聊天"),
    # 伸懒腰：B 伸懒腰，A 并坐。
    "stretch":   ("07", [(2, 2200), (0, 1800)], "闲置互动：伸懒腰"),
    # 摸头：B 摸 A 的头，A 开心。
    "headpat":   ("04", [(2, 2200), (3, 1800)], "闲置互动：摸头照顾"),
    # 拥抱：低频（05 的拥抱+爱心 → 并坐+爱心）。
    "pair-hug":  ("05", [(3, 3200), (0, 1200)], "低频闲置互动：拥抱"),
    # 贴脸轻吻：最低频闲置互动 / tickle 触发。
    "pair-kiss": ("06", [(7, 3000), (1, 1600)], "最低频闲置互动：贴脸轻吻"),
    # 睡眠：靠肩睡着。
    "sleep":     ("04", [(8, 3600)], "sleeping：靠肩睡着"),
    # 趴着晃腿：等待/休息变体。
    "lounge":    ("09", [(7, 2800), (0, 1400)], "闲置变体：趴着晃腿"),
}

SHEET_OF = {k: f"src-{k}.png" for k in SOURCES if k not in OPAQUE}


def frames_of(path: Path):
    im = Image.open(path)
    out = []
    transparent = False
    for f in ImageSequence.Iterator(im):
        rgba = f.convert("RGBA")
        if rgba.getchannel("A").getextrema()[0] < 255:
            transparent = True
        out.append((rgba.copy(), int(f.info.get("duration", 240))))
    return im.size, out, transparent


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo-root", default=str(Path(__file__).resolve().parents[2]))
    args = ap.parse_args()
    root = Path(args.repo_root)
    anim_dir = root / "app/assets/mascot/animation"
    out_dir = root / "app/assets/pets/zichuan-duo"
    out_dir.mkdir(parents=True, exist_ok=True)
    for old in out_dir.glob("*.png"):
        old.unlink()

    catalog = []
    sizes = {}
    idle_frames_rgba = {}

    for key, fname in SOURCES.items():
        src = anim_dir / fname
        size, frames, transparent = frames_of(src)
        w, h = size
        assert len(frames) == 9, f"{fname}: expected 9 frames, got {len(frames)}"
        assert transparent == (key not in OPAQUE), f"{fname}: transparency changed vs frozen v1.1 audit"
        entry = {
            "id": key,
            "source": f"assets/mascot/animation/{fname}",
            "participants": ["zichuan-a", "zichuan-b"],
            "format": "gif",
            "frameW": w,
            "frameH": h,
            "frames": len(frames),
            "frameMs": frames[0][1],
            "durationMs": sum(ms for _, ms in frames),
            "loop": True,
            "hasTransparency": transparent,
            "runtime": key not in OPAQUE,
            "usage": ("仅动作参考（无透明像素，不得进透明悬浮窗）" if key in OPAQUE
                      else f"姿势拼版 → 图集 {SHEET_OF[key]}，运行时动画按帧重组"),
        }
        catalog.append(entry)
        if key in OPAQUE:
            print(f"skip (opaque, reference only): {fname}")
            continue

        sheet = Image.new("RGBA", (w * COLS, h * 3))
        for i, (rgba, _ms) in enumerate(frames):
            sheet.paste(rgba, ((i % COLS) * w, (i // COLS) * h))
        # alpha=0 的像素 RGB 归零（见文件头规则）：双线性过滤不再采样到
        # 调色板残留色，透明区外的可见像素一个都不动。
        r, g, b, a = sheet.split()
        transparent = a.point(lambda v: 255 if v == 0 else 0)
        sheet = Image.composite(Image.new("RGBA", sheet.size, (0, 0, 0, 0)), sheet, transparent)
        sheet_path = out_dir / SHEET_OF[key]
        sheet.save(sheet_path, optimize=True)
        assert max(sheet.size) <= 4096, f"{sheet_path}: side > 4096"
        assert sheet.size[0] * sheet.size[1] * 4 <= 16 * 1024 * 1024, f"{sheet_path}: decode buffer > 16MiB"
        assert sheet_path.stat().st_size <= 8 * 1024 * 1024, f"{sheet_path}: compressed > 8MiB"
        sizes[key] = size
        if key == "04":
            idle_frames_rgba = {i: rgba for i, (rgba, _) in enumerate(frames)}
        print(f"ok: {fname} -> {SHEET_OF[key]} {sheet.size} "
              f"({sheet_path.stat().st_size // 1024} KiB)")

    total = sum(p.stat().st_size for p in out_dir.glob("*.png"))
    assert total <= 48 * 1024 * 1024, "all sheets > 48MiB"

    animations = {}
    for name, (key, seq, usage) in ANIMS.items():
        w, h = sizes[key]
        animations[name] = {
            "sheet": SHEET_OF[key],
            "frameW": w, "frameH": h, "cols": COLS,
            # 贴回统一画布：水平居中、底边对齐脚线。
            "box": {"x": (CANVAS_W - w) // 2, "y": CANVAS_H - h, "w": w, "h": h},
            "frames": [{"i": i, "ms": ms} for i, ms in seq],
            "loop": True,
        }

    # 拎起高度（艺术像素）：大于 walk 图集透明顶边距 31，保证拖拽像素超出 rest 窗口。
    DRAG_LIFT = 120
    animations["react-drag"]["box"]["y"] -= DRAG_LIFT

    # contentBox = idle 实际选用姿势的并集包围盒（不是整段拼版的并集）。
    union = None
    for i, _ms in ANIMS["idle"][1]:
        bb = idle_frames_rgba[i].getchannel("A").getbbox()
        assert bb
        union = bb if union is None else (
            min(union[0], bb[0]), min(union[1], bb[1]),
            max(union[2], bb[2]), max(union[3], bb[3]))
    x0, y0, x1, y1 = union
    ib = animations["idle"]["box"]
    content = {"x": ib["x"] + x0, "y": ib["y"] + y0, "w": x1 - x0, "h": y1 - y0}

    pack = {
        "schema": 1,
        "id": "zichuan-duo",
        "name": "知川双子",
        "author": "知川助手（用户确认形象 v1.1）",
        "license": "Proprietary",
        "pixelArt": False,
        "scale": 1,
        "canvas": {"w": CANVAS_W, "h": CANVAS_H},
        "anchor": {"x": CANVAS_W // 2, "baseline": CANVAS_H},
        "contentBox": content,
        # wide=contentBox：rest 窗口保持 idle 整格（与无 wide 时的并集一致），
        # 且不被 react-drag 的上移盒撑大；应用内点击区域语义不变。
        "hitBoxes": {"wide": content},
        "animations": animations,
        "states": {
            "idle": ["idle", "lounge"],
            "thinking": ["think"],
            "working": ["work"],
            "juggling": ["work"],
            "attention": ["cheer"],
            "error": ["confused"],
            "notification": ["ask"],
            "sleeping": ["sleep"],
            "waking": ["idle"],
        },
        # 随机双人互动只发生在闲置：45–150s 随机间隔；拥抱低频、轻吻最低频。
        "idlePool": {
            "anims": [
                {"anim": "pair-chat", "ms": 5200, "weight": 3},
                {"anim": "stretch", "ms": 4400, "weight": 2},
                {"anim": "headpat", "ms": 4400, "weight": 2},
                {"anim": "lounge", "ms": 4200, "weight": 2},
                {"anim": "pair-hug", "ms": 5200, "weight": 1},
                {"anim": "pair-kiss", "ms": 4600, "weight": 1},
            ],
            "everyMs": {"mean": 90000, "min": 45000, "max": 150000},
        },
        # 亲密动作声明：设置里「允许亲密动作」关闭时退出随机池（点按仍可触发）。
        "intimate": ["pair-hug", "pair-kiss"],
        "roam": {"anim": "walk", "faces": "front"},
        "reactions": {
            "tapLeft": "greet",
            "tapRight": "cheer",
            "tickle": "pair-kiss",
            "drag": "react-drag",
        },
        "sleep": {"afterMs": 90000},
    }
    (out_dir / "pack.json").write_text(
        json.dumps(pack, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    (anim_dir / "catalog.json").write_text(
        json.dumps({"version": "1.1", "pack": "zichuan-duo",
                    "note": "源 GIF 为 9 姿势拼版；运行时动画按 ANIMS 选帧重组，慢速交替。",
                    "entries": catalog,
                    "animations": {n: {"source": k, "frames": seq, "usage": u}
                                   for n, (k, seq, u) in ANIMS.items()}},
                   ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    # Dart 常量清单（MascotAssetCatalog 等价物）。
    dart = [
        "// GENERATED by tool/make_zichuan_duo_pack.py — do not edit by hand.",
        "// 知川双子素材清单：源 GIF 的真实透明度逐帧核验结果与运行时用途。",
        "// 源 GIF 是 9 姿势拼版；运行时动画一律走 assets/pets/zichuan-duo/",
        "// 的平铺 PNG 图集按帧重组，这里的 GIF 路径只是溯源记录，",
        "// 不作为运行时 UI 图片加载。",
        "",
        "/// One source sheet in the mascot asset catalog.",
        "class MascotAssetEntry {",
        "  const MascotAssetEntry({",
        "    required this.id,",
        "    required this.source,",
        "    required this.frameW,",
        "    required this.frameH,",
        "    required this.frames,",
        "    required this.frameMs,",
        "    required this.loop,",
        "    required this.hasTransparency,",
        "    required this.runtime,",
        "    required this.usage,",
        "  });",
        "",
        "  final String id;",
        "  final String source;",
        "  final int frameW;",
        "  final int frameH;",
        "  final int frames;",
        "  final int frameMs;",
        "  final bool loop;",
        "",
        "  /// Verified per frame from real alpha, not the GIF transparency index.",
        "  final bool hasTransparency;",
        "",
        "  /// Whether it ships in the runtime pack (opaque sources stay reference-only).",
        "  final bool runtime;",
        "  final String usage;",
        "}",
        "",
        "/// The frozen v1.1 dual-companion sources (角色A = 原图标人物, 角色B = 原创搭档).",
        "const mascotAssetCatalog = <MascotAssetEntry>[",
    ]
    for e in catalog:
        dart.append("  MascotAssetEntry(")
        dart.append(f"    id: '{e['id']}',")
        dart.append(f"    source: '{e['source']}',")
        dart.append(f"    frameW: {e['frameW']}, frameH: {e['frameH']},")
        dart.append(f"    frames: {e['frames']}, frameMs: {e['frameMs']},")
        dart.append(f"    loop: {str(e['loop']).lower()}, "
                    f"hasTransparency: {str(e['hasTransparency']).lower()}, "
                    f"runtime: {str(e['runtime']).lower()},")
        dart.append(f"    usage: '{e['usage']}',")
        dart.append("  ),")
    dart.append("];")
    dart.append("")
    (root / "app/lib/pets/mascot_asset_catalog.dart").write_text("\n".join(dart), encoding="utf-8")
    print(f"pack.json + {len(SHEET_OF)} sheets -> {out_dir}")
    print(f"catalog: {len(catalog)} entries ({sum(1 for e in catalog if e['runtime'])} runtime), "
          f"{len(animations)} animations")
    return 0


if __name__ == "__main__":
    sys.exit(main())