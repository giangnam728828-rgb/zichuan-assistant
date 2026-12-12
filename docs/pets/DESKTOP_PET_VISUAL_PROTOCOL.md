# 知川助手桌宠视觉协议（Visual Protocol）

- 协议版本：`v1`（`presentation.schemaVersion = 1`）
- 代码基线：`98fe46b8b27aa2e634f5ef85910771089fe243e8`（`origin/ui-chuan-shui`）
- 文档阶段：Phase -1（设计收口）
- 适用范围：Flutter 端（`app/lib/pets`、`app/lib/ui/pets`）与 Android 端（`app/android/app/src/main/kotlin/.../pet`）的**展示层**
- 不适用范围：AI 任务执行、Host 事件、会话状态、通知发送、权限申请、PetPack 的导入/删除

> 本协议只定义"同一份展示指令如何在两端被一致解释"。它不新增业务状态，不新增事件源，不替代 `PetMoodController` / `reducePetMood()`。

---

## 0. 为什么需要这一层

现有链路是单层的：`PetSignals → reducePetMood() → PetMood → PetState → 渲染`（`app/lib/pets/pet_signals.dart:656`、`app/lib/pets/pet_state.dart:305`）。`PetStateName` 的 11 个取值同时承担三件事：

1. 表达业务事实（有任务在跑、有审批在等、这一轮失败了）；
2. 表达情绪与庆祝（`attention` 同时是"刚做完"的庆祝信号）；
3. 直接决定播哪段动画（`pack.json` 的 `states` 映射）。

新角色需要第三层（Tap / Blink / SuccessEntry 等视觉片段）与两种新布局（Clipboard / Typing），继续把这些塞进同一个枚举就会重演"一个枚举三种含义"的问题。本协议把这三种职责拆开，但**不改变第一层的唯一性**。

---

## 1. 不变量

以下不变量是强制约束。任何实现与本文冲突时，以实现不变量为准，并回头修订本文。

| 编号 | 不变量 | 违反后果 |
|---|---|---|
| I1 | `PetState` 是唯一业务权威。展示层只读，不写，不回灌。 | 出现第二套任务状态 |
| I2 | 展示层不得监听 `HostEvents`、`ChatAlert`、`Session` 或新建事件总线；只能消费既有 provider 的当前值。 | 重复订阅、事件顺序分叉 |
| I3 | 三层（业务状态 / 展示状态 / 视觉片段）不合并进一个枚举。 | 语义再次混淆 |
| I4 | `displayState → layout / clip / mood` 的映射**只在 Dart 求值一次**；Kotlin 只解释已解析的指令。 | 两端映射漂移 |
| I5 | 视觉片段结束、动画回调、宿主切换都不得修改业务状态。 | 动画影响任务结果 |
| I6 | 同一只桌宠同一时刻只有一个**可见**宿主；另一个宿主必须停帧。 | 双份动画、双份功耗 |
| I7 | `runGeneration` / `presentationRevision` / `clipToken` / `producerToken` 四个版本标识职责分离，不得互相替代。 | 旧消息覆盖新状态 |
| I8 | 旧 `pack.json` 不改也能继续运行；无 `visual` 块的包走旧渲染路径。 | 存量宠物损坏 |
| I9 | 资源协议只增不改：不删除原始素材，不改 `pack.json` 既有字段含义，不改 `PetLibrary` 的 ZIP 验证/安装/删除。 | 导入链路回归 |

---

## 2. 三层模型

```text
现有 Host / Session / ChatAlert
              │
              ▼
          PetSignals                （pet_mood.dart:176）
              │
              ▼
       PetMoodController            （pet_signals.dart:580，唯一 reducer 驱动）
              │
              ▼
           PetState                 （pet_state.dart:305，唯一业务权威）
              │
              ▼
     PetPresentationAdapter         （新增，纯函数投影，不订阅）
              │
              ▼
       PetPresentationState         （本协议第 3 节）
              │
         ┌────┴────┐
         ▼         ▼
      Flutter   Native
      Renderer  Renderer
      (stage)   (overlay)
```

### 2.1 第一层：业务状态（既有，不改）

- 输入：`PetSignals`（focus / viewed / runs / pending / lastInteraction / carrying / quiet，`pet_mood.dart:176-206`）。
- 归约：`reducePetMood()`（`pet_mood.dart:469`），由 `PetMoodController` 在信号、事件、定时器上驱动（`pet_signals.dart:614-633`）。
- 输出：`PetMood`（`shown / tier / flash / held / bubble / unseen / pendingSince / next`，`pet_mood.dart:385-444`）。
- 对外：`PetState`（`pet_state.dart:305-358`），并通过 `dsh/pet_overlay` 推给原生（`overlay_channel.dart:286-294`）。

**本阶段不新增任何输入。** 展示适配器拿到的就是上面这些既有对象。

### 2.2 第二层：展示状态（新增，6 值）

| 值 | 含义 | 来源（第一层） |
|---|---|---|
| `idle` | 待机 | `mood.shown ∈ {idle, sleeping, waking}` |
| `waiting` | 等人：审批、回答 | `pending` 非空，或 `mood.shown == notification` |
| `start` | 进入 Working 的短暂入场相 | `working` 且上一展示态不是 `working`（见 §5） |
| `working` | 有事在做 | `mood.shown ∈ {thinking, working, juggling, sweeping, carrying}` |
| `success` | 刚完成（庆祝） | `mood.shown == attention` 且有 done 证据 |
| `error` | 失败（可粘滞） | `mood.shown == error`，或未查看的失败仍有效 |

