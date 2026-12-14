# E3 Native 阶段 1–3 收尾审计报告（只读）

**审计日期：** 2026-12-14
**审计对象：** `feat/pet-integration-prep` 本地 HEAD `eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5`
**审计方式：** 只读代码审阅 + 独立 clone 实跑测试 + 文档比对；未修改工作仓库、未提交、未推送、未启动 Dart 阶段 4
**审计结论：** **E3 Native 阶段 1–3：有条件通过（不得升级为“通过”）**
**E3 Dart 阶段 4：** 挂起，尚未实施
**E3 全链路：** 尚未完成，不得宣称闭环
**桌宠 Phase 0 / Phase 1：** 门禁不变，不因本轮解锁
**远端：** 未授权推送；本地领先远端 4 个提交

---

## 0. 结论摘要

| 项目 | 判定 | 说明 |
|---|---|---|
| A1 基线与交付历史 | **通过** | 提交链连续、工作区干净、本地/远端/bundle 三者可区分 |
| A2 requestSheet 回调 Ticket 归属（P1） | **失败** | `PetOverlay.kt:217` 回调执行时才读 `petTicket`，旧窗口请求可通过新窗口存活检查 |
| A3 ActiveClip Token 严格校验（P2） | **失败（潜在）** | 纯空白 token 通过；当前生产无 `ActiveClip` 调用点，属阶段 4 前必须修的潜在缺陷 |
| A4 ClipEventForwarder Generation 校验（P2） | **失败（潜在）** | `toLong()` 截断：`3.5→3`、`Infinity→Long.MAX_VALUE` 被接受；现有测试用 `0.5` 未覆盖 |
| A5 重试次数定义（P2） | **实现通过，文档需改** | 20 次为“含首次的总尝试”，即首次 + 19 次重试，约 1.9 s；文档“最多 2 秒”不精确 |
| A6 confirmShown 条件数量（P2） | **文档失败** | 代码 7 个 guard，设计文档与 R28 均写“六个” |
| A7 拖拽取消行为（P2） | **代码通过，证据不足** | 调用顺序正确；N27 只测 Player，未验证 `PetOverlay.onDragStart()` 真实顺序 |
| A8 Plugin / MethodChannel 集成（P2） | **部分通过，证据不足** | attach/detach 与所有权代码正确；无 Plugin/Channel 级测试；payload 严格 3 字段仅由 `payload()` 保证 |
| A9 协调器其他生命周期边界（P2） | **部分失败** | 多数边界通过；**pending 末帧成功后 base 帧 show 失败无有限重试，可永久停帧**；迟到 sheet 回调同 A2 |

**阻断升级的 4 项：** A2（P1）、A9 的 base 帧停滞、A3/A4 的边界校验、A8/A7 的集成证据缺失；A6 文档必须在整改中同步。

---

## 1. A1 真实基线核验

### 1.1 本地工作区

```text
$ git rev-parse HEAD
eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5

$ git status --porcelain
(空)

$ git branch -vv
* feat/pet-integration-prep eb2a10b8 [origin/feat/pet-integration-prep: ahead 4]
  main                       18774439 [origin/main]
```

- 分支：`feat/pet-integration-prep`
- HEAD：`eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5`
- 工作区：干净
- 本地领先远端：4 个提交，未推送

### 1.2 提交链（父子关系）

```text
eb2a10b8  parent 1ebc058b  feat(pet): E3-Native 阶段3 onClipDone 事件转发
1ebc058b  parent 000b7a91  feat(pet): E3-Native 阶段2 帧协调器与末帧确认
000b7a91  parent c041b409  feat(pet): E3-Native 阶段1 播放器 clip 身份与末帧确认
c041b409  parent cd9ef203  docs(pets): E3 生命周期设计 v3-final 冻结 (B1-a/B2-a/B3)
cd9ef203  parent 00d1ae21  docs(pets): E3 动画片段生命周期设计说明 (未实现)
```

- `cd9ef203..eb2a10b` 范围内为 **4 个提交**（阶段 0 文档冻结 + 阶段 1–3 实现）。
- 若把基线 `cd9ef203` 一并计数，链上共 **5 个提交对象**；任务书中“五个 E3 提交”应理解为“基线 + 4 个 E3 提交”。
- 父子关系连续，无分叉、无重写。

### 1.3 本地 / 远端 / bundle 三者区分

| 对象 | 值 | 性质 |
|---|---|---|
| 本地分支 HEAD | `eb2a10b…` | 仅存在于本地，未推送 |
| 远端 `origin/feat/pet-integration-prep` | `cd9ef203…` | 真实 GitHub 远端 HEAD（`git ls-remote` 实测） |
| 完整 bundle `e3-native-full.bundle` | HEAD `eb2a10b…` | 自包含完整历史，2.35 GB；`verify` ok；clone 后 `fsck` 24,119 对象 0 错误 |
| 精简 bundle `e3-native-audit.bundle` | HEAD `eb2a10b…` | 303 MB；`verify` 报 complete、零 prerequisite；但 shallow 边界未写入 header，clone 后 `fsck` 到基线父提交 `00d1ae21` 会停（见 1.4） |
| 补丁包 `e3-native-e3.patch` | 4 个 patch | 109 KB；在 `cd9ef203` 上 `git am` 后 tree = `77bdb473…`，与 `eb2a10b` tree **完全一致** |

> 不能把本地 `eb2a10b` 描述成远端已有提交；远端仍是 `cd9ef203`。

**远端实测：**

```text
$ git ls-remote origin refs/heads/feat/pet-integration-prep
cd9ef203a178c006cc707e3c32551c0d331d6726	refs/heads/feat/pet-integration-prep
```

### 1.4 bundle 可验证性与“从基线完整恢复”

**完整 bundle（2.35 GB）：**

```text
$ git bundle verify e3-native-full.bundle
… is okay
The bundle contains this ref:
eb2a10b… refs/heads/feat/pet-integration-prep
The bundle records a complete history.
```

独立 clone 后 `git fsck --full --no-reflogs` 无输出，`in-pack: 24119`，`garbage: 0`，HEAD 正确，4 个 E3 提交与工作区文件齐全。**这是唯一对象图完全自包含的包。**

