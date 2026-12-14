# E3 Dart 阶段 4 全周期实施前审计报告

**日期：** 2026-12-14
**性质：** 只读实施前审计；未修改代码、未修改设计文档、未建分支、未 cherry-pick、未 reset/rebase、未推送/合并/发布、未启动 Phase 0/1
**仓库：** `/workspace/repo`
**分支：** `feat/pet-integration-prep`
**审计 HEAD：** `cea558f3d535c6cc0acec1d42f69675fd4e1ee2e`
**Native R1–R6 基线：** `eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5`
**远端：** `origin/feat/pet-integration-prep` = `cd9ef203a178c006cc707e3c32551c0d331d6726`（不含 R1–R6）
**结论：** **Dart 阶段 4 尚未实施；当前基线没有 `onClipDone` 接收、clip 生命周期状态机、Dart token/generation 生产者或 clip 级 TIMEOUT。实施前存在 3 项需决策的阻塞（Native 无生产 tokenized reaction 源、Dart 无视觉字段承载层、`runGeneration` 权威来源缺失），详见 §11。**

---

## 0. 执行摘要与缺口清单

| 项目 | 当前状态 | 证据 |
|---|---|---|
| Dart 接收 `onClipDone` | **不存在** | `overlay_channel.dart:377-392` 无该 case，落入 `default` → `_actions` |
| 专用事件流 | **不存在** | `PetOverlayChannel` 只有 `_statusEvents`、`_settings`（274-275） |
| Dart 协议校验 | **不存在** | 无 Map/字段/类型/空白 token/正整数/多余键校验 |
| `PetPresentationController` | **不存在**（仅历史分支有） | 当前 `app/lib` 0 处；历史 `22e85e6f:app/lib/pets/pet_presentation_controller.dart:17` |
| `PetPresentation` / `PetPresentationState` | **不存在**（仅历史分支有） | 当前 0 处；历史 `22e85e6f:pet_presentation.dart:55` |
| `ClipTokenSequence` | **不存在**（仅历史分支有） | 当前 0 处；历史 `22e85e6f:pet_presentation.dart:474` |
| `endClip` / `clipLoops` / `expireClipLocally` | **不存在** | 当前 `app/lib` 0 处；历史 `22e85e6f` 检索也为 0 |
| `presentationRevision` | **不存在** | 当前 0 处；协议也禁止新增 |
| `clipToken` | **不存在** | 当前 `app/lib` 0 处 |
| `runGeneration`（桌宠） | **不存在** | 当前 6 处仅为 `voice_controller.dart` 的 `MuxGeneration? _runGeneration`（无关语音 mux） |
| `_tapTimer` / 600 ms 定时器 | **不存在** | 当前 0 处；仅历史 `22e85e6f` 控制器与 docs 提到 |
| 现有动画定时器 | 存在，但不是 clip 生命周期 | `PetStage._reactionTimer`（724-735）按 `pack.playOf(anim)`；`PetMoodController._timer`（580-651）按状态显示 |
| Native 生产 tokenized reaction | **不存在**（B1-a 有意策略） | `PetOverlay.react`（799-805）所有生产调用不传 `clip`（1206、1269） |
| 当前 `onClipDone` 到达 Dart 的行为 | **被当成未知 action 返回 null/success** | `overlay_channel.dart:388-389` → `pet_overlay_actions.dart:139-140` → 平台回 success；Native `ClipChannelSender` 记 `SENT` |
| Dart 测试覆盖 onClipDone/clip | **无** | `test/pets` 442 tests 全部通过，但无 onClipDone、clipToken、generation、clip timeout 用例 |
| 分支 CI | **不自动运行此分支** | `.github/workflows/android.yml:10` 仅 push `main`/`ui-chuan-shui`/tags；可手动 dispatch |

---

## 1. 基线与仓库状态

### 1.1 命令与结果

```text
$ git cat-file -e cea558f3d535c6cc0acec1d42f69675fd4e1ee2e^{commit}
EXIT=0

$ git rev-parse --abbrev-ref HEAD
feat/pet-integration-prep
EXIT=0

$ git rev-parse HEAD
cea558f3d535c6cc0acec1d42f69675fd4e1ee2e
EXIT=0

$ git status --porcelain
(空)
EXIT=0

$ git rev-parse HEAD^{tree}
e62ada1125f51c3977a11477a8e8f9827a0c4e83

$ git rev-list --count eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5..HEAD
6

$ git rev-list --left-right --count origin/feat/pet-integration-prep...HEAD
0	10
```

### 1.2 提交链

```text
cea558f3  parent d8bd9f84  docs(pets): E3 收尾 R6 同步 guard/重试/验收状态与风险登记
d8bd9f84  parent 650cfe69  test(pet): E3 收尾 R5 锁定拖拽取消顺序与窗口销毁行为
650cfe69  parent 95457ec0  test(pet): E3 收尾 R4 补 Plugin/MethodChannel 转发验证
95457ec0  parent 4c21ebee  fix(pet): E3 收尾 R3 补 base 帧有限重试与生命周期边界
4c21ebee  parent 5ad9ec39  fix(pet): E3 收尾 R2 严格校验 clip 身份与 runGeneration
5ad9ec39  parent eb2a10b8  fix(pet): E3 收尾 R1 迟到 sheet 回调绑定请求时 Ticket
eb2a10b8  parent 1ebc058b  feat(pet): E3-Native 阶段3 onClipDone 事件转发
1ebc058b  parent 000b7a91  feat(pet): E3-Native 阶段2 帧协调器与末帧确认
000b7a91  parent c041b409  feat(pet): E3-Native 阶段1 播放器 clip 身份与末帧确认
c041b409  parent cd9ef203  docs(pets): E3 生命周期设计 v3-final 冻结 (B1-a/B2-a/B3)
```

- R1–R6 六个提交连续、父子关系正确，全部在本地；远端 HEAD 仍为 `cd9ef203`。
- 工作区 clean；本轮审计未修改仓库。
- `git diff --name-only eb2a10b..HEAD` 为 R1–R6 的 17 个允许文件（源码/测试/文档）；冻结清单差异为空（见 §10）。

### 1.3 本地测试基线（本轮重新执行）

```text
$ cd app && DSH_TEST_FONT_DIR=/usr/share/fonts/opentype/noto flutter test test/pets
01:19 +442: All tests passed!
DART_TEST_EXIT=0

$ flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets
19 issues found. (ran in 101.9s)
PET_ANALYZE_EXIT=0
errors=0 warnings=0 infos=19

$ cd app/android && ./gradlew testX64DebugUnitTest --tests 'io.github.ccch1mneyyy.dsh_app.pet.*'
BUILD SUCCESSFUL
KOTLIN_EXIT=0
KOTLIN_PET classes=26 tests=283 failures=0 errors=0 skipped=0
```

- Dart 442 与 Kotlin 283 全部通过；analyze 0 errors / 0 warnings / 19 infos（CI 的 pet 门禁命令格式）。
- 无 Android 设备/模拟器（`adb devices` 为空）；无 pet instrumentation 测试。

---

## 2. Dart 现状与真实调用链

### 2.1 现有文件与层次

- `app/lib/pets/overlay_channel.dart`（523 行）：`PetOverlayChannel`、`PetOverlayStatus`、`PetOverlayController`、`petOverlayChannelProvider`。
- `app/lib/pets/pet_overlay_bridge.dart`（84 行）：把 `PetState` 变化推给 Native；`PetOverlayBridge` 维护 `voiceFallback`。
- `app/lib/pets/pet_overlay_actions.dart`（272 行）：Native→Dart 的 `askTarget/ask/answer/transcribe/switchHost/stop` action handler。
- `app/lib/pets/pet_state.dart`（412 行）：`PetState`（业务/展示输入，不含 clip 字段）。
- `app/lib/pets/pet_mood.dart`（757 行）+ `pet_signals.dart`（685 行）：`PetMood` reducer、`PetMoodController`、`petStateProvider`。
- `app/lib/ui/pets/pet_stage.dart`（1094 行）：App 内聊天页 `PetStage`/`PetLayerState` 的现行动画渲染与本地 `_reaction` 定时器。
- `app/lib/pets/pet_visual.dart`（371 行）：只解析 `pack.json.visual` 与定义 `PetDisplayState`，**无渲染消费方**；第 7 行注释引用的 `pet_presentation.dart` 不存在。
- `app/lib/pets/pet_pack.dart`（492+ 行）：`PetAnimation.durationMs`（55）、`playOf`（253）、`playMs`（157/419）。

### 2.2 关键符号逐项表

