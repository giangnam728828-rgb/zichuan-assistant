#!/usr/bin/env python3
"""`check_motion_policy.py` 的规则自测。

扫描器本身也是代码：正则写错会让「全部覆盖」变成一句空话。这里用临时目录
造几个小文件，断言分类正确（有动画且没问策略 = 未覆盖；问了 = 覆盖；人工
审阅标记 = 覆盖；`PageHero(` 这类名字里的 Hero 不算动画）。
"""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

import check_motion_policy as checker


def write(ui: Path, name: str, source: str) -> None:
    path = ui / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(source, encoding="utf-8")


class ScanTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.ui = self.root / "app" / "lib" / "ui"
        self.ui.mkdir(parents=True)

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_animated_widget_without_policy_is_reported(self) -> None:
        write(self.ui, "a.dart", "AnimatedContainer(duration: const Duration(milliseconds: 200))")
        reports = checker.scan(self.root, self.ui)
        self.assertEqual(len(reports), 1)
        self.assertFalse(reports[0].asks_policy)

    def test_policy_call_marks_covered(self) -> None:
        write(
            self.ui,
            "b.dart",
            "AnimatedContainer(duration: AppMotion.of(context, AppMotion.quick))",
        )
        reports = checker.scan(self.root, self.ui)
        self.assertTrue(reports[0].asks_policy)

    def test_media_query_animation_flag_marks_covered(self) -> None:
        write(
            self.ui,
            "c.dart",
            "final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;\nAnimatedSize(duration: reduce ? Duration.zero : d);",
        )
        reports = checker.scan(self.root, self.ui)
        self.assertTrue(reports[0].asks_policy)

    def test_reviewed_marker_marks_covered(self) -> None:
        write(self.ui, "d.dart", "// motion-policy: reviewed\nHero(tag: 'x', child: child)")
        reports = checker.scan(self.root, self.ui)
        self.assertTrue(reports[0].asks_policy)

    def test_page_hero_is_not_an_animation(self) -> None:
        # `PageHero(` 里有 `Hero(` 子串：没加单词边界时会误报。
        write(self.ui, "e.dart", "PageHero(hero: PageHeroData(title: 'x'))")
        self.assertEqual(checker.scan(self.root, self.ui), [])

    def test_animated_builder_is_not_an_animation(self) -> None:
        write(self.ui, "f.dart", "AnimatedBuilder(animation: _c, builder: (_, __) => child)")
        self.assertEqual(checker.scan(self.root, self.ui), [])

    def test_skip_list_excludes_theme_motion(self) -> None:
        write(self.ui, "theme/motion.dart", "AnimationController(vsync: this, duration: d)")
        self.assertEqual(checker.scan(self.root, self.ui), [])


if __name__ == "__main__":
    unittest.main()