`start` 是 `working` 的**入场相**，不是独立业务状态；`success` / `error` 是展示态，不写回 `PetMood`。

### 2.3 第三层：视觉片段（overlay clip）

| clip | 类型 | 用途 | 可叠加 |
|---|---|---|---|
| `none` | — | 不叠加，仅播布局主循环或旧动画 | — |
| `tap` | one-shot | 单击的视觉反馈 | 是 |
| `blink` | one-shot | 待机眨眼 | 是 |
| `clipboardLoop` | loop | Clipboard 布局主循环 | 否（主） |
| `typingScene` | loop | Typing 布局主循环 | 否（主） |
| `successEntry` | one-shot | 成功入场 | 否（主） |
| `errorEntry` | one-shot | 失败入场 | 否（主） |
| `sparkle` | one-shot | 成功粒子 | 是 |
| `idleBreath` | loop | 待机呼吸 | 否（主） |

规则：

1. 主片段（`idleBreath` / `clipboardLoop` / `typingScene` / `successEntry` / `errorEntry`）同一时刻只有一个。
2. 叠加片段（`tap` / `blink` / `sparkle`）不改变 `displayState`，播完回到主片段。
3. `tap` 是临时视觉 overlay，**不是**主业务状态，也不是新增点击业务。
4. `successEntry` 播完只回到静止（`overlayClip = none`，`mood = happy`）；`displayState` 仍由第一层的 `attention` 窗口决定何时结束（默认 5200 ms，`pet_mood.dart:296`）。
5. `errorEntry` 播完同样回到静止（`mood = troubled`）；`displayState = error` 是否继续，只看失败证据是否还在（§4.3），不看片段是否播完。

### 2.4 布局（独立于状态）

| 布局 | 说明 | 锚点要求 |
|---|---|---|
| `standing` | 站立，全身 | 自己的 canvas / anchor / contentBox / hitBox |
| `clipboard` | 持夹板，专注查看 | 同上，**不得复用 standing 的锚点** |
| `typing` | 打字场景 | 同上，**不得复用 standing 的锚点** |

布局是"画什么"，状态是"为什么画"。`working.focus` 选 `clipboard`、`working.active` 选 `typing` 是**视觉约定**，不是业务断言。

---

## 3. `PetPresentationState` 字段

### 3.1 字段表

| 字段 | 类型 | 可空 | 默认 | 用途 | 更新时机 |
|---|---|---|---|---|---|
| `schemaVersion` | int | 否 | `1` | 协议版本；不识别则整块降级 | 每次构造 |
| `displayState` | enum `idle\|waiting\|start\|working\|success\|error` | 否 | `idle` | 第二层展示权威 | 每次重算 |
| `displaySinceMs` | int (epoch ms) | 否 | `0` | 进入当前展示态的时刻；用于 `start` 计时与诊断 | 展示态变化时 |
| `layout` | enum `standing\|clipboard\|typing` | 否 | `standing` | 第三层布局 | 每次重算 |
| `mood` | enum `neutral\|happy\|troubled\|focused\|shy\|sleepy` | 否 | `neutral` | 纯视觉情绪，**不表示任务成败** | 每次重算 |
| `overlayClip` | enum（§2.3） | 否 | `none` | 叠加/主片段 | 片段变化时 |
| `clipToken` | string | 否 | `""` | 一次具体片段的实例标识 | 每次开始/替换/取消片段 |
| `clipStartedAtMs` | int (epoch ms) | 否 | `0` | 片段起点（宿主本地时钟） | 片段开始 |
| `clipDurationMs` | int? | 是 | `null` | one-shot 时长；loop 为 `null` | 片段开始 |
| `loopPhaseMs` | int? | 是 | `null` | 循环片段的可恢复相位 | 宿主附加/恢复 |
| `taskIdentity` | object? | 是 | `null` | `{host, sessionId, rootSessionId, runStartedAtMs}` | 每次重算 |
| `runGeneration` | int | 否 | `0` | 一次任务执行实例（§3.4） | 执行实例变化时 |
| `presentationRevision` | int | 否 | `1` | 展示快照版本（§3.5） | 每次内容变化 |
| `producerId` | string | 否 | `""` | 生产者实例（诊断用，不参与仲裁） | 生产者附加时 |
| `host` | object | 否 | `{hostId:"stage",hostEpoch:0}` | 宿主所有权上下文（§3.6） | 交付给宿主时盖章 |
| `legacyState` | string | 否 | `idle` | 旧 `PetStateName`，供旧渲染器与旧包 | 每次重算 |
| `legacyTier` | int | 否 | `0` | 旧 `tier` | 每次重算 |
| `legacyAnim` | string? | 是 | `null` | 不属于新词汇的状态（`sweeping` / `carrying` / `sleeping` / `waking` / `notification`）的旧动画名 | 每次重算 |
| `flags` | object | 否 | 见下 | `quiet / reduceMotion / foreground / active / canStop` | 每次重算 |
| `bubble` | object? | 是 | `null` | **原样**透传既有气泡结构（`pet_state.dart:248-259`） | 每次重算 |

`bubble` 与 `hosts` 不放进 `presentation` 子对象，继续留在 push 顶层：既有 Kotlin 解析已就位（`OverlayPolicy.kt:176-219`），改位置会破坏兼容。

### 3.2 `flags`

