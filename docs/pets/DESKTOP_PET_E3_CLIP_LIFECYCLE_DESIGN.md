# E3 设计说明：原生动画生命周期与 clipToken 闭环（v3-final）

**状态：** **v3-final / 已冻结**（2026-12-13）。协议与边界以本文为准，实施期间不得再引入第二套协议。
**收尾修订：** 2026-12-14（R1–R6）：同步七条件校验、20 次总尝试口径、base 帧重试/恢复、SheetRequestGate、DragReactionSequence、ClipChannelSender 与测试基线；**协议不变**。
**S8 状态修订：** 2026-12-16（`feat/pet-integration-prep`）：Dart Stage4（S3–S8）已实现并接入，Native `requestClip` / Broker / `OverlayClipRuntime` 真实链路已建立；S8 补齐 Native 六键 status 快照与 tokenized 时钟语义。**E3 全链路仍未关闭**：真机/设备级验证未完成，新 Presentation/Renderer 未接入。
**范围：** `PetPlayer`（`FrameClock.kt`）、`PetOverlay` 帧循环、`PetOverlayPlugin` 反向通道、纯 Kotlin 协调器与事件转发组件。
**依据：** `DESKTOP_PET_ENGINEERING_SCOPE.md` §E3；06 号方案 §5.3；E3 实施前定向证据审计（2026-12-13）。
**禁令：** 不把 600 ms 定时器改名或包装成"播放结束"。结束必须由实际播放生命周期产生。

> **交付范围拆分（历史裁决 + S8 现状修订）**
>
> - **E3-Native**：阶段 1–3 已完成（播放器身份、末帧确认、协调器、事件转发）；S6–S8 继续接入 Native Broker、`requestClip`、`onClipRequestSettled`、windowEpoch 与六键 status 快照。
> - **E3-Dart（S3–S8）**：历史裁决中的“阶段 4 挂起、相关符号不存在”已过期。当前工作分支 `feat/pet-integration-prep` 已存在并接线：`clip_identity.dart`、`run_generation.dart`、`clip_done.dart`、`clip_protocol.dart`、`overlay_channel.dart`、`overlay_clip_runtime.dart`、`overlay_clip_binding.dart`、`pet_overlay_bridge.dart`。
> - **仍未接入**：新 `PetPresentationController` / 新 Presentation 状态机 / 新 Renderer 仍不在当前基线；Dart Overlay Clip 运行时只负责授权与现有 overlay 生命周期，不等于新展示层完成。
>
> **E3-Native 完成 ≠ E3 全链路完成。** 真机/双 Engine/真实 Companion 与 Android instrumentation 未验证前，不得宣布 E3 全链路或 Phase 2/4 完成。

---

## 0. 最终实施裁决

| 编号 | 裁决 | 含义 |
|---|---|---|
| **B1-a** | 只建立机制，token 可空 | 原生不生成 token；本轮不新增任何生产调用的事件 |
| **B2-a** | 原生阶段 1–3 先做（历史裁决）；S3–S8 已补 Dart Clip 运行时并按阶段验收 | 原“Dart 阶段挂起”已被后续 S3–S8 实施取代；新 Presentation/Renderer 仍未接入 |
| **B3** | 无 token 的旧路径完全保持原有时序 | 以"是否存在有效 ActiveClip"分流，不以 `visual` 是否存在分流 |

本轮**不是** P1–P7 整体移植，**不是**新桌宠视觉接线，**不修改** 06 号方案的阶段顺序。

**本轮实际目标：** 在不改变现有用户可见行为、不创建新 Dart 展示层的前提下，建立一套能够准确识别动画实例、检测播放完成、确认实际末帧显示、处理取消、保护旧回调，并可被 JVM 测试覆盖的原生生命周期机制。

---

## 1. 身份模型：`ActiveClip`

### 1.1 定义

```kotlin
class ActiveClip private constructor(
    val clipToken: String,
    val runGeneration: Long,
) {
    companion object {
        fun isValidToken(token: String?): Boolean = !token.isNullOrBlank()

        fun of(clipToken: String?, runGeneration: Long): ActiveClip? =
            if (!isValidToken(clipToken) || runGeneration <= 0L) null
            else ActiveClip(clipToken!!, runGeneration)
    }
}
```

