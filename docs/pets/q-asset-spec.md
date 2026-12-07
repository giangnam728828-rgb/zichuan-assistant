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
| `idle_blink` | 2–4 | 是 | 80–140 ms | 眨眼；也可只给眼睛状态 |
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
