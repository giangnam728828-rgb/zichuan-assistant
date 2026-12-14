# E3 Dart Stage4 架构决策与全周期实施方案 Rev.4

**日期：** 2026-12-15
**性质：** 定向架构修订（只读）；未修改任何生产代码、测试、项目文档或协议文件，未创建/修改提交，未推送/合并/发布，未启动 Phase 0/1
**仓库：** `/workspace/repo`
**分支：** `feat/pet-integration-prep`
**审计 HEAD：** `cea558f3d535c6cc0acec1d42f69675fd4e1ee2e`
**远端：** `origin/feat/pet-integration-prep` = `cd9ef203a178c006cc707e3c32551c0d331d6726`
**关系：** 本地 ahead 10 / behind 0；工作区 clean
**结论摘要：** 保留 Rev.3 已确认的核心架构（Native 执行、Dart 授权、`requestClip → grant → tokenized playback`、失败回退 tokenless、独立 `OverlayClipRuntime` 不接入 PetStage、`RunInstanceKey + RunGenerationAuthority`、Native 活动时钟驱动 Dart 活动预算、无第二 Channel/TIMEOUT 事件/`reactionToken`/`presentationRevision`、S1–S14 顺序），针对 Rev.3 审查提出的六个 P0 与四个 P1 做定向修订：**P0-1** 时钟字段改为精确定义的 `activeClipToken + clipClockRunning + statusVersion + windowEpoch`；**P0-2** 冻结完整 `requestClip`/grant/`onClipRequestSettled` 协议与双方一致校验/样本；**P0-3** 采用 **Provisional Grant + Settle 确认 + TTL** 消除 150ms 超时幽灵 active；**P0-4** 明确 root ProviderContainer 所有权，Bridge 卸载不销毁 Runtime；**P0-5** 明确初始 status/查询与事件乱序/静默/失败语义与统一预算算法；**P0-6** 证明 `RunInstanceKey` 稳定性并统一 generation/token 溢出 fail-closed；**P1-1..P1-4** 全部闭合。Rev.4 仍需 U1/U2/U3 解冻批准，**未批准前不启动 S3、不改 Native、不开始生产实现**。

---

## 0. Rev.3 → Rev.4 修订对照与 P0/P1 关闭状态

### 0.1 Rev.3 → Rev.4 对照表

| 问题/主题 | Rev.3 状态 | Rev.4 修订位置与结论 |
|---|---|---|
| P0-1 Native 活动时钟语义 | `clipClockRunning` 公式使用 `looping`，未区分 overlay loop 与 reaction loop，未证明 one-shot/ drag loop | §2.3 核对源码；§7.6 新增 `activeClipToken`/`clipClockRunning`/`statusVersion`/`windowEpoch` 精确语义；§8.3 场景真值表；S8 修改 `PetOverlay.kt` 与 `FrameClock.kt` 只读 getter、`ClipFrameCoordinator.Host.onClipCleared`；T37/T38/T40 等验证 |
| P0-2 requestClip/grant 协议 | 字段/校验/样本不完整，未冻结 reject/多余字段/迟到重复规则 | §7.2–§7.7 完整 schema、严格校验、固定 reject、exact-key、requestId 生命周期、样本 P01–P20；S4/S6 实现；T26/T33–T36/T39 等 |
| P0-3 150ms 超时竞态 | Dart 创建 active 后可能残留幽灵 active | §4.5 方案比较；§7.4/§8.1/§8.2 引入 **Provisional Grant + `onClipRequestSettled` + `GRANT_CONFIRM_TTL_MS=600` + 单决策 broker**；S5/S6 实现；T33–T36/T45 |
| P0-4 Runtime/Bridge/Provider 生命周期 | “Bridge 卸载即 dispose”与“root 非 autoDispose”矛盾 | §8.4 独立生命周期所有权表；`runGenerationAuthorityProvider`/`overlayClipRuntimeProvider` 为 root non-autoDispose，ProviderContainer 拥有；Bridge 仅触发首次读取，卸载不销毁 Runtime；S5/S6/S7、T21/T22/T16/T29/T43/T44 统一口径 |
| P0-5 初始 status 与预算同步 | 仅说 seed status；未处理查询/事件乱序、静默误判、失败 | §7.6/§7.8/§7.9：`statusVersion` 单调、查询/事件版本比较、静默≠失联、仅显式查询失败进入 unhealthy 并按 grace 清理；`ensureStatus(80ms)` 在授权前确保状态；统一预算算法；S4/S5/S9 实现；T39–T42 |
| P0-6 RunInstanceKey 稳定性 | 规则存在但未验证快照/since/name/溢出细节 | §2.5 源码核实；§7.1 规范化 `[kind,id]`（不含 relay name）、attemptId 优先、since 来源/快照保留/替换、缺失降级、饱和 fail-closed；S3 实现；T09–T11/T46/T47 |
| P1-1 Tap 替换与 Drag 取消 | 仅结论式 | §6.2/§8.3 沿真实 `onDragStart → dragReactions.begin → cancelAndPublish/react` 核对；T48 精确事件计数（替换 0，drag 打断 1，drag 自身 0，removeWindows 0） |
| P1-2 同步 reloadPack | 未覆盖相同 packId 的重载 | §2.3/§2.6/§7.6/§8.4：`removeWindows()` 递增 `windowEpoch`；`reloadPack/ensurePack` 替换 loaded 后 `removeWindows()`，Dart 以 `windowEpoch` 变化 + `activeClipToken` 清旧 active；T42 |
| P1-3 非法请求与旧 active | 未区分合法新请求/非法/拒绝/旧请求 | §7.2/§8.2：非法请求不改旧 active；合法新请求先清旧再授权；拒绝/超时/fallback 不留 active；stale/duplicate requestId 不影响新 active；T35/T36/T38 |
| P1-4 测试定义与一致性 | 多处表述冲突 | §12 统一 T01–T48；允许只读观察 `PetState/Signals`、禁止修改冻结文件；明确 Authority holder；统一预算算法只定义于 §7.9；区分证明层级；T47 token overflow |
| Rev.1/Rev.2/Rev.3 差异 | 附录仅有简要 | 附录 A 增加 Rev.3→Rev.4 逐项差异 |

### 0.2 P0/P1 逐项关闭状态

| 项 | 关闭状态 | 结论摘要 | 仍需代码/设备验证 |
|---|---|---|---|
| P0-1 | **设计已解决（待实现验证）** | `clipClockRunning` 仅在「tokenized one-shot 存在 + overlay render loop 运行 + SHOWN + 非 dimmed/systemShown/companion + animationsOn + ticket alive」为 true；拖拽 loop `activeClipToken=null` → false；one-shot tap 正常 true | S8 JVM/Dart + S11 真机 logcat/status |
| P0-2 | **设计已解决（待实现验证）** | 完整 schema、exact-key、严格类型/范围、固定 reject、requestId 单调与 pending 关联、双方样本 | S4/S6 契约测试 |
| P0-3 | **设计已解决（待实现验证）** | Provisional → settle started/fallback 或 status 匹配 → Active；TTL 600ms 兜底；Native 单决策 broker；迟到/重复 grant 无效 | S5/S6/S10 + 设备 |
| P0-4 | **设计已解决（待实现验证）** | root ProviderContainer 拥有 runtime/authority；Bridge 卸载不销毁；container dispose 全清理；Native producer 独立所有权 | S5/S10 widget + 双 Engine instrumentation |
| P0-5 | **设计已解决（待实现验证）** | 四字段 status、`statusVersion` 顺序、查询 80ms、静默不清理、显式失败 grace、预算暂停/恢复/去重/回调复核 | S5/S8/S9 + 设备 |
| P0-6 | **设计已解决（待实现验证）** | RunInstanceKey 规范化与来源验证；attemptId 优先；缺失降级；generation/token 饱和 fail-closed；R04 保留 | S3 单测 + S10 |
| P1-1 | **设计已解决** | 真实 drag 链已核对（引源码行号）；Tap 替换 0 cancelled、drag 打断 1、drag 自身 0、removeWindows 0 | S6/S7 JVM + T48 + 设备 |
| P1-2 | **设计已解决** | 新增 `windowEpoch`（status 附加字段）解决同 packId reload；不改 CANCELLED 语义 | S7/S8 + T42 + 设备 |
| P1-3 | **设计已解决** | 合法新请求先清旧；非法请求不改旧；拒绝/超时不保留 active；旧 requestId 不影响新请求 | S5/S6 + T35/T36/T38 |
| P1-4 | **设计已解决** | 统一生命周期/预算/测试矩阵/证明层级/溢出/owner 表述 | S1–S14 执行时遵循 |

> “设计已解决”仅指本报告中的协议与状态机无歧义；**不表示代码已实现或测试已通过**。Rev.4 完成后仍须人工/ChatGPT 针对性复核并批准 U1/U2/U3，才允许 S3 起编码。

---

## 1. 审计基线与证据索引

### 1.1 本轮重新核验（原始命令/输出）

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

提交链 `git log --format='%H %P %s' -11` 保持：`cd9ef203` → `c041b409` → `000b7a91` → `1ebc058b` → `eb2a10b8` → `5ad9ec39` → `4c21ebee` → `95457ec0` → `650cfe69` → `d8bd9f84` → `cea558f3`；远端仍 `cd9ef203`。

### 1.2 本轮重新执行测试基线

```text
$ cd app && DSH_TEST_FONT_DIR=/usr/share/fonts/opentype/noto flutter test test/pets
01:11 +442: All tests passed!   DART_TEST_EXIT=0
$ flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets
19 issues found. (ran in 2.3s)  ANALYZE_EXIT=0; errors=0 warnings=0 infos=19
$ cd app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"
BUILD SUCCESSFUL in 4s  KOTLIN_EXIT=0
KOTLIN_PET classes 26 tests 283 failures 0 errors 0 skipped 0
$ adb devices
无设备
```

**仅为 Rev.4 前回归基线，不是 Stage4 已实现证据。** CI 不触发本分支（`.github/workflows/android.yml:10` 仅 `main`/`ui-chuan-shui`/tags；pet 门禁 249-266 无 instrumentation）；`androidTest` 仅 3 个 phone/shell 文件；`integration_test` 仅 `ios_engine_check.dart`。

### 1.3 证据包目录（`/workspace/e3-dart-stage4-rev4-evidence/`）

| 文件 | 内容 |
|---|---|
| `baseline.txt` | 分支/HEAD/status/ahead-behind/远端/冻结 diff/log |
| `p0-1-4-native-clock-lifecycle.txt` | FrameClock 字段/guard、PetOverlay loop/tick/still/animationsOn、evaluate、status/publishStatus、Coordinator pending abandon、removeWindows/reloadPack/ensurePack |
| `p0-4-5-6-dart-ownership-status.txt` | Provider 声明与挂载、Channel `_listen`、PetOverlayBridge、PetRun/since/_HostRuns 快照、HostRef encode、PetSignals provider |
| `p1-l1-2-lifecycle-drag.txt` | onDragStart→dragReactions.begin→react/cancel 链、onPoke/companion、plugin attach/detach、producer gate、Flutter `_handleAsMethodCall`、fake native |
| `dart-pet-tests.log`、`dart-pet-analyze.log`、`kotlin-pet-tests.log`、`flutter-version.json`、`adb-devices.txt`、`command-results.txt`、`SHA256SUMS.txt` | 本轮重新执行的日志与清单 |

---

## 2. 当前架构事实（逐项源码核实）

### 2.1 Surface 与状态

| Surface | 输入/驱动 | 状态容器 | 是否消费 `onClipDone` | 证据 |
|---|---|---|---|---|
| Native Android Overlay | `push(PetState)` + 悬浮窗手势 | `PetOverlay` / `PetPlayer`（`FrameClock`）/`ClipFrameCoordinator` | 否（是生产者） | `PetOverlay.kt:799-821`；`FrameClock.kt:140-236` |
| Flutter `PetStage`（App 内） | `petScopedStateProvider` + 本地点击/拖拽 | Widget 局部 `_reaction`/`_reactionTimer` 等；`_play` 用 `pack.playOf` | **否**（Rev.4 继续不接入） | `pet_stage.dart:724-740,744-820,856-895` |
| WebView Companion | `companionView?.tap(x,y)` 拦截 `onPoke` | WebView JS stage | 否；Native sprite 不启动 reaction | `PetOverlay.kt:1269`；`CompanionFloatView.kt:127-130` |

### 2.2 生产 reaction 链（全部 tokenless）

- 全仓 `grep "\breact("`：仅 `PetOverlay.kt:231`（drag 配置）、`799`（定义）、`1269`（tap）与 `FrameClock.kt:140` 定义。
- Tap：`onPoke`（`PetOverlay.kt:1264-1269`）→ `companionView?.tap(x,y) ?: react(kind, loop=false)` → `react`（799-805）→ `pack.reaction(kind, Random)` → `player.react(a, loop, uptimeMillis, clip=null)` → `restartLoop()`。
- Drag：`onDragStart`（1189-1208）→ 设置 dragging 等 → `dragReactions.begin()`（1206）→ `DragReactionSequence.begin()` 先 `cancelAndPublish()`（`onDragStart` 配置 `cancelAndPublish={cancelReaction(notify=true)}`, 230）再 `startDragReaction={react("drag", loop=true, random=false)}`（231）；`onDragEnd` 1233/`onDragCancel` 1256 → `dragReactions.end()/cancel()` = `cancelAndPublish()`；drag 为 tokenless loop。
- 替换：Native `react()` 直接 `player.react` 覆盖旧 reaction，不调用 `endReaction`；因此 tap 替换 tap 静默无 CANCELLED。
- `removeWindows()`（1024-1052）：`windows.retire()`、`stopLoop()`、移除窗口、`player.endReaction()`（**丢弃返回值**）、`clips.reset()`；无 CANCELLED。
- `PetPush.fromMap`（`OverlayPolicy.kt:174-215`）无 clip 字段；`PetOverlayPlugin.onMethodCall`（110-145）无 react 命令；Dart `PetState.toMap`（`pet_state.dart:360-375`）无 clip；`PetOverlayChannel.invokeMethod` 无 clip 启动命令。

### 2.3 Native 时钟/暂停/生命周期事实（P0-1/P0-4）

1. **两个 loop 概念不同：** `PetOverlay.looping` 是 overlay 渲染循环开关（`startLoop()` 824-835 设 true，`stopLoop()` 843-845 设 false；`tick()` 867-873 检查 `looping` 并设 `player.still = !animationsOn()`）；`FrameClock.reactionLoops` 是 reaction 是否 loop（`react()` 140-148 写入；`confirmShown()` 169-185 拒绝 loop；`frame()` 201-236 对 loop 不 pending/不自然结束）。
2. **Tokenized 状态私有：** `FrameClock` 的 `reaction`/`reactionClip`/`reactionLoops`/`reactionPending`/`still` 使外部无法直接读 token/one-shot 状态；目前只能通过 `PetPlayer.frame`/`confirmShown`/`endReaction` 交互（`FrameClock.kt` 106-115, 140-236）。**U1 需增加只读 getter**，不改行为。
3. **`still` 来源：** `player.still = !animationsOn()` 仅在 `tick()`（870）；`animationsOn() = machine.last?.reduceMotion != true && ValueAnimator.areAnimatorsEnabled()`（1136）。`clipElapsed` 在 `still` 冻结（`FrameClock.kt:188-199`）；`frame()` 在 still 返回首帧、`pending=null`（201-215）。`PAUSED` 只是 `stopLoop()`（`evaluate` 518-524），不冻结 `clipElapsed`；`HIDDEN` 走 `removeWindows()`（514-517）。`SHOWN` 时若 `dimmed`（仅 `userPaused`）、`!systemShown` 或 `companionView != null` → `stopLoop()`，否则 `startLoop()`（525-543）；`evaluate` 每 2s（`POLL_MS=2000`, 104）在 SHOWN 时重跑（549-554）。
4. **One-shot 与 drag loop：** `playReaction(anim, false, clip)` 的 `loop=false` 只影响 `reactionLoops`，不影响 `PetOverlay.looping`；正常 one-shot tap 在 SHOWN 且 `loop=true (overlay)`、`still=false` 时 tick 正常推进。drag 的 `loop=true` 是 `reactionLoops=true`，且 `clip=null`，不是 tokenized clip。
5. **Pending 放弃无事件：** `ClipFrameCoordinator.pendingShowFailed`（118-145）在 20 次总尝试失败后 `diagnose("clip_pending_abandoned...")`、`player.endReaction()`（丢弃）、`pendingClip=null`、`drawBase(schedule)`，**不触发 `onClipEnd`/不通知 PetOverlay**；此时 `reactionClip` 变 null，但现有 `status` 没有活动 token 字段。
6. **Reload 同 packId：** `reloadPack(id)`（330-346）若 id==当前 pack：`ensurePack(id, size, reload=true)`（724-769）→ 加载完成后 `loaded?.release(); loaded=新; loadedKey=key; stateKey=null; if (petView != null) removeWindows()`（758-765）→ `evaluate()`。`removeWindows` 清 player/clip，但 `evaluate` 紧接着可重新 attach 窗口；`publishStatus` 仅在 evaluate 末尾调用（555），**可能不会出现 `windowAttached=false` 的中间 status 事件**；因此必须新增 `windowEpoch`（removeWindows 每次自增）。
7. **Status 现状：** `status()`（419-458）无 `statusVersion/windowEpoch/activeClipToken/clipClockRunning`；`publishStatus()`（558-564）只在 `s != lastStatus` 时通过 `listener?.onStatus(s)` 发送；`attachProducer`（278-284）先 `resetProducer()` 后 `listener=nextListener; lastStatus=null`，所以 attach 当下不会推初始 status（需 Dart 主动 `status()` 或后续 evaluate/poll）。
8. **Producer/plugin 生命周期：** Plugin attach（`PetOverlayPlugin.kt:52-97`）attachProducer 后建 sender/forwarder 并设 handler；detach（99-107）`channel.setMethodCallHandler(null)` → `clipForwarder=null` → `detachProducer(token)`（`PetOverlay.kt:288-292`：`listener=null; resetProducer()`）→ `resetProducer`（294-312）最终 `removeWindows()+evaluate()`；`ownsProducer(token)` 是转发门控。

### 2.4 Dart Provider / Bridge / Channel 事实（P0-4/P0-5）

- App 根为 `ProviderScope`（`main.dart:54`），没有自定义 `ProviderContainer` 销毁钩子；默认 Riverpod Provider/NotifierProvider **非 autoDispose**，一旦创建即存活到 ProviderContainer 销毁（无显式 `autoDispose` 标注）。
- `petOverlayChannelProvider` 是普通 `Provider<PetOverlayChannel>`（`overlay_channel.dart:417`），无 dispose；`_listen()`（374-393）仅由 `statusChanges`/`settingsRequests`/`setActionHandler` 触发且 `_listening` 只执行一次；`setMethodCallHandler` 安装后，`setActionHandler(null)` 只清 `_actions`，**不卸载 handler**。`_listen` 的 `default: return _actions?.call(call)` 会把未知方法（旧 Dart 的 `onClipDone`/`requestClip`）交给 actions。
- `petOverlayBridgeProvider` 是 `Provider<void>`（`pet_overlay_bridge.dart:25`），`PetOverlayBridge` widget（44-84）与 `PetStage:178`/`home_shell:463`/`web_home:214` 的 `ref.listen` 挂载；Bridge widget `dispose` 只清 `_channel.voiceFallback`（70-73）。
- `petStateProvider`（`pet_signals.dart:680`）= `petScopedStateProvider(global)`；`petSignalsProvider`（562）返回 `PetSignals`（含 `runs`）；`petRunsProvider`（471）为 `NotifierProvider<PetRunsController,List<PetRun>>`；`petClockProvider`（34）是 `DateTime.now` 墙钟。
- `PetOverlayStatus`（`overlay_channel.dart:40-140`）当前无新字段；`PetOverlayStatus.fromMap` 对可选字段缺失安全。

### 2.5 `PetRun.since` / 快照 / Host 规范化事实（P0-6）

- `PetRun`（`pet_mood.dart:67-95`）：`host`(HostRef), `sessionId`, `subagent`, `root`（顶层会话，默认 sessionId）, `since`(DateTime?), `title`；`==` 包含全部字段；无 `attemptId`。
- `HostRef`（`hosts_state.dart:33-73`）：`kind`(local/ssh/relay), `id`, `name?`；`==`/`hashCode` **只看 kind+id**；`encode()`（48）是 `jsonEncode({'kind','id', if name!=null 'name'})` —— **name 变化会改变 encode 但不改变身份**；规范化必须用 `[kind.name, id]` 而非 `encode()`。
- `_HostRuns._running`（`pet_signals.dart:301`）是 `Map<String, DateTime?>`：
  - `SessionStatusEvent(sessionId, running)`（340-351）：若 `running == _running.containsKey(id)` 直接 return；`running=true` 时 `_running[id] = clock()`（设备/测试时钟），`false` 时 remove；`onChange()`。
  - `SessionRemovedEvent`（359-366）：移除 `_running` 并通知。
  - `_list()` 快照（384-405）：先保存 `was = {..._running}`；随后对 `list` 中 `s.running && !_statusDuringList.contains(id)` 用 `was[id] ?? s.updatedAt`（385-391）——**已知 running 会话保留原 since，不用新 updatedAt 覆盖**；只有无本地记录的运行会话才用 `s.updatedAt`；期间收到新状态事件的会话优先 (`changedStatus`)。这意味着普通快照刷新不改变 since；但 `_HostRuns` 重建（host 重连/Provider重建）或会话消失后重现时，since 可能来自 `updatedAt` 或新 `clock()`，与旧值不同 → key 变化。
  - `runs`（319-327）按 `_running.entries` 构造，`root=_root(key)` 沿 `_info[parentSessionId]` 向上最多 8 层（311-317）；`_info` 后加载可能改变 subagent 的 `root` → key 变化（保守自增）。
  - `petMood` 的 `recent` 选择（745-753）用 `since` 最新顶层 run，说明 `since` 是「最近开始时间」语义。

### 2.6 Drag 取消真实链与 reload 事实（P1-1/P1-2）

- 真实链：`PetOverlay.petListener.onDragStart`（1189-1208）设置状态 → `dragReactions.begin()`（1206）→ `cancelAndPublish()`（230）→ `cancelReaction(notify=true)`（808-811）→ `player.endReaction()`（`FrameClock.kt:154-167`：若 `reactionClip != null` 返回 `ClipEnd(CANCELLED)` 并清 state）→ `publishClipEnd`（813-821）→ `ClipEventForwarder` → `onClipDone`；随后 `startDragReaction`（231）→ `react("drag", loop=true, random=false)` → tokenless。`onDragEnd`/`onDragCancel` 仅对 tokenless drag 调 `cancelReaction` → `endReaction()` 返回 null → 无事件。因此「tap 被 drag 打断」恰好 1 次 cancelled；tap 替换 tap 0 次；drag 自身 0；removeWindows 0。
- 同 packId reload：见 §2.3 第 6 点；`reloadPack` 加载后调用 `removeWindows()`（丢弃 endReaction/clips.reset）然后 `evaluate()` 可能立即重新显示，status 中间态可能缺失；必须靠 `windowEpoch`。

