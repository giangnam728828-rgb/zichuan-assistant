# 知川助手 Android 桌宠：Phase -1 设计收口审查报告

- 审查对象：`DESKTOP_PET_INTEGRATION_PLAN.md`、`DESKTOP_PET_IMPLEMENTATION_ROADMAP.md`、`DESKTOP_PET_RISK_REGISTER.md`、`DESKTOP_PET_VISUAL_PROTOCOL.md`
- 基线：`98fe46b8b27aa2e634f5ef85910771089fe243e8`（`ui-chuan-shui`）
- 阶段：Phase -1（仅设计文档）
- 结论：**设计门禁通过；Phase 0 执行门禁未通过**（缺原始素材包与授权确认）。本任务到此停止，不进入 Phase 0。

---

## 1. 结论摘要

| 判断 | 结果 |
|---|---|
| 七项设计修订是否完成 | 是（§3 逐项） |
| 是否新增第二套任务监听/Reducer | 否（§3.1；IP §2.3） |
| 旧状态映射是否误判 | 已按代码证据逐条修正；无证据处回退（§3.2） |
| 位置模型是否可迁移/回滚 | 是（§3.3、§5） |
| 双端时钟与宿主所有权是否明确 | 是（§3.4） |
| 手势语义是否保留 | 是；两端取消语义差异已列出（§3.5） |
| 资源协议是否破坏旧 PetPack | 否；改为 `pack.json.visual`（§3.6、§6） |
| 本地基线是否如实说明 | 是（§7） |
| 是否有代码/资源/构建产物改动 | 无（§8） |
| 交付文件是否互相冲突 | 已做一致性自检（§9） |

---

## 2. 输入、基线与证据等级

### 2.1 输入

| 输入 | 到达时间 | 处理 |
|---|---|---|
| 任务书（七项修订） | 任务开始 | 作为验收依据 |
| 四份既有报告（审计 / 接入设计 / 风险表 / 路线图） | **任务进行中**由用户以单一合并文本补充 | 审计作为事实记录；其余三份作为"原版"被修订 |
| 仓库远程快照 | 任务开始 | 克隆并固定在基线提交 |
| `android_desktop_pet_assets.zip` | 未提供 | 记为 R17 / G1 |

四份报告是**一个合并文本**（`14abef4d…`，45,579 字节）。本报告不修改它；修订只落在三份设计文档与新增的视觉协议里。

### 2.2 证据等级

| 等级 | 含义 | 本报告用法 |
|---|---|---|
| E1 代码复核 | 本轮在基线提交上直接读到 | 作为事实断言 |
| E2 报告转述 | 原审计/原设计写明，本轮未逐行复核 | 标注"原报告称" |
| E3 推导 | 由代码行为推导，未运行 | 标注"需测试/真机" |
| E4 未知 | 无输入 | 列入缺口 |

本轮对原审计的关键断言做了抽检，结果一致：

- `PetLayer` 在 `pet_stage.dart:278`。
- `minSdk 26 / targetSdk 28`（`build.gradle.kts:79,82`）。
- AGP 9.1.1 / Kotlin 2.4.0 / Gradle 9.3.1。
- `CACHE_BYTES = 16 MiB`、`SHEET_BYTES = 6 MiB`。
- `PetState` 无 taskId/attemptId/generation/clipToken。

---

## 3. 七项修正逐项

### 3.1 问题 1：状态权威与三层架构

**修正结果**

- 业务层保持唯一：`PetSignals → reducePetMood() → PetMood → PetState`，`PetMoodController` 仍是唯一驱动（`pet_signals.dart:580-653`）。
- 新增展示层 `PetPresentationAdapter`：纯函数，输入是既有 provider 的当前值，不订阅 HostEvents/ChatAlert/Session，不持有可写业务字段。
- 展示态 6 个：`idle / waiting / start / working / success / error`。
- 视觉片段 9 个：`none / tap / blink / clipboardLoop / typingScene / successEntry / errorEntry / sparkle / idleBreath`。
- 布局 3 个：`standing / clipboard / typing`，各自独立 canvas/anchor/contentBox/hitBox。
- `tap` 明确为叠加片段，不是主状态、不是新点击业务。

