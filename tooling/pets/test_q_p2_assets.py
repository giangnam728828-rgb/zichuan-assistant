#!/usr/bin/env python3
"""P2 正式资源包的回归测试。

不依赖三个原始压缩包：CI 只拿到仓库里的 167 帧、manifest、基线哈希和
pubspec。像素级校验、结构校验、walk-v2 冻结保护都在这里完成。

运行：
    python3 -m unittest tooling/pets/test_q_p2_assets.py -v
"""

from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
import q_action_pipeline as qp  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / "app" / "assets" / "pets"
MANIFEST_PATH = ASSETS / "zichuan-q" / "manifest.json"
REPORT_PATH = ROOT / "artwork" / "pets" / "zichuan-q" / "p2-import-report.json"
BASELINE_PATH = ROOT / "tooling" / "pets" / "fixtures" / "p2_asset_baseline.json"
PUBSPEC = ROOT / "app" / "pubspec.yaml"

EXPECTED_ACTIONS = {
    "idle_breathe", "idle_blink", "start_walk", "walk", "stop_walk", "walk_v3",
    "turn", "tap", "wave", "touch", "drag_lift", "drag_land",
}


def load_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def make_png(path: Path, box: tuple[int, int, int, int] | None = None,
             size: tuple[int, int] = (640, 720)) -> None:
    im = Image.new("RGBA", size, (0, 0, 0, 0))
    if box is not None:
        x, y, w, h = box
        ImageDraw.Draw(im).rectangle((x, y, x + w - 1, y + h - 1), fill=(220, 80, 120, 255))
    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path)


class ManifestContractTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.manifest = load_json(MANIFEST_PATH)

    def action(self, actor: str, name: str) -> dict:
        return self.manifest["actors"][actor]["actions"][name]

    def test_schema_version_actors_and_action_set(self) -> None:
        self.assertEqual(self.manifest["schema"], qp.P2_SCHEMA)
        self.assertEqual(self.manifest["version"], qp.P2_VERSION)
        self.assertEqual(self.manifest["canvas"], {"w": 640, "h": 720})
        self.assertEqual(self.manifest["anchor"], {"x": 320, "baseline": 712})
        self.assertEqual(set(self.manifest["actors"]), {"a", "b"})
        for actor in ("a", "b"):
            self.assertEqual(set(self.manifest["actors"][actor]["actions"]), EXPECTED_ACTIONS)

    def test_frame_counts_ms_and_loop(self) -> None:
        for actor in ("a", "b"):
            for action, spec in qp.P2_ACTION_SPECS.items():
                entry = self.action(actor, action)
                self.assertEqual(entry["loop"], spec["loop"], f"{actor}/{action}/loop")
                for direction in spec["directions"]:
                    clip = entry["directions"][direction]
                    expected = qp._p2_expected_count(action, direction, actor)
                    self.assertEqual(len(clip["frames"]), expected, f"{actor}/{action}/{direction}")
                    self.assertEqual(clip["frameMs"], [spec["frame_ms"]] * expected)
                    self.assertEqual([f["order"] for f in clip["frames"]], list(range(expected)))
                    self.assertTrue(all(f["ms"] == spec["frame_ms"] for f in clip["frames"]))
            for direction in ("left", "right"):
                clip = self.action(actor, "walk")["directions"][direction]
                self.assertEqual(len(clip["frames"]), 8, f"{actor}/walk/{direction}")
                self.assertEqual(clip["frameMs"], [110] * 8)

    def test_idle_blink_is_one_shot_and_turn_keeps_directions(self) -> None:
        for actor in ("a", "b"):
            blink = self.action(actor, "idle_blink")
            self.assertFalse(blink["loop"])
            self.assertTrue(blink["oneShot"])
            turn = self.action(actor, "turn")
            self.assertEqual(set(turn["directions"]), {"front_left", "front_right"})
            self.assertIn("MascotFacing", turn["directionSemantics"])

    def test_alpha_bounds_are_xywh_and_inside_canvas(self) -> None:
        count = 0
        for actor in ("a", "b"):
            for action in EXPECTED_ACTIONS:
                entry = self.action(actor, action)
                for clip in entry["directions"].values():
                    for frame in clip["frames"]:
                        b = frame["alphaBounds"]
                        self.assertEqual(len(b), 4, frame["file"])
                        self.assertTrue(all(isinstance(v, int) for v in b), frame["file"])
                        x, y, w, h = b
                        self.assertGreater(w, 0, frame["file"])
                        self.assertGreater(h, 0, frame["file"])
                        self.assertGreaterEqual(x, 0)
                        self.assertGreaterEqual(y, 0)
                        self.assertLessEqual(x + w, 640, f"{frame['file']} x+w")
                        self.assertLessEqual(y + h, 720, f"{frame['file']} y+h")
                        count += 1
        self.assertEqual(count, 167)

    def test_hit_bounds_is_stable_idle_union(self) -> None:
        for actor in ("a", "b"):
            boxes = []
            for action in ("idle_breathe", "idle_blink"):
                for frame in self.action(actor, action)["directions"]["front"]["frames"]:
                    boxes.append(frame["alphaBounds"])
            union = qp.union_of(boxes)
            self.assertEqual(self.manifest["actors"][actor]["hitBounds"], qp.stable_hit(union))
        self.assertEqual(self.manifest["actors"]["a"]["hitBounds"], {"x": 174, "y": 151, "w": 293, "h": 561})
        self.assertEqual(self.manifest["actors"]["b"]["hitBounds"], {"x": 221, "y": 151, "w": 198, "h": 561})

    def test_walk_v2_and_walk_v3_are_separate(self) -> None:
        walk = self.action("a", "walk")
        v3 = self.action("a", "walk_v3")
        self.assertTrue(walk["frozen"])
        self.assertTrue(v3["runtimeCandidate"])
        self.assertEqual(walk["replaces"] if "replaces" in walk else None, None)
        self.assertEqual(v3["replaces"], "walk")
        for direction in ("left", "right"):
            for frame in walk["directions"][direction]["frames"]:
                self.assertIn(f"/walk_{direction}/", frame["file"])
            for frame in v3["directions"][direction]["frames"]:
                self.assertIn(f"/walk_v3/{direction}/", frame["file"])

    def test_source_provenance_is_recorded(self) -> None:
        self.assertEqual(self.manifest["source"], qp.P2_SOURCE_LABEL)
        report = load_json(REPORT_PATH)
        self.assertEqual(report["source"], qp.P2_SOURCE_LABEL)
        self.assertEqual(report["counts"], {"frames": 167, "actors": 2, "actionGroups": 34})
        self.assertEqual(report["walkV2"]["frames"], 32)
        self.assertTrue(report["sourcePackage"]["imported"])
        self.assertEqual([x["name"] for x in report["referencePackages"]],
                         ["02 高保真细节参考包", "03 精选参考包"])
        self.assertTrue(all(x["imported"] is False for x in report["referencePackages"]))


class AssetsOnDiskTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.manifest = load_json(MANIFEST_PATH)
        cls.baseline = load_json(BASELINE_PATH)
        cls.baseline_by_asset = {f["asset"]: f["sha256"] for f in cls.baseline["files"]}

    def test_all_png_pixels_match_manifest_alpha_bounds(self) -> None:
        for actor in ("a", "b"):
            for action in EXPECTED_ACTIONS:
                entry = self.manifest["actors"][actor]["actions"][action]
                for direction, clip in entry["directions"].items():
                    for frame in clip["frames"]:
                        path = ASSETS / frame["file"]
                        self.assertTrue(path.is_file(), frame["file"])
                        with Image.open(path) as im:
                            self.assertEqual(im.format, "PNG")
                            self.assertEqual(im.size, (640, 720), frame["file"])
                            self.assertEqual(im.mode, "RGBA", frame["file"])
                            alpha = np.array(im.convert("RGBA"))[:, :, 3]
                        corners = [int(alpha[0, 0]), int(alpha[0, -1]), int(alpha[-1, 0]), int(alpha[-1, -1])]
                        self.assertEqual(corners, [0, 0, 0, 0], frame["file"])
                        actual = qp.alpha_bounds_at(alpha, 0)
                        self.assertEqual(actual, frame["alphaBounds"], frame["file"])

    def test_baseline_sha256_protects_all_167_frames(self) -> None:
        self.assertEqual(len(self.baseline["files"]), 167)
        seen = set()
        for item in self.baseline["files"]:
            path = ASSETS / item["asset"]
            self.assertTrue(path.is_file(), item["asset"])
            self.assertEqual(qp.sha256(path), item["sha256"], item["asset"])
            seen.add(item["asset"])
        for actor in ("a", "b"):
            for action in EXPECTED_ACTIONS:
                for clip in self.manifest["actors"][actor]["actions"][action]["directions"].values():
                    for frame in clip["frames"]:
                        self.assertIn(frame["file"], seen)

    def test_walk_v2_32_frames_are_untouched(self) -> None:
        walk_v2 = [x for x in self.baseline["files"] if x["manifestAction"] == "walk"]
        self.assertEqual(len(walk_v2), 32)
        for item in walk_v2:
            path = ASSETS / item["asset"]
            self.assertTrue(path.is_file(), item["asset"])
            self.assertEqual(qp.sha256(path), item["sha256"], item["asset"])
            self.assertIn(f"/walk_{item['direction']}/", item["asset"])

    def test_pubspec_declares_every_asset_directory(self) -> None:
        declared = qp._pubspec_asset_dirs(PUBSPEC)
        seen = set()
        for actor in ("a", "b"):
            for action in EXPECTED_ACTIONS:
                entry = self.manifest["actors"][actor]["actions"][action]
                for clip in entry["directions"].values():
                    for frame in clip["frames"]:
                        asset = Path("assets") / "pets" / frame["file"]
                        directory = asset.parent.as_posix() + "/"
                        self.assertIn(directory, declared, frame["file"])
                        seen.add(directory)
        # 根清单与 pack.json 所在目录也必须声明。
        for root in ("assets/pets/zichuan-q/", "assets/pets/zichuan-q-a/", "assets/pets/zichuan-q-b/"):
            self.assertIn(root, declared)
        self.assertGreaterEqual(len(seen), 34)

    def test_report_records_walk_v3_relationship(self) -> None:
        report = load_json(REPORT_PATH)
        a = {x["direction"]: x for x in report["walkV3"]["identityToWalkV2"]["a"]}
        b = {x["direction"]: x for x in report["walkV3"]["identityToWalkV2"]["b"]}
        self.assertEqual(a["left"]["identical"], 0)
        self.assertEqual(a["right"]["identical"], 0)
        self.assertEqual(b["left"]["identical"], 8)
        self.assertEqual(b["right"]["identical"], 8)
        mismatches = report["alphaBounds"]["declaredMismatches"]
        self.assertEqual(len(mismatches), 4)
        self.assertTrue(all(x["action"] == "walk" for x in mismatches))

    def test_no_duplicate_frames_within_a_group(self) -> None:
        for actor in ("a", "b"):
            for action in EXPECTED_ACTIONS:
                for direction, clip in self.manifest["actors"][actor]["actions"][action]["directions"].items():
                    hashes = [f["sha256"] for f in clip["frames"]]
                    self.assertEqual(len(hashes), len(set(hashes)), f"{actor}/{action}/{direction}")

    def test_runtime_dirs_contain_only_formal_png_and_json(self) -> None:
        """02/03 参考包的高保真图不能混进运行时目录。"""
        for actor_dir in (ASSETS / "zichuan-q-a", ASSETS / "zichuan-q-b"):
            for path in actor_dir.rglob("*"):
                if path.is_file():
                    self.assertIn(path.suffix.lower(), {".png", ".json"}, str(path))
        q_root = ASSETS / "zichuan-q"
        for path in q_root.rglob("*"):
            if path.is_file():
                self.assertEqual(path.suffix.lower(), ".json", str(path))

    def test_a_and_b_never_share_a_frame(self) -> None:
        for action in EXPECTED_ACTIONS:
            for direction in self.manifest["actors"]["a"]["actions"][action]["directions"]:
                a = {f["sha256"] for f in self.manifest["actors"]["a"]["actions"][action]["directions"][direction]["frames"]}
                b = {f["sha256"] for f in self.manifest["actors"]["b"]["actions"][action]["directions"][direction]["frames"]}
                self.assertEqual(a & b, set(), f"A/B 混用了 {action}/{direction} 的帧")