---

## 3. B1–B8 独立裁决（Rev.4 最终）

| 编号 | 最终裁决 | 关键修订（相对 Rev.3） | 解冻 |
|---|---|---|---|
| **B1** | 保留 **Request-Grant**：仅 tap（`tapLeft`/`tapRight`）走 `requestClip`；Dart 独占 `ClipIdentity`；Native 单决策 broker（150ms 超时）回退 tokenless；drag 保持 tokenless | 新增 **Provisional Grant + `onClipRequestSettled` + TTL 600ms**，解决超时竞态；协议完整冻结（§7）；broker 严格 current-pending 关联 | U1+U2 |
| **B2** | 保留独立 **`OverlayClipRuntime`**；不引入历史 `PetPresentationController`/Adapter；`PetStage` 不接入；Native Overlay 是唯一渲染消费方；两个 surface 只共享 `PetState`/`runGeneration`，不共享 clipToken | 明确 Runtime 允许只读观察 `petStateProvider`/`petSignalsProvider`/`currentPetPackProvider`；禁止修改冻结业务模块；Runtime 生命周期由 root ProviderContainer 拥有（§8.4） | U2 |
| **B3** | 保留 **组合身份**（`RunInstanceKey` + `RunGenerationAuthority`）；无 FNV/时间戳/随机；R04 限制保留 | 明确 host 规范化用 `[kind,id]`（不含 name）；attemptId 优先；since/updatedAt 来源与快照稳定性证据；缺失/降级；饱和与 token 序列溢出均 fail-closed（§7.1） | U2 |
| **B4** | 保留 **Native 活动时钟驱动 Dart 活动预算**，但精确化：`status.clipClockRunning` + `status.activeClipToken` + `status.windowEpoch` + `status.statusVersion`；one-shot tap 正常时 `clipClockRunning=true`；drag loop `activeClipToken=null` 不消耗预算；PAUSED/still 暂停；HIDDEN/reload 清理 | 解决 Rev.3 字段语义模糊/未证 one-shot/拖拽；新增 `removeWindows` epoch 与查询/事件排序；正常静默≠失联，仅显式失败 grace 清理；统一预算算法定义于 §7.9 | U1+U2 |
| **B5** | 保留退出路径原则；细化每条路径的清理者与信号；不假设 CANCELLED；`windowEpoch`+`activeClipToken`+`windowAttached` 覆盖 same-packId reload/window rebuild；Engine detach producer gate | 补齐 same-packId reload、pending grant reset、settle 失败、Dart dispose/容器销毁 | U1+U2 |
| **B6** | 保留成套 APK 升级（无版本握手）；`ClipChannelOutcome { SUCCESS_ENVELOPE, NOT_IMPLEMENTED, ERROR_ENVELOPE }`；新增 `onClipRequestSettled` 与 status 字段；`onClipDone` 三键不变；old Dart 假 SENT 由无 grant 不启动 tokenized 消除 | 完整协议/应答表（§7.10）；新增 `requestClip` 拒收/错误区分；provisional settle 语义 | U1+U2 |
| **B7** | 保留 5 层测试；Rev.4 矩阵扩展为 **T01–T48**（T01–T32 修订 + T33–T48 新增）；明确 JVM、Dart fake、MethodChannel、Android instrumentation、真机各自证明边界；Fake BinaryMessenger/JVM 不得冒充真实双 Engine 设备验收 | 新增 P0-1..P0-6/P1-1..P1-4 对应测试；统一矩阵引用；诚实记录设备/CI 缺口 | 无（不改 CI） |
| **B8** | 保留历史冲突清单；Rev.4 增加 Rev.3→Rev.4 差异；`pet_visual.dart:7` 可选 U4；文档/注释在 S13 同步 | 补充 `ClipEventForwarder.kt:3` 注释、状态字段新增需写入 E3 设计/SCOPE/RISK | U3（+U4 可选） |

---

## 4. 架构方案比较与最终身份/时钟设计

### 4.1 B1：Native 生产事件源（保留 Request-Grant，补充竞态方案）

| 方案 | 身份所有权 | 时序/调用链 | 失败/竞态 | 兼容性 | 维护成本 | 结论 |
|---|---|---|---|---|---|---|
| **A. Request-Grant + Provisional/Settle（推荐）** | Dart 独占；Native 只保存/比较/回传 | tap → `requestClip` → Dart Provisional grant → Native 校验并启动 `playReaction(anim,false,ActiveClip)` → `publishStatus` → `onClipRequestSettled(started)` → 播放 → `onClipDone`；失败/超时 → `settle(fallback)` + tokenless | 单决策 broker：超时/迟到/重复 grant 绝不启动；Dart TTL 600ms+settle 清除 provisional；不残留幽灵 active | 新 Native+旧 Dart → 立即 null/notImplemented → tokenless；旧 Native+新 Dart → 不调用 requestClip；旧行为零改 | 中（新增 broker + settle 方法 + 4 个 status 字段；无令牌池） | **采用** |
| B. Dart 预发 lease/token 池 | Dart 预建、Native 消费 | 零往返但池耗尽/补货/消费序号同步复杂；替换/取消归属不清 | 池竞态/幽灵 active 更难闭合 | 兼容性一般 | 高 | 不采用 |
| C. Native 生成本地 token | 双重所有权 | 零往返但 Dart 无法验证具体 token；违反「原生不生成 token」 | 旧/新事件碰撞风险 | 破坏冻结协议 | 中 | 拒绝 |
| D. Dart 全量播放命令（Native 只报手势） | Dart 独占 | 两段往返；重复实现动画选择/变体/时长；Native 失去即时反馈 | 异步竞态更多 | 大改 Native/presentation | 高 | 不采用 |

### 4.2 B2：Presentation 消费者

| 方案 | active clip 所有者 | 消费 `onClipDone` | 修改范围 | 评价 |
|---|---|---|---|---|
| **A. 独立 `OverlayClipRuntime`（推荐）** | Dart root runtime（仅 overlay lane） | Runtime；Native Overlay 为渲染消费方 | 新增 runtime + `overlay_channel.dart` 接收/请求/status + Bridge 首读挂载（U2） | 单一职责；不改 PetStage/PetState/Mood；有真实消费者（Native 播放 grant 并回 `onClipDone`/status） |
| B. 让 `PetStage` 成为消费者 | PetStage Widget | PetStage | 需改冻结 `pet_stage.dart`；Native tap 与 Stage 本地手势无对应，跨 surface 误清 | 拒绝 |
| C. 历史 `PetPresentationController`/Adapter | presentation layer | PetStage/Native 共用 | 需恢复历史协议/presentationRevision，范围爆炸 | 拒绝 |
| D. 无 Dart 状态，仅 Native 自管 | Native | Native | Dart 无法校验旧 token/gen；D14/D15 无对象 | 拒绝 |

### 4.3 B3：运行代次身份方案

| 方案 | 说明 | 结论 |
|---|---|---|
| 1. 上游 attemptId | 根治 R04 同会话无间隙重试；需改冻结 Host/Session 协议 | 未来增强由上游负责；当前不可用 |
| 2. 仅 Dart observed authority | 观察 `PetState.target` + `PetSignals.runs` 的 key 变化，确定性计数 | 当前实现基线 |
| **3. 组合身份（采用）** | `RunInstanceKey(host, session, root, attemptId?, since?)`；attemptId 存在时优先并忽略 since；否则用 observed since；Authority 只对该 key 变化分配单调 generation | **采用**（接口对未来 attemptId 兼容；当前降级语义明确） |

### 4.4 B4：暂停/时钟方案比较

| 方案 | 机制 | 问题/结论 |
|---|---|---|
| 固定 wall timeout | 从 grant 起按墙钟扣 budget | PAUSED/still/长暂停误清；Rev.3 已否定作为唯一判据 |
| 仅 `looping && animationsOn` | overlay loop + 动画开关 | 未区分 tokenized 存在/反应 loop；pending abandon 后 `looping` 仍 true（无 event）无法清 ghost；drag loop 也 true |
| **四字段状态 + 活动预算（采用）** | `statusVersion` 排序、`windowEpoch` 生命周期、`activeClipToken` 身份/存在、`clipClockRunning` 精确预算时钟；Dart 活动预算 + provisional TTL + 显式失败 grace | one-shot 正常 true；drag loop false；PAUSED/still pause；pending abandon/reload/HIDDEN 由 token/epoch 清除；正常 status 静默不清理；仅查询显式失败进入 unhealthy 并 grace 清理 |

### 4.5 P0-3 请求竞态方案比较

| 方案 | 机制 | 竞态结果 | 评价 |
|---|---|---|---|
| 仅 Dart TTL（无 settle） | Dart grant 后 600ms 未确认则丢 provisional | 幽灵 active 有界（≤600ms），但无法区分「已启动」与「超时回退」；若 Native 在 600ms 后才启动？Native 150ms 已 fallback；可保证不长期残留，但确认语义弱、诊断不足 | 作为兜底可，作为完整协议不足 |
| 无超时、Native 无限等 Dart | tap 等 Dart 回复 | Dart 挂起时 tap 永不播放，UX 不可接受 | 拒绝 |
| 两阶段 reserve/commit | Native 先 reserve，Dart 确认后 commit | 两次往返/复杂 | 拒绝 |
| **Provisional + Settle + TTL（采用）** | Dart 回 grant 但标记 provisional（不消费预算）；Native 单决策后发 `onClipRequestSettled{requestId,outcome}`（started/fallback）；Dart 按 requestId 匹配 promote/clear；TTL 600ms 兜底；状态匹配 token 亦可 promote | 一次请求只有最终决策；迟到/重复 grant 不启动；fallback/超时不会留 active；channel 中断最多 provisional 600ms 消失；budget timeout 不再掩盖协议不一致 | **采用** |

---

## 5. 最终推荐架构与职责边界

### 5.1 架构图

```text
                 ┌────────────────────────── Flutter App (Dart) ──────────────────────────┐
                 │ PetState / PetMood / PetSignals / currentPetPack （冻结，只读来源）        │
                 │        │ target/runs/pack（只读 watch/listen）                            │
                 │        ▼                                                               │
                 │  runGenerationAuthorityProvider (root, non-autoDispose)                 │
                 │        │ current gen                                                   │
                 │        ▼                                                               │
                 │  overlayClipRuntimeProvider (root, non-autoDispose, owned by Container) │
                 │   - Provisional(requestId, identity, budget, ttl)                       │
                 │   - Active(requestId, identity, remainingMs, seenNativeActive)          │
                 │   - latest status(statusVersion, windowEpoch, activeClipToken, clock)   │
                 │   - requestClip handler / onClipRequestSettled / onClipDone / status     │
                 │        │   ▲                    ▲                    ▲                  │
                 │        ▼   │                    │                    │                  │
                 │  petOverlayChannelProvider (plain Provider, no dispose, _listen once)   │
                 │   clipDoneEvents / requestClip handler / statusChanges / status()/push  │
                 └────────|────────────────────┼────────────────────┼──────────────────────┘
                          │ requestClip (Native→Dart)  │ grant reply / onsettled (same channel)
                          ▼                    │                    │
        ┌──────────── Native Android Overlay (PetOverlay / Plugin) ─────────────┐
        │ ClipRequestBroker: Idle→Pending(requestId,150ms)→Pending resolution    │
        │   valid grant → playReaction(anim, loop=false, ActiveClip) → publishStatus()
        │                 → send onClipRequestSettled(started)                    │
        │   reject/timeout/invalid → send settle(fallback) → tokenless play      │
        │ FrameClock: reaction/reactionClip/reactionLoops/reactionPending/still  │
        │ Coordinator: pending/base retries; onClipCleared → publishStatus        │
        │ ClipEventForwarder.validate + ownsProducer → ClipChannelSender          │
        │ status(): + statusVersion, windowEpoch, activeClipToken, clipClockRunning
        └─────────────────────────────────────────────────────────────────────────┘
Flutter PetStage（冻结）：只读 PetState + 本地 reaction；不订阅 onClipDone，不共享 clipToken。
WebView Companion：独立 surface；Native 在 companion 活跃时不发 requestClip（旧 tokenless 行为）。
```

### 5.2 原则

1. **单一身份所有权：** 仅 Dart `OverlayClipRuntime` 创建 `ClipTokenSequence` 值，并读取 `RunGenerationAuthority`；Native 只保存/比较/回传，不生成身份。
2. **授权先于播放且双确认：** Dart grant 只是 provisional；Native 必须通过 `settle(started)` 或 status `activeClipToken` 匹配才成为 active；任何失败/超时/旧版本回退 tokenless，不混入状态机。
3. **单 surface 单 lane：** Native Overlay 唯一 active lane；`PetStage` 独立保留；不共享 clipToken。
4. **暂停/销毁分离：** PAUSED/still/dimmed/companion → 暂停预算不清理；HIDDEN/removeWindows/Engine detach/reload → 静默销毁 + status epoch/token/window 清理；不假设一定发 CANCELLED。
5. **证明分层：** JVM/Dart fake/MethodChannel/instrumentation/真机证据不可互替；`SUCCESS_ENVELOPE` 不代表消费或 UI。

### 5.3 解冻申请（U1–U4；必须单独批准）

| 编号 | 范围 | 理由/新增（相对 Rev.3） | 风险 | 批准条件 |
|---|---|---|---|---|
| **U1 Native E3 扩展** | `PetOverlay.kt`、`PetOverlayPlugin.kt`、**`FrameClock.kt`（仅只读 getter）**、**`ClipFrameCoordinator.kt`（Host.onClipCleared 默认回调）**、新增 `ClipRequestBroker.kt`、`ClipEventForwarder.kt`/`ClipChannelSender.kt`（枚举更名/发送 settle 支持）、对应 Kotlin 测试 | B1 requestClip/settle/ broker；B4 四字段 status + publish 触发；B5 same-packId `windowEpoch`/reset；B6 命名 | 触及 Native 手势/主线程/Channel；必须保持 tokenless 旧路径与 pending/base 语义不变 | 保留 R6 N1–N38/283 tests；新增 broker/clock/status/sender 测试；不改 Manifest/Service/OverlayPolicy 语义/PetPush；单独提交/可 revert |
| **U2 Dart Channel/Bridge 与 Stage4 runtime** | `overlay_channel.dart`、`pet_overlay_bridge.dart`；新增 `clip_done.dart`、`clip_identity.dart`、`run_generation.dart`、`overlay_clip_runtime.dart` 等；对应测试及 `fake_overlay_native.dart` helper | 接收/请求/settle/status 解析与 runtime；只读观察 `PetState`/`PetSignals`/`PetPack` | 修改既有 Channel/Bridge；不得改业务模块/展示层 | 不改 `PetStage`/`PetState`/`PetMood`/`PetSignals`/`PetPack`/`PetVisual` 文件；442 回归；独立提交 |
| **U3 文档收尾** | `DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`、`DESKTOP_PET_ENGINEERING_SCOPE.md`、`DESKTOP_PET_RISK_REGISTER.md`、历史文档标注 | S13 同步协议/风险/历史冲突 | 文档与代码一致性 | 代码验收后更新；不夸大完成状态 |
| **U4 可选注释** | `pet_visual.dart:7` 单行过时注释 | B8 | 触碰冻结解析文件 | 非阻塞；默认不改 |

未获 U1/U2 批准：**不进入编码、不启动 S3、不改 Native**。禁止：第二 MethodChannel、TIMEOUT Channel 事件、`reactionToken`、`presentationRevision`、P1–P7 cherry-pick、Phase 0/1、PetStage/Phase1/业务模块/Manifest/Service/CI 改动。

---

## 6. 组件职责与完整时序

### 6.1 组件职责表

| 组件 | 层 | 持有/职责 | 依赖（只读/调用） | 生命周期/清理 |
|---|---|---|---|---|
| `runGenerationAuthorityProvider` / `RunGenerationAuthority` | Dart（root Provider） | 当前 generation、`RunInstanceKey?`、saturated | 输入由 runtime 从 `PetState.target`/`PetSignals.runs` 只读观察后传入 | ProviderContainer 拥有；widget/Bridge 重建不重置；容器销毁丢弃；无 timer |
| `ClipTokenSequence` | Dart（root runtime 持有） | runtime 实例前缀（进度进程静态 int）+ 单调序号；`tryNext()` | 无 | 同 runtime；overflow fail-closed；不复用 |
| `overlayClipRuntimeProvider` / `OverlayClipRuntime` | Dart（root Provider，non-autoDispose） | Provisional/Active/NoGrant 状态、identity、budget、provisional TTL、status 应用、health query、幂等/清理；唯一 overlay active lane | Channel（stream/handler/status）、`petStateProvider`/`petSignalsProvider`/`currentPetPackProvider`（**只读**）、Authority、TokenSequence | ProviderContainer 拥有；`ref.onDispose` 取消 timers/subscriptions、清 provisional/active、注销 request handler；Bridge 卸载不销毁 |
| `PetOverlayChannel`（扩展） | Dart（root plain Provider） | 现有 push/status/actions；新增 `clipDoneEvents` Stream（严格解析/error）、`requestClip`、`onClipRequestSettled` handler 分发、status 查询与新增字段解析 | MethodChannel `dsh/pet_overlay` | 无 dispose；`_listen` 安装一次；runtime 注册/注销自己的 handler；不得卸载全局 method handler |
| `PetOverlayBridge`（扩展） | Dart（现有 Bridge） | 继续推 `PetState`；首读 `overlayClipRuntimeProvider` 触发创建；不拥有/不销毁 runtime | Channel、`petStateProvider` | widget unmount 仅清 voiceFallback；runtime 由 Container 保留 |
| `PetStage`（冻结） | Dart | App 内宠物旧渲染/本地 reaction | PetState/PetPack/本地 timer | 不改；不订阅 clip 事件 |
| `ClipRequestBroker` | Native（U1） | requestId 单调（>0）、单 pending、150ms 超时、严格 grant 校验、exactly-once decision、settle 发送、reset（无 decision 或 fallback settle） | Listener `requestClip`/`sendClipSettled`、主线程调度/clock（可注入） | removeWindows/reload/detach reset；无 timer 泄漏；requestId 溢出后停止 tokenized |
| `PetOverlay`（U1） | Native | `onPoke` 接 broker；`playReaction(anim,loop,clip)`；同 packId reload/reset `windowEpoch`；status 四字段与 publish 触发；`removeWindows` 清 broker/clip/epoch；drag 保持 tokenless | FrameClock/Coordinator/Sprites/Broker | 现有单例；detach 清 producer/listener |
| `PetOverlayPlugin`（U1） | Native | Listener `requestClip`→Channel；`onClipRequestSettled` 发送（经统一 sender 或专用方法）；ownsProducer；detach 顺序保持 | MethodChannel、PetOverlay | 现有 attach/detach |
| `FrameClock`/`ClipFrameCoordinator`/`ClipEventForwarder`/`ClipChannelSender` | Native（R6 已有；U1 小改） | 只读 getter（`tokenizedClipToken`/`hasTokenizedOneShot`）；Host `onClipCleared` 默认回调；枚举更名/settle 发送；不改变 pending/base 语义 | ActiveClip/ClipEnd | 不改变旧时序 |
| `PetState`/`PetMood`/`PetSignals`/`PetStage`/`PetVisual`/`PetPack` | Dart（冻结） | 业务/App内展示/包解析 | — | 一行不改（U4 可选注释除外）；runtime 只读观察，禁止写 |

### 6.2 关键时序（含 P0-3/P0-5）

**A. 单次 Tap 自然结束（新 Native + 新 Dart）**

```text
onPoke → 选 animation = pack.reaction(kind, Random)；若 null 直接 return（旧行为）
→ ClipRequestBroker.begin(kind, animation, durationMs): requestId++ (monotonic), Pending, 150ms timer
→ Plugin.Listener.requestClip(requestId, kind, animation, durationMs)
→ Dart _listen('requestClip') → Runtime.handleRequest:
    validate exact request; if invalid → throw PlatformException('invalid_clip_request')
    if requestId <= lastSeenRequestId → reply {accept:false} (no state change)
    valid new: 先清旧 provisional/active/timers（superseded）; lastSeen=requestId
    ensureStatus(80ms): 若 latestStatus==null 则 await channel.status()（超时/失败→reject）
    policy: if status invalid/windowAttached==false/pack missing/pack mismatch/animation not in pack/kind unsupported/
            generation saturated/token overflow/runtime disposed → reply {accept:false}
    else: create Provisional{requestId, identity(token,gen), durationMs, budgetMs, ttl=600ms, baselineStatusVersion}
          reply {accept:true, clipToken, runGeneration}
→ Native broker reply(requestId, payload):
    if not current Pending(requestId) → ignore (late/duplicate/old)
    validate exact grant; invalid/accept false → finishFallback: settle(fallback) + playReaction(anim,false,null)
    valid + alive(ticket)/loaded/pack unchanged →
      playReaction(anim, loop=false, clip=ActiveClip)   // reactionLoops=false; overlay looping=true
      publishStatus()   // status: activeClipToken=t, clipClockRunning=true (if SHOWN/not still/etc.), statusVersion++
      send onClipRequestSettled{requestId,outcome:"started"}
      mark request resolved (never accept second grant for same id)
→ FrameClock 播放到末帧 → pending → Coordinator show 成功 → confirmShown(NATURAL) → onClipDone
→ Dart: onClipDone gen→token 匹配 active/provisional → 清 active/provisional/timers
```

**B. 150ms 超时竞态（P0-3）**

```text
Dart 收到 request → 已创建 Provisional（非 Active；不消耗预算）→ 回复 grant（可能晚于 150ms 才到）
Native 150ms 到期先在主线程 resolve:
  → state Idle/resolved；send onClipRequestSettled{requestId, "fallback"}（best effort）；
  → 若窗口/包仍有效：playReaction(anim, loop=false, clip=null) tokenless；
  → 迟到 grant 到达：closure requestId != current pending / state resolved → 完全忽略，不启动 tokenized
Dart 收到 fallback settle（匹配 provisional）→ 丢弃 provisional（Idle）；
若 settle 丢失/通道中断 → Provisional TTL 600ms 到期自动丢弃（诊断 clip_grant_unconfirmed），无长期 active、无预算泄漏
若 Native 在超时前已 started：settle(started) 或 status.activeClipToken==t 匹配 → promote Active；若 status 也丢失，TTL 到期丢弃 provisional（Native 可能已在播放；onClipDone 到达时无 active 被忽略，不产生长期状态）
```

**C. Tap 替换与 Drag 取消（P1-1）**

