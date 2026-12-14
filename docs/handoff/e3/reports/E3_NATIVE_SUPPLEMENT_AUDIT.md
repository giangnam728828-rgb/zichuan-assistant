# E3-Native 补充审计：A1 Git 对象核验与 A7–A9 测试方案定稿

**日期：** 2026-12-14
**性质：** 只读补充审计；未修改生产代码/测试代码，未创建提交，未推送/合并，未启动 Dart 阶段 4
**仓库：** `/workspace/repo`
**分支 / HEAD：** `feat/pet-integration-prep` / `eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5`
**声明基线：** `cd9ef203a178c006cc707e3c32551c0d331d6726`
**结论：** **A1 对真实仓库与完整 bundle 已完成；精简 audit bundle 的对象图不完整，仅可作阅读载体。A2–A4 的最小修复与现有架构/协议/运行时类型兼容。A7–A9 的测试设计见 §4–§6，最终实施方案见 §10。**

---

## 0. 结论摘要

| 项目 | 结论 | 关键依据 |
|---|---|---|
| A1 真实仓库基线 | **完成** | HEAD/父链/基线祖先/工作区/远端/ahead 全部实测通过 |
| A1 完整 bundle（2.35 GB） | **完成** | `verify` 退出 0；独立 clone `fsck` 退出 0；24,119 对象 `missing=0` |
| A1 精简 audit bundle（303 MB） | **部分** | `verify` 退出 0，但 clone 后 `fsck` 退出 2，缺 `00d1ae21`（基线父提交）；不得称对象图完整 |
| A1 旧 32 KB bundle | **不合格（增量包）** | header 含 `-cd9ef203`；空仓库 clone 退出 128，明确报缺 prerequisite |
| A2 Ticket 捕获 | **充分且兼容** | 捕获请求时 `OverlayWindowOwner.Ticket` 即可；`owns()` 含 generation + entry 身份，无复用；无需新增请求 ID |
| A3 空白 token | **兼容** | Kotlin 2.4.0 / JVM 17 支持 `isNullOrBlank()`；不改变协议，token 原值保留 |
| A4 数值校验 | **兼容** | Flutter `StandardMessageCodec` 将 Dart int 映射为 `Integer`（32 位内）或 `Long`；生产端为 `Long`；严格接受整数、拒绝浮点即可 |
| A7 拖拽 | **可 JVM 锁定顺序，真实 CANCELLED 需条件** | 生产 `react("drag")` 为 tokenless；真实拖拽不产生 CANCELLED；需用纯序列测试 + 真机补充 |
| A8 Plugin/Channel | **Channel 可 JVM 实测，Plugin attach 需真机** | 单元测试运行时已含 `flutter_embedding_debug`；无 Robolectric/Mockito；`PetOverlay.init` 依赖 Android Context |
| A9 协调器 | **矩阵已定稿；base 帧停滞必须修** | `ClipFrameCoordinator.kt:86-91` 失败后不排程；`PetSprites.request()` 解码失败不回调 |

---

## 1. A1 Git 对象级核验

### 1.1 环境与 HEAD

```text
$ git rev-parse --abbrev-ref HEAD
feat/pet-integration-prep
EXIT=0

$ git rev-parse HEAD
eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5
EXIT=0

$ git status --porcelain
(空)
EXIT=0
```

### 1.2 基线对象与提交链

```text
$ git cat-file -e cd9ef203a178c006cc707e3c32551c0d331d6726^{commit}
EXIT=0

$ git cat-file -t cd9ef203a178c006cc707e3c32551c0d331d6726
commit
EXIT=0

$ git cat-file -s cd9ef203a178c006cc707e3c32551c0d331d6726
1117
EXIT=0
```

**父链（`git rev-list --parents -n 1`，退出码均为 0）：**

```text
c041b409c745461617587bfe9ffa7960b706a64f cd9ef203a178c006cc707e3c32551c0d331d6726
000b7a91ba8f5e863d95d489227054a2eb3ed382 c041b409c745461617587bfe9ffa7960b706a64f
1ebc058bbce276c2e273f410889ad244c4100b8e 000b7a91ba8f5e863d95d489227054a2eb3ed382
eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5 1ebc058bbce276c2e273f410889ad244c4100b8e
```

```text
$ git merge-base --is-ancestor cd9ef203… eb2a10b…
EXIT=0        # 基线是 HEAD 的祖先

$ git rev-list --count cd9ef203…eb2a10b…
4             # 范围内 4 个提交（基线另计）

$ git rev-parse eb2a10b^{tree}
77bdb473dd04a0a5c41e722573eb39422469cc01
```

四个 E3 提交对象均存在（`git cat-file -e`，逐个 `EXIT=0`）：
`c041b409`、`000b7a91`、`1ebc058b`、`eb2a10b8`。

### 1.3 本地 / 远端 / ahead

```text
$ git rev-list --left-right --count origin/feat/pet-integration-prep...HEAD
0	4
EXIT=0

$ git ls-remote origin refs/heads/feat/pet-integration-prep
cd9ef203a178c006cc707e3c32551c0d331d6726	refs/heads/feat/pet-integration-prep
EXIT=0
```

- 本地领先远端 4 个提交；远端仍为 `cd9ef203`。
- 不得把 `eb2a10b` 描述为远端已有提交。

### 1.4 证据分层（不得互相替代）

| 层级 | 完整 bundle | 精简 audit bundle | 旧 32 KB bundle |
|---|---|---|---|
| 1. Base64 解码 | **N/A**：当前工作区无 base64 产物（`find` 无匹配） | **N/A** | **N/A** |
| 2. 文件长度 + SHA-256 | 2,520,469,792 B / `b49f36a4…eabd7` | 317,739,739 B / `da0a1af9…f8ee` | 32,412 B / `f77e7813…7df25b` |
| 3. bundle header 可读 | `# v2 git bundle` + `eb2a10b… refs/heads/feat/pet-integration-prep` | `# v2 git bundle` + `eb2a10b… HEAD` | 含 `-cd9ef203…` prerequisite 行 |
| 4. `git bundle verify` | **退出 0**：is okay / complete history | **退出 0**：is okay / complete history | **退出 0**：is okay，但明确 `requires this ref: cd9ef203…` |
| 5. Git 对象与提交关系 | **通过**：clone 后 fsck 退出 0，24,119 对象 `missing=0`，HEAD/父链正确 | **不完整**：clone 后 fsck 退出 2，缺 `00d1ae21` | **不通过**：空仓库 clone 退出 128，缺 prerequisite |

