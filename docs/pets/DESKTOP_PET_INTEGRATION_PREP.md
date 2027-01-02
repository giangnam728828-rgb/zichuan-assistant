# 桌宠模块：集成前置阶段报告

**文档编号：** 集成前置（不占用 Phase 0–6 编号）
**适用总方案：** `DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md`（06 号）
**执行日期：** 2026-12-13
**本阶段性质：** 只读分析与文档，未修改任何生产代码
**结论：** 前置阶段 10 项交付物已完成；Phase 0 执行门禁 **未通过**，卡在素材与授权决策（R08 / R17），需人工决断后方可启动。

---

## 0. 本阶段边界

本阶段只做四件事：

1. 核实真实基线（远端 + 本地 + 工作区）。
2. 六个功能提交逐项审查，给出取舍判定。
3. 用实测反证 P1–P7 的"已完成"程度，防止把模型层当成生产闭环。
4. 冻结协议、Token 生命周期、兼容策略、测试清单、回滚条件。

本阶段**没有**修改 Dart / Kotlin / Manifest / Gradle / CI 的任何一行。所有结论均可由仓库命令复现。

---

## 1. 基线记录

### 1.1 远端

| 分支 | HEAD | 与方案声明是否一致 |
|---|---|---|
| `ui-chuan-shui` | `98fe46b8b27aa2e634f5ef85910771089fe243e8` | 一致 |
| `feat/pet-p1-p7` | `1988ab5bbc64496dbdb82dec653c6b5ffd560c68` | 一致 |
| `main` | `18774439e3e7fb8132a4f7df41b5918fb47fb9fb` | 未参与本模块 |

### 1.2 共同祖先

```
git merge-base 98fe46b8 1988ab5b  →  98fe46b8b27aa2e634f5ef85910771089fe243e8
```

功能分支从 `ui-chuan-shui` 当前 HEAD 直接拉出，**没有落后**，主线也**没有新增提交**。这是本次集成最有利的条件：不需要 rebase，不存在主线漂移冲突。

### 1.3 本地工作区

| 项 | 值 |
|---|---|
| 本地路径 | `/root/work/base`（git worktree） |
| 检查时所在分支 | `feat/pet-p1-p7` |
| 本地 HEAD | `1988ab5bbc64496dbdb82dec653c6b5ffd560c68` |
| `git status --short` | 空（干净） |
| ahead / behind（对 `origin/ui-chuan-shui`） | `0 / 6` |
| 未推送提交 | 无（`origin/feat/pet-p1-p7` 已同点） |
| 未跟踪文件 | 无 |

> 说明：`/root/work/zichuan-assistant` 是另一 worktree，停在 `main@18774439`，与本模块无关，未触碰。

### 1.4 与方案声明的差异

无。三处 SHA 全部对齐。R21（本地工作区状态未知）在本环境下**已获得证据**，可在风险表中从"未知"降级为"已核实"，但**不得**标记为已解除——因为这只证明当前这台机器，不证明其他协作者环境。

---

## 2. 六提交集成矩阵

### 2.1 总览

| # | 提交 | 主题 | 变更量 | 判定 |
|---|---|---|---|---|
| 1 | `8e5ca335` | Phase -1 设计文档 | 5 文件 / +2748 | **部分保留**（需按 06 号方案重写后再入主线） |
| 2 | `7117684b` | P1/P7 展示投影与三布局协议解析 | 7 文件 / +1471 | **部分保留**（协议层保留，渲染消费缺失） |
| 3 | `22e85e6f` | P2/P3/P4 执行实例、版本、生产者门控 | 11 文件 / +428 −24 | **核心保留 + 需补完** |
| 4 | `d10e8762` | P5/P6 位置模型、关漫游、拖动取消 | 7 文件 / +1033 −7 | **部分保留**（App 内生效，需加固） |
| 5 | `5d98c4cf` | CI 兼容基线门禁调整 | 1 文件 / +2 −2 | **需重新设计**（门禁被单向削弱） |
| 6 | `1988ab5b` | Overlay 自由停留与旧 dock 迁移 | 3 文件 / +98 −7 | **部分保留**（仅角色窗口，外围面板未改） |

### 2.2 逐提交判定与依据

#### 提交 1：`8e5ca335` — Phase -1 设计文档

