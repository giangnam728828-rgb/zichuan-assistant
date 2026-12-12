# 知川助手 Android 桌宠接入设计报告（修订版）

- 版本：v2（Phase -1 收口）
- 调查基线：`98fe46b8b27aa2e634f5ef85910771089fe243e8`（`ui-chuan-shui`）
- 本版依据：`DESKTOP_PET_REPOSITORY_AUDIT.md`（远程快照调查）+ 对同一提交的只读代码复核 + 本次任务书七项要求
- 配套：`DESKTOP_PET_VISUAL_PROTOCOL.md`（**VP**）、`DESKTOP_PET_IMPLEMENTATION_ROADMAP.md`（**RM**）、`DESKTOP_PET_RISK_REGISTER.md`（**RR**）、`DESKTOP_PET_PHASE_MINUS1_REVIEW.md`（**RV**）

---

## 0. 修订说明

### 0.1 本版做了什么

原版《接入设计报告》的架构判断是正确的：复用 `PetMood → PetState → 双端渲染`，新增展示适配层，不重建悬浮窗与导入机制。本版**保留全部原版结论**，只做四类修订：

1. 把"建议新增 `PetPresentationState`"落成可实现的字段、默认值、更新时机与比较规则。
2. 把"旧状态映射"从示意表落成逐条证据表，并给出证据不足时的安全回退。
3. 把"统一位置模型"落成可迁移、可回滚的 `PetPosition`，并解决"原版建议第一版继续吸边"与"本期要求自由停留"的冲突。
4. 修正两处与代码事实不符的设计：**独立 sidecar manifest 不可行**、**子目录资源不可行**；改为 `pack.json.visual`。

### 0.2 与原版章节对照

| 原版章节 | 本版位置 | 处理 |
|---|---|---|
| §1 接入原则 | §1 | 保留，补"宿主"定义 |
| §2 第一项：复用现有状态源 | §2（问题 1） | 展开为三层、字段、权威边界 |
| §2.2 旧状态映射 | §3（问题 2） | 逐条补证据与限制 |
| §3 第二项：资源格式适配 | §7（问题 6） | **修正**：改为 `pack.json.visual` |
| §4 第三项：Flutter 渲染适配 | §5、§6、§7 | 拆入宿主、手势、资源 |
| §5 第四项：Android 悬浮窗适配 | §5 | 保留，补自由位置与 revision |
| §6 第五项：动画状态与竞态 | §5 | 保留，补四版本标识与宿主所有权 |
| §7 第六项：统一位置模型 | §4（问题 3） | 落成模型、迁移、回滚 |
| §8 第七项：资源缓存 | §7 | 保留，补缓存键与两端独立性 |
| §9 预计文件改动 | §9 | 按"允许/禁止"重列 |
| §10 推荐接入顺序 | §10 | 保留，补门禁 |
| §11 重要验收条件 | §11 | 扩充为可测条目 |
| §12 当前结论 | §12 | 保留，补证据缺口 |

### 0.3 三处事实更正（必须记录）

| 原版说法 | 代码事实 | 本版处理 |
|---|---|---|
| "新增 `app/assets/pets/zichuan_assistant/manifest.json`，并可能修改 `pet_library.dart`"（原版 §3、RM Phase 0） | 导入只保留 `pack.json` 与它点名的 sheet，其余条目丢弃（`pet_library.dart:10-11`、`418-425`）；sheet 名不得含 `/`（`pet_pack_validator.dart:47-57`）；`PetLibrary` 属于冻结模块 | 运行时契约改为 `pack.json.visual`；构建期 manifest 留在 `artwork/` |
| "新七状态"（原版 R01 验收、R12 描述） | 原版 §2.1 自己列的是 6 个：Idle / Waiting / Start / Working / Success / Error | 统一按 **6 个展示态**；"七"是笔误，已在 RV 记录 |
| "第一版可以继续采用边缘停靠模式"（原版 §7） | 本期产品要求：拖动后停在松开位置，不吸边、不惯性、不漫游 | 新角色自由停留；旧包保留停靠（§4.6） |

### 0.4 事实基线复核

原版审计的以下断言经本次复核成立：