```text
Tap 替换 tap：tap2 requestClip 到达 Dart → 先清旧 active/provisional（cancel timer）→ 新 provisional；
  Native tap2 grant → playReaction(新 anim, false, 新 ActiveClip) 覆盖旧 reaction（player.react 重写，不调 endReaction）
  → 旧事件若发生：guard 在 broker/旧 token 不匹配 → 忽略；cancelled 数量 = 0；新 natural 一次
Drag 打断 tap：onDragStart → dragReactions.begin：
  cancelAndPublish() → cancelReaction(notify=true) → player.endReaction() 返回 CANCELLED → publishClipEnd → onClipDone(cancelled) 恰好 1 次
  startDragReaction() → react("drag", loop=true, random=false, clip=null) tokenless；无 requestClip
onDragEnd/onDragCancel → dragReactions.end/cancel → endReaction() 返回 null → 无事件
HIDDEN/removeWindows → player.endReaction() 返回值丢弃 + clips.reset + windowEpoch++ → 无 CANCELLED
```

**D. 暂停/恢复/销毁/重载（P0-1/P1-2）**

```text
PAUSED (screen off): evaluate → stopLoop(); 窗口/reaction 保留; status: activeClipToken=t, clipClockRunning=false, windowEpoch 不变
  → Dart 暂停预算（remaining 保存），保留 Active
still (reduceMotion / system animator off): animationsOn=false; tick sets player.still=true; clipElapsed 冻结; frame 首帧/pending=null
  → status: activeClipToken=t, clipClockRunning=false → Dart 暂停
dimmed(userPaused)/!systemShown/companion: evaluate stopLoop → clipClockRunning=false → Dart 暂停（companion 为独立 surface，见 §7.8 规则）
SHOWN 恢复: startLoop (可能仍 looping=true 且 frame==null → restartLoop) → status clipClockRunning=true → Dart 从 remaining 继续
HIDDEN/removeWindows: stopLoop; 移除窗口; endReaction 丢弃; clips.reset; windowEpoch++ → status activeClipToken=null, windowAttached=false, clipClockRunning=false
  → Dart windowEpoch 变化或 windowAttached=false 或已见 token 后 activeClipToken≠t → 清 active（无事件）
same packId reloadPack: ensurePack(reload=true) 完成后 loaded 替换 + removeWindows + evaluate（可能无中间 windowAttached=false）
  → windowEpoch 已递增 → evaluate 发布新 status → Dart 见 epoch 变化清旧 active，即使 packId 相同
```

**E. Engine detach / 新 Engine / Provider 销毁（P0-4）**

```text
old plugin.onDetachedFromEngine:
  channel.setMethodCallHandler(null); clipForwarder=null; detachProducer(token)
  → PetOverlay.detachProducer: listener=null; resetProducer → removeWindows (endReaction 丢弃/clips.reset/windowEpoch++) + evaluate
  → Dart isolate/ProviderContainer 正常销毁：runtime ref.onDispose 取消 timers/subscriptions、清 provisional/active、注销 requestClip handler
  → 若容器意外存活：无 Native 新事件；status 查询显式失败→unhealthy grace；旧 token 不再出现在 status；引擎重建通常新 Container
new engine attach: 新 plugin listener/token/forwarder；attachProducer resetProducer（reset 在 listener 赋值前）→ 新 runtime 首次 status() 查询/后续 evaluate 发布新 statusVersion/windowEpoch
```

### 6.3 单条 Bridge 挂载规则（消除 Rev.3 矛盾）

- `overlayClipRuntimeProvider` 与 `runGenerationAuthorityProvider` 都是 **root、非 autoDispose** 的 Provider：由 `ProviderContainer`（`main.dart` 的 `ProviderScope`）拥有。`PetOverlayBridge`（或其 provider）只是**首次读取**触发创建；Bridge 页面/Widget 卸载或 rebuild **不会**销毁 runtime/authority/token 序列（Riverpod 非 autoDispose 语义；容器不销毁则 provider 不 dispose）。详见 §8.4 生命周期表。
---

## 7. 数据结构、协议与统一算法（P0-1/P0-2/P0-3/P0-5/P0-6）

### 7.1 Dart 身份：ClipIdentity / ClipTokenSequence / RunGenerationAuthority

```dart
class ClipIdentity {
  final String clipToken;     // String 非空白（含 NBSP/Tab/LF/CRLF 拒绝）；保留原值；不 trim/lowercase/Unicode 归一化；长度 1..256
  final int runGeneration;    // 严格 int；1 <= g <= 0x7FFFFFFFFFFFFFFF（Long.MAX）
}

class ClipTokenSequence {
  // runtimeInstance：进程/isolate 内静态 int 计数器（0→1→2... 每次 OverlayClipRuntime 创建 +1）；
  // 溢出（达到 0x7FFFFFFFFFFFFFFF）时该 runtime fail-closed：tryNext() 永远返回 null（不再签发任何 token）
  // seq：每 runtime 从 1 开始，严格递增；tryNext() 在 seq==MAX 时返回 null（不环绕/不复用）；
  // token = "ov-<runtimeInstance>-<seq>"；只由 Dart 生成、仅做字符串相等匹配，Native 不解析格式。
  String? tryNext();
}
```

**RunInstanceKey 规范化（P0-6）：**

```text
RunInstanceKey {
  hostKind: String            // HostRef.kind.name: "local" | "ssh" | "relay"
  hostId: String              // HostRef.id（不含 HostRef.name！name 变化不影响身份）
  sessionId: String           // target.sessionId（原值）
  rootSessionId: String       // PetRun.root（_root() 顶层会话；默认 sessionId）
  attemptId: String?          // 未来上游提供时优先；当前恒 null
  observedSinceMs: int?       // 仅 attemptId==null 时使用；来自 PetRun.since（opaque key 分量，非 generation 数值）
}
canonical = jsonEncode([hostKind, hostId, sessionId, rootSessionId,
                        attemptId ?? "", attemptId == null ? (observedSinceMs?.toString() ?? "") : ""])
```

规则（源码依据见 §2.5）：

1. **来源：** 正向目标来自 `PetState.target`（`host` 为 `HostRef`，`sessionId`）；对应运行实例从 `PetSignals.runs` 中筛选 `run.host == target.host && run.sessionId == target.sessionId`（优先非 subagent；无匹配视为无运行实例）。`rootSessionId` 取 `PetRun.root`；`since` 取 `PetRun.since`。
2. **规范化：** `host` 用 `[kind.name, id]`，**不使用 `HostRef.encode()`**（该函数包含 relay `name`，而 `HostRef.==` 仅比较 kind+id；`hosts_state.dart:48,69-72`）。其余字段原值；用 JSON 数组序列化避免分隔符碰撞。
3. **attemptId 优先级：** 若将来 `PetRun` 提供 `attemptId`，key 进入 `attemptId` 分支，`observedSinceMs` 不参与，同一 attemptId 即使 `since`/`updatedAt` 变化也保持稳定；新 attemptId 立即分配新 generation。当前 `PetRun` 无 attemptId，`attemptId` 恒 null，走 observed since 分支（R04 保持）。
4. **since 来源与稳定性：**
   - 实时边沿：`SessionStatusEvent(running=true)` 且此前不在 `_running` → `_running[id]=clock()`（`pet_signals.dart:342-349`）；running=false 移除。
   - 普通快照刷新：`_list()` 对已知 running 会话用 `was[id]` 保留原 since，不用新 `updatedAt` 覆盖（384-397）。因此同一运行实例重复观察 key 不变。
   - 快照首次见到/`_HostRuns` 重建/host 重连：使用 `s.updatedAt`；若与事件时钟值不同 → key 变化 → generation 保守自增（旧事件被拒，安全方向）；若值相同 → 不变。测试锁定两者。
   - 缺失/空：`sessionId` 空、host id 空、`since==null`（且 attemptId null）→ **不形成 key、不改变 generation/lastKey**，仅诊断；不得用系统当前时间补造。
   - `rootSessionId` 因 `_info` 后加载从 subagent 自身变为顶层 root → key 变化 → 保守自增；文档说明。
5. **Authority 规则：**

```text
RunGenerationAuthority {
  int _generation = 1;              // 始终 >=1；初值 1 为“尚无观察到的 run”基线 epoch
  String? _lastNonEmptyKey = null;
  bool saturated = false;

  observe(PetTarget? target, List<PetRun> runs) {
    if (target == null) return;                 // 无目标：保持
    final run = pick target run; if (run == null) return; // 无运行实例：保持
    final key = buildKey(target, run);
    if (key == null) return;                    // 字段缺失：保持
    if (_lastNonEmptyKey == null) {
      if (_generation < 0x7FFFFFFFFFFFFFFF) _generation++; else saturated = true;
      _lastNonEmptyKey = key;                   // 首个可观察 run：1 → 2
    } else if (_lastNonEmptyKey != key) {
      if (_generation < 0x7FFFFFFFFFFFFFFF) _generation++; else saturated = true;
      _lastNonEmptyKey = key;
    }                                           // 相同 key：不变
  }
}
```

6. **无 run：** generation 保持当前值（初值 1，或最近一次 run 的 epoch），不归零、不自增。`requestClip` 使用当前值；文档说明它是“已观察到的活动目标运行 epoch”，不宣称存在运行任务。
7. **同一运行实例重复观察：** key 相同 → 不增（即使 `PetState`/mood 多次重建）。
8. **无 run 后再出现相同 session：** 若 since/attemptId 相同则 key 相同（无法证明新实例，R04 限制，不伪造）；若 since 不同（新 `clock()`/`updatedAt`）则 key 变化 → 增。测试使用可控时钟区分。
9. **Provider 重建/Engine 重连：** Authority 由 root `runGenerationAuthorityProvider`（非 autoDispose，ProviderContainer 拥有）持有；Widget/Bridge 重建不重置。容器/Engine 销毁后重建 → 从 1 开始；Native detach 已清 listener/forwarder/player/clip 且旧 producer 不可发送，旧事件不能污染新 Engine；新 runtime token 前缀亦不同。
10. **饱和（P0-6 强制 fail-closed）：** 当需要分配新 generation 且 `_generation == 0x7FFFFFFFFFFFFFFF` 时 `saturated=true`；此后 `OverlayClipRuntime` 的 `requestClip` **一律返回 `{accept:false}`**（Native 回退 tokenless），绝不继续使用饱和值签发新 clip、绝不回绕 0/负数；已有 active 可正常结束；诊断 `clip_generation_saturated`。
11. **Token 序列溢出（P1-4）：** `ClipTokenSequence.tryNext()` 在 `seq==0x7FFFFFFFFFFFFFFF` 或 runtimeInstance 饱和时返回 `null`；runtime 返回 `{accept:false}`（tokenless fallback），诊断 `clip_token_saturated`；绝不重置/复用活动 token。
12. **Authority 持有者：** `runGenerationAuthorityProvider = Provider<RunGenerationAuthority>((ref) => RunGenerationAuthority())`（root，非 autoDispose）；仅 `OverlayClipRuntime` 调用 `observe/current`；测试可 override 注入。`PetState`/`PetSignals` **只读**观察，禁止调用其 notifier 修改业务状态（P1-4）。

### 7.2 `requestClip`（Native→Dart，同一 `dsh/pet_overlay`）

**冻结 schema（精确 4 键，缺失/多余均非法）：**

```json
{
  "requestId": 17,            // Long/int, 1..Long.MAX, 严格递增，不重用
  "kind": "tapLeft",          // String, 仅 "tapLeft" | "tapRight"
  "animation": "react-left",  // String, 非空白, 长度<=128, 必须属于当前 pack 的 kind 反应列表
  "durationMs": 2000          // int, 1..600000, 必须等于该 animation 的 durationMs/totalMs
}
```

**字段/校验规则：**

| 字段 | 规则 | 非法处理 |
|---|---|---|
| 整体 | 必须 `Map` 且 keys 精确等于 `{requestId,kind,animation,durationMs}` | 协议错误：Dart 抛 `PlatformException('invalid_clip_request')` → Native error → tokenless fallback；**不改变旧 active** |
| `requestId` | `is int`，`1..0x7FFFFFFFFFFFFFFF`；Native broker 进程内单调递增（从 1 开始，每次 `begin` +1；`reset` 不重置）；Dart 记录 `lastSeenRequestId`（runtime 生命周期） | 类型/范围非法 → 协议错误 error；`requestId <= lastSeen`（重复/旧请求）→ 合法格式但拒绝：reply `{accept:false}`，**不改变旧 active/lastSeen** |
| `kind` | 精确 `"tapLeft"` 或 `"tapRight"`（Rev.4 冻结集合；新增类型需协议修订 + 双方测试） | 其它值/非 String → 协议错误 error → fallback |
| `animation` | 非空白 String，长度 1..128；Dart 只读检查 `currentPetPackProvider`：`pack != null && pack.animations.containsKey(animation) && pack.reactions[kind]?.contains(animation) == true` | 形状/类型/长度非法 → 协议错误 error；pack 缺失/不含/归属不符 → 合法请求但策略拒绝：`{accept:false}`（诊断 `pack_mismatch`）→ fallback |
| `durationMs` | `is int`，`1..600000`；pack 可用时必须等于 `pack.animations[animation]!.durationMs`（与 Native `PetAnimations.totalMs` 同源 frames ms 和） | 类型/范围非法 → 协议错误 error；与 pack 不一致/缺 pack → 策略拒绝 `{accept:false}` → fallback |
| 生命周期 | Native 每次 `begin` 生成新 requestId 并作废旧 pending；grant 回调闭包携带其 requestId；broker 仅当 state==Pending 且 requestId==pending.requestId 时接受 | 旧/重复/迟到 requestId 在两端均不改变新状态 |

**策略前置（Dart 侧）：**

1. runtime 已 dispose / 未注册 handler → channel 返回 `{accept:false}`（若 handler 为 null）或 notImplemented（旧 Dart 无 handler）。
2. `hasClipStatusFields == false`（旧 Native/缺新字段）或 `latestStatus == null` 且 `ensureStatus(80ms)` 失败 → `{accept:false}`。
3. `latestStatus.windowAttached != true` → `{accept:false}`。
4. `runGenerationAuthority.saturated`、`tokenSequence.tryNext()==null` → `{accept:false}`。
5. pack 校验失败 → `{accept:false}`。
6. 合法新请求（所有形状/范围/pack 校验通过且 requestId>lastSeen）的执行顺序：**先取消/清除旧 provisional 与 active 及 timer（superseded）→ 更新 lastSeen → 做 1–5 策略检查 → 通过则创建 Provisional 并回 grant；任一策略拒绝则保持 NoGrant**（保证拒绝/超时不留与 Native 不对应的 active；P1-3）。

### 7.3 grant / reject reply（Dart→Native success envelope）

| 结构 | 精确 schema | 说明 |
|---|---|---|
| **Grant** | `{"accept": true, "clipToken": "<ov-...>", "runGeneration": 2}`（精确 3 键） | clipToken 非空白 String 1..256；runGeneration 严格整数 1..Long.MAX；Dart 不得附加诊断字段（诊断走 Dart log） |
| **Reject** | `{"accept": false}`（精确 1 键） | 任何额外字段、缺失、类型错误均视为非法 reply |

**Native broker 校验（P0-2/P0-3）：**

- 只有当前 `Pending(requestId)` 的 `invokeMethod` 回调可被处理；回调闭包里的 requestId 与当前 pending 不一致（旧请求/已被新请求替换/reset/超时）→ **完全忽略**（不启动、不发 settle、不回退）。
- reply 为 null/非 Map/keys 不符/`accept` 非 bool/ accept=true 时 token 非法或 generation 非整数/≤0/越界 → `finishFallback`（settle fallback + tokenless）并诊断 `clip_grant_invalid`。
- reply `{accept:false}` → `finishFallback`。
- 同一 requestId 的第二次回调/重复 grant：broker 已 resolved/state 非 Pending → 忽略，不重复启动（exactly-once）。
- 校验通过且 `alive(ticket)`/`loaded`/packKey 未变 → `playReaction(anim,false,ActiveClip)`；随后 `publishStatus()`（使 status 带 `activeClipToken`/`clipClockRunning`）再发送 `onClipRequestSettled(started)`；状态进 resolved。若窗口/包已失效 → 不播放，尽力发送 `settle(fallback)`；Dart 由 windowEpoch/status/dispose 清理。

### 7.4 `onClipRequestSettled`（Native→Dart，新增方法，同一 `dsh/pet_overlay`）

**冻结 schema（精确 2 键）：**

```json
{"requestId": 17, "outcome": "started"}   // 或 "fallback"
```

| 项 | 规则 |
|---|---|
| requestId | int 1..Long.MAX，对应某次 Pending 请求 |
| outcome | 仅 `"started"` 或 `"fallback"`；其余/缺失/多余键 → Dart 抛 `PlatformException('invalid_clip_settled')`（error envelope），不改变状态 |
| 发送时机 | 每次从 Pending 得到最终决策后恰好一次（best effort）：**started** = 校验通过且已 `playReaction` 并 `publishStatus()`；**fallback** = 拒绝/非法 grant/150ms 超时/窗口失效/reset（若 listener/producer 可用则发；不可用则不发，Dart TTL 兜底） |
| 重发/重复 | Native 不重试；Dart 对同 requestId 重复 settle：`started` 幂等/忽略，`fallback` 若已 resolve 忽略；mismatch requestId 忽略 |
| Dart 处理 | 当前 Provisional 且 requestId 匹配：`started` → promote Active；`fallback` → 丢弃 Provisional→NoGrant。当前 Active 且匹配 `fallback`（异常乱序）→ 清 Active（防御）；`started` 重复忽略。无匹配状态 → 忽略 |
| 备用 promote | 若 `started` 丢失但 status（`statusVersion` 更高）出现 `activeClipToken == provisional.clipToken` → 同样 promote Active（防通道丢消息） |

### 7.5 `onClipDone`（冻结不变）

```json
{"clipToken": "ov-1-1", "runGeneration": 2, "reason": "natural" | "cancelled"}
```

- 精确 3 键；token 非空白 String 保留原值；generation 严格整数 >0；reason 仅两种；多余/缺键/非法类型/未知 reason → Dart 抛 `PlatformException('invalid_clip_done')` → error envelope（Native `ERROR_ENVELOPE`，不重试）。
- Dart runtime：先匹配生成代（gen 相等），再匹配 token；匹配 Active 或 Provisional 才清相应状态/cancel timer；不匹配/重复/无 active → 合法 no-op（仍 success envelope）；绝不复改 `PetState`。

### 7.6 `status` 新增四字段（精确语义，统一命名）

**新 Native 的 `status` map 必含以下四键（在现有 map 基础上新增，旧 Dart 忽略）：**

| 字段 | 类型 | 定义 | 变化/语义 |
|---|---|---|---|
| `statusVersion` | Long（Dart int）≥0 | 状态快照版本号；Native 主线程维护 | 每当状态字段（含新增字段）内容变化时自增；`status()` 查询与 `publishStatus()` 事件都携带同一版本；Dart 仅应用**版本严格大于**当前值的快照，相等/更小丢弃（去重 + 解决查询/事件乱序） |
| `windowEpoch` | Long ≥0 | 窗口/播放器生命周期 epoch；初值 0 | 每次 `removeWindows()` 自增（覆盖 HIDDEN、权限/包失效、same-packId reload 替换 loaded、engine reset）。同一窗口重建后 `windowAttached` 可能始终 true，但 epoch 一定变化；Dart 见 epoch 变化即清旧 active/provisional |
| `activeClipToken` | String?（键必须存在） | `PetPlayer.tokenizedClipToken`：当前 tokenized reaction 的 `reactionClip.clipToken`；无则 `null`（drag tokenless/主状态动画不设） | 仅在 tokenized one-shot 播放/pending 期间为非 null；confirm/endReaction/abandon/removeWindows 后为 null。**不是 `reactionToken`，只是回显 Dart 已签发 clipToken** |
| `clipClockRunning` | bool | 当前 tokenized one-shot 的**播放预算时钟是否在推进**：`player.hasTokenizedOneShot && lastVisibility==SHOWN && looping && !dimmed && systemShown && companionView==null && animationsOn() && alive(petTicket)` | 这里的 `looping` 是 **PetOverlay overlay 渲染循环标志**（`startLoop/stopLoop`），不是 `reactionLoops`；`hasTokenizedOneShot = reaction!=null && reactionClip!=null && !reactionLoops`。one-shot tap 正常播放=**true**；drag tokenless loop（`reactionLoops=true` 或 `reactionClip=null`）=**false**；PAUSED/still/dimmed/companion/HIDDEN=false |

**旧 Native 兼容：** `PetOverlayStatus` 解析时记录 `hasClipStatusFields`（四键均存在且类型正确）；缺失任何一项 → false（旧 Native）。新 Dart 的 `requestClip` 策略要求 `hasClipStatusFields==true`，否则 `{accept:false}` → 旧 Native 不会调用 requestClip，且混装场景安全回退。`activeClipToken` 允许为 null 但键必须存在（用 `map.containsKey` 区分）。

**Native 发布触发点（实现要求，S7/S8）：**

1. `evaluate()` 末尾 `publishStatus()`（现有）；status 内容变化才发送；
2. `playReaction` 启动 tokenized 后、发送 `started` settle 之前调用 `publishStatus()`（保证 activeClipToken/clipClockRunning 事件先于/伴随 settle，或至少版本可取）；
3. `confirmShown` 产生 natural、`cancelReaction` 产生 cancelled、pending abandon（`ClipFrameCoordinator.Host.onClipCleared` → PetOverlay 回调）后 `publishStatus()`；
4. `tick()` 检测 `animationsOn()`/`player.still` 变化时 `publishStatus()`（覆盖系统动画开关变化；POLL_MS=2s 作为兜底，但不能只靠 poll 掩盖关键切换）；
5. `startLoop/stopLoop`/dimmed/systemShown/companion 变化经 `evaluate` 或直接调用后发布；
6. `status()` 查询按同一 build 函数计算四字段并确保 `statusVersion` 与字段变化一致（同一主线程序列化）。

### 7.7 协议样本（双方一致，P01–P20）