**落点**

| 文件 | 章节 |
|---|---|
| `DESKTOP_PET_VISUAL_PROTOCOL.md` | §1 不变量、§2 三层、§3 字段 |
| `DESKTOP_PET_INTEGRATION_PLAN.md` | §2 |
| `DESKTOP_PET_RISK_REGISTER.md` | R01、R03 |

**验收方法**：T1/T2/T7；代码审查确认无第二订阅、无第二 reducer。

**残余**：适配器需要 `PetMood`（含 `flash/unseen`）而不只是 `PetState`；这是既有 provider 的只读值，不构成新数据源。

---

### 3.2 问题 2：旧状态映射

**修正结果**

逐条追到生产点，不按枚举名推断。关键结论：

1. `attention` 在基线只有一个生产点：`pet_mood.dart:570`，只由 held 的 `done` 触发。因此 `attention → success` 是**生产者证据**，不是名字推断；同时要求 Phase 2 加"唯一生产者"守卫，未来出现第二生产者时回退 `working + legacyAnim`。
2. `error` 在生产端只有 `PetEventKind.failed`（`pet_mood.dart:547`）；`interrupted` 已被归为 `stopped`（`pet_signals.dart:164-170`），不会产生 Error。
3. 粘滞 Error 的证据是 `mood.unseen[target].kind == failed`（`pet_mood.dart:430,548`），不是延长 4.8 s 的 flash。清除条件是"被查看/被新的 done 覆盖/目标消失"。
4. `thinking` 不映射为 Typing：`thinking → working(focus) + clipboard`；`working → working(active) + typing`。
5. `juggling / sweeping / carrying` 保留原有信息：`juggling` 保留子代理数 tier；`sweeping / carrying` 走 `legacyAnim`，不产生 Success/Error。
6. `sleeping / waking` 保留低功耗/过渡语义，走 `legacyAnim`。
7. `stopping / paused` 只按当前 runs 判断，不当作成功或失败。
8. 审批与回答一律 `waiting`。
9. Typing 的 `happy/troubled` 只是 mood，不反推任务结果。

**落点**

| 文件 | 章节 |
|---|---|
| `DESKTOP_PET_VISUAL_PROTOCOL.md` | §4（§4.1 优先级、§4.2 Success 证据、§4.3 Error 两层、§4.4 phase、§4.5 重试限制） |
| `DESKTOP_PET_INTEGRATION_PLAN.md` | §3（含完整映射表与七条硬规则） |
| `DESKTOP_PET_RISK_REGISTER.md` | R12 |

**验收方法**：T3/T4/T5/T10；"Success 只由 done、Error 只由 failed"两条单测必须能失败（注入伪造来源时）。

**残余**：`PetFlash` 没有 `origin`；当前靠"唯一生产者"守卫。若上游新增 `attention` 来源而不加 origin，必须先改协议再上线。

---

### 3.3 问题 3：位置模型与迁移

**修正结果**

- 新增 `PetPosition`：`schemaVersion / surface / normalizedCenterX / normalizedCenterY / ySource / restWidthDp / restHeightDp / displayId / safeAreaVersion / origin / migrationState / updatedAt`。
- `surface` 区分 `floating`（悬浮窗，二维自由）与 `perch`（App 内，站位约束）。两种参考区域**本来就不同**，协议要求"同一 surface 内两端同定义"，不强行让两种 surface 共用公式。
- 迁移：
  - `pet.position` → `surface=perch` 的 X；旧值是脚点比例，用当前 pack 的 `anchorX/contentBox` 还原中心；pack 未加载则 `pending`。
  - `dockSide/dockY` → 用 `EdgeSnap.position` 同一公式换算（`EdgeSnap.kt:79-85`）。
  - `PerchSpot` → **没有持久化数据**，不存在迁移；只定义解析规则。
  - 旧 EdgeSnap 键只读、不删、不改；新键独立。
- 变化重映射：旋转/安全区/尺寸变化只重算像素并 clamp，不写回归一化值；用户拖动才写回。
- 动画位移（hop/lift/drop/walk）只影响绘制，不写位置。
- 回滚：旧版本读旧键；新版本不写旧键。

