# MASCOT-02 · M2-0 审计与设计（总方案第五部分执行）

> 阶段：MASCOT-02 · M2-0.4（**方案阶段，零代码改动**；本版吸收用户审查意见修订）
> 代码基线：`ui-chuan-shui` @ `f0107174`（用户复核的远端 HEAD；本地领先提交
> `6c4bfe80`（M2-0.3 初版）+ 本修订，网络恢复后按"仅快进"推送，绝不 force）
> 用途：总方案 M2-0.3 要求的七项产出 + 用户四项定案（§0）+ M2-0.4 修订记录（§13）。
> **批准后才进入 M2-1。**

---

## 0. 设计决策记录（用户已定案 · 2026-12-03）

| # | 决策 | 边界 |
|---|---|---|
| D1 | 生产默认开关关闭 | `pet.mascot_duo=false`。M2 阶段仅开发/测试环境启用；正式美术与动画资源接入并验收后才开放 |
| D2 | 后台活性采用 nextIdle 预告方案 | Dart 决定具体动作；Kotlin 只执行预先指定的动作，**不得自行随机抽取或决定行为** |
| D3 | 聊天页活动区 = 当前激活 Perch 上方 | 延续"站上沿"视觉，不侵占消息列表；**前提是先修正角色尺寸与坐标映射（§5.3）** |
| D4 | 传输沿用 `push(PetState.toMap())` | 顶层旧字段不变，新增可选 `duo` 字段；解析失败或开关关闭回退单宠；暂不新增 pushDuo |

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
（PetLayer 随机池、Kotlin `IdleRhythm`、tap 反应处的 `Random.Default` 选择）在双角色
路径激活时必须全部旁路。

## 2. 旧逻辑替换清单（M2-0.1，逐符号）

| # | 旧逻辑 | 位置（已核对 @f0107174） | 替代 | 拆除时机 |
|---|---|---|---|---|
| 1 | `_armIdle()` | pet_stage.dart:629–637 | Runtime 行为冷却（`MascotAutonomyPrefs.playful` 同语义） | MascotStage 激活分支不调用；旧分支保留至 MASCOT-06 清理 |
| 2 | `_idleDraw()` | pet_stage.dart:648–652 | `MascotAutonomyPrefs.gapFor`（20s–300s 钳制一致） | 同上 |
| 3 | `_idleTick()`（加权池/亲密过滤/去重） | pet_stage.dart:655–690 | `planMascotBehavior` 闲置决策 + `_decideIdle` 去重（M1 已测） | 同上 |
| 4 | `_armRoam()` | pet_stage.dart:639–644 | 行为冷却统一（wander 开关同语义） | 同上 |
| 5 | `_roam()`（8–20% 走动、六重守卫） | pet_stage.dart:700–737 | Director wander 决策 + viewport 禁区（守卫语义映射 §5.4） | 同上 |
| 6 | `_walked()`（回家逻辑） | pet_stage.dart:739–747 | 到达解析落位 + `_quietActionFor` 恢复 | 同上 |
| 7 | `PetLayer.random`（static Random） | pet_stage.dart PetLayer 类字段 | Runtime 注入单一 `Random`；Flutter/Kotlin 均不再持有行为随机 | 同上 |
| 8 | `_variant`/`_startVariant`/`_play`/`_onState` bonus | pet_stage.dart:588–624,749–760 | 快照 `currentAction` 权威 + `nextIdle` 预告（带失效令牌，§7.4） | 同上 |
| 9 | `PetPlayer` 的 IdleRhythm 闲置调度 | FrameClock.kt:52–69,101–114,147–166 | 快照 `nextIdle` 预告执行；`PetPlayer` 的**帧步进**（FrameClock 纯函数）保留给渲染 | Kotlin 双路径激活即旁路；旧路径保留至清理 |
| 10 | `IdleRhythm` 本身 | FrameClock.kt:52–69 | 同上（M2 只旁路不删，总方案 §6.4/7.3） | MASCOT-06 |
| 11 | `PetPush.fromMap` 单角色解析 | OverlayPolicy.kt:174–220 | **不替换**：顶层字段继续承载业务；新增 `duo` v2 解析并存（§7） | 长期并存（单宠=回退） |
| 12 | `PetOverlay.push` 单 actor 渲染分支 | PetOverlay.kt | 双路径门控：`duo` 有效且开关开 → MascotStageView；否则原路径 | 门控常在，原路径=回退 |
| 13 | 单 `PetView` 几何 | PetFrames.kt rest/held | 扩展 dual frames（per-actor rest/held + 窗口取联合盒），保留原单角色几何供回退 | 新增不替换 |