| 符号 | 文件:定义行 | 全部生产调用点 | 状态所有权 | 相关测试 | 是否进入生产 |
|---|---|---|---|---|---|
| `PetOverlayChannel` | `overlay_channel.dart:270`（构造 271） | `pet_overlay_bridge.dart:19,56`；`pet_overlay_actions.dart:268`；`pet_library.dart:92`；`pet_signals.dart:90`；`companion_float.dart:286`；`workshop_dependencies.dart:154`；UI 监听 `home_shell.dart:170`、`web_home.dart:201` | 单例 Provider（417） | `overlay_channel_test.dart` 17 例 | **是** |
| MethodChannel `dsh/pet_overlay` | `overlay_channel.dart:271` | 上述 Channel；Native `PetOverlayPlugin.kt:56,172` | Dart/PetOverlayChannel | overlay_channel_test | **是** |
| `PetOverlayChannel._listen` | `overlay_channel.dart:374-393` | `statusChanges`（362）、`settingsRequests`（369）、`setActionHandler`（280） | 单 Handler（`_listening` 门控） | overlay_channel_test 的 status/action 测试 | **是；无 onClipDone case** |
| `PetOverlayActions.handle` | `pet_overlay_actions.dart:76-141` | `petOverlayActionBridgeProvider` 注册（267-272） | Native→Dart action 路由 | `pet_actions_test.dart` | **是；default 返回 null** |
| `PetOverlayBridge` / provider | `pet_overlay_bridge.dart:18-39,43-77` | `PetStage`（`pet_stage.dart:178`）、`home_shell.dart:463`、`web_home.dart:214` | 挂载点保持的 Provider | `pet_overlay_keepalive_test.dart`、`pet_focus_background_test.dart` | **是** |
| `PetState` | `pet_state.dart:305-412`；字段 322-358；`toMap` 360-374 | `pet_signals.dart:656-680` 生成；`pet_overlay_bridge.dart:30` 监听；`live_activity_state.dart:27` | `petStateProvider`（业务状态投影） | `pet_mood_test.dart` 40 例、`pet_stage_test.dart` 25 例 | **是；无 clipToken/runGeneration** |
| `PetMood` / `PetMoodController` | `pet_mood.dart:385`；`pet_signals.dart:580-651` | `petMoodProvider`（653）、`petScopedStateProvider`（656）、`petStateProvider`（680） | Riverpod Notifier；`_timer`（584/635-641） | `pet_mood_test.dart` 40 例 | **是；状态展示定时器，不是 clip** |
| `PetStage` / `PetLayerState` | `pet_stage.dart:86,278,297` | `chat_screen.dart:1900` 挂载 | Widget 本地状态（`_reaction` 331、`_reactionTimer` 332） | `pet_stage_test.dart` 25 例、pause gate、golden | **是（App 内宠物，不是 Native 悬浮窗）** |
| `PetStage._play` | `pet_stage.dart:724-735` | `_onTapUp` 744-782 的 `tapLeft/tapRight/tickle/annoyed` | Widget 本地 `_reaction` | `pet_stage_test.dart` reaction 测试 | **是；无 token/generation** |
| `PetStage._reactionTimer` | `pet_stage.dart:332,732` | `_play` 创建；`_play`/`_clearReaction`/`dispose` 取消（727/738/400） | Widget 本地 | `pet_stage_test.dart` | **是；按 `pack.playOf(anim)`** |
| `PetOverlay` push 入口 | Native `PetOverlay.kt:316-322` | `PetOverlayPlugin.onMethodCall` 的 `push`（134-137） | Native | Kotlin pet 283 tests | **是；只接 PetState 字段** |
| `PetPresentationController` | —（当前 0 处） | — | — | — | **否（历史分支 22e85e6f 才有）** |
| `PetPresentation` / `PetPresentationState` | —（当前 0 处；`pet_visual.dart:7` 仅注释提及不存在的 `pet_presentation.dart`） | — | — | — | **否** |
| `ClipTokenSequence` | —（当前 0 处） | — | — | — | **否（历史 `pet_presentation.dart:474`）** |
| `endClip` / `clipLoops` / `expireClipLocally` | —（当前 0 处） | — | — | — | **否** |
| `presentationRevision` | —（当前 0 处） | — | — | — | **否，协议禁止新增** |
| `clipToken` | —（当前 0 处） | — | — | — | **否** |
| `runGeneration`（桌宠） | —（当前 0 处；`voice_controller.dart:173` 的 `_runGeneration` 是 `MuxGeneration`，无关） | — | — | — | **否** |
| `_tapTimer` / 600 ms | —（当前 0 处；docs 引用历史 `22e85e6f:pet_presentation_controller.dart:139-140`） | — | — | — | **否** |
| `onClipDone`（Dart） | —（当前 0 处） | Native 发射：`PetOverlay.kt:813-821` → `PetOverlayPlugin.kt:79-81` | Native | Kotlin tests；Dart 无 | **否（Dart 未接）** |
| `PetVisual` / `PetDisplayState` | `pet_visual.dart:17,117+` | 仅 `pet_pack.dart:324` 解析、`pet_pack.dart:190` 保存；无渲染读取 | `PetPack.visual` | `pet_visual_fixtures_test.dart` | **解析进入对象，但无渲染消费；不是阶段 4 的 clip 状态** |

### 2.3 关键真实调用链（当前 HEAD）

**A. Dart → Native 状态推送：**

1. `PetMoodController`（`pet_signals.dart:580-651`）订阅 `petSignalsProvider` / 事件总线，计算 `PetMood`；`_arm`（635-641）用单个 `Timer` 驱动下一次 `reducePetMood`，dispose 时取消（598-601）。
2. `petScopedStateProvider`（656-679）从 `PetMood`、信号、prefs 构造 `PetState`；`petStateProvider`（680）取 global。
3. `PetOverlayBridge`（`pet_overlay_bridge.dart:25-39`）`ref.listen<PetState>(petStateProvider)`（30-38），状态不同才调用 `push(next)`；`push` 调 `PetOverlayChannel.push`（`overlay_channel.dart:286-294`）→ `MethodChannel('dsh/pet_overlay').invokeMethod('push', state.toMap())`；`MissingPluginException`/`PlatformException` 被吞掉。
4. Native `PetOverlayPlugin.onMethodCall`（`PetOverlayPlugin.kt:110-163`）处理 `push` → `PetOverlay.push(args)`（`PetOverlay.kt:316-322`）→ `PetPush.fromMap`（`OverlayPolicy.kt:174-215`）→ `machine.onPush` → `evaluate`/`retarget`。
5. Native `retarget()`（`PetOverlay.kt:774-795`）：`PetPush` 的 `state/tier/pack/reduceMotion` 组成 `stateKey`；变化才 `player.setState(...)`，`looping` 时 `restartLoop()` 否则 `drawStill()`。`PetState` 没有 clip 字段，Native 也不接收 clip。

**B. Native → Dart 事件：**

1. `PetOverlayPlugin.onAttachedToEngine`（`PetOverlayPlugin.kt:52-97`）建 listener 与 `ClipEventForwarder`；`onStatus`/`onOpenSettings`/`call` 通过 `currentChannel.invokeMethod` 或 `call` 双向交互。
2. `PetOverlay.Listener` 新增 `onClipDone`（`PetOverlay.kt:89`）；`publishClipEnd`（`PetOverlay.kt:813-821`）**只在有 listener 时**调用 `onClipDone(ClipEventForwarder.payload(end))`。
3. `PetOverlayPlugin` listener 的 `onClipDone`（`PetOverlayPlugin.kt:79-81`）→ `clipForwarder?.forward(event)`。
4. Dart 侧 `PetOverlayChannel._listen`（`overlay_channel.dart:374-392`）只认识 `status`、`voiceFallback`、`openSettings`；`onClipDone` 落入 `default: return _actions?.call(call)`（388-389）。
5. `PetOverlayActions.handle`（`pet_overlay_actions.dart:76-141`）无 `onClipDone` case，`default: return null`（139-140）。
6. **结果：** `onClipDone` 不会进入任何 Dart 业务/视觉状态；平台回复 `success(null)`，Native `ClipChannelSender` 收到 `ClipChannelSender` success → `ClipSendResult.SENT`（`ClipChannelSender.kt:15-27`），`ClipEventForwarder` 将其当作“Dart heard it”（`ClipEventForwarder.kt:3`）；这是**发送调用成功，不是消费成功**。

**C. App 内动画（与 Native 悬浮窗独立）：**

- `PetStage._play`（`pet_stage.dart:724-735`）：取消旧 `_reactionTimer`（727），设置 `_reaction = anim`，启动 `Timer(Duration(milliseconds: pack.playOf(anim)))`（732），回调只检查 `mounted` 后置 `_reaction = null`（733）。没有 token/generation/事件通道。
- `_clearReaction`（737-740）：取消 timer、清 `_reaction`；`_onDragStart`（785-815）调用 `_clearReaction`（`onPanStart`）；`onPanEnd`/`onPanCancel` → `_onDragEnd`（816+）；`dispose`（397-405）取消全部 timer/controller。
- `_onState`（581-615）状态切换时取消 `_variantTimer`、清 `_variant`，仅 `sleeping/waking` 清 `_reaction`（604-606）。
- `_variantTimer`（609-617）、`_idleTimer`（622-664）、`_roamTimer`（632-633）、`_unhideTimer`（1023-1028）均有各自 cancel/dispose 逻辑；没有 clip identity。

**D. 历史分支符号（只读对照，不得采用）：**