- 内容：`docs/pets/` 下 5 份文档（ROADMAP 660、INTEGRATION_PLAN 553、PHASE_MINUS1_REVIEW 510、RISK_REGISTER 336、VISUAL_PROTOCOL 689）。
- 主线状态：`ui-chuan-shui` 的 `docs/` 下**没有** `pets/` 目录，全部为新增，无冲突。
- 问题：
  1. 该版 RISK_REGISTER 只有 **R01–R21**，与 06 号方案要求的 **R01–R26** 编号体系不一致。
  2. 文档中若干"设计结论"在功能分支中并未实现（例如三层状态架构只有第一、二层，第三层视觉表现未接线）。
- 判定：**部分保留**。文档搬入主线时必须改写为"设计版本 + 适用 commit + 已实现/未实现 + 测试证据"四段式，不能原样复制（06 号方案 §11 明文要求）。

#### 提交 2：`7117684b` — P1/P7

- 新增：`pet_visual.dart`(371)、`pet_presentation.dart`(484)、`PetVisual.kt`(140)、`pet_pack.dart` +22、`PetPack.kt` +7。
- **可保留部分**：纯解析与纯投影，无副作用，不订阅业务事件，符合"Adapter 纯函数"原则。
- **实测缺陷**：
  ```bash
  grep -rn "pet_visual.dart\|PetVisual\b" app/lib --include=*.dart
  # 只有 pet_pack.dart / pet_presentation.dart / pet_presentation_controller.dart 引用
  # PetStage、PetSprite、PetSheets 全部为零引用
  ```
  `visual` 被解析进 `PetPack.visual` 后**没有任何渲染器读取**。`layout`、`canvas`、`anchor`、`hitBox`、`clip` 只存在于内存对象里。
- 判定：**部分保留**。协议解析并入主线；渲染消费留待 Phase 1/3/4。

#### 提交 3：`22e85e6f` — P2/P3/P4

- 新增 `PresentationGate.kt`，改造 `PetOverlay.push(args, token)`、`PetOverlayPlugin` 的 `push` 分支、`PetOverlayProbe`、`OverlayPolicy.PetPush` 增加 6 个展示字段、新增 `pet_presentation_controller.dart`。
- **真实生效部分**（这是六个提交里唯一形成生产闭环的一块）：
  ```kotlin
  // PetOverlay.kt
  if (!presentationGate.owns(token)) return
  if (!presentationGate.accept(token, p.revision)) return
  ```
  旧 Engine 拿旧 token 推送会被 `owns()` 拒绝；乱序 revision 会被 `accept()` 拒绝。**producerToken 与 presentationRevision 两个门控是真实生效的。**
- **未生效部分**：
  ```bash
  grep -rn "overlayClip\|displayState\|clipToken\|runGeneration" \
    app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/ \
    | grep -v "PetVisual.kt\|OverlayPolicy.kt\|PresentationGate.kt\|Test"
  # 仅剩 PetOverlay.kt:296 的 revision
  ```
  `PetPush` 解析出的 `displayState / layout / overlayClip / clipToken / runGeneration` **全部无人消费**。`PetPlayer`（位于 `FrameClock.kt`）没有 token 参数，`setState()` 也不接收 token。
- **Controller 侧**：`endTap(String token)` 已定义，但唯一调用者是 Controller 内部 600 ms 的 `_tapTimer`：
  ```dart
  _tapTimer = Timer(const Duration(milliseconds: 600), () { ... });
  ```
  这不是"播放完成回调"，是定时兜底。06 号方案 §5.3 已点名这一点。
- 判定：**核心保留 + 需补完**。门控代码原样保留；`clipToken` 接入播放器、`runGeneration` 参与过期判断必须在 Phase 2 补齐。

#### 提交 4：`d10e8762` — P5/P6

- 新增 `pet_position.dart`(370)、`PetPosition.kt`(253)，改 `pet_prefs.dart` +28（`positionV2` 键）、`pet_stage.dart` +108。
- **App 内真实生效**：`roamEnabled` 判断、`_homeShare()`、`_migratePosition()`、`_onDragCancel()`、`Listener(onPointerCancel)`。
- **实测缺陷**：
  1. `PetStage` 只在 `noteTap()` 一处读 presentation，**不 watch**，layout/clip/mood 未进入 App 内渲染（Phase 3 解决）。
  2. `_onDragEnd` 采用"`_dragCancelled` 标记 + `addPostFrameCallback` 延迟一帧提交"：逻辑正确性依赖帧调度顺序，属可用但脆弱的实现。Phase 3 应改为在手势层直接区分 `onPanEnd` 与 `onPanCancel`（Flutter 3.50 在 pointer cancel 时会走 `onPanEnd`，此为实现难点，需保留现方案作为兜底）。
  3. `PetPosition.kt` 在本提交只被测试引用，**无生产调用**；真正的接线在 `1988ab5b`。