| 键 | 类型 | 语义 | 来源 |
|---|---|---|---|
| `quiet` | bool | 安静模式 | `PetState.quiet` |
| `reduceMotion` | bool | 系统减弱动效 | `PetState.reduceMotion` |
| `foreground` | bool | App 在前台 | `PetState.foreground` |
| `active` | bool | 有事发生或气泡在显示 | `PetState.active` |
| `canStop` | bool | 可"停止当前任务" | `PetState.canStop` |

### 3.3 `taskIdentity`

| 字段 | 说明 |
|---|---|
| `host` | `HostRef.encode()` 的结果，与 `PetTarget.host` 同源（`pet_state.dart:106`） |
| `sessionId` | 顶层会话 id |
| `rootSessionId` | 子代理时为其根会话（`PetRun.root`，`pet_mood.dart:75`） |
| `runStartedAtMs` | 该会话最近一次 `running=true` 的时刻（`PetRun.since`，`pet_mood.dart:79`） |

**不得伪造 `taskId` / `attemptId`。** 仓库中没有这两个概念，协议也不引入。

### 3.4 `runGeneration`（执行实例）

定义：

```text
runGeneration = 0                                  当 taskIdentity == null
              = FNV1a64(host | sessionId | runStartedAtMs)   否则
```

用途：区分"同一会话的第二次执行"。限制见 §4.5。

### 3.5 `presentationRevision`（快照版本）

- 由 Dart 侧 `PetPresentationBridge` 持有，**只在内容变化时自增**（`==` 相等不推、不自增）。
- 作用域是 `producerToken`：换了生产者，计数从 1 重来，原生侧同时清零 `lastAcceptedRevision`。
- 原生比较规则见 §7.4。

### 3.6 `host`（宿主所有权上下文）

| 字段 | 说明 |
|---|---|
| `hostId` | `stage`（App 内 Flutter）/ `overlay`（Android 悬浮窗）。**不是** `OverlayHost`（`NONE/ACCESSIBILITY/APP`）。 |
| `hostEpoch` | 宿主代次：Flutter 侧为 stage 挂载次数，原生侧为 `OverlayWindowOwner.generation`（`OverlayWindowOwner.kt:20`）。 |

一份快照在交付给某个宿主时盖章；`presentationRevision` 不因盖章而变化（它属于内容，不属于宿主）。

---

## 4. `displayState` 的解析规则

### 4.1 顺序（首个命中即返回）

设 `pet = PetState`、`mood = PetMood`、`signals = PetSignals`、`target = pet.target`。

| 序 | 条件 | 结果 |
|---|---|---|
| 1 | `mood.flash?.state == error`（`pet_mood.dart:547`，唯一生产者是 `PetEventKind.failed`） | `error` |
| 2 | `signals.pending` 中存在当前 scope 内的请求 | `waiting` |
| 3 | `stickyFailure(mood, target)` 且 `mood.shown ∈ {idle, sleeping, waking}` | `error` |
| 4 | `mood.shown == notification` | `waiting` |
| 5 | `mood.shown == attention` 且 `attentionEvidence()` | `success` |
| 6 | `mood.shown == attention` 但证据不足 | `working`（`legacyAnim = "attention"`） |
| 7 | `mood.shown ∈ {thinking, working, juggling, sweeping, carrying}` | `working` |
| 8 | 其余（`idle / sleeping / waking`） | `idle` |

`stickyFailure(mood, target) = mood.unseen[target]?.kind == failed`（`pet_mood.dart:430`、`548`）。

### 4.2 为什么 `attention → success` 不是"按名字推断"

在基线代码里，`attention` 的**唯一**生产点是 `flashOf(PetStateName.attention, h.target)`（`pet_mood.dart:570`），而它只在一个 `PetEventKind.done` 经过 `doneHold = 1500ms` 且没有新轮开始后才执行（`pet_mood.dart:558-573`）。因此 `attention` 与"真实完成事件"在基线是一一对应的。

但这条证据是**代码不变量**，不是类型保证。为防回归，协议要求：

1. Phase 2 在 `reducePetMood` 的测试中断言 "`attention` 只能由 `done` 产生"（新增一条守卫测试，不改 reducer 行为）。
2. 可选加固：为 `PetFlash` 增加 `origin`（`done|failed`）。这是对**同一个** reducer 的字段扩展，不是第二套 reducer。
3. 若上述证据不成立（出现第二个生产者）且没有 `origin`，映射必须回退到第 6 条（`working` + `legacyAnim`），**不得显示 Success**。

### 4.3 `error` 的两个层次

| 层次 | 触发 | 结束 | 语义 |
|---|---|---|---|
| 瞬时错误提示 | `flash.state == error` | `autoReturn['error'] = 4800ms`（`pet_mood.dart:304`） | "刚刚出了个错" |
| 粘滞 Error | `unseen[target].kind == failed` | 该会话被查看（`pet_mood.dart:613`）、被新的 done 覆盖（`571`）、或目标消失 | "有一轮真的失败了，还没看" |

规则：

1. 只有 `PetEventKind.failed` 能产生粘滞 Error；`stopped` 不能（`pet_mood.dart:552-555`）。
2. 引擎重启/被中断的失败已被归为 `stopped`（`pet_signals.dart:164-170`），不产生 Error。
3. 粘滞 Error 被 `waiting` 抢占（第 2 条优先级更高），因为审批/回答是可操作事项；`waiting` 结束后若失败仍未查看，Error 恢复。
4. 粘滞 Error 不跨任务：一旦 `mood.shown` 进入 `working`，展示为 `working`，失败记录仍留在 `unseen` 里供"最相关会话"使用，但不压住工作态。
5. 短暂错误提示（4.8s）**不会**自动变成永久错误。