**`git bundle verify` 原始输出（关键行）：**

```text
$ git bundle verify /workspace/e3-native-full.bundle
… is okay
The bundle contains this ref:
eb2a10b… refs/heads/feat/pet-integration-prep
The bundle records a complete history.
EXIT=0

$ git bundle verify /workspace/e3-native-audit.bundle
… is okay
The bundle contains this ref:
eb2a10b… HEAD
The bundle records a complete history.
EXIT=0

$ git bundle verify /workspace/e3-delivery/e3-native.bundle
… is okay
The bundle contains this ref:
eb2a10b… HEAD
The bundle requires this ref:
cd9ef203a178c006cc707e3c32551c0d331d6726
EXIT=0
```

**旧包 prerequisite 反证：**

```text
$ git clone /workspace/e3-delivery/e3-native.bundle /tmp/oldclone
error: Repository lacks these prerequisite commits:
error: cd9ef203a178c006cc707e3c32551c0d331d6726
fatal: remote transport reported error
CLONE_EXIT=128
```

> `git bundle verify` 退出 0 **不等于**自包含：旧包只因当前仓库恰好有 `cd9ef203` 才通过；换到空仓库即失败。这是本轮必须区分的核心。

### 1.5 完整 bundle 的对象可读性

```text
$ cd /tmp/e3fullclone && git fsck --full --no-reflogs
FULL_FSCK_EXIT=0
(无输出)

$ git rev-list --objects --all | cut -d" " -f1 | git cat-file --batch-check="%(objectname) %(objecttype)"
CHECK_EXIT=0
total=24119
missing=0

$ git verify-pack -v .git/objects/pack/*.idx | tail -1
…pack: ok
```

- 24,119 对象（仅 `feat/pet-integration-prep` 可达；真实仓库全部 refs 为 24,406，多出的 287 个来自 `main` 等非本分支对象）。
- 真实仓库自身 `git fsck --full --no-reflogs` 退出 0、无输出；`git rev-list --all --count` = 387 commits。
- HEAD 正确为 `eb2a10b`，4 个 E3 提交可读，工作区可 checkout。

### 1.6 精简 audit bundle 的边界

```text
$ cd /tmp/auditclone && git fsck --full --no-reflogs
broken link from  commit cd9ef203a178c006cc707e3c32551c0d331d6726
              to  commit 00d1ae214402c4363576dcb94b589a2a8306d357
missing commit 00d1ae214402c4363576dcb94b589a2a8306d357
AUDIT_FSCK_EXIT=2
```

- `verify` 报 “complete history”，但 header 无 shallow 标记；Git 2.43 不接受 `@<sha>` 手工行。
- 可读 4 个提交与全部文件/diff，但对象图不闭合；**A1 对它的结论是“部分完成”**。
- 审计优先使用 109 KB 补丁包（tree 与 `eb2a10b` 完全一致）或 2.35 GB 完整 bundle。

### 1.7 E3 diff 与冻结文件

```text
$ git diff --stat cd9ef203 eb2a10b
12 files changed, 1511 insertions(+), 306 deletions(-)

$ git diff --name-only cd9ef203 eb2a10b -- <PetSprites.kt PetView.kt PetState.kt PetMood.kt PetSignals.kt OverlayMachine.kt app/lib .github>
(空)
```

12 个文件与交付清单一致；全部位于 `.../pet/` 与 `docs/pets/`；无冻结文件改动。

### 1.8 A1 结论

- **真实仓库基线成立**：`eb2a10b` 的父链、基线祖先、tree、工作区、远端关系均已对象级验证。
- **完整 bundle 可作自包含交付**；**精简 audit bundle 不可作对象图完整性证据**；旧包是增量包。
- 编码 AI 可以基于当前真实仓库工作；但任何交付声明必须按上述分层表述。

---

## 2. A2：Ticket 修复方式的架构确认

### 2.1 `petTicket` 的真实类型与创建

- 类型：`OverlayWindowOwner.Ticket?`（`PetOverlay.kt:166`）。
- `Ticket` 是 `internal class Ticket(val generation: Long, val sequence: Long, val role: Role)`（`OverlayWindowOwner.kt:10`）。
- 唯一创建点：`attachPet()` 中 `val ticket = windows.claim(Role.PET)`（`PetOverlay.kt:977`），随后 `petTicket = ticket`（978）。
- 唯一清空点：`removeWindows()` 的 `petTicket = null`（1034）。

### 2.2 生命周期与 `owns()` 语义

```kotlin
fun begin(value: Any): Boolean {
    if (host === value) return true
    if (host != null || entries.isNotEmpty()) return false
    host = value
    generation++
    return true
}

fun owns(ticket: Ticket?): Boolean {
    if (ticket == null || host == null || ticket.generation != generation) return false
    val entry = entries[ticket.role]
    return entry?.ticket == ticket && entry.live && entry.remove != null
}
```

- `removeWindows()` 先 `windows.retire()`：`host = null`，所有 entry `live = false`，再 `petTicket = null`。
- 新窗口 `begin(ctx)` 使 `generation++`；`claim()` 生成**新的 Ticket 对象**，不复用旧对象。
- 若旧窗口移除失败，`entries` 非空，`begin()` 直接拒绝——不会在新宿主未建立时产生“新旧并存”的 ticket。
- 因此：**旧 ticket 在新 generation 下必然 `owns=false`**；不存在 ticket 复用。

### 2.3 `loaded` 是否跨窗口共享

- `loaded` 是 `PetSprites.Loaded?`（`PetOverlay.kt:149`），由单例持有。
- `removeWindows()` **不清空** `loaded`（1018-1046 无 `loaded =`）。
- 只有换 pack / 解析失败 / 密度变化 / 卸载时才置 null（335、746-753、2201）。
- 结论：**旧窗口与新窗口通常共享同一个 `Loaded` 对象**；`loaded === l` 只能防“换包”，不能防“换窗口”。

### 2.4 所有 `requestSheet` 异步入口

- `PetOverlay.requestSheet` 是唯一适配器（`PetOverlay.kt:215-218`）；`PetSprites.Loaded.request` 只在 `PetOverlay.kt:217` 被调用。
- 协调器有 4 处回调：
  - 68：非 pending 帧 show 失败 → `onSheetReady`
  - 89：pending 确认后的 base 帧 show 失败 → `onSheetReady`
  - 105：pending 重试的首次 sheet 请求 → **空回调**（由定时重试恢复）
  - 122：放弃 pending 后的 base 帧 show 失败 → `onSheetReady`