**明确不迁移/不删除**（总方案 §6.4/7.3）：`FrameClock`（纯帧数学）、`EdgeSnap`、
`OverlayWindowOwner`、`OverlayAccess`、`PetMenuView/Bubble/AskBar`、`ResultSilence`、
`pet_mood/pet_signals`（业务状态源）、iOS `IOSPetOverlay`（本阶段不触，开关默认关保证）。

## 3. 保留能力清单

- 业务状态：`PetMood` reducer 全部规则（优先级/minDisplay/autoReturn/doneHold）原样沿用；
  双角色只消费其输出，不建第二套归约器。
- 提醒链：气泡（`PetBubbleSwitcher`）、`AlertDelivery.pet`、`ResultSilence` 静默、
  审批/提问卡、「问一句」语音回退——全部继续走旧单宠 PetState 链（M2 不动）。
- 悬浮交互：拖动/吸边/位置锁定/暂停/菜单/通知动作/截图隐藏/熄屏暂停——由双渲染路径
  继承（窗口方案 A 保持单窗口，现有手势外壳不变）。
- 设置：`PetPrefs` 互动偏好（wander/playful/affection/idlePace/quiet）映射为
  `MascotAutonomyPrefs`（一一对应）；尺寸档/自定义高度沿用。
- 帧调度：`FrameClock.nextChange` 继续驱动"到帧才重绘"；Choreographer 循环保留。

## 4. MascotRuntime 设计（M2-1）

### 4.1 文件与职责

```
lib/pets/mascot/
  mascot_runtime.dart            # 唯一运行时：Director+时钟+发布器+事件队列+手势入口
  mascot_runtime_provider.dart   # 应用级 riverpod provider（keepalive 同 petOverlayBridgeProvider）
  mascot_work_state_adapter.dart # PetState → MascotWorkState + MascotBusinessContext（内部对象）
  mascot_runtime_clock.dart      # 稀疏调度：单一 Timer，按"最早期限"排下一次 tick
  mascot_snapshot_publisher.dart # 快照去重 + 分发（in-app ValueNotifier + overlay push 回调）
  mascot_viewport.dart           # §5 坐标映射（位置映射与绘制尺寸分离）
```

### 4.2 序列与纪元（修订：三类标识严格分离）

| 标识 | 产生 | 单调性 | 用途 |
|---|---|---|---|
| `workSeq` | `MascotWorkState.sequence`（适配器递增，仅当 PetState 语义变化） | Runtime 生命周期内单调 | **仅** Dart 侧 `applyWork` 拒绝过期业务状态；**不**用于快照排序 |
| `snapshotSeq` | Publisher 每发布一条快照 +1（Runtime 生命周期内从 1 起） | 同 epoch 内单调 | Android/Dart 判断快照新旧、nextIdle 令牌 |
| `runtimeEpoch` | Runtime 构造时随机 64 位 | 进程重启必变 | 区分 Runtime 生命周期；重启后旧快照/旧预告整体作废 |

- Kotlin 排序规则：`epoch != lastEpoch` → 采纳新纪元并重置；否则仅接受
  `snapshotSeq > lastSnapshotSeq`。**禁止用 workSeq 排序角色动作更新**。
- M1 现状偏差声明：`MascotDirector.sequence` 当前直接返回 `_work.sequence`、
  `MascotSnapshot.sequence` 同源——M2-1 重构为上表三标识（M1 的 `applyWork`
  门控语义保留为 workSeq 用途；受影响的 M1 测试随 M2-1 同步改写）。

### 4.3 调度：绝对时间移动（修订：废弃 dt 步进积分）

