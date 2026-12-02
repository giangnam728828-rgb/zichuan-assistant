# MASCOT-02 · M2-0 审计与设计（总方案第五部分执行）

> 阶段：MASCOT-02 · M2-0（**方案阶段，零代码改动**）
> 代码基线：`ui-chuan-shui` @ `f0107174`（MASCOT-01 收尾提交；本文件提交时如远端
> 有新提交将以实际 fetch 结果为准再核对差异）
> 用途：总方案 M2-0.3 要求的七项产出——依赖图、旧逻辑替换清单、保留能力清单、
> 坐标模型、新 Runtime 设计、协议字段设计、回归风险清单。**批准后才进入 M2-1。**

---

## 1. 当前依赖图（接入视角）

```
【业务状态源（不动）】
hosts_events/session_list ── pet_runs ─┐
notify_state(审批/提问) ── pet_pending ─┼─ pet_signals ─ reducePetMood(PetMood)
chat_alerts ─ petEventBus ─────────────┘        │
                                    petScopedStateProvider ─ petStateProvider(PetState)
                                                                │
                    ┌───────────────────────────────────────────┤
                    ▼                                           ▼
        【旧应用内渲染（本阶段被开关旁路）】            【旧悬浮链（保留业务，渲染待扩展）】
        PetStage ─ PetLayerState                        petOverlayBridge ─ push(PetState.toMap())
          ├ _armIdle/_idleTick(随机池)                    │   MethodChannel dsh/pet_overlay
          ├ _armRoam/_roam/_walked(走动)                  ▼
          ├ PetLayer.random(第二随机脑)                 PetOverlayPlugin ─ PetOverlay.push
          ├ _footX/_range/_clear(perch几何)               ├─ OverlayMachine(可见性/暂停/锁定)
          └ PetSprite → PetSheets(LRU)                    ├─ PetView(单actor软件绘制)
                                                        │    └ PetPlayer + IdleRhythm(第三随机脑)
        【MASCOT-01 新核心（待接线）】                    ├─ FrameClock(纯帧数学,保留)
        lib/pets/mascot/                                 ├─ EdgeSnap/OverlayWindowOwner(保留)
          mascot_actor/world/behavior/                   └─ PetMenuView/Bubble/AskBar(保留)
          interaction/director/snapshot/animation
          （自含 Random(7)+时钟注入，无 provider）
```

**接入点结论**：业务状态源与新核心之间缺三样东西——①PetState→MascotWorkState 适配、
②应用级 Runtime（生命周期与调度）、③双表面 Viewport/渲染适配。旧的三个随机脑
（PetLayer 随机池、Kotlin IdleRhythm×1、以及 React/tap 处的 `Random.Default` 选择）
在双角色路径激活时必须全部旁路。

## 2. 旧逻辑替换清单（M2-0.1，逐符号）

