# E3 Dart 阶段 4 全周期实施前审计报告（Rev.2 · 复核与总方案修订）

**日期：** 2026-12-14
**性质：** 只读复核与方案修订；未修改任何代码、测试或文档，未创建/移动分支，未提交、未推送、未合并、未发布，未启动 Phase 0/1
**仓库：** `/workspace/repo`
**分支：** `feat/pet-integration-prep`
**审计 HEAD：** `cea558f3d535c6cc0acec1d42f69675fd4e1ee2e`
**本地基线链：** `cd9ef203` → E3-Native 4 提交 → `eb2a10b8` → R1–R6 → `cea558f3`
**远端：** `origin/feat/pet-integration-prep = cd9ef203a178c006cc707e3c32551c0d331d6726`（不含 E3 4 提交，也不含 R1–R6）
**关系：** 本地 **ahead 10 / behind 0**（方向与命令见 §1.2，修正 v1 的歧义表述）
**结论：** **Dart 阶段 4 尚未实施。** B1（Native 无生产 tokenized 事件源）、B2（Dart 无合法视觉消费者）、B3（runGeneration 无权威来源）在本轮冻结条件下均为**阶段门禁**；未获独立批准前不得交给编码 AI 开工。若三项门禁不解除，阶段 4 最多只能交付 D1–D3 的纯 Dart 机制层与测试，**不得宣称接入完成或 E3 全链路闭环**。

**本报告取代：** `/workspace/E3_DART_STAGE4_PREAUDIT_REPORT.md`（v1）。v1 的现状调查与测试盘点仍可作为背景，但凡与本文冲突处以本文为准。

## 交付物对照

| 任务书要求 | 本文位置 | 原始证据 |
|---|---|---|
| 1. 修订后的完整审计报告 | 全文 | `e3-dart-stage4-recheck-evidence.zip` |
| 2. 基线与提交链证据 | §1 | `baseline-and-ahead-behind.txt`、`command-results.txt` |
| 3. B1–B3 决策表 | §4 | `b1-production-reactions.txt`、`b2-dart-display-ownership.txt`、`b3-run-generation.txt` |
| 4. Channel 应答语义表 | §3.2 | `channel-semantics-source.txt` |
| 5. 修订后的状态机和 TIMEOUT 方案 | §5 | `native-timeout-facts.txt` |
| 6. 完整 Stage 4 实施总方案 | §9 | — |
| 7. 风险与冻结范围核对表 | §8、§10 | `frozen-diff-vs-eb2a10b.txt`、`git-status.txt` |

---

## 0. 相对 v1 的修订摘要

1. **基线口径修正：** `git rev-list --left-right --count origin/feat/pet-integration-prep...HEAD` 输出 `0	10`，含义是「origin 独有 0、HEAD 独有 10」，即**本地领先远端 10 个提交、落后 0 个**；v1 只写 `0 10` 未说明左右方向，现补全命令参数顺序与 `git status -sb` 的 `[ahead 10]` 佐证（§1.2）。
2. **B1 定论：** Native 全部生产 reaction 均为 tokenless（`onPoke` tap、`onDragStart` drag）；`PetPush`/`PetOverlayPlugin`/Dart 推送均无 clip 字段或 react 命令。Dart 即使生成 token/generation 也没有路径送达 Native。**在 Native 保持冻结的前提下，阶段 4 无法真实产生 `onClipDone` 端到端事件**，X9/X10 无法执行（§4.1）。
3. **B2 定论：** 当前 Dart 不存在 clip visual lane 状态对象、无持有 Provider/Controller、无真实 UI 或 Native 消费方；`PetStage` 只消费 `PetState` 与自身 `_reaction`，`PetVisual` 无渲染消费者。**B2 是架构阻塞**，不得新建无消费者的 Controller 后宣称接入完成（§4.2）。
4. **B3 定论：** `PetRun.since` 是业务运行实例「最近一次开始时间」，既不是 generation 计数器，也不是 clip 实例；无运行任务时不存在。历史 `22e85e6f` 的 FNV-1a 64 有符号哈希可能 ≤0、无 run 返回 0、含 600 ms timer 与 `presentationRevision`，均与当前协议/冻结边界冲突（§4.3）。
5. **Channel 语义定稿：** 合法事件（含过期/重复/无 active）返回 success；格式错误与未知 reason 抛 `PlatformException` 走 error；无 handler 走 notImplemented。`SENT` 只代表平台 success envelope，不代表消费（§3.2）。
6. **TIMEOUT 修订：** 废弃 600 ms；以 `PetAnimation.durationMs` 为基，加上 Native pending 20 次总尝试窗口（20×100 ms）与调度余量；loop 永不超时；TIMEOUT 只清 Dart 视觉 lane、绝不发 MethodChannel；暂停策略与 still 残留缺口显式说明（§5.2）。
7. **总方案重写：** D0–D6 重新定义，B1/B2/B3 为阶段门禁；B1/B2 未批时 D4/D5 不得开工，B3 未批时 D2b 不得开工；所有阶段给出修改范围、禁止范围、测试、验收、提交边界、回滚和「可证明/需设备」区分（§9）。

---

## 1. 基线与提交链复核（交付 2）

### 1.1 原始命令与输出

```text
$ cd /workspace/repo
$ git rev-parse --abbrev-ref HEAD
feat/pet-integration-prep
EXIT=0

$ git rev-parse HEAD
cea558f3d535c6cc0acec1d42f69675fd4e1ee2e
EXIT=0

$ git rev-parse HEAD^{tree}
e62ada1125f51c3977a11477a8e8f9827a0c4e83

$ git rev-parse origin/feat/pet-integration-prep
cd9ef203a178c006cc707e3c32551c0d331d6726
EXIT=0

$ git rev-parse origin/feat/pet-integration-prep^{tree}
8ea94d9fdb846552f5ba2cdb41f8edd58db3b7f8

$ git status --porcelain
(空)
EXIT=0

$ git status -sb
## feat/pet-integration-prep...origin/feat/pet-integration-prep [ahead 10]
EXIT=0

$ git branch -vv | grep '^\*'
* feat/pet-integration-prep cea558f3 [origin/feat/pet-integration-prep: ahead 10] docs(pets): E3 收尾 R6 同步 guard/重试/验收状态与风险登记
EXIT=0

$ git rev-list --left-right --count origin/feat/pet-integration-prep...HEAD
0	10
EXIT=0

$ git rev-list --left-right --count HEAD...origin/feat/pet-integration-prep
10	0
EXIT=0

$ timeout 40 git ls-remote origin refs/heads/feat/pet-integration-prep
cd9ef203a178c006cc707e3c32551c0d331d6726	refs/heads/feat/pet-integration-prep
EXIT=0

$ git rev-list --count eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5..HEAD
6
```

### 1.2 AHEAD/BEHIND 方向修正

`git rev-list --left-right --count <left>...<right>` 的三点语法输出两列：

```text
<left 独有提交数>\t<right 独有提交数>
```

| 命令 | left | right | 输出 | 真实含义 |
|---|---|---|---|---|
| `git rev-list --left-right --count origin/feat/pet-integration-prep...HEAD` | origin | HEAD | `0	10` | origin 独有 0；HEAD 独有 10 → **本地 ahead 10，behind 0** |
| `git rev-list --left-right --count HEAD...origin/feat/pet-integration-prep` | HEAD | origin | `10	0` | HEAD 独有 10；origin 独有 0 → 同一含义 |

辅助证据：`git status -sb` 直接显示 `[ahead 10]`；`git branch -vv` 显示 `[origin/feat/pet-integration-prep: ahead 10]`。
**结论：** 不能写成“落后 10 个提交”；正确表述是**本地比远端多 10 个提交（4 个 E3-Native + 6 个 R1–R6），远端没有这 10 个提交**。

### 1.3 真实父子链（逐提交核验）

```text
$ git log --format='%H %P %s' -12
cea558f3d535c6cc0acec1d42f69675fd4e1ee2e d8bd9f84fdf9274db5d3e7eb36dd9ce5aae05a62 docs(pets): E3 收尾 R6 同步 guard/重试/验收状态与风险登记
d8bd9f84fdf9274db5d3e7eb36dd9ce5aae05a62 650cfe695f42890909ec9bf823c76521803a2536 test(pet): E3 收尾 R5 锁定拖拽取消顺序与窗口销毁行为
650cfe695f42890909ec9bf823c76521803a2536 95457ec04612ae2f364d5577f3dac1f2d13ef658 test(pet): E3 收尾 R4 补 Plugin/MethodChannel 转发验证
95457ec04612ae2f364d5577f3dac1f2d13ef658 4c21ebee2eef9c2d7dac5c5720470f33ce2fd273 fix(pet): E3 收尾 R3 补 base 帧有限重试与生命周期边界
4c21ebee2eef9c2d7dac5c5720470f33ce2fd273 5ad9ec39e4382ca6a1c7b0e7d20b473320c2a26b fix(pet): E3 收尾 R2 严格校验 clip 身份与 runGeneration
5ad9ec39e4382ca6a1c7b0e7d20b473320c2a26b eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5 fix(pet): E3 收尾 R1 迟到 sheet 回调绑定请求时 Ticket
eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5 1ebc058bbce276c2e273f410889ad244c4100b8e feat(pet): E3-Native 阶段3 onClipDone 事件转发
1ebc058bbce276c2e273f410889ad244c4100b8e 000b7a91ba8f5e863d95d489227054a2eb3ed382 feat(pet): E3-Native 阶段2 帧协调器与末帧确认
000b7a91ba8f5e863d95d489227054a2eb3ed382 c041b409c745461617587bfe9ffa7960b706a64f feat(pet): E3-Native 阶段1 播放器 clip 身份与末帧确认
c041b409c745461617587bfe9ffa7960b706a64f cd9ef203a178c006cc707e3c32551c0d331d6726 docs(pets): E3 生命周期设计 v3-final 冻结 (B1-a/B2-a/B3)
cd9ef203a178c006cc707e3c32551c0d331d6726 00d1ae214402c4363576dcb94b589a2a8306d357 docs(pets): E3 动画片段生命周期设计说明 (未实现)
```

| 顺序 | 阶段 | 提交 | 父提交 | 位置 |
|---|---|---|---|---|
| 基线 | 远端 HEAD | `cd9ef203` | `00d1ae21` | 仅远端（本地 tracking 同 SHA） |
| 1 | E3-Native 文档冻结 | `c041b409` | `cd9ef203` | 仅本地 |
| 2 | E3-Native 阶段 1 | `000b7a91` | `c041b409` | 仅本地 |
| 3 | E3-Native 阶段 2 | `1ebc058b` | `000b7a91` | 仅本地 |
| 4 | E3-Native 阶段 3 | `eb2a10b8` | `1ebc058b` | 仅本地 |
| 5 | R1 | `5ad9ec39` | `eb2a10b8` | 仅本地 |
| 6 | R2 | `4c21ebee` | `5ad9ec39` | 仅本地 |
| 7 | R3 | `95457ec0` | `4c21ebee` | 仅本地 |
| 8 | R4 | `650cfe69` | `95457ec0` | 仅本地 |
| 9 | R5 | `d8bd9f84` | `650cfe69` | 仅本地 |
| 10 | R6 | `cea558f3` | `d8bd9f84` | 仅本地 HEAD |

逐项 `git rev-parse <c>^` 输出与上表一致（完整保存在 `baseline-and-ahead-behind.txt`）。**本地 HEAD 不是远端已有提交。**

### 1.4 本轮测试基线（重新执行）

```text
$ cd app && DSH_TEST_FONT_DIR=/usr/share/fonts/opentype/noto flutter test test/pets
01:14 +442: All tests passed!
DART_TEST_EXIT=0

$ flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets
19 issues found. (ran in 5.3s)
ANALYZE_EXIT=0
errors=0 warnings=0 infos=19

$ cd app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"
BUILD SUCCESSFUL in 1m
KOTLIN_EXIT=0
KOTLIN_PET classes 26 tests 283 failures 0 errors 0 skipped 0

$ adb devices
无设备（本轮未执行 instrumentation / 真机）
```

