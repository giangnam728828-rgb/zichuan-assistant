# 知川助手 Android 桌宠：分阶段实施路线图（修订版）

- 版本：v2（Phase -1 收口）
- 基线：`98fe46b8b27aa2e634f5ef85910771089fe243e8`
- 原版：`DESKTOP_PET_IMPLEMENTATION_ROADMAP.md`（Phase 0–6）
- 配套：`DESKTOP_PET_INTEGRATION_PLAN.md`（**IP**）、`DESKTOP_PET_VISUAL_PROTOCOL.md`（**VP**）、`DESKTOP_PET_RISK_REGISTER.md`（**RR**）

> 本版保留原版七阶段顺序与名称，只做三件事：
> 1. 每阶段补齐九项要素（目标 / 输入依赖 / 允许修改 / 禁止修改 / 预计文件 / 测试 / 验收 / 回滚 / 准入门槛）。
> 2. 修正 Phase 0 中与代码事实冲突的资源方案（sidecar → `pack.json.visual`；子目录 → 扁平命名）。
> 3. 把"必须实现 TaskStarted…"等表述明确为**展示层触发**，不是新增业务事件。

---

## 0. 阶段总览

| 阶段 | 名称 | 核心产出 | 是否可跳过 |
|---|---|---|---|
| Phase 0 | 资源规范化 | `pack.json.visual` + 构建期 manifest + 校验报告 | 否 |
| Phase 1 | 基础渲染 | 三布局可独立显示（不接任务状态） | 否 |
| Phase 2 | 状态与动画控制 | 适配器 + 转换/竞态测试 | 否 |
| Phase 3 | App 内接入 | PetStage 接入，漫游关闭，旧包兼容 | 否 |
| Phase 4 | Android 悬浮窗接入 | PetOverlay 接入，自由位置，宿主所有权 | 否 |
| Phase 5 | 性能与真机验收 | 分端内存/帧时间实测 | 否 |
| Phase 6 | 可选美术增强 | 按验收缺口补素材 | **是** |

```text
Phase 0 → Phase 1 → Phase 2 → Phase 3 → Phase 4 → Phase 5 → Phase 6（可选）
```

Phase 2 的纯逻辑部分可与 Phase 1 后半并行，但**必须先冻结布局与资源契约**。Phase 3 与 Phase 4 必须使用同一份 VP 协议。

---

## Phase 0：资源规范化

### 目标

把知川桌宠的原始素材整理成现有 PetPack 能承载、且新视觉协议能解释的资源；不写渲染代码、不改运行时。

### 输入依赖

| 依赖 | 现状 | 阻塞 |
|---|---|---|
| `android_desktop_pet_assets.zip` | **未提供**（本次核查：整仓 0 个 zip） | **是** |
| 素材授权/署名 | 未确认（`artwork/pets/zichuan-q/README.md` 要求重新评估） | **是** |
| 是否随 APK 内置 | 未确认（`builtInPets = []`，`pet_prefs.dart:15`） | 是（决定目录） |
| 布局规格（canvas/anchor/contentBox/hitBox） | 未提供 | 是 |
| 现有包格式 | 已确认（schema 1） | 否 |

> 结论：Phase 0 的**设计**已就绪，**执行**被前三项阻塞。未拿到素材前不得开工。

### 允许修改范围

- 新增 `artwork/pets/<角色>/` 下的构建期产物与校验脚本。
- 新增/修改该角色的 `pack.json`（仅新增 `visual` 键）。
- 新增资源预览图与校验报告。
- 新增 `tooling/pets/` 下的**离线**校验脚本（不接入构建）。

### 禁止修改范围

- 原始素材（只读保留，不裁剪覆盖）。
- `app/lib/pets/pet_library.dart`、`pet_pack_validator.dart`、`pet_archive.dart`。
- 任何运行时 Dart/Kotlin 源码。
- Gradle / Manifest / pubspec。
- 其他宠物包。