- `git show 22e85e6f:app/lib/pets/pet_presentation_controller.dart`（不在当前 HEAD）：`class PetPresentationController`（17）、`Timer? _tapTimer`（28）、`Timer(const Duration(milliseconds: 600), ...)`（139-140）。
- 全仓 current HEAD grep：`PetPresentationController`、`PetPresentation`、`ClipTokenSequence`、`endClip`、`clipLoops`、`expireClipLocally`、`presentationRevision`、`clipToken`、`_tapTimer` 均为 **0**（`runGeneration` 仅 6 处无关 voice mux）；证据见 `symbol-search.txt`。
- `pet_visual.dart:7` 写的 `pet_presentation.dart` 不存在，属历史注释残留；不得据此假定视觉解析/展示控制已接入。

---

## 3. Native→Dart 协议对照表

| 项目 | Native R6 冻结协议 / 代码证据 | Dart 当前行为 / 缺口 |
|---|---|---|
| Channel | `dsh/pet_overlay`（`PetOverlayPlugin.kt:172`，Dart `overlay_channel.dart:271`） | 同名已存在；**不新增第二 Channel** |
| 方法名 | `onClipDone`（`ClipEventForwarder.kt:39`） | Dart `_listen` 无 case（374-392） |
| 载荷键 | 恰好 `clipToken`、`runGeneration`、`reason`（`ClipEventForwarder.payload` 42-47；`validate` 49-58 精确 `FIELDS`） | 无校验入口 |
| `clipToken` | `String`，`!isNullOrBlank()`；原值不改写（`ClipEnd.kt:12-17`，R2） | 无解析/拒绝逻辑 |
| `runGeneration` | 生产端 `Long`；`validate` 只接受 `Byte/Short/Int/Long` 且 `>0`；拒绝 Float/Double/NaN/±Infinity/String/Boolean/BigInteger/null/0/负（`ClipEventForwarder.kt:49-58`） | 无解析；Dart MethodChannel 上会收到 `int`（见 §3.1） |
| `reason` | 仅 `natural` / `cancelled`（`ClipEnd.kt:34-37`、`ClipEventForwarder.kt:55`） | 无枚举/校验 |
| 多余键 | `event.keys != FIELDS` → `shape` 丢弃（R2） | 无 |
| `TIMEOUT` | **禁止**作为 Native 事件（设计 §3；Native 只发两种 reason） | 无；未来只能由 Dart 本地产生且不得发 MethodChannel |
| `presentationRevision` / `reactionToken` | 明确禁止新增（设计 §3/§1.2；代码 0 处） | 保持禁止 |
| Producer 所有权 | `PetOverlayPlugin` attach 产生 token；`ownsProducer(token)` 门控；detach 先 `clipForwarder=null` 再 `detachProducer`（`PetOverlayPlugin.kt:52-107`） | Dart 侧无对应 producer token 状态；依赖 Native 门控 |
| 发送失败处理 | `ClipChannelSender`：`success→SENT`、`error→ERROR`、`notImplemented→NOT_IMPLEMENTED`、异常→ERROR+诊断；不重试不重播（`ClipChannelSender.kt:10-31`） | Dart 无监听；无消费幂等 |
| 生产触发条件 | 仅当 `react(..., clip = ActiveClip)` 走 tokenized one-shot → pending → `confirmShown` → `publishClipEnd`；**当前所有生产调用 `clip=null`**（`PetOverlay.kt:799-805` 默认 null；调用 1206、1269；`push` 无 clip） | Dart 无法自行触发 Native tokenized 事件；X9/X10 端到端被此阻塞 |
| 接收确认语义 | MethodChannel `success` 仅表示调用返回成功；`ClipEventForwarder` 注释/日志把 `SENT` 视为“Dart heard it” | 当前 `onClipDone` 默认回 `success(null)`，**会把未消费事件误标为 `SENT`**（`overlay_channel.dart:388-389` + `pet_overlay_actions.dart:139-140`） |
| Unknown method | Native 只有已知方法；Dart 现有 `default` 委托 `_actions` | `onClipDone` 当前落到 `_actions`；stage4 必须在 `_listen` 显式截获，不得进入 `_actions`（D11） |

### 3.1 Dart 运行时类型语义（本轮实测）

```text
$ /opt/flutter/bin/dart run /tmp/check_dart.dart
trimEmpty([]) = true
trimEmpty([32]) = true
trimEmpty([9]) = true
trimEmpty([10]) = true
trimEmpty([13, 10]) = true
trimEmpty([160]) = true      # NBSP U+00A0，与 Kotlin isNullOrBlank 对齐
trimEmpty([32, 97, 32]) = false
7 is int = true; >0=true
7.0 is int = false; >0=false
3.5 is int = false; >0=false
'7' is int = false; >0=false
true is int = false; >0=false
null is int = false; >0=false
```

- Dart `String.trim().isEmpty` 对空格、Tab、LF、CRLF、NBSP 均判空，和 Kotlin `isNullOrBlank()` 一致；解析器必须以 `trim().isEmpty` 拒绝。
- Dart `int` 严格区分 `double`；`7.0`、`3.5` 不是 `int`，可直接拒绝；`num` 不可直接接受（须 `is int`）。
- Flutter `StandardMessageCodec` 从 Kotlin `Long` 到 Dart 为 `int`；从 Kotlin `Int` 也是 `int`；`Double` 为 `double`；`BigInteger` 为 `BigInt`（需要拒绝）。

---

## 4. 状态机和生命周期图

### 4.1 当前真实状态（无 clip 生命周期层）

```text
业务信号(PetSignals)
   └─ reducePetMood (pet_mood.dart) ──> PetMood ──> petStateProvider (PetState: state/tier/bubble/...)
                                                   ├─> PetOverlayBridge.push -> Native PetOverlay (PetPlayer tokenless)
                                                   └─> PetStage (App 内渲染；本地 _reaction + Timer(playOf))
Native onClipDone ──> PetOverlayChannel._listen default ──> PetOverlayActions.handle default null
                     (无 Stream、无状态、无校验；平台回 success)
Native tokenized path: 代码存在 (ActiveClip/pending/confirmShown/forwarder)，生产调用不传 clip → 永不触发
```

### 4.2 目标（阶段 4 应建立的最小独立视觉 clip 生命周期）

```text
[Idle]
  │ beginClip(token, gen, durationMs, loop)
  ▼
[Active] ── natural/cancelled(token,gen 匹配) ──> [Cleared]（只清 clip 视觉状态；PetState 不变）
  │ replace(new token/gen) ──> [Active(new)]（旧 timer 取消，旧事件按 gen/token 丢弃）
  │ loop=true ──> 无 TIMEOUT（只接受取消）
  │ local timeout（仅 one-shot）──> [Cleared]（D15：不发 MethodChannel）
  │ dispose/engine detach ──> [Cleared]，取消 timer/subscription
  └─ still/暂停 ──> 冻结/暂停 TIMEOUT（需明确的 still 信号，当前缺失）
```

### 4.3 12 个场景逐项对照

| # | 场景 | 当前 Dart 真实行为 | 目标阶段 4 行为 / 归属 |
|---|---|---|---|
| 1 | 新 reaction 开始 | App 内 `PetStage._play` 设 `_reaction` + timer；Native `PetPlayer.react` 仅本地 touch（tokenless）；无 Dart clip 状态 | 未来 Dart `ClipTokenSequence` 生成 `clipToken`；`PetClipLifecycleController.beginClip` 记录 active/timer；`PetState` 不变 |
| 2 | 新 reaction 替换旧 | `PetStage._play` 取消旧 `_reactionTimer`（727）并覆盖 `_reaction`；Native `react` 覆盖旧；无事件 | 新 `clipToken` 使旧失效；取消旧 timer；旧 `onClipDone` 因 token/gen 不匹配丢弃 |
| 3 | 自然结束 | Native tokenized `confirmShown` 才产生 NATURAL（生产未触发）；App 内 timer 到 `playOf` 清 `_reaction`；Dart 无 `onClipDone` 接收 | Dart 解析 `reason=natural`、匹配 gen/token 后清视觉 active、取消 timer、幂等；不修改 `PetState` |
| 4 | 主动取消 | Native `endReaction` 对 tokenized 返回 CANCELLED（生产未触发）；App 内 `_clearReaction`/drag 取消 timer；无事件 | 解析 `cancelled` 同样匹配后清理；重复/迟到无副作用 |
| 5 | 新状态覆盖旧 | Native `setState` 不清 reaction（N9）；`stateKey` 变化重启 base 动画（791-795）；App 内 `_onState` 仅 sleeping/waking 清 reaction | 业务 `PetState` 更新不改 clip 视觉 lane；clip 结束仅清 clip 视觉字段；不误结束/重建业务状态 |
| 6 | loop 动画 | Native `reactionLoops` 永不 pending/confirm；App 内 `drag` 不是 `_play`（由 build 动画选择）；无 timer | `loop=true` 不设 TIMEOUT；仅 explicit cancel 可清；不得因无事件判为 natural |
| 7 | still 静止帧 | Native `still` 冻结 tokenized elapsed 且 `confirmShown` 拒绝（`FrameClock.kt:169-183`）；tokenless 旧时序不变；Dart 无 still 精确信号 | 未来 timeout 需可暂停/冻结；若无法从 Dart 得知仍（当前无字段），记录为未解决/决策；不得把 still 当自然结束 |
| 8 | 后台/前台 | `appForegroundProvider` 变化 → `PetState.foreground` 推送；`PetMoodController` 定时器继续按 clock；`PetStage` `_visible` 受 prefs/uiMode/covered；`pet_focus_background_test` 证明无帧时 focus 结束仍被报告 | 后台期间 timer/时钟策略须用可注入时钟并明确暂停/恢复；不改变旧包行为 |
| 9 | Provider/Controller 销毁重建 | `PetMoodController` dispose 取消 `_timer`/事件订阅（598-601）；`PetOverlayChannel` normal Provider 无 dispose/close；`PetOverlayBridge` 卸载时 `setActionHandler(null)`（271） | 新 `PetClipLifecycleController` 必须在 `ref.onDispose` 取消 timer/订阅并清 active；`PetOverlayBridge` 重新挂载立即推送会重复 state 由 Native `stateKey` 吸收 |
| 10 | Native Overlay 销毁重建 | `removeWindows()`：`player.endReaction()` 丢弃、`clips.reset()`、ticket 失效（`PetOverlay.kt:1024-1052` 附近/R6 结构）；Dart 无通知 | Dart 不能假设会收到 CANCELLED；本地 TIMEOUT/引擎重建需清 active；Native 重发 state 由 `stateKey` 重建 |
| 11 | MethodChannel 暂时不可用 | `push` 捕获 `MissingPluginException/PlatformException` 吞掉（286-294）；`status` 返回 unavailable；无 `onClipDone` | 新 listener 注册不应崩溃；无事件时仅本地计时器兜底；不把缺失插件/旧 Native 当 natural |
| 12 | 迟到、重复、乱序事件 | Dart 无接收/无幂等；Native `confirmShown` 清身份使重复 confirm 返回 null；`ClipEventForwarder.validate` 严格校验 | Dart `generation` 优先、`clipToken` 次之；active 不匹配直接丢；对同一实例 `ended` 标记/active 清除保证幂等；不重放 |