**落点**

| 文件 | 章节 |
|---|---|
| `DESKTOP_PET_VISUAL_PROTOCOL.md` | §8（§8.1 字段、§8.2 参考区域、§8.4 重映射、§8.5 动画位移） |
| `DESKTOP_PET_INTEGRATION_PLAN.md` | §4（§4.4 迁移、§4.6 自由停留、§4.7 回滚、§4.8 App 内限制） |
| `DESKTOP_PET_RISK_REGISTER.md` | R05、R13 |

**与原版的冲突及裁定**

原版 §7 写"第一版可以继续采用边缘停靠模式"；本期任务书要求"松手即停、不吸边、不惯性、不漫游"。本版按任务书执行，限定为**新角色悬浮窗**；旧包保留吸附与漫游。

**未决**：App 内是否也要自由二维（原版 §4.2 已提出同一问题）。本版判断为"架构上不支持，需产品确认"，列为 R18 / G4。

---

### 3.4 问题 4：动画协议与宿主所有权

**修正结果**

四个标识职责分离：

| 标识 | 回答的问题 | 生成方 |
|---|---|---|
| `runGeneration` | 是不是同一次执行 | Dart 适配器 |
| `presentationRevision` | 哪份快照更新 | Dart bridge |
| `clipToken` | 是哪一段视觉片段 | Dart 适配器 |
| `producerToken` | 是哪个生产者 | Kotlin `OverlayProducerOwner` |

- `runGeneration` 用 `host + sessionId + runStartedAtMs` 计算；同会话无 `running` 边时不变，**不伪造** taskId/attemptId。
- `presentationRevision` 只在内容变化时自增；原生按 producerToken 维护 `lastAcceptedRevision`，`<=` 丢弃。
- `clipToken` 在开始/替换/取消时失效；回调不写业务。
- 宿主：复用 `OverlayMachine` / `OverlayProducerOwner` / `PetOverlayPlugin` / 主 Flutter Engine（`FlutterEngineCache("dsh-main")`）；不新建 Engine/Service。
- 唯一可见宿主：`OverlayMachine` 前台隐藏 + `PetStage` 不可见隐藏。
- 循环恢复相位，one-shot 不补播，Error 有证据则保持，宿主切换不清业务状态。
- 补一个现有缺口：`push` 分支目前未校验 producerToken（`PetOverlayPlugin.kt:96-101`），Phase 4 必须补。

**落点**

| 文件 | 章节 |
|---|---|
| `DESKTOP_PET_VISUAL_PROTOCOL.md` | §5 转换、§6 时钟、§7 消息兼容 |
| `DESKTOP_PET_INTEGRATION_PLAN.md` | §5 |
| `DESKTOP_PET_RISK_REGISTER.md` | R02、R03、R14、R15 |

**验收方法**：T6、T11、T12、T8；前后台切换 30 次只有一个宿主跑时钟。

---

### 3.5 问题 5：手势语义

**修正结果**

| 手势 | 保留的语义 | 新 Tap 的位置 |
|---|---|---|
| 单击 | Flutter：通知态去看看 / 睡着唤醒 / 3 连 tickle / 6 连 annoyed / tapLeft-Right；Kotlin：第一击 `onPoke` | 业务分支之后启动视觉片段 |
| 双击 | Kotlin `PetTaps` 第二击打开会话；**Flutter 本来没有双击，不新增** | 第二击时 invalidate 当前 tap 片段 |
| 长按 | 两端菜单 | 不触发 Tap |
| 拖动 | 只更新位置 | 不触发 Tap |
| CANCEL | 清触摸状态 | 不触发 Tap；**不提交位置**（需修 Flutter 现状） |
| 拖动结束 | 保存位置 | 不补发点击 |

- Flutter 继续用 `GestureDetector`（`pet_stage.dart:940-948`），不改识别器组合。
- Kotlin 继续用 `ViewConfiguration.scaledTouchSlop` 与 `PetTaps`（`PetView.kt:200-213`）。
- 明确：Flutter 的 6 逻辑 px 是**应用自选阈值**（`touchSlop: dragSlop/2`），不得当作系统 slop。
- 新角色关闭漫游（`roamEnabled=false`），不删除 `_roam/_walk/_walked`。