### 预计文件

```text
artwork/pets/<角色>/
  source/                     （只读）
  pack.json                   （含 visual）
  pet_visual_manifest.json    （构建期，不随包）
  previews/                   （对照图）
  build-report.json           （校验结果）
tooling/pets/visual_validate.py   （离线校验，可选）
```

### 实施内容

1. 原样保留 zip 与所有原始文件；记录 zip 的路径、大小、SHA-256。
2. 为每个资源登记 `resourceId / originalPath / sha256 / width / height / alpha`。
3. 定义 `standing / clipboard / typing` 三套 `canvas / anchor / contentBox / hitBox`。
4. 把每个动作登记为 `pack.json.animations` 的动画（沿用 `sheet/frameW/frameH/cols/frames/box`）。
5. 用 `visual.clips` 把动作绑定到片段（`idleBreath / blink / tap / clipboardLoop / typingScene / successEntry / errorEntry / sparkle`）。
6. 定义 `visual.stateMapping`（六展示态 × 布局 × mood）。
7. 登记表情预设（原版列 7 种：Normal/Blink/Shy/Focused/Happy/Error/Sleepy；VP 的 `mood` 是 5 值，二者是多对一映射）。
8. 处理重复 PNG 的逻辑别名，避免重复解码。
9. 校验透明边缘（白边/黑边）。
10. 生成三种布局的对照预览。
11. 校验所有文件名扁平、`.png`、≤120 字符、无 `/`。
12. 校验 `pack.json` ≤256 KB、sheet ≤8 MB、总数 ≤64、总量 ≤48 MB、边长 ≤4096。

**帧数说明**：原版写"12 帧 Sprite Sheet 映射"；现有行走循环实际是每方向 8 帧（`frames.json`）。新素材帧数必须按实际文件登记，**不得预设 12 帧**。

### 测试

| 测试 | 方法 |
|---|---|
| 结构校验 | 脚本：所有 `clips[*].anim` 在 `animations` 中存在 |
| 边界校验 | 每个动画的 `box` 落在对应 layout 的 `canvas` 内 |
| 命名校验 | 正则：`^[A-Za-z0-9_.-]+\.png$`，不含 `/` |
| 哈希校验 | 每个文件 SHA-256 与 manifest 一致 |
| 兼容校验 | 用现有 `PetPack.parse`（不改）读取新 pack，必须成功 |
| 旧包回归 | 现有 `app/test/pets/pet_pack_test.dart` 全绿 |

### 验收条件

- [ ] 资源可追溯到原始路径与哈希。
- [ ] 三种布局的 canvas/anchor/contentBox/hitBox 齐全且互不复用。
- [ ] `visual` 通过结构与边界校验。
- [ ] 现有 `PetPack.parse` 能读取，旧字段未被改动。
- [ ] 任一可选资源缺失时，`visual` 仍合法。
- [ ] 原始素材未被修改（哈希对照）。
- [ ] 未改任何运行时源码（`git status` 仅新增 artwork/tooling 文件）。

### 回滚方案

删除新增的 `artwork/pets/<角色>/` 与 `tooling/pets/visual_validate.py` 即可；不触碰用户数据、不触碰运行时。

### 进入 Phase 1 的门槛

1. 素材 zip 与授权确认到位。
2. Phase 0 验收全过。
3. `visual` 契约冻结（字段/默认值/命名），双方签字。
4. 至少一张 standing 图与一张 typing 图能在离线预览中按锚点对齐。

---

## Phase 1：基础渲染

### 目标

在不接入任务状态的前提下，证明三种布局能被 Flutter 与 Kotlin 各自正确绘制：锚点、尺寸、命中框、切换不跳位。

### 输入依赖

- Phase 0 冻结的 `pack.json.visual`。
- 至少一套完整 standing + 一套 clipboard + 一套 typing 素材。
- 现有 `PetPack` / `PetSheets` / `PetSprites` / `PetFrames`（不改语义）。