**分层职责（目标）：**

| 职责 | 负责层 | 现状 |
|---|---|---|
| 生成 `clipToken` | Dart 新 `ClipTokenSequence`（app 级单例 Provider） | 不存在 |
| 生成/递增 `runGeneration` | Dart 新 run-generation 所有者（需基于可观察 run 生命周期；当前无权威 attemptId） | 不存在；`PetMood/PetState` 无此字段 |
| 判定事件是否有效 | Native `ClipEventForwarder.validate` + Dart `parseClipDone` + controller 的 generation/token 比较 | 仅 Native 有；Dart 无 |
| 结束视觉状态 | Dart `PetClipLifecycleController`（只改 clip 视觉 lane，不改 `PetState`） | 不存在；“视觉字段”当前不存在（阻塞 §11） |
| 本地 TIMEOUT | Dart controller 注入的 timer/clock；仅 one-shot；不发 MethodChannel | 不存在 |
| 取消 timer | controller 的 replace/end/dispose/`ref.onDispose`；现有 `PetStage/PetMood` timer 各自取消 | 现有 Stage/Mood 已做；clip 层未建 |
| 避免旧事件结束新动画 | generation 不匹配整条丢弃；同代 token 不匹配丢弃；active 已清忽略迟到 | 待建 |
| 避免重复结束 | 匹配后先清 active/cancel timer，再记录事件；后续同 token/gen 无 active 直接忽略 | Native 已一次；Dart 待建 |
| 避免残留旧 timer | 每次 begin 先 cancel；timer 回调校验 token/gen 与 active 身份；dispose cancel | 待建 |

---

## 5. TIMEOUT 与定时器分析

### 5.1 历史 600 ms `_tapTimer` 的真实状态

- **当前 HEAD 不存在**：`grep -rn "_tapTimer" app/lib` 0 处；`app/lib/pets`/`app/lib/ui/pets` 无 `Timer(Duration(milliseconds: 600))`（只有测试 `pump(Duration(milliseconds: 600))` 与无关 UI 常量）。
- 唯一来源是历史/其他分支 `22e85e6f` 的 `app/lib/pets/pet_presentation_controller.dart`：`_tapTimer` 字段（28），`Timer(const Duration(milliseconds: 600), ...)`（139-140）。
- `DESKTOP_PET_RISK_REGISTER.md:51,57`、`DESKTOP_PET_INTEGRATION_PREP.md:117-119`、`DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md:580` 均把它作为“历史缺陷/旧实现”引用；`E3_CLIP_LIFECYCLE_DESIGN.md:7` 明确禁止把 600 ms 定时器当作播放结束。**不得照搬。**

### 5.2 当前真实定时器清单

| 定时器 | 位置 | 时长来源 | 取消/清理 | 是否可当作 E3 clip TIMEOUT |
|---|---|---|---|---|
| `PetStage._reactionTimer` | `pet_stage.dart:332,724-735` | `pack.playOf(anim)`（`pet_pack.dart:253` = `playMs` 覆盖或 `durationMs`） | `_play` 取消旧（727）、`_clearReaction`（738）、`dispose`（400） | **否**：是 App 内 stage 本地 reaction；无 token/gen/事件；`playOf` 可能含 `playMs` 覆盖 |
| `PetStage._variantTimer` | `pet_stage.dart:334,609-617` | `playOf` 或 `anim.durationMs` | 新 variant/状态（585）、dispose（401） | 否（状态装饰） |
| `PetStage._idleTimer` | `622-664` | `pack.idleEvery.draw(...)` | 状态变化/离开 idle/dispose（402） | 否 |
| `PetStage._roamTimer` | `632-633` | `PetMetrics.roamEvery.draw(...)` | 状态/拖拽/dispose（403） | 否 |
| `PetStage._unhideTimer` | `1023-1028` | prefs hiddenUntil | 重新 arm/dispose（404） | 否 |
| `PetMoodController._timer` | `pet_signals.dart:584,635-641` | reducer 返回 `next`（`minDisplay`/`autoReturn`/bubble） | `_arm` 取消旧、`ref.onDispose`（598-601） | 否（状态展示节拍） |
| `PetOverlayChannel` | 无 Timer | — | 无 dispose/close | 不适用（需新建 clip timer） |
| Native `PetPlayer` tokenized | `FrameClock.kt:206-215` + `ClipFrameCoordinator.kt` | `anim.totalMs`（Native `PetPack.kt:64` = frames sum） | `clips.reset`/coordinator | 是 Native 自然结束判定；不是 Dart timer |

### 5.3 为什么 600 ms 不成立（实证）

- Fixture pack 真实时长（`app/test/fixtures/pets/*.json`）：
  - `deepy-whale.json`：`tapLeft/react-left` **40 帧 / 2000 ms**（one-shot），`tapRight` 2000 ms；`drag/react-drag` 24 帧 / **1200 ms**、**loop=true**。
  - `whale-girl.json`：`tapLeft/poke-left` **11 帧 / 2110 ms**；`tapRight` 2110 ms；`drag/drag` 10 帧 / **900 ms**、**loop=true**。
- 600 ms 会在 tap one-shot 自然末帧前 ~1.4-1.5 s 触发；drag 是 loop，根本不应有结束 timer；`PetMood` 的 `minDisplay`（working/thinking 1000 ms，attention 5200 ms 等）也不是 clip 时长。**不存在“所有动画 600 ms”的依据。**

### 5.4 建议的 TIMEOUT 口径（阶段 4 设计输入，非已实现）

- 只有 **one-shot tokenized** clip 才允许 TIMEOUT；`loop=true` 永不 TIMEOUT。
- 主时长使用动画帧总时长 `PetAnimation.durationMs`（`pet_pack.dart:55`，等于 Native `PetAnimation.totalMs` `PetPack.kt:64`，也是 `FrameClock` tokenized 的 `r.totalMs`），**不要用 `PetPack.playOf`**（其可能被 `timings.playMs` 覆盖，`pet_pack.dart:253`；Native tokenized 不使用 `playMs`）。
- 增加安全余量覆盖 Native 确认/重试：R6 `ClipFrameCoordinator` 的 pending 重试为 `PENDING_RETRY_MS=100` × `PENDING_RETRY_LIMIT=20`（约 1.9 s，见 `ClipFrameCoordinator.kt:214-217`）加上一帧/调度余量；建议将 `ClipTimeoutPolicy` 做成可注入常量/策略（例如默认 `durationMs + 2000ms` + 100-250ms 调度余量，最终由产品与测试锁定），**禁止硬编码 600**。
- `still`/暂停：Native tokenized still 冻结 elapsed（`FrameClock.kt:140-199`），Dart 目前没有精确 still 信号（`PetState.reduceMotion` 不是同一语义）；TIMEOUT 必须支持暂停/恢复，否则会在 Native 冻结时误清。该信号缺失列为阻塞/决策。
- 计时器必须：
  1. 每次 `beginClip`/替换先 cancel 旧 timer；
  2. 回调检查 active 的 `(clipToken, runGeneration)` 与当前 timer 身份后才执行 `expireClipLocally`；
  3. `expireClipLocally` 只清 visual lane、绝不调用 MethodChannel、绝不改 `PetState`（D14/D15）；
  4. `dispose`/engine detach/channel unavailable 时取消并清 active（无 native 事件也可退出）；
  5. 使用可注入 clock/timer（测试用 `fake_async`/专用 clock，不用真实等待）。