### 4.4 `working` 的四个 phase（保留 thinking / working 的区别）

| phase | 来源 | 布局 | 说明 |
|---|---|---|---|
| `focus` | `mood.shown == thinking` | `clipboard` | 等首 token、推理、重试 |
| `active` | `mood.shown == working`，`tier 1–3` | `typing` | 工具在跑或回复在流 |
| `busy` | `mood.shown == juggling`，`tier = 子代理数` | `typing` | 子代理在跑 |
| `maintenance` | `mood.shown ∈ {sweeping, carrying}` | `standing` | 压缩上下文 / 导入文件，**不是 AI 任务结果** |

`thinking` 不得映射为 `typing`：它是"在等/在想"，视觉上给 `clipboard`（低头看板），不给打字机。`tier` 通过 `legacyTier` 原样保留。

### 4.5 同一会话快速重试的限制（必须写明）

`PetTarget` 只有 `host + sessionId`（`pet_state.dart:100-116`），`PetState` 里没有"第几次执行"。`PetRun.since` 在 `SessionStatusEvent(running: true)` 时更新（`pet_signals.dart:341-351`），因此：

- **有** `running: false → true` 边的重试：`runGeneration` 变化，可识别为新执行。
- **没有**该边（同一轮内的服务端重试、同轮继续追问）：`runGeneration` 不变。

协议结论：`runGeneration` 只保证"能在有边的情况下区分执行实例"，**不承诺**区分同轮内部重试。展示层不得据此推断"这是第几次尝试"，也不得生成 `attemptId`。

### 4.6 `start` 的判定

```text
if displayState == working and previousDisplayState != working:
    displayState = start
    startUntilMs = now + startMs          // 默认 400ms，可由 visual.presentation.startMs 覆盖
```

- `start` 在 `startUntilMs` 到点后自动转 `working`（**只由视觉计时器触发**）。
- 若期间 `waiting` / `error` 到达，立即让位（第一层已经决定了 `mood.shown`）。
- 宿主中途附加时**不补播** `start`：直接显示 `working`。
- `start` 不参与 `presentationRevision` 以外的持久化，也不写入 `PetState`。

---

## 5. 状态转换

图例：**T** = 任务/信号事件触发；**V** = 视觉计时或片段结束触发；**G** = 手势触发；**H** = 宿主事件。

| # | From → To | 触发 | 类型 | 说明 |
|---|---|---|---|---|
| 1 | `idle → start` | 出现 `working` 且上一态非 working | T | 入场相 |
| 2 | `start → working` | `startMs` 到点且仍 working | V | 只改展示 |
| 3 | `start → waiting` | 审批/回答到达 | T | 第一层 `notification` 抢占 |
| 4 | `working → waiting` | `pending` 增加 | T | 气泡/审批逻辑不变 |
| 5 | `waiting → working` | 请求被处理，任务继续 | T | |
| 6 | `working → success` | `done` 经 `doneHold` 后产生 `attention` | T | 唯一 Success 来源 |
| 7 | `working → error` | `failed` 事件 | T | 瞬时 + 粘滞 |
| 8 | `success → idle` | `attention` 窗口结束（第一层 `next` 定时器） | V/T | **不是**片段结束触发 |
| 9 | `error → ErrorCleared → 重算` | `unseen` 被查看/覆盖 | T | 重算结果可能是 idle/working/waiting |
| 10 | `working → tap → working` | 单击识别完成 | G | `tap` 是 overlay，不改 `displayState` |
| 11 | `error → tap → error` | 单击 | G | Error 不因 Tap 清除 |
| 12 | `success → start` | 新任务在庆祝期内开始 | T | 新 `runGeneration`，旧 success 片段失效 |
| 13 | 同一会话快速重试 | `running` 边 + 新 `done` | T | `runGeneration` 可能不变（§4.5） |
| 14 | Host detach → attach | 宿主切换 | H | 不改 `displayState`；loop 恢复相位，one-shot 不补播 |

补充规则：

- **Success 只能由 done 触发**；`attention` 无证据时按 §4.2 回退。
- **粘滞 Error 只能由确认失败触发**；`stopped` / `paused` / `sweeping` 都不行。
- 审批与回答一律 `waiting`，不区分"谁在等"。
- `Typing` 的 `happy` / `troubled` 只是 `mood`，与任务成败无关；不得用 `mood` 反推 `displayState`。

---

## 6. 动画时钟与片段生命周期

### 6.1 两端各自计时

允许 Flutter 与 Kotlin 各跑各的时钟，不要求帧同步。只要求：

1. 同一 `presentationRevision` 下，两端最终显示同一 `displayState / layout / clip / mood`。
2. 同一 `clipToken` 在两端指向同一段素材与同一播放语义（loop / one-shot / 时长）。
3. 过期 one-shot 不得在宿主恢复后补播。

### 6.2 时钟规则

| 片段类型 | 起点 | 结束 | 宿主恢复 |
|---|---|---|---|
| loop（`idleBreath` / `clipboardLoop` / `typingScene`） | `clipStartedAtMs` | 不结束 | 按 `loopPhaseMs` 恢复；缺失则从 0 |
| one-shot（`tap` / `blink` / `successEntry` / `errorEntry` / `sparkle`） | `clipStartedAtMs` | `clipStartedAtMs + clipDurationMs` | **不补播**；直接显示当前主片段 |
| `none` | — | — | — |