| 规则 | 决定 |
|---|---|
| 生成者 | **Dart**（未来正式展示层） |
| 原生职责 | 只保存、比较、原样回传 |
| token 非空白 | null、空串、纯空白（空格/Tab/换行/CRLF/NBSP）一律视为无身份；有效值原样保留，不 trim、不 lowercase、不做 Unicode 归一化 |
| generation | 必须是整数类型（`Byte`/`Short`/`Int`/`Long`）且 `> 0`；拒绝 `Float`/`Double`（含 `7.0`、`3.5`、NaN、±Infinity）、`BigInteger`、`String`、`Boolean`、null、0 与负数；`Long.MAX_VALUE` 可接受 |
| 创建失败 | 返回 null，走无身份兼容路径；不抛异常、不降级成随机值 |
| 身份比较 | `clipToken` 与 `runGeneration` **同时相等**才算同一实例 |
| 禁止 | 原生生成 token；用时间戳、随机数、动画名伪造身份；比较 token 大小推断新旧 |

### 1.2 为什么不是 `reactionToken` 字符串

旧稿（v2）在主状态和 reaction 上各放一个 `String?`。这有三个问题：

1. 把"哪个动画实例"压缩成一个字符串，generation 变化无法表达；
2. 主状态本来就不产生结束事件，主状态 token 没有任何消费者；
3. 字符串比较无法区分"同一 token、不同运行代次"。

v3 只保留 **reaction 上的 `ActiveClip?`**。主状态不带身份。

---

## 2. 主状态与 reaction 分离

| 对象 | 是否参与自然结束 | 身份 | 原因 |
|---|---|---|---|
| 主状态 `primary`（含 bonus、calm pool） | **否** | 无 | `playUntil = Long.MAX_VALUE`，只被下一次 `setState` 替换；Success / Error 的结束是业务状态变化 |
| reaction（tap / drag / poke） | **是**（仅 one-shot 且带身份） | `ActiveClip?` | 有明确 `totalMs`，可确认末帧 |

因此：

- `PetPlayer.setState()` **保持现有签名与语义**，不增加 token 参数。
- `PetPlayer.react()` 增加可选 `clip: ActiveClip? = null`。
- 只有带有效身份的 one-shot reaction 进入 pending / confirm 生命周期。
- `endReaction()` 可以返回取消事件，**由调用方决定是否发送**。
- 动画末帧回调**不得**改变任务状态（`PetState` / `PetMood` / `PetSignals` 全部不触碰）。

---

## 3. 外部事件协议（冻结）

统一使用现有 MethodChannel：`dsh/pet_overlay`。

**方法：** `onClipDone`

**载荷：**

```json
{
  "clipToken": "non-empty-string",
  "runGeneration": 123,
  "reason": "natural"
}
```

| 字段 | 约束 |
|---|---|
| `clipToken` | 非空白字符串（`isNullOrBlank()` 拒绝）；原值不改写 |
| `runGeneration` | 正整数（`Long`；`ClipEventForwarder.validate` 只接受 `Byte`/`Short`/`Int`/`Long`，拒绝浮点、NaN/Infinity、String、Boolean、BigInteger；不使用 `Number.toLong()` 兜底） |
| `reason` | 仅 `natural` / `cancelled` |
| 键集合 | 恰好 `clipToken`、`runGeneration`、`reason` 三键；多余键按 `shape` 丢弃 |

**不合法事件整体丢弃**，不发送半成品。

明确禁止：

- 不发送 `TIMEOUT`（未来只由 Dart 本地定时器产生）；
- 不发送 `presentationRevision`（它管快照新旧，不管片段结束）；
- 不增加第二条 MethodChannel；
- `producerToken` 继续只属于原生插件，不能放进业务事件替代 `clipToken`；
- 不使用 revision 代替 token，也不增加重复的 revision 校验。

---

## 4. 两套时序（分流条件 = 是否存在有效 `ActiveClip`）

### 4.1 tokenized one-shot（新路径）