| 断言 | 复核 |
|---|---|
| `PetLayer` 在第 278 行 | ✅ `pet_stage.dart:278` |
| `minSdk 26 / targetSdk 28` | ✅ `app/android/app/build.gradle.kts:79,82`（注释说明 targetSdk 28 是有意为之） |
| AGP 9.1.1 / Kotlin 2.4.0 / Gradle 9.3.1 | ✅ `settings.gradle.kts:28-29`、`gradle-wrapper.properties:5` |
| 原生缓存 16 MiB / 单张 6 MiB | ✅ `PetSprites.kt:237-240` |
| Flutter 与 Kotlin 各自计时 | ✅ `pet_sprite.dart:90-120`、`FrameClock.kt:83-167` |
| 悬浮窗在主进程、`START_NOT_STICKY` | ✅ `PetOverlayService.kt:24-30`、无 `android:process` |
| `PetState` 无 taskId / attemptId / generation / clipToken | ✅ `pet_state.dart:305-374` |

---

## 1. 接入原则

1. 基于 `ui-chuan-shui` 现有实现增量改造。
2. 不新建第二套桌宠系统，不替换任务执行流程，不删除用户导入宠物功能。
3. 业务状态只有一个来源：`PetMoodController` / `reducePetMood()`。
4. 展示层只投影，不监听、不回写。
5. 双端各自计时，语义一致，不要求帧同步。
6. 旧包零改动可运行。

```text
现有 AI / Host 任务系统
          │
          ▼
      PetSignals                 （既有）
          │
          ▼
   PetMoodController             （既有，唯一 reducer）
          │
          ▼
       PetState                  （既有，唯一业务权威）
          │
          ▼
 PetPresentationAdapter          （新增，纯投影，不订阅）
          │
   ┌──────┴──────┐
   ▼             ▼
Flutter        PetOverlayBridge
PetStage            │
   │                ▼
   ▼          MethodChannel `dsh/pet_overlay`
Flutter             │
Renderer            ▼
              Kotlin PetOverlay
                    │
                    ▼
              Native Renderer
```

"宿主"指实际绘制的那一端：`stage`（App 内 Flutter）或 `overlay`（Android 原生）。**不是** `OverlayHost`（`NONE/ACCESSIBILITY/APP`，`PetOverlay.kt:164`）。

---

## 2. 问题 1：状态权威与三层架构

### 2.1 现有链路（复核）

| 环节 | 事实 | 证据 |
|---|---|---|
| 信号 | `PetRunsController` 监听 `DshClient.hostEvents`（`HostReady/SessionStatus/SessionAdded/SessionRemoved`）+ `listSessions()` 快照 | `pet_signals.dart:289-421` |
| 等待 | `petPendingProvider` 合并"当前会话打开的审批卡"与"活动 Host 的 pending" | `pet_signals.dart:544-556` |
| 事件 | `PetEventBus` 接收 `ChatAlert`，`done/failed/stopped/approval/question` | `pet_signals.dart:145-207` |
| 归约 | `reducePetMood()`：优先级 + minDisplay + doneHold + tierHold + sleep/wake | `pet_mood.dart:469-721` |
| 输出 | `PetState`（13 个字段），推给两端 | `pet_state.dart:305-374` |

### 2.2 三层

| 层 | 内容 | 载体 | 谁能写 |
|---|---|---|---|
| 第一层 业务 | 谁在跑、谁在等、哪轮结束/失败 | `PetMood` / `PetState` | `PetMoodController` |
| 第二层 展示 | `idle / waiting / start / working / success / error` + `layout` + `mood` + `overlayClip` | `PetPresentationState`（新增） | 适配器（每次重算） |
| 第三层 视觉 | 片段播放、帧推进、FX | 宿主本地时钟 | 宿主 |

Layout 独立枚举：`standing / clipboard / typing`。`tap` 是叠加片段，不是主状态。

### 2.3 适配器为什么不是第二个 Reducer

| 判据 | 适配器 | 第二套 Reducer（禁止） |
|---|---|---|
| 是否订阅 HostEvents / ChatAlert | 否 | 是 |
| 是否持有可写业务字段 | 否 | 是 |
| 是否产生新业务事实 | 否 | 是 |
| 输入 | 既有 provider 当前值 | 原始事件流 |
| 输出 | 纯函数投影 | 新状态树 |