- **废弃** M1 的 `tick()` 步进模型（`dt = (now - last).clamp(0, 250)` + `_integrateMovement`
  逐帧推进）——它与稀疏调度不可兼容（3s 的移动只会推进 250ms，角色卡半路）。
- **移动改为绝对时间的三元组**（`MovementSpec`）：

```
from(x,y) / to(x,y) / departMs / etaMs        # etaMs = departMs + dist/speed
positionAt(t) = from + (to-from) × clamp((t−departMs)/(etaMs−departMs), 0, 1)
t ≥ etaMs ⇒ 位置恒等于 to（解析到达，无需步进）
```

- Director tick 职责（单一 Timer，只在必要时醒）：
  1. 到期到达：`etaMs ≤ now` 的移动 → 位置精确置 `to`、清目标、`onArrived`、
     `_applyPerformingPose`（互动转换）；
  2. `endIfElapsed`（互动演出结束）；
  3. 行为决策 `plan`；
  4. 发布快照。
- 下次 tick 时刻 = min(`plan.nextCheckMs`，最早未到期 `etaMs`，互动结束时刻)；
  外部事件（applyWork/手势/bindViewport）触发即时 tick。
- **暂停/拖动/viewport 切换前，必须先 `positionAt(now)` 解析真实落点**，再改状态
  （停走/跟随/换禁区），禁止用旧步进值近似。
- 渲染端（Flutter 与 Kotlin）用同一公式按 `capturedMs+departMs/etaMs` 插值；
  公式写进协议文档，双端一致性有测试（同输入同输出的黄金值断言）。
- M1 测试影响：`mascot_director_test` 中依赖 250ms 步进的移动用例（如
  "移动速度按 dt 积分"）随 M2-1 改写为绝对时间断言。

### 4.4 业务状态映射（M2-2）

| PetState | MascotWorkPhase | 备注 |
|---|---|---|
| idle / waking | idle（waking 另发一次性短反应） | 唤醒回应 |
| thinking | thinking | |
| working / juggling / sweeping / carrying | working | 与 A3 映射一致 |
| notification | notification | |
| attention | celebrating | 一次性；播完回最新真值 |
| error | error | 一次性 |
| sleeping | sleeping | |

- **MascotBusinessContext**（Runtime 内部对象）：`tier, active, foreground, canStop,
  quiet, reduceMotion, size`——供守卫与降级；**不进跨通道协议**（顶层 PetState.toMap
  已承载，Kotlin 从顶层读；避免双份真相——对总方案 M2-2.2 的精简偏离）。
- **一次性事件 MascotSignal**：`messageSent / taskStarted / taskPaused / taskStopped /
  taskFailed / taskCompleted / approvalWaiting / userTouched / userDragged`，
  来源为 `petEventBus` 既有 `PetEventKind` 映射（不新增事件源）；一次性播完回
  `applyWork` 最新真值；完成去抖沿用 PetMood `doneHold(1.5s)`。
- **workSeq 规则**：仅当 PetState 语义（state/tier/bubble 有无等）变化才递增；
  相同状态不递增、不推送（同旧 bridge 判等）。

### 4.5 手势入口（M2-3.3）

```
Runtime.handleTap(actorId)
Runtime.handleDragStart(actorId) / handleDragUpdate(actorId, surfacePx) / handleDragEnd(actorId, surfacePx)
Runtime.handleLongPress(actorId)   # M2 转发现有 PetMenu，不新建双菜单
```

- 手势坐标先 `viewport.toLogical`；`handleDragStart` 前 `positionAt(now)` 落点；
  拖动 = `stopActor`（清目标、中断相关互动，M1 语义）+ 逻辑坐标跟随；
  松手 `world.clamp` + 禁区拒绝（落禁区 → 吸最近合法点）+ `stampAction` 重置该角色
  冷却（不被随机决策立刻覆盖）。
- A/B 独立命中；拖 A 不动 B；点击互不误触（M1 已测 + widget 测试再验）。

## 5. 坐标模型（M2-0.4 修订：位置映射与角色绘制尺寸分离）

### 5.1 统一逻辑世界