| 时刻 | `frame()` 返回 | 副作用 |
|---|---|---|
| `elapsed < totalMs` | 正常帧，`pending = null` | 无 |
| `elapsed >= totalMs` | **末帧**，`pending = clip`，`nextInMs = null` | reaction **保留**，等待宿主确认 |
| 宿主 `show()` 成功且 ticket 有效 → `confirmShown()` | 返回 `ClipEnd(clip, NATURAL)` | reaction 清除，身份立即失效 |
| 再次 `confirmShown()` | `null` | 无事件 |
| `endReaction()` | 返回 `ClipEnd(clip, CANCELLED)` | reaction 清除 |
| `react()` 新实例 | 旧身份立即失效，**不产生事件** | 替换 |
| `loop = true` | 永不 pending、永不自然结束 | — |
| `still = true` | 首帧，`pending = null` | elapsed 冻结（见 §6） |

**`frame()` 本身绝不产生 `NATURAL` 事件。** pending 只是"末帧已交给宿主，尚未确认呈现"。

### 4.2 tokenless（旧路径，逐字节保持现状）

| 时刻 | `frame()` 返回 | 副作用 |
|---|---|---|
| `elapsed < totalMs` | 正常帧 | 无 |
| `elapsed >= totalMs` | **同一次调用**直接返回 primary 基础帧 | reaction 立即清除 |
| `endReaction()` | 返回 `null` | 清除 |
| `still = true` | 现有时序不变（时间继续走，到点清除） | 无 pending、无 `ClipEnd` |

旧路径不得产生 pending / ClipEnd / `onClipDone`，也不得改变既有帧时序测试的预期。

---

## 5. `confirmShown()` 的七个前置条件

```kotlin
fun confirmShown(clip: ActiveClip, anim: PetAnimation, index: Int): ClipEnd?
```

只有**同时**满足以下七个条件才允许确认（对应 `FrameClock.kt:169-183`）：

1. 当前 reaction 仍存在（`reaction != null`）；
2. 当前不在 `still`（`still` 期间显示的可能是首帧，不能把"显示成功"当成末帧已呈现）；
3. reaction 的 `ActiveClip` 与 `clip` 完全相等（token + generation，`reactionClip == clip`）；
4. 当前 pending 的 Clip 与该 `clip` 相等（`reactionPending == clip`）；
5. 该 reaction 不是 loop（`!reactionLoops`）；
6. `anim` 与当前 reaction 是**同一对象**（`===`，不是结构相等）；
7. `index` 确实是该动画的 `frames.lastIndex`。

确认成功：

1. 清除当前 tokenized reaction；
2. 生成一次 `ClipEnd(NATURAL)`；
3. 返回事件；
4. 后续确认同一实例返回 `null`。

确认失败：**不产生事件，不改变 reaction 状态**。宿主可继续按自己的重试策略处理。

> 宿主有效性（窗口 ticket）由协调器在调用 `confirmShown()` 之前检查；播放器不认识 Android 窗口，不承担宿主判断。

---

## 6. `still` 生命周期

仅对 **tokenized reaction** 生效：

| 阶段 | 行为 |
|---|---|
| 进入 still | 冻结当前 elapsed（记录冻结起点） |
| still 期间 | 返回 reaction 首帧，`pending = null`，**不因时间经过而自然结束** |
| still 期间再次 `frame()` | 不重复冻结，不推进 |
| 退出 still | 恢复冻结前的 elapsed，不产生时间跳跃 |
| pending 后进入 still | 已有 pending 不得被确认；`confirmShown()` 在 still 中一律返回 `null` |
| 退出 still 后 | 重新推进到末帧，再次交给宿主确认 |

无身份旧路径**不改变**当前 still 行为（包括"到点后清除"）。

**S8 时钟修订（2026-12-16）：** `PetPlayer` 新增 `updateClock(stillNow, now)`：
- `PetOverlay.stopLoop()` 在停止回调时以单调时钟冻结 tokenized reaction；`startLoop()`/`tick()` 恢复或按 `animationsOn()` 更新，`still` 期间重复更新不重复冻结，退出后 elapsed 不跳跃；
- `activeClipToken` 来自 `Player` 当前 reaction 的真实 `ActiveClip`（pending 末帧期间仍保留，确认/取消/替换后清空）；
- `clipClockRunning` 仅在 tokenized one-shot 正常推进时 true；still/暂停、到达总时长、pending 等待确认、已结束或取消均为 false；tokenless 与无 token 永远 false。

---

## 7. 宿主协调器（`ClipFrameCoordinator`）

### 7.1 为什么必须抽出

