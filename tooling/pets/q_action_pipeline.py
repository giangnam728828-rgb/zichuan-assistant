#!/usr/bin/env python3
"""Q 版双角色动作帧构建管线（PET-Q-ASSET-BUILD-1 / P2）。

只处理「人工给定裁切框」的原始图：不生成角色、不猜边界、不重绘。每个框都必须
在 action-map.json 里标 reviewed=true，否则 --check 直接报错。

用法
----
    python3 tooling/pets/q_action_pipeline.py --check
    python3 tooling/pets/q_action_pipeline.py --init-map --source <原图>
    python3 tooling/pets/q_action_pipeline.py
    python3 tooling/pets/q_action_pipeline.py --self-test

输入
----
    artwork/pets/zichuan-q/action-map.json
    artwork/pets/zichuan-q/source/*.png

输出
----
    app/assets/pets/zichuan-q/manifest.json
    app/assets/pets/zichuan-q-a/**            + pack.json
    app/assets/pets/zichuan-q-b/**            + pack.json
    artwork/pets/zichuan-q/previews/contact-sheet.png
    artwork/pets/zichuan-q/build-report.json

约束（主方案 §4.3 / §2）
------------------------
* 原始图只读；
* 每帧同 canvas、同 anchor、脚底基线由 normalize() 统一；
* 每帧写 alphaBounds，动作写 hitBounds；
* 发饰不对称：不自动水平翻转，镜像必须由素材流程人工产出并复核；
* 框内不能干净分离时标 fail 并留原因，绝不假装成功。
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import sys
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
from expression_pipeline import (  # noqa: E402
    CANVAS,
    BOTTOM_MARGIN,
    MatteStats,
    clean_matte,
    load_rgba,
    normalize,
    qc,
)

ROOT = Path(__file__).resolve().parents[2]
ART = ROOT / "artwork" / "pets" / "zichuan-q"
SOURCE_DIR = ART / "source"
MAP = ART / "action-map.json"
PREVIEWS = ART / "previews"
REPORT = ART / "build-report.json"
ASSETS = ROOT / "app" / "assets" / "pets"

PACK_ID = "zichuan-q"
PACK_ID_RE = re.compile(r"^[a-z0-9][a-z0-9._-]*$")

ANCHOR = {"x": CANVAS[0] // 2, "baseline": CANVAS[1] - BOTTOM_MARGIN}

# 每个动作的帧数范围与是否循环（主方案 §4.2）。范围是最小门槛，不是上限。
ACTIONS: dict[str, dict] = {
    "idle_breathe": {"frames": (4, 6), "loop": True},
    # 眨眼是一次性动作；P2 交接包的 frames.json 同样标 loop=false。
    "idle_blink": {"frames": (2, 4), "loop": False},
    "start_walk": {"frames": (3, 5), "loop": False},
    "walk": {"frames": (8, 12), "loop": True},
    "stop_walk": {"frames": (3, 5), "loop": False},
    "turn": {"frames": (4, 6), "loop": False},
    "tap": {"frames": (2, 4), "loop": False},
    "wave": {"frames": (3, 6), "loop": False},
    "touch": {"frames": (2, 4), "loop": False},
    "drag_lift": {"frames": (2, 3), "loop": False},
    "drag_land": {"frames": (2, 3), "loop": False},
}
DIRECTIONS = {"front", "left", "right", "back"}
ACTORS = {"a", "b"}

# native PetPack 的状态 → 本管线动作名（缺哪个就不映射哪个）。
STATE_MAP = {
    "idle": ["idle_breathe"],
    "walk": ["walk"],
    "greet": ["wave"],
    "react-drag": ["drag_lift"],
}


class MapError(Exception):
    pass


@dataclass
class Frame:
    actor: str
    action: str
    direction: str
    order: int
    ms: int
    box: tuple[int, int, int, int]
    matte: bool
    reviewed: bool


@dataclass
class Build:
    frame: Frame
    image: Image.Image | None = None
    alpha_bounds: list[int] = field(default_factory=list)
    status: str = "pending"
    reasons: list[str] = field(default_factory=list)
    stats: MatteStats | None = None
    out_file: Path | None = None


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def rel(p: Path) -> str:
    """仓库内路径用相对形式；自检的临时目录原样返回。"""
    try:
        return str(p.relative_to(ROOT))
    except ValueError:
        return str(p)


def resolve_source(data: dict) -> Path:
    raw = Path(str(data.get("source", "")))
    return raw if raw.is_absolute() else ROOT / raw


def load_map(path: Path = MAP) -> dict:
    if not path.is_file():
        raise MapError(f"缺少 {path}（先跑 --init-map 再人工填框）")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as e:
        raise MapError(f"{path.name} 不是合法 JSON：{e}") from e
    if data.get("schema") != 1:
        raise MapError("action-map.schema 必须是 1")
    if not PACK_ID_RE.match(str(data.get("packId", ""))):
        raise MapError("action-map.packId 缺失或含非法字符")
    return data


def frames_of(data: dict) -> list[Frame]:
    raw = data.get("frames")
    if not isinstance(raw, list) or not raw:
        raise MapError("action-map.frames 必须是非空数组")
    out: list[Frame] = []
    for i, f in enumerate(raw):
        where = f"frames[{i}]"
        if not isinstance(f, dict):
            raise MapError(f"{where} 不是对象")
        actor, action, direction = f.get("actor"), f.get("action"), f.get("direction")
        if actor not in ACTORS:
            raise MapError(f"{where}.actor 必须是 a / b")
        if action not in ACTIONS:
            raise MapError(f"{where}.action 未知：{action!r}")
        if direction not in DIRECTIONS:
            raise MapError(f"{where}.direction 必须是 {sorted(DIRECTIONS)}")
        box = f.get("box")
        if not (isinstance(box, list) and len(box) == 4 and all(isinstance(v, int) for v in box)):
            raise MapError(f"{where}.box 必须是 [x, y, w, h] 四个整数")
        x, y, w, h = box
        if w <= 0 or h <= 0:
            raise MapError(f"{where}.box 的宽高必须为正")
        order, ms = f.get("order"), f.get("ms")
        if not isinstance(order, int) or order < 0:
            raise MapError(f"{where}.order 必须是非负整数")
        if not isinstance(ms, int) or ms <= 0 or ms > 5000:
            raise MapError(f"{where}.ms 必须是 1–5000 的整数")
        out.append(Frame(actor, action, direction, order, ms, (x, y, w, h),
                         bool(f.get("matte", True)), bool(f.get("reviewed", False))))
    return out


def validate(frames: list[Frame], source_size: tuple[int, int]) -> tuple[list[str], list[str]]:
    errors: list[str] = []
    warnings: list[str] = []
    sw, sh = source_size

    groups: dict[tuple[str, str, str], list[Frame]] = {}
    for f in frames:
        x, y, w, h = f.box
        if x < 0 or y < 0 or x + w > sw or y + h > sh:
            errors.append(f"{f.actor}/{f.action}/{f.direction}#{f.order}: box 超出原图 {sw}×{sh}")
        if not f.reviewed:
            errors.append(f"{f.actor}/{f.action}/{f.direction}#{f.order}: reviewed=false，未经人工复核")
        groups.setdefault((f.actor, f.action, f.direction), []).append(f)

    for (actor, action, direction), items in sorted(groups.items()):
        items = sorted(items, key=lambda v: v.order)
        orders = [v.order for v in items]
        if orders != list(range(len(items))):
            errors.append(f"{actor}/{action}/{direction}: order 必须从 0 连续，实际 {orders}")
        lo, _ = ACTIONS[action]["frames"]
        if len(items) < lo:
            warnings.append(f"{actor}/{action}/{direction}: 只有 {len(items)} 帧，规格要求至少 {lo}")
        if len(items) > 24:
            errors.append(f"{actor}/{action}/{direction}: {len(items)} 帧过多（上限 24）")
        for a, b in zip(items, items[1:]):
            if abs(a.ms - b.ms) > 400:
                warnings.append(f"{actor}/{action}/{direction}: 帧时长跳变 {a.ms}→{b.ms}ms，确认不是手误")

    for actor in sorted({f.actor for f in frames}):
        kinds = {k[1] for k in groups if k[0] == actor}
        if "walk" not in kinds:
            warnings.append(f"{actor}: 缺 walk，Q1 门槛不可能通过")
        if "start_walk" not in kinds and "walk" in kinds:
            warnings.append(f"{actor}: 有 walk 但缺 start_walk")
        if "stop_walk" not in kinds and "walk" in kinds:
            warnings.append(f"{actor}: 有 walk 但缺 stop_walk")

    return errors, warnings


def init_map(source: Path, cols: int = 4, rows: int = 4) -> int:
    if not source.is_file():
        print(f"缺少原图：{source}", file=sys.stderr)
        return 2
    with Image.open(source) as im:
        w, h = im.size
    cw, ch = w // cols, h // rows
    frames = []
    for r in range(rows):
        for c in range(cols):
            frames.append({
                "actor": "a", "action": "idle_breathe", "direction": "front",
                "order": r * cols + c, "ms": 180,
                "box": [c * cw, r * ch, cw, ch], "matte": True, "reviewed": False,
            })
    data = {
        "schema": 1, "packId": PACK_ID,
        "source": str(source.relative_to(ROOT)) if source.is_relative_to(ROOT) else str(source),
        "canvas": {"w": CANVAS[0], "h": CANVAS[1]},
        "actorNames": {"a": "棕发花朵少女", "b": "银蓝星星少女"},
        "frames": frames,
        "note": "候选框，全部 reviewed=false；逐帧改 actor/action/direction/order，人工复核后改 true。",
    }
    MAP.parent.mkdir(parents=True, exist_ok=True)
    MAP.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"已写入 {MAP}（{len(frames)} 个候选框，均待复核）")
    return 0


def build_frame(source: Image.Image, f: Frame) -> Build:
    b = Build(frame=f)
    x, y, w, h = f.box
    cell = source.crop((x, y, x + w, y + h))
    if f.matte:
        cell, stats = clean_matte(cell, already_cut=False)
    else:
        stats = MatteStats("未去背（map 指定 matte=false）", [0, 0, 0], 0, 0.0, 0.0, 0.0, 0)
    b.stats = stats
    quality, reasons = qc(cell, stats)
    b.reasons.extend(reasons)
    try:
        canvas, bounds, _ = normalize(cell)
    except ValueError as e:
        b.status = "fail"
        b.reasons.append(str(e))
        return b
    b.image = canvas
    b.alpha_bounds = [int(v) for v in bounds]
    ax, ay, aw, ah = bounds
    if ax <= 0 or ay <= 0 or ax + aw >= CANVAS[0] or ay + ah >= CANVAS[1]:
        b.reasons.append("统一画布后仍贴边")
        quality = "fail"
    b.status = "fail" if quality == "fail" else "ok"
    return b


def save_outputs(builds: list[Build], data: dict, out_assets: Path, out_previews: Path) -> dict:
    pack_id = str(data.get("packId", PACK_ID))
    actor_names = data.get("actorNames", {"a": "A", "b": "B"})
    by_actor: dict[str, list[Build]] = {"a": [], "b": []}
    for b in builds:
        if b.status == "ok" and b.image is not None:
            by_actor[b.frame.actor].append(b)

    manifest: dict = {
        "schema": 1,
        "packId": pack_id,
        "canvas": {"w": CANVAS[0], "h": CANVAS[1]},
        "anchor": dict(ANCHOR),
        "actors": {},
    }
    report: dict = {"frames": [], "packs": {}, "manifest": None, "contactSheet": None,
                    "warnings": data.get("_warnings", [])}

    for actor, items in by_actor.items():
        if not items:
            continue
        actor_id = f"{pack_id}-{actor}"
        actor_dir = out_assets / actor_id
        actor_dir.mkdir(parents=True, exist_ok=True)
        actions_out: dict = {}
        animations: dict = {}
        content: list[list[int]] = []
        idle_boxes: list[list[int]] = []

        groups: dict[tuple[str, str], list[Build]] = {}
        for b in items:
            groups.setdefault((b.frame.action, b.frame.direction), []).append(b)

        for (action, direction), frames in sorted(groups.items()):
            frames.sort(key=lambda v: v.frame.order)
            subdir = Path(action) / direction
            dst = actor_dir / subdir
            dst.mkdir(parents=True, exist_ok=True)

            sheet = Image.new("RGBA", (CANVAS[0] * len(frames), CANVAS[1]), (0, 0, 0, 0))
            frame_entries = []
            for i, b in enumerate(frames):
                name = f"frame_{i:03d}.png"
                b.image.save(dst / name, optimize=True)
                b.out_file = dst / name
                sheet.alpha_composite(b.image, (i * CANVAS[0], 0))
                frame_entries.append({
                    "file": f"{actor_id}/{subdir.as_posix()}/{name}",
                    "ms": b.frame.ms,
                    "alphaBounds": b.alpha_bounds,
                })
                content.append(b.alpha_bounds)
                if action.startswith("idle"):
                    idle_boxes.append(b.alpha_bounds)

            sheet_name = f"sheet_{action}_{direction}.png"
            sheet.save(dst / sheet_name, optimize=True)
            anim_name = action if direction == "front" else f"{action}-{direction}"
            animations[anim_name] = {
                "sheet": f"{subdir.as_posix()}/{sheet_name}",
                "frameW": CANVAS[0],
                "frameH": CANVAS[1],
                "cols": len(frames),
                "box": {"x": 0, "y": 0, "w": CANVAS[0], "h": CANVAS[1]},
                "frames": [{"i": i, "ms": b.frame.ms} for i, b in enumerate(frames)],
                "loop": bool(ACTIONS[action]["loop"]),
            }
            entry = actions_out.setdefault(action, {"loop": bool(ACTIONS[action]["loop"]), "directions": {}})
            entry["directions"][direction] = {
                "frameMs": [b.frame.ms for b in frames],
                "frames": frame_entries,
            }
            report["frames"].extend({
                "actor": actor, "action": action, "direction": direction,
                "order": b.frame.order,
                "file": rel(b.out_file) if b.out_file else None,
                "alphaBounds": b.alpha_bounds,
                "status": b.status, "reasons": b.reasons,
                "matte": {
                    "method": b.stats.method if b.stats else "",
                    "backgroundCoverage": b.stats.background_coverage if b.stats else None,
                    "foregroundRatio": b.stats.foreground_ratio if b.stats else None,
                    "removedIslands": b.stats.removed_islands if b.stats else None,
                },
            } for b in frames)

        union = [min(v[0] for v in content), min(v[1] for v in content),
                 max(v[0] + v[2] for v in content), max(v[1] + v[3] for v in content)]
        content_box = {"x": union[0], "y": union[1], "w": union[2] - union[0], "h": union[3] - union[1]}
        idle_union = (
            [min(v[0] for v in idle_boxes), min(v[1] for v in idle_boxes),
             max(v[0] + v[2] for v in idle_boxes), max(v[1] + v[3] for v in idle_boxes)]
            if idle_boxes else union
        )

        states = {}
        for state, names in STATE_MAP.items():
            have = [n for n in names if n in animations]
            if have:
                states[state] = have

        pack = {
            "schema": 1, "id": actor_id,
            "name": f"{actor_names.get(actor, actor)}（Q 版构建）",
            "author": "知川助手（素材由用户/ChatGPT 提供）",
            "license": "Proprietary", "pixelArt": False, "scale": 1,
            "canvas": {"w": CANVAS[0], "h": CANVAS[1]},
            "anchor": dict(ANCHOR),
            "contentBox": content_box,
            "hitBoxes": {"wide": {"x": idle_union[0], "y": idle_union[1],
                                  "w": idle_union[2] - idle_union[0],
                                  "h": idle_union[3] - idle_union[1]}},
            "animations": animations,
            "states": states,
        }
        (actor_dir / "pack.json").write_text(json.dumps(pack, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        manifest["actors"][actor] = {"name": actor_names.get(actor, actor), "actions": actions_out}
        report["packs"][actor] = rel(actor_dir / "pack.json")

    manifest_path = out_assets / pack_id / "manifest.json"
    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    report["manifest"] = rel(manifest_path)

    out_previews.mkdir(parents=True, exist_ok=True)
    contact_sheet(builds, out_previews / "contact-sheet.png")
    report["contactSheet"] = rel(out_previews / "contact-sheet.png")
    return report


def contact_sheet(builds: list[Build], path: Path, cols: int = 6) -> None:
    ok = [b for b in builds if b.image is not None]
    if not ok:
        return
    thumb = (160, 180)
    rows = (len(ok) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * thumb[0], rows * (thumb[1] + 22)), (245, 245, 245))
    draw = ImageDraw.Draw(sheet)
    for i, b in enumerate(ok):
        im = b.image.copy()
        im.thumbnail(thumb, Image.LANCZOS)
        x = (i % cols) * thumb[0]
        y = (i // cols) * (thumb[1] + 22)
        bg = Image.new("RGB", thumb, (255, 255, 255))
        bg.paste(im, ((thumb[0] - im.width) // 2, (thumb[1] - im.height) // 2), im)
        sheet.paste(bg, (x, y))
        draw.text((x + 4, y + thumb[1] + 4),
                  f"{b.frame.actor} {b.frame.action} #{b.frame.order}", fill=(20, 20, 20))
    sheet.save(path, optimize=True)


def run(map_path: Path = MAP, out_assets: Path = ASSETS, out_previews: Path = PREVIEWS,
        report_path: Path = REPORT) -> int:
    data = load_map(map_path)
    source_path = resolve_source(data)
    if not source_path.is_file():
        print(f"缺少原图：{source_path}", file=sys.stderr)
        return 2
    source = load_rgba(source_path).convert("RGBA")
    frames = frames_of(data)
    errors, warnings = validate(frames, source.size)
    data["_warnings"] = warnings
    if errors:
        for e in errors:
            print(f"ERROR {e}", file=sys.stderr)
        return 2

    builds = [build_frame(source, f) for f in frames]
    failed = [b for b in builds if b.status == "fail"]
    for b in failed:
        print(f"FAIL {b.frame.actor}/{b.frame.action}/{b.frame.direction}#{b.frame.order}: "
              f"{'; '.join(b.reasons)}", file=sys.stderr)

    report = save_outputs(builds, data, out_assets, out_previews)
    report["source"] = {"path": str(source_path), "sha256": sha256(source_path),
                        "width": source.width, "height": source.height}
    report["map"] = {"path": str(map_path), "sha256": sha256(map_path)}
    report["counts"] = {"frames": len(builds), "ok": len([b for b in builds if b.status == "ok"]),
                        "fail": len(failed), "warnings": len(warnings)}
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"frames: {len(builds)}  ok: {report['counts']['ok']}  fail: {len(failed)}  warnings: {len(warnings)}")
    for w in warnings:
        print(f"WARN {w}")
    print(f"report: {report_path}")
    return 0 if not failed else 1


# ── 直接导入：已复核的逐帧 PNG（不再裁切 / 不再去背） ────────────────────────

ALPHA_THRESHOLD = 10


def alpha_bounds_at(alpha: np.ndarray, threshold: int) -> list[int] | None:
    """可见像素包围盒 [x, y, w, h]（XYWH），阈值只影响边缘像素口径。"""
    ys, xs = np.where(alpha > threshold)
    if xs.size == 0:
        return None
    return [int(xs.min()), int(ys.min()), int(xs.max() - xs.min() + 1), int(ys.max() - ys.min() + 1)]


def alpha_bounds_of(alpha: np.ndarray) -> list[int] | None:
    return alpha_bounds_at(alpha, ALPHA_THRESHOLD)


def union_of(boxes: list[list[int]]) -> list[int]:
    """[x, y, w, h] 形式的并集。"""
    x1 = min(b[0] for b in boxes)
    y1 = min(b[1] for b in boxes)
    x2 = max(b[0] + b[2] for b in boxes)
    y2 = max(b[1] + b[3] for b in boxes)
    return [x1, y1, x2 - x1, y2 - y1]


def stable_hit(union: list[int]) -> dict:
    """角色级固定命中框：所有帧并集再内缩。发梢摆动不改变触摸区。"""
    x, y, w, h = union
    ix = max(1, round(w * 0.06))
    iy = max(1, round(h * 0.02))
    return {"x": x + ix, "y": y + iy, "w": w - 2 * ix, "h": h - iy}


def checker(size: tuple[int, int], step: int = 12) -> Image.Image:
    im = Image.new("RGB", size, (236, 236, 236))
    d = ImageDraw.Draw(im)
    for y in range(0, size[1], step):
        for x in range(0, size[0], step):
            if (x // step + y // step) % 2 == 0:
                d.rectangle((x, y, x + step - 1, y + step - 1), fill=(214, 214, 214))
    return im


def gif_preview(frames: list[Image.Image], path: Path, ms: int) -> None:
    """构建后预览：帧像素不动，只铺一层棋盘底说明透明区。"""
    pal = []
    for im in frames:
        bg = checker(im.size)
        bg.paste(im, (0, 0), im)
        pal.append(bg.quantize(colors=255, method=Image.Quantize.MEDIANCUT))
    path.parent.mkdir(parents=True, exist_ok=True)
    pal[0].save(path, save_all=True, append_images=pal[1:], duration=ms, loop=0, disposal=2)


def import_walk(src: Path, out_assets: Path, out_previews: Path, report_path: Path) -> int:
    """把已复核的 walk_left / walk_right 逐帧 PNG 直接接入，不做任何像素变换。"""
    errors: list[str] = []
    warnings: list[str] = []
    groups: dict[tuple[str, str], dict] = {}

    for actor_dir in sorted(p for p in src.glob("character_*") if p.is_dir()):
        name = actor_dir.name
        actor = "a" if name.endswith("_a") else ("b" if name.endswith("_b") else None)
        if actor is None:
            warnings.append(f"跳过未知目录 {name}")
            continue
        for action_dir in sorted(p for p in actor_dir.iterdir() if p.is_dir() and p.name.startswith("walk_")):
            meta_path = action_dir / "frames.json"
            where = f"{name}/{action_dir.name}"
            if not meta_path.is_file():
                errors.append(f"{where}: 缺 frames.json")
                continue
            try:
                meta = json.loads(meta_path.read_text(encoding="utf-8"))
            except json.JSONDecodeError as e:
                errors.append(f"{where}: frames.json 非法：{e}")
                continue
            direction = meta.get("direction")
            if direction not in ("left", "right"):
                errors.append(f"{where}: direction 必须是 left/right")
                continue
            if action_dir.name != f"walk_{direction}":
                errors.append(f"{where}: 目录名与 direction={direction} 不一致")
            if meta.get("action") != action_dir.name:
                errors.append(f"{where}: action 字段 {meta.get('action')!r} 与目录不符")
            if meta.get("canvas") != [CANVAS[0], CANVAS[1]]:
                errors.append(f"{where}: canvas {meta.get('canvas')} != {list(CANVAS)}")
            anchor = meta.get("anchor") or {}
            if int(anchor.get("x", -1)) != ANCHOR["x"] or int(anchor.get("baseline_y", -1)) != ANCHOR["baseline"]:
                errors.append(f"{where}: anchor {anchor} != {ANCHOR}")
            frame_ms = meta.get("frame_ms")
            if not isinstance(frame_ms, int) or frame_ms <= 0:
                errors.append(f"{where}: frame_ms 非法")
                continue

            frames = meta.get("frames") or []
            if len(frames) != 8:
                errors.append(f"{where}: 期望 8 帧，实际 {len(frames)}")
            entries = []
            hashes = set()
            for expect, f in enumerate(frames):
                if f.get("order") != expect:
                    errors.append(f"{where}: order 必须 0..7，位置 {expect} 是 {f.get('order')}")
                p = action_dir / str(f.get("file"))
                if not p.is_file():
                    errors.append(f"{where}: 缺文件 {f.get('file')}")
                    continue
                if f.get("ms") != frame_ms:
                    errors.append(f"{where}/{p.name}: ms {f.get('ms')} != frame_ms {frame_ms}")
                digest = sha256(p)
                if digest in hashes:
                    errors.append(f"{where}/{p.name}: 与同组其他帧重复")
                hashes.add(digest)
                with Image.open(p) as im:
                    if im.size != CANVAS or im.mode != "RGBA":
                        errors.append(f"{where}/{p.name}: {im.size} {im.mode}，要求 {CANVAS} RGBA")
                    arr = np.array(im.convert("RGBA"))
                a = arr[:, :, 3]
                corners = [int(a[0, 0]), int(a[0, -1]), int(a[-1, 0]), int(a[-1, -1])]
                if any(corners):
                    errors.append(f"{where}/{p.name}: 四角 Alpha {corners} 不为 0")
                real = alpha_bounds_of(a)
                declared = f.get("alphaBounds")
                if real is None:
                    errors.append(f"{where}/{p.name}: 全透明")
                    continue
                if list(declared or []) != real:
                    errors.append(f"{where}/{p.name}: alphaBounds {declared} != 实测 {real}")
                last = int(np.where(a > ALPHA_THRESHOLD)[0].max())
                if last != ANCHOR["baseline"] - 1:
                    errors.append(f"{where}/{p.name}: 最后不透明行 {last} != {ANCHOR['baseline'] - 1}")
                entries.append({
                    "order": expect, "path": p, "ms": frame_ms,
                    "alphaBounds": real, "sha256": digest,
                })
            if len(entries) == len(frames) and entries:
                groups[(actor, direction)] = {
                    "meta": meta, "entries": entries, "dir": action_dir, "where": where,
                }

    if errors:
        for e in errors:
            print(f"ERROR {e}", file=sys.stderr)
        print(f"校验失败：{len(errors)} 项；未写入任何 assets。", file=sys.stderr)
        return 2

    # 每人一份 pack：walk_left / walk_right 两个动画；hitBounds 用全部帧并集内缩。
    manifest: dict = {
        "schema": 1, "packId": PACK_ID,
        "canvas": {"w": CANVAS[0], "h": CANVAS[1]},
        "anchor": dict(ANCHOR),
        "hitBoundsPolicy": "per-actor union of all imported walk frames, inset 6% horizontally / 2% top; not per-frame",
        "actors": {},
    }
    report: dict = {"mode": "import", "frames": [], "packs": {}, "previews": {}, "warnings": warnings}

    for actor in ("a", "b"):
        mine = {d: groups[(actor, d)] for d in ("left", "right") if (actor, d) in groups}
        if not mine:
            warnings.append(f"{actor}: 没有 walk 数据，跳过")
            continue
        actor_id = f"{PACK_ID}-{actor}"
        actor_dir = out_assets / actor_id
        if actor_dir.exists():
            shutil.rmtree(actor_dir)
        actor_dir.mkdir(parents=True)

        all_boxes = [e["alphaBounds"] for g in mine.values() for e in g["entries"]]
        union = union_of(all_boxes)
        hit = stable_hit(union)
        animations: dict = {}
        actions_out: dict = {}
        previews = []

        for direction, g in mine.items():
            dst = actor_dir / f"walk_{direction}"
            dst.mkdir(parents=True)
            sheet = Image.new("RGBA", (CANVAS[0] * len(g["entries"]), CANVAS[1]), (0, 0, 0, 0))
            frame_entries = []
            frames_for_gif = []
            for i, e in enumerate(sorted(g["entries"], key=lambda v: v["order"])):
                name = f"frame_{i:03d}.png"
                shutil.copy2(e["path"], dst / name)
                with Image.open(e["path"]) as im:
                    frame = im.convert("RGBA")
                sheet.alpha_composite(frame, (i * CANVAS[0], 0))
                frames_for_gif.append(frame)
                frame_entries.append({
                    "file": f"{actor_id}/walk_{direction}/{name}",
                    "ms": e["ms"],
                    "alphaBounds": e["alphaBounds"],
                })
            # native PetPack 只接受同级文件名：sheet 不能带子目录。
            sheet_name = f"walk_{direction}.png"
            sheet.save(actor_dir / sheet_name, optimize=True)
            animations[f"walk_{direction}"] = {
                "sheet": sheet_name,
                "frameW": CANVAS[0], "frameH": CANVAS[1], "cols": len(g["entries"]),
                "box": {"x": 0, "y": 0, "w": CANVAS[0], "h": CANVAS[1]},
                "frames": [{"i": i, "ms": e["ms"]} for i, e in enumerate(sorted(g["entries"], key=lambda v: v["order"]))],
                "loop": True,
            }
            actions_out.setdefault("walk", {"loop": True, "directions": {}})["directions"][direction] = {
                "frameMs": [e["ms"] for e in sorted(g["entries"], key=lambda v: v["order"])],
                "frames": frame_entries,
            }
            gif = out_previews / f"walk-{actor}-{direction}.gif"
            gif_preview(frames_for_gif, gif, g["entries"][0]["ms"])
            previews.append(rel(gif))
            report["frames"].extend({
                "actor": actor, "action": "walk", "direction": direction,
                "order": e["order"], "file": f"{actor_id}/walk_{direction}/frame_{e['order']:03d}.png",
                "alphaBounds": e["alphaBounds"], "ms": e["ms"], "sha256": e["sha256"],
            } for e in sorted(g["entries"], key=lambda v: v["order"]))

        pack = {
            "schema": 1, "id": actor_id,
            "name": f"{'棕发花朵少女' if actor == 'a' else '银蓝星星少女'}（P1 walk 批次）",
            "author": "知川助手（素材由用户/ChatGPT 提供）",
            "license": "Proprietary", "pixelArt": False, "scale": 1,
            "canvas": {"w": CANVAS[0], "h": CANVAS[1]},
            "anchor": dict(ANCHOR),
            "contentBox": {"x": union[0], "y": union[1], "w": union[2], "h": union[3]},
            "hitBoxes": {"wide": hit},
            "animations": animations,
            "states": {"walk": ["walk_left"]},
        }
        (actor_dir / "pack.json").write_text(json.dumps(pack, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        manifest["actors"][actor] = {
            "name": pack["name"],
            "hitBounds": hit,
            "actions": actions_out,
        }
        report["packs"][actor] = rel(actor_dir / "pack.json")
        report["previews"][actor] = previews

    manifest_path = out_assets / PACK_ID / "manifest.json"
    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    report["manifest"] = rel(manifest_path)
    report["source"] = {"dir": str(src), "frames": sum(len(g["entries"]) for g in groups.values())}
    report["counts"] = {
        "frames": sum(len(g["entries"]) for g in groups.values()),
        "actors": len(manifest["actors"]),
        "errors": 0,
        "warnings": len(warnings),
    }
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    for actor, data in manifest["actors"].items():
        hb = data["hitBounds"]
        print(f"{actor}: hitBounds=({hb['x']},{hb['y']},{hb['w']}x{hb['h']}) "
              f"actions={list(data['actions'])}")
    print(f"frames: {report['counts']['frames']}  actors: {report['counts']['actors']}  "
          f"warnings: {len(warnings)}")
    for w in warnings:
        print(f"WARN {w}")
    print(f"manifest: {manifest_path}")
    return 0


# ── P2 正式动作包：逐角色 / 逐动作 / 逐方向导入 ─────────────────────────────
#
# 与上面的 --import-dir（P1 walk 批次）并存：
#   * --import-dir 保持原行为，只认 walk_left / walk_right，写入 walk_left/right；
#   * --import-p2 读 2026-12-09 交接包的 pet_q_assets/，导入全部正式动作组；
#   * walk-v2 是冻结归档，只校验 SHA256，绝不重写；
#   * walk_v3 单独成为 manifest 动作，标记 runtime candidate，供后续 P4 接入。

P2_SCHEMA = 2
P2_VERSION = "p2-2026-12-09-final-cleanup-1"
P2_SOURCE_LABEL = (
    "zhichuan_AB_Q_assets_joint_handoff_2026-12-08/2026-12-09_P2补齐与收尾/pet_q_assets"
)
P2_BASELINE = ROOT / "tooling" / "pets" / "fixtures" / "p2_asset_baseline.json"
P2_REPORT = ROOT / "artwork" / "pets" / "zichuan-q" / "p2-import-report.json"
P2_PUBSPEC = ROOT / "app" / "pubspec.yaml"

P2_ACTORS: dict[str, dict] = {
    "character_a": {"id": "a", "letter": "a", "name": "棕发花朵少女"},
    "character_b": {"id": "b", "letter": "b", "name": "银蓝星星少女"},
}

# 正式动作组。front 动作的帧直接放在动作目录；多方向动作在 action/<direction>/。
P2_ACTION_SPECS: dict[str, dict] = {
    "idle_breathe": {"directions": ["front"], "loop": True, "frame_ms": 200},
    "idle_blink": {"directions": ["front"], "loop": False, "frame_ms": 100},
    "start_walk": {"directions": ["left", "right"], "loop": False, "frame_ms": 110},
    "stop_walk": {"directions": ["left", "right"], "loop": False, "frame_ms": 110},
    "walk_v3": {"directions": ["left", "right"], "loop": True, "frame_ms": 110},
    "turn": {"directions": ["front_left", "front_right"], "loop": False, "frame_ms": 120},
    "tap": {"directions": ["front"], "loop": False, "frame_ms": 130},
    "wave": {"directions": ["front"], "loop": False, "frame_ms": 150},
    "touch": {"directions": ["front"], "loop": False, "frame_ms": 130},
    "drag_lift": {"directions": ["front"], "loop": False, "frame_ms": 150},
    "drag_land": {"directions": ["front"], "loop": False, "frame_ms": 150},
}

# 官方正式清单的逐动作帧数；B wave 是 4 帧，不凑 5 帧。
P2_FRAME_COUNTS: dict[tuple[str, str], int | dict[str, int]] = {
    ("idle_breathe", "front"): 4,
    ("idle_blink", "front"): 3,
    ("start_walk", "left"): 4,
    ("start_walk", "right"): 4,
    ("stop_walk", "left"): 4,
    ("stop_walk", "right"): 4,
    ("walk_v3", "left"): 8,
    ("walk_v3", "right"): 8,
    ("turn", "front_left"): 6,
    ("turn", "front_right"): 6,
    ("tap", "front"): 3,
    ("wave", "front"): {"a": 5, "b": 4},
    ("touch", "front"): 3,
    ("drag_lift", "front"): 3,
    ("drag_land", "front"): 3,
}

# 冻结的 walk-v2：源目录名 → manifest 动作/方向。PNG 是 000.png…007.png，不带角色前缀。
P2_LEGACY_WALK: dict[str, dict] = {
    "walk_left": {"action": "walk", "direction": "left", "loop": True, "frame_ms": 110, "count": 8},
    "walk_right": {"action": "walk", "direction": "right", "loop": True, "frame_ms": 110, "count": 8},
}

P2_AIRBORNE_ACTIONS = {"drag_lift", "drag_land"}


@dataclass
class P2Group:
    actor_id: str
    actor_dir_name: str
    letter: str
    source_action: str
    action: str
    direction: str
    loop: bool
    frame_ms: int
    count: int
    dir: Path
    frozen_walk_v2: bool = False
    airborne: bool = False
    records: list[dict] = field(default_factory=list)


def _p2_expected_count(action: str, direction: str, actor_id: str) -> int:
    value = P2_FRAME_COUNTS[(action, direction)]
    if isinstance(value, dict):
        return int(value[actor_id])
    return int(value)


def _p2_group_specs(actor_dir_name: str, actor_dir: Path) -> list[P2Group]:
    actor = P2_ACTORS[actor_dir_name]
    out: list[P2Group] = []
    for action, spec in P2_ACTION_SPECS.items():
        directions = list(spec["directions"])
        if directions == ["front"]:
            out.append(P2Group(
                actor_id=actor["id"], actor_dir_name=actor_dir_name, letter=actor["letter"],
                source_action=action, action=action, direction="front",
                loop=bool(spec["loop"]), frame_ms=int(spec["frame_ms"]),
                count=_p2_expected_count(action, "front", actor["id"]),
                dir=actor_dir / action, airborne=action in P2_AIRBORNE_ACTIONS,
            ))
        else:
            for direction in directions:
                out.append(P2Group(
                    actor_id=actor["id"], actor_dir_name=actor_dir_name, letter=actor["letter"],
                    source_action=action, action=action, direction=direction,
                    loop=bool(spec["loop"]), frame_ms=int(spec["frame_ms"]),
                    count=_p2_expected_count(action, direction, actor["id"]),
                    dir=actor_dir / action / direction, airborne=action in P2_AIRBORNE_ACTIONS,
                ))
    for source_action, spec in P2_LEGACY_WALK.items():
        out.append(P2Group(
            actor_id=actor["id"], actor_dir_name=actor_dir_name, letter=actor["letter"],
            source_action=source_action, action=str(spec["action"]), direction=str(spec["direction"]),
            loop=bool(spec["loop"]), frame_ms=int(spec["frame_ms"]), count=int(spec["count"]),
            dir=actor_dir / source_action, frozen_walk_v2=True,
        ))
    return out


def _p2_declared_bounds(frame: dict, actual: list[int] | None, where: str,
                        frozen_walk_v2: bool) -> tuple[list[int] | None, str | None, list[str]]:
    """把 frames.json 的 LTRB / XYWH 两种写法归一为 XYWH。

    交接包同时存在两种历史写法：
      * 新动作：alphaBounds 是 LTRB，另有 alphaBounds_xywh；
      * 冻结 walk-v2：只有 alphaBounds，且它本身就是 XYWH。
    有 alphaBounds_xywh 时按 LTRB 解释 alphaBounds；否则用实测包围盒判定
    唯一解释，绝不把 XYWH 当 LTRB 静默转换。
    """
    errors: list[str] = []
    raw = frame.get("alphaBounds")
    xywh = frame.get("alphaBounds_xywh")
    if raw is not None and not (
        isinstance(raw, list) and len(raw) == 4 and all(isinstance(v, int) for v in raw)
    ):
        return None, None, [f"{where}: alphaBounds 必须是 4 个整数"]
    if xywh is not None:
        if not (isinstance(xywh, list) and len(xywh) == 4 and all(isinstance(v, int) for v in xywh)):
            return None, None, [f"{where}: alphaBounds_xywh 必须是 4 个整数（XYWH）"]
        if raw is not None:
            left, top, right, bottom = raw
            if right <= left or bottom <= top:
                errors.append(f"{where}: alphaBounds LTRB 宽高必须为正：{raw}")
            elif list(xywh) != [left, top, right - left, bottom - top]:
                errors.append(f"{where}: alphaBounds(LTRB) 与 alphaBounds_xywh 不一致：{raw} vs {xywh}")
        return list(xywh), "xywh", errors
    if raw is None:
        return None, None, [f"{where}: 缺 alphaBounds / alphaBounds_xywh"]
    if actual is None:
        return None, None, [f"{where}: 无实测包围盒，无法判定 alphaBounds 是 LTRB 还是 XYWH"]

    as_xywh = list(raw)
    converted: list[int] | None = None
    left, top, right, bottom = raw
    if right > left and bottom > top:
        converted = [left, top, right - left, bottom - top]
    candidates = [("xywh", as_xywh)]
    if converted is not None and converted != as_xywh:
        candidates.append(("ltrb", converted))
    exact = [c for c in candidates if c[1] == actual]
    if exact:
        return exact[0][1], exact[0][0], errors
    if frozen_walk_v2:
        close = [c for c in candidates if max(abs(c[1][i] - actual[i]) for i in range(4)) <= 2]
        if close:
            return close[0][1], close[0][0], errors
    details = "; ".join(f"{fmt}={box}" for fmt, box in candidates)
    errors.append(f"{where}: 无法把 alphaBounds {raw} 归一为实测 {actual}（候选：{details}）")
    return None, None, errors


def _p2_png_facts(path: Path, where: str) -> tuple[list[int] | None, list[str]]:
    errors: list[str] = []
    if not path.is_file():
        return None, [f"{where}: 缺文件 {path.name}"]
    try:
        with Image.open(path) as im:
            if im.format != "PNG":
                errors.append(f"{where}: 不是 PNG（{im.format}）")
            if im.size != CANVAS:
                errors.append(f"{where}: 尺寸 {im.size} != {CANVAS}")
            if im.mode != "RGBA":
                errors.append(f"{where}: 模式 {im.mode} != RGBA")
            arr = np.array(im.convert("RGBA"))
    except Exception as e:  # noqa: BLE001 - 资源损坏要给出明确原因
        return None, [f"{where}: 无法读取 PNG：{e}"]
    alpha = arr[:, :, 3]
    corners = [int(alpha[0, 0]), int(alpha[0, -1]), int(alpha[-1, 0]), int(alpha[-1, -1])]
    if any(corners):
        errors.append(f"{where}: 四角 Alpha {corners} 不为 0")
    border = np.concatenate([alpha[0, :], alpha[-1, :], alpha[:, 0], alpha[:, -1]])
    if int(border.max()) != 0:
        errors.append(f"{where}: 画布最外圈存在不透明像素（Alpha max {int(border.max())}）")
    bounds = alpha_bounds_at(alpha, 0)
    if bounds is None:
        errors.append(f"{where}: 全透明，没有可见角色")
    return bounds, errors


def _p2_validate_group(group: P2Group) -> tuple[list[dict], list[str], list[str], list[dict]]:
    errors: list[str] = []
    warnings: list[str] = []
    mismatches: list[dict] = []
    where = f"{group.actor_dir_name}/{group.source_action}"
    if not group.dir.is_dir():
        return [], [f"{where}: 缺目录"], warnings, mismatches
    meta_path = group.dir / "frames.json"
    if not meta_path.is_file():
        return [], [f"{where}: 缺 frames.json"], warnings, mismatches
    try:
        meta = json.loads(meta_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as e:
        return [], [f"{where}: frames.json 非法：{e}"], warnings, mismatches
    if not isinstance(meta, dict):
        return [], [f"{where}: frames.json 顶层必须是对象"], warnings, mismatches

    if meta.get("action") != group.source_action:
        errors.append(f"{where}: frames.json.action {meta.get('action')!r} != {group.source_action!r}")
    if meta.get("direction") != group.direction:
        errors.append(f"{where}: frames.json.direction {meta.get('direction')!r} != {group.direction!r}")
    who = meta.get("actor", meta.get("character"))
    if who is not None and who != group.actor_dir_name:
        errors.append(f"{where}: frames.json.actor/character {who!r} != {group.actor_dir_name!r}")
    if meta.get("canvas") != [CANVAS[0], CANVAS[1]]:
        errors.append(f"{where}: canvas {meta.get('canvas')} != {list(CANVAS)}")
    anchor = meta.get("anchor") or {}
    if int(anchor.get("x", -1)) != ANCHOR["x"] or int(anchor.get("baseline_y", -1)) != ANCHOR["baseline"]:
        errors.append(f"{where}: anchor {anchor} != {ANCHOR}")
    if meta.get("frame_ms") != group.frame_ms:
        errors.append(f"{where}: frame_ms {meta.get('frame_ms')} != {group.frame_ms}")
    if bool(meta.get("loop")) != group.loop:
        errors.append(f"{where}: loop {meta.get('loop')} != {group.loop}")

    frames = meta.get("frames")
    if not isinstance(frames, list):
        return [], errors + [f"{where}: frames 必须是数组"], warnings, mismatches
    if len(frames) != group.count:
        errors.append(f"{where}: 期望 {group.count} 帧，实际 {len(frames)} 帧")
    orders = [f.get("order") for f in frames]
    if orders != list(range(len(frames))):
        errors.append(f"{where}: order 必须从 0 连续，实际 {orders}")

    expected_names: set[str] = set()
    records: list[dict] = []
    hashes: set[str] = set()
    for expect, frame in enumerate(frames):
        if not isinstance(frame, dict):
            errors.append(f"{where}: frames[{expect}] 不是对象")
            continue
        order = frame.get("order")
        if order != expect:
            errors.append(f"{where}: frames[{expect}].order {order!r} != {expect}")
            continue
        name = f"{order:03d}.png" if group.frozen_walk_v2 else (
            f"{group.letter}_{group.source_action}_{group.direction}_{order:03d}.png"
        )
        expected_names.add(name)
        if frame.get("file") != name:
            errors.append(f"{where}: frames[{expect}].file {frame.get('file')!r} != {name!r}")
        frame_ms = frame.get("ms")
        if frame_ms != group.frame_ms:
            errors.append(f"{where}/{name}: ms {frame_ms!r} != {group.frame_ms}")
        path = group.dir / name
        actual, png_errors = _p2_png_facts(path, f"{where}/{name}")
        errors.extend(png_errors)
        if actual is None:
            continue
        declared, declared_format, declared_errors = _p2_declared_bounds(
            frame, actual, f"{where}/{name}", group.frozen_walk_v2
        )
        errors.extend(declared_errors)
        if declared is not None and declared != actual:
            diff = [abs(declared[i] - actual[i]) for i in range(4)]
            if group.frozen_walk_v2 and max(diff) <= 2:
                mismatches.append({
                    "actor": group.actor_id, "action": group.action, "direction": group.direction,
                    "order": order, "file": name, "declared": declared, "measured": actual,
                    "declaredFormat": declared_format,
                    "note": "冻结 walk-v2 的 frames.json 按更严阈值计算，声明比实测窄 1–2px；原始 PNG 未改动",
                })
            else:
                errors.append(f"{where}/{name}: 声明 alphaBounds {declared} != 实测 {actual}")
        if actual[0] < 0 or actual[1] < 0 or actual[0] + actual[2] > CANVAS[0] or actual[1] + actual[3] > CANVAS[1]:
            errors.append(f"{where}/{name}: alphaBounds {actual} 超出画布")
        bottom = actual[1] + actual[3]
        if group.airborne:
            if bottom > ANCHOR["baseline"]:
                errors.append(f"{where}/{name}: 离地动作 last opaque row {bottom} 超过基线 {ANCHOR['baseline']}")
        elif bottom != ANCHOR["baseline"]:
            errors.append(f"{where}/{name}: 脚底 {bottom} != baseline {ANCHOR['baseline']}")
        digest = sha256(path)
        if digest in hashes:
            errors.append(f"{where}/{name}: 与同组其他帧重复（SHA256）")
        hashes.add(digest)
        records.append({
            "order": order, "path": path, "file": name, "ms": int(frame_ms),
            "alphaBounds": actual, "declared": declared, "declaredFormat": declared_format,
            "sha256": digest,
        })

    actual_pngs = {p.name for p in group.dir.glob("*.png")}
    extra = sorted(actual_pngs - expected_names)
    if extra:
        errors.append(f"{where}: 存在多余 PNG（未在 frames.json 声明）：{extra}")
    if len(records) != group.count:
        errors.append(f"{where}: 有效帧 {len(records)} != 期望 {group.count}")
    group.records = sorted(records, key=lambda r: r["order"])
    return group.records, errors, warnings, mismatches


def _p2_mirror_check(groups: list[P2Group]) -> tuple[list[str], list[str]]:
    """左右方向必须是分别绘制；整组水平镜像或左右帧完全相同都判失败。"""
    errors: list[str] = []
    warnings: list[str] = []
    by_actor_action: dict[tuple[str, str, str], P2Group] = {
        (g.actor_id, g.action, g.direction): g for g in groups
    }
    for actor in ("a", "b"):
        for action in ("start_walk", "stop_walk", "walk", "walk_v3"):
            left = by_actor_action.get((actor, action, "left"))
            right = by_actor_action.get((actor, action, "right"))
            if not left or not right or not left.records or not right.records:
                continue
            if len(left.records) != len(right.records):
                continue
            same = 0
            mirrored = 0
            for lrec, rrec in zip(left.records, right.records):
                with Image.open(lrec["path"]) as im:
                    la = np.array(im.convert("RGBA"))
                with Image.open(rrec["path"]) as im:
                    ra = np.array(im.convert("RGBA"))
                if np.array_equal(la, ra):
                    same += 1
                if np.array_equal(ra, np.fliplr(la)):
                    mirrored += 1
            n = len(left.records)
            if same == n:
                errors.append(f"{actor}/{action}: 左右方向帧完全相同，疑似复制而非独立绘制")
            elif same:
                warnings.append(f"{actor}/{action}: {same}/{n} 组左右帧完全相同，请复核")
            if mirrored == n:
                errors.append(f"{actor}/{action}: 右方向帧全部是左方向帧的水平镜像，违反素材规则")
            elif mirrored:
                warnings.append(f"{actor}/{action}: {mirrored}/{n} 组左右帧互为水平镜像，请复核")
    return errors, warnings


def _p2_scan(src: Path) -> tuple[list[P2Group], list[str], list[str]]:
    errors: list[str] = []
    warnings: list[str] = []
    groups: list[P2Group] = []
    if not src.is_dir():
        return [], [f"源目录不存在：{src}"], warnings
    expected_source_dirs = set(P2_ACTION_SPECS) | set(P2_LEGACY_WALK)
    for actor_dir_name in P2_ACTORS:
        actor_dir = src / actor_dir_name
        if not actor_dir.is_dir():
            errors.append(f"缺角色目录 {actor_dir_name}")
            continue
        for entry in sorted(actor_dir.iterdir()):
            if entry.name.startswith("."):
                continue
            if not entry.is_dir():
                if entry.suffix.lower() == ".png":
                    warnings.append(f"{actor_dir_name}: 动作目录根下存在游离 PNG {entry.name}，未导入")
                continue
            if entry.name not in expected_source_dirs:
                warnings.append(f"{actor_dir_name}: 未识别的动作目录 {entry.name}，未导入")
        for g in _p2_group_specs(actor_dir_name, actor_dir):
            if not g.dir.is_dir():
                errors.append(f"{g.actor_dir_name}/{g.source_action}/{g.direction}: 缺目录")
                continue
            if not g.frozen_walk_v2 and g.direction != "front":
                action_dir = g.dir.parent
                for sub in sorted(action_dir.iterdir()):
                    if sub.is_dir() and sub.name not in P2_ACTION_SPECS[g.source_action]["directions"]:
                        warnings.append(f"{g.actor_dir_name}/{g.source_action}: 未识别方向目录 {sub.name}")
                    elif sub.is_file() and sub.suffix.lower() == ".png":
                        errors.append(f"{g.actor_dir_name}/{g.source_action}: 方向动作目录下不应直接放 PNG {sub.name}")
            groups.append(g)
    return groups, errors, warnings


def _p2_build_manifest(groups: list[P2Group]) -> dict:
    manifest: dict = {
        "schema": P2_SCHEMA,
        "version": P2_VERSION,
        "packId": PACK_ID,
        "generatedBy": "tooling/pets/q_action_pipeline.py --import-p2",
        "source": P2_SOURCE_LABEL,
        "canvas": {"w": CANVAS[0], "h": CANVAS[1]},
        "anchor": {"x": ANCHOR["x"], "baseline": ANCHOR["baseline"]},
        "coordinateSystem": "origin top-left; alphaBounds is [x, y, w, h] (XYWH); canvas 640x720",
        "hitBoundsPolicy": "per-actor union of idle_breathe + idle_blink front alphaBounds, inset 6% horizontally / 2% top; not per-frame",
        "actors": {},
    }
    for actor in ("a", "b"):
        mine = [g for g in groups if g.actor_id == actor]
        if not mine:
            continue
        actions: dict = {}
        for g in sorted(mine, key=lambda v: (v.action, v.direction)):
            entry = actions.setdefault(g.action, {"loop": g.loop, "directions": {}})
            entry["directions"][g.direction] = {
                "frameMs": [r["ms"] for r in g.records],
                "frames": [{
                    "order": r["order"],
                    "file": f"{PACK_ID}-{g.actor_id}/{g.source_action}/frame_{r['order']:03d}.png"
                    if g.frozen_walk_v2 else
                    f"{PACK_ID}-{g.actor_id}/{g.source_action}/{g.direction}/frame_{r['order']:03d}.png",
                    "ms": r["ms"],
                    "alphaBounds": r["alphaBounds"],
                    "sha256": r["sha256"],
                } for r in g.records],
            }
        if "walk" in actions:
            actions["walk"]["source"] = "walk-v2（冻结归档，PNG 逐字节未改动）"
            actions["walk"]["frozen"] = True
        if "walk_v3" in actions:
            actions["walk_v3"]["source"] = "walk-v3（2026-12-09 正式交付）"
            actions["walk_v3"]["runtimeCandidate"] = True
            actions["walk_v3"]["replaces"] = "walk"
        if "idle_blink" in actions:
            actions["idle_blink"]["oneShot"] = True
        if "turn" in actions:
            actions["turn"]["directionSemantics"] = (
                "front_left / front_right 是转身过渡方向；MascotFacing 当前只有 left/right，"
                "运行时接入前需补充方向映射，不得把它压成 left/right"
            )
        idle_boxes = [
            r["alphaBounds"] for g in mine
            if g.action in ("idle_breathe", "idle_blink") and g.direction == "front"
            for r in g.records
        ]
        hit = stable_hit(union_of(idle_boxes))
        manifest["actors"][actor] = {
            "name": P2_ACTORS[f"character_{actor}"]["name"],
            "hitBounds": hit,
            "hitBoundsSource": "idle_breathe + idle_blink front union, inset 6% horizontally / 2% top",
            "actions": actions,
        }
    return manifest


def _p2_build_baseline(groups: list[P2Group]) -> dict:
    files = []
    for g in sorted(groups, key=lambda v: (v.actor_id, v.action, v.direction)):
        for r in g.records:
            files.append({
                "actor": g.actor_id,
                "sourceAction": g.source_action,
                "manifestAction": g.action,
                "direction": g.direction,
                "order": r["order"],
                "asset": (
                    f"{PACK_ID}-{g.actor_id}/{g.source_action}/frame_{r['order']:03d}.png"
                    if g.frozen_walk_v2 else
                    f"{PACK_ID}-{g.actor_id}/{g.source_action}/{g.direction}/frame_{r['order']:03d}.png"
                ),
                "sha256": r["sha256"],
            })
    return {
        "schema": 1,
        "source": P2_SOURCE_LABEL,
        "note": "Official formal PNG hashes; tests fail if any committed runtime frame changes.",
        "files": files,
    }


def _p2_build_report(groups: list[P2Group], mismatches: list[dict], warnings: list[str]) -> dict:
    per_actor: dict = {}
    for actor in ("a", "b"):
        mine = [g for g in groups if g.actor_id == actor]
        actions: dict = {}
        for g in sorted(mine, key=lambda v: (v.action, v.direction)):
            actions.setdefault(g.action, {})[g.direction] = {
                "frames": len(g.records),
                "ms": g.frame_ms,
                "loop": g.loop,
                "sourceDir": f"{g.actor_dir_name}/{g.source_action}"
                + (f"/{g.direction}" if not g.frozen_walk_v2 and g.direction != "front" else ""),
            }
        per_actor[actor] = {
            "sourceDir": f"character_{actor}",
            "frames": sum(len(g.records) for g in mine),
            "actions": actions,
        }
    walk_v3_identity = {}
    for actor in ("a", "b"):
        pairs = []
        v3 = [g for g in groups if g.actor_id == actor and g.action == "walk_v3"]
        for g in v3:
            legacy = next((x for x in groups if x.actor_id == actor and x.action == "walk"
                           and x.direction == g.direction), None)
            if not legacy:
                continue
            same = sum(1 for a, b in zip(g.records, legacy.records) if a["sha256"] == b["sha256"])
            pairs.append({"direction": g.direction, "identical": same, "total": len(g.records)})
        walk_v3_identity[actor] = pairs
    return {
        "schema": 1,
        "mode": "import-p2",
        "version": P2_VERSION,
        "source": P2_SOURCE_LABEL,
        "sourcePackage": {
            "name": "01 主交接包（zhichuan_AB_Q_assets_joint_handoff_2026-12-08）",
            "role": "正式动画 PNG、frames.json、验收报告",
            "imported": True,
        },
        "referencePackages": [
            {"name": "02 高保真细节参考包", "role": "外观/服饰/发饰/鞋子细节核对", "imported": False},
            {"name": "03 精选参考包", "role": "姿势与视觉效果参考", "imported": False},
        ],
        "counts": {
            "frames": sum(len(g.records) for g in groups),
            "actors": len(per_actor),
            "actionGroups": len(groups),
        },
        "actors": per_actor,
        "alphaBounds": {
            "convention": "XYWH [x, y, w, h]; measured from alpha > 0; LTRB inputs converted, never mixed",
            "declaredMismatches": mismatches,
        },
        "walkV2": {
            "frames": sum(len(g.records) for g in groups if g.frozen_walk_v2),
            "note": "repo walk_left/walk_right verified against source SHA256; never overwritten",
        },
        "walkV3": {
            "identityToWalkV2": walk_v3_identity,
            "note": "A changed boots (0/16 identical); B is byte-identical to walk-v2 (16/16)",
        },
        "warnings": warnings,
    }


def import_p2(src: Path, out_assets: Path = ASSETS, report_path: Path = P2_REPORT,
              baseline_path: Path = P2_BASELINE) -> int:
    """导入 2026-12-09 交接包的全部正式动作组；walk-v2 只校验不重写。"""
    groups, errors, warnings = _p2_scan(src)
    mismatches: list[dict] = []
    for g in groups:
        records, group_errors, group_warnings, group_mismatches = _p2_validate_group(g)
        errors.extend(group_errors)
        warnings.extend(group_warnings)
        mismatches.extend(group_mismatches)
    mirror_errors, mirror_warnings = _p2_mirror_check(groups)
    errors.extend(mirror_errors)
    warnings.extend(mirror_warnings)

    # 先确认仓库里的 walk-v2 与交接包源文件逐字节一致；不一致就停，绝不覆盖。
    for g in (x for x in groups if x.frozen_walk_v2):
        target_dir = out_assets / f"{PACK_ID}-{g.actor_id}" / g.source_action
        for r in g.records:
            target = target_dir / f"frame_{r['order']:03d}.png"
            if not target.is_file():
                errors.append(f"walk-v2 缺失：{rel(target)}（未重新生成，请从冻结归档恢复）")
            elif sha256(target) != r["sha256"]:
                errors.append(f"walk-v2 被改动：{rel(target)}（SHA256 与交接包不一致）")

    if errors:
        for e in errors:
            print(f"ERROR {e}", file=sys.stderr)
        print(f"P2 校验失败：{len(errors)} 项；未写入任何 assets。", file=sys.stderr)
        return 2

    # 只写新动作；walk-v2 目录完全不碰。
    for g in groups:
        if g.frozen_walk_v2:
            continue
        dst = out_assets / f"{PACK_ID}-{g.actor_id}" / g.source_action / g.direction
        dst.mkdir(parents=True, exist_ok=True)
        for old in dst.glob("frame_*.png"):
            old.unlink()
        for r in g.records:
            shutil.copy2(r["path"], dst / f"frame_{r['order']:03d}.png")

    manifest = _p2_build_manifest(groups)
    manifest_path = out_assets / PACK_ID / "manifest.json"
    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    baseline = _p2_build_baseline(groups)
    baseline_path.parent.mkdir(parents=True, exist_ok=True)
    baseline_path.write_text(json.dumps(baseline, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    report = _p2_build_report(groups, mismatches, warnings)
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    for actor in ("a", "b"):
        info = manifest["actors"][actor]
        hb = info["hitBounds"]
        print(f"{actor}: frames={report['actors'][actor]['frames']} "
              f"hitBounds=({hb['x']},{hb['y']},{hb['w']}x{hb['h']}) "
              f"actions={len(info['actions'])}")
    print(f"frames: {report['counts']['frames']}  groups: {report['counts']['actionGroups']}  "
          f"warnings: {len(warnings)}")
    for w in warnings:
        print(f"WARN {w}")
    print(f"manifest: {manifest_path}")
    print(f"report: {report_path}")
    print(f"baseline: {baseline_path}")
    return 0


def _pubspec_asset_dirs(path: Path = P2_PUBSPEC) -> set[str]:
    dirs: set[str] = set()
    for line in path.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if stripped.startswith("- assets/"):
            value = stripped[2:].strip()
            if value.endswith("/"):
                dirs.add(value)
            else:
                dirs.add(value.rsplit("/", 1)[0] + "/")
    return dirs


def _p2_manifest_clip(manifest: dict, actor: str, action: str, direction: str) -> dict | None:
    acts = ((manifest.get("actors") or {}).get(actor) or {}).get("actions") or {}
    return ((acts.get(action) or {}).get("directions") or {}).get(direction)


def verify_p2(assets: Path = ASSETS, manifest_path: Path | None = None,
              baseline_path: Path = P2_BASELINE, pubspec_path: Path = P2_PUBSPEC) -> int:
    """校验已提交的 P2 资源、Manifest、walk-v2 基线与 pubspec 声明，不需要源压缩包。"""
    errors: list[str] = []
    warnings: list[str] = []
    manifest_path = manifest_path or (assets / PACK_ID / "manifest.json")
    if not manifest_path.is_file():
        print(f"ERROR 缺 manifest：{manifest_path}", file=sys.stderr)
        return 2
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as e:
        print(f"ERROR manifest 非法：{e}", file=sys.stderr)
        return 2
    if manifest.get("schema") != P2_SCHEMA:
        errors.append(f"manifest.schema {manifest.get('schema')} != {P2_SCHEMA}")
    if manifest.get("version") != P2_VERSION:
        errors.append(f"manifest.version {manifest.get('version')!r} != {P2_VERSION!r}")
    if manifest.get("canvas") != {"w": CANVAS[0], "h": CANVAS[1]}:
        errors.append(f"manifest.canvas {manifest.get('canvas')} != {list(CANVAS)}")
    if manifest.get("anchor") != {"x": ANCHOR["x"], "baseline": ANCHOR["baseline"]}:
        errors.append(f"manifest.anchor {manifest.get('anchor')} != {ANCHOR}")
    actors = manifest.get("actors")
    if not isinstance(actors, dict) or set(actors) != {"a", "b"}:
        errors.append("manifest.actors 必须恰好包含 a / b")
        actors = actors if isinstance(actors, dict) else {}

    if not baseline_path.is_file():
        errors.append(f"缺基线文件 {rel(baseline_path)}")
        baseline_files = []
    else:
        baseline = json.loads(baseline_path.read_text(encoding="utf-8"))
        baseline_files = baseline.get("files") or []
        if len(baseline_files) != 167:
            errors.append(f"基线应有 167 帧，实际 {len(baseline_files)}")

    baseline_by_asset = {f.get("asset"): f.get("sha256") for f in baseline_files}
    seen_assets: set[str] = set()
    pubspec_dirs = _pubspec_asset_dirs(pubspec_path)

    for actor, meta in P2_ACTORS.items():
        actor_id = meta["id"]
        actor_manifest = actors.get(actor_id)
        if not isinstance(actor_manifest, dict):
            errors.append(f"manifest 缺角色 {actor_id}")
            continue
        actions = actor_manifest.get("actions")
        if not isinstance(actions, dict):
            errors.append(f"{actor_id}: actions 缺失")
            continue
        expected_actions = set(P2_ACTION_SPECS) | {"walk"}
        if set(actions) != expected_actions:
            errors.append(f"{actor_id}: 动作集合 {sorted(actions)} != {sorted(expected_actions)}")
        if "idle_blink" in actions and actions["idle_blink"].get("loop") is not False:
            errors.append(f"{actor_id}/idle_blink: loop 必须为 false")
        if "turn" in actions:
            turn_dirs = set((actions["turn"].get("directions") or {}).keys())
            if turn_dirs != {"front_left", "front_right"}:
                errors.append(f"{actor_id}/turn: directions {sorted(turn_dirs)} != front_left/front_right")
        idle_boxes: list[list[int]] = []
        for action, spec in P2_ACTION_SPECS.items():
            for direction in spec["directions"]:
                clip = _p2_manifest_clip(manifest, actor_id, action, direction)
                where = f"{actor_id}/{action}/{direction}"
                if clip is None:
                    errors.append(f"{where}: manifest 缺动作")
                    continue
                frames = clip.get("frames")
                if not isinstance(frames, list):
                    errors.append(f"{where}: frames 缺失")
                    continue
                expected_count = _p2_expected_count(action, direction, actor_id)
                if len(frames) != expected_count:
                    errors.append(f"{where}: {len(frames)} 帧 != {expected_count}")
                orders = [f.get("order") for f in frames if isinstance(f, dict)]
                if orders != list(range(len(frames))):
                    errors.append(f"{where}: order 必须从 0 连续，实际 {orders}")
                action_loop = actions[action].get("loop")
                if bool(action_loop) != bool(spec["loop"]):
                    errors.append(f"{where}: loop {action_loop} != {spec['loop']}")
                for i, frame in enumerate(frames):
                    if not isinstance(frame, dict):
                        errors.append(f"{where}[{i}]: 不是对象")
                        continue
                    file = frame.get("file")
                    if not isinstance(file, str) or not file.startswith(f"{PACK_ID}-{actor_id}/"):
                        errors.append(f"{where}[{i}]: file 路径非法 {file!r}")
                        continue
                    asset_path = assets / file
                    seen_assets.add(file)
                    try:
                        declared_dir = asset_path.parent.relative_to(ROOT / "app").as_posix() + "/"
                    except ValueError:
                        declared_dir = ""
                    if declared_dir not in pubspec_dirs:
                        errors.append(f"{where}[{i}]: Flutter pubspec 未声明目录 {declared_dir or asset_path.parent}")
                    bottom, png_errors = _p2_png_facts(asset_path, f"{where}[{i}]")
                    errors.extend(png_errors)
                    if bottom is None:
                        continue
                    bounds = frame.get("alphaBounds")
                    if not (isinstance(bounds, list) and len(bounds) == 4 and all(isinstance(v, int) for v in bounds)):
                        errors.append(f"{where}[{i}]: alphaBounds 必须是 XYWH 4 整数，实际 {bounds!r}")
                    elif bounds != bottom:
                        errors.append(f"{where}[{i}]: manifest alphaBounds {bounds} != 实测 {bottom}")
                    if frame.get("ms") != spec["frame_ms"]:
                        errors.append(f"{where}[{i}]: ms {frame.get('ms')} != {spec['frame_ms']}")
                    if action in ("idle_breathe", "idle_blink") and direction == "front" and isinstance(bounds, list):
                        idle_boxes.append(bounds)
                    digest = sha256(asset_path)
                    if baseline_by_asset.get(file) != digest:
                        errors.append(f"{where}[{i}]: SHA256 与官方基线不一致（文件被改动？）")
        for source_action, legacy in P2_LEGACY_WALK.items():
            action = str(legacy["action"])
            direction = str(legacy["direction"])
            where = f"{actor_id}/{action}/{direction}（{source_action} 冻结）"
            clip = _p2_manifest_clip(manifest, actor_id, action, direction)
            if clip is None:
                errors.append(f"{where}: manifest 缺冻结 walk-v2")
                continue
            frames = clip.get("frames")
            if not isinstance(frames, list) or len(frames) != int(legacy["count"]):
                errors.append(f"{where}: 冻结 walk-v2 帧数不为 {legacy['count']}")
                continue
            if bool(actions[action].get("loop")) != bool(legacy["loop"]):
                errors.append(f"{where}: loop 配置错误")
            if actions[action].get("frozen") is not True:
                errors.append(f"{where}: walk-v2 必须标记 frozen=true")
            for i, frame in enumerate(frames):
                if not isinstance(frame, dict):
                    errors.append(f"{where}[{i}]: 不是对象")
                    continue
                file = frame.get("file")
                if not isinstance(file, str) or not file.startswith(f"{PACK_ID}-{actor_id}/{source_action}/"):
                    errors.append(f"{where}[{i}]: file 路径非法 {file!r}")
                    continue
                asset_path = assets / file
                seen_assets.add(file)
                try:
                    declared_dir = asset_path.parent.relative_to(ROOT / "app").as_posix() + "/"
                except ValueError:
                    declared_dir = ""
                if declared_dir not in pubspec_dirs:
                    errors.append(f"{where}[{i}]: Flutter pubspec 未声明目录 {declared_dir or asset_path.parent}")
                bottom, png_errors = _p2_png_facts(asset_path, f"{where}[{i}]")
                errors.extend(png_errors)
                if bottom is not None and frame.get("alphaBounds") != bottom:
                    errors.append(f"{where}[{i}]: manifest alphaBounds {frame.get('alphaBounds')} != 实测 {bottom}")
                if frame.get("ms") != legacy["frame_ms"]:
                    errors.append(f"{where}[{i}]: ms {frame.get('ms')} != {legacy['frame_ms']}")
                digest = sha256(asset_path)
                if baseline_by_asset.get(file) != digest:
                    errors.append(f"{where}[{i}]: SHA256 与官方基线不一致（walk-v2 被改动？）")
        if idle_boxes:
            hit = stable_hit(union_of(idle_boxes))
            if actor_manifest.get("hitBounds") != hit:
                errors.append(f"{actor_id}: hitBounds {actor_manifest.get('hitBounds')} != idle 并集内缩 {hit}")

    # walk-v2 的 manifest 引用必须仍然存在，且不能被 walk_v3 替代掉。
    for direction in ("left", "right"):
        clip = _p2_manifest_clip(manifest, "a", "walk", direction)
        if clip is None or len(clip.get("frames") or []) != 8:
            errors.append(f"a/walk/{direction}: 冻结 walk-v2 缺失或帧数不为 8")
    missing_baseline = set(baseline_by_asset) - seen_assets
    if missing_baseline:
        errors.append(f"基线中有 {len(missing_baseline)} 个资源未被 manifest 引用：{sorted(missing_baseline)[:5]}")
    if len(seen_assets) != 167:
        errors.append(f"manifest 引用的正式帧应为 167，实际 {len(seen_assets)}")

    for w in warnings:
        print(f"WARN {w}")
    for e in errors:
        print(f"ERROR {e}", file=sys.stderr)
    print(f"{'OK' if not errors else 'FAILED'}: 167-frame P2 asset verification, "
          f"{len(errors)} errors, {len(warnings)} warnings")
    return 0 if not errors else 2


def self_test() -> int:
    import tempfile

    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        src = Image.new("RGBA", (480, 320), (0, 0, 0, 0))
        d = ImageDraw.Draw(src)
        for i in range(2):
            d.rectangle((20 + i * 10, 40, 120 + i * 10, 280), fill=(180, 120, 90, 255))
            d.rectangle((260 + i * 10, 60, 360 + i * 10, 280), fill=(80, 140, 190, 255))
        src_path = tmp / "source.png"
        src.save(src_path)

        frames = []
        for actor, base in (("a", 20), ("b", 260)):
            for order in range(2):
                frames.append({
                    "actor": actor, "action": "idle_breathe", "direction": "front",
                    "order": order, "ms": 180,
                    "box": [base + order * 10, 30, 130, 260],
                    "matte": True, "reviewed": True,
                })
        data = {"schema": 1, "packId": PACK_ID, "source": str(src_path),
                "canvas": {"w": CANVAS[0], "h": CANVAS[1]},
                "actorNames": {"a": "测试 A", "b": "测试 B"}, "frames": frames}
        map_path = tmp / "action-map.json"
        map_path.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")

        code = run(map_path, tmp / "assets", tmp / "previews", tmp / "report.json")
        if code != 0:
            print("self-test: run failed", file=sys.stderr)
            return 1
        out = tmp / "assets"
        assert (out / PACK_ID / "manifest.json").is_file()
        assert (out / f"{PACK_ID}-a" / "pack.json").is_file()
        assert (out / f"{PACK_ID}-b" / "pack.json").is_file()
        man = json.loads((out / PACK_ID / "manifest.json").read_text(encoding="utf-8"))
        assert set(man["actors"]) == {"a", "b"}
        assert man["actors"]["a"]["actions"]["idle_breathe"]["directions"]["front"]["frames"]
        pack = json.loads((out / f"{PACK_ID}-a" / "pack.json").read_text(encoding="utf-8"))
        assert pack["schema"] == 1 and pack["animations"]["idle_breathe"]["cols"] == 2
        assert not pack["animations"]["idle_breathe"]["sheet"].startswith(PACK_ID)
        print("self-test: OK")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="只检查 action-map 与原图")
    parser.add_argument("--init-map", action="store_true", help="按原图生成等分候选框")
    parser.add_argument("--self-test", action="store_true", help="合成图自检")
    parser.add_argument("--import-dir", type=Path, help="P1 walk 批次：直接导入已复核的逐帧 PNG（不再裁切/去背）")
    parser.add_argument("--import-p2", type=Path, metavar="PET_Q_ASSETS",
                        help="P2 正式动作包：导入 pet_q_assets/ 下全部角色/动作/方向")
    parser.add_argument("--verify-p2", action="store_true",
                        help="校验已提交的 P2 manifest、167 帧、walk-v2 基线与 pubspec 声明")
    parser.add_argument("--source", type=Path, help="--init-map 的原图路径")
    parser.add_argument("--cols", type=int, default=4)
    parser.add_argument("--rows", type=int, default=4)
    parser.add_argument("--out", type=Path, help="覆盖输出 assets 目录（自检用）")
    parser.add_argument("--previews", type=Path, help="覆盖预览目录（自检用）")
    args = parser.parse_args(argv)

    if args.self_test:
        return self_test()
    if args.verify_p2:
        return verify_p2(args.out or ASSETS)
    if args.import_p2:
        return import_p2(args.import_p2, args.out or ASSETS, P2_REPORT)
    if args.import_dir:
        return import_walk(args.import_dir, args.out or ASSETS, args.previews or PREVIEWS, REPORT)
    if args.init_map:
        return init_map(args.source or (SOURCE_DIR / "pose-reference.png"), args.cols, args.rows)
    if args.check:
        try:
            data = load_map()
            source = resolve_source(data)
            if not source.is_file():
                print(f"缺少原图：{source}", file=sys.stderr)
                return 2
            with Image.open(source) as im:
                errors, warnings = validate(frames_of(data), im.size)
            for w in warnings:
                print(f"WARN {w}")
            for e in errors:
                print(f"ERROR {e}", file=sys.stderr)
            print(f"{'OK' if not errors else 'FAILED'}: "
                  f"{len(data['frames'])} frames, {len(errors)} errors, {len(warnings)} warnings")
            return 0 if not errors else 2
        except MapError as e:
            print(f"ERROR {e}", file=sys.stderr)
            return 2

    try:
        return run(MAP, args.out or ASSETS, args.previews or PREVIEWS)
    except MapError as e:
        print(f"ERROR {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