- 本轮为本地重新执行，**不是 GitHub Actions CI 结果**（`.github/workflows/android.yml:10` 仅 `main`/`ui-chuan-shui`/tags 触发，本分支不自动跑），也**不是设备验证**。
- 冻结清单相对 `eb2a10b` 的 diff 为空（`frozen-diff-vs-eb2a10b.txt` 0 字节）；工作区 clean（`git-status.txt` 0 字节）。

---

## 2. Dart 现状与真实调用链（事实复核）

### 2.1 关键符号现状

| 符号 | 定义 / 位置 | 生产调用点 | 是否实际进入阶段 4 | 证据 |
|---|---|---|---|---|
| `PetOverlayChannel` / `_listen` | `app/lib/pets/overlay_channel.dart:270-393` | `pet_overlay_bridge.dart:19,56`、`pet_overlay_actions.dart:268`、`pet_library.dart:92`、`pet_signals.dart:90`、UI 等 | 是；但**无 `onClipDone` case**（374-392） | 现状 |
| `onClipDone`（Dart 接收） | 无 | — | **否** | 全仓 `app/lib` 0 处 |
| `PetPresentationController` / `PetPresentation` / `ClipTokenSequence` | 无（仅历史 `22e85e6f`） | — | **否** | 当前 0 处 |
| `endClip` / `clipLoops` / `expireClipLocally` | 无 | — | **否** | 当前 0 处 |
| `presentationRevision` / `clipToken` / 桌宠 `runGeneration` | 无 | — | **否** | 当前 0 处；`runGeneration` 6 处为 `voice_controller.dart` 的 `MuxGeneration` |
| `_tapTimer` / 600 ms | 无（仅历史 `22e85e6f`） | — | **否** | 当前 0 处 |
| `PetState` | `app/lib/pets/pet_state.dart:305-375` | `pet_signals.dart:656-680` → `pet_overlay_bridge.dart:30`；`PetStage` 读取 | 是；**无 clip 字段** | `toMap` 360-375 |
| `PetStage` / 本地 `_reaction` | `app/lib/ui/pets/pet_stage.dart:331-332,724-740` | `chat_screen.dart:1900` 挂载；仅 App 内宠物 | 是；与 Native 悬浮窗独立 | `_play` 724-735 |
| `PetStage._reactionTimer` | `pet_stage.dart:332,732` | `_play` 创建；`_play`/`_clearReaction`/`dispose` 取消 | 是；按 `pack.playOf(anim)` | 727/738/400 |
| `PetVisual` / `PetDisplayState` | `app/lib/pets/pet_visual.dart:1-117+` | 仅 `pet_pack.dart:324` 解析、`190` 保存 | **解析进入对象；无渲染/状态消费者** | `grep` 结果见证据 |
| `PetOverlayBridge` | `app/lib/pets/pet_overlay_bridge.dart:18-77` | `PetStage`/home_shell/web_home 挂载 | 是；只推 `PetState` | 30-38 |

### 2.2 当前真实消息方向

**Dart → Native：** `PetMoodController`（`pet_signals.dart:580-651`）→ `petScopedStateProvider`（656-679）→ `petStateProvider`（680）→ `PetOverlayBridge` 监听（`pet_overlay_bridge.dart:25-39`）→ `PetOverlayChannel.push`（`overlay_channel.dart:286-294`）→ Native `PetOverlayPlugin.onMethodCall` 的 `"push"`（`PetOverlayPlugin.kt:112-115`）→ `PetOverlay.push`（`PetOverlay.kt:316-322`）→ `PetPush.fromMap`（`OverlayPolicy.kt:174-215`）→ `machine.onPush` → `evaluate`/`retarget`。**`PetState.toMap` 与 `PetPush` 都没有 clip 字段。**

**Native → Dart：** `PetOverlay.publishClipEnd`（`PetOverlay.kt:813-821`）→ `Listener.onClipDone`（`PetOverlay.kt:89`）→ `PetOverlayPlugin` listener（`PetOverlayPlugin.kt:79-81`）→ `ClipEventForwarder.forward`（`ClipEventForwarder.kt:19-36`）→ `ClipChannelSender.send`（`ClipChannelSender.kt:14-27`）→ `dsh/pet_overlay` 的 `onClipDone`。Dart 当前 `_listen` 的 `default` 把未知方法交给 `_actions`（`overlay_channel.dart:388-389`），`PetOverlayActions.handle` 的 `default` 返回 `null`（`pet_overlay_actions.dart:139-140`）→ 平台回 success envelope → Native `ClipChannelSender` 记 `ClipSendResult.SENT`。**即：当前基线收到 `onClipDone` 时会被当作未知 action 吞掉，但 Native 仍看到 success。**

**App 内展示：** `PetStage` 自己决定 `anim`（`pet_stage.dart:893-895`），读取 `petScopedStateProvider`（858）；点击走 `_onTapUp`（744-782）→ `_play`（724-735）；拖拽走 `_onDragStart`（785-815）→ `_clearReaction`（737-740）。它不订阅 clip 事件，不使用 token/generation，与 Native Overlay 的悬浮窗是两套独立展示。

---

## 3. Native→Dart 协议与 Channel 应答语义（交付 4）

### 3.1 协议对照表（以 R6 代码为准）

| 项目 | Native R6 实际实现 | Dart 当前行为 / 阶段 4 约束 |
|---|---|---|
| Channel | `dsh/pet_overlay`（`PetOverlayPlugin.kt:172`） | 同名已存在；**禁止第二 MethodChannel** |
| 方法名 | `onClipDone`（`ClipEventForwarder.kt:39`） | 必须在现有 `_listen` 增加显式 `case 'onClipDone'`，**不得进入 `_actions`** |
| payload 键 | 恰好 `clipToken`、`runGeneration`、`reason`（`ClipEventForwarder.payload` 42-46；`validate` 50-63 精确三键） | 解析必须精确三键；多/少键拒绝 |
| `clipToken` | `String`，`!isNullOrBlank()`，原值不改写（`ClipEnd.kt:12-17`） | Dart 用 `token is String && token.trim().isNotEmpty`；不 trim 后保存，保留原值 |
| `runGeneration` | 生产端 `Long`；`validate` 仅接受 `Byte`/`Short`/`Int`/`Long` 且 `> 0`；拒绝浮点/NaN/±Infinity/字符串/布尔/`BigInteger`/null/0/负（`ClipEventForwarder.kt:53-60`） | Dart `is int && > 0`；拒绝 `double`（含 `7.0`）、`String`、`bool`、`null`、`<=0`；`Long.MAX_VALUE` 等价 `int` 范围需保留正数 |
| `reason` | 仅 `natural` / `cancelled`（`ClipEnd.kt:34-37`；`ClipEventForwarder.kt:61-62`） | 仅这两个字符串；未知 reason 按协议错误处理 |
| `TIMEOUT` | **禁止作为 Native 事件** | 仅 Dart 本地兜底；不得调用 MethodChannel（D15） |
| `presentationRevision` / `reactionToken` | 禁止新增（设计 §3/§1.2；代码 0 处） | 保持禁止；事件只有三键 |
| 发送结果 | `ClipChannelSender`：`success→SENT`、`error→ERROR`、`notImplemented→NOT_IMPLEMENTED`、异常→ERROR + 诊断；不重试（`ClipChannelSender.kt:14-27`） | 见 §3.2 语义表 |
| 生产触发 | 仅 tokenized `react(..., clip=ActiveClip)` 走 one-shot pending→confirm→`NATURAL`；**当前所有生产调用 `clip=null`** | **B1 阻塞**（§4.1） |

### 3.2 Channel 应答语义表（定稿建议）

Dart 侧在现有 `PetOverlayChannel._listen` 内处理 `onClipDone`（`overlay_channel.dart:374-393`），不新建 Channel。根据 Flutter `platform_channel.dart` 的 handler 包装规则（`_handleAsMethodCall` 600-613）：

- handler 正常返回（含 `null`）→ `encodeSuccessEnvelope` → 平台侧 `Result.success` → Native `ClipSendResult.SENT`；
- handler 抛 `PlatformException` → `encodeErrorEnvelope` → 平台侧 `Result.error` → Native `ClipSendResult.ERROR`；
- handler 未注册（`setMethodCallHandler(null)` 或从未设置）→ 平台回复空 → Native `Result.notImplemented` → `ClipSendResult.NOT_IMPLEMENTED`。

| # | 场景 | Dart handler 行为 | 平台回复 | Native 结果 / 诊断 | 真实含义 |
|---|---|---|---|---|---|
| 1 | 合法且与 active 匹配（有效事件） | 解析成功 → 发 `clipDoneEvents` → controller 按 gen→token 匹配后清 lane、取消 timer | success (`null`) | `SENT` | **平台调用成功且 lane 状态已改变**；仍不等价于 UI 已渲染或 Dart 业务端已消费 |
| 2 | 合法但过期 / 重复 / 无 active / controller 已 dispose | 解析成功 → 发 Stream（controller 判为 no-op）或丢弃；无副作用 | success (`null`) | `SENT` | **协议合法、投递成功、业务判定无需处理**；幂等，不视为错误、不重发 |
| 3 | 格式错误：非 Map、缺键、多余键、token 非 String/空/纯空白（空格/Tab/LF/CRLF/NBSP）、generation 非 int 或 ≤0（0/负/3.5/7.0/字符串/布尔/null） | 抛出 `PlatformException(code: 'invalid_clip_done', ...)`，不 emit | error envelope | `ERROR`；`clip_done_undelivered:error` | **协议违规**；仅诊断、不崩溃、不重试 |
| 4 | 未知 reason（`"done"`/`"timeout"`/空串/non-String） | 同 #3，抛 `PlatformException` | error envelope | `ERROR`；`clip_done_undelivered:error` | 协议违规；不得为了兼容而放宽 |
| 5 | Dart Controller 已 dispose，但 channel handler 仍注册 | 解析成功；Stream 无订阅者或丢弃；不触碰状态 | success (`null`) | `SENT` | 合法事件无人消费；生命周期竞态，不算错误；无状态变化 |
| 6 | MethodChannel handler 尚未注册 | 平台无 handler，Dart 无代码执行 | 空回复 → `notImplemented` | `NOT_IMPLEMENTED`；`clip_done_undelivered:not_implemented` | Dart 侧尚未建立接收端（如启动早期/未调用 `_listen`） |
| 7 | Native 未注册（平台插件缺失/旧 Native 无此 sender） | `push` 捕获 `MissingPluginException`（290），无 `onClipDone` 到达 | 无调用 | 无 | Dart 不会因子虚事件改变状态；不得把无事件当作 natural |
| 8 | 旧 Dart（D1 前）不支持 `onClipDone`，但 handler 已注册 | `default` → `_actions` → `PetOverlayActions.handle` default → `null` | success (`null`) | `SENT`（**假阳性**，事件实际被丢弃） | 旧版遗留缺陷，无法在旧 Dart 修复；新 Dart 必须显式 case 并在文档/测试中记录 SENT≠消费 |
| 9 | 非 `onClipDone` 的其他方法 | 保持现状：`status`/`voiceFallback`/`openSettings`/`_actions` | 原行为 | 原行为 | 不改现有协议 |
| 10 | 发送抛异常（如 channel 不可用） | 未到 Dart | — | `ClipChannelSender` 捕获 → `ERROR` + `clip_done_channel_failed:<Class>` | 仅诊断、不重试 |

**结论性定义：**

