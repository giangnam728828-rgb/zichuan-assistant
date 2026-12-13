# E3 设计说明：动画片段生命周期与 clipToken 闭环

**状态：** 设计待审。**本轮不写实现代码。**
**范围：** `PetPlayer`（`FrameClock.kt`）、`PetOverlay` 帧循环、`PetOverlayPlugin` 反向通道、`pet_presentation_controller.dart`
**依据：** `DESKTOP_PET_ENGINEERING_SCOPE.md` §E3；06 号方案 §5.3
**禁令：** 不把 600 ms 定时器改名或包装成"播放结束"。结束必须由实际播放生命周期产生。

---

## 0. 起点：现有播放器没有"结束"这个概念

`PetPlayer`（`FrameClock.kt`）当前的能力边界：

```kotlin
fun setState(primary: PetAnimation, calmPool: List<PetIdleItem>?, bonus: PetBonus?, now: Long)
fun react(anim: PetAnimation, loop: Boolean, now: Long)
fun endReaction()
fun frame(now: Long): Frame?
```

三个事实决定了设计方向：

1. **`frame()` 在 one-shot 结束时静默丢弃**：
   ```kotlin
   reaction?.let { r ->
       val e = now - reactionStart
       if (reactionLoops || e < r.totalMs) { ... return ... }
       reaction = null          // ← 结束在这里发生，没有任何外部可见信号
   }
   ```
2. **主状态动画永不自然结束**：非 calm 分支设 `playUntil = Long.MAX_VALUE`，`primary` 只会被下一次 `setState` 替换。所以 `success` / `error` 的"结束"是业务状态变化，不是帧播完。
3. **没有任何 token 字段**，`Frame` 只有 `(anim, index, nextInMs)`。

因此 E3 不是"给现有回调加个参数"，而是**给播放器补一个它从来没有过的输出通道**。

---

## 1. clipToken：唯一性、生成者、所有权

### 1.1 定义

| 项 | 决定 |
|---|---|
| 生成者 | **Dart** `ClipTokenSequence.next()`（已存在于 `pet_presentation.dart`） |
| 格式 | `"<producerId>-<revision>-<clipName>-<n>"`，`n` 单调递增 |
| 唯一性来源 | 同 producer 内由 `n` 保证；跨 producer 由 `producerId` 前缀保证 |
| 所有权 | Dart 生成、Dart 判定；**原生只存储与回传，不生成、不比较大小、不推断新旧** |
| 生存期 | 从 Dart 决定播这个片段起，到该片段结束/被替换/被取消 |

### 1.2 为什么原生不能自己生成

原生不知道 `overlayClip` 对应的是哪次展示决策。同一个 `tap` 动画可能来自两次不同的 Tap，间隔 200 ms。若由原生按 `anim.name + now` 生成，两次会得到不同的 token，但 Dart 无法把它们与自己的展示状态对应起来。

**原生只做一件事：把收到的字符串原样带着走，结束时原样吐回来。**

---

## 2. PetPlayer 如何绑定当前播放实例

### 2.1 新增字段（共 2 个）

```kotlin
private var clipToken: String? = null       // 主状态片段
private var reactionToken: String? = null   // 叠加片段（tap / success / error / sparkle）
```

**为什么是两个而不是一个**：主状态和 react 可以同时存在（拖拽时 idle 仍在底下，drag 姿势叠在上面）。用同一个字段会在 `endReaction()` 时把主状态的 token 也清掉。

### 2.2 绑定规则

```kotlin
fun setState(primary: PetAnimation, calmPool: List<PetIdleItem>?, bonus: PetBonus?, now: Long, token: String? = null) {
    if (token != clipToken) {
        // A different instance: the old one stops existing here, not later.
        playStart = now
        playUntil = Long.MAX_VALUE
    }
    clipToken = token
    ...
}

fun react(anim: PetAnimation, loop: Boolean, now: Long, token: String? = null) {
    reaction = anim
    reactionStart = now
    reactionLoops = loop
    reactionToken = token      // replaces whatever was there; the old instance is gone
}
```

**关键点**：`react()` 一旦被调用，旧 `reactionToken` 立即被覆盖。不存在"两个 reaction 同时有效"的状态。

`token == null` 是合法值，表示**旧包路径**（见 §7）。

---

## 3. 正常播放结束时如何通知 Controller