**精简 bundle（303 MB）：**

```text
$ git bundle verify e3-native-audit.bundle
… is okay
The bundle records a complete history.
```

- `git clone` 可检出全部 8,794 个文件，4 个 E3 提交可读，`git diff cd9ef203 eb2a10b` 可用。
- 但 `git fsck` 遍历到 `cd9ef203` 的父提交 `00d1ae21` 时报 `Could not read`。原因：`git bundle create` 不会把 shallow 边界写入 header（bundle v2 无标准 shallow 标记；Git 2.43 不接受 `@<sha>` 行）。
- 结论：**不得宣称该精简 bundle 的 fsck 全干净**；它适合读提交与 diff，不适合作为对象图完整性证据。

**补丁包（推荐审计载体）：**

```text
$ git am 0001… 0002… 0003… 0004…
Applying: docs(pets): E3 生命周期设计 v3-final 冻结 (B1-a/B2-a/B3)
Applying: feat(pet): E3-Native 阶段1 播放器 clip 身份与末帧确认
Applying: feat(pet): E3-Native 阶段2 帧协调器与末帧确认
Applying: feat(pet): E3-Native 阶段3 onClipDone 事件转发

applied tree: 77bdb473dd04a0a5c41e722573eb39422469cc01
eb2a10b tree: 77bdb473dd04a0a5c41e722573eb39422469cc01
```

补丁可精确还原 E3 内容（commit hash 因 committer/date 不同而变，tree 逐字节一致）。

### 1.5 改动面与冻结文件

`cd9ef203..eb2a10b` 共 **12 个文件，+1511 / −306**：

| 提交 | 文件 | 统计 |
|---|---|---|
| `c041b409` | 3 份 docs/pets 文档 | +445 / −265 |
| `000b7a91` | `ClipEnd.kt`、`FrameClock.kt`、`ClipLifecycleTest.kt` | +426 / −3 |
| `1ebc058b` | `ClipFrameCoordinator.kt`、`PetOverlay.kt`、`ClipFrameCoordinatorTest.kt` | +429 / −36 |
| `eb2a10b8` | `ClipEventForwarder.kt`、`PetOverlay.kt`、`PetOverlayPlugin.kt`、`ClipEventForwarderTest.kt` | +223 / −14 |

冻结文件核验（`cd9ef203..eb2a10b`）：

```text
$ git diff --name-only cd9ef203..eb2a10b -- \
    app/android/.../PetSprites.kt app/android/.../PetView.kt app/lib .github
(空)
```

`PetSprites.kt`、`PetView.kt`、Flutter 展示层、workflows 均未被改动。

---

## 2. A2–A9 逐项缺陷报告

### A2（P1）PetOverlay 异步回调 Ticket 归属 —— **失败**

**代码位置：** `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/PetOverlay.kt:215-218`

```kotlin
override fun requestSheet(anim: PetAnimation, onReady: () -> Unit) {
    val l = loaded ?: return
    l.request(anim) { if (alive(petTicket) && loaded === l) onReady() }
}
```

**关键事实：**

1. 请求发起时**没有捕获** ticket；`alive(petTicket)` 在**回调执行时**读取可变字段 `petTicket`。
2. `alive()`（`PetOverlay.kt:1061`）为 `windows.owns(petTicket) && windows.owns(ticket)`——两个参数都是“当前”值。
3. `loaded` 在窗口重建时**不清空**：`removeWindows()`（`PetOverlay.kt:1018-1046`）不触碰 `loaded`；只有换 pack / 变密度 / 卸载时才置 null（`PetOverlay.kt:335、746-753、2201`）。因此 `loaded === l` 只防“换包”，不防“换窗口”。
4. `removeWindows()` 先 `windows.retire()`，再 `petTicket = null`；`attachPet()`（`PetOverlay.kt:963-1002`）重新 `begin(ctx)`（generation+1）、`claim(PET)`、`petTicket = 新 ticket`，并复用同一个 `loaded`。

**可复现时序：**

1. 窗口 A（ticket `T1`）循环中，`show()` 返回 false（sheet 未解码）→ 调用 `requestSheet` → `PetSprites.Loaded.request()` 在 worker 线程开始解码。
2. 解码完成前，发生 `removeWindows()`（宿主切换、关闭再开启、配置变化、`reloadPack` 等）→ `windows.retire()`（host=null，全部 entry `live=false`）、`petTicket=null`。
3. `attachPet()` 创建窗口 B：`windows.begin(ctx)` 使 generation+1，`claim(PET)` 得到 `T2`，`petTicket=T2`；`loaded` 仍是同一个对象。
4. worker 解码完成，`main.post` 执行旧回调：`alive(petTicket=T2)` = `owns(T2) && owns(T2)` = true；`loaded === l` = true → **`onReady()` 被调用**。
5. `onReady()` → `host.onSheetReady()` → `redraw()`（`PetOverlay.kt:882-884`）→ `looping ? restartLoop() : drawStill()`。`restartLoop()` 会取消已排帧并立即 `tick()`——**旧请求恢复了新宿主的播放状态**。

**影响：**

- 违反“旧请求不得触碰新宿主”的生命周期归属；
- 新宿主可能被提前 tick / 取消原调度 / 额外 `onShown()`（`fitFrame`、`followBubble`）；
- 若新宿主已有到期 pending 帧，会被这次提前 tick 确认（确认时点不早于其应到期时间，故不是伪造 NATURAL，但调度被打乱）；
- 窗口销毁后若没有新窗口，`alive(null)` 为 false，会被丢弃；**有且仅有“旧窗口销毁 + 新窗口已创建”时穿透**。

**整改方向（待实施）：**

```kotlin
override fun requestSheet(anim: PetAnimation, onReady: () -> Unit) {
    val l = loaded ?: return
    val ticket = petTicket          // 发起请求时捕获
    l.request(anim) { if (alive(ticket) && loaded === l) onReady() }
}
```

`alive(ticket)` 同时校验“当前 petTicket 被拥有”和“请求时 ticket 仍被拥有”；新 generation 下旧 ticket 必失败。