适配器只额外持有 `presentationRevision` 与 `clipToken` 序列——这两个是**交付版本**，不是业务状态。

### 2.4 权威边界

- `PetState` 是唯一对外业务快照；`presentation` 是它的派生视图。
- 任何展示层无法表达的旧状态（`sweeping` / `carrying` / `sleeping` / `waking` / `notification`）通过 `legacyAnim` 原样透传，不强行归类。
- 不修改 `PetState` 的既有字段，也不新增业务字段（原版 §9 曾计划改 `pet_state.dart`，本版**收紧为不改**）。

### 2.5 一屏一个吉祥物

`OverlayMachine` 在 App 前台隐藏悬浮窗（`OverlayPolicy.kt:432`），`PetStage` 在无站位/被遮挡时隐藏（`pet_stage.dart:566-575`）。两者共同保证"同一时刻只有一个可见宿主"。本版把这条写成可测不变量（RR R03）。

---

## 3. 问题 2：旧状态映射

### 3.1 核对方法

不只按枚举名推断，而是逐条追到 `reducePetMood()` 的生产点与 `PetEvent` 的构造点。完整证据见 VP §4；本节给结论与限制。

### 3.2 映射表

| 现有状态/事件 | 新展示处理 | 证据 | 限制 / 回退 |
|---|---|---|---|
| `idle` | `idle` / `standing` / `idleBreath` | `pet_mood.dart:648` | 正常待机 |
| `thinking` | `working(focus)` / `clipboard` | `pet_mood.dart:641-642` | **不自动等于 Typing**；保留 `legacyState` |
| `working` | `working(active)` / `typing` | `pet_mood.dart:639-640` | `tier 1–3` 保留 |
| `juggling` | `working(busy)` / `typing` | `pet_mood.dart:635` | 保留子代理数；不映射 Success |
| `sweeping` | `working(maintenance)` / `standing` / `legacyAnim=sweeping` | `pet_mood.dart:622-627` | 不是任务结果 |
| `notification` | `waiting` | `pet_mood.dart:621` | 气泡与交互不变 |
| `attention` | `success`（仅 done 证据） | `pet_mood.dart:570` | 无证据 → `working` + `legacyAnim` |
| `error` | `error`（瞬时或粘滞） | `pet_mood.dart:547` | 4.8 s 后不自动粘滞 |
| `carrying` | `working(maintenance)` / `legacyAnim=carrying` | `pet_mood.dart:629` | 文件导入，不是 AI 任务 |
| `sleeping` | `idle(rest=sleeping)` / `legacyAnim=sleeping` | `pet_mood.dart:654-660` | 低功耗 |
| `waking` | `idle(rest=waking)` / `legacyAnim=waking` | `pet_mood.dart:690-697` | 过渡 |
| `done` 事件 | `success` | `pet_mood.dart:544-545`、`558-573` | 唯一 Success 来源 |
| `failed` 事件 | `error` + `unseen[failed]` | `pet_mood.dart:546-549` | 只有确认失败才粘滞 |
| `stopped` 事件 | 不产生 Success/Error，按当前 signals 重算 | `pet_mood.dart:552-555` | 安静回 idle |
| `failed` + `interrupted` / `已中断` | 归为 `stopped` | `pet_signals.dart:164-170` | 引擎重启不是失败 |
| `approval` / `question` | `waiting` | `pet_mood.dart:550-551` | 审批与回答同属 Waiting |
| `ActivityKind.paused` / `stopping` | busy → `working(stopping)`，否则 `idle` | `pet_mood.dart:643-646` | 不得当作成功/失败 |

### 3.3 七条硬规则

1. 只有 `PetEventKind.done` 经 `doneHold` 后产生的 `attention` 才可触发 Success。
2. 只有 `PetEventKind.failed`（排除 interrupted）才可触发粘滞 Error。
3. 审批与回答一律 Waiting。
4. `thinking` 与 `working` 的区别保留在 `phase` 与布局，不合并。
5. Typing 的 `happy` / `troubled` 只是 `mood`，不代表任务成败。
6. `attention` 按来源判断；无证据时回退，不显示 Success。
7. 旧宠物行为、气泡、通知投递不被覆盖。