- 这些回调都经 `PetOverlay.requestSheet` 包装；修复点只需在适配器捕获 ticket。

### 2.5 捕获 Ticket 是否足以阻断污染

**结论：足够，无需新增请求身份标识。**

证明：

1. 请求时捕获 `ticket = petTicket`；回调时 `alive(ticket)` = `windows.owns(petTicket) && windows.owns(ticket)`。
2. 旧窗口销毁后 `retire()` 使 `owns(old)=false`；即使新窗口已建，`owns(old)` 仍为 false（generation/entry 均不匹配）。
3. 若旧窗口未销毁（仍拥有），回调通过是正确行为（同一宿主）。
4. 若换包，`loaded === l` 拒绝；若同包换窗口，ticket 拒绝。
5. ticket 不会复用：`claim()` 每次新建；`begin()` 失败时不会产生新宿主。

**边界：**

- `alive(ticket)` 同时要求当前 `petTicket` 被拥有；若 teardown 中 `petTicket=null`，直接 false。
- 回调可能同步返回（sheet 已缓存时 `request()` 直接 return，不调用回调）；异步返回时 gate 仍成立。
- 不需要 `reactionToken` / `presentationRevision` / 第二通道；不改变 `Host` 接口。

### 2.6 最小修复形态

```kotlin
override fun requestSheet(anim: PetAnimation, onReady: () -> Unit) {
    val l = loaded ?: return
    val ticket = petTicket                 // 捕获
    val gate = SheetRequestGate(ticket, l) // 纯 Kotlin，可测
    l.request(anim) {
        if (gate.accepts(windows, petTicket, loaded)) onReady()
    }
}
```

`SheetRequestGate`：

```kotlin
internal class SheetRequestGate(
    private val ticket: OverlayWindowOwner.Ticket?,
    private val loaded: Any?,
) {
    fun accepts(
        owner: OverlayWindowOwner,
        currentTicket: OverlayWindowOwner.Ticket?,
        currentLoaded: Any?,
    ): Boolean = owner.owns(currentTicket) && owner.owns(ticket) && loaded === currentLoaded
}
```

这与原 `alive(ticket) && loaded === l` 完全同构，只是把 ticket 固定为请求时的值。

### 2.7 必测场景（JVM，使用真实 `OverlayWindowOwner`）

`SheetRequestGateTest`：

1. `requestBeforeTeardownStillAccepts`：同窗口、同 loaded → true（正控制）。
2. `oldTicketAfterTeardownIsRejected`：`retire()` 后、无新窗口 → false。
3. `oldTicketAfterNewWindowIsRejectedEvenWithSameLoaded`：`retire()` → `begin(newHost)`（generation+1）→ `claim(PET)` → 旧 gate 对 `currentTicket=new`、`currentLoaded=同一对象` → false。
4. `nullCurrentTicketIsRejected`：`currentTicket=null` → false。
5. `newTicketWithSameLoadedIsAccepted`：新 gate(newTicket, sameLoaded) → true。

这些用例不需要 Android，直接复用 `OverlayWindowOwnerTest` 的 host/claim/install 模式。

---

## 3. A3 / A4：协议校验兼容性确认

### 3.1 运行时与版本

- Kotlin `2.4.0`（`settings.gradle.kts:29`），JVM target `17`（`app/build.gradle.kts:170`）。
- Flutter `3.50.1`，engine `4d357148…`。
- 单元测试依赖：JUnit `4.13.2`、ONNX Runtime、org.json；**无 Robolectric / Mockito**。
- 单元测试运行时 classpath **已包含** `io.flutter:flutter_embedding_debug:1.0.0-4d357148…`（Gradle 依赖树实测），因此 `MethodChannel` / `StandardMethodCodec` 可在 JVM 测试中使用。

### 3.2 MethodChannel 的数值映射（字节码实证）

对 `flutter_embedding_debug` 的 `StandardMessageCodec` 执行 `javap -c`：

- `writeValue`：`Integer / Short` → `INT`；`Long` → `LONG`；`Float / Double` → `FLOAT64`；`BigInteger` → `BIGINT`。
- `readValue`：`INT` → `Integer.valueOf`；`LONG` → `Long.valueOf`；`FLOAT64` → `Double.valueOf`；`BIGINT` → `BigInteger`。

**结论：**

- Dart `int` 在 32 位有符号范围内 → Kotlin `Int`（`java.lang.Integer`）。
- 超出 32 位 → Kotlin `Long`（`java.lang.Long`）。
- Dart `double` → Kotlin `Double`；Dart 大整数经 BIGINT → `BigInteger`。
- 生产端 `ActiveClip.runGeneration` 是 `Long`；`payload()` 写入的就是 `Long`。当前协议是 Native→Dart，不存在 Dart→Native 的 `runGeneration` 入站路径；若未来增加，必须按上述类型接受 `Int/Long`。

### 3.3 A3 的精确行为与测试值

**规则：**

- `null` → 拒绝。
- `""` → 拒绝。
- 纯空白（空格、`\t`、`\n`、`\r\n`、NBSP `\u00A0`）→ 拒绝（`isNullOrBlank()`）。
- 有效 token 原值保存：不 trim、不 lowercase、不做 Unicode 归一化。
- `runGeneration <= 0` → 拒绝。

**测试值（`ClipIdentityBoundaryTest`）：**

| 输入 token | generation | 预期 |
|---|---|---|
| `null` | 1 | null |
| `""` | 1 | null |
| `" "` | 1 | null |
| `"\t"` | 1 | null |
| `"\n"` | 1 | null |
| `"\r\n"` | 1 | null |
| `"\u00A0"` | 1 | null |
| `"a"` | 0 | null |
| `"a"` | -1 | null |
| `"a"` | 1 | `ActiveClip("a", 1)` |
| `" a "` | 1 | `ActiveClip(" a ", 1)`（原值保留） |

**入口统一：** 目前 `ActiveClip.of` 与 `ClipEventForwarder.validate` 各自实现 token 规则。整改时在 `ActiveClip` companion 增加 `fun isValidToken(token: String?) = !token.isNullOrBlank()`，两处共用；`Forwarder` 仍先做类型检查，再调用 `ActiveClip.of` 或同一规则，避免两套逻辑漂移。

### 3.4 A4 的严格类型策略与测试值

**建议策略（最严、可预测）：**

只接受整数类型：`Byte`、`Short`、`Int`、`Long`；其余一律拒绝。