**落点**：`DESKTOP_PET_INTEGRATION_PLAN.md` §6；`DESKTOP_PET_VISUAL_PROTOCOL.md` §2.3、§6.3；`DESKTOP_PET_RISK_REGISTER.md` R06。

**验收方法**：两端各一组手势测试 + 真机（G5）。

---

### 3.6 问题 6：资源协议

**修正结果**

原版方案（独立 `manifest.json` + 子目录 + 可能改 `PetLibrary`）与代码冲突，改为：

1. **运行时契约**：`pack.json` 增加可选顶层 `visual`（schema 仍为 1）。
2. **构建期溯源**：`artwork/pets/<角色>/pet_visual_manifest.json`，记录 `resourceId/originalPath/sha256/width/height/alpha/sourceOffset/derivedFrom/frameId/animationMapping/expressionPreset/fx`。
3. **资源命名**：扁平、无子目录、`.png`、≤120 字符。
4. **帧数据唯一**：`clips[*].anim` 引用 `pack.json.animations`，不新增第二套 Frame ID。
5. **映射只在一端求值**：Dart 求值 `stateMapping`，Kotlin 只解释已解析的 `layout/clip/mood`。
6. **不改 `PetLibrary`**：ZIP 验证、安装、删除、保留名单全部不动。
7. **必需/可选**：`standing` + `idleBreath` 必需；缺失明确报错，不显示空白；其他缺失安全回退。

**落点**

| 文件 | 章节 |
|---|---|
| `DESKTOP_PET_VISUAL_PROTOCOL.md` | §9（§9.1 事实、§9.2 结构、§9.4 默认值、§9.6 构建期 manifest、§9.7 缓存） |
| `DESKTOP_PET_INTEGRATION_PLAN.md` | §7（§7.1 冲突、§7.5 备选） |
| `DESKTOP_PET_RISK_REGISTER.md` | R09、R19、R20 |

**验收方法**：Phase 0 结构校验 + 旧包回归 + 导入/替换/删除矩阵。

**残余**：`pack.json` 256 KB 上限；超大角色需拆分布局或走 sidecar（需授权）。

---

### 3.7 问题 7：本地基线核对

**执行结果**

```text
PWD:   /root/work/base
branch: (detached HEAD)
HEAD:  98fe46b8b27aa2e634f5ef85910771089fe243e8
subject: Remove legacy whale-girl companion preset
git status --short: 任务开始前为空
git diff --stat:     任务开始前为空
```

- 与调查基线**一致**。
- `android_desktop_pet_assets.zip`：**不存在**（整仓 0 个 `.zip`，`/root/uploads` 为空）。
- 原始素材仅 `artwork/pets/zichuan-q/source/walk-v2/`（32 帧行走循环 + 报告），无 standing/clipboard/typing/表情/FX。
- `main` HEAD 为 `18774439…`，与基线不同；基线只在 `origin/ui-chuan-shui`。
- 未执行 reset/checkout/stash/clean/merge；未构建；未提交。

**落点**：`DESKTOP_PET_INTEGRATION_PLAN.md` §8；`DESKTOP_PET_RISK_REGISTER.md` R21。

---

## 4. 新增的状态与消息协议

### 4.1 `PetPresentationState`（摘要）

完整字段表见 VP §3.1。核心：

```text
displayState        6 值
layout              standing | clipboard | typing
mood                neutral | happy | troubled | focused | shy | sleepy
overlayClip         9 值（含 none）
taskIdentity        host + sessionId + rootSessionId + runStartedAtMs
runGeneration       int
presentationRevision int
clipToken           string
host                {hostId: stage|overlay, hostEpoch}
legacyState/Tier/Anim  旧渲染兜底
flags               quiet/reduceMotion/foreground/active/canStop
```

### 4.2 消息