### 5.5 竞争关系表

| 先后 | 结果（目标） |
|---|---|
| NATURAL 先到 | 匹配 gen/token → 清 active、cancel timer、记一次结束；随后 TIMEOUT 无 active 不执行 |
| TIMEOUT 先到 | 清 visual active、cancel timer、记 local expiry（不发 Channel）；随后 NATURAL/CANCELLED 无 active（或新 clip token 不同）被丢弃；不重复清 |
| CANCELLED 先到 | 同 NATURAL 清 active/cancel timer；随后 timer/NATURAL 忽略 |
| 新 clip 先开始 | 旧 timer cancel；旧事件 gen/token 不匹配丢弃；新 clip 独立计时 |
| 重复同事件 | active 已空 → 幂等忽略；不产生第二次副作用 |

---

## 6. 旧版本兼容分析

**Native R6 边界事实：**

- 生产 `PetOverlay.react` 所有调用不传 `ActiveClip`（`PetOverlay.kt:799-805` 默认 null；1269 tap、drag 序列 229-232）；`push`/`PetPush.fromMap` 无 clip 字段（`OverlayPolicy.kt:135-215`）。
- tokenless 路径保持旧时序：`FrameClock.kt:218-225` 到 `totalMs` 同一次 `frame()` 清 reaction 并回 primary；不产生 `Frame.pending`/`ClipEnd`/`onClipDone`（设计 §4.2、§9）。
- 旧包（无 `visual`）`PetPack.visual == null`；`PetStage` 用 `pack.animFor`/`playOf`；`PetVisual` 仅解析；旧包不应被新路径改写（B3）。

| 场景 | 预期行为 / 风险控制 |
|---|---|
| 旧 Native（无 `onClipDone`）+ 新 Dart | 新 Dart 注册 listener 不依赖 Native 事件；无事件不崩溃、不把缺失当 natural；旧 IPC 方法（push/status/actions）不变 |
| 新 Native + 旧 Dart | 旧 Dart `_listen` default → `_actions` default null 返回 success；Native 记 SENT 但无状态变化，不崩溃（当前现状） |
| 应用升级（旧包/新包混合） | 旧包无 token/tokenless 不进入 pending；新 Dart 的 clip lane 仅由显式 clip 启动，tokenless 不创建 active、不启动 clip timer |
| 插件未注册 / Desktop / MissingPluginException | `push`/`reloadPack` 捕获；`status` 返回 unavailable；`onClipDone` 不会到达；clip controller 不因缺失事件崩溃或伪造结束 |
| 桌宠未启动 / Overlay 关闭 | Native 不加载/不显示；Dart `PetState` 仍更新、push 被忽略；无 onClipDone；不改变旧行为 |
| 旧包无 `visual` | `PetVisual.parse(null)` 返回无 visual；不使用新 presentation；`PetStage`/Native 保持旧渲染与旧时序 |
| 新 Dart 的 TIMEOUT | 只能对显式 tokenized one-shot 启动；旧包/旧 Native 不发 token → 不启动；不得用“无事件”推导自然结束 |
| Engine detach/attach | Native `onDetachedFromEngine` 先 `clipForwarder=null` 再 `detachProducer`（`PetOverlayPlugin.kt:100-108`）；旧事件不能到新 Engine；Dart 应在 provider/engine 生命周期清 active（当前无 engine detach 钩子，列为风险/决策） |

---

## 7. 完整测试盘点及测试矩阵

### 7.1 现有测试与基础设施

| 类别 | 文件/命令 | 本轮结果 / 覆盖 |
|---|---|---|
| Dart pet 全量 | `flutter test test/pets`（442 tests） | **442 passed，exit 0**；覆盖 mood/stage/pack/import/overlay actions/status/settings/golden 等 |
| 关键文件 | `pet_mood_test.dart` 40 例；`pet_stage_test.dart` 25 例；`overlay_channel_test.dart` 17 例；`pet_overlay_keepalive_test.dart` 2；`pet_focus_background_test.dart` 1；`pet_overlay_renderer_prefs_test.dart` 4；`pet_stage_pause_gate_test.dart` | 状态/优先级/定时器/生命周期/Channel status/actions；**无 onClipDone、clip token、generation、clip timeout** |
| Fake Native | `test/pets/overlay/fake_overlay_native.dart:1-117` | `install()` mock method call handler；`emitStatus`/`emitOpenSettings`；**无 `emitClipDone`** |
| MethodChannel 测试 | `overlay_channel_test.dart:55` 等 | 有 `TestDefaultBinaryMessengerBinding.handlePlatformMessage` 模式；可复用扩展 `onClipDone` |
| fake_async/clock | `pubspec.lock:60 clock`、`201/204 fake_async 1.3.3`（transitive）；测试已用 `TestClock` | `fake_async` 可用但为 transitive；新测试若直接 import 需按 pubspec 规范加 dev_dependency 或使用现有 `TestClock`/`pump` |
| Android instrumentation | `android/app/src/androidTest` 仅 3 文件（phone background/shell），无 pet | 无 pet 设备测试；`adb devices` 空 |
| integration_test | `app/integration_test/ios_engine_check.dart` 仅 iOS engine check | 无 pet integration test |
| CI | `.github/workflows/android.yml:10` push 仅 `main`/`ui-chuan-shui`/tags；pet gate 在 249-266：`flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets` + `flutter test`（排除 `pet_golden_test.dart`） | **本分支不会被自动触发**；无 instrumentation job；不能把本地测试说成 GitHub CI 通过 |
| Analyze（本轮） | `flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets` | **0 errors / 0 warnings / 19 infos，exit 0** |

### 7.2 阶段 4 必须补的测试矩阵

（“最终状态/副作用”列即验收断言；测试目标中的 `ClipDoneParser/ClipLifecycleController` 为阶段 4 建议新增类，`PetOverlayChannel` 为现有类。）