- 固定 1600×800 逻辑单位；Director 永远只工作在逻辑坐标（位置/目标/速度/朝向/会话）。
- 角色逻辑外接框 56×72 仅作为**行为余量**参与 `world.accepts()`（目标提议的边界
  余量），**不再决定屏幕绘制尺寸与命中区**（修订核心：见 §5.3）。
- 互动会面间距常量修订：`pairSpacing = 48 → 64 = extent.width + 8`
  （旧值 48 < 外接框宽 56，两框必然重叠 8 逻辑单位——用户复核指出的真实缺陷；
  修复后必须带"旧参数重叠/新参数不重叠"回归测试）。

### 5.2 MascotViewport（不可变值对象；几何变化 = 重建 + 重新绑定）

```
class MascotViewport {
  Rect physicalBounds;             // 表面活动区（表面坐标系）
  double drawHeightPx;             // 角色目标绘制高度（真实 px，见 §5.3）
  double drawWidthPx;              // 按素材纵横比导出
  List<Rect> physicalForbidden;    // 表面禁区
  Offset toSurface(Offset logical) // 仅位置：全域适配（x/y 各自线性缩放）
  Offset toLogical(Offset px)      // 手势逆映射
  Rect actorRectAt(Offset logical) // 真实绘制外接框（脚点锚 baseline，居中 x）
  List<Rect> forbiddenLogical()    // 禁区逆映射 → 注入逻辑世界
}
```

- 聊天表面：`physicalBounds` = 激活 PerchSpot 上方活动带（D3 定案：延续"站上沿"）；
  `physicalForbidden` = `registry.avoids()` + composer 上沿间隙；`drawHeightPx` 由
  用户尺寸档决定（沿用单宠 `petDevicePixels` 口径：小/标准/大/自定义 × dpr）。
- 悬浮表面：`physicalBounds` = `EdgeSnap.safeArea` 内区域；`physicalForbidden` =
  状态栏/手势条/cutout；`drawHeightPx` 同口径（与 App 内同一档位，遵守 pets.md §2.10）。

### 5.3 位置映射 ≠ 角色尺寸（修订核心）

- **位置**：逻辑点 → `toSurface` 全域适配（保证逻辑世界每点在每表面都可见、可逆映射）。
  坐标缩放**只作用于位置**。
- **角色绘制尺寸**：由正式素材管线决定——`drawHeightPx = mascotDisplayHeight(size 档,
  dpr, asset.contentBox.h)`（与现有单宠像素口径一致，像素包整 bp、非像素包自由比）；
  `drawWidthPx = drawHeightPx × (asset.contentBox.w / asset.contentBox.h)`。
  **禁止用 `min(sx, sy)` 缩放角色**（旧设计会把聊天带里的角色压到 ≈6×8dp，已废弃）。
- **命中区/禁区/双人碰撞全部用真实绘制框**（`actorRectAt`），不再用逻辑 extent 推导。
- 角色脚点（baseline）锚定活动带下沿（D3"站上沿"的延续）；逻辑 y 只影响绘制的纵向
  微移（带内浮动），不影响离地。

### 5.4 双人碰撞：屏幕空间校验（修订核心）

- `meetingSpots` 必须**按真实绘制框**校验：
  `|screenX(a) − screenX(b)| ≥ (drawWidthA + drawWidthB)/2 + 2px`，且两框均完整落在
  `physicalBounds` 内、不与 `physicalForbidden` 相交。
- 校验在**当前激活 viewport** 上进行；带宽放不下两个真实尺寸 → `meetingSpots`
  返回 null，互动被拒绝（Dart 侧回退为观察动作），**绝不挤压、绝不重叠**。
- 逻辑世界侧保留 `pairSpacing(≥64)` 作为行为余量（无 viewport 参与的纯逻辑测试用）。
- 旧参数反例固定为回归测试：`extent 56×72 + pairSpacing 48` 必须被判定为重叠
  （防止回退）。
- 正式素材（MASCOT-03）接入后用真实 contentBox 重新校验（记录在 M3 验收清单）。

### 5.5 Viewport 几何更新接口（修订：落实具体接口，不再引用不存在的方法）