- `SENT` = `invokeMethod` 的 success 回调被触发（平台成功 envelope），**不代表**事件已被 Dart 业务消费，也不代表 UI 已更新。
- `NOT_IMPLEMENTED` = Dart 侧无 handler 或旧通道回复 notImplemented。
- `ERROR` = Dart 返回 error envelope 或 `invokeMethod` 抛异常。
- `ClipEventForwarder.kt:3` 的注释 “Only SENT means Dart heard it” 与上述事实不符，建议在 D6 文档/注释阶段修正措辞（本轮只读不改）。

---

## 4. B1–B3 决策表（交付 3）

### 4.1 B1：Native 生产事件来源

**全部生产 reaction 启动路径（全仓 `grep "\breact("` 结果）：**

| # | 入口 | 代码路径 | 是否传 `ActiveClip` | 结果 |
|---|---|---|---|---|
| 1 | Tap（`onPoke`） | `PetOverlay.kt:1264-1269`：`companionView?.tap(x, y) ?: react(if (leftHalf) "tapLeft" else "tapRight", loop = false)` → `react` 定义 `799-805` → `player.react(a, loop, now, clip)` 803 | **否**（`clip` 默认 null） | tokenless one-shot；不产生 `ClipEnd`/`onClipDone` |
| 2 | Drag start | `PetOverlay.kt:1189-1208` → `dragReactions.begin()` 1206 → `DragReactionSequence.kt:12-15`：先 `cancelAndPublish()` 再 `startDragReaction()`；配置在 `PetOverlay.kt:229-232`：`react("drag", loop = true, random = false)` | **否** | tokenless loop；不产生事件。`cancelAndPublish` 只对已存在的 tokenized 旧 reaction 有效，但生产没有 tokenized 旧 reaction |
| 3 | Drag end / cancel | `PetOverlay.kt:1233` `dragReactions.end()`、`1256` `dragReactions.cancel()` → `cancelAndPublish()` → `cancelReaction(notify=true)`（808-811） | **否**（drag 本身 tokenless） | `player.endReaction()` 返回 null，不产生事件 |
| 4 | Base 状态动画 | `retarget()` 782-795 → `player.setState(...)` | 不适用 | 主状态动画，不是 reaction，无 ClipEnd |

**不存在其他调用者：** `grep "\breact("` 在 `app/android/.../pet/*.kt` 只命中 `PetOverlay.kt` 上述位置与 `FrameClock.react` 定义；`PetOverlayProbe` 无 react；`PetOverlayPlugin.onMethodCall`（110-145）没有 react 命令；`PetPush.fromMap` 字段不含 clip（`OverlayPolicy.kt:130-215`）；Dart `PetState.toMap`（`pet_state.dart:360-375`）无 clip；`PetOverlayChannel.invokeMethod` 只有 push/status/reloadPack/settings 等既有方法，无 clip 启动命令。

**Dart 侧 token/generation 生成时点与到达路径：**

- 当前基线：Dart **没有**生成 clipToken / runGeneration 的代码（§2.1）。
- 即使阶段 4 新建生成器：Native reaction 由**悬浮窗手势**（`onPoke`、`onDragStart`）在 Native 内部触发；Dart → Native 的数据通道只有 `push(PetState)`，其 map 与 `PetPush.fromMap` 不接受 clip 字段。**Dart 无法在 Native 手势发生的时点把 token/generation 送入 `react(...)`。**
- 若要让真实端到端成立，必须修改 Native（不是 Dart 阶段 4 冻结范围），至少二选一：① 扩展 `push`/新命令携带 clip 身份并让 `PetOverlay.react` 使用（需设计「手势发生时身份从哪来」的时序，例如 Dart 预生成并推送当前期望 clip）；② 由 Native 生成本地身份，但这违反冻结设计「原生不生成 token」的 B1-a 决策，属于协议变更。两种都需单独架构审批。
- **结论：** 在 Native 保持冻结的前提下，阶段 4 **不能真实产生** `onClipDone` 端到端事件。能交付的只有：接收/解析/Stream（D1）、纯 Dart 生命周期状态机（D2a）、TIMEOUT 策略（D3）与对应 JVM/Dart 测试；**X9（natural 端到端）、X10（cancelled 端到端）无法执行，只能保留未验证**。D4/D5 以 B1 为门禁。

**B1 决策表：**

| 选项 | 内容 | 影响 | 建议 |
|---|---|---|---|
| B1-A（本轮推荐） | 保持 Native 冻结；阶段 4 仅机制层 D1–D3，明确不接入、不闭环 | 不修改冻结；X9/X10/X12 未完成；E3 维持未闭环 | 可立即按 D1–D3 评估批准；D4/D5 不启动 |
| B1-B | 单独立项解冻 Native，设计 Dart→Native clip 身份传递/手势时序 | 需要改 `PetOverlay`/`PetPush`/`PetOverlayPlugin`，需新协议设计与测试；超出本任务 | 需另起架构评审；不在本轮实施 |
| B1-C | Native 生成 token | 违反 B1-a 与 E3 设计 | 禁止 |

### 4.2 B2：Dart 展示状态的实际所有权

**逐项回答任务书要求：**

1. **clip visual lane 状态对象是什么？** 当前**不存在**。`PetState`（`pet_state.dart:305-358`）只有 `state/tier/bubble/target/active/foreground/packId/size/bodyHeight/quiet/reduceMotion/canStop/hosts`，无 clip/token/generation。`PetVisual`（`pet_visual.dart:1-130`）只是 `pack.json.visual` 的解析结构与枚举（`PetDisplayState`/`PetOverlayClip`），不承载运行中 clip 实例。
2. **由哪个 Provider/Controller 持有？** 无。`PetPresentationController`/`PetPresentation`/`ClipTokenSequence` 在当前 HEAD 0 处（仅历史 `22e85e6f` 有，不得 cherry-pick）。
3. **哪个真实 UI 或 Native 展示路径消费它？** **没有任何消费者。**
   - App 内 `PetStage`：读取 `petScopedStateProvider`（858）与 `currentPetPackProvider`（856），动画由本地 `_dragging`/`_reaction`/`_walking`/`_variant`/`pack.animFor` 决定（893-895）；`_reaction` 是 Widget 局部 state，由本地点击触发（744-782），不消费 clip lane 或 `onClipDone`。
   - Native 悬浮窗：只消费 `PetState` 的 push（`PetPush` 无 clip 字段），动画由 `PetOverlay`/`FrameClock` 自行决定；不读取 Dart 的视觉 lane。
   - `PetVisual` 仅被 `pet_pack.dart` 解析/保存（324、190），无渲染读取（全仓 `grep` 无其他消费）。
4. **`endClip` 如何改变状态？** 当前无 `endClip`/无 lane；若未来新建 lane，`endClip` 只能清 lane 自身字段，但因无消费者，不会影响任何 UI/Native 显示。
5. **如何不修改 PetState / Mood Reducer / Phase 1 Renderer？** 新 lane 可以作为独立对象/类存在，不改 `PetState`/`PetMood`/`PetSignals`；但**不能**在不修改冻结层的前提下接入真实消费者：
   - 接入 `PetStage` 需要修改 `app/lib/ui/pets/pet_stage.dart`（Flutter 展示层；被冻结，需单独批准，且 App 内宠物与 Native 悬浮窗是两套 surface，事件并不对应 Stage 的本地点击）。
   - 接入 Native 需要改 Native 协议/渲染（B1 同源，冻结）。
   - Phase 1 Renderer 仍冻结，不能作为消费者。

**结论：B2 是架构阻塞。** 阶段 4 不得只创建一个没有生产消费者的 `Controller`/`Provider` 就宣称“视觉清理已接入”。在 B2 未获批准前：D2a 允许作为**纯状态机库 + 单元测试**交付，但不得注册为生产 Provider 消费 `clipDoneEvents` 后宣称 D14 完成；D4 不得开工。

**B2 决策表：**

| 选项 | 内容 | 需修改文件 | 影响/风险 | 建议 |
|---|---|---|---|---|
| B2-A（本轮推荐） | 仅机制层；不建立生产消费者；D14 仅以「lane 对象自身清理」测试证明，明确无 UI/Native 接入 | 仅新增纯 Dart 文件 | 不修改冻结；不宣称接入完成；D4 阻塞 | 推荐 |
| B2-B | 批准修改 `PetStage` 作为 App 内消费者 | `app/lib/ui/pets/pet_stage.dart`（冻结层） | 需定义 App 内宠物如何消费 Native 事件（当前无 tokenized 事件源，B1 未解也无意义）；会改变 App 内旧渲染行为 | 需产品/架构单独批准，且需先解 B1 |
| B2-C | 等 Phase 1 Renderer | Phase 1 范围 | Phase 1 冻结，不能启动 | 禁止 |

### 4.3 B3：runGeneration 权威来源

**`PetRun.since`、运行边沿、会话快照的真实语义：**

| 事实 | 代码 | 说明 |
|---|---|---|
| `PetRun` 字段 | `pet_mood.dart:67-79` | `host/sessionId/subagent/root/since(DateTime?)/title`；`since` 注释 “When it was last seen starting (the most recently active one wins)” |
| `since` 写入 | `pet_signals.dart:342-349` | 收到 `SessionStatusEvent(running: true)` 且之前不在 `_running` 时 `_running[sessionId] = clock()`；`false` 才移除。**同会话无间隙重试没有 `false→true` 边，`since` 不变** |
| 快照补偿 | `pet_signals.dart:384-397` | `listSessions()` 合并快照时，若之前无记录且未被事件覆盖，用 `s.updatedAt` 作为 `since`；否则保留已有值 |
| 移除 | `pet_signals.dart:358-363` | `SessionRemovedEvent` 移除 `_running` |
| 列表输出 | `pet_signals.dart:319-327` | `runs` 由 `_running.entries` 构造；无运行会话时为空；`since` 类型可空 |
| 使用语义 | `pet_mood.dart:745-753` | reducer 选择 `since` 最新的顶层 run 作为 `recent` target；不是代次计数 |
| 时钟 | `pet_signals.dart:34` | `petClockProvider = Provider<DateTime Function()>((ref) => DateTime.now)`（墙钟；非单调） |

**结论：** `PetRun.since` 是**业务运行实例的最近开始时间**（且同一会话无间隙重试不产生新值，见 R04），不是 clip 播放实例，也不是整数代次。它不能直接充当 `runGeneration`：类型不是 int，可为 null，无运行实例时不存在，且单个会话时间戳无法覆盖多 host/多 session 并发和重连语义。

**历史 `22e85e6f` 方案逐项不兼容检查（只读 `git show`，不采用）：**

| 历史实现 | 位置 | 与当前不兼容点 |
|---|---|---|
| `generationOf(identity)`：FNV-1a 64 over `host\|session\|runStartedAt`，`hash.toSigned(64).toInt()` | `22e85e6f:pet_presentation.dart:435-448` | 64 位哈希转有符号后**可能为负数**；也可能为 0 -> 违反 Native R2「整数且 >0」 |
| 无 run 返回 0 | 同 437-439 | 无运行任务时 `0` 被 Native `ActiveClip.of`/Forwarder 拒绝；同时无法为 idle/tap/drag 等无任务 clip 提供合法 generation |
| `presentationRevision` 进入快照/协议 | `pet_presentation.dart:89-93,178`；controller 22,61,92,134,150 | 当前 E3 协议只有三键 `clipToken/runGeneration/reason`，明确禁止新增 `presentationRevision`；`onClipDone` 不带 revision |
| 600 ms `_tapTimer` 与 `_durationOf(tap)=600` | `pet_presentation_controller.dart:28,104-111,127-151` | 真实动画时长远超 600 ms（fixture 2000/2110 ms），且 drag 为 loop；违反禁用 600 ms 的约束 |
| `_producerId` 用 `DateTime.now().microsecondsSinceEpoch` | 同上 24 | 时间戳只可用于历史 token 命名，不是 generation 权威；当前协议也没有 producerId 字段 |
| 依赖 P1–P7 的 presentation/adapter 架构 | 历史分支独有 | 当前冻结基线无该层，禁止 cherry-pick |