| ID | 场景/输入 | 最终状态/副作用断言 | 建议测试位置/阶段 |
|---|---|---|---|
| D01 | 合法 NATURAL `{clipToken:"c1", runGeneration:1, reason:"natural"}` | 专用 Stream 收到一次；匹配 active → 清视觉 active、cancel timer；`PetState` 引用不变；不调用 `_actions` | `clip_done_test.dart` / `clip_lifecycle_test.dart` D1/D2 |
| D02 | 合法 CANCELLED 同结构 | 同 D01，reason=cancelled；只一次 | 同上 |
| D03 | `clipToken=""` | 解析拒绝/null；Stream 不 emit；不抛异常；不调用 actions | `clip_done_test.dart` D1 |
| D04 | `clipToken=" "`、`"\t"`、`"\n"`、`"\r\n"`、`"\u00A0"` | 全部拒绝（`trim().isEmpty`）；不 emit | D1 |
| D05 | token `null`/int/bool/List | 拒绝 | D1 |
| D06 | `runGeneration=0` | 拒绝 | D1 |
| D07 | 负数 `-1`/`Long.MIN` 等 | 拒绝 | D1 |
| D08 | `3.5`、`7.0`、`NaN`、`+Infinity`/`-Infinity`（double） | 拒绝（`is int` 为 false；不截断） | D1 |
| D09 | 字符串 `"7"`、bool `true`、null | 拒绝 | D1 |
| D10 | 未知 reason `"timeout"`/`"done"`/空串/null/int | 拒绝；不进入 stream | D1 |
| D11 | 多余字段、缺字段、非 Map 参数 | 拒绝（精确三键）；不 emit；不抛 | D1 |
| D12 | 未知方法（如 `ask`/`foo`）仍走 action | 原行为不变；`onClipDone` 不进入 `_actions`（用recording action handler断言0次） | `overlay_channel_test.dart` D1 |
| D13 | 旧 token（当前 active 是新 token，generation 相同） | 丢弃；新 active 不变；timer 不被取消 | `clip_lifecycle_test.dart` D2 |
| D14 | 旧 generation（event.gen < active.gen） | 整条丢弃（generation 优先）；不改变 active/timer | D2 |
| D15 | 同 token 不同 generation | 丢弃（generation 不匹配优先） | D2 |
| D16 | 重复 NATURAL（同一 token/gen 两次） | 第一次清理并 cancel timer；第二次幂等忽略；无第二次副作用 | D2 |
| D17 | 重复 CANCELLED / CANCELLED 后迟到的 NATURAL | 第一次清理；后续忽略 | D2 |
| D18 | 乱序：先收到新 gen/新 token 事件，后收到旧事件 | 新事件按当前 active 处理/或丢弃不匹配；旧事件不覆盖新 active；最终状态正确 | D2/D4 |
| D19 | TIMEOUT 与 NATURAL 竞争（先 NATURAL 再推进 clock；先 TIMEOUT 再送 NATURAL） | 先到者生效；后者无 active 忽略；TIMEOUT 不调用任何 MethodChannel | `clip_timeout_test.dart` D3 |
| D20 | CANCELLED 与 TIMEOUT 竞争 | 先到者清理并 cancel timer；后者无效；无重复清 | D3 |
| D21 | 新 reaction 替换旧 reaction（begin B 在 A active 时） | A timer cancel；A token 失效；A 迟到事件丢弃；B 独立计时；旧 timer 不再触发 | D2/D3 |
| D22 | Provider dispose 后事件到达 / controller dispose | subscription 取消；timer 取消；active 清；后续 stream 不触发状态变更；无泄漏 | D2/D3 |
| D23 | Native 不可用 / `MissingPluginException` | 注册 listener 不崩；无事件不伪造结束；现有 push/status 行为不变 | D1/D4 |
| D24 | 旧 Native 没有 `onClipDone` | 无事件不崩溃；不把缺失当 natural；无 tokenless timer；旧状态/渲染不变 | D1/D4 |
| D25 | loop clip 启动 | 不创建 TIMEOUT；无事件不自动清；仅显式 cancel 清；NATURAL 不应被接受/按策略拒绝 | `clip_timeout_test.dart` D3 |
| D26 | tokenless 旧调用/旧包 | 不进入 clip lane；不创建 timer；不改 `PetStage` 旧 reaction 时序/`PetState`；旧测试全回归 | D2/D4 + 现有 442 |
| D27 | MethodChannel handler 被另一 `PetOverlayChannel`/action handler 覆盖或重置 | 断言 handler 注册/替换规则；onClipDone 不落入 actions；测试隔离（tearDown） | `overlay_channel_test.dart` D1 |
| D28 | 应用前后台切换 | 后台状态变化仍推送（现有 `pet_focus_background_test` 逻辑）；Dart timer 在恢复后按 clock 正确过期/不早于 | D3/D4 widget |
| D29 | Engine detach/attach（可模拟） | 旧 engine 事件被 Native 拦截；Dart 清理旧 active/subscription；新 engine 可重建 | D4/设备 |
| D30 | 快速连续点击/替换 | 每次新 clip 取消旧 timer；不残留旧回调；无重复结束；App 内 `PetStage` 现有测试不回归 | D2/D3 + `pet_stage_test` |
| D31 | 拖拽取消与自然结束竞争 | Native `DragReactionSequence`/confirm 已测；Dart 侧 cancel 旧 clip 一次、loop drag 不结束；旧事件不污染 | D2/D3 + Native N27 |
| D32 | Overlay 销毁/重建 | Native 不发 CANCELLED（丢弃）；Dart 无 active 事件最终由 timeout/重建清；不误报用户取消 | D4/设备 |
| D33 | 发送成功 ≠ Dart 消费 | 未知方法/畸形事件仍可能返回 success；断言 SENT 不代表业务状态变化；文档/测试记录 | D1/D4 |
| D34 | 定时器泄漏/残留 | 每次 begin/replace/end/dispose 后计时器队列无残留；`fake_async`/clock 证明不触发旧回调 | D3 |
| D35 | 真机/设备 | 真实 Native tokenized 事件、窗口销毁/重建、Engine detach、Choreographer、真实拖拽（若 Native 生产 token 接入） | D5 设备，当前未执行 |

---

## 8. 全生命周期风险表

| ID | 风险 / 触发条件 | 影响 | 现有保护 | 缺失保护 | 验证方法 | 建议阶段 |
|---|---|---|---|---|---|---|
| DR01 | 事件丢失：Native `NOT_IMPLEMENTED`/ERROR/异常；Dart 未监听；旧 Native 无事件 | Dart 视觉 clip 永久残留（若未来有 active）；或 Native 误以为已消费 | Native `ClipChannelSender` 仅诊断不重试；`ClipEventForwarder` 校验 | Dart 无接收/无超时；无 ack 语义区分 | D19/D24/D33；fake channel 失败注入 | D1/D3 |
| DR02 | 事件重复：同 ClipEnd 多次/JSON 重放 | 重复清理或错误影响新 clip | Native `confirmShown` 清 reaction 后返回 null（N3）；`endReaction` 清 | Dart 无 active/ended 幂等检查 | D16/D17 | D2 |
| DR03 | 事件乱序：旧 generation/token 后到 | 旧事件清掉新 clip | Native `validate` + `confirmShown` 身份比较（N19） | Dart 无 generation/token 比较 | D13-D15/D18 | D2 |
| DR04 | 过期事件污染：provider 重建/新宿主 | 新动画被旧事件清 | Native `ownsProducer(token)` + detach 顺序 | Dart 无 active 身份/宿主世代；无 engine 生命周期钩子 | D22/D29 | D2/D4 |
| DR05 | generation 重置/回绕：Dart 重构/进程重启/无权威 attemptId | 旧事件与新 clip 同 generation | 设计禁止时间戳/随机伪造；Native 仅回传 | 当前 Dart 无 runGeneration；无 attemptId；需定义 app 级所有者 | D2/跨端 | D2/决策 |
| DR06 | Timer 泄漏/残留：replace/dispose 未取消 | 旧 timer 触发清理新 clip；资源泄漏 | `PetStage`/`PetMoodController` 已 cancel；未来 controller 需同 | 无 clip timer 实现；`PetOverlayChannel` streams 无 close | D34/D22 | D3 |
| DR07 | Provider 重建：`PetOverlayBridge`/`PetStage` 卸载重挂 | fireImmediately 重复 push；subscription 丢失/重复 | `PetOverlayBridge` 监听/`setActionHandler(null)`；Native `stateKey` 去重 | `PetOverlayChannel` provider 非 autoDispose、stream 无 close；clip controller 不存在 | widget test D22/D28；现有 keepalive | D2/D4 |
| DR08 | Channel handler 被覆盖：多 `PetOverlayChannel` 实例或 action 重注册 | `onClipDone`/status 丢失 | `_listening` 实例内单次；生产单一 provider | 无实例级全局唯一检查；`setActionHandler(null)` 不卸载 handler；测试创建多实例 | D27 | D1/D4 |
| DR09 | Native/Dart 生命周期不同步：后台/窗口销毁/Engine detach | Dart 等不到结束或错过清理 | Native teardown 静默丢弃/不回报；attach/detach producer 门控 | Dart 无 engine detach/window destroy 通知；无 active 清理路径 | D10/D28/D29/D32 | D2/D4 |
| DR10 | 旧包/旧 Native 兼容：tokenless 无事件 | 若 Dart 把无事件当 natural 会误清；旧包时序被改 | Native B1-a/B3；tokenless `FrameClock` 旧时序；`PetPack.visual` 可空 | 当前无 Dart 新逻辑；契约需测试锁定 | D24/D26 + 现有 442 | D1/D4 |
| DR11 | loop/one-shot 混淆 | loop 被 600/超时错误结束；one-shot 不结束 | Native `reactionLoops` guard；PetStage drag 单独路径 | Dart 无 loop 标记；历史 600ms 曾存在；新 timer 设计需区分 | D25/D26 | D2/D3 |
| DR12 | still 误触发结束 | Native still 冻结时 Dart 超时清视觉；或把首帧确认误判 | Native `confirmShown` still 拒绝；tokenless 不变 | Dart 无精确 still 信号；timeout 未实现暂停/冻结 | D7/D3 | D3/决策 |
| DR13 | 快速连续点击/替换 | 旧 timer/旧事件清掉新 reaction | `PetStage._play` cancel timer；Native `react` 替换/身份失效 | Dart clip layer 无 token/generation；`PetStage` timer 无 identity 检查（依赖 cancel/单线程） | D21/D30；`pet_stage_test` | D2/D3 |
| DR14 | 拖拽取消 vs 自然结束 | 重复结束/旧事件污染/误报取消 | Native `DragReactionSequence` + `confirmShown`/`removeWindows`；PetStage `_clearReaction` | Dart 无 token 化 drag/reaction；无事件消费 | D31；Native JVM N27/R5 | D2/D4 |
| DR15 | 后台/前台切换 | Timer 节流/暂停导致早/晚过期；push 顺序 | `appForegroundProvider` 进 `PetState`；focus background 测试；Native `evaluate` 隐藏 | 无 Dart clip timer 后台策略；无 monotonic deadline | D28/D3 | D3/D4 |
| DR16 | Overlay 销毁/重建 | Dart 以为 clip 仍 active 或错过取消；旧事件不达 | Native `removeWindows` 丢弃 `endReaction`/`clips.reset`；ticket 隔离 | Dart 无销毁通知；仅本地超时；无重建快照同步 | D32/D29 | D2/D4 |
| DR17 | 多个状态来源同时更新 | `PetMood`/`PetState`/`PetStage._reaction`/Native `PetPlayer` 各自不同步；新 clip lane 与业务状态冲突 | `PetState` 是唯一业务投影；`PetStage` 仅本页；Native 只吃 push | 无统一 Dart 视觉 clip owner（待建）；`PetStage._reaction` 与 Native 独立 | D21/D26/D30 | D2/D4 |
| DR18 | 测试覆盖不到真实设备 | 设备上的 WindowManager/Choreographer/Engine detach/真实触摸/后台 timer 未验证 | JVM/Native 283 + Dart 442；fake channel | 无 pet instrumentation、无 `onClipDone` Dart 测试、CI 不跑分支、无设备 | §7 D35；最终需设备证据 | D5 |
| DR19 | Native 发送成功被误当 Dart 消费 | 诊断误判、验收虚高 | `ClipChannelSender` 只在 success 记 SENT；`ClipEventForwarder` 注释 | Dart 当前 unknown method 返回 success；无消费 ack | D33 + 代码审查 | D1/D4 |
| DR20 | Token/type 解析不一致（Kotlin vs Dart） | 合法事件被 Dart 拒或非法被接受；空白/NBSP/浮点差异 | Native R2 严格规则；Dart trim 实测一致 | Dart 尚未实现 | D01-D12 跨端样本 | D1 |
| DR21 | 无 Native 生产 token 源 / 无视觉字段 / 无 generation 权威 | 阶段 4 只能做机制，X9/X10 无法端到端；D14/D15 无对象可清 | Native `ActiveClip` 机制可测；设计明确 B1-a | Native 不传 clip；Dart 无 presentation；无 runGeneration/attemptId | 代码 grep + 跨端测试 | §11 阻塞决策 |