- `Float` / `Double`：一律拒绝（包括 `7.0`；协议字段是整数，不做浮点兼容）。
- `BigInteger`：拒绝（不在允许集合）。
- `String`（如 `"7"`）：拒绝。
- `Boolean`、`null`、其他对象：拒绝。
- `generation <= 0`：拒绝（负数、零）。
- `Long.MAX_VALUE`：接受（正数；协议未定义上限，不额外发明上限）。
- `Long.MIN_VALUE`：拒绝（<=0）。
- `NaN`、`±Infinity`：因是 `Double`，直接拒绝，不做 `toLong()`。
- 不再使用无条件 `Number.toLong()` 作为合法性判断。

**测试值（`ClipIdentityBoundaryTest`）：**

| 输入 `runGeneration` | 预期 |
|---|---|
| `42`（Int） | 接受 42 |
| `42L`（Long） | 接受 42 |
| `42.toShort()` | 接受 42 |
| `42.toByte()` | 接受 42 |
| `0` / `0L` | 拒绝 |
| `-5` / `-5L` | 拒绝 |
| `3.5` | 拒绝（不得变成 3） |
| `20.9` | 拒绝 |
| `7.0` | 拒绝（按最严策略） |
| `Double.NaN` | 拒绝 |
| `Double.POSITIVE_INFINITY` / `NEGATIVE_INFINITY` | 拒绝 |
| `"7"` | 拒绝 |
| `true` | 拒绝 |
| `BigInteger("7")` | 拒绝 |
| `Long.MAX_VALUE` | 接受 |
| `null` | 拒绝 |

**协议兼容性：** 不改变 `payload()` 三键结构；不改变 `reason` 的 `natural` / `cancelled`；不新增通道。严格化只影响非法输入，生产端 `Long` 行为不变。

**可选严格化：** `validate` 要求 `event.keys == setOf("clipToken","runGeneration","reason")`，拒绝多余键。若采纳，测试补 `payloadRejectsFourthField`；若不采纳，文档注明“多余键不会发出（生产只由 `payload()` 构造）”。

---

## 4. A7：真实拖拽回调测试方案

### 4.1 真实调用链（只读确认）

`PetView.Listener`（`PetView.kt:39-55`）→ `PetView` 手势回调 → `PetOverlay.petListener(ticket)`（`PetOverlay.kt:1182`）→ `onDragStart/onDrag/onDragEnd/onDragCancel`。

`onDragStart()` 顺序（`PetOverlay.kt:1183-1203`）：

1. `alive(ticket)` / `positionLocked` 守卫；
2. 取消 slide、记录 `dragStart/dropAt`、`dragging=true`；
3. `setDimmed(false)`、`machine.onTouch`、`dismissMenu`、`removeBubble`、`showTarget`；
4. **`cancelReaction(notify = true)`**（1200）；
5. **`react("drag", loop = true, random = false)`**（1201）；
6. `startLoop()`（1202）。

`onDragEnd()`（1223-1246）：`dragging=false` → **`cancelReaction(notify=true)`**（1228）→ target 处理 → `redraw()`。
`onDragCancel()`（1248-1257）：`dragging=false` → **`cancelReaction(notify=true)`**（1251）→ `redraw()`。
`removeWindows()`（1038-1040）：`player.endReaction()` **丢弃返回值** → `clips.reset()`。

### 4.2 可测性判断

- **不能**直接 JVM 测试 `PetOverlay.onDragStart()`：`PetOverlay` 是 Android 单例，`petListener` 为 private，依赖 `PetView`、`WindowManager`、`Choreographer`、`PetSprites`。
- **不应**为测试大范围重构 Overlay；最小做法是把“顺序”抽成纯 Kotlin `DragReactionSequence`，由 `PetOverlay` 注入回调。
- **真实 CANCELLED 的端到端不可观测**：生产 `react("drag", clip = null)` 是 tokenless；当前生产也没有任何 `ActiveClip` 调用点（设计 §8.5）。因此真实拖拽不会产生 `onClipDone`；如需真机观察 CANCELLED，必须增加 debug 测试缝或注入带身份的 reaction，属额外授权。

### 4.3 最小抽取（建议）

新增 `DragReactionSequence.kt`（纯 Kotlin，约 10 行）：

```kotlin
internal class DragReactionSequence(
    private val cancelAndPublish: () -> Unit,
    private val startDragReaction: () -> Unit,
) {
    fun begin() {
        cancelAndPublish()
        startDragReaction()
    }

    fun end() = cancelAndPublish()
}
```

`PetOverlay` 接线：

- `onDragStart()` 第 4/5 步改为 `dragSequence.begin()`，其中 `cancelAndPublish = { cancelReaction(notify = true) }`，`startDragReaction = { react("drag", loop = true, random = false) }`；`startLoop()` 保持紧随其后。
- `onDragEnd()` / `onDragCancel()` 的 `cancelReaction(notify=true)` 改为 `dragSequence.end()`。
- `removeWindows()` 保持直接 `player.endReaction()` 丢弃返回值（销毁路径零事件），不调用 `end()`。

### 4.4 测试用例与断言（`DragReactionSequenceTest`）

| 方法 | 设置 | 断言 |
|---|---|---|
| `beginCancelsOldClipBeforeStartingDrag` | 真实 `PetPlayer`：先 `react(tap, clip=A)`，再 `begin { player.react(drag, loop=true, clip=null) }` | 调用顺序 `cancel → drag`；`ends == [ClipEnd(A, CANCELLED)]` 恰好 1 条；`player.reacting == true`（drag） |
| `beginWithNoOldClipPublishesNothing` | 无旧 reaction，`begin` | `ends` 为空；drag 已启动 |
| `endOfTokenlessDragPublishesNothing` | drag tokenless 运行中，`end()` | `ends` 为空；`reacting == false` |
| `rapidBeginDoesNotRepeatCancelled` | `begin` → `begin`（两次） | 只有第一次取消旧 tokenized clip；第二次 tokenless → `ends.size == 1` |
| `teardownDropsCancelled` | `player.react(tap, clip=A)`；模拟销毁：`player.endReaction()` 丢弃 | `ends` 为空（由 `PetOverlay.removeWindows` 语义锁定） |

### 4.5 必须真机/instrumentation 的部分

- 真实 `MotionEvent` 分发、`PetView` 手势识别、`WindowManager` 窗口移动、`showTarget/hideTarget`；
- `onDragEnd` 的 dock/`snoozeToday` 路径；
- 窗口销毁时 `removeWindows()` 与平台 detach 的先后；
- 真机日志确认无 `onClipDone` 误发（当前生产无 tokenized reaction，预期零事件）。