### 允许修改范围

- 新增渲染入口（Flutter `pet_renderer.dart`、Kotlin `PetVisual.kt`）。
- `pet_pack.dart` / `PetPack.kt`：只新增 `visual` 解析，不放宽既有校验。
- `pet_sheets.dart` / `PetSprites.kt`：缓存键加 layout。
- `pet_stage.dart` / `PetView.kt`：绘制入口，不接任务状态。
- `PetFrames.kt`：按 layout 取帧。

### 禁止修改范围

- `PetMood` / `PetState` / `PetSignals`。
- `PetLibrary` / validator / ZIP。
- Overlay 生命周期、权限流程。
- 旧包的 `pack.json` 与素材。

### 预计文件

```text
app/lib/pets/pet_visual.dart
app/lib/ui/pets/pet_renderer.dart
app/lib/pets/pet_pack.dart            （+visual）
app/lib/pets/pet_sheets.dart          （+layout key）
app/lib/ui/pets/pet_stage.dart        （绘制入口）
app/android/.../pet/PetVisual.kt
app/android/.../pet/PetPack.kt        （+visual）
app/android/.../pet/PetSprites.kt     （+layout key）
app/android/.../pet/PetFrames.kt      （+layout）
app/android/.../pet/PetView.kt        （绘制入口）
```

### 实施内容

1. Standing 基础立绘 + 表情合成。
2. Clipboard 独立布局与循环。
3. Typing 独立布局与循环。
4. FX 独立绘制（sparkle / exclamation / sweatdrop）。
5. 统一缩放规则（沿用 `petScale` / `screenScale`）。
6. 每种布局独立锚点（脚线不共享）。
7. 每种布局独立命中框。
8. 按需加载图集。
9. 布局切换的过渡（≤120 ms 交叉淡入，脚点不动）。
10. 旧包走旧路径（无 `visual` 时不进入新入口）。

**关键要求**：

- Typing 不能作为 Standing 图集的普通帧。
- 不得把单姿势素材伪装成连续动画。
- 三种布局不得共用未经校准的同一画布定位。

### 测试

| 测试 | 方法 |
|---|---|
| 三布局渲染 | Flutter golden（固定尺寸/DPR）+ Kotlin JVM 帧计算 |
| 锚点稳定 | 切换布局时脚点像素差 ≤1 px |
| 命中框 | 每种布局的 `hitBox` 独立断言 |
| 旧包回归 | 现有 pet 测试全绿 |
| 解码失败 | 伪造坏 PNG → 回退上一帧，不崩溃 |

### 验收条件

- [ ] 三种布局能独立显示。
- [ ] 切换布局脚点不跳。
- [ ] 表情切换不漂移。
- [ ] 小尺寸（22 dp）主体可辨认。
- [ ] 旧包显示与今天一致。
- [ ] 未接任何任务状态（`grep` 确认无 `petStateProvider` 依赖）。

### 回滚方案

删除新渲染入口，`PetStage` / `PetView` 恢复旧调用；`visual` 解析保留但不启用（开关关闭）。

### 进入 Phase 2 的门槛

1. 三布局在两端都能显示。
2. 锚点/命中框测试通过。
3. 旧包回归全绿。
4. 资源加载失败有明确降级，不空白。

---

## Phase 2：展示状态与动画控制

### 目标

在既有 `PetMoodController` 之上实现 `PetPresentationAdapter`：把 `PetState/PetMood/PetSignals` 投影为六展示态 + 布局 + 片段 + 四个版本标识，并覆盖所有转换与竞态。

### 输入依赖

- VP v1（字段、转换、消息兼容）。
- Phase 1 的布局与片段资源。
- 现有 `petStateProvider` / `petMoodProvider` / `petSignalsProvider`。

### 允许修改范围