**建议的 B3 解决方案（待批准）：Deterministic `RunGenerationAuthority`（Dart 持有，业务运行 epoch 语义）**

- **语义选择：** `runGeneration` 代表「当前展示目标的可观察业务执行实例 epoch」，**不是** clip 播放实例；clip 实例由 `clipToken` 唯一标识并做第二层匹配（协议本身就是 gen 优先、token 次之）。
- **算法（确定性、无随机/时间戳伪造）：**
  ```
  initial: generation = 1, lastKey = null
  observe(targetRun):
      if targetRun == null: return            // 无运行实例：保持当前 generation（仍 >= 1）
      key = host + "|" + sessionId + "|" + rootSessionId + "|" + sinceMs
      if lastKey == null:  generation++ ; lastKey = key   // 1 -> 2
      else if key != lastKey: generation++ ; lastKey = key
      // key 相同（同一运行实例）不变
  ```
  - `targetRun` 来自现有只读数据：`PetState.target` + `PetSignals.runs` 中匹配 `(host, sessionId)` 的顶层 `PetRun`（用 `since` 作身份键的一部分，不把时间戳数值当 generation）。
  - **无运行中任务：** `generation` 保持当前 epoch（初值 1；首个运行实例出现后 ≥2）；协议要求 >0 时取当前值，文档明确这是「无运行实例的基线 epoch」，不是虚构任务实例。若产品要求 idle/tap/drag 都不带身份，则应由 B1 决定不产生这些事件，而不是返回 0。
  - **>0：** 计数器初值 1，仅自增；上限饱和保护 `generation < 0x7FFFFFFFFFFFFFFF` 才自增，永不回绕到 0；Dart int 通过 `StandardMessageCodec` 发给 Kotlin 为 `Integer`/`Long`，满足 R2 的整数类型。
  - **Provider 重建：** authority 必须由 app 级、非 autoDispose 的 root Provider（或注入到 app 生命周期的单例 runtime）持有；Widget/presentation Provider 重建不会重置；禁止放在 `PetStage`/页面局部 state。
  - **Engine 重连 / 应用重启：** `PetOverlayPlugin.onDetachedFromEngine`（`PetOverlayPlugin.kt:99-107`）先 `clipForwarder=null` 再 `detachProducer`；`PetOverlay.detachProducer`（`PetOverlay.kt:288-292`）`listener=null` 并 `resetProducer()` → `removeWindows()`（1024-1052）→ `player.endReaction()` + `clips.reset()`。因此旧 Engine 的 clip 已被清空，旧事件不会跨到新 Engine；新 Engine 从 1 重新开始不会与旧 Native clip 冲突（旧 clip 已丢弃）。进程重启同理 Native 状态同进程销毁。
  - **已知限制：** 同会话无间隙快速重试时无 `running:false→true` 边 → `since` 不变 → generation 不变；这是 R04 已记录的边界，不得宣称彻底解决，仍依赖 `clipToken` 过滤旧片段。
- **测试（D2b）：** 无 run 初值 1 且稳定；首个 run 1→2；同一 run 不增；run 结束保持；新 run 再增；切 session/host 增；同会话无间隙不增（锁定期望）；Provider 重建不丢（模拟）；边界/饱和不回绕 0；Dart 与 Kotlin 样例一致（gen 1、2、Long.MAX）。

**B3 决策表：**

| 选项 | 内容 | 评价 | 状态 |
|---|---|---|---|
| B3-A（推荐） | 采用上述 `RunGenerationAuthority`（业务 epoch 计数，root 持有，无 run 用当前 epoch，初值 1） | 满足 R2、无时间戳/随机；语义清晰；需批准作为设计修订 | 待批准；批准后 D2b 可做 |
| B3-B | 直接复用历史 FNV 哈希并对结果取绝对/映射到正数，无 run 用 1 | 哈希可能 0/负数需额外改写；无 run 仍要伪造常量；且历史方案绑定 `presentationRevision`/600 ms，不可直接恢复 | 不推荐；若采用须逐项修正并重测 |
| B3-C | 由 clip 级序列生成 generation（每 clip 自增） | 偏离「识别任务执行实例变化」语义，与 clipToken 职责重复；设计需变更 | 不推荐 |

---

## 5. 修订后的状态机与 TIMEOUT 方案（交付 5，目标设计·未实施）

### 5.1 目标状态机（纯 Dart 机制层）

**状态对象（建议最小模型，不触碰 `PetState`）：**

```text
ClipIdentity      { clipToken: String, runGeneration: int }   // 校验：token !blank, gen > 0
ClipVisualLane    { active: ClipInstance?, paused: bool }
ClipInstance      { identity, durationMs: int, loop: bool, serial: int, startedAtMs: int, deadlineMs: int }
```

- 持有者（若未来 D4 获批）：app 级 `PetClipRuntime`（root Provider）+ 纯类 `PetClipLifecycleController`；当前**无合法消费者**（B2 阻塞，不得宣称接入）。
- 状态流转：

```text
[Idle]
  │ begin(identity, durationMs, loop)  —— 取消旧 timer；serial++；active=新实例
  ▼
[Active(one-shot)] ── onClipDone(gen 匹配→token 匹配) ──> [Cleared]
  │                ── expireLocally(身份/serial 匹配) ──> [Cleared]（不发 Channel）
  │                ── begin(new) ──> [Active(new)]（旧 timer 取消，旧身份失效）
  │                ── pause(foreground/reduceMotion) ──> [Paused(remaining)]
  │                ── dispose ──> [Cleared] + 取消订阅/timer
  ▼
[Active(loop)]  —— 不设 TIMEOUT；只接受匹配的 cancelled/显式结束/替换/dispose
[Paused] ── resume ──> [Active(剩余时间重新计时)]
```

**事件匹配规则：**

1. `onClipDone(event)`：若 `active == null` → 幂等忽略（合法无操作）；若 `event.runGeneration != active.runGeneration` → 丢弃（旧代优先）；若 `event.clipToken != active.clipToken` → 丢弃（旧 token）；否则取消 timer、清 active（保存 `lastEnd` 仅诊断，不用于业务）；绝不改 `PetState`。
2. `expireLocally(identity, serial)`：仅当 `active` 与 `serial` 均匹配才清 active；绝不调用 `MethodChannel`；不清业务状态、不改 PetState。
3. `begin` 替换：先 cancel 旧 timer，再生成新 serial；旧 timer 回调因 serial/身份不匹配无操作。
4. `dispose`：取消 timer、取消 stream 订阅、清 active；之后到达事件无副作用。
5. `pause/resume`：仅对 one-shot 生效；保存剩余毫秒，resume 重新 arm（计时基于单调 clock，不用墙钟）。

**分层职责表（含 B1/B2/B3 事实）：**

| 职责 | 目标负责层 | 当前状态 |
|---|---|---|
| 生成 `clipToken` | Dart `ClipTokenSequence`（root 持有，单调序号；不复用活动 token） | 不存在；需 D2a |
| 生成/递增 `runGeneration` | Dart `RunGenerationAuthority`（B3-A，root 持有） | 不存在；B3 门禁 |
| 判定事件有效 | Native `ClipEventForwarder.validate` + Dart `parseClipDone` + controller gen→token 比较 | 仅 Native 有；Dart 待 D1/D2a |
| 结束视觉状态 | Dart `PetClipLifecycleController.endClip`（只清 lane 自身） | 无 lane；B2 阻塞消费者 |
| TIMEOUT | Dart controller 注入 timer/单调 clock；仅 one-shot；本地清 lane | 不存在；D3 |
| 取消 timer | replace/end/timeout/dispose；现有 Stage/Mood timer 各自保持 | 待 D3 |
| 避免旧事件结束新动画 | gen 优先、token 次之、active 为空即 no-op | 待 D2a |
| 避免重复结束 | 匹配后清 active + cancel timer；后续同身份无 active | 待 D2a |
| 避免残留 timer | 单 timer + serial 校验 + dispose cancel | 待 D2a/D3 |

**12 个场景对照（目标）：**

| # | 场景 | 当前真实行为 | 阶段 4 目标（机制层，不宣称消费者） |
|---|---|---|---|
| 1 | 新 reaction 开始 | App `PetStage._play` 本地 timer；Native tokenless | `begin` 建 active（仅当有显式调用者；当前无生产调用者，B1） |
| 2 | 新 reaction 替换 | `_play` cancel 旧 timer/覆盖；Native react 覆盖 | 新 serial/token 替换 active，旧 timer 取消，旧事件 gen/token 不匹配丢弃 |
| 3 | 自然结束 | Native tokenized 不存在；无事件 | 匹配 natural → 清 lane、cancel timer、幂等 |
| 4 | 主动取消 | 同上 | 匹配 cancelled → 同上 |
| 5 | 新状态覆盖旧 | Native `setState` 不清 reaction；App `_onState` 仅 sleeping/waking 清 `_reaction` | clip lane 与 `PetState` 解耦；状态更新不自动清 lane（除非 caller 显式结束） |
| 6 | loop 动画 | Native drag tokenless loop；无 timer | loop active 无 TIMEOUT；只接受取消/替换/dispose；natural 不应出现（若出现按策略记录，不误判） |
| 7 | still 静止帧 | Native `still` 冻结 `clipElapsed`（`FrameClock.kt:188-199`）；`reduceMotion` 为 true 时 `player.still=true`（`PetOverlay.kt:870,1136`） | 尽力用 `PetState.reduceMotion`/`foreground` 暂停计时；系统 `ValueAnimator.areAnimatorsEnabled()` 不可见（B4 残留） |
| 8 | 后台/前台 | `appForegroundProvider` 进 `PetState.foreground`（`pet_signals.dart:668`）；Native HIDDEN/PAUSED 停 loop（`PetOverlay.kt:513-544`） | 前台时暂停 timeout；后台恢复按单调 deadline 校准；后台 timer 节流不早于 deadline 也可接受（安全网） |
| 9 | Provider/Controller 销毁重建 | `PetMoodController` dispose 取消 timer/订阅（598-601）；`PetOverlayChannel` 无 dispose | runtime dispose 取消 timer/订阅清 active；root authority 不随 Widget 重建重置 |
| 10 | Overlay 销毁重建 | Native `removeWindows` 静默丢弃 `endReaction` + `clips.reset`（1024-1052）；Dart 无通知 | 无事件不推断 natural；仅显式 active 的 timeout 清理；重建后新 token/gen |
| 11 | MethodChannel 不可用 | `push` 吞 `MissingPluginException/PlatformException`（286-294）；无事件 | 监听注册不崩；无事件仅本地 timeout；不把缺失当 natural |
| 12 | 迟到/重复/乱序 | Dart 无接收/无幂等 | gen→token 匹配；无 active 丢弃；重复 no-op；旧代不覆盖新 active |

### 5.2 TIMEOUT 与定时器（修订）

**R3 最终实现事实（Native）：**

