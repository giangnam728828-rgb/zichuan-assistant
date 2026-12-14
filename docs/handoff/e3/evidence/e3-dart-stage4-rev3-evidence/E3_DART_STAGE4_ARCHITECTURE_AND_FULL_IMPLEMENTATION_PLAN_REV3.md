# E3 Dart Stage4 架构决策与全周期实施方案 Rev.3

**日期：** 2026-12-14
**性质：** 第二轮独立架构审计（只读）；未修改任何生产代码、测试、项目文档或协议文件，未创建/修改提交，未推送/合并/发布，未启动 Phase 0/1
**仓库：** `/workspace/repo`
**分支：** `feat/pet-integration-prep`
**审计 HEAD：** `cea558f3d535c6cc0acec1d42f69675fd4e1ee2e`
**远端：** `origin/feat/pet-integration-prep` = `cd9ef203a178c006cc707e3c32551c0d331d6726`
**关系：** 本地 ahead 10 / behind 0（`0	10` = origin-only 0、HEAD-only 10）；工作区 clean
**结论摘要：** 本报告给出**唯一推荐架构**：**Dart 授权、Native 执行的 Request-Grant 架构**（Native 在一次性 reaction 启动时向 Dart 请求身份，Dart 授权并持有 overlay clip 生命周期，Native 只执行并回传 `onClipDone`；Dart 不可用时原子回退 tokenless 旧路径）+ **组合运行代次（RunInstanceKey → RunGenerationAuthority）** + **Native 播放时钟驱动的活动时间预算超时** + **PetStage 不纳入 Stage4 consumer、overlay clip 由独立 `OverlayClipRuntime` 持有**。该方案需要两项明确解冻批准：**U1 Native E3 扩展**、**U2 Dart Channel/Bridge 装配**（以及收尾阶段 **U3 文档**）；若 U1/U2 不获批准，本方案不能进入编码。B1–B8 全部有明确结论，无“留给编码 AI 自选”的冲突项。

---

## 1. 审计基线与证据索引

### 1.1 开始前重新核验（本轮原始输出）

```text
$ git rev-parse --abbrev-ref HEAD
feat/pet-integration-prep
$ git rev-parse HEAD
cea558f3d535c6cc0acec1d42f69675fd4e1ee2e
$ git status --porcelain
(空)  EXIT=0
$ git rev-parse origin/feat/pet-integration-prep
cd9ef203a178c006cc707e3c32551c0d331d6726
$ git rev-list --left-right --count origin/feat/pet-integration-prep...HEAD
0	10
$ git status -sb | head -1
## feat/pet-integration-prep...origin/feat/pet-integration-prep [ahead 10]
$ timeout 30 git ls-remote origin refs/heads/feat/pet-integration-prep
cd9ef203a178c006cc707e3c32551c0d331d6726	refs/heads/feat/pet-integration-prep
$ git diff --name-only HEAD -- app/android/.../pet app/lib/pets app/lib/ui/pets .github docs/pets
(空 = 冻结清单无未提交差异)
```

提交链复核（`git log --format='%H %P %s' -11`）：`cd9ef203` → `c041b409` → `000b7a91` → `1ebc058b` → `eb2a10b8` → `5ad9ec39` → `4c21ebee` → `95457ec0` → `650cfe69` → `d8bd9f84` → `cea558f3`。E3-Native 4 个提交与 R1–R6 6 个提交均仅本地，远端 HEAD 仍 `cd9ef203`。

### 1.2 本轮重新执行的测试基线

```text
$ cd app && DSH_TEST_FONT_DIR=/usr/share/fonts/opentype/noto flutter test test/pets
01:11 +442: All tests passed!   DART_TEST_EXIT=0
$ flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets
19 issues found. (ran in 2.2s)  ANALYZE_EXIT=0
errors=0 warnings=0 infos=19
$ cd app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"
BUILD SUCCESSFUL in 5s  KOTLIN_EXIT=0
KOTLIN_PET classes 26 tests 283 failures 0 errors 0 skipped 0
$ adb devices
无设备（未执行 instrumentation / 真机）
```

**这些数字只是 Rev.3 前的基线，不是 Stage4 已完成的证据。** 无 pet instrumentation、无 `integration_test`（仅 `ios_engine_check.dart`）、CI 不自动跑本分支（`.github/workflows/android.yml:10` 只触发 `main`/`ui-chuan-shui`/tags；Pet 门禁在 249-266 行，无 instrumentation job）。

### 1.3 证据包（`/workspace/e3-dart-stage4-rev3-evidence/`）

| 文件 | 内容 |
|---|---|
| `baseline.txt` | 本轮分支/HEAD/tree/status/ahead-behind/远端/log/冻结 diff/diff stat 原始输出 |
| `b1-native-reactions.txt` | 全部 `react` 调用点、DragReactionSequence、Plugin Listener/方法表、PetPush 字段、Dart toMap、Channel 方法、companion 拦截、removeWindows |
| `b2-presentation-components.txt` | PetStage/PetState/PetVisual/PetOverlayBridge/Channel 源码摘录、符号计数、挂载点 |
| `b3-run-generation.txt` | PetRun/since/_HostRuns/快照/时钟、PetRunsController、历史 `22e85e6f` FNV/controller |
| `b4-b5-lifecycle.txt` | OverlayPolicy decide、evaluate、loop/still/animationsOn、status map、FrameClock、Coordinator、Dart 状态字段、screen receiver |
| `b6-channel-semantics.txt` | Flutter `_handleAsMethodCall` 源码、Dart `_listen`/actions、Native Forwarder/Sender、Plugin attach/detach、producer |
| `b7-tests-ci.txt` | CI 触发与 pet 门禁、现有 Dart/Kotlin/androidTest/integration_test 清单、fake_async/clock、fake native |
| `b8-doc-history.txt` | `pet_visual.dart` 注释、风险 R04/历史文档旧字段引用 |
| `dart-pet-tests.log`、`dart-pet-analyze.log`、`kotlin-pet-tests.log`、`flutter-version.json`、`adb-devices.txt`、`command-results.txt`、`SHA256SUMS.txt` | 本轮测试日志与清单 |

---

## 2. 当前架构事实（以源码为准）

### 2.1 三个显示面与真实状态所有权

| Surface | 驱动输入 | 动画/状态容器 | 是否消费 `onClipDone` | 代码证据 |
|---|---|---|---|---|
| Native Android Overlay（悬浮窗） | `PetOverlay.push(PetState)` + 悬浮窗本地手势 | `PetOverlay` / `PetPlayer`（`FrameClock`）+ `ClipFrameCoordinator`；`player.react(anim, loop, now, clip)` 支持可选 `ActiveClip` | 否（是**生产者**：tokenized 时发 `onClipDone`） | `PetOverlay.kt:799-805,813-821`；`FrameClock.kt:140-199` |
| Flutter App 内 `PetStage` | `petScopedStateProvider`（`PetState`）+ `currentPetPackProvider` + 本地点击/拖拽 | Widget 局部 `_reaction`/`_reactionTimer`/`_variant` 等；`_play` 用 `pack.playOf(anim)` | **否，且不建议成为消费者** | `pet_stage.dart:724-740,744-820,856-895` |
| WebView Companion（`companionView`） | `PetOverlay` 发 `petState`/`tap` JSON 给 Web stage | WebView 内部 JS stage；`onPoke` 被 `companionView?.tap(x,y)` 拦截，Native sprite path 不启动 | 否 | `PetOverlay.kt:1269`；`CompanionFloatView.kt:127-130` |

**关键事实：**

1. **Native 生产 reaction 全部 tokenless。** `grep "\breact("` 在 `pet/*.kt` 只有：
   - tap：`onPoke`（`PetOverlay.kt:1264-1269`）：`companionView?.tap(x,y) ?: react(if (leftHalf) "tapLeft" else "tapRight", loop = false)`；`react` 定义在 799-805（`clip` 默认 null）→ `player.react(..., clip=null)`。
   - drag start：`onDragStart`（1189-1208）→ `dragReactions.begin()`（1206）→ `DragReactionSequence.kt:12-15` → `startDragReaction = { react("drag", loop = true, random = false) }`（229-232）。drag end/cancel（1233/1256）走 `cancelAndPublish()`；drag 为 tokenless loop。
   - 没有其他 `react` 调用；`PetOverlayProbe` 无；`PetPush.fromMap`（`OverlayPolicy.kt:174-215`）无 clip 字段；`PetOverlayPlugin.onMethodCall`（110-145）无 react 命令；Dart `PetState.toMap`（`pet_state.dart:360-375`）无 clip；`PetOverlayChannel.invokeMethod` 无 clip 方法。
2. **Native 已有 tokenized 机制完整但未接线：** `ActiveClip`、`Frame.pending`、`confirmShown()`（7 guard，`FrameClock.kt:169-185`）、`ClipFrameCoordinator`（pending/base 各 20 次总尝试，`ClipFrameCoordinator.kt:118-184,214-223`）、`ClipEventForwarder`/`ClipChannelSender`（`dsh/pet_overlay` 的 `onClipDone` 三键 payload）都在，但依赖 `react(..., clip != null)`。
3. **Dart 完全没有 Stage4 接收/身份/presentation：** `onClipDone` 在 `app/lib` 0 处；`overlay_channel.dart:374-393` 无 case，落入 `default → _actions`，`pet_overlay_actions.dart:139-140` 返回 null → 平台 success；`PetPresentationController`/`PetPresentation`/`ClipTokenSequence`/`runGeneration`/`clipToken`/`presentationRevision`/`_tapTimer` 在当前 HEAD 均为 0 处（仅历史 `22e85e6f` 有；禁止 cherry-pick）。
4. **`PetStage` 不是合适的消费者：** 它是聊天页内 App 内宠物，点击/拖拽由自身 `GestureDetector` 处理（`pet_stage.dart:744-820`），本地 `_reaction` 用 `playOf` 定时器（724-735），与 Native 悬浮窗手势/窗口是两套独立 surface；把 Native 的 `onClipDone` 塞给 `PetStage` 会出现跨 surface 误清、且无任何 Native tap 与 Stage reaction 的对应关系。
5. **没有任何“Presentation 层”对象/Provider 被消费：** `PetVisual` 仅解析 `pack.json.visual`（`pet_pack.dart:324,190`），全仓无渲染读取；`PetState` 无 clip 字段；`PetOverlayBridge` 只做 `PetState` push（`pet_overlay_bridge.dart:25-39`），挂载在 `PetStage`（178）、`home_shell`（463）、`web_home`（214）及 dev probe（81）。`PetOverlayBridge` 本身没有 clip 状态。
6. **Native 事件流：** `publishClipEnd`（`PetOverlay.kt:813-821`）仅在有 `listener` 时调用 `onClipDone(payload)`；`ClipEventForwarder` 校验三键/类型/非空白 token/正整数 generation/natural|cancelled，并门控 `ownsProducer`；`ClipChannelSender` 把 success/error/notImplemented/异常分别映射为 `SENT`/`ERROR`/`NOT_IMPLEMENTED`/`ERROR`（`ClipChannelSender.kt:14-27`）。`MethodChannel` 层 `_handleAsMethodCall`（Flutter `platform_channel.dart:600-613`）返回值为 success envelope、抛 `PlatformException` 为 error envelope、无 handler 为 notImplemented。
7. **Native 退出/暂停真实条件：** `evaluate()`（`PetOverlay.kt:486-556`）根据 `OverlayPolicy.decide` 得出：
   - `HIDDEN`（off / no pet / pack not loaded / no permission / app on screen / snoozed / phone task / nothing going on）→ `stopLoop(); removeWindows()`；`removeWindows` 调 `player.endReaction()`（丢弃返回值）与 `clips.reset()`（1024-1052）——**clip 被销毁，不发 CANCELLED**。
   - `PAUSED`（screen off，`interactive==false`）→ `stopLoop(); stopCompanion(); dismiss...`，**窗口保留、player reaction 保留**；不冻结 `clipElapsed`，恢复后 elapsed 会按墙钟推进。
   - `SHOWN`：若 `dimmed`（仅 `userPaused` 触发，`OverlayPolicy.kt:414-419`）或 `!systemShown` 或 `companionView != null` → `stopLoop()`，否则 `startLoop()`。`dimmed` 时窗口保留。
   - `player.still = !animationsOn()` 仅在 `tick()`（870）赋值；`animationsOn() = reduceMotion != true && ValueAnimator.areAnimatorsEnabled()`（1136）。still 时 tokenized `clipElapsed` 冻结（`FrameClock.kt:188-199`），显示首帧不 pending。
   - `status()`（419-458）当前字段含 `enabled/alwaysShow/permission/canDraw/accessibility/snoozed/userPaused/positionLocked/showing/windowAttached/why/errorCode/usable/pack/loadStage/host/addResult/service/sdk/manufacturer` 与 companion 字段；**没有** `clipClockRunning`/`animationsOn` 字段。`publishStatus()`（558-564）在 `evaluate()` 末尾调用且仅 map 变化时发 `status`；`POLL_MS=2000`（104），SHOWN 时每 2 s 会 evaluate 一次。
8. **Native 生命周期：** `attachProducer`（`PetOverlay.kt:278-284`）先 `producer.attach()` → `resetProducer()` → `listener=nextListener`；`resetProducer` 最终 `removeWindows()+evaluate()`；`detachProducer`（288-292）`listener=null` 再 `resetProducer`。`PetOverlayPlugin.onAttachedToEngine`（52-97）在 `attachProducer` **之后**创建 sender/forwarder 并设置 `MethodChannel.setMethodCallHandler`；`onDetachedFromEngine`（99-107）先 `setMethodCallHandler(null)`、`clipForwarder=null`、再 `detachProducer(token)`。`clipForwarder` 是 plugin 实例字段，旧 engine 置 null 后不再发送；`ownsProducer(token)` 是 `ClipEventForwarder` 的硬门控。
9. **Dart Provider/页面生命周期：** `PetOverlayChannel` 是普通 `Provider`（`overlay_channel.dart:417`），无 dispose；`_listen` 只由 `statusChanges/settingsRequests/setActionHandler` 触发，`_listening` 保一次；`setActionHandler(null)` 只清 `_actions`，**不卸载 method handler**。`PetOverlayBridge`（provider）挂在 `PetStage`/home_shell/web_home 的 `ref.listen`；`PetStage` dispose（397-405）取消本地 timer 等，但不影响 Native。`PetMoodController` 有 `ref.onDispose` 取消自身 timer（`pet_signals.dart:598-601`）。
10. **业务运行信号：** `PetRun.since`（`pet_mood.dart:67-95`）由 `pet_signals.dart:342-349` 在 `SessionStatusEvent(running=true)` 且原先不在 `_running` 时写 `clock()`；`false` 才移除；快照 `_list`（384-397）对 running 且未被事件覆盖的会话用 `s.updatedAt` 作为 `since`；`runs` 由 `_running.entries` 构造（319-327）。无 `attemptId`、无执行序号；同一会话无间隙重试无 `false→true` 边，`since` 不变。`petClockProvider` 是墙钟 `DateTime.now`（34）。`PetState.target` 由 reducer 选出最近活跃的顶层 run（`pet_mood.dart:745-753`）。

---

## 3. B1–B8 独立裁决