| # | 旧逻辑 | 位置（已核对） | 替代 | 拆除时机 |
|---|---|---|---|---|
| 1 | `_armIdle()` | pet_stage.dart:629–637 | Runtime 行为冷却（`MascotAutonomyPrefs.playful` 已有同语义） | MascotStage 激活分支内不再调用；旧分支保留至 MASCOT-06 清理 |
| 2 | `_idleDraw()` 648–652 | 同上 | `MascotAutonomyPrefs.gapFor`（20s–300s 钳制一致） | 同上 |
| 3 | `_idleTick()` 655–690（加权池、亲密过滤、`_lastIdleAnim` 去重） | 同上 | `planMascotBehavior` 闲置决策 + `_decideIdle` 去重（M1 已实现并有测试） | 同上 |
| 4 | `_armRoam()` 639–644 | 同上 | 行为冷却统一（wander 开关语义一致） | 同上 |
| 5 | `_roam()` 700–737（8–20% 走动、六重守卫） | 同上 | Director wander 决策 + viewport 禁区（守卫语义映射见 §5.4） | 同上 |
| 6 | `_walked()` 739–747（回家逻辑） | 同上 | Director 到达积分 + `_quietActionFor` 恢复 | 同上 |
| 7 | `PetLayer.random`（static Random） | pet_stage.dart:586 类字段 | Runtime 注入单一 `Random`；Flutter/Kotlin 均不再持有行为随机 | 同上 |
| 8 | `_variant`/`_startVariant`/`_play`/`_onState` bonus | pet_stage.dart:588–624,749–760 | 快照 `currentAction` 权威 + `nextIdle` 预告 | 同上 |
| 9 | `PetPlayer` 的 IdleRhythm 闲置调度 | FrameClock.kt:52–69,101–114,147–166 | 快照 `nextIdle{action,inMs}`（Dart 预告，Kotlin 到点执行）；`PetPlayer` 的**帧步进**（FrameClock 纯函数）保留给渲染 | Kotlin 双渲染路径激活即旁路；旧路径保留至清理阶段 |
| 10 | `IdleRhythm` 本身 | FrameClock.kt:52–69 | 同上（M2 只旁路不删除，总方案 §6.4/7.3） | MASCOT-06 |
| 11 | `PetPush.fromMap` 单角色解析 | OverlayPolicy.kt:174–220 | **不替换**：顶层字段继续承载业务（quiet/reduceMotion/canStop…）；新增 `duo` v2 解析并存（见 §7） | 长期并存（单宠=回退路径） |
| 12 | `PetOverlay.push` 的单 actor 渲染分支 | PetOverlay.kt | 双路径门控：`duo` 有效且 dev 开关开 → MascotStageView；否则原路径 | 门控常在，原路径即回退 |
| 13 | 单 `PetView` 几何 | PetFrames.kt rest/held | 扩展 dual frames（per-actor rest/held + 窗口取联合盒），保留原单角色几何供回退 | 新增不替换 |

**明确不迁移/不删除**（总方案 §6.4）：`FrameClock`（纯帧数学）、`EdgeSnap`、
`OverlayWindowOwner`、`OverlayAccess`、`PetMenuView/Bubble/AskBar`、`ResultSilence`、
`pet_mood/pet_signals`（业务状态源）、iOS `IOSPetOverlay`（本阶段不触，dev 开关默认关保证）。

## 3. 保留能力清单

- 业务状态：`PetMood` reducer 全部规则（优先级/minDisplay/autoReturn/doneHold）原样沿用；
  双角色只消费其输出，不建第二套归约器。
- 提醒链：气泡（`PetBubbleSwitcher`）、`AlertDelivery.pet`、`ResultSilence` 静默、
  审批/提问卡、「问一句」语音回退——全部继续走旧单宠 PetState 链（M2 不动）。
- 悬浮交互：拖动/吸边/位置锁定/暂停/菜单/通知动作/截图隐藏/熄屏暂停——由双渲染路径
  继承（窗口方案 A 保持单窗口，全部现有手势外壳不变）。
- 设置：`PetPrefs` 五项互动偏好（wander/playful/affection/idlePace/quiet）映射为
  `MascotAutonomyPrefs`（语义一一对应）；尺寸档/自定义高度沿用。
- 帧调度：`FrameClock.nextChange` 继续驱动"到帧才重绘"；Choreographer 循环保留。

## 4. MascotRuntime 设计（M2-1）

### 4.1 文件与职责

```
lib/pets/mascot/
  mascot_runtime.dart            # 唯一运行时：Director+时钟+发布器+事件队列+手势入口
  mascot_runtime_provider.dart   # 应用级 riverpod provider（keepalive 模式同 petOverlayBridgeProvider）
  mascot_work_state_adapter.dart # PetState → MascotWorkState + MascotBusinessContext（内部对象）
  mascot_runtime_clock.dart      # 稀疏调度：单一 Timer，按"最早期限"排下一次 tick
  mascot_snapshot_publisher.dart # 快照去重 + 分发（in-app ValueNotifier + overlay push 回调）
  mascot_viewport.dart           # §5 的坐标映射（M2-1 与 viewport 同批落地）
```

### 4.2 单例与生命周期

- `mascotRuntimeProvider` 为应用级 Provider（`ref.keepAlive()`/等价手动 keepalive），
  挂载点与 `petOverlayBridgeProvider` 相同（home_shell/web_home 各一处 no-op listen）。
  **页面销毁、切会话、切标签、开设置不触碰 Runtime**。