- 新增 `pet_presentation.dart`（类型 + 纯函数）。
- `pet_signals.dart`：新增 `petPresentationProvider`（只读）。
- `pet_overlay_bridge.dart` / `overlay_channel.dart`：推送 `presentation`。
- `PetOverlay.kt` / `OverlayPolicy.kt`：解析 `presentation`（先只解析不渲染）。
- 测试文件。

### 禁止修改范围

- `reducePetMood()` 的既有行为（如需 `PetFlash.origin`，必须单独评审并只做字段扩展）。
- `PetState` 既有字段。
- Host/ChatAlert/任务执行。

### 预计文件

```text
app/lib/pets/pet_presentation.dart
app/lib/pets/pet_signals.dart            （+provider）
app/lib/pets/pet_overlay_bridge.dart     （+presentation）
app/lib/pets/overlay_channel.dart        （+参数）
app/android/.../pet/OverlayPolicy.kt     （+解析）
app/test/pets/pet_presentation_test.dart
app/android/app/src/test/.../PetVisualMappingTest.kt
```

### 实施内容

**原版列出的 TaskStarted / TaskProgress / TaskWaiting / TaskSucceeded / TaskFailed / TaskCancelled / ErrorCleared / PetTapped 是展示层的触发名，不是新增业务事件。** 它们全部由既有 `PetSignals` / `PetEvent` / `PetMood` 推导：

| 触发名 | 来源 |
|---|---|
| TaskStarted | 进入 `working` 且上一展示态非 working |
| TaskProgress | `working` 持续 / tier 变化 |
| TaskWaiting | `pending` 非空或 `notification` |
| TaskSucceeded | `attention` + done 证据 |
| TaskFailed | `error` + `unseen[failed]` |
| TaskCancelled | `stopped` 事件后重算 |
| ErrorCleared | `unseen` 被查看/覆盖 |
| PetTapped | 手势（仅视觉） |

必须实现：

1. 六展示态解析（VP §4.1 八条优先级）。
2. `start` 入场相（400 ms，只由计时结束）。
3. 粘滞 Error 的建立/清除。
4. Success 的证据链与回退。
5. `runGeneration`（含同会话重试限制）。
6. `presentationRevision`（内容变化才自增）。
7. `clipToken`（开始/替换/取消即失效）。
8. `producerToken` 门控（原生侧）。
9. 四种片段的循环/一次性语义。
10. 旧 `state` 字段保持旧词汇。
11. 未知 `schemaVersion` 的安全降级。

### 测试

| 编号 | 测试 | 类型 |
|---|---|---|
| T1 | 八条优先级表 | Dart 单测 |
| T2 | Idle→Start→Working / Start→Waiting | Dart 单测 |
| T3 | Working→Success（doneHold 后） | Dart 单测 |
| T4 | Working→Error→（4.8s）仍 Error（未查看） | Dart 单测 |
| T5 | Error→查看→Idle/Working | Dart 单测 |
| T6 | Success→新任务 Start，旧 clip 失效 | Dart 单测 |
| T7 | Working→Tap→Working，`PetState` 不变 | Dart 单测 |
| T8 | Error→Tap→Error | Dart 单测 |
| T9 | 同会话快速重试（有/无 running 边） | Dart 单测 |
| T10 | `attention` 唯一生产者守卫 | Dart 单测 |
| T11 | revision 相等/更小/缺失 | Kotlin JVM |
| T12 | producer 重连旧 token 被拒 | Kotlin JVM |
| T13 | 未知 schema 降级 | 两端 |

### 验收条件

- [ ] 全部转换测试通过。
- [ ] Success 只由 done 触发；无证据时回退。
- [ ] Error 不因片段结束而清除。
- [ ] Tap 前后 `PetState` 深比较相等。
- [ ] 旧 `state` 仍可被旧 Kotlin 解析。
- [ ] 未新增 Host/ChatAlert 订阅（代码审查确认）。

### 回滚方案

关闭 `petPresentationProvider`，`push` 恢复只发 `PetState`；原生忽略 `presentation`。旧路径立即恢复。