| 编号 | 裁决（明确、唯一） | 需要修改/解冻 | 阻塞条件 |
|---|---|---|---|
| **B1** | 采用 **Native→Dart `requestClip` 请求 + Dart `grant` 授权**；Dart 独占 ClipIdentity 创建；Native 只在授权有效时以 `ActiveClip` 启动 one-shot，其余一律 tokenless 回退；不引入 Dart 主动播放命令/不新建第二套播放链路 | **U1**（Native） | 未批 U1 则无法产生真实生产事件；项目停在机制层，不闭环 |
| **B2** | Dart 新增 **`OverlayClipRuntime`** 作为 Native Overlay 的唯一 clip 生命周期权威（持有 active clip、消费 natural/cancelled、超时与清理）；**不是** Flutter 视觉渲染层；**`PetStage` 不成为消费者**，保持冻结；两 surface 共享业务 `PetState`/`runGeneration`，**不共享 clipToken**；Native Overlay 是唯一渲染消费方 | **U2**（`overlay_channel.dart` + `pet_overlay_bridge.dart` 挂载） | 未批 U2 则无法装配到生产；不伪造“无消费者 Controller” |
| **B3** | 采用**组合身份**：`RunInstanceKey`（上游 attemptId 若未来提供，否则 observable `host/session/root/since`）+ Dart **`RunGenerationAuthority` 确定性计数**（初值 1，首个观察到的 run 实例 2，后续仅身份变化自增；无 run 保持当前值；≥1；不回绕）；**禁止 FNV/时间戳/随机数**；`clipToken` 独立序列 | 新增纯 Dart 文件（U2 范围内） | 无上游 attemptId 时同会话无间隙重试仍不产生新代；依赖 `clipToken` 兜底（R04 限制保留） |
| **B4** | **PAUSED ≠ still**：PAUSED 是可见性（screen off，停 loop、窗口/reaction 保留）；still 是动画抑制（reduceMotion 或系统 animator 关闭，冻结 `clipElapsed`、显示首帧、无 pending）；HIDDEN 是销毁（removeWindows 丢弃 clip）。Native `status` 新增 `clipClockRunning`，Dart 以**活动播放时间预算**计时（只在 `clipClockRunning==true` 消耗），暂停期间不消耗、不误清；状态缺失时用降级固定上限兜底 | **U1**（Native status 字段与发布）+ U2 | 不批 U1 则无法精确暂停；退回 wall timeout 会误清暂停中的 clip |
| **B5** | 明确每条退出路径：HIDDEN/removeWindows/Engine detach/权限/包切换 → **静默丢弃** clip + Dart 通过 `status`（`windowAttached=false` 等）与 `dispose` 清理；PAUSED/still → 暂停不清理；不假设窗口销毁必能发 CANCELLED；producer token 门控防旧 Engine | U1（清理挂钩/status）+ U2 | 无 U1 时 Dart 只能靠 timeout/状态推断 |
| **B6** | 采用**成套 APK 升级**兼容契约（不做版本握手）；新增 `requestClip` 为同 Channel 的方法（不是第二播放系统/第二 Channel）；推荐将 Native 内部 `ClipSendResult` 更名为 `ClipChannelOutcome { SUCCESS_ENVELOPE, NOT_IMPLEMENTED, ERROR_ENVELOPE }`；`onClipDone` 保持冻结三键；成功 envelope 仅代表平台往返成功+shape 合法，不代表匹配/状态更新/UI；完整应答表见 §7.4 | U1（枚举/注释）+ U2 | 旧 Dart 的 default 返回 null 假阳性由“无 grant 不启动 tokenized”消除 |
| **B7** | 测试分 5 层：Native JVM（broker/coordinator/forwarder/sender）、Dart 单元（解析/身份/authority/runtime/timeout）、Dart MethodChannel（fake native）、Android instrumentation（双 Engine/producer/Channel，按现有 `android.test` 风格，不新增依赖）、真机验收（真实 tap/drag/Chrome/暂停/权限/包切换）；现有 442/283 仅为回归基线；CI 不改（`.github` 冻结） | 无新解冻（CI 不改） | 无设备/无 CI 访问时只能完成前 3 层，真机项必须标未完成 |
| **B8** | 历史冲突已逐项识别（§9.4）；Rev.1/Rev.2 与本文差异记录；`pet_visual.dart:7` 注释、RISK R04、INTEGRATION_PREP/FINAL_PLAN 的 `presentationRevision`、600 ms、`hash(...)`、`clipDone` 等历史描述需在 S13 标记废弃/更新；**本轮不改任何文档** | **U3**（文档） | 文档不改不影响架构，但影响最终验收签字 |

---

## 4. 架构方案比较（B1、B2、B3）

### 4.1 B1：Native 生产事件源方案比较

| 方案 | 身份所有权 | 时序/调用链 | 失败路径 | 兼容性 | 维护成本 | 结论 |
|---|---|---|---|---|---|---|
| **A. Native→Dart `requestClip` + Dart 返回 grant（推荐）** | Dart 独占创建 `clipToken`/`runGeneration`；Native 仅校验、保存、执行、回传 | 手势（onPoke）→ Native 选定动画并生成内部 `requestId` → 发 `requestClip {requestId,kind,animation,durationMs}` → Dart runtime 校验/分配 identity/记录 active/启动预算 → 返回 `{accept:true,clipToken,runGeneration}`（或 `{accept:false}`）→ Native 用 `ActiveClip` 调 `react` → 真实播放 → `onClipDone`；一次异步通道往返（同进程通常 < 1 帧） | Dart 无响应/旧 Dart 返回 null/error/notImplemented/超时 150 ms → Native 立即/超时后**原子回退 tokenless** 播放同一动画；迟到回复按 `requestId` 丢弃；窗口/包已变则丢弃不播 | 新 Native+旧 Dart：`requestClip` 返回 null → tokenless；旧 Native+新 Dart：不调用 requestClip，无事件；旧包/旧手势完全不变 | 中：新增 broker + 1 个反向方法 + 1 个 reply 结构；无身份池管理 | **采用** |
| B. Dart 预发 lease/token 池（push 里携带 token 数组/前缀） | Dart 预创建，Native 消费序号 | 每轮 gesture 直接取池中下一个 token，零往返；池耗尽/刷新、Dart 与 Native 消费进度同步复杂；替换/取消时 Dart 不知道已消费到第几个 | 池耗尽→tokenless；乱序/替换导致 token 归属歧义；需要额外“clipStarted”回报才能维护 Dart active | 可兼容但状态面增大 | 高：令牌池、补货、消费序号、过期 lease | 不采用（复杂且弱化 token 匹配） |
| C. Native 本地生成 token（或前缀由 Dart、序号由 Native 生成） | 双重所有权（Dart 管前缀/gen，Native 管序号） | 手势零延迟；但 Dart 事先不知道具体 token，只能在事件到达时接受“前缀+gen”；旧事件/新 clip 同前缀可能误配；或需再发 started 事件 | 无法严格验证 active token；违反 E3「原生不生成 token」；旧/新事件碰撞 | 破坏冻结设计语义 | 中 | 拒绝 |
| D. Dart 下发全部播放命令（Native 只上报 gesture，Dart 计算后发 `playClip`） | Dart 独占，但 Native 手势与播放解耦 | 手势→Dart（事件）→Dart 决定（展示状态/动画/时长）→`playClip`→Native；两次消息，需 Dart 复刻动画选择/变体与 pack 规则；Native 不再即时反馈 | Dart 不可用需 Native 自行 tokenless 回退；异步竞态更多；与冻结的 Native 现有 `react(kind)` 选择逻辑重复 | 需要大改 Native 播放路径与 presentation 映射 | 高 | 不采用（超出 E3 范围、重复渲染逻辑） |

**A 方案的详细约束：**

- **只对 one-shot 发起请求。** 当前只有 tap（`tapLeft`/`tapRight`）走 `requestClip`；**drag start/end/cancel 保持 tokenless loop/legacy**（与冻结设计 §7.5/§7.6 一致；drag 不产生 `onClipDone`，只作为取消旧 tap 的触发器）。
- **Native 不生成任何 token：** `requestId` 是本进程内通道关联号（`long >0`，不进入 `ClipIdentity`/`onClipDone`），不是 token；`clipToken`/`runGeneration` 只能来自 Dart grant。Native 用与 `ActiveClip.of` 一致的严格规则校验 grant；失败/异常一律回退 tokenless，不降级为本地 token。
- **Dart 在 `requestClip` 时立即建立 active clip**（先清旧 active，再决定 accept/reject），因此 Dart 永远知道当前 Native 授权播放的 identity；Native 若拒绝/超时回退 tokenless，Dart 已在 reject 分支清空 lane（见 §8）。
- **Dart 暂时不可用：** ① 旧 Dart 的 `_listen` default 把 `requestClip` 当未知方法交给 `_actions`→返回 `null`（success）→Native 视为无效 grant，**立即** tokenless；② 无 action handler 时 `requestClip` 无 handler→notImplemented→tokenless；③ 通道异常/回调挂起→`CLIP_REQUEST_TIMEOUT_MS=150ms` 后 tokenless；④ Engine detach/`listener==null`/`ownsProducer==false`→直接 tokenless（窗口在 detach 时 `resetProducer/removeWindows` 已清除）。迟到 reply 由 broker 的 `requestId`/resolved 状态丢弃。
- **避免 tokenless 混入状态机：** Native 每次 gesture 只走一条分支：有效 grant→`ActiveClip` tokenized；否则 tokenless（`clip=null`）。`FrameClock` 已用 `reactionClip` 是否为空分流（tokenless 不进 pending/confirm/ClipEnd）；Dart 只为 grant 创建 active；drag 永远 tokenless；旧 Native 从不调用 `requestClip`；旧 Dart 不会收到 tokenized `onClipDone`（新 Native 无 grant 绝不起 tokenized 播放）。
- **窗口/重入保护：** broker 每次 `begin` 递增内部 `requestId` 并作废前一个 pending 请求（快速连续 tap 只让最新请求生效；已授权并已播放的旧 reaction 被 Native `react` 静默替换）；`removeWindows`/`reloadPack`/pack 变更/窗口 ticket 失效时 `broker.reset()`，迟到的 grant 绝不启动动画；`react` 启动前再校验 `alive(ticket)`、`loaded` 与选定动画仍属于当前 pack。
- **动画选择与时长：** Native 在请求前按现有规则选定 `PetAnimation`（tap 随机变体），把 `animation` 名称与 `durationMs = anim.totalMs` 带入请求；Dart 用该 `durationMs` 计算超时预算，避免多 variant 时长不确定；Native grant 后播放**同一**已选动画（新增内部 `playReaction(anim, loop, clip)`，现有 `react(kind)` 复用），保证 Dart 记录与实际播放一致。
- **延迟验收：** 同进程 `MethodChannel` 往返预计 < 16–30ms；S6 设备验收记录 request→grant 延迟（p50/p95）；若 p95 不可接受，只能在批准后调优/预取（不在本方案内改变架构）；失败路径 150 ms 上限。

### 4.2 B2：Presentation 消费者方案比较

| 方案 | active clip 所有者 | 消费 `onClipDone` 者 | 修改范围 | 评价 |
|---|---|---|---|---|
| **A. 独立 `OverlayClipRuntime`（推荐）** | Dart root runtime（仅 Native Overlay surface） | 同一 runtime；Native Overlay 是视觉渲染消费方（按 grant 的 identity 播放） | 新增 Dart runtime + `overlay_channel.dart` 接收/请求分发 + `pet_overlay_bridge.dart` 挂载（U2） | 单一职责；不改 PetStage/PetState/Mood；不引入历史 P1–P7 presentation；有真实消费者（Native 播放 grant 并回传） |
| B. 让 `PetStage` 成为消费者 | PetStage Widget | PetStage | 改 `pet_stage.dart`（冻结展示层），且 Native tap 与 Stage 本地手势无对应关系 | 拒绝：跨 surface 误清，破坏 App 内旧行为，强行改造 |
| C. 引入完整 `PetPresentationController`/`PetPresentation`/Adapter（历史方案） | Dart presentation layer | PetStage/Native 共用 | 需恢复大量历史文件与 `displayState/layout/overlayClip` 协议、`presentationRevision` 等禁止字段 | 拒绝：违反冻结/协议，范围爆炸，无当前资产/消费者支持 |
| D. 无 Dart 状态，仅 Native 自己管理 | Native | Native 内部 | 不需 Dart runtime | 拒绝：Dart 无法校验旧 token/generation，D14/D15 无对象可清，无法实现 E3 闭环 |

**A 方案下的状态分成两层，非两层视觉：**

- **业务状态（冻结）：** `PetState`/`PetMood`/`PetSignals` 仍是唯一业务投影；`PetStage` 继续只读它，完全不变。
- **Overlay clip 生命周期状态（新，Dart）：** `OverlayClipRuntime` 持有 `activeOverlayClip`（仅一个，单悬浮窗）；它**不绘制**任何像素，只负责授权、身份匹配、超时、清理与诊断；**Native Overlay 是真正渲染消费方**。两个 surface 不共享 `clipToken`；仅共享 `runGeneration` 业务代次。`PetStage` 的 `_reaction`/`_reactionTimer` 和 Native Overlay 的 `PetPlayer` 各自独立，互不干扰。

### 4.3 B3：runGeneration 方案比较

| 方案 | 定义 | 优点 | 缺点/限制 | 裁决 |
|---|---|---|---|---|
| 1. 上游提供 `attemptId` | Host/session 协议增加真实执行实例 ID | 可精确区分同会话无间隙重试；代次稳定 | 需改冻结的 Host/Session 协议（`PetSignals`/`HostEvent` 等），本轮不可用；上游所有权 | **未来增强**（R04 根治需单独立项） |
| 2. Dart `RunGenerationAuthority`（仅 observed） | 观察 `PetState.target` + `PetSignals.runs` 的 `(host, session, root, since)` 变化，分配单调正整数 epoch | 不碰冻结模块；确定性、无时间戳/随机/FNV；满足 Native R2 `>0` | 无 `false→true` 边时不增；快照/时钟替换可能保守多增一次；无法证明真实执行实例 | **作为当前实现基线** |
| **3. 组合身份（采用）** | 定义 `RunInstanceKey = (host, sessionId, rootSessionId, attemptId?, sinceMs?)`；有 attemptId 用 attemptId，否则用 observed `since`；`RunGenerationAuthority` 对该 key 变化分配单调 generation | 当前与未来兼容；把“上游真实实例身份 / Dart 观察代次 / ClipTokenSequence 序号”彻底分离；上游以后提供 attemptId 时接口不变即可升级 | 当前 `attemptId` 缺省，仍受 R04 限制；需文档与测试明确降级语义 | **采用** |

**数据结构与规则（明确）：**

```text
RunInstanceKey {
  host: String            // PetTarget.host.encode()
  sessionId: String
  rootSessionId: String
  attemptId: String?      // 当前恒 null；上游提供后优先
  observedSinceMs: int?   // 仅 attemptId==null 时用于区分观察到的运行开始；不是 generation 数值
}

RunGenerationAuthority {
  int generation = 1                 // root/进程 runtime 持有，始终 >= 1
  RunInstanceKey? lastNonEmptyKey = null
  bool saturated = false

  observe(target, runs):
    if target == null: return                    // 无运行实例：不改 generation
    run = first run matching target.host+target.sessionId (非 subagent 优先)
    if run == null or (attemptId == null && run.since == null): return
    key = RunInstanceKey(host, session, root, attemptId, attemptId==null ? since.ms : null)
    if lastNonEmptyKey == null or key != lastNonEmptyKey:
        if generation < 0x7FFFFFFFFFFFFFFF: generation++
        else saturated = true                   // 之后 requestClip 一律拒绝，frozen tokenless，绝不回绕
        lastNonEmptyKey = key
```

- **初始值：** 1（无 run 基线 epoch；不是虚构运行）。首个可观察 run 出现：`lastNonEmptyKey==null` → `generation=2`。之后仅当 `RunInstanceKey` 变化（新 run 实例、切换 target 到另一运行会话、host 切换、快照给出不同 since）才自增。同一 run 内重复 observe 不变。
- **无 run 行为：** 保持当前 generation（≥1），不归零、不增；`requestClip` 授权使用当前值。文档明确：generation 标识「Dart 已观察到的活动目标运行 epoch」，不是“必须有任务”的断言；片段身份仍由 `clipToken` 保证。
- **同会话无间隙重试：** 无 `false→true` 边 → `since` 不变 → key 不变 → generation 不变；这是已知 R04 降级语义，不是 bug；由 `clipToken` 阻止旧片段事件，且不得对外宣称已彻底解决。
- **快照重建：** `_list()` 对 running 且未被边沿覆盖的会话用 `s.updatedAt` 作 `since`；若与事件写入的 `clock()` 不同，key 变化 → 保守多增一次 generation（旧事件被拒，安全方向）；若值相同 → 不增。测试锁定两种路径。不得把这种时间戳当 generation 输出（只作为 opaque key 分量）。
- **多 Host/多 session：** 只跟随当前 `PetState.target`（业务已选中最相关会话）；target 切换到另一个运行会话 → key 变 → 增；切换 target 到无运行会话 → 保持；再切回同一 run（key 相同）→ 不增。
- **Engine 重连：** Native detach 先清 producer/forwarder 再 `resetProducer → removeWindows → player.endReaction + clips.reset`，旧 clip 不存活；新 engine 的新 runtime 从 1 开始不会与旧 clip 冲突（且 token 含 runtime 实例前缀，见 §7.1）。
- **应用重启/进程回收：** Dart 与 Native 同进程重启，双方状态均丢失；从 1 开始安全；Native 重启后不重放旧 clip（设计 §7.6）。
- **溢出：** 达到 `Long.MAX_VALUE (2^63-1)` 后 `saturated=true`：`requestClip` 返回 `{accept:false}`（tokenless 回退），不再发放身份；绝不回绕 0/负数。
- **与 `clipToken` 分层：** 见 §7.1；三者不得混用。


### 4.4 B4：暂停/超时方案比较

| 方案 | 机制 | 暂停期间行为 | 评价 | 裁决 |
|---|---|---|---|---|
| 固定 wall timeout（`duration + 2000 + 500`） | Dart 从 grant 起按墙钟计时 | PAUSED/still 期间仍消耗预算 → 误清 active；长时间暂停必错 | 简单但违反 B4 要求；Rev.2 方案需修正 | 拒绝作为唯一判据（仅作 status 缺失兜底） |
| **Native `clipClockRunning` + Dart 活动预算（推荐）** | Native 综合 SHOWN/loop/dimmed/systemShown/companion/animationsOn/ticket 发布布尔时钟；Dart 只在 true 时扣预算，false 暂停保存 remaining | 暂停期间不消耗、不清理；恢复继续；HIDDEN 由 status/windowAttached 清理 | 不新增 Channel；一个布尔字段即可闭合 PAUSED/still/dimmed/companion；状态变化即时发布 + 2s poll 兜底 | **采用**（U1/U2） |
| Native 逐次发送 pause/resume 事件并冻结 PAUSED elapsed | 新增事件/改 FrameClock 暂停语义 | 精确但新增协议方法、改既有 elapsed 语义 | 超出 E3 最小范围，增加状态机 | 不采用；PAUSED 恢复后由 Native 自然完成即可 |
| Dart 轮询 status 推断 pause | 仅靠现有 showing/paused/why 推断 | 无法观测 `ValueAnimator.areAnimatorsEnabled()` 与 still；2s 延迟内可误清 | 不完整，仍可能错清 | 不采用 |