**测试要求：**

- 旧请求返回时旧窗口已销毁（ticket 失效）→ 不得调用 `onReady`；
- 旧请求返回时新窗口已创建（新 ticket）→ 不得调用 `onReady`；
- 新旧请求引用同一个 `Loaded` 对象 → 仍不得穿透（证明 `loaded === l` 不是充分条件）；
- 新请求正常完成 → 必须调用；
- 旧回调不得恢复新宿主播放（`redraw`/`restartLoop` 不被触发）。

由于 `PetOverlay` 是 Android 单例，建议抽出纯 Kotlin 的 `SheetRequestGate`（输入：请求时 ticket、当前 ticket、请求时 loaded、当前 loaded、`owns()`），用 JVM 测试锁定四类时序；再用 Robolectric/instrumentation 验证真实 `PetOverlay` 路径。

---

### A3（P2）ActiveClip Token 严格校验 —— **失败（潜在）**

**代码位置：** `ClipEnd.kt:12-17`

```kotlin
fun of(clipToken: String?, runGeneration: Long): ActiveClip? =
    if (clipToken.isNullOrEmpty() || runGeneration <= 0L) null
    else ActiveClip(clipToken, runGeneration)
```

**实测语义（JVM）：**

```text
isEmpty("")   = true    → 拒绝
isEmpty("   ") = false  → 通过（缺陷）
isEmpty("\t")  = false  → 通过（缺陷）
isEmpty("\n")  = false  → 通过（缺陷）
```

- null / `""` / generation ≤ 0：正确拒绝。
- 纯空白：**错误接受**。
- 有效 token 按原值保存，没有 trim/归一化——符合“不得做未经设计的身份归一化”。

**现有测试缺口：** `ClipLifecycleTest.kt:275-282`（N20）只覆盖 `null`、`""`、`0`、`-1`、有效值；无空白用例。

**重要事实：** `ActiveClip.of` **没有任何生产调用点**（全仓 grep 仅测试与自身）。`PetOverlay.react()` 的三个调用点（`PetOverlay.kt:1201、1264`）都不传 `clip`，`react()` 默认 `clip=null`。这与设计 §8.5“当前所有生产调用都不传 ActiveClip”一致，属 B1-a 有意策略。因此本项是**阶段 4 接线前必须修的潜在缺陷**，不是当前线上可触发漏洞。

**整改方向：** `clipToken.isNullOrBlank()`；测试补 `"   "`、`"\t"`、`"\n"`、`"\r\n"`；有效 token 原值保留。

---

### A4（P2）ClipEventForwarder Generation 严格校验 —— **失败（潜在）**

**代码位置：** `ClipEventForwarder.kt:49-56`

```kotlin
val generation = (event["runGeneration"] as? Number)?.toLong()
if (generation == null || generation <= 0L) return "run_generation"
```

**实测 `Number.toLong()` 语义：**

| 输入 | `toLong()` | 当前判定 |
|---|---|---|
| `0.5` | 0 | 拒绝（测试覆盖，但“因截断为 0 而拒绝”，不是因小数拒绝） |
| `3.5` | 3 | **接受为 3**（缺陷） |
| `20.9` | 20 | **接受为 20**（缺陷） |
| `-3.5` | -3 | 拒绝 |
| `NaN` | 0 | 拒绝 |
| `+Infinity` | `Long.MAX_VALUE` | **接受**（缺陷） |
| `"7"`（String） | — | 拒绝（`as? Number` 为 null） |

**现有测试缺口：** `ClipEventForwarderTest.kt:73-82` 只测 `null、0L、-5L、"7"、0.5`；`0.5` 恰好截断为 0 而被拒绝，造成“已覆盖小数”的假象；`3.5`、`Infinity` 未测。

**生产端约束：** `payload()` 构造的 `runGeneration` 始终是 `Long`（`ActiveClip.runGeneration: Long`），所以当前生产不会产生小数/Infinity；本项是**协议门禁自身的严格性缺陷**，属防御性校验。

**整改方向（建议取最严）：**

- 只接受整数类型：`Byte / Short / Int / Long`；`Float / Double` 一律拒绝（协议定义为整数，不做浮点兼容）。
- 或接受“有限且无小数”的浮点（需显式 `isFinite() && this % 1.0 == 0.0`），但不建议为不规范输入放宽。
- `clipToken` 同步改为 `isNullOrBlank()`，与 A3 对齐。
- 可选：`validate` 拒绝多于 3 个键的 map（当前只校验 3 个键，多余键会原样发出；生产路径 `payload()` 不会产生多余键）。

**测试要求：** `3.5`、`20.9`、`NaN`、`±Infinity`、`"7"`、`7.0`（按所选策略）、`Long.MAX_VALUE`、有效 `42L`。

---

### A5（P2）重试次数定义 —— **实现通过，文档需精确化**

**代码位置：** `ClipFrameCoordinator.kt:96-138`

```kotlin
private fun pendingShowFailed(...) {
    if (pendingClip != pending) { pendingClip = pending; pendingAttempts = 0; sheetRequested = false }
    if (!sheetRequested) { sheetRequested = true; host.requestSheet(f.anim) { } }
    pendingAttempts++
    if (pendingAttempts >= PENDING_RETRY_LIMIT) { …放弃… }
    if (schedule) host.schedule(PENDING_RETRY_MS) { tick() }
}
const val PENDING_RETRY_MS = 100L
const val PENDING_RETRY_LIMIT = 20
```

**实际行为（逐次推演）：**

- 新 pending 实例第一次 show 失败：`pendingAttempts` 0→1；这是**第 1 次尝试**，不是“重试 1 次”。
- 第 20 次 show 失败时 `pendingAttempts == 20` → 放弃、写 `clip_pending_abandoned attempts=20`、恢复 base。
- 因此 `LIMIT=20` 的含义是：**最多 20 次总尝试（含首次失败），即首次 + 19 次重试**；时间跨度 19×100 ms = **1.9 s**（第 20 次在 t=1.9 s 发生，不再排下一次）。
- `N25` 测试 `repeat(20) { runNext() }` 正是 20 次失败后放弃，断言 `attempts=20`，与实现一致。