```
// MascotWorld（M2-1 实现；现状 bounds/forbidden 为 final，需放开 forbidden）：
class MascotWorld {
  Rect get bounds;                     // 逻辑界不变
  List<Rect> get forbidden;            // 只读视图
  void applySurfaceRestrictions(List<Rect> forbiddenLogical);  // 唯一更新入口（内部可变）
}

// Runtime（绑定/换绑流程）：
Runtime.bindViewport(MascotViewport? next):
  1. next == null（表面消失/页面销毁）→ 解绑渲染；排程仍按 §4.3 继续（快照照发，
     渲染端自然消失）；不重置任何状态。
  2. 否则：world.applySurfaceRestrictions(next.forbiddenLogical())
  3. 每个 actor：p = positionAt(now)（绝对时间解析落点）→ world.clamp(p)
  4. 现有 target 落入新禁区 → 清目标（原地停止）并请求即时 replan tick
  5. 互动 approaching/performing 中几何突变 → coordinator.interrupt()（总方案要求的
     正确中断路径），双方原地恢复安静姿态
  6. 记录 activeViewport = next，渲染端消费其映射
```

- 横竖屏/键盘/Perch 变化都表现为"重建 viewport + bindViewport"，Director 状态零重置。

### 5.6 数学不变量（全部进单元测试，对应总方案 6.1-17~20）

1. 任意逻辑点 `toSurface` 后 ∈ `physicalBounds`；`toLogical` 往返恒等（±1e-6）。
2. `forbiddenLogical()` 中任一 rect 上 `world.accepts` 恒假 → 决策目标永不落禁区。
3. **屏幕空间双人碰撞**：`meetingSpots` 通过时，两 `actorRectAt` 交集为空（含 2px 间距）；
   旧参数组合（56/48）必须判重叠——反例测试锁定。
4. 角色绘制框完整 ∈ `physicalBounds` 且与 `physicalForbidden` 无交。
5. 横竖屏/键盘/Perch 变化：逻辑位置与快照序列不变，仅映射与禁区变化（渲染位置连续
   跟变，非瞬移；状态零重置）。
6. 聊天↔悬浮切换：actor 行为字段逐字段相等（差异仅 allowed：forbidden 集、viewport
   派生量、capturedMs/snapshotSeq）。
7. `positionAt(etaMs) == to`（解析到达精确性）；暂停/拖动前的落点 == 渲染端该时刻
   插值点（双端一致性黄金值）。

## 6. 双表面接入

### 6.1 聊天页（M2-3）

```
PetStage（保留全部既有职责：PerchScope/Registry/Avoid/Cover/FocusReporter/
          bubble/menu/keepalive/headroom）
  └─ 行为渲染分支（pet.mascot_duo）：
       false → PetLayer（现状，安全回退）
       true  → MascotStage
            ├ MascotViewportBuilder(perch/avoids/尺寸档 → viewport, 几何变化即重建)
            ├ ActorRenderer(A) / ActorRenderer(B)（真实尺寸绘制 + MovementSpec 插值）
            ├ DualHitTestStack（A/B 独立命中 → Runtime 手势入口）
            └ SnapshotConsumer(petMascotSnapshotProvider)
```

- `petHeadroomProvider`/`registry.occupied`/`leading`/`petLayerShownProvider` 由
  MascotStage 等价发布（回归风险 §9.1–9.3）。
- 气泡/菜单/审批卡照旧走全局 PetState 链（本阶段不动）。
- 生产安全回退：D1 定案，`pet.mascot_duo=false` 默认，生产用户 M2 期间看不到双角色。

### 6.2 Android 悬浮层（M2-4/5）

- **窗口方案比较**（总方案 M2-5.1 要求）：

| 维度 | A：单窗口双 Actor 渲染对象 | B：双独立窗口 |
|---|---|---|
| 触摸穿透 | 现状 hit-box 守卫即可 | 两窗口空白区都需穿透，厂商行为风险 ×2 |
| 窗口所有权 | OverlayWindowOwner 单槽位（现状不变） | 需"原子双槽"所有权 + 同时移除语义（新风险） |
| 拖动/吸边 | 扩展为"拖单 actor"，落点按 §5.4 屏幕校验 | 天然独立，但吸边后互动对齐要跨窗口算 |
| 互动对齐 | 同一坐标系天然对齐 | 位置联动 = 高频 WindowManager 更新 |
| 气泡/菜单层级 | 现状单套 | 需定锚定角色、层级抖动 |
| 帧率/功耗 | 一窗口一次 Choreographer | 双窗口双失效区 |
| **结论** | **选 A**（系统交互面最小） | 留 MASCOT-05 再评估 |