| 样本 | 方向/输入 | 期望结果（Dart / Native） |
|---|---|---|
| P01 | `requestClip {requestId:1,kind:"tapLeft",animation:"react-left",durationMs:2000}`（pack 匹配） | Dart shape 合法；pack 通过 → grant `{accept:true,clipToken:"ov-1-1",runGeneration:2}` |
| P02 | `requestClip {requestId:2,kind:"tapRight",animation:"react-right",durationMs:2000}` | 同上（新 token） |
| P03 | `requestClip` kind `"tickle"` | Dart `invalid_clip_request` error；Native `finishFallback` tokenless；旧 active 不变 |
| P04 | 缺 `animation` 或缺 `durationMs` | error envelope；Native fallback |
| P05 | 多 `"extra":1` | error envelope；fallback |
| P06 | `durationMs` 为 `0` / `-1` / `3.5` / `"2000"` | error envelope；fallback |
| P07 | `animation:"unknown-anim"`（shape 合法、pack 不含） | `{accept:false}`；fallback；旧 active 已按合法新请求清空 |
| P08 | `durationMs:1999`（与 pack 2000 不符） | `{accept:false}`；fallback |
| P09 | `requestId:0` / 负数 / `"1"` | error envelope；fallback；不改旧 active |
| P10 | `requestId == lastSeenRequestId` | `{accept:false}`；不改旧 active/lastSeen |
| P11 | `requestId < lastSeenRequestId` | `{accept:false}`；不改当前新 active（旧请求不影响新请求） |
| P12 | Grant `{accept:true,clipToken:"ov-1-1",runGeneration:2}`（当前 pending 匹配） | Native 校验通过 → playReaction tokenized；publishStatus；settle started |
| P13a | Grant `{accept:true,clipToken:" ",runGeneration:2}` | Native `clip_grant_invalid` → fallback；不启动 |
| P13b | Grant `{accept:true,clipToken:"t",runGeneration:0}` / `-1` / `2.5` / `"2"` / `null` | Native invalid → fallback |
| P13c | Grant `{accept:true,clipToken:"t",runGeneration:2,"x":1}` 或 `{accept:false,"x":1}` | Native invalid → fallback |
| P14 | Grant `{accept:false}`（当前 pending） | Native `finishFallback` → settle fallback + tokenless |
| P15 | `onClipRequestSettled {requestId:1,outcome:"started"}` | Dart 匹配 provisional → Active；不匹配/重复 → ignore |
| P16 | `onClipRequestSettled {requestId:1,outcome:"fallback"}` | Dart 匹配 provisional → NoGrant（清 timer） |
| P17 | settle 缺/多字段、outcome `"ok"`、requestId 非法 | Dart `invalid_clip_settled` error（Native 诊断忽略）；无状态改变 |
| P18 | `onClipDone {clipToken:"ov-1-1",runGeneration:2,reason:"natural"}` | Dart 匹配 Active/Provisional → 清状态；success envelope |
| P19 | `onClipDone` 空 token/空白 token/`3.5` gen/多键/未知 reason | Dart `invalid_clip_done` error；不改变状态 |
| P20 | status 新字段齐全 vs 旧 Native 缺字段 | 齐全 → `hasClipStatusFields=true`；缺失 → false；new request 被策略拒绝 fallback |

> 双方测试必须使用完全相同的样本值（P01–P20）。Dart 与 Kotlin 可分别以常量镜像或共享 JSON fixture（`app/test/fixtures/pet_clip_protocol_samples.json`）读取；不得只测一边。

### 7.8 Initial status、查询/事件顺序与健康判定（P0-5）

**初始化：**

1. `OverlayClipRuntime` 创建时：先订阅 `channel.statusChanges`（触发 `_listen`），再发起 `await channel.status()`（`STATUS_QUERY_TIMEOUT_MS=500ms`）；同时注册 `setClipRequestHandler`。`ensureStatus(80ms)` 若已有 in-flight `status()` 查询则复用之，不并发多次 `status` 调用；查询结果仍经 `applyStatus` 按 `statusVersion` 排序应用。
2. `applyStatus(map)` 为唯一入口（查询结果与事件共用）：解析四字段 + `windowAttached/shows/paused/reason`；**首次成功应用新 Native 四字段时仅记录 `lastAppliedVersion/lastWindowEpoch` 基线，不触发清理**；此后若 `hasClipStatusFields`：
   - `statusVersion < lastApplied` → 丢弃（旧查询/乱序）；`==` → 语义去重（若 `windowEpoch/activeClipToken/clipClockRunning/windowAttached` 无变化则不再处理）；`>` → 应用。
   - 应用顺序：先更新 `windowEpoch`（若变化 → 清 provisional + active，诊断 `window_epoch_changed`，更新 `lastWindowEpoch`）；再处理 `windowAttached==false` → 清 active/provisional；再处理 `companionRendering==true` → 清 active/provisional（独立 surface 接管）；然后更新 `activeClipToken` 与 `clipClockRunning`（预算见 §7.9）。
   - `activeClipToken` 与状态：若处于 Provisional 且 `activeClipToken == provisional.clipToken` → promote Active（备份 settle 丢失）；若 Active 且 `seenNativeActive` 已为 true 且 `activeClipToken != active.clipToken`（含 null）→ 清 Active（Native 已结束/放弃/替换/重载；无 Channel 发送）；若 Active 尚未见过 token 匹配（pre-start 旧 status）→ 忽略 token 差异（不清理）。
3. 查询失败（`PlatformException`/`MissingPluginException`/超时）：不抛异常；`statusQueryFailed` 标记；若 runtime 尚无 status，保留 null；若已有 `latestStatus`，保持上次快照并进入健康监控（仅当有 active/provisional 时需要）。

**任务列出的 10 种情况对应规则：**

| # | 情况 | 行为 |
|---|---|---|
| 1 | Runtime 刚挂载尚无 status | `latestStatus=null`；可接受后续 status 事件/查询；此时到达 requestClip → `ensureStatus(80ms)` 成功才 grant，否则 `{accept:false}`→Native tokenless |
| 2 | Native 已 SHOWN，用户立即 tap | 若初始查询未完成，request handler `ensureStatus(80ms)` 发起/等待 `status()`；成功（新 Native 必含四字段且 windowAttached=true）→ 正常 Provisional/grant；失败/超时 → reject，tokenless，无幽灵 |
| 3 | 初始 status 查询成功 | 应用；记录 `statusVersion/windowEpoch/latestStatus`；后续请求直接使用，不再查询 |
| 4 | 初始 status 查询失败 | 不崩溃；`latestStatus` 保持 null；请求到来时再 `ensureStatus(80ms)`，仍失败→reject tokenless；不创建 active/timer |
| 5 | status 事件先于查询结果 | 事件版本 V2 应用；查询（V1≤V2）丢弃；预算只按最终语义状态处理一次 |
| 6 | 查询结果晚于更新的 status 事件 | 同上 version 比较；若查询带来**更高**版本（真较新快照）→ 应用；若语义 clock 状态未变（同 derived running 值）→ 不重置 `runningSince`/remaining |
| 7 | status 长时间无变化但 Channel 正常 | **不清理 active、不判失联**；暂停态可无限持续；有 active 时按 `STATUS_HEALTH_INTERVAL_MS=30000` 做一次显式 `status()` 健康查询（成功即正常，即使版本不变） |
| 8 | status 真正失效或查询失败 | 仅显式查询失败/异常计入：记录 `statusUnhealthySince`；每 `STATUS_HEALTH_RETRY_MS=2000` 重试（有 active/provisional 时）；连续失败 ≥ `STATUS_FAIL_GRACE_MS=10000` → 清 active/provisional（诊断 `status_unavailable_cleared`，无 Channel 发送）；查询成功则清零 |
| 9 | `windowAttached=false` | 任何合法 status（即使旧版本字段不全）若明确 `windowAttached=false` → 立即清 active/provisional（Native 窗口已销毁/隐藏）；更新 baseline |
| 10 | 旧 Native 缺少新增字段 | `hasClipStatusFields=false`；`requestClip` 策略拒绝（若被调用）→ tokenless；旧 Native 不发 requestClip，故无 active；若混装已有 active 且后续 status 缺字段 → 不伪造 clock，按 fallback wall budget 到期本地清（诊断 `status_fields_missing`） |

### 7.9 统一活动预算算法（唯一权威定义；S5/S8/S9 与测试均引用本节）

**常量（可注入 clock/timer，生产默认值）：**

```text
NATIVE request timeout     CLIP_REQUEST_TIMEOUT_MS = 150       (Native 等待 grant 上限)
Dart provisional TTL       GRANT_CONFIRM_TTL_MS      = 600       (从 grant 发送起算)
Native pending grace       NATIVE_PENDING_GRACE_MS   = 2000      (R3 pending 20 次总尝试 19*100 + 余量)
Delivery slack             DELIVERY_SLACK_MS         = 500
budgetMs = durationMs + NATIVE_PENDING_GRACE_MS + DELIVERY_SLACK_MS
Initial status query       STATUS_QUERY_TIMEOUT_MS   = 500
Request status ensure      ENSURE_STATUS_TIMEOUT_MS  = 80
Health interval (active)   STATUS_HEALTH_INTERVAL_MS = 30000
Health retry               STATUS_HEALTH_RETRY_MS    = 2000
Explicit failure grace     STATUS_FAIL_GRACE_MS      = 10000
```

**规则：**

1. **Provisional：** 收到合法新 request 并分配 identity 后进入 Provisional；启动 `GRANT_CONFIRM_TTL_MS` TTL timer；**不消耗 budget、不启动 budget timer**；`onClipRequestSettled(started)` 或 status `activeClipToken==token`（版本更新）→ 转 Active；`fallback`/TTL 到期/新请求/status epoch 变化/dispose → Provisional 丢弃（诊断 `clip_grant_unconfirmed`/`superseded`）。
2. **Active 建立：** 转 Active 时 `remainingMs=budgetMs`、`seenNativeActive=false`、`runningSince=null`；不立即开始计时，必须等 status 确认 `hasClipStatusFields && activeClipToken==active.clipToken && windowAttached`。
3. **clock 派生值（唯一）：** `clockForActive = latestStatus 可用 && latestStatus.activeClipToken == active.clipToken && latestStatus.clipClockRunning == true && latestStatus.windowAttached == true`。`seenNativeActive` 在首次 `activeClipToken==active.clipToken` 时置 true。
4. **true → 运行：** 若之前 paused：`runningSince = monotonicNow()`；启动/重启 timer 周期 `remainingMs`。若已在运行且本次 status 只是同语义更新（包括版本增加但 derived clock 仍 true）：**不重置** runningSince/timer/remaining。
5. **false → 暂停：** 若之前在运行：`elapsed = monotonicNow() - runningSince`；`remainingMs = max(0, remainingMs - elapsed)`；`runningSince=null`；cancel timer。若 `remainingMs==0` → `expireLocally`（清 active；无 Channel）。
6. **恢复：** 再次 true 时从当前 `remainingMs` 重新 arm；不重新给满预算（只有新 request 才重置预算）。
7. **timer 回调复核（必须）：** 读取当前 active identity/serial 与最新 status；若 active 已替换/清除、`clockForActive` 为 false、或 `seenNativeActive` 后 `activeClipToken != active.clipToken` → 不清理，按最新状态重新暂停/恢复；若仍 running 且 `monotonicNow() - runningSince >= remainingMs` → `expireLocally(serial, identity)`：cancel timer、清 active，**绝不向 MethodChannel 发送 TIMEOUT**。
8. **status 去重：** 同一 `statusVersion`（或更低）直接丢弃；不同版本但 derived clock 相同 → 仅更新快照字段，不触碰 timer/remaining。
9. **token 消失（Native 已清除）：** `seenNativeActive==true` 且新 status 的 `activeClipToken != active.clipToken`（含 null）→ **立即静默清 active**（不等待 budget）；覆盖 pending abandon、替换、切 pack、window remove 等无事件路径。
10. **windowEpoch 变化 / windowAttached=false / companionRendering=true：** 立即清 active/provisional（无 Channel 发送）。
11. **健康查询（P0-5）：** 仅在 Active/Provisional 存在时按 interval 调 `status()`；成功（包括版本未变/clock 仍 false）只重置失败计数，**绝不因静默清理**；失败累积到 `STATUS_FAIL_GRACE_MS` 才清 active（诊断），provisional 仍由独立 TTL 清理。查询结果仍需按 `statusVersion` 顺序应用。
12. **旧 Native/缺字段 fallback：** `hasClipStatusFields=false` 时不接受新 grant；若已有 Active（混装异常）且首次查询起超过 `budgetMs` 墙钟 → 清 active（诊断 `status_fields_missing`），不发送 Channel；不把它当作正常主路径。
13. **无 run/loop：** loop 不创建 tokenized active/预算（drag 永不 requestClip）；`activeClipToken` 只来自 tokenized one-shot；无任务时 authority 当前 generation 仍可用（§7.1）。

### 7.10 Channel 结果语义、应答表与版本契约（B6）

**枚举更名（U1）：** `ClipChannelOutcome { SUCCESS_ENVELOPE, NOT_IMPLEMENTED, ERROR_ENVELOPE }` 替代 `ClipSendResult { SENT, NOT_IMPLEMENTED, ERROR }`；`ClipChannelSender` 支持发送 `onClipRequestSettled`（方法名/payload 显式参数，不重试，异常只诊断）。

**六层区分：** L1 平台往返 success/error/notImplemented → L2 Dart handler 存在 → L3 严格解析 → L4 匹配当前 provisional/active（gen 先、token 后）→ L5 清状态/cancel timer → L6 Native 真实显示。`SUCCESS_ENVELOPE` 只覆盖 L1（+Dart handler 执行完毕），**不代表 L4/L5/L6**。

**`onClipDone` 应答表：**

| 场景 | Dart 行为 | 平台回复 | Native Outcome/诊断 | 真实含义 |
|---|---|---|---|---|
| 合法且匹配Active（gen/token相等） | 解析→emit→匹配→清 active/cancel timer | success(null) | `SUCCESS_ENVELOPE` | L1–L5 成立 |
| 合法且匹配Provisional（settle未到/丢失） | 解析→匹配 provisional identity→清 provisional/timer | success(null) | `SUCCESS_ENVELOPE` | 片段已实际结束；清理 |
| 合法但过期（gen或token不匹配） | 解析→emit→丢弃 | success(null) | `SUCCESS_ENVELOPE` | 合法 no-op |
| 重复（active已清） | 解析→no active 丢弃 | success(null) | `SUCCESS_ENVELOPE` | 幂等 |
| 无 active/provisional | 解析→丢弃 | success(null) | `SUCCESS_ENVELOPE` | 合法无须处理 |
| 非法 token（null/非String/空/纯空白含 NBSP/Tab/LF/CRLF） | 抛 `PlatformException('invalid_clip_done')`，不 emit | error envelope | `ERROR_ENVELOPE` + 诊断 | 协议违规，不崩溃/不重试 |
| 非法 generation（0/负/3.5/7.0/NaN/±Inf/String/bool/null/越界） | 同上抛错 | error envelope | `ERROR_ENVELOPE` | 协议违规 |
| 未知 reason（done/timeout/空/非String） | 同上抛错 | error envelope | `ERROR_ENVELOPE` | 协议违规 |
| handler 未注册（`_listen` 未调用/engine teardown） | 无 handler | 空回复→notImplemented | `NOT_IMPLEMENTED` | Dart 未就绪 |
| Dart runtime 已 dispose（channel handler 仍在，request handler 注销） | 解析合法→Stream 无订阅/丢弃→success；malformed仍 error | success(null)/error | `SUCCESS_ENVELOPE`/`ERROR_ENVELOPE` | 合法 no-op；无状态变化 |
| Native 插件不存在 | Dart `push` 捕获 MissingPluginException；无 Native 调用 | 无 | 无 | 不崩溃；不得把无事件当 natural |
| Channel 发送异常 | 未到 Dart | invokeMethod throw | `ClipChannelSender` catch → `ERROR_ENVELOPE`，诊断 `clip_done_channel_failed:*` | 不重试不重播 |
| 旧 Dart default→actions→null **若**收到 onClipDone | default 返回 null | success(null) | 旧 Native 误记；本架构新 Native 无 grant 不启动 tokenized，正常升级不触发 | 遗留兼容说明，不支持混合生产 |

**`requestClip` 处理应答表：**

| 场景 | Dart handler | 平台回复 | Native 结果 |
|---|---|---|---|
| 合法新请求 + 策略通过 | 清旧→建 Provisional→回 grant | success(`{accept:true,clipToken,runGeneration}`) | 校验通过→started 路径 |
| 合法新请求 + 策略拒绝（旧 Native 字段缺失/windowAttached=false/pack 不符/饱和/token 溢出/disposed 无 handler） | 清旧→reject（无 handler 时 channel 回 false） | success(`{accept:false}`) | fallback tokenless |
| 非法协议（非 Map/键/类型/范围/未知 kind） | 不改旧状态，抛 `invalid_clip_request` | error envelope | fallback tokenless，旧 active 保留 |
| 旧/重复 requestId（<=lastSeen） | 不改状态，回 false | success(`{accept:false}`) | 该请求不启动；旧 pending 忽略/已 fallback |
| 旧 Dart（default→actions→null） | 返回 null | success(null) | 视为无效 grant→立即 fallback tokenless |
| 旧 Dart 无 handler / 未监听 | 无 handler | notImplemented | fallback tokenless |
| handler 挂起/通道异常 | 无回复/异常 | 超时150ms/error | fallback；迟到 grant 被 broker 忽略 |
| runtime dispose（新 Dart） | request handler 注销→channel 返回 false 或 notImplemented | success(false)/notImplemented | fallback tokenless |

**`onClipRequestSettled` 处理：** 合法匹配 → promote/clear；不匹配 requestId 忽略；malformed → `invalid_clip_settled` error（Native 仅诊断，不重试）；重复忽略。

**版本协商裁决：** 保持 Rev.3 结论——**成套 APK 升级，无版本握手方法**。Native 仅需拿到新 Dart grant 才启动 tokenized；旧 Dart 无法给出合法 grant → 新 Native 永不发 `onClipDone`，旧 Dart 假 SENT 不发生在正常升级路径；状态新增字段旧 Dart 忽略；新 Dart 遇旧 Native 缺字段→拒绝 grant/无 active。开发混装仅保证 fallback 不崩、不误报。

---

## 8. 生命周期状态机（双方，含 P0-3/P0-4/P0-5）

### 8.1 Native `ClipRequestBroker` 状态机（唯一决策）

状态：`Idle` → `Pending(requestId, kind, animation, durationMs, ticketRef, packKey, deadline)` → resolved/Idle。`resolved` 仅由一次结果设置，之后该 requestId 永久忽略。

| 事件（均在主线程/可注入单线程调度） | 前置 | 动作 | 后继 |
|---|---|---|---|
| `begin(kind,anim,duration)` | Idle 或 Pending 或已有播放 | 若旧 Pending：best-effort `settle(old,"fallback")` 并作废（不播放旧）；`requestId++`（溢出则不发请求、诊断、直接 tokenless）；建新 Pending；设 150ms timer；调用 Listener.requestClip | Pending |
| `onGrant(requestId, payload)` | 当前 Pending 且 id 匹配 | 校验 exact grant（§7.3）；invalid/accept false → `finishFallback`；有效且 ticket/loaded/pack 未变 → `playReaction(anim,false,ActiveClip)` → `publishStatus()` → `sendSettled(id,"started")` → resolved/Idle；若 ticket/pack 失效 → `sendSettled(id,"fallback")`（best effort）→ resolved/Idle，不播放 | Idle/Playing |
| `onGrant(requestId≤resolved 或 ≠pending)` | 任意 | 忽略（迟到/重复/旧请求） | 不变 |
| timeout(150ms) | Pending 且未 resolved | `finishFallback`：resolved；`sendSettled(id,"fallback")` best effort；若窗口/ticket/pack 仍有效 → `playReaction(anim,false,clip=null)` 一次；否则不播 | Idle |
| `finishFallback` 被拒绝/非法 grant | Pending | 同上（settle fallback + tokenless 一次） | Idle |
| `reset(reason)`（removeWindows/reload/engine detach/Pack失效） | Pending | 清 timer；resolved；若 listener/producer 仍可用 → `sendSettled(id,"fallback")`；不播放；不创建新 pending | Idle |
| `reset` / 新请求 | Playing（已 resolved） | broker 不再管理播放；`PetOverlay` 后续 `playReaction` 自然替换/removeWindows 清 player；无 broker 决策 | — |

**不变量：** ① 一个 requestId 至多一个 started/fallback 决策；② 超时/fallback/reset 后任何 grant 都不可能启动播放；③ 重复 grant 不重复启动；④ 新请求使旧 pending/resolved 失效，旧 handle 不影响新请求；⑤ reset 不产生播放/不发 CANCELLED。

### 8.2 Dart `OverlayClipRuntime` 状态机

状态：`NoGrant`、`Provisional(requestId, identity, kind, animation, durationMs, budgetMs, baselineStatusVersion, ttlTimer)`、`Active(requestId, identity, ..., remainingMs, runningSince, seenNativeActive, budgetTimer)`、`Disposed`。

| 事件 | 前置 | 动作 | 后继 |
|---|---|---|---|
| 合法新 `requestClip`（id>lastSeen，协议/范围合法） | 任意非 Disposed | 先清旧 Provisional/Active/timers（superseded）；lastSeen=id；`ensureStatus(80ms)`；策略校验（fields/window/pack/saturation/token overflow） | 通过→Provisional（ttl 600ms，回 grant）；拒绝→NoGrant（回 false） |
| 非法 `requestClip`（shape/类型/范围/kind） | 任意 | 不改旧状态；抛 `invalid_clip_request` | 状态不变 |
| 旧/重复 `requestClip`（id<=lastSeen） | 任意 | 回 `{accept:false}`；不改状态 | 不变 |
| `settle(started)` 匹配 Provisional | Provisional | promote Active（remaining=budget；seenNativeActive=false；等 status 确认）；cancel TTL | Active(paused until status) |
| `settle(fallback)` 匹配 Provisional | Provisional | 清 Provisional/cancel TTL | NoGrant |
| TTL 600ms 到期 | Provisional 未 resolve | 清 Provisional；诊断 `clip_grant_unconfirmed` | NoGrant |
| status 匹配 `activeClipToken==provisional.token`（版本新） | Provisional | promote Active 并处理 token seen/clock | Active |
| `onClipDone` gen/token 匹配 Active 或 Provisional | Active/Provisional | 清对应状态；cancel all timers；记录诊断 lastEnd | NoGrant |
| `onClipDone` 不匹配/重复/无状态 | 任意 | 合法 no-op | 不变 |
| status：derived clock true 且 token 匹配 | Active | 若 paused→running（runningSince=now，arm remaining）；若已 running→不重置 | Active running |
| status：derived clock false / token 不匹配 pre-start | Active | 不清理（除非 seenNativeActive 后 token 变化）；若 running→扣减 elapsed 保存 remaining；cancel timer | Active paused |
| status：seenNativeActive 后 activeClipToken!=token（含 null） | Active | 立即清 Active；cancel timer；诊断 `native_clip_cleared`（无 Channel） | NoGrant |
| status：windowEpoch 变化 / windowAttached=false / companionRendering=true | Provisional/Active | 清状态+timers；诊断 | NoGrant |
| budget 耗尽（仅 running 时间） | Active running | `expireLocally`：清 Active/cancel timer；**无 MethodChannel** | NoGrant |
| 健康查询显式失败 ≥ grace | Active/Provisional | 清状态；诊断 `status_unavailable_cleared`；无 Channel | NoGrant |
| `dispose`（ProviderContainer） | 任意 | cancel 所有 timers/subscriptions；清状态；注销 request handler；标记 Disposed（之后回调 no-op） | Disposed |

### 8.3 Native 可见性/暂停/重载与 status 真值表（P0-1/P1-2）