### 6.3 `clipToken` 失效规则

- 每次开始、替换、取消一个片段，生成新 `clipToken`（建议 `"<producerId>-<revision>-<clip>"`）。
- 宿主持有的旧 token 回调必须丢弃：Flutter 用 `_generation`/`mounted` 守卫（`pet_sprite.dart:107`），Kotlin 用 `alive(ticket)` + `petTicket` 比对（`PetOverlay.kt:797-801`）。
- 动画回调**不得**调用任何业务写入口（`PetPrefsController` 除外：位置提交见 §8.7）。

### 6.4 与旧动画的关系

- `legacyAnim != null` 时，宿主可以完全走旧路径播 `pack.json` 的 `states[...]` 动画，忽略新片段。
- 新片段的 `anim` 必须引用 `pack.json.animations` 中已存在的动画名（§9.3），因此**帧数据只有一份**，不存在两套 Frame ID。

---

## 7. 消息兼容：`dsh/pet_overlay`

### 7.1 现状

- Dart → Kotlin：`push(PetState.toMap())`（`overlay_channel.dart:286-294`、`pet_state.dart:360-374`）。
- Kotlin 解析：`PetPush.fromMap`，未知键忽略，`state` 不在白名单则回落 `idle`（`OverlayPolicy.kt:174-219`）。
- 生产者所有权：`attachProducer` 返回 token，`ownsProducer(token)` 门控回调与方法调用（`PetOverlay.kt:240-254`、`PetOverlayPlugin.kt:59-84`）。

### 7.2 payload 形状（v1）

```json
{
  "state": "working",
  "tier": 2,
  "active": true,
  "foreground": false,
  "packId": "user-zichuan-duo",
  "size": "medium",
  "quiet": false,
  "reduceMotion": false,
  "canStop": true,
  "target": {"host": "local", "sessionId": "s-1"},
  "bubble": { "...": "既有结构，不变" },
  "hosts": [],
  "presentation": {
    "schemaVersion": 1,
    "displayState": "working",
    "displaySinceMs": 1765500000000,
    "layout": "typing",
    "mood": "focused",
    "overlayClip": "typingScene",
    "clipToken": "dart-7f3a-42-typingScene",
    "clipStartedAtMs": 1765500000000,
    "clipDurationMs": null,
    "loopPhaseMs": 1200,
    "taskIdentity": {"host": "local", "sessionId": "s-1", "rootSessionId": "s-1", "runStartedAtMs": 1765499990000},
    "runGeneration": 1234567890123,
    "presentationRevision": 42,
    "producerId": "dart-7f3a",
    "legacyState": "working",
    "legacyTier": 2,
    "legacyAnim": null,
    "flags": {"quiet": false, "reduceMotion": false, "foreground": false, "active": true, "canStop": true}
  }
}
```

### 7.3 兼容策略

| 场景 | 规则 |
|---|---|
| 旧 Kotlin + 新 Dart | `presentation` 被忽略；`state` 必须仍是旧词汇（`PetPack.STATES`，`PetPack.kt:216-219`），旧端表现不退化 |
| 新 Kotlin + 旧 Dart | 无 `presentation` → 走旧 `state` 路径，行为与今天一致 |
| 新 Kotlin + 新 Dart，`schemaVersion = 1` | 走新路径 |
| `schemaVersion > 1` | 忽略 `presentation`，走旧 `state`，并记 `status.loadStage = "presentation_unsupported"` |
| `presentation` 缺字段 | 按第 3 节默认值补齐；`displayState` 缺失时由 `legacyState` 映射 |
| 字段类型错误 | 该字段取默认值，不整包丢弃 |

**绝对禁止**把 `displayState` 的值写进顶层 `state`：`success` / `waiting` / `start` 不在旧白名单里，旧端会回落 `idle`（`OverlayPolicy.kt:175`），造成"完成时反而站着不动"的回归。

### 7.4 `presentationRevision` 比较

原生侧为每个 `producerToken` 维护 `lastAcceptedRevision`：

```text
on attachProducer:  lastAcceptedRevision = 0
on push:
    if payload has no presentation:        // 旧 Dart
        accept; do not touch lastAcceptedRevision
    else if revision <= lastAcceptedRevision:
        drop (idempotent or stale)
    else:
        lastAcceptedRevision = revision
        accept
```

- 相等：视为重复推送，丢弃（不重启动画）。
- 更小：视为乱序/旧生产者，丢弃。
- 缺 `presentation`：按旧路径接受；一旦接受过带 revision 的包，后续无 revision 的包按 `revision = 0` 处理（等价于更小 → 丢弃），避免旧端消息盖新状态。

### 7.5 生产者重连

| 步骤 | 动作 |
|---|---|
| 1 | 新引擎 `attachProducer` → `producer.attach()` 返回新 token（`OverlayWindowOwner.kt:141`） |
| 2 | `resetProducer()`：清空 `last`、清气泡、停帧、`lastAcceptedRevision = 0`（`PetOverlay.kt:256-273`） |
| 3 | 旧 token 的 `push` / 回调 / 方法调用一律拒绝（`PetOverlayPlugin.kt:79-83` 已有；`push` 分支需补 token 校验，Phase 4） |
| 4 | 新宿主必须等一帧新的权威 `push` 再显示；不得沿用旧 `machine.last` |

---

## 8. 位置模型（与协议同源，供两端共用）

