# Q 版双角色运行时素材规格（P2 交付）

> 给素材流程（ChatGPT / 用户）的交付说明；编码侧按此规格做裁切、校验和接入。
> 本轮只定义「运行时资产」，不改变人设。

---

## 1. 角色锁定

**A · 棕发花朵少女**
深棕偏紫长卷发；粉色花朵发夹；紫/粉调眼睛；白衬衫、酒红领结、紫色开衫、深色百褶裙、深色鞋靴。

**B · 银蓝星星少女**
银蓝短发；蓝绿色星星发夹；蓝色眼睛；深蓝连帽外套与青色细节、白色内搭、深色短裤、白蓝运动鞋。

两位都是女性；约 2.5–3 头身、体量接近；发饰左右位置固定，**镜像必须单独产出**。

---

## 2. 交付两种形态，二选一

### 2.1 推荐：逐帧透明 PNG

- 每帧独立 RGBA PNG，背景透明；
- 同一动作所有帧**同一画布尺寸**；
- 脚底基线一致（允许 ±2 px）；
- 命名 `{actor}_{action}_{direction}_{order:03d}.png`；
- 附 `frames.json`：每帧的 `actor / action / direction / order / ms`。

### 2.2 备选：姿势参考图 + 人工框

- 一张或多张高分辨率姿势图；
- 交付时给每个姿势的 `[x, y, w, h]` 框（或由编码侧 `--init-map` 生成后人工填）；
- 编码侧负责去背、统一画布、算 alphaBounds；
- **每个框必须人工复核**，编码侧不猜边界。

---

## 3. 动作清单（每位角色各一套）

| action | 帧数 | 循环 | 建议帧时长 | 说明 |
| --- | --- | --- | --- | --- |
| `idle_breathe` | 4–6 | 是 | 160–260 ms | 呼吸起伏，脚底不动 |
| `idle_blink` | 2–4 | 否（一次性） | 80–140 ms | 眨眼；也可只给眼睛状态 |
| `start_walk` | 3–5 | 否 | 90–130 ms | 起步，重心前移 |
| `walk` | 8–12 | 是 | 90–130 ms | 真实步态循环，左右脚交替 |
| `stop_walk` | 3–5 | 否 | 90–130 ms | 收步，回到 idle |
| `turn` | 4–6 | 否 | 90–140 ms | 正面 ↔ 侧面，不突然翻转 |
| `tap` | 2–4 | 否 | 100–160 ms | 被点一下的反应 |
| `wave` | 3–6 | 否 | 120–180 ms | 挥手 |
| `touch` | 2–4 | 否 | 100–160 ms | 被摸/被戳 |
| `drag_lift` | 2–3 | 否 | 120–180 ms | 被拎起 |
| `drag_land` | 2–3 | 否 | 120–180 ms | 落地 |

**方向**：`walk` 至少 `left` / `right` 两套；`idle` 至少 `front`；`turn` 覆盖 `front → left/right`。
`left` / `right` 必须是分别绘制的，不能水平翻转（发饰不对称）。

---

## 4. 画布与锚点

| 项 | 值 |
| --- | --- |
| 运行时画布 | **640 × 720** RGBA |
| 角色包围盒高 | **560 px**（缩放到此高度） |
| 水平 | 居中（`anchor.x = 320`） |
| 脚底 | 距画布底 **8 px**（`baseline = 712`） |
| 每帧 `alphaBounds` | `[x, y, w, h]`，可见像素包围盒 |
| 角色 `hitBounds` | 按 idle 帧并集，供触摸命中 |

> 640×720 与现有聊天页表情画布一致，便于 P3 直接复用视口与 headroom 计算。

---

## 5. 验收标准（Q1 门）

- [ ] A/B 都明显是女性，人设与 v2 素材一致；
- [ ] 全身含头、躯干、双腿、鞋子，不是半身/胸像；
- [ ] 真实透明边缘，无白底、棋盘格、面板残留；
- [ ] 发丝/衣缘/鞋边无抠图残色；
- [ ] 同一动作帧尺寸一致、脚底基线极差 ≤ 2 px；
- [ ] `walk` 首尾可循环，左右脚交替自然；
- [ ] `start_walk → walk → stop_walk` 能衔接；
- [ ] `turn` 不突然翻转；
- [ ] 缩到聊天页/悬浮层实际大小仍清楚；
- [ ] 每帧有 `alphaBounds`，每角色有 `hitBounds`。

**任一项不过，P2 不通过，不进入 P3。**

---

## 6. 禁止

- 整张 1536×1024 拼版直接当角色帧；
- RGB 白底图当透明图；
- 只凭 RGBA 模式认定背景干净；
- 把姿势板排列当成连续 walk cycle；
- 双人合图代替两个独立 Actor；
- 自动镜像代替左右方向素材；
- 用静态图平移冒充走路。

---

## 7. 编码侧接口

构建后产出：