| 场景 | `lastVisibility` | overlay `looping` | `reactionLoops`/activeToken | `animationsOn`/dimmed/systemShown/companion | `activeClipToken` | `clipClockRunning` | Dart 行为 |
|---|---|---|---|---|---|---|---|
| one-shot tap 正常播放 | SHOWN | true | false / token=t | true / false / true / null | `t` | **true** | 预算按 running 扣减 |
| tap pending 重试（≤20 次） | SHOWN | true | false / token=t（reactionClip 保留） | 同上 | `t` | **true** | 预算继续（覆盖 grace） |
| tap natural confirm/end | SHOWN | true | reaction 清 | true | `null` | false | 已由 onClipDone 清；status 再确认 |
| pending 放弃（无事件） | SHOWN | true | reaction 清 | true | `null` | false | 见 `seenNativeActive` 后 token 消失 → 立即清 |
| drag tokenless loop | SHOWN | true | reactionLoops=true / clip=null | true/... | `null` | **false** | 无 Active（旧 tap 已被 cancelled）；不消耗预算 |
| PAUSED（screen off） | PAUSED | false | false / token=t 保留 | true/... | `t` | **false** | 暂停预算；保留 Active |
| still（reduceMotion 或 `ValueAnimator.areAnimatorsEnabled()==false`） | SHOWN | true | false / token=t | **false**(animationsOn)/... | `t` | **false** | 暂停；保留 |
| dimmed（userPaused） | SHOWN | false（evaluate stopLoop） | token=t | dimmed=true | `t` | **false** | 暂停；保留 |
| companion 渲染 | SHOWN | false（companionView!=null → stopLoop） | token 可能保留 | animationsOn true，companion!=null | t/null | **false** | `companionRendering=true` → 清 Active（surface 切换，§7.8） |
| HIDDEN/权限/包失效/removeWindows | HIDDEN | false | reaction 清 | — | `null` | false | windowEpoch 变化/activeToken null/windowAttached false → 清 |
| 同 packId reload 完成 | 重新 SHOWN 或 HIDDEN | 重新 startLoop | 新 player 无旧 token | — | `null` | false | `windowEpoch` 递增 → 清旧 Active（即使 packId/windowAttached 未变） |
| SHOWN 恢复（screen on/解除 still） | SHOWN | true | false / token=t | true | `t` | **true** | 从 remaining 恢复预算 |

### 8.4 生命周期所有权表（P0-4；S5/S6/S7/T21/T22/T16/T29 统一依据）

| 对象 | 拥有者 | 创建 | 销毁/清理 | Widget rebuild | Bridge 页面卸载 | ProviderContainer dispose | Flutter Engine detach |
|---|---|---|---|---|---|---|---|
| `RunGenerationAuthority`（`runGenerationAuthorityProvider`） | ProviderContainer（root，非 autoDispose） | runtime 首次读取 | 容器销毁时丢弃（无 timer） | 不重置 | **不销毁** | 丢弃（重建从 1） | isolate 销毁；新引擎新容器从 1 |
| `OverlayClipRuntime`（`overlayClipRuntimeProvider`） | ProviderContainer（root，非 autoDispose） | Bridge/首个读取触发 | `ref.onDispose`：cancel provisional TTL/budget timer/health timer；取消订阅；清 provisional/active；注销 `requestClip` handler；置 Disposed | **不销毁**（复用同实例） | **不销毁**（仅停止 Bridge 的 push 副作用；runtime 保留） | **完整 dispose**（同上） | isolate/容器销毁 → 同 dispose；若容器异常存活：无新事件，显式 status 失败/健康 grace 或新 epoch 清理 |
| `PetOverlayChannel`（`petOverlayChannelProvider`） | ProviderContainer（root，plain Provider） | 首次读取 | 无 dispose；isolate/容器销毁即失效；`_listen` handler 保持在 isolate 生命周期 | 不重建 | **不销毁** | 容器销毁（无额外清理）；不主动 `setMethodCallHandler(null)`（避免破坏 status/actions） | isolate 销毁；Native detach 已清平台侧 handler；新 isolate 新 channel 新 handler |
| `PetOverlayBridge`（widget/`petOverlayBridgeProvider`） | Widget 树/ProviderContainer | 页面挂载 | widget dispose 仅 `voiceFallback=null`；provider 非 autoDispose 保留 | 不销毁 runtime | 仅停止该 widget 的 `ref.listen`；其它挂载点仍可用；**不触发 runtime dispose** | 随容器销毁 | 随引擎销毁 |
| `ProviderContainer`（`ProviderScope` in `main.dart:54`） | Flutter App/Engine | 引擎启动 | 引擎销毁/测试容器 dispose → dispose 所有非 autoDispose Provider（runtime 与 authority 的清理均在容器销毁时执行；runtime 不依赖 authority 的销毁顺序） | 不受影响 | 不受影响 | 自身销毁即触发 runtime dispose | 正常随引擎销毁 |
| `Flutter Engine` | Android Flutter embedding | 插件 attach | detach/销毁：Dart isolate 销毁（容器随之 dispose）；Native plugin `onDetachedFromEngine` 清理 | 不适用 | 不适用 | 不适用（随引擎） | 触发 Dart 容器 dispose + Native 清理；无 Dart 侧显式 detach 回调 |
| Native producer / `PetOverlayPlugin` | 每个 Engine 的 Plugin 实例 | `onAttachedToEngine` | `onDetachedFromEngine`：handler null→forwarder null→detachProducer(listener=null+resetProducer→removeWindows/clips.reset/windowEpoch++)；broker.reset | 不适用 | 不适用 | 不适用 | 清理；新 Engine 新 token/新 listener/新窗口；旧 producer/旧 forwarder 不能发送 |
| `ClipRequestBroker` / `PetPlayer` | `PetOverlay` 进程单例 | `PetOverlay.init`/首次 | `removeWindows`/`resetProducer` 清 pending/播放；`PetOverlay` 进程存活直至杀进程 | 不适用 | 不适用 | 不适用 | `detachProducer` reset；新 attach reset；requestId 持续单调（进程内） |

**单一规则（消除 Rev.3 矛盾）：** `OverlayClipRuntime`/`RunGenerationAuthority` 是 **root non-autoDispose**，由 **ProviderContainer** 拥有并仅随容器销毁而 dispose；`PetOverlayBridge` 只负责**首次读取触发**创建与继续 push，**页面卸载/Widget rebuild 不销毁 Runtime**。不得在任何阶段实现“Bridge unmount 即 dispose”。

### 8.5 请求/授权竞态不变量（测试断言基线）

1. 每次 `requestClip` 最多一个最终决策（started 或 fallback，二选一且仅一次）。
2. Dart Provisional 绝不消耗 budget；未获 started/status 匹配前升级 Active。
3. Native 超时/fallback/reset 后到达的 grant 绝不启动 tokenized 播放。
4. 重复/迟到 grant 不重复启动（同 requestId 第二次无效；旧 requestId 与当前 pending 不匹配）。
5. 新 request 使旧 pending/provisional/active 失效；旧回复/旧 settle/旧 onClipDone 不污染新请求（requestId/token 双校验）。
6. fallback/拒绝/Provisional TTL 后不保留 Dart active；不依赖 budget timeout 掩盖协议错误。
7. 相同 packId reload / removeWindows：`windowEpoch` 变化 + `activeClipToken=null` 必使 Dart 清旧 active（不依赖 packId/windowAttached）。
8. Provisional/Active 的清除永不调用 MethodChannel（无 TIMEOUT/取消事件）；Native 侧只发 onClipRequestSettled/onClipDone。

---

## 9. 兼容性与升级策略

### 9.1 版本组合矩阵（同 APK 原子升级，不做版本握手）

| Native | Dart | 行为 |
|---|---|---|
| 新（含四字段/settle） | 新 | tap requestClip→Provisional grant→Native 校验启动→settle started/status→播放→onClipDone；drag tokenless；完整生命周期 |
| 旧（R6，无 requestClip/新 status 字段） | 新 | 旧 Native 不调 requestClip；Dart `hasClipStatusFields=false`；永不创建 Active；tap/drag 按旧行为；不崩 |
| 新 | 旧（无 requestClip handler/新 onClipDone case） | 旧 `_listen` default→actions→null → Native 视为无效 grant → **立即 tokenless fallback**；不启动 tokenized，不会向旧 Dart 发 onClipDone；旧行为保持 |
| 旧 | 旧 | 当前基线行为 |
| 任一 | 桌面/无插件 | `push` 捕获 MissingPluginException；无事件；无 active；不崩 |
| 任一 | WebView Companion 活跃 | `onPoke` 走 companionView.tap，不请求身份；Native sprite clip 不启动；Companion 独立旧行为 |
| 混装新 Native+新 Dart 但 status 字段缺失（异常构建） | 新 | `hasClipStatusFields=false` → 策略拒绝 grant（tokenless）；不产生 active；诊断 |

### 9.2 旧包/旧行为

- 旧包（无 `visual`）：本架构不依赖 `PetVisual`；`PetPack.visual` 可空不影响；PetStage/Native 旧渲染保持。
- tokenless：`FrameClock` 以 `reactionClip==null` 分流；N1–N38/283 tests 语义不变。
- drag：永远 tokenless loop；打断 tap 仅旧 tap 一次 CANCELLED；drag end/cancel 0 事件；removeWindows 0 事件。
- 旧 `playMs`/`playOf`：仅 PetStage/旧路径；tokenized 时长用 Native `anim.totalMs` 经 request，不读 playMs。
- 无新磁盘格式/无迁移；无 `presentationRevision`/`reactionToken`/第二 Channel/TIMEOUT 事件。

### 9.3 升级/重启/重连

- 升级：整套 APK 替换；无跨版本组件混装；新增 status 字段旧 Dart 忽略；新 Dart 缺字段拒绝 grant。
- 进程被杀/重启：双端同进程状态丢失；新 runtime generation=1、token runtime 前缀新；Native 不重放旧 clip。
- Engine detach/attach：§8.4；旧 forwarder/producer 失效；Dart 容器销毁；旧事件不达新 Engine。
- Host 重连/快照：`since` 保留/替换规则见 §7.1；变化保守自增；无变化不增（R04 限制保留）。
- 同 packId reload：`windowEpoch` 递增 + status 新快照；Dart 清旧 active；新请求新 token；旧事件 token 不匹配丢弃。

### 9.4 B8 历史文档冲突（本轮不改，S13 更新）

| 位置 | 冲突 | Rev.4 处理 |
|---|---|---|
| `pet_visual.dart:7` | 引用不存在的 `pet_presentation.dart` | 标过时；U4 可选单行注释；不引入该文件 |
| `RISK_REGISTER.md:83-96` R04 | `hash(...)`、无 run 保持 0、`presentationRevision` | 更新为 §7.1 Authority/组合身份；无 run≥1；删除 revision 兜底；保留 R04 限制 |
| `RISK_REGISTER.md:35-57` 等 | 历史 `pet_presentation.dart`/`endTap`/600ms `_tapTimer` | 标记历史/废弃；当前无这些符号 |
| `RISK_REGISTER.md:456-464` R31 | “不新建第二套播放命令” | 说明 Rev.4 同 Channel 新增 `requestClip`/settle 为授权握手，不是第二 Channel/第二播放链路；更新 R31 |
| `INTEGRATION_PREP.md:88-119,201-202,291-310,341` | 历史 controller/600ms/revision/`clipDone` 拼写 | 标历史调研；协议以 `onClipDone`/Rev.4 为准 |
| `FINAL_IMPLEMENTATION_PLAN.md:36,218-219,580,620-635,721-722` | presentationRevision/600ms/hash 方案 | 标被 Rev.4 取代 |
| `E3_CLIP_LIFECYCLE_DESIGN.md` §0 B1-a/B2-a/§8.6/§11.3/11.4/§12 | 阶段 4 挂起/生产全 tokenless/旧状态 | S13 更新：保留三键 onClipDone；新增 requestClip/settle/status 四字段/所有权/状态机；B1-a/B2-a 标被阶段 4 决策取代；按真实状态更新 |
| `BATCH1_REPORT.md:183` | 引用历史 controller | 标历史 |
| `ClipEventForwarder.kt:3` | “Only SENT means Dart heard it” | U1 随枚举更名修正为平台 envelope 语义 |
| Rev.1–Rev.3 报告 | 旧方案/旧字段/固定 wall timeout | 附录 A 记录差异；以 Rev.4 为准 |

---

## 10. 全周期实施计划（S1–S14；顺序/提交边界/回滚原则不变）

> **执行前提：** Rev.4 经人工/ChatGPT 针对性复核通过，且批准 U1、U2、U3（U4 可选）。每阶段独立提交；不得 push/merge/reset/rebase/amend/cherry-pick；不得改冻结范围；遇到必须越界先提出解冻申请并停止。

### S1 — 基线与冻结核验

- **目标：** 确认起点与 Rev.4 基线一致。**前置依赖：** 无。**允许修改：** 无（只读记录）。**禁止修改：** 全部。
- **实施步骤：** 核对 branch/HEAD/status/origin/ahead-behind；重跑 Dart `test/pets`、analyze、Kotlin pet；记录 `adb devices`；确认冻结 diff 空。
- **必须新增/更新测试：** 无新增；保存基线日志。
- **测试命令：** §12.4 三条基线命令 + `git status --short` + `git diff --name-only`。
- **通过条件/失败处理：** 与 §1 一致；不一致停止报告，不切分支/不改历史。**回滚：** 不适用。**提交边界：** 无提交。

### S2 — 架构决策冻结与解冻批准

- **目标：** 冻结 Rev.4 全部协议/状态机/生命周期/测试矩阵，批准 U1/U2/U3（及可选 U4）。**前置依赖：** S1。**允许修改：** 无。**禁止修改：** 全部。
- **实施步骤：** 批准 Rev.4 与 U1/U2/U3；确认四字段 status、requestClip/grant/settle P01–P20、Provisional+TTL、root Container 所有权、PetState/Signals 只读允许、T01–T48；确认不新增禁止项。
- **必须新增/更新测试：** 无。**测试命令：** 无。**通过条件：** 明确签字；未批 U1/U2 → 停在审计，不编码。**回滚：** 不适用。**提交边界：** 无代码提交。

### S3 — Dart 身份层（P0-6 补充）

- **目标：** `ClipIdentity`、`ClipTokenSequence`（含溢出 fail-closed）、`RunGenerationAuthority`（规范化/快照/饱和）。**前置依赖：** S2（U2 批准）。**允许修改：** 新增 `app/lib/pets/clip_identity.dart`、`app/lib/pets/run_generation.dart`；新增 `app/test/pets/overlay/clip_identity_test.dart`、`run_generation_test.dart`。**禁止修改：** 冻结文件、Native、`overlay_channel.dart`。
- **实施步骤：** ① ClipIdentity 严格校验；② TokenSequence：静态 runtime 计数 + seq，`tryNext()` 溢出 null，测试可注入起始值；③ RunInstanceKey：`[hostKind,hostId,sessionId,root,attemptId?,since?]`，attemptId 优先，host 不含 relay name；观察输入值对象（可只读适配 `PetTarget`/`PetRun`，不改冻结文件）；④ Authority：初值 1、首 run 2、相同 key 稳定、变化自增、无 run 保持、缺失忽略、饱和 fail-closed；⑤ `runGenerationAuthorityProvider` 定义（root 非 autoDispose）或留 S5？定义放本阶段，供 S5 watch。
- **必须新增/更新测试：** `clip_identity_test.dart`（空白/NBSP/类型/越界）、`run_generation_test.dart`（初值/首 run/重复/无 run/相同 vs 不同 since/快照 updatedAt 替换/root 变化/relay name 不影响/缺失/饱和/Provider 持久模拟/Token 溢出）。
- **测试命令：** `cd app && flutter test test/pets/overlay/clip_identity_test.dart test/pets/overlay/run_generation_test.dart` + `flutter analyze --no-fatal-infos lib/pets test/pets` + `flutter test test/pets`。
- **通过条件：** 全部身份/稳定性/溢出测试通过；不修改冻结文件；442 回归。**失败处理：** 失败不提交；需改冻结→停止申请。**回滚：** revert 本提交（纯新增）。**提交边界：** `feat(pet): 阶段4 S3 Dart clip 身份与 runGeneration 权威`。

### S4 — Channel 接收、完整协议解析与应答层（P0-2/P0-5 部分）

- **目标：** 冻结 `onClipDone`/`requestClip`/`onClipRequestSettled`/status 四字段解析与 error/success 语义；不接业务 runtime。**前置依赖：** S3；U2 批准 `overlay_channel.dart`。**允许修改：** 新增 `app/lib/pets/clip_done.dart`、`clip_protocol.dart`（或合并）；修改 `overlay_channel.dart`（`clipDoneEvents` Stream、`setClipRequestHandler`、`setClipSettledHandler` 或统一 settle stream、`_listen` 显式 case `onClipDone`/`requestClip`/`onClipRequestSettled`，均不进 `_actions`；`PetOverlayStatus` 新增 `statusVersion/windowEpoch/activeClipToken/clipClockRunning/hasClipStatusFields` 解析；既有方法不变）；扩展 `fake_overlay_native.dart`（emit/reply/status helper）；新增 `clip_done_test.dart`、扩展 `overlay_channel_test.dart`。
- **禁止修改：** 冻结文件、PetStage、Native。
- **实施步骤：** ① 严格解析三类消息与 P01–P20 样本；② `requestClip` handler 分发（null handler→`{accept:false}`；异常→error envelope）；③ `onClipRequestSettled` 分发（malformed→`invalid_clip_settled` error）；④ onClipDone 合法 emit/非法 error；⑤ status 解析四字段与 `hasClipStatusFields`（缺字段旧 Native 兼容）；⑥ 测试确认 `onClipDone`/`requestClip`/`onClipRequestSettled` 调用 action handler 次数 0。
- **必须新增/更新测试：** `clip_done_test.dart`（P18/P19/边界)、`overlay_channel_test.dart`（P01–P20 解析/应答/error envelope/notImplemented/status 字段/旧 Native 缺失/不落 actions）。
- **测试命令：** `flutter test test/pets/overlay/clip_done_test.dart test/pets/overlay/overlay_channel_test.dart` + 全量 + analyze。
- **通过条件：** P01–P20 双端样本中 Dart 侧全部符合；旧 status/actions 不回归；442 全通过；analyze 0 errors。**失败处理：** 不提交；协议歧义回 S2。**回滚：** revert 本提交。**提交边界：** `feat(pet): 阶段4 S4 接收并冻结校验 clip 协议`。

### S5 — Presentation 状态层、Runtime 所有权与请求竞态（P0-3/P0-4/P0-5）

- **目标：** `OverlayClipRuntime` 核心：Provisional/Active/NoGrant、requestId/settle/TTL、initial status 与查询、只读订阅、Mount/Bridge 规则；不含完整预算/health 细节（S9 收口）。**前置依赖：** S3、S4；U2 批准 `pet_overlay_bridge.dart`。**允许修改：** 新增 `app/lib/pets/overlay_clip_runtime.dart`（controller/provider/状态机/TTL/初始 status/`applyStatus` 版本排序）；修改 `pet_overlay_bridge.dart`（首读 runtime provider；push 不变）；新增 `overlay_clip_runtime_test.dart`。
- **禁止修改：** `PetState/PetMood/PetSignals/PetStage/PetPack/PetVisual` 文件、Native、Manifest/Service/CI。**允许只读观察：** 可 `ref.watch/listen` `petStateProvider`、`petSignalsProvider`、`currentPetPackProvider`；不得调用其 notifier 写业务状态。
- **实施步骤：** ① root `overlayClipRuntimeProvider`（非 autoDispose，Container 拥有）+ `runGenerationAuthorityProvider` watch；② 订阅 `clipDoneEvents`、status、request handler、settle；③ `handleRequest`：严格顺序（非法不改旧；旧 id 拒绝；合法新请求先清旧→lastSeen→ensureStatus 80ms→策略检查→Provisional/拒绝）；④ Settle/TTL/status 匹配 promote/clear；⑤ `ensureStatus`/initial query/version 去重；⑥ `dispose` 完整清理与 handler 注销；⑦ Bridge 只首读，不 dispose（P0-4）。
- **必须新增/更新测试：** `overlay_clip_runtime_test.dart` T33–T36/T38/T39/T41/T43/T44/T45/T46 的 Dart 侧（provisional 不耗预算、TTL 丢弃、settle promote/clear、status 匹配 promote、查询/事件乱序、初始 status 未到立即 tap、container dispose、Bridge 卸载仍存活、只读不写）。
- **测试命令：** `flutter test test/pets/overlay/overlay_clip_runtime_test.dart test/pets/overlay/overlay_channel_test.dart` + 全量 + analyze。
- **通过条件：** 无幽灵 active（超时/TTL/fallback）；旧请求不影响新；Provider 生命周期符合 §8.4；冻结 diff 仅批准文件；442 回归。**失败处理：** 发现需改冻结/PetStage → 停止申请，不强行接线。**回滚：** revert 本提交（新增文件 + bridge 首读）。**提交边界：** `feat(pet): 阶段4 S5 OverlayClipRuntime 与请求竞态状态机`。

### S6 — Native 生产入口与 broker（P0-2/P0-3；U1）

- **目标：** `requestClip` 请求-授权、单决策 broker、150ms 超时、settle 发送、grant 严格校验、tokenless 回退。**前置依赖：** S4、S5；**U1 批准**。**允许修改（U1 清单）：** 新增 `ClipRequestBroker.kt`；修改 `PetOverlay.kt`（`onPoke` 接 broker、`playReaction(anim,loop,clip)`、`publishStatus` 调用点预留、`removeWindows` broker.reset）、`PetOverlayPlugin.kt`（Listener `requestClip` + `sendClipSettled` Channel 调用/回调、detach 清理）、`FrameClock.kt`（仅只读 getter `tokenizedClipToken`/`hasTokenizedOneShot`）、`ClipEventForwarder.kt`/`ClipChannelSender.kt`（枚举更名、settle 发送；不改 `onClipDone` 三键）；Kotlin 测试。
- **禁止修改：** 冻结文件；`OverlayPolicy` 状态语义；`PetPush`；Manifest/Service；Dart。
- **实施步骤：** ① broker 状态机 §8.1（requestId 单调+溢出 fail-closed；旧 pending 替换发 fallback settle；grant 校验 exact schema/identity；exactly-once；reset）；② `PetOverlay.onPoke`：companion 优先；pack.reaction(kind) 选动画；broker.begin；Tokenized→`playReaction(anim,false,ActiveClip)` + publishStatus + settle started；Tokenless→`playReaction(anim,false,null)`；③ 启动前 alive(ticket)/loaded/packKey 校验；④ Plugin Listener 增加 `requestClip`（Channel invokeMethod "requestClip" 回调 success/error/notImplemented→onReply map/null）与 `sendClipSettled`（单次、diagnose）；⑤ detach/removeWindows/reload 清 broker pending。
- **必须新增/更新测试：** `ClipRequestBrokerTest.kt`（P01–P17 Native 侧、超时/迟到/重复/旧 requestId/新请求替换/reset/invalid grant/settle exactly-once）、`ClipChannelSenderTest`/`ClipEventForwarderTest`（更名/settle/onClipDone 不变）；全量 Kotlin pet。
- **测试命令：** `cd app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"`。
- **通过条件：** broker 单决策/无重复启动/无迟到启动；tokenless 旧 tap/drag 与 N1–N38/283 全回归；无新 Channel；settle 不重试不崩溃；`onClipDone` payload 不变。**失败处理：** 回归失败/需改 OverlayPolicy 语义 → 停止；延迟超阈值不擅改架构（记录 S11）。**回滚：** revert 本提交；Native 无 grant 自动 tokenless。**提交边界：** `feat(pet): 阶段4 S6 Native requestClip broker 与 settle`。