- 生命周期事件 → `MascotRuntimeLifecycle`：
  - 前台（聊天页挂载）→ 绑定 chat viewport；后台 → 解绑渲染（快照保持）；
  - 悬浮层开启/关闭 → overlay viewport 绑定/解绑（两表面互斥可见，任一时刻至多一个
    viewport 活跃，Director 只有一个）；
  - `petPrefs` 变化 → `MascotAutonomyPrefs` 同步；`performance_policy.petEnabled=false`
    → Runtime 整体不启动（与旧桌宠同一开关，高端/低端一致）；
  - 用户暂停（`setPaused`）→ 冻结并清目标（M1 语义）；恢复 → 重新装冷却。
- 进程重建：无持久化位置（现状旧体系 `prefs.position` 单宠位置持久化；双角色 M2 先不
  持久化，重启回默认站位——与"进程回收后行为重启"的系统能力一致；持久化列入
  MASCOT-06 备选）。

### 4.3 稀疏调度（行为时钟与帧率解耦）

- Director 的 tick 时刻 = 以下四者的最早值，单一 `Timer`：
  1. `plan.nextCheckMs`（下次行为决策）；
  2. 最早到达 ETA：`departMs + dist/speed`（到达 → 清目标/onArrived/互动 transition）；
  3. 互动 performing 结束时刻（`startedMs + pairDurationMs`）；
  4. 外部事件（applyWork/手势/viewport 禁区刷新）触发的即时 tick。
- 两次 tick 之间**不发生任何 Dart 计算**；渲染端用快照的
  `position, targetPosition, departMs, etaMs` 做线性插值画出移动。
- 因此 v2 快照的 actor 需新增 `departMs`/`etaMs`（原 v1 的 `targetPosition` 保留）。
- 每角色一个 Timer 的旧模式不复现；前台静止时 CPU 为零；后台由系统挂起 Timer。

### 4.4 业务状态映射（M2-2）

| PetState | MascotWorkPhase | 备注 |
|---|---|---|
| idle / waking | idle（waking 另发一次性 `react_success` 短反应） | 唤醒回应 |
| thinking | thinking | |
| working / juggling / sweeping / carrying | working | 与 A3 映射一致 |
| notification | notification | |
| attention | celebrating | 一次性；播完回 `applyWork` 的最新真值 |
| error | error | 一次性 |
| sleeping | sleeping | |

- **MascotBusinessContext**（Runtime 内部对象，随 WorkState 携带）：`tier, active,
  foreground, canStop, quiet, reduceMotion, size`——供守卫与降级判断；**不进角色、
  不进跨通道协议**（顶层 PetState.toMap 已承载这些键，Kotlin 从顶层读；避免双份真相，
  这是对总方案 M2-2.2 的精简偏离，理由如上）。
- **一次性事件 MascotSignal**：`messageSent / taskStarted / taskPaused / taskStopped /
  taskFailed / taskCompleted / approvalWaiting / userTouched / userDragged`。
  来源：`petEventBus` 的既有 `PetEventKind` 映射（不新增事件源）。一次性动作播完
  回 `applyWork` 最新真值（M1 已有 `error/celebrating` 一次性语义，扩展为通用）。
  去抖沿用 PetMood 的 `doneHold(1.5s)`：完成事件 1.5s 内有新轮开始则丢弃庆祝。
- **序列**：沿用 M1 的 `MascotWorkState.sequence` 单调门控；适配器每收到不同 PetState
  才递增（相同状态不递增、不推送——与旧 bridge `previous == next` 跳过同法）。
  强制测试：重复/乱序/新旧交错/暂停恢复（§10）。

### 4.5 手势入口（M2-3.3）

```
Runtime.handleTap(actorId)          # 单角色命中，A/B 互不误触
Runtime.handleDragStart(actorId) / handleDragUpdate(actorId, logical) / handleDragEnd(actorId)
Runtime.handleLongPress(actorId)    # M2 先转发到现有 PetMenu（整组菜单），不新建双菜单
```

- 拖动：`stopActor` + 逻辑坐标落位（M1 已有，含互动中断）；松手位置 `world.clamp` +
  禁区拒绝（落禁区 → 吸到最近合法点，沿用旧 `_clear` 语义的 viewport 版）。
- 手动放置后 `stampAction` 重置该角色冷却（不被随机决策立刻覆盖，M1 已测）。
- 长按/双击打开对话等旧手势外壳不重做；双命中只影响"谁的反应动画"。