- 通道不变：`dsh/pet_overlay`；方法不变：`push`。
- 顶层字段含义不变；新增 `presentation` 子对象。
- **绝不**把 `displayState` 写进顶层 `state`：旧 Kotlin 的白名单会把未知值回落 `idle`（`OverlayPolicy.kt:175`），造成完成时反而不动的回归。
- 缺 `presentation` → 旧路径；未知 `schemaVersion` → 旧路径 + `presentation_unsupported`；字段类型错 → 取默认，不丢整包。
- revision 比较：按 producerToken 作用域，`<=` 丢弃；生产者重连清零。

### 4.3 转换

VP §5 覆盖：Idle→Start→Working、Start→Waiting、Working→Waiting/Success/Error、Success→Idle、Error→ErrorCleared→重算、Working→Tap→Working、Error→Tap→Error、Success→新 Start、同会话重试、Host detach/attach。

明确区分：

| 只由任务事件触发 | 只由视觉计时触发 |
|---|---|
| Working→Success/Error/Waiting | Start→Working |
| Waiting→Working | Success→Idle（第一层 attention 窗口到点，不是片段结束） |
| Success→新 Start | SuccessEntry/ErrorEntry 播完回 `none` |
| ErrorCleared | loop 相位恢复 |

---

## 5. 位置迁移规则（摘要）

| 旧数据 | 新值 | 公式/处理 |
|---|---|---|
| `pet.position` | `surface=perch` 的 `normalizedCenterX` | 旧值为脚点比例 → 用 pack 的 `anchorX/contentBox` 还原身体中心 → 归一化；pack 未加载则 `pending` |
| `PerchSpot` | 无 | 无持久化数据；仅定义 `x = footShare × perchWidth` 后 clamp |
| `dockSide` | 水平位置 | `LEFT: x = left+margin`；`RIGHT: x = screenW-right-margin-w` |
| `dockY` | 垂直位置 | `y = (top+margin) + f × ((screenH-bottom-margin-h) - (top+margin))` |
| 旧 EdgeSnap 键 | 保留 | 只读、不删、不改；新键独立 |

- 迁移一次性、幂等（`migrationState` 短路）。
- 旋转/尺寸/安全区变化只重算像素并 clamp，不写回归一化值。
- 回滚：旧版本读旧键，显示迁移前位置；新版本不污染旧键。
- 动画位移不写位置。

完整定义见 VP §8、IP §4。

---

## 6. PetPack 兼容策略（摘要）

| 策略 | 内容 |
|---|---|
| schema | 仍为 1；不升版本 |
| 新契约 | 可选 `visual` 顶层键；旧端忽略 |
| 资源位置 | 包根、扁平命名；不使用子目录 |
| 帧数据 | 复用 `animations`；不新增第二套帧表 |
| 导入链 | **不改** `PetLibrary` / validator / ZIP |
| 旧包 | 无 `visual` → 旧渲染器，行为不变 |
| 缺失处理 | 必需缺失报错不空白；可选缺失回退 |
| 缓存 | Flutter 键 `packId/layout/sheet`；Kotlin 键 `layout/sheet`；两端独立，不称共享 |
| sidecar | 仅构建期；随包会被现有导入丢弃 |

---

## 7. 本地工作区调查结果

| 项 | 结果 |
|---|---|
| 本地路径 | `/root/work/base`（本轮创建的只读 worktree） |
| 分支 | detached HEAD |
| HEAD | `98fe46b8b27aa2e634f5ef85910771089fe243e8` |
| 与基线一致 | 是 |
| 未提交变更（开始时） | 无 |
| 未跟踪文件（开始时） | 无 |
| `android_desktop_pet_assets.zip` | **未提供** |
| 精确路径/大小/SHA-256 | 不适用（文件不存在） |
| 仓库内 zip 总数 | 0 |
| 可访问的原始素材 | 仅行走循环 32 帧 |

**限制**：本次没有"用户本地工作区"可核对，只有远程快照的只读克隆。若真实本地工作区存在且 HEAD 不同，需按 IP §8.3 重跑核对；本轮不对此作任何"已验证"的断言。

---

## 8. 文档差异检查

### 8.1 `git status --short`

```text
?? docs/pets/DESKTOP_PET_IMPLEMENTATION_ROADMAP.md
?? docs/pets/DESKTOP_PET_INTEGRATION_PLAN.md
?? docs/pets/DESKTOP_PET_RISK_REGISTER.md
?? docs/pets/DESKTOP_PET_VISUAL_PROTOCOL.md
```