**文档偏差：**

- 设计 §7.3（`DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md:235`）：“100 ms 间隔，最多 2 秒”。
- R29（`DESKTOP_PET_RISK_REGISTER.md:437`）：“最多 2 秒”。
- SCOPE（`DESKTOP_PET_ENGINEERING_SCOPE.md:138`）：“最多 2 秒”。
- 精确表述应为：**“100 ms 间隔，最多 20 次总尝试（含首次），约 1.9 s”**；若想保留“2 秒”口径，应改为“约 2 秒窗口内最多 20 次总尝试”，不能同时暗示“首次后再重试 20 次”。

**建议：** 保持实现不变，只修文档与测试说明；新增一个边界测试：第 19 次失败后下一次 show 成功 → 必须确认成功，不放弃；第 20 次失败 → 放弃且不再排第 21 次。

**附注：** `drawStill()` 路径 `schedule=false`，失败时只累加 `pendingAttempts`、不排重试；连续多次 `drawStill` 也可能累计到 20 而放弃。该行为应在文档中说明，或为 still 路径单独定义。

---

### A6（P2）confirmShown 条件数量 —— **文档失败，代码正确**

**代码位置：** `FrameClock.kt:169-183`，实际 **7 个 guard**：

1. `reaction != null`（`val r = reaction ?: return null`）
2. `!still`（`if (still) return null`）
3. `reactionClip == clip`（`if (reactionClip != clip) return null`）
4. `reactionPending == clip`（`if (reactionPending != clip) return null`）
5. `!reactionLoops`（`if (reactionLoops) return null`）
6. `r === anim`（`if (r !== anim) return null`）
7. `index == r.frames.lastIndex`（`if (index != r.frames.lastIndex) return null`）

**文档偏差：**

- 设计 §5 标题与正文（`DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md:151-164`）写“六个前置条件”，清单中缺 `reactionLoops`，并把“尚未确认或取消”当作一条，未单列 `reactionPending`。
- R28（`DESKTOP_PET_RISK_REGISTER.md:425`）写“六条件校验”。

**结论：** 代码的 7 个 guard 都是必要且正确的（loop 永不确认、pending 未建立不得确认）；**不得为了文档数字一致删除 guard**。整改只改文档：统一为 7 条并逐条列出。

---

### A7（P2）拖拽取消行为 —— **代码顺序正确，证据不足**

**代码位置：** `PetOverlay.kt:1183-1203`（onDragStart）、`1223-1257`（onDragEnd / onDragCancel）、`1038-1040`（removeWindows）

`onDragStart()` 实际顺序：

1. `alive(ticket)` 检查；
2. `positionLocked` 检查；
3. `slideAnim?.cancel()`；
4. 记录 `dragStart` / `dropAt`、`dragging = true`；
5. `setDimmed(false)`、`machine.onTouch(now())`；
6. `dismissMenu()`、`removeBubble()`、`showTarget()`；
7. **`cancelReaction(notify = true)`**（`PetOverlay.kt:1200`）；
8. **`react("drag", loop = true, random = false)`**（`1201`）；
9. `startLoop()`。

- 取消确实发生在 drag 反应建立之前，顺序正确。
- `cancelReaction(notify=true)` 只有旧 reaction 带身份时才产生 `ClipEnd(CANCELLED)`；`react("drag")` 不传 clip，drag 本身是 tokenless，因此 drag 开始/结束不会产生第二个事件。
- `onDragEnd`（`1228`）与 `onDragCancel`（`1251`）都会 `cancelReaction(notify=true)`；此时 drag 是 tokenless，返回 null，不会重复发事件。
- 窗口销毁 `removeWindows()` 先 `player.endReaction()` **丢弃返回值**，再 `clips.reset()`（`1038-1040`），销毁路径零事件。

**证据缺口：** N27（`ClipFrameCoordinatorTest.kt:166-183`）是直接调用 `player.endReaction()` / `player.react()`，**没有经过 `PetOverlay.onDragStart()`**，因此不能证明真实调用顺序、不能证明快速连续拖拽不重复发事件。

**建议的验证方式（二选一或并用）：**

1. **纯 Kotlin 抽序（必做）**：把“取消旧 reaction → 发布 CANCELLED → 建立 drag → startLoop”抽成 `DragReactionSequence`（回调注入），用 JVM 测试记录调用顺序与事件数量；`PetOverlay` 只负责提供真实回调。这样可在无 Android 环境下锁定顺序。
2. **Instrumentation（条件允许）**：debug 构建已有 `PetOverlayProbe`；用 `UiDevice.swipe` 对悬浮窗执行 DOWN/MOVE/UP，同时用 `PetOverlay.attachProducer(recordingListener)` 记录 `onClipDone`。需要悬浮窗权限与无障碍服务；仅作为真机/模拟器证据，不冒充 JVM 测试。

**快速连续拖拽：** 当前代码在第二次 `onDragStart` 时对 tokenless drag 调用 `cancelReaction` 返回 null，不会重复发 CANCELLED；但缺少测试证据，应纳入 R5。

---

### A8（P2）Plugin / MethodChannel 集成验证 —— **代码路径正确，证据不足**

**代码位置：** `PetOverlayPlugin.kt:52-97`（attach）、`99-107`（detach）、`113-130`（sendClipDone）、`79-81`（onClipDone）

**已确认正确的部分：**

- attach：创建 `currentChannel`，构造 listener（`token` 由 `attachProducer` 返回），再建 `ClipEventForwarder(ownsProducer = { PetOverlay.ownsProducer(token) })`。
- `onClipDone` → `clipForwarder?.forward(event)`；`forward` 先 `validate`，再 `ownsProducer()`，再 `send`。
- detach：**先 `clipForwarder = null`，再 `detachProducer(token)`**（`102-103`）。即使旧 listener 被调用，也发不出去；`OverlayProducerOwner.detach(old)` 在新 Engine 已 attach 时返回 false，不会清掉新 listener。
- `sendClipDone` 捕获异常，`notImplemented` / `error` / 异常都只落诊断（`ClipSendResult`），不崩溃、不重播。
- `payload()` 只构造 `clipToken`、`runGeneration`、`reason` 三个键（`ClipEventForwarder.kt:42-46`），测试 `payloadHasExactlyTheFrozenFields` 断言 size=3。
- 事件只经既有 `dsh/pet_overlay`，未新增第二通道；`onClipDone` 是单向通知。