- **结构**（不复制 PetOverlay 单例）：

```
PetOverlay（编排/窗口生命周期/手势外壳：现状不动）
  └─ 双路径门控：MascotPush 解析成功 && runtimeEpoch 新 && pet.mascot_duo
       ├ MascotStageView（新）
       │    ├ ActorView A / B（PetPlayer 帧步进只播快照指定动作 + nextIdle 有效预告；
       │    │    IdleRhythm 旁路；软件 Canvas，透明链路与现状同）
       │    ├ DualHitRouting（按两 actor 命中框路由 tap/drag → 转发 Dart）
       │    └ 窗口几何 = rest 盒(A∪B)，held 按联合长出（PetFrames dual 扩展）
       └ else → 现状单 PetView（安全回退）
```

- 帧调度复用 `FrameClock`/Choreographer"到帧才重绘"；熄屏/省电 dimmed 语义沿用
  OverlayMachine（`userPaused`/`PAUSED` 不变）。

## 7. 协议字段设计（M2-4，duo v2）

### 7.1 传输（D4 定案）

- 沿用 `push(PetState.toMap())` 顶层新增可选键 `duo`（M1 已实测 Kotlin 忽略未知键并
  有 JVM 测试锁定）；不新增 pushDuo。
- 顶层业务键继续承载 quiet/reduceMotion/canStop/size/tier/…；`duo` 内不重复。

### 7.2 duo v2 结构（修订：三标识 + 插值参数 + 带令牌预告）

```jsonc
{
  "v": 2,
  "epoch": "18446744073709551615",   // runtimeEpoch（十进制字符串，uint64）
  "workSeq": 41,                      // 业务状态版本（仅 Dart 门控；Kotlin 不用它排序）
  "seq": 1024,                        // snapshotSeq（Kotlin 判快照新旧 + nextIdle 令牌）
  "work": "working",
  "capturedMs": 1733200000000,
  "actors": {
    "a": { "x":.., "y":.., "tx":.., "ty":..,          // v1 字段保留
           "departMs": .., "etaMs": ..,               // MovementSpec（静止时缺省）
           "nextIdle": {"action":"idle_look_around","inMs":42000,"seq":1024}, // 可缺省
           "facing":.., "action":.., "state":.., "pref":.., "personality":.., "lastActionMs":.. },
    "b": { ... }
  },
  "pair": { ...v1 互动会话，phase 语义不变... }        // 可缺省
}
```

- 解析：`v != 2` 或 `epoch` 非法 → 丢弃 duo 回退单宠并记日志；字段缺失/非法 → 安全
  缺省；整包非法 → 丢弃。解析失败绝不崩溃、绝不画错误图。
- **Kotlin 采纳规则**：`epoch != lastEpoch` → 采纳并重置；否则仅 `seq > lastSeq` 采纳。
  `workSeq` 不参与采纳/排序。

### 7.3 发送频率（M2-4.3）

- Publisher 仅在快照 `!=` 上一条时发送；移动中不推送（MovementSpec + 双端插值）；
  到达/决策/互动/工作变化才推。无周期性位置脉冲；每条 <2KB，量级与现状单宠推送相当。

### 7.4 nextIdle 预告与失效（修订：令牌 + 六类失效触发）

- 预告令牌 = 发布它的快照 `seq`（+所在 `epoch`）。**Kotlin 执行条件**（全部满足）：
  1. 令牌 `seq == lastSeq` 且 `epoch == lastEpoch`（即没有更新的快照到达）；
  2. 到点时仍处 duo 模式且悬浮层显示中；
  3. 顶层 `quiet/reduceMotion` 未禁止动画（现状 dimmed/静帧语义优先）。