- 判定：**部分保留**。位置模型与 App 内行为保留，拖动取消方案加固。

#### 提交 5：`5d98c4cf` — CI 兼容基线

- 变更：
  ```diff
  - if: startsWith(github.ref, 'refs/tags/v') || github.event_name == 'workflow_dispatch'
  + if: startsWith(github.ref, 'refs/tags/v')
  ```
- 事实背景：`workflow_dispatch` 触发时该步骤比较"2.3.0 APK 的 baseId"与"本次 runtime baseId"，只要 runtime 重新生成就必然不等，导致任何手动构建都失败。该门禁本意是**发布兼容性**检查，不是每次出包都跑。
- **问题**：改完之后，手动构建**完全没有**兼容性校验入口。这不是"削弱到合理"，是"从过严走到没有"。06 号方案 §8.1 要求区分"硬门槛 / 非阻塞 / 跳过"，R17 明确要求"tag 专属兼容性检查的发布门禁"——tag 强制是对的，但应保留手动可选入口。
- 判定：**需重新设计**。建议：
  ```yaml
  on:
    workflow_dispatch:
      inputs:
        compat_check:
          description: 'Run runtime compatibility baseline'
          type: boolean
          default: false
  ...
  if: startsWith(github.ref, 'refs/tags/v') || inputs.compat_check
  ```
  这样 tag 强制、手动可选、默认不阻塞出包。

#### 提交 6：`1988ab5b` — Overlay 自由位置

- 改造 `PetOverlay`：新增 `positionV2` / `freePositioning` / `adoptPosition()` / `restPlacement()` / `toPetArea()`，替换 3 处 `EdgeSnap.position(dock, ...)`。
- **真实生效**：`visual.roam == false` 的新角色，松手走 `PetPositionResolver.fromRelease()` 并写 `positionV2`，不再 `dockFor`。旧包 `visual == null` 时 `freePositioning = false`，仍走 dock。
- **实测缺陷**（06 号方案 §7.3 已点名）：
  ```bash
  grep -n "dock.side" PetOverlay.kt
  # 1506  气泡：Bubble... dock.side
  # 1679  菜单：... dock.side
  # 1894  AskPlace.width(pet, dock.side, ...)
  # 1896  AskPlace.beside(pet, dock.side, ...)
  ```
  新角色自由停在屏幕中央时，`dock.side` 仍是**默认右**，气泡/菜单/问一句会从错误方向展开，可能越界。这是真实用户可见缺陷，必须在 Phase 4 修。
- 判定：**部分保留**。

---

## 3. 反证：P1–P7 的真实完成度

为避免"模型存在 = 功能完成"的误判，本节给出四条可复现的反证。

| # | 断言 | 复现命令 | 实测结果 | 结论 |
|---|---|---|---|---|
| 1 | App 内渲染使用新协议 | 在 `pet_stage.dart` 检索 `PetPresentationState` 与 `overlayClip` | 仅 1 处 `noteTap()` | 未接入 |
| 2 | Overlay 渲染使用新协议 | 在 `PetOverlay.kt` 检索 `displayState`、`layout`、`overlayClip` | 0 处（除 revision） | 未接入 |
| 3 | clipToken 进入播放器 | `grep -n "token" FrameClock.kt` | 0 处 | 未接入 |
| 4 | 气泡方向跟随自由位置 | `grep -n "dock.side" PetOverlay.kt` | 4 处 | 未适配 |

因此：

> **P1–P7 交付的是"协议层 + 门控层 + 位置模型 + 测试"，不是"新桌宠已可用"。**
> 新桌宠在 UI 主线上的实际显示效果，与基线相比**没有任何变化**——因为没有任何 renderer 读取新协议。

这条结论必须写进任何对外汇报，防止把 CI 绿灯当成功能完成。

---

## 4. 文件级迁移清单

### 4.1 可直接并入（低风险）