## 5. 坐标模型（M2-0.2 核心）

### 5.1 统一逻辑世界

- `MascotLogicalWorld`：**固定** 1600×800 逻辑单位（约 2:1，兼容多数手机安全区宽高比；
  值可调但一经冻结行为几何即稳定）。Director 的 `MascotWorld` 即此逻辑世界
  （M1 的 `MascotWorld` 类直接复用，仅 forbidden 改为可注入集合）。
- 角色逻辑外接框沿用 56×72；`pairSpacing=48` 会面间距不变。
- **Director 永远只工作在逻辑坐标**：位置、目标、速度（逻辑单位/秒）、朝向、互动会话。
  性格速度（26/42 逻辑单位每秒）跨表面恒定 → 行为节奏不随表面漂移。

### 5.2 MascotViewport（每表面一个，同一时刻至多一个激活）

```
class MascotViewport {
  Rect physicalBounds;            // 表面活动区域（表面坐标系）
  List<Rect> physicalForbidden;   // 表面禁区
  // 全域适配映射：逻辑世界整域 → physicalBounds，x/y 各自线性缩放
  Offset toSurface(Offset logical);
  Offset toLogical(Offset px);    // 手势逆映射
  List<Rect> forbiddenLogical();  // 禁区逆映射 → 注入 Director 逻辑世界
  double actorScale;              // min(sx, sy)：角色绘制等比缩放，防拉伸
}
```

- **聊天表面**：`physicalBounds` = 当前激活 PerchSpot 上方的可活动带（staged 坐标；
  上沿= perch 顶，高= `contentBox 高 × actorScale` 与避让间隙）；`physicalForbidden`
  = `registry.avoids()` + composer 上沿安全间隙（旧 `_range/_clear` 的语义移植）。
  perch 变化/键盘升降/滚动遮挡 → viewport 更新 → 禁区刷新。
- **悬浮表面**：`physicalBounds` = `EdgeSnap.safeArea` 内区域；`physicalForbidden` =
  状态栏/手势条/cutout 矩形（已有 SafeArea 数据）。
- **全域适配的含义**：逻辑世界每个点在两个表面都有唯一可见落点（无"走出视口"态）；
  纵横比差异表现为几何压缩（横向走动在竖屏悬浮上显得更"快"）——朝向只有左右二元，
  不受拉伸影响；会面间距按同比例缩放，**任何表面都不会重叠**。
- **表面切换 = 零坐标迁移**：Director 的位置/目标/互动原样保留；仅
  `world.replaceAllForbidden(forbiddenLogical())` + `clampAll()`。新禁区覆盖旧目标时
  触发一次即时 replan tick（clearTarget 语义已有）。身份/性格/冷却/互动永不重置。

### 5.3 数学不变量（全部进单元测试，对应总方案 6.1-17~20）

1. 任意逻辑点 `toSurface` 后 ∈ `physicalBounds`（全域适配的直接推论）。
2. `toLogical(toSurface(p)) ≈ p`（±1e-6 往返恒等）。
3. `forbiddenLogical()` 中任一 rect 与 `accepts()` 相交为假 → Director 目标永不落禁区。
4. 会面二点经映射后距离 ≥ `pairSpacing × min(sx,sy)` > 0 → 双人零重叠。
5. 横竖屏/键盘变化：逻辑位置不变，仅映射系数变化（渲染位置连续跟变，非瞬移；
   状态零重置）。
6. 聊天↔悬浮切换：快照逐字段相等（除 forbidden 集与 capturedMs）。

### 5.4 旧守卫语义的映射

| 旧守卫（pet_stage.dart） | 双角色处理 |
|---|---|
| `_typing`（输入焦点） | viewport 注入 composer 上沿间隙为禁区（目标天然避让）；进行中的移动靠 replan tick 停止 |
| `scrolling` | 滚动期间挂起新决策（`MascotRuntime.setRenderQuiescent(true)`，渲染照常插值收尾） |
| `bubbleUp` | 气泡显示期间同上（提醒优先于玩耍） |
| `_covered`（斜杠面板等） | viewport 物理区塌缩为 null → MascotStage 隐藏（PetCover 现状语义） |
| `!prefs.wander/playful` | `MascotAutonomyPrefs` 同名开关（M1 已测） |
| 禁区 `_clear` | viewport 禁区 + 决策拒绝（M1 `proposeTarget` 已拒绝而非钳制；拖动落点用钳制+吸附） |