**说明：** 上述真机证据不能替代 JVM 顺序测试；JVM 测试也不能冒充真机手势验证。

---

## 5. A8：Plugin / MethodChannel 集成测试方案

### 5.1 现有实现事实

- `PetOverlayPlugin.onAttachedToEngine`：创建 `MethodChannel(binding.binaryMessenger, "dsh/pet_overlay")`；listener 捕获 `token`；`attachProducer` 返回 token；`ClipEventForwarder(ownsProducer = { PetOverlay.ownsProducer(token) }, send = { event, result -> sendClipDone(currentChannel, event, result) })`。
- `onDetachedFromEngine`：`channel.setMethodCallHandler(null)` → **`clipForwarder = null`** → `detachProducer(token)`；`engineBinding !== binding` 时直接返回（防旧 Engine 误清新 Engine）。
- `onClipDone` → `clipForwarder?.forward(event)`。
- `sendClipDone`：`channel.invokeMethod("onClipDone", event, Result)`；`success → SENT`、`error → ERROR`、`notImplemented → NOT_IMPLEMENTED`；异常捕获后 `ERROR` + 日志。
- `payload()`：`linkedMapOf("clipToken", "runGeneration", "reason")`，恰好 3 键。

### 5.2 测试环境可行性

| 层级 | 可行性 | 依据 |
|---|---|---|
| `ClipEventForwarder`（纯校验/所有权/发送门禁） | **JVM 已有** | 现有 9 个测试 |
| `MethodChannel` 真实编码 + 假 `BinaryMessenger` | **JVM 可行** | 单元测试运行时含 `flutter_embedding_debug`；`MethodChannel` 构造/`invokeMethod` 不依赖 Looper（`javap` 确认直接 `messenger.send`） |
| `PetOverlayPlugin.onAttachedToEngine` 真实调用 | **纯 JVM 不可行** | `PetOverlay.init(context)` 使用 `getSharedPreferences`、`registerReceiver`、`Resources`、`RuntimeController` 等 Android API；无 Robolectric/Mockito |
| 真实 FlutterEngine attach/detach | **instrumentation/真机** | 需要 Engine、平台通道、应用进程 |

### 5.3 最小测试设计（不新增依赖）

**A. `ClipChannelSenderTest`（JVM，真实 `MethodChannel`）**

先把 `sendClipDone` 抽成纯类，便于注入：

```kotlin
internal class ClipChannelSender(
    private val channel: MethodChannel,
    private val diagnose: (String) -> Unit,
) {
    fun send(event: Map<String, Any?>, result: (ClipSendResult) -> Unit) { /* 现有 try/catch + Result */ }
}
```

测试用假 `BinaryMessenger`：

```kotlin
private class RecordingMessenger : BinaryMessenger {
    var channelName: String? = null
    var call: MethodCall? = null
    var reply: BinaryMessenger.BinaryReply? = null
    var throwOnSend = false
    override fun send(channel: String, message: ByteBuffer, callback: BinaryMessenger.BinaryReply?) {
        if (throwOnSend) throw IllegalStateException("engine gone")
        channelName = channel
        call = StandardMethodCodec.INSTANCE.decodeMethodCall(message)
        reply = callback
    }
    override fun send(channel: String, message: ByteBuffer) = send(channel, message, null)
    override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) = Unit
}
```

断言：

| 方法 | 断言 |
|---|---|
| `sendsOnClipDoneWithExactlyThreeFields` | `channelName == "dsh/pet_overlay"`；`call.method == "onClipDone"`；args 为 `clipToken=clip-1`、`runGeneration=7L`、`reason=natural`；`keys.size == 3` |
| `reasonIsOnlyNaturalOrCancelled` | `natural` / `cancelled` 发送；`timeout` / `done` 被 `ClipEventForwarder.validate` 拒绝（已有测试） |
| `notImplementedIsDiagnosticOnly` | `reply.reply(null)` → `NOT_IMPLEMENTED`，diagnose 含 `clip_done_undelivered:not_implemented`，不抛 |
| `errorEnvelopeIsDiagnosticOnly` | `reply(encodeErrorEnvelope(...))` → `ERROR`，不抛、不重发 |
| `throwIsDiagnosticOnly` | `throwOnSend=true` → `ERROR`，diagnose `clip_done_channel_failed:IllegalStateException`，不抛 |
| `noAutomaticRetry` | 一次 `forward` 只产生一次 `send`；失败不重试 |

**B. `ClipEventForwarderTest` 增补（JVM）**

| 方法 | 设置 | 断言 |
|---|---|---|
| `engineSwitchOldForwarderCannotSendNewCan` | `OverlayProducerOwner`：attach A→attach B；forwarderA owns A，forwarderB owns B | A 的 forward 不发送（`not_producer`）；B 发送一次 |
| `detachedProducerCannotSend` | `detach(B)` 后 | B 的 forward 不发送 |
| `lateOldEngineEventIsDropped` | 旧 token 的 event 在新 attach 后到达 | 零发送、仅诊断 |

**C. `PetOverlayPlugin` 生命周期（instrumentation/真机，条件允许）**

- 现有 `androidTest` 使用 `AndroidTestCase` 模式，可直接新增 `PetOverlayPluginDeviceTest`。
- 方案：创建 FlutterEngine A → `engine.plugins.add(PetOverlayPlugin())`；调用 `status` 成功；再创建 Engine B 并 attach；对 A 调用 `status` 应返回 `overlay_detached`；对 B 成功。
- 该测试验证 `ownsProducer(token)` 的旧 Engine 拦截；`onClipDone` 本身因生产无 tokenized reaction 无法自然触发，需 debug 测试缝（额外授权），否则只能验证到通道/所有权层。

### 5.4 明确边界

- `MethodChannel.invokeMethod` 的 `success` 只证明**发送调用成功**，不证明 Dart 消费；Dart 阶段 4 仍挂起。
- 当前生产无 `ActiveClip` 调用点，`onClipDone` 实际不会发出；测试为机制验证，不是端到端验证。
- 不新增第二 MethodChannel；不改 `dsh/pet_overlay` 名称。

---

## 6. A9：Coordinator 生命周期测试矩阵

### 6.1 现状结论（只读）