完整迁移与回滚见 `DESKTOP_PET_INTEGRATION_PLAN.md` §5。本节只定义展示层必须遵守的部分。

### 8.1 `PetPosition`

| 字段 | 类型 | 用途 |
|---|---|---|
| `schemaVersion` | int | 结构版本；不认识则走旧逻辑 |
| `surface` | `floating \| perch` | 自由悬浮 / App 内站位 |
| `normalizedCenterX` | double 0–1 | 角色**身体中心**在参考区域内的归一化 x |
| `normalizedCenterY` | double 0–1 | 同上 y；`perch` 下仅记录解析值 |
| `ySource` | `user \| derived` | y 是用户拖出来的，还是布局算出来的 |
| `restWidthDp` / `restHeightDp` | double | 写入时的静止尺寸，用于换尺寸时保持锚点 |
| `displayId` | int | 多显示器 |
| `safeAreaVersion` | string | `<displayId>:<w>x<h>:<l>,<t>,<r>,<b>`，用于判断是否需要重映射 |
| `origin` | enum | `default / pet.position / dockSide+dockY / user-drag / layout-remap`，审计与回滚用 |
| `migrationState` | `none \| pending \| done` | 一次性迁移状态 |
| `updatedAt` | int (epoch ms) | 双宿主最后写入者胜 |

### 8.2 参考区域

- `floating`：显示可用区 `Rect(left=insets.left, top=insets.top, right=screenW-insets.right, bottom=screenH-insets.bottom)`；与 `EdgeSnap.SafeArea` 同定义（`EdgeSnap.kt:6-14`）。
- `perch`：当前站位的可用跨度 `[lo, hi]`（`pet_stage.dart:519-529`），不是整块屏幕。
- 两端在同一 `surface` 上必须用同一参考区域定义；不同 `surface` 的参考区域本来就不同，**不得**互相套公式。

### 8.3 像素换算

```text
centerX = left + normalizedCenterX * usableW
centerY = top  + normalizedCenterY * usableH
clamp:   centerX ∈ [left + w/2, right - w/2]
         centerY ∈ [top + h/2, bottom - h/2]
```

- 只做 `clamp`，不做吸边、不做惯性、不做避让位移。
- 旧 dock 迁移时保留原有 8 dp 边距（`EDGE_DP`，`PetOverlay.kt:100`）；迁移后用户重新拖动可到可用区边缘。
- `normalizedCenterY` 在 `perch` 下由站位线解析得到，`ySource = derived`，用户拖动不改它。

### 8.4 变化重映射

| 变化 | 处理 |
|---|---|
| 旋转 / 窗口尺寸变化 | 用 `normalizedCenter` 重算 px，再 clamp；**不写回**归一化值 |
| 安全区变化 | `safeAreaVersion` 变化 → 重算；不写回 |
| 角色尺寸变化 | 用 `restWidthDp/restHeightDp` 还原旧锚点，再按新尺寸算新中心；不写回 |
| 用户拖动 | 拖动中只更新渲染位置；松手提交并写回 |

### 8.5 动画位移

`hop` / `lift` / `drop` / `walk` 等位移只作用于绘制（`pet_stage.dart:885-891`），不得写 `PetPosition`。

---

## 9. 资源协议

### 9.1 运行时契约放在 `pack.json.visual`

**关键事实**（决定了设计）：

1. `PetLibrary._install` 只写 `pack.json` 与 `pack.json` 点名的 sheet（`pet_library.dart:418-425`），其余 zip 条目丢弃（`pet_library.dart:10-11`、`pet_pack_validator.dart:92-97`）。
2. sheet 名必须扁平、无 `/`、`.png`、≤120 字符（`pet_pack_validator.dart:47-57`）；Kotlin 也拒绝带 `/` 的 sheet 名（`PetPack.kt:235`）。
3. Kotlin 读用户包时只允许目录直属文件（`PetSprites.kt:229-230`）。
4. 两端解析都忽略未知字段，`schema` 必须为 1（`pet_pack.dart:261`、`PetPack.kt:223`）。

**结论：独立 sidecar `pet_visual_manifest.json` 无法随 zip 存活，子目录布局也不被现有加载器接受。** 因此：

- 运行时视觉契约写在 `pack.json` 的可选顶层键 `visual` 中（旧端忽略，旧包不需要）。
- `pet_visual_manifest.json` 作为**构建期**产物留在 `artwork/pets/<角色>/`，记录来源、哈希、派生关系；它不进入 zip，或进入 zip 后被现有导入逻辑丢弃（见 §9.6）。

### 9.2 `visual` 结构（v1）