`PetOverlay` 是 Android 进程级单例，依赖 `Choreographer` / `WindowManager` / `Handler` / `View` / `MethodChannel`，无法直接 JVM 测试。协调器必须不依赖这些 API，并接受可注入的：

- 播放器；
- 帧显示结果（`show`）；
- 宿主有效性判断（窗口 ticket）；
- 结束事件接收器；
- 后续帧调度接口；
- 时钟与诊断输出。

`PetOverlay` 只提供真实依赖，**不得复制一套逻辑**。

### 7.2 统一 `tick()` 与 `drawStill()`

两个入口必须走同一个渲染流程：

1. 取 `Frame`；
2. `show(anim, index)`；
3. show 成功后检查窗口 ticket；
4. 对 `pending` 调用 `confirmShown()`；
5. 若返回 `ClipEnd`，交给事件接收器；
6. **立即补取并显示下一张基础状态帧**；
7. 按 `nextInMs` 调度下一帧（`drawStill` 不调度）。

第 6 步不可省略：pending 帧的 `nextInMs = null`，不补帧会让 tick 永久停在 reaction 末帧。补帧只允许一次（基础状态永不产生 pending），不得递归。

### 7.3 show 失败与有限重试（G2）

`PetSprites.Loaded.request()` 在 sheet 已缓存、解码失败等情况下**不保证回调**。本轮不改 `PetSprites.kt`。

对 pending 帧：

- show 失败 → **不确认、不发 NATURAL**；
- 不丢弃 pending 后停止调度；
- 宿主自行安排有限次重试，不依赖 sheet request 回调；
- 同一 pending 实例只触发一次 sheet 请求，避免无限重复请求；
- 初始策略：**100 ms 间隔，最多 20 次总尝试（含首次失败），约 1.9 s**（`PENDING_RETRY_MS = 100`，`PENDING_RETRY_LIMIT = 20`）；
- 达到上限：静默放弃该 reaction，恢复 primary，写入诊断；
- **不伪造 NATURAL 或 CANCELLED**；
- 失败处理不得让角色永久停在末帧。

重试计数由纯 Kotlin 测试锁定。

对 base 帧（pending 确认后的补帧，以及普通非 pending 帧 show 失败）：

- `BASE_RETRY_MS = 100`、`BASE_RETRY_LIMIT = 20`，20 为**最多 20 次失败 show 尝试（含首次失败）**；
- show 失败时仍保留 `requestSheet` 作为加速恢复途径，但**不能取代**定时重试；
- `schedule = true`（`tick`）时安排有限重试；`schedule = false`（`drawStill`）保持一次性语义，不自动调度；
- 同一时刻最多一个有效重试调度；重复失败/资源回调同时到达不得累积多个有效回调；
- 同一 base 动画只发一次 sheet 请求（由 `baseSheetRequested` 锁定），动画身份变化时重新计数；
- 达到上限写一条 `clip_base_abandoned attempts=20` 诊断并停止自动调度；**不等于已经恢复**；
- 不产生第二条 `ClipEnd`；
- 恢复入口：外部 `tick()`/`drawStill()`、资源成功回调触发的重绘、base 动画身份变化；恢复后重新计数并可继续绘制；
- `reset()` 清除 base 计数、标记与已排程任务；宿主失效后旧回调不得绘制、发事件或再调度。

### 7.4 `startLoop()` 恢复（G3）

必须区分四种状态：

| 状态 | 行为 |
|---|---|
| 已有有效帧回调 | 不重复注册 |
| `looping == true` 但 `frame == null` | 立即补一次调度 |
| still 刚刚解除 | 恢复调度（`player.still` 已更新） |
| 宿主已销毁 | 不调度 |

恢复时只允许存在一个有效 Choreographer 回调。不得借此重写无关 Overlay 调度。

### 7.5 拖拽取消（G5）

拖拽开始不得直接覆盖旧 reaction；顺序由纯 Kotlin `DragReactionSequence` 固定：

```
begin(): cancelAndPublish() → startDragReaction()
end()/cancel(): cancelAndPublish()
```