### 进入 Phase 3 的门槛

1. T1–T13 全绿。
2. 适配器是纯函数（无 I/O、无 Timer 之外的副作用）。
3. 代码审查确认无第二套事件订阅。
4. 协议字段与 VP 完全一致（逐字段核对）。

---

## Phase 3：App 内桌宠

### 目标

让知川桌宠在 `PetStage` 中按新协议显示，关闭自动漫游，保留拖动/点击/长按语义，旧包不受影响。

### 输入依赖

- Phase 2 适配器与协议。
- Phase 1 三布局。
- 位置模型（VP §8）。

### 允许修改范围

- `pet_stage.dart`：布局选择、Tap、拖动策略、漫游开关。
- `pet_sprite.dart`：片段 token/相位。
- `pet_prefs.dart`：`pet.position.v2`。
- `pet_pack.dart`：读取 `positioning` 能力位。

### 禁止修改范围

- `GestureDetector` 的识别器组合（除取消语义修正）。
- 气泡、通知、审批逻辑。
- 其他宠物的行为。
- 聊天页布局与 Perch 体系。

### 预计文件

```text
app/lib/ui/pets/pet_stage.dart
app/lib/ui/pets/pet_sprite.dart
app/lib/pets/pet_prefs.dart
app/lib/pets/pet_position.dart
app/lib/pets/pet_pack.dart
```

### 实施内容

1. 接入 Standing / Idle / Tap / Start / Working / Waiting / Success / Error。
2. 按 `visual.stateMapping` 选布局。
3. `roamEnabled=false`（新角色），`_armRoam` 不启动。
4. 拖动结束提交 `PetPosition`；不触发 Tap。
5. 拖动取消回到拖动前位置（修 `onPanCancel`）。
6. 动画位移不写位置。
7. 位置迁移（`pet.position` → v2）。
8. 旧包保持原行为。

### 测试

| 测试 | 方法 |
|---|---|
| 拖动后停留 | widget test：拖动→释放→断言 prefs |
| 不漫游 | 手动推进 30 min 时钟，位置不变 |
| 单击反馈 | Tap 片段启动，`PetState` 不变 |
| 长按菜单 | 现有测试保持 |
| 通知态点击 | 既有"去看看"不变 |
| 旧包 | 现有 golden/行为测试全绿 |

### 验收条件

- [ ] App 内显示正常。
- [ ] 拖动后停留，不自动回位。
- [ ] 待机 30 min 不移动。
- [ ] 点击/长按/连击语义不变。
- [ ] 旧包与今天一致。
- [ ] 位置迁移不重置用户位置。

### 回滚方案

关闭新渲染入口 + `roamEnabled` 恢复默认；位置 v2 保留但不读，旧键仍在。

### 进入 Phase 4 的门槛

1. App 内全部验收通过。
2. 位置迁移单测通过（含无旧值/有旧值/损坏值）。
3. 手势回归全绿。

---

## Phase 4：Android 悬浮窗

### 目标

在现有 `PetOverlay` 中接入新协议：自由二维位置、revision/token 门控、宿主交接、旧包兼容。

### 输入依赖

- Phase 2 协议与 Phase 3 位置模型。
- Phase 1 原生布局渲染。

### 允许修改范围

- `PetOverlay.kt`：position/revision/token/停帧。
- `PetOverlayPlugin.kt`：`push` 的 token 校验。
- `PetView.kt`：layout 画布/命中框。
- `PetSprites.kt` / `PetFrames.kt` / `PetPack.kt`：layout。
- `OverlayPolicy.kt`：`PetPush.presentation`。
- `EdgeSnap.kt`：新增自由位置分支，保留吸附。
- 新增 `PetPosition.kt`。

### 禁止修改范围

- `PetOverlayService` 的生命周期与通知。
- 权限流程、WindowManager flags。
- Accessibility Overlay 支持。
- 菜单、双击、长按、审批、问一句。
- `OverlayMachine` 的可见性规则。