### 3.4 Success 的证据链

原版 §2.2 已指出"`attention` 不能无条件全部映射成 Success"，但原版没有说明"其他 attention 语义"具体是什么。本次核查结论：

- 基线代码中 `attention` 的**唯一**生产点是 `pet_mood.dart:570`，只由 held 的 `done` 事件触发。
- 因此当前不存在"其他 attention 语义"；但这是**代码不变量**，不是类型保证。
- 本版要求：Phase 2 增加"唯一生产者"守卫测试；可选为 `PetFlash` 增加 `origin`（同一个 reducer 的字段扩展）。两者都没有时，映射必须回退 `working + legacyAnim`。

### 3.5 证据不足的安全回退

| 情况 | 回退 |
|---|---|
| 无法证明 `attention` 来自 done | `working` + `legacyAnim=attention` |
| 无法证明 `error` 已确认 | 只播 4.8 s 瞬时错误，不粘滞 |
| `stopping` 后结果未知 | `working(stopping)`，结束回 idle |
| 包缺新布局/片段 | `standing` + 旧动画 |
| 同一会话重试无 `running` 边 | `runGeneration` 不变，不推断"第几次"（R13） |

---

## 4. 问题 3：统一位置模型与迁移

### 4.1 两个位置仓库（复核）

| 端 | 存储 | 语义 | 证据 |
|---|---|---|---|
| App 内 | `pet.position`（SharedPreferences） | 0–1 的**脚点**在**当前 perch 宽度**上的比例 | `pet_prefs.dart:84-85,216,288-291` |
| App 外 | `dockSide` + `dockY`（`dsh_pet_overlay`） | 左/右边 + 可用高度比例 | `PetOverlay.kt:98-99,218-221` |
| App 外 | `EdgeSnap` | 松手吸附最近边，甩动阈值 1200 px/s | `EdgeSnap.kt:53-76` |
| App 内 | `PerchSpot` | 运行时矩形，**不持久化** | `pet_perch.dart:35-43` |

原版 §7 的判断"两个位置仓库"成立；但"PerchSpot 需要迁移"不成立——它没有持久化数据。

### 4.2 `PetPosition`

字段与用途见 VP §8.1。与原版 §7 建议字段的差异：

| 原版字段 | 本版 | 原因 |
|---|---|---|
| `normalizedCenterX` | 保留 | 归一化、与密度解耦 |
| `normalizedCenterY` | 保留 | 自由二维必需 |
| `size` | 拆为 `restWidthDp/restHeightDp` | 换尺寸时保持锚点 |
| `safeAreaVersion` | 保留，定义为可比较字符串 | 判断是否重映射 |
| `updatedAt` | 保留 | 双宿主最后写入者胜 |
| — | 新增 `surface` | 悬浮与站位参考区域不同 |
| — | 新增 `ySource` | 区分用户拖出的 y 与布局推导的 y |
| — | 新增 `origin` / `migrationState` | 审计、幂等、回滚 |

### 4.3 参考区域

- `floating`：显示可用区，扣系统栏/刘海。与 `SafeArea` 同定义（`EdgeSnap.kt:6-14`、`PetOverlay.kt:1130-1134`）。
- `perch`：当前 perch 的可用跨度 `[lo, hi]`（`pet_stage.dart:519-529`）。
- 两端在同一 `surface` 上必须用同一定义；不同 `surface` 不互相套公式。

### 4.4 迁移

| 旧数据 | 迁移 |
|---|---|
| `pet.position` | `surface=perch`；旧值是脚点比例，用当前 pack 的 `anchorX/contentBox` 还原身体中心再归一化；pack 未加载则 `migrationState=pending` |
| `PerchSpot` | 无数据可迁；只定义解析规则 `x = footShare × perchWidth` 后 `clamp(lo,hi)` |
| `dockSide` | `LEFT → x = left+margin`；`RIGHT → x = screenW-right-margin-w`（同 `EdgeSnap.position`，`EdgeSnap.kt:79-85`） |
| `dockY` | `y = (top+margin) + f × ((screenH-bottom-margin-h) - (top+margin))` |
| 旧 EdgeSnap 状态 | 旧键**只读、不删、不改**；新键独立；回滚时旧版本仍读到迁移前值 |