`PetOverlay.onDragStart()` / `onDragEnd()` / `onDragCancel()` 均通过该序列接线；`removeWindows()` 仍静默丢弃 `endReaction()` 返回值。当前生产 `react("drag")` 为 tokenless：旧 tokenized reaction 被打断时恰好产生一次 CANCELLED，drag 自身开始/结束不产生 `onClipDone`。JVM 测试锁定顺序与次数；真实手势/窗口移动仍需真机验证。

### 7.6 CANCELLED 矩阵

| 场景 | 行为 |
|---|---|
| 拖拽开始，打断已有 reaction | 取消旧实例；有身份则上报 CANCELLED |
| 拖拽结束 | 取消拖拽 reaction；有身份才上报 |
| 拖拽取消 | 取消拖拽 reaction；有身份才上报 |
| 再次点击，替换旧 reaction | 旧实例静默失效，不上报 |
| 主状态切换 | 不主动取消 reaction，保持原有语义 |
| `removeWindows()` / 窗口销毁 | 静默清理，**即使 `endReaction()` 返回 ClipEnd 也明确丢弃**，不得误报为用户取消 |
| Engine detach | 静默清理，不发事件 |
| Engine attach / 宿主切换 | 不补播旧片段，不发事件 |
| Service 生命周期事件 | 不凭空产生结束事件 |

### 7.7 异步 sheet 回调的 Ticket 归属

`PetOverlay.requestSheet` 在发起请求时捕获 `petTicket` 与 `loaded` 构造 `SheetRequestGate`；异步回调只通过：

```
owns(currentTicket) && owns(requestTicket) && requestLoaded === currentLoaded
```

- 旧窗口 teardown 后 `owns(oldTicket) = false`；
- 新窗口建立后 generation+1、ticket 新建，旧请求仍被拒绝；
- `loaded` 在窗口重建时复用，因此 `loaded === l` 单独不足以阻断；
- 不需要新增请求 ID，不改变 `Host` 接口与 `OverlayWindowOwner` 语义；
- 用户关闭/换包/宿主切换均不会因迟到回调触发新宿主 `redraw/restartLoop`。

---

## 8. 事件转发与 Producer 所有权

### 8.1 Listener

`PetOverlay.Listener` 增加：

```kotlin
fun onClipDone(event: Map<String, Any?>)
```

不修改既有 `onStatus` / `onOpenSettings` / `call`。

### 8.2 发送门控

只有满足 `PetOverlay.ownsProducer(token)` 时才允许发送。旧 Engine 的 producer token 失效后，回调即使还在，也不得污染新 Engine。

### 8.3 Channel

复用 `dsh/pet_overlay`，发送 `onClipDone`。不创建新 Channel。

### 8.4 失败处理

单向通知：发送失败**不得**反向改变播放器或业务状态，不得重播动画，不得产生第二次 NATURAL。

以下情况写诊断：

- 无有效 Engine；
- Producer 不再拥有权限；
- Dart 未实现事件处理器（`notImplemented`）；
- MethodChannel 发送异常。

### 8.5 发送层与测试边界

- 发送职责在 `ClipChannelSender`：`success → SENT`、`error → ERROR`、`notImplemented → NOT_IMPLEMENTED`、异常 → `ERROR` + 诊断；不自动重试、不重复发送；
- `ClipEventForwarder` 负责校验与 Producer 所有权；`PetOverlayPlugin` 只做装配；
- JVM 测试用真实 `MethodChannel`/`StandardMethodCodec` + 假 `BinaryMessenger` 验证方法名与三键 payload；
- `invokeMethod` 的 success 只证明**发送调用成功**，不证明 Dart 已消费；S3–S8 的 Dart Clip 运行时已接收 `onClipDone`/`onClipRequestSettled`，但真实 Engine attach/detach 与设备级验证仍未完成；
- Plugin attach/detach 的真实 Engine 集成测试属于设备级补证，未完成时不得写成通过。

### 8.6 当前生产行为（S8 修订）

旧描述“当前所有生产调用都不传 `ActiveClip`、生产中不会新增 `onClipDone`”已过期，仅代表阶段 1–3 历史基线。当前 `feat/pet-integration-prep` 的真实接线为：