---

## 9. 完整实施总方案（阶段 4）

> 本方案只提出，不执行。依赖 §11 的阻塞决策；在决策前最多完成 D1–D3 的纯 Dart 机制与测试，不能宣称 E3 全链路。

### 9.1 允许/禁止范围

**允许（建议）：**

- 修改 `app/lib/pets/overlay_channel.dart`：只新增 `onClipDone` 分发与专用 Stream（不改变现有 push/status/actions 协议）。
- 新增纯 Dart：`app/lib/pets/clip_done.dart`（事件/解析校验）、`app/lib/pets/clip_lifecycle.dart`（状态机/控制器/timer）、`app/lib/pets/pet_clip_runtime.dart`（如需 app 级 Provider/runGeneration 所有者）。
- 新增测试：`app/test/pets/overlay/clip_done_test.dart`、`clip_lifecycle_test.dart`、`clip_timeout_test.dart`、`overlay_clip_channel_test.dart`；扩展 `test/pets/overlay/fake_overlay_native.dart` 的 `emitClipDone`（仅测试 helper）。
- 最终阶段更新 `docs/pets/DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`（阶段 4 状态/证据）、`DESKTOP_PET_ENGINEERING_SCOPE.md`、`DESKTOP_PET_RISK_REGISTER.md`（新增/更新风险）。

**禁止（冻结，未批准不得改）：**

- Native 源码（`app/android/**`）：Dart 阶段 4 不改 Native；若需 Native 生产 tokenized reaction / Dart→Native clip 命令，单独立项/审批（见 §11）。
- `app/lib/pets/pet_state.dart`、`pet_mood.dart`、`pet_signals.dart`、`pet_library.dart`、`pet_archive.dart`、`pet_pack_validator.dart`、`pet_pack.dart`（旧包兼容/解析冻结）。
- `app/lib/pets/pet_visual.dart`、`pet_presentation*`（当前不存在；不得引入 P1–P7 代码/cherry-pick）。
- `app/lib/ui/pets/pet_stage.dart` 的旧渲染/旧 reaction 行为（除非另行批准视觉接入；阶段 4 先不改）。
- `AndroidManifest`、Overlay Service 生命周期、Flutter Bridge/展示层（除允许的 channel 扩展）、`.github/**`、`main`、`ui-chuan-shui`。
- 禁止新增 `reactionToken`、第二 MethodChannel、TIMEOUT MethodChannel 事件、`presentationRevision`；禁止 cherry-pick `feat/pet-p1-p7`；禁止启动 Phase 0/1。

### 9.2 分阶段

| 阶段 | 前置 | 具体改动 | 自动化测试 | 提交边界 | 验收 | 回滚 |
|---|---|---|---|---|---|---|
| **D0 准备** | §1 基线 clean；本审计经确认 | 不产生产代码；建立 `fake_overlay_native.emitClipDone` 测试能力（仅测试 helper，或随 D1 提交）；冻结文件基线 | 现有 442/283 重跑 | 可与 D1 合并或独立 `test(pet): ...` | 基线记录、无冻结改动 | revert |
| **D1 协议接收** | D0；§11 对解析语义确认 | `clip_done.dart`：`ClipDoneEvent`、`ClipDoneReason`、`parseClipDone`（精确三键、token trim non-empty、`is int` >0、reason 两种；拒绝 Float/NaN/±Inf/字符串/布尔/BigInt/额外键/非 Map）；`overlay_channel.dart` 新增 `_clipDoneEvents` Stream + `clipDoneEvents` getter，`_listen` 显式 `case 'onClipDone'`（先解析、有效 add、无效丢弃/诊断，**不进 `_actions`**）；不改变 status/actions | `clip_done_test.dart` 全矩阵 D01-D12/D20 样本；`overlay_channel_test` 注入 `emitClipDone` 断言 Stream/不触发 action handler；无插件/异常不崩 | 单独提交 `feat(pet): Dart 阶段4 D1 接收并校验 onClipDone` | 解析器严格测试全绿；`onClipDone` 绝不进 `_actions`；现有 overlay tests 17 不回归 | revert |
| **D2 状态机与身份** | D1 | `clip_lifecycle.dart`：`PetClipVisualState`/`ClipLifecycleController`（纯类、可注入 clock/timer/stream）；`ClipTokenSequence`（app 级单例；`next(runGeneration)`；不复用活动 token）；generation 由新 `PetClipRuntime`/run tracker 持有（见 §11 决策；若不可观察则保持同 gen 并记录限制）；`beginClip` 替换旧并 cancel timer；`onClipDone` 按生成代优先/token 次之匹配，重复/迟到/旧代丢弃；`endClip` 只清 visual lane；`PetState` 未触碰；不修改 `PetMood/PetSignals` | `clip_lifecycle_test.dart` D01-D22/D26；断言 `PetState` 引用/值不变、active/timer 副作用；`PetStage`/mood 现有 442 回归 | 单独提交 `feat(pet): Dart 阶段4 D2 clip 身份与生命周期状态机` | 旧代/旧 token/重复/乱序全部无污染；无 timer 残留；`PetState` unchanged | revert |
| **D3 TIMEOUT/定时器** | D2 | `ClipTimeoutPolicy`：one-shot `durationMs`（`PetAnimation.durationMs`/Native `totalMs`）+ 可配置 grace（覆盖 Native pending 20×100ms ≈1.9s + 调度余量，建议默认 ≥2s 级别，最终由产品确认；**绝不复用 600ms**）；loop 不排 timer；still/暂停支持策略（若 §11 决策无法提供信号则记录限制）；`expireClipLocally(token, gen)` 仅清 visual lane，不发 Channel、不改 `PetState`；`dispose/replace/end` cancel；timer 回调身份校验 | `clip_timeout_test.dart` D19/D20/D21/D22/D25/D34，使用 `fake_async`/注入 clock；验证先/后到竞争、无泄漏、D15 无 MethodChannel | 单独提交 `feat(pet): Dart 阶段4 D3 本地 TIMEOUT 与清理` | 600ms 未出现；TIMEOUT 仅 one-shot；无 outbound；loop 不超时；timer 全部清理 | revert |
| **D4 接线与 Provider** | D1–D3；§11 视觉字段/入口决策 | 新增 app 级 `PetClipRuntime` Provider（监听 `channel.clipDoneEvents`，dispose 取消订阅/timer）；如决定引入 visual lane：明确与 `PetStage`/future renderer 的只读接口；**不修改 `PetState`/`PetMood`**；若仅机制无消费者，明确标记“未接入渲染/无用户可见变化” | widget/provider 测试 D22/D28/D29 模拟；无插件/无事件；旧包 442 回归；检查无重复订阅 | 单独提交 `feat(pet): Dart 阶段4 D4 接入 clip 生命周期 Provider` | provider 生命周期无泄漏；旧行为无回归；未宣称视觉闭环（若未接） | revert |
| **D5 跨端与设备** | D4 + §11 Native token 源决策；需设备/模拟器 | 若 Native 另行授权生产 token 接线：跨端 X9–X12 + Flutter Engine detach/attach + 真实 Overlay 窗口/拖拽/Choreographer/后台；若未授权：仅能做到 fake Native 测试，**明确 X9/X10 未完成**，不 merge 假通过 | `flutter test` 新增 + 可选 integration/instrumentation；设备 logcat/录屏 | 单独提交/报告；不混入 D1–D4 | X9–X12 有真实证据才可称阶段 4 完成；否则保持未通过/有条件 | revert/不合并 |
| **D6 文档/风险/最终回归** | D1–D5 | 更新 E3 设计 §11.3/§12、SCOPE、RISK_REGISTER（R31、R32–R34 及新 Dart 风险）、测试基线（本轮真实数字）、证据索引；更新 G8 状态；不把未做标为通过 | 全量 Dart 442 + 新增；Kotlin 283 回归；analyze；冻结 diff；工作区 | 单独 `docs(pets): Dart 阶段4 D6 ...` | 文档/代码/测试/风险一致；状态口径准确 | revert |