- tokenized one-shot：`FrameClock.frame` 在 `clipElapsed >= r.totalMs` 时返回 `Frame(lastIndex, pending=clip)`（`FrameClock.kt:201-215`）；只有宿主 `show()` 成功且窗口存活后 `ClipFrameCoordinator.render` 调 `confirmShown` 才发 `NATURAL`（`ClipFrameCoordinator.kt:76-101`，`confirmShown` 97、`onClipEnd` 98）。`confirmShown` 要求 7 个 guard，包括 `!still`、`!reactionLoops`、末帧（`FrameClock.kt:169-185`）。
- pending 重试：`PENDING_RETRY_LIMIT = 20` 为**含首次失败的总尝试数**，间隔 `PENDING_RETRY_MS = 100`（`ClipFrameCoordinator.kt:214-217`）；首次失败立即计入第 1 次，之后最多 19 个 100 ms 间隔 → 最长约 **1900 ms** 后第 20 次尝试；若全部失败，写 `clip_pending_abandoned ... attempts=20`，`player.endReaction()` 丢弃 CANCELLED，**不发 ClipEnd**（`ClipFrameCoordinator.kt:118-145`）。
- base 帧重试（`BASE_RETRY_MS=100`, `BASE_RETRY_LIMIT=20`，`ClipFrameCoordinator.kt:220-223`）发生在 `NATURAL` 事件之后（先 confirmShown → onClipEnd，再 `drawBase`），**不延迟 natural 事件**；故 TIMEOUT 不需要加 base 重试窗口。
- `still`：`player.still = !animationsOn()`，`animationsOn() = reduceMotion != true && ValueAnimator.areAnimatorsEnabled()`（`PetOverlay.kt:870,1136`）；`still` 时 `clipElapsed` 冻结（`FrameClock.kt:188-199`），`frame()` 返回首帧、不产生 pending。`stopLoop()/PAUSED` 时也停止 tick（`PetOverlay.kt:513-544, 843-846`）。
- 真实动画数据：仓库内仅有 fixtures（无生产素材包）：`deepy-whale` tap 2000 ms、drag 1200 ms（loop=true）；`whale-girl` tap 2110 ms、drag 900 ms（loop=true）；`tickle` 2400/1680 ms。Dart `PetAnimation.durationMs` 为帧 ms 总和（`pet_pack.dart:55`），与 Native `PetAnimation.totalMs`（`PetPack.kt:64`）一致；**不要用 `PetPack.playOf`**（其可能被 `timings.playMs` 覆盖，`pet_pack.dart:253`）。

**超时公式（策略对象，常量可注入，不硬编码 600）：**

```text
timeoutMs = anim.durationMs + NATIVE_PENDING_GRACE_MS + DELIVERY_SLACK_MS
NATIVE_PENDING_GRACE_MS = PENDING_RETRY_LIMIT * PENDING_RETRY_MS = 20 * 100 = 2000 ms
DELIVERY_SLACK_MS       = 500 ms   // Choreographer 最小 8ms 延迟 + 帧边界 + 主线程队列 + IPC/事件循环
```

- 例：2000 ms tap → `2000 + 2500 = 4500 ms`；2110 ms tap → `4610 ms`。
- 说明：实际最大等待约 1900 ms（19 个间隔 + 第 20 次尝试）；取 2000 ms 是保守上界（包含最后一次尝试与调度），500 ms 覆盖主线程/Choreographer/MethodChannel 延迟。若未来 R3 常量改变，策略必须同步读取常量/配置，不写死数字。
- **loop：** 永不设置 TIMEOUT；仅靠匹配的 `cancelled`/替换/dispose 清理。
- **one-shot 但无 `durationMs` / 0：** 仍加 grace，不早于 2500 ms；具体待策略配置。
- **暂停/恢复：**
  - `PetState.foreground == true`（App 在前台，Native overlay 走 PAUSED/HIDDEN 停 loop）→ 暂停计时；
  - `PetState.reduceMotion == true`（Native `still` 冻结）→ 暂停计时；
  - 恢复时按单调 clock 计算剩余时间重新 arm；
  - **残留缺口：** Native `still` 还受系统 `ValueAnimator.areAnimatorsEnabled()` 影响，`drawStill()`/dimmed/companion 等路径也没有独立的 Dart 可见信号；Dart 只能近似。TIMEOUT 是安全网，触发时只清 Dart lane、不发 Channel，不影响 Native；若要求与 Native 精确镜像，需 B4 决策（新增 Native→Dart still/paused 信号 → 需解冻 Native/协议）。
- **实现约束：**
  1. 计时用可注入单调 clock（如 `Stopwatch` 包装）；测试用 fake clock/`fake_async`；
  2. 单 timer；每次 begin/replace/pause/end/dispose 先 cancel；
  3. timer 回调闭包带 `(serial, clipToken, runGeneration)`，执行前逐项校验；
  4. `expireClipLocally` 只清 lane 字段、绝不调用 `MethodChannel`（D15）、绝不改 `PetState`；
  5. `dispose` 取消 timer 与 stream 订阅；页面退出/Provider 销毁后无回调；
  6. 后台挂起时 Timer 可能延迟；以 deadline 判定，恢复时若已过期立即清理，不补发事件；
  7. Engine 生命周期变化：Dart 当前无 Engine detach 回调（B5）；Native `onDetachedFromEngine` 先清 forwarder 再 `detachProducer` → `removeWindows` 清 player/clip，旧事件不会到达新 Engine；若 Dart runtime 仍存活，只能依赖本地 timeout 或 Provider dispose 清理，且绝不发送任何 MethodChannel 消息。引擎重建后由新 runtime 重新开始计数。

**竞争关系表：**

| 先后 | 结果（目标） |
|---|---|
| NATURAL 先到 | 匹配 gen/token → 清 active、cancel timer、记录一次结束；随后 TIMEOUT 无 active 无操作 |
| TIMEOUT 先到 | 清 active/cancel timer（本地清理，不发 Channel）；随后 NATURAL/CANCELLED 到达时 active 为空（或已换新身份）→ 幂等忽略；不重复清 |
| CANCELLED 先到 | 同 NATURAL 清 active/cancel timer；随后 TIMEOUT/NATURAL 忽略 |
| 新 clip 先开始 | 旧 timer 取消；旧事件 gen/token 不匹配丢弃；新 clip 按自身 duration 重新计时 |
| 重复同事件 | active 已空 → 幂等忽略；无第二次副作用 |
| 旧 timer 迟到 | serial/身份不匹配 → 忽略，不影响新 clip |

---

## 6. 旧版本兼容分析

| 场景 | 预期行为 / 证据 |
|---|---|
| 旧 Native（R6 当前生产行为）+ 新 Dart | 生产无 tokenized reaction，永无 `onClipDone`；Dart 监听注册不崩；**不得把无事件当作 natural**；只有显式 `begin` 的 clip 才启动 TIMEOUT |
| 旧 Native（早期无 onClipDone）+ 新 Dart | 同上；旧 IPC 方法（push/status/actions）不变；`MissingPluginException` 已在 push 捕获（`overlay_channel.dart:289-293`） |
| 新 Native + 旧 Dart（D1 前） | `_listen` default → `_actions` → null success → Native 误记 `SENT`；无状态变化；旧 Dart 无法修复，仅记录限制（§3.2 #8） |
| 应用升级（旧包/新包混合） | 旧包无 `visual` → `PetPack.visual == null`；旧动画时序不变（B3）；新 Dart 不主动创建 clip lane；只有显式 tokenized 调用才产生事件 |
| 插件未注册 / Desktop | `push`/`reloadPack` 吞异常；无事件；控制器不依赖插件存在 |
| 桌宠未启动 / Overlay 关闭 | Native 不显示；`PetState` 仍更新；无事件；不改变旧行为 |
| Engine detach/attach | Native `onDetachedFromEngine`（`PetOverlayPlugin.kt:99-107`）先 `clipForwarder=null` 再 `detachProducer`（`PetOverlay.kt:288-292`）→ `removeWindows`（1024-1052）清 player/clip；旧事件不能到新 Engine。Dart 侧无 detach 回调（B5），依赖 provider dispose 或 timeout |
| tokenless 旧调用 | Native `FrameClock.kt:217-225` 保持旧时序：到 `totalMs` 直接清 reaction 回 primary；不产生 pending/ClipEnd；Dart 新代码不得改变 |

---

## 7. 测试盘点与修订测试矩阵

### 7.1 现有盘点

| 项 | 结果 |
|---|---|
| Dart `flutter test test/pets` | **442 passed，exit 0**（本轮重跑） |
| Dart `flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets` | **0 errors / 0 warnings / 19 infos，exit 0** |
| Kotlin pet JVM | **26 类 / 283 tests / 0 失败 / 0 错误 / 0 跳过，exit 0**（本轮重跑） |
| 现有 overlay 测试 | `overlay_channel_test.dart` 17 例：status/actions/settings/status call；**无 onClipDone** |
| Fake Native | `test/pets/overlay/fake_overlay_native.dart` 有 `emitStatus`/`emitOpenSettings`；**无 `emitClipDone`** |
| fake_async / clock | `pubspec.lock` 有 `clock`、`fake_async 1.3.3`（transitive；直接 import 需按 pubspec 规则处理或在测试中显式声明） |
| Android instrumentation | `android/app/src/androidTest` 3 个文件（phone background/shell），**无 pet**；`adb devices` 空 |
| integration_test | 仅 `integration_test/ios_engine_check.dart`，无 pet |
| CI | `.github/workflows/android.yml:10` 只触发 `main`/`ui-chuan-shui`/tags；本分支不自动跑；**本轮不是 CI 结果** |

### 7.2 阶段 4 测试矩阵（D01–D38）

> 标注 `D1/D2a/D2b/D3/D4/D5` 对应实施阶段；`D4/D5` 项受 B1/B2 门禁。断言列描述最终状态/副作用，不只检查函数被调用。