- `reset()` 清 `pendingClip / pendingAttempts / sheetRequested`，并 `host.cancelSchedule()`；生产唯一调用点 `removeWindows()` 先 `player.endReaction()` 再 `clips.reset()`。
- `PetOverlay.scheduleFrame()` 用 `frame === callback` 身份校验 + `looping && alive` 守卫；`cancelScheduledFrame()` remove 并置 null。
- **关键缺陷**：`render()` 在 pending 确认成功后取 base 帧；若 `show(base)` 失败，只 `requestSheet(base){ onSheetReady }` 后 return（86-91），**不排重试**。`PetSprites.request()` 解码失败时不调用等待回调（`if (s != null)` 才 `waiting.forEach`）→ `looping=true, frame=null`，永久停帧。
- 协调器 `Host` 只有 `isAlive()`，没有 generation/ticket 参数；迟到的 sheet 回调无法在协调器内区分新旧宿主，必须由 `PetOverlay.requestSheet` 的 gate 拦截（A2）。
- `drawStill(schedule=false)` 失败不排重试；`onSheetReady` 成功后可 `redraw()` 恢复；解码失败则等下一次外部事件。
- `startLoop()/stopLoop()` 在 `PetOverlay`，JVM 不可直接测；G3 逻辑为代码审阅 + 真机补充。

### 6.2 测试矩阵

| # | 场景 | 测试类/方法 | Host 设置 | 关键断言 |
|---|---|---|---|---|
| 1 | pending 期间 `reset()` 清计数 | `ClipFrameCoordinatorTest.n29ResetClearsPendingRetryCounter` | 连续失败 5 次 → `player.endReaction()` → `reset()`（生产顺序）→ 重新 `react` 同动画新 clip → 再失败 19 次 | 无 `clip_pending_abandoned`；第 20 次才出现一条；证明计数清零 |
| 2 | `reset()` 取消已排程 | `n30ResetCancelsScheduledTick` | `player.endReaction()`；`queued()==1` → `reset()` | `queued()==0`；`cancelSchedule` 被调用一次 |
| 3 | pending 切 animation | `n31PendingSurvivesAnimationSwitchWithoutOldEvent` | pending A → `player.react(B, clip=B)` → tick | `ends` 不含 A；B 到末帧只报 B |
| 4 | pending 宿主死亡 | `n32HostDeathDuringPendingSendsNothing` | `alive=false` → tick / runNext | 零 `ends`、零 `shows`、零新调度 |
| 5 | pending 末帧成功后 base 失败 | `n33BaseFailureAfterPendingRetriesBounded` | base show 连续失败 100 次；pending 成功 | `ends==1`（仅 NATURAL）；base 尝试 20 次后 `clip_base_abandoned attempts=20`；`queued==0`；无第二事件 |
| 6 | base 失败后 sheet 到达恢复 | `n34BaseFailureRecoversWhenSheetArrives` | base 失败 1 次 → 令 base 成功 → `runNext()` | 显示 `idle#0`；重新调度一帧 |
| 7 | `drawStill` 失败不排程 | `n35DrawStillFailureDoesNotSchedule` | `drawStill()`，base 失败 | `queued==0`；无 `ends`；再次 `drawStill()`（sheet 可用）可绘制 |
| 8 | 迟到 tick 在宿主死亡后 | `n36LateTickAfterDeathDrawsNothing` | `alive=false` 后手动执行旧 task | 零 `shows`、零 `ends` |
| 9 | 迟到 sheet 回调不污染新宿主 | `SheetRequestGateTest`（§2.7） | 旧 ticket / 新 ticket / 同 loaded | 旧 gate 全部 false；新 gate true |
| 10 | 旧宿主事件不发送 | 现有 `n26DeadTicketNeverReports` | show 后 `alive=false` | 零 `ends` |
| 11 | pending 确认后重复 tick | 现有 `n23NoSecondEventOnLaterTicks` | 确认后多次 tick | 恰 1 条 `ends` |
| 12 | `startLoop`/`stopLoop`/单回调 | **真机/instrumentation**（`PetOverlay`） | 暂停/恢复、重复 start | 无重复 Choreographer 回调；`frame==null` 时补一次；销毁后不再绘制 |

### 6.3 测试实现要点（复用现有 FakeHost）

在现有 `ClipFrameCoordinatorTest.FakeHost` 上增加：

```kotlin
var baseFailuresLeft = 0
var baseShowCalls = 0
val sheetCallbacks = mutableListOf<() -> Unit>()

override fun show(anim: PetAnimation, index: Int): Boolean {
    if (!alive) return false
    if (anim.name == "idle") {
        baseShowCalls++
        if (baseFailuresLeft > 0) { baseFailuresLeft--; return false }
    }
    ...
}

override fun requestSheet(anim: PetAnimation, onReady: () -> Unit) {
    sheetRequests += anim.name
    sheetCallbacks += onReady
}
```

- `n33` 断言 `baseShowCalls == 20`（修复后）；修复前为 1，测试会失败——这是预期的红灯。
- `n29` 通过诊断条数与 `attempts` 字符串断言计数清零。
- `n31` 用 `player.react(B, clip=B)` 后 `tick`；旧 A 的 `confirmShown` 必须 null。
- `n36` 手动执行 `tasks` 中捕获的旧 task；`render()` 入口 `isAlive()` 应直接返回。

### 6.4 需要真机的部分

- `Choreographer` 真实调度/取消、`frame === callback` 身份校验；
- `WindowManager` 销毁/重建、平台 detach 顺序；
- `startLoop()` 重复调用与 `stopLoop()` 后迟到帧；
- `removeWindows()` 与 `player.endReaction()` 的真实时序。

---

## 7. 文件与依赖清单

### 7.1 生产文件（允许改动）

| 文件 | 改动 |
|---|---|
| `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/PetOverlay.kt` | A2 捕获 ticket；A7 接入 `DragReactionSequence` |
| `.../pet/ClipEnd.kt` | A3 `isNullOrBlank`；共享 token 校验 |
| `.../pet/ClipEventForwarder.kt` | A4 严格整数类型；token 空白；可选精确三键 |
| `.../pet/ClipFrameCoordinator.kt` | A9 base 帧有限重试；reset/计数边界 |
| `.../pet/PetOverlayPlugin.kt` | A8 抽 `ClipChannelSender` 装配；不改通道 |
| 新增 `.../pet/SheetRequestGate.kt` | A2 纯 Kotlin gate |
| 新增 `.../pet/DragReactionSequence.kt` | A7 纯 Kotlin 顺序 |
| 新增 `.../pet/ClipChannelSender.kt` | A8 MethodChannel 发送/结果映射 |
| `docs/pets/*` 三份 | A5/A6/状态/风险同步 |

### 7.2 测试文件