### S7 — Native 生命周期、取消与同 packId reload（P1-1/P1-2；U1）

- **目标：** 退出路径清理、`windowEpoch`、broker reset、same-packId reload 识别、drag 事件计数。**前置依赖：** S6。**允许修改：** `PetOverlay.kt`（`removeWindows` 递增 `windowEpoch`；reloadPack/ensurePack/removeWindows 路径 broker.reset；status 增加 `windowEpoch` 字段；诊断）、`PetOverlayPlugin.kt`（detach 顺序/pending 清理确认）、`ClipRequestBroker.kt`；Kotlin 测试。
- **禁止修改：** 冻结模块；不改 Visibility/OverlayPolicy 决策语义；不改 removeWindows 的「丢弃 CANCELLED」语义；不改 drag tokenless。
- **实施步骤：** ① `windowEpoch` 在 `removeWindows()` 自增并进入 status（与 S8 status 字段合并时保持同函数）；② `reloadPack/ensurePack` 完成后 removeWindows→evaluate 发布新 epoch→Dart 清旧 active（即使 packId 未变/窗口立即重建）；③ broker.reset 覆盖 removeWindows/resetProducer/reloadPack/pack 变化/detach；迟到 grant 无效；④ 核对并测试 drag 真实链（`onDragStart→dragReactions.begin→cancelAndPublish→react`）：tap 替换 0 cancelled、drag 打断 1、drag end/cancel 0、removeWindows 0；⑤ detach/pending 回调无效化。
- **必须新增/更新测试：** `ClipRequestBrokerTest.kt`（teardown/reload reset、窗口失效、迟到 grant）、`DragReactionSequenceTest`/新增 `ClipReactionFlowTest.kt`（事件计数/顺序、tokenized tap→drag 1 cancelled、replacement 0、removeWindows 0）、status `windowEpoch` 单元/集成。
- **测试命令：** `./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"`。
- **通过条件：** same-packId reload 后 status epoch 变化/active token null；teardown 零新事件；drag 计数精确 0/1/0/0；283 旧测全回归。**失败处理：** 若需改 removeWindows 取消语义/OverlayPolicy → 停止申请。**回滚：** revert 本提交。**提交边界：** `fix(pet): 阶段4 S7 Native 生命周期/windowEpoch 与取消边界`。

### S8 — Still / paused 同步与活动时钟字段（P0-1/P0-5；U1+U2）

- **目标：** 实现 `statusVersion`/`activeClipToken`/`clipClockRunning`（+已有 `windowEpoch`）精确语义、发布触发、Dart 解析与暂停/恢复；`onClipCleared` 回调。**前置依赖：** S5、S6、S7。**允许修改：** `FrameClock.kt`（getter 实现，若 S6 未加）、`ClipFrameCoordinator.kt`（`Host.onClipCleared()` 默认空实现；pending abandon 调用）、`PetOverlay.kt`（`status()` 四字段/`statusVersion` 计算与自增；`publishStatus` 触发点：playReaction 后/confirm/endReaction/onClipCleared/tick 检测 still 变化/startStopLoop；`clipClockRunning` 公式；`activeClipToken`）、`overlay_channel.dart`（`PetOverlayStatus` 四字段完善）、`overlay_clip_runtime.dart`（clock derived 值/pause/resume）、`fake_overlay_native.dart`、双方测试。
- **禁止修改：** 冻结模块；不得改变 FrameClock 的 tokenized/tokenless 时序或 7 guard；不改 OverlayPolicy 决策语义；不改 PetStage。
- **实施步骤：** ① FrameClock getters；② status 四字段按 §7.6 公式实现（`looping`=overlay loop，`hasTokenizedOneShot` 含 `!reactionLoops`）；③ statusVersion 内容变化自增；查询/事件同源；publish 触发点补齐；④ Coordinator onClipCleared→publishStatus；⑤ Dart runtime 解析四字段、派生 `clockForActive`、seenNativeActive/token 消失清理、windowEpoch 清理；⑥ 测试真值表 §8.3 全场景。
- **必须新增/更新测试：** Kotlin：`FrameClockTest`（getter 不改时序）、`ClipFrameCoordinatorTest`（abandon 触发 onClipCleared 且无事件）、新增 `PetOverlayStatusTest`/或纯逻辑测试 `ClipClockStatusTest.kt`（one-shot true、drag loop false、still/PAUSED/HIDDEN/恢复、statusVersion/epoch）；Dart：`overlay_channel_test.dart` 四字段解析/缺失旧 Native、`overlay_clip_runtime_test.dart` pause/resume/derived clock/token 消失/epoch；T12–T15、T37/T40/T42。
- **测试命令：** Kotlin pet + `flutter test test/pets/overlay/overlay_channel_test.dart test/pets/overlay/overlay_clip_runtime_test.dart` + 全量。
- **通过条件：** one-shot 正常 `clipClockRunning=true`；drag loop 不消耗/为 false；PAUSED/still/dimmed 暂停不清理；HIDDEN/reload 清；旧测试全回归；无 600ms。**失败处理：** 若无法在不改 Visibility 下取可靠时钟 → 停止并申请扩展，不伪造字段。**回滚：** revert 本提交（新增字段被旧 Dart 忽略）。**提交边界：** `feat(pet): 阶段4 S8 Native 活动时钟字段与 Dart 暂停恢复`。

### S9 — 统一活动预算、初始 status 收口与异常恢复（P0-5/P1-3）

- **目标：** 按 §7.9 唯一算法完成预算/去重/健康查询/显式失败 grace/旧字段 fallback/资源清理；统一所有文档/测试口径。**前置依赖：** S5、S8。**允许修改：** `overlay_clip_runtime.dart`（预算 timer 常量/算法、health query、statusVersion 去重、旧 Native fallback、dispose 全清）、`overlay_channel.dart`（如有需要暴露 status 查询/health）、`overlay_clip_runtime_test.dart`/`overlay_channel_test.dart`/`fake_overlay_native.dart`。
- **禁止修改：** 冻结文件；Native（若需 Native 改动 → 停止申请）；不得用 wall timeout 作为主判据。
- **实施步骤：** ① 实现 §7.9 常量与算法（Provisional TTL 独立、budget 只在 derived true 消耗、paused 扣减/恢复、timer 回调复核、status 去重、token 消失/epoch 清理、健康查询与成功率/失败 grace）；② 旧 Native 缺字段 fallback；③ 全场景 fake clock 测试；④ 清理泄漏检查。
- **必须新增/更新测试：** `overlay_clip_runtime_test.dart` / `clip_timeout_test.dart` 覆盖 T19/T20/T27/T33/T35/T36/T38/T39/T40/T41/T44/T45/T46/T47 及 §7.9 全规则（fake clock 队列无残留；无 Channel 出站）。
- **测试命令：** `flutter test test/pets/overlay/overlay_clip_runtime_test.dart`（或新增 timeout 文件）+ 全量 + analyze。
- **通过条件：** 预算只在 clockRunning 消耗；长暂停不清理；正常静默不清理；显式失败 grace 清理；无泄漏/无 TIMEOUT Channel；旧测试全绿。**失败处理：** 语义争议回 S2；不得用 sleep 真时间测试。**回滚：** revert 本提交。**提交边界：** `feat(pet): 阶段4 S9 活动预算/status 同步与异常恢复`。

### S10 — 跨端与协议集成测试（T01–T48 完善）

- **目标：** 用 fake Native/MethodChannel、Kotlin JVM、Android instrumentation 覆盖完整协议/竞态/双 Engine；明确各层证明边界。**前置依赖：** S6–S9。**允许修改：** 新增 Dart 集成测试（`clip_protocol_integration_test.dart` 等）；新增/扩展 Android instrumentation（现有 `android.test` 风格，不新增依赖；如 `ClipProtocolInstrumentationTest.kt`）；如有缺陷回对应阶段修复并单独提交。**禁止修改：** 生产逻辑混入、冻结配置（`pubspec.yaml`/`build.gradle.kts`/`.github`）。
- **实施步骤：** ① P01–P20 双端样本一致性测试；② fake 完整链路：request/provisional/settle/status/natural/cancelled/timeout/late/duplicate/new request/epoch/dispose；③ 双 Engine/producer instrumentation（A detach→B attach；A 回调不达；B 成功）；④ 记录证明层级；⑤ 无设备则编译并标记未执行。
- **必须新增/更新测试：** `clip_protocol_integration_test.dart`、Android instrumentation（T16/T24/T29/T44/T48 等）、Kotlin broker/sender 集成。
- **测试命令：** 全量 Dart/Kotlin + `./gradlew connectedX64DebugAndroidTest`（有设备/对应任务名确认；无设备记录未执行）。
- **通过条件：** 协议/竞态/双 Engine 测试通过或明确未执行；Fake/JVM 不被当作真实设备结果。**失败处理：** 回对应阶段修复，不跳过/删除测试。**回滚：** 仅回退测试提交。**提交边界：** `test(pet): 阶段4 S10 跨端协议与双 Engine 集成测试`。

### S11 — 真机验收（不放低门槛）

- **目标：** 真实 Android 设备验证窗口/手势/Choreographer/暂停/权限/reload/双 Engine。**前置依赖：** S10；有设备与 overlay 权限/accessibility。**允许修改：** 默认无生产修改；缺陷回对应阶段修复另提交；证据外部/报告。**禁止修改：** 冻结范围；不得为过测改行为/放宽校验。
- **实施步骤：** ① 安装 debug APK，配置宠物/悬浮窗权限；② 单 tap→logcat `DshPet` 确认 requestClip/grant/settle started/status activeClipToken/clipClockRunning=true/onClipDone natural 一次；③ 快速连点/替换；④ drag loop/end/cancel/打断 tap（cancelled 1 次）；⑤ 息屏 PAUSED/亮屏恢复、reduceMotion、系统 animator scale 0、app 前后台、HIDDEN；⑥ 权限撤销/恢复、切包、同 packId reloadPack、窗口重建；⑦ Engine detach/attach（若 instrumentation/probe 可用）；⑧ 记录 logcat/录屏/延迟 p50/p95/设备型号版本。
- **必须新增/更新测试：** 无新增单测；设备证据（T31 与设备项）必须有 logcat/录屏/记录；未执行项单列。
- **测试命令：** 手动 + `adb logcat -s DshPet` + `flutter logs`（若连接）+ `adb shell screenrecord`。
- **通过条件：** 设备矩阵全部有真实证据；无重复/错配/幽灵/卡死；同 packId reload 清旧；old pack/tokenless 不变；request→grant 延迟记录。**失败处理：** 记录复现日志→回 S6–S9 修复→重跑 S10/S11。**回滚：** 无提交/修复提交单独 revert。**提交边界：** 无生产提交；证据入最终报告/证据包。

### S12 — 回归测试

- **目标：** 全量回归/冻结核对。**前置依赖：** S1–S11 可执行项完成。**允许修改：** 无（缺陷回对应阶段）。**禁止修改：** 冻结；不得跳过/删除测试或用 `--no-fatal-infos` 掩盖新增 error/warning。**实施步骤：** 重跑 §12.4 全命令；diff/冻结/clean 检查；协议禁止项检查；记录退出码/数量。**必须新增/更新测试：** 无；归档原始日志。**测试命令：** §12.4。**通过条件：** Dart 442+新增、analyze 0 errors/0 warnings、Kotlin 283+新增全通过、冻结 diff 仅批准文件、clean。**失败处理：** 不放行，修复后重跑。**回滚：** 回退缺陷提交。**提交边界：** 无提交（缺陷单独提交）。

### S13 — 文档和协议收尾（U3；U4 可选）

- **目标：** 同步三份主文档/历史引用/协议字段/风险/测试基线。**前置依赖：** S12；U3 批准。**允许修改：** `DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`、`DESKTOP_PET_ENGINEERING_SCOPE.md`、`DESKTOP_PET_RISK_REGISTER.md`；历史文档仅标历史/过时；U4 可选 `pet_visual.dart:7` 注释。**禁止修改：** 代码逻辑/测试/冻结模块（除 U4）。**实施步骤：** 更新 E3 设计（onClipDone 三键保留 + 新增 requestClip/settle/status 四字段/Provisional/生命周期/时钟/状态机/真实状态）；更新 SCOPE 任务/文件/验收；更新 RISK（R04/R31/历史描述/新风险）；记录实际命令/测试数/设备证据/未执行项。**必须新增/更新测试：** 无；复跑 analyze/test 编译回归 + `git diff --check`。**测试命令：** `flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets` + `flutter test test/pets`。**通过条件：** 文档/代码/协议/风险一致；无过度声明。**失败处理：** 修正文档。**回滚：** revert 文档提交。**提交边界：** `docs(pets): 阶段4 S13 同步 Rev.4 协议/风险/历史说明与验收状态`。

### S14 — 最终提交与交付验收

- **目标：** 核对提交链/证据/工作区/最终报告；结项。**前置依赖：** S1–S13。**允许修改：** 无生产/测试/文档；外部交付报告/证据包。**禁止修改：** 仓库；不得 push/merge/release。**实施步骤：** 核对每阶段独立提交 SHA/diff stat/父链；收集测试日志/XML/analyze/设备录屏/logcat；核对验收标准；输出四部分报告（做了什么/结果/遗留/下一步）；确认未推送。**必须新增/更新测试：** 无；核对 §12.4 证据。**测试命令：** 复核日志与 `git status --porcelain` 空。**通过条件：** 全部硬验收满足或未满足项明确标注不宣称通过；工作区 clean；提交历史清晰。**失败处理：** 保持真实状态（有条件通过/未通过）。**回滚：** 不适用。**提交边界：** 无新提交。

---

## 11. 文件级修改清单

### 11.1 新增文件

| 文件 | 阶段 | 说明 |
|---|---|---|
| `app/lib/pets/clip_identity.dart` | S3 | `ClipIdentity`、`ClipTokenSequence`（溢出 fail-closed） |
| `app/lib/pets/run_generation.dart` | S3 | `RunInstanceKey`、`RunGenerationAuthority`、`runGenerationAuthorityProvider` |
| `app/lib/pets/clip_done.dart` / `clip_protocol.dart` | S4 | 三类消息严格解析/模型/错误码 |
| `app/lib/pets/overlay_clip_runtime.dart` | S5/S9 | `OverlayClipRuntime`、Provider、Provisional/Active、budget/health/status 应用 |
| `app/test/pets/overlay/clip_identity_test.dart` | S3 | 身份/溢出测试 |
| `app/test/pets/overlay/run_generation_test.dart` | S3 | key 稳定性/快照/缺失/饱和 |
| `app/test/pets/overlay/clip_done_test.dart` | S4 | 解析/P01–P20 Dart 侧 |
| `app/test/pets/overlay/overlay_clip_runtime_test.dart` | S5/S9 | 状态机/竞态/预算/生命周期 |
| `app/test/pets/overlay/clip_protocol_integration_test.dart` | S10 | fake Native 全链路 |
| `app/android/.../pet/ClipRequestBroker.kt` | S6 | 纯 Kotlin broker |
| `app/android/.../pet/ClipRequestBrokerTest.kt` | S6 | broker JVM |
| `app/android/app/src/androidTest/.../pet/ClipProtocolInstrumentationTest.kt` | S10 | 双 Engine/Channel（现有 android.test 风格；无新依赖；无设备标注未执行） |
| `app/test/fixtures/pet_clip_protocol_samples.json`（可选共享） | S4/S6 | P01–P20 双端样本镜像 |

### 11.2 修改文件（需批准）

| 文件 | 阶段 | 修改内容 | 解冻 |
|---|---|---|---|
| `app/lib/pets/overlay_channel.dart` | S4/S8 | `clipDoneEvents`、`requestClip`/`onClipRequestSettled` 分发、`PetOverlayStatus` 四字段/`hasClipStatusFields`；既有方法不变 | U2 |
| `app/lib/pets/pet_overlay_bridge.dart` | S5 | 首读 `overlayClipRuntimeProvider`；push/voiceFallback 不变 | U2 |
| `app/android/.../pet/FrameClock.kt` | S6/S8 | **仅只读 getter**（`tokenizedClipToken`、`hasTokenizedOneShot`）；不改任何时序/guard | U1 |
| `app/android/.../pet/ClipFrameCoordinator.kt` | S8 | `Host.onClipCleared()` 默认空实现；pending abandon 调用；不改 pending/base 逻辑 | U1 |
| `app/android/.../pet/PetOverlay.kt` | S6/S7/S8 | `onPoke` broker、`playReaction`、broker reset/clean、`windowEpoch`、status 四字段与 publish 触发、onClipCleared、诊断 | U1 |
| `app/android/.../pet/PetOverlayPlugin.kt` | S6/S7 | Listener `requestClip`/settle 发送、detach 清理；顺序保持 | U1 |
| `app/android/.../pet/ClipEventForwarder.kt`、`ClipChannelSender.kt` | S6 | `ClipChannelOutcome` 更名、注释修正、支持 settle 方法发送；onClipDone 三键不变 | U1 |
| `app/test/pets/overlay/fake_overlay_native.dart` | S4/S8/S10 | emitClipDone/emitRequestClip/reply/emitSettle/status 新字段 helper | U2 测试 |
| `app/test/pets/overlay/overlay_channel_test.dart`、`ClipChannelSenderTest.kt`、`ClipEventForwarderTest.kt` | S4/S6 | 协议/更名/settle/状态测试 | U2/U1 |
| `docs/pets/...` 三份主文档 + 历史文档标注 | S13 | Rev.4 协议/状态/历史 | U3 |
| `app/lib/pets/pet_visual.dart:7`（可选） | S13 | 单行注释 | U4 |

### 11.3 禁止修改

`app/lib/pets/pet_state.dart`、`pet_mood.dart`、`pet_signals.dart`、`pet_library.dart`、`pet_archive.dart`、`pet_pack_validator.dart`、`pet_pack.dart`、`app/lib/ui/pets/pet_stage.dart`、`app/android/.../PetSprites.kt`、`PetView.kt`、`PetState.kt`、`PetMood.kt`、`PetSignals.kt`、`OverlayMachine` 状态转移、`PetPush`/`OverlayPolicy` 状态语义、`AndroidManifest`、Overlay Service 生命周期、`.github/**`、`main`、`ui-chuan-shui`、Phase 0/1、`pubspec.yaml`/Gradle 测试依赖。禁止新增 `reactionToken`、第二 MethodChannel、TIMEOUT Channel 事件、`presentationRevision`、P1–P7 cherry-pick。

---

## 12. 测试矩阵与验收方法（B7；统一 T01–T48）

### 12.1 测试层级与证明能力（不得互替）

| 层 | 工具/位置 | 能证明 | 不能证明 |
|---|---|---|---|
| Kotlin JVM | `app/android/app/src/test/kotlin/.../pet/`（基线 26 类 283） | FrameClock/Coordinator/Broker/Forwarder/Sender 纯逻辑、协议样本、状态机 | Android Looper/Choreographer/WindowManager/真实 Engine attach/触摸 |
| Dart 单元 | `app/test/pets/overlay/clip_*_test.dart`、`run_generation_test.dart` | 解析/身份/Authority/Runtime 状态机/预算（fake clock） | 真实 MethodChannel 平台编解码/Engine 生命周期（部分由 Channel 测试覆盖） |
| Dart MethodChannel fake | `overlay_channel_test.dart` + fake native（`TestDefaultBinaryMessengerBinding`） | handler 注册/分发、success/error/notImplemented envelope、乱序/重复注入 | 真实双 Engine/真实 Native producer/设备 UI |
| Android instrumentation | `androidTest`（现有 `android.test` 风格，无新依赖） | 真实 Android 组件/双 Engine attach-detach/plugin producer 门控（设备/模拟器上） | 真实悬浮窗视觉/手势体验/系统动画设置全覆盖 |
| 真实设备 | 手动+adb logcat/录屏 | 真实触摸/窗口/Choreographer/PAUSED/still/reload/权限/延迟 | CI 可重复性（需人工证据） |
| 既有 Dart 442 / Kotlin 283 | 回归基线 | 旧行为不回归 | 不是 Stage4 证据 |

**Fake BinaryMessenger/JVM 测试不得冒充真实双 Engine 设备验收；`SUCCESS_ENVELOPE` 不代表消费或 UI。** 无 CI 修改（冻结）；本环境 `adb devices` 空。

### 12.2 测试矩阵（T01–T48：T01–T32 由 Rev.3 修订，T33–T48 为 Rev.4 新增）