一次性迁移与幂等见 VP §8.4；回滚见 §4.7。

### 4.5 变化重映射

旋转 / 安全区 / 尺寸变化：用归一化值重算像素并 clamp，**不写回**；尺寸变化先用 `rest*Dp` 还原锚点。用户拖动才写回。

### 4.6 自由二维停留（与原版 §7 的冲突）

原版 §7 写"第一版可以继续采用边缘停靠模式，但必须明确同步规则"。本期任务书要求相反：

> 用户拖动后，角色停留在用户松开的位置，不自动吸边、不惯性移动、不自动漫游。

本版按任务书执行，并限定范围：

| 范围 | 行为 |
|---|---|
| 新角色（有 `visual`）悬浮窗 | 自由二维；松手提交；不吸边、不惯性、不漫游 |
| 新角色 App 内 | 仍是 perch 上的水平拖动（架构限制，见 §4.8） |
| 旧包 | 完全保留 `EdgeSnap` 吸附与 `_roam` 漫游 |
| `EdgeSnap` 代码 | **不删除**；新增自由位置解析分支 |

### 4.7 回滚

- 旧版本读不到 `pet.position.v2`，仍读旧键 → 显示迁移前位置。
- 新版本不写旧键 → 回滚不被污染。
- 代价：回滚后新版本里拖出的位置丢失；已文档化。

### 4.8 App 内能否自由二维（必须由产品确认）

`PetStage` 的宠物站在胶囊上沿（`docs/design/pets.md §2.2`、`pet_stage.dart:439-441`），y 由布局决定。若要求 App 内也自由二维，需要重做 `PetStage` 的定位体系（不再是 perch），影响聊天页布局与键盘动画，**超出本期范围**。

本版结论：任务书的"拖动后停留"按**悬浮窗**执行；App 内保持"沿 perch 水平停留 + 不漫游"。此结论列为待确认项（RV §7-3、RR R18）。

---

## 5. 问题 4：动画协议与宿主所有权

### 5.1 四个版本标识

| 标识 | 职责 | 生成方 | 作用域 |
|---|---|---|---|
| `runGeneration` | 任务执行实例 | Dart 适配器 | 任务 |
| `presentationRevision` | 展示快照版本 | Dart bridge | 生产者 |
| `clipToken` | 一次视觉片段 | Dart 适配器 | 片段 |
| `producerToken` | 生产者 | Kotlin `OverlayProducerOwner` | 引擎 |

原版 §6 只列了 `generation / clipToken / hostId / revision`。本版把 `generation` 拆为 `runGeneration` 与 `presentationRevision`：前者回答"是不是同一次执行"，后者回答"哪份快照更新"。二者不可互换。

### 5.2 任务身份

`taskIdentity = {host, sessionId, rootSessionId, runStartedAtMs}`；`runGeneration = FNV1a64(...)`，无任务时为 0。

限制（R13）：同一会话若没有 `running:false → true` 边，`runStartedAtMs` 不变，`runGeneration` 也不变。**不伪造 taskId/attemptId。**

### 5.3 展示版本与消息顺序

- Dart 内容变化才 `++presentationRevision`。
- Kotlin 每 `producerToken` 维护 `lastAcceptedRevision`；`<=` 丢弃；无 `presentation` 按旧路径。
- 生产者重连：revision 从 1 重来，`lastAcceptedRevision=0`，旧 token 全拒。

规则细节见 VP §7.4、§7.5。

### 5.4 片段版本

每次开始/替换/取消 → 新 `clipToken`；回调带 token，不匹配丢弃；回调不得写业务。

### 5.5 宿主所有权

| 要求 | 现有机制 | 本版动作 |
|---|---|---|
| 唯一可见宿主 | `OverlayMachine` 前台隐藏 + `PetStage` 不可见隐藏 | 保持，加断言测试 |
| 旧宿主先停帧 | `stopLoop` / `PetSprite.paused` | 保持 |
| 旧 producer 失效 | `OverlayProducerOwner.detach` | 保持 |
| 新宿主读最新态 | 新 push / provider | 保持 |
| 迟到回调丢弃 | `alive(ticket)` / `ownsProducer` / `mounted` | 保持；补 `push` 的 token 校验（`PetOverlayPlugin.kt:96-101` 目前未校验） |
| 不新建引擎/Service | `FlutterEngineCache("dsh-main")`；`PetOverlayService` 只保活 | 保持 |