- **失效触发（任一发生，Director 下一条快照即省略 `nextIdle`）**：
  1. 新工作状态（workSeq 变化，含 idle→busy、busy→idle）；
  2. 用户暂停（`setPaused(true)` / 通知动作暂停）；
  3. 随机互动关闭 / 亲密开关变化 / reduceMotion 开启；
  4. 用户拖动任一角色；
  5. 进入新的互动会话（approaching 起）；
  6. 悬浮层关闭、或表面切回聊天页（viewport 换绑）。
- Kotlin 侧兜底：收到不含 `nextIdle` 的新快照 → 取消任何待执行预告；`epoch` 变化 →
  全部作废。**任何情况下 Kotlin 不得自行挑选动作**（D2）。
- 过期防御测试：预告到点前来了新快照（含/不含 nextIdle 两种）、预告到点前暂停、
  到点时已切回聊天页。

### 7.5 过渡兼容（M2-4.4）

- `duo` 有效且开关开 → 双路径；否则单宠路径。两路径互斥，不存在双行为并跑。
- 单宠路径的 PetPlayer/IdleRhythm 原样保留（回退 + 回退路径的点击反应仍需它）。

## 8. 新增/修改文件清单（M2-1~M2-6 预计）

```
新增 Dart：lib/pets/mascot/{mascot_runtime,mascot_runtime_provider,
           mascot_work_state_adapter,mascot_runtime_clock,
           mascot_snapshot_publisher,mascot_viewport}.dart
           lib/ui/pets/mascot_stage.dart
新增 Kotlin：pet/MascotPush.kt、pet/MascotStageView.kt（+PetFrames dual 扩展）
修改：pet_stage.dart（渲染分支+开关）、pet_overlay_bridge.dart（快照推送挂接）、
      PetOverlay.kt/PetView.kt（门控+双渲染挂接）、pet_prefs.dart（pet.mascot_duo）、
      mascot_world.dart（applySurfaceRestrictions + pairSpacing 64）、
      mascot_director.dart/snapshot.dart（epoch/seq 拆分 + MovementSpec）、
      home_shell.dart/web_home.dart（runtime keepalive）
dev 资源：assets/pets/mascot-dev/（测试小人形图集，仅 dev/测试路径加载）
新增测试：test/pets/mascot_runtime_test.dart / mascot_viewport_test.dart /
          mascot_work_adapter_test.dart / mascot_stage_test.dart(widget)；
          Kotlin MascotPushTest.kt / MascotStageGeometryTest.kt
```

## 9. 回归风险清单（按危害排序）

1. **聊天列表留白契约**：`petHeadroomProvider`（chat_list.dart:871、transcript:290 消费）
   必须由 MascotStage 等价发布。
2. **`registry.occupied`/`leading`**：activity_strip 鲸尾隐藏、empty_state 头像淡出依赖。
3. **keepalive**：runtime/publisher 随 home_shell/web_home 常驻（为 runtime 加
   pet_overlay_keepalive_test 同款防线）。
4. **气泡提醒链**：`AlertDelivery.pet` 依赖"宠物在屏上"判定，MascotStage 激活时判定
   必须继续为真。
5. **低端机开关**：`performance_policy.petEnabled=false` → Runtime 不启动。
6. **web 模式**：维持现状隐藏桌面宠（Runtime 可运行，悬浮推送空操作）。
7. **reduceMotion/系统动画关**：行为决策照旧、渲染静帧（旧 `_reduced` 语义）。
8. **iOS**：不触；开关默认关 + 平台判断，iOS 恒走旧路径。
9. **A4 悬浮增强**（暂停/锁定/通知动作）在双路径下继续可用。
10. **既有测试与金图**：开关默认关保证默认路径不变；`mascot_director_test` 中 dt 步进
    类移动用例随绝对时间化改写（§4.3）；`mascot_world_test` 会面间距用例随 64 修订。

## 10. MASCOT-02 测试映射（对应总方案 6.1–6.4）