| 文件 | 新增/修改 |
|---|---|
| `app/android/app/src/test/kotlin/.../pet/SheetRequestGateTest.kt` | 新增，5 例 |
| `.../pet/ClipIdentityBoundaryTest.kt` | 新增，A3/A4 边界 |
| `.../pet/ClipChannelSenderTest.kt` | 新增，6 例 |
| `.../pet/DragReactionSequenceTest.kt` | 新增，5 例 |
| `.../pet/ClipFrameCoordinatorTest.kt` | 修改，新增 n29–n36 |
| `.../pet/ClipEventForwarderTest.kt` | 修改，新增 engineSwitch/detached/late |
| `.../pet/ClipLifecycleTest.kt` | 可选补空白 token（或放 ClipIdentityBoundaryTest） |
| `app/android/app/src/androidTest/kotlin/.../pet/PetOverlayPluginDeviceTest.kt` | 可选/条件允许 |
| `.../pet/PetOverlayGestureDeviceTest.kt` | 可选/条件允许 |

### 7.3 依赖

- **JVM 测试无需新增依赖**：JUnit 4.13.2 已有；`flutter_embedding_debug` 已在单元测试运行时 classpath（Gradle 实测）。
- 若 `MethodChannel` 构造触发 `android.util.Log` 的 “not mocked”，在 `app/build.gradle.kts` 增加：
  ```kotlin
  testOptions.unitTests.isReturnDefaultValues = true
  ```
  这是测试配置变更，需单独评审；优先尝试不改。
- **不引入 Robolectric/Mockito**；Plugin attach 用 instrumentation/真机，避免为测试扩大依赖。
- `androidTest` 现有 `AndroidTestCase` 模式，无需新增 runner；执行命令按现有设备测试任务（如 `./gradlew connectedX64DebugAndroidTest`）。

---

## 8. 阶段依赖与提交顺序

```text
R1 (A2 gate + test) ──┐
R2 (A3/A4 strict)  ──┼─→ R3 (A9 base retry + coordinator tests) ─→ R4 (A8 channel/producer tests) ─→ R5 (A7 sequence tests) ─→ R6 (docs/risk)
                     │
                     └─ R2 可与 R1 并行；为历史清晰，仍按 R1→R6 串行提交
```

**提交顺序与消息（建议）：**

1. `fix(pet): E3 收尾 R1 迟到 sheet 回调绑定请求时 Ticket`
2. `fix(pet): E3 收尾 R2 严格校验 clip 身份与 runGeneration`
3. `fix(pet): E3 收尾 R3 补 base 帧有限重试与生命周期边界`
4. `test(pet): E3 收尾 R4 补 Plugin/MethodChannel 转发验证`
5. `test(pet): E3 收尾 R5 锁定拖拽取消顺序与窗口销毁行为`
6. `docs(pets): E3 收尾 R6 同步 guard/重试/验收状态与风险登记`

每阶段独立 `git diff` 检查，禁止混入其他阶段文件；不得 `--amend` 已交付提交；不得 push。

---

## 9. 验收条件与冻结清单

### 9.1 每阶段验收

| 阶段 | 验收 |
|---|---|
| R1 | `SheetRequestGateTest` 5 例全绿；旧 gate 在 teardown/new window/same loaded 下全部 false；新 gate true；`PetOverlay.requestSheet` diff 仅捕获 ticket + gate |
| R2 | A3/A4 边界表全部符合；`ClipEventForwarderTest` 原有 9 例不回归；payload 仍 3 键；生产 `Long` 行为不变 |
| R3 | n29–n36 全绿；base 失败 20 次后诊断一条、零事件、零调度；无永久停帧路径；reset 计数/调度断言通过 |
| R4 | `ClipChannelSenderTest` 6 例全绿；方法名/三键/reason/错误路径/不重发断言通过；旧 Engine 逻辑用例通过 |
| R5 | `DragReactionSequenceTest` 5 例全绿；顺序/次数/销毁零事件断言通过 |
| R6 | 三份文档数字/状态/风险与代码一致；R28 七条件；R29 20 次总尝试；R32–R34 登记；测试基线写实际值 |

### 9.2 冻结清单（禁止改动）

- `PetSprites.kt`、`PetView.kt`
- `PetState.kt`、`PetMood.kt`、`PetSignals.kt`、`PetLibrary` 相关
- `OverlayMachine.kt` 状态转移语义
- `Archive`、`Validator`、`Manifest`、Overlay Service 生命周期
- `app/lib/**` Flutter 展示层与 Bridge（阶段 4 挂起）
- `.github/**`、构建脚本（除经批准的 `testOptions` 测试配置）
- `main`、`ui-chuan-shui`
- 禁止：`reactionToken`、第二 MethodChannel、TIMEOUT MethodChannel 事件、`presentationRevision`、Phase 0 素材、Phase 1 Renderer、`feat/pet-p1-p7` cherry-pick

### 9.3 无法自动化验证 / 需真机证据

| 项目 | 所需证据 |
|---|---|
| 真实拖拽手势顺序与窗口移动 | instrumentation/真机 `UiDevice.swipe` + 录屏/logcat；JVM 仅锁定序列 |
| 真实拖拽 CANCELLED | 生产无 tokenized reaction，无法自然产生；需 debug 测试缝（额外授权）或只接受 Player 级证据 |
| Plugin attach/detach 旧 Engine 拦截 | 真机/模拟器双 Engine 测试，或 Manual：attach A→B→A 调用 `status` 观察 `overlay_detached` |
| 窗口销毁/重建 ticket 行为 | 真机开关悬浮窗、切换宿主；JVM gate 只模拟 owner |
| `Choreographer` 单回调/取消 | 真机暂停/恢复、快速 setState、拖拽；logcat 无重复帧 |
| Dart 消费 `onClipDone` | 阶段 4，未实施；不得声称端到端 |
| MethodChannel 发送成功 | 只证明调用成功，不等于 Dart 消费 |

---

## 10. 最终实施方案（可直接执行）

### R1：A2 迟到回调修复

**生产改动：**

- 新增 `SheetRequestGate.kt`：
  ```kotlin
  internal class SheetRequestGate(
      private val ticket: OverlayWindowOwner.Ticket?,
      private val loaded: Any?,
  ) {
      fun accepts(owner: OverlayWindowOwner, currentTicket: OverlayWindowOwner.Ticket?, currentLoaded: Any?): Boolean =
          owner.owns(currentTicket) && owner.owns(ticket) && loaded === currentLoaded
  }
  ```