### 5.6 循环与一次性

| 片段 | 恢复 |
|---|---|
| `idleBreath` / `clipboardLoop` / `typingScene` | 按 `loopPhaseMs` 恢复 |
| `tap` / `blink` / `successEntry` / `errorEntry` / `sparkle` | 不补播 |
| Error 粘滞 | 证据仍在则继续显示，不重播 entry |
| 宿主切换 | 不清业务状态 |

---

## 6. 问题 5：手势语义

### 6.1 现状

| 手势 | Flutter | Kotlin |
|---|---|---|
| 单击 | 通知态→去看看；睡着→唤醒；3 连击→tickle；6 连击→annoyed；否则 tapLeft/Right | 第一击 `onPoke`（播反应 + Toast 提示） |
| 双击 | **无** | 第二击 `onTap` 打开会话 |
| 长按 | 菜单 | 菜单；触发后 `taps.clear()` |
| 拖动 | `onPanStart/Update/End`，6 逻辑 px 阈值 | 超过 `scaledTouchSlop` |
| 取消 | `onPanCancel → _onDragEnd`（提交位置） | `onDragCancel`（回退 dock） |

证据：`pet_stage.dart:744-835,940-948`；`PetView.kt:200-306`；`OverlayPolicy.kt:290-309`；`PetOverlay.kt:1139-1236`。

### 6.2 新 Tap 的定位

`tap` 只是视觉反馈：

- 不新增点击业务；
- 不改变通知态"去看看"、睡着"只唤醒"、连击 tickle/annoyed；
- 不替代 Kotlin 双击打开会话。

### 6.3 顺序

- Flutter：`onTapUp` 先走既有业务分支，再启动 tap 片段；不引入延迟/双击识别。
- Kotlin：`ACTION_UP` 非拖动非长按 → 第二击 `onTap`（并 invalidate tap 片段）；否则 `onPoke` + tap 片段。
- 双击期间不提前触发"最终单击业务"：Kotlin 第一击本来就是视觉 `onPoke`，真正的单击业务只存在于无障碍点击；Flutter 没有双击，`onTapUp` 即最终。

### 6.4 必须修的差异

| 项 | 目标 |
|---|---|
| Flutter 拖动取消提交位置 | 改为不提交，回到拖动前位置 |
| Kotlin 拖动取消回 dock | 新模型下回到拖动前 `PetPosition` |
| 拖动结束补发点击 | 两端都不得补发 |
| 6 dp 与系统 slop | 各自保留，**不得**等同；分别测试 |

### 6.5 关闭漫游

新角色 `roamEnabled=false`；旧包不变；不删除 `_roam` / `_walk` / `_walked`（`pet_stage.dart:621-722`）。

---

## 7. 问题 6：资源协议

### 7.1 原版方案与代码的三处冲突

| 原版 | 冲突 | 证据 |
|---|---|---|
| 新增 `manifest.json` 并可能改 `pet_library.dart` | 导入只保留 pack.json + sheets；`PetLibrary` 冻结 | `pet_library.dart:10-11,418-425` |
| 新资源目录（standing/ clipboard/ typing/ …） | sheet 名不得含 `/`；用户包只读直属文件 | `pet_pack_validator.dart:47-57`、`PetSprites.kt:229-230` |
| 独立 manifest 随包 | 非 sheet 文件被 `dropped` | `pet_pack_validator.dart:92-97` |

### 7.2 本版方案

1. **运行时**：`pack.json` 增加可选顶层 `visual`（schema 仍为 1）。
2. **构建期**：`artwork/pets/<角色>/pet_visual_manifest.json` 记录 `resourceId / originalPath / sha256 / width / height / alpha / sourceOffset / derivedFrom / frameId / animationMapping / expressionPreset / fx`。
3. **资源文件**：扁平命名，直接放包根，如 `standing_idle_0.png`。
4. **帧数据**：`clips[*].anim` 引用 `pack.json.animations`，不新增第二套帧表。
5. **映射求值**：只在 Dart 求值，Kotlin 解释已解析指令（VP I4）。