| 文件 | 来源提交 | 说明 |
|---|---|---|
| `app/lib/pets/pet_visual.dart` | 7117684b | 纯解析 |
| `app/lib/pets/pet_presentation.dart` | 7117684b | 纯投影 |
| `app/lib/pets/pet_presentation_controller.dart` | 22e85e6f | 状态持有，需补真实回调 |
| `app/lib/pets/pet_position.dart` | d10e8762 | 纯模型 |
| `app/lib/pets/pet_prefs.dart`（`positionV2` 增量） | d10e8762 | 新增键，旧键不动 |
| `android/.../pet/PetVisual.kt` | 7117684b | 纯解析 |
| `android/.../pet/PetPosition.kt` | d10e8762 + 1988ab5b | 纯模型 |
| `android/.../pet/PresentationGate.kt` | 22e85e6f | 门控，已验证 |

### 4.2 修改后并入（中风险）

| 文件 | 需改动 |
|---|---|
| `app/lib/pets/pet_pack.dart` | `visual` 字段保留；`roamEnabled` getter 语义确认（`visual == null → true`） |
| `android/.../pet/PetPack.kt` | 同上 |
| `app/lib/pets/overlay_channel.dart` | `pushPresentation()` 保留；确认旧 `push()` 路径仍存在且不被删（旧包兼容） |
| `app/lib/pets/pet_overlay_bridge.dart` | 保留 `pushPresentation` 监听；确认不会再产生第二条业务订阅 |
| `app/lib/ui/pets/pet_stage.dart` | Phase 3 重写渲染消费；拖取消方案加固 |
| `android/.../pet/OverlayPolicy.kt` | `PetPush` 新增 6 字段保留；`schemaVersion != 1` 整体忽略策略保留 |
| `android/.../pet/PetOverlay.kt` | Phase 4 接入 `layout/clip/token`；修 4 处 `dock.side` |
| `android/.../pet/PetOverlayPlugin.kt` | 门控分支保留 |
| `android/.../pet/PetOverlayProbe.kt` | `pushProbe` 保留（调试通道，绕过门控是刻意设计） |

### 4.3 需重新实现

| 文件 | 原因 |
|---|---|
| `.github/workflows/android.yml` | 兼容门禁从"过严"改到"完全没有"，需按 §2.2 提交 5 的建议重做 |

### 4.4 文档

| 文件 | 处理 |
|---|---|
| `docs/pets/DESKTOP_PET_*.md`（5 份） | 搬入主线后按 06 号 §11 重写为"设计版本 + 适用 commit + 实现状态 + 测试证据" |
| `docs/pets/DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md` | 本次已作为总纲纳入主线分支 |
| `docs/pets/DESKTOP_PET_RISK_REGISTER.md` | 已重写为 R01–R27 版本 |
| `DESKTOP_PET_AUDIT_ADDENDUM.md` | **本环境不可见**，见 §7.3 证据缺口 |

### 4.5 不应进入主线

无。六个提交没有需要整体丢弃的内容，最差也是"需重新设计"。

---

## 5. 协议冻结确认

以下为实施前冻结口径，Dart 与 Kotlin 逐条对齐。

### 5.1 Visual 协议

| 字段 | 类型 | 约束 | 默认 / 降级 |
|---|---|---|---|
| `schemaVersion` | int | 必须 `== 1` | 其他值 → **整个 visual 块忽略**，回落旧渲染 |
| `roam` | bool | 可选 | 缺省 `false`（有 visual 即视为新角色） |
| `layouts` | map | 键必须 ∈ `{standing, clipboard, typing}` | 未知键忽略 |
| `layouts.*.canvas` | `{w,h}` | 正整数 | 缺失 → 该 layout 不可用 |
| `layouts.*.anchor` | `{x, baseline}` | 有限数值，`0 ≤ x ≤ w` | 缺失 → 继承顶层 `anchor` |
| `layouts.*.contentBox` | `{x,y,w,h}` | `w>0, h>0`，需在 canvas 内 | 缺失 → 继承顶层 `contentBox` |
| `layouts.*.hitBox` | `{x,y,w,h}` | 同上 | 缺失 → 用 `contentBox` |
| `clips.*.anim` | string | 必须存在于 `animations` | 不存在 → 该 clip 丢弃 |
| `clips.*.ms` | int | 正整数 | 缺失 → 用动画总时长 |
| `clips.*.loop` | bool | 可选 | 缺省 `false` |
| `expressions` | map | 键 ∈ mood 枚举 | 未知键忽略 |
| `startMs` | int | 正整数 | 缺省 `1200` |