| 总方案要求 | 落地测试 |
|---|---|
| 6.1-1/2 单例 Runtime、页面重建不新建 Director | `mascot_runtime_test`（provider 重建比对实例） |
| 6.1-3~5 A/B 独立、互不带动 | M1 actor/director 测试沿用 + runtime 级重申 |
| 6.1-6~10 忙碌中断/workSeq 门控/旧序列拒绝/重复无更新 | runtime_test（`epoch+workSeq+seq` 三标识各自用例） |
| 6.1-11~16 互动全周期/拖动/暂停恢复 | M1 interaction/director + runtime 手势用例（含"拖动前解析落点"） |
| 6.1-17~20 视口不越界/逆映射/双表面同快照 | `mascot_viewport_test`（§5.6 七条不变量 + 旧参数重叠反例） |
| 绝对时间移动 | `mascot_runtime_clock_test`（长走 3s 单 tick 到达/暂停前落点/双端插值黄金值） |
| nextIdle 失效矩阵 | `mascot_runtime_test` + `MascotPushTest`（§7.4 六触发 + 三执行条件 + 过期防御） |
| 6.2 双舞台 widget 矩阵 | `mascot_stage_test`（命中/拖动/键盘区/滚动/不重建聊天页/状态保留） |
| 6.3 Kotlin 协议与几何 | `MascotPushTest` / `MascotStageGeometryTest`（联合盒/命中路由/真实尺寸校验） |
| 6.4 回归 | `flutter analyze` + 桌宠全量 + JVM pet.* + engine tests + 完整 CI |

## 11. 子阶段提交拆分（对应总方案 §7.1）

1. `mascot-02: logical world, viewport mapping and display sizing`（§5 + 测试，含
   world.applySurfaceRestrictions / pairSpacing 64 / 真实尺寸绘制口径）
2. `mascot-02: production runtime, absolute-time movement and work adapter`（§4 + 测试）
3. `mascot-02: in-app dual actor stage behind dev flag`（§6.1 + widget 测试）
4. `mascot-02: v2 snapshot channel and Kotlin parse`（§7 + JVM 测试）
5. `mascot-02: android dual actor renderer adapter (gated)`（§6.2 + JVM 测试）
6. `mascot-02: lifecycle unification and regression coverage`（§9 清单跑绿 + 收尾）

每个子阶段：实现 → 本地 analyze+test → **fetch 核验远端 → 仅快进推送**（绝不 force，
远端有他人新提交则先合并）→ CI 验证 → 四项总结。

## 12. 推送状态声明（如实）

- M2-0.3 初版 `6c4bfe80`：2026-12-03 00:13 本地推送循环报告成功且当次 `ls-remote`
  返回 `6c4bfe80`；**但用户随后复核远端 HEAD 仍为 `f0107174` 且 GitHub 找不到该提交**。
  两次证据矛盾，当前网络无法复核，**以用户复核为准：按未推送处理**。
- 矛盾的可能解释（待证）：存在其他会话/窗口对分支做过回退操作。已列入备忘录教训：
  推送验证必须"推后即时 ls-remote + 稍后复核"双确认，且与用户核对口径为准。
- 本修订（M2-0.4）将与 `6c4bfe80` 一并按 §11 的安全推送流程交付。

## 13. M2-0.4 修订记录（响应审查意见）

| 审查意见 | 修订落点 |
|---|---|
| seq 一符号三用 | §4.2 三标识表（workSeq/snapshotSeq/runtimeEpoch）、§7.2 协议、§10 测试映射 |
| 稀疏调度与 dt 步进冲突 | §4.3 绝对时间 MovementSpec，废弃 `dt.clamp(0,250)` 步进；暂停/拖动/换绑前解析落点；M1 测试改写声明 |
| 全域压缩把角色缩到 ≈6×8dp | §5.3 位置映射与绘制尺寸分离；drawHeightPx 走正式素材管线口径；命中/禁区/碰撞用真实框 |
| pairSpacing 48 < 宽 56 必重叠 | §5.1 常量 48→64、§5.4 屏幕空间碰撞校验 + 拒绝互动路径 + 旧参数反例测试 |
| `replaceAllForbidden` 不存在 | §5.5 落实 `MascotWorld.applySurfaceRestrictions` + `Runtime.bindViewport` 六步流程 |
| nextIdle 缺失效机制 | §7.4 令牌（seq）+ 六类失效触发 + Kotlin 执行条件与兜底 |
| 四项待确认 | §0 决策记录（D1–D4 用户定案） |