## 6. 双表面接入

### 6.1 聊天页（M2-3）

```
PetStage（保留全部既有职责：PerchScope/Registry/Avoid/Cover/FocusReporter/
          bubble/menu/keepalive/headroom）
  └─ 行为渲染分支：
       dev 开关关 → PetLayer（现状，安全回退）
       dev 开关开 → MascotStage
            ├ MascotViewportBuilder(perch/avoids → viewport)
            ├ ActorRenderer(A) / ActorRenderer(B)（各自 CustomPaint + 插值）
            ├ DualHitTestStack（A/B 独立命中，向 Runtime 转发 tap/drag/longPress）
            └ SnapshotConsumer(petMascotSnapshotProvider)
```

- `petHeadroomProvider`/`registry.occupied`/`leading`/`petLayerShownProvider` 由
  MascotStage **同样发布**（聊天列表留白与鲸尾隐藏契约不变，回归风险 §9.1-9.3）。
- 气泡/菜单/审批卡照旧走全局 PetState 链（本阶段不动）。
- **生产安全回退**：`pet.mascot_duo` 默认 false → 用户看到的仍是现版单宠（双人同框
  姿势交替包）。新路径在 dev 探针/手动开关下验证。总方案明确："正式素材未接入时
  不得发布抽象胶囊冒充正式美术"——故生产默认关。

### 6.2 Android 悬浮层（M2-4/5）

- **窗口方案比较**（总方案 M2-5.1 要求）：

| 维度 | A：单窗口双 Actor 渲染对象 | B：双独立窗口 |
|---|---|---|
| 触摸穿透 | 现状 hit-box 守卫即可（透明区本就拒绝） | 两窗口空白区都要穿透，厂商行为风险×2 |
| 窗口所有权 | 复用 OverlayWindowOwner 单槽位（现状不变） | 需要"原子双槽"所有权+同时移除语义（新风险） |
| 拖动/吸边 | 现状（拖整组）需扩展为"拖单 actor" | 天然独立，但两人各自吸边后"互动对齐"要跨窗口算 |
| 互动对齐 | 同一坐标系天然对齐 | 两窗口位置联动 = 高频 WindowManager 更新 |
| 气泡/菜单层级 | 现状单套 | 需定锚定角色、层级抖动 |
| 帧率/功耗 | 一窗口一次 Choreographer | 双窗口双失效区 |
| **结论** | **选 A**（系统交互面最小，M2 风险最低） | 列为 MASCOT-05 的备选再评估（若出现"两人分居屏幕两端"的实际需求） |

- **结构**（不复制 PetOverlay 单例）：
  ```
  PetOverlay（编排/窗口生命周期/手势外壳：现状不动）
    └─ 双路径门控：duo 快照有效 && prefs.pet.mascot_duo
         ├ MascotStageView（新）
         │    ├ ActorView A / ActorView B（各自 PetPlayer 帧步进——只播快照指定的动作，
         │    │    IdleRhythm 旁路；软件 Canvas，透明链路与现状同）
         │    ├ DualHitRouting（按两 actor 命中框路由 tap/drag；转发 Dart）
         │    └ 窗口几何 = rest 盒(A∪B)（held 时按 held 联合长出，PetFrames 扩展）
         └ else → 现状单 PetView（安全回退）
  ```
- 帧调度复用 `FrameClock`/Choreographer"到帧才重绘"；静止静帧；熄屏/省电 dimmed
  语义沿用 OverlayMachine（`userPaused`/`PAUSED` 不变）。
- **后台活性取舍**（需用户确认，见 §12.2）：Dart 后台被系统挂起 → 行为决策停。
  v2 协议带 `nextIdle{action, inMs}` 预告（Dart 前台时预排的下一个闲置小动作），
  Kotlin 到点本地播放该**指定**动作后回主姿态——决策仍在 Dart，Kotlin 只执行，
  合规于总方案 5.3；后台体验不倒退。若不做预告则后台静帧（更低功耗）。

## 7. 协议字段设计（M2-4，基于 MascotSnapshotCodec v1 增量）