**双端一致性硬要求：**

- 数值一律按字符串原样解析为 `double`（Kotlin `toDoubleOrNull()` / Dart `num.toDouble()`），**不做 round、不做 truncate**。
- 拒绝字符串形式的数字（`"320"` 不接受）。
- 拒绝 `NaN` / `Infinity`。
- 未知枚举返回 `null`，由调用方决定降级，**不得**静默填默认值。
- clamp 只在"渲染前换算"发生，不写回解析结果。

### 5.2 PetPosition 协议

| 字段 | 约束 |
|---|---|
| `schemaVersion` | `== 1` |
| `surface` | `{floating, perch}` |
| `normalizedCenterX/Y` | `[0,1]`，非有限值 → 整体丢弃 |
| `restWidthDp/HeightDp` | `> 0` |
| `safeAreaVersion` | 字符串，变更时触发重映射 |
| `ySource` | `{user, derived}`，`perch` 下必须 `derived` |
| `origin` | `{userDrag, migration, default}` |
| `migrationState` | `{none, pending, done}` |
| `updatedAt` | epoch ms |

损坏 JSON / 越界值 → 回退默认位置，**不抛异常**，**不清空旧键**。

### 5.3 同会话重试边界（重要）

现状：PetSignals → PetMood 的转换链**没有** attemptId，也没有"第几次执行"的概念。`runGeneration` 只能用 `host | sessionId | runStartedAtMs` 合成。

这意味着：

- 两次执行之间**必须能观察到 `running: false → true` 的边**，才能产生新 generation。
- 若同一会话内两次执行**无间隙**（前一次未落 idle 就进下一次），generation **不会变**。
- 此时唯一防线是 `clipToken`（片段级）与 `displaySinceMs`（展示级）。

**结论：不得宣称"已解决同会话快速重试"。** 若要真正解决，需上游在 Session 事件中提供 `attemptId`——这属于冻结模块（Session 业务语义），必须单独立项。

---

## 6. Token 生命周期

### 6.1 四个标识的边界

| 标识 | 产生者 | 存储 | 失效条件 | 消费者 |
|---|---|---|---|---|
| `runGeneration` | Dart Adapter | 随快照 | 观察到新 `running` 边 | Dart 侧过期判断（Phase 2 接入播放器） |
| `presentationRevision` | Dart `PresentationRevisionTracker` | Dart 持有 + 原生 `PresentationGate` | 内容变化时自增 | 原生 `accept()` |
| `clipToken` | Dart `ClipTokenSequence` | 随快照 | start/replace/cancel | Dart 回调校验（Phase 2 补真实回调） |
| `producerToken` | 原生 `OverlayProducerOwner.attach()` | 原生 | detach | `PetOverlayPlugin` + `PetOverlay.push` |

### 6.2 生命周期时序

```
Engine attach
   → OverlayProducerOwner.attach() 返回 token T1
   → PresentationGate.attach(T1)：producer=T1, lastRevision=-1, hasRevision=false
   → PetOverlayPlugin 记下 producerToken = T1

Dart 推送
   → push(payload)
   → owns(T1)? 否 → error("overlay_detached")，Dart 侧吞掉 PlatformException
   → accept(T1, rev)? rev==null → 仅当 !hasRevision 时通过
   → rev <= lastRevision → 丢弃

Engine detach
   → detach(T1)：producer=0, lastRevision=-1, hasRevision=false
   → 之后任何 T1 推送 → owns()=false → 丢弃

新 Engine attach
   → attach(T2)：全部重置
   → Dart 侧必须重新推送完整快照（不能依赖旧值）
```

### 6.3 必须补齐的三处

1. **`clipToken` 进播放器**：`PetPlayer.setState()` 需带 token，`FrameClock` 的帧回调携带 token，回调处比对"当前 token"。
2. **`runGeneration` 进过期判断**：one-shot 结束时若 `runGeneration` 已变，只清视觉不清业务。
3. **真实播放结束通知**：Kotlin `PetPlayer` 在 one-shot 末帧回调 Dart（`dsh/pet_overlay` → `clipDone`），Dart 用 `clipToken` 校验。当前只有 600 ms timer 兜底，**不可作为最终实现**。

---

## 7. 兼容策略与证据缺口