- 点击桌宠 → `PetOverlay.onPoke()` → `ClipRequestBroker.begin()` → `requestClip` 四键 → Dart `OverlayClipRuntime.handleRequest()`；
- Dart 需要完整六键 status（`statusVersion` / `windowEpoch` / `activeClipToken` / `clipClockRunning` / `companionRendering` / `windowAttached`）且窗口附着、非 Companion、未饱和才能 Grant；Grant 后 Native 用同一 `ActiveClip` 播放 tokenized 动画，序列开始/结束分别走 `onClipRequestSettled` / `onClipDone`；
- 拒绝、异常或 150ms 超时走 tokenless fallback；旧 Package tokenless 路径保持原时序；
- S8 之前 Native `status()` 缺 `statusVersion`/`windowEpoch`/`activeClipToken`/`clipClockRunning`，且 `companionRendering` 仅在配置 Companion endpoint 时输出，导致 Dart 严格解析必然 fail-closed → Native 只能收到 Reject 并走 tokenless fallback。S8 通过 `NativeStatusSnapshot` + 真实 Player 身份/时钟 + 无条件六键输出修复该真实授权阻塞，并以 Kotlin/Dart 同文件 fixture 与自动化测试验证。

仍属设计内/未完成边界：Dart 六键校验不降低；新 Presentation/Renderer 未接入；真机、双 Engine、Companion WebView、Android instrumentation 验证未完成；不得据此宣布 Phase 2/4 或 E3 全链路完成。

---

## 9. 旧包兼容

| 包类型 | `react` 身份 | `frame().pending` | 结束事件 |
|---|---|---|---|
| 旧包 / tokenless 路径 | `null` | 永远 `null` | 永远不产生 |
| tokenized 路径（S6–S8 接线） | `ActiveClip` | 末帧非空 | 确认后一次 |

- 分流条件是**有效身份**，不是 `visual` 字段是否存在；
- 旧包 `reaction` 到点后**同一次 `frame()` 返回 primary**，行为与今天完全一致；
- calm pool 不分配 token（原生自发，Dart 从未要求）；
- `push` 旧字段语义不动；
- 不要求旧包承担新生命周期风险。

---

## 10. G1–G10 处理方案

编号沿用 E3 实施前定向证据审计（2026-12-13）。

| # | 缺口 | 证据位置 | 处理 | 阶段 | 状态 |
|---|---|---|---|---|---|
| G1 | `frame()` 在 one-shot 结束时静默清除，无外部可见信号 | `FrameClock.kt` `reaction = null` | `Frame.pending` + `confirmShown()` + `ClipEnd` | 1 | 关闭 |
| G2 | `request()` 不保证回调；show 失败可永久停帧 | `PetSprites.kt:65-82` | 协调器 100 ms × 20 次有限重试，超限静默放弃 | 2 | 关闭 |
| G3 | `looping == true` 且无有效回调时不重新调度 | `PetOverlay.kt:771-781` | `startLoop()` 检测 `frame == null` 补调度，单回调约束 | 2 | 关闭 |
| G4 | `tick()` 与 `drawStill()` 两套显示/确认路径 | `PetOverlay.kt:797-832` | 统一进 `ClipFrameCoordinator` | 2 | 关闭 |
| G5 | 拖拽开始直接覆盖旧 reaction，无取消语义 | `PetOverlay.kt:1156` | 先 `endReaction()` 再 `react("drag")` | 2 | 关闭 |
| G6 | `removeWindows()` 的 `endReaction()` 可能把销毁误报为 CANCELLED | `PetOverlay.kt:997` | 销毁路径丢弃返回值；协调器 ticket 校验 | 2 | 关闭 |
| G7 | 反向事件缺少 producer 所有权门控 | `PetOverlayPlugin.kt:59-77` | `onClipDone` 先查 `ownsProducer(token)` | 3 | 关闭 |
| G8 | Dart 无 `onClipDone` 分发与专用事件流 | `overlay_channel.dart`（当前无） | 阶段 4 实施；不得塞进 `_actions` | 4 | **挂起** |
| G9 | still 切换改变 elapsed，可能时间跳跃/提前结束 | `FrameClock.kt:128-137` | tokenized 冻结/恢复 elapsed；tokenless 不动 | 1 | 关闭 |
| G10 | 新旧生命周期混用，旧包被新状态机改写 | 全链路 | 以有效身份分流；tokenless 回归测试锁定 | 1 | 关闭 |

---

## 11. 测试矩阵

### 11.1 原生播放器（阶段 1，N1–N21）