### 7.1 传输

- 沿用 `push(PetState.toMap())` 顶层新增可选键 `duo`（MASCOT-01 已实测 Kotlin
  `PetPush.fromMap` 忽略未知键，`duoSnapshotRidesAlongUnparsed` 锁定）。不新增方法。
- 顶层业务键（quiet/reduceMotion/canStop/size/tier/…）**继续由顶层承载**，`duo` 内
  不重复（避免双份真相；偏离总方案示例的 `businessContext` 块，理由见 §4.4）。

### 7.2 duo v2 结构

```jsonc
{
  "v": 2,
  "seq": 41,                    // Director 序列（旧序列拒绝，M1 已有语义）
  "work": "working",            // MascotWorkPhase
  "capturedMs": 1733200000000,
  "actors": {
    "a": { "x":.., "y":.., "tx":.., "ty":..,      // v1 全保留
           "departMs": .., "etaMs": ..,           // 新增：移动插值参数（静止时缺省）
           "nextIdle": {"action":"idle_look_around","inMs":42000},  // 新增：后台预告（可缺省）
           "facing":.., "action":.., "state":.., "pref":.., "personality":.., "lastActionMs":.. },
    "b": { ... }
  },
  "pair": { ...v1 互动会话，新增 "phase" 语义不变... }   // 可缺省
}
```

- 解析规则：`v != 2` → 丢弃 duo（回退单宠）并记日志；字段缺失/非法 → 该字段安全缺省，
  整包非法 → 丢弃 duo；**绝不让解析失败变成崩溃或错误图**。
- Kotlin 新增 `MascotPush`（解析+校验）与 `MascotStageGeometry`（联合盒/命中框），
  各配 JVM 测试；`PetPushTest` 既有兼容测试不动。

### 7.3 发送频率（M2-4.3）

- Publisher 仅在快照`!=`上一条时发送（同旧 bridge 判等逻辑）；移动期间**不推送**
  （departMs/etaMs + 端点插值），到达/决策/互动/工作变化才推。
- 实测量级：闲置节奏 45–150s/决策，工作切换事件级——每分钟常态 ≤ 5 条、每条 <2KB，
  与现状单宠推送同量级。无周期性位置脉冲。

### 7.4 过渡兼容（M2-4.4）

- `duo` 存在且解析成功且开关开 → 双路径；否则单宠路径。**两路径互斥**，不存在
  "双行为同时跑"。
- 单宠路径的 PetPlayer/IdleRhythm 原样保留（回退+回退路径的手势反应仍需它）。

## 8. 新增/修改文件清单（M2-1~M2-6 预计）

```
新增 Dart：lib/pets/mascot/{mascot_runtime,mascot_runtime_provider,
           mascot_work_state_adapter,mascot_runtime_clock,
           mascot_snapshot_publisher,mascot_viewport}.dart
           lib/ui/pets/mascot_stage.dart（双角色舞台 Widget）
新增 Kotlin：pet/MascotPush.kt、pet/MascotStageView.kt（+PetFrames dual 扩展）
修改：pet_stage.dart（渲染分支+dev 开关）、pet_overlay_bridge.dart（快照推送挂接）、
      PetOverlay.kt/PetView.kt（门控+双渲染挂接）、pet_prefs.dart（pet.mascot_duo）、
      home_shell.dart/web_home.dart（runtime keepalive）
dev 资源：assets/pets/mascot-dev/（两角色测试小人形图集；仅 dev/测试路径使用，
          生产回退路径不加载——不违反"占位不冒充正式美术"）
新增测试：test/pets/mascot_runtime_test.dart / mascot_viewport_test.dart /
          mascot_work_adapter_test.dart / mascot_stage_test.dart(widget)；
          Kotlin MascotPushTest.kt / MascotStageGeometryTest.kt
```

## 9. 回归风险清单（按危害排序）

1. **聊天列表留白契约**：`petHeadroomProvider` 由 PetLayer 发布 → MascotStage 必须等价
   发布，否则最后一条消息被遮/留白跳动（chat_list.dart:871、transcript:290 消费）。