```
app/assets/pets/zichuan-q/manifest.json      # 逐帧 alphaBounds / frameMs / direction / loop
app/assets/pets/zichuan-q-a/pack.json        # native PetPack，A 的角色
app/assets/pets/zichuan-q-b/pack.json        # native PetPack，B 的角色
```

`pack.json` 的 `animations` 以动作名为 key；`states` 先映射 `idle / walk / greet / react-drag`，其余在 P4 动画控制器里接。

构建命令与 `action-map.json` 格式见 `artwork/pets/zichuan-q/README.md`。

---

## 8. P2 正式动作包（2026-12-09 FINAL-CLEANUP-1）

P2 接入以主交接包 `2026-12-09_P2补齐与收尾/pet_q_assets/` 为准，**原 PNG 逐字节复制**，
不裁切、不去背、不缩放、不镜像。`--import-p2` 只写新动作目录；冻结的 walk-v2 只校验
SHA256，目录和文件都不重写。

### 8.1 导入与校验

```bash
# 导入全部角色/动作/方向（167 帧，34 个动作组）
python3 tooling/pets/q_action_pipeline.py --import-p2 \
    <交接包>/2026-12-09_P2补齐与收尾/pet_q_assets

# 已提交资源的结构 + 像素 + 冻结哈希 + pubspec 声明校验（CI 用，不需要源包）
python3 tooling/pets/q_action_pipeline.py --verify-p2
python3 -m unittest tooling/pets/test_q_p2_assets.py -v
```

导入产物：

| 路径 | 内容 |
| --- | --- |
| `app/assets/pets/zichuan-q/manifest.json` | schema 2，A/B 全部动作/方向/帧 |
| `app/assets/pets/zichuan-q-a/<action>/<direction>/frame_*.png` | A 的新动作逐帧 |
| `app/assets/pets/zichuan-q-b/<action>/<direction>/frame_*.png` | B 的新动作逐帧 |
| `app/assets/pets/zichuan-q-a/walk_left|right/` | 冻结 walk-v2，未改动 |
| `artwork/pets/zichuan-q/p2-import-report.json` | 导入证据、walk-v3 关系、alphaBounds 口径差异 |
| `tooling/pets/fixtures/p2_asset_baseline.json` | 167 帧官方 SHA256 基线 |

### 8.2 Manifest 约定

- `schema: 2`，`version: p2-2026-12-09-final-cleanup-1`；
- `alphaBounds` 统一为 **`[x, y, w, h]`（XYWH，像素，原点左上）**。交接包里新动作的
  `alphaBounds` 是 LTRB、另有 `alphaBounds_xywh`；冻结 walk-v2 只有 `alphaBounds` 且本身
  就是 XYWH。导入工具按实测包围盒判定唯一解释，最终 manifest 不混用两种格式。
- `alphaBounds` 按 `alpha > 0` 实测；4 帧冻结 walk-v2 的 frames.json 声明比实测窄 1–2px，
  属历史阈值口径差异，已在报告 `alphaBounds.declaredMismatches` 记录，PNG 未改。
- 每帧记录 `order / file / ms / alphaBounds / sha256`；动作记录 `loop` 与 `directions`。
- `hitBounds` 按 **idle_breathe + idle_blink 的 front 帧并集**内缩（横向 6%、顶部 2%），
  不再使用 walk 帧并集。A = `{174,151,293,561}`，B = `{221,151,198,561}`。

### 8.3 动作组与方向

| action | 方向 | 帧数 | ms | 循环 |
| --- | --- | ---: | ---: | --- |
| `idle_breathe` | front | 4 | 200 | 是 |
| `idle_blink` | front | 3 | 100 | **否（oneShot）** |
| `start_walk` | left / right | 4 / 4 | 110 | 否 |
| `stop_walk` | left / right | 4 / 4 | 110 | 否 |
| `walk`（冻结 walk-v2） | left / right | 8 / 8 | 110 | 是 |
| `walk_v3`（运行时候选） | left / right | 8 / 8 | 110 | 是 |
| `turn` | front_left / front_right | 6 / 6 | 120 | 否 |
| `tap` | front | 3 | 130 | 否 |
| `wave` | front | A 5 / B 4 | 150 | 否 |
| `touch` | front | 3 | 130 | 否 |
| `drag_lift` | front | 3 | 150 | 否 |
| `drag_land` | front | 3 | 150 | 否 |

`walk_v3` 关系：A 的靴子已更新，与 walk-v2 0/16 字节相同；B 与 walk-v2 16/16 逐字节一致
（仅补齐规格元数据）。`walk` 保留指向冻结 v2；`walk_v3` 标记 `runtimeCandidate: true`、
`replaces: "walk"`，P4 接入时再切换，不在本轮改控制器映射。

`turn` 的方向是 `front_left` / `front_right`，当前 `MascotFacing` 只有 `left/right`，
无法表达“正面 → 左/右”的过渡方向。Manifest 保留准确方向，运行时接入前必须补方向映射，
**不得**把 front_left 硬塞成 left 或丢弃方向字段。