| ID | 场景/输入 | 最终状态 / 副作用断言 | 阶段/位置 |
|---|---|---|---|
| D01 | 合法 NATURAL `{clipToken:"c1",runGeneration:1,reason:"natural"}` | Stream 收到一次；匹配 active → 清 lane、cancel timer；`PetState` 引用不变；不进 `_actions` | D1 parser / D2a lifecycle |
| D02 | 合法 CANCELLED 同结构 | 同 D01，reason=cancelled | D1/D2a |
| D03 | `clipToken=""` | 解析拒绝；Stream 不 emit；handler 抛 `PlatformException` → error envelope；不抛未捕获异常 | D1 |
| D04 | `clipToken=" "`、`"\t"`、`"\n"`、`"\r\n"`、`"\u00A0"` | 全部拒绝（`trim().isEmpty`）；error envelope | D1 |
| D05 | token null / int / bool / List / Map | 拒绝 | D1 |
| D06 | `runGeneration=0` | 拒绝 | D1 |
| D07 | 负数（`-1`、最小负数） | 拒绝 | D1 |
| D08 | `3.5`、`7.0`、`double.nan`、`double.infinity`/`-infinity` | 拒绝（`is int` false；不截断） | D1 |
| D09 | `"7"`、`true`、`null`、`BigInt`（若传） | 拒绝 | D1 |
| D10 | 未知 reason `"timeout"`/`"done"`/`""`/null/int | 拒绝；error envelope；Stream 不 emit | D1 |
| D11 | 多余字段、缺字段、参数非 Map | 拒绝（精确三键）；error envelope | D1 |
| D12 | 非 `onClipDone` 方法（status/openSettings/actions） | 原行为不变；`onClipDone` 不进入 action handler（recording handler 调用 0 次） | D1 |
| D13 | 旧 token（同 gen，新 active） | 丢弃；新 active/timer 不变 | D2a |
| D14 | 旧 generation（`event.gen < active.gen`） | 整条丢弃（gen 优先）；不改 active/timer | D2a |
| D15 | 同 token 不同 generation | 丢弃（gen 不匹配优先） | D2a |
| D16 | 重复 NATURAL（同身份两次） | 第一次清理并 cancel timer；第二次无 active → 幂等无副作用 | D2a |
| D17 | 重复 CANCELLED / CANCELLED 后迟到 NATURAL | 第一次清理；后续忽略 | D2a |
| D18 | 乱序：新 gen/token 事件先到，旧事件后到 | 新事件按当前 active 处理；旧事件不覆盖新 active；最终状态正确 | D2a |
| D19 | NATURAL 与 TIMEOUT 竞争（先 NATURAL；先 TIMEOUT 再 NATURAL） | 先到者清 active/cancel timer；后者无操作；TIMEOUT 不调用任何 MethodChannel | D3 |
| D20 | CANCELLED 与 TIMEOUT 竞争 | 先到者清理；后者无效；无重复清 | D3 |
| D21 | 新 reaction 替换旧（begin B 于 A active） | A timer cancel；A token 失效；A 迟到事件丢弃；B 独立计时；旧 timer 不触发 | D2a/D3 |
| D22 | Provider/controller dispose 后事件到达 | subscription 取消；timer 取消；active 清；后续事件无状态变更；无泄漏 | D2a/D4 |
| D23 | Native 不可用 / MissingPluginException | 注册 listener 不崩；无事件不伪造结束；现有 push/status 不变 | D1/D4 |
| D24 | 旧 Native 无 onClipDone | 无事件不崩；不把缺失当 natural；不创建 tokenless timer；旧状态/渲染不变 | D1/D4 |
| D25 | loop clip 启动 | 不创建 TIMEOUT；无事件不自动清；只接受显式 cancel/替换/dispose | D3 |
| D26 | tokenless 旧调用/旧包 | 不进入 clip lane；不创建 timer；不改 `PetStage` 旧 reaction/`PetState`；现有 442 回归 | D2a/D4 |
| D27 | 多 `PetOverlayChannel` / action handler 覆盖/重置 | 断言 handler 注册规则；`onClipDone` 绝不落入 actions；测试 tearDown 隔离 | D1 |
| D28 | 前后台切换（`foreground` 变 true/false） | 前台暂停 timeout、恢复按剩余时间；后台恢复不早于 deadline；现有 focus 测试不回归 | D3/D4 |
| D29 | Engine detach/attach（模拟 + 设备） | 旧 Engine 事件被 Native 拦截（Native 已有 N? 证据）；Dart 清理旧 active/subscription；新 Engine 重新可用 | D4 模拟 / D5 设备 |
| D30 | 快速连续点击/替换 | 每次 begin cancel 旧 timer；无残留旧回调；无重复结束；`pet_stage_test` 不回归 | D2a/D3 |
| D31 | 拖拽取消与自然结束竞争 | Native R5 顺序已测；Dart 一次取消、loop drag 不结束；旧事件不污染 | D2a/D3 + Native 283 |
| D32 | Overlay 销毁/重建 | Native 不发 CANCELLED（静默丢弃）；Dart 无事件不误报 natural；timeout 清理 | D3/D4/D5 |
| D33 | 发送成功 ≠ Dart 消费 | 断言 parsing/`SENT` 语义表；旧 Dart default success 不改变状态；文档记录 | D1 |
| D34 | 定时器泄漏/残留 | 每次 begin/replace/end/pause/dispose 后 fake timer 队列无残留；旧回调不触发 | D3 |
| D35 | 真机/设备（X9–X12、真实手势/窗口/Choreographer/后台） | 见 §9.4；**当前未执行，B1 阻塞** | D5 |
| D36 | `RunGenerationAuthority`：无 run→1；首 run→2；同 run 稳定；run 结束保持；新 run 增；切 target 增；无间隙不增；Provider 重建不丢；饱和不回 0 | 断言每次 current 与事件用 gen >0；与 Kotlin R2 样例一致 | D2b |
| D37 | Channel 应答语义：格式错 → error；合法过期/重复 → success；无 handler → notImplemented（隔离 channel 测试）；异常 → Native ERROR | 断言 reply envelope 类型与 Native 结果映射；不 panic、不重发 | D1 |
| D38 | TIMEOUT 公式：duration 2000→4500、2110→4610、0→2500；loop 无 timer；pause/resume 剩余；替换后旧 timer 无操作 | 断言 arm 时长与回调结果；无 600 常量；无 outbound MethodChannel | D3 |

---

## 8. 全生命周期风险表（与交付 7 核对）

| ID | 风险 / 触发条件 | 影响 | 现有保护 | 缺失保护 | 验证方法 | 阶段 / 门禁 |
|---|---|---|---|---|---|---|
| DR01 | 事件丢失：Native 失败/异常、Dart 未监听、旧 Native 无事件 | Dart lane 残留（若未来 active）或 Native 误判 | Native `ClipEventForwarder` 校验；`ClipChannelSender` 只诊断不重试 | Dart 无接收/无超时（待 D1/D3）；无 ack 语义区分 | D19/D24/D33/D37 | D1/D3 |
| DR02 | 事件重复 | 重复清理/误影响新 clip | Native `confirmShown` 清身份返回 null；`endReaction` 清 | Dart 无 active/ended 幂等（待 D2a） | D16/D17 | D2a |
| DR03 | 事件乱序（旧 gen/token 后到） | 旧事件清掉新 clip | Native validate + confirm 身份比较 | Dart 无 gen/token 比较（待 D2a） | D13–D15/D18 | D2a |
| DR04 | 过期事件污染：Provider 重建/新宿主 | 新动画被旧事件清 | Native producer 门控 + detach 清 clip | Dart 无 runtime/generation 权威（B3） | D22/D29/D36 | D2b / B3 |
| DR05 | generation 重置/回绕：无权威 attemptId、同会话无间隙重试 | 旧事件与新 clip 同 gen | 设计禁止时间戳/随机；R2 仅校验 >0 | 当前 Dart 无 generation 权威；R04 无间隙限制 | D36 跨端样本 | B3 |
| DR06 | Timer 泄漏/残留 | 旧 timer 清掉新 clip；资源泄漏 | 现有 Stage/Mood 各自 cancel；新 controller 需同 | 无 clip timer 实现；`PetOverlayChannel` 无 close | D34/D22 | D3 |
| DR07 | Provider 重建：Bridge/Stage 卸载重挂 | 重复 push/订阅丢失 | Bridge 监听 + Native `stateKey` 去重；root provider 计划 | 新 runtime 不存在；channel 无 dispose | D22/D28；现有 keepalive | D2b/D4 |
| DR08 | Channel handler 被覆盖：多 Channel 实例/重注册 | onClipDone/status 丢失 | 生产单例 provider；`_listening` 门控 | 无全局唯一检查；`setActionHandler(null)` 不卸 handler | D27 | D1/D4 |
| DR09 | Native/Dart 生命周期不同步：后台/窗口销毁/Engine detach | 等不到结束或错过清理 | Native teardown 丢弃/不回报；producer 门控 | Dart 无 detach/window 通知（B5） | D10/D28/D29/D32 | D4/D5 门禁 |
| DR10 | 旧包/旧 Native 兼容：tokenless 无事件 | 若把无事件当 natural 会误清；旧包时序被改 | Native B1-a/B3；tokenless 时序保留；`PetPack.visual` 可空 | Dart 新逻辑未实现 | D24/D26 + 442 | D1/D4 |
| DR11 | loop/one-shot 混淆 | loop 被 TIMEOUT 错杀；one-shot 不结束 | Native `reactionLoops` guard；drag loop 独立 | Dart 无 loop 标记（待 D2a） | D25/D26 | D2a/D3 |
| DR12 | still 误触发结束 | Native 冻结时 Dart 超时清 lane | Native `confirmShown` 拒绝 still；`clipElapsed` 冻结 | Dart 无精确 still 信号（仅 reduceMotion/foreground 近似；B4） | D7/D28 | D3 / B4 |
| DR13 | 快速连续点击/替换 | 旧 timer/旧事件清掉新 reaction | `PetStage._play` cancel；Native react 覆盖/身份失效 | Dart clip 层无 token/gen（待 D2a） | D21/D30 | D2a/D3 |
| DR14 | 拖拽取消 vs 自然结束 | 重复结束/误报取消 | Native R5 `DragReactionSequence` + confirm；Stage `_clearReaction` | Dart 无 token 化 drag/消费 | D31 + Native 283 | D2a/D4 |
| DR15 | 后台/前台切换 | Timer 节流导致早/晚过期 | `foreground` 进 PetState；focus 测试；Native evaluate HIDDEN/PAUSED | 无 Dart clip timer 后台策略（待 D3） | D28 | D3/D4 |
| DR16 | Overlay 销毁/重建 | Dart 以为 clip 仍 active 或错过取消 | Native `removeWindows` 丢弃 + reset；ticket 隔离 | Dart 无销毁通知（B5） | D32/D29 | D4/D5 |
| DR17 | 多个状态来源同时更新 | Mood/PetState/Stage `_reaction`/Native 各自不同步 | PetState 唯一业务投影；Stage 仅本页 | 无统一 Dart clip owner/consumer（B2） | D21/D26/D30 | B2 |
| DR18 | 测试覆盖不到真实设备 | WindowManager/Choreographer/Engine detach/真实触摸/后台 timer 未验 | JVM 283 + Dart 442 + fake channel | 无 pet instrumentation、无设备、CI 不跑分支 | §7 D35 | D5 |
| DR19 | Native `SENT` 被误当 Dart 消费 | 验收虚高/诊断误判 | `ClipChannelSender` 只在 success 记 SENT；`ClipEventForwarder` 注释 | Dart 旧版 default 返回 success；无消费 ack | D33/D37 | D1/D6 |
| DR20 | Kotlin/Dart 解析不一致（空白/NBSP/浮点） | 合法被拒/非法被收 | Native R2 严格；Dart `trim` 实测含 NBSP；Kotlin 测试含 NBSP 通过 | Dart 解析未实现 | D01–D12 | D1 |
| DR21 | B1/B2/B3 架构门禁未解除 | 只能做机制层；X9/X10 无法端到端；D14 无消费者可证明 | 本报告列出；冻结边界明确 | Native 无 token 源；Dart 无消费者；无 gen 权威 | §4 决策表 | 门禁 |
| DR22 | generation 语义错位/无 run 伪造 | 事件代次失效或 0 被 Native 拒 | R2 拒绝 0/负；B3-A 计数 ≥1 | 未批准 B3-A；同会话无间隙无法区分 | D36 | B3 |
| DR23 | 无消费者的“假接入” | 声称 D14 完成但无任何 UI/Native 变化 | 任务书要求标记阻塞 | 尚无批准消费者 | 代码审查/演示 | B2 |
| DR24 | Native 生产事件不可达（B1） | 阶段 4 无法真实触发 onClipDone；X9/X10 未验证 | Native 机制测试通过但生产 tokenless | Native 冻结；无 Dart→Native clip 通道 | §4.1 路径表 | B1 |
| DR25 | 旧 Dart 对 onClipDone 返回 success | Native 误记 SENT | 新版显式 case 后改善；旧版无法修 | 升级窗口期存在假阳性 | §3.2 #8 | D1/D6 |

---

## 9. 完整 Stage 4 实施总方案（交付 6）

> 本方案只提出，不执行。**未经 ChatGPT 独立审查并批准本方案与 B1–B3 决策，不得交给编码 AI 开工。**

### 9.1 阶段门禁（必须先决策）

| 门禁 | 当前状态 | 决策内容 | 阻塞的阶段 | 未获批的后果 |
|---|---|---|---|---|
| **G-B1** Native 生产事件源 | **阻塞**（生产全 tokenless，无 Dart→Native clip 路径） | 保持冻结（仅机制层）或另立 Native 架构项（需解冻/新协议） | D4、D5 | X9/X10/X12 未验证；不得宣称阶段 4 完成或 E3 闭环 |
| **G-B2** Dart 合法消费者 | **架构阻塞**（无 lane、无消费者） | 仅机制层（推荐）或批准修改 `PetStage` 等冻结展示层/新渲染器 | D4 | 不得创建无消费者 Controller 并宣称接入；D14 只能按 lane 自身清理测试 |
| **G-B3** runGeneration 权威 | **缺权威** | 批准 B3-A `RunGenerationAuthority`（初值 1、任新 run 实例自增、无 run 保持当前 epoch、root 持有）或另选 | D2b、D4、D5 | 生产无法给出合法 >0 generation；只能用测试注入身份 |
| **G-B4** still/paused 信号 | 部分缺失 | 接受近似（reduceMotion/foreground 暂停 + 文档限制）或另立 Native 信号 | D3 精确验收、D5 | TIMEOUT 可能与 Native 冻结/暂停不同步（仅清 lane、无业务副作用） |
| **G-B5** Engine detach/窗口销毁 Dart 清理入口 | 无 Dart 回调 | 接受仅 dispose/timeout 兜底，或另立本地生命周期钩子（不改 Channel 协议） | D4/D5 设备证据 | 设备级清理无法自动验证 |
| **G-B6** Channel 应答语义 | 本报告已给表 | 批准 §3.2 表（合法→success；格式错/未知 reason→error；无 handler→notImplemented） | D1 | 无法锁定测试断言与 Native 诊断语义 |