---

## 5. 最终推荐架构

### 5.1 总览（ASCII）

```text
                 ┌────────────────────────── Flutter App (Dart) ──────────────────────────┐
                 │ PetState / PetMood / PetSignals  （冻结，业务真相）                       │
                 │        │ target/runs                              packId 等             │
                 │        ▼                                                               │
                 │ RunGenerationAuthority  ──gen──┐                                       │
                 │                                ▼                                       │
                 │  OverlayClipRuntime (root)  ── activeOverlayClip (identity, budget)     │
                 │      │  ▲        │  ▲                 │                                │
                 │      │  │        │  │                 │ requestClip handler             │
                 │      │  │ status │  └─ clipDoneEvents  │                                │
                 │      ▼  │ stream │       (strict)    ▼                                │
                 │ PetOverlayChannel  ◄── status/actions    OverlayClipRuntime           │
                 │      │  ▲  │  ▲                          │                             │
                 └──────│──│──│──│──────────────────────────│─────────────────────────────┘
                        │  │  │  │ requestClip (Native→Dart)│ grant reply (Dart→Native)
                        ▼  │  │  └──────────────────────────┘
        ┌──────────── Native Android Overlay (PetOverlay / Plugin) ────────────┐
        │ ClipRequestBroker (requestId, 150ms fallback, exactly-once)           │
        │      │ requestClip / grant                                           │
        │      ▼                                                               │
        │ PetOverlay.react(anim, loop, clip=ActiveClip)                        │
        │      │                                                               │
        │ FrameClock (pending/confirmShown, 7 guards, still freeze)            │
        │ ClipFrameCoordinator (show, pending/base 20 retries, ticket gate)    │
        │      │ onClipEnd(natural/cancelled)                                  │
        │      └─> ClipEventForwarder (validate + ownsProducer) ─> ClipChannelSender
        │                                                    onClipDone 3 fields ──┐
        │ status push (existing) + clipClockRunning (new additive field)          │
        └─────────────────────────────────────────────────────────────────────────┘
                        │                                     ▲
                        └────────── status (existing channel)  └── onClipDone ───┘

Flutter PetStage（冻结，App 内宠物）：只读 PetState + 本地 _reaction/timer；不消费 onClipDone，不共享 clipToken。
WebView Companion：独立 surface，本次不接入身份；Native 在 companionView 活跃时不发 requestClip（tokenless 旧行为）。
```

### 5.2 五条架构原则

1. **单一身份所有权：** 只有 Dart `OverlayClipRuntime` 创建 `clipToken` 与读取 `runGeneration`；Native 只保存/比较/回传，绝不生成身份。
2. **授权先于播放（grant-before-play）：** 没有有效 Dart grant 就没有 tokenized 播放；任何失败/超时/旧版本都原子回退 tokenless，不混入状态机。
3. **一个 surface 一个 clip lane：** Native Overlay 只有一个 active clip lane（`OverlayClipRuntime`）；`PetStage` 独立保留旧逻辑；不强行统一两套 surface 的 clipToken。
4. **暂停/销毁语义分离：** PAUSED/still 是暂停（Dart 预算暂停，不清理）；HIDDEN/removeWindows/Engine detach 是销毁（Native 静默丢弃，Dart 通过 status/dispose 清理）；不假设 Native 一定能发 CANCELLED。
5. **证据分层：** JVM、Dart 单测/Channel fake、设备 instrumentation、真机 各层证据不可互相替代；`SENT` 不是消费确认。

### 5.3 解冻申请（必须显式批准，不得偷偷实施）

| 编号 | 范围 | 原因 | 风险 | 批准条件 |
|---|---|---|---|---|
| **U1 — Native E3 扩展** | `PetOverlay.kt`、`PetOverlayPlugin.kt`、新增 `ClipRequestBroker.kt`、`ClipEventForwarder.kt`/`ClipChannelSender.kt`（枚举命名/注释）、对应 Kotlin 测试 | B1 的 `requestClip` + grant 校验 + 150ms 回退；B4 的 `status.clipClockRunning`；B5 的 pending 清理/状态发布；B6 的发送结果更名 | 触及 Native 手势入口/Channel；须保证 tokenless 旧路径零变化 | 保留现有 E3-Native JVM 283 tests；新增 broker/status/sender 测试；不改 Manifest/Service/权限/OverlayPolicy 语义；单独提交/可 revert |
| **U2 — Dart Channel/Bridge 与 Stage4 运行时** | `app/lib/pets/overlay_channel.dart`、`app/lib/pets/pet_overlay_bridge.dart`；新增 `app/lib/pets/clip_*.dart`、`overlay_clip_runtime.dart` 等；对应 Dart 测试 | Stage4 接收/应答、`requestClip` 分发、runtime 挂载 | 修改既有 Channel 文件与 Bridge 挂载；需保持现有 push/status/actions 行为 | 不修改 `PetStage`/`PetState`/`PetMood`/`PetSignals`/`pet_visual`/`pet_pack`；现有 442 全回归；独立提交 |
| **U3 — 文档收尾** | `docs/pets/DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`、`DESKTOP_PET_ENGINEERING_SCOPE.md`、`DESKTOP_PET_RISK_REGISTER.md`、历史文档标注 | S13 同步协议/风险/历史冲突 | 文档与代码一致性 | 只在代码验收后更新；不把未完成写成通过 |
| **U4 — 可选注释修正** | `app/lib/pets/pet_visual.dart:7`（`pet_presentation.dart` 过时注释） | B8 历史冲突 | 触碰冻结解析文件 | 非阻塞；默认不改，仅在批准时做单行注释提交 |

**未获 U1/U2 批准：不得进入编码；不得用“只做机制层”冒充阶段 4 完成。** 本方案不授权触碰 `PetStage`、Phase 1 Renderer、`PetState/Mood/Signals`、Manifest、Overlay Service、`.github`、`main`、`ui-chuan-shui`；不增加 `reactionToken`、第二 Channel、TIMEOUT Channel 事件、`presentationRevision`；不 cherry-pick P1–P7。

---

## 6. 组件职责与状态流转

### 6.1 组件职责表

| 组件 | 所在层 | 持有/负责 | 依赖（只读/调用） | 生命周期/清理 |
|---|---|---|---|---|
| `RunGenerationAuthority` | Dart（新，root） | 当前 `runGeneration`、`RunInstanceKey`、饱和标志 | `PetState.target`、`PetSignals.runs`（只读） | 随 root runtime；进程/engine 重建重置；不随 Widget 重建 |
| `ClipTokenSequence` | Dart（新，root） | overlay token 单调序号 + runtime 实例前缀 | 无（纯计数） | 同 runtime；每 grant 分配一次；不复用；overflow fail-closed |
| `OverlayClipRuntime` | Dart（新，root provider） | `activeOverlayClip`（唯一）、预算超时、暂停/恢复、幂等匹配、diagnostics | Channel（`onClipDone`/`requestClip`/`status`）、`PetState`/`PetSignals`、Authority、TokenSequence | `ref.onDispose`：取消 timer/订阅、清 active、注销 request handler；root 不随 Widget rebuild 重建 |
| `PetOverlayChannel`（扩展） | Dart（现有） | 现有 push/status/actions；新增 `onClipDone` Stream（严格解析/错误应答）与 `requestClip` handler 分发 | `MethodChannel('dsh/pet_overlay')` | 现有 app Provider；不卸载全局 handler；`clipDoneEvents` 广播；runtime 自己取消订阅 |
| `PetOverlayBridge`（扩展） | Dart（现有） | 继续推 `PetState`；watch `overlayClipRuntimeProvider` 使 runtime 随 Bridge 存活 | `PetOverlayChannel`、`petStateProvider` | Bridge provider 生命周期挂载；不修改 push 语义 |
| `PetStage`（冻结） | Dart（现有） | App 内宠物旧渲染/本地 reaction | `PetState`、`PetPack`、本地 timer | 不改；不是 Stage4 消费者 |
| `ClipRequestBroker` | Native（新，U1） | `requestId` 生成、pending 唯一化、150ms 超时、grant 严格校验、exactly-once decision、reset | Listener 发送 `requestClip`、main Handler/clock（可注入） | `removeWindows`/pack 变更/engine detach 时 reset；无 timer 泄漏 |
| `PetOverlay`（U1） | Native（现有） | `onPoke` 改走 broker；`playReaction(anim,loop,clip)`；`status.clipClockRunning`；`removeWindows` 调 broker.reset；`publishStatus` 触发；不改变 drag/legacy | 现有 FrameClock/Coordinator/Sprites | 现有单例生命周期；`detachProducer` reset |
| `PetOverlayPlugin`（U1） | Native（现有） | Listener `requestClip` → `currentChannel.invokeMethod("requestClip", ...)`，结果回调；producer 门控；detach 清 forwarder/listener | `MethodChannel`、`PetOverlay` | 不变（attach/detach 严格顺序） |
| `FrameClock` / `ClipFrameCoordinator` / `ClipEventForwarder` / `ClipChannelSender` | Native（R6 已有；U1 小改） | 身份播放/确认/重试/转发/发送；`FrameClock` 不改协议；Forwarder/Sender 更名/注释按 B6 | `ActiveClip`、`ClipEnd` | 不改 pending/base 语义 |
| `PetSignals`/`PetMood`/`PetState`/`PetStage`/`PetVisual`/`PetPack` | Dart（冻结） | 业务/Mood/App内渲染/包解析 | — | **一行不改**（除 U4 可选注释） |

### 6.2 关键时序

**A. 单次 Tap 自然结束（新 Native + 新 Dart）**

```text
用户点悬浮窗
 → PetOverlay.onPoke (main)
 → 选 animation = pack.reaction(kind, Random)（若无动画则 return，同现状）
 → ClipRequestBroker.begin(kind, animation, durationMs)  [requestId=n+1; 150ms timer]
 → Plugin.Listener.requestClip → MethodChannel.invokeMethod("requestClip", {requestId,kind,animation,durationMs})
 → Dart _listen case 'requestClip' → OverlayClipRuntime.handleRequest:
      1) 取消旧 active/timer（替换语义）
      2) 合法请求 → tokens.next() + authority.current → active={identity, kind, durationMs, budget=durationMs+2500, ...}
      3) 按最新 status.clipClockRunning 启动/暂停活动预算 timer
      4) reply {accept:true, clipToken, runGeneration}
 → Native broker.onReply(requestId, reply)（校验 ActiveClip；仅一次）
 → PetOverlay 校验 alive(ticket)/loaded → playReaction(animation, loop=false, clip=ActiveClip)
 → FrameClock 播放至末帧 → Frame.pending → Coordinator show 成功 → confirmShown → ClipEnd(NATURAL)
 → publishClipEnd → ClipEventForwarder.validate + ownsProducer → ClipChannelSender → onClipDone {token,gen,"natural"}
 → Dart _listen 严格解析 → clipDoneEvents → Runtime 校验 active gen→token → cancel timer、清 active
```

**B. 拖拽打断 Tap（Cancelled）**

```text
Tap tokenized 正在播放 → onDragStart → dragReactions.begin() = cancelAndPublish() → cancelReaction(notify=true)
 → player.endReaction() 返回 ClipEnd(token,gen,CANCELLED) → publishClipEnd → onClipDone cancelled
 → dragReactions.startDragReaction() = react("drag", loop=true, random=false)  // tokenless，不发 requestClip
 → Dart 收到 cancelled：匹配 active → 清 active/cancel timer；drag 自身无 active/无 timeout/无事件
```
（再次点击替换：Native 不产生旧 CANCELLED；新 tap 发新的 requestClip，Dart 收到请求即清旧 active 并授权新 token；旧事件若迟到 token 不匹配被丢弃。）

**C. Dart 不可用 / 旧 Dart（回退 tokenless）**

```text
onPoke → broker.begin → requestClip invoke
  - 旧 Dart handler default → _actions → null（success）→ broker 视为 invalid reply → 立即 Decision.Tokenless(animation)
  - 旧 Dart 无 handler / engine detach → notImplemented / listener null → 立即 Tokenless
  - Dart handler 异常 → error → 立即 Tokenless
  - Dart 回调挂起 → 150ms timeout → Tokenless；之后迟到的 reply 被 resolved/requestId 丢弃
 → PetOverlay playReaction(animation, loop=false, clip=null)  // 与旧行为一致，无 pending/ClipEnd/onClipDone
```

**D. 暂停/恢复（PAUSED/still）与销毁（HIDDEN）**

```text
HIDDEN (app foreground / screen? no: PAUSED / permission / pack / snooze / nothing)
 → evaluate: removeWindows → endReaction(丢弃) + clips.reset → publishStatus(windowAttached=false, showing=false, clipClockRunning=false)
 → Dart status: windowAttached=false → clear active（无事件、无 TIMEOUT 发送）

PAUSED (screen off) / dimmed(userPaused) / companion / still(reduceMotion or animator off)
 → loop 停止或 elapsed 冻结；status.clipClockRunning=false（evaluate/poll/状态变更时发布）
 → Dart：暂停预算：cancel timer，remaining -= 已运行时间；不清理 active
 → 恢复 SHOWN && clockRunning=true：status 事件 → Dart 从 remaining 继续 arm；Native 继续/可能很快 natural
```

**E. Engine detach / 新 Engine**

```text
old plugin.onDetachedFromEngine:
  channel.setMethodCallHandler(null); clipForwarder=null; detachProducer(token)
  → PetOverlay.detachProducer: listener=null; resetProducer → removeWindows → endReaction(丢弃)+clips.reset
  → (旧 engine's Dart isolate destroyed or runtime disposed: cancel timer/subscription, clear active)
new engine attach:
  new plugin listener/token/forwarder; attachProducer resets producer (listener set after reset; Dart runtime seeds status via status())
  → old events cannot be forwarded (old forwarder null / ownsProducer false); new token namespace; no old clip replay
```

---

## 7. 数据结构与协议定义

### 7.1 Dart 身份与运行代次

```dart
class ClipIdentity {
  final String clipToken;     // !isNullOrBlank；原值保留；不 trim/lowercase/Unicode 归一化
  final int runGeneration;    // 严格 int；>0；<= 0x7FFFFFFFFFFFFFFF
}

class ClipTokenSequence {
  // runtime 实例级前缀：进程内静态 int 计数器（每次 OverlayClipRuntime 创建 +1），非时间/随机
  // token 格式："ov-" + runtimeInstance + "-" + (++seq)（仅 Dart 生成；Native 不解析）
  String next();
}

class RunInstanceKey { host, sessionId, rootSessionId, attemptId?, observedSinceMs? }
class RunGenerationAuthority { int current; bool saturated; observe(...); }
```

- `RunGenerationAuthority.current` 始终 ≥1；`saturated` 时 `requestClip` 拒绝。
- `ClipTokenSequence` 在同一个 Dart isolate 内跨 runtime/Provider 重建保持唯一（静态 instance 计数器 + 每 runtime 序号；测试不得假设序号从 1 开始，只断言唯一性/非空白/不复用）；engine detach 会清 Native clip，进程重启双方重启；因此不会出现“旧 Native clip 与新 token 同串”。
- 与历史 `22e85e6f` 的 `producerId`（时间戳）不同：不使用时间戳；token 本身不是 protocol 解析对象，仅做字符串相等匹配。

### 7.2 `requestClip`（新增，Native→Dart；复用 `dsh/pet_overlay`，非第二 Channel）

```json
// Native -> Dart  MethodCall('requestClip', args)
{
  "requestId": 17,            // int > 0；Native session 内单调；仅通道关联，不是 ClipIdentity
  "kind": "tapLeft",          // 非空 String；当前 "tapLeft" | "tapRight"
  "animation": "react-left",  // 非空 String；Native 已选定的 PetAnimation.name
  "durationMs": 2000          // 严格正整数；anim.totalMs；<= 600000 合理上限
}

// Dart -> Native success reply
{"accept": true, "clipToken": "ov-3-1", "runGeneration": 2}
// 或
{"accept": false}
// 允许附加诊断 "reason": "no_runtime"/"saturated"/...（Native 忽略，仅日志；不属于协议必需）
```

- Native 严格校验 reply：`accept` 必须精确 bool；true 时必须 token 非空白 String、generation 严格整数（`Byte/Short/Int/Long` 等价语义，>0）；否则/缺失/类型错误/异常/notImplemented/超时 → **Tokenless fallback**。
- Dart 严格校验 request：Map、`requestId` 为正 int、`kind`/`animation` 非空白 String、`durationMs` 为正 int 且有上限；非法请求返回 `{accept:false}`（不抛未捕获异常）。`requestClip` **绝不进入 `_actions`**。
- Dart 每次收到合法 request **先清旧 active/timer**（Native 新 gesture 逻辑覆盖旧 reaction；即使 Dart 随后拒绝，旧 active 也失效），再决定 accept/reject。
- `requestClip` 仅用于 one-shot tap；不用于 drag/loop（drag 继续 tokenless）。新增 reaction 类型只需扩展 `kind` 与时长计算/展示策略，无需改协议结构（成本见风险 R49）。