### 7.1 旧包分流

| 条件 | 渲染路径 | 漫游 | 位置 | 面板方向 |
|---|---|---|---|---|
| `pack.json` 无 `visual` | 旧 `PetSprite` / `PetView` | **保留** `_armRoam()` | 旧 `pet.position` / `dockSide+dockY` | 旧 `dock.side` |
| `pack.json` 有 `visual` 且 `roam:false` | 新 Renderer | 关闭 | `positionV2` | 新几何（Phase 4） |
| `pack.json` 有 `visual` 但 `roam:true` | 新 Renderer | **开启** | `positionV2` | 新几何 |

**关键约束：**
- `PetLibrary` / `PetArchive` / `Validator` 一行不改。
- 导入 ZIP 仍只保留 `pack.json` + 点名的 sheet，命名不得含 `/`。
- `pack.json` 顶层字段不得改名、不得改语义。`visual` 是**新增可选键**。
- 删除宠物时 `positionV2` 需一并清理（**当前实现未处理**，列入 Phase 4 待办）。

### 7.2 旧位置键保留

`pet.position`（double）、`dockSide`、`dockY` **继续存在且只读**。迁移只写 `pet.position.v2` / `positionV2`，不覆盖旧键。回滚时旧键仍在，行为立即恢复。

### 7.3 证据缺口（必须记录）

| 缺口 | 影响 | 处理 |
|---|---|---|
| `DESKTOP_PET_REPOSITORY_AUDIT.md`（01 号） | 无法逐条复核审计原始断言 | 已有远程代码可交叉验证，结论以代码为准 |
| `DESKTOP_PET_AUDIT_ADDENDUM.md`（05 号） | 无法确认其"重新编号风险"的具体内容 | 按 06 号 §10 要求，**不采用** 05 号编号，保留 R01–R26 |
| 03 号 `RISK_REGISTER` 的 R01–R26 **原文** | 本次重写基于 06 号 §10 映射表重建条目，可能与原文表述有出入 | 已在风险表标注"编号与主题对齐 06 号；条文表述以 03 号原文为准" |
| `android_desktop_pet_assets.zip` | Phase 0 无法启动 | 全仓 0 个 zip，`/root/uploads` 为空，**标记为未提供** |
| 素材授权文件 | 无法确认商用/分发范围 | 需人工提供 |
| Kotlin 插件真实版本（2.4.0 vs 2.4.10） | CI 日志与 `settings.gradle.kts` 矛盾 | Phase 5 前用 `gradle buildEnvironment` 取证，不猜 |

---

## 8. 冻结模块与越界风险

### 8.1 冻结清单（本阶段未触碰，后续亦不得擅改）

- `app/lib/pets/pet_signals.dart`（事件来源与语义）
- `app/lib/pets/pet_mood.dart`（`reducePetMood` 业务语义）
- `app/lib/pets/pet_library.dart`、`pet_archive.dart`、`pet_pack_validator.dart`
- `app/lib/pets/pet_voice_dialog.dart` 的业务流程（仅允许改定位）
- `app/android/.../DshClient`、Host、AI 执行、审批
- `AndroidManifest.xml`
- 悬浮窗权限申请流程
- `OverlayService` 类型与生命周期基础设施
- `WindowManager` flags
- 无关聊天/导航/主题/runtime

### 8.2 已识别的越界诱惑（提前声明拒绝）

| 诱惑 | 拒绝理由 |
|---|---|
| 给 `PetSignals` 加 `attemptId` | 属 Session 业务语义，冻结 |
| 改 `PetMoodController` 优先级以让 Success 更"好看" | 业务 reducer，冻结 |
| 放宽 `PetLibrary` ZIP 校验以容纳 `sheets/` 子目录 | 导入安全，冻结 |
| 改 `WindowManager` flags 让透明区更好点 | 需独立影响评估 |
| 新建第二个 Flutter Engine 隔离 Overlay | 方案 §7.1 明确禁止 |

---

## 9. 各阶段测试清单

