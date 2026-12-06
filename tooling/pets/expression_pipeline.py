#!/usr/bin/env python3
"""第一批双角色表情素材管线（PET-ASSET-1）。

把两张原始联系表拆成两位角色各自的表情图，并生成运行时清单、验收联系表
和可追溯的处理报告。它只处理用户给出的原始图，不生成、不重绘任何角色。

用法
----
    python3 tooling/pets/expression_pipeline.py --check
        只检查输入是否存在、尺寸是否与裁切图一致；缺什么就报什么（退出码 2）。

    python3 tooling/pets/expression_pipeline.py
        完整处理：裁切 → 去背 → 统一尺度 → 输出 PNG / manifest / 预览 / 报告。

    python3 tooling/pets/expression_pipeline.py --self-test
        用合成图形跑一遍全流程（只验证代码，不产出任何角色素材）。

输入
----
    artwork/pets/zichuan-duo/source/expression-sheet-01.png   1024x1536, 3x4
    artwork/pets/zichuan-duo/source/expression-sheet-02.png   1536x1024, 7x2
    artwork/pets/zichuan-duo/crop-map.json

输出
----
    app/assets/pets/zichuan-duo/expressions/{a,b}/*.png
    app/assets/pets/zichuan-duo/expressions/manifest.json
    artwork/pets/zichuan-duo/previews/expression_contact_sheet.png
    artwork/pets/zichuan-duo/previews/background-checks/*.png
    artwork/pets/zichuan-duo/processing-report.json

约束（任务书 PART 2）
--------------------
* 原始 PNG 只读，输出永远写到 artwork/ 与 assets/ 的固定位置；
* 不做「把某种颜色全局替换成透明」这种粗暴去背：从边缘洪泛找出与背景连通
  的区域，再按颜色距离做软边，发丝 / 手指 / 花饰留在前景里；
* 某个格子若不能干净分离，标记为 fail 并保留原因，绝不假装成功；
* 表情标签必须人工核对：crop-map 里 emotion 为 null 的格子不进入 manifest。
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import shutil
import sys
from collections import deque
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
ART = ROOT / "artwork" / "pets" / "zichuan-duo"
SOURCE = ART / "source"
PREVIEWS = ART / "previews"
CHECKS = PREVIEWS / "background-checks"
CROP_MAP = ART / "crop-map.json"
REPORT = ART / "processing-report.json"
ASSET_DIR = ROOT / "app" / "assets" / "pets" / "zichuan-duo" / "expressions"
PACK = ROOT / "app" / "assets" / "pets" / "zichuan-duo" / "pack.json"

SHEET_01 = SOURCE / "expression-sheet-01.png"
SHEET_02 = SOURCE / "expression-sheet-02.png"

# 统一输出：640x720 画布，人物包围盒高 560，底边留 8px。
CANVAS = (640, 720)
TARGET_BBOX_H = 560
BOTTOM_MARGIN = 8
DISPLAY_HEIGHT = 72.0

# 背景分割阈值（RGB 归一化距离）。低阈值是确定背景，高阈值是软边外沿。
T_BG = 0.055
T_EDGE = 0.16


# ── 基础 ──────────────────────────────────────────────────────────────────────


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def load_rgba(path: Path) -> Image.Image:
    im = Image.open(path)
    if im.mode != "RGBA":
        im = im.convert("RGBA")
    return im


def bbox_of(alpha: np.ndarray, threshold: int = 8) -> tuple[int, int, int, int] | None:
    ys, xs = np.where(alpha > threshold)
    if len(xs) == 0:
        return None
    return int(xs.min()), int(ys.min()), int(xs.max() - xs.min() + 1), int(ys.max() - ys.min() + 1)


def _neighbours(idx: int, w: int, h: int) -> Iterable[int]:
    x, y = idx % w, idx // w
    if x > 0:
        yield idx - 1
    if x + 1 < w:
        yield idx + 1
    if y > 0:
        yield idx - w
    if y + 1 < h:
        yield idx + w


def _flood(seed: Iterable[int], allowed: np.ndarray, w: int, h: int) -> np.ndarray:
    """从 seed 出发，在 allowed 为真的像素上做 4 邻域洪泛。"""
    out = np.zeros(w * h, dtype=bool)
    q: deque[int] = deque()
    flat_allowed = allowed.reshape(-1)
    for s in seed:
        if flat_allowed[s] and not out[s]:
            out[s] = True
            q.append(s)
    while q:
        i = q.popleft()
        for n in _neighbours(i, w, h):
            if flat_allowed[n] and not out[n]:
                out[n] = True
                q.append(n)
    return out.reshape(h, w)


def _components(mask: np.ndarray) -> list[np.ndarray]:
    """前景连通块（4 邻域），返回布尔掩码列表。"""
    h, w = mask.shape
    seen = np.zeros_like(mask, dtype=bool)
    out: list[np.ndarray] = []
    for start in np.argwhere(mask):
        sy, sx = int(start[0]), int(start[1])
        if seen[sy, sx]:
            continue
        comp = np.zeros_like(mask, dtype=bool)
        q: deque[tuple[int, int]] = deque([(sy, sx)])
        seen[sy, sx] = True
        comp[sy, sx] = True
        while q:
            y, x = q.popleft()
            for ny, nx in ((y - 1, x), (y + 1, x), (y, x - 1), (y, x + 1)):
                if 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and not seen[ny, nx]:
                    seen[ny, nx] = True
                    comp[ny, nx] = True
                    q.append((ny, nx))
        out.append(comp)
    return out


def _median1d(values: np.ndarray, window: int = 31) -> np.ndarray:
    pad = window // 2
    padded = np.pad(values, (pad, pad), mode="edge")
    win = np.lib.stride_tricks.sliding_window_view(padded, window)
    return np.median(win, axis=1).astype(np.int32)


def seam_path(alpha: np.ndarray, nominal: int, half: int = 90) -> np.ndarray:
    """逐行找两位角色之间 alpha 最小的那条缝。

    整列一个硬切会在肩膀处切到人物；每一行各找一次再平滑，缝会跟着两人之间
    真实的空隙走。nominal 只是搜索中心，不是必须命中的位置。
    """
    w = alpha.shape[1]
    lo, hi = max(0, nominal - half), min(w, nominal + half)
    if hi - lo < 3:
        return np.full(alpha.shape[0], min(max(nominal, 0), w - 1), dtype=np.int32)
    sub = alpha[:, lo:hi].astype(np.int64)
    penalty = ((np.arange(hi - lo) - (nominal - lo)) ** 2) // 20
    x = lo + np.argmin(sub + penalty, axis=1)
    return _median1d(x)


def crop_with_seams(image: Image.Image, cell: Cell, half: int = 90) -> Image.Image:
    """按格子左右两条缝切出一位角色，去掉邻座伸进来的头发/袖子。"""
    x, y, w, h = cell.rect
    arr = np.asarray(image)
    band = arr[y : y + h, :, 3]
    left = seam_path(band, x, half)
    right = seam_path(band, x + w, half)
    x0 = max(0, int(min(left.min(), x - 8)))
    x1 = min(image.width, int(max(right.max(), x + w + 8)))
    xs = np.arange(x0, x1)
    mask = (xs[None, :] >= left[:, None]) & (xs[None, :] <= right[:, None])
    out = arr[y : y + h, x0:x1].copy()
    out[:, :, 3] = (out[:, :, 3].astype(np.float32) * mask).astype(np.uint8)
    cropped = Image.fromarray(out, "RGBA")
    box = cropped.getbbox()
    return cropped.crop(box) if box else cropped


# ── 去背 ──────────────────────────────────────────────────────────────────────


@dataclass
class MatteStats:
    method: str
    background: list[int]
    background_alpha: int
    background_coverage: float
    foreground_ratio: float
    edge_alpha_mean: float
    removed_islands: int
    note: str = ""


def estimate_background(im: Image.Image) -> tuple[np.ndarray, int, float]:
    """四边的背景估计：中位色、中位 alpha、以及「不透明像素占边框的比例」。

    只看中位 alpha 会被一根贴边的发丝骗到：边框上 5% 的头发 alpha=250，中位
    数仍是 250，于是一张透明底图被当成近不透明背景去洪泛。coverage 才是
    「这张图有没有背景」的判据。
    """
    a = np.asarray(im)
    ring = 2
    bands = [a[:ring, :, :], a[-ring:, :, :], a[:, :ring, :], a[:, -ring:, :]]
    flat_all = np.concatenate([b.reshape(-1, 4) for b in bands], axis=0)
    if len(flat_all) == 0:
        return np.array([255.0, 255.0, 255.0]), 0, 0.0
    coverage = float((flat_all[:, 3] > 8).mean())
    px = flat_all[flat_all[:, 3] > 8]
    if len(px) < 16:
        return np.array([255.0, 255.0, 255.0]), 0, coverage
    return np.median(px[:, :3], axis=0).astype(float), int(np.median(px[:, 3])), coverage


def clean_matte(cell: Image.Image, *, already_cut: bool) -> tuple[Image.Image, MatteStats]:
    """按颜色距离 + 边缘连通分离人物；保留发丝等细节。"""
    a = np.asarray(cell).astype(np.float32) / 255.0
    rgb = a[:, :, :3]
    alpha = a[:, :, 3]
    h, w = alpha.shape
    bg, bg_alpha, coverage = estimate_background(cell)

    transparent_bg = coverage < 0.35
    if transparent_bg:
        # 已经是干净的 alpha 图：只清掉一圈半透明残留，不重做分割。
        matte = alpha.copy()
        method = "已有 alpha：保留轮廓，边缘 RGB 由内向外扩散，清掉深色底残留"
        note = "背景已经是透明；未做颜色分割"
    else:
        dist = np.sqrt(((rgb - (bg / 255.0)) ** 2).sum(axis=2))
        strong_bg = (dist < T_BG) & (alpha > 8.0 / 255.0)
        weak_bg = (dist < T_EDGE) & (alpha > 8.0 / 255.0)
        border = np.zeros((h, w), dtype=bool)
        border[0, :] = border[-1, :] = border[:, 0] = border[:, -1] = True
        # 先从边缘的确定背景出发，再沿着弱背景扩张到人物外轮廓。
        seeds = np.flatnonzero((strong_bg & border).reshape(-1))
        if seeds.size == 0:
            # 背景没碰到最外圈（四周留了透明边）：从所有确定背景出发。
            seeds = np.flatnonzero(strong_bg.reshape(-1))
        bg_from_edge = _flood(seeds.tolist(), strong_bg | weak_bg, w, h)
        matte = np.where(bg_from_edge, 0.0, 1.0).astype(np.float32)
        # 1px 软边：对掩码做小半径模糊，只在边界产生中间 alpha。
        soft = Image.fromarray((matte * 255).astype(np.uint8), mode="L").filter(
            ImageFilter.GaussianBlur(0.6)
        )
        matte = np.asarray(soft).astype(np.float32) / 255.0
        matte = np.where(bg_from_edge, 0.0, matte).astype(np.float32)
        method = "边缘洪泛 + 颜色距离软边 + 去色溢出"
        note = ""

    # 去背景色溢出：半透明边缘反解 C = (C - (1-a)·bg) / a
    # （只在确实有「近不透明背景」时做；透明底的图这里除 alpha 会把浅色撑爆）
    if not transparent_bg:
        safe_a = np.maximum(matte, 0.12)[..., None]
        out_rgb = (rgb - (1.0 - matte[..., None]) * (bg / 255.0)) / safe_a
        out_rgb = np.clip(out_rgb, 0.0, 1.0)
        rgb = np.where(matte[..., None] > 0.02, out_rgb, rgb)

    transparent_bg = coverage < 0.35
    if transparent_bg:
        # 透明底导出常在 RGB 里留着深色背景：半透明边缘缩放后会变黑边。
        # 用不透明区域的颜色向外扩散 3px 覆盖边缘 RGB，alpha 不动。
        rgb = _bleed_colour(rgb, matte, rounds=3)

    # 去掉远离主体的碎块（背景残留的小点）。
    fg = matte > 0.5
    comps = _components(fg)
    removed = 0
    if comps:
        areas = [int(c.sum()) for c in comps]
        main = max(areas)
        keep = np.zeros_like(fg)
        for comp, area in zip(comps, areas):
            ys, xs = np.where(comp)
            touches_border = ys.min() <= 1 or xs.min() <= 1 or ys.max() >= h - 2 or xs.max() >= w - 2
            if area >= max(64, main * 0.002) or touches_border:
                keep |= comp
            else:
                removed += 1
        matte = matte * keep

    edge = (matte > 0.02) & (matte < 0.98)
    out_a = np.clip(matte * 255.0, 0, 255).astype(np.uint8)
    out = np.dstack([np.clip(rgb * 255.0, 0, 255).astype(np.uint8), out_a])
    result = Image.fromarray(out, mode="RGBA")
    stats = MatteStats(
        method=method,
        background=[int(v) for v in bg],
        background_alpha=bg_alpha,
        background_coverage=round(coverage, 3),
        foreground_ratio=float((out_a > 128).mean()),
        edge_alpha_mean=float(out_a[edge].mean() / 255.0) if edge.any() else 0.0,
        removed_islands=removed,
        note=note,
    )
    return result, stats


def _bleed_colour(rgb: np.ndarray, matte: np.ndarray, rounds: int = 3) -> np.ndarray:
    """把不透明像素的颜色向外扩散到半透明/透明边缘，避免缩放时拉出深色毛边。"""
    known = matte >= 0.98
    out = rgb.copy()
    for _ in range(rounds):
        if known.all():
            break
        k = known.astype(np.float32)
        src = out * k[..., None]
        acc = np.zeros_like(out)
        weight = np.zeros_like(k)
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1)):
            acc += np.roll(src, (dy, dx), axis=(0, 1))
            weight += np.roll(k, (dy, dx), axis=(0, 1))
        fill = (~known) & (weight > 0) & (matte > 0.01)
        if not fill.any():
            break
        out[fill] = acc[fill] / weight[fill][..., None]
        known |= fill
    return np.clip(out, 0.0, 1.0)


# ── 统一尺度 ──────────────────────────────────────────────────────────────────


def normalize(im: Image.Image) -> tuple[Image.Image, list[int], list[int]]:
    """按 alpha 包围盒统一到同一人物高度、水平居中、底边对齐。"""
    alpha = np.asarray(im)[:, :, 3]
    box = bbox_of(alpha)
    if box is None:
        raise ValueError("整张图都是透明的")
    x, y, w, h = box
    crop = im.crop((x, y, x + w, y + h))
    scale = TARGET_BBOX_H / h
    if w * scale > CANVAS[0] - 16:
        scale = (CANVAS[0] - 16) / w
    nw, nh = max(1, round(w * scale)), max(1, round(h * scale))
    crop = crop.resize((nw, nh), Image.LANCZOS)
    canvas = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
    left = (CANVAS[0] - nw) // 2
    top = CANVAS[1] - BOTTOM_MARGIN - nh
    canvas.alpha_composite(crop, (left, top))
    a2 = np.asarray(canvas)[:, :, 3]
    b2 = bbox_of(a2)
    return canvas, list(b2 or (0, 0, 0, 0)), [n for n in canvas.size]


# ── 裁切图 ────────────────────────────────────────────────────────────────────


@dataclass
class Cell:
    sheet: str
    index: int
    actor: str
    rect: tuple[int, int, int, int]
    emotion: str | None
    row: int
    col: int
    enabled: bool


@dataclass
class Sheet:
    id: str
    file: Path
    size: tuple[int, int]
    cols: int
    rows: int
    cells: list[Cell]
    already_cut: bool
    crop_mode: str = "cell"


def load_crop_map(path: Path | None = None) -> list[Sheet]:
    data = json.loads((path or CROP_MAP).read_text(encoding="utf-8"))
    sheets: list[Sheet] = []
    for raw in data["sheets"]:
        cells = [
            Cell(
                sheet=raw["id"],
                index=int(c["index"]),
                actor=c["actorId"],
                rect=tuple(int(v) for v in c["rect"]),  # type: ignore[arg-type]
                emotion=c.get("emotion"),
                row=int(c["row"]),
                col=int(c["col"]),
                enabled=c.get("enabled", True),
            )
            for c in raw["cells"]
        ]
        sheets.append(
            Sheet(
                id=raw["id"],
                file=ROOT / raw["file"],
                size=tuple(int(v) for v in raw["size"]),  # type: ignore[arg-type]
                cols=int(raw["grid"]["cols"]),
                rows=int(raw["grid"]["rows"]),
                cells=cells,
                already_cut=bool(raw.get("alreadyCut", False)),
                crop_mode=str(raw.get("cropMode", "cell")),
            )
        )
    return sheets


def qc(cell: Image.Image, stats: MatteStats, *, check_edges: bool = True) -> tuple[str, list[str]]:
    reasons: list[str] = []
    if stats.foreground_ratio < 0.12:
        reasons.append(f"前景只占 {stats.foreground_ratio:.1%}，可能被抠掉太多")
    if stats.foreground_ratio > 0.92:
        reasons.append(f"前景占 {stats.foreground_ratio:.1%}，背景可能没去干净")
    alpha = np.asarray(cell)[:, :, 3]
    box = bbox_of(alpha)
    if box is None:
        return "fail", ["没有可见像素"]
    x, y, w, h = box
    if check_edges and (x <= 1 or y <= 1 or x + w >= alpha.shape[1] - 1 or y + h >= alpha.shape[0] - 1):
        reasons.append("人物贴到格子边缘，裁切框可能不对")
    if check_edges:
        # 边缘残留：包围盒外一圈仍有明显不透明像素 → 背景块没清掉。
        ring = alpha.copy()
        ring[y : y + h, x : x + w] = 0
        if (ring > 32).mean() > 0.01:
            reasons.append("格子边缘仍有背景残留")
    status = "ok" if not reasons else ("fail" if len(reasons) >= 2 else "warn")
    return status, reasons


# ── manifest / 预览 ───────────────────────────────────────────────────────────

# 每个状态的首选情绪顺序（按角色）。缺哪个就用后面能找到的，最后兜底 neutral。
# 与任务书 §3.8 的表一致：A 安静专注，B 活泼好奇。
STATE_PREF = {
    "a": {
        "idle": ["neutral", "thinking", "curious"],
        "thinking": ["thinking", "curious", "serious"],
        "working": ["serious", "thinking", "neutral"],
        "juggling": ["serious", "surprised", "neutral"],
        "sweeping": ["serious", "thinking", "neutral"],
        "notification": ["curious", "surprised", "neutral"],
        "attention": ["happy", "shy", "neutral"],
        "error": ["worried", "surprised", "neutral"],
        "carrying": ["serious", "neutral"],
        "sleeping": ["neutral"],
        "waking": ["neutral", "curious"],
    },
    "b": {
        "idle": ["neutral", "happy", "curious"],
        "thinking": ["curious", "thinking", "neutral"],
        "working": ["serious", "thinking", "neutral"],
        "juggling": ["excited", "surprised", "happy"],
        "sweeping": ["curious", "serious", "neutral"],
        "notification": ["surprised", "curious", "neutral"],
        "attention": ["excited", "happy", "neutral"],
        "error": ["worried", "surprised", "neutral"],
        "carrying": ["happy", "serious", "neutral"],
        "sleeping": ["neutral"],
        "waking": ["curious", "neutral"],
    },
}
IDLE_POOL = {
    "a": ["neutral", "thinking", "curious"],
    "b": ["neutral", "happy", "curious"],
}
TAP_POOL = {
    "a": ["happy", "shy", "curious"],
    "b": ["happy", "excited", "shy"],
}
PERSONALITY = {"a": "gentle", "b": "lively"}

PAIR_SCENES = [
    {"key": "chat", "anim": "pair-chat", "durationMs": 5200, "idle": True, "intimate": False},
    {"key": "hug", "anim": "pair-hug", "durationMs": 5200, "idle": True, "intimate": True},
    {"key": "kiss", "anim": "pair-kiss", "durationMs": 4600, "idle": True, "intimate": True},
    {"key": "stretch", "anim": "stretch", "durationMs": 4400, "idle": True, "intimate": False},
    {"key": "think", "anim": "think", "durationMs": 4200, "idle": False, "intimate": False},
    {"key": "sleep", "anim": "sleep", "durationMs": 3600, "idle": False, "intimate": False, "forState": "sleeping"},
    {"key": "work", "anim": "work", "durationMs": 3000, "idle": False, "intimate": False},
    {"key": "ask", "anim": "ask", "durationMs": 2600, "idle": False, "intimate": False},
]


def choose(available: list[str], prefs: list[str]) -> str | None:
    for name in prefs:
        if name in available:
            return name
    return None


def build_manifest(records: list[dict]) -> dict:
    actors = []
    for actor_id in ("a", "b"):
        rows = [r for r in records if r["actorId"] == actor_id and r["status"] != "fail"]
        if not rows:
            raise SystemExit(f"角色 {actor_id} 没有可用素材，拒绝写 manifest")
        available = sorted({r["emotion"] for r in rows if r["emotion"]})
        if "neutral" not in available:
            raise SystemExit(f"角色 {actor_id} 缺少 neutral，无法兜底")
        by_emotion: dict[str, list[str]] = {}
        expressions = []
        for r in rows:
            if not r["emotion"]:
                continue
            bucket = by_emotion.setdefault(r["emotion"], [])
            bucket.append(r["expressionId"])
            expressions.append(
                {
                    "expressionId": r["expressionId"],
                    "file": r["file"],
                    "emotion": r["emotion"],
                    "sourceSheet": r["sourceSheet"],
                    "cropRect": r["cropRect"],
                    "outputSize": r["outputSize"],
                    "alphaBounds": r["alphaBounds"],
                    "anchor": {"x": 0.5, "bottom": 1.0},
                    "displayHeight": DISPLAY_HEIGHT,
                    "role": "primary" if len(bucket) == 1 else "alternate",
                    "enabled": True,
                }
            )
        if not expressions:
            raise SystemExit(f"角色 {actor_id} 的格子都没有核对过的 emotion，先补 crop-map")

        def pick(prefs: list[str]) -> list[str]:
            name = choose(available, prefs)
            ids = by_emotion.get(name or "", [])
            return ids[:1] if ids else by_emotion["neutral"][:1]

        states = {state: pick(prefs) for state, prefs in STATE_PREF[actor_id].items()}
        # idle 可以有多张候选，供稀疏自主变化使用。
        idle_pool: list[str] = []
        for name in IDLE_POOL[actor_id]:
            # 每个情绪只取首选，避免两张几乎一样的 neutral 在闲置里来回闪。
            for expression_id in by_emotion.get(name, [])[:1]:
                if expression_id not in idle_pool:
                    idle_pool.append(expression_id)
        if idle_pool:
            states["idle"] = idle_pool[:4]
        reactions = {"tap": [i for name in TAP_POOL[actor_id] for i in by_emotion.get(name, [])[:1]][:4]}
        if not reactions["tap"]:
            reactions["tap"] = by_emotion["neutral"][:1]
        actors.append(
            {
                "actorId": actor_id,
                "displayName": "知川·A" if actor_id == "a" else "知川·B",
                "personality": PERSONALITY[actor_id],
                "expressions": expressions,
                "states": states,
                "reactions": reactions,
            }
        )

    anims = set(json.loads(PACK.read_text(encoding="utf-8"))["animations"])
    for scene in PAIR_SCENES:
        if scene["anim"] not in anims:
            raise SystemExit(f"双人场景 {scene['key']} 引用了 pack.json 里不存在的动画 {scene['anim']}")

    return {
        "schema": 1,
        "id": "zichuan-duo-expressions",
        "version": "0.1.0",
        "assetRoot": "assets/pets/zichuan-duo/expressions",
        "actors": actors,
        "pairScenes": PAIR_SCENES,
    }


def contact_sheet(records: list[dict]) -> None:
    """两位角色各一行，按统一高度并排，方便一眼验收。"""
    enabled = [r for r in records if r["status"] != "fail" and r["emotion"]]
    if not enabled:
        return
    thumb_h = 200
    pad = 12
    label_h = 22
    rows = {"a": [], "b": []}
    for r in enabled:
        rows[r["actorId"]].append(r)
    width = max(len(v) for v in rows.values()) * (thumb_h + pad) + pad
    height = pad + sum((thumb_h + label_h + pad) for k in ("a", "b") if rows[k]) + pad
    sheet = Image.new("RGB", (max(width, 400), max(height, 100)), (32, 34, 38))
    draw = ImageDraw.Draw(sheet)
    y = pad
    for actor in ("a", "b"):
        if not rows[actor]:
            continue
        x = pad
        for r in rows[actor]:
            im = Image.open(r["path"]).convert("RGBA")
            im.thumbnail((thumb_h, thumb_h), Image.LANCZOS)
            tile = Image.new("RGBA", (thumb_h, thumb_h), (58, 60, 66, 255))
            tile.alpha_composite(im, ((thumb_h - im.width) // 2, thumb_h - im.height))
            sheet.paste(tile.convert("RGB"), (x, y))
            draw.text((x + 4, y + thumb_h + 4), f"{actor.upper()} {r['expressionId']}", fill=(230, 230, 230))
            x += thumb_h + pad
        y += thumb_h + label_h + pad
    PREVIEWS.mkdir(parents=True, exist_ok=True)
    sheet.save(PREVIEWS / "expression_contact_sheet.png")


def background_checks(records: list[dict]) -> None:
    """每张图放到白 / 黑 / 棋盘上，检查白边黑边与光晕。"""
    for r in records:
        if r["status"] == "fail":
            continue
        im = Image.open(r["path"]).convert("RGBA")
        im.thumbnail((320, 320), Image.LANCZOS)
        out_dir = CHECKS / r["actorId"]
        out_dir.mkdir(parents=True, exist_ok=True)
        for name, colour in (("white", (255, 255, 255)), ("black", (16, 16, 16))):
            bg = Image.new("RGB", im.size, colour)
            bg.paste(im, (0, 0), im)
            bg.save(out_dir / f"{r['expressionId']}-{name}.png")
        checker = _checker(im.size)
        checker.paste(im, (0, 0), im)
        checker.save(out_dir / f"{r['expressionId']}-checker.png")


def _checker(size: tuple[int, int], step: int = 16) -> Image.Image:
    im = Image.new("RGB", size, (210, 210, 210))
    d = ImageDraw.Draw(im)
    for y in range(0, size[1], step):
        for x in range(0, size[0], step):
            if (x // step + y // step) % 2:
                d.rectangle([x, y, x + step - 1, y + step - 1], fill=(170, 170, 170))
    return im


# ── 主流程 ────────────────────────────────────────────────────────────────────


def check_inputs(sheets: list[Sheet]) -> list[str]:
    problems = []
    for sheet in sheets:
        if not sheet.file.exists():
            problems.append(f"缺少原图: {sheet.file.relative_to(ROOT)}")
            continue
        with Image.open(sheet.file) as im:
            if im.size != sheet.size:
                problems.append(f"{sheet.id}: 尺寸 {im.size} 与裁切图的 {sheet.size} 不一致")
    if not CROP_MAP.exists():
        problems.append(f"缺少裁切图: {CROP_MAP.relative_to(ROOT)}")
    return problems


def run(sheets: list[Sheet]) -> int:
    problems = check_inputs(sheets)
    if problems:
        print("输入不完整，未做任何改动：", file=sys.stderr)
        for p in problems:
            print(f"  - {p}", file=sys.stderr)
        return 2

    ASSET_DIR.mkdir(parents=True, exist_ok=True)
    PREVIEWS.mkdir(parents=True, exist_ok=True)
    for actor in ("a", "b"):
        (ASSET_DIR / actor).mkdir(parents=True, exist_ok=True)

    records: list[dict] = []
    report = {
        "schema": 1,
        "generatedBy": "tooling/pets/expression_pipeline.py",
        "inputs": {},
        "method": {
            "segmentation": "透明底：保留原 alpha，边缘 RGB 由内向外扩散 3px 去深色残留；近不透明底：边缘洪泛（确定背景→弱背景）+ 软边 + 去背景色溢出",
            "normalization": f"alpha 包围盒统一到 {TARGET_BBOX_H}px 高，画布 {CANVAS[0]}x{CANVAS[1]}，水平居中、底边对齐",
            "backgroundsChecked": ["white", "black", "checker"],
        },
        "cells": [],
        "unusable": [],
        "outputs": {},
    }
    for sheet in sheets:
        report["inputs"][sheet.id] = {
            "file": str(sheet.file.relative_to(ROOT)),
            "sha256": sha256(sheet.file),
            "size": list(sheet.size),
        }
        image = load_rgba(sheet.file)
        for cell in sorted(sheet.cells, key=lambda c: c.index):
            if sheet.crop_mode == "seam":
                crop = crop_with_seams(image, cell)
            else:
                crop = image.crop(
                    (cell.rect[0], cell.rect[1], cell.rect[0] + cell.rect[2], cell.rect[1] + cell.rect[3])
                )
            entry = {
                "sourceSheet": sheet.id,
                "index": cell.index,
                "actorId": cell.actor,
                "row": cell.row,
                "col": cell.col,
                "cropRect": list(cell.rect),
                "emotion": cell.emotion,
            }
            if not cell.enabled:
                entry.update(status="disabled", reasons=["crop-map 标记为不启用"])
                report["cells"].append(entry)
                report["unusable"].append(entry)
                continue
            try:
                cleaned, stats = clean_matte(crop, already_cut=sheet.already_cut)
                status, reasons = qc(cleaned, stats, check_edges=sheet.crop_mode != "seam")
                entry["matte"] = {
                    "method": stats.method,
                    "background": stats.background,
                    "backgroundAlpha": stats.background_alpha,
                    "foregroundRatio": round(stats.foreground_ratio, 4),
                    "edgeAlphaMean": round(stats.edge_alpha_mean, 4),
                    "removedIslands": stats.removed_islands,
                    "note": stats.note,
                }
                entry["status"] = status
                entry["reasons"] = list(reasons)
                if not cell.emotion:
                    # 表情标签必须人工核对过；没核对就不进运行时清单。
                    entry["reasons"].append("emotion 未人工核对")
                    if status != "fail":
                        entry["status"] = "unusable"
                if status == "fail" or not cell.emotion:
                    report["cells"].append(entry)
                    report["unusable"].append(entry)
                    continue
                entry["emotion"] = cell.emotion
                normalized, bounds, out_size = normalize(cleaned)
                emotion = cell.emotion
                same = [r for r in records if r["actorId"] == cell.actor and r["emotion"] == emotion]
                expression_id = f"{emotion}_{len(same) + 1:02d}"
                out_path = ASSET_DIR / cell.actor / f"{expression_id}.png"
                normalized.save(out_path, optimize=True)
                record = {
                    "actorId": cell.actor,
                    "expressionId": expression_id,
                    "file": f"{cell.actor}/{expression_id}.png",
                    "path": out_path,
                    "emotion": emotion,
                    "sourceSheet": sheet.id,
                    "cropRect": list(cell.rect),
                    "outputSize": out_size,
                    "alphaBounds": bounds,
                    "status": status,
                }
                records.append(record)
                entry.update(
                    expressionId=expression_id,
                    file=record["file"],
                    outputSize=out_size,
                    alphaBounds=bounds,
                    sha256=sha256(out_path),
                    bytes=out_path.stat().st_size,
                )
                report["cells"].append(entry)
            except Exception as exc:  # noqa: BLE001 - 逐个格子记录失败，不中断整批
                entry.update(status="fail", reasons=[f"处理异常: {exc}"])
                report["cells"].append(entry)
                report["unusable"].append(entry)

    manifest = build_manifest(records)
    manifest_path = ASSET_DIR / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    report["outputs"]["manifest"] = {"file": str(manifest_path.relative_to(ROOT)), "sha256": sha256(manifest_path)}
    report["outputs"]["expressions"] = {
        r["file"]: {"sha256": sha256(r["path"]), "bytes": r["path"].stat().st_size} for r in records
    }
    report["summary"] = {
        "candidates": len(report["cells"]),
        "usable": len(records),
        "unusable": len(report["unusable"]),
    }
    contact_sheet(records)
    background_checks(records)
    REPORT.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"完成：{len(records)} 张可用，{len(report['unusable'])} 张不可用/未核对")
    print(f"清单: {manifest_path.relative_to(ROOT)}")
    print(f"报告: {REPORT.relative_to(ROOT)}")
    return 0


# ── 自检（合成图形，不产出角色素材） ─────────────────────────────────────────


def self_test() -> int:
    tmp = ROOT / ".tmp-expression-self-test"
    if tmp.exists():
        shutil.rmtree(tmp)
    (tmp / "source").mkdir(parents=True)
    # 造两张联系表：近不透明浅灰底 + 纯透明底，各有一个圆头 + 身体。
    for name, size, cols, rows, opaque in (
        ("sheet1.png", (300, 400), 3, 4, True),
        ("sheet2.png", (420, 240), 7, 2, False),
    ):
        im = Image.new("RGBA", size, (246, 243, 250, 252) if opaque else (0, 0, 0, 0))
        d = ImageDraw.Draw(im)
        cw, ch = size[0] // cols, size[1] // rows
        for r in range(rows):
            for c in range(cols):
                cx, cy = c * cw + cw // 2, r * ch + ch // 2
                d.ellipse([cx - 25, cy - 45, cx + 25, cy - 5], fill=(60, 40, 30, 255))
                d.rectangle([cx - 18, cy - 5, cx + 18, cy + 35], fill=(40, 80, 160, 255))
        im.save(tmp / "source" / name)
    cells1, cells2 = [], []
    for i in range(12):
        r, c = divmod(i, 3)
        cells1.append(
            {
                "index": i,
                "actorId": "a" if r < 2 else "b",
                "row": r,
                "col": c,
                "rect": [c * 100, r * 100, 100, 100],
                "emotion": "neutral" if i % 3 == 0 else "happy",
            }
        )
    for i in range(14):
        r, c = divmod(i, 7)
        cells2.append(
            {
                "index": i,
                "actorId": "a" if r == 0 else "b",
                "row": r,
                "col": c,
                "rect": [c * 60, r * 120, 60, 120],
                "emotion": "neutral" if i % 3 == 0 else ("thinking" if i % 3 == 1 else "happy"),
            }
        )
    crop = {
        "schema": 1,
        "sheets": [
            {
                "id": "expression-sheet-01",
                "file": str((tmp / "source" / "sheet1.png").relative_to(ROOT)),
                "size": [300, 400],
                "grid": {"cols": 3, "rows": 4},
                "alreadyCut": False,
                "cells": cells1,
            },
            {
                "id": "expression-sheet-02",
                "file": str((tmp / "source" / "sheet2.png").relative_to(ROOT)),
                "size": [420, 240],
                "grid": {"cols": 7, "rows": 2},
                "alreadyCut": True,
                "cells": cells2,
            },
        ],
    }
    (tmp / "crop-map.json").write_text(json.dumps(crop, ensure_ascii=False), encoding="utf-8")
    global CROP_MAP, ASSET_DIR, REPORT, ART, PREVIEWS, CHECKS
    old = (CROP_MAP, ASSET_DIR, REPORT, ART, PREVIEWS, CHECKS)
    ART = tmp
    CROP_MAP = tmp / "crop-map.json"
    ASSET_DIR = tmp / "out"
    REPORT = tmp / "report.json"
    PREVIEWS = tmp / "previews"
    CHECKS = PREVIEWS / "background-checks"
    try:
        code = run(load_crop_map())
        if code != 0:
            return code
        manifest = json.loads((ASSET_DIR / "manifest.json").read_text(encoding="utf-8"))
        assert len(manifest["actors"]) == 2, "应有两位角色"
        for actor in manifest["actors"]:
            files = {e["file"] for e in actor["expressions"]}
            for state, ids in actor["states"].items():
                for i in ids:
                    assert any(e["expressionId"] == i for e in actor["expressions"]), f"{state} 指向不存在的 {i}"
            assert files, "没有输出"
        print("self-test: OK")
        return 0
    finally:
        CROP_MAP, ASSET_DIR, REPORT, ART, PREVIEWS, CHECKS = old
        shutil.rmtree(tmp, ignore_errors=True)


def init_crop_map() -> int:
    specs = (
        ("expression-sheet-01", SHEET_01, 3, 4, False, [("a", 2), ("b", 2)]),
        ("expression-sheet-02", SHEET_02, 7, 2, True, [("a", 1), ("b", 1)]),
    )
    sheets = []
    for sheet_id, path, cols, rows, cut, actor_rows in specs:
        if not path.exists():
            print(f"缺少原图: {path.relative_to(ROOT)}", file=sys.stderr)
            return 2
        with Image.open(path) as im:
            w, h = im.size
            already = cut or np.asarray(im.convert("RGBA"))[:, :, 3].max() == 0
        cw, ch = w // cols, h // rows
        cells = []
        index = 0
        for actor, span in actor_rows:
            for _ in range(span):
                row = index // cols
                for col in range(cols):
                    cells.append(
                        {
                            "index": index,
                            "actorId": actor,
                            "row": row,
                            "col": col,
                            "rect": [col * cw, row * ch, cw, ch],
                            "emotion": None,
                        }
                    )
                    index += 1
        sheets.append(
            {
                "id": sheet_id,
                "file": str(path.relative_to(ROOT)),
                "size": [w, h],
                "grid": {"cols": cols, "rows": rows},
                "alreadyCut": bool(already),
                "cells": cells,
            }
        )
    CROP_MAP.parent.mkdir(parents=True, exist_ok=True)
    CROP_MAP.write_text(json.dumps({"schema": 1, "sheets": sheets}, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"写入 {CROP_MAP.relative_to(ROOT)}：{sum(len(s['cells']) for s in sheets)} 个格子，emotion 待人工核对")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="双角色表情素材管线")
    parser.add_argument("--check", action="store_true", help="只检查输入")
    parser.add_argument("--self-test", action="store_true", help="用合成图形自检")
    parser.add_argument("--init-crop-map", action="store_true", help="按原图实际尺寸生成等分裁切图（emotion 留空，待人工核对）")
    args = parser.parse_args(argv)
    if args.self_test:
        return self_test()
    if args.init_crop_map:
        return init_crop_map()
    sheets = load_crop_map() if CROP_MAP.exists() else []
    if args.check:
        problems = check_inputs(sheets) if sheets else [f"缺少裁切图: {CROP_MAP.relative_to(ROOT)}"]
        if problems:
            print("输入不完整：", file=sys.stderr)
            for p in problems:
                print(f"  - {p}", file=sys.stderr)
            return 2
        print("输入完整：两张原图尺寸与裁切图一致。")
        return 0
    if not sheets:
        print(f"缺少裁切图 {CROP_MAP.relative_to(ROOT)}，先运行 --init-crop-map", file=sys.stderr)
        return 2
    return run(sheets)


if __name__ == "__main__":
    raise SystemExit(main())
