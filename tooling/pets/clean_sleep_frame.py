#!/usr/bin/env python3
"""PET-SLEEP-ART-1: clear the isolated sliver at the top of the sleep cell.

The sleep frame is index 8 of ``src-04.png`` (3 columns x 3 rows, 512x341 cells):
its cell starts at (1024, 682).  The cell above it (``headpat`` frame 5, the same
column) draws a hand that reaches the bottom edge of its own row; the continuation
of that hand lands in the first six rows of the sleep cell, completely detached
from the sleeping pair (alpha component bbox y=0..5, x=238..369, main art starts
at y=92).  Scaled down, that detached sliver reads as a thin coloured line above
the heads.

This script clears *only* those detached top-band components inside the sleep cell.
It never touches frames 0-7 of the sheet, never crops the characters, and never
regenerates the artwork.  Run it from the repository root:

    python3 tooling/pets/clean_sleep_frame.py [--check]

``--check`` only reports whether the sliver is present (exit 1 if found).
"""
from __future__ import annotations

import argparse
import hashlib
import json
from collections import deque
from pathlib import Path

import numpy as np
from PIL import Image

SHEET = Path("app/assets/pets/zichuan-duo/src-04.png")
REPORT = Path("artwork/pets/zichuan-duo/sleep-frame8-fix.json")
PREVIEW_DIR = Path("artwork/pets/zichuan-duo/previews")

FRAME_X, FRAME_Y, FRAME_W, FRAME_H = 1024, 682, 512, 341
TOP_BAND = 12  # rows inspected for detached leftovers inside the cell


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def detached_top_mask(cell: np.ndarray) -> np.ndarray:
    """Alpha pixels in the top band whose 8-connected component never reaches the art."""
    alpha = cell[..., 3]
    mask = alpha > 0
    h, w = mask.shape
    seen = np.zeros_like(mask, dtype=bool)
    clear = np.zeros_like(mask, dtype=bool)
    for sy in range(min(TOP_BAND, h)):
        for sx in range(w):
            if not mask[sy, sx] or seen[sy, sx]:
                continue
            queue = deque([(sy, sx)])
            seen[sy, sx] = True
            points: list[tuple[int, int]] = []
            while queue:
                y, x = queue.popleft()
                points.append((y, x))
                for dy in (-1, 0, 1):
                    for dx in (-1, 0, 1):
                        ny, nx = y + dy, x + dx
                        if 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and not seen[ny, nx]:
                            seen[ny, nx] = True
                            queue.append((ny, nx))
            # A component that ends well inside the band cannot be part of the pair
            # (their hair starts at y=92 in this frame).
            if max(p[0] for p in points) < TOP_BAND + 2:
                for y, x in points:
                    clear[y, x] = True
    # Include the one-pixel anti-aliased fringe around the detached component.
    # Pad instead of np.roll: rolling would wrap row 0 onto the bottom edge.
    padded = np.pad(clear, 1, mode="constant", constant_values=False)
    grown = clear.copy()
    for dy in range(3):
        for dx in range(3):
            grown |= padded[dy:dy + clear.shape[0], dx:dx + clear.shape[1]]
    return grown & mask


def composite(cell: np.ndarray, background: tuple[int, int, int]) -> Image.Image:
    rgba = Image.fromarray(cell, "RGBA")
    base = Image.new("RGBA", rgba.size, background + (255,))
    return Image.alpha_composite(base, rgba).convert("RGB")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true", help="report only, do not write")
    args = parser.parse_args()

    before_hash = sha256(SHEET)
    image = Image.open(SHEET).convert("RGBA")
    array = np.array(image)
    if array.shape[:2] != (1023, 1536):
        raise SystemExit(f"unexpected sheet size: {array.shape[1]}x{array.shape[0]}")

    cell = array[FRAME_Y:FRAME_Y + FRAME_H, FRAME_X:FRAME_X + FRAME_W].copy()
    clear = detached_top_mask(cell)
    count = int(clear.sum())
    if count == 0:
        print("sleep frame 8: no detached top-band pixels")
        return 1 if args.check else 0

    ys, xs = np.where(clear)
    bbox = [int(xs.min()), int(ys.min()), int(xs.max()), int(ys.max())]
    print(f"sleep frame 8: detached top band {bbox}, {count} px")
    if args.check:
        return 1

    cell[clear] = 0
    array[FRAME_Y:FRAME_Y + FRAME_H, FRAME_X:FRAME_X + FRAME_W] = cell
    Image.fromarray(array, "RGBA").save(SHEET, optimize=True)

    # Proof that no other frame changed: every pixel outside the cleared set is identical.
    after = np.array(Image.open(SHEET).convert("RGBA"))
    changed = np.any(array != after, axis=-1)
    outside = changed.copy()
    outside[FRAME_Y:FRAME_Y + FRAME_H, FRAME_X:FRAME_X + FRAME_W] = False
    if outside.any():
        raise SystemExit(f"fix leaked outside the sleep cell: {int(outside.sum())} px")
    if int(after[..., 3][FRAME_Y:FRAME_Y + TOP_BAND, FRAME_X:FRAME_X + FRAME_W].sum()) != 0:
        raise SystemExit("top band still has alpha")

    PREVIEW_DIR.mkdir(parents=True, exist_ok=True)
    composite(cell, (255, 255, 255)).save(PREVIEW_DIR / "sleep-frame8-after.png")
    # The before crop is regenerated from git history by the caller; keep it if present.
    report = {
        "task": "PET-SLEEP-ART-1",
        "sheet": str(SHEET),
        "frame": 8,
        "cropRect": [FRAME_X, FRAME_Y, FRAME_W, FRAME_H],
        "clearedBBoxInCell": bbox,
        "clearedPixels": count,
        "sheetSha256Before": before_hash,
        "sheetSha256After": sha256(SHEET),
        "note": "Only the detached cell-above hand sliver in rows 0-5 was cleared; "
                "all other pixels, including frames 0-7, are byte-identical.",
    }
    REPORT.parent.mkdir(parents=True, exist_ok=True)
    REPORT.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
