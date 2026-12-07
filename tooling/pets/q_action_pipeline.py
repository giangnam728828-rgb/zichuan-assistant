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
    "idle_blink": {"frames": (2, 4), "loop": True},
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


def alpha_bounds_of(alpha: np.ndarray) -> list[int] | None:
    ys, xs = np.where(alpha > ALPHA_THRESHOLD)
    if xs.size == 0:
        return None
    return [int(xs.min()), int(ys.min()), int(xs.max() - xs.min() + 1), int(ys.max() - ys.min() + 1)]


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
    parser.add_argument("--import-dir", type=Path, help="直接导入已复核的逐帧 PNG（不再裁切/去背）")
    parser.add_argument("--source", type=Path, help="--init-map 的原图路径")
    parser.add_argument("--cols", type=int, default=4)
    parser.add_argument("--rows", type=int, default=4)
    parser.add_argument("--out", type=Path, help="覆盖输出 assets 目录（自检用）")
    parser.add_argument("--previews", type=Path, help="覆盖预览目录（自检用）")
    args = parser.parse_args(argv)

    if args.self_test:
        return self_test()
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