class ImporterValidationTest(unittest.TestCase):
    def test_action_registry_covers_all_required_groups(self) -> None:
        self.assertEqual(set(qp.P2_ACTION_SPECS), EXPECTED_ACTIONS - {"walk"})
        self.assertEqual(set(qp.P2_LEGACY_WALK), {"walk_left", "walk_right"})
        self.assertEqual(set(qp.P2_ACTORS), {"character_a", "character_b"})

    def test_missing_source_dirs_are_errors_not_silent(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            src = Path(td)
            (src / "character_a").mkdir()
            (src / "character_b").mkdir()
            (src / "character_a" / "mystery").mkdir()
            _groups, errors, warnings = qp._p2_scan(src)
            self.assertTrue(errors)
            self.assertTrue(any("缺目录" in e for e in errors))
            self.assertTrue(any("mystery" in w for w in warnings))

    def _write_group(self, root: Path, image_box=(100, 652, 40, 60), size=(640, 720),
                     declared=None, actual_box=None) -> qp.P2Group:
        direction = root / "character_a" / "tap"
        make_png(direction / "a_tap_front_000.png", box=image_box, size=size)
        actual = actual_box or [
            image_box[0], image_box[1], image_box[2], image_box[3],
        ]
        meta = {
            "actor": "character_a", "action": "tap", "direction": "front",
            "loop": False, "canvas": [640, 720],
            "anchor": {"x": 320, "baseline_y": 712}, "frame_ms": 130,
            "frames": [{
                "order": 0, "file": "a_tap_front_000.png", "ms": 130,
                "alphaBounds": declared or [
                    actual[0], actual[1], actual[0] + actual[2], actual[1] + actual[3],
                ],
                "alphaBounds_xywh": actual,
            }],
        }
        (direction / "frames.json").write_text(json.dumps(meta, ensure_ascii=False), encoding="utf-8")
        return qp.P2Group(
            actor_id="a", actor_dir_name="character_a", letter="a",
            source_action="tap", action="tap", direction="front",
            loop=False, frame_ms=130, count=1, dir=direction,
        )

    def test_valid_synthetic_group_passes(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            group = self._write_group(Path(td))
            records, errors, _warnings, mismatches = qp._p2_validate_group(group)
            self.assertEqual(errors, [])
            self.assertEqual(len(records), 1)
            self.assertEqual(records[0]["alphaBounds"], [100, 652, 40, 60])
            self.assertEqual(mismatches, [])

    def test_wrong_png_size_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            group = self._write_group(Path(td), size=(320, 360))
            _records, errors, _warnings, _mismatches = qp._p2_validate_group(group)
            self.assertTrue(any("尺寸" in e for e in errors), errors)

    def test_wrong_declared_bounds_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            group = self._write_group(Path(td), declared=[1, 2, 3, 4], actual_box=[100, 652, 40, 60])
            _records, errors, _warnings, _mismatches = qp._p2_validate_group(group)
            self.assertTrue(any("不一致" in e or "无法" in e for e in errors), errors)

    def test_missing_frame_file_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            group = self._write_group(Path(td))
            (group.dir / "a_tap_front_000.png").unlink()
            _records, errors, _warnings, _mismatches = qp._p2_validate_group(group)
            self.assertTrue(any("缺文件" in e for e in errors), errors)

    def test_mirrored_left_right_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            left_dir = root / "left"
            right_dir = root / "right"
            left_dir.mkdir(parents=True)
            right_dir.mkdir(parents=True)
            im = Image.new("RGBA", (640, 720), (0, 0, 0, 0))
            ImageDraw.Draw(im).rectangle((100, 100, 159, 179), fill=(200, 40, 60, 255))
            ImageDraw.Draw(im).rectangle((300, 400, 340, 450), fill=(40, 60, 200, 255))
            im.save(left_dir / "frame.png")
            Image.fromarray(np.fliplr(np.array(im))).save(right_dir / "frame.png")
            left = qp.P2Group("a", "character_a", "a", "walk_v3", "walk_v3", "left", True, 110, 1, left_dir,
                              records=[{"path": left_dir / "frame.png"}])
            right = qp.P2Group("a", "character_a", "a", "walk_v3", "walk_v3", "right", True, 110, 1, right_dir,
                               records=[{"path": right_dir / "frame.png"}])
            errors, _warnings = qp._p2_mirror_check([left, right])
            self.assertTrue(any("镜像" in e for e in errors), errors)


if __name__ == "__main__":
    unittest.main()