| ID | 场景 | 前置 | 触发 | 预期事件 | 预期状态变化 | 失败诊断/层 |
|---|---|---|---|---|---|---|
| T01 | 单次 Tap 自然结束 | overlay SHOWN，pack 载入，status 四字段可用，runtime ready | 单次 tap | requestClip→Provisional→grant→settle(started)+status activeClipToken=t/clock=true→播放末帧→`onClipDone{t,g,natural}` 恰 1 次 | Native 回 base；Dart 清 active/timers；PetState 不变；无重复 | 计数/token/gen/status；JVM+Dart+Device |
| T02 | 快速连续点击 | T01 基础 | 50–100ms 两次 tap | tap2 请求：Dart 清旧 provisional/active；Native 新 requestId；旧 grant 被 broker 忽略；tap2 新 token；旧事件 token 不匹配丢弃；无旧 cancelled（替换=0） | 仅新 active；旧 timer 取消；最终 natural 对应 tap2 一次 | requestId/token 日志；Dart+JVM+Device |
| T03 | 多次 reaction 替换 | active t1 | tap→tap→drag 等 | 每次合法新请求清旧；drag 不请求身份；drag 打断仅当前 tap cancelled | 旧 active 失效；无重复/错配；drag 无 timeout/event | 同 T48；Dart+JVM+Device |
| T04 | Drag loop | SHOWN 无 active | onDragStart | 无 requestClip、无 settle、无 onClipDone；drag tokenless loop | Dart NoGrant；status activeClipToken=null/clipClockRunning=false；无预算 | requestClip 调用 0/事件 0；JVM+Dart+Device |
| T05 | Drag 正常结束 | drag active tokenless | onDragEnd | 无事件；drag end cancel 返回 null | 无 Dart active；无残留 timer | JVM+Device |
| T06 | Drag 中途取消（含打断 tap） | tap tokenized active；随后 drag | onDragStart/onDragCancel | tap：cancelled 恰 1 次；drag 自身 0；onDragCancel 0 | Dart 清 tap active；drag 无 active；无重复 | cancelled 计数=1；JVM+Device |
| T07 | 旧事件晚于新事件 | 新 active t2/g2；旧 t1/g1 迟到 | 注入旧 natural/cancelled | Dart 解析成功但 gen/token 不匹配丢弃；平台 success | 新 active/timer 不变；无副作用 | active 仍 t2；Dart |
| T08 | 重复结束事件 | active t1，natural 先到 | 同事件再发一次 | 第 1 次清 active；第 2 次无 active 幂等 no-op；均 success | 仅一次清理 | 清理次数；Dart |
| T09 | generation 变化 | authority 观察 run1（gen=2）→新 run2（gen=3） | 新 tap | grant runGeneration=3；旧 gen=2 事件被拒 | 旧 active 被请求清除；新 active gen=3 | Dart 单测+Device |
| T10 | 无间隙重试（R04） | 同会话 running 无 false→true 边；since 不变 | 连续两次观察/请求 | generation **不增**；新 tap 仍新 token（同 gen）；旧事件由 token 过滤 | 不伪造新 gen；文档限制 | 断言 gen 不变；Dart |
| T11 | 快照重建稳定性 | host 重连/`listSessions`：已 running 且本地有记录 → `was[id]`；新记录→`updatedAt` | 构造快照/重建 | 已记录会话 since 不变→key/gen 不变；新记录/updatedAt 与旧值不同→保守 gen++；相同→不变 | 无错误 gen 抖动/旧事件正确拒绝 | Dart |
| T12 | still 冻结与恢复 | active t1；status activeClipToken=t1, clipClockRunning=false（still） | fake clock 超 budget 后恢复 true | 暂停期不 `expireLocally`；恢复按 remaining running 时间；natural 可接受 | Active paused→running；无误清/无 Channel 出站 | clock 消费量；Dart+Device |
| T13 | reduceMotion | `reduceMotion=true` | tap/active 中切换 | status clipClockRunning=false；无 natural 直到恢复；Dart 预算暂停 | 无提前清；恢复继续 | status/事件；Dart+Device |
| T14 | 系统动画关闭 | `ValueAnimator.areAnimatorsEnabled=false`（adb scale 0） | 同 T13 | Native still 首帧/冻结；clipClockRunning=false；Dart 暂停 | 无提前清；恢复自然结束 | adb settings/日志；Device+JVM |
| T15 | HIDDEN/PAUSED/SHOWN | active t1；三态切换 | app 前后台/息屏/亮屏 | HIDDEN：removeWindows 无 CANCELLED，status windowEpoch++/activeClipToken=null/windowAttached=false → Dart 清；PAUSED：窗口/token 保留、clipClockRunning=false → 暂停不清理；SHOWN 恢复 | 仅 HIDDEN 清；PAUSED 保持 | status/active 断言；Device+JVM |
| T16 | Engine detach | 旧 engine attached，active t1 | detach→新 attach | detach：handler null→forwarder null→detachProducer→removeWindows 丢 clip/无事件；旧 producer 不可发；新 engine 新 token/listener；Dart 容器 destroy/runtime dispose | 旧 active 清；旧事件不达新 engine；新 engine 正常 | 双 Engine instrumentation/JVM；Device |
| T17 | Window 销毁和重建 | active t1/窗口 | 权限撤销/恢复、包重载、remove/attach | removeWindows 丢 ClipEnd/clips.reset/windowEpoch++；无事件；Dart 经 epoch/token/windowAttached 清旧；新窗口新 token | 无旧 token 复用/污染 | epoch/窗口 ticket/日志；Device+JVM |
| T18 | Channel handler 未注册 | 新 Dart 未 `_listen`/handler null | Native requestClip/onClipDone | requestClip→notImplemented→tokenless；onClipDone→NOT_IMPLEMENTED 诊断；不崩 | 无 active/无异常 | FakeChannel；Dart+JVM |
| T19 | Dart 返回异常 | handler 抛异常 | Native requestClip 或 Dart onClipDone 返回 error envelope | requestClip error→tokenless；onClipDone error→ERROR_ENVELOPE 诊断不重试 | 无 tokenized 事件/不崩 | FakeChannel；Dart+JVM |
| T20 | Native 发送失败 | channel 不可用/抛异常 | tokenized natural/cancelled/started/fallback 发送 | ClipChannelOutcome.ERROR_ENVELOPE/诊断；不重播/不二次 NATURAL | Native player/状态按本地逻辑完成；Dart 靠 stall/token/epoch 清理 | 假 Messenger；JVM+Dart |
| T21 | Widget/Bridge 卸载与重建 | root runtime 存在，active/provisional | Bridge 页面卸载/Widget rebuild（同 Container） | **runtime 不 dispose**；不重建 provider；不重复订阅；active/authority/token seq 保留；重新挂载复用同一 runtime | 状态不丢；单订阅；旧行为保持 | ProviderContainer/widget test；Dart |
| T22 | ProviderContainer dispose | root runtime + timers/subscriptions + provisional/active | 销毁测试 ProviderContainer | 完整 dispose：cancel TTL/budget/health timers、取消订阅、清状态、注销 request handler；迟到事件/settle 无状态变化；之后 requestClip→false/notImplemented | 无泄漏；无回写 | fake timer 队列/日志；Dart |
| T23 | 资源切换/删除/重新加载 | active t1，pack A | 切 pack B/删 none/reloadPack | Native removeWindows/epoch++ 丢 clip 无事件；Dart packId/epoch/token 清旧；新请求新 token/预算；旧事件拒 | 无旧 active 残留 | Dart+JVM+Device |
| T24 | 旧版本兼容 | 新 N+旧 D；旧 N+新 D；旧包 | 触发 tap | 新 N+旧 D：requestClip null/notImpl→tokenless，无 onClipDone；旧 N+新 D：不调用 requestClip，status 缺字段→无 active；旧包旧时序不变 | 无崩/无假 SENT/旧测试全绿 | 模拟旧后端；Dart+JVM+Device |
| T25 | requestClip 超时/迟到 reply | 新 Native，Dart 挂起>150ms | tap | 150ms 后 settle fallback+tokenless；迟到 grant requestId 不匹配/已 resolved→忽略不启动 | 无 tokenized 启动/无重复播放 | broker fake clock；JVM |
| T26 | 重复/非法 grant | Dart 返回空白 token/gen 0/负/非整数/多键/重复回调 | tap | 首回调 invalid→fallback；重复回调同 requestId 忽略；不二次启动 | 无 ActiveClip/无 onClipDone | JVM |
| T27 | 长暂停/status 静默/显式失败 | active；PAUSED 超长或 status 无变化；另模拟查询失败 | fake clock 推 1h；查询成功/失败 | 静默不清理；长暂停不预算；显式查询失败≥10s grace 才清（无 Channel）；provisional 仍 TTL | 无悬挂/无正常误清 | Dart fake clock；Dart+Device |
| T28 | 未知方法/actions 隔离 | actions 已注册 | 发送 onClipDone/requestClip/onClipRequestSettled | 不进入 `PetOverlayActions.handle`（计数 0）；既有 status/actions 不变 | 旧协议不变 | Dart Channel tests |
| T29 | 双 Engine producer 门控 | Engine A attach→B attach | A 旧转发/新 B 调用 | A `ownsProducer=false`/forwarder null 不发送；B 正常 requestClip/onClipDone；旧回调不能污染 B | 新 Engine 正常 | Instrumentation/JVM；Device |
| T30 | 请求期间窗口失效 | pending 未回复 | removeWindows/权限撤销后 Dart 回复 | broker.reset 已清；late reply 忽略不播不回退；Dart provisional TTL/settle fallback 清 | 无新 reaction/事件/active | JVM+Dart |
| T31 | 真实设备综合验收 | 完整 APK/设备/权限 | §10 S11 清单 | 设备 logcat 无重复/错配/幽灵；X9/X10/暂停/reload/权限/延迟记录 | 设备项全有录屏/logcat | Device；未执行必须标未完成 |
| T32 | 包/测试/CI/冻结完整性 | 所有提交 | git status/diff/命令 | 冻结 diff 仅批准文件；无新依赖/CI 改动；命令全绿 | clean/提交独立 | 命令输出归档 |
| **T33** | 请求超时无幽灵 active | Dart 已回 grant（Provisional），Native 150ms 先超时 fallback；settle 可能丢失 | Native 超时后发/不发 fallback；Dart 等待 | Native 发 settle(fallback)（若可用）→ Dart 清 provisional；若 settle 丢失→TTL 600ms 到期清；**无 Active/Timer 残留** | NoGrant；无预算消耗；无 Channel TIMEOUT | fake clock；Dart+JVM |
| **T34** | 迟到 grant 不启动 Native | Native 已超时/fallback/resolved | 迟到 grant 到达 broker 回调 | requestId 不匹配/已 resolved→完全忽略；不 playReaction tokenized、不 settle | 仍 tokenless 播放一次；无 ActiveClip | JVM fake clock |
| **T35** | 重复 grant 不重复启动 | 同 requestId 已 started/resolved | 再次投递相同 grant | 忽略；无第二次 playReaction/settle | 播放/事件仅一次 | JVM broker 计数 |
| **T36** | requestId 被替换后旧回复无效 | request1 pending→新 tap request2 pending | request1 的迟到 grant 到达 | 当前 pending=2；request1 回调忽略；不影响 request2 | request2 正常 grant/fallback；无旧播放 | JVM |
| **T37** | one-shot 正常 clockRunning=true | SHOWN，tap tokenized 播放中，非 still/dimmed/companion，ticket alive | 读取 status/播放到中段 | status activeClipToken=t；clipClockRunning=true；Dart derived clock=true 开始/继续预算 | budget 消耗；natural 正常 | Kotlin status + Dart；JVM+Device |
| **T38** | drag loop 不消耗 clip budget | 旧 tap 被 drag 打断后 drag tokenless loop 播放 | 读取 status/推进时间 | status activeClipToken=null；clipClockRunning=false；Dart NoGrant（无 active/timer） | 无预算消耗；drag 无事件/超时 | Kotlin+Dart；JVM+Device |
| **T39** | 初始 status 未到达立即 tap | runtime 刚挂载 latestStatus=null | Native 立即 tap（requestClip） | handler `ensureStatus(80ms)`：查询成功→grant/Provisional；失败/超时→`{accept:false}`→Native tokenless | 成功则 Active 正常；失败 NoGrant 无幽灵 | fake status query；Dart |
| **T40** | status 查询与事件乱序 | 初始查询 in-flight；Native 先推 V2 事件 | 查询 V1 晚到 / 查询 V3 晚到 | V1≤V2 丢弃；V3 应用；同 derived clock 不重置 runningSince/remaining | 版本只进不退；预算不重算 | Dart fake |
| **T41** | status 静默但 Channel 正常 | active，clock=false（paused）长时间无 status 变化 | 推进 1h；健康查询成功（同版本） | 不清理；不当作失联；失败计数 0 | Active 保持 paused；无 timer 误发 | Dart fake clock |
| **T42** | 同 packId reloadPack 清理旧 clip | active t1，pack A；Dart reloadPack(A) | Native 加载新 pack 后 removeWindows+evaluate | status windowEpoch++、activeClipToken=null/pack 同 A；Dart 见 epoch/token 清 old active；无 onClipDone；旧迟到事件被拒 | NoGrant；新请求新 token；预算撤销 | JVM(status epoch)+Dart+Device |
| **T43** | Bridge 卸载但 root Runtime 存活 | runtime 已创建（ProviderContainer root） | 卸载 PetOverlayBridge/相关 Widget（Container 不销毁） | runtime 不 dispose；subscriptions/timers/active/authority/token seq 保留；重新挂载不重复初始化 | 状态连续；单订阅 | widget/ProviderContainer test；Dart |
| **T44** | ProviderContainer 销毁完整 dispose | runtime 有 provisional/active/timers/subscriptions | dispose 测试 Container | cancel 所有 timer/subscription；清状态；注销 request handler；Disposed 后旧回调 no-op | 无泄漏/无回写；新 Container 新 runtime gen=1/token 新前缀 | Dart |
| **T45** | Engine detach 旧 Runtime/旧 producer 不污染新 Engine | Engine A active/provisional；A detach；B attach | 模拟 A 迟到 settle/onClipDone/status，B 新请求 | A forwarder null/owns false；A runtime disposed 忽略；B runtime 仅接受 B 新 requestId/token/statusVersion/epoch | B 正常；A 无任何状态变更 | 双 Engine instrumentation + Dart 模拟；Device |
| **T46** | generation 饱和拒绝新 grant | 注入 authority 接近 Long.MAX 并触发新 key | requestClip | authority.saturated=true；Dart 回 `{accept:false}`（tokenless fallback）；不签新 token/gen；诊断 | 无 Active/无回绕；已有 active 可结束 | Dart 单测 + JVM fallback |
| **T47** | token sequence 溢出拒绝新 token | 注入 TokenSequence seq=Long.MAX（或 runtimeInstance 饱和） | requestClip | tryNext()==null → `{accept:false}`；诊断 clip_token_saturated；不重用/不环绕 | NoGrant；Native tokenless | Dart 单测 + JVM |
| **T48** | Tap 替换 / Drag 取消精确计数 | tap1 tokenized active；分别 tap2 替换 / drag 打断 / drag end / drag cancel / removeWindows | 各路径 | tap 替换：cancelled=0，新 tap natural=1；drag 打断 tap：cancelled=1（旧 tap），drag 自身 0；drag end/cancel：0；removeWindows：0 | 每路径 active 正确清/换；无重复/错配 | JVM 事件计数 + Dart + Device |

> 矩阵实际编号为 **T01–T48 共 48 项**（Rev.3 的“24+场景”仅是需求下限描述，不是表行数；所有文档/阶段引用以 T01–T48 为准）。

### 12.4 测试命令

```bash
# Kotlin pet（基线 26 类 283 tests；S6 起含新增）
cd /workspace/repo/app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"

# Dart pet 全量（基线 442；S3 起含新增）
cd /workspace/repo/app && DSH_TEST_FONT_DIR=/usr/share/fonts/opentype/noto flutter test test/pets

# analyze（CI 同款门禁范围）
cd /workspace/repo/app && flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets

# 定向示例
cd /workspace/repo/app && flutter test test/pets/overlay/clip_identity_test.dart test/pets/overlay/run_generation_test.dart
cd /workspace/repo/app && flutter test test/pets/overlay/clip_done_test.dart test/pets/overlay/overlay_channel_test.dart
cd /workspace/repo/app && flutter test test/pets/overlay/overlay_clip_runtime_test.dart

# Android instrumentation（有设备时；任务名以实际 tasks 为准；无设备必须记录未执行）
cd /workspace/repo/app/android && ./gradlew connectedX64DebugAndroidTest

# 设备日志/录屏
adb logcat -s DshPet
adb shell screenrecord /sdcard/pet_stage4.mp4
```

---

### 12.5 门禁速查（与 §14 一致）

| 门禁 | 通过条件 | 阻塞 |
|---|---|---|
| G0 基线 | S1 与 §1 一致 | 全部 |
| G1 Rev.4 + U1/U2/U3 | 人工/ChatGPT 批准 Rev.4 与解冻；确认 P0-1..P0-6/P1-1..P1-4 关闭状态 | S3–S14 |
| G2 身份/协议/Runtime | S3–S5 全测通过；无幽灵 active（T33–T36/T39/T43/T44/T46/T47）；442 回归；只读不改冻结 | S6 |
| G3 Native 入口/生命周期 | S6–S7 Kotlin 283+新增；T25–T26/T34–T36/T42/T48 JVM；tokenless 回归 | S8 |
| G4 时钟/预算 | S8–S9 T12–T15/T37/T38/T40/T41 通过；无 600ms；暂停不误清；无 Channel 出站 | S10 |
| G5 跨端 | S10 协议/双 Engine/跨层测试通过或诚实未执行 | S11 |
| G6 真机 | S11 设备矩阵全证据；同 packId reload/暂停/权限/延迟通过 | S12–S14 |
| G7 回归/文档/交付 | S12 全绿+冻结 diff+clean；S13 文档一致；S14 提交链完整 | 结项 |
| G8 状态 | 仅 G0–G7 全通过可称 Stage4 通过；E3 全链路需 X9–X12 设备证据 | 结项 |
---

## 13. 风险登记表（长期 + 原有风险复核）

> 原有风险 R04（同会话无间隙重试无 attemptId）仍保留：当前由 `clipToken` 兜底，上游 attemptId 属未来立项；R28–R34 原生风险沿用 R6 状态；R31 E3-Dart 未闭环在本方案实施并通过验收前不解除。以下为 Rev.4 修订/新增风险（R35–R60）。

| 编号 | 风险 | 严重程度 | 触发条件 | 影响 | 预防措施 | 检测方法 | 回滚策略 | 阶段/责任方 |
|---|---|---|---|---|---|---|---|---|
| R35 | 多 Native reaction 竞争/快速点击 | 中 | 快速 tap、tap 中 drag、替换 | 旧事件清掉新 clip；请求/grant 错配 | 合法新请求先清旧；broker 旧 requestId 忽略；gen→token 双匹配；provisional TTL | T02/T03/T36/T48；Dart+JVM+Device | 回退 S6/S5；fallback tokenless | S6/S7；Native+Dart |
| R36 | 多宠物/多 Overlay surface | 高（未来） | 多悬浮窗/多宠物 | 单 active lane 冲突；token/预算串扰 | 当前基线单 overlay，runtime 明确单 lane；未来需按 surface key 扩展并新协议评审 | 代码审查/需求评审 | 禁用多实例；回退 | 架构/产品（非阻塞） |
| R37 | 多 Host/多 session 切换 | 中 | target 切换/多 run 并发 | 旧 generation 污染/过早失效 | RunInstanceKey 只跟随 `PetState.target`；host 规范化 `[kind,id]`；key 变化自增 | T09–T11；Dart | 回退 S3 | S3；Dart |
| R38 | 多 Engine / Engine 重连 | 高 | attach/detach/双 Engine | 旧 Engine 回调污染新宿主；token 碰撞 | detach 顺序+forwarder null+producer gate+removeWindows/clips.reset/windowEpoch++；Dart 容器 dispose；token runtime 前缀 | T16/T29/T45；JVM+Instr+Device | 回退 S6/S7 | S6/S7/S10；Native |
| R39 | Flutter 页面切换/Bridge 卸载 | 中 | 路由切换、home shell/Web 模式切换 | 误以为 runtime 被销毁/重复订阅 | root non-autoDispose Container 拥有；Bridge 仅首读；单订阅 | T21/T43；widget/ProviderContainer test | 回退 S5 | S5；Dart |
| R40 | 系统进程回收/Service 重启 | 高 | 低内存/省电杀进程 | 双端状态丢失；无事件 | 同进程重启 generation=1/token 新前缀；Native 不重放；Dart 无 old active（新 runtime） | T17/T47；Device 杀进程 | 重启后 tokenless 重建 | S7/S11；Android+Dart |
| R41 | Overlay 权限变化 | 中 | 撤销/恢复权限 | HIDDEN/removeWindows 静默丢 clip | `windowEpoch++` + `windowAttached=false` + `activeClipToken=null` → Dart 清；不假设 CANCELLED | T15/T17；Device | 恢复后重新请求 grant | S7/S11；Native |
| R42 | 资源更新/包替换/删除/同 packId reload | 中 | reloadPack、切包、删除 | 旧 clip sheet 失效；Dart 预算失配；同 packId 无 windowAttached 中间态 | request 携带 animation/durationMs；reload 完成 `removeWindows` → `windowEpoch++`；Dart 见 epoch/token 清旧；旧事件 token 拒 | T23/T42；Dart+JVM+Device | 回退 S6/S7 | S6/S7/S9；Native+Dart |
| R43 | Channel 中断/发送失败/应答丢失 | 高 | engine 未 attach、exception、handler 挂起 | 请求/事件丢失；悬空 active | grant-before-play；150ms 超时+settle fallback；Provisional TTL 600ms；onClipDone 失败仅诊断；status 健康查询 grace | T18–T20/T25/T27/T33–T35/T45；FakeChannel+Device | 回退 S6/S9；tokenless | S4/S5/S6/S9；双方 |
| R44 | 事件丢失/重复/乱序 | 中 | 主线程延迟、重放、旧回调 | active 残留/重复清理 | gen→token 匹配；无状态幂等；单线程；provisional TTL+settle；statusVersion 排序 | T07/T08/T19/T40；Dart | 回退 S5/S9 | S5/S9；Dart |
| R45 | 长时间暂停/屏幕关闭/Doze | 中 | PAUSED/still/长暂停 | wall timeout 误清或 active 悬挂 | `clipClockRunning` 活动预算；PAUSED/still 暂停；HIDDEN 清；静默不清理；健康查询仅显式失败计数 | T12–T15/T27/T40/T41；Dart+Device | 回退 S8/S9 | S8/S9；Native+Dart |
| R46 | Timer/订阅泄漏 | 中 | 替换/暂停/dispose/容器销毁 | 旧回调清新 clip/资源泄漏 | 单 timer + serial/身份复核；每次清旧 cancel；root provider 单订阅；dispose 全清；测试 fake queue | T21/T22/T43/T44；Dart | 回退 S5/S9 | S5/S9；Dart |
| R47 | 状态恢复/重启旧 clip | 中 | 进程/Engine 重启、Container 重建 | 旧事件污染新状态；token 复用 | 双端重启清；token runtime 实例前缀；authority 从 1；Native detach 清 clips/windowEpoch；旧事件 token/gen 不匹配 | T16/T17/T44/T45；JVM+Device | 重启重新授权；回退 | S3/S5/S7；双方 |
| R48 | 旧版本混用/旧 Dart 假 SENT | 中 | 新 Native+旧 Dart / 旧 Native+新 Dart | 误报消费成功/无事件/旧行为变化 | 成套 APK 升级；无 grant 不启 tokenized；旧 Dart requestClip→null→tokenless；旧 Native 缺字段→无 active | T24/T28；Fake+Device | 回退版本；保持 tokenless | S2/S4/S6；发布 |
| R49 | 新增 reaction 类型扩展成本 | 低 | 未来 tickle/annoyed 等 | 需同步 kind 白名单/动画归属/时长/测试 | 协议冻结 kind 集合；新增类型需修订+双方样本+测试；禁止 Native 自造身份 | 扩展评审/测试 | 未支持类型回退 tokenless | 架构；未来 |
| R50 | still/暂停时钟信号不完整 | 中 | 系统 animator scale 变化、透明/遮挡、companion 切换 | 短暂误判 clock；预算早/晚 | `clipClockRunning` 含 animationsOn/dimmed/systemShown/companion/ticket；tick 变化即时发布 + 2s poll 兜底；P0-5 显式失败策略 | T12–T15/T37/T40；Device | 回退 S8；fallback | S8/S9；Native+Dart |
| R51 | requestClip 往返延迟影响手感 | 中 | Flutter 主线程繁忙/低端机 | tap 反馈延迟/回退率 | 同进程通道快路径；150ms fallback；S11 记录 p50/p95；超阈值回 S2 评估 | S6/S11 日志/录屏；Device | 回退 tokenless；不改冻结架构 | S6/S11；Native+Dart+QA |
| R52 | 上游无 attemptId（R04 残留） | 高 | 同会话无间隙重试 | generation 不变；旧/新执行视觉可能混用 | token 保片段；authority 明确降级；不伪造时间戳/随机/哈希；R04 保留 | T10；Dart | 文档/验收不宣称解决 | 上游 Host 协议；未来 |
| **R53** | 150ms 超时后 Dart 幽灵 active | 高（已缓解） | grant 慢于 Native 超时/fallback；settle 丢失 | Dart 保留 active/窗口错配 | Provisional 不耗预算；Native 单决策+settle fallback；TTL 600ms 自动丢弃；status matching token 可 promote | T33–T36/T45；Dart+JVM | 回退 S5/S6 | S5/S6；双方 |
| **R54** | 初始 status/查询与事件乱序 | 中（已缓解） | 查询 V1 晚于事件 V2；立即 tap 无 status；查询失败 | 旧快照覆盖新状态；误用 clock；错误 grant | `statusVersion` 单调应用；`ensureStatus(80ms)` 授权前检查；查询/事件同源；无 status 拒绝 grant→tokenless | T39/T40/T44；Dart | 回退 S4/S5/S9 | S4/S5/S9；Dart |
| **R55** | 正常 status 静默被误判为 Channel 失联 | 中（已缓解） | 长暂停无 status 事件 | 正常长暂停被误清 active | 静默不清理；仅显式 `status()` 查询失败计入 unhealthy；health interval 30s 成功即清零；失败 grace 10s | T27/T41；Dart+Device | 回退 S9 | S9；Dart |
| **R56** | 同 packId reload 未识别旧 clip 失效 | 中（已缓解） | reloadPack 后窗口立即重建，无 windowAttached=false 事件 | Dart 残留旧 active；旧事件错配 | `removeWindows()` 递增 `windowEpoch` 进 status；`activeClipToken=null`；Dart 见 epoch/token 变化清旧；不依赖 packId | T23/T42；JVM+Dart+Device | 回退 S7 | S7/S8；Native+Dart |
| **R57** | Runtime/Bridge 生命周期误实现 | 中（已缓解） | 开发者把 Bridge 卸载当 dispose，或重复创建 runtime | active 丢失/重复订阅/旧回调进入新 runtime | 单一所有权表 §8.4：root ProviderContainer 拥有；Bridge 仅首读；dispose 只在容器销毁；token runtime 前缀隔离 | T21/T22/T43/T44；Dart | 回退 S5 | S5；Dart |
| **R58** | one-shot/overlay-loop/drag loop 时钟语义回归 | 中（已缓解） | 用 `looping` 误当 `reactionLoops` 或反之 | tap 不扣预算 / drag 误耗预算 / 永久卡死 | 字段定义唯一公式；`FrameClock` 只读 getter 定义 `hasTokenizedOneShot`；Kotlin 真值表测试 + Dart derived clock | T37/T38/T12–T15；JVM+Dart+Device | 回退 S8 | S8；双方 |
| **R59** | requestId/generation/token 溢出 | 低（已缓解） | 极端长生命周期/注入 | 回绕/重用导致旧事件碰撞 | 三者均 fail-closed：requestId 溢出停止 tokenized；generation 饱和拒绝新 grant；token tryNext null 拒绝；不回绕 | T46/T47；Dart+JVM | 回退 S3/S5 | S3/S5；双方 |
| **R60** | Provisional grant 启动后 settle 与 status 均丢失 | 低 | 极端通道丢消息 | Native 可能已播放，Dart TTL 丢弃 provisional → 后续 onClipDone 无 active 被忽略（无幽灵，仅无生命周期跟踪） | Native status 发布在 started 前（便于 status 备份 promote）；TTL 600ms；onClipDone 匹配 provisional 仍可清理；预算/状态不泄漏 | T33/T39/T40；Dart+JVM+Device | 回退 S5/S6 | S5/S6；双方 |