（本报告写入后增加第 5 个 `?? docs/pets/DESKTOP_PET_PHASE_MINUS1_REVIEW.md`。）

### 8.2 `git diff --stat`

```text
（空）
```

- 无 tracked 文件被修改。
- 无 Dart/Kotlin/Manifest/Gradle/pubspec 改动。
- 无资源文件改动。
- 无构建产物。
- 未 commit / 未 push / 未 reset / 未 rebase / 未 stash / 未 clean。

### 8.3 文件规模与哈希

| 文件 | 行数 | SHA-256 |
|---|---|---|
| `DESKTOP_PET_INTEGRATION_PLAN.md` | 553 | `1e17dd99e6d57a5fdc0816471b9ce19a9f088d0351ba505a0dd895d0c205e4c3` |
| `DESKTOP_PET_IMPLEMENTATION_ROADMAP.md` | 660 | `53d817b3c4391d3ad88893086133157a4c7553b74ea9093cd1681eef356e9e57` |
| `DESKTOP_PET_RISK_REGISTER.md` | 336 | `aee8da725907bfa72f78ac493c02dd918715a841e57983af433b584e866fa382` |
| `DESKTOP_PET_VISUAL_PROTOCOL.md` | 689 | `1cf076fade3eab4413ef27638386b895e31a8e7d60dd384c61c3198bd95fd525` |
| `DESKTOP_PET_PHASE_MINUS1_REVIEW.md` | 本文件 | 写入后计算 |

> 哈希以写入时刻为准；若后续再改文档，需重算并在提交说明中记录。

---

## 9. 交付文件一致性自检

| 检查项 | 结果 | 说明 |
|---|---|---|
| 展示态数量 | 一致 | 四份文档均为 6 个 |
| 片段数量与名称 | 一致 | 9 个，名称相同 |
| 布局名称 | 一致 | `standing/clipboard/typing` |
| 字段名 | 一致 | `runGeneration/presentationRevision/clipToken/producerToken` |
| `visual` 位置 | 一致 | 均为 `pack.json.visual` |
| 资源命名 | 一致 | 扁平、无子目录 |
| 位置字段 | 一致 | `PetPosition` 同一组 |
| 迁移公式 | 一致 | 均引用 `EdgeSnap.position` |
| 风险编号 | 一致 | R01–R16 保留，R17–R21 新增 |
| 阶段编号 | 一致 | Phase 0–6 |
| 必需/可选资源 | 一致 | `standing` + `idleBreath` 必需 |
| Error 语义 | 一致 | 瞬时 4.8 s + `unseen` 粘滞 |

发现并已修正的内部矛盾：

1. 原版"新七状态" vs 枚举 6 值 → 全文统一为 6，记录于 IP §0.3。
2. 原版"独立 manifest + 子目录" vs 导入链 → 改为 `pack.json.visual`，记录于 IP §0.3、VP §9.1。
3. 原版"第一版可继续吸边" vs 任务书 → 按任务书，记录于 IP §4.6。
4. 情绪枚举缺 `shy` 而原版列了 Shy 表情 → VP 补 `shy`，见 §3.1 字段表与 §9.2 示例。

---

## 10. 尚未解决的证据缺口

| ID | 缺口 | 影响的验收项 | 处置 |
|---|---|---|---|
| G1 | `android_desktop_pet_assets.zip` 未提供 | Phase 0 全部 | 等用户提供；记录路径/大小/SHA-256 |
| G2 | standing/clipboard/typing/表情/FX 素材缺失 | R11、Phase 1 | Phase 0 生产/补齐 |
| G3 | 素材授权与"是否内置"未确认 | Phase 0 目录决策 | 产品/法务确认 |
| G4 | App 内是否要求自由二维 | Phase 3 范围 | 产品确认 |
| G5 | 真机 touch slop / 双击时限 | R06 | Phase 5 实测 |
| G6 | 国产 ROM 悬浮窗/前台服务 | R07、R10 | Phase 5 实测 |
| G7 | 旧版是否已有 `pet.position` 数据 | R05 | 迁移逻辑已兼容"无旧值" |
| G8 | `PetFlash.origin` 是否采纳 | R12 | Phase 2 评审 |