### 3.1 让 `frame()` 把结束作为返回值带出来

```kotlin
data class Frame(
    val anim: PetAnimation,
    val index: Int,
    val nextInMs: Long?,
    /** Non-null on the single frame where a clip finished or was cancelled. */
    val ended: ClipEnd? = null,
)

data class ClipEnd(val token: String, val reason: ClipEndReason)

enum class ClipEndReason { NATURAL, CANCELLED }
```

`frame()` 在原来 `reaction = null` 的位置改为：

```kotlin
val token = reactionToken
reaction = null
reactionToken = null
... return Frame(prevAnim, prevIndex, null, token?.let { ClipEnd(it, NATURAL) })
```

### 3.2 为什么用返回值而不是 listener

| 方案 | 可测性 | 副作用 | 判定 |
|---|---|---|---|
| `frame()` 返回 `ended` | 纯 JVM 测试直接断言返回值 | 无（已有状态推进不变） | **采用** |
| 构造器注入 `(ClipEnd) -> Unit` | 测试要 mock/收集，且回调在 `frame()` 内部触发，顺序难断言 | 查询函数里藏回调 | 拒绝 |
| 全局 event bus | 测试要清理订阅，宿主切换易漏 | 隐式依赖 | 拒绝 |

`frame()` 本来就是"时间 → 画面"的函数，结束是这次查询结果的一部分，不是外部通知。

### 3.3 上报链路

```
PetOverlay 帧循环
  → val f = player.frame(now)
  → if (f.ended != null) plugin.reportClipEnd(f.ended, runGeneration)

PetOverlayPlugin
  → channel.invokeMethod("onClipDone", {clipToken, runGeneration, reason})

Dart PetOverlayChannel
  → _listen() 分发 "onClipDone"
  → controller.endClip(token, reason, runGeneration)
```

`PetOverlayChannel` 已具备反向 method 通道（`_listen()` + `setActionHandler`），**复用同一条 `dsh/pet_overlay`，不新建 channel**。

### 3.4 只报 reaction，不报主状态

主状态动画（`primary`）的 `playUntil = MAX_VALUE`，永不自然结束。这是**刻意的**：

- `success` 何时结束，由业务状态从 `success` 迁走决定（Adapter 的 `displaySinceMs` 窗口），不由帧数决定。
- `error` 的持续由 `unseen[failed]` 决定（R06），**绝不允许**动画结束把它清掉。

所以 `ended` 只可能来自 `reaction` 或 calm pool item（后者不带 token，见 §7）。

---

## 4. 取消、切换、宿主切换、销毁

| 场景 | 原生动作 | 是否产生 `ClipEnd` | 理由 |
|---|---|---|---|
| 用户再次 Tap | `react(newAnim, token: B)` | 否（A 被静默替换） | Dart 已生成 B，A 的展示价值已结束；上报 A 会让 Dart 误以为"上一片段正常播完" |
| 主动取消（拖拽打断 Tap） | `endReaction()` → 返回 `ClipEnd(A, CANCELLED)?` | **是，但由调用方决定是否上报** | 取消是事实，Dart 需要清理 overlay 视觉 |
| 切换状态（working → idle） | `setState(..., token: C)` | 否 | 主状态迁移由 Dart 驱动，Dart 已经知道 |
| 切换宿主（App ↔ Overlay） | `PetPlayer` 随窗口销毁 | **否** | 新宿主必须重新接收快照（§5.3），补播是被禁止的 |
| Overlay 销毁 / Service 重建 | 同上 | 否 | 同上 |
| `still`（系统关闭动画） | `frame()` 返回首帧，不推进 | 不自然结束 | 没有播放就没有结束；Dart 侧靠各自超时兜底 |

**`endReaction()` 的签名变更**：

```kotlin
// before
fun endReaction()
// after
fun endReaction(): ClipEnd?     // null when nothing was playing or the clip had no token
```

调用方（`PetOverlay` 的取消路径）拿到非空值时**才**上报，避免旧包产生噪音。

---

## 5. 旧实例的延迟回调如何防止结束新实例

三层，缺一不可。

### 5.1 原生：token 快照在事件生成时冻结

`ClipEnd.token` 是**结束发生那一刻**从 `reactionToken` 读出的值，随即字段置空。不存在"结束时再读当前 token"的窗口——那次读取已经被冻结在事件对象里。

