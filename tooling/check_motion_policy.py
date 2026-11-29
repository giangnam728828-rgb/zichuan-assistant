#!/usr/bin/env python3
"""动效策略覆盖扫描（v4.5 · 遗留项「MotionPolicy 控件级扫描」）。

全仓的动效分三档（MotionTier.essential / standard / decorative），是否放行由
`MotionPolicy` 决定（系统移除动画、用户关动画、低端机/发热降级）。管线的每一
个动画都要问一次策略，否则降级时会出现「背景已经不呼吸了，这个按钮还在弹」
这种半截手感。

这个脚本不判断「该不该有动画」，只回答两个问题：

1. 哪些文件里有动画，但整份文件一次都没问过策略？
2. 哪些文件的动画点特别多（>= --hot），值得人工过一遍？

用法：
    python3 tooling/check_motion_policy.py            # 报告
    python3 tooling/check_motion_policy.py --fail      # 有未覆盖文件时退出码 1
    python3 tooling/check_motion_policy.py --hot 6     # 调整「热点」阈值

退出码：0 通过；1 有未覆盖文件（只在 --fail 时）；2 路径不对。
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UI = ROOT / "app" / "lib" / "ui"

# 会自己走时间的动画。纯 `Duration` 常量、`Curves` 不算。
ANIMATION_PATTERNS = [
    r"AnimationController\s*\(",
    r"TweenAnimationBuilder",
    r"Animated(Container|Opacity|Switcher|Size|Positioned|Align|Padding|"
    r"DefaultTextStyle|Scale|Rotation|Slide|CrossFade|Theme|Icon|List|"
    r"PhysicalModel)\b",
    r"\.animateTo\s*\(",
    r"\.animateBack\s*\(",
    r"AnimationStyle\s*\(",
    r"(?<![A-Za-z])Hero\s*\(",
]

# 问过策略的写法。命中任意一个就算这个文件「有意识」。
POLICY_PATTERNS = [
    r"AppMotion\.of\s*\(",
    r"AppMotion\.reduced\s*\(",
    r"AppMotion\.fluid\s*\(",
    r"AppMotion\.scrollPhysics\s*\(",
    r"MotionPolicy",
    r"MotionTier",
    r"disableAnimations",
    r"maybeDisableAnimationsOf",
    r"PerformanceDefaults",
    r"ConversationTransition\.(duration|reduced)",
    # 人工审过、确认由框架或上游控件自己处理降级：在代码旁写这行标记。
    r"motion-policy: reviewed",
]

# 这些文件/目录是「策略本身」或无害的常量表，不参与统计。
SKIP = (
    "theme/motion.dart",
    "performance/motion_policy.dart",
    "performance/performance_policy.dart",
    "performance/performance_state.dart",
    "theme/theme.dart",
    "theme/shapes.dart",
    "theme/typography.dart",
    "theme/app_icons.dart",
    "theme/dsh_glyphs.dart",
    "l10n/",
    "theme/edge_fade.dart",  # 渐隐是静态的，不随动画开关变化
)


@dataclass
class FileReport:
    path: str
    hits: int
    asks_policy: bool


def scan(root: Path = ROOT, ui: Path | None = None) -> list[FileReport]:
    """扫描 `app/lib/ui` 下的动画点。`root`/`ui` 只给测试换目录用。"""
    ui = ui or (root / "app" / "lib" / "ui")
    reports: list[FileReport] = []
    for path in sorted(ui.rglob("*.dart")):
        rel = path.relative_to(root / "app" / "lib").as_posix()
        if any(rel.endswith(skip) or skip in rel for skip in SKIP):
            continue
        source = path.read_text(encoding="utf-8", errors="replace")
        hits = sum(len(re.findall(p, source)) for p in ANIMATION_PATTERNS)
        if hits == 0:
            continue
        asks = any(re.search(p, source) for p in POLICY_PATTERNS)
        reports.append(FileReport(rel, hits, asks))
    reports.sort(key=lambda r: (-r.hits, r.path))
    return reports


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fail", action="store_true", help="有未覆盖文件时退出 1")
    parser.add_argument("--hot", type=int, default=8, help="动画点热点阈值（默认 8）")
    parser.add_argument("--root", type=Path, default=ROOT, help="仓库根目录（测试用）")
    args = parser.parse_args()

    global UI
    UI = args.root / "app" / "lib" / "ui"
    if not UI.is_dir():
        print(f"找不到 {UI}", file=sys.stderr)
        return 2

    reports = scan(args.root, UI)
    if not reports:
        print("没有扫描到动画。")
        return 0

    missing = [r for r in reports if not r.asks_policy]
    hot = [r for r in reports if r.asks_policy and r.hits >= args.hot]
    total = sum(r.hits for r in reports)

    print(f"动画点 {total} 个，分布在 {len(reports)} 个文件；")
    print(f"其中 {len(reports) - len(missing)} 个文件问过动效策略，{len(missing)} 个没有。\n")

    if missing:
        print("未问策略：")
        for report in missing:
            print(f"  {report.hits:>3}  {report.path}")
        print()

    if hot:
        print(f"动效热点（>= {args.hot} 个点，已问策略，值得人工过一遍）：")
        for report in hot:
            print(f"  {report.hits:>3}  {report.path}")
        print()

    if args.fail and missing:
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