---

## 11. 当前剩余风险

按严重度与阻塞性排序：

| 序 | 风险 | 状态 | 为什么现在不能解除 |
|---|---|---|---|
| 1 | R17 素材/授权缺失 | 设计已明确 | 外部输入未到 |
| 2 | R18 App 内自由二维未确认 | 设计已明确（待确认） | 产品未拍板 |
| 3 | R13 同会话重试身份限制 | 设计已明确（带限制） | 协议层面无更多信息可用 |
| 4 | R11 三布局锚点 | 等待实现 | 无素材、无代码 |
| 5 | R05 位置迁移 | 等待实现 | 无代码 |
| 6 | R04 漫游关闭 | 等待实现 | 无代码 |
| 7 | R02/R03/R14/R15 竞态 | 等待自动化测试 | 无测试 |
| 8 | R07/R08/R10/R16 真机 | 等待真机验证 | 无设备 |
| 9 | R09 导入回归 | 等待自动化测试 | 无测试 |
| 10 | R20 双端漂移 | 等待实现 | 无解析代码 |
| 11 | R21 文档漂移 | 设计已明确 | 上游会继续演进 |

**已解除：0 条。**

---

## 12. 是否满足进入 Phase 0 的条件

### 12.1 设计门禁

| 条件 | 结果 |
|---|---|
| 三层架构与唯一权威明确 | ✅ |
| 旧状态映射逐条有证据与回退 | ✅ |
| 位置模型含迁移/回滚 | ✅ |
| 四版本标识与宿主所有权 | ✅ |
| 手势语义保留 + 差异清单 | ✅ |
| 资源协议不破坏旧 PetPack | ✅ |
| 本地基线如实说明 | ✅ |
| 七项风险均有设计修订与验收方法 | ✅ |

### 12.2 输入门禁

| 条件 | 结果 |
|---|---|
| 原始素材 zip | ❌ 未提供 |
| 素材授权 | ❌ 未确认 |
| 是否随 APK 内置 | ❌ 未确认 |
| 三布局规格（canvas/anchor/hitBox） | ❌ 未提供 |

### 12.3 结论

> **设计门禁通过；执行门禁未通过。**
>
> 可以进入 Phase 0 的**准备**（校验脚本、manifest 模板、命名规范），但不能进入 Phase 0 的**资源处理**，因为输入不存在。按任务书要求，本任务到此停止，**不自动进入 Phase 0**。

---

## 13. 本阶段明确未做的事

- 未修改任何 Dart / Kotlin 源码。
- 未修改 `AndroidManifest.xml`、Gradle、`pubspec.yaml`。
- 未修改 `PetLibrary`、`PetOverlay`、`PetPack` 实现。
- 未修改权限流程、AI 任务执行、用户导入资源。
- 未删除/替换美术资源。
- 未构建 APK，未执行任何生成工程产物的命令。
- 未 commit / push / reset / rebase / stash / clean。
- 未运行测试（与审计一致：本轮不执行测试或构建）。
- 未修改 `DESKTOP_PET_REPOSITORY_AUDIT.md`。

---

## 14. 交付清单

| 文件 | 状态 | 说明 |
|---|---|---|
| `docs/pets/DESKTOP_PET_INTEGRATION_PLAN.md` | 修订 | 原 §1–§12 结构保留，按七问题重排 |
| `docs/pets/DESKTOP_PET_IMPLEMENTATION_ROADMAP.md` | 修订 | Phase 0–6，每阶段九项要素 |
| `docs/pets/DESKTOP_PET_RISK_REGISTER.md` | 修订 | R01–R16 + R17–R21，状态分级 |
| `docs/pets/DESKTOP_PET_VISUAL_PROTOCOL.md` | **新增** | 协议 v1 |
| `docs/pets/DESKTOP_PET_PHASE_MINUS1_REVIEW.md` | **新增** | 本报告 |

下一步：等待素材包、授权确认与 R18 的产品裁定；确认后再单独授权 Phase 0。