完整结构与默认值见 VP §9。

### 7.3 兼容矩阵

| 旧包 | 新包 |
|---|---|
| 无 `visual` → 旧渲染器 | 有 `visual` → 新布局/片段 |
| `pack.json` 不改可用 | `visual` 缺失项按默认值/回退 |
| 导入/删除不变 | 导入/删除不变 |

### 7.4 必需与可选

- 必需：`layouts.standing`、`clips.idleBreath`。
- 可选：其他 layout / clip / expression / fx。
- 必需缺失：明确报错（`errorCode=asset_missing`），**不显示空白桌宠**。
- 可选缺失：安全回退，不报错。

### 7.5 若将来必须支持 sidecar

| 方案 | 改动面 | 结论 |
|---|---|---|
| A 内嵌 `visual` | 0（仅解析） | **采用** |
| B 保留名单加 sidecar | `PetLibrary` + validator + 测试 | 冻结，需单独授权（R19） |
| C 允许子目录 | validator + Kotlin 读取 + 缓存键 + `PetPack.kt` | 冻结且高风险，不建议 |

---

## 8. 问题 7：本地基线核对

### 8.1 执行结果

| 项 | 结果 |
|---|---|
| 本地路径 | `/root/work/base`（本次创建的只读 worktree） |
| 分支 | detached HEAD |
| HEAD | `98fe46b8b27aa2e634f5ef85910771089fe243e8` |
| 提交 | `Remove legacy whale-girl companion preset` |
| 与调查基线 | **一致** |
| 未提交变更 | 任务开始前：无 |
| 未跟踪文件 | 任务开始前：无 |
| `android_desktop_pet_assets.zip` | **未提供**（整仓 0 个 `.zip`；`/root/uploads` 为空） |
| 原始素材 | 仅 `artwork/pets/zichuan-q/source/walk-v2/` 的 32 帧行走循环；无 standing/clipboard/typing/表情/FX |

补充：`main` 的 HEAD 是 `18774439e3e7fb8132a4f7df41b5918fb47fb9fb`，与基线不同；基线只在 `origin/ui-chuan-shui`。本次用 `git worktree add --detach` 固定，未对任何分支做 reset/checkout/stash/clean。

### 8.2 本轮附件与本地工作区

本轮任务开始后，用户补充提供了四份报告的合并文本（含审计、接入设计、风险表、路线图）。其中审计部分与本次代码复核一致；接入设计/风险/路线图作为"原版"被本版修订。该附件不进入仓库，也不作为"本地工作区已验证"的证据。

### 8.3 若真实本地 HEAD 不同

按任务书：不 reset、不 checkout 覆盖、不 stash、不 clean、不擅自合并；先记录 `git status` / `git diff --stat`，再判断差异是否影响 §2–§7 的事实。本次没有"用户本地工作区"这一情形，只有只读快照。

---

## 9. 预计文件改动（修订）

### 9.1 新增（建议）

| 文件 | 目的 | 阶段 |
|---|---|---|
| `app/lib/pets/pet_presentation.dart` | 展示状态 + 适配器 | Phase 2 |
| `app/lib/pets/pet_position.dart` | 位置模型/迁移/重映射 | Phase 3 |
| `app/lib/pets/pet_visual.dart` | `visual` 解析与校验 | Phase 1 |
| `app/lib/ui/pets/pet_renderer.dart` | Flutter 共用渲染入口 | Phase 1 |
| `app/android/.../pet/PetVisual.kt` | 原生 layout/clip 解析 | Phase 1 |
| `app/android/.../pet/PetPosition.kt` | 原生自由位置 | Phase 4 |
| `app/android/app/src/test/.../pet/PetVisualMappingTest.kt` | 映射/默认值 | Phase 2 |
| `app/android/app/src/test/.../pet/PetVisualRaceTest.kt` | revision/token 竞态 | Phase 4 |

### 9.2 修改（建议）