- `PetOverlay.requestSheet`：
  ```kotlin
  val l = loaded ?: return
  val gate = SheetRequestGate(petTicket, l)
  l.request(anim) { if (gate.accepts(windows, petTicket, loaded)) onReady() }
  ```
- 不改 `Host` 接口；不改 `OverlayWindowOwner`。

**测试：** `SheetRequestGateTest` 5 例（§2.7），使用真实 `OverlayWindowOwner`：`begin/claim/install/retire/remove`。

**验收：** 旧 ticket 三种场景全 false；新 ticket true；同窗口正控制 true；无 Android 依赖。

---

### R2：A3/A4 严格校验

**生产改动：**

- `ClipEnd.kt`：`isNullOrEmpty()` → `isNullOrBlank()`；新增 `fun isValidToken(token: String?) = !token.isNullOrBlank()`；token 原值保存。
- `ClipEventForwarder.validate`：
  ```kotlin
  val token = event["clipToken"]
  if (token !is String || !ActiveClip.isValidToken(token)) return "clip_token"
  val generation = when (val raw = event["runGeneration"]) {
      is Byte -> raw.toLong()
      is Short -> raw.toLong()
      is Int -> raw.toLong()
      is Long -> raw
      else -> null
  }
  if (generation == null || generation <= 0L) return "run_generation"
  ```
- 可选：`event.size == 3` 且键集合精确匹配。

**测试：** `ClipIdentityBoundaryTest`（A3/A4 表全部值）+ `ClipEventForwarderTest` 回归。

**验收：** `3.5 / 20.9 / NaN / ±Infinity / "7" / 7.0 / BigInteger` 全部拒绝；`Int/Long/Short/Byte` 正数接受；空白 token 拒绝；`" a "` 保留原值。

---

### R3：A9 base 帧有限重试

**生产改动（`ClipFrameCoordinator`）：**

```kotlin
private var baseAttempts = 0

private fun baseShowFailed(anim: PetAnimation, schedule: Boolean) {
    if (schedule) {
        baseAttempts++
        if (baseAttempts >= BASE_RETRY_LIMIT) {
            diagnose("clip_base_abandoned attempts=$baseAttempts")
            return
        }
        host.schedule(BASE_RETRY_MS) { tick() }
    }
}
```

- `render()` 中两处 `if (!host.show(base.anim, base.index))`：调用 `baseShowFailed`，保留 `requestSheet(base){ onSheetReady }` 作为解码完成后的加速恢复，但**必须同时排定时重试**（`schedule=true` 时）。
- `pendingShowFailed` 放弃 pending 后的 base 失败同样走 `baseShowFailed`。
- `show` 成功 / 新 pending / `reset()` 时 `baseAttempts = 0`。
- `BASE_RETRY_MS = 100L`、`BASE_RETRY_LIMIT = 20`（与 pending 同口径）。
- `drawStill(schedule=false)` 不排重试（保持一次性语义），文档写明依赖 sheet 回调/下次事件。

**测试：** n29–n36（§6.2）；`n33` 断言 `baseShowCalls==20`、`clip_base_abandoned`、零第二事件。

**验收：** 无永久停帧；base 失败 20 次后停止但不伪造事件；sheet 到达可恢复；reset 清计数与调度。

---

### R4：A8 Plugin / MethodChannel 验证

**生产改动：**

- 新增 `ClipChannelSender.kt`（把 `sendClipDone` 移入，构造入参 `MethodChannel` + `diagnose`）。
- `PetOverlayPlugin` 持有 `ClipChannelSender`，`ClipEventForwarder.send = { event, result -> sender.send(event, result) }`。
- 不新增通道；不改方法名/三键。

**测试：**

- `ClipChannelSenderTest` 6 例（真实 `MethodChannel` + `RecordingMessenger`）。
- `ClipEventForwarderTest` 增补 engine switch / detach / late old event。
- 现有 `OverlayWindowOwnerTest.newEngineRejectsLateOldPushAndOldDetach` 作为所有权证据。
- 可选 `PetOverlayPluginDeviceTest`（双 Engine，`status` 返回 `overlay_detached`）。

**验收：** 方法名 `onClipDone`；payload 恰好三键；reason 仅两种；NOT_IMPLEMENTED/ERROR/异常只诊断；无重试/重复；旧 Engine 零发送。

---

### R5：A7 拖拽顺序

**生产改动：**

- 新增 `DragReactionSequence.kt`（§4.3）。
- `PetOverlay.onDragStart`：`dragSequence.begin()` 替代 `cancelReaction(notify=true)` + `react("drag")` 两行；`startLoop()` 保持。
- `onDragEnd` / `onDragCancel`：`dragSequence.end()` 替代 `cancelReaction(notify=true)`。
- `removeWindows`：保持直接丢弃 `player.endReaction()`，不调用 `end()`。

**测试：** `DragReactionSequenceTest` 5 例（§4.4）。

**验收：** 顺序 cancel→drag；旧 tokenized clip 恰一次 CANCELLED；drag tokenless 零事件；快速连续不重复；销毁零事件。

---

### R6：文档与风险登记

**改动：**

- 设计 §5：六个 → **七个** guard（逐条列 7 条）。
- 设计 §7.3、R29、SCOPE §E3-5：“最多 2 秒” → “最多 20 次总尝试（含首次），约 1.9 s”。
- 设计 §12：E3-Native “实施并验收” → “有条件通过（待 R1–R3 整改）”。
- R28：“六条件” → 七条件。
- R29：范围扩展到 base 帧（或引用 R33）。
- R30：补 Plugin 集成证据要求。
- 新增 R32（迟到 sheet 回调）、R33（base 帧无重试）、R34（身份/协议边界）。
- 变更记录 v5；测试基线写实际值（Kotlin 242、Dart 442、analyze 0 errors / 38 warnings / 1395 infos）。
- 证据索引加入本补充审计命令与退出码。

**验收：** 文档数字/状态/风险与代码一致；未修项不得写成已关闭；不得宣称 Dart 阶段 4 或全链路完成。

---

## 11. 本轮未做 / 状态口径

- 未修改任何生产代码或测试代码；未创建提交；未重写历史；未推送/合并/发布。
- 未启动 Dart 阶段 4；未解除 Phase 0/1 门禁。
- **E3 Native 阶段 1–3：有条件通过（待 R1–R3）**。
- **E3 Dart 阶段 4：挂起，尚未实施**。
- **E3 全链路：尚未完成，不得宣称闭环**。
- **远端：未推送**。

**流程：** 本补充审计 → ChatGPT 独立审查最终方案 → 编码 AI 按 R1–R6 实施 → 每阶段独立验收。