### 5.2 Dart：`runGeneration` 先于 `clipToken`

```dart
void endClip(String token, ClipEndReason reason, int runGeneration) {
  if (runGeneration != state.runGeneration) return;   // 旧任务的回调，整条丢弃
  if (!ClipTokenSequence.accepts(state.clipToken, token)) return;  // 旧片段
  ...
}
```

**顺序不可交换**：`runGeneration` 不同时，说明这是上一个任务执行实例的残留，连比较 token 都没有意义。

### 5.3 宿主：producer 交给现有门控

`onClipDone` 是原生→Dart，方向与 `push` 相反，因此 `PresentationGate` 不适用。防护靠两点：

1. Old Engine 的 `MethodChannel` 已随 Engine detach 销毁，回调没有接收方。
2. 新宿主 attach 后，Dart 侧 `pet_overlay_bridge` 会重置 `_last` 并等待完整快照（现有逻辑）。任何在快照到达前抵达的 `onClipDone` 都因 `runGeneration` 不匹配被丢。

---

## 6. runGeneration 与 clipToken 的职责边界

| 维度 | `runGeneration` | `clipToken` |
|---|---|---|
| 回答的问题 | "这是同一次任务执行吗" | "这是同一个动画片段吗" |
| 生成者 | Dart Adapter（`hash(host\|session\|runStartedAt)`） | Dart `ClipTokenSequence` |
| 变化时机 | 观察到新的 `running` 边 | 每次开始/替换/取消片段 |
| 典型寿命 | 秒 ~ 分钟 | 100 ms ~ 3 s |
| 原生是否理解 | **不理解**，只回传 | **不理解**，只回传 |
| 能防住 | 旧任务的业务语义回调 | 旧片段的视觉回调 |
| 防不住 | 同会话无间隙重试（R04 已知限制） | 跨任务（需 runGeneration 先拦） |

**判定顺序固定为 `runGeneration` → `clipToken`。** 两者都通过，回调才生效。

---

## 7. 旧 `PetAnimation` 路径如何保持兼容

### 7.1 分流点在 `retarget()` 与 `react()`

| 包类型 | `setState` token | `react` token | `frame().ended` |
|---|---|---|---|
| 无 `visual`（旧包） | `null` | `null` | **永远 `null`** |
| 有 `visual`（新包） | 真实 token | 真实 token | 结束时非空 |

`ClipEnd` 只在 `token != null` 时构造：

```kotlin
val token = reactionToken
...
val ended = token?.let { ClipEnd(it, NATURAL) }
```

旧包的 `reaction` 结束时 `token == null`，`ended` 为 null，**行为与今天完全一致**：不上报、不改变任何状态。

### 7.2 calm pool 不分配 token

`IdleRhythm` 挑的待机动作是原生自发的（每 8–15 s），Dart 从未要求播它。给它 token 会让 Dart 收到一堆与展示状态无关的 `onClipDone`。**保持无 token。**

### 7.3 旧包的 `payload` 不变

`push` 的旧字段（`state`、`tier`、`active`…）语义不动。新增的 `presentation.clipToken` 是可选的；缺省时原生按旧路径处理。

---

## 8. 测试矩阵

### 8.1 原生（纯 JVM，不需要设备）

| # | 场景 | 断言 |
|---|---|---|
| N1 | `react(loop=false, token=A)`，推到 `totalMs` | 恰有一帧 `ended = ClipEnd(A, NATURAL)` |
| N2 | 结束后继续 `frame()` | `ended` 恒为 null（不重复） |
| N3 | `react(A)` → `endReaction()` | 返回 `ClipEnd(A, CANCELLED)`（若有 token） |
| N4 | `react(A)` 中途 `react(B)` | 之后永远不出现 A；B 结束时只报 B |
| N5 | 取消与自然结束竞争：在 `totalMs - 1` 处取消 | 只出一个事件，且是 CANCELLED |
| N6 | `react(loop=true, token=A)`，推进 10 个周期 | `ended` 恒为 null（循环不算结束） |
| N7 | `react(token=null)`（旧包） | `ended` 恒为 null |
| N8 | `still = true` | 不推进，不产生 `ended` |
| N9 | `setState` 换主状态 | 不产生 `ended`（主状态不结束） |

### 8.2 Dart