| 文件 | 改动 |
|---|---|
| `app/lib/pets/pet_signals.dart` | 加 `petPresentationProvider`（只读） |
| `app/lib/pets/pet_overlay_bridge.dart` | 推送 presentation |
| `app/lib/pets/overlay_channel.dart` | `push` 增参 |
| `app/lib/pets/pet_prefs.dart` | 新增 `pet.position.v2` |
| `app/lib/pets/pet_pack.dart` | 解析 `visual` |
| `app/lib/pets/pet_sheets.dart` | 缓存键加 layout |
| `app/lib/ui/pets/pet_stage.dart` | 布局、Tap、拖动策略、漫游开关 |
| `app/lib/ui/pets/pet_sprite.dart` | 片段 token/相位 |
| `app/android/.../pet/PetPack.kt` | 读 `visual` |
| `app/android/.../pet/PetFrames.kt` | 按 layout 取帧 |
| `app/android/.../pet/PetSprites.kt` | 缓存键加 layout |
| `app/android/.../pet/PetView.kt` | layout 画布/命中框 |
| `app/android/.../pet/PetOverlay.kt` | revision/token、自由位置、停帧 |
| `app/android/.../pet/OverlayPolicy.kt` | `PetPush` 解析 presentation |
| `app/android/.../pet/EdgeSnap.kt` | 保留；加自由位置分支 |

### 9.3 不改

- `app/lib/pets/pet_state.dart`（原版 §9 曾列入，本版取消）
- `app/lib/pets/pet_library.dart`、`pet_pack_validator.dart`、`pet_archive.dart`
- `AndroidManifest.xml`、Gradle、`pubspec.yaml`
- AI 执行核心、Host 协议、权限流程
- 任何美术资源

---

## 10. 推荐接入顺序

1. 资源规范化（RM Phase 0）
2. Flutter 资源解析 + Standing（Phase 1）
3. Clipboard / Typing（Phase 1）
4. PresentationAdapter + 状态转换测试（Phase 2）
5. PetStage 接入（Phase 3）
6. PetOverlay 接入（Phase 4）
7. 位置迁移与宿主切换（Phase 4）
8. 生命周期/竞态测试（Phase 4）
9. 性能与真机（Phase 5）
10. 可选美术增强（Phase 6）

每阶段门禁见 RM；未过门禁不得进入下一阶段。

---

## 11. 重要验收条件

| # | 条件 | 验证 |
|---|---|---|
| 1 | 旧宠物包正常加载 | 现有 pet 测试全绿 + 手工导入旧包 |
| 2 | 用户导入不受影响 | 导入/替换/删除/重启矩阵 |
| 3 | 三种 Layout 正确 | golden + 真机 |
| 4 | Waiting ≠ Working | 单测：pending 时 displayState |
| 5 | Success 不改变任务结果 | 单测：clip 结束不写业务 |
| 6 | Error 不自动消失 | 单测：4.8 s 后仍 Error（未查看） |
| 7 | Tap 不改变任务状态 | 单测：Tap 前后 `PetState` 相等 |
| 8 | 两端同一状态源 | 断言只有 `petStateProvider` 推送 |
| 9 | 无双活动动画驱动器 | 前台/后台切换测试 |
| 10 | 旧回调不覆盖新任务 | 竞态测试 |
| 11 | 不自动漫游 | 待机 30 min |
| 12 | 拖动不被动画污染 | 拖动中断言位置快照 |

---

## 12. 结论与证据缺口

结论：沿用原版"增量适配"路线成立。本版把其中不可实现的两处（sidecar、子目录）改为可实现的 `pack.json.visual`，把"七状态"更正为六态，并把位置冲突按任务书裁定。

证据缺口：

| 编号 | 缺口 | 影响 |
|---|---|---|
| G1 | `android_desktop_pet_assets.zip` 未提供 | Phase 0 无法开工 |
| G2 | standing/clipboard/typing/表情/FX 素材缺失 | 只能验证行走循环 |
| G3 | 素材授权与"是否内置"未确认 | 不能决定 `assets/pets` 还是导入包 |
| G4 | App 内是否要求自由二维未确认 | 影响 Phase 3 范围（§4.8） |
| G5 | 真机 slop / 双击时限未实测 | 手势只能靠单测 |
| G6 | 国产 ROM 悬浮窗未验证 | Phase 5 |

详见 RV §7。