### 7.3 `onClipDone`（保持 R6 冻结协议，不变）

```json
{"clipToken": "ov-3-1", "runGeneration": 2, "reason": "natural" | "cancelled"}
```

严格三键；token 非空白 String；generation 严格正整数；reason 仅两种；多余/缺键/类型错误/未知 reason 拒绝。Dart 解析器与 Native `ClipEventForwarder.validate` 使用同一规则集（共享跨端样本测试）。

### 7.4 Channel 应答语义与命名

**Native 发送结果更名（U1，建议）：**

```kotlin
enum class ClipChannelOutcome { SUCCESS_ENVELOPE, NOT_IMPLEMENTED, ERROR_ENVELOPE }
// 原 ClipSendResult { SENT, NOT_IMPLEMENTED, ERROR }；SENT 仅改为 SUCCESS_ENVELOPE，语义不变
```

**六层语义必须分开（不得混淆）：**

| 层 | 事实 | 谁能证明 |
|---|---|---|
| L1 平台往返 | `MethodChannel.invokeMethod` 收到 success/error/notImplemented envelope | Native `ClipChannelOutcome` |
| L2 handler 存在 | Dart 已注册 method call handler | 非 `NOT_IMPLEMENTED` |
| L3 严格解析 | 三键/类型/范围/reason 合法 | Dart parser（非法→error envelope） |
| L4 匹配 active | gen 先、token 后与 `activeOverlayClip` 相等 | Dart runtime 状态（stale/duplicate/no-active 为合法 no-op，仍 success） |
| L5 状态更新 | 清 active、取消 timer（仅 L4 匹配后发生） | Dart runtime 可观察状态/测试 |
| L6 UI 显示 | Native 窗口实际显示帧/末帧确认 | 设备 logcat/录屏（MethodChannel 不可证明） |

**`onClipDone` 完整应答表：**

| 场景 | Dart handler 行为 | 平台回复 | Native 结果 / 诊断 | 真实含义 |
|---|---|---|---|---|
| 合法且匹配 active | 解析→emit→runtime gen→token 匹配→清 active/cancel timer | success(null) | `SUCCESS_ENVELOPE` | L1–L5 成立；不证明 L6 |
| 合法但过期（gen 不匹配或 token 不匹配） | 解析→emit→runtime 丢弃（不触碰 active） | success(null) | `SUCCESS_ENVELOPE` | 合法投递、幂等 no-op |
| 重复同一事件（active 已清） | 解析→emit→no active 丢弃 | success(null) | `SUCCESS_ENVELOPE` | 幂等 no-op |
| 无 active clip | 解析→emit→丢弃 | success(null) | `SUCCESS_ENVELOPE` | 合法、无须处理 |
| 非法 token（null/非 String/空/纯空白含 NBSP/Tab/LF/CRLF） | 抛 `PlatformException('invalid_clip_done')`，不 emit | error envelope | `ERROR_ENVELOPE` + 诊断 | 协议违规，不崩溃、不重试 |
| 非法 generation（0/负/3.5/7.0/NaN/±Inf/字符串/布尔/null/越界） | 同上抛错 | error envelope | `ERROR_ENVELOPE` | 协议违规 |
| 未知 reason（done/timeout/空/非 String） | 同上抛错 | error envelope | `ERROR_ENVELOPE` | 协议违规 |
| Dart handler 未注册（`_listen` 未调用/已清除） | 无 handler | 空回复 → notImplemented | `NOT_IMPLEMENTED` + 诊断 | Dart 未就绪 |
| Dart Controller 已销毁（handler 仍在但 runtime 无 active） | 解析成功→Stream 无订阅/丢弃→success | success(null) | `SUCCESS_ENVELOPE` | 生命周期竞态，合法 no-op；无状态变化 |
| Native 插件不存在（平台无 channel 实现） | `push` 捕获 MissingPluginException；不会产生 Native 发来的 `onClipDone` | 无调用 | 无 | Dart 不崩溃、无 active；不得把无事件当 natural |
| Channel 发送异常（`invokeMethod` throw） | 未到 Dart | — | `ClipChannelSender` catch → `ERROR_ENVELOPE` + `clip_done_channel_failed:*` | 仅诊断、不重试、不重播 |
| 旧 Dart（default 分支返回 null）**若**收到 `onClipDone` | `default → _actions → null` | success(null) | 旧 Native 会误记 SENT；见下方防呆 | 仅混合旧版构建的遗留现象；本架构下新 Native 无 grant 不会发 tokenized，故正常升级不触发 |

**`requestClip` 应答/失败表（Native 侧处理）：**

| 场景 | Dart 回复 | Native 决策 |
|---|---|---|
| 新 Dart 授权 | `{accept:true, clipToken, runGeneration}` 合法 | 启动 tokenized `ActiveClip`（校验 alive/loaded/ticket） |
| 新 Dart 拒绝（无 pack/饱和/非法请求） | `{accept:false}` | 立即 tokenless fallback（同一 animation） |
| 旧 Dart default/旧 action 返回 null | success(null) | 视为无效 → 立即 tokenless |
| 旧 Dart 无 handler / engine 未 attach | notImplemented / listener null | 立即 tokenless |
| Dart handler 抛异常 | error envelope | 立即 tokenless（诊断 `clip_request_failed`） |
| Dart 挂起超过 150 ms | 无回复 | 超时 tokenless；迟到 reply 丢弃（`requestId` 不匹配/resolved） |
| grant 格式非法（token 空白/generation 0/负/非整数） | success 但 map 无效 | 视为拒绝 → tokenless，诊断 `clip_grant_invalid` |
| 请求发出后窗口销毁/pack 切换/removeWindows | — | broker.reset 丢弃 pending，不播放、不回退 |

**版本能力协商裁决：不做版本握手方法，采用“成套 APK 升级 + 渐进兼容”。**
原因：Android 端 Native 插件与 Flutter assets 在同一个 APK 内原子升级，生产不存在旧 Native + 新 Dart 的拆分；`requestClip` 的缺席/失败本身即能力探测。旧 Dart 不会收到 tokenized `onClipDone`，因为新 Native 必须先拿到新 Dart 的 grant 才会启动 tokenized clip，而旧 Dart 无法给出合法 grant。状态字段为新增可选字段，旧 Dart 忽略。仅在开发/测试混装时由 fallback 保证不崩、不误报业务完成。

### 7.5 超时/时钟策略（B4 落地定义）

```text
CLIP_REQUEST_TIMEOUT_MS = 150          // Native 等待 Dart grant 的上限（失败路径）
NATIVE_PENDING_GRACE_MS = 2000         // 覆盖 R3 pending 20 次总尝试 (19*100ms + 余量)
DELIVERY_SLACK_MS       = 500          // 调度/主线程/IPC 余量
budgetMs = durationMs + NATIVE_PENDING_GRACE_MS + DELIVERY_SLACK_MS   // 活动播放时间预算
```

- `durationMs` 来自 `requestClip` 中的 Native 实际动画 `totalMs`（非 `playOf`、非 600 ms）。
- Dart 计时器只在 `status.clipClockRunning == true` 时消耗预算；`clipClockRunning` 定义（Native `status`）：
  ```text
  clipClockRunning = lastVisibility == Visibility.SHOWN
                  && looping
                  && animationsOn()          // reduceMotion != true && ValueAnimator.areAnimatorsEnabled()
                  && !dimmed                  // userPaused
                  && systemShown
                  && companionView == null
                  && alive(petTicket)
  ```
- 暂停：`status` 事件或 timer 触发时若 `clipClockRunning == false` → `remaining -= (now - runningSince)`；不清理 active；不启动 timer。
- 恢复：`clipClockRunning == true` → 从 `remaining` 继续；`remaining <= 0` 则本地清理（不发 Channel）。
- `windowAttached == false`（HIDDEN/removeWindows/权限/包移除）→ 立即静默清 active（非超时语义）；`windowAttached` 可能需结合 `showing`/status 事件；保留 timeout 作为丢失事件的兜底。
- 状态缺失/旧 Native：新 Native 才有 active；若 `clipClockRunning` 字段缺失（混装）→ 退回 wall timer `budgetMs` 兜底；`status` 长时间无事件由 `STATUS_STALE_MS = 10000` 看门狗重新拉取 `status()`，仍失败则清 active 并诊断（防止悬挂）。
- loop：不创建预算 timer；仅显式取消/替换/dispose/status 清理。

---

## 8. 生命周期状态机（Dart OverlayClipRuntime + Native）

### 8.1 Dart active clip 状态

```text
[Idle]
  │ requestClip(valid): 清旧 + grant → Active{running/paused}, serial++, timer按 status
  ▼
[Active: running] ── clipClockRunning=false ──> [Active: paused]（remaining 保存，timer cancel）
  │  ▲                                               │
  │  └──────────── clipClockRunning=true ─────────────┘
  │
  ├─ onClipDone(gen匹配, token匹配, natural|cancelled) ──> [Idle]（cancel timer，记录 lastEnd 仅诊断）
  ├─ onClipDone(不匹配/重复/无active) ──> 无变化（合法 no-op）
  ├─ budget 用尽（仅 running 时间）──> expireLocally ──> [Idle]（不发 Channel）
  ├─ requestClip(new) ──> 先 cancel timer/清旧 → 新 grant 或 reject（[Idle]）
  ├─ status: windowAttached=false / pack 变化 ──> [Idle]（Native 已销毁/重载，静默）
  └─ dispose / Bridge unmount / engine detach ──> [Idle] + 取消订阅/注销 handler
```

| 事件 | 前置 | 动作 | 后置 | 是否发 Channel |
|---|---|---|---|---|
| `requestClip` 合法 | 任意 | 作废旧 active/timer；分配 token/gen；建 active；按 status 启/停预算 | Active 或 Idle（reject） | 仅回复 grant（失败/拒绝 false） |
| `requestClip` 非法 | 任意 | 回复 `{accept:false}`，不建 active | 保持/按“先清旧”策略清旧 | 回复 |
| `onClipDone` gen/token 匹配 | Active | cancel timer；清 active；记录诊断 | Idle | 否（被动回 success） |
| `onClipDone` 不匹配/重复 | Active/Idle | 丢弃，无副作用 | 不变 | 否 |
| `clipClockRunning` false | Active | cancel timer；扣减 remaining | Active paused | 否 |
| `clipClockRunning` true | Active paused | 恢复 running；remaining<=0 则清 | Active/Idle | 否 |
| budget 耗尽 | Active running | `expireClipLocally`；清 active | Idle | **绝不发 MethodChannel**（D15） |
| status windowAttached=false / packId 变化 | Active | cancel timer；清 active（静默） | Idle | 否 |
| `dispose` | 任意 | cancel timer/subscription；清 active；注销 request handler | 销毁 | 否 |
| 新 Native request 到达 | Active | 旧 active 立即失效（替换语义） | 新 active/Idle | 回复 |

### 8.2 Native 侧状态（复用 R6，不改变现有 pending 语义）

- 每个 tap：`ClipRequestBroker` `Idle → Pending(requestId,touched ticket/pack) → (Grant→start Tokenized | Reject/Timeout→start Tokenless) → Idle`；`reset()`（removeWindows/detach/reloadPack）直接丢弃 Pending，无 decision。
- Tokenized 播放仍由 `FrameClock` + `ClipFrameCoordinator` 管理：`reactionClip != null` → one-shot 末帧 pending → `show` 成功且 ticket 有效 → `confirmShown` 7 guard → `ClipEnd(NATURAL)`；`endReaction()`（drag 打断/显式取消）返回 `CANCELLED` 并发送；替换旧 reaction 静默失效；`removeWindows`/detach 丢弃；loop 无 pending/无事件。
- `still`（reduceMotion/animator off）：`clipElapsed` 冻结、`frame()` 首帧、不 pending；`PAUSED` 仅停 loop（elapsed 按墙钟保留，恢复后可能直接到末帧）；`HIDDEN` 销毁；Dart 通过 `clipClockRunning` 与 `windowAttached` 区分处理。

---

## 9. 兼容策略

### 9.1 版本组合矩阵

| Native | Dart | 行为 |
|---|---|---|
| 新 | 新 | tap 走 `requestClip` → grant → tokenized → `onClipDone`；drag tokenless；状态驱动超时/清理；完整闭环 |
| 旧（R6） | 新 | 旧 Native 不调用 `requestClip`，tap/drag 全部 tokenless；无事件；Dart runtime 无 active（不启动任何 timer）；现有旧行为零变化；新 Dart 不崩 |
| 新 | 旧（D1 前） | `requestClip` 被旧 `_listen` default 交给 `_actions` 返回 null → Native 视为拒绝，**立即 tokenless**；不产生 tokenized clip，也就不会发 `onClipDone`（避免旧 Dart 默认 success 假阳性）；旧行为零变化 |
| 旧 | 旧 | 完全旧行为（当前基线） |
| 新/旧 | 桌面/无插件 | `push` 捕获 MissingPluginException；无事件；无 active；不崩 |
| 任一 | WebView Companion 活跃 | `onPoke` 走 `companionView.tap`，不调用 `requestClip`；Native sprite clip 不启动；companion 自身保持独立旧行为（不在 E3 范围） |

### 9.2 旧包/旧动画兼容

- 旧包无 `visual`：不参与本架构（本架构不依赖 `PetVisual`）；`PetPack.visual` 可空不影响；`PetStage`/Native 旧渲染保持。
- tokenless 旧路径：`FrameClock` 用 `reactionClip==null` 分流，时序逐字节不变；R6 既有 N1–N38 测试全部保持通过。
- 旧 `drag`：保持 tokenless loop；drag 打断 tokenized tap 时只旧 tap 产生一次 CANCELLED；drag 自身永不 `onClipDone`。
- 旧 `PetPack` 的 `timings.playMs`：只影响 `PetStage`/旧 `playOf`；新 tokenized 时长取 Native `anim.totalMs`（经 request），不读 playMs。
- 旧数据：无新磁盘格式/无迁移；无 `presentationRevision`、无 `reactionToken`、无新存储键。

### 9.3 升级与恢复

- 应用升级是整套 APK 替换（Native 插件 + Flutter assets 同包）；无独立组件升级；不提供能力协商方法（B6 裁决）。开发期混装由 fallback 兼容。
- 进程被杀/重启：Native 与 Dart 同进程状态丢失；新 runtime 从 generation=1、token 实例前缀新开始；Native 不重放旧 clip。
- Engine detach/attach：见 §6.2E；旧 forwarder 置 null、producer detach、`removeWindows` 清 player/clip；新 attach 新 token；旧事件不可能到达新 Engine；Dart runtime 随 engine 销毁/Provider dispose 清理。
- Host 重启/快照：`RunInstanceKey` 以可观察 `since`/`updatedAt` 变化判定；若 key 未变（无 `false→true` 边），generation 不增（R04 限制，需上游 attemptId 根治）。

### 9.4 B8：文档与历史冲突清单（本轮不修改，S13 处理）

| 位置 | 冲突内容 | Rev.3 处理 |
|---|---|---|
| `app/lib/pets/pet_visual.dart:7` | 注释指向不存在的 `pet_presentation.dart` | 标记过时；U4 可选单行修正；不引入该文件 |
| `docs/pets/DESKTOP_PET_RISK_REGISTER.md:83-96` (R04) | 写 `runGeneration = hash(...)`、无 run 保持 0、`presentationRevision` 兜底 | 更新为 `RunGenerationAuthority` + 组合身份；无 run 保持 ≥1；不再提 revision；保留 R04 限制说明 |
| `docs/pets/DESKTOP_PET_RISK_REGISTER.md:35-57` 等 | 描述历史 `pet_presentation.dart`、`endTap`、600 ms `_tapTimer` | 标注历史/已废弃，非当前实现；当前无这些文件 |
| `docs/pets/DESKTOP_PET_RISK_REGISTER.md:456-464` (R31) | 写“复用正式快照通道、不新建第二套播放命令” | Rev.3 决策：不新增第二 Channel/第二播放系统，但新增同 Channel 的 `requestClip` 方法（授权握手）；更新 R31 为 Rev.3 方案并说明 |
| `docs/pets/DESKTOP_PET_INTEGRATION_PREP.md:88-119,201-202,291-310,341` | 历史分支 `pet_presentation.dart`/controller、600 ms、`presentationRevision`、`clipDone` 拼写 | 标记为历史分支调研资料，非当前基线/最终协议；`onClipDone` 为准 |
| `docs/pets/DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md:36,218-219,580,620-635,721-722` | `presentationRevision`、600 ms、runGeneration hash 作为方案 | 标注被 Rev.3 取代的部分（revision 禁止；600ms 禁止；generation 改为 authority） |
| `docs/pets/DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md` | §0 B1-a“本轮不新增任何生产调用事件”、§8.6 生产全 tokenless、§11.3/11.4 阶段 4 挂起、§12 状态 | 批准后 S13 更新：保留 onClipDone 三键冻结协议；新增 `requestClip`/`clipClockRunning` 扩展章节；B1-a/B2-a 标记被 Rev.3 阶段 4 决策取代；状态改为实施后真实状态 |
| `docs/pets/DESKTOP_PET_BATCH1_REPORT.md:183` | 引用历史 `pet_presentation_controller.dart` | 标注历史 |
| `app/android/.../ClipEventForwarder.kt:3` | 注释 “Only SENT means Dart heard it” | U1 中随枚举更名修正为平台往返语义 |
| Rev.1 / Rev.2 报告 | v1 将 B1–B3 列为阻塞；v2 提出机制层/B3-A/固定 wall timeout `duration+2500` | Rev.3 取代：B1 请求-授权架构、B2 OverlayClipRuntime、B3 组合身份、B4 活动播放时钟预算；不再沿用固定 wall timeout 作为唯一判据 |