### 9.3 跨端验证要求

- **Dart-only 可证：** 解析/校验、字符串空白、类型拒绝、Stream 不进 actions、状态机 generation/token 优先级、重复/乱序、TIMEOUT/取消竞争、timer dispose、`PetState` 不变、旧包/no-native 不崩。
- **必须跨端/设备（未完成不得写通过）：** Native 真实 tokenized reaction → Dart 接收（X9/X10）；旧包 tokenless 无事件（X11）；Engine detach 后旧事件不达（X12）；真实 Overlay 窗口销毁/重建、Choreographer、后台 timer、真实手势。当前基线 Native 生产不传 clip，X9/X10 无法自然发生 → **阻塞**。

### 9.4 最终交付物（未来实施完成时）

- 修改/新增文件与测试；每阶段独立提交 SHA、diff stat。
- 测试日志/XML/analyze 原始日志；冻结 diff；工作区 clean。
- 阶段 4 状态报告：Dart 机制 vs 跨端证据分开；未执行设备项单列。
- 风险登记更新（R31/R32–R34 + 新风险）与设计/范围同步。
- 不推送/不合并/不发布；不启动 Phase 0/1。

---

## 10. 冻结范围核对

本轮审计未修改仓库；`git status --porcelain` 空；`git diff --name-only` 针对冻结清单为空（证据 `frozen-diff.txt` 0 字节）。当前 HEAD 与 Native R6 报告一致：

- 冻结文件（阶段 4 禁止修改）：`PetSprites.kt`、`PetView.kt`、`PetState.kt`、`PetMood.kt`、`PetSignals.kt`、`OverlayMachine.kt`、`PetLibrary`/`PetArchive`/`PetPackValidator`/`PetPack`、`AndroidManifest`、Overlay Service 生命周期基础设施、`ui-chuan-shui`、`main`、`.github/**`（测试配置例外须记录）。
- Dart 阶段 4 允许的最小修改面（建议，待审批）：`app/lib/pets/overlay_channel.dart` + 新增 `clip_done.dart` / `clip_lifecycle.dart` / `pet_clip_runtime.dart` + 新测试 + `fake_overlay_native.dart` 测试 helper + 三份 docs/pets；不触碰 `PetState/PetMood/PetSignals`、`pet_stage` 旧渲染、Flutter 展示层（除非独立批准）、Native（除非独立批准）。
- 若发现必须修改冻结范围（例如 Native 生产 token 源、Dart 视觉字段承载层），按 §11 列为独立决策，不自行扩大。

---

## 11. 未解决问题与阻塞项

1. **阻塞 B1 — Native 无生产 tokenized reaction 源：** Native `PetOverlay.react` 所有生产调用 `clip=null`（`PetOverlay.kt:799-805`, 1206, 1269）；`PetPush` 无 clip 字段（`OverlayPolicy.kt:135-215`）；`push` 无 clip 命令。Dart 无法自行让 Native 产生 `onClipDone`（X9/X10 无法端到端）。需决策：单独授权 Native 生产 token 接线（含 Dart→Native clip 命令/字段设计），或把阶段 4 限定为“接收机制 + fake Native 测试”，不得宣称 X9/X10。
2. **阻塞 B2 — Dart 无视觉字段/Presentation 层：** D14/D15 要求“只清理视觉字段、`PetState` 引用不变”，但当前 `PetState` 无视觉 clip 字段，`PetPresentationController`/`PetPresentation` 均不存在（仅历史分支）。需决定：新建最小 `PetClipVisualState`/控制器（不引入 P1–P7）作为阶段 4 对象，或先只做机制层不接渲染；二者验收口径不同。
3. **阻塞 B3 — `runGeneration` 权威来源缺失：** 当前 Dart pets 无 runGeneration，也无 attemptId；唯一 6 处是同名无关 voice mux。需定义谁在何种可观察边界递增 generation（不得用时间戳/随机数/伪造 attemptId）；否则 generation 校验只能由测试注入，生产无法保证旧代失效。
4. **决策 B4 — still/暂停信号：** Native tokenized still 冻结 elapsed；Dart 无精确 still 信号（`reduceMotion` 不等价）。TIMEOUT 是否暂停/忽略需决定；否则可能在 still 时误清视觉。
5. **决策 B5 — Engine detach/窗口销毁的 Dart 清理入口：** Dart 当前无 engine detach/window destroy 回调；仅能依赖 app 进程/Provider dispose 或 Native 不发事件 + timeout。需决定是否在 `PetOverlayChannel`/新 provider 增加生命周期清理 API 及谁调用（不新增 Channel 协议）。
6. **决策 B6 — `onClipDone` 无效事件的通道返回：** 当前 unknown → `_actions` → null success；新增 case 后有效/无效都回 null 会让 Native 记 SENT。需决定是否对畸形事件返回 error（Native 记 ERROR 诊断）或保持“handler 收到即 success”，并固定测试/文档语义（`SENT ≠ 消费`）。
7. **证据缺口 B7 — 设备/集成：** 无 Android 设备；`adb devices` 空；无 pet instrumentation；`app/integration_test` 仅 iOS engine check；CI 不自动跑本分支（`.github/workflows/android.yml:10`）。真机/Engine/X9–X12 证据需后续授权/设备。
8. **文档一致性 B8：** `pet_visual.dart:7` 引用不存在的 `pet_presentation.dart`；docs `RISK_REGISTER.md:51`/`INTEGRATION_PREP.md:117-119` 引用历史 `pet_presentation_controller.dart`；`DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md:12` 明确当前基线不存在这些符号（与事实一致）。不得把它们当已实现；阶段 4 文档更新时统一说明历史来源/当前状态（不得在审计阶段修改）。

---

## 12. 证据包目录与文件 SHA-256 清单

**证据包目录：** `/workspace/e3-dart-stage4-preaudit-evidence/`

| 文件 | 内容 | SHA-256 |
|---|---|---|
| `baseline.txt` | 分支/HEAD/tree/status/log/远端/R1–R6 范围/diff stat | `98db7e78a414d6d4ba839d7a3eb1e70c68a1dd8bf1ba75441ada36ce8e5799bb` |
| `symbol-search.txt` | 当前 Dart 符号计数/路径、历史分支引用、channel/action 片段 | `e3123591d2491deee5fffb47728058f9b97d4c571f1e835b199703a90ae4929d` |
| `dart-pet-tests.log` | 本轮 `flutter test test/pets` 原始日志（442 passed，exit 0） | `67ad811a157ccd999945965901e0bf696b6a80853d7e5d1bf5863a4ee54c3247` |
| `dart-pet-analyze.log` | 本轮 `flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets`（0 errors/0 warnings/19 infos，exit 0） | `4653fc18d926d27376c7f9b07becb1b585be3525623fa4974de7eda92ba8689b` |
| `kotlin-pet-tests.log` | 本轮 Kotlin pet 对照测试（26 类 283 tests，0 失败，exit 0） | `c2eaa18064e98ab8e9680eb2668ddb7eef08fbb7d5c37a2301f18e951d8db081` |
| `flutter-version.json` | Flutter 3.50.1 / engine revision 记录 | `ca7e2c225acad053bf48a5c134e648d788a0cb3d4efbf434d35dda6da9aff0ef` |
| `frozen-diff.txt` | 冻结清单 diff（0 字节 = 无差异） | `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` |
| `git-status.txt` | 最终 `git status --porcelain`（0 字节 = clean） | `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` |
| `test-pets-files.txt` | `app/test/pets` 文件清单 | `2e046c648a6165c29dde3e3c96fff5b16b86b2ed27624e458a99d1f35e981a96` |
| `androidtest-files.txt` | `app/android/app/src/androidTest` 文件清单（无 pet） | `28c20f6451f35393b7d1dbd56f37e77ca4cb13b7edc9e9bacfb33be07ff4d9da` |
| `command-results.txt` | 各命令退出码/测试数量/设备状态记录 | `a9a3a3a39336d29f4a1ec78d5adbd0baa2c5537f00c9516def92ef15c4d9be4a` |
| `SHA256SUMS.txt` | 上述文件的 `sha256sum` 清单 | （清单本身不列入自身） |

**本轮未执行/未生成：** Android instrumentation / 真机录屏 / logcat（`adb devices` 空）；Dart 阶段 4 代码/测试（本任务为审计，未实施）；GitHub Actions 运行（分支不触发且未推送）。**不得将本轮本地测试描述为 CI 通过或设备验证通过。**

**最终审计状态：** E3 Native 阶段 1–3 = 有条件通过（沿用 R6，设备级补证未完成）；**E3 Dart 阶段 4 = 挂起 / 未实施**；E3 全链路 = 未闭环；Phase 0/1 门禁不变；远端未推送。