**缺口：**

1. **没有任何测试实例化 `PetOverlayPlugin` 或 `MethodChannel`**；`ClipEventForwarderTest` 只测纯转发器，不覆盖 attach/detach、旧 Engine、真实编码/发送。
2. `validate` 只检查三个键，**不拒绝多余键**；生产 `payload()` 不会产生多余键，但门禁本身不严格。
3. `MethodChannel.invokeMethod` 的 `success` 只证明“发送调用成功”，不等于 Dart 已消费；阶段 4 仍挂起，报告不得写成端到端通过。
4. `OverlayProducerOwner` 已有 JVM 测试（`OverlayWindowOwnerTest.kt:253-263`，`newEngineRejectsLateOldPushAndOldDetach`），可作为所有权基础证据，但不能替代 Plugin 级验证。

**建议的集成测试方案：**

- 抽出 `ClipChannelSender`（输入：`ownsProducer`、`send(method, payload, callback)`、`diagnose`），`PetOverlayPlugin` 只做装配；用 JVM 测试覆盖：非 owner 不发、payload 恰好 3 键、`notImplemented`/`error`/异常只诊断、不重复发送。
- 用 `MethodChannel` + 假 `BinaryMessenger`（实现 `send`，用 `StandardMethodCodec` 解码）做 JVM 级“真实编码”测试：断言方法名 `onClipDone`、参数三键、回调分支。
- Plugin 生命周期：若 Robolectric 能构造 `FlutterPluginBinding`，测 attach A → detach A → attach B 时旧 token 失效；否则用 instrumentation 或真机记录，并在报告中标注证据级别。

---

### A9（P2）协调器其他生命周期边界 —— **部分失败（含一处永久停滞风险）**

| 边界 | 结论 | 证据 / 说明 |
|---|---|---|
| pending 期间 `reset()` | **通过（有前提）** | `ClipFrameCoordinator.reset()`（55-60）清 `pendingClip/attempts/sheetRequested` 并 `cancelSchedule`；生产唯一调用点 `removeWindows()` 先 `player.endReaction()` 再 `clips.reset()`（1038-1040）。单独调用 `clips.reset()` 不会清 `player.reactionPending`，但当前无此调用点。 |
| pending 期间切换 animation | **通过** | `PetPlayer.react()`（FrameClock.kt:140-148）清 `reactionClip/reactionPending`；协调器下次 render 成功即清 `pendingClip`，失败时若 clip 不同也会重置计数。 |
| pending 期间宿主死亡 | **通过** | `render()` 入口 `isAlive()`（63）、确认前（81）、补帧前（88）均检查；调度回调在 `PetOverlay.kt:848` 检查 `looping && alive`；teardown `reset()`。 |
| 异步 `requestSheet` 回调迟到 | **失败** | 同 A2：回调读当前 `petTicket`（`PetOverlay.kt:217`）；协调器自身的 `{ if (host.isAlive()) host.onSheetReady() }`（68、89、122）也读当前值。 |
| schedule callback 被替换/取消 | **通过** | `PetOverlay.scheduleFrame()`（842-858）先 `cancelScheduledFrame()`，回调用 `frame === callback` 身份校验；`cancelScheduledFrame()` remove 并置 null。 |
| `drawStill` 失败后恢复 tick | **部分** | `render(schedule=false)` 失败分支只 `requestSheet`（68/89），不排重试；若解码失败（`PetSprites.request` 不回调），只能等下一次外部 `drawStill/tick`。 |
| pending 末帧显示成功、紧接 base 帧显示失败 | **失败** | `ClipFrameCoordinator.kt:86-91`：`base = player.frame(...)`；`show` false → `requestSheet(base){ onSheetReady }` → **return，未 `schedule`**。`PetSprites.request()`（65-82）在解码失败时**不调用等待回调**（`if (s != null)` 才 `waiting.forEach`）。此时 `looping=true`、`frame=null`，`startLoop()` 不会被自动再次调用 → **永久停在 reaction 末帧**。 |
| base 帧显示失败后恢复绘制 | **失败** | 同上；这是 R29（“show 失败永久停帧”）在 **base 帧**上的同构缺口，当前 R29 只覆盖 pending 帧。 |
| `startLoop()` 重复调用 | **通过** | `PetOverlay.kt:818-829`：`looping && frame == null` 才 `restartLoop()`；否则不重复注册。`restartLoop()` 先取消再 tick，单回调约束成立。 |
| 窗口销毁后迟到 callback 修改状态 | **部分失败** | schedule 回调有 `looping && alive` 保护；`clips.reset()` 清调度；但 `requestSheet` 回调在“旧窗口销毁 + 新窗口已建”时可通过（A2）。 |

**A9 关键结论：** `pending` 末帧确认成功之后，若 base 帧的 sheet 尚未解码且随后解码失败，协调器会失去后续重绘机会，角色永久停在末帧。这是本轮必须修的生命周期缺陷，建议扩展 R29 或新增 R33。

---

## 3. 文档一致性检查

| # | 检查项 | 结果 | 证据 |
|---|---|---|---|
| 1 | 事件协议统一为 `onClipDone` | **通过** | 设计 §8、SCOPE §E3-8、R28/R30 均一致；代码 `ClipEventForwarder.METHOD` |
| 2 | reason 统一为 `natural` / `cancelled` | **通过** | `ClipEndReason` 仅两项；文档与测试一致 |
| 3 | 残留旧协议 `done` / `cancelled` | **通过（无残留）** | 三份文档 grep `"done"` / `kind.*done` 均为空 |
| 4 | 残留 `setState(clipToken)` 描述 | **通过（无残留）** | grep 为空；设计明确 `setState()` 语义不变 |
| 5 | 误写 Dart 阶段 4 已完成 | **通过（无误写）** | 设计 §12、G8、R31 均标挂起 |
| 6 | 误写 E3 全链路已闭环 | **通过（无误写）** | 设计第 13 行、§12 明确“未关闭” |
| 7 | R28–R30 证据是否支撑风险状态 | **部分** | 本地 JVM 242 测试通过可作证据；但 R28 条件数写错、R29 只覆盖 pending、R30 无 Plugin 级测试；状态仍为“待阶段测试证据归档”，不能关闭 |
| 8 | R31 是否明确 Dart 阶段 4 挂起 | **通过** | `DESKTOP_PET_RISK_REGISTER.md:454-462`，状态“未解除（阶段 4 挂起）” |
| 9 | 风险关闭是否满足登记表自身证据要求 | **未满足** | R28/R29/R30 仍“待阶段测试证据归档”；本轮只提供本地 JVM 证据，缺 Plugin/拖拽集成证据 |