| # | 场景 | 断言 |
|---|---|---|
| N1 | tokenized one-shot 推到 `totalMs` | 最后一帧 `pending = A`，无 NATURAL |
| N2 | `confirmShown(A, 末帧)` | 恰返回一次 `ClipEnd(A, NATURAL)` |
| N3 | 重复确认 | 第二次返回 `null` |
| N4 | `endReaction()` | 返回 `ClipEnd(A, CANCELLED)` |
| N5 | 取消与自然结束竞争（`totalMs - 1` 取消） | 只有 CANCELLED，之后确认返回 null |
| N6 | 替换：`react(B)` 覆盖 A | A 永不出现；B 结束只报 B |
| N7 | loop reaction | 永不 pending、永不结束 |
| N8 | tokenless one-shot | `pending` 恒 null，同帧返回 primary |
| N9 | `setState` 切主状态 | 不产生结束，不清除 reaction |
| N10 | `totalMs - 1` | 尚未 pending |
| N11 | pending 后多次 `frame()` | 持续 pending，不自动确认 |
| N12 | 确认索引不是末帧 | 返回 null，reaction 保留 |
| N13 | 确认动画对象不匹配 | 返回 null |
| N14 | 取消后确认 | 返回 null |
| N15 | 替换后用旧身份确认 | 返回 null |
| N16 | tokenless `endReaction()` | 返回 null |
| N17 | still 冻结与恢复 | 恢复后 elapsed 不跳跃，仍能到末帧 |
| N18 | pending 后进入 still | 确认被拒；退出后可继续 |
| N19 | 同 token 不同 generation | 旧身份确认失败 |
| N20 | 非法身份构造 | `ActiveClip.of("", 1)` / `of("a", 0)` 均为 null |
| N21 | tokenless still 到点 | 保持现状：清除 reaction，返回 primary |

### 11.2 宿主协调器（阶段 2，N22–N28）

| # | 场景 | 断言 |
|---|---|---|
| N22 | pending 帧显示成功 | 确认一次 → 事件 → **立即显示 primary 基础帧** → 按 nextInMs 调度 |
| N23 | 确认后再 tick | 不重复事件 |
| N24 | pending show 失败 | 不确认、不发事件；100 ms 后重试 |
| N25 | 连续失败到上限 | 第 20 次失败后放弃，恢复 primary，诊断一条，无事件 |
| N26 | show 成功后 ticket 失效 | 不确认、不发事件 |
| N27 | 拖拽取消先于新 drag | 旧身份返回 CANCELLED；新 drag 不被旧确认污染 |
| N28 | 连续点击 / setState | 旧实例静默失效；setState 不清 reaction |
| N29 | reset 清 pending / base 重试计数 | 重新从第 1 次计数；不提前放弃 |
| N30 | reset 取消已排程任务 / 连续 reset | `queued == 0`；无残留调度与事件 |
| N31 | pending 期间切换动画 | 旧 Clip 不产生过期事件；旧身份确认返回 null |
| N32 | pending 期间宿主死亡 | 不绘制、不发事件、不调度 |
| N33 | pending 成功后 base 显示失败 | 最多 20 次失败尝试后停止；诊断一条；无第二条 ClipEnd；显式恢复入口可重绘 |
| N34 | base 资源恢复 | 重试后成功绘制并恢复调度 |
| N35 | drawStill 失败 | 不自动调度；再次 drawStill 可绘制 |
| N36 | 宿主死亡后迟到 tick | 不绘制、不发事件 |
| N37 | sheet 回调与定时重试竞争 | 不重复安排调度 |
| N38 | base 动画切换 | 重新计数，不继承上一动画失败计数 |

### 11.3 Dart（阶段 4；S3–S8 已实施自动化，真机未验证）

| # | 场景 |
|---|---|
| D11 | `onClipDone` 分发到专用 Stream，不进入 `_actions` |
| D12 | `runGeneration` 优先校验，旧代次整条丢弃 |
| D13 | `clipToken` 次之校验，旧 token 丢弃 |
| D14 | NATURAL 只清理视觉字段，`PetState` 引用不变 |
| D15 | TIMEOUT 只清理视觉字段，不发 MethodChannel 事件 |

### 11.4 跨端（阶段 4；Native/Dart 自动化已覆盖，真机/S11 未完成）