### 预计文件

```text
app/android/.../pet/PetOverlay.kt
app/android/.../pet/PetOverlayPlugin.kt
app/android/.../pet/PetView.kt
app/android/.../pet/PetSprites.kt
app/android/.../pet/PetFrames.kt
app/android/.../pet/PetPack.kt
app/android/.../pet/OverlayPolicy.kt
app/android/.../pet/EdgeSnap.kt
app/android/.../pet/PetPosition.kt
app/android/app/src/test/.../pet/PetPositionTest.kt
app/android/app/src/test/.../pet/PetVisualRaceTest.kt
```

### 实施内容

1. `PetPush` 解析 `presentation`；未知 schema 降级。
2. `push` 校验 `producerToken`（当前 `PetOverlayPlugin.kt:96-101` 未校验）。
3. `lastAcceptedRevision` 比较与丢弃。
4. 自由位置：释放提交、不吸边、不惯性。
5. 旧包：继续 `EdgeSnap.dockFor`。
6. `clipToken` 失效与 one-shot 不补播。
7. 宿主交接：停帧 → 新 push → 恢复。
8. 位置迁移：`dockSide/dockY` → v2。
9. 不可见停帧与释放。

### 测试

| 测试 | 方法 |
|---|---|
| revision 规则 | JVM：1,2,2,1 → 接受 1,2 |
| producer 重连 | JVM：旧 token push 被拒 |
| 自由位置 | JVM：松手后坐标 = 释放点 |
| 旧包吸附 | JVM：`EdgeSnap` 结果不变 |
| 迁移 | JVM：dock→v2 与 `EdgeSnap.position` 一致 |
| 旋转 | 模拟 SafeArea 变化，位置重映射 |
| one-shot | 宿主 detach/attach 不重播 |

### 验收条件

- [ ] App 内外展示态一致。
- [ ] 过期 one-shot 不补播。
- [ ] 任务状态不丢。
- [ ] 悬浮窗重建后恢复。
- [ ] 权限拒绝表现不变。
- [ ] 菜单/双击/长按/审批全部可用。
- [ ] 旧包吸附行为不变。

### 回滚方案

开关切回旧映射（不删代码）；位置 v2 不被旧版本读取；旧键保留。

### 进入 Phase 5 的门槛

1. 全部 JVM 测试通过。
2. 真机手动跑通基本场景（显示/拖动/点击/菜单）。
3. 无新增 Service/Engine。
4. `git diff` 确认未动 Manifest/Gradle。

---

## Phase 5：性能与真机验收

### 目标

证明新桌宠不影响稳定性与原有功能，并给出**分端实测**数据。

### 输入依赖

- Phase 3/4 完成。
- 至少 3 台设备（主力 / 低内存 / 不同 Android 版本）。
- 至少 1 个国产 ROM。

### 允许修改范围

- 性能相关的小改动（缓存策略、停帧时机）。
- 测试脚本与记录。

### 禁止修改范围

- 为性能一次性重写资源系统。
- 改 AI 执行、Host、权限。

### 预计文件

```text
docs/pets/performance-<date>.md      （实测记录）
app/test/...                          （压测/回归）
tooling/...                           （可选脚本）
```

### 测试与指标

| 指标 | 目标 | 测量 |
|---|---|---|
| Flutter 侧内存 | 记录 RSS + Dart heap | DevTools / `dumpsys meminfo` |
| Native Bitmap | 记录 `Graphics` + `Native Heap` | `dumpsys meminfo` |
| 可见资源缓存 | 尽量 ≤24 MiB | 实测，不用常量推算 |
| Idle | 低频刷新，不持续 60 fps | `gfxinfo` 帧率 |
| Clipboard | ~6 fps | 帧回调统计 |
| One-shot | ≤30 fps 设计目标 | 同上 |
| 息屏 | 停止动画 | 日志/电量 |