**额外发现的文档冲突：**

- 设计 §12（`DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md:424`）把 E3-Native 标为 **“实施并验收”**，与本轮任务书的“有条件通过、尚未最终关闭”冲突；应改为“有条件通过（待 R1/R2 整改）”。
- 设计 §5 与 R28 的“六个前置条件”应为 **7 个**（见 A6）。
- 设计 §7.3 / R29 / SCOPE 的“最多 2 秒”应精确为“最多 20 次总尝试（含首次），约 1.9 s”（见 A5）。
- 设计 §8.5 明确“当前生产调用不传 `ActiveClip`”，与代码一致；报告不得把阶段 3 描述为“生产中已在发 `onClipDone`”。

---

## 4. 证据索引

### 4.1 代码位置

| 主题 | 文件:行 |
|---|---|
| requestSheet 回调 | `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/PetOverlay.kt:215-218` |
| alive 定义 | `PetOverlay.kt:1061` |
| removeWindows / petTicket 清空 | `PetOverlay.kt:1018-1046`（1034） |
| attachPet / 新 ticket | `PetOverlay.kt:963-1002`（977-978） |
| loaded 生命周期 | `PetOverlay.kt:335、746-753、2201` |
| redraw / restartLoop | `PetOverlay.kt:882-884、831-835` |
| 拖拽顺序 | `PetOverlay.kt:1183-1203、1223-1257` |
| 销毁丢弃 CANCELLED | `PetOverlay.kt:1038-1040` |
| ActiveClip.of | `ClipEnd.kt:12-17` |
| Forwarder 校验 | `ClipEventForwarder.kt:38-57`（52-53） |
| payload | `ClipEventForwarder.kt:42-46` |
| 协调器 render | `ClipFrameCoordinator.kt:62-94`（86-91） |
| pendingShowFailed | `ClipFrameCoordinator.kt:96-130` |
| reset | `ClipFrameCoordinator.kt:55-60` |
| 常量 | `ClipFrameCoordinator.kt:132-138` |
| confirmShown 7 guard | `FrameClock.kt:169-183` |
| react 清 pending | `FrameClock.kt:140-148` |
| PetSprites.request 不保证回调 | `PetSprites.kt:64-82` |
| Plugin attach/detach | `PetOverlayPlugin.kt:52-107` |
| sendClipDone | `PetOverlayPlugin.kt:113-130` |
| 生产者所有权 | `OverlayWindowOwner.kt:136-148` |

### 4.2 测试证据（真实执行）

**Kotlin（独立 clone `HEAD=eb2a10b`，Gradle wrapper 为环境文件、未入库）：**

```text
$ ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*" --console=plain
BUILD SUCCESSFUL in 1m 1s
278 actionable tasks: 274 executed, 4 up-to-date
```

**按测试结果 XML 统计：**

```text
ClipEventForwarderTest: tests=9  failures=0 errors=0 skipped=0
ClipFrameCoordinatorTest: tests=7 failures=0 errors=0 skipped=0
ClipLifecycleTest: tests=21 failures=0 errors=0 skipped=0
…（共 22 个 pet 测试类）…
TOTAL pet classes=22 tests=242 failures=0 errors=0 skipped=0
```

**Dart：**

```text
$ DSH_TEST_FONT_DIR=/usr/share/fonts/opentype/noto flutter test test/pets
01:23 +442: All tests passed!
```

**Flutter analyze：**

```text
errors=0 warnings=38 infos=1395
（共 1433 issues；均为既有 lint，不计为编译错误）
```

**JVM 语义验证（辅助证据）：**

```text
toLong(3.5) = 3  >0? true
toLong(20.9) = 20  >0? true
toLong(NaN) = 0  >0? false
toLong(Infinity) = 9223372036854775807  >0? true
isEmpty("") = true
isEmpty("   ") = false
isEmpty("\t") = false
isEmpty("\n") = false
```

### 4.3 Git / bundle 证据

```text
HEAD = eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5
origin/feat/pet-integration-prep = cd9ef203a178c006cc707e3c32551c0d331d6726
local ahead = 4
status = clean

e3-native-full.bundle  2,520,469,792 B  sha256 b49f36a4…
e3-native-audit.bundle   317,739,739 B  sha256 da0a1af9…
e3-native-e3.patch           109,056 B  sha256 45dc2263…
patch 应用后 tree = 77bdb473dd04a0a5c41e722573eb39422469cc01
eb2a10b tree      = 77bdb473dd04a0a5c41e722573eb39422469cc01
```

---

## 5. 风险更新建议

> 本轮只重新评估 E3 相关的 R28–R31；**R01–R27 未重新审计，不得据本报告关闭**。