---

## 10. 全周期实施计划（S1–S14）

> **执行前提：** 本 Rev.3 报告经人工/ChatGPT 批准，并批准 U1、U2、U3（U4 可选）。未获批准不得交给编码 AI。每阶段独立提交；不得 push/merge/reset/rebase/amend/cherry-pick；不得改 `.github`/Phase0/1/`PetStage`/`PetState`/Mood/Signals/Manifest/Overlay Service（除获批范围）。

### S1 — 基线与冻结核验

- **目标：** 确认实施起点与 Rev.3 审计基线一致。
- **前置依赖：** 无。
- **允许修改：** 无（只读验证/记录）。
- **禁止修改：** 全部。
- **步骤：** 核对 branch=`feat/pet-integration-prep`、HEAD=`cea558f3`、`git status --porcelain` 空、origin=`cd9ef203`、ahead 10/behind 0；重跑 Dart `test/pets`、analyze、Kotlin pet；记录 `adb devices`；确认冻结文件 diff 空。
- **测试命令：** 同 §12.3 三条基线命令 + `git status --short` + `git diff --name-only`。
- **通过条件：** 与 §1 一致；若基线变化 → 停止并报告差异，不切换分支/不改历史。
- **失败处理：** 记录差异与影响，暂停整个计划等待确认。
- **回滚：** 不适用（无修改）。
- **提交边界：** 无提交。

### S2 — 架构决策冻结与解冻批准

- **目标：** 冻结 B1–B8 裁决、U1–U4 范围、协议字段与验收标准，作为编码唯一依据。
- **前置依赖：** S1。
- **允许修改：** 无（审批记录/外部报告；代码尚未动）。
- **禁止修改：** 全部。
- **步骤：** 批准 Rev.3 + U1/U2/U3；确认不触碰冻结范围；确认协议：`requestClip`（新方法，同 `dsh/pet_overlay`）、`onClipDone` 三键冻结、`status.clipClockRunning` 新增字段、无新 Channel/无 TIMEOUT 事件/无 `presentationRevision`/无 `reactionToken`；确认 PetStage 不接入。
- **测试命令：** 无。
- **通过条件：** 明确签字批准 U1/U2/U3；若有修改（如拒绝 U1）→ 重新评估并停止，不进入 S3。
- **失败处理：** 未批 U1/U2 → 项目终止于审计，不编码。
- **回滚：** 不适用。
- **提交边界：** 无代码提交；批准文档由人工保存。

### S3 — Dart 身份层

- **目标：** 实现 ClipIdentity、ClipTokenSequence、RunGenerationAuthority（组合身份）。
- **前置依赖：** S2（U2 批准，新增 Dart 文件属于 Stage4 范围）。
- **允许修改：** 新增 `app/lib/pets/clip_identity.dart`（或拆分 `clip_done.dart` 共用基础校验）、`app/lib/pets/run_generation.dart`；新增 `app/test/pets/overlay/clip_identity_test.dart`、`run_generation_test.dart`。
- **禁止修改：** 冻结文件全部（`pet_state/pet_mood/pet_signals/pet_stage/pet_visual/pet_pack` 等）；Native；`overlay_channel.dart` 本阶段不动。
- **实施步骤：** ① `ClipIdentity` 校验：token String 非空非空白（含 NBSP/Tab/LF/CRLF）、保留原值、generation `is int && >0 && <= 0x7FFFFFFFFFFFFFFF`；② `ClipTokenSequence`：静态 runtime instance 计数 + 序号，输出非空唯一 token；saturate；③ `RunGenerationAuthority`：按 §4.3 数据结构/规则；初值 1、首 run→2、变化自增、无 run 保持、饱和标记；输入使用内部值对象（可经只读适配器读取 `PetTarget`/`PetRun`，不修改冻结文件）；④ 单元测试覆盖所有边界。
- **必须新增/更新测试：** `clip_identity_test.dart`、`run_generation_test.dart`（身份空白/NBSP/整数边界、初值/首 run/变化/无 run/无间隙/快照/饱和；T09–T11、身份边界样本）。
- **测试命令：** `cd app && flutter test test/pets/overlay/clip_identity_test.dart test/pets/overlay/run_generation_test.dart` + `flutter analyze --no-fatal-infos lib/pets test/pets` + 全量 `flutter test test/pets`。
- **通过条件：** 身份边界全部拒绝/接受符合 R2；无 run→1、首 run→2、同 run 稳定、变化增、无间隙不增、饱和不回绕、Provider 重建不丢（模拟）；新文件不出现 `PetState`/`PetMood` 写操作；442 回归通过。
- **失败处理：** 单测失败不提交；若需修改冻结模块 → 停下提交影响分析。
- **回滚：** `git revert` 本阶段提交（纯新增文件）。
- **提交边界：** 独立提交 `feat(pet): 阶段4 S3 Dart clip 身份与 runGeneration 权威`。

### S4 — Channel 接收、严格解析与应答层

- **目标：** D1 的 `onClipDone` 接收/Stream/严格解析/错误应答 + `requestClip` 分发骨架（不接 runtime 业务）。
- **前置依赖：** S3；U2 批准 `overlay_channel.dart`。
- **允许修改：** 新增 `app/lib/pets/clip_done.dart`；修改 `app/lib/pets/overlay_channel.dart`（新增 `_clipDoneEvents` 广播 Stream/`clipDoneEvents` getter、`setClipRequestHandler`、`_listen` 显式 case `onClipDone` 与 `requestClip`、绝不进 `_actions`、既有方法不变）；扩展 `app/test/pets/overlay/fake_overlay_native.dart`（`emitClipDone`、`emitRequestClip`/reply/status 新字段辅助）；新增/扩展 `clip_done_test.dart`、`overlay_channel_test.dart`。
- **禁止修改：** 冻结文件；`pet_stage.dart`；Native。
- **实施步骤：** ① 严格解析三键/类型/空白 token/整数 generation/两种 reason，非法抛 `PlatformException('invalid_clip_done')`（error envelope）；② `onClipDone` 合法 emit 一次、return null；③ `requestClip` 路由到注册 handler；handler 为 null 时 reply `{accept:false}`；异常让 Flutter 返回 error envelope（Native fallback）；④ 更新 `PetOverlayStatus` 解析新增可选 `clipClockRunning`（missing→null）与 copyWith/==；⑤ fake native 支持双向模拟。
- **必须新增/更新测试：** `clip_done_test.dart`（T01/T07/T08 解析侧、非法 token/generation/reason/键集合）、`overlay_channel_test.dart`（`onClipDone`/`requestClip` 不进 actions、error envelope/notImplemented/success、status 新字段解析）、`fake_overlay_native.dart` 双向 helper。
- **测试命令：** `flutter test test/pets/overlay/clip_done_test.dart test/pets/overlay/overlay_channel_test.dart` + 全量 `flutter test test/pets` + analyze。
- **通过条件：** 合法事件 submit；非法 token/空白/generation 0/负/浮点/字符串/布尔/null/未知 reason/多余缺键全部 error envelope 且不 emit；`onClipDone`/`requestClip` 不调用 action handler（计数 0）；旧 status/actions/settings 测试不回归；旧 Dart 行为不变。
- **失败处理：** 失败不提交；协议歧义回 S2 决策。
- **回滚：** revert 本阶段提交（Channel 改动最小、可独立回退）。
- **提交边界：** 独立提交 `feat(pet): 阶段4 S4 接收并严格校验 onClipDone 与 requestClip 分发`。

### S5 — Presentation 状态层（OverlayClipRuntime 核心）与 Bridge 挂载

- **目标：** Dart 唯一 overlay clip 生命周期权威（active/匹配/替换/幂等/清理/订阅），挂载到 app Bridge；**不含 TIMEOUT 策略**（S9 细化）与不接 PetStage。
- **前置依赖：** S3、S4；U2 批准 `pet_overlay_bridge.dart`。
- **允许修改：** 新增 `app/lib/pets/overlay_clip_runtime.dart`（`OverlayClipRuntime`、`OverlayClipLane`、`overlayClipRuntimeProvider`、requestClip handler 实现；先使用可注入 clock/timer 接口，S9 补预算策略）；修改 `app/lib/pets/pet_overlay_bridge.dart`（watch runtime provider，保持 push 不变）；新增 `app/test/pets/overlay/overlay_clip_runtime_test.dart`。
- **禁止修改：** `pet_state/pet_mood/pet_signals/pet_stage/pet_visual/pet_pack`、Native、`.github`、Manifest/Service。
- **实施步骤：** ① runtime 订阅 `clipDoneEvents`、`requestClip` handler、`statusChanges`、`petStateProvider`/`petSignalsProvider`（只读）；② `handleRequest`：校验请求、清旧 active/timer、更新 authority observe、分配 token/current generation、建 active、回 grant（记录 durationMs/budget 初始值）；③ `onDone`：gen 优先、token 次之、匹配清 active/cancel timer、否则 no-op；④ status：`windowAttached=false` 或 packId 变化清 active；`clipClockRunning` 更新 clock 状态（S5 可先记录，S9 启用预算）；⑤ `dispose`：取消订阅/timer、清 active、注销 handler；root provider 非 autoDispose；Bridge watch 保活；⑥ 测试不使用真实计时，注入 clock/timer。
- **必须新增/更新测试：** `overlay_clip_runtime_test.dart`（T02/T03/T07/T08/T21/T22：请求替换/匹配/幂等/乱序/dispose/Provider 重建；无 `PetState` 引用）。
- **测试命令：** `flutter test test/pets/overlay/overlay_clip_runtime_test.dart test/pets/overlay/overlay_channel_test.dart` + 全量 `flutter test test/pets` + analyze。
- **通过条件：** 请求合法→active 建/回复 grant；非法/拒绝→无 active/回复 false；旧代/旧 token/重复/乱序无副作用；请求时替换旧 active；windowAttached false/pack 变化清 active；dispose 后无状态变化、无订阅/ timer 泄漏；`PetStage` 与既有 442 全通过；无 `PetState`/Mood 修改。
- **失败处理：** 若发现需改 PetStage/冻结模块 → 停止提交解冻申请，不强行接线。
- **回滚：** revert 本阶段（新增文件 + bridge 小改；bridge watch 可独立回退）。
- **提交边界：** 独立提交 `feat(pet): 阶段4 S5 OverlayClipRuntime 生命周期权威与 Bridge 挂载`。

### S6 — Native 生产入口接入（U1）

- **目标：** 实现 B1：Native `onPoke` → `requestClip` → grant/tokenless 回退，tokenized tap 真实启动。
- **前置依赖：** S4、S5；**U1 批准**（Native 修改）；S6 前确认 S5 runtime 能响应 requestClip（联调测试）。
- **允许修改（仅 U1 批准清单）：** 新增 `app/android/.../pet/ClipRequestBroker.kt`；修改 `PetOverlay.kt`（`onPoke` 接 broker、`playReaction(anim,loop,clip)`、broker 生命周期挂接、removeWindows 清理、诊断日志、`ClipEventForwarder.kt`/`ClipChannelSender.kt` 枚举更名/注释如批准）、`PetOverlayPlugin.kt`（Listener `requestClip` 实现 + Channel 调用/回调 + detach 清理）；新增/更新 Kotlin 测试（`ClipRequestBrokerTest.kt`、`ClipChannelSenderTest.kt`、`ClipEventForwarderTest.kt` 及既有 pet 测试）。
- **禁止修改：** `PetState.kt/PetMood.kt/PetSignals.kt/PetSprites.kt/PetView.kt/OverlayMachine/Manifest/Overlay Service/OverlayPolicy 语义/PetPush`、Dart 冻结文件、`.github`。
- **实施步骤：** ① `ClipRequestBroker` 纯 Kotlin（注入 clock/schedule/request/onDecision）：`begin` 生成 requestId、作废旧 pending、150ms 定时、exactly-once resolve、reply 严格校验（复用/抽取 `ActiveClip` 校验辅助）、`reset` 无 decision；② `PetOverlay.onPoke`：companion 优先保持；否则选动画→broker.begin；decision Tokenized→`playReaction(anim,false,clip)`；Tokenless→`playReaction(anim,false,null)`；启动前校验 ticket/alive/loaded/pack；③ `PetOverlay.Listener` 增加 `requestClip(requestId,kind,animation,durationMs,onReply)`；Plugin 实现 `currentChannel.invokeMethod("requestClip", args, Result{success/error/notImplemented→onReply(map?/null)})`，`ownsProducer` 门控；④ detach/removeWindows/reloadPack 清 pending；⑤ 更新/新增 JVM 测试（requestId supersede、timeout、late reply、invalid grant、alive false、producer false、fallback、existing N tests）。
- **必须新增/更新测试：** `ClipRequestBrokerTest.kt`（T01/T02/T25/T26/T29/T30：requestId 作废、150ms 超时、迟到 reply、invalid grant、alive/producer 拒绝、reset、exactly-once）、`ClipEventForwarderTest.kt`/`ClipChannelSenderTest.kt`（更名/应答）；全量 Kotlin pet 回归。
- **测试命令：** `cd app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"`。
- **通过条件：** broker 所有分支测试通过；tokenless 旧链路（tap 无 grant/drag）时序与既有 N1–N38/283 tests 完全一致；tokenized grant 校验与 `ClipEventForwarder.validate` 一致；无新 Channel/无 TIMEOUT/reactionToken/revision；诊断日志含 requestId/kind/token/gen（脱敏可接受）。
- **失败处理：** 任何旧测试回归或需改 OverlayPolicy/PetPush → 停止；`requestClip` 延迟超阈值 → 评估 150ms/架构但不擅自改其它模块。
- **回滚：** revert 本阶段提交（Native fallback 设计保证即使只回退部分，requestClip 不响应即 tokenless）。
- **提交边界：** 独立提交 `feat(pet): 阶段4 S6 Native requestClip 生产入口与 tokenless 回退`。

### S7 — Native 生命周期和取消机制（U1）

- **目标：** 闭合 B5 退出路径：removeWindows/detach/窗口重建/权限/包切换/pending 请求清理；不假设可发 CANCELLED。
- **前置依赖：** S6。
- **允许修改：** `PetOverlay.kt`（broker.reset 于 removeWindows/work; stop/reset 清理；`status` 字段 `windowAttached` 已有；确认 removeWindows 丢 endReaction；补充诊断）、`PetOverlayPlugin.kt`（detach 顺序与 pending 回调无效化）、`ClipRequestBroker.kt`；Kotlin 测试。
- **禁止修改：** 冻结模块/Service/Manifest/OverlayPolicy 语义（若发现需改 visibility 语义 → 停下申请）。
- **实施步骤：** ① 在 `removeWindows`/`resetProducer`/`reloadPack`/pack 切换时调用 broker.reset，迟到 grant 丢弃；② `onPoke` 回调中再次校验 `alive(ticket)` 与 `loaded`/animation 所属 pack；③ Plugin `onDetachedFromEngine` 顺序保持（handler null→forwarder null→detachProducer），requestClip 回调在 detach 后丢弃；④ 确认/测试 HIDDEN/PAUSED/权限撤销/包移除路径不产生 `onClipDone`；⑤ 测试：broker reset、detach 后无转发、窗口 ticket 失效、旧 producer、removeWindows 丢弃 CANCELLED（复用/新增 JVM 测试；设备项留 S10/S11）。
- **必须新增/更新测试：** `ClipRequestBrokerTest.kt` 扩展（teardown/pack 变化 reset、窗口 ticket 失效、detach 后回调无效）、既有 `OverlayWindowOwnerTest`/`ClipFrameCoordinatorTest` 回归（T16/T17/T30）。
- **测试命令：** `./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"`。
- **通过条件：** teardown 路径零新事件；pending 不留 timer/回调；producer gate 生效；旧 N/R 测试不回归。
- **失败处理：** 若必须改 OverlayPolicy/Service → 停止提交分析。
- **回滚：** revert 本提交。
- **提交边界：** 独立提交 `fix(pet): 阶段4 S7 Native 生命周期与 requestClip 清理边界`。

### S8 — still / paused 同步（B4；U1 + U2）