**若 G-B1、G-B2、G-B3 均不批准解冻：** 只能执行 D0–D1–D2a–D3（机制库+测试，且 D3 按近似暂停策略），D2b 不启动；D4/D5 不启动；最终状态必须是「Dart 阶段 4 机制层部分完成，未接入，E3 全链路未闭环」，**不得写成通过**。

### 9.2 允许与禁止范围

**允许（各阶段仅限列出的文件）：**

- 修改：`app/lib/pets/overlay_channel.dart`（仅新增 `onClipDone` case 与专用广播 Stream，不改 push/status/actions 既有行为）。
- 新增纯 Dart：`app/lib/pets/clip_done.dart`（事件模型/严格解析）、`app/lib/pets/clip_lifecycle.dart`（纯状态机/身份比较/替换/幂等）、`app/lib/pets/clip_timeout.dart`（策略与 timer 逻辑，可合并入 lifecycle）、`app/lib/pets/run_generation.dart`（仅 D2b 获批后）。
- 新增/修改测试：`app/test/pets/overlay/clip_done_test.dart`、`clip_lifecycle_test.dart`、`clip_timeout_test.dart`、`run_generation_test.dart`、扩展 `overlay_channel_test.dart` 与 `test/pets/overlay/fake_overlay_native.dart`（仅增加 `emitClipDone` helper）。
- 最终文档（D6）：`docs/pets/DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`、`DESKTOP_PET_ENGINEERING_SCOPE.md`、`DESKTOP_PET_RISK_REGISTER.md`。
- 仅当 G-B2 单独批准时：对应消费者文件（例如 `app/lib/ui/pets/pet_stage.dart`）才可进入 D4，且需在单独审批中列明精确 diff 范围；本轮计划不预授权。

**禁止（冻结，未批准不得改）：**

- Native `app/android/**`（B1 未批准时一律不动）。
- `app/lib/pets/pet_state.dart`、`pet_mood.dart`、`pet_signals.dart`、`pet_library.dart`、`pet_archive.dart`、`pet_pack_validator.dart`、`pet_pack.dart`；`app/lib/pets/pet_visual.dart` 与任何 `pet_presentation*`。
- `app/lib/ui/pets/pet_stage.dart` 等 Flutter 展示层（除 G-B2 单独批准）。
- `AndroidManifest`、Overlay Service 生命周期、`.github/**`、`main`、`ui-chuan-shui`、Phase 0/1 Renderer。
- 禁止：新增 `reactionToken`、第二 MethodChannel、TIMEOUT MethodChannel 事件、`presentationRevision`；cherry-pick `feat/pet-p1-p7`；用随机数/任意当前时间戳伪造 generation；把 `MethodChannel success` 描述为 Dart 消费成功或端到端完成；启动 Phase 0/1。

### 9.3 分阶段实施表（D0–D6）

#### D0 — 基线核验与测试脚手架（无生产代码）

- **前置条件：** HEAD `cea558f3`、工作区 clean、无代码变更；本修订方案获批准。
- **修改范围：** 无生产代码。可仅新增测试 helper `fake_overlay_native.dart#emitClipDone`（与 D1 同提交，或单列测试提交）。
- **不允许修改：** 所有生产/冻结文件。
- **自动化测试：** 重跑 Dart `test/pets`（442）、Kotlin pet（283）并记录命令/退出码/数量；`adb devices` 记录设备缺失。
- **验收：** 基线记录齐全、无冻结 diff、工作区 clean。
- **提交边界：** 若仅验证则无提交；如加入测试 helper 放 D1 提交内。
- **回滚：** 不适用/删除 helper。
- **可证明/设备：** 全部本地测试可证明；设备项未执行。

#### D1 — `onClipDone` 接收、严格解析与 Channel 应答（可执行，依赖 G-B6 语义确认）

- **前置条件：** D0 通过；批准 §3.2 表。
- **精确修改范围：**
  - 新增 `app/lib/pets/clip_done.dart`：`ClipDoneEvent { clipToken, runGeneration, reason }`、`ClipDoneReason`、`parseClipDoneStrict(Object?)`（非 Map/非精确三键/非法 token/非法 generation/非法 reason 抛 `PlatformException('invalid_clip_done')` 或返回错误结构，由调用方统一抛错）。
  - 修改 `app/lib/pets/overlay_channel.dart`：新增 `StreamController<ClipDoneEvent>.broadcast()` 与 `clipDoneEvents` getter；`_listen` 中 `case 'onClipDone'`：解析成功 `add` 并 `return null`；解析失败抛 `PlatformException`；**不得进入 `_actions`**；不改变 `status/voiceFallback/openSettings`。
  - 测试：新增 `clip_done_test.dart`（D01–D12、D37 解析侧）；扩展 `overlay_channel_test.dart` / `fake_overlay_native.dart` 的 `emitClipDone`，通过 `handlePlatformMessage` 断言 Stream、reply envelope（success/error）、action handler 0 次。
- **不允许修改：** 所有冻结文件；Native；`PetState`/`PetMood`/`PetSignals`。
- **自动化测试与验收：** D01–D12、D37 全绿；合法自然/取消各 emit 一次；空白（含 NBSP）/非整数/额外键/未知 reason 全部 error envelope 且不 emit；`onClipDone` 不进入 actions；现有 442 不回归；analyze 0 errors。
- **提交边界：** 独立提交 `feat(pet): Dart 阶段4 D1 接收并校验 onClipDone`（含测试 helper）。
- **失败回滚：** `git revert` 该提交；D1 独立，无后续依赖冲突。
- **可证明/设备：** 解析/Channel 可 JVM/Dart 单测证明；真实 Native 发送仍不可证明（B1）。

#### D2a — Clip 生命周期状态机（纯 Dart 机制，不接生产消费者；依赖 D1）

- **前置条件：** D1 完成；G-B2 保持「仅机制」或已批消费者；本阶段**不注册生产 Provider**（若 G-B2 未批）。
- **精确修改范围：** 新增 `app/lib/pets/clip_lifecycle.dart`：`ClipIdentity`（校验 token !blank、gen >0）、`ClipInstance`、`ClipVisualLane`、`ClipTokenSequence`（单调序号、root 注入）、`PetClipLifecycleController`（纯类：`begin/replace/onClipDone/endClip/expireLocally/pause/resume/dispose`，注入 timer/clock/identity 工厂；`onClipDone` gen→token 匹配；不引用 `PetState`/`PetMood`）。新增 `clip_lifecycle_test.dart`。
- **不允许修改：** 冻结文件；`overlay_channel.dart` 以外的现有 lib 文件；不建立无消费者 Provider/Widget 接线；不改 `PetStage`。
- **自动化测试与验收：** D13–D18、D21、D22、D26、D30、D34（timer 部分）；断言最终 lane 状态、无残留 timer、旧事件/重复/乱序无副作用、`PetState` 未触碰（可编译期/引用检查：新文件不出现 `PetState`）。现有 442 回归。
- **提交边界：** 独立提交 `feat(pet): Dart 阶段4 D2a clip 身份与生命周期状态机`。
- **失败回滚：** revert；纯新增文件，无外部接线。
- **可证明/设备：** 纯类语义可证明；生产接入不可（B1/B2）。

#### D2b — `runGeneration` 权威分配（门禁 G-B3；未批准不得开工）

- **前置条件：** D2a；B3-A 获批准；修改设计文档的语义说明随 D6 或本阶段记录。
- **精确修改范围：** 新增 `app/lib/pets/run_generation.dart`：`RunGenerationAuthority`（§4.3 算法；初值 1；仅对非空运行身份键变化自增；无 run 保持当前；饱和不回 0）；纯类，可接收 `PetRun`/target 快照参数，不修改冻结文件；新增 `run_generation_test.dart`。若需要 provider，仅定义 root provider 的只读包装，不接 UI（或留到 D4）。
- **不允许修改：** `pet_signals.dart`/`pet_mood.dart`/`pet_state.dart` 等冻结文件（只读消费，不改语义）；不得用随机/时间戳/历史 FNV。
- **自动化测试与验收：** D36 全绿；初值 1 >0；新 run 实例变化才自增；无 run 稳定且 >0；同会话无间隙不增（锁定限制）；Provider 重建不丢（root 模拟）；与 Kotlin `ClipEventForwarder.validate` 样例一致（int >0）。
- **提交边界：** 独立提交 `feat(pet): Dart 阶段4 D2b runGeneration 权威分配`。
- **失败回滚：** revert；无消费者。
- **可证明/设备：** 分配语义可单测；真实任务 run 边沿来自 `PetSignals` 的 read-only 适配需后续 D4 接线验证（受 B1/B2 门禁）。

#### D3 — 本地 TIMEOUT 策略与清理（依赖 D2a；G-B4 决定精度）

- **前置条件：** D2a；批准公式常量（2000 ms grace + 500 ms slack）与暂停近似策略（B4 若要求精确需先批准 Native 信号，否则记录残留）。
- **精确修改范围：** 新增 `app/lib/pets/clip_timeout.dart`（或并入 lifecycle）：`ClipTimeoutPolicy`（`NATIVE_PENDING_GRACE_MS=2000`、`DELIVERY_SLACK_MS=500`、`timeoutFor(durationMs, loop)`；loop 返回 null；duration 取 `PetAnimation.durationMs`；注入单调 clock/timer）；`pause/resume` 基于 `foreground`/`reduceMotion` 的输入（由调用方传布尔，不在本阶段直接读冻结 provider）；`expireClipLocally` 只清 lane；无 MethodChannel 调用。新增 `clip_timeout_test.dart`。
- **不允许修改：** 冻结文件；不调用 `invokeMethod`；不新增 Channel；不触碰 `PetStage`。
- **自动化测试与验收：** D19/D20/D25/D28（策略层输入模拟）/D34/D38；断言 2000→4500、2110→4610、0→2500；loop 无 timer；暂停恢复剩余；替换/迟到 timer 无操作；fake channel `invokeMethod` 调用 0；无 600 常量。
- **提交边界：** 独立提交 `feat(pet): Dart 阶段4 D3 本地 TIMEOUT 与清理策略`。
- **失败回滚：** revert；独立文件/测试。
- **可证明/设备：** fake clock 全可证明；真实 OS timer/后台节流/Choreographer still 不可证明（B4/设备）。

#### D4 — Runtime Provider 与消费者接线（门禁 G-B1 + G-B2；当前不可执行）

- **前置条件：** D1–D3；**B1 与 B2 均已获批准并明确消费路径**（仅机制批准时不进入本阶段）；确定 `PetClipRuntime` 生命周期与谁调用 `begin`。
- **精确修改范围（获批后）：** 新增 root `PetClipRuntime`（监听 `clipDoneEvents`、持有 `RunGenerationAuthority`/lifecycle、dispose 清理）；按批准范围接线消费者（若批准修改 `PetStage`，仅限该文件经审批的 diff）；不修改 `PetState`/Mood；不新增 Channel。
- **不允许修改：** 除单独批准外的所有冻结文件；无消费者时禁止以空 Provider 冒充接入。
- **自动化测试与验收：** Provider dispose/rebuild、事件流、D14 lane 清理、D22/D28/D29 模拟；旧 442 全回归；若有真实消费者，必须证明其读取 lane 且旧逻辑不受影响（截图/测试断言）。
- **提交边界：** 独立提交 `feat(pet): Dart 阶段4 D4 接入 clip 运行时`（获批后）。
- **失败回滚：** revert；保留 D1–D3 机制层不受影响。
- **可证明/设备：** Dart 层可证；Native 端到端仍依赖 B1 与设备。