| # | 场景 |
|---|---|
| X9 | 原生 tokenized 自然结束 → Dart 恰好收到一次 `natural` |
| X10 | 拖拽打断 Tap → Dart 收到 `cancelled`，旧 token 失效 |
| X11 | 旧包无身份 → Dart 收不到任何 `onClipDone` |
| X12 | Engine detach 后事件不落入新 Engine |

---

## 12. 验收状态口径

| 范围 | 内容 | 当前状态（2026-12-16） |
|---|---|---|
| **E3-Native** | 阶段 1 播放器身份与生命周期；阶段 2 协调器与末帧确认；阶段 3 插件事件转发；S6 Broker/typed channel；S7 windowEpoch/Companion 接管；S8 六键状态与时钟 | **自动化通过（Kotlin JVM 含 S8 新增；设备级/Plugin 双 Engine/真实手势/Companion WebView 未验证）** |
| **E3-Dart（S3–S8）** | ClipIdentity/RunGeneration、ClipDone/ClipProtocol、OverlayClipRuntime/Binding、六键严格授权 | **自动化通过（Dart Pet 测试与 Analyze；真机未验证）；新 Presentation/Renderer 未接入** |
| **E3 全链路** | 原生 → Dart 端到端闭环 | **未关闭（缺 S11 真机/设备级验收；不得宣布完成）** |

阶段 3 完成后的正确表述：

> （历史表述，已被 S3–S8 取代）阶段 3 完成时生产调用尚未携带身份、Dart 接收端尚未接入；S8 起 Native requestClip / Dart OverlayClipRuntime / tokenized 播放与六键状态已真实接线并通过自动化验证，但新 Presentation/Renderer 与真机验收仍未完成。

收尾整改（R1–R6）后的正确表述：

> 迟到回调 Ticket 归属、空白 Token、generation 整数类型、base 帧有限重试与拖拽顺序已有 JVM 测试；Plugin attach/detach 的设备级验证、真实手势与 Choreographer/WindowManager 生命周期仍未完成，Native 阶段 1–3 保持**有条件通过**。

不得表述为"E3 完成"或"动画结束已闭环"。

---

## 13. 冻结边界

**允许修改：**

- `FrameClock.kt`、`FrameClockTest.kt`
- `PetOverlay.kt`、`PetOverlayPlugin.kt`
- 新增纯 Kotlin：`ClipEnd.kt`、`ClipFrameCoordinator.kt`、`ClipEventForwarder.kt`、`SheetRequestGate.kt`、`DragReactionSequence.kt`、`ClipChannelSender.kt` 及对应 JVM 测试
- 本文、`DESKTOP_PET_ENGINEERING_SCOPE.md`、`DESKTOP_PET_RISK_REGISTER.md`

**冻结（发现必须修改时停止并提交影响分析）：**

- `PetState` / `PetMood` / `PetSignals`
- `OverlayMachine` 现有状态转移
- `pet_library.dart` / `pet_archive.dart` / `pet_pack_validator.dart` / `pet_pack.dart`
- `PetPack.kt`、`AndroidManifest`、Overlay Service 生命周期基础设施
- `PetSprites.kt`、`PetView.kt`
- Flutter 展示层及 Bridge
- Phase 0/1 正式 Renderer 和素材
- `ui-chuan-shui`、`main`

---

## 14. 实施顺序与回滚

```
阶段 0 文档冻结 → 阶段 1 播放器 → 阶段 2 协调器 → 阶段 3 事件转发 → 阶段 4 挂起
```

每阶段独立修改、独立测试、独立提交、独立报告。回滚按逆序逐阶段 `git revert`，不通过 reset 抹除历史。

**停止条件（任一触发即停）：**

1. 必须修改冻结文件才能继续；
2. tokenless 旧路径行为变化；
3. 自然结束事件可能重复发送；
4. show 失败会让 reaction 永久停留；
5. 窗口销毁可能被误报成 CANCELLED；
6. 旧 Producer 可能向新 Engine 发送事件；
7. still 与恢复出现时间跳跃；
8. 纯 Kotlin 协调器无法覆盖真实宿主转发决策；
9. 测试失败却需要删除或弱化门禁才能通过；
10. 实际调用链与审计结论出现新的重大差异。