| Phase | 测试项 | 门槛 |
|---|---|---|
| 前置 | 六提交矩阵、文件迁移清单、协议冻结 | 本文档完成 |
| 0 | 双端 fixtures 等价、导入恶意样本、资源完整性、SHA-256 | 硬门槛 |
| 1 | Flutter 三布局 golden、几何、hitBox、DPR、解码失败；Kotlin 几何、缩放、Bitmap 生命周期 | 硬门槛 |
| 2 | 状态优先级、attention 不变量、Error 粘滞、clip 生命周期、runGeneration 失效、revision 乱序、producer 交接 | 硬门槛 |
| 3 | App 内三布局、状态切换、拖动、CANCEL、连击、长按、旧包回归 | 硬门槛 + 人工 |
| 4 | Overlay 三布局、自由位置、面板方向、透明穿透、Service 重建 | 硬门槛 + **真机** |
| 5 | 真机矩阵 20 项、内存/CPU/功耗、APK 哈希与签名、升级安装 | **真机** |
| 6 | 新资源回跑 Phase 0/1/5 | 硬门槛 |

**不可接受：** golden 排除、`continue-on-error`、只报 BUILD SUCCESSFUL 无数量、兼容性跳过仍称通过。

---

## 10. 回滚与停止条件

### 10.1 逐阶段回滚

| Phase | 回滚动作 | 是否动用户数据 |
|---|---|---|
| 0 | 删新增资源与离线工具 | 否 |
| 1 | 关闭 Visual Renderer 入口 | 否 |
| 2 | 关闭 presentation 推送，恢复 `push(PetState)` | 否 |
| 3 | PetStage 恢复 `PetSprite` + `pet.position` | 否（`positionV2` 保留不读） |
| 4 | 关闭 `freePositioning`，恢复 `EdgeSnap` | 否（`positionV2` 保留） |
| 5 | 同 4 | 否 |

**统一原则：** 旧键永不删除。回滚后用户位置、宠物包、设置全部原状。

### 10.2 立即停止条件

出现以下任一，立即停止当前 Phase 并报告，**不得继续**：

1. 需修改冻结模块才能继续。
2. 协议字段语义与现有 `pack.json` 冲突。
3. 发现功能分支存在未记录的行为变更。
4. 测试出现无法解释的偶发失败。
5. 真机出现触摸穿透异常。
6. 内存趋势单调上升。
7. 主线 HEAD 发生未预期变更。

---

## 11. 门禁结论

### 11.1 前置阶段：**通过**

10 项交付物全部完成：基线、矩阵、迁移清单、协议、Token、兼容、冻结、测试、风险、回滚。

### 11.2 Phase 0：**未通过（阻塞）**

> **历史基线（2027-01-02 补注）**：下表记录当时的待决项。`builtInPets` 为空不再代表现状；唯一内置项为知川桌宠（Zichuan Mascot），导入包保留包名，不恢复上游受限美术。入口规则见[宠物规格](../design/pets.md)和[设置首页](../design/settings-ia.md)，不据此推定素材授权或阶段验收。

| 阻塞项 | 需要谁决定 |
|---|---|
| 正式素材从哪来（`android_desktop_pet_assets.zip` 未提供） | 用户 |
| 素材授权范围 | 用户 |
| 是否随 APK 内置（`builtInPets` 现为空） | 用户 |
| 首次启动是否默认有一只宠物 | 用户 |

按 06 号方案 §3.2，"不能由编码 AI 擅自决定素材来源、授权和发行方式"。**在获得上述四项答复前，不启动 Phase 0。**

### 11.3 可以立即推进的部分

与素材无关、且不越冻结边界的工程项，可在获得授权后立即做：

1. `5d98c4cf` 的 CI 门禁重做（tag 强制 + 手动可选）。
2. Phase 2 的 `clipToken` 进播放器、真实播放结束回调。
3. Phase 3 的 PetStage watch presentation（需 Phase 1 的 layout 规格先行）。
4. Phase 4 的 `dock.side` → 几何方向决策（不依赖新素材，可用现有测试包验证几何）。
5. Kotlin 插件真实版本取证。

这些都不产生用户可见的新桌宠外观，可视为"骨架施工"。

---

## 12. 本阶段产物清单

| 文件 | 性质 |
|---|---|
| `docs/pets/DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md` | 总纲（06 号原文） |
| `docs/pets/DESKTOP_PET_INTEGRATION_PREP.md` | 本报告 |
| `docs/pets/DESKTOP_PET_RISK_REGISTER.md` | 风险登记表 R01–R27 修订版 |

**未改动：** 任何 `.dart` / `.kt` / `.xml` / `.gradle` / `.yml` / 资源文件。
**Git 状态：** 全部为新增未跟踪文件，未提交。
