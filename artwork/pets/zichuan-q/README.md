# 知川 Q 版双角色动作素材（P2）

本目录只放**原始素材与人工标注**，构建产物写到 `app/assets/pets/zichuan-q*`。

## 目录

```
artwork/pets/zichuan-q/
  source/                原始姿势图（只读，不提交大图时可放本地）
  action-map.json        人工裁切框 + 动作/角色/方向/帧序
  previews/              构建后的联系表
  build-report.json      每次构建的逐帧报告（含 alphaBounds / 去背统计）
```

## 一句话流程

1. 把素材流程产出的姿势图放到 `source/`；
2. `--init-map` 生成等分候选框；
3. **人工**逐框改 `actor / action / direction / order / ms`，确认边界后把 `reviewed` 改成 `true`；
4. `--check` 全绿后跑正式构建；
5. 看 `previews/contact-sheet.png` 和 `build-report.json` 做帧级验收。

## 命令

```bash
# 生成候选框（4×4 等分，全部 reviewed=false）
python3 tooling/pets/q_action_pipeline.py --init-map \
    --source artwork/pets/zichuan-q/source/pose-reference.png

# 只校验，不出图
python3 tooling/pets/q_action_pipeline.py --check

# 正式构建
python3 tooling/pets/q_action_pipeline.py

# 合成图自检（CI 用，不产出角色素材）
python3 tooling/pets/q_action_pipeline.py --self-test

# P2 正式动作包：导入 167 帧 / 34 个动作组（walk-v2 只校验，不重写）
python3 tooling/pets/q_action_pipeline.py --import-p2 \
    <交接包>/2026-12-09_P2补齐与收尾/pet_q_assets

# 校验已提交的 P2 资源（manifest / 像素 / 冻结哈希 / pubspec）
python3 tooling/pets/q_action_pipeline.py --verify-p2
python3 -m unittest tooling/pets/test_q_p2_assets.py -v
```

## action-map.json

```json
{
  "schema": 1,
  "packId": "zichuan-q",
  "source": "artwork/pets/zichuan-q/source/pose-reference.png",
  "canvas": { "w": 640, "h": 720 },
  "actorNames": { "a": "棕发花朵少女", "b": "银蓝星星少女" },
  "frames": [
    {
      "actor": "a",
      "action": "walk",
      "direction": "left",
      "order": 3,
      "ms": 110,
      "box": [812, 96, 190, 330],
      "matte": true,
      "reviewed": true
    }
  ]
}
```

| 字段 | 约束 |
| --- | --- |
| `actor` | `a` / `b`，分别对应棕发与银蓝 |
| `action` | `idle_breathe` / `idle_blink` / `start_walk` / `walk` / `stop_walk` / `turn` / `tap` / `wave` / `touch` / `drag_lift` / `drag_land` |
| `direction` | `front` / `left` / `right` / `back` |
| `order` | 同一 `(actor, action, direction)` 内从 0 连续 |
| `ms` | 1–5000；同一动作相邻帧跳变 > 400ms 会告警 |
| `box` | `[x, y, w, h]`，必须完整落在原图内 |
| `matte` | `true` 走边缘洪泛去背；原图已是干净透明底时算法会自动跳过分割 |
| `reviewed` | 必须 `true`，否则 `--check` 拒绝构建 |

## 输出

- `app/assets/pets/zichuan-q/manifest.json`：per-frame `alphaBounds`、`frameMs`、方向、循环标记；
- `app/assets/pets/zichuan-q-a/pack.json`、`...-b/pack.json`：现有 native `PetPack` 可读的单角色包；
- 每动作一张横排 `sheet_*.png` + 逐帧 `frame_*.png`；
- `previews/contact-sheet.png`：人工帧级验收用；
- `build-report.json`：每帧的去背方法、背景覆盖率、前景占比、剔除碎块数、失败原因。

## 硬约束

- **不生成角色**：本管线只裁切用户/ChatGPT 给的图。缺帧就报缺，不画替代图。
- **不猜边界**：`reviewed=false` 一律拒绝；框贴边、背景残留、前景过少都会标 fail。
- **不翻转**：发饰左右不对称，`left` / `right` 必须由素材流程分别产出，管线不镜像。
- **不合并双人**：A、B 各自一个 pack、各自一套帧；双人互动是 choreography，不是一张合图。
- **不出半成品**：任何一帧 fail，整次构建返回非 0，报告里保留原因。