```json
"visual": {
  "schemaVersion": 1,
  "defaultLayout": "standing",
  "presentation": {"startMs": 400},
  "layouts": {
    "standing": {
      "canvas": {"w": 640, "h": 720},
      "anchor": {"x": 320, "baseline": 712},
      "contentBox": {"x": 158, "y": 152, "w": 324, "h": 560},
      "hitBox":    {"x": 158, "y": 152, "w": 324, "h": 560}
    },
    "clipboard": { "...": "自己的 canvas / anchor / contentBox / hitBox" },
    "typing":    { "...": "自己的 canvas / anchor / contentBox / hitBox" }
  },
  "clips": {
    "idleBreath":    {"layout": "standing",  "anim": "idle_a",    "loop": true},
    "blink":         {"layout": "standing",  "anim": "blink_a",   "loop": false, "ms": 180, "overlay": true},
    "tap":           {"layout": "any",       "anim": "tap_a",     "loop": false, "ms": 600, "overlay": true},
    "clipboardLoop": {"layout": "clipboard", "anim": "clip_idle", "loop": true},
    "typingScene":   {"layout": "typing",    "anim": "type_idle", "loop": true},
    "successEntry":  {"layout": "standing",  "anim": "happy_in",  "loop": false, "ms": 1200},
    "errorEntry":    {"layout": "standing",  "anim": "sad_in",    "loop": false, "ms": 800},
    "sparkle":       {"layout": "standing",  "anim": "sparkle",   "loop": false, "ms": 900, "overlay": true}
  },
  "expressions": {
    "neutral": "expr_neutral", "happy": "expr_happy", "troubled": "expr_troubled",
    "focused": "expr_focused", "shy": "expr_shy", "sleepy": "expr_sleepy"
  },
  "stateMapping": {
    "idle":    {"layout": "standing",  "clip": "idleBreath", "mood": "neutral"},
    "waiting": {"layout": "standing",  "clip": "idleBreath", "mood": "neutral", "legacyAnim": "notification"},
    "start":   {"layout": "standing",  "clip": "idleBreath", "mood": "focused"},
    "working": {
      "default": {"layout": "typing",    "clip": "typingScene",   "mood": "focused"},
      "focus":   {"layout": "clipboard", "clip": "clipboardLoop", "mood": "focused"},
      "busy":    {"layout": "typing",    "clip": "typingScene",   "mood": "focused"},
      "maintenance": {"layout": "standing", "clip": null, "mood": "neutral", "legacyAnim": "sweeping"}
    },
    "success": {"layout": "standing", "clip": "successEntry", "mood": "happy",    "afterClip": "none"},
    "error":   {"layout": "standing", "clip": "errorEntry",   "mood": "troubled", "afterClip": "none"}
  }
}
```

约束：

1. `clips[*].anim` 必须是 `pack.json.animations` 里已存在的名字，且该动画的 `box` 落在对应布局的 canvas 内。
2. `stateMapping` 的 `layout` 必须等于所引用 clip 的 `layout`，或该 clip 的 `layout == "any"`。
3. `expressions` 的值同样是 `animations` 的名字；缺失时用 `neutral`，再缺失则忽略表情。
4. `visual` 整体必须 ≤ `petJsonCap`（256 KB，`pet_pack_rules.g.dart:3`）；超限视为非法包。
5. `schemaVersion` 只增不改；v1 的解释由两端各自实现且默认值必须一致（§9.4）。

### 9.3 帧数据的唯一来源

`clips[*].anim` 指向 `pack.json.animations`，其 `sheet / frameW / frameH / cols / frames / box` 完全沿用现有定义（`docs/design/pets.md §3.2`）。因此：

- 不存在第二套 Frame ID。
- 不存在"两端各自硬编码帧表"。
- Phase 0 只需产出动画名与布局矩形，不需要重写图集。

### 9.4 两端默认值（必须一致）

| 缺失项 | 默认 |
|---|---|
| `visual` | 视为无 → 旧渲染器 |
| `schemaVersion` 缺失 | `1`（但记一条 `visual_schema_missing`） |
| `defaultLayout` | `standing` |
| `layouts.standing` 缺失 | 视为非法（必需），报 `missing_required_asset` |
| `layouts.clipboard/typing` | 缺失 → 该布局不可用；映射到它的状态回退 `standing` |
| `clips.idleBreath` 缺失 | 非法，报 `missing_required_asset` |
| 其他 clip 缺失 | 该片段为 `none`，不报错 |
| `expressions` 缺失 | `neutral` 不变 |
| `presentation.startMs` | `400` |
| 数值非法（NaN/负/超 canvas） | 取默认并记 `visual_invalid_value` |

### 9.5 资源文件约束（沿用现有硬限制）