| # | 场景 | 断言 |
|---|---|---|
| D1 | `endClip(旧token)` | 无操作；`clipToken` 不变 |
| D2 | `endClip(当前token)` | 视觉字段更新；`PetState` 引用不变 |
| D3 | `endClip(runGeneration=旧)` | 整条丢弃，即使 token 是当前的 |
| D4 | loop 片段的 `onClipDone` | 被 `ClipTokenSequence` 拒绝（loop 不该发） |
| D5 | 同一 token 连发两次 `onClipDone` | 第二次被拒（`accepts` 取反后置空） |

### 8.3 跨端

| # | 场景 | 断言 |
|---|---|---|
| X1 | 原生 `ended` 序列 → Dart handler | 只有与当前 token 匹配的那条生效 |
| X2 | 旧包全链路 | Dart 收不到任何 `onClipDone` |

---

## 9. 明确不做的事

1. **不改 `FrameClock.frameAt/nextBoundary/nextChange` 的算法**。它们是纯时间函数，与 token 无关。
2. **不改 `PetPlayer` 的 calm/bonus/still 行为**。只在 `setState`/`react` 加一个可选参数。
3. **不新增 channel**。复用 `dsh/pet_overlay`。
4. **不让主状态 one-shot 化**。`success`/`error` 的结束仍由业务状态决定。
5. **不用定时器推断结束**。Dart 侧 600 ms `_tapTimer` 保持现状，仅作"通知丢失"兜底，且**不产生** `NATURAL` 语义——它只会调用 `endClip` 且带 `reason: timeout`，与真实结束区分开。
6. **不改 `OverlayMachine` 的状态转移**。

---

## 10. 与 600 ms 定时器的关系（重点澄清）

当前 `pet_presentation_controller.dart`：

```dart
_tapTimer = Timer(const Duration(milliseconds: 600), () { ... });
```

它是**Dart 单方面猜的时长**。它不知道：

- 原生是否真的开始播（可能窗口被遮挡、`still` 开启、状态在这一帧被替换）
- 实际播放起点（`react()` 调用时刻 vs Dart 发消息时刻，中间有 IPC 延迟）
- 是否被 `bonus` 替换

**因此它不能是 `NATURAL` 的来源。** 改造后：

| 来源 | 语义 | 用途 |
|---|---|---|
| 原生 `onClipDone(reason=NATURAL)` | 真实播放到末帧 | 正常清理 |
| 原生 `onClipDone(reason=CANCELLED)` | 被替换/取消 | 清理并标记 |
| Dart 600 ms timer | `reason=TIMEOUT` | **仅**在长时间收不到原生事件时兜底（例如旧版本原生不带 token） |

三者用同一个 `reason` 枚举区分，**不合并语义**。

---

## 11. 落地顺序（获批后）

1. `PetPlayer` 加 `clipToken` / `reactionToken` / `Frame.ended` / `endReaction(): ClipEnd?` —— 纯 JVM 可测，先做，跑 N1–N9。
2. `PetOverlay` 帧循环转发 `ended`；`PetOverlayPlugin` 加 `onClipDone` 方法。
3. Dart `overlay_channel` 分发 + `controller.endClip` 校验；跑 D1–D5。
4. 全链路 X1/X2。

每步独立提交、独立测试，任一步红灯即停。

---

## 12. 待审问题（需要你拍板）

| # | 问题 | 建议 |
|---|---|---|
| Q1 | `onClipDone` 是否需要携带 `presentationRevision`？ | **不需要**。revision 管快照新旧，片段结束是事件不是快照；带 `runGeneration` + `clipToken` 已足够 |
| Q2 | `CANCELLED` 是否要上报给 Dart？ | **要**，否则 Tap 被拖拽打断时 Dart 的 overlay 状态会挂住 |
| Q3 | 旧包 `react()` 在 `endReaction()` 时是否返回 null？ | **是**。返回 null 让调用方零改动，行为与今天一致 |
| Q4 | `Frame.ended` 是否允许同时有两个（主 + 叠加）？ | **不允许**。主状态永不自然结束，只有 reaction 会，单值足够 |

以上四项确认后即可进入实现。

---

## 13. 边界声明

> 本文只是设计。**`FrameClock.kt`、`PetOverlay.kt`、`PetOverlayPlugin.kt`、`pet_presentation_controller.dart` 一行未改。**
> 未启动 Phase 0 / Phase 1，未接入正式素材，未合并到 `ui-chuan-shui`。