- **目标：** Native 发布 `clipClockRunning`，Dart 解析并驱动暂停/恢复时钟；确保 PAUSED/still 不误清 active。
- **前置依赖：** S5、S6、S7。
- **允许修改：** Native `PetOverlay.kt`（`status()` 增加 `"clipClockRunning"`，计算按 §7.5；`publishStatus` 在 `tick`/`startLoop`/`stopLoop`/still 变化时及时发布；不改 Visibility 语义）；Dart `overlay_channel.dart`（S4 已解析可选字段，完善 copyWith/== 若未完成）、`overlay_clip_runtime.dart`（clock 状态消费、暂停/恢复回调）、`fake_overlay_native.dart`（status 新字段）；测试 `ClipFrameCoordinatorTest`/`FrameClockTest`（若涉及 Native still）以及 Dart `overlay_channel_test.dart`/`overlay_clip_runtime_test.dart`。
- **禁止修改：** 冻结模块、OverlayPolicy 决策语义、PetStage。
- **实施步骤：** ① Native `status()` 加 `clipClockRunning`（`lastVisibility==SHOWN && looping && !dimmed && systemShown && companionView==null && animationsOn() && alive(petTicket)`）；② `publishStatus` 触发：evaluate 已有；`tick()` 内检测 `animationsOn`/still 或 `looping` 变化时补发；`startLoop/stopLoop` 变化补发（POLL_MS=2000 作为兜底）；③ Dart runtime 订阅 status：false→暂停预算/不清理；true→恢复；windowAttached false→清；status 缺失→wall fallback；④ 测试：PAUSED（showing=false,windowAttached=true,clockRunning=false）长时间不清理；resume 继续；still（reduceMotion/animator off）暂停；HIDDEN（windowAttached=false）清；companion 暂停不误清。
- **必须新增/更新测试：** Kotlin `FrameClockTest`/`ClipFrameCoordinatorTest`（still 冻结/恢复、loop/status 计算）、Dart `overlay_channel_test.dart`（`clipClockRunning` 解析）、`overlay_clip_runtime_test.dart`（PAUSED/still 长暂停不清理、HIDDEN 清理、恢复剩余）；T12–T15。
- **测试命令：** Kotlin pet + `flutter test test/pets/overlay/overlay_channel_test.dart test/pets/overlay/overlay_clip_runtime_test.dart` + 全量。
- **通过条件：** 暂停超过 budget 不触发 `expireLocally`；恢复后按剩余时间到期；HIDDEN 清且不发事件；status 字段兼容旧测试（缺失默认 null/false 不崩）；现有 N tests 不回归。
- **失败处理：** 若无法在不改 Visibility 的前提下拿到可靠 clock → 提交偏差分析并申请扩展范围，不硬写假信号。
- **回滚：** revert 本阶段（status 字段为新增可选，旧 Dart 忽略）。
- **提交边界：** 独立提交 `feat(pet): 阶段4 S8 Native clipClockRunning 与 Dart 暂停时钟同步`。

### S9 — 超时与异常恢复（B4/B5 收尾）

- **目标：** 活动预算超时、请求超时/回退、status 丢失、channel 异常、pack 切换、Provider rebuild、长暂停与资源清理完整闭合。
- **前置依赖：** S5、S8。
- **允许修改：** `overlay_clip_runtime.dart`（预算策略常量、monotonic clock、status stale watchdog、fallback wall timer、packId 变化清 active、dispose 完整清理）、`overlay_channel.dart`（若需 status() 调用种子）、测试 `overlay_clip_runtime_test.dart`/`overlay_channel_test.dart`/新增 timeout 测试；`fake_overlay_native.dart`。
- **禁止修改：** 冻结文件；Native（若需 Native 改动 → 停下申请）。
- **实施步骤：** ① 策略对象：`NATIVE_PENDING_GRACE_MS=2000`、`DELIVERY_SLACK_MS=500`、`STATUS_STALE_MS = 10000`（10s 无状态事件则重拉 `status()`/仍失败清 active，具体值批准后锁定）；`budget = durationMs + 2500`；② 计时只消耗 clockRunning 时间；timer 回调复核 clock/身份；③ 失败/异常路径：request 拒绝/超时无 active；status 缺失 fallback；channel 断开清 active 或靠超时；dispose 清理；④ 测试：D19/D20/D25/D28/D34/D38 等价场景 + 长暂停 + stale status + 双击替换 + provider rebuild + pack 切换 + 无通道。
- **必须新增/更新测试：** `overlay_clip_runtime_test.dart`（或独立 `clip_timeout_test.dart`）覆盖 T19/T20/T27/T34/T38：预算耗尽仅本地清、无 MethodChannel 出站、status stale 看门狗、channel 失败、pack 切换、dispose/rebuild 无泄漏。
- **测试命令：** `flutter test test/pets/overlay/overlay_clip_runtime_test.dart test/pets/overlay/clip_timeout_test.dart`（如拆分）+ 全量 + analyze。
- **通过条件：** 无 600 ms；loop 无 timer；暂停不误清；running 预算到期只清 lane、无 `MethodChannel.invokeMethod` 出站；dispose/rebuild 无 timer/subscription 泄漏；旧测试全过。
- **失败处理：** 计时语义/常量争议 → 回 S2 决策；不得用 sleep 真时间测试。
- **回滚：** revert 本提交（runtime 内部逻辑）。
- **提交边界：** 独立提交 `feat(pet): 阶段4 S9 活动预算超时与异常恢复`。

### S10 — 跨端集成测试

- **目标：** 建立 Native↔Dart 协议与双 Engine/producer/Channel 的自动化跨端测试（不代表真机全部）。
- **前置依赖：** S6–S9。
- **允许修改：** 新增 Dart 测试（`test/pets/overlay/clip_protocol_integration_test.dart` 等使用 fake Native 模拟 requestClip/onClipDone/status 全流程）；新增/扩展 Android instrumentation 测试（放 `app/android/app/src/androidTest/kotlin/.../pet/`，遵循现有 `android.test` 风格，**不新增依赖**；涉及 FlutterEngine 双 attach/detach 可用测试专用 fake BinaryMessenger/记录器）；必要时在 `PetOverlayProbe` 增只读诊断命令？——不必须，若需要则列入 U1 并在 S6 提交；测试文件可独立提交。
- **禁止修改：** 生产逻辑（除非发现缺陷回对应阶段修并单独提交，不混在本阶段）；冻结依赖/配置（`pubspec.yaml`、`build.gradle.kts`、`.github` 不改）。
- **实施步骤：** ① 共享协议样本（合法/非法/边界）双端测试；② Dart fake 完整链路：request→grant→natural/cancelled/timeout/pause/fallback；③ Kotlin JVM 完整 broker+forwarder+sender；④ Android instrumentation：双 Engine attach/detach、producer 门控、channel request/onClipDone 分发（若环境无设备可编译但未运行需如实标注）；⑤ 记录命令/输出。
- **必须新增/更新测试：** `clip_protocol_integration_test.dart`（fake Native 全链路 requestClip/grant/onClipDone/status/fallback）、Android instrumentation（按现有 `android.test` 风格，如 `ClipProtocolInstrumentationTest.kt`，双 Engine/producer/Channel；无设备则编译并标记未执行）；T16/T24/T29/T31。
- **测试命令：** 全量 Dart/Kotlin 命令 + `./gradlew connectedX64DebugAndroidTest`（设备可用时；无设备则记录未执行）；analyze。
- **通过条件：** 协议样本全通过；跨端行为（X9/X10 等价模拟）通过；instrumentation 在设备上通过或明确未执行（不得写通过）。
- **失败处理：** 失败定位到对应阶段修复后重提；不得跳过/删除测试。
- **回滚：** 只回退测试提交（无生产影响）。
- **提交边界：** 独立提交 `test(pet): 阶段4 S10 跨端协议与 Channel 集成测试`。

### S11 — 真机验收

- **目标：** 在真实 Android 设备证明窗口/手势/Choreographer/暂停/权限/包切换/生命周期行为。
- **前置依赖：** S10；有 Android 设备（adb 可用；overlay 权限/accessibility 可手动授予）；S6–S9 代码可构建安装调试包。
- **允许修改：** 默认无生产修改；如有缺陷回对应 S 阶段修复并另提交，不混入验收记录；验收记录/脚本放报告/外部证据，不提交 `.github`/配置。
- **禁止修改：** 冻结范围；不得为过测改生产行为或放宽校验。
- **实施步骤（设备清单）：** ① 安装 debug APK，设置宠物、开启悬浮窗/权限；② 手动单次 tap → logcat `DshPet` 验证 requestClip/grant → 播放 → `onClipDone natural` 一次、无重复；③ 快速连点/多次替换；④ drag（loop、end、cancel、打断 tap 得 cancelled 一次）；⑤ 屏幕关闭 PAUSED/亮屏恢复、reduceMotion 设置、系统动画关闭（`settings put global animator_duration_scale 0` 若可）、app 前台/后台、HIDDEN 各路径；⑥ 权限撤销/恢复、包切换/删除/重载、窗口重建；⑦ Engine detach/attach（开发 probe/ instrumentation，若 instrumentation 可用）；⑧ 记录 logcat、屏幕录制、Dart/Flutter 日志；⑨ 记录 request→grant 延迟。
- **必须新增/更新测试：** 无新增单元测试；必须产出设备证据：logcat `DshPet`/Flutter 日志、屏幕录制、测试记录（T31 及 §12 设备项）；未执行项单列。
- **测试命令：** 手动/设备；`adb logcat -s DshPet`；`flutter logs`（若连接）；录屏 `adb shell screenrecord`；截图；记录设备型号/Android 版本。
- **通过条件：** §12 测试矩阵中 `设备` 项全部有真实证据；无错误事件/重复事件/永久卡死；旧包/tokenless 行为不变；失败项不得写通过。
- **失败处理：** 真机失败 → 记录复现/日志，回对应阶段修复并重新走 S10/S11；若需改冻结范围 → 停止申请。
- **回滚：** 无生产提交则无需回滚；修复提交单独 revert。
- **提交边界：** 不新增生产提交；证据纳入最终报告/证据包（或独立 `test` 提交如新增 instrumentation）。

### S12 — 回归测试

- **目标：** 全量回归与冻结核对，确保没有破坏旧行为。
- **前置依赖：** S1–S11 可执行项全部完成。
- **允许修改：** 无（除修复回归缺陷回对应阶段）。
- **禁止修改：** 全部冻结；不得用 `--no-fatal-infos` 掩盖新增 error/warning、不得跳过/删除既有测试。
- **实施步骤：** 重跑 §12.3 全部命令；检查 `git diff --name-only` 与冻结清单；检查工作区 clean；记录退出码/数量/失败详情；核对没有新增依赖/CI 改动/协议禁止项。
- **必须新增/更新测试：** 无新增；必须重跑 §12.3 全量命令并归档原始日志/退出码/数量。
- **测试命令：** 见 §12.3。
- **通过条件：** Dart 全量通过（442 + 新增）、analyze 0 errors/0 warnings（infos 数量记录）、Kotlin 283 + 新增全通过、冻结 diff 仅 U1/U2/U3 批准文件、工作区 clean。
- **失败处理：** 回归失败不得提交/放行；定位修复后重跑。
- **回滚：** 回退对应缺陷提交。
- **提交边界：** 无提交（除非缺陷修复单独提交）。

### S13 — 文档和协议收尾（U3；可选 U4）

- **目标：** 同步三份文档、历史引用、协议说明、风险登记与测试基线；消除 B8 不一致。
- **前置依赖：** S12；U3 批准。
- **允许修改：** `docs/pets/DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`、`DESKTOP_PET_ENGINEERING_SCOPE.md`、`DESKTOP_PET_RISK_REGISTER.md`；历史文档 `DESKTOP_PET_INTEGRATION_PREP.md`/`FINAL_IMPLEMENTATION_PLAN.md`/`BATCH1_REPORT.md` 仅加历史声明/更新相关旧字段说明；可选 U4 `pet_visual.dart:7` 注释；如有注释更新 `ClipEventForwarder.kt` 已在 S6。
- **禁止修改：** 代码逻辑/测试行为/冻结模块（除 U4 注释）；不得把未完成真机项写成通过；不得写 E3 全链路闭环除非全部验收通过。
- **实施步骤：** 更新 E3 设计：保留 `onClipDone` 三键冻结协议，新增 `requestClip`/grant、`clipClockRunning`、身份/时钟/所有权章节、状态；“阶段 4 挂起”改为按真实实施状态；更新 SCOPE 的任务/允许文件/验收；更新 RISK：R04/R31、历史描述标注、按 §13 风险登记新增/更新；记录真实测试数字/命令/设备证据/未执行项；修正 `pet_visual.dart:7` 仅 U4 批准时。
- **必须新增/更新测试：** 无新增功能测试；复跑 analyze/test 编译回归并 `git diff --check`；核对文档/协议一致。
- **测试命令：** 文档无单测；复跑 `flutter analyze`/`flutter test test/pets` 确保注释/文档改动不影响编译；`git diff --check`。
- **通过条件：** 文档与代码/协议/测试一致；历史冲突逐项标注；无过度声明；冻结状态准确。
- **失败处理：** 文档与代码不一致 → 先修正文档，不放行。
- **回滚：** revert 文档提交。
- **提交边界：** 独立提交 `docs(pets): 阶段4 S13 同步协议/风险/历史说明与验收状态`。

### S14 — 最终提交与交付验收

- **目标：** 核对每阶段独立提交链、证据包、工作区、最终报告；形成可交付审计结项。
- **前置依赖：** S1–S13。
- **允许修改：** 无生产/测试/文档修改；仅产出外部交付报告与证据包。
- **禁止修改：** 仓库；不得 push/merge/release。
- **实施步骤：** `git log --oneline`/`git status`/`git diff --name-only`/冻结检查；收集每阶段提交 SHA、diff stat、测试日志/XML/analyze、设备录屏/logcat、风险/文档一致性核对表；输出最终报告（做了什么/结果/遗留/下一步），明确未完成项（如无设备项）；确认不推送。
- **必须新增/更新测试：** 无；核对 §12.3 全部证据与提交链。
- **测试命令：** 复核 §12.3 结果与原始日志存在；`git status --porcelain` 空。
- **通过条件：** S1–S13 验收项全部满足，或未满足项明确标注且不宣称通过；最终工作区 clean；提交历史清晰独立。
- **失败处理：** 任一硬验收不满足 → 最终状态保持“有条件通过/未通过”，不交付“通过”结论。
- **回滚：** 不适用（只读核验）。
- **提交边界：** 无新提交；按阶段提交链交付。

---

## 11. 文件级修改清单

### 11.1 新增文件

| 文件 | 阶段 | 说明 |
|---|---|---|
| `app/lib/pets/clip_identity.dart` | S3 | `ClipIdentity`、`ClipTokenSequence` 及严格校验（可与 clip_done 共用） |
| `app/lib/pets/run_generation.dart` | S3 | `RunInstanceKey`、`RunGenerationAuthority` |
| `app/lib/pets/clip_done.dart` | S4 | `ClipDoneEvent`/`ClipDoneReason`/严格 `parseClipDone` |
| `app/lib/pets/overlay_clip_runtime.dart` | S5 | `OverlayClipRuntime`、lane、root provider、requestClip handler、预算/暂停/清理（S9 完善） |
| `app/test/pets/overlay/clip_identity_test.dart` | S3 | 身份边界测试 |
| `app/test/pets/overlay/run_generation_test.dart` | S3 | authority 规则/快照/无间隙/饱和测试 |
| `app/test/pets/overlay/clip_done_test.dart` | S4 | 解析严格性/边界值测试 |
| `app/test/pets/overlay/overlay_clip_runtime_test.dart` | S5/S9 | 生命周期/匹配/替换/暂停/超时/清理测试 |
| `app/test/pets/overlay/clip_protocol_integration_test.dart` | S10 | 跨端 fake 全链路测试 |
| `app/android/.../pet/ClipRequestBroker.kt` | S6 | 纯 Kotlin broker（requestId/timeout/fallback/reset） |
| `app/android/.../pet/ClipRequestBrokerTest.kt` | S6 | broker JVM 测试 |
| `app/android/app/src/androidTest/.../pet/`（按现有风格，如 `ClipProtocolInstrumentationTest.kt`） | S10 | 双 Engine/Channel 设备测试（需设备；不新增依赖） |

### 11.2 修改文件（需 U1/U2/U3/U4 批准）