### 必测场景

1. Idle 长时间运行（≥30 min）。
2. 连续点击 50 次。
3. 连续拖动 50 次。
4. 横竖屏切换。
5. 前后台切换 30 次。
6. 悬浮窗关闭再打开。
7. Service 重建。
8. 快速任务切换（<1 s）。
9. 同一任务重试。
10. Error 后继续新任务。
11. Success 后立即新任务。
12. 低内存（`adb shell am send-trim-memory`）。
13. 系统减少动画。
14. 息屏/锁屏。
15. 导入/替换/删除宠物。
16. 权限撤销。
17. 原有菜单与审批。

### 验收条件

- [ ] 分端数据齐全（Flutter / Native / Graphics 分开）。
- [ ] 无 OOM、无 ANR。
- [ ] 无重复动画驱动器。
- [ ] 旧功能全部可用。
- [ ] 结论不依赖"缓存常量推算"。

### 回滚方案

每项优化独立开关；性能不达标时回退到上一阶段配置，不整体回滚功能。

### 进入 Phase 6 的门槛

1. 全部必测场景通过。
2. 内存/帧率有实测记录与结论。
3. 残余问题进入 RR。

---

## Phase 6：可选美术增强

### 目标

只在真机验收发现素材不足时补充，不作为上线前置。

### 输入依赖

- Phase 5 的视觉问题清单。
- 美术资源与授权。

### 允许修改范围

- 新增素材与 `visual` 映射。
- 锚点微调（需重新跑 Phase 1 测试）。

### 禁止修改范围

- 角色核心设计。
- 运行时架构。
- 旧包。

### 预计文件

```text
artwork/pets/<角色>/...
pack.json（visual 增量）
```

### 测试

- 新增素材的 Phase 0 校验。
- 三布局 golden 更新。
- 真机复查。

### 验收条件

- [ ] 新增素材解决已记录问题。
- [ ] 未引入新的跳位/裁切。
- [ ] 资源上限仍满足。

### 回滚方案

删除新增素材与对应映射，恢复上一版 `visual`。

### 是否阻塞上线

**否。**

---

## 阶段门禁总表

| 门禁 | 条件 | 未过后果 |
|---|---|---|
| G0→1 | 素材+授权+契约冻结+预览对齐 | 不得写渲染代码 |
| G1→2 | 三布局可显示、锚点稳定、旧包回归 | 不得接状态 |
| G2→3 | 转换/竞态测试全绿、无第二订阅 | 不得进 App |
| G3→4 | App 内验收 + 位置迁移测试 | 不得进悬浮窗 |
| G4→5 | JVM 全绿 + 真机基本场景 + 无新 Service | 不得做性能结论 |
| G5→6 | 必测场景 + 分端实测 | 不得补素材 |
| 上线 | G5 通过 + RR 无"高"风险处于"等待实现" | 不得发布 |

---

## 附：与原版路线图的差异

| 项 | 原版 | 本版 |
|---|---|---|
| Phase 0 资源目录 | `app/assets/pets/zichuan_assistant/manifest.json`，可能改 `pet_library.dart` | `pack.json.visual`；`PetLibrary` 不改 |
| 资源命名 | 未限定 | 扁平、无子目录、≤120 字符 |
| 帧数 | "12 帧" | 按实际登记，不预设 |
| Phase 2 事件 | 列 TaskStarted 等 11 项 | 明确为展示触发，不是新业务事件 |
| Phase 3 漫游 | "增加独立配置" | 明确 `roamEnabled=false`，不删代码 |
| Phase 4 位置 | "先确认修改范围" | 明确新角色自由二维、旧包吸附 |
| 每阶段要素 | 目标/文件/内容/验收/回滚 | 增加输入依赖、允许/禁止、测试、门槛 |
| Phase 5 内存 | "尽量 ≤24MiB" | 分端实测，不以常量推算 |