#### D5 — 跨端与设备验证（门禁 G-B1 + 设备；当前不可执行）

- **前置条件：** D4 真实接线完成；Native 已按 B1 另行授权实现 tokenized 生产源（若未授权则本阶段不执行）；有 Android 设备/模拟器。
- **修改范围：** 默认不改生产代码；如新增 instrumentation/integration 测试则仅测试文件，独立提交；记录 logcat/录屏/测试输出。
- **不允许修改：** 冻结协议/文件；不得为过测改生产行为。
- **测试与验收：** X9（tokenized natural → Dart 恰好一次）、X10（拖拽打断 tap → Dart cancelled、旧 token 失效）、X11（旧包 tokenless 无事件）、X12（Engine detach 后旧事件不到新 Engine）；真实窗口销毁/重建、Choreographer、后台/前台、真实手势。**当前 B1 冻结：X9/X10/X12 未执行，不得标记通过。**
- **提交边界：** 若有测试代码/证据报告则独立提交（`test(pet): ...`）；不混入 D1–D3。
- **失败回滚：** revert 测试/不合并；设备证据注明失败原因。
- **可证明/设备：** 本阶段全部需设备/跨端证据；不能用 JVM/Dart fake 测试代替。

#### D6 — 文档、风险与最终回归（可执行，按已完成范围如实记录）

- **前置条件：** D1–D3（及已获批的 D2b/D4/D5）完成；明确最终状态口径。
- **修改范围：** `docs/pets/DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`（§11.3 Dart 状态/实现）、`DESKTOP_PET_ENGINEERING_SCOPE.md`（E3-Dart 任务/验收）、`DESKTOP_PET_RISK_REGISTER.md`（Dart 风险/状态、R31）；同步 Channel 语义、TIMEOUT 公式、guard/重试基线、测试真实数字；修正 `ClipEventForwarder.kt:3` 注释措辞仅在批准代码改动时做（需单独提交，否则文档说明）。
- **不允许修改：** 不得把未实施的 D4/D5/X9–X12 写成通过；不得改冻结文件。
- **自动化测试与验收：** 全量 Dart `test/pets`、`flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets`、Kotlin pet 回归；冻结 diff、工作区 clean；报告实际命令/退出码/数量。
- **提交边界：** 独立提交 `docs(pets): Dart 阶段4 D6 同步文档/风险与验收状态`（若拆多文档可按需但不得混入代码阶段）。
- **失败回滚：** revert 文档提交。
- **可证明/设备：** 本地测试可证明；CI/设备未执行如实写明。

### 9.4 跨端验证要求与当前状态

| 编号 | 场景 | 当前状态 | 阻塞/前提 |
|---|---|---|---|
| X9 | 原生 tokenized natural → Dart 恰好收到一次 | **未执行（不可达）** | B1：Native 无生产 tokenized 源 |
| X10 | 拖拽打断 tap → Dart 收到 cancelled，旧 token 失效 | **未执行（不可达）** | B1 |
| X11 | 旧包 tokenless → Dart 收不到任何 onClipDone | 仅可由 Dart 侧「无事件无状态」模拟；真实旧包跨端需设备/旧 Native | D5 / B1 非必需但需设备 |
| X12 | Engine detach 后事件不落到新 Engine | Native JVM 侧有 Producer 测试；Dart 侧无设备/Engine 证据 | D5 设备；B5 |

### 9.5 失败回滚策略

- 每阶段独立提交、可单独 `git revert`；阶段间以新文件为主，D1 对 `overlay_channel.dart` 的改动最小且可回滚。
- 任一阶段测试失败或发现冻结 diff：立即停止该阶段，不提交；保留工作区证据；不通过 skip/删除测试或 `--no-fatal-infos` 掩盖新增错误（注意：现有 analyze 的 CI 门禁命令为 `--no-fatal-infos`，必须同时记录详细 errors/warnings/infos 数量，不掩盖新增 error/warning）。
- 若实施中发现必须修改冻结文件：停止并提交影响分析/决策请求，不自行扩大范围。
- 不推送、不合并、不 reset/rebase/amend 已交付提交。

---

## 10. 冻结范围核对表（交付 7）

本轮复核未修改仓库：`git status --porcelain` 为空；冻结清单相对 `eb2a10b` diff 为空（0 字节）。阶段 4 建议允许范围见 §9.2；以下均为**禁止未经批准修改**：

| 范围 / 文件 | 状态（本轮） | 说明 |
|---|---|---|
| Native `app/android/app/src/main/kotlin/.../pet/**` | 无改动（R1–R6 已交付，阶段 4 不再改） | B1 若要解除需单独立项 |
| `PetSprites.kt`、`PetView.kt`、`PetState.kt`、`PetMood.kt`、`PetSignals.kt`、`OverlayMachine.kt` | 0 diff | 冻结 |
| `PetLibrary` / `PetArchive` / `PetPackValidator` / `Manifest` / Overlay Service 生命周期 | 0 diff | 冻结 |
| `app/lib/pets/pet_state.dart` | 0 diff | 禁止改；无 clip 字段 |
| `app/lib/pets/pet_mood.dart`、`pet_signals.dart` | 0 diff | 禁止改；只读使用 |
| `app/lib/pets/pet_library.dart`、`pet_archive.dart`、`pet_pack_validator.dart`、`pet_pack.dart` | 0 diff | 旧包兼容/解析冻结 |
| `app/lib/pets/pet_visual.dart` | 0 diff | 仅解析，无消费者；不得引入 P1–P7 presentation |
| `app/lib/ui/pets/pet_stage.dart` 及其他 Flutter 展示层 | 0 diff | 冻结（G-B2 单批除外） |
| `.github/**` | 0 diff | 不改 CI；不把本地测试说成 CI |
| `main`、`ui-chuan-shui` | 未触碰 | 主线冻结 |
| 协议禁止项 | 代码 0 处 | 无 `reactionToken`、无第二 MethodChannel、无 TIMEOUT 事件、无 `presentationRevision` |
| Phase 0 / Phase 1 Renderer | 未启动 | 门禁不变 |

---

## 11. 未解决问题与阻塞项（状态汇总）

| 项 | 内容 | 状态 | 需要的决定 |
|---|---|---|---|
| B1 | Native 无生产 tokenized reaction；Dart 无路径送 token/gen 到 Native | **阻塞** | G-B1：保持冻结仅机制层（推荐）或另立 Native 架构项 |
| B2 | Dart 无 clip visual lane 对象/Provider/真实消费者；`PetStage` 是独立 App 内展示 | **架构阻塞** | G-B2：仅机制层（推荐）或单独批准消费者（需解冻展示层） |
| B3 | 无 runGeneration 权威；`PetRun.since` 不可直接用；历史 FNV/0/600ms/revision 不兼容 | **待批准方案** | G-B3：批准 B3-A `RunGenerationAuthority` 或另选 |
| B4 | Dart 无可观测 Native `still`/`ValueAnimator.areAnimatorsEnabled()`/PAUSED 精确信号 | 部分缺口 | 接受近似（reduceMotion/foreground）或另立 Native 信号 |
| B5 | Dart 无 Engine detach/window destroy 回调 | 缺口 | 接受 dispose/timeout 兜底或另立本地生命周期钩子 |
| B6 | Channel 应答语义与旧 Dart 假 SENT | 已给表 | 批准 §3.2；D6 文档写明限制 |
| B7 | 无 Android 设备、无 pet instrumentation、CI 不跑本分支 | 证据缺口 | 后续设备/CI 授权 |
| B8 | `pet_visual.dart:7` 引用不存在的 `pet_presentation.dart`；风险/文档历史引用 | 文档残留 | D6 同步说明历史来源，不得当作已实现 |

**状态口径（本轮结束时）：**

- **E3 Native 阶段 1–3：** 有条件通过（沿用 R6；设备级/Plugin 集成与真实手势待补证）。
- **E3 Dart 阶段 4：** **挂起，未实施**；B1/B2/B3 为门禁，未批准前不得开工。
- **E3 全链路：** **尚未完成，不得宣称闭环。**
- **桌宠 Phase 0 / Phase 1：** 门禁不变，不因本轮解除。
- **远端：** 未推送；本地 ahead 10 / behind 0；远端 HEAD 仍 `cd9ef203`。

---

## 12. 证据包目录与文件 SHA-256

**目录：** `/workspace/e3-dart-stage4-recheck-evidence/`

| 文件 | 内容 | SHA-256 |
|---|---|---|
| `baseline-and-ahead-behind.txt` | 分支/HEAD/tree/status/命令原始输出、ahead/behind 双向、远端、提交链与父子核验、diff stat | `39cd6fcc149f40f8f8eb1846822ab4dc16eb7da6bd7dd7d9e5efc937f32d4015` |
| `b1-production-reactions.txt` | 全部 `react` 调用点、react 定义、DragReactionSequence、PetPush/Plugin/PetState no-clip 证据、removeWindows | `1ea754ecbde941b0abb82fd6f5eea71838a63ac6987bf99a0c47b08f97fb4ba3` |
| `b2-dart-display-ownership.txt` | PetStage/PetState/PetVisual 消费检索、无 presentation 符号、字段清单 | `1c65180dce5739ca3045e4993aea899d9e036775111032a5f5a3513a17831765` |
| `b3-run-generation.txt` | PetRun/since/运行边沿/快照、mood 选 run、历史 22e85e6f FNV/controller/600ms/revision | `d1737fa6e6e330113e56c08c09369611c1062ee9f969b6f40edf0dee18ec6315` |
| `native-timeout-facts.txt` | FrameClock tokenized/confirm/still、Coordinator 重试常量与放弃、still/animationsOn、PAUSED、fixture 时长、durationMs/playOf | `86a878f3862bd1ea1da31969232843f5b07430449388709a368ebb771bbd0b64` |
| `channel-semantics-source.txt` | Flutter `_handleAsMethodCall` 源码、Dart 现有 handler/actions、Native Forwarder/Sender | `5386681ea4e4c89bf7dcc598ac21525be42b5bb4816cdf206fc6028b167ee66f` |
| `dart-pet-tests.log` | 本轮 `flutter test test/pets` 原始日志（442 passed） | `4f53d1437a0b4d25c6f9928128589fd31d7b30a6282cdb568464a71190447f63` |
| `dart-pet-analyze.log` | 本轮 `flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets`（0/0/19，exit 0） | `165730bb943378060b656fd0935261c396737e083a849d753c9ca8615c7d2332` |
| `kotlin-pet-tests.log` | 本轮 Kotlin pet 测试日志（26 类 283 tests，exit 0） | `c0c1359b84c6cbf83efbb842e62a6635e83b495351d2a3c21abfb72bc68ca443` |
| `flutter-version.json` | Flutter 3.50.1 / engine revision | `ca7e2c225acad053bf48a5c134e648d788a0cb3d4efbf434d35dda6da9aff0ef` |
| `command-results.txt` | 命令退出码/测试数量/设备状态/基线摘要 | `f75f61bf21e1f783ec3ed0004da5b28a5488d5d61992ce2db8a516b56c8a1d7d` |
| `frozen-diff-vs-eb2a10b.txt` | 冻结清单 diff（0 字节） | `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` |
| `git-status.txt` | `git status --porcelain`（0 字节 = clean） | `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` |
| `SHA256SUMS.txt` | 上述文件 `sha256sum` 清单（不含自身） | — |

**未执行/未生成：** Android instrumentation、真机录屏/logcat（`adb devices` 空）；阶段 4 代码/测试（本任务只读未实施）；GitHub Actions（分支不触发且未推送）。**不得将本地测试描述为 CI 或设备验证通过。**

**最终审计状态：** 修订报告完成；等待 ChatGPT 独立审查并决定 B1–B3（及 B4–B6）后，方可进入编码阶段。