| 文件 | 阶段 | 修改内容 | 冻结/解冻 |
|---|---|---|---|
| `app/lib/pets/overlay_channel.dart` | S4/S8 | 新增 `onClipDone` Stream/严格解析/error、`requestClip` handler 分发、`PetOverlayStatus.clipClockRunning` 可选解析；既有方法不变 | U2 |
| `app/lib/pets/pet_overlay_bridge.dart` | S5 | watch `overlayClipRuntimeProvider` 挂载 runtime；push 不变 | U2 |
| `app/android/.../pet/PetOverlay.kt` | S6/S7/S8 | `onPoke` 接 broker、`playReaction`、broker 清理、`status.clipClockRunning`、publishStatus 触发、诊断 | U1 |
| `app/android/.../pet/PetOverlayPlugin.kt` | S6/S7 | Listener `requestClip` 回调、`invokeMethod("requestClip")`、detach/清理；attach/detach 顺序保持 | U1 |
| `app/android/.../pet/ClipEventForwarder.kt`、`ClipChannelSender.kt` | S6 | 建议枚举更名 `ClipChannelOutcome` + 注释修正（保持语义）；若批准保留旧名则仅改注释 | U1 |
| `app/test/pets/overlay/fake_overlay_native.dart` | S4/S8 | `emitClipDone`、`emitRequestClip`/reply、status 新字段 helper | 测试文件（U2 范围） |
| `app/test/pets/overlay/overlay_channel_test.dart`、`ClipChannelSenderTest.kt`、`ClipEventForwarderTest.kt` | S4/S6 | 扩展/适配更名/新应答语义测试 | U2/U1 |
| `docs/pets/DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`、`DESKTOP_PET_ENGINEERING_SCOPE.md`、`DESKTOP_PET_RISK_REGISTER.md` | S13 | 协议/状态/风险/历史说明同步 | U3 |
| `docs/pets/DESKTOP_PET_INTEGRATION_PREP.md`、`DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md`、`DESKTOP_PET_BATCH1_REPORT.md` | S13 | 仅标记历史/过时字段，不重写历史 | U3 |
| `app/lib/pets/pet_visual.dart:7`（可选） | S13 | 单行注释移除不存在的 `pet_presentation.dart` 引用 | U4（可选） |

### 11.3 禁止修改（本方案继续冻结）

`app/lib/pets/pet_state.dart`、`pet_mood.dart`、`pet_signals.dart`、`pet_library.dart`、`pet_archive.dart`、`pet_pack_validator.dart`、`pet_pack.dart`、`app/lib/ui/pets/pet_stage.dart`、`app/android/.../PetSprites.kt`、`PetView.kt`、`PetState.kt`、`PetMood.kt`、`PetSignals.kt`、`OverlayMachine` 状态转移语义、`PetPush`/`OverlayPolicy` 状态语义、`AndroidManifest`、Overlay Service 生命周期基础设施、`.github/**`、`main`、`ui-chuan-shui`、Phase 0/1 Renderer、`pubspec.yaml` 依赖、Gradle 测试配置。禁止新增 `reactionToken`、第二 MethodChannel、TIMEOUT Channel 事件、`presentationRevision`。

---

## 12. 测试矩阵与验收方法（B7）

### 12.1 测试层次与现有事实

| 层 | 工具/位置 | 当前事实 | Stage4 新增 |
|---|---|---|---|
| 既有 Dart 单元/Widget | `app/test/pets` 25 文件 | 442 passed（本轮） | 回归基线；**不能算 Stage4 证据** |
| 新增 Dart 机制测试 | `test/pets/overlay/clip_*_test.dart`、`overlay_clip_runtime_test.dart`、`run_generation_test.dart` | 不存在 | S3/S4/S5/S9 |
| Dart MethodChannel 测试 | `overlay_channel_test.dart` + fake native | 17 例现行 status/action；无 onClipDone/requestClip | S4/S8/S10 |
| Kotlin 单元测试 | `app/android/app/src/test/kotlin/.../pet/` | 26 类 283 tests（本轮） | 回归基线；新增 broker/sender/status 测试 |
| 跨端集成测试 | Dart fake 全链路 + Android instrumentation | 无 pet instrumentation；`androidTest` 仅 3 个 phone/shell 文件 | S10（按现有 `android.test` 风格，不新增依赖） |
| 真机验收 | 手动 + adb logcat/录屏 | `adb devices` 空；未执行 | S11 |
| CI 自动化 | `.github/workflows/android.yml` | push 仅 `main`/`ui-chuan-shui`/tags；pet 门禁 249-266 无 instrumentation；本分支不自动跑 | **不改 CI（冻结）**；最终报告不得写成 CI 通过 |

### 12.2 测试矩阵（覆盖任务书 24 项 + 扩展）

> 列含义：**前置**=初始状态；**触发**=动作；**预期事件**=跨端 Channel/诊断；**预期状态**=状态变化（含负例无副作用）；**失败诊断**=失败时必留证据；**层**=JVM/Dart/FakeChannel/Instr/Device。

| ID | 场景 | 前置 | 触发 | 预期事件 | 预期状态变化 | 失败诊断 / 层 |
|---|---|---|---|---|---|---|
| T01 | 单次 Tap 自然结束 | overlay SHOWN，pack 载入，Dart runtime active，gen=g，token=t | 悬浮窗单次 tap（onPoke） | requestClip→grant→播放末帧 show 成功→`onClipDone {t,g,natural}` 恰好一次 | Native 回 base；Dart 清 active/cancel timer；`PetState` 不变；无重复 | 断言 token/gen/reason/计数=1；Dart+JVM+Device |
| T02 | 快速连续点击 | T01 基础 | 50–100ms 内连续两次 tap | 第 2 次 requestClip 作废第 1 pending/清旧 active；第 2 grant 新 token；第 1 无 CANCELLED（替换静默）；迟到旧事件被 token 拒绝 | 仅新 active；旧 timer 取消；最终 natural 对应新 token；无旧事件清空 | 记录两次 requestId/token 与事件计数；Dart+Device |
| T03 | 多次 reaction 替换 | active token t1 | tap→tap→drag 打断等连续替换 | 每次 tap 新 token；drag 不请求身份；drag 打断当前 tap 仅产生该 tap 的 cancelled | 旧 active 失效；无重复/错配；drag 无 timeout/event | Dart+Native JVM+Device |
| T04 | Drag loop | SHOWN，无 active | onDragStart（无旧 reaction） | 无 requestClip、无 onClipDone；drag 为 tokenless loop | Dart lane 保持 Idle；无 timer；Native 循环姿态 | 断言 requestClip 调用 0、event 0；JVM+Device |
| T05 | Drag 正常结束 | drag active tokenless | onDragEnd | 无 onClipDone（drag tokenless）；窗口落位 | 无 Dart active/无事件；无残留 timer | JVM+Device |
| T06 | Drag 中途取消（含打断 tap） | tap tokenized active，随后 drag | onDragStart | 若先 tap active：`onClipDone {tapToken,g,cancelled}` 一次；drag 自身无事件；onDragCancel 无重复 | Dart 清 tap active；drag 无 active；无重复 cancelled | 断言 cancelled 计数=1；JVM+Device |
| T07 | 旧事件晚于新事件 | 新 active token t2/gen g2；旧 t1/g1 事件 | 注入迟到的旧 natural/cancelled | Dart 解析成功但 gen/token 不匹配丢弃；平台回 success | 新 active/timer 不变；无副作用 | 断言 active 仍 t2；Dart |
| T08 | 重复结束事件 | active t1，natural 先到 | 同事件再发一次 | 第 1 次清 active；第 2 次无 active 幂等 no-op；均 success | 仅一次清理；无第二次副作用 | 断言清理次数/诊断；Dart |
| T09 | generation 变化 | authority 观察 run1（gen=2）→新 run2（gen=3） | 新 tap 请求 | 新 grant 用 gen=3；旧 gen=2 事件迟到被拒 | 旧 active 已被请求替换；新 active gen=3 | Dart单位+Device |
| T10 | 无间隙重试 | 同会话 running 无 false→true 边 | 连续两次 run 观察/请求 | authority gen **不增**（R04 限制）；新 tap 仍得新 token（同 gen） | 旧事件由 token 过滤；不宣称 gen 已变 | 显式断言 gen 不变；Dart |
| T11 | 快照重建 | host 重连/`listSessions` 返回 running 会话 | 构造 `_running` 快照重建 | 若 `since/updatedAt` 变化→key 变→gen++（保守拒绝旧事件）；若相同→不增；测试锁定两条 | 无旧 clip 误匹配；authority 稳定/按规则 | Dart |
| T12 | still 冻结与恢复 | active t1，status 上报 `clipClockRunning=false`（still） | 推进 fake clock 超过 budget 后再恢复 true | 暂停期间不触发 `expireLocally`；恢复后按剩余 running 时间计时；natural 到达可接受 | active 保持 paused；无误清/无 Channel 出站 | 断言 clock 消费量；Dart+Device |
| T13 | reduceMotion | `PetState.reduceMotion=true` → Native `animationsOn=false` | 触发 tap 或 active 中切换 reduceMotion | grant 后 `clipClockRunning=false`，无 natural 直到恢复；Dart 预算暂停 | 无提前 TIMEOUT；恢复后继续 | status 字段/事件；Dart+Device |
| T14 | 系统动画关闭 | `ValueAnimator.areAnimatorsEnabled=false`（adb scale 0） | 同 T13 | Native still 冻结/首帧；status `clipClockRunning=false`；Dart 暂停 | 无提前清；恢复后自然结束 | adb settings/设备日志；Device+JVM(still) |
| T15 | HIDDEN / PAUSED / SHOWN | active t1；分别验证三态 | app 前台/息屏/回 SHOWN | HIDDEN→removeWindows 静默丢弃（无 CANCELLED）+ status `windowAttached=false` → Dart 清 active；PAUSED→保留窗口/active、clock=false 暂停不清理；SHOWN→恢复 | Dart active 仅在 HIDDEN/销毁清；PAUSED 保持；无错误事件 | status/active 断言；Device+JVM Policy |
| T16 | Engine detach | 旧 engine attached，active t1 | detach 后新 engine attach | detach 先 handler null/forwarder null/detachProducer→removeWindows 丢弃 clip，无事件；旧 producer 不可发；新 engine 新 token | 旧 active 由 dispose/新 runtime 清；旧事件不能落入新 engine | 双 Engine instrumentation/JVM producer；Device |
| T17 | Window 销毁和重建 | active t1/窗口 | 权限撤销/恢复、包重载、窗口 remove/attach | removeWindows 丢 `ClipEnd`、`clips.reset`；无事件；Dart 经 status windowAttached 清 old active；新窗口新请求新 token | 旧事件不可能污染新窗口；无旧 token 复用 | status/窗口 ticket/日志；Device+JVM |
| T18 | Channel handler 未注册 | Dart 未 `_listen`/handler null | Native 调 `requestClip`/本应 `onClipDone` | requestClip→notImplemented→Native 立即 tokenless；若 onClipDone→NOT_IMPLEMENTED 诊断；不崩 | 无 Dart active、无异常；Native 回旧行为 | FakeChannel/raw messenger；Dart+JVM |
| T19 | Dart 返回异常 | handler 抛异常 | Native 发 requestClip 或 Dart 返回 error envelope | requestClip error→Native 立即 tokenless；onClipDone error→`ERROR_ENVELOPE` 诊断、不重试 | 无 tokenized 事件/无崩溃；Dart 不改变状态 | FakeChannel；Dart+JVM |
| T20 | Native 发送失败 | channel 不可用/抛异常 | 触发 tokenized 自然结束发送 | `ClipChannelOutcome.ERROR_ENVELOPE`/`clip_done_channel_failed` 诊断；不重播/不二次 NATURAL | Native player 已清；Dart 无事件、靠预算超时清 active | 假 Messenger 抛异常；JVM+Dart |
| T21 | Provider 重建 | runtime root + Bridge 挂载 | 重建 Widget/Bridge（root 不销毁） | runtime 与 token 序号/authority 保留；无重复订阅/timer；不重复保活 | active 不丢；新订阅单一；旧事件仍匹配 | widget test；Dart |
| T22 | Controller dispose | active t1/timer | dispose runtime 或 bridge 卸载 | 取消 timer/订阅；清 active；注销 request handler；迟到事件无状态变化 | 无 timer/subscription 泄漏；后续 requestClip→reject/tokenless | fake clock 队列检查；Dart |
| T23 | 资源切换、宠物删除、重新加载 | active t1，pack A | 切 pack B/删除为 none/reloadPack | Native remove/ reload 丢 clip 无事件；Dart packId 变化/status 清 old active；新请求新 token/新预算；旧事件被拒 | 无旧 active 残留；新 pack 正常授权；旧 token 不匹配 | Dart+JVM+Device |
| T24 | 旧版本兼容 | 新 Native+旧 Dart；旧 Native+新 Dart；旧包 | 触发 tap | 新+旧：requestClip 无合法 grant→tokenless，无 onClipDone；旧+新：不调用 requestClip，无 active；旧包旧时序不变 | 无崩溃/无假 SENT/无新 timer；旧测试全通过 | 模拟旧后端；Dart+JVM+Device |
| T25 | requestClip 超时/迟到 reply | 新 Native，Dart 挂起 >150ms | tap | 150ms 后 Native tokenless 播放；迟到 grant 被 requestId 丢弃、不启动新 tokenized | 无 active 或 Dart 随后拒绝；无重复播放 | broker fake clock；JVM |
| T26 | 重复 grant/invalid grant | Dart 返回空白 token/gen 0/负/非整数/null | tap | broker 视为拒绝→tokenless，诊断 `clip_grant_invalid`；不抛 | 无 ActiveClip/onClipDone | JVM |
| T27 | 长暂停/stale status | active，PAUSED 超长或 status 流中断 | fake clock 推 1h 后恢复/中断 | 暂停期间不超时；status stale 看门狗重拉 status；仍不可用则清 active 诊断 | 无悬挂 timer；恢复按 remaining 或安全清理 | Dart fake clock；Dart+Device |
| T28 | Channel 未知方法/actions 隔离 | 现有 actions 已注册 | 发送 `onClipDone`/`requestClip` | 不进入 `PetOverlayActions.handle`（调用计数 0）；既有 status/actions 测试不变 | 现有协议行为不变 | Dart Channel tests |
| T29 | 双 Engine producer 门控 | Engine A attach → Engine B attach | A 旧转发尝试 / B 正常调用 | A 失败（`ownsProducer false`/forwarder null）；B 成功；无旧事件 | 新 Engine 正常授权/事件 | Instrumentation/JVM |
| T30 | 请求期间窗口失效 | pending requestId 未回复 | removeWindows/权限撤销后 Dart 回复 | broker.reset 已清 pending；late reply 忽略、不播动画、不回退 | 无新 reaction/事件 | JVM fake clock |
| T31 | 真实设备综合回归 | 完整 APK | 按 S11 设备清单执行 | 设备 logcat 无重复/错配；X9/X10 等实际观测 | 全部设备项有录屏/logcat | Device；未执行必须标未完成 |
| T32 | 包/测试/CI 完整性 | 所有提交 | `git status`/diff/依赖检查 | 冻结 diff 仅批准文件；无新增依赖/CI 改动；测试命令全绿 | worktree clean；提交独立 | 命令输出归档 |

### 12.3 测试命令

```bash
# Kotlin pet（基线 26 类 283 tests；S6 起含新增）
cd /workspace/repo/app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"

# Dart pet 全量（基线 442；S3 起含新增）
cd /workspace/repo/app && DSH_TEST_FONT_DIR=/usr/share/fonts/opentype/noto flutter test test/pets

# 桌宠范围 analyze（CI 同款）
cd /workspace/repo/app && flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets

# 定向（示例）
cd /workspace/repo/app && flutter test test/pets/overlay/clip_done_test.dart test/pets/overlay/overlay_channel_test.dart
cd /workspace/repo/app && flutter test test/pets/overlay/overlay_clip_runtime_test.dart

# Android instrumentation（有设备时；无设备必须记录未执行；任务名以实际 gradle tasks 为准）
cd /workspace/repo/app/android && ./gradlew connectedX64DebugAndroidTest

# 设备日志/验证
adb logcat -s DshPet
```

---

## 13. 风险登记表（长期 + 原有风险复核）

> 原有风险：R04（同会话无间隙重试）在有权 attemptId 前仍存在，降级由 `clipToken` 兜底；R28–R34 原生风险沿用 R6 状态；R31 E3-Dart 未闭环在本方案实施并通过验收前保持未解除。以下为 Rev.3 新增/复核长期风险。