2. **`registry.occupied`/`leading`**：activity_strip 鲸尾隐藏、empty_state 头像淡出依赖。
3. **keepalive**：runtime/publisher 必须随 home_shell/web_home 常驻（页面销毁清监听 =
   悬浮层收不到快照——pet_overlay_keepalive_test 已有同类防线，需为 runtime 加同款）。
4. **气泡提醒链**：`AlertDelivery.pet` 依赖"宠物在屏幕上"判定；MascotStage 激活时该
   判定必须继续为真，否则玻璃横幅回归（体验倒退但不丢提醒）。
5. **低端机开关**：`performance_policy.petEnabled=false` → Runtime 不得启动。
6. **web 模式**：`uiModeProvider.web` → 维持现状（隐藏桌面宠，Runtime 可运行但无原生层，
   悬浮推送空操作）。
7. **reduceMotion/系统动画关**：行为决策照旧但渲染静帧（旧语义 `_reduced`）。
8. **iOS**：不触；dev 开关默认关 + 平台判断，iOS 恒走旧路径。
9. **A4 悬浮增强**（暂停/锁定/通知动作）必须在双路径下继续可用（门控分支内复用）。
10. **既有测试与金图**：pet_stage 分支改动可能触及 pet_stage_test/golden——dev 开关
    默认关保证默认路径字节级不变；新路径用新测试文件覆盖。

## 10. MASCOT-02 测试映射（对应总方案 6.1–6.4）

| 总方案要求 | 落地测试 |
|---|---|
| 6.1-1/2 单例 Runtime、页面重建不新建 Director | `mascot_runtime_test`（provider 重建比对实例） |
| 6.1-3~5 A/B 独立、互不带动 | M1 `mascot_actor/director_test` 沿用 + runtime 级重申 |
| 6.1-6~10 忙碌中断/序列/旧序列拒绝/重复无更新 | runtime_test（applyWork 门控 + publisher 判等） |
| 6.1-11~16 互动全周期/拖动/暂停恢复 | M1 interaction/director_test + runtime 手势用例 |
| 6.1-17~20 视口不越界/逆映射/双表面同快照 | `mascot_viewport_test`（§5.3 六条不变量） |
| 6.2 双舞台 widget 矩阵 | `mascot_stage_test`（命中/拖动/键盘区/滚动/不重建聊天页/状态保留） |
| 6.3 Kotlin 协议与几何 | `MascotPushTest`（合法/缺字段/未知版本/过期序列）、`MascotStageGeometryTest`（联合盒/命中路由） |
| 6.4 回归 | `flutter analyze` + `flutter test test/pets test/ui/pets`（实际路径）+ JVM pet.* + engine tests + 完整 CI |

## 11. 子阶段提交拆分（对应总方案 §7.1）

1. `mascot-02: logical world and viewport mapping`（§5 + 测试）
2. `mascot-02: production runtime and work-state adapter`（§4 + 测试）
3. `mascot-02: in-app dual actor stage behind dev flag`（§6.1 + widget 测试）
4. `mascot-02: v2 snapshot channel and Kotlin parse`（§7 + JVM 测试）
5. `mascot-02: android dual actor renderer adapter (gated)`（§6.2 + JVM 几何/路由测试）
6. `mascot-02: lifecycle unification and regression coverage`（§9 清单跑绿 + 收尾）

每个子阶段：实现 → 本地 analyze+test → push `ui-chuan-shui`（CI 全量验证）→
四项总结 → 下一子阶段。

## 12. 待用户确认的未决点

1. **生产默认关**（`pet.mascot_duo=false`，生产用户 M2 期间看不到双角色，直到
   MASCOT-03 素材接入才放开）——按总方案"不得用占位冒充正式美术"执行，请确认。
2. **后台活性**：接受"`nextIdle` 预告"方案（后台仍有 Dart 预排的闲置小动作）还是
   首版从简（后台静帧，最低功耗，预告字段仍预留协议位）？建议：**预告方案**（体验不倒退
   且合规）。
3. **聊天表面形态**：双角色活动带 = 激活 perch 上方一条带（沿用"站上沿"视觉，逻辑世界
   全域压缩进带内，行为仍是 2D 逻辑）；确认这与产品预期一致（另一选项是输入框上方更大
   的自由区，会占消息区留白）。
4. **传输**：`duo` 键随现有 `push` 通道（已验证兼容）；如你希望独立方法 `pushDuo` 请指出。