| 约束 | 值 | 来源 |
|---|---|---|
| 文件名 | 扁平、无 `/` `\`、`.png`、≤120 字符 | `pet_pack_validator.dart:47-57` |
| 单 sheet | ≤ 8 MB，边长 ≤ 4096 | `pet_pack_rules.g.dart:4,7` |
| sheet 数 | ≤ 64 | `:5` |
| 总 sheet | ≤ 48 MB | `:6` |
| 解码后单张 | ≤ 16 MB | `:8` |
| `pack.json` | ≤ 256 KB | `:3` |
| ZIP 条目 | ≤ 256 | `:12` |

命名建议：`<layout>_<clip>_<n>.png`（如 `standing_idle_0.png`、`typing_type_0.png`），保持扁平。

### 9.6 独立 manifest 的定位

`artwork/pets/<角色>/pet_visual_manifest.json`（构建期，**不进 APK、不进 zip**）字段：

| 字段 | 说明 |
|---|---|
| `schemaVersion` | 构建期清单版本 |
| `packId` | 目标包 id |
| `resourceId` | 资源唯一名（如 `zichuan-duo/standing/idle/0`） |
| `originalPath` | 原始素材相对路径（只读） |
| `sha256` | 该资源内容的哈希 |
| `width` / `height` | 像素尺寸 |
| `alpha` | 是否含透明通道（true 表示已做真透明检查） |
| `sourceOffset` | 在原始联系表中的裁切偏移 |
| `derivedFrom` | 派生自哪个 `resourceId` |
| `frameId` | 帧序号（与 `pack.json` 的 `frames[].i` 对齐） |
| `animationMapping` | 该帧进入哪个动画名 |
| `expressionPreset` | 表情预设名（可空） |
| `fx` | 特效归类（可空） |

它的作用是**可追溯**与**构建校验**，不是运行时契约。若产品坚持要 `pet_visual_manifest.json` 随包分发，最小改动是给 `PetLibrary` 的保留名单加一个文件名——这会改动冻结模块，**本阶段不做**，列入风险 `R-14`。

### 9.7 加载与缓存（两端独立）

| 项 | Flutter `PetSheets` | Kotlin `PetSprites` |
|---|---|---|
| 缓存键 | `packId/layout/sheet`（现为 `packId/sheet`，`pet_sheets.dart:31`） | `layout/sheet`（现为 `sheet`，`PetSprites.kt:52`） |
| 常驻 | 当前可见布局的主片段 sheet 固定（`pin`，`:79`） | 当前布局的主片段常驻（`resident`，`:57`） |
| 容量 | LRU 3 张（`:25`） | LRU 16 MB（`:237`） |
| 不可见 | 暂停解码与播放（`PetSprite.paused`，`pet_sprite.dart:82`） | 停帧（`stopLoop`，`PetOverlay.kt:790`） |
| 释放 | 切布局后旧布局不再引用即淘汰；`forget(packId)` 全清（`:123`） | `release()` 清 LRU（`:90`） |
| 包更新 | `forget` + `reloadPack`（`overlay_channel.dart:299`） | `reloadPack` 重读（`PetOverlay.kt:292`） |

**两端缓存是各自独立的位图缓存，不是共享内存。** 不得在文档或实现中称其为"共享缓存"。

---

## 10. 降级与错误处理

| 场景 | 行为 | 用户可见 | 状态字段 |
|---|---|---|---|
| `visual` 不存在 | 走旧渲染器（`pack.json.states`） | 无变化 | `renderer = legacy` |
| `visual.schemaVersion` 未知 | 走旧渲染器 | 无变化 | `loadStage = presentation_unsupported` |
| 单个可选 clip 缺失 | 该片段为 `none` | 无变化 | `presentation_warnings += clip_missing:<id>` |
| 必需素材缺失（standing/idleBreath） | **不显示空白桌宠**：保留上一帧；无上一帧则隐藏并在设置页说明 | 「这只宠物的素材不完整」 | `errorCode = asset_missing` |
| 图集解码失败 | 重试一次；仍失败 → 回退旧动画；再失败 → 隐藏并报错 | 同上 | `errorCode = sheet_decode_failed` |
| `layout` 缺失（如 typing） | 回退 `standing` | 无变化 | `presentation_warnings += layout_missing:typing` |
| MethodChannel 延迟 | 保持当前帧，等下一 revision | 无变化 | — |
| 乱序 / 旧 revision | 丢弃 | 无变化 | — |
| Producer 重连 | 等新 push；旧 token 丢弃 | 短暂空白可接受 | `producer = attached` |
| Host detach | 停帧，不清业务状态 | 窗口消失 | — |
| Activity/Service 重建 | 重读位置 + 等新 push；one-shot 不补播 | 无变化 | `hostEpoch++` |

原则：**宁可少播一段动画，也不显示错误的成功/失败，也不显示空白宠物。**

---

## 11. 版本与兼容矩阵

| Dart | Kotlin | `visual` | 结果 |
|---|---|---|---|
| 旧 | 旧 | 无 | 基线行为 |
| 新 | 旧 | 有 | Kotlin 忽略 `presentation` 与 `visual`，按 `state` 播旧动画；新布局不可见 |
| 旧 | 新 | 有 | Kotlin 无 `presentation` → 旧路径；`visual` 仅用于新包的布局尺寸，不影响旧状态 |
| 新 | 新 | 有 | 完整协议 |
| 新 | 新 | 无 | 旧渲染路径，新角色退化为"只有 pack.json 的普通宠物" |

---

## 12. 测试锚点（供 Roadmap 引用）

> 本表用 `T-V*` 编号标识**协议条目**；`DESKTOP_PET_IMPLEMENTATION_ROADMAP.md` Phase 2 的 `T1–T13` 是**执行套件**编号。两者是追溯关系，不重复计数（如 `T-V1` 对应 `T10`）。

| 编号 | 测试 | 层级 |
|---|---|---|
| T-V1 | `attention` 唯一生产者守卫 | Dart 单测 |
| T-V2 | §4.1 八条规则的优先级表 | Dart 单测 |
| T-V3 | 粘滞 Error 的清除条件（查看/覆盖/新任务） | Dart 单测 |
| T-V4 | `start` 只由计时结束，不被片段结束改变 | Dart 单测 |
| T-V5 | revision 相等/更小/缺失的丢弃规则 | Kotlin JVM |
| T-V6 | producer 重连后旧 token 的 push 被拒 | Kotlin JVM |
| T-V7 | 三种布局的 anchor/contentBox/hitBox 独立 | Flutter golden + Kotlin JVM |
| T-V8 | loop 恢复相位、one-shot 不补播 | 两端各一 |
| T-V9 | 必需素材缺失不显示空白 | Flutter widget + Kotlin JVM |
| T-V10 | 旧包无 `visual` 时行为不变 | 回归套件 |

---

## 13. 变更记录

| 日期 | 版本 | 变更 |
|---|---|---|
| Phase -1 | v1 | 首版：三层模型、6 展示态、3 布局、9 片段、位置模型、消息兼容、资源契约、降级矩阵 |