| 风险 | 建议状态 | 理由 |
|---|---|---|
| R28 末帧确认缺失 | **保留（已缓解，待文档修正）** | `Frame.pending` + `confirmShown()` 已实现，N1–N3、N10–N15、N18、N19、N23 通过；但文档“六条件”错误，改为 7 条后可关闭 |
| R29 show 失败永久停帧 | **保留（范围需扩展）** | pending 路径已有 100 ms × 20 总尝试；但 **base 帧失败无有限重试**（A9），仍可永久停帧；修复前不得关闭 |
| R30 旧 Producer / 销毁路径污染 | **保留** | 销毁路径丢弃事件、Producer 所有权代码正确，`OverlayProducerOwner` 有测试；但缺 Plugin/MethodChannel 级验证（A8），不能按“证据驱动”关闭 |
| R31 E3-Dart 未接入 | **保持不变（未解除）** | 阶段 4 挂起，证据未变 |
| **R32（新增）** 窗口切换后迟到 sheet 回调污染新宿主 | **新增，高** | A2/P1：`PetOverlay.kt:217` 使用回调时的 `petTicket`；旧请求可触发新宿主 `redraw/restartLoop` |
| **R33（新增）** 待确认帧之后的 base 帧 show 失败无有限重试 | **新增，高** | A9：`ClipFrameCoordinator.kt:86-91` 失败后只依赖 `requestSheet` 回调，而 `PetSprites.request()` 解码失败不回调 → 永久停帧 |
| **R34（新增）** 身份与协议边界校验不严 | **新增，中** | A3 空白 token、A4 小数/Infinity 截断；当前无生产调用，但阶段 4 接线前必须修 |

**风险编号建议：** 继续沿用 R01–R31；新增 R32–R34，并在变更记录中写明 v5（2026-12-14，审计新增）。

---

## 6. 整改范围清单

### 6.1 允许修改

| 文件 | 允许的改动 |
|---|---|
| `app/android/.../pet/PetOverlay.kt` | `requestSheet` 捕获 ticket；如采用抽序方案，接入 `DragReactionSequence`（不得改变其他状态机语义） |
| `app/android/.../pet/ClipEnd.kt` | `isNullOrEmpty()` → `isNullOrBlank()`；保持 token 原值 |
| `app/android/.../pet/ClipEventForwarder.kt` | generation 严格整数校验；token blank 校验；可选拒绝多余键 |
| `app/android/.../pet/ClipFrameCoordinator.kt` | base 帧有限重试；reset/计数边界；不改变 pending 语义与 20 次总尝试口径 |
| `app/android/.../pet/PetOverlayPlugin.kt` | 仅允许抽出 `ClipChannelSender` / 装配调整；不得新增第二 MethodChannel |
| 新增纯 Kotlin 文件 | `SheetRequestGate.kt`、`DragReactionSequence.kt`、`ClipChannelSender.kt`（如采用） |
| 新增/修改测试 | 见 6.3 |
| 三份 docs/pets 文档 | 见 R6 |

### 6.2 禁止修改（本轮冻结）

- `PetSprites.kt`、`PetView.kt`
- `PetState` / `PetMood` / `PetSignals` / `PetLibrary`
- `OverlayMachine` 状态转移语义
- `Archive` / `Validator` / `Manifest` / Overlay Service 生命周期
- Flutter 展示层与 Bridge（`app/lib/**`）
- `.github/**`、构建脚本、`main` 分支、`ui-chuan-shui`
- 不得引入 `reactionToken`、`presentationRevision`、TIMEOUT MethodChannel 事件、第二通道
- 不得 cherry-pick `feat/pet-p1-p7`

### 6.3 新增测试文件（建议）

| 文件 | 覆盖 |
|---|---|
| `SheetRequestGateTest.kt` | A2 四类时序（旧窗口销毁、新窗口已建、同一 Loaded、新请求正常） |
| `ClipIdentityBoundaryTest.kt` | A3 空白 token；A4 小数/NaN/Infinity/String/边界 |
| `ClipFrameCoordinatorRetryTest.kt`（或扩展现有测试） | A5 第 19/20 次边界；A9 reset/切动画/宿主死亡/base 帧失败恢复 |
| `ClipChannelSenderTest.kt` | A8 payload 三键、非 owner、notImplemented/error/异常、单次发送 |
| `DragReactionSequenceTest.kt` | A7 顺序、CANCELLED 次数、快速连续拖拽 |
| `PetOverlayInstrumentedTest.kt`（条件允许） | A7/A8 真机或模拟器证据；不替代 JVM 测试 |

---

## 7. 最终实施方案（R1–R6）

> 依赖顺序：R1 → R2 → R3 → R4 → R5 → R6。每阶段独立提交、独立测试、独立报告；任一步失败不得进入下一步。

### 阶段 R1：异步回调生命周期修复（P1）

**改动：**

- `PetOverlay.kt` `requestSheet`：发起时 `val ticket = petTicket`；回调改 `if (alive(ticket) && loaded === l) onReady()`。
- 新增 `SheetRequestGate`（纯 Kotlin）：把“请求时 ticket + 请求时 loaded + 当前 loaded + owns()”封装为可测判定；`PetOverlay` 使用它。
- 协调器侧 `host.requestSheet` 的回调保持 `host.isAlive()` 复核（双保险），不改变接口。

**测试：**

- 旧请求 → 窗口销毁 → 返回：`onReady` 不执行；
- 旧请求 → 新窗口创建（新 ticket）→ 返回：不执行；
- 新旧请求同一 `Loaded`：仍不执行；
- 新请求 → 正常执行；
- （可选）Robolectric/instrumentation：旧回调不触发新宿主 `redraw`。

**提交：** `fix(pet): E3 收尾 R1 迟到 sheet 回调绑定请求时 Ticket`

**验收：** 上述 4 个 JVM 用例全绿；`git diff` 仅涉及允许文件；Kotlin 242+ 测试无回归。

---

### 阶段 R2：身份与协议校验修复（P2）

**改动：**

- `ClipEnd.of`：`isNullOrBlank()`；token 原值保存。
- `ClipEventForwarder.validate`：
  - token `isNullOrBlank()`；
  - generation 只接受 `Byte/Short/Int/Long`；`Float/Double` 一律拒绝（或严格“有限且整数”，二选一并在文档写明）；
  - 可选：`event.size == 3` 且键集合精确匹配。
- 不改变 `payload()` 的三键结构。

**测试：**

- token：`null`、`""`、`"   "`、`"\t"`、`"\n"`、`" a "`（有效，原值保留）；
- generation：`0`、负数、`3.5`、`20.9`、`NaN`、`±Infinity`、`"7"`、`7.0`（按策略）、`Long.MAX_VALUE`、`42L`；
- 有效事件仍只发一次。