| 编号 | 风险 | 严重程度 | 触发条件 | 影响 | 预防措施 | 检测方法 | 回滚策略 | 阶段/责任方 |
|---|---|---|---|---|---|---|---|---|
| R35 | 多个 Native reaction 竞争/快速点击 | 中 | 快速 tap、tap 中 drag、替换 | 旧事件清掉新 clip；token 错配 | Native 替换静默 + Dart 在 requestClip 先清旧 active；broker 作废旧 pending；gen→token 双匹配 | T02/T03/T26；Dart/JVM/Device | 回退 S6/S5；fallback tokenless | S6/S7；Native+Dart |
| R36 | 多宠物实例/多 Overlay surface | 高（未来） | 同时多宠物/多悬浮窗 | 单一 `activeOverlayClip` 冲突；token/预算串扰 | 当前基线单 overlay，`OverlayClipRuntime` 明确单 lane；未来需按 surface key 扩展且新协议审核；禁止假装支持多实例 | 代码审查/需求评审 | 禁用多实例路径；回退 | 架构/产品（未阻塞当前） |
| R37 | 多 Host/多 session 目标切换 | 中 | 切换 target/多 run 并发 | 旧 generation 污染/过早失效 | Authority 只跟随 `PetState.target` 的 `RunInstanceKey`；target 变化自增；token 兜底 | T09/T10/T11；Dart | 回退 S3 | S3；Dart |
| R38 | 多个 Engine / Engine 重连 | 高 | Engine attach/detach、双 Engine | 旧 Engine 回调污染新宿主；旧 token 碰撞 | Plugin detach 顺序 + `clipForwarder=null` + producer gate + `removeWindows` 清 player/clip；runtime dispose；token runtime 前缀 | T16/T29；JVM+Instrumentation+Device | 回退 S6/S7；新 Engine tokenless | S6/S7/S10；Native |
| R39 | Flutter 页面切换/Bridge 卸载 | 中 | 路由切换、home shell 生命周期、Web 模式切换 | runtime 被销毁/重建，active 丢失或重复订阅 | root provider + Bridge watch；不随 Widget rebuild 销毁；单订阅；token runtime 实例前缀防旧事件碰撞 | T21/T22；widget test | 回退 S5 | S5；Dart |
| R40 | 系统进程回收/Overlay Service 重启 | 高 | 低内存/省电杀进程 | Dart active 丢失、Native 旧 clip 状态丢失；无事件 | 双方同进程重启从 1 开始；Native 不清旧则启动 eval/remove；Dart 仅本地 timeout/status 清理；不假设 CANCELLED | T17/T27；Device 低内存模拟/杀进程 | 重启后 tokenless 重建；回退 | S7/S11；Android/Dart |
| R41 | Overlay 权限变化 | 中 | 撤销/恢复悬浮窗权限 | HIDDEN/removeWindows 静默丢弃 clip | `status.windowAttached`/`showing` 变化 → Dart 清 active；`evaluate` HIDDEN 丢 clip；无 CANCELLED 假设 | T15/T17；Device | 恢复后重新请求 grant | S7/S11；Native |
| R42 | 动画资源更新/包替换/删除 | 中 | reloadPack、切包、删除宠物 | 旧 clip 对应的 sheet/动画失效；Dart 预算/时长失配 | 请求携带 animation/durationMs；pack 变化时 broker.reset + Dart 清 active；重载后新请求新 token；旧事件 token 不匹配 | T23；Dart/JVM/Device | 切回旧包/重载；回退 S6 | S6/S7/S9；Native+Dart |
| R43 | Channel 中断/发送失败/应答丢失 | 高 | engine 未 attach、channel exception、handler 挂起 | 无事件、悬空 active、tokenless 延迟 | grant-before-play；requestClip 150ms 超时/异常 fallback；onClipDone 发送失败仅诊断；Dart budget 超时清 lane | T18/T19/T20/T25/T27；FakeChannel+Device | 回退 S6；tokenless | S4/S6/S9；双方 |
| R44 | 事件丢失/重复/乱序 | 中 | 主线程延迟、重放、旧回调 | active 残留或重复清理 | gen 优先/token 次之；无 active 幂等；仅 runner 单线程；超时兜底 | T07/T08/T19；Dart | 回退 S5/S9 | S5/S9；Dart |
| R45 | 长时间暂停/屏幕关闭/Doze | 中 | PAUSED/息屏/省电 | wall timeout 误清 active；或 active 永久挂起 | `clipClockRunning` 活动预算暂停；HIDDEN 清理；status stale watchdog；长暂停不消耗预算 | T12/T15/T27；Dart+Device | 回退 S8/S9；fallback | S8/S9；Native+Dart |
| R46 | Timer/订阅泄漏 | 中 | 替换/暂停/dispose/Provider 重建 | 旧回调清掉新 clip、内存/资源泄漏 | 单 timer + serial/身份校验；每次替换/dispose cancel；root runtime 单订阅；测试 fake clock 队列 | T21/T22/T27；Dart | 回退 S5/S9 | S5/S9；Dart |
| R47 | 状态恢复/重启旧 clip | 中 | 进程/Engine 重启、Provider 重建 | 旧事件污染新状态；token 复用 | 同进程重启双清；token 含 runtime 实例前缀；authority 重置；Native detach 清 clips；旧事件 token/gen 不匹配 | T16/T17/T21；JVM+Device | 重启重新授权；回退 | S3/S5/S7；双方 |
| R48 | 旧版本混用/旧 Dart 假 SENT | 中 | 新 Native + 旧 Dart 或旧 Native + 新 Dart | 误报消费成功/无事件/旧行为变化 | 成套 APK 升级；无 grant 不起 tokenized；旧 Dart requestClip→null→tokenless；旧 Native 不发请求；无版本握手但 fallback 兼容 | T24/T28；FakeChannel+Device | 回退版本；保持 tokenless | S2/S4/S6；发布 |
| R49 | 新增 reaction 类型扩展成本 | 低 | 未来 tickle/annoyed 等 | 每类需加 kind/duration/loop 策略；遗漏导致 fallback 或 miss timeout | 协议 kind/animation/durationMs 通用；请求只对 one-shot；新增类型需补测试矩阵与 pack 数据；禁止 Native 自行造身份 | 扩展评审/测试 | 新增类型回退 tokenless | 架构；未来 |
| R50 | still/暂停信号不完整残留 | 中 | 系统 animator scale 变化、透明/遮挡、companion 切换 | 短暂误判 clock；预算早/晚清 | 新增 `clipClockRunning` 综合信号 + publish 触发 + 轮询 2s；status stale 看门狗；只清 lane 无业务副作用 | T13/T14/T15/T27；Device | 回退 S8；wall fallback | S8/S9；Native+Dart |
| R51 | requestClip 往返延迟导致 tap 迟滞 | 中 | Flutter 主线程繁忙/低端机 | 点击反馈延迟/失败回退 | 同进程通道快路径；150ms fallback；设备测量 p50/p95；测量超限则回 S2 评估预取/宽容差（不在实现中擅改） | S6/S11 延迟日志/录屏；Device | 回退 tokenless；不改冻结架构 | S6/S11；Native+Dart+QA |
| R52 | 上游无 attemptId（R04 残留） | 高 | 同会话无间隙重试 | generation 不变；旧/新执行视觉可能混用 | token 保片段；authority 明确降级；不伪造时间戳/随机；记录 R04 | T10；Dart | 文档/验收不宣称解决 | 上游 Host 协议（未来）；产品接受或立项 |

---

## 14. 阶段门禁

| 门禁 | 通过条件 | 阻塞阶段 | 未通过处理 |
|---|---|---|---|
| **G0 — 基线与审计一致** | S1 核对 HEAD/status/remote/冻结全部匹配 | 全部 | 停止并报告差异，不切换/不修改历史 |
| **G1 — Rev.3 与解冻批准** | 人工/ChatGPT 批准 Rev.3 + U1 + U2 + U3（U4 可选）；确认协议字段（requestClip/onClipDone 三键/clipClockRunning） | S3–S14 | 不进入编码；若拒绝 U1 → 无法闭环，保持 Stage4 挂起 |
| **G2 — Dart 身份/Channel/Runtime 机制通过** | S3–S5 单测/全量 442/analyze 全绿；PetState/Mood/Signals 0 diff | S6 | 修复或回滚对应阶段 |
| **G3 — Native 生产入口与生命周期通过** | S6–S7 Kotlin 283+新增全绿；旧 N tests 全绿；无冻结越界；fallback 测试通过 | S8–S14 | 回退 S6/S7；若需改 OverlayPolicy/Service → 停下申请 |
| **G4 — still/clock 同步与超时闭环** | S8–S9 暂停/恢复/超时/异常测试全绿；无 600ms；无 Channel 出站；无泄漏 | S10 | 回退 S8/S9；重新评审时钟策略 |
| **G5 — 跨端自动化通过** | S10 Dart/Kotlin/Instrumentation（设备可用则跑，无设备标注）通过 | S11 | 修复或标注未执行 |
| **G6 — 真机验收通过** | S11 设备矩阵全部有 logcat/录屏证据；无重复/错配/永久卡死 | S12/S13/S14 | 修复回 S6–S9；未通过不得宣称通过 |
| **G7 — 回归/文档/交付** | S12 全量回归+冻结 diff+clean；S13 文档一致；S14 提交链完整 | 最终交付 | 不交付通过结论 |
| **G8 — 最终状态口径** | 只有 G0–G7 全满足才可称「E3-Dart 阶段 4 通过」；否则「有条件通过/未通过」；E3 全链路仅在 X9–X12+设备全通过后才可称闭环 | 结项 | 保留未解决项，不夸大 |

---

## 15. 回滚策略

1. **阶段独立提交：** S3–S13 每阶段一个独立提交；按 `git revert <sha>` 回退，不改历史、不 reset/rebase。
2. **Native 回退安全：** 若只回退 Dart 运行时，新 Native 调 `requestClip` 无合法 grant → 自动 tokenless，旧行为保持；若只回退 Native，旧 Native 不调 `requestClip`，新 Dart 无 active、无事件，旧行为保持。协议天然降级，允许分阶段回退。
3. **协议字段新增向后兼容：** `status.clipClockRunning` 为新增可选；`requestClip` 为新方法；`onClipDone` 三键不变；回退旧版不会被新字段破坏（旧 Dart 忽略未知 status 字段；旧 Java/Kotlin map 多余字段忽略）。
4. **缺陷修复：** S10/S11 发现缺陷回到对应阶段单独修复提交，不在测试/文档阶段混入生产修改；失败提交不得保留。
5. **回滚触发条件：** 冻结越界、旧回归失败、协议不一致、无设备项被虚报、出现不可接受延迟/崩溃 → 立即停止并回退相关阶段。
6. **不推送/不合并：** 所有回滚仅本地提交操作；最终交付由人工决定是否推送。

---

## 16. 最终验收标准

只有全部满足才可将 **E3 Dart 阶段 4** 标为**通过**：

1. **G0–G7 全部通过**；B1–B8 裁决按 Rev.3 实施且无偏离（偏离须重新审计）。
2. **协议：** `onClipDone` 仍严格三键（token 非空白/原值、generation 严格正整数、reason natural|cancelled）；`requestClip`/grant 校验严格；`status.clipClockRunning` 语义与暂停/恢复一致；无第二 Channel、无 TIMEOUT 事件、无 `presentationRevision`、无 `reactionToken`。
3. **身份：** Dart 独占创建；`RunGenerationAuthority` 初值 1、首 run→2、变化自增、无 run 保持 ≥1、无随机/时间戳/FNV、溢出 fail-closed；token 不跨 runtime 碰撞；`PetRun.since`/快照/无间隙限制测试锁定。
4. **所有权：** `OverlayClipRuntime` 持有唯一 active overlay clip 并消费 natural/cancelled/timeout/status；`PetStage`/`PetState`/Mood/Signals 未被修改；`PetStage` 行为无回归；无“无消费者 Controller”假接入。
5. **生命周期：** PAUSED/still 暂停预算不误清；HIDDEN/removeWindows/detach/权限/包切换静默清理且旧事件不污染；Engine detach/attach 双端清理；无 CANCELLED 假设；无 timer/subscription 泄漏。
6. **测试：** 新增 Dart/Kotlin/Channel 测试全绿（含 §12 矩阵全部适用项）；Dart 全量 442+新增通过；Kotlin 283+新增通过；`flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets` **0 errors / 0 warnings**（infos 如实记录，不掩盖新增）；旧测试不跳过不删除。
7. **设备：** S11 设备矩阵（tap natural、快速点击、drag、cancel、暂停/reduceMotion/系统动画关闭/HIDDEN-PAUSED-SHOWN、权限/包切换、窗口重建、重复/旧事件、延迟测量）均有真机 logcat/录屏证据；**任何设备项未执行/未通过不得写通过**。
8. **兼容：** 旧 Native+新 Dart、新 Native+旧 Dart、旧包、tokenless 行为全回归不变；无假 SENT 新路径；成套 APK 升级语义测试通过。
9. **范围：** 仅 U1/U2/U3（及可选 U4）批准文件发生变化；所有冻结文件 diff 为空；工作区 clean；每阶段独立提交、父链清晰；无 push/merge；未启动 Phase 0/1。
10. **文档：** 三份主文档与代码/测试/风险一致；B8 历史冲突已标记/更新；报告给出实际命令、退出码、测试数量、设备证据与未完成项。

**状态口径：**
- E3 Native 阶段 1–3：有条件通过（沿用 R6 设备级/Plugin 集成与真实手势待补证；本方案 S10/S11 可补其中部分，但需按证据更新）。
- E3 Dart 阶段 4：**未实施**；只有 G0–G7 全通过后改为「通过」；否则保持「挂起/有条件通过/未通过」。
- E3 全链路：未完成/未闭环；X9–X12 需真实跨端+设备证据，仅 JVM/Dart fake 不能关闭。
- Phase 0 / Phase 1 Renderer：门禁不变；本轮方案不解除。
- 远端：未推送。

---

## 17. 尚未解决的问题与明确责任方

| # | 问题 | 当前状态 | 影响 | 责任方 / 决策路径 |
|---|---|---|---|---|
| O1 | 上游无可靠 `attemptId`（R04）：同会话无间隙重试 generation 不变 | 已知限制，需上游协议变更 | 极端快速重试可能同 gen；由 clipToken 兜底；不宣称彻底解决 | **Host/Session 协议所有者**（未来单独立项，改冻结业务协议需审批）；本方案不伪造 |
| O2 | WebView Companion surface 未接入 E3 身份 | 明确 out of scope | 该 surface 仍无 clipToken/onClipDone；不阻塞 Native sprite 路径 | **iOS/Web Companion 负责人**（未来独立协议设计，不在本轮） |
| O3 | Phase 1 Renderer / 统一 visual presentation | 冻结，本方案不引入 PetPresentationController/PetPresentation | 未来若需统一两个 surface 的视觉呈现，需要新设计 | **Phase 1 架构负责人**（解冻后单独立项） |
| O4 | 真机设备与 CI 自动化缺口 | `adb devices` 空；CI 不触发本分支/无 instrumented job | S11 与部分 S10 无法本环境执行；不能写 CI 通过 | **QA/发布负责人**（提供设备、审批 CI 解冻）；当前报告如实标未执行 |
| O5 | U1/U2/U3 解冻批准 | 待批准 | 未批则方案不能实施 | **架构审批人/ChatGPT**；本报告等待人工审阅 |
| O6 | `requestClip` 往返延迟阈值（p95）未在真机测得 | 待 S11 测量 | 若 p95 过高影响点击手感；150ms 为失败回退上限 | **S11 Native+Dart+QA**；超阈值需回 S2 重新评估（不得擅改架构） |
| O7 | 多宠物/多 Overlay 实例 | 当前单悬浮窗，未支持 | 若产品扩展多实例，单 lane 不适用 | **产品/架构负责人**（需 surface-key 化与新协议评审） |
| O8 | `pet_visual.dart:7` 过时注释与历史文档 | 已识别，未改（只读） | 仅文档准确性；不阻塞代码 | **U4/U3 批准人**；S13 处理 |
| O9 | Android instrumentation 测试依赖/风格 | 现有 `android.test` 风格、无新依赖；无 pet 设备测试 | S10 instrumentation 若无设备则只能编译/标注未执行 | **Android 构建负责人 + QA**；禁新增依赖除非批准 |
| O10 | 进程/Overlay Service 被系统回收后的跨端状态恢复 | 依赖 Native 重初始化/无重放与 Dart 新 runtime | 极端场景可能仅能靠 timeout/status 清理 | **Android 平台负责人**（S7/S11 验证并登记风险 R40） |

---

## 附录 A：Rev.1 / Rev.2 → Rev.3 差异摘要

- Rev.1：指出 Stage4 未实现、B1–B3 阻塞、600ms 不成立、建议测试矩阵；未给统一架构。
- Rev.2：纠正 ahead/behind 为 ahead 10/behind 0；给出 B1 仅机制层、B2 无合法消费者架构阻塞、B3-A `RunGenerationAuthority`、固定 wall timeout `duration+2000+500`、D0–D6。
- Rev.3 变更：
  1. **B1 定案**为 `requestClip` 请求-授权 + tokenless 原子回退（需要 U1 解冻 Native），不再把“机制层”当最终答案；
  2. **B2 定案**为独立的 `OverlayClipRuntime`（只负责 Native overlay 生命周期），PetStage 明确不接入，不需要历史 `PetPresentationController`/Adapter；
  3. **B3 定案**为组合身份（RunInstanceKey + RunGenerationAuthority），明确无 run/溢出/快照/无间隙语义；
  4. **B4 定案**为 `clipClockRunning` 驱动的活动播放时间预算，解决 PAUSED/still 误清问题，不再用固定 wall timeout 作为唯一判据；
  5. **B5/B6** 给出完整退出路径表、应答表、能力协商裁决（成套 APK + fallback，无握手）与 `ClipChannelOutcome` 命名建议；
  6. **B7/B8** 给出 24+ 测试矩阵（含前置/触发/事件/状态/诊断）、设备验收与历史文档冲突清单；
  7. **总方案**由 D0–D6 扩为 S1–S14 全周期阶段，含每阶段允许/禁止文件、步骤、命令、通过条件、失败处理、回滚、提交边界与阶段门禁；明确 U1–U4 解冻申请。

## 附录 B：证据包 SHA-256

见 `/workspace/e3-dart-stage4-rev3-evidence/SHA256SUMS.txt`（与本报告一同交付；报告本身 SHA-256 在 `REPORT_SHA256.txt`）。本轮未执行设备测试、未改仓库、未提交/推送。
