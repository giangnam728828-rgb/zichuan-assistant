#!/usr/bin/env python3
"""Compare five golden screenshots without mutating any evidence source.

The tool deliberately treats every available source as an exact comparison:
there is no tolerance and no threshold that can turn a changed image into a
pass.  It compares the repository reference, the archived H evidence, a prior
round's source, and one candidate source.  The candidate may be the isolated
metadata fixture or the later main-tree output; the mode is recorded in every
report so the two must not be conflated.

Only the output directory is written.  It must be below this script's
``pixels/`` directory.  Source images, reference images, and old evidence are
never copied, changed, or deleted.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from collections import OrderedDict
from pathlib import Path
from typing import Any, Iterable

from PIL import Image, ImageChops


CASES = OrderedDict(
    [
        ("auto_approve_dark", ("chat", "chat/chat_golden_test.dart", "auto-approve mode (dark)")),
        ("auto_approve_light", ("chat", "chat/chat_golden_test.dart", "auto-approve mode (light)")),
        ("en_pet_settings_light", ("pets", "pets/pet_parts_test.dart", "宠物设置 golden (en)")),
        ("pet_settings_dark", ("pets", "pets/pet_parts_test.dart", "宠物设置 golden (dark)")),
        ("pet_settings_light", ("pets", "pets/pet_parts_test.dart", "宠物设置 golden (light)")),
    ]
)

# These are diagnostic regions from the archived verifier.  They are not
# acceptance thresholds.  All pixels in each region are counted exactly.
CHAT_MESSAGE_BOX = (12, 165, 370, 675)
CHAT_BOTTOM_BOX = (0, 721, 390, 844)
PET_ENGLISH_NAME_BOX = (75, 542, 255, 566)

ROLE_LABELS = {
    "h": "原 H",
    "previous": "上轮错误来源",
    "candidate": "候选来源",
}


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def box_list(box: tuple[int, int, int, int] | None) -> list[int] | None:
    return list(box) if box is not None else None


def empty_metric(status: str, box: tuple[int, int, int, int] | None = None) -> dict[str, Any]:
    return {
        "status": status,
        "box_exclusive": box_list(box),
        "pixels": None,
        "sum_abs_channel_delta": None,
        "max_channel_delta": None,
    }


def metric_from_diff(
    diff: Image.Image,
    box: tuple[int, int, int, int] | None = None,
    excluded: Iterable[tuple[int, int, int, int]] = (),
) -> dict[str, Any]:
    """Return exact changed-pixel metrics for a region of an RGBA diff."""
    width, height = diff.size
    if box is None:
        x0, y0, x1, y1 = 0, 0, width, height
    else:
        x0, y0, x1, y1 = box
        x0, y0 = max(0, x0), max(0, y0)
        x1, y1 = min(width, x1), min(height, y1)
    excluded_boxes = tuple(excluded)
    pixels = diff.load()
    changed = 0
    total = 0
    max_delta = 0
    min_x, min_y, max_x, max_y = width, height, -1, -1
    for y in range(y0, y1):
        for x in range(x0, x1):
            if any(ex <= x < ex1 and ey <= y < ey1 for ex, ey, ex1, ey1 in excluded_boxes):
                continue
            values = pixels[x, y]
            magnitude = max(values)
            total += sum(values)
            if magnitude:
                changed += 1
                max_delta = max(max_delta, magnitude)
                min_x, min_y = min(min_x, x), min(min_y, y)
                max_x, max_y = max(max_x, x), max(max_y, y)
    return {
        "status": "CHANGED" if changed else "EXACT",
        "box_exclusive": [min_x, min_y, max_x + 1, max_y + 1] if changed else None,
        "pixels": changed,
        "sum_abs_channel_delta": total,
        "max_channel_delta": max_delta,
    }


def image_metadata(path: Path) -> dict[str, Any]:
    result: dict[str, Any] = {
        "path": str(path),
        "exists": path.exists(),
        "is_file": path.is_file(),
    }
    if not path.exists():
        result["status"] = "MISSING"
        return result
    if not path.is_file():
        result["status"] = "NOT_A_FILE"
        return result
    result["bytes"] = path.stat().st_size
    result["sha256"] = sha256_file(path)
    try:
        with Image.open(path) as image:
            result.update(
                {
                    "status": "READABLE",
                    "format": image.format,
                    "mode": image.mode,
                    "size": list(image.size),
                }
            )
    except Exception as exc:  # Pillow's decoder errors are evidence, not a crash.
        result["status"] = "UNREADABLE"
        result["error"] = f"{type(exc).__name__}: {exc}"
    return result


def load_rgba(path: Path) -> Image.Image | None:
    if not path.is_file():
        return None
    try:
        with Image.open(path) as image:
            return image.convert("RGBA")
    except Exception:
        return None


def save_diff_visual(diff: Image.Image, path: Path) -> None:
    """Write a red-on-transparent diagnostic image, never an input image."""
    pixels = diff.load()
    width, height = diff.size
    data = []
    for y in range(height):
        for x in range(width):
            rgba = pixels[x, y]
            magnitude = max(rgba)
            if magnitude == 0:
                data.append((0, 0, 0, 0))
            else:
                # This alpha is only for legibility. Exact numbers remain in JSON.
                data.append((255, 0, 0, max(64, min(255, magnitude * 4))))
    visual = Image.new("RGBA", diff.size)
    visual.putdata(data)
    path.parent.mkdir(parents=True, exist_ok=True)
    visual.save(path, format="PNG")


def difference(reference: Image.Image | None, actual: Image.Image | None) -> dict[str, Any]:
    if reference is None:
        return {"status": "REFERENCE_UNAVAILABLE"}
    if actual is None:
        return {"status": "SOURCE_UNAVAILABLE"}
    if reference.size != actual.size:
        return {
            "status": "DIMENSION_MISMATCH",
            "reference_size": list(reference.size),
            "source_size": list(actual.size),
        }
    diff = ImageChops.difference(reference, actual)
    full = metric_from_diff(diff)
    return {
        "status": "PASS_EXACT" if full["pixels"] == 0 else "FAIL_EXACT",
        "reference_size": list(reference.size),
        "source_size": list(actual.size),
        "full": full,
        "diff_image": diff,
    }


def chat_edge_errors(reference: Image.Image, actual: Image.Image) -> dict[str, Any]:
    """Reproduce the archived edge-shift diagnostic, including d=18."""
    def edges(frame: Image.Image) -> Image.Image:
        gray = frame.convert("L")
        return ImageChops.difference(gray, ImageChops.offset(gray, 1, 0))

    master_edges = edges(reference)
    actual_band = edges(actual).crop((12, 165, 370, 675))
    errors: dict[int, int] = {}
    for shift in range(-80, 81):
        band = master_edges.crop((12, 165 + shift, 370, 675 + shift))
        delta = ImageChops.difference(actual_band, band)
        errors[shift] = sum(index * count for index, count in enumerate(delta.histogram()))
    best = min(errors, key=lambda shift: (errors[shift], shift))
    raw_at_18 = ImageChops.difference(
        actual.crop((12, 165, 370, 675)), reference.crop((12, 183, 370, 693))
    )
    return {
        "best_upward_shift": best,
        "error_at_best": errors[best],
        "error_at_zero": errors[0],
        "error_at_18": errors[18],
        "raw_pixels_at_shift_18": metric_from_diff(raw_at_18)["pixels"],
        "diagnostic_status": "EXACT_18_OBSERVED" if best == 18 else "NOT_18",
        "meaning": "positive d aligns actual message edges with reference y+d; d=18 is an upward 18px diagnostic",
    }


def region_metrics(group: str, diff: Image.Image) -> dict[str, Any]:
    width, height = diff.size
    if group == "chat":
        regions = {
            "message_band": (CHAT_MESSAGE_BOX, ()),
            "bottom_band": (CHAT_BOTTOM_BOX, ()),
            "outside_message_and_bottom": (
                None,
                (CHAT_MESSAGE_BOX, CHAT_BOTTOM_BOX),
            ),
            "english_name_region": None,
            "outside_english_name": None,
        }
    else:
        regions = {
            "message_band": None,
            "bottom_band": None,
            "outside_message_and_bottom": None,
            "english_name_region": (PET_ENGLISH_NAME_BOX, ()),
            "outside_english_name": (None, (PET_ENGLISH_NAME_BOX,)),
        }
    result: dict[str, Any] = {
        "full": metric_from_diff(diff),
        "coordinate_system": {"width": width, "height": height, "origin": "top-left"},
    }
    for name, definition in regions.items():
        if definition is None:
            result[name] = {"status": "NOT_APPLICABLE", "box_exclusive": None}
        else:
            box, excluded = definition
            result[name] = metric_from_diff(diff, box, excluded)
    return result


def compare_source(
    reference_path: Path,
    reference: Image.Image | None,
    group: str,
    source_name: str,
    test_path: Path,
    master_path: Path,
    companion_paths: dict[str, Path],
    diff_dir: Path,
) -> dict[str, Any]:
    source_meta = image_metadata(test_path)
    master_meta = image_metadata(master_path)
    source = {
        "role": source_name,
        "source_image": source_meta,
        "master_image": master_meta,
        "companions": {name: image_metadata(path) for name, path in companion_paths.items()},
        "reference_path": str(reference_path),
    }
    actual = load_rgba(test_path)
    comparison = difference(reference, actual)
    # Do not put a PIL object into JSON.
    diff_image = comparison.pop("diff_image", None)
    if diff_image is not None:
        comparison["regions"] = region_metrics(group, diff_image)
        if group == "chat":
            comparison["message_edges"] = chat_edge_errors(reference, actual)  # type: ignore[arg-type]
        artifact_name = f"{source_name}_vs_reference.png"
        artifact_path = diff_dir / artifact_name
        save_diff_visual(diff_image, artifact_path)
        comparison["diff_visual"] = str(artifact_path)
    source["comparison"] = comparison

    if reference is None:
        source["master_validation"] = {"status": "REFERENCE_UNAVAILABLE"}
    else:
        master = load_rgba(master_path)
        master_diff = difference(reference, master)
        master_diff.pop("diff_image", None)
        source["master_validation"] = {
            "status": "MASTER_EXACT" if master_diff.get("status") == "PASS_EXACT" else master_diff.get("status"),
            "comparison": master_diff,
        }
    return source


def candidate_path(root: Path, layout: str, group: str, name: str) -> Path:
    if layout == "flat":
        return root / f"{name}_testImage.png"
    return root / group / f"{name}_testImage.png"


def companion_paths(root: Path, layout: str, group: str, name: str) -> dict[str, Path]:
    folder = root if layout == "flat" else root / group
    return {
        suffix: folder / f"{name}_{suffix}.png"
        for suffix in ("isolatedDiff", "maskedDiff")
    }


def source_paths(
    contract_images: Path,
    previous_root: Path,
    candidate_root: Path,
    candidate_layout: str,
    group: str,
    name: str,
) -> dict[str, tuple[Path, Path, dict[str, Path]]]:
    h_folder = contract_images / "before"
    h_companions = companion_paths(h_folder, "flat", group, name)
    previous_folder = previous_root / group
    candidate_folder = candidate_root if candidate_layout == "flat" else candidate_root / group
    return {
        "h": (
            h_folder / f"{name}_testImage.png",
            h_folder / f"{name}_masterImage.png",
            h_companions,
        ),
        "previous": (
            previous_folder / f"{name}_testImage.png",
            previous_folder / f"{name}_masterImage.png",
            companion_paths(previous_root, "grouped", group, name),
        ),
        "candidate": (
            candidate_folder / f"{name}_testImage.png",
            candidate_folder / f"{name}_masterImage.png",
            companion_paths(candidate_root, candidate_layout, group, name),
        ),
    }


def read_hash_manifest(path: Path | None) -> dict[str, str]:
    if path is None or not path.is_file():
        return {}
    result: dict[str, str] = {}
    for line_number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        text = line.strip()
        if not text or text.startswith("#"):
            continue
        parts = text.split(None, 1)
        if len(parts) != 2 or len(parts[0]) != 64:
            raise ValueError(f"Invalid SHA-256 manifest line {path}:{line_number}")
        result[parts[1].lstrip("* ")] = parts[0]
    return result


def reference_hash_check(
    reference_hashes: dict[str, str],
    repo: Path,
    rows: dict[str, Any],
) -> dict[str, Any]:
    if not reference_hashes:
        return {"status": "NOT_PROVIDED", "checks": []}
    checks = []
    for name, (group, _source, _title) in CASES.items():
        relative = f"test/{group}/goldens/{name}.png"
        path = repo / "app" / relative
        observed = sha256_file(path) if path.is_file() else None
        expected = reference_hashes.get(relative)
        checks.append(
            {
                "case": name,
                "path": str(path),
                "expected_sha256": expected,
                "observed_sha256": observed,
                "exact": bool(expected and observed and expected == observed),
            }
        )
    return {
        "status": "MATCHED" if all(item["exact"] for item in checks) else "MISMATCHED",
        "checks": checks,
    }


def verify_h_metadata(metadata_path: Path | None, rows: dict[str, Any]) -> dict[str, Any]:
    if metadata_path is None:
        return {"status": "NOT_PROVIDED", "path": None, "checks": []}
    if not metadata_path.is_file():
        return {"status": "MISSING", "path": str(metadata_path), "checks": []}
    try:
        report = json.loads(metadata_path.read_text(encoding="utf-8"))
    except Exception as exc:
        return {"status": "UNREADABLE", "path": str(metadata_path), "error": str(exc), "checks": []}
    checks = []
    expected_comparison = report.get("comparison", {})
    for name in CASES:
        case_report = expected_comparison.get(name, {})
        expected = case_report.get("before", {})
        observed = rows.get(name, {}).get("sources", {}).get("h", {})
        actual_meta = observed.get("source_image", {})
        actual_cmp = observed.get("comparison", {})
        actual_full = actual_cmp.get("full", {})
        expected_sha = expected.get("sha256", {})
        observed_sha = {
            "testImage": actual_meta.get("sha256"),
            "masterImage": observed.get("master_image", {}).get("sha256"),
            "isolatedDiff": observed.get("companions", {}).get("isolatedDiff", {}).get("sha256"),
            "maskedDiff": observed.get("companions", {}).get("maskedDiff", {}).get("sha256"),
        }
        exact_fields = {
            "size": case_report.get("size") == actual_meta.get("size"),
            "pixels": expected.get("pixels") == actual_full.get("pixels"),
            "box_exclusive": expected.get("box_exclusive") == actual_full.get("box_exclusive"),
            "sha256": expected_sha == observed_sha,
        }
        checks.append(
            {
                "case": name,
                "exact_fields": exact_fields,
                "exact": all(exact_fields.values()),
                "expected": {
                    "size": case_report.get("size"),
                    "pixels": expected.get("pixels"),
                    "box_exclusive": expected.get("box_exclusive"),
                    "sha256": expected_sha,
                },
                "observed": {
                    "size": actual_meta.get("size"),
                    "pixels": actual_full.get("pixels"),
                    "box_exclusive": actual_full.get("box_exclusive"),
                    "sha256": observed_sha,
                },
            }
        )
    return {
        "status": "MATCHED" if all(item["exact"] for item in checks) else "MISMATCHED",
        "path": str(metadata_path),
        "app_head_from_report": report.get("app_head"),
        "historical_base_from_report": report.get("historical_base"),
        "tool_from_report": report.get("tool"),
        "checks": checks,
    }


def pairwise_metric(a: Image.Image | None, b: Image.Image | None) -> dict[str, Any]:
    result = difference(a, b)
    result.pop("diff_image", None)
    if "full" in result:
        return result["full"] | {"status": result["status"]}
    return result


def make_markdown(report: dict[str, Any]) -> str:
    mode = report["mode"]
    candidate_label = report["candidate_label"]
    lines = [
        "# 五图像素证据差异与校核记录",
        "",
        f"- **运行模式：** `{mode}`",
        f"- **候选来源：** {candidate_label}",
        f"- **运行时间：** `{report['run_note']}`",
        "- **精确性规则：** 不使用阈值；只有 `PASS_EXACT`（changed pixels = 0）才是逐像素通过。消息位移 18、底部带、英文名带只作诊断，不能覆盖 `FAIL_EXACT`。",
        "- **主树声明：** 本记录不把隔离 metadata 运行称为主树终测；主树候选缺图时明确列为 `MISSING_SOURCE`。",
        "",
        "## 来源与 H 证据",
        "",
        f"- 原参考：`{report['repo']}/app/test/*/goldens/*.png`。",
        f"- 原 H：`{report['contract_images']}/before/*_testImage.png`，以隔离 `metadata-report.json` 的 `before` 摘要核对。",
        f"- 上轮错误来源：`{report['previous_root']}`（只读，不推断为 H）。",
        f"- 候选：`{report['candidate_root']}`；当前候选标签为 **{candidate_label}**。",
        "",
        f"- reference SHA-256 校核：`{report['reference_hash_check']['status']}`。",
        f"- 原 H 与 metadata-report 校核：`{report['h_metadata_check']['status']}`。",
    ]
    if mode == "isolated-metadata":
        lines += ["", "> 这是隔离 metadata 组的示例运行。它证明脚本和证据读取链可运行，不证明主树已终测或已修复。"]
    elif mode == "final-main-tree":
        lines += ["", "> 这是主树候选模式；每一图仍按存在性和逐像素结果判定，缺图不视为通过。"]
    lines += ["", "## 五图汇总", "", "| 图 | 尺寸 | 原 H | 上轮错误来源 | 候选 | 关键诊断 |", "|---|---:|---|---|---|---|"]
    for name, row in report["cases"].items():
        ref_size = row.get("reference", {}).get("size", "MISSING")
        statuses = []
        for role in ("h", "previous", "candidate"):
            source = row["sources"][role]
            comparison = source.get("comparison", {})
            statuses.append(f"{comparison.get('status', 'UNKNOWN')} ({comparison.get('full', {}).get('pixels', '-')})")
        diagnostics = []
        candidate_cmp = row["sources"]["candidate"].get("comparison", {})
        if "message_edges" in candidate_cmp:
            edge = candidate_cmp["message_edges"]
            diagnostics.append(f"shift={edge['best_upward_shift']} (18:{edge['diagnostic_status']})")
            diagnostics.append(f"bottom={candidate_cmp.get('regions', {}).get('bottom_band', {}).get('pixels', '-')}")
        if "regions" in candidate_cmp and candidate_cmp["regions"].get("english_name_region", {}).get("status") != "NOT_APPLICABLE":
            regions = candidate_cmp["regions"]
            diagnostics.append(f"英文名={regions.get('english_name_region', {}).get('pixels', '-')} / 区域外={regions.get('outside_english_name', {}).get('pixels', '-')}")
        lines.append(f"| `{name}` | `{ref_size}` | `{statuses[0]}` | `{statuses[1]}` | `{statuses[2]}` | {'；'.join(diagnostics) or '—'} |")
    lines += ["", "## 逐图详情", ""]
    for name, row in report["cases"].items():
        lines += [f"### `{name}` — {row['title']}", "", f"- 参考：`{row['reference']['path']}`；尺寸 `{row['reference'].get('size', 'MISSING')}`；SHA-256 `{row['reference'].get('sha256', 'MISSING')}`。"]
        for role in ("h", "previous", "candidate"):
            source = row["sources"][role]
            cmp = source.get("comparison", {})
            image = source.get("source_image", {})
            full = cmp.get("full", {})
            lines.append(
                f"- **{ROLE_LABELS[role]}**：`{image.get('path')}`；文件 `{image.get('status')}`；尺寸 `{image.get('size', 'MISSING')}`；SHA-256 `{image.get('sha256', 'MISSING')}`；结果 `{cmp.get('status')}`；差异像素 `{full.get('pixels', '-')}`；包围区 `{full.get('box_exclusive', '-')}`。"
            )
            master = source.get("master_validation", {})
            lines.append(f"  - masterImage 精确校核：`{master.get('status')}`；路径 `{source.get('master_image', {}).get('path')}`。")
            regions = cmp.get("regions", {})
            if regions:
                lines.append(
                    "  - 区域："
                    f"message `{regions.get('message_band', {}).get('pixels', '-')}`；"
                    f"bottom `{regions.get('bottom_band', {}).get('pixels', '-')}`；"
                    f"英文名 `{regions.get('english_name_region', {}).get('pixels', '-')}`；"
                    f"英文名区域外 `{regions.get('outside_english_name', {}).get('pixels', '-')}`；"
                    f"消息与底部区域外 `{regions.get('outside_message_and_bottom', {}).get('pixels', '-')}`。"
                )
            if "message_edges" in cmp:
                edge = cmp["message_edges"]
                lines.append(
                    f"  - 消息边缘诊断：最佳上移 `{edge['best_upward_shift']}`；error@0 `{edge['error_at_zero']}`；error@18 `{edge['error_at_18']}`；原始像素@18 `{edge['raw_pixels_at_shift_18']}`；`{edge['diagnostic_status']}`。"
                )
            if cmp.get("diff_visual"):
                lines.append(f"  - 可读差异图（红色仅为可视化）：`{cmp['diff_visual']}`。")
        lines.append("")
    lines += ["## 证据校核明细", "", "### 原 H 对 metadata-report", "", f"状态：`{report['h_metadata_check']['status']}`。"]
    for check in report["h_metadata_check"].get("checks", []):
        lines.append(f"- `{check['case']}`：`{'MATCH' if check['exact'] else 'MISMATCH'}`；字段 `{check['exact_fields']}`。")
    lines += ["", "### 参考 SHA-256", ""]
    for check in report["reference_hash_check"].get("checks", []):
        lines.append(f"- `{check['case']}`：`{'MATCH' if check['exact'] else 'MISMATCH'}`。")
    lines += ["", "## 证据局限", "", "- `previous` 与 `candidate` 只按文件路径和像素读取，脚本不替它们证明产生于某次 Flutter 运行。", "- 缺少的 PNG 不会被补齐、猜测或当作通过；报告保留 `MISSING_SOURCE`。", "- 18px、底部带和英文名带是固定坐标的观察窗口；它们不是产品契约，也不放宽全图精确比较。", "- 原 H 版本身份来自现有隔离 `metadata-report.json` 和随附报告文字；本脚本不执行 Git、网络、Flutter 或测试命令。", ""]
    return "\n".join(lines)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, required=True, help="application repository root containing app/test/goldens")
    parser.add_argument("--contract-images", type=Path, required=True, help="contract-evidence-tests/images")
    parser.add_argument("--previous-root", type=Path, required=True, help="align123/before; grouped by chat/ or pets/")
    parser.add_argument("--candidate-root", type=Path, required=True, help="candidate root")
    parser.add_argument("--candidate-layout", choices=("grouped", "flat"), default="grouped")
    parser.add_argument("--metadata-report", type=Path, help="existing isolated metadata-report.json for H cross-check")
    parser.add_argument("--reference-sha", type=Path, help="optional references.sha256 manifest")
    parser.add_argument("--out", type=Path, required=True, help="new report directory below align123/pixels")
    parser.add_argument("--mode", choices=("isolated-metadata", "final-main-tree"), required=True)
    parser.add_argument("--candidate-label", default=None, help="human-readable candidate label")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    script_dir = Path(__file__).resolve().parent
    out = args.out.resolve()
    try:
        out.relative_to(script_dir)
    except ValueError:
        raise SystemExit(f"Refusing to write outside pixels/: {out}")
    if out.exists():
        raise SystemExit(f"Refusing to overwrite existing output directory: {out}")
    out.mkdir(parents=True)
    diff_root = out / "diffs"
    diff_root.mkdir()

    candidate_label = args.candidate_label or (
        "隔离 metadata 组（非主树终测）" if args.mode == "isolated-metadata" else "最终主树候选（仅按实际存在文件）"
    )
    report: dict[str, Any] = {
        "tool": "align123/pixels/compare_pixel_evidence.py",
        "mode": args.mode,
        "candidate_label": candidate_label,
        "run_note": "offline exact comparison; no Git/network/Flutter/test operation",
        "command": [str(part) for part in sys.argv],
        "repo": str(args.repo),
        "contract_images": str(args.contract_images),
        "previous_root": str(args.previous_root),
        "candidate_root": str(args.candidate_root),
        "candidate_layout": args.candidate_layout,
        "claims": {
            "main_tree_final_run": False if args.mode == "isolated-metadata" else "candidate files only; no Flutter result asserted",
            "thresholds_used": False,
            "source_images_modified": False,
        },
        "cases": OrderedDict(),
    }
    reference_hashes = read_hash_manifest(args.reference_sha)
    for name, (group, source, title) in CASES.items():
        reference_path = args.repo / "app" / "test" / group / "goldens" / f"{name}.png"
        reference_meta = image_metadata(reference_path)
        reference = load_rgba(reference_path)
        paths = source_paths(args.contract_images, args.previous_root, args.candidate_root, args.candidate_layout, group, name)
        row: dict[str, Any] = {
            "source": source,
            "title": title,
            "reference": reference_meta,
            "sources": OrderedDict(),
        }
        for role, (test_path, master_path, companions) in paths.items():
            row["sources"][role] = compare_source(
                reference_path,
                reference,
                group,
                role,
                test_path,
                master_path,
                companions,
                diff_root / name,
            )
        report["cases"][name] = row

    report["reference_hash_check"] = reference_hash_check(reference_hashes, args.repo, report["cases"])
    report["h_metadata_check"] = verify_h_metadata(args.metadata_report, report["cases"])
    # Pairwise comparisons are kept separate from exact reference status.  They
    # help explain source drift but never grant a pass.
    pairwise: dict[str, Any] = OrderedDict()
    for name, row in report["cases"].items():
        images = {
            role: load_rgba(Path(row["sources"][role]["source_image"]["path"]))
            for role in ("h", "previous", "candidate")
        }
        pairwise[name] = {
            "candidate_vs_h": pairwise_metric(images["candidate"], images["h"]),
            "candidate_vs_previous": pairwise_metric(images["candidate"], images["previous"]),
            "h_vs_previous": pairwise_metric(images["h"], images["previous"]),
        }
    report["pairwise"] = pairwise

    (out / "five-image-report.json").write_text(
        json.dumps(report, indent=2, ensure_ascii=False, default=str) + "\n", encoding="utf-8"
    )
    (out / "five-image-report.md").write_text(make_markdown(report), encoding="utf-8")
    print(json.dumps({"output": str(out), "mode": args.mode, "h_metadata": report["h_metadata_check"]["status"]}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, OSError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(2)