**提交：** `fix(pet): E3 收尾 R2 严格校验 clip 身份与 runGeneration`

**验收：** 非法输入全部拒绝且诊断字段正确；合法输入行为不变；无生产调用点被误改。

---

### 阶段 R3：协调器生命周期补强（P2）

**改动：**

- 新增 `baseAttempts`（或复用统一计数器）：
  - base/普通帧 `show` 失败 → `requestSheet` 一次 + `schedule(100ms){ tick() }`；
  - 最多 20 次总尝试，超限写 `clip_base_abandoned` 诊断并停止调度（不伪造事件）；
  - `show` 成功 / 新状态 / `reset()` 清零；
  - `drawStill(schedule=false)` 不排重试（保持一次性语义），但文档写明。
- `reset()`：保持现有清理；补充注释说明调用方必须先 `player.endReaction()`（生产已满足），或让 `reset()` 内部兜底调用并丢弃返回值（二选一，需评审）。
- 不改变 pending 的 20 次总尝试口径。

**测试：**

- base 帧连续失败 19 次后成功 → 正常绘制并调度；
- base 帧 20 次失败 → 一条诊断、停止、无 `ClipEnd`、不重复调度；
- pending 末帧成功后 base 失败 → 有限重试后可恢复；
- pending 期间 `reset()` → 无事件、无调度；
- pending 期间切 animation → 新动画正常、无旧事件；
- pending 期间宿主死亡 → 无事件、无崩溃；
- `startLoop()` 重复调用 → 单回调。

**提交：** `fix(pet): E3 收尾 R3 补 base 帧有限重试与生命周期边界`

**验收：** 无永久停帧路径；重试上限准确；无重复事件；`reset()` 语义有测试锁定。

---

### 阶段 R4：Plugin / MethodChannel 集成验证（P2）

**改动：**

- 抽出 `ClipChannelSender`（纯 Kotlin）：`ownsProducer`、`send`、`diagnose`；`PetOverlayPlugin.sendClipDone` 委托它。
- 不新增通道；仍用 `dsh/pet_overlay`。
- `validate` 可选增加精确三键检查（与 R2 合并）。

**测试：**

- JVM：非 owner 不发送；payload 恰好三键；`SENT/NOT_IMPLEMENTED/ERROR/异常` 分支只诊断；单次发送；
- `MethodChannel` + 假 `BinaryMessenger`：真实编码方法名与参数；
- Plugin 生命周期（Robolectric 或 instrumentation）：attach A → detach A → attach B，旧 token 不能发送；detach 顺序先断 forwarder。

**提交：** `test(pet): E3 收尾 R4 补 Plugin/MethodChannel 转发验证`

**验收：** 旧 Engine 零发送；payload 字段精确；错误路径不崩溃；报告明确“发送成功 ≠ Dart 消费成功”。

---

### 阶段 R5：拖拽与窗口行为补证（P2）

**改动：**

- 抽出 `DragReactionSequence`（纯 Kotlin）：固定顺序 `cancelOld → publish(CANCELLED) → startDrag → startLoop`；`PetOverlay.onDragStart()` 接入。
- 或在 `PetOverlay` 内提供可注入的测试 seam；不得改变真实行为。

**测试：**

- 顺序断言：cancel 在 drag 之前；旧 tokenized reaction 恰好一次 CANCELLED；
- drag 本身 tokenless：onDragStart/End/Cancel 不产生额外事件；
- 快速连续拖拽：不重复发 CANCELLED；
- 窗口销毁：零事件；
- （条件允许）instrumentation：`UiDevice.swipe` + recording listener。

**提交：** `test(pet): E3 收尾 R5 锁定拖拽取消顺序与窗口销毁行为`

**验收：** 顺序、次数、销毁路径均有 JVM 证据；instrumentation 作为补充，不冒充 JVM。

---

### 阶段 R6：文档与风险登记收尾

**改动：**

- 设计 §5：六个 → **七个**，逐条列出 7 个 guard；
- 设计 §7.3、R29、SCOPE §E3-5：“最多 2 秒” → “最多 20 次总尝试（含首次），约 1.9 s”；
- 设计 §12：E3-Native 状态“实施并验收” → **“有条件通过（待 R1/R2 整改）”**；
- R28：“六条件” → 七条件；
- R29：范围扩展到 base 帧（或引用 R33）；
- R30：补 Plugin 集成证据要求；
- 新增 R32–R34；变更记录 v5；
- 三份文档中的测试基线写实际值（Kotlin 242、Dart 442、analyze 0 errors / 38 warnings / 1395 infos）；
- 更新提交记录与证据索引。

**验收：** 文档数字/状态/风险与代码一致；不得把未修项写成已关闭；不得宣称 Dart 阶段 4 或全链路完成。

**提交：** `docs(pets): E3 收尾 R6 同步 guard/重试/验收状态与风险登记`

---

## 8. 最终状态口径

本轮结束时（审计完成、整改未开工）：

- **E3 Native 阶段 1–3：有条件通过。**
- **E3 Dart 阶段 4：挂起，尚未实施。**
- **E3 全链路：尚未完成，不得宣称闭环。**
- **桌宠 Phase 0 / Phase 1：仍遵循原有门禁，不因本轮 Native 收尾自动解锁。**
- **远端状态：未授权推送，未推送、未合并、未发布。**

**下一步流程：** 本报告 + 最终实施方案 → ChatGPT 独立审查 → 编码 AI 按 R1–R6 分阶段实施 → 独立验收。未经该流程不得开工。

---

## 9. 本轮未做 / 未证事项

1. 未修改 `/workspace/repo` 任何文件；未提交、未推送、未合并、未发 APK。
2. 未启动 Dart 阶段 4；未改 Flutter 展示层。
3. 未做 Android instrumentation / 真机验证；A7、A8 的集成证据仍缺。
4. 未验证 Dart 端消费 `onClipDone`（阶段 4 挂起）。
5. 未重新审计 R01–R27。
6. 精简 bundle 的 `fsck` 不完整（shallow 边界未入 header）；不得作为对象图完整性证据，审计请用 109 KB 补丁包或 2.35 GB 完整 bundle。