---

## 14. 阶段门禁

| 门禁 | 通过条件 | 阻塞阶段 | 未通过处理 |
|---|---|---|---|
| **G0 — 基线与审计一致** | S1 核对 HEAD/status/remote/frozen 与 §1 一致 | 全部 | 停止报告差异；不切分支/不改历史 |
| **G1 — Rev.4 与解冻批准** | 人工/ChatGPT 针对性复核通过：P0-1..P0-6 已解决（或批准替代）、P1 无矛盾、请求/授权/超时状态机完整、Runtime 生命周期明确、one-shot 时钟有源码+测试设计、S1–S14 顺序/文件边界一致、无未批冻结改动；批准 **U1+U2+U3**（U4 可选） | S3–S14 | 不进入编码；若 U1/U2 被拒 → 方案终止于审计，Stage4 保持挂起 |
| **G2 — Dart 身份/协议/Runtime** | S3–S5 单测+全量 442+analyze 全绿；T33–T36/T39/T43/T44/T46/T47 Dart 通过；无 `PetState/Mood/Signals` 写入或文件修改；provisional/TTL/settle 状态机通过 | S6 | 修复/回滚 S3–S5；不得先写 Native |
| **G3 — Native 入口/生命周期** | S6–S7 Kotlin 283+新增全绿；T25/T26/T34–T36/T42/T48 JVM 通过；旧 tokenless/N1–N38 全回归；无 Channel 新增/无 TIMEOUT/reactionToken | S8 | 回退 S6/S7；若需改 OverlayPolicy/Visibility/Service → 停下申请 |
| **G4 — 活动时钟/预算同步** | S8–S9 真值表/T12–T15/T37/T38/T40/T41/T27 全通过；one-shot=true、drag=false 有 JVM+Dart 证据；暂停不误清；无 600ms；无 Channel 出站；无泄漏 | S10 | 回退 S8/S9；重新评审时钟/预算，不硬写假信号 |
| **G5 — 跨端自动化** | S10 P01–P20 双端样本、T01–T48 适用项、双 Engine instrumentation（有设备则跑，无设备编译并标注未执行） | S11 | 修复或注明未执行；Fake/JVM 不算设备验收 |
| **G6 — 真机验收** | S11 设备矩阵全部有 logcat/录屏/延迟记录；同 packId reload、暂停/still、权限、窗口重建、快速点击、drag、双 Engine（若可）通过 | S12–S14 | 回 S6–S9 修复后重走 S10/S11；门槛不降 |
| **G7 — 回归/文档/交付** | S12 全量回归+冻结 diff 仅批准文件+clean；S13 文档/协议/风险一致；S14 提交链完整/独立/证据齐全 | 结项 | 不交付“通过”结论 |
| **G8 — 最终状态口径** | 仅 G0–G7 全满足可称「E3 Dart 阶段 4 通过」；否则保持挂起/有条件/未通过；E3 全链路仅在 X9–X12+设备证据齐全后可称闭环 | 结项 | 如实标注未完成/阻塞项 |

---

## 15. 回滚策略

1. **阶段独立提交：** S3–S13 每阶段独立提交；`git revert <sha>` 回退；不改历史、不 reset/rebase/amend、不 push。
2. **协议天然降级：**
   - 只回退 Dart runtime/协议扩展：新 Native 调 `requestClip` 无合法 grant → 立即/150ms fallback tokenless；`onClipDone` 旧 Dart/default 仅在无 grant 时不发生；旧行为保持。
   - 只回退 Native：旧 Native 不调 `requestClip`，不要求新 status 字段；新 Dart `hasClipStatusFields=false`，无 active；旧视图保持。
3. **字段/方法新增向后兼容：** `requestClip`/`onClipRequestSettled` 为新方法；status 四字段为新增可选；`onClipDone` 三键不变；回退不会破坏旧版（旧 Dart 忽略未知 status 字段；旧 Native 缺字段由新 Dart 拒绝 grant，不走错状态）。
4. **缺陷修复：** S10/S11 发现缺陷回对应阶段单独修复提交，不混入测试/文档阶段；失败提交不保留。
5. **回滚触发：** 冻结越界、旧回归失败、协议不一致、幽灵 active/重复事件、设备项失败、拒绝 U1/U2 → 停止并回退相关阶段。
6. **无数据迁移：** 无新磁盘格式/存储键，回滚无数据兼容问题。

---

## 16. 最终验收标准

只有同时满足才可将 **E3 Dart 阶段 4** 标为**通过**：

1. **G0–G7 全部通过**；B1–B8 与 Rev.4 的 P0-1..P0-6/P1-1..P1-4 按批准方案实施，无未审计偏离。
2. **协议（P0-2/P0-3）：** `onClipDone` 三键冻结；`requestClip` 精确四键/严格类型/kind 白名单/animation 资源归属/durationMs 双端一致；grant 精确三键或 `{accept:false}`；`onClipRequestSettled` 精确 `{requestId,outcome}`；requestId 单调/当前 pending 关联/重复与迟到 grant 无效；Provisional+TTL 600ms+settle 消除幽灵 active；无第二 Channel/无 TIMEOUT 事件/无 `reactionToken`/无 `presentationRevision`。
3. **身份（P0-6）：** Dart 独占创建；`RunInstanceKey` host 用 `[kind,id]`（不含 name）、attemptId 优先、since 来源/快照稳定性/缺失降级符合 §7.1；Authority 初值 1/首 run 2/同 key 稳定/无 run 保持 ≥1/无随机时间戳 FNV；generation 与 token 溢出 fail-closed，不回绕/重用；R04 限制保留且不宣称解决。
4. **Runtime 生命周期（P0-4）：** `overlayClipRuntimeProvider`/`runGenerationAuthorityProvider` 为 root non-autoDispose，由 ProviderContainer 拥有；Bridge 卸载/Widget rebuild 不销毁；Container dispose 完整清理 timers/subscriptions/handler/状态；Engine detach 双端清理、旧 runtime/producer 不污染新 Engine；只读观察 `PetState/Signals` 但冻结文件 0 diff、无业务写入。
5. **时钟与预算（P0-1/P0-5）：** 四字段 status 语义/命名统一；one-shot tap 正常 `activeClipToken=t, clipClockRunning=true`；drag loop `activeClipToken=null, clipClockRunning=false` 不消耗预算；PAUSED/still/dimmed 暂停不误清；HIDDEN/removeWindows/same-packId reload 经 epoch/token/window 清理；初始 status/查询/事件乱序/静默/显式失败/旧 Native 缺字段按 §7.8/§7.9；预算只在 derived clock true 消耗、同一语义不重置、timer 回调复核身份/时钟、超时仅本地清理不发 Channel。
6. **测试（B7）：** T01–T48 适用项全部在对应层级通过；Dart 全量 442+新增全绿；Kotlin 283+新增全绿；analyze 0 errors/0 warnings（infos 如实记录）；旧测试不跳过/不删除；协议样本 P01–P20 双端一致；明确区分 JVM/Dart fake/MethodChannel/instrumentation/真机证明边界。
7. **设备：** S11 设备矩阵（单 tap/快速连点/替换/drag 计数 0/1、PAUSED/still/系统动画关闭/HIDDEN/SHOW 恢复、同 packId reload、权限/切包/窗口重建、Engine detach/attach、延迟记录）均有 logcat/录屏证据；**未执行/未通过不得写通过**。
8. **兼容：** 旧 Native+新 Dart、新 Native+旧 Dart、旧包、tokenless、drag 行为全回归不变；无假 SENT 新路径；成套 APK 升级语义验证。
9. **范围：** 仅 U1/U2/U3（及可选 U4）批准文件变化；冻结区 0 diff；工作区 clean；每阶段独立提交、父链清晰；无 push/merge；未启动 Phase 0/1。
10. **文档：** 三份主文档与代码/测试/风险一致；B8 历史冲突已标记/更新；报告含实际命令/退出码/数量/设备证据/未完成项。

**状态口径：** E3 Native 阶段 1–3 沿用「有条件通过」；E3 Dart 阶段 4 现在仍「未实施/挂起」；E3 全链路未闭环；Phase 0/1 门禁不变；远端未推送。

---

## 17. 尚未解决的问题与明确责任方

| # | 问题 | 状态 | 影响 | 责任方/路径 |
|---|---|---|---|---|
| O1 | 上游无可靠 `attemptId`（R04）：同会话无间隙重试 generation 不变 | 已知限制；Rev.4 保留 | 极端快速重试同 gen；由 token 兜底；不得宣称解决 | **Host/Session 协议所有者**（未来立项，需审批冻结业务协议） |
| O2 | WebView Companion surface 未接入 E3 身份 | 明确 out of scope | 该 surface 仍无 clipToken/onClipDone；Native 在 companion 活跃时不请求身份 | **iOS/Web Companion 负责人**（未来独立协议） |
| O3 | Phase 1 Renderer / 统一 visual presentation | 冻结，不引入 PetPresentationController/Adapter | 未来跨 surface 统一视觉呈现需新设计 | **Phase 1 架构负责人**（解冻后立项） |
| O4 | 真机设备与 CI 自动化缺口 | `adb devices` 空；CI 不触发本分支/无 instrumented job | S11 与部分 S10 当前环境无法执行；不能写 CI/设备通过 | **QA/发布负责人**（提供设备/审批 CI 解冻） |
| O5 | U1/U2/U3 解冻批准 | 待批准 | 未批则不得进入 S3/不改 Native | **架构审批人/ChatGPT**；本报告等待针对性复核 |
| O6 | requestClip 往返延迟 p95 未在真机测得 | 待 S11 测量；150ms 为失败上限 | 低端机主线程繁忙可能增加 fallback/迟滞 | **S11 Native+Dart+QA**；超阈值回 S2 重新评估 |
| O7 | 多宠物/多 Overlay 实例 | 当前单实例，未支持 | 单 lane 不适用多实例 | **产品/架构负责人**（未来 surface-key 化） |
| O8 | `pet_visual.dart:7` 注释与历史文档冲突 | 已识别未改（只读） | 文档准确性 | **U4/U3 批准人**；S13 处理 |
| O9 | Android instrumentation 依赖/风格 | 现有 `android.test` 风格、无新依赖；无 pet 设备测试 | S10 instrumentation 受设备限制 | **Android 构建负责人+QA**；禁新依赖除非批准 |
| O10 | 进程/Overlay Service 被系统回收后的状态恢复 | 设计依赖重启新 runtime/Native 重初始化/不重放 | 极端场景仅能靠 status/TTL/epoch 清理 | **Android 平台负责人**（S7/S11 验证，风险 R40） |
| O11 | status 四字段为协议新增（需 U1/U2 同步发布） | 纳入 U1/U2 批准范围 | 新 Dart+旧 Native 缺字段只能拒绝 grant/tokenless（已设计） | **审批人/发布负责人**；S2 明确 |
| O12 | 初始 status 查询失败/极慢设备下的 tap 回退体验 | 设计为 ensureStatus 80ms 失败→tokenless；未实测失败率 | 低端机首次 tap 可能回退旧行为（无事件，但视觉正常） | **S11 QA/性能负责人**；若不可接受回 S2 评估预取/超时，不擅改协议 |

> **P0/P1 关闭状态：** P0-1..P0-6、P1-1..P1-4 在设计中均已解决并落到协议/状态机/测试矩阵；剩余 O1–O12 均为「上游未来增强 / 设备与 CI 证据 / 解冻批准 / 文档收尾 / 性能实测」类，不阻塞 Rev.4 针对性复核；但 U1/U2 未批前不进入编码。

---

## 18. 最终审批建议与交付摘要

### 18.1 最终架构审批建议

**建议：有条件批准 Rev.4 架构及 U1/U2/U3 解冻申请（U4 可选），进入针对性复核签署；签署后按 S1→S14 顺序实施。**

- **条件（签署前核对）：** ① 确认 P0-1 四字段时钟公式与 §8.3 真值表；② 确认 P0-2 的 requestClip/grant/settle 精确 schema 与 P01–P20 样本；③ 确认 P0-3 Provisional + Settle + TTL 600ms 状态机；④ 确认 P0-4 生命周期所有权表（Bridge 卸载不销毁 runtime，ProviderContainer 拥有）；⑤ 确认 P0-5 初始 status/版本排序/静默 vs 显式失败/预算算法；⑥ 确认 P0-6 host 规范化/attemptId/since/溢出 fail-closed；⑦ 确认 U1 清单包含 `FrameClock.kt` 只读 getter 与 `ClipFrameCoordinator.kt` Host 回调，且不修改 OverlayPolicy/Service/Manifest；⑧ 确认 U2 不改 `PetStage`/`PetState/Mood/Signals` 文件。
- **不建议的选项：** 跳过 U1 仅做机制层（无法闭环且已在 Rev.2/3 证明不可交付真实事件）；把 `PetStage` 接入为消费者；恢复历史 P1–P7 presentation/`presentationRevision`；以固定 wall timeout 代替活动时钟。
- **若拒绝 U1 或 U2：** 项目应停在审计阶段，维持 Stage4 挂起；不得启动 S3 或改动 Native。
- **若批准：** 先执行 S1 复核基线（若 HEAD 变化即停止），按 §10 阶段门禁逐阶段提交；每阶段独立验收，不合并提交；S10/S11 无设备项如实标注。

### 18.2 交付摘要（四部分）

1. **做了什么：** 在保持 Rev.3 核心架构不变的前提下，针对 P0-1..P0-6 与 P1-1..P1-4 完成定向修订：定义四字段 status（`statusVersion/windowEpoch/activeClipToken/clipClockRunning`）及 one-shot/drag loop/PAUSED/still/HIDDEN 真值表；冻结 `requestClip`/grant/`onClipRequestSettled` 精确协议与 P01–P20 样本；引入 Provisional Grant + Settle + TTL 600ms 解决 150ms 超时竞态；统一 root ProviderContainer 生命周期所有权；明确初始 status/查询乱序/静默/显式失败与唯一预算算法；补齐 RunInstanceKey 规范化/快照稳定性/溢出 fail-closed；修订 S1–S14、文件清单、T01–T48 测试矩阵、R35–R60 风险表、门禁/回滚/验收/责任方；重新核实仓库源码并重跑基线测试（Dart 442、Kotlin 283、analyze 0 errors/0 warnings/19 infos）；未修改仓库。
2. **结果如何：** 六个 P0 与四个 P1 在设计中全部关闭（状态见 §0.2）；Rev.4 完整报告与证据包已生成；P0-1 有源码行号与真值表证明设计、P0-2 有完整样本、P0-3 有双方状态机、P0-4 有单一所有权表、P0-5 有 10 种状态场景与预算算法、P0-6 有源码核实与稳定性/溢出规则；T01–T48 覆盖任务书全部新增场景；未执行代码实现、未执行设备测试。
3. **遗留什么：** 仍需人工/ChatGPT 针对性复核并批准 U1/U2/U3；上游 attemptId（R04）需另立项；设备/CI 证据缺失（adb 空、CI 不触发本分支）；companion/Phase 1 统一视觉不在范围；requestClip 延迟 p95 待真机测；文档更新需 U3 后在 S13 执行；`pet_visual.dart:7` 仅 U4 可选；所有实现/测试均为未来阶段，尚无代码结果。
4. **下一步：** ① 审批人按 §18.1 核对并批准 Rev.4 + U1/U2/U3；② 批准后由编码 AI 从 S1 开始，严格按 §10/§14 每阶段独立提交与门禁执行，禁止跳阶段/合提交/越界；③ S10/S11 提供设备/CI 证据；④ 全部 G0–G7 通过后再评估 Stage4 通过与 E3 全链路闭环；未获批前保持「不启动 S3、不改 Native、不开始生产实现」。

## 附录 A：Rev.1 → Rev.2 → Rev.3 → Rev.4 差异摘要

- **Rev.1：** 初版预审；确认 Stage4 未实现、B1–B3 阻塞、600ms 不成立、给出初步测试矩阵。
- **Rev.2：** 修正 ahead/behind 为 ahead 10/behind 0；B1 仅机制层/阻塞、B2 无消费者架构阻塞、B3-A Authority、固定 wall timeout `duration+2000+500`、D0–D6。
- **Rev.3：** 定案 Request-Grant（`requestClip`）、独立 `OverlayClipRuntime`（PetStage 不接入）、组合 RunGenerationKey/Authority、Native `clipClockRunning` 活动预算、完整应答表/32 项矩阵、S1–S14、U1–U4。
- **Rev.4（本文）：**
  1. **P0-1：** 精确区分 overlay `looping` / `reactionLoops` / tokenized active；status 从 1 字段扩展为 **4 字段**（`statusVersion`、`windowEpoch`、`activeClipToken`、`clipClockRunning`）；给出 one-shot=true、drag loop=false 与 PAUSED/still/HIDDEN/恢复真值表；U1 增加 `FrameClock` 只读 getter 与 Coordinator `onClipCleared`。
  2. **P0-2：** 冻结 `requestClip` 4 键、grant 3 键/`{accept:false}`、`onClipRequestSettled` 2 键、状态 4 字段完整 schema/校验/样本 P01–P20；明确非法 vs 策略拒绝/旧 requestId 规则。
  3. **P0-3：** 引入 Provisional Grant + Settle + TTL 600ms；Native broker 单决策状态机；解决 150ms 超时幽灵 active、迟到/重复 grant、旧请求污染。
  4. **P0-4：** 新增生命周期所有权表：runtime/authority root non-autoDispose 由 ProviderContainer 拥有；Bridge 卸载不销毁；Container dispose/Engine detach 明确清理；统一 S5/T21/T22/T16/T29 与 §8。
  5. **P0-5：** 初始 status/查询 `ensureStatus(80ms)`、`statusVersion` 乱序排序、静默≠失联、显式失败 10s grace、旧 Native 缺字段拒绝 grant；统一预算算法（§7.9）含去重/timer 回调复核。
  6. **P0-6：** 源码核实 HostRef.name 不入 key、since/updatedAt 保留规则、attemptId 优先、缺失降级、generation/token 均 fail-closed；R04 保留。
  7. **P1-1..P1-4：** drag 真实链核对与 0/1 计数测试；`windowEpoch` 解决同 packId reload；非法/合法/拒绝/旧请求规则；测试矩阵统一为 T01–T48、允许只读观察 PetState/Signals、Authority holder 明确、证明分层。

## 附录 B：证据包 SHA-256

见 `/workspace/e3-dart-stage4-rev4-evidence/SHA256SUMS.txt` 与 `REPORT_SHA256.txt`。本轮未执行设备测试、未修改仓库、未提交/推送。
