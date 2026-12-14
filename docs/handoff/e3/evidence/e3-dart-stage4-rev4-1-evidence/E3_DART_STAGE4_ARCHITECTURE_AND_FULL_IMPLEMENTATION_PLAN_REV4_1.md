# E3 Dart Stage4 架构决策与全周期实施方案 Rev.4.1

**日期：** 2026-12-15
**性质：** 定向架构修订（只读）；未修改任何生产代码、测试、Native 文件、协议文件、主文档或 CI，未创建/修改提交，未推送/合并/发布，未启动 Phase 0/1 或 S3
**仓库：** `/workspace/repo`
**分支：** `feat/pet-integration-prep`
**审计 HEAD：** `cea558f3d535c6cc0acec1d42f69675fd4e1ee2e`
**远端：** `origin/feat/pet-integration-prep` = `cd9ef203a178c006cc707e3c32551c0d331d6726`
**关系：** 本地 ahead 10 / behind 0；工作区 clean；冻结清单 diff 空
**基准文档：** `E3_DART_STAGE4_ARCHITECTURE_AND_FULL_IMPLEMENTATION_PLAN_REV4.md`（1224 行，SHA-256 `34ddc0c1bbfb46502248e2f37d34c66f8849379bee2a0d15f7c2480de065e228`）
**默认审批状态：** **未批准**。本报告等待下一轮架构复核签署；获批前不启动 S3、不改 Native、不开始生产实现、不解冻 U1/U2/U3。

**结论摘要：** 保留 Rev.4 已通过逻辑复核的核心架构（Native 执行、Dart 授权、`requestClip → grant → tokenized playback`、失败回退 tokenless、独立 `OverlayClipRuntime` 不接入 PetStage、`RunInstanceKey + RunGenerationAuthority`、Native 活动时钟驱动 Dart 活动预算、无第二 Channel/TIMEOUT 事件/`reactionToken`/`presentationRevision`、S1–S14 顺序）。针对 Rev.4 复核发现的 **P0-A 并发 `requestClip` 竞态、P0-B Riverpod 重算与 Runtime 所有权、P0-C Companion 接管状态一致性、P0-D `settle(started)` 后无法确认 Native 启动、P0-E 双消息丢失生命周期跟踪、P1-A 非法请求与 fallback 旧状态一致性**，以及 status 协议专项 12 项逐一给出源码核实、明确裁决与测试：Dart 请求操作改用 `requestSerial` + 每个 `await` 后二次校验 + early-settle；Authority/Runtime 改为**零动态 watch**的 root Provider，动态业务观察移到独立 binding Provider（`ref.listen` / `ref.read`）；Companion 接管采用 **方案 A（立即静默终止 tokenized clip）**并将 `companionRendering` 提升为常驻必填 status 字段；`settle(started)` 后引入携带 `baselineStatusVersion` 的**启动确认状态机**（1s 查询、最长 3s fail-closed）；Provisional TTL 到期进入**有限期 Reconciliation**（2s、500ms 查询、可确认转正/确认消失/超时退出）；**任何 malformed `requestClip` 先清旧状态再抛错**，与 Native tokenless fallback 替换旧 clip 的实际行为一致。测试矩阵扩展为 **T01–T56**（新增 T49–T56），风险表更新 R53/R60 并新增 R61–R68，门禁 G0–G8 同步修订。**Rev.4 中关于 Companion 暂停、非法请求保留旧 active、运行时 `watch` Authority、Active 启动确认无期限、R60 低风险等表述已被本版取代。**

---

## 0. Rev.4 → Rev.4.1 修订对照与 P0/P1 关闭状态

### 0.1 Rev.4 → Rev.4.1 差异表

| 问题/主题 | Rev.4 状态（缺口） | Rev.4.1 修订位置与结论 |
|---|---|---|
| **P0-A** Dart 并发 `requestClip` 竞态 | handler `await ensureStatus(80ms)` 期间可被新请求交错；`lastSeenRequestId` 只保护 ID 不保护旧协程；旧请求恢复后可能创建 Provisional/覆盖新状态 | §4.6 比较；§6.4 四种时序；§7.2/§7.12 引入 `requestSerial`（操作代数）+ `_RequestOp`：**每个 `await` 后重新验证 `serial`/disposed**；新请求入口同步递增 serial 并清旧；旧请求恢复只能返回 `{accept:false}`；early settle fallback 记录；dispose 同步失效；T49 覆盖；S5 |
| **P0-B** Riverpod 重算与 Runtime/Authority 所有权 | Rev.4 只写“root non-autoDispose”，S3/S5 写“Authority 供 Runtime watch / runtime 只读 watch 业务 Provider”；Riverpod **非 autoDispose 仍会随 `ref.watch` 依赖变化而重算重建**，会丢状态/重复订阅 | §2.7 源码证据；§4.7 比较；§7.1/§8.4 裁决：`runGenerationAuthorityProvider` 与 `overlayClipRuntimeProvider` **零动态 `watch`**（仅 `ref.read` 取 channel/authority/pack 读取器），动态观察移至独立 `overlayClipBindingProvider`（`ref.listen<PetState/PetSignals/currentPetPackProvider>` + 初始 `ref.read` 同步）；补完整场景表；T54 覆盖；S3/S5 |
| **P0-C** Companion 接管与退出 | Rev.4 §8.3 写“token 可能保留”、§7.8 写“companionRendering=true 清 Active”，两处矛盾；`startCompanion()` 实际仅 `stopLoop()`，未清 reaction；`status()` 的 `companionRendering` 仅在 endpoint 配置时条件输出 | §2.7/§4.8 基于真实 `startCompanion/stopCompanion/retarget/FrameClock.setState` 比较两方案；**采用方案 A：Companion 接管即静默终止 tokenized clip**（`broker.reset` + `player.endReaction()` 丢弃 + `clips.reset()` + `publishStatus`）；`companionRendering` 提升为**第五个常驻必填 status 字段**（bool，默认 false，参与 statusVersion，查询/事件同源，缺失→`hasClipStatusFields=false`）；Companion 退出不恢复旧 clip；T51；S7/S8 |
| **P0-D** `settle(started)` 后无法确认 Native 启动 | Active 仅 `seenNativeActive=false` 等 status；若 status 事件丢失且后续查询返回更新版本 token 不匹配，旧规则“启动前忽略 token 差异”导致 Active 无限停留（clock=false、不耗预算、查询成功不触发 unhealthy） | §4.9；§7.11 启动确认状态机：Active 携带 `startConfirmed`、`startBaselineVersion`、启动截止；status 新版本匹配→确认；新版本不匹配→标记 suspect 并立即显式查询，查询仍不匹配→清 Active；1s 首次查询、500ms 重试、**最长 3s fail-closed 清除**；T50；S5/S9 |
| **P0-E** R60 双消息丢失 | Provisional TTL 600ms 到期即丢弃；若 Native 已播放但 settle+status 均丢失，Dart 无任何跟踪；R60 误标“低风险” | §4.10；§7.9/§8.2 引入 **Reconciliation** 状态（不计作 Active，不耗预算、不阻塞新请求）：TTL 到期进入，2s 窗口、500ms 显式 `status()` 查询；status 新版本 token 匹配→转正 Active（剩余预算从确认时起算），token 不匹配→退出，`onClipDone` 匹配→清理，超时→退出；解释无幽灵/有界；R60 重评 **中**（设计已缓解，保留残留）；T56；S9 |
| **P1-A** 非法 `requestClip` 与 Native fallback 旧状态 | Rev.4 P03–P06/P09 同时写“Dart 旧 active 不变”与“Native fallback tokenless”，但 `player.react(tokenless)` 实际覆盖旧 tokenized reaction，导致 Dart 旧 active 成为幽灵 | §7.2/§7.3/§7.7：**结构非法请求先同步清除旧操作/Provisional/Active/Reconciliation 与 timers，再抛 `invalid_clip_request`**（不更新 lastSeen）；Native 对 error/notImpl/null/非Map/错Map/异常统一 `finishFallback`，tokenless 覆盖旧 reaction（无 cancelled）；旧 `requestId<=lastSeen` 才不改状态；P01–P20 重写为“Dart 状态+Native 状态”双列并新增 P21–P28；T53；S5/S6 |
| **status 协议专项** | 同版本异内容未定义；`windowAttached=false` 旧版快照可能绕过版本排序；`clipClockRunning` 未显式含 `windowAttached`；溢出/requestId 上限未定义；Dart/Kotlin 数值边界无证据；pack/reload 与 duration 竞争未收口；Broker 状态与 Playing 混用；timer 回调身份未统一 | §7.6/§7.8/§7.9/§7.13–§7.15 逐项冻结：同版本异内容=协议违规拒绝并计失败；低版本先丢弃再谈字段；`clipClockRunning` 显式含 `windowAttached && alive(ticket)`；`statusVersion/windowEpoch` 不回绕、饱和 fail-closed；`requestId==Long.MAX` 不再分配；codec 证据（Integer/Long→Dart int，`7.0 is int=false`）；pack change 监听清状态 + grant 前复验 animation/duration/packKey；Broker 独立 `IDLE/PENDING/RESOLVED` 与播放分离；统一 timer serial/identity 复核；T52/T55 |
| **测试矩阵** | T01–T48 | 扩展 **T01–T56**（新增 T49 并发逆序、T50 启动确认恢复、T51 Companion 一致性、T52 同版本冲突、T53 非法请求一致性、T54 Provider 身份稳定、T55 溢出 fail-closed、T56 双消息丢失 reconciliation）；每项注明目标/前置输入时序/Native/Dart/断言/层级/S 阶段/不能证明 |
| **风险与门禁** | R35–R60；G0–G8（G1 条件较泛） | R53/R60 重评，新增 R61–R68；标注实施阻塞风险与未来非阻塞风险；G1 增加并发/Provider/Companion/启动确认/双消息/非法 fallback/T49–T56 六项硬条件；G2–G7 将新测试落入对应阶段 |
| **S1–S14** | 已有阶段骨架 | 保留顺序与独立提交原则；S3 Authority 零 watch + 稳定实例；S4 五字段解析；S5 请求操作 serial/Provider/binding/启动确认骨架；S6 broker 异常回复与 fallback 一致性；S7 Companion 终止与 reload；S8 五字段/companion/statusVersion/clock；S9 启动确认恢复、Reconciliation、预算/溢出；S10 T49–T56 跨端；S11 保留真机门槛；S12–S14 回归/文档/交付 |

### 0.2 P0/P1 逐项关闭状态（设计层）

| 项 | 状态 | 设计结论 | 仍需实现/设备验证 |
|---|---|---|---|
| P0-A | **设计已解决（待实现验证）** | `requestSerial` + 每 await 后身份复核；新请求同步 supersede；malformed 同步清旧；early settle；dispose 失效；T49 | S5 Dart fake timer/MethodChannel；S10 集成 |
| P0-B | **设计已解决（待实现验证）** | 两个 root Provider 零动态 watch；binding Provider 独立 `ref.listen`；pack 通过 listener 通知；complete 生命周期/场景表；T54 | S3/S5 ProviderContainer 测试 |
| P0-C | **设计已解决（待实现验证）** | **方案 A**：接管即静默终止 tokenized；`companionRendering` 常驻第五字段参与版本；查询/事件同源；退出不恢复旧 clip；T51 | S7/S8 Kotlin+Dart；S11 真机 |
| P0-D | **设计已解决（待实现验证）** | Active 携带 baseline/confirmed/截止；匹配确认；新版本不匹配→立即查询确认后清除；最长 3s fail-closed；T50 | S5/S9 fake timer + 查询 fake；S11 真机 |
| P0-E | **设计已解决（待实现验证）** | TTL 到期→Reconciliation 2s/500ms 查询；可转正/退出/onClipDone/超时；无 Ghost/有界；R60=中；T56 | S9 fake clock；S10/S11 通道异常验证 |
| P1-A | **设计已解决（待实现验证）** | malformed 清旧再抛错；stale 不动；Native 所有异常回复统一 fallback tokenless 覆盖旧 clip（无 cancelled/无旧 active）；P01–P28 双状态；T53 | S5/S6 Kotlin+Dart 契约测试 |
| 专项 12 项 | **设计已解决（待实现验证）** | 见 §7.6–§7.15 逐项；T52/T55 及 P 系列 | S4/S5/S8/S9/S10 |

> “设计已解决”仅指报告内的协议/状态机/所有权无歧义；**不代表代码已实现或测试已通过**。本报告默认**未批准**，不得据此启动 S3。

---

## 1. 审计基线与证据索引

### 1.1 本轮重新核验（2026-12-15，原始命令/输出）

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
$ git status -sb
## feat/pet-integration-prep...origin/feat/pet-integration-prep [ahead 10]
$ git ls-remote origin refs/heads/feat/pet-integration-prep
cd9ef203a178c006cc707e3c32551c0d331d6726	refs/heads/feat/pet-integration-prep
$ git diff --name-only HEAD -- <pet Native/Dart/UI/.github/docs/pets 冻结清单>
(空 = 冻结清单无未提交差异)
$ sha256sum E3_DART_STAGE4_ARCHITECTURE_AND_FULL_IMPLEMENTATION_PLAN_REV4.md
34ddc0c1bbfb46502248e2f37d34c66f8849379bee2a0d15f7c2480de065e228
```

提交链不变：`cd9ef203 → c041b409 → 000b7a91 → 1ebc058b → eb2a10b8 → 5ad9ec39 → 4c21ebee → 95457ec0 → 650cfe69 → d8bd9f84 → cea558f3`；全部为本地提交，远端仍 `cd9ef203`。

### 1.2 本轮重新执行测试基线

```text
$ cd app && DSH_TEST_FONT_DIR=/usr/share/fonts/opentype/noto flutter test test/pets
01:22 +442: All tests passed!        DART_TEST_EXIT=0
$ flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets
19 issues found.                      ANALYZE_EXIT=0; errors=0 warnings=0 infos=19
$ cd app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"
BUILD SUCCESSFUL in 3m 25s           KOTLIN_EXIT=0
KOTLIN_PET classes 26 tests 283 failures 0 errors 0 skipped 0
$ adb devices
List of devices attached（空）
```

**仅为 Rev.4.1 前回归基线，不是 Stage4 已实现证据。** Flutter 3.50.1；CI（`.github/workflows/android.yml:8-22`）仅 `main`/`ui-chuan-shui`/tags 触发，不跑本分支；pet job（249-266）只跑 analyze + `test/pets`，无 instrumentation；`androidTest` 仅 3 个 phone/shell 文件；`integration_test` 仅 `ios_engine_check.dart`。

### 1.3 证据包目录（`/workspace/e3-dart-stage4-rev4-1-evidence/`）

| 文件 | 内容 |
|---|---|
| `baseline.txt` | 分支/HEAD/status/ahead-behind/远端/冻结 diff/log/Rev.4 SHA-256 |
| `p0a-concurrency.txt` | `PetOverlayChannel._listen` handler 分发与 Flutter `setMethodCallHandler` 源码；当前无 `requestClip` 实现 |
| `p0b-provider-lifecycle.txt` | Riverpod 3.4.3 `Provider` 默认 `isAutoDispose=false`、`invalidateSelf` 重算/`runOnDispose` 源码；Provider 声明、Bridge 挂载、ProviderContainer 测试模式 |
| `p0c-companion.txt` | Companion 字段、`status()` 条件输出、`evaluate` 分支、`startCompanion/stopCompanion/retarget/startLoop/tick/drawStill/onPoke`、`companionCanRender`、`FrameClock.setState/endReaction` |
| `p0d-e-p1a-status.txt` | status 现状、Plugin 方法表、`FrameClock.react` 覆盖语义、Dart status 解析、`PetAnimation.durationMs` |
| `protocol-codec-boundaries.txt` | Flutter `StandardMessageCodec` Integer/Long 分支与 Dart `is int` 实测输出 |
| `dart-pet-tests.log`、`dart-pet-analyze.log`、`kotlin-pet-tests.log`、`flutter-version.json`、`adb-devices.txt`、`command-results.txt`、`SHA256SUMS.txt` | 本轮重新执行日志与校验清单 |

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

### 2.7 Rev.4.1 新增源码核实（P0-A..P0-E/P1-A）

1. **Riverpod 3.4.3 语义（`p0b-provider-lifecycle.txt`）：**
   - `pubspec.yaml:45` `flutter_riverpod: ^3.4.3`；`Provider` 构造默认 `isAutoDispose = false`（`riverpod-3.4.3/lib/src/providers/provider.dart:17-32`）。
   - 但依赖变化会调用 `invalidateSelf`：设置 `_mustRecomputeState`、执行 `runOnDispose()`、schedule refresh（`core/element.dart:816-855`），随后 `create(ref)` 重新执行（`element.dart:751`）生成**新值对象**。因此“非 autoDispose”只保证**无人监听时不立即销毁**，**不保证**依赖变化时不重建。
   - 结论：`runGenerationAuthorityProvider` 与 `overlayClipRuntimeProvider` 若内部 `ref.watch(petStateProvider/petSignalsProvider/currentPetPackProvider)`，会随业务状态更新被反复重建，导致 timers/subscriptions 泄漏与状态丢失；必须采用零动态 watch + 独立 binding Provider `ref.listen`（§7.1/§8.4）。
2. **Companion 真实链（`p0c-companion.txt`）：**
   - `companionCanRender = selected && !fallback && shown && interactive && systemShown && !capturing && !powerSave`（`CompanionFloatPolicy.kt:71-74`）。
   - `evaluate()` SHOWN 分支：`if (companionAllowed()) startCompanion() else stopCompanion()`（`PetOverlay.kt:533`）；`startCompanion()` 先 `stopLoop()`（582）并创建 WebView renderer；`companionView != null` 时 `retarget()` 仅 `companionView.state(...)` 后 return（777），`startLoop()`/`tick()`/`drawStill()` 都因 `petView?.companionGeometry != null` 直接 return（825/876/800）。
   - `FrameClock.setState()`（121-134）**不清 reaction**；`startCompanion()` **未调用** `endReaction()`；`stopCompanion()` 清 `stateKey` 后 `retarget()` + `drawStill()`（644-665）。因此当前实现下 tokenized reaction 在 Companion 期间被冻结保留，退出后会恢复——与 Rev.4 §7.8“companionRendering=true 清 Active”不一致，属真实缺口。
   - `status()` 当前仅在 `companionEndpoint != null` 时条件附带 `companionRendering/companionFallback/companionProblem`（`PetOverlay.kt:458-462`）；`onPoke` 在 companionView 非空时只调用 `companionView?.tap(x,y)`，不启动 sprite reaction（1269）。
   - Dart `PetOverlayStatus.fromMap` 已解析 `companionRendering`（`overlay_channel.dart:90`），默认 false，但旧 Native 可能缺键。
3. **status/版本/时钟现状（`p0d-e-p1a-status.txt`）：**
   - `status()`（419-463）无 `statusVersion/windowEpoch/activeClipToken/clipClockRunning`；`publishStatus()`（558-564）仅在 `s != lastStatus` 时回调 `onStatus`；`attachProducer` 重置 `lastStatus=null` 且不立即推送初始 status；`status()` 查询与事件都由同一 `status()` 计算但目前无版本。
   - `windowAttached = (petView?.isAttachedToWindow == true)`（447），与 `alive(petTicket)` 不完全等价（视图脱离窗口过渡期可为 false），故 `clipClockRunning` 必须显式包含两者。
   - `animationsOn() = machine.last?.reduceMotion != true && ValueAnimator.areAnimatorsEnabled()`（1136）。
4. **帧/播放覆盖语义（`p0d-e-p1a-status.txt`）：**
   - `PetOverlay.react()`（799-805）：`player.react(a, loop, uptimeMillis(), clip)` 直接覆盖 `reaction/reactionClip/reactionPending`（`FrameClock.kt:140-148`），**不调用 `endReaction`、不产生 CANCELLED**。tokenless fallback 播放在旧 tokenized reaction 正在播放时会直接覆盖它 → Dart 旧 Active 必须被清，印证 P1-A。
5. **编解码边界（`protocol-codec-boundaries.txt`）：**
   - `StandardMessageCodec.writeValue` 对 `Integer` 走 32 位 int、`Long` 走 64 位 int；读取 int 时 32 位内返回 `Integer`、64 位返回 `Long`；Dart `int` 为 64 位有符号，`7.0` 是 `double`（`7.0 is int == false`，实测输出）。Kotlin 侧接受 `Byte/Short/Int/Long`，拒绝 `Double/Float/BigInteger/String/Boolean`；范围 1..`Long.MAX_VALUE` 两端一致。
6. **pack/animation/reload（既有证据 + §2.3/§2.6）：**
   - Dart `PetAnimation.durationMs = frames.fold(0, (s,f)=>s+f.ms)`（`pet_pack.dart:50-55`）；Native `PetAnimation.totalMs` 为帧 ms 和；`reloadPack` 同 packId 走 `ensurePack(reload=true)` → 替换 loaded 后 `removeWindows()` → `evaluate()`，可能无 `windowAttached=false` 中间事件（已由 `windowEpoch` 覆盖）；Dart 侧需通过 binding Provider `ref.listen(currentPetPackProvider)` 通知 runtime 清状态，不能依赖 `ref.watch`。

---

## 3. B1–B8 独立裁决（Rev.4.1 最终）

| 编号 | 最终裁决 | Rev.4.1 关键补充 | 解冻 |
|---|---|---|---|
| **B1** | 保留 **Request-Grant**：仅 tap（`tapLeft`/`tapRight`）走 `requestClip`；Dart 独占 `ClipIdentity`；Native 单决策 broker（150ms 超时）回退 tokenless；drag 保持 tokenless | Dart 请求处理加 `requestSerial` 防并发交错；malformed 先清旧状态再抛错，与 Native fallback 覆盖旧 clip 一致；broker 对 error/notImpl/null/非Map/异常统一 fallback；P01–P28 双状态样本 | U1+U2 |
| **B2** | 保留独立 **`OverlayClipRuntime`**；不引入历史 `PetPresentationController`/Adapter；`PetStage` 不接入；Native Overlay 是唯一渲染消费方；两个 surface 只共享 `PetState`/`runGeneration`，不共享 clipToken | `Authority`/`Runtime` 变为**零动态 watch** root Provider；新增 `overlayClipBindingProvider` 以 `ref.listen` 观察业务并驱动 authority/runtime；pack 变化经 listener 清 clip 状态；生命周期由 ProviderContainer 唯一拥有 | U2 |
| **B3** | 保留 **组合身份**（`RunInstanceKey` + `RunGenerationAuthority`）；无 FNV/时间戳/随机；R04 限制保留 | Authority 由 binding Provider 通过 `ref.read` 获取并调用 `observe`，Provider 本体无依赖因此实例稳定；generation/token 溢出 fail-closed 不变 | U2 |
| **B4** | 保留 **Native 活动时钟驱动 Dart 活动预算**：`statusVersion`、`windowEpoch`、`activeClipToken`、`clipClockRunning` + **第五字段 `companionRendering`**；one-shot 正常 true；drag loop null/false；PAUSED/still 暂停；HIDDEN/reload 清 | `clipClockRunning` 显式包含 `windowAttached && alive(ticket)`；Companion 接管 **方案 A 终止 clip**（`activeClipToken=null`、`companionRendering=true`、statusVersion++）；`statusVersion/windowEpoch` 不回绕；查询/事件同源同版本；同版本异内容拒收；Active 增加启动确认，Provisional 增加 Reconciliation | U1+U2 |
| **B5** | 保留退出路径原则；细化每条路径的清理者与信号；不假设 CANCELLED；`windowEpoch`+`activeClipToken`+`windowAttached`+`companionRendering` 覆盖 reload/window rebuild/Companion | Companion 进入即静默终止（不恢复旧 clip、不发 cancelled）；malformed 请求清旧状态；dispose 与异步 handler 并发时同步失效；broker reset 覆盖 companion/reload/detach | U1+U2 |
| **B6** | 保留成套 APK 升级（无版本握手）；`ClipChannelOutcome { SUCCESS_ENVELOPE, NOT_IMPLEMENTED, ERROR_ENVELOPE }`；`onClipDone` 三键不变；old Dart 无合法 grant 不启动 tokenized | 统一异常回复表：error/notImpl/null/非Map/错Map/异常→fallback；malformed request 的 Dart error envelope 与 Native fallback 形成一致旧状态清理；新增 status 第五字段与冲突规则 | U1+U2 |
| **B7** | 保留 5 层证明边界；矩阵扩展为 **T01–T56**（新增 T49–T56），每项含目标/前置时序/双端预期/断言/层级/S 阶段/不能证明；Fake/JVM 不冒充设备验收 | T49 并发逆序、T50 启动确认、T51 Companion、T52 同版本冲突、T53 非法请求一致性、T54 Provider 稳定、T55 溢出、T56 双消息丢失 reconciliation | 无（不改 CI） |
| **B8** | 保留历史冲突清单；文档/注释在 S13 同步；`pet_visual.dart:7` 可选 U4 | 补充 Rev.4→Rev.4.1 差异；需在 S13 将 Rev.4 的 Companion 暂停/非法请求保留旧 active/R60 低风险等旧表述一并更新 | U3（+U4 可选） |

---

## 4. 架构方案比较与最终身份/时钟设计

### 4.1 B1：Native 生产事件源（保留 Request-Grant，补充竞态方案）

| 方案 | 身份所有权 | 时序/调用链 | 失败/竞态 | 兼容性 | 维护成本 | 结论 |
|---|---|---|---|---|---|---|
| **A. Request-Grant + Provisional/Settle（推荐）** | Dart 独占；Native 只保存/比较/回传 | tap → `requestClip` → Dart Provisional grant → Native 校验并启动 `playReaction(anim,false,ActiveClip)` → `publishStatus` → `onClipRequestSettled(started)` → 播放 → `onClipDone`；失败/超时 → `settle(fallback)` + tokenless | 单决策 broker：超时/迟到/重复 grant 绝不启动；Dart TTL 600ms→Reconciliation；不残留幽灵 active；Dart 并发由 requestSerial 保护 | 新 Native+旧 Dart → 立即 null/notImplemented → tokenless；旧 Native+新 Dart → 不调用 requestClip；旧行为零改 | 中（broker + settle + 5 个 status 字段） | **采用** |
| B. Dart 预发 lease/token 池 | Dart 预建、Native 消费 | 零往返但池耗尽/补货/消费序号同步复杂 | 池竞态/幽灵 active 更难闭合 | 兼容性一般 | 高 | 不采用 |
| C. Native 生成本地 token | 双重所有权 | 零往返但 Dart 无法验证具体 token；违反「原生不生成 token」 | 旧/新事件碰撞风险 | 破坏冻结协议 | 中 | 拒绝 |
| D. Dart 全量播放命令（Native 只报手势） | Dart 独占 | 两段往返；重复实现动画选择/变体/时长；Native 失去即时反馈 | 异步竞态更多 | 改 Native/presentation | 高 | 不采用 |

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
| **五字段状态 + 活动预算（采用）** | `statusVersion` 排序/冲突拒绝、`windowEpoch` 生命周期、`activeClipToken` 身份/存在、`clipClockRunning` 精确预算时钟（显式含 windowAttached/alive）、`companionRendering`；Dart 活动预算 + Provisional TTL + Reconciliation + 显式失败 grace | one-shot 正常 true；drag loop false；PAUSED/still pause；companion 接管清；HIDDEN/reload/token 消失清；正常 status 静默不清理；仅查询显式失败进入 unhealthy 并 grace 清理 |

### 4.5 P0-3 请求竞态方案比较

| 方案 | 机制 | 竞态结果 | 评价 |
|---|---|---|---|
| 仅 Dart TTL（无 settle） | Dart grant 后 600ms 未确认则丢 provisional | 幽灵 active 有界（≤600ms），但无法区分「已启动」与「超时回退」；若 Native 在 600ms 后才启动？Native 150ms 已 fallback；可保证不长期残留，但确认语义弱、诊断不足 | 作为兜底可，作为完整协议不足 |
| 无超时、Native 无限等 Dart | tap 等 Dart 回复 | Dart 挂起时 tap 永不播放，UX 不可接受 | 拒绝 |
| 两阶段 reserve/commit | Native 先 reserve，Dart 确认后 commit | 两次往返/复杂 | 拒绝 |
| **Provisional + Settle + TTL（采用）** | Dart 回 grant 但标记 provisional（不消费预算）；Native 单决策后发 `onClipRequestSettled{requestId,outcome}`（started/fallback）；Dart 按 requestId 匹配 promote/clear；TTL 600ms 到期转 Reconciliation（§4.10）；状态匹配 token 亦可 promote | 一次请求只有最终决策；迟到/重复 grant 不启动；fallback/超时不会留 active；channel 中断最多 provisional 600ms + 有限 reconciliation；budget timeout 不掩盖协议不一致 | **采用**（Rev.4.1 增补） |

### 4.6 P0-A：Dart 并发 `requestClip` 方案

**事实：** MethodChannel handler（`overlay_channel.dart:377-392`）在 root isolate 逐消息调用；Dart 单 isolate 内异步 handler 在 `await` 处可交错——请求 1 等待 `ensureStatus(80ms)` 或 `status()` 时，请求 2 可进入 handler 并先完成；若旧请求恢复后仍修改 runtime，则会影响新请求或生成幽灵 Provisional。Native broker 只忽略迟到 grant，**无法阻止 Dart 内部状态已被旧协程覆盖**。

| 方案 | 机制 | 评价 | 裁决 |
|---|---|---|---|
| 仅依赖 `lastSeenRequestId` | 每个 await 后仅比较 requestId | 请求 1 已通过入口检查后 await；请求 2 到达后请求 1 恢复仍满足自身校验，可创建旧 provisional | 不足 |
| 将所有 requestClip 串行队列 | 新请求排队等旧完成 | 旧请求完成会消耗 status 时间、产生旧 grant/状态；仍需丢弃过期，延迟最新 tap；队列还需取消/清理 | 不采用 |
| **操作代数 `requestSerial` + 同步 supersede（采用）** | 入口（结构合法且新 requestId）同步 `serial++`、清旧状态、记录 `_RequestOp`；每个 `await` 后与创建 Provisional 前检验 `op.serial==_serial && !disposed`；旧 op 一律返回 `{accept:false}` 且零状态修改；dispose 使 serial 失效；early settle 记录在 op | 简单、可证明、无队列延迟；旧协程物理上无法写入；可与 early settle/超时竞态组合 | **采用** |

### 4.7 P0-B：Provider 所有权与观察策略

| 方案 | 机制 | 问题 | 裁决 |
|---|---|---|---|
| Authority/Runtime Provider 内 `ref.watch` 业务状态 | 直接响应变化 | Riverpod 依赖失效会 `invalidateSelf` → runOnDispose → 重新 create：对象身份改变、timers/subscriptions 丢失或重复、Authority generation 重置 | 拒绝 |
| 用 `Notifier` 状态承载 runtime | Notifier `build` 可被依赖重建 | 同样受 watch 失效影响，且状态对象生命周期绑定重建；需额外保护 | 不采用 |
| **零动态 watch root Provider + 独立 binding Provider（采用）** | `runGenerationAuthorityProvider`/`overlayClipRuntimeProvider` 内部不 `watch` 任何动态状态（仅 `ref.read` 稳定依赖）；新增 `overlayClipBindingProvider` 用 `ref.listen<PetState/PetSignals/currentPetPackProvider>` 并把变化推给 authority/runtime；Bridge 仅负责首次读取与保活 | 所有对象身份稳定至 Container dispose；监听只安装一次；pack 变化由 listener 通知；无重建泄漏 | **采用** |

### 4.8 P0-C：Companion 接管策略比较（方案 A vs B）

| 维度 | 方案 A：接管即终止 tokenized clip | 方案 B：接管仅暂停、退出恢复 |
|---|---|---|
| Companion 渲染本质 | 代码事实：`retarget()` 在 companionView 非空时仅 `companionView.state(...)`；`startLoop/tick/drawStill` 全被 `companionGeometry` 拦截（`PetOverlay.kt:777,825,876,800`）；sprite reaction 不可见 | 同一事实：sprite reaction 在 Companion 期间被隐藏，退出后才重新可见 |
| 需要改动 | `startCompanion` 成功建立 renderer 后：`broker.reset(companion)`（pending fallback settle）、`player.endReaction()` 丢弃、`clips.reset()`、`publishStatus()`；`activeClipToken=null`、`companionRendering=true`、clock=false；退出 `stopCompanion` 照常 `stateKey=null; retarget(); drawStill()`，不恢复旧 reaction | 需在 Companion 期间保持 reaction 与 pending/retry 不推进，且状态字段须同时表达 `companionRendering=true`、`activeClipToken=t`、`clipClockRunning=false`；退出时恢复原 reaction 的 elapsed/pending，需保证 WebView 生命周期/fallback/窗口重建期间不丢失；Dart 需在 companion 期间保留 Active/预算冻结 |
| 状态语义一致性 | 简单：可见 surface 切换→旧 clip 终止；`companionRendering=true` 与 `activeClipToken=null` 一致；Dart 无条件清 Active/Provisional/Reconciliation | 需同时支持“非 Active 但 native token 仍非空”，否则 `activeClipToken!=null` + companion 与 §7.8 “companion 清 Active”冲突；退出恢复旧 tap 在 UX 上突兀（用户已看 WebView 交互） |
| 与 `onPoke` 关系 | Companion 期间 tap 只走 WebView `companionView.tap`，不会创建 tokenized；接管时已有旧 tap 直接丢弃最一致 | 旧 tap 在 WebView 退出后继续播放，与用户期间在 Companion 的交互无因果关系 |
| 失败/丢失路径 | status 丢失时 Dart Provisional TTL/Active budget/health query 或 token 消失清除；无幽灵；旧 clip 不恢复 | 需处理 Companion 意外崩溃/页面 reload/`companionFailed`/PAUSED/HIDDEN 全程保活；复杂且易残留 |
| **裁决** | **采用方案 A**：Companion 接管即终止 tokenized clip；**不发 CANCELLED/onClipDone**（静默，与 HIDDEN/removeWindows 一致）；退出不恢复旧 clip；后续 tap 新 requestId/新 token | 拒绝 |

**`companionRendering` 定义（冻结）：** 既有 status 字段但原实现仅在 `companionEndpoint != null` 时条件附带（`PetOverlay.kt:458-462`）；Rev.4.1 提升为**常驻必填字段**：类型 bool，默认 false，值 `companionView != null`，由 `PetOverlay.status()` 同一构造生成；**参与 statusVersion 内容变化判断**；查询 `status()` 与事件 `publishStatus()` 同源同版本；旧 Native 缺失该键→`hasClipStatusFields=false`（与其余四字段一起判定）→ 新 Dart 永不创建 Active/拒绝 grant。

### 4.9 P0-D：`settle(started)` 启动确认方案

| 方案 | 机制 | 问题 | 裁决 |
|---|---|---|---|
| 仅用活动预算/固定 wall timeout 清 | 等 budget 到期 | clock=false 不耗预算，Active 永不到期；固定 wall 违背 B4 且掩盖状态同步问题 | 拒绝 |
| 新版本 token 不匹配立即清（不查询） | 见更高版本无 token 就清 | 可能误清：grant 回调前主线程已发布的旧 status 事件（更高版本但无 token）延迟到达，若先清会打断真正开始的播放 | 需防误清 |
| **baselineStatusVersion + 启动确认状态机（采用）** | Active 记录 `startBaselineVersion`（Provisional 观测到的最新已应用版本）；仅版本严格更大的 status 参与判断：token 匹配→确认；token 不匹配→置 `startSuspect` 并立即显式 `status()` 核对（结果版本仍不匹配→清；匹配→确认；失败→继续）；1s 首次查询、500ms 重试、**最长 3s 未确认强制清除**（无 Channel） | 既避免旧事件误清，又不无限等待；有界诊断清晰 | **采用** |

### 4.10 P0-E：R60 双消息丢失策略

| 方案 | 机制 | 评价 | 裁决 |
|---|---|---|---|
| 方案二：明确接受降级 | TTL 到期直接 NoGrant，不跟踪；提高风险等级 | 无幽灵但 Native 可能仍在播放且不受 Dart 监督；预算/暂停恢复完全失效，诊断不可见 | 可作为极端兜底，但不作为首选 |
| **方案一：有限期 Reconciliation（采用）** | TTL 600ms 到期后进入 `Reconciliation`（非 Active、不耗预算、无 budget timer、不阻塞新请求）：记录 token/identity/baselineVersion，2s 窗口内每 500ms 显式查询 `status()`；接受新版本 status：token 匹配→转正 Active（`remaining=budgetMs` 从确认时起算，记录 `clip_reconcile_adopted`），token 不匹配（含 null）→退出（`clip_reconcile_absent`）；`onClipDone` 匹配 token/gen→清理（`clip_reconcile_done`）；windowEpoch/windowAttached/companion→退出；2s 到期→退出（`clip_reconcile_expired`） | 不产生幽灵 Active（状态本身非 Active）；资源有上限（最多约 4 次 status 查询 + 单 timer）；Native 仍播放时若通道恢复可被正确接管并恢复跟踪；若通道持续失效则有限退出并把 R60 作为残余风险如实保留 | **采用** |

---

## 5. 最终推荐架构与职责边界（Rev.4.1）

### 5.1 架构图

```text
                 ┌────────────────────────── Flutter App (Dart) ──────────────────────────┐
                 │ PetState / PetMood / PetSignals / currentPetPack （冻结，只读来源）        │
                 │        │ target/runs/pack（只读）                                         │
                 │        ▼                                                               │
                 │  overlayClipBindingProvider (root, 无 watch；ref.listen + ref.read 同步) │
                 │        │ observe(target,runs)                  │ onPackChanged(pack)     │
                 │        ▼                                       ▼                        │
                 │  runGenerationAuthorityProvider          overlayClipRuntimeProvider      │
                 │  (root, zero-watch, stable instance)     (root, zero-watch, stable)     │
                 │   - generation>=1 / key / saturated       - RequestOp(serial, requestId)│
                 │                                           - Provisional / Active        │
                 │                                           - Reconciliation (2s, 500ms)  │
                 │                                           - startup confirm / status    │
                 │                                           - timers (serial-checked)     │
                 │        │   ▲                                   ▲                        │
                 │        ▼   │                                   │                        │
                 │  petOverlayChannelProvider (plain Provider, no dispose, _listen once)   │
                 │   onClipDone / requestClip(serial guard in runtime) / onClipRequestSettled
                 │   statusChanges / status() / push / clipClock from 5-field status       │
                 └────────|────────────────────────────────────┼────────────────────────┘
                          │ requestClip (Native→Dart)  │ grant reply / settle (same channel)
                          ▼                             │
        ┌──────────── Native Android Overlay (PetOverlay / Plugin) ──────────────────────┐
        │ ClipRequestBroker: IDLE / PENDING(reqId,150ms) / RESOLVED(lastOutcome)           │
        │   valid grant → playReaction(anim, loop=false, ActiveClip) → publishStatus()    │
        │                 → send onClipRequestSettled(started)                            │
        │   reject/error/notImpl/null/nonMap/timeout → settle(fallback) → tokenless play  │
        │   播放状态独立由 FrameClock.reacting/reactionClip 表示，broker 相位不等于 Playing  │
        │ FrameClock: reactionClip / reactionLoops / still；getter: tokenizedClipToken    │
        │ Coordinator: pending/base retries；onClipCleared→publishStatus                  │
        │ Companion takeover (方案A): broker.reset + endReaction 丢弃 + clips.reset +     │
        │   publishStatus(activeClipToken=null, companionRendering=true)                  │
        │ status(): statusVersion, windowEpoch, activeClipToken, clipClockRunning,         │
        │           companionRendering（五字段常驻；查询/事件同源同版本；不溢出）           │
        └─────────────────────────────────────────────────────────────────────────────────┘
Flutter PetStage（冻结）：只读 PetState + 本地 reaction；不订阅 onClipDone，不共享 clipToken。
WebView Companion：独立 surface；接管时终止 tokenized clip（不恢复、不 CANCELLED）；tap 只进 WebView。
```

### 5.2 原则

1. **单一身份所有权：** 仅 Dart `OverlayClipRuntime` 创建 `ClipTokenSequence` 值，并读取 `RunGenerationAuthority`；Native 只保存/比较/回传，不生成身份。
2. **授权先于播放且双确认：** Dart grant 只是 provisional；Native 通过 `settle(started)` 或 status `activeClipToken` 匹配成为 Active；Active 还必须经过启动确认（是否 settle 驱动）才成立预算时钟；任何失败/超时/旧版本回退 tokenless，不混入状态机。
3. **单 surface 单 lane：** Native Overlay 唯一 active lane；`PetStage` 独立保留；Companion 接管即终止 tokenized clip（方案 A），退出不恢复；不共享 clipToken。
4. **暂停/销毁分离：** PAUSED/still/dimmed → 暂停预算不清理；HIDDEN/removeWindows/Engine detach/reload/Companion 接管 → 静默销毁 + status epoch/token/companion/window 清理；不假设一定发 CANCELLED；非法请求 fallback 也按“新 tap 覆盖旧 clip”清旧状态。
5. **证明分层：** JVM/Dart fake/MethodChannel/instrumentation/真机证据不可互替；`SUCCESS_ENVELOPE` 不代表消费或 UI。
6. **并发与所有权可证明：** 每个异步请求操作有代数身份，每个 `await` 后与写入前复核；Runtime/Authority 零动态 watch，所有跨 Provider 观察经独立 binding Provider；所有 timer 带 serial 与状态身份复核。

### 5.3 解冻申请（U1–U4；必须单独批准）

| 编号 | 范围 | 理由/新增（相对 Rev.4） | 风险 | 批准条件 |
|---|---|---|---|---|
| **U1 Native E3 扩展** | `PetOverlay.kt`、`PetOverlayPlugin.kt`、`FrameClock.kt`（只读 getter）、`ClipFrameCoordinator.kt`（Host.onClipCleared 默认回调）、新增 `ClipRequestBroker.kt`、新增 `ClipStatusPolicy.kt`（纯 Kotlin 状态派生/版本计数）、`ClipEventForwarder.kt`/`ClipChannelSender.kt`（枚举更名/settle 发送）、对应 Kotlin 测试 | B1 requestClip/settle/broker（含异常回复统一 fallback、requestId 上限）；B4 **五字段 status**（`companionRendering` 常驻 + statusVersion/windowEpoch 不溢出 + clock 含 windowAttached/alive）与 publish 触发；B5 same-packId `windowEpoch`/reset/**Companion 接管终止**；B6 命名 | 触及 Native 手势/主线程/Channel；必须保持 tokenless 旧路径、pending/base 语义、Companion 旧页面行为不变 | 保留 R6 N1–N38/283 tests；新增 broker/status 派生/clock/sender 测试；不改 Manifest/Service/OverlayPolicy 语义/PetPush/CompanionFloat*；单独提交/可 revert |
| **U2 Dart Channel/Bridge 与 Stage4 runtime** | `overlay_channel.dart`、`pet_overlay_bridge.dart`；新增 `clip_done.dart`、`clip_identity.dart`、`run_generation.dart`、`overlay_clip_runtime.dart`、**`overlay_clip_binding.dart`** 等；对应测试及 `fake_overlay_native.dart` helper | 接收/请求/settle/status 五字段解析与 runtime；**requestSerial/after-await guard/early settle/Reconciliation/启动确认**；零 watch root Provider + binding Provider `ref.listen`；只读观察 `PetState`/`PetSignals`/`PetPack` | 修改既有 Channel/Bridge；不得改业务模块/展示层 | 不改 `PetStage`/`PetState`/`PetMood`/`PetSignals`/`PetPack`/`PetVisual` 文件；442 回归；独立提交 |
| **U3 文档收尾** | `DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`、`DESKTOP_PET_ENGINEERING_SCOPE.md`、`DESKTOP_PET_RISK_REGISTER.md`、历史文档标注 | S13 同步 Rev.4.1 协议/五字段/Companion/非法请求/风险（含修正 Rev.4 旧表述） | 文档与代码一致性 | 代码验收后更新；不夸大完成状态 |
| **U4 可选注释** | `pet_visual.dart:7` 单行过时注释 | B8 | 触碰冻结解析文件 | 非阻塞；默认不改 |

未获 U1/U2 批准：**不进入编码、不启动 S3、不改 Native**。禁止：第二 MethodChannel、TIMEOUT Channel 事件、`reactionToken`、`presentationRevision`、P1–P7 cherry-pick、Phase 0/1、PetStage/Phase1/业务模块/Manifest/Service/CI 改动。

---

## 6. 组件职责与完整时序

### 6.1 组件职责表

| 组件 | 层 | 持有/职责 | 依赖（只读/调用） | 生命周期/清理 |
|---|---|---|---|---|
| `runGenerationAuthorityProvider` / `RunGenerationAuthority` | Dart（root Provider，**零 watch**） | 当前 generation、`RunInstanceKey?`、`saturated`；`observe(target,runs)` 与 `current` | 无动态 Provider 依赖；输入由 binding Provider 传入 | ProviderContainer 拥有；widget/Bridge 重建/业务变化不重建；容器销毁丢弃；无 timer |
| `overlayClipBindingProvider`（新增） | Dart（root Provider，无 watch） | 初始化同步一次 `observe`；`ref.listen<PetState>` / `ref.listen<PetSignals>` 更新 authority；`ref.listen<PetPack?>(currentPetPackProvider)` → `runtime.onPackChanged`；无自身状态/资源 | `ref.read` authority/runtime；`ref.listen` 业务 Provider | 非 autoDispose；Container 销毁时自动移除 listener；Bridge 卸载不销毁；监听只安装一次 |
| `ClipTokenSequence` | Dart（root runtime 持有） | runtime 实例前缀（进程静态 int）+ 单调序号；`tryNext()` | 无 | 同 runtime；overflow fail-closed；不复用 |
| `overlayClipRuntimeProvider` / `OverlayClipRuntime` | Dart（root Provider，**零 watch**，non-autoDispose） | 当前 `_RequestOp(serial,requestId)`、Provisional/Active/Reconciliation/NoGrant、identity、budget、TTL、启动确认、status 应用/冲突拒绝、health query、幂等/清理；唯一 overlay active lane | Channel（stream/handler/status）、Authority（ref.read 取得）、`PackReader`（`() => ref.read(currentPetPackProvider)`） | ProviderContainer 拥有；`ref.onDispose` cancel 全部 timers/subscriptions、清状态、注销 request handler；Bridge 卸载不销毁；dispose 后异步回调 no-op |
| `PetOverlayChannel`（扩展） | Dart（root plain Provider） | 现有 push/status/actions；新增 `clipDoneEvents` Stream（严格解析/error）、`requestClip`、`onClipRequestSettled` handler 分发、status 查询与五字段解析；requestClip handler null 时显式返回 `{accept:false}` | MethodChannel `dsh/pet_overlay` | 无 dispose；`_listen` 安装一次；runtime 注册/注销自己的 handler 槽；不得卸载全局 method handler |
| `PetOverlayBridge`（扩展 widget） | Dart（现有 Bridge） | 继续推 `PetState`；`ref.watch(overlayClipBindingProvider)` 首读触发 runtime/binding 创建；不拥有/不销毁 runtime | Channel、binding Provider、`petStateProvider` | widget unmount 仅清 voiceFallback；runtime/binding 由 Container 保留 |
| `PetStage`（冻结） | Dart | App 内宠物旧渲染/本地 reaction | PetState/PetPack/本地 timer | 不改；不订阅 clip 事件 |
| `ClipRequestBroker` | Native（U1） | `IDLE/PENDING/RESOLVED` 相位、requestId 单调（>0，MAX 不再分配）、单 pending、150ms 超时、严格 grant 校验、exactly-once decision、settle 发送、`reset(reason)`；**不表示 Playing**（播放由 FrameClock 表示） | Listener `requestClip`/`sendClipSettled`、主线程调度/clock（可注入） | removeWindows/reload/detach/companion reset；无 timer 泄漏；requestId 溢出后停止 tokenized |
| `PetOverlay`（U1） | Native | `onPoke` 接 broker；`playReaction(anim,loop,clip)`；同 packId reload/reset `windowEpoch`；**Companion 接管终止 tokenized**；`status()` 五字段与 publish 触发（同一构造/版本）；`removeWindows` 清 broker/clip/epoch；drag 保持 tokenless | FrameClock/Coordinator/Sprites/Broker/Companion | 现有单例；detach 清 producer/listener |
| `PetOverlayPlugin`（U1） | Native | Listener `requestClip`→Channel；`onClipRequestSettled` 发送（经统一 sender/专用方法）；ownsProducer；detach 顺序保持 | MethodChannel、PetOverlay | 现有 attach/detach |
| `FrameClock`/`ClipFrameCoordinator`/`ClipEventForwarder`/`ClipChannelSender` | Native（R6 已有；U1 小改） | 只读 getter（`tokenizedClipToken`/`hasTokenizedOneShot`）；Host `onClipCleared` 默认回调；枚举更名/settle 发送；不改变 pending/base 时序/7 guard | ActiveClip/ClipEnd | 不改变旧时序 |
| `ClipStatusPolicy`（U1 新增纯 Kotlin） | Native（U1） | 从标志集合派生 `activeClipToken/clipClockRunning/companionRendering`；`MonotonicVersion`/`MonotonicEpoch` 不溢出计数器（到 MAX 后饱和并报告饱和，不环绕） | 无 Android 依赖 | 可 JVM 真值表/溢出测试；由 PetOverlay 使用 |
| `PetState`/`PetMood`/`PetSignals`/`PetStage`/`PetVisual`/`PetPack` | Dart（冻结） | 业务/App内展示/包解析 | — | 一行不改（U4 可选注释除外）；runtime 只读观察，禁止写 |

### 6.2 关键时序（含 P0-3/P0-4/P0-5）

**A. 单次 Tap 自然结束（新 Native + 新 Dart）**

```text
onPoke → 若 companionView != null → companionView.tap(x,y)（不请求身份）；否则：
→ 选 animation = pack.reaction(kind, Random)；若 null 直接 return（旧行为）
→ ClipRequestBroker.begin(kind, animation, durationMs): requestId 若<MAX 则 ++（MAX 时不再发请求，诊断+tokenless 一次）；Pending，150ms timer
→ Plugin.Listener.requestClip(requestId, kind, animation, durationMs)
→ Dart _listen('requestClip') → Runtime.handleRequest:
    1) 若 disposed → 返回 {accept:false}（若 handler 尚在）
    2) 严格解析：结构非法 → 先同步 supersede 清旧 op/provisional/active/reconcile/timers → 抛 PlatformException('invalid_clip_request')
    3) 结构合法但 requestId <= lastSeenRequestId → 返回 {accept:false}（不改状态）
    4) 合法新请求：serial++；同步清旧状态/timers；lastSeen=requestId；创建 _RequestOp(serial,requestId,...,baselineStatusVersion)
       ensureStatus(80ms)（复用 in-flight 查询）；每个 await 后检查 op 是否仍 current 且 !disposed
    5) 非 current → {accept:false}；op.earlyOutcome==fallback → 清 op/NoGrant → {accept:false}
    6) 策略检查：status 五字段可用/latestStatus 可用/windowAttached==true/companionRendering!=true/pack 匹配/durationMs 匹配/authority 不饱和/token tryNext 成功
    7) 通过：再次确认 op 仍 current → 创建 Provisional{requestId, identity(token,gen), durationMs, budgetMs, ttl=600ms, baselineStatusVersion=max(latestApplied)} → 回 grant
      拒绝：NoGrant → 回 {accept:false}
→ Native broker reply 回调：
    not current Pending(requestId) → 完全忽略（迟到/重复/旧请求）
    异常回复（error envelope/notImplemented/null/非Map/错Map/非法grant/{accept:false}）→ finishFallback
    valid grant 且 alive(ticket)/loaded/packKey 未变/animation+durationMs 仍匹配/!companion →
      playReaction(anim, loop=false, clip=ActiveClip)   // player.react 覆盖旧 reaction
      publishStatus()                                    // activeClipToken=t, clipClockRunning 按公式, statusVersion++
      send onClipRequestSettled{requestId,outcome:"started"}
      broker → RESOLVED(started)（之后该 id 永久忽略）
→ FrameClock 播放到末帧 → pending → Coordinator show 成功 → confirmShown(NATURAL) → onClipDone
→ Dart onClipDone gen→token 匹配 active/provisional/reconcile → 清状态/timers
```

**B. 150ms 超时竞态（P0-3/early settle）**

```text
Dart 收到 request → 已创建 Provisional（非 Active；不耗预算）→ 回复 grant（可能晚于 150ms 才到）
Native 150ms 到期 resolve:
  → broker RESOLVED(fallback)；send onClipRequestSettled{id,"fallback"} best effort；
  → 窗口/包/ticket 有效且 !companion：playReaction(anim,false,clip=null) tokenless 一次（覆盖旧 reaction）
  → 迟到 grant 到达：requestId 不匹配/相位非 Pending → 完全忽略，不启动 tokenized
Dart 收到 fallback settle：若匹配 Provisional → 丢弃；若匹配 in-flight op（Native 比 Dart 回复更早落定）
  → op.earlyOutcome=fallback；后续恢复时不再创建 Provisional，返回 {accept:false}
若 settle 丢失 → Provisional TTL 600ms 到期 → Reconciliation（§4.10，2s 查询）→ 无长期 active、无预算泄漏
若 Native 在超时前已 started 但 status 也丢失 → TTL→Reconciliation；查询见 token 则转正 Active，否则退出
```

**C. Tap 替换、Drag 取消与非法请求（P1-A）**

```text
Tap 替换 tap：tap2 requestClip 到达 Dart → 先清旧 active/provisional/reconcile/timers → 新 op/provisional；
  Native tap2 grant → playReaction(新 anim, false, 新 ActiveClip) 覆盖旧 reaction（不调 endReaction）
  → cancelled 数量 = 0；新 natural 一次；旧事件 token 不匹配忽略
Drag 打断 tap：onDragStart → dragReactions.begin：
  cancelAndPublish() → cancelReaction(notify=true) → player.endReaction() 返回 CANCELLED → onClipDone(cancelled) 恰好 1 次
  startDragReaction() → react("drag", loop=true, random=false, clip=null) tokenless；无 requestClip
onDragEnd/onDragCancel → dragReactions.end/cancel → endReaction() 返回 null → 0 事件
HIDDEN/removeWindows → endReaction 丢弃 + clips.reset + windowEpoch++ → 0 CANCELLED
Malformed requestClip（旧 active t1 存在）：
  Dart 先清 t1/timers → 抛 invalid_clip_request error；Native broker finishFallback:
    settle(fallback) + tokenless play（player.react 覆盖旧 t1 reaction）→ 0 CANCELLED；publishStatus(activeToken=null, version++)
  → Dart 无旧 active；旧 onClipDone(t1) 到达时不匹配被忽略；无幽灵
```

**D. 暂停/恢复/销毁/重载/Companion（P0-1/P1-2/P0-C）**

```text
PAUSED (screen off): evaluate → stopLoop(); 窗口/reaction 保留; status: activeClipToken=t, clipClockRunning=false, windowEpoch 不变
  → Dart 暂停预算（remaining 保存），保留 Active
still (reduceMotion / system animator off): animationsOn=false; tick sets player.still=true; clipElapsed 冻结; frame 首帧/pending=null
  → status: activeClipToken=t, clipClockRunning=false → Dart 暂停
dimmed(userPaused)/!systemShown: evaluate stopLoop → clipClockRunning=false → Dart 暂停
Companion 接管（方案 A）:
  evaluate SHOWN → companionAllowed → startCompanion:
    geometry ok/renderer 创建成功 → broker.reset("companion")（pending settle fallback；无 tokenless 播放）
    → player.endReaction() 丢弃（无 CANCELLED/onClipDone）→ clips.reset()
    → companionView = renderer → stopLoop/start WebView
    → publishStatus(): activeClipToken=null, clipClockRunning=false, companionRendering=true, statusVersion++
  Dart 收 status(version↑) → 清 Provisional/Active/Reconciliation + timers（诊断 companion_takeover，无 Channel）
  Companion 退出（stopCompanion）：stateKey=null → retarget() → drawStill()（base 状态）→ evaluate/publishStatus(companionRendering=false)
    → 旧 clip 不恢复；新 tap 走新 requestId/新 token
SHOWN 恢复: startLoop → status clipClockRunning=true → Dart 从 remaining 继续
HIDDEN/removeWindows: stopLoop; removeWindows 清窗口; endReaction 丢弃; clips.reset; windowEpoch++ → status activeClipToken=null, windowAttached=false, clock=false
  → Dart windowEpoch 变化或 windowAttached=false 或已见 token 后 activeClipToken≠t → 清 active（无事件）
same packId reloadPack: ensurePack(reload=true) 完成后 loaded 替换 + removeWindows(channel epoch++) + evaluate（可能无中间 windowAttached=false）
  → status windowEpoch 变化 → Dart 清旧 active；Dart binding 同时监听到 pack 更新主动清 provisional/active/reconcile
```

**E. Engine detach / 新 Engine / Provider 销毁（P0-4）**

```text
old plugin.onDetachedFromEngine:
  channel.setMethodCallHandler(null); clipForwarder=null; detachProducer(token)
  → PetOverlay.detachProducer: listener=null; resetProducer → broker.reset + removeWindows (endReaction 丢弃/clips.reset/windowEpoch++) + evaluate
  → Dart isolate/ProviderContainer 正常销毁：runtime ref.onDispose cancel timers/subscriptions、清状态、注销 requestClip handler；binding provider listeners 移除
  → 若容器意外存活：无 Native 新事件；status 查询显式失败→unhealthy grace；旧 token 不再出现在 status；引擎重建通常新 Container
new engine attach: 新 plugin listener/token/forwarder；attachProducer resetProducer（reset 在 listener 赋值前）→ 新 runtime 首次 status() 查询/后续 evaluate 发布新 statusVersion/windowEpoch
```

### 6.3 单条 Bridge 挂载规则（消除 Rev.3 矛盾）

- `overlayClipRuntimeProvider`、`runGenerationAuthorityProvider`、`overlayClipBindingProvider` 都是 **root、非 autoDispose、零 watch** 的 Provider：由 `ProviderContainer`（`main.dart` 的 `ProviderScope`）拥有。`PetOverlayBridge`（widget）`ref.watch(overlayClipBindingProvider)` 仅**首次读取触发创建**；Bridge 页面/Widget 卸载或 rebuild **不会**销毁 runtime/authority/binding（非 autoDispose 且无依赖失效）。业务 Provider 更新由 binding Provider 的 `ref.listen` 回调推送，绝不触发 authority/runtime provider 重建。详见 §8.4 生命周期表。

### 6.4 并发 `requestClip` 四种时序（P0-A）

**时序 1 — 正序完成（串行点击）：**

```text
t0 tap1 → Native Pending(1) → requestClip(1)
t1 Runtime: serial=1; lastSeen=1; clear old; await ensureStatus...
t2 status ok → op1 current → Provisional(1) → reply grant1
t3 Native started(1) → settle started → Dart Active(1)（启确认/预算）
t4 tap2 → Native Pending(2) → requestClip(2)
t5 Runtime: serial=2; 同步清 Active(1)+timers; lastSeen=2; await ensureStatus（可复用）
t6 op2 current → Provisional(2) → reply grant2; 旧 active 已清，旧事件 token 不匹配忽略
```

**时序 2 — 逆序完成（并发等待同一 status 查询）：**

```text
t0 requestClip(1)：serial=1, lastSeen=1, 清旧, op1 await ensureStatus（启动共享 status 查询）
t1 requestClip(2) 到达（tap2 在 status 返回前）：serial=2, lastSeen=2, 同步清旧(op1 若已建 provisional 也清), op2 await 同一 in-flight status 查询
t2 status 完成，continuations 调度：
   - 若 op1 先恢复：检查 op1.serial(1) != _serial(2) → 不写任何状态 → 返回 {accept:false}；op2 恢复通过 → Provisional(2)+grant2
   - 若 op2 先恢复：通过 → Provisional(2)+grant2；op1 后恢复 → stale → {accept:false}，不清 op2/不新建 provisional
结果：只有 request2 可创建 Provisional/返回 grant；request1 的任何迟到回复返回 false；Native pending(2) 忽略 grant1
```

**时序 3 — 旧请求等待期间新请求到达（旧已过校验后 await）：**

```text
t0 op1 已通过入口检查，await ensureStatus
t1 requestClip(2) 到达：serial 变 2，清旧，lastSeen=2
t2 即使 op1 的 status await 晚于 op2 完成：op1 恢复先检查 _serial → stale → 返回 false，零写入
    （绝不在任何 await 之后仅依赖局部变量或 requestId 判断当前性）
```

**时序 4 — Runtime dispose 与请求等待同时发生：**

```text
t0 op1 await ensureStatus；Runtime dispose()：
   _disposed=true；_serial++；cancel all timers；清 provisional/active/reconcile；unregister request handler（通道后续无 handler→{accept:false} 或 notImplemented）；取消订阅
t1 若 op1 的 await 仍完成：恢复后检查 _disposed/_serial → 返回 {accept:false}（若 handler 已在通道层注销则无回调），零状态写入
t2 迟到 settle/onClipDone/status 回调：_disposed → no-op（或未注册），不影响新 Container/新 Runtime
```

### 6.5 Companion 进入/退出时序（P0-C）

```text
进入：
evaluate SHOWN → companionCanRender true → startCompanion()
  guard/几何成功 → 创建 renderer 成功 → broker.reset("companion")
  → onPending: 尽力 sendSettled(id,"fallback")；不启动 tokenless
  → player.endReaction() 返回值丢弃（无 CANCELLED，无 onClipDone）
  → clips.reset()（取消 pending/base retry 调度）
  → companionView = renderer; v.setCompanion(...); renderer.state(...); renderer.start()
  → publishStatus(): activeClipToken=null, clipClockRunning=false, companionRendering=true, statusVersion 增
Dart：
  status(version>last, companionRendering=true) → clear Provisional/Active/Reconciliation + cancel timers
  诊断 companion_takeover；不发送任何 MethodChannel
  若 status 丢失：Provisional TTL→Reconcile→查询见 companionRendering 退出；Active 预算/健康查询/超时兜底
持续：
  onPoke → companionView.tap(x,y)（不 requestClip、无 tokenized）；startLoop/tick/drawStill 因 companionGeometry 直接 return
退出：
stopCompanion() → companionView=null; companionEpoch++; close/clearCompanion; stateKey=null; retarget() 到 base 状态; drawStill()
  → evaluate/publishStatus(): companionRendering=false, activeClipToken=null, clock=false
  → 旧 clip 不恢复；新 tap → 新 requestId/新 token
```

### 6.6 启动确认失败与双消息丢失（P0-D/P0-E）

```text
启动确认（settle started 到达，status 事件/onClipDone 丢失）：
  Active(startConfirmed=false, baselineVersion=Vb, startDeadline=+3000ms, remaining=budgetMs, clock paused)
  status 事件(version>Vb) token 匹配 → 确认；version>Vb token 不匹配 → 立即显式 status() 查询：
     查询版本仍不匹配 → 清 Active（native_clip_not_started）；查询匹配 → 确认；查询失败 → 继续等待/重试
  若一直无匹配：+1000ms 查询一次；失败/无结论每 500ms 重试；+3000ms 未确认 → 清 Active（clip_start_unconfirmed），无 Channel
  onClipDone 匹配 token/gen 到达 → 直接清 Active
  期间 clock 不成立、不消耗预算；不以 budget wall timeout 清除

双消息丢失（grant 后 Native 播放，settle started 与 status 事件均丢失）：
  Provisional grant → 600ms TTL 到期 → 转 Reconciliation(token, identity, baselineVersion, deadline=+2000ms)
    （诊断 clip_grant_unconfirmed → clip_reconcile_started）
  每 500ms 显式 status() 查询（单 timer/serial）：
    - version>baseline 且 activeClipToken==token → 转正 Active（confirmed=true, remaining=budgetMs，时钟按当前 status；诊断 adopted）
    - version>baseline 且 token!=token（含 null）→ 退出（clip_reconcile_absent）
    - onClipDone 匹配 gen/token → 退出（clip_reconcile_done）
    - windowEpoch 变化/windowAttached=false/companionRendering=true → 退出
    - 2000ms 到期 → 退出（clip_reconcile_expired）；之后 onClipDone 到达按无状态合法 no-op
  新合法 requestClip 到达：同步清 Reconciliation；malformed：同样清旧再抛错
```

---

## 7. 数据结构、协议与统一算法（Rev.4.1：P0-1/P0-2/P0-3/P0-5/P0-6 + P0-A..P0-E/P1-A）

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

**RunInstanceKey 规范化（P0-6 不变）：**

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

1. **来源：** 正向目标来自 `PetState.target`（host 为 HostRef，sessionId）；对应运行实例从 `PetSignals.runs` 中筛选 `run.host == target.host && run.sessionId == target.sessionId`（优先非 subagent；无匹配视为无运行实例）。`rootSessionId` 取 `PetRun.root`；`since` 取 `PetRun.since`。
2. **规范化：** host 用 `[kind.name, id]`，**不使用 `HostRef.encode()`**（含 relay `name`，而 `HostRef.==` 仅比较 kind+id；`hosts_state.dart:48,69-72`）。其余字段原值；JSON 数组避免分隔符碰撞。
3. **attemptId 优先级：** 未来若 PetRun 提供 attemptId，key 进入 attemptId 分支，observedSinceMs 不参与；新 attemptId 立即分配新 generation。当前恒 null，走 observed since 分支（R04 保留）。
4. **since 来源与稳定性：** 实时边沿 `SessionStatusEvent(running=true)` 且此前不在 `_running` → `_running[id]=clock()`（`pet_signals.dart:341-351`）；普通快照 `_list()` 对已知 running 用 `was[id] ?? s.updatedAt`，不覆盖已知值（384-401）；`_HostRuns` 重建/host 重连/首次见用 `updatedAt`（可能变化→保守 gen++）；`root` 因 `_info` 后加载变化→key 变→gen++；缺失/空字段不形成 key、不改 generation/lastKey，仅诊断；不得用系统时间补造。
5. **Authority 规则（数据与算法不变）：** 初值 1；首个可观察 run key 1→2；key 变化自增；相同 key 不变；无 run 保持当前值（≥1）；饱和时 `saturated=true` 且不再签发新 grant。
6. **Authority 持有者（Rev.4.1 修正）：** `runGenerationAuthorityProvider = Provider<RunGenerationAuthority>((ref) => RunGenerationAuthority())`，**内部零 `ref.watch`/`ref.listen`**，root 非 autoDispose；实例身份从创建起稳定至 ProviderContainer dispose。`overlayClipBindingProvider` 通过 `ref.read(runGenerationAuthorityProvider)` 取得同一实例，在初始同步与 `ref.listen<PetState>/ref.listen<PetSignals>` 回调中调用 `observe(target, runs)`；`OverlayClipRuntime` 通过 `ref.read` 取得 authority 并读取 `current`。**不得**把业务 Provider 放进 authority/runtime 的 `watch` 依赖（§2.7/§8.4）。
7. **Provider 重建/Engine 重连：** Widget/Bridge/业务状态更新均不重建 Authority；仅 ProviderContainer 销毁后重建（新 Engine/新 isolate）从 1 开始；旧 Native producer 已失效且旧 token 前缀不同。
8. **饱和 fail-closed：** 需要分配且 `_generation == 0x7FFFFFFFFFFFFFFF` 时 `saturated=true`；此后 requestClip 一律 `{accept:false}`，绝不继续用饱和值签发新 clip、绝不回绕；已有 active 可正常结束；诊断 `clip_generation_saturated`。
9. **Token 溢出：** `tryNext()` 在 `seq==MAX` 或 runtimeInstance 饱和返回 null → `{accept:false}`（tokenless），诊断 `clip_token_saturated`；绝不重置/复用。
10. **只读边界：** 只读观察 `PetState`/`PetSignals`/`PetPack` 允许；禁止调用其 notifier 修改业务状态或改冻结文件。

### 7.2 `requestClip`（Native→Dart，同一 `dsh/pet_overlay`）

**冻结 schema（精确 4 键，缺失/多余均非法）：**

```json
{
  "requestId": 17,            // int, 1..Long.MAX, 严格递增，不重用
  "kind": "tapLeft",          // String, 仅 "tapLeft" | "tapRight"
  "animation": "react-left",  // String, 非空白, 长度<=128, 必须属于当前 pack 的 kind 反应列表
  "durationMs": 2000          // int, 1..600000, 必须等于该 animation 的 durationMs/totalMs
}
```

**两阶段校验与旧状态规则（P0-A/P1-A 冻结）：**

| 阶段/情形 | 规则 | Dart 状态效果 | Native 结果 |
|---|---|---|---|
| **结构校验（Phase-1）** | Map 且 keys 精确 `{requestId,kind,animation,durationMs}`；requestId 为 int 且 1..Long.MAX；kind 精确 tapLeft/tapRight；animation 非空白 String 1..128；durationMs 为 int 且 1..600000 | **任何结构错误：先同步 supersede：`_requestSerial++`、清当前 op/provisional/active/reconciliation 与全部 timers；不更新 `lastSeenRequestId`；随后抛 `PlatformException('invalid_clip_request')`**。若 runtime 已 disposed：不改任何状态（handler 通常已注销） | error envelope → broker `finishFallback`：settle(fallback)+ tokenless 覆盖旧 reaction（无 cancelled）；status version++/activeToken null |
| **合法结构 + 旧/重复 requestId** | `requestId <= lastSeenRequestId`（含 ==、<、已处理） | **不改任何状态**（不清 active/provisional/reconcile/timers），返回 `{accept:false}` | 当前 pending 不可能收到旧 id（broker 忽略）；若测试直投则忽略/fallback 由 broker 当前相位决定 |
| **合法结构 + 新 requestId** | requestId > lastSeen；入口同步 `_requestSerial++`；清旧 op/provisional/active/reconciliation + timers（superseded）；`lastSeen=requestId`；创建 `_RequestOp(serial,requestId,parsed,baselineStatusVersion=latestApplied)` | 进入 RequestOp（尚无 Provisional）；异步 ensureStatus/策略检查 | 等待 grant 或 150ms 超时 |
| **RequestOp 中每个 `await` 之后** | 复核 `!_disposed && op.serial == _requestSerial`；不通过立即返回 `{accept:false}` 且零状态修改 | 旧 op 永不创建 Provisional/清理新状态 | broker 若已 fallback 则忽略/已 settle fallback |
| **Early settle fallback** | settle(fallback) 匹配当前 in-flight op.requestId 且尚无 Provisional → `op.earlyOutcome=fallback`；op 恢复后不建 Provisional，返回 `{accept:false}` | 无 Provisional/Active | Native 已决定 fallback，无 tokenized |
| **策略拒绝** | status 缺失/`hasClipStatusFields!=true`/`windowAttached!=true`/`companionRendering==true`/ensureStatus 失败或超时/authority.saturated/token null/pack 缺失或 animation 不属 kind 或 durationMs 不匹配 | op 仍 current 时清 op → NoGrant，返回 `{accept:false}`（旧状态已在入口清除，不保留幽灵） | fallback tokenless |
| **策略通过** | 再次确认 current；创建 Provisional（identity=ClipIdentity(token,gen), budgetMs, baselineStatusVersion=max(latestApplied), ttl=600ms, requestId, serial）；启动 TTL | Provisional | 收到 grant 后启动或超时 fallback |
| **请求处理意外异常** | op 仍 current → 清 op/NoGrant，诊断 `clip_request_failed`；返回 `{accept:false}` 或 error envelope（实现冻结为 **error envelope `PlatformException('clip_request_failed')`**，与结构错误一致走 fallback） | NoGrant | fallback tokenless |
| **requestId 边界** | Kotlin `Long.MAX_VALUE`：broker 在 `begin` 前若 `requestId == MAX` 不再递增/不发请求（诊断 `clip_request_id_exhausted`，直接 tokenless 一次）；Dart 若收到 `requestId==MAX` 且 > lastSeen 可正常处理一次，之后 lastSeen=MAX，任何后续 id 都不可能 >（handler 返回 false）；绝不回绕/重用 | 无回绕 | 无回绕 |
| **dispose 并发** | dispose 置 `_disposed=true`、`_requestSerial++`、取消 timers/订阅、清状态、注销 handler；等待中的 op 恢复返回 `{accept:false}` 且零写入；通道层无 handler 时 `requestClip` 返回 `{accept:false}`（非 notImplemented） | 无状态写入 | success(false) → fallback；若 handler 未安装（旧 Dart）→ null/notImpl → fallback |

**策略前置顺序（Dart 侧）：**

1. runtime 已 dispose：返回 `{accept:false}`（若 handler 尚在）或通道层直接返回 `{accept:false}`。
2. `hasClipStatusFields != true` 或 `latestStatus == null` 且 `ensureStatus(80ms)` 失败 → `{accept:false}`。
3. `latestStatus.windowAttached != true` 或 `latestStatus.companionRendering == true` → `{accept:false}`。
4. `runGenerationAuthority.saturated`、`tokenSequence.tryNext()==null` → `{accept:false}`。
5. pack 校验失败（缺失/animation 不属 kind/pack 无该动画/durationMs 与 `pack.animations[animation]!.durationMs` 不等）→ `{accept:false}`。
6. 以上通过 → 创建 Provisional 并回 grant。

### 7.3 grant / reject reply（Dart→Native）与 Native broker 异常回复处理

| 结构 | 精确 schema | 说明 |
|---|---|---|
| **Grant** | `{"accept": true, "clipToken": "<ov-...>", "runGeneration": 2}`（精确 3 键） | clipToken 非空白 String 1..256；runGeneration 严格整数 1..Long.MAX；Dart 不附加字段 |
| **Reject** | `{"accept": false}`（精确 1 键） | 任何额外字段/缺失/类型错误均非法 reply |

**Native broker 对所有 reply 的统一决策（P1-A 冻结）：**

| reply 结果 | 判别 | broker 动作 | Native 播放/状态 | Dart 侧配合 |
|---|---|---|---|---|
| 合法 grant 且当前 Pending 且窗口/pack/animation/duration/非companion 均仍有效 | success Map `{accept:true,...}` 校验通过 | 取消 150ms timer；`playReaction(anim,false,ActiveClip)`；`publishStatus()`（activeToken=t、clock 按公式、version++）；`sendSettled(id,"started")`；→ `RESOLVED(started)` | 旧 reaction 被覆盖（不调 endReaction，0 cancelled） | settle started 或 status 匹配 → Active（启动确认） |
| 合法 grant 但 ticket/loaded/pack 已变或 companion 接管或 animation 不再匹配/duration 不等 | success 合法但运行态失效 | 不播放；`sendSettled(id,"fallback")` best effort；→ `RESOLVED(fallback)` | 不改播放（若窗口失效由 removeWindows 已清） | Provisional 收 fallback→清；丢失则 TTL/Reconcile/status 清 |
| 合法 `{accept:false}` | success Map 精确 1 键 | `finishFallback` | settle(fallback)+tokenless 一次（若窗口/pack 有效且非 companion）覆盖旧 reaction | 新请求入口已清旧；无 active |
| 非法 grant（缺/多键、token 空白/类型错、gen 非 Byte/Short/Int/Long 或 ≤0、accept 非 bool） | success Map 但 schema/值非法 | `finishFallback`，诊断 `clip_grant_invalid` | 同 fallback（tokenless 覆盖旧） | 同上 |
| error envelope（Dart 抛 `PlatformException`，如 invalid_clip_request/clip_request_failed） | MethodChannel error 回调 | `finishFallback`，诊断 `clip_reply_error:<code>` | settle(fallback) best effort + tokenless 一次（覆盖旧；0 cancelled） | malformed 时 Dart 已同步清旧（§7.2）；意外异常也清 NoGrant |
| notImplemented（旧 Dart 无 handler/未监听） | `notImplemented()` | `finishFallback`，诊断 `clip_reply_not_implemented` | tokenless 一次 | 旧 Dart 无 active；新 Dart handler 缺失只会是 dispose 后（已清） |
| success null（旧 Dart default→actions→null） | success 但 payload null | `finishFallback`，诊断 `clip_reply_invalid` | tokenless 一次 | 同上 |
| success 非 Map / 错 Map | payload 类型不符 | `finishFallback`，诊断 `clip_reply_invalid` | tokenless 一次 | 同上 |
| invokeMethod 抛异常 | 调用异常 | `finishFallback`，诊断 `clip_reply_channel_exception` | tokenless 一次（若仍可播） | Dart 可能无回复/已清入口旧状态 |
| 150ms 超时 | timer 到期且 Pending | `finishFallback`，诊断 `clip_reply_timeout` | settle(fallback)+tokenless 一次 | Provisional→fallback/TTL→Reconcile；迟到 grant 被忽略 |
| 迟到/重复/旧 requestId 的 reply | `requestId != pending.requestId` 或相位非 Pending/RESOLVED | **完全忽略**（不播放、不发 settle、不改状态） | 当前播放不变 | 旧 op 已被 supersede/stale 返回 false，不写状态 |
| companion 接管时 Pending | broker.reset(companion) | `RESOLVED(fallback)`；尽力 settle fallback；**不播放 tokenless** | Companion surface 接管；activeToken null | 旧状态清（status companion 或 settle） |

**`finishFallback` 不变量：** 每个 requestId 至多一次 fallback/started；tokenless 播放最多一次；无 cancelled 事件；播放前再次校验 `alive(ticket) && loaded!=null && packKey 未变 && !companion`；若旧 reaction 为 tokenized，被 `player.react(tokenless)` 直接覆盖，旧 Dart Active 必须已清或随 status token 消失/启动确认失败清除（P1-A）。

### 7.4 `onClipRequestSettled`（Native→Dart，新增方法，同一 `dsh/pet_overlay`）

**冻结 schema（精确 2 键）：**

```json
{"requestId": 17, "outcome": "started"}   // 或 "fallback"
```

| 项 | 规则 |
|---|---|
| requestId/outcome | int 1..Long.MAX；仅 `"started"`/`"fallback"`；缺/多/类型错→Dart 抛 `PlatformException('invalid_clip_settled')`（error envelope），不改变状态 |
| 发送时机 | 每次 Pending 得到最终决策后恰好一次（best effort）：started = 校验通过且已 playReaction+publishStatus；fallback = 拒绝/非法/异常 reply/150ms 超时/窗口失效/companion reset（若 listener/producer 可用则发；不可用不发，Dart TTL/Reconcile 兜底） |
| Dart 处理 | 当前 Provisional 且 requestId 匹配：started→promote Active（startConfirmed=false，baseline=latestApplied，启动定时）；fallback→丢弃 Provisional→NoGrant。当前 in-flight `_RequestOp` 且 requestId 匹配且尚无 Provisional：`fallback`→`op.earlyOutcome=fallback`（之后返回 false 不建 provisional）；`started` 不可能先于 grant 但若出现按 mismatch 忽略。当前 Active 且匹配 fallback（乱序）→清 Active（防御）；started 重复→忽略。无匹配状态且非当前 op→忽略 |
| 重复/迟到 | 同 requestId 重复幂等忽略；旧 requestId 不影响新状态；malformed 只报错不改变任何状态（含当前 Active/Provisional） |
| 备用 promote | settle started 丢失时，status（版本更新）出现 `activeClipToken == provisional.clipToken` → promote Active 且 startConfirmed=true（该 status 即证明） |

### 7.5 `onClipDone`（冻结不变）

```json
{"clipToken": "ov-1-1", "runGeneration": 2, "reason": "natural" | "cancelled"}
```

- 精确 3 键；token 非空白 String 保留原值；generation 严格整数 >0（Dart 侧同样严格 int）；reason 仅两种；多余/缺键/非法类型/未知 reason → 抛 `PlatformException('invalid_clip_done')` → error envelope（Native `ERROR_ENVELOPE`，不重试）。
- Dart runtime：先匹配 generation，再匹配 token；匹配 Active / Provisional / Reconciliation 才清对应状态/cancel 全部 timers（Reconciliation 清时诊断 `clip_reconcile_done`）；不匹配/重复/无状态 → 合法 no-op（仍 success envelope）；绝不复改 `PetState`。

### 7.6 `status` 五字段（精确语义，统一命名）

**新 Native 的 `status` map 必含以下五键（在现有 map 基础上新增；旧 Dart 忽略）：**

| 字段 | 类型 | 定义 | 变化/语义 |
|---|---|---|---|
| `statusVersion` | Long（Dart int）≥0 | 状态快照版本号；Native 主线程维护；`status()` 查询与 `publishStatus()` 事件同源同版本 | 任何 status 内容（除 statusVersion 自身）变化时自增；**不回绕**（到 MAX 饱和→协议饱和 fail-closed，§7.14）；Dart 仅应用严格大于当前版本的快照；**同版本不同内容=协议违规拒收并记失败**（T52） |
| `windowEpoch` | Long ≥0 | 窗口/播放器生命周期 epoch；初值 0 | 每次 `removeWindows()` 自增（HIDDEN、权限/包失效、same-packId reload 替换 loaded、engine reset）；**Companion 接管不递增**（窗口保留，通过 companion/activeToken 表达）；不回绕；Dart 见 epoch 增加即清 provisional/active/reconcile |
| `activeClipToken` | String?（键必须存在） | `FrameClock.reactionClip?.clipToken`：当前 tokenized reaction 的 clipToken；无则 null（drag/主状态 tokenless 不设；pending 期间仍为 t；abandon/confirm/end/remove/Companion 终止后 null） | 仅 tokenized one-shot 播放/pending 期间非 null；**不是 reactionToken，只是回显 Dart 已签发 token** |
| `clipClockRunning` | bool | 当前 tokenized one-shot 的预算时钟是否推进：`activeClipToken!=null && lastVisibility==Visibility.SHOWN && windowAttached && looping && !dimmed && systemShown && companionView==null && animationsOn() && alive(petTicket)` | `looping` 是 `PetOverlay` render loop 标志（startLoop/stopLoop），不是 `reactionLoops`；`hasTokenizedOneShot = reaction!=null && reactionClip!=null && !reactionLoops`；必须显式包含 `windowAttached && alive(petTicket)`（§2.7）；one-shot tap 正常=true；drag loop=false；PAUSED/still/dimmed/companion/HIDDEN=false |
| `companionRendering` | bool（**常驻必填**） | `companionView != null`；默认 false；提升自已条件字段（原仅在 endpoint!=null 时附带） | 参与 statusVersion 内容变化；Companion 接管时与 `activeClipToken=null` 同一状态快照发布；查询/事件同源；旧 Native 缺键→`hasClipStatusFields=false` |

**旧 Native 兼容：** `hasClipStatusFields` 判定要求**五键全部存在且类型正确**（activeClipToken 可为 null 但键必须存在，用 `containsKey` 区分）；缺失任何一项 → false（旧 Native）→ 新 Dart `requestClip` 策略拒绝 `{accept:false}`，且若 runtime 异常已有 clip 状态则 fail-closed 清除（诊断 `status_fields_missing`，无 Channel）。旧 Native 不调用 requestClip，故正常路径无 active。

**同一状态构造与版本（冻结实现要求，S8）：**

1. 单一 `statusContent()` 生成完整 map（含五字段内容但不含 `statusVersion`）；单一当前快照 `currentStatus()` 维护 `statusVersion`：内容与上次快照不同才递增并更新；`status()` 查询返回该当前快照；`publishStatus()` 使用**同一快照**：若内容变化→版本递增→更新快照→若与 `lastSent` 不同则发送事件。查询与事件绝不各自计算不同版本。
2. 内容比较使用确定性规范化（按 key 排序或逐字段相等），仅内容变化才递增；重复 evaluate 不改内容不递增、不重发。
3. 发布触发点：`evaluate()` 末尾（现有）；`playReaction` 启动 tokenized 后、发送 started settle 前；`confirmShown` natural / `cancelReaction` cancelled / pending abandon（`Host.onClipCleared`）后；`tick()` 检测 `player.still`/`animationsOn()` 变化时；`startLoop/stopLoop`/dimmed/systemShown 变化经 evaluate 或直接发布；**Companion start/stop 成功改变 companionView 后**；broker fallback/reset；`removeWindows` 后（evaluate/直接发布）。
4. 版本/epoch 饱和（MAX）规则见 §7.14。

### 7.7 协议样本（P01–P28，Dart 状态 + Native 状态双列）

| 样本 | 输入/方向与数值 | Dart Runtime 结果与状态 | Native 状态/结果 |
|---|---|---|---|
| P01 | `requestClip {requestId:1,kind:"tapLeft",animation:"react-left",durationMs:2000}`（pack 匹配，无旧 active） | shape 合法；serial++；await ensureStatus；策略通过 → Provisional(id=1, token ov-1-1, gen 2)；回 grant | broker Pending(1)→收 grant→校验通过→playReaction tokenized→publishStatus(v↑ activeToken=t clock=true 若 SHOWN)→settle started→RESOLVED(started) |
| P02 | 同 P01 `requestId:2 tapRight` | 新请求清旧；Provisional(2, 新 token) | Pending(2)；启动 tap2；旧 reaction 被覆盖（0 cancelled） |
| P03 | `kind:"tickle"`（结构非法） | **先同步清旧 active/provisional/reconcile+timers**（若有），lastSeen 不变；抛 invalid_clip_request | error envelope→finishFallback：settle fallback best effort + tokenless 播放（覆盖旧 tokenized）；status v↑ activeToken null；0 cancelled |
| P04 | 缺 `animation` 或 `durationMs`（结构非法） | 同 P03（清旧→抛错） | 同 P03 fallback tokenless；旧 Dart active 已清 |
| P05 | 多 `"extra":1`（结构非法） | 同 P03 | 同 P03 |
| P06 | `durationMs` 为 0/-1/3.5/"2000"（结构非法） | 同 P03 | 同 P03 |
| P07 | `animation:"unknown-anim"`（shape 合法，pack 不含，id 新） | 入口清旧→RequestOp→策略拒绝→NoGrant；回 `{accept:false}` | fallback：settle fallback+tokenless；status activeToken null |
| P08 | `durationMs:1999`（与 pack 2000 不符，id 新） | 入口清旧→策略拒绝 NoGrant→false | 同 P07 fallback |
| P09 | `requestId:0`/负数/`"1"`（结构非法） | 先清旧→抛 invalid_clip_request（不更新 lastSeen） | error→fallback tokenless；status activeToken null；无幽灵 |
| P10 | `requestId == lastSeenRequestId`（结构合法） | 不改状态（保留当前 active/provisional/timers）；回 `{accept:false}` | 当前 pending 不会出现重复 id；若测试直投忽略/由当前 pending 状态处理 |
| P11 | `requestId < lastSeenRequestId`（结构合法旧请求） | 不改当前状态；回 `{accept:false}` | 同 P10（不影响新 pending/播放） |
| P12 | Grant `{accept:true,clipToken:"ov-1-1",runGeneration:2}`（当前 pending 匹配） | 无变化（等待 settle/status） | 校验通过→playReaction tokenized→publishStatus(v↑ activeToken=t)→settle started→RESOLVED(started) |
| P13a | Grant `{accept:true,clipToken:" ",runGeneration:2}` | 无变化 | `clip_grant_invalid`→finishFallback；settle fallback+tokenless；不启动 tokenized |
| P13b | Grant gen 0/-1/2.5/"2"/null | 无变化 | 同 P13a fallback |
| P13c | Grant 多 `"x":1` 或 `{accept:false,"x":1}` | 无变化 | 同 P13a fallback |
| P14 | Grant `{accept:false}`（当前 pending） | 无变化 | finishFallback→settle fallback+tokenless |
| P15 | `onClipRequestSettled {requestId:1,outcome:"started"}` | 匹配 Provisional(1)→Active（startConfirmed=false, baseline=latestApplied, 启动定时/预算停止）；不匹配/重复忽略 | 已 RESOLVED(started) |
| P16 | `settle {requestId:1,outcome:"fallback"}` | 匹配 Provisional(1)→NoGrant；若匹配 in-flight op→earlyOutcome=fallback | 已 fallback/tokenless |
| P17 | settle 缺/多字段、outcome "ok"、requestId 非法 | 抛 invalid_clip_settled error；**不改变状态** | 诊断忽略，不重试 |
| P18 | `onClipDone {clipToken:"ov-1-1",runGeneration:2,reason:"natural"}` | 匹配 Active/Provisional/Reconciliation→清状态/timers；success envelope | 已 confirmShown/结束后 status v↑ activeToken null |
| P19 | onClipDone 空/空白 token、3.5 gen、多键、未知 reason | 抛 invalid_clip_done error；不改变状态 | ERROR_ENVELOPE 诊断，不重试 |
| P20 | status 五字段齐全 vs 旧 Native 缺任一字段 | 齐全→hasClipStatusFields=true；缺→false，拒绝新 grant；若异常已有状态则清（无 Channel） | 旧 Native 不发 requestClip；新 Native 五键常驻 |
| P21 | 旧 active(t1) 存在时收到 malformed requestClip | 同步清 t1/timers→抛 invalid_clip_request error；lastSeen 不变 | error→finishFallback：settle fallback+tokenless 覆盖原 t1 reaction；publishStatus(v↑ activeToken null)；0 cancelled；旧 t1 onClipDone 若迟到 Dart 无匹配忽略 |
| P22 | grant reply 为 error envelope（如 handler 抛 clip_request_failed） | 若为当前 op 已清 NoGrant；handler 已返回 error | finishFallback：settle fallback+tokenless；不启动 tokenized |
| P23 | settle fallback 早于 Dart 请求 handler 恢复（in-flight op） | op.earlyOutcome=fallback；恢复后不建 Provisional，回 `{accept:false}`；NoGrant | 已 timeout fallback/tokenless；迟到 grant 忽略 |
| P24 | status 版本 V 已应用，再来同 V 但内容不同 | 协议违规：拒绝覆盖、保持原 baseline/state、诊断 status_version_conflict、计入显式失败（T52） | （协议违规样本，正常 Native 不应产生；测试注入） |
| P25 | status 版本↑ `companionRendering:true, activeClipToken:null, clock:false` | 清 Provisional/Active/Reconciliation+timer；诊断 companion_takeover；无 Channel | Companion 接管已 broker.reset + endReaction 丢弃 + clips.reset；旧 clip 终止不恢复 |
| P26 | 新 active(t2) 存在时收到 old `requestId:1`（<=lastSeen） | 不改 t2/timers；回 `{accept:false}` | 当前 pending 非 1；旧回复忽略；t2 不受影响 |
| P27 | `requestId == Long.MAX_VALUE` 作为新请求 | 若 >lastSeen 可接受一次；lastSeen=MAX；之后任何 id 均 <= 返回 false | broker 已无法再递增/发新请求；诊断 exhausted；此请求 grant 正常/超时按原规则；后续 tap 直接 tokenless |
| P28 | statusVersion/windowEpoch 已达到 Long.MAX 后再需变化 | 运行时饱和 fail-closed：清 active/reconcile、不再签发 grant、诊断 `status_saturated`；不按同版本冲突死循环 | Native 到 MAX 不再改变内容/递增（不回绕）；不再发 requestClip；诊断饱和；只保留 tokenless 基础行为（§7.14） |

> 双方测试使用完全相同的样本值（P01–P28）；建议共享 fixture `app/test/fixtures/pet_clip_protocol_samples.json`（S4 新增）；Dart 与 Kotlin 均须验证，样本同时断言两端状态而非仅返回值。

### 7.8 Initial status、版本排序、冲突与健康判定（P0-5/P0-D）

**初始化：**

1. `OverlayClipRuntime` 创建时：先订阅 `channel.statusChanges`（触发 `_listen`），再发起 `channel.status()`（`STATUS_QUERY_TIMEOUT_MS=500ms`）；注册 `setClipRequestHandler`。`ensureStatus(80ms)` 复用 in-flight `status()`，不并发多个；结果经 `applyStatus` 排序。
2. `applyStatus(map,{fromQuery})` 为唯一入口（查询与事件共用）：
   - 解析五字段存在性与类型 → `hasClipStatusFields`；同时解析现有字段（windowAttached/showing/paused/companionRendering/packKey 等）。
   - **旧 Native（hasClipStatusFields=false）：** 只更新 `legacyStatus`（供既有 UI）；若 runtime 存在任何 clip 状态（Provisional/Active/Reconciliation）则 fail-closed 清除（诊断 `status_fields_missing`，无 Channel）。旧 Native 永不产生新 active。
   - **版本边界：** 若 `hasClipStatusFields==true`：
     * `statusVersion == Long.MAX` 饱和处理见 §7.14（runtime 清状态并进入饱和只读，不再 grant）。
     * `version < lastAppliedVersion` → **直接丢弃**（任何字段包括 windowAttached=false/companion=true 都不产生副作用；不更新 baseline）。
     * `version == lastAppliedVersion`：规范化内容相同 → 重复无副作用；内容不同 → **协议违规**：不覆盖、不更新 baseline/state、诊断 `status_version_conflict`、对显式查询失败路径计一次协议失败（T52）。
     * `version > lastAppliedVersion` → 接受：更新 lastAppliedVersion 与 latestStatus，按顺序应用：
       1. **windowEpoch：** 若当前已有 `lastWindowEpoch` 且新值 < 旧值 → 协议违规（epoch 回退）拒绝整个快照并诊断 `window_epoch_regression`；若新值 > 旧值 → 清 provisional/active/reconcile + timers，诊断 `window_epoch_changed`，更新 lastWindowEpoch；首次应用新 Native 快照仅记录基线不清理（避免初装误清）。
       2. **windowAttached==false** → 清 provisional/active/reconcile + timers（诊断 `window_detached`），**仅在版本已接受后**。
       3. **companionRendering==true** → 清 provisional/active/reconcile + timers（诊断 `companion_takeover`）。
       4. **activeClipToken / clipClockRunning** → 交 §8.2 状态机：Provisional 匹配 token→promote；Active 启动确认/暂停/恢复/见 token 消失清除；Reconciliation 匹配→转正/不匹配→退出；clock 派生值更新。
   - 事件 handler 的 `applyStatus` 失败（如协议冲突）不应使 Dart isolate 崩溃；诊断计入显式失败（若为查询回复则参与健康失败计数）。

**10 种情况对应规则（更新版）：**

| # | 情况 | 行为 |
|---|---|---|
| 1 | Runtime 刚挂载尚无 status | `latestStatus=null`；requestClip 需 `ensureStatus(80ms)` 成功才 grant；否则 `{accept:false}`→tokenless |
| 2 | Native 已 SHOWN，用户立即 tap | handler await ensureStatus；成功且五字段可用/windowAttached/非companion → Provisional/grant；失败/超时→reject tokenless，无幽灵 |
| 3 | 初始 status 查询成功 | 接受并记录版本/epoch 基线；后续请求直接用 latestStatus（仍须 TTL/确认） |
| 4 | 初始 status 查询失败 | 不崩溃；latestStatus 保持 null；请求时重试 ensureStatus，仍失败→reject；无 active/timer |
| 5 | status 事件先于查询结果 | 事件 V2 应用；查询 V1≤V2 丢弃；预算按最终语义只处理一次 |
| 6 | 查询结果晚于更新事件 | 版本比较；更高版本接受；同版本同内容 no-op；同版本异内容=协议违规拒绝；不同版本但 derived clock 同值不重置 runningSince/remaining |
| 7 | status 长时间无变化但 Channel 正常 | 不清理、不判失联；暂停态可无限持续；有 Active 时 30s 健康查询成功（即使版本不变）只重置失败计数 |
| 8 | status 真正失效或查询失败 | 仅显式查询失败/异常/协议冲突计入：记录 unhealthySince；有 Active/Provisional 时每 2s 重试；连续失败≥10s → 清状态（诊断 status_unavailable_cleared，无 Channel）；成功清零；Reconciliation 有自己的 2s 窗口与查询 |
| 9 | `windowAttached=false` | **仅在版本严格大于 lastApplied 并接受后**立即清状态；旧版本/同版本冲突的 false 不影响新状态（修正 Rev.4 顺序漏洞） |
| 10 | 旧 Native 缺少新增字段 | `hasClipStatusFields=false`；拒绝 grant；若异常有状态 fail-closed 清（status_fields_missing）；无 active |
| 11 | 同 `statusVersion` 不同内容 | 协议违规：拒绝覆盖、保留原状态、诊断、计失败（T52） |
| 12 | Companion 接管/退出 | 进入：新版本 status `companionRendering=true` → 清状态；退出：仅 `companionRendering=false, activeClipToken=null`，不恢复旧 clip，新请求新 token |

### 7.9 统一活动预算、启动确认与 Reconciliation 算法（唯一权威定义）

**常量（可注入 clock/timer，生产默认）：**

```text
NATIVE request timeout          CLIP_REQUEST_TIMEOUT_MS = 150     (Native 等 grant 上限)
Dart provisional TTL            GRANT_CONFIRM_TTL_MS      = 600     (从 grant 发送起算)
Native pending grace            NATIVE_PENDING_GRACE_MS   = 2000    (R3 pending 20 次总尝试 19*100 + 余量)
Delivery slack                  DELIVERY_SLACK_MS         = 500
budgetMs = durationMs + NATIVE_PENDING_GRACE_MS + DELIVERY_SLACK_MS
Initial status query            STATUS_QUERY_TIMEOUT_MS   = 500
Request status ensure           ENSURE_STATUS_TIMEOUT_MS  = 80
Health interval (active)        STATUS_HEALTH_INTERVAL_MS = 30000
Health retry                    STATUS_HEALTH_RETRY_MS    = 2000
Explicit failure grace          STATUS_FAIL_GRACE_MS      = 10000
Startup confirm first check     START_CONFIRM_FIRST_MS    = 1000
Startup confirm retry           START_CONFIRM_RETRY_MS    = 500
Startup confirm max             START_CONFIRM_MAX_MS      = 3000
Reconciliation window           RECONCILE_WINDOW_MS       = 2000
Reconciliation query interval   RECONCILE_QUERY_MS        = 500
```

**规则：**

1. **Provisional：** 合法新 request 通过策略后进入；启动 TTL 600ms；不消耗 budget、不启动 budget timer；`settle(started)` 或 status 匹配 → Active；`fallback`/新请求/malformed/epoch 变化/windowAttached=false/companion=true/dispose → 清理。
2. **Provisional TTL 到期：** 不直接永久丢弃；若 identity/token 有效且 requested duration 有效 → 进入 **Reconciliation**（诊断 `clip_grant_unconfirmed`→`clip_reconcile_started`）；若 token sequence 已饱和等异常则直接 NoGrant。Reconciliation **不是 Active**：无 budget timer、不消耗预算、不阻塞新请求。
3. **Reconciliation：** 记录 token/gen/requestId/durationMs/baselineVersion；启动 500ms 周期显式 `status()` 查询与 2000ms 截止 timer（均单 timer+serial）；接受任何 status 事件或查询回复：
   - 新版本 `activeClipToken==reconcile.token` → 转正 Active（`startConfirmed=true`，`remainingMs=budgetMs` 从确认时刻重新起算——未观察期间不扣预算，保守上界；诊断 `clip_reconcile_adopted`），按当前 status 立即处理 pause/run。
   - 新版本 `activeClipToken!=token`（含 null）→ 退出 Reconciliation（诊断 `clip_reconcile_absent`），NoGrant。
   - `onClipDone` 匹配 gen/token → 退出（`clip_reconcile_done`）。
   - windowEpoch 变化/windowAttached=false/companion=true/dispose/新合法请求/窗口字段缺失 → 退出。
   - 2000ms 到期 → 退出（`clip_reconcile_expired`）；此后旧 onClipDone 为无状态合法 no-op。资源上界：单 timer，最多约 4 次 status 查询。
4. **Active 建立：**
   - 由 status 匹配 promote：`startConfirmed=true`、`remainingMs=budgetMs`；按当前 status 派生 clock 决定 paused/running。
   - 由 `settle(started)` promote：`startConfirmed=false`、`remainingMs=budgetMs`、`startBaselineVersion = max(provisional 观测 latestApplied, 当前 latestApplied)`、启动启动确认定时（§7.11）；budget 不运行；**不因 clock=false 无限等待**（有 3s 上限）。
5. **启动确认（§7.11 摘要，详细状态机见 7.11）：**
   - 仅接受 `version > startBaselineVersion` 的 status：token 匹配 → `startConfirmed=true`，取消启动定时，进入预算派生；token 不匹配 → `startSuspect=true` 并立即发起显式 `status()` 查询；若查询（按版本排序接受）仍不匹配 → 清 Active（`native_clip_not_started`）；若匹配 → 确认。
   - 定时：创建 Active 后 `+1000ms` 首次显式查询；未确认且未清除则每 500ms 重试；`+3000ms` 仍未确认 → 清 Active（`clip_start_unconfirmed`），无 Channel；onClipDone 匹配/epoch/window/companion 清除优先。
   - 旧版本 status（≤上次应用）被全局丢弃；同版本异内容协议冲突按 §7.8 拒绝；不因相同版本无 token 判定失败。
6. **clock 派生值（唯一）：** `clockForActive = latestStatus可用 && hasClipStatusFields && latestStatus.activeClipToken == active.token && latestStatus.windowAttached==true && latestStatus.clipClockRunning==true && !latestStatus.companionRendering`。仅当 `startConfirmed==true && clockForActive==true` 预算运行；`startConfirmed==false` 期间即使状态旧值 clock=true 也不运行（未确认）。
7. **true→运行：** 若此前 paused：`runningSince=monotonicNow()`；按 `remainingMs` 启动 budget timer（新 serial）。同语义更新（版本增加但派生 clock 仍 true）**不重置** runningSince/timer/remaining。
8. **false→暂停：** 若此前 running：`elapsed=monoNow()-runningSince`；`remainingMs=max(0, remainingMs-elapsed)`；`runningSince=null`；cancel timer；若 remaining==0 → `expireLocally`。
9. **恢复：** 再次 true 且 confirmed：从当前 remaining 重新 arm；新 request 才重置满预算。
10. **timer 回调复核（必须）：** 每个 timer arm 时 `serial=++_timerSerial` 并捕获 serial+state身份(active/reconcile/op)+requestId+token；回调先校验 `serial==_timerSerial`、`!_disposed`、状态身份匹配；不匹配直接忽略。通过后读取最新 status/clock：若 active 已替换/清除、clockForActive=false、started 未确认且到启动逻辑 → 不清理，按最新状态重算/暂停；若仍 running 且 `monoNow()-runningSince >= remainingMs` → `expireLocally(serial, identity)`：cancel timer、清 active，**绝不向 MethodChannel 发送 TIMEOUT**。
11. **status 去重/冲突：** 同版本同内容丢弃；同版本异内容协议违规拒绝并计失败；低版本丢弃；不同版本但派生 clock 相同仅更新快照字段，不触碰 timer/remaining。
12. **token 消失：** Active 且 `startConfirmed OR startSuspect` 后新版本 `activeClipToken != token`（含 null）→ 立即静默清 active（不等待预算）；启动未确认阶段按 §7.11 查询确认/清除；Reconciliation 按规则 3。
13. **windowEpoch↑ / windowAttached=false / companionRendering=true / 新请求(malformed 或合法) / pack 变化：** 立即清 provisional/active/reconcile+timers（无 Channel）。
14. **健康查询：** 仅 Active/Provisional 时按 30s interval 调 `status()`；成功（即使版本不变/clock=false）只重置失败计数，**绝不因静默清理**；显式查询失败/协议冲突累计 ≥10s → 清 active/provisional（诊断 `status_unavailable_cleared`）；Provisional 另有独立 TTL；Reconciliation 独立 2s 窗口与 500ms 查询（成功查询同样按版本应用）。
15. **旧 Native 缺字段：** `hasClipStatusFields=false` 时不接受新 grant；异常已有 Active/Reconcile 立即 fail-closed 清（`status_fields_missing`），不伪造 clock、不发 Channel。
16. **loop/无 run：** loop 不创建 tokenized active/预算（drag 永不 requestClip）；`activeClipToken` 只来自 tokenized one-shot；无任务时 authority 当前 generation 仍可用（§7.1）。

### 7.10 Channel 结果语义、应答表与版本契约（B6）

**枚举更名（U1）：** `ClipChannelOutcome { SUCCESS_ENVELOPE, NOT_IMPLEMENTED, ERROR_ENVELOPE }` 替代 `ClipSendResult { SENT, NOT_IMPLEMENTED, ERROR }`；`ClipChannelSender` 支持发送 `onClipRequestSettled`（方法名/payload 显式参数，不重试，异常仅诊断）。

**六层区分：** L1 平台往返 success/error/notImplemented → L2 Dart handler 存在 → L3 严格解析 → L4 匹配当前 provisional/active/reconcile（gen 先、token 后）→ L5 清状态/cancel timer → L6 Native 真实显示。`SUCCESS_ENVELOPE` 只覆盖 L1（+handler 执行完毕），**不代表 L4/L5/L6**。

**`onClipDone` 应答表（冻结不变，增加 Reconcile 匹配）：**

| 场景 | Dart 行为 | 平台回复 | Native Outcome/诊断 | 真实含义 |
|---|---|---|---|---|
| 合法且匹配 Active（gen/token 相等） | 解析→emit→匹配→清 active/cancel timers | success(null) | `SUCCESS_ENVELOPE` | L1–L5 成立 |
| 合法且匹配 Provisional | 解析→匹配→清 provisional/timer（Record if reconcile） | success(null) | `SUCCESS_ENVELOPE` | 片段已结束；清理 |
| 合法且匹配 Reconciliation | 解析→匹配→清 reconcile/timers（clip_reconcile_done） | success(null) | `SUCCESS_ENVELOPE` | 片段已结束；退出跟踪 |
| 合法但过期（gen/token 不匹配） | 解析→emit→丢弃 | success(null) | `SUCCESS_ENVELOPE` | 合法 no-op |
| 重复（状态已清） | 解析→no state 丢弃 | success(null) | `SUCCESS_ENVELOPE` | 幂等 |
| 无 active/provisional/reconcile | 解析→丢弃 | success(null) | `SUCCESS_ENVELOPE` | 合法无须处理 |
| 非法 token（null/非String/空/空白含 NBSP/Tab/LF/CRLF） | 抛 `PlatformException('invalid_clip_done')`，不 emit | error envelope | `ERROR_ENVELOPE` + 诊断 | 协议违规，不崩溃/不重试 |
| 非法 generation（0/负/3.5/7.0/NaN/±Inf/String/bool/null/越界） | 同上 | error envelope | `ERROR_ENVELOPE` | 协议违规 |
| 未知 reason（done/timeout/空/非String） | 同上 | error envelope | `ERROR_ENVELOPE` | 协议违规 |
| handler 未注册（`_listen` 未调用/engine teardown） | 无 handler | 空回复→notImplemented | `NOT_IMPLEMENTED` | Dart 未就绪 |
| Dart runtime 已 dispose（handler 已注销或残留） | 无 handler→notImplemented；若残留→解析合法丢弃/非法 error | notImplemented / success / error | 对应 Outcome | 合法 no-op；无状态变化 |
| Native 插件不存在 | Dart `push` 捕获 MissingPluginException；无 Native 调用 | 无 | 无 | 不崩溃；不把无事件当 natural |
| Channel 发送异常 | 未到 Dart | invokeMethod throw | `ERROR_ENVELOPE` 诊断 `clip_done_channel_failed:*` | 不重试不重播 |
| 旧 Dart default→actions→null（若收到） | default 返回 null | success(null) | 旧 Native 误记；新 Native 无合法 grant 不启动 tokenized，正常升级不触发 | 遗留兼容说明 |

**`requestClip` 处理应答表（更新 P1-A/P0-A）：**

| 场景 | Dart handler | 平台回复 | Native 结果 |
|---|---|---|---|
| 合法新请求 + 策略通过 | 清旧→serial/op→ensureStatus→Provisional→grant | success(`{accept:true,clipToken,runGeneration}`) | 校验通过→started 路径 |
| 合法新请求 + 策略拒绝（字段缺失/windowAttached=false/companion=true/pack 不符/饱和/token 溢出/ensureStatus 失败） | 清旧→NoGrant→`{accept:false}` | success(`{accept:false}`) | fallback tokenless |
| 结构非法请求（非 Map/键/类型/范围/未知 kind/animation 长度等） | **同步清旧状态+timers**→抛 `invalid_clip_request` | error envelope | finishFallback tokenless（覆盖旧 reaction；0 cancelled）；旧 Dart active 已清 |
| 请求处理意外异常 | 若 op current 清 op/NoGrant→抛 `clip_request_failed` | error envelope | finishFallback |
| 旧/重复 requestId（≤lastSeen，结构合法） | 不改状态→`{accept:false}` | success(`{accept:false}`) | 当前 pending 不受影响 |
| 旧 Dart（default→actions→null） | 返回 null | success(null) | 视为非法 grant→立即 fallback tokenless |
| 旧 Dart 无 handler / 未监听 | 无 handler | notImplemented | fallback tokenless |
| 新 Dart runtime dispose 后（handler 注销但通道仍有 dispatch） | channel 明确返回 `{accept:false}`（若 handler null）；或 notImplemented（若未 listen） | success(false)/notImplemented | fallback；迟到 grant 忽略 |
| handler 挂起/通道异常 | 无回复/异常 | 150ms 超时/error | fallback + settle fallback；迟到 grant 被忽略 |
| 结构合法并发请求（旧请求 await 中） | 新请求同步 supersede；旧请求恢复返回 false | success(false) 对旧，grant/false 对新 | 仅最新 requestId 的 grant 匹配 pending |

**`onClipRequestSettled` 处理：** 合法匹配 → promote/clear/earlyOutcome；不匹配 requestId 忽略；malformed → `invalid_clip_settled` error（Native 只诊断，不重试）；重复忽略。

**版本协商裁决：** 保持 Rev.3 结论——**成套 APK 升级，无版本握手方法**。Native 仅拿到新 Dart 合法 grant 才启动 tokenized；旧 Dart 无法给合法 grant → 新 Native 永不发 onClipDone；状态新增五字段旧 Dart 忽略；新 Dart 遇旧 Native 缺字段→拒绝 grant/无 active。开发混装仅保证 fallback 不崩、不误报。

### 7.11 启动确认状态机（P0-D）

**Active 启动字段：** `startConfirmed: bool`、`startBaselineVersion: int`（promote 时 `max(provisional.lastObservedAppliedVersion, latestAppliedVersion)`；status 匹配 promote 直接 true 此处不适用）、`startSuspect: bool`、`startDeadlineAt`（created + 3000ms）、`startTimer`（serial 校验）。

| 事件 | 前置 | 动作 | 后继 |
|---|---|---|---|
| status（version > baseline）token 匹配且 windowAttached 非 companion | Active unconfirmed | `startConfirmed=true`；取消 startTimer；按当前 clock 启动/暂停预算；诊断 `clip_start_confirmed` | Active 正常 |
| status（version > baseline）token 不匹配（含 null） | Active unconfirmed | `startSuspect=true`；若未在查询中，立即发起显式 `status()`（复用 inFlight；查询按版本排序）；不立即清（防迟到旧事件误清） | 等待查询/新事件 |
| 显式查询结果（接受后 version > baseline）token 匹配 | Active unconfirmed | 确认并取消 startTimer | Active 正常 |
| 显式查询结果（接受后 version > baseline）token 不匹配 | Active unconfirmed | 清 Active+timers；诊断 `native_clip_not_started`；无 Channel | NoGrant |
| 显式查询结果 version ≤ baseline 或查询失败 | Active unconfirmed | 保持 unconfirmed；失败计入显式健康失败；按 500ms 重试直至 max | 继续等待 |
| `ON_CLIP_DONE` 匹配 token/gen | Active unconfirmed | 清 Active+timers | NoGrant |
| windowEpoch↑/windowAttached=false/companion=true/pack变化/malformed 新请求 | 任意 | 清 Active+timers | NoGrant |
| 启动定时 +1000ms | unconfirmed | 若未在查询中发起显式 status()；安排下次 +500ms | 继续 |
| 启动定时到 +3000ms 仍未确认 | unconfirmed | 清 Active+timers；诊断 `clip_start_unconfirmed`；无 Channel | NoGrant |
| Active 已 confirmed 后 | — | 启动状态机结束，后续走正常 token/clock/预算规则 | — |

**硬要求：** 不允许 Active 无限等待启动确认；启动期限独立于 budget；不用 fixed wall budget 掩盖；旧版本不参与判定；同版本冲突按协议违规拒收。

### 7.12 并发请求操作模型（P0-A）

```dart
class _RequestOp {
  final int serial;          // _requestSerial 快照
  final int requestId;
  final ParsedClipRequest parsed;
  String? earlyOutcome;      // "fallback" if settle(fallback) arrived before provisional
  bool get isCurrent => !runtime._disposed && serial == runtime._requestSerial;
}
```

**规则：**

1. **入口顺序固定：** `disposed?` → 结构解析（失败：`_supersedeAll()` 清旧+timers，serial++，不更新 lastSeen，抛 invalid_clip_request）→ `requestId<=lastSeen`（不改状态，返回 false）→ 合法新请求：`serial=++_requestSerial`、`_supersedeAll()`、`_currentOp=op`、`lastSeen=requestId` → `await ensureStatus`/in-flight 查询。
2. **每个 `await` 后（包括 ensureStatus、显式 status、任何异步边界）与创建 Provisional 前** 必须检查 `op.isCurrent`；不通过立即 `return {accept:false}`，**禁止**写入任何状态、清任何新状态、改 lastSeen、建/删 timer。
3. **写状态原子段：** 检查 current 与创建 Provisional、启动 TTL 必须在同一同步同步区（中间无 await）；Dart 单线程保证其间无新请求插入。
4. **early settle：** `onClipRequestSettled(fallback)` 若 requestId == `_currentOp.requestId` 且当前无 Provisional/Active/Reconcile 匹配 → `op.earlyOutcome='fallback'`；op 恢复后不建 Provisional 返回 false。settle 若匹配已有 Provisional 则按 §7.4 清。
5. **旧 op 的 Reject/异常/超时：** 一律返回 `{accept:false}`（或通道已注销），状态保持属于新请求/NoGrant；绝不清理新请求状态；旧异常不得覆盖新状态。当前 op 超时（ensureStatus 80ms）→ NoGrant false；当前 op 意外异常 → 清 op/NoGrant 抛 `clip_request_failed`；结构错误按入口规则已清旧。
6. **dispose：** `_disposed=true; _requestSerial++; cancel 所有 timer; clear state; unregister handler; cancel subscriptions`；之后任何 continuation / 回调检查 disposed → no-op / false。
7. **测试基线：** T49（逆序并发）、T33（early settle/超时）、T22/T44/T54（dispose/生命周期）。

### 7.13 Pack / animation / duration / reload 竞争（专项 10）

1. **校验两端一致：** `durationMs` 必须为 1..600000 且等于 Dart `currentPetPackProvider` 中 `animations[animation]!.durationMs`；Native 构造请求用 `loaded.pack.reaction(kind)` 对应 `anim.totalMs`，broker 在 grant 前再次校验 `loadedKey` 未变、pack 仍含该 animation 且 `kind` 映射仍为该 animation、`totalMs==request.durationMs`，否则走 `finishFallback`（不启动 tokenized）。
2. **Dart pack 变化监听：** `overlayClipBindingProvider` `ref.listen<PetPack?>(currentPetPackProvider, (prev,next){ if (next != prev) runtime.onPackChanged(next); })`；`onPackChanged` 清 Provisional/Active/Reconciliation + timers（诊断 `pack_changed`），更新 runtime 的 packReader 仍通过 `ref.read` 动态读取最新。**不得用 `ref.watch(currentPetPackProvider)` 放进 runtime provider 本体**（会触发重建）。
3. **同 packId reload：** Native `reloadPack` → `ensurePack(reload=true)` 完成后 `removeWindows()`（`windowEpoch++`）→ `evaluate()`；即使无 `windowAttached=false` 事件，新 status 版本带新 epoch → Dart 清旧；Dart side pack listener 若收到新 pack 对象亦清；双保险。
4. **Request 在等待期间 pack 变化：** `ensureStatus` 后重新读取 `packReader()` 校验当前 pack（不用入口时旧 pack 快照）；若变化且 duration/animation 不匹配 → policy reject false；若兼容且仍匹配（同 id reload 新对象）需检查 op 仍 current、pack 对象未变吗？定义：入口记录 `packIdentity = identical(packAtEntry, packReader())`；若期间确认 pack 发生变更（binding 通知 `_packGeneration++`），op 视为过期 → 返回 `{accept:false}`（不建 Provisional），诊断 `pack_changed_during_request`。Native fallback tokenless 一致。
5. **旧 Active 与新 pack：** pack change 清所有状态，旧 onClipDone 迟到因无匹配忽略；Native 新窗口/新 token。

### 7.14 溢出与数值边界（专项 7/8/9）

1. **`statusVersion`：** Native 维护 `long`（Dart int 同样 64 位）；每次内容变化需递增前若 `== Long.MAX_VALUE` → 不递增、不环绕，进入 `statusSaturated=true`：**不再改变 status 内容**（冻结最后快照）、不再发送 requestClip、拒绝所有新 grant（broker 进入禁用），诊断 `clip_status_saturated`；已有 tokenized clip 静默结束（不发送新 status 变化——Dart 侧同样在收到 version==MAX 时进入饱和：清 active/provisional/reconcile、取消 timers、不再 grant，诊断 `status_saturated`）。之后仅 tokenless 旧行为与进程重启恢复。
2. **`windowEpoch`：** 同理非负 `long`，递增前到 `Long.MAX_VALUE` 不再递增/不回绕；若此时需 removeWindows，直接清窗口并进入 `windowEpochSaturated`，Dart 收到 MAX 或版本饱和即 fail-closed 清状态（不依赖 epoch 变化），诊断 `window_epoch_saturated`。
3. **`requestId`：** Native broker 当前 id 到 `Long.MAX_VALUE` 后 `begin` 不再分配/发送 requestClip（诊断 `clip_request_id_exhausted`），直接 tokenless 回退一次（若窗口有效）；Dart `lastSeenRequestId` 到 MAX 后任何合法请求（≤MAX）均返回 `{accept:false}`；绝不回绕 0/负数。
4. **Dart/Kotlin 数值边界证据：** Flutter `StandardMessageCodec`：Integer（int32）与 Long（int64）写出均解码为 Dart `int`（64 位有符号）；Dart 传入 32 位内为 Kotlin `Integer`，超出为 Kotlin `Long`；Kotlin 校验接受 `Byte/Short/Int/Long` 并统一转 Long >0；拒绝 `Float/Double`（含 3.5/7.0/NaN/±Inf）、`BigInteger`、`String`、`Boolean`、null；Dart `is int` 拒绝 `double`（实测 `7.0 is int == false`）；协议范围 1..`Long.MAX_VALUE` 两端一致；JSON/fixture 中写入整数而非浮点。`statusVersion/windowEpoch/int` 均由 Native Long 生成（≥0）→ Dart int；旧 Native 缺失不塞默认伪值，只置 `hasClipStatusFields=false`。
5. **token/generation 溢出：** 见 §7.1；token seq 到 MAX → null→reject→tokenless；generation 饱和 → reject→tokenless；均绝不回绕/复用。

### 7.15 Broker 相位与播放分离 + Timer 身份复核（专项 11/12）

1. **Broker 相位：** `enum BrokerPhase { IDLE, PENDING, RESOLVED }`（`RESOLVED` 记录 `lastResolvedId/outcome` 并在下一次 `begin` 或 reset 时回到 IDLE；任何状态都可 `begin` 新请求，先处理旧 Pending/RESOLVED）。**Broker 相位不表示播放状态**：`Playing` 由 `FrameClock.reacting/reactionClip` 判定；broker 为 IDLE 时 player 仍可能在播放 tokenized clip（已 started）；broker 为 PENDING 时旧 clip 可能仍在播放直到新决策/reset；禁止用 `phase==IDLE` 推断“当前无播放”。
2. **Timer 身份：** Dart 所有异步定时均走统一 `_armTimer(serial family, delay, callback)`：每次 arm/cancel 递增 `_timerSerial`；回调闭包捕获 `serial` 与期望状态身份（op/reconcile/active token/requestId）；执行前校验 `serial == _timerSerial && !_disposed && state identity 匹配`；不匹配直接丢弃。`remainingMs/runningSince` 仅在 running 状态更新；pause/resume 按 §7.9 规则；`expireLocally` 只能由匹配当前串号的 budget timer 触发；TIMEOUT 永不出站 MethodChannel。
3. **Native broker timer：** 150ms 超时 timer 同样捕获 `requestId` 并与当前 Pending id 对比；旧 timer 回调不得结算新 pending；`reset`/新 begin/companion/detach 取消 timer。

---

## 8. 生命周期状态机（双方，含 Rev.4.1 P0-A..P0-E/P1-A）

### 8.1 Native `ClipRequestBroker` 状态机（唯一决策；相位≠播放）

**相位：** `IDLE`（无 pending/无待决响应）、`PENDING(requestId, kind, animation, durationMs, ticketRef, packKey, deadline)`、`RESOLVED(requestId, outcome)`（记录 lastResolved 用于拒收旧回复；下一次 begin/reset 回 IDLE）。**播放状态独立**由 `PetPlayer.reacting/reactionClip` 表示（见 §7.15），broker 不提供 `isPlaying` 语义。

| 事件（主线程/可注入单线程调度） | 前置 | 动作 | 后继 |
|---|---|---|---|
| `begin(kind,anim,duration)` | 任意相位 | 若旧 Pending：尽力 `settle(old,"fallback")` 并作废；若当前 id == Long.MAX → 不发请求，诊断 exhausted，若窗口/pack 有效且非 companion 则 tokenless 播放一次；否则 id=++；建 Pending；150ms timer（带 id）；调用 Listener.requestClip | PENDING |
| `onGrant(requestId, payload)` | PENDING 且 id 匹配 | 校验 exact grant（§7.3）；invalid / accept:false / 非Map / null → `finishFallback`；有效且 ticket/loaded/pack/animation/duration 未变且 !companion → `playReaction(anim,false,ActiveClip)`（覆盖旧 reaction）→ `publishStatus()` → `sendSettled(id,"started")` → RESOLVED(started)；有效但窗口/pack/companion 失效 → 不播放，`sendSettled(id,"fallback")` best effort → RESOLVED(fallback) | RESOLVED |
| `onReplyError/NotImplemented/Exception(requestId)` | PENDING 且 id 匹配（或任意迟到） | 匹配当前：`finishFallback`（诊断对应）；不匹配：忽略 | RESOLVED/不变 |
| 迟到/重复/旧 requestId 回调 | 任意 | 完全忽略（不播放、不 settle、不改状态） | 不变 |
| timeout(150ms) | PENDING 且 id 匹配 | `finishFallback`：RESOLVED(fallback)；settle(fallback) best effort；若窗口/ticket/pack 有效且 !companion → `playReaction(anim,false,clip=null)` tokenless 一次；否则不播 | RESOLVED |
| `finishFallback`（拒绝/非法/异常 reply） | PENDING | 取消 timer；RESOLVED(fallback)；settle(fallback) best effort；窗口/pack 有效且 !companion → tokenless 播放一次；无 cancelled；Dart 旧 active 由请求入口/status 清除（Native tokenless 覆盖旧 reaction） | RESOLVED |
| `reset(reason)`（removeWindows/reload/engine detach/pack 失效/**Companion 接管**） | PENDING | 取消 timer；RESOLVED(fallback)；若 listener/producer 可用 → settle(fallback) best effort；**不播放 tokenless**（companion 接管场景） | RESOLVED/IDLE |
| `reset` | RESOLVED/IDLE | 清 lastResolved 可选；broker 归 IDLE；播放仍由 PetOverlay/removeWindows/Companion 按各自路径清 | IDLE |
| `companion takeover` | 任意 | 由 PetOverlay 调 `reset("companion")` + `player.endReaction()` 丢弃 + `clips.reset()` + publishStatus | IDLE；播放清 |

**不变量：** ① 每 id 至多一个 started/fallback 决策；② 超时/fallback/reset 后任何 grant 不可启动；③ 重复 grant 不重复启动；④ 新请求作废旧 pending/回复；⑤ reset 不产生播放/不发 CANCELLED；⑥ broker 相位与 FrameClock 播放独立，不得互相混用；⑦ 到 MAX 不回绕。

### 8.2 Dart `OverlayClipRuntime` 状态机（含并发/启动确认/Reconciliation）

**核心状态：** `_disposed`、`_requestSerial`、`_currentOp(serial,requestId,earlyOutcome)`、`_lastSeenRequestId`、`_state ∈ {NoGrant, Provisional, Active(startConfirmed/startSuspect/startBaseline/remaining/runningSince), Reconciliation}`、`_timers(serial family)`、`_latestStatus/lastAppliedVersion/lastWindowEpoch/lastPackRef`。

| 事件 | 前置 | 动作（每步先校验 current/disposed） | 后继 |
|---|---|---|---|
| 结构非法 `requestClip` | 任意非 disposed | `_requestSerial++`；清 op/provisional/active/reconcile+timers；lastSeen 不变；抛 invalid_clip_request | 原状态清空→NoGrant |
| 合法结构 `requestId<=lastSeen` | 任意 | 不改状态；返回 `{accept:false}` | 不变 |
| 合法新 `requestClip` | 任意非 disposed | `serial=++`；同步清旧状态/timers；lastSeen=id；`op=RequestOp`；`await ensureStatus`（复用 in-flight）；每个 await 后校验 current；策略校验 | RequestOp→Provisional 或 NoGrant |
| op 恢复时非 current 或 disposed | await 后 | 零写入；返回 false | 不变（新请求/Disposed） |
| op.earlyOutcome==fallback | op current | 清 op→NoGrant；返回 false | NoGrant |
| ensureStatus 失败/超时/策略拒绝 | op current | 清 op→NoGrant；返回 false；诊断 | NoGrant |
| 策略通过（同步原子段） | op current | 再校验 current；创建 Provisional{requestId, identity, budgetMs, baselineVersion=latestApplied, ttl=600ms}；启动 TTL（serial） | Provisional |
| `settle(started)` 匹配 Provisional | Provisional | promote Active：`startConfirmed=false; startBaseline=latestApplied; remaining=budgetMs; startDeadline=+3000ms; startTimer(1000ms)`；取消 TTL；预算不变 | Active(unconfirmed) |
| `settle(fallback)` 匹配 Provisional/op | Provisional/op | 清状态/记录 op.earlyOutcome；取消 TTL | NoGrant |
| TTL 600ms 到期 | Provisional | 取消 TTL；诊断 clip_grant_unconfirmed→clip_reconcile_started；进入 Reconciliation{token,gen,baseline=latestApplied,deadline=+2000ms}；启动 query timer(500ms)/deadline | Reconciliation |
| status（新版本）`activeClipToken==provisional.token` | Provisional | promote Active（`startConfirmed=true, remaining=budgetMs`，按 clock 开始/暂停）；取消 TTL | Active |
| Reconcile query/status：新版本 token 匹配 | Reconciliation | 转正 Active（confirmed=true, remaining=budgetMs，从当前时刻；取消 reconcile timers；诊断 adopted；按 clock 运行/暂停） | Active |
| Reconcile：新版本 token 不匹配（含 null） | Reconciliation | 退出；诊断 absent；取消 timers | NoGrant |
| Reconcile `onClipDone` 匹配 | Reconciliation | 退出；诊断 reconcile_done；取消 timers | NoGrant |
| Reconcile 2000ms 到期 | Reconciliation | 退出；诊断 reconcile_expired；取消 timers | NoGrant |
| status 新版本 token 匹配 | Active unconfirmed | 确认：`startConfirmed=true; startSuspect=false`；取消 startTimer；按 clock 启停预算 | Active |
| status 新版本 token 不匹配 | Active unconfirmed | `startSuspect=true`；立即显式 status() 查询（去重）；等待结果/新事件；不立即清 | Active unconfirmed |
| 显式查询新版本仍不匹配 | Active unconfirmed | 清 Active+timers；诊断 native_clip_not_started；无 Channel | NoGrant |
| 显式查询失败或版本≤baseline | Active unconfirmed | 保持 unconfirmed，+500ms 重试直至 max | Active unconfirmed |
| 启动定时到 max 3000ms 未确认 | Active unconfirmed | 清 Active+timers；诊断 clip_start_unconfirmed；无 Channel | NoGrant |
| status 新版本 token 匹配/clock=true | Active confirmed | 若 paused→running（runningSince=now，arm remaining）；同语义不重置 | Active running |
| status 新版本 token 匹配/clock=false | Active confirmed | 若 running→扣 elapsed 保存 remaining；cancel timer；若 remaining==0 expireLocally | Active paused |
| status 新版本 `activeClipToken!=token`（含 null）且 active 已 confirmed 或 suspect | Active | 静默清 Active+timers；诊断 native_clip_cleared；无 Channel | NoGrant |
| status `windowEpoch↑` / `windowAttached=false` / `companionRendering=true` | Provisional/Active/Reconciliation | 清全部 clip 状态+timers（诊断对应）；无 Channel | NoGrant |
| status `hasClipStatusFields=false` | 有状态 | fail-closed 清全部；诊断 status_fields_missing | NoGrant |
| status 同版本异内容 | 任意 | 拒绝覆盖；诊断 status_version_conflict；计显式失败；不改状态 | 不变 |
| statusVersion/windowEpoch 饱和（MAX） | 任意 | 清全部状态+timers；诊断 status_saturated/window_epoch_saturated；进入饱和只读（不再 grant） | NoGrant(saturated) |
| pack 变化（binding listener） | 任意 | 清状态+timers；诊断 pack_changed；`_packGeneration++`，使 in-flight op 后续失败 | NoGrant |
| `onClipDone` 匹配 Active/Provisional/Reconcile | 对应状态 | 清状态+全部 timers；记录诊断 | NoGrant |
| `onClipDone` malformed | 任意 | 抛 invalid_clip_done error；不改状态 | 不变 |
| `onClipDone` 不匹配/重复/无状态 | 任意 | 合法 no-op；success | 不变 |
| budget timer 到期 | Active running | 校验 serial/身份/仍 running；`expireLocally`：清 Active+timers；**无 MethodChannel** | NoGrant |
| 健康查询失败累计≥grace | Active/Provisional | 清状态+timers；诊断 status_unavailable_cleared；无 Channel | NoGrant |
| `dispose` | 任意 | `_disposed=true; serial++`；cancel 全部 timers/subscriptions；清状态；注销 request handler | Disposed（后续回调 no-op/false） |
| 迟到 timer 回调 | 任意 | serial 不匹配/状态身份不匹配/disposed → 丢弃 | 不变 |

### 8.3 Native 可见性/暂停/重载/Companion 与 status 真值表（Rev.4.1）

| 场景 | `lastVisibility` | overlay `looping` | `reactionLoops`/activeToken | `animationsOn`/dimmed/systemShown/companion | `activeClipToken` | `clipClockRunning` | `companionRendering` | Dart 行为 |
|---|---|---|---|---|---|---|---|---|
| one-shot tap 正常播放 | SHOWN | true | false / token=t | true / false / true / null | `t` | **true** | false | 确认后预算 running |
| tap pending 重试（≤20 次） | SHOWN | true | false / token=t | 同上 | `t` | **true** | false | 预算继续（覆盖 grace） |
| tap natural confirm/end | SHOWN | true | reaction 清 | true | `null` | false | false | onClipDone 已清；status 再确认 |
| pending abandon（无事件） | SHOWN | true | reaction 清 | true | `null` | false | false | confirmed 后 token 消失→立即清 |
| drag tokenless loop | SHOWN | true | reactionLoops=true / clip=null | true | `null` | **false** | false | 无 Active；不耗预算 |
| PAUSED（screen off） | PAUSED | false | false / token=t 保留 | true / ... | `t` | **false** | false | 暂停预算；保留 Active |
| still（reduceMotion 或系统动画关） | SHOWN | true | false / token=t | **false**(animationsOn) | `t` | **false** | false | 暂停；保留 |
| dimmed（userPaused） | SHOWN | false | token=t | dimmed=true | `t` | **false** | false | 暂停；保留 |
| **Companion 接管（方案 A）** | SHOWN | false（companion 启动 stopLoop） | **reaction 清 / activeToken=null**（startCompanion 显式 endReaction+clips.reset） | animationsOn true / companion=true | **`null`** | **false** | **true** | **清 Provisional/Active/Reconciliation（companion_takeover）；无 Channel** |
| Companion 退出 | SHOWN | 重新 startLoop/drawStill | base 状态；无旧 token | companion=false | `null` | false（base） | **false** | 旧 clip 不恢复；新 tap 新 token |
| HIDDEN/权限/包失效/removeWindows | HIDDEN | false | reaction 清 | — | `null` | false | false | windowEpoch↑/windowAttached false/token null → 清 |
| 同 packId reload 完成 | 重新 SHOWN 或 HIDDEN | 重新 startLoop | 新 player 无旧 token | — | `null` | false | false | windowEpoch↑（+pack listener）→ 清旧 |
| SHOWN 恢复（screen on/解除 still） | SHOWN | true | false / token=t | true | `t` | **true** | false | 从 remaining 恢复预算 |
| 启动确认中（settle started 已到，status 未匹配） | SHOWN | true | false / token=t（最新 status 可能仍旧版本） | — | 最新 status 值 | 按最新 status | false | Active unconfirmed；不耗预算；1s 查询/3s 上限 |

### 8.4 生命周期所有权表与 Provider 场景表（P0-4/P0-B）

**源码事实（§2.7）：** Riverpod 3.4.3 `Provider` 默认 `isAutoDispose=false`，但 `ref.watch` 依赖变化会 `invalidateSelf`→`runOnDispose`→重新 `create(ref)`。因此“稳定实例”必须由**零 watch** 保证，而非仅靠非 autoDispose。

**Provider 场景矩阵（P0-B 必需）：**

| 场景 | Runtime 是否重建 | Authority 是否重建 | 是否 dispose/清理 | 实际行为 |
|---|---|---|---|---|
| PetState 更新 | **否** | **否** | **否** | `overlayClipBindingProvider` 的 `ref.listen<PetState>` 回调调用 `authority.observe(state.target, runs)`；runtime 不改对象 |
| PetSignals 更新 | **否** | **否** | **否** | 同上 listener 读取最新 signals 调 `observe`；runtime/authority 同一实例 |
| target 切换 | **否** | **否** | **否** | listener 观察到新 target/run key → `authority.observe` 必要时 generation++；runtime 对象不重建、当前 clip 状态不因 target 改变自动清（由业务/请求/状态规则处理） |
| pack 更新（含同 id reload） | **否** | **否** | **否** | `ref.listen<PetPack?>(currentPetPackProvider)` → `runtime.onPackChanged` 清 Provisional/Active/Reconcile + timers，`_packGeneration++` |
| Bridge 卸载 | **否** | **否** | **否**（只停 widget 自身 `ref.listen`/voiceFallback） | 非 autoDispose root Provider 保留；binding provider 仍存活其 `ref.listen` 继续工作（容器不销毁） |
| Widget rebuild | **否** | **否** | **否** | `ref.watch`/`ref.read` 复用同实例；订阅不重复安装 |
| ProviderContainer dispose | 销毁（disposed） | 销毁（丢弃） | **是**：runtime `ref.onDispose` 取消 timers/subscriptions、清状态、注销 handler；binding provider 自动撤销 listeners；authority 无资源随容器丢弃 | 不依赖 Provider 销毁顺序；runtime dispose 不访问 authority；dispose 后异步回调 no-op/false |

**对象生命周期表：**

| 对象 | 拥有者 | 创建 | 销毁/清理 | Widget rebuild | Bridge 卸载 | ProviderContainer dispose | Flutter Engine detach |
|---|---|---|---|---|---|---|---|
| `RunGenerationAuthority`（`runGenerationAuthorityProvider`，零 watch） | ProviderContainer | 首次 `ref.read`（binding/runtime 首读） | 容器销毁丢弃（无 timer） | 不重置 | 不销毁 | 丢弃（重建从 1） | isolate 销毁；新引擎新容器从 1 |
| `overlayClipBindingProvider`（零 watch） | ProviderContainer | Bridge `ref.watch`/首次读 | 容器销毁撤销 listeners | 不重建 | 不销毁（listener 持续） | 撤销全部 ref.listen | 随 isolate 销毁 |
| `OverlayClipRuntime`（`overlayClipRuntimeProvider`，零 watch，non-autoDispose） | ProviderContainer | binding Provider `ref.read`/Bridge 首读 | `ref.onDispose`：cancel 全部 timers/subscriptions、清状态、注销 request handler、Disposed | 不销毁 | 不销毁 | 完整 dispose | isolate/容器销毁同 dispose；若容器异常存活：无新事件，显式查询失败/epoch/饱和清理 |
| `PetOverlayChannel`（plain Provider） | ProviderContainer | 首次读取 | 无 dispose；`_listen` 安装一次；容器销毁失效 | 不重建 | 不销毁 | 无额外清理；不卸载全局 method handler | isolate 销毁；Native detach 清平台 handler；新 isolate 新 channel |
| `PetOverlayBridge`（widget） | Widget 树 | 页面挂载 | widget dispose 仅 voiceFallback=null；不触发 runtime dispose | 不销毁 runtime | 仅停自身挂载；其它挂载点仍可 | 随容器销毁 | 随引擎销毁 |
| `ProviderContainer`（`ProviderScope` main.dart:54） | Flutter App/Engine | 引擎启动 | 引擎销毁/测试 dispose → 所有非 autoDispose Provider dispose（顺序无依赖假设） | 不受影响 | 不受影响 | 自身销毁触发 runtime dispose | 随引擎 |
| `Flutter Engine` | Android embedding | 插件 attach | detach：Dart isolate 销毁（容器 dispose）+ Native plugin 清理 | 不适用 | 不适用 | 随引擎 | 触发双端清理；无 Dart 显式 detach 回调 |
| Native producer / `PetOverlayPlugin` | 每 Engine Plugin | onAttachedToEngine | onDetachedFromEngine：handler null→forwarder null→detachProducer（listener=null+resetProducer→broker.reset+removeWindows/clips.reset/windowEpoch++）+ evaluate | 不适用 | 不适用 | 不适用 | 清理；新 Engine 新 token/listener/窗口；旧 producer/forwarder 不能发送 |
| `ClipRequestBroker` / `PetPlayer` | PetOverlay 进程单例 | init/首次 | removeWindows/reload/companion/detach reset；进程存活直至杀进程 | 不适用 | 不适用 | 不适用 | detach reset；新 attach reset；requestId 进程内单调（MAX 不回绕） |

**单一规则（冻结）：** `runGenerationAuthorityProvider`、`overlayClipRuntimeProvider` **内部禁止 `ref.watch`/`ref.listen` 任何动态业务 Provider**（仅 `ref.read` 稳定依赖）；动态观察统一放 `overlayClipBindingProvider` 的 `ref.listen` 与初始 `ref.read` 同步。`PetOverlayBridge` 仅首次读取/保活，页面卸载/Widget rebuild **不销毁** runtime/authority/binding。不得实现“Bridge unmount 即 dispose”。

### 8.5 请求/授权/生命周期不变量（测试断言基线，Rev.4.1）

1. 每次 `requestClip` 最多一个最终决策（started 或 fallback，二选一且仅一次）；Dart 一次调用最多回一个 grant/false/error。
2. 请求操作串行身份：任何 `await` 后与写状态前必须验证 `op.serial==_requestSerial && !disposed`；旧 op 永不创建 Provisional/覆盖/清理新状态；malformed 先清旧再抛错；stale requestId 不改状态。
3. Dart Provisional 不消耗 budget；未获 started/status 匹配前不升级为 Active；Active 必须经启动确认（settle 路径）或在 3s 内 fail-closed 清除。
4. Provisional TTL 到期必须进入有界 Reconciliation（2s/500ms 查询）或直接退出，不无限保留；Reconciliation 不产生 Ghost Active、不阻塞新请求、有明确 deadline 与单 timer。
5. Native 超时/fallback/reset/companion 后到达的 grant 绝不启动 tokenized；重复/迟到 grant 不重复启动；异常回复统一 fallback；tokenless fallback 覆盖旧 reaction 不产生 cancelled，Dart 旧 active 必须已清或随 status/启动确认清。
6. 新 request/malformed 使旧 pending/provisional/active/reconcile 失效；旧回复/旧 settle/旧 onClipDone 不污染新请求（requestId/token/gen 双校验）。
7. 相同 packId reload / removeWindows / Companion：`windowEpoch`、`activeClipToken=null`、`companionRendering=true`、pack listener 共同保证 Dart 清旧状态；不依赖 packId/windowAttached 中间态。
8. 状态版本：低版本丢弃、同版本同内容幂等、同版本异内容协议违规拒收、窗口字段（windowAttached=false）仅在版本接受后生效；`statusVersion/windowEpoch` 不环绕。
9. Provider 身份：PetState/PetSignals/target/pack 更新及 Bridge 卸载/Widget rebuild 均不重建 Runtime/Authority；dispose 只在 Container 销毁；dispose 后迟到回调零写入。
10. 所有 Provisional/Active/Reconciliation 的清除永不调用 MethodChannel（无 TIMEOUT/取消事件）；Native 只发 `onClipRequestSettled`（best effort）与 `onClipDone`。

---

## 9. 兼容性与升级策略

### 9.1 版本组合矩阵（同 APK 原子升级，不做版本握手）

| Native | Dart | 行为 |
|---|---|---|
| 新（五字段/settle/Companion A） | 新 | tap requestClip→Provisional grant→Native 校验启动→settle started/status→Active（启动确认）→播放→onClipDone；drag tokenless；Companion 接管清旧 clip；完整生命周期 |
| 旧（R6，无 requestClip/新 status 字段） | 新 | 旧 Native 不调 requestClip；Dart `hasClipStatusFields=false`；永不创建 Active；tap/drag 按旧行为；不崩 |
| 新 | 旧（无 requestClip handler/新 onClipDone case） | 旧 `_listen` default→actions→null → Native 视为无效 grant → **立即 tokenless fallback**；不启动 tokenized，不向旧 Dart 发 onClipDone；旧行为保持 |
| 旧 | 旧 | 当前基线行为 |
| 任一 | 桌面/无插件 | `push` 捕获 MissingPluginException；无事件；无 active；不崩 |
| 任一 | WebView Companion 活跃 | `onPoke` 走 companionView.tap，不请求身份；新 Native 若从 sprite tap 接管则终止旧 tokenized（方案 A），旧 Native 保持旧冻结行为；Companion 页面行为不变 |
| 混装新 Native+新 Dart 但 status 缺任一五字段（异常构建） | 新 | `hasClipStatusFields=false` → 拒绝 grant（tokenless）；若异常已有状态立即 fail-closed 清（status_fields_missing）；无 active |

### 9.2 旧包/旧行为

- 旧包（无 `visual`）：不依赖 `PetVisual`；`PetPack.visual` 可空不影响；PetStage/Native 旧渲染保持。
- tokenless：`FrameClock` 以 `reactionClip==null` 分流；N1–N38/283 tests 语义不变。
- drag：永远 tokenless loop；打断 tap 仅旧 tap 一次 CANCELLED；drag end/cancel 0 事件；removeWindows 0 事件。
- Companion 旧 surface：页面内交互/渲染不变；新行为仅是在新 Native 下接管时清理不可见的 sprite tokenized clip（不恢复、不事件）。
- 旧 `playMs`/`playOf`：仅 PetStage/旧路径；tokenized 时长用 Native `anim.totalMs` 经 request，不读 playMs。
- 无新磁盘格式/无迁移；无 `presentationRevision`/`reactionToken`/第二 Channel/TIMEOUT 事件。

### 9.3 升级/重启/重连

- 升级：整套 APK 替换；无跨版本组件混装；新增五字段旧 Dart 忽略；新 Dart 缺字段拒绝 grant/清状态。
- 进程被杀/重启：双端同进程状态丢失；新 runtime generation=1、token runtime 前缀新；Native 不重放旧 clip；requestId/statusVersion/windowEpoch 进程内重置（与旧进程事件不可能跨进程到达）。
- Engine detach/attach：§8.4；旧 forwarder/producer 失效；Dart 容器销毁；旧事件不达新 Engine；新 Engine 新 runtime 新 token 前缀。
- Host 重连/快照：`since` 保留/替换规则见 §7.1；变化保守自增；无变化不增（R04 保留）。
- 同 packId reload：`windowEpoch` 递增 + status 新快照 + Dart pack listener 清状态；新请求新 token；旧事件 token 不匹配丢弃。
- Companion 切换：方案 A 终止 tokenized；退出后保持 base 状态；不重放旧 clip。

### 9.4 B8 历史文档冲突（本轮不改，S13 更新）

| 位置 | 冲突 | Rev.4.1 处理 |
|---|---|---|
| `pet_visual.dart:7` | 引用不存在的 `pet_presentation.dart` | 标过时；U4 可选单行注释；不引入该文件 |
| `RISK_REGISTER.md:83-96` R04 | `hash(...)`、无 run 保持 0、`presentationRevision` | 更新为 §7.1 Authority/组合身份；无 run≥1；删除 revision 兜底；保留 R04 限制 |
| `RISK_REGISTER.md:35-57` 等 | 历史 `pet_presentation.dart`/`endTap`/600ms `_tapTimer` | 标历史/废弃；当前无这些符号 |
| `RISK_REGISTER.md:456-464` R31 | “不新建第二套播放命令” | 说明同 Channel 新增 `requestClip`/settle 为授权握手，不是第二 Channel/第二播放链路；更新 R31 |
| `INTEGRATION_PREP.md:88-119,201-202,291-310,341` | 历史 controller/600ms/revision/`clipDone` 拼写 | 标历史调研；协议以 `onClipDone`/Rev.4.1 为准 |
| `FINAL_IMPLEMENTATION_PLAN.md:36,218-219,580,620-635,721-722` | presentationRevision/600ms/hash 方案 | 标被 Rev.4.1 取代 |
| `E3_CLIP_LIFECYCLE_DESIGN.md` §0 B1-a/B2-a/§8.6/§11.3/11.4/§12 | 阶段 4 挂起/生产全 tokenless/旧状态；Rev.4 旧 Companion/非法请求表述 | S13 更新：保留三键 onClipDone；新增 requestClip/settle/status 五字段/所有权/状态机/并发/Companion A/Reconciliation；B1-a/B2-a 标被阶段 4 决策取代 |
| `BATCH1_REPORT.md:183` | 引用历史 controller | 标历史 |
| `ClipEventForwarder.kt:3` | “Only SENT means Dart heard it” | U1 随枚举更名修正为平台 envelope 语义 |
| Rev.1–Rev.4 报告 | 旧方案/旧字段/固定 wall timeout/旧 Companion、非法请求、R60 表述 | 附录 A 记录差异；以 Rev.4.1 为准 |

---

## 10. 全周期实施计划（S1–S14；顺序/提交边界/回滚原则不变）

> **执行前提：** Rev.4.1 经下一轮架构复核通过，且批准 U1、U2、U3（U4 可选）。每阶段独立提交；不得 push/merge/reset/rebase/amend/cherry-pick；不得改冻结范围；遇到必须越界先提出解冻申请并停止。S1–S14 顺序不变；以下为 Rev.4.1 修订后的完整阶段任务（每阶段全部证据已在本次审计收集，编码阶段不再补架构调查）。

### S1 — 基线与冻结核验

- **目标：** 确认起点与 Rev.4.1 基线一致。**前置依赖：** 无。**允许修改：** 无（只读记录）。**禁止修改：** 全部。
- **实施步骤：** 核对 branch/HEAD（应为 `cea558f3` 或经批准的后续交付基线）/status/origin/ahead-behind；重跑 Dart `test/pets`、analyze、Kotlin pet；记录 `adb devices`；确认冻结 diff 空；保存原始日志。
- **必须新增/更新测试：** 无新增；保存基线日志。**测试命令：** §12.4 三条基线命令 + `git status --short` + `git diff --name-only`。
- **通过条件：** 与 §1.1/§1.2 一致（442 / 283 / analyze 0 errors 0 warnings 19 infos）；不一致停止报告，不切分支/不改历史。**失败处理：** 停止并报告差异。**回滚：** 不适用。**提交边界：** 无提交。

### S2 — 架构决策冻结与解冻批准

- **目标：** 冻结 Rev.4.1 全部协议/状态机/生命周期/测试矩阵，批准 U1/U2/U3（及可选 U4）。**前置依赖：** S1。**允许修改：** 无。**禁止修改：** 全部。
- **实施步骤：** 批准 Rev.4.1 与 U1/U2/U3；逐项确认 P0-A..P0-E/P1-A 关闭状态、五字段 status、requestClip/grant/settle P01–P28、Provisional+Reconciliation、requestSerial、零 watch Provider+binding、启动确认状态机、Companion 方案 A、T01–T56、G0–G8；确认无新增冻结范围。
- **必须新增/更新测试：** 无。**测试命令：** 无。**通过条件：** 人工/ChatGPT 明确签署；G1 的六项硬条件（§14）全部满足；未批 U1/U2 → 停在审计，不编码。**失败处理：** 返回补充审计，不进入 S3。**回滚：** 不适用。**提交边界：** 无代码提交。

### S3 — Dart 身份层与 Authority 稳定 Provider（P0-6/P0-B 部分）

- **目标：** `ClipIdentity`、`ClipTokenSequence`（溢出 fail-closed）、`RunInstanceKey`、`RunGenerationAuthority` 及**零 watch** `runGenerationAuthorityProvider`。**前置依赖：** S2（U2 批准）。**允许修改：** 新增 `app/lib/pets/clip_identity.dart`、`app/lib/pets/run_generation.dart`；新增 `app/test/pets/overlay/clip_identity_test.dart`、`run_generation_test.dart`。**禁止修改：** 冻结文件、Native、`overlay_channel.dart`、`overlay_clip_runtime.dart`（S5 才建）。
- **实施步骤：** ① ClipIdentity 严格校验；② TokenSequence：静态 runtime 计数 + seq，`tryNext()` 溢出 null，测试可注入起始值；③ RunInstanceKey：`[hostKind,hostId,sessionId,root,attemptId?,since?]`，attemptId 优先、host 不含 relay name；④ Authority：初值 1、首 run 2、相同 key 稳定、变化自增、无 run 保持、缺失忽略、饱和 fail-closed；⑤ `runGenerationAuthorityProvider` 定义：**内部零 watch/listen**，仅返回 `RunGenerationAuthority()`，root 非 autoDispose；任何输入都由未来 binding Provider 调用 `observe` 传入。
- **必须新增/更新测试：** `clip_identity_test.dart`（空白/NBSP/Tab/LF/边界/越界/原值保留）；`run_generation_test.dart`（初值/首 run/重复/无 run/相同 vs 不同 since/快照 updatedAt 替换/root 变化/relay name 不影响/缺失/饱和/Token 溢出/**ProviderContainer 内 Provider 多次读取与业务无关的 identity 稳定**）。
- **测试命令：** `cd app && flutter test test/pets/overlay/clip_identity_test.dart test/pets/overlay/run_generation_test.dart` + `flutter analyze --no-fatal-infos lib/pets test/pets` + `flutter test test/pets`。
- **通过条件：** 身份/稳定性/溢出测试通过；Provider identity 单测证明同一 Container 多次读取为同一对象；不修改冻结文件；442 回归；analyze 0 errors/0 warnings。**失败处理：** 失败不提交；需改冻结→停止申请；若出现依赖重建→检查是否零 watch。**回滚：** revert 本提交（纯新增）。**提交边界：** `feat(pet): 阶段4 S3 Dart clip 身份与 runGeneration 权威`。

### S4 — Channel 接收、完整协议解析与五字段 status（P0-2/P0-5/P0-D 解析）

- **目标：** 冻结 `onClipDone`/`requestClip`/`onClipRequestSettled`/status **五字段**严格解析与 error/success/notImplemented 语义；不接业务 runtime。**前置依赖：** S3；U2 批准 `overlay_channel.dart`。**允许修改：** 新增 `app/lib/pets/clip_done.dart`、`clip_protocol.dart`（或合并）；修改 `overlay_channel.dart`（`clipDoneEvents` Stream、`setClipRequestHandler`（handler null 时 `requestClip` 明确返回 `{accept:false}` success）、`setClipSettledHandler` 或统一 settle stream、`_listen` 显式 case `onClipDone`/`requestClip`/`onClipRequestSettled`，均不进 `_actions`；`PetOverlayStatus` 新增 `statusVersion/windowEpoch/activeClipToken/clipClockRunning/companionRendering/hasClipStatusFields` 解析；既有方法不变）；扩展 `fake_overlay_native.dart`（emit/reply/status helper）；新增 `clip_done_test.dart`、扩展 `overlay_channel_test.dart`。
- **禁止修改：** 冻结文件、PetStage、Native、pubspec。
- **实施步骤：** ① 严格解析三类消息与 P01–P28 Dart 侧（含 malformed shape 判定返回/抛错边界由 runtime 处理，channel 只负责解析与分发）；② requestClip handler 分发（null handler→`{accept:false}`；handler error propagate error envelope；handler 抛错不崩溃）；③ onClipRequestSettled 分发（malformed→`invalid_clip_settled` error）；④ onClipDone 合法 emit/非法 error；⑤ status 五字段类型与存在性判定 `hasClipStatusFields`（缺失任一=false）；activeClipToken 允许 null 但必须 containsKey；companionRendering 常驻 bool；`windowAttached` 等旧字段保持不变；⑥ 测试确认三类方法不调用 actions handler。
- **必须新增/更新测试：** `clip_done_test.dart`（P18/P19/Reconcile 匹配解析边界）；`overlay_channel_test.dart`（P01–P28 解析/应答/error envelope/notImplemented/五字段/旧 Native 缺任一字段/不落 actions/handler null 返回 false）。
- **测试命令：** `cd app && flutter test test/pets/overlay/clip_done_test.dart test/pets/overlay/overlay_channel_test.dart` + 全量 + analyze。
- **通过条件：** P01–P28 Dart 解析侧全部通过；旧 status/actions 不回归；442 全通过；analyze 0 errors/0 warnings。**失败处理：** 不提交；协议歧义回 S2。**回滚：** revert 本提交。**提交边界：** `feat(pet): 阶段4 S4 接收并冻结校验 clip 协议`。

### S5 — Presentation 状态层、Provider 所有权与并发请求（P0-A/P0-B/P0-3/P0-D 骨架）

- **目标：** `OverlayClipRuntime` 核心：Provisional/Active（含 `startConfirmed`/`startBaselineVersion` 骨架）/NoGrant、`requestSerial` 并发保护、early settle、requestId/settle/TTL、initial status 与版本排序、`overlayClipBindingProvider`（`ref.listen` 观察）、`PackReader` 与 pack 变化清理；不含完整 budget/health/Reconciliation/启动查询定时（S9 收口）。**前置依赖：** S3、S4；U2 批准 `pet_overlay_bridge.dart` 与新增文件。**允许修改：** 新增 `overlay_clip_runtime.dart`、`overlay_clip_binding.dart`；修改 `pet_overlay_bridge.dart`（widget `ref.watch(overlayClipBindingProvider)`；push/voiceFallback 不变）；新增 `overlay_clip_runtime_test.dart`、`clip_provider_lifecycle_test.dart`。
- **禁止修改：** `PetState/PetMood/PetSignals/PetStage/PetPack/PetVisual` 文件、Native、Manifest/Service/CI。**允许只读观察：** binding Provider 可 `ref.listen` 业务 Provider，runtime 仅通过 `PackReader`/`observe` 接收；不得写业务状态。
- **实施步骤：** ① `overlayClipRuntimeProvider`（root 非 autoDispose，**零 watch**；`ref.read(petOverlayChannelProvider)`、`ref.read(runGenerationAuthorityProvider)`、`PackReader = () => ref.read(currentPetPackProvider)`；`ref.onDispose(runtime.dispose)`）；② `overlayClipBindingProvider`（零 watch；初始 `ref.read` sync + `ref.listen<PetState>`/`ref.listen<PetSignals>` 调 `authority.observe`，`ref.listen<PetPack?>(currentPetPackProvider)` 调 `runtime.onPackChanged`）；③ `handleRequest`：结构非法先清旧再抛错；stale 不改状态；合法新请求同步 serial++/清旧/lastSeen/建 op；每个 await 后 current 校验；earlyOutcome；策略检查（含五字段、windowAttached、!companion、authority 饱和、token、pack+duration）；原子段建 Provisional；④ Settle/TTL/status 匹配 promote/clear；启动确认字段初始化（`startConfirmed=false`、`baseline=latestApplied`），匹配 status 置 true；⑤ initial query/`ensureStatus(80ms)` 复用 in-flight、`statusVersion` 排序/同版本异内容拒绝/低版本丢弃；⑥ dispose 完整清理与 handler 注销；旧 op 零写入；⑦ Bridge 仅首读/保活，不 dispose（P0-4/P0-B）。
- **必须新增/更新测试：** `overlay_clip_runtime_test.dart`：T33–T36/T38/T39/T41/T43/T44/T45/T46/T47/T49（并发逆序）/T53（P03–P06/P09 状态）/T54（Provider 场景表）Dart 部分；`clip_provider_lifecycle_test.dart`：Runtime/Authority identity 稳定（PetState/Signals/target/pack 更新、Bridge 卸载、Widget rebuild）、订阅唯一性（stream/handler 安装一次）、ProviderContainer dispose 次序独立、dispose 后迟到 op/settle/status 零写入（P0-B 必需）。
- **测试命令：** `flutter test test/pets/overlay/overlay_clip_runtime_test.dart test/pets/overlay/clip_provider_lifecycle_test.dart test/pets/overlay/overlay_channel_test.dart` + 全量 + analyze。
- **通过条件：** 无幽灵 active（超时/TTL/fallback/并发旧 op）；旧请求零写入；Provider 场景矩阵与 identity 测试全过；dispose 后零回写；冻结 diff 仅批准文件；442 回归。**失败处理：** 发现需改冻结/PetStage→停止申请；发现 provider 依赖重建→修正为零 watch/binding。**回滚：** revert 本提交（新增 + bridge 首读 + binding）。**提交边界：** `feat(pet): 阶段4 S5 OverlayClipRuntime 并发与 Provider 所有权`。

### S6 — Native 生产入口、broker 与异常回复一致性（P0-2/P0-3/P1-A；U1）

- **目标：** `requestClip` 请求-授权、单决策 broker（IDLE/PENDING/RESOLVED 与播放分离）、150ms 超时、requestId MAX 边界、grant 严格校验、所有异常回复统一 fallback、settle 发送、tokenless 回退、Companion 期间不请求。**前置依赖：** S4、S5；**U1 批准**。**允许修改（U1 清单）：** 新增 `ClipRequestBroker.kt`；修改 `PetOverlay.kt`（`onPoke` 接 broker、`playReaction(anim,loop,clip)`、`removeWindows` broker.reset、Companion 检查）、`PetOverlayPlugin.kt`（Listener `requestClip` + `sendClipSettled`/错误/notImplemented 回调处理、detach 清理）、`FrameClock.kt`（仅只读 getter `tokenizedClipToken`/`hasTokenizedOneShot`）、`ClipEventForwarder.kt`/`ClipChannelSender.kt`（枚举更名、settle 发送；不改 onClipDone 三键）；Kotlin 测试。
- **禁止修改：** 冻结文件；`OverlayPolicy` 状态语义；`PetPush`；Manifest/Service；Dart。
- **实施步骤：** ① broker 状态机 §8.1：相位分离、exactly-once、requestId 单调/MAX 不发送直接 tokenless 一次、旧 pending 替换 settle fallback、grant exact 校验、error/notImpl/null/非Map/错Map/异常全部 `finishFallback`（settle fallback+tokenless 一次）、迟到/重复忽略、reset；② `PetOverlay.onPoke`：companion 优先；无 pack/reaction 旧行为 return；broker.begin；valid grant → `playReaction(anim,false,ActiveClip)` + publishStatus + settle started；fallback → `playReaction(anim,false,null)`；③ 播放前 alive(ticket)/loaded/packKey/animation/duration 未变/!companion 校验；④ Plugin Listener 增加 requestClip（成功/错误/notImplemented→统一 map/null/错误类型）；sendSettled 单次、诊断；⑤ detach/removeWindows/reload 清 broker pending（S7 补 companion reset）。
- **必须新增/更新测试：** `ClipRequestBrokerTest.kt`（P01–P28 Native 侧、超时/迟到/重复/旧 requestId/新请求替换/reset/invalid grant/error/notImpl/null/非Map/异常回复/requestId MAX/播放一次/exactly-once）；`ClipChannelSenderTest`/`ClipEventForwarderTest`（更名/settle/onClipDone 不变）；全量 Kotlin pet。
- **测试命令：** `cd app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"`。
- **通过条件：** broker 单决策/无重复启动/无迟到启动/所有异常回复 fallback；tokenless 旧 tap/drag 与 N1–N38/283 全回归；无新 Channel；onClipDone payload 不变。**失败处理：** 回归失败/需改 OverlayPolicy 语义→停止；不擅改架构。**回滚：** revert 本提交；Native 无 grant 自动 tokenless。**提交边界：** `feat(pet): 阶段4 S6 Native requestClip broker 与异常回复一致性`。

### S7 — Native 生命周期、取消、同 packId reload 与 Companion 接管（P1-1/P1-2/P0-C 部分；U1）

- **目标：** 退出路径清理、`windowEpoch`、broker reset、same-packId reload 识别、drag 事件计数、**Companion 接管方案 A 原生终止**。**前置依赖：** S6。**允许修改：** `PetOverlay.kt`（`removeWindows` 递增 `windowEpoch`；reloadPack/ensurePack/removeWindows/broker reset；**startCompanion 成功建立 renderer 后 broker.reset("companion")+endReaction 丢弃+clips.reset**；stopCompanion/onPoke 保持；诊断）、`PetOverlayPlugin.kt`（detach 顺序/pending 清理确认）、`ClipRequestBroker.kt`；Kotlin 测试。
- **禁止修改：** 冻结模块；不改 Visibility/OverlayPolicy 决策语义；不改 removeWindows 丢弃 CANCELLED 语义；不改 drag tokenless；不改 CompanionFloat* 页面行为。
- **实施步骤：** ① `windowEpoch` 在 `removeWindows()` 自增并进入 status（与 S8 合并时同一构造）；② `reloadPack/ensurePack` 完成后 removeWindows→evaluate 发布新 epoch→Dart 清旧 active（即使 packId 相同/窗口立即重建）；③ broker.reset 覆盖 removeWindows/resetProducer/reloadPack/pack 变化/detach/companion；迟到 grant 无效；④ 核对并测试 drag 真实链：tap 替换 0 cancelled、drag 打断 1、drag end/cancel 0、removeWindows 0；⑤ detach/pending 回调无效化；⑥ Companion：几何/renderer 创建成功后才终止旧 tokenized（`endReaction` 丢弃、`clips.reset`、broker reset fallback 不播 tokenless），随后 publishStatus（S8 字段）；退出不恢复旧 clip。
- **必须新增/更新测试：** `ClipRequestBrokerTest.kt`（teardown/reload/companion reset、窗口失效、迟到 grant）；`DragReactionSequenceTest`/`ClipReactionFlowTest.kt`（事件计数/顺序）；Companion 生命周期纯逻辑/状态测试（可注入 fake renderer 或抽取只读标记；JVM 不依赖 WebView）；status windowEpoch 单元/集成。
- **测试命令：** `./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"`。
- **通过条件：** same-packId reload 后 status epoch 变化/active token null；teardown 零新事件；drag 计数精确 0/1/0/0；Companion 接管清 tokenized、不恢复、无事件、退出后 base 状态；283 旧测全回归。**失败处理：** 若需改 removeWindows 取消语义/OverlayPolicy/Companion 页面→停止申请。**回滚：** revert 本提交。**提交边界：** `fix(pet): 阶段4 S7 Native 生命周期/windowEpoch/Companion 接管`。

### S8 — Five-field status、Companion 状态与活动时钟字段（P0-1/P0-5/P0-C；U1+U2）

- **目标：** 实现 `statusVersion`/`windowEpoch`/`activeClipToken`/`clipClockRunning`/`companionRendering` 五字段精确语义、同一构造/版本、发布触发、溢出策略、Dart 解析与暂停/恢复/Companion 清理；`onClipCleared` 回调。**前置依赖：** S5、S6、S7。**允许修改：** 新增 `ClipStatusPolicy.kt`（纯 Kotlin 派生/单调版本/epoch 计数、饱和标志）；`FrameClock.kt`（getter，如 S6 未加）；`ClipFrameCoordinator.kt`（`Host.onClipCleared()` 默认空实现；pending abandon 调用）；`PetOverlay.kt`（`status()` 五字段、`currentStatus()` 单快照/版本递增/查询事件同源、publish 触发点：playReaction 后/confirm/endReaction/onClipCleared/tick still 变化/startStopLoop/Companion start stop/fallback/removeWindows；`companionRendering` 常驻；`clipClockRunning` 含 windowAttached+alive(ticket) 公式）；`overlay_channel.dart`（五字段解析完善）；`overlay_clip_runtime.dart`（五字段派生/低版本/同版本异内容拒绝/Companion/epoch/paused 骨架）；`fake_overlay_native.dart`；双方测试。
- **禁止修改：** 冻结模块；不得改变 FrameClock tokenized/tokenless 时序或 7 guard；不改 OverlayPolicy 决策语义；不改 PetStage。
- **实施步骤：** ① `ClipStatusPolicy` 纯函数/计数器：输入 `(hasTokenizedOneShot, activeToken, lastVisibility, windowAttached, looping, dimmed, systemShown, companionView!=null, animationsOn, aliveTicket)` → 五字段内容；`MonotonicVersion`/`MonotonicEpoch` 到 MAX 饱和不环绕；② status 五字段按 §7.6 公式实现；`status()`/`publishStatus()` 同一 `currentStatus()` 快照与版本；内容变化才递增；查询与事件若同快照同版本；③ 旧 Native 缺字段→Dart hasClipStatusFields=false；④ 同版本异内容协议违规拒收、低版本先丢弃、windowAttached=false 仅在接受版本后生效；⑤ Companion 接管/退出发布 companionRendering/activeToken 状态；Dart 清状态；⑥ 溢出饱和 fail-closed；⑦ 测试 §8.3 真值表全场景。
- **必须新增/更新测试：** Kotlin：`ClipStatusPolicyTest.kt`（五字段真值表、one-shot true、drag loop false、PAUSED/still/dimmed/companion/HIDDEN/恢复、statusVersion 内容变化、查询/事件同源同版本、同版本不递增、version/epoch 溢出饱和）；`FrameClockTest`（getter 不改时序）；`ClipFrameCoordinatorTest`（onClipCleared 无事件）；Dart：`overlay_channel_test.dart`（五字段解析/缺失任一旧 Native/companionRendering）、`overlay_clip_runtime_test.dart`（T12–T15/T37/T38/T40/T42/T51/T52 Dart 侧、companion 清、版本冲突拒收）。
- **测试命令：** `cd app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"` + `cd app && flutter test test/pets/overlay/overlay_channel_test.dart test/pets/overlay/overlay_clip_runtime_test.dart` + 全量。
- **通过条件：** one-shot 正常 clock=true；drag loop=false；Companion 场景 activeToken null/companion=true 且 Dart 清；同版本冲突拒收；五字段缺失旧 Native 拒绝 grant；溢出无回绕；旧测试全回归；无 600ms。**失败处理：** 若无法在不改 Visibility 下取可靠时钟 → 停止并申请扩展，不伪造字段。**回滚：** revert 本提交（新增字段被旧 Dart 忽略）。**提交边界：** `feat(pet): 阶段4 S8 五字段 status 与 Companion/活动时钟`。

### S9 — 启动确认恢复、Reconciliation、统一预算与异常恢复（P0-5/P0-D/P0-E/P1-3）

- **目标：** 按 §7.9/§7.11 完成启动确认状态机、Reconciliation、预算/去重/健康查询/显式失败 grace/旧字段 fallback/pack 变更/溢出饱和/timer serial 全算法；统一测试口径。**前置依赖：** S5、S8。**允许修改：** `overlay_clip_runtime.dart`（常量/预算 timer serial、启动确认定时+显式查询+3s fail-closed、Reconciliation 2s/500ms 查询与转正/退出、同版本冲突计失败、pack generation、溢出饱和只读、dispose 全清）、`overlay_clip_binding.dart`（pack listener 完整）、`overlay_channel.dart`（如需暴露 status 查询/health）、`overlay_clip_runtime_test.dart`/`overlay_channel_test.dart`/`fake_overlay_native.dart`。
- **禁止修改：** 冻结文件；Native（若需 Native 改动 → 停止申请）；不得用 fixed wall timeout 作为主判据；不得发 TIMEOUT Channel。
- **实施步骤：** ① 实现 §7.9 全部常量与算法：Provisional 独立 TTL→Reconciliation；Active 启动确认（baseline/suspect/查询/1s/500ms/3s）；budget 只在 confirmed+derived true 消耗；paused 扣减/恢复；timer serial+identity 复核；status 去重/冲突；token 消失/epoch/window/companion/pack 清理；健康查询与失败 grace；旧 Native 缺字段；overflow 饱和；② 全场景 fake clock 测试；③ 泄漏检查（fake timer 队列空、无 Channel 出站）。
- **必须新增/更新测试：** `overlay_clip_runtime_test.dart`/`clip_timeout_test.dart` 覆盖 T12–T15/T19/T20/T27/T33/T35/T36/T38/T39/T40/T41/T44/T45/T46/T47/T50/T52/T55/T56 及 §7.9 全规则（包括双消息丢失→Reconciliation→adopt/absent/done/expired；启动确认查询失败/匹配/不匹配/3s 清除；旧回调 serial 忽略；无残留 timer；无 MethodChannel）。
- **测试命令：** `cd app && flutter test test/pets/overlay/overlay_clip_runtime_test.dart`（或 timeout 文件）+ 全量 + analyze。
- **通过条件：** 启动确认不会无限悬挂且新版本 mismatch 经查询确认后清除；Reconciliation 有界无 Ghost；预算只在 confirmed clockRunning 消耗；长暂停不清理；静默不清理；显式失败 grace 清理；同版本冲突拒收；溢出 fail-closed；无泄漏/无 TIMEOUT Channel；旧测试全绿。**失败处理：** 语义争议回 S2；不得用 sleep 真时间测试。**回滚：** revert 本提交。**提交边界：** `feat(pet): 阶段4 S9 启动确认/Reconciliation 与活动预算恢复`。

### S10 — 跨端与协议集成测试（T01–T56 完善）

- **目标：** 用 fake Native/MethodChannel、Kotlin JVM、Android instrumentation 覆盖完整协议/竞态/并发/Companion/双 Engine；明确各层证明边界。**前置依赖：** S6–S9。**允许修改：** 新增 Dart 集成测试（`clip_protocol_integration_test.dart` 等）；新增/扩展 Android instrumentation（现有 `android.test` 风格，不新增依赖；如 `ClipProtocolInstrumentationTest.kt`）；如有缺陷回对应阶段修复并单独提交。**禁止修改：** 生产逻辑混入、冻结配置（`pubspec.yaml`/`build.gradle.kts`/`.github`）。
- **实施步骤：** ① P01–P28 双端样本一致性测试；② fake 完整链路：request/provisional/settle/status/natural/cancelled/timeout/late/duplicate/new request/epoch/dispose/**T49 并发/T50 启动确认/T51 Companion/T52 同版本冲突/T53 非法请求 fallback/T56 Reconciliation**；③ 双 Engine/producer instrumentation（A detach→B attach；A 回调不达；B 成功）；④ 记录证明层级；⑤ 无设备则编译并标记未执行。
- **必须新增/更新测试：** `clip_protocol_integration_test.dart`、Android instrumentation（T16/T24/T29/T44/T48/T51/T53 等）、Kotlin broker/sender 集成。
- **测试命令：** 全量 Dart/Kotlin + `./gradlew connectedX64DebugAndroidTest`（有设备/对应任务名确认；无设备记录未执行）。
- **通过条件：** 协议/竞态/并发/Companion 测试通过或明确未执行；Fake/JVM 不被当作真实设备结果。**失败处理：** 回对应阶段修复，不跳过/删除测试。**回滚：** 仅回退测试提交。**提交边界：** `test(pet): 阶段4 S10 跨端协议与双 Engine 集成测试`。

### S11 — 真机验收（不放低门槛）

- **目标：** 真实 Android 设备验证窗口/手势/Choreographer/暂停/权限/reload/Companion/双 Engine。**前置依赖：** S10；有设备与 overlay 权限/accessibility。**允许修改：** 默认无生产修改；缺陷回对应阶段修复另提交；证据外部/报告。**禁止修改：** 冻结范围；不得为过测改行为/放宽校验。
- **实施步骤：** ① 安装 debug APK，配置宠物/悬浮窗权限；② 单 tap→logcat `DshPet` 确认 requestClip/grant/settle started/status 五字段 activeClipToken/clipClockRunning=true/onClipDone natural 一次；③ 快速连点/替换/并发压力；④ drag loop/end/cancel/打断 tap（cancelled 1 次）；⑤ 息屏 PAUSED/亮屏恢复、reduceMotion、系统 animator scale 0、app 前后台、HIDDEN；⑥ 权限撤销/恢复、切包、同 packId reloadPack、窗口重建；⑦ **Companion 进入/持续/退出**（旧 clip 终止不恢复、tap 走 WebView、退出新 tap 新 token）；⑧ Engine detach/attach（若 instrumentation/probe 可用）；⑨ 记录 logcat/录屏/延迟 p50/p95/设备型号版本。
- **必须新增/更新测试：** 无新增单测；设备证据（T31 及 §12 设备项）必须有 logcat/录屏/记录；未执行项单列。**测试命令：** 手动 + `adb logcat -s DshPet` + `flutter logs`（若连接）+ `adb shell screenrecord`。
- **通过条件：** 设备矩阵全部有真实证据；无重复/错配/幽灵/卡死；同 packId reload 清旧；Companion 接管清旧不恢复；old pack/tokenless 不变；request→grant 延迟记录。**失败处理：** 记录复现日志→回 S6–S9 修复→重跑 S10/S11。**回滚：** 无提交/修复提交单独 revert。**提交边界：** 无生产提交；证据入最终报告/证据包。

### S12 — 回归测试

- **目标：** 全量回归/冻结核对。**前置依赖：** S1–S11 可执行项完成。**允许修改：** 无（缺陷回对应阶段）。**禁止修改：** 冻结；不得跳过/删除测试或用 `--no-fatal-infos` 掩盖新增 error/warning。**实施步骤：** 重跑 §12.4 全命令；diff/冻结/clean 检查；协议禁止项检查；记录退出码/数量。**必须新增/更新测试：** 无；归档原始日志。**测试命令：** §12.4。**通过条件：** Dart 442+新增、analyze 0 errors/0 warnings、Kotlin 283+新增全通过、冻结 diff 仅批准文件、clean。**失败处理：** 不放行，修复后重跑。**回滚：** 回退缺陷提交。**提交边界：** 无提交（缺陷单独提交）。

### S13 — 文档和协议收尾（U3；U4 可选）

- **目标：** 同步三份主文档/历史引用/协议字段/风险/测试基线；**修正 Rev.4 中已被 Rev.4.1 取代的表述**。**前置依赖：** S12；U3 批准。**允许修改：** `DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`、`DESKTOP_PET_ENGINEERING_SCOPE.md`、`DESKTOP_PET_RISK_REGISTER.md`；历史文档仅标历史/过时；U4 可选 `pet_visual.dart:7` 注释。**禁止修改：** 代码逻辑/测试/冻结模块（除 U4）。**实施步骤：** 更新 E3 设计（onClipDone 三键保留 + requestClip/settle/status **五字段**/Provisional+Reconciliation/生命周期/时钟/并发 serial/Provider 所有权/Companion A/异常 fallback 语义/真实状态）；更新 SCOPE 任务/文件/验收；更新 RISK（R04/R31/历史描述/新风险 R61–R68/阻塞性标注）；记录实际命令/测试数/设备证据/未执行项。**必须新增/更新测试：** 无；复跑 analyze/test 编译回归 + `git diff --check`。**测试命令：** `flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets` + `flutter test test/pets`。**通过条件：** 文档/代码/协议/风险一致；无过度声明。**失败处理：** 修正文档。**回滚：** revert 文档提交。**提交边界：** `docs(pets): 阶段4 S13 同步 Rev.4.1 协议/风险/历史说明与验收状态`。

### S14 — 最终提交与交付验收

- **目标：** 核对提交链/证据/工作区/最终报告；结项。**前置依赖：** S1–S13。**允许修改：** 无生产/测试/文档；外部交付报告/证据包。**禁止修改：** 仓库；不得 push/merge/release。**实施步骤：** 核对每阶段独立提交 SHA/diff stat/父链；收集测试日志/XML/analyze/设备录屏/logcat；核对验收标准；输出四部分报告（做了什么/结果/遗留/下一步）；确认未推送。**必须新增/更新测试：** 无；核对 §12.4 证据。**测试命令：** 复核日志与 `git status --porcelain` 空。**通过条件：** 全部硬验收满足或未满足项明确标注不宣称通过；工作区 clean；提交历史清晰。**失败处理：** 保持真实状态（有条件通过/未通过）。**回滚：** 不适用。**提交边界：** 无新提交。

---

## 11. 文件级修改清单（Rev.4.1）

### 11.1 新增文件

| 文件 | 阶段 | 说明 |
|---|---|---|
| `app/lib/pets/clip_identity.dart` | S3 | `ClipIdentity`、`ClipTokenSequence`（溢出 fail-closed） |
| `app/lib/pets/run_generation.dart` | S3 | `RunInstanceKey`、`RunGenerationAuthority`、`runGenerationAuthorityProvider`（**零 watch**） |
| `app/lib/pets/clip_done.dart` / `clip_protocol.dart` | S4 | 三类消息严格解析/模型/错误码 |
| `app/lib/pets/overlay_clip_runtime.dart` | S5/S9 | `OverlayClipRuntime`、Provider（零 watch）、RequestOp/serial、Provisional/Active/Reconciliation、启动确认、budget/health/status/overflow |
| `app/lib/pets/overlay_clip_binding.dart` | S5 | `overlayClipBindingProvider`（`ref.read` 初始同步 + `ref.listen<PetState/PetSignals/currentPetPackProvider>`） |
| `app/test/pets/overlay/clip_identity_test.dart` | S3 | 身份/溢出/原值边界 |
| `app/test/pets/overlay/run_generation_test.dart` | S3 | key 稳定性/快照/缺失/饱和/Provider 身份稳定 |
| `app/test/pets/overlay/clip_done_test.dart` | S4 | 解析/P01–P28 Dart 侧 |
| `app/test/pets/overlay/overlay_clip_runtime_test.dart` | S5/S9 | 状态机/并发/启动确认/Reconciliation/预算/生命周期 |
| `app/test/pets/overlay/clip_provider_lifecycle_test.dart` | S5 | Provider 场景矩阵/identity 稳定/订阅唯一/dispose 次序/迟到回调 |
| `app/test/pets/overlay/clip_protocol_integration_test.dart` | S10 | fake Native 全链路 + T49–T56 |
| `app/android/.../pet/ClipRequestBroker.kt` | S6 | 纯 Kotlin broker（相位/超时/异常回复/fallback/MAX） |
| `app/android/.../pet/ClipStatusPolicy.kt` | S8 | 纯 Kotlin 五字段派生 + 单调版本/epoch/饱和计数器 |
| `app/android/.../pet/ClipRequestBrokerTest.kt` | S6 | broker JVM / P01–P28 Native 侧 |
| `app/android/.../pet/ClipStatusPolicyTest.kt` | S8 | 五字段真值表/同源/溢出 JVM |
| `app/android/app/src/androidTest/.../pet/ClipProtocolInstrumentationTest.kt` | S10 | 双 Engine/Channel（现有 android.test 风格；无新依赖；无设备标注未执行） |
| `app/test/fixtures/pet_clip_protocol_samples.json`（可选共享） | S4/S6 | P01–P28 双端样本镜像 |

### 11.2 修改文件（需批准）

| 文件 | 阶段 | 修改内容 | 解冻 |
|---|---|---|---|
| `app/lib/pets/overlay_channel.dart` | S4/S8 | `clipDoneEvents`、`requestClip`（handler null→`{accept:false}`）/`onClipRequestSettled` 分发、`PetOverlayStatus` **五字段**/`hasClipStatusFields`；既有方法不变 | U2 |
| `app/lib/pets/pet_overlay_bridge.dart` | S5 | widget `ref.watch(overlayClipBindingProvider)`；push/voiceFallback 不变 | U2 |
| `app/android/.../pet/FrameClock.kt` | S6/S8 | **仅只读 getter**（`tokenizedClipToken`、`hasTokenizedOneShot`）；不改任何时序/guard | U1 |
| `app/android/.../pet/ClipFrameCoordinator.kt` | S8 | `Host.onClipCleared()` 默认空实现；pending abandon 调用；不改 pending/base 逻辑 | U1 |
| `app/android/.../pet/PetOverlay.kt` | S6/S7/S8 | `onPoke` broker、`playReaction`、broker reset/clean、`windowEpoch`、**五字段 status 与同一快照/版本/发布触发**、onClipCleared、Companion 接管终止（startCompanion endReaction/clips.reset/broker.reset）、诊断 | U1 |
| `app/android/.../pet/PetOverlayPlugin.kt` | S6/S7 | Listener `requestClip`/异常结果映射/settle 发送、detach 清理；顺序保持 | U1 |
| `app/android/.../pet/ClipEventForwarder.kt`、`ClipChannelSender.kt` | S6 | `ClipChannelOutcome` 更名、注释修正、支持 settle 发送；onClipDone 三键不变 | U1 |
| `app/test/pets/overlay/fake_overlay_native.dart` | S4/S8/S10 | emitClipDone/emitRequestClip/reply/emitSettle/status 五字段/错误注入 helper | U2 测试 |
| `app/test/pets/overlay/overlay_channel_test.dart`、`ClipChannelSenderTest.kt`、`ClipEventForwarderTest.kt` | S4/S6/S8 | 协议/更名/settle/五字段/冲突测试 | U2/U1 |
| `docs/pets/...` 三份主文档 + 历史文档标注 | S13 | Rev.4.1 协议/五字段/Companion/并发/风险 | U3 |
| `app/lib/pets/pet_visual.dart:7`（可选） | S13 | 单行注释 | U4 |

### 11.3 禁止修改

`app/lib/pets/pet_state.dart`、`pet_mood.dart`、`pet_signals.dart`、`pet_library.dart`、`pet_archive.dart`、`pet_pack_validator.dart`、`pet_pack.dart`、`app/lib/ui/pets/pet_stage.dart`、`app/android/.../PetSprites.kt`、`PetView.kt`、`PetState.kt`、`PetMood.kt`、`PetSignals.kt`、`OverlayMachine` 状态转移、`PetPush`/`OverlayPolicy` 状态语义、`CompanionFloatView.kt`/`CompanionFloatPolicy.kt`（除非单独批准，当前设计无需修改）、`AndroidManifest`、Overlay Service 生命周期、`.github/**`、`main`、`ui-chuan-shui`、Phase 0/1、`pubspec.yaml`/Gradle 测试依赖。禁止新增 `reactionToken`、第二 MethodChannel、TIMEOUT Channel 事件、`presentationRevision`、P1–P7 cherry-pick。

---

## 12. 测试矩阵与验收方法（B7；统一 T01–T56）

### 12.1 测试层级与证明能力（不得互替）

| 层 | 工具/位置 | 能证明 | 不能证明 |
|---|---|---|---|
| Kotlin JVM | `app/android/app/src/test/kotlin/.../pet/`（基线 26 类 283） | FrameClock/Coordinator/Broker/StatusPolicy/Forwarder/Sender 纯逻辑、协议样本、状态机 | Android Looper/Choreographer/WindowManager/WebView Companion 真实切换/真实 Engine attach/触摸 |
| Dart 单元 | `app/test/pets/overlay/clip_*_test.dart`、`run_generation_test.dart`、`clip_provider_lifecycle_test.dart` | 解析/身份/Authority/Runtime 状态机/并发 serial/Reconciliation/预算（fake clock）/Provider 生命周期 | 真实 MethodChannel 平台编解码/Engine 生命周期/设备 UI |
| Dart MethodChannel fake | `overlay_channel_test.dart` + fake native（`TestDefaultBinaryMessengerBinding`） | handler 注册/分发、success/error/notImplemented envelope、乱序/重复/并发注入、handler null 行为 | 真实双 Engine/真实 Native producer/真实 Companion/设备 UI |
| Android instrumentation | `androidTest`（现有 `android.test` 风格，无新依赖） | 真实 Android 组件/双 Engine attach-detach/plugin producer 门控/WebView Companion 生命周期（设备/模拟器上） | 真实悬浮窗视觉/手势体验/系统动画设置全覆盖/长时间功耗 |
| 真实设备 | 手动+adb logcat/录屏 | 真实触摸/窗口/Choreographer/PAUSED/still/reload/权限/Companion/延迟 | CI 可重复性（需人工证据） |
| 既有 Dart 442 / Kotlin 283 | 回归基线 | 旧行为不回归 | 不是 Stage4 证据 |

**Fake BinaryMessenger/JVM 测试不得冒充真实双 Engine/Companion/设备验收；`SUCCESS_ENVELOPE` 不代表消费或 UI。** 无 CI 修改（冻结）；本环境 `adb devices` 空。

### 12.2 测试矩阵（T01–T56；T49–T56 为 Rev.4.1 新增）

| ID | 验证目标 | 前置条件与输入/时序 | Native 预期 | Dart Runtime 预期 | 关键断言/诊断 | 层级 | 阶段 | 本测试不能证明 |
|---|---|---|---|---|---|---|---|---|
| T01 | 单次 Tap 自然结束 | overlay SHOWN、pack 载入、status 五字段可用、runtime ready | tap→requestClip→grant→started→播放末帧确认→status activeToken null/clock false | Provisional→Active(confirmed)→自然 onClipDone 匹配→清 active/timers；PetState 不变 | requestClip 1、grant 合法、onClipDone `{t,g,natural}` 恰 1 次、无重复 | JVM+Dart fake+Device | S5/S6/S8/S9 | 真实触摸/真实 Choreographer 呈现 |
| T02 | 快速连续点击（tap 替换 tap） | T01 基础；50–100ms 两次 tap | tap2 requestId 新；旧 grant 被忽略/新 reaction 覆盖旧（0 cancelled）；tap2 播完 natural | tap2 入口同步清旧 active/provisional/timers；旧 op stale；仅新 active；旧事件 token 不匹配忽略 | cancelled=0；requests=2；仅 tap2 natural 1 次；旧 timer 无残留 | Dart fake+JVM+Device | S5/S6/S10 | 极低端机主线程调度/延迟 |
| T03 | 多次 reaction 替换（tap→tap→drag） | active t1；随后 tap2/drag | 每次合法新请求清旧；drag 不 requestClip；drag 打断当前 tap 仅 1 cancelled | 旧 active 失效；drag 无 active/预算 | requestId/token 日志；旧事件不匹配；无重复 | Dart fake+JVM+Device | S5/S6/S7 | 复杂手势组合全覆盖 |
| T04 | Drag loop | SHOWN 无 active；onDragStart | 无 requestClip/settle/onClipDone；drag tokenless loop；status activeToken null/clock false | NoGrant；无预算/timer | requestClip 0、事件 0、NoGrant | JVM+Dart fake+Device | S6/S7 | 真实拖拽手感/窗口跟随 |
| T05 | Drag 正常结束 | drag active tokenless；onDragEnd | endReaction 返回 null；无事件 | NoGrant；无残留 timer | onClipDone 0、cancelled 0 | JVM+Device | S7 | 真实手势结束速度/吸附动画 |
| T06 | Drag 中途取消/打断 tap | tap tokenized active；onDragStart→onDragCancel | tap cancelled 恰 1 次；drag 自身 0；cancel 0 | 清 tap active；drag 无 active | cancelled 计数=1；无重复 | JVM+Dart fake+Device | S6/S7 | 真机 WindowManager 触摸取消链（需 S11） |
| T07 | 旧事件晚于新事件 | 新 active t2/g2；旧 t1/g1 迟到 natural/cancelled | 无（测试注入） | 解析合法但匹配失败丢弃；新 active/timer 不变 | 平台 success；active 仍 t2；清理次数 0 | Dart | S5/S9 | 真实跨进程消息延迟分布 |
| T08 | 重复结束事件 | active t1，natural 先到；同事件再发 | 无 | 第 1 次清 active；第 2 次无状态幂等 no-op；均 success | 清理恰 1 次；无异常 | Dart | S5 | Native 不会重复发送之外的平台重放 |
| T09 | generation 变化 | authority 观察 run1(gen=2)→新 run2(gen=3) | grant gen=3 | 旧 gen=2 事件被拒；新 active gen=3 | grant runGeneration=3；旧事件 dropped | Dart 单测+Device | S3/S5 | 上游真实新 run 识别（R04） |
| T10 | 无间隙重试（R04） | 同会话 running 无 false→true 边；since 不变 | 可发多个 request 新 token | generation 不增；新 tap 新 token；旧事件由 token 过滤 | gen 不变；token 唯一；文档保留限制 | Dart | S3 | 无法证明新执行实例（R04 限制） |
| T11 | 快照重建稳定性 | host 重连/`listSessions`：已知 running 用 `was[id]`；新记录用 updatedAt | 无 | 已记录 since 不变→key/gen 不变；新记录/updatedAt 不同→保守 gen++；相同不变 | key/gen 断言；旧事件正确拒绝 | Dart | S3 | 上游 attemptId 语义 |
| T12 | still 冻结与恢复 | active t1；status activeToken=t1, clock=false(still) | still 不推进 elapsed | 暂停期推进 1h 不 expireLocally；恢复 true 按 remaining 继续；natural 可接受 | remaining 不变；无 Channel 出站；恢复后正常到期 | Dart fake+Device | S8/S9 | 系统 animator 切换真实时序 |
| T13 | reduceMotion | `reduceMotion=true` | animationsOn=false；clipClockRunning=false | 预算暂停不提前清；恢复继续 | status clock=false；remaining 保持 | Dart fake+Device | S8/S9 | 无障碍设置全厂商差异 |
| T14 | 系统动画关闭 | `ValueAnimator.areAnimatorsEnabled=false`（adb scale 0） | still 首帧/冻结；clipClockRunning=false | 预算暂停 | adb 设置/日志；无提前清 | JVM+Device | S8/S9 | JVM 模拟真实系统属性 |
| T15 | HIDDEN/PAUSED/SHOWN | active t1；三态切换 | HIDDEN removeWindows 无 CANCELLED，windowEpoch↑/activeToken null/windowAttached false；PAUSED 保留 token clock false；SHOWN 恢复 | 仅 HIDDEN 清；PAUSED 保持暂停 | 状态断言；无事件 HIDDEN | JVM+Dart fake+Device | S8/S9 | 息屏/亮屏真实系统延迟 |
| T16 | Engine detach 双 Engine | 旧 engine attached active t1 | detach：handler null→forwarder null→detachProducer→broker.reset+removeWindows 丢 clip 无事件；旧 producer 不可发 | 容器销毁/runtime dispose 无回写；新 engine 新 token/listener | 旧事件不达新 engine；新正常 | Instrumentation/JVM | S10/S7 | 无设备时仅 JVM/fake 模拟 |
| T17 | Window 销毁重建 | active t1/窗口；权限撤销/恢复、包重载、remove/attach | removeWindows 丢 ClipEnd/clips.reset/windowEpoch++；无事件 | 经 epoch/token/windowAttached 清旧；新窗口新 token | epoch 变化；无旧 token 复用 | JVM+Device | S7/S8 | 各厂商 WindowManager 行为 |
| T18 | Channel handler 未注册 | 新 Dart 未 listen/handler null | requestClip 无 handler→notImplemented→tokenless；onClipDone→NOT_IMPLEMENTED | 无 active/无异常 | notImplemented 结果；不崩溃 | Dart fake+JVM | S4/S6 | 真实 Engine teardown 路径 |
| T19 | Dart 返回异常 | handler 抛异常 | requestClip error→fallback；onClipDone error→ERROR_ENVELOPE 诊断不重试 | 请求异常清 op NoGrant；onClipDone malformed 不改状态 | error envelope；retry=0 | Dart fake+JVM | S4/S5/S6 | 原生平台线程异常传播细节 |
| T20 | Native 发送失败 | channel 不可用/抛异常 | Outcome.ERROR_ENVELOPE/诊断；不重播/不二次 NATURAL | 靠 status/Reconcile/budget 清理 | 发送次数；无重复；无崩溃 | JVM+Dart fake | S6/S9 | 真实 Binder/引擎崩溃 |
| T21 | Widget/Bridge 卸载与重建 | root runtime/binding 存在，active/provisional | 无 | runtime/authority **不 dispose/不重建**；subscriptions 唯一；重新挂载复用；状态保留 | identity hashCode 相同；handler/stream 订阅数 1；无 timer 重装 | Dart ProviderContainer/widget | S5 | 真实路由切换动画期间行为 |
| T22 | ProviderContainer dispose | root runtime + timers/subscriptions + provisional/active/reconcile | 无 | 完整 dispose：cancel timers/订阅、清状态、注销 request handler、Disposed；迟到回调零写入；新 Container 新 runtime gen=1/token 新前缀 | fake timer 队列空；late callback no-op；新实例不同 | Dart | S5 | 真实 Engine isolate 销毁 |
| T23 | 资源切换/删除/重新加载 | active t1，pack A | 切 pack B/删除/reloadPack：removeWindows/epoch++ 丢 clip 无事件 | binding pack listener→clear + pack epoch；旧事件拒；新请求新 token/预算 | 无旧 active 残留；epoch 变化 | Dart+JVM+Device | S5/S7/S8 | 导入大 pack/磁盘 IO 时序 |
| T24 | 旧版本兼容 | 新 N+旧 D；旧 N+新 D；旧包 | 新 N+旧 D：null/notImpl→tokenless；旧 N 不调用 requestClip/无新字段 | 新 D+旧 N：hasClipStatusFields=false，拒绝 grant/无 active；旧包旧时序 | 无崩/无假 SENT/旧测试全绿 | Dart fake+JVM+Device | S4/S6/S10 | 商店灰度混合版本全部组合 |
| T25 | requestClip 超时/迟到 reply | 新 Native，Dart 挂起>150ms | 150ms 后 fallback settle+tokenless；迟到 grant 忽略不启动 | Provisional→fallback 或 TTL→Reconcile；无 Active | broker 播放 1 次 tokenless；tokenized 0 | JVM fake clock+Dart fake | S6/S9 | 设备主线程卡顿分布 |
| T26 | 重复/非法 grant | Dart 返回空白 token/gen 0/负/非整数/多键/重复回调 | 首回调 invalid→finishFallback；重复回调同 id 忽略；不二次启动 | 无 Active；Provisional 清/Reconcile | playReaction tokenized 0；settle fallback 1 | JVM | S6 | 平台编解码真实往返（另 T19） |
| T27 | 长暂停/status 静默/显式失败 | active；PAUSED 超长或 status 无变化；另模拟查询失败 | 静默无事件仍健康 | 推进 1h 静默不清；长暂停不耗预算；显式查询失败≥10s grace 才清（无 Channel）；provisional 独立 TTL→Reconcile | timer 队列；无提前清；grace 后清 | Dart fake | S9 | 系统 Doze/后台挂起真实行为 |
| T28 | 未知方法/actions 隔离 | actions 已注册 | 无 | onClipDone/requestClip/onClipRequestSettled 不进 `PetOverlayActions.handle`（计数 0）；既有 status/actions 不变 | actions 调用 0 | Dart Channel | S4 | 其它插件方法全覆盖 |
| T29 | 双 Engine producer 门控 | Engine A attach→B attach | A `ownsProducer=false`/forwarder null 不发送；B 正常 requestClip/onClipDone；旧回调不能污染 B | A runtime disposed 忽略；B runtime 只接受 B requestId/token/statusVersion/epoch | A 发送 0；B 正常；无旧污染 | Instrumentation/JVM+Device | S10 | 真机双 Engine 并发时序 |
| T30 | 请求期间窗口失效 | Pending 未回复；removeWindows/权限撤销后 Dart 回复 | broker.reset 已清；迟到 grant 忽略不播不回退 | Provisional TTL→Reconcile（查询 windowEpoch/windowAttached 退出）；无 Active | 无新 reaction/事件/active | JVM+Dart fake | S6/S7/S9 | 权限对话框系统时序 |
| T31 | 真实设备综合验收 | 完整 APK/设备/权限 | S11 清单（含 Companion 进入退出） | 设备 logcat 无重复/错配/幽灵；暂停/reload/权限/延迟/Companion 记录 | 设备项全有录屏/logcat | Device | S11 | CI 可重复性 |
| T32 | 包/测试/CI/冻结完整性 | 所有提交 | — | — | 冻结 diff 仅批准文件；无新依赖/CI 改动；命令全绿；clean/独立提交 | 命令输出归档 | S1/S12/S14 | 运行时功能正确性 |
| T33 | 请求超时无幽灵 active | Dart 已回 grant（Provisional），Native 150ms 先超时 fallback；settle 可能丢失 | 超时发/不发 fallback；不启动 tokenized | Native settle fallback→清 provisional；丢失→TTL→Recon→查询确认退出；**无 Active/预算** | NoGrant；无 budget timer；无 TIMEOUT Channel | Dart fake+JVM | S5/S6/S9 | 真实通道乱序概率 |
| T34 | 迟到 grant 不启动 Native | Native 已超时/fallback/RESOLVED | requestId 不匹配/相位非 Pending→完全忽略；不 playReaction tokenized、不 settle | 无 active | Native 播放仅 tokenless 1 次；tokenized 0 | JVM fake clock | S6 | 真实 Binder 延迟 |
| T35 | 重复 grant 不重复启动 | 同 id 已 started/RESOLVED | 再次投递相同 grant 忽略；无二次 play/settle | 无变化 | 播放/事件仅一次 | JVM broker 计数 | S6 | 平台重复回调 |
| T36 | requestId 被替换后旧回复无效 | req1 Pending→新 tap req2 Pending | req1 迟到回调忽略；不影响 req2 | Dart req1 op stale 返回 false；req2 正常 | req2 grant/fallback 正常；旧播放 0 | JVM+Dart fake | S5/S6 | 高并发多 tap 压力 |
| T37 | one-shot 正常 clockRunning=true | SHOWN，tap tokenized 播放中，非 still/dimmed/companion，ticket/窗口有效 | status activeClipToken=t；clipClockRunning=true；五字段可解析 | derived clock=true；启动确认后预算运行 | 真值表断言；budget 消耗；natural 正常 | JVM+Dart fake+Device | S8/S9 | 低端机帧时序稳定性 |
| T38 | drag loop 不消耗 clip budget | 旧 tap 被 drag 打断后 drag tokenless loop | status activeToken null；clock=false；companion=false | NoGrant；无 active/timer | clock=false；预算 0；drag 无事件 | JVM+Dart fake+Device | S8/S9 | 真实拖拽期间 tick 频率 |
| T39 | 初始 status 未到达立即 tap | runtime 刚挂载 latestStatus=null；Native tap | 等待 grant/150ms fallback；无 status 字段时 fallback | handler ensureStatus(80ms)：成功→Provisional/grant；失败/超时→`{accept:false}` NoGrant；无幽灵 | 查询次数；结果分支；无残留 timer | Dart fake | S5 | 真机冷启动查询延迟 |
| T40 | status 查询与事件乱序 | 初始查询 in-flight；Native 先推 V2 | — | V1≤V2 丢弃；V3 应用；同 derived clock 不重置 running/remaining | 版本只进不退；预算不重算 | Dart fake | S5/S8/S9 | 平台消息真实顺序 |
| T41 | status 静默但 Channel 正常 | active，clock=false 长时无事件；健康查询成功同版本 | 无 | 不清理；不判失联；失败计数 0 | Active 保持 paused；无 timer 误发 | Dart fake | S9 | 系统长时间省电模式 |
| T42 | 同 packId reloadPack 清理旧 clip | active t1，pack A；reloadPack(A) | 新 loaded→removeWindows(epoch++)→evaluate；发布新 epoch/activeToken null；无 onClipDone | 见新版本 epoch 变化或 pack listener→清 old active；小请求新 token | epoch 递增；NoGrant；旧事件拒 | JVM+Dart fake+Device | S7/S8 | 真实文件替换/解码耗时 |
| T43 | Bridge 卸载但 root Runtime 存活 | runtime/binding 已创建（Container） | — | 卸载 PetOverlayBridge/相关 Widget：runtime/binding 不 dispose；订阅/timers/state/authority/token seq 保留；重新挂载不重复初始化 | identity 相同；listener 唯一；状态连续 | Dart widget/ProviderContainer | S5 | 多页面组合真实路由栈 |
| T44 | ProviderContainer 销毁完整 dispose | runtime 有 provisional/active/reconcile/timers/subscriptions | — | cancel 所有 timer/subscription；清状态；注销 handler；Disposed 后旧回调 no-op | fake timer 空；新 Container gen=1/token 新前缀 | Dart | S5 | 真实引擎销毁竞态 |
| T45 | Engine detach 旧 Runtime/旧 producer 不污染新 Engine | Engine A active/provisional；A detach；B attach | A forwarder null/owns false；B 新 listener/token | A runtime disposed 忽略迟到 settle/onClipDone/status；B runtime 只接受新 requestId/token/statusVersion/epoch | B 正常；A 无状态变更 | 双 Engine instrumentation+Dart fake | S10/S5 | 无设备时仅模拟 |
| T46 | generation 饱和拒绝新 grant | authority 注入接近/达到 Long.MAX 并触发新 key | 收到 `{accept:false}`/fallback tokenless | authority.saturated=true；不签新 token/gen；诊断 clip_generation_saturated；已有 active 可结束 | NoGrant/无回绕；fallback | Dart+JVM | S3/S5 | 极端生命周期真实触发 |
| T47 | token sequence 溢出拒绝新 token | 注入 seq=Long.MAX 或 runtimeInstance 饱和 | 收到 false/fallback tokenless | tryNext()==null→reject；诊断 clip_token_saturated；不重用/不环绕 | NoGrant；无重用 | Dart+JVM | S3/S5 | 同上 |
| T48 | Tap 替换/Drag 取消精确计数 | tap1 active；分别 tap2 替换/drag 打断/drag end/drag cancel/removeWindows | tap 替换 cancelled 0、新 natural 1；drag 打断 cancelled 1、drag 自身 0；drag end/cancel 0；removeWindows 0 | 每路径 active 正确清/换；无重复/错配 | 事件计数精确；无重复/旧 active | JVM 事件计数+Dart fake+Device | S6/S7 | 真机手势系统取消原因 |
| **T49** | **Dart 并发 requestClip 逆序完成** | 用可控 status future：requestClip(1) 进入 await 后 requestClip(2) 到达；分别让两 continuation 任意顺序完成（含 op1 先恢复） | 无（Dart handler 侧；可配合 fake Native 记录回复） | serial=2；只有 request2 可建 Provisional/回 grant；request1 恢复后检查 stale→`{accept:false}` 零写入；无旧 provisional/timer；lastSeen=2；op2 状态完整 | op1 不创建/不清 op2；回复 grant 仅 id2；timer 仅 1 个；fake status 查询复用不重复发起 | Dart unit + MethodChannel fake | S5/S10 | 真实平台线程调度/多 isolate（架构单 isolate） |
| **T50** | **settle(started) 后启动确认与恢复** | Active(unconfirmed, baseline V)；两条子路径：(a) status 事件丢失，后续显式查询返回新版本 token 不匹配；(b) 查询返回新版本 token 匹配；另 (c) 全无消息至 3s | (a) Native 已不持有该 token（finished/cleared）；(b) Native 持有 token 播放；(c) Native 可能已播放但通道全断 | (a) suspect→立即查询→查询仍不匹配→清 Active（native_clip_not_started），无预算/无 Channel；(b) 确认 true→按 clock 运行预算/暂停；(c) +1s 查询、500ms 重试、+3s 清（clip_start_unconfirmed）；onClipDone 匹配可直接清；期间不耗预算 | Active 不无限悬挂；查询次数上限；3s 清除；无 ghost；clock 仅在 confirm 后启动；无 TIMEOUT Channel | Dart fake clock + MethodChannel fake | S5/S9 | 真实通道丢包概率/设备延迟 |
| **T51** | **Companion 进入/退出 token 一致性** | active t1（或 Provisional）与 Native SHOWN；触发 Companion 接管；随后退出；再次 tap；覆盖接管时 Pending 请求 | 接管：broker.reset(companion) settle fallback 不播 tokenless；endReaction 丢弃；clips.reset；status v↑ activeToken=null、clock=false、companionRendering=true、windowEpoch 不变；退出：companionRendering=false，不恢复旧 clip；tap 走 companionView 不 requestClip，退出后 tap 新 requestId/token | 收 companion status→清 Provisional/Active/Reconcile+timers（companion_takeover），无 Channel；status 丢失时由 TTL/Reconcile/启动确认/预算兜底清；退出无旧 active；新 tap 新 token | 五字段真值表；取消/onClipDone 计数 0；旧 clip 不恢复；statusVersion 增；companionRendering 参与版本；无幽灵 | JVM StatusPolicy/Coordinator + Dart fake + Device(WebView 生命周期) | S7/S8/S11 | JVM 不能证明 WebView 真实接管时序；需 S11 设备证据 |
| **T52** | **同 statusVersion 不同内容拒收** | 已接受 status(V, 内容A)；再注入同 V 内容B（如 activeClipToken/companion/windowAttached 不同） | 正常 Native 不应产生；测试注入异常 | 拒绝覆盖：保持内容A/baseline/状态；诊断 status_version_conflict；计入显式查询失败；后续更高版本可正常应用；不崩溃 | 状态不变；冲突计数+1；高版本恢复 | Dart unit/MethodChannel fake | S5/S8/S9 | 真实 Native 版本递增实现正确性（另 Kotlin 测试） |
| **T53** | **非法 requestClip 与 Native fallback 旧状态一致性** | 旧 active t1 存在；注入 P03–P06/P09 malformed requestClip（或 Native handler error） | broker 收 error envelope→finishFallback：settle fallback+tokenless 覆盖旧 t1 reaction（0 cancelled）；status v↑ activeToken null | handler 入口先同步清 t1/op/timers（lastSeen 不变）再抛 invalid_clip_request；NoGrant；旧 t1 onClipDone 迟到无匹配忽略；无幽灵/TIMER | 旧 active 已清；tokenized 新启动 0；tokenless 播放 1；cancelled 0；无新 active | Dart fake+JVM+Dart integration | S5/S6/S10 | 真机请求序列异常触发概率（协议 bug） |
| **T54** | **Provider 身份稳定与观察** | ProviderContainer；创建 runtime/authority/binding；依次更新 PetState/PetSignals/target/pack；rebuild Widget；卸载 Bridge；recreate Widget；最后 dispose Container | 无关（纯 Dart 生命周期） | PetState/PetSignals/target/pack 更新与 Bridge 卸载/Widget rebuild 均不重建/不 dispose runtime/authority（identical 相同）；binding listener 只安装一次并更新 authority.observe；pack listener 调 onPackChanged；Container dispose 时 runtime 完整清理、binding listeners 移除、authority 丢弃；dispose 后迟到异步回调不写状态 | identity/hash 相同；订阅数 1；authority 值随 key 变；runtime 状态不因 PetState 重建丢失；dispose 后 no-op | Dart ProviderContainer/widget | S3/S5 | 真实 Flutter 页面栈极端重组/OS 页面恢复 |
| **T55** | **statusVersion/windowEpoch/requestId 溢出 fail-closed** | 注入计数器接近/达到 Long.MAX；Native 侧 requestId MAX；status/epoch MAX；Dart 侧解析 | broker 到 MAX 不再分配/发请求，直接 tokenless 一次诊断 exhausted；statusVersion/windowEpoch 到 MAX 不递增不环绕；内容冻结、拒绝新 requestClip；诊断 saturated | 收到 version/epoch MAX→清状态/timers、不再 grant、进入饱和只读；后续请求返回 false；不抛未捕获异常；不环绕/不重用 | 无 0/负数回绕；无新 tokenized；tokenless 仍可用；诊断存在 | Kotlin JVM + Dart unit | S3/S5/S8/S9/S10 | 极端计数真实达到（注入模拟） |
| **T56** | **双消息丢失 TTL→Reconciliation** | Provisional 已发 grant；Native 实际已启动 t（或未启动）；settle started+status 事件均丢失；推进 fake clock 过 600ms；分路径：(a) 500ms 查询见 t 匹配；(b) 查询见更新版本无 t；(c) onClipDone 先到；(d) 2s 内查询均失败/无新版本 | (a) Native 持有 t 播放；(b) Native 已清理/未启动；(c) Native 已自然结束；(d) 通道失效/无状态 | 600ms 后进 Reconciliation（非 Active、无 budget timer、不阻塞）；(a) 转正 Active remaining=budgetMs 从确认起算、诊断 adopted、按 clock 运行/暂停；(b) 退出 absent；(c) 退出 reconcile_done；(d) 2000ms 退出 expired；新请求/malformed 同步清；无幽灵 Active；timer 唯一 | 查询次数 ≤4；无 budget timer 在 Reconcile；状态转换/诊断；退出后 onClipDone no-op；不无限保留 | Dart fake clock + MethodChannel fake | S5/S9/S10 | 真实双消息丢失概率与长时通道中断行为 |

### 12.4 测试命令

```bash
# Kotlin pet（基线 26 类 283 tests；S6/S8 起含新增）
cd /workspace/repo/app/android && ./gradlew testX64DebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.pet.*"

# Dart pet 全量（基线 442；S3 起含新增）
cd /workspace/repo/app && DSH_TEST_FONT_DIR=/usr/share/fonts/opentype/noto flutter test test/pets

# analyze（CI 同款门禁范围）
cd /workspace/repo/app && flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets

# 定向示例
cd /workspace/repo/app && flutter test test/pets/overlay/clip_identity_test.dart test/pets/overlay/run_generation_test.dart
cd /workspace/repo/app && flutter test test/pets/overlay/clip_done_test.dart test/pets/overlay/overlay_channel_test.dart
cd /workspace/repo/app && flutter test test/pets/overlay/overlay_clip_runtime_test.dart test/pets/overlay/clip_provider_lifecycle_test.dart

# Android instrumentation（有设备时；任务名以实际 tasks 为准；无设备必须记录未执行）
cd /workspace/repo/app/android && ./gradlew connectedX64DebugAndroidTest

# 设备日志/录屏
adb logcat -s DshPet
adb shell screenrecord /sdcard/pet_stage4.mp4
```

### 12.5 门禁速查（与 §14 一致）

| 门禁 | 通过条件 | 阻塞 |
|---|---|---|
| G0 基线 | S1 与 §1 一致 | 全部 |
| G1 Rev.4.1 审批 + 解冻 | 人工/ChatGPT 批准 Rev.4.1 与 U1/U2/U3；确认 P0-A..P0-E/P1-A 及专项 12 项关闭；六项硬条件（并发竞态、Provider 稳定、Companion A、启动确认/双消息、非法 fallback、T49–T56）满足 | S3–S14 |
| G2 Dart 身份/协议/Runtime/Provider | S3–S5 全测通过；T21/T22/T33–T36/T39/T43/T44/T46/T47/T49/T52/T53/T54/T55 Dart 通过；无幽灵/旧 op 零写入；442 回归；零 watch/identity 证据 | S6 |
| G3 Native 入口/生命周期/Companion | S6–S7 Kotlin 283+新增；T25/T26/T34–T36/T42/T48/T51/T53 JVM 通过；tokenless 回归；Companion 接管终止 | S8 |
| G4 五字段时钟/启动确认/预算/Reconcile | S8–S9 真值表/T12–T15/T27/T37/T38/T40/T41/T50/T52/T55/T56 通过；one-shot=true、drag=false、Companion 清；启动确认 3s 上限；Reconcile 有界；无 600ms；无 Channel 出站；无泄漏 | S10 |
| G5 跨端 | S10 P01–P28 双端样本、T01–T56 适用项、双 Engine instrumentation（有设备则跑，无设备编译并标注未执行） | S11 |
| G6 真机 | S11 设备矩阵全部有 logcat/录屏/延迟记录；同 packId reload、暂停/still、权限、窗口重建、快速点击、drag、Companion 进入退出、双 Engine（若可）通过 | S12–S14 |
| G7 回归/文档/交付 | S12 全量回归+冻结 diff 仅批准文件+clean；S13 文档/协议/风险一致（含 Rev.4.1 已取代表述修正）；S14 提交链完整/独立/证据齐全 | 结项 |
| G8 状态口径 | 仅 G0–G7 全满足可称「E3 Dart 阶段 4 通过」；否则保持挂起/有条件/未通过；E3 全链路仅在 X9–X12+设备证据齐全后可称闭环 | 结项 |

---

## 13. 风险登记表（长期 + 原有风险复核）

> 原有风险 R04（同会话无间隙重试无 attemptId）仍保留：当前由 `clipToken` 兜底，上游 attemptId 属未来立项；R28–R34 原生风险沿用 R6 状态；R31 E3-Dart 未闭环在本方案实施并通过验收前不解除。以下为 Rev.4 修订/新增风险（R35–R60）及 Rev.4.1 补充（R61–R68）。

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
| **R53** | 150ms 超时后 Dart 幽灵 active/并发旧 op 写入 | 高（阻塞，设计已关闭；实现待验证） | grant 慢于 Native 超时/fallback；settle 丢失；并发 requestClip await 交错 | Dart 保留 active/旧 op 覆盖新 provisional/窗口错配 | Provisional 不耗预算；Native 单决策+settle fallback；`requestSerial`+每 await 复核+earlyOutcome；TTL 600ms 转 Reconciliation；status 匹配可 promote；compose stale 返回 false 零写入 | T33–T36/T45/T49/T53；Dart+JVM | 回退 S5/S6；tokenless fallback | S5/S6；双方 |
| **R54** | 初始 status/查询与事件乱序 | 中（已缓解） | 查询 V1 晚于事件 V2；立即 tap 无 status；查询失败 | 旧快照覆盖新状态；误用 clock；错误 grant | `statusVersion` 单调应用；`ensureStatus(80ms)` 授权前检查；查询/事件同源；无 status 拒绝 grant→tokenless | T39/T40/T44；Dart | 回退 S4/S5/S9 | S4/S5/S9；Dart |
| **R55** | 正常 status 静默被误判为 Channel 失联 | 中（已缓解） | 长暂停无 status 事件 | 正常长暂停被误清 active | 静默不清理；仅显式 `status()` 查询失败计入 unhealthy；health interval 30s 成功即清零；失败 grace 10s | T27/T41；Dart+Device | 回退 S9 | S9；Dart |
| **R56** | 同 packId reload 未识别旧 clip 失效 | 中（已缓解） | reloadPack 后窗口立即重建，无 windowAttached=false 事件 | Dart 残留旧 active；旧事件错配 | `removeWindows()` 递增 `windowEpoch` 进 status；`activeClipToken=null`；Dart 见 epoch/token 变化清旧；不依赖 packId | T23/T42；JVM+Dart+Device | 回退 S7 | S7/S8；Native+Dart |
| **R57** | Runtime/Bridge 生命周期误实现 | 中（已缓解） | 开发者把 Bridge 卸载当 dispose，或重复创建 runtime | active 丢失/重复订阅/旧回调进入新 runtime | 单一所有权表 §8.4：root ProviderContainer 拥有；Bridge 仅首读；dispose 只在容器销毁；token runtime 前缀隔离 | T21/T22/T43/T44；Dart | 回退 S5 | S5；Dart |
| **R58** | one-shot/overlay-loop/drag loop 时钟语义回归 | 中（已缓解） | 用 `looping` 误当 `reactionLoops` 或反之 | tap 不扣预算 / drag 误耗预算 / 永久卡死 | 字段定义唯一公式；`FrameClock` 只读 getter 定义 `hasTokenizedOneShot`；Kotlin 真值表测试 + Dart derived clock | T37/T38/T12–T15；JVM+Dart+Device | 回退 S8 | S8；双方 |
| **R59** | requestId/generation/token 溢出 | 低（已缓解） | 极端长生命周期/注入 | 回绕/重用导致旧事件碰撞 | 三者均 fail-closed：requestId 溢出停止 tokenized；generation 饱和拒绝新 grant；token tryNext null 拒绝；不回绕 | T46/T47；Dart+JVM | 回退 S3/S5 | S3/S5；双方 |
| **R60** | Provisional grant 启动后 settle 与 status 均丢失（双消息丢失） | 中（阻塞，设计已关闭；残余风险保留） | 极端通道丢消息：Native 已播放但 settle(started) 与 status 事件均丢失 | 旧设计 TTL 后毫无跟踪；Reconcile 窗口外/通道持续断时 Native 仍可播放至自然结束（无 Ghost、无 Dart Active） | TTL 到期进入有界 Reconciliation（2s/500ms 显式查询）：token 匹配转正 Active、token 不匹配退出、onClipDone 清理、超时退出；不耗预算/不阻塞新请求；诊断 adopted/absent/done/expired；R60 从低改中并保留残差 | T56/T50/T33/T39/T40；Dart+JVM+Device | 回退 S5/S9；保持风险披露 | S5/S9；双方 |
| **R61** | Dart 并发 `requestClip` 旧 op 覆盖新状态/幽灵 Provisional | 高（阻塞，设计已关闭；实现待验证） | 请求1 await ensureStatus/查询期间请求2到达；continuation 逆序恢复 | 旧 op 创建 provisional/覆盖新状态/清理新请求状态/timers 泄漏 | `requestSerial`+`_RequestOp`；每个 await 后与写入前校验 current/disposed；新请求入口同步 supersede；early settle 记录；dispose serial 失效；malformed 先清旧再抛错 | T49/T53/T33/T22/T44；Dart provider/fake timer+MethodChannel | 回退 S5；保持 P0-A 未关闭不得发布 | S5/S10；Dart |
| **R62** | Riverpod 重算导致 Authority/Runtime 重建、订阅/状态丢失 | 高（阻塞，设计已关闭；实现待验证） | Provider 内 watch 动态业务状态或 Bridge 生命周期误实现 | Authority generation 重置/对象身份变化/timers/subscriptions 重复或泄漏/active 丢失 | Authority/Runtime Provider **零动态 watch**（仅 ref.read）；新增 `overlayClipBindingProvider` 用 `ref.listen` 观察 PetState/PetSignals/currentPetPack 并初始同步；Bridge 仅首次读取/保活；Container dispose 唯一清理 | T54/T21/T43/T44/T22；ProviderContainer/widget test | 回退 S3/S5；若误加 watch 必须修正 | S3/S5；Dart |
| **R63** | Companion 接管/退出与 tokenized clip 状态不一致 | 中（阻塞，设计已关闭；设备待验证） | Companion 接管时旧 tokenized reaction 被冻结保留；退出恢复旧 clip；status 条件字段缺失 | Dart 与 Native clip 状态分叉；旧 token 残留/幽灵/退出后意外播放；companionRendering 未参与版本 | **方案 A**：startCompanion 成功创建 renderer 后 broker.reset(companion)+endReaction 丢弃+clips.reset+publishStatus；activeToken=null/clock=false/companionRendering=true；退出不恢复；`companionRendering` 常驻第五字段参与 statusVersion，查询/事件同源；Dart 见 companion=true 清状态 | T51/T42/T15/T37；JVM StatusPolicy+Dart fake+Device(WebView) | 回退 S7/S8（按依赖 S8→S7）；旧 Companion 冻结行为 | S7/S8/S11；Native+Dart+Android |
| **R64** | `settle(started)` 后无法确认 Native 启动导致 Active 无限停留 | 高（阻塞，设计已关闭；实现待验证） | status 事件丢失；后续查询返回更新版本 token 不匹配；旧规则“启动前忽略 token 差异” | Active clock=false 不耗预算、查询成功不触发 unhealthy、永不清除 | Active 携带 startBaselineVersion/startConfirmed/startSuspect；新版本匹配确认；新版本 mismatch 立即显式 status 查询，确认 mismatch 清除；1s 查询/500ms 重试/3s fail-closed（clip_start_unconfirmed）；期间不耗预算；onClipDone 可直接清 | T50/T33/T40/T27；Dart fake clock+status fake | 回退 S5/S9；保持未通过 | S5/S9；Dart |
| **R65** | 非法 `requestClip`/异常回复与 Native fallback 覆盖旧 clip 不一致 | 中（阻塞，设计已关闭；实现待验证） | 旧 active t1 存在时收到结构非法请求或 Dart 返回 error/notImpl/null/非Map/错Map/异常 | Dart 旧 active 保留但 Native tokenless 已覆盖其 reaction → 幽灵 active；或旧状态清理不一致 | 结构非法请求 Dart 同步清旧 op/provisional/active/reconcile+timers（不更新 lastSeen）后抛 invalid_clip_request；stale id 不改状态；Native 所有异常回复统一 finishFallback（settle fallback+tokenless 覆盖旧，0 cancelled）；status activeToken null；P01–P28 双状态样本 | T53/T25/T26/T48/T19/P03–P09/P21；Dart fake+JVM+集成 | 回退 S5/S6；保持旧 active 规则不得发布 | S5/S6；双方 |
| **R66** | 同 statusVersion 异内容/低版本 windowAttached=false 乱序污染 | 中（阻塞，设计已关闭；实现待验证） | 重复/乱序/异常 status：同版本内容不同；低版本旧快照含 windowAttached=false 或 companion=true | 旧快照清掉新 active；错误内容覆盖基线；版本语义失效 | 版本严格排序：低版本直接丢弃不做任何副作用；同版本同内容幂等、异内容=协议违规拒收并计显式失败；windowAttached=false/companion=true 仅在版本接受后生效；五字段由同一构造/当前快照产生，查询与事件同源同版本 | T52/T40/T51/P24；Dart unit/MethodChannel fake+Kotlin StatusPolicy | 回退 S5/S8/S9 | S5/S8/S9；双方 |
| **R67** | statusVersion/windowEpoch/requestId 溢出回绕 | 低（阻塞，设计已关闭；极端触发） | 极端长生命周期/注入到 Long.MAX | 回绕到 0/负数导致版本排序/epoch 清理/请求关联碰撞 | 三者均 fail-closed 不回绕：statusVersion/windowEpoch 到 MAX 饱和冻结内容并禁用新 tokenized（Native 诊断/Dart 清状态只读）；requestId MAX 后 broker 不再发请求直接 tokenless 一次、Dart lastSeen MAX 后一律 false；新增 ClipStatusPolicy 单调计数器测试 | T55/T46/T47/P27/P28；JVM+Dart | 回退 S8/S9；进程重启恢复 | S8/S9；双方 |
| **R68** | pack/animation/duration/reload 与 grant 间竞争 | 低（阻塞，设计已关闭；实现待验证） | reloadPack 同 packId、切包/删除、request 等待期间 pack 变化、duration 不一致 | Native 播放的动画/时长与 Dart 签发身份对应不上；旧 clip 残留；状态与资源不一致 | Dart 请求校验 durationMs 与 pack 一致；binding `ref.listen(currentPetPackProvider)` 清 clip 状态并 `_packGeneration++` 使 in-flight op 失败；Native broker grant 前复验 loadedKey/pack/animation/duration/!companion；reload 完成 removeWindows→windowEpoch++→status 发布；P07/P08/P28/T23/T42/T54 | T23/T42/T54/P07/P08/P21；Dart+JVM+Device | 回退 S5/S6/S7；回到旧 pack 行为并保持未通过 | S5/S6/S7；双方 |

**阻塞性分类（Rev.4.1）：**
- **实施阻塞风险（Rev.4.1 必须在设计层关闭并经阶段测试验证）：** R53、R57、R58、R59、R60、R61、R62、R63、R64、R65、R66、R67、R68（均已给出唯一设计裁决，实现前保持“阻塞未验证”口径；具体测试见 §12）。
- **既有风险、按阶段验证/设备补证（非本轮新增设计阻塞）：** R35、R37、R38、R39、R41–R52、R54–R56（规则沿用 Rev.4 并受本节新规则补充）。
- **未来非阻塞：** R36（多宠物/多 surface）、R49（新增 reaction 类型扩展成本）、R52（上游无 attemptId，R04 保留）、R40（系统回收设备验证）、R51（requestClip 延迟待真机测量）。
- **测试证据边界：** R63 需 S11 真实 WebView Companion 设备证据；R60/R64/R61 需 fake clock/通道 fake + S10；R62 需 ProviderContainer widget test；KVM/JVM/Dart fake 结论不得冒充真机验收。


## 14. 阶段门禁（Rev.4.1）

| 门禁 | 通过条件 | 阻塞阶段 | 未通过处理 |
|---|---|---|---|
| **G0 — 基线与审计一致** | S1 核对 HEAD/status/remote/frozen 与 §1 一致（`cea558f3`、ahead 10/behind 0、clean、冻结 diff 空） | 全部 | 停止报告差异；不切分支/不改历史 |
| **G1 — Rev.4.1 审批与解冻** | 人工/ChatGPT 针对性复核通过并明确批准：① P0-A 并发竞态闭合（requestSerial+after-await 校验+early settle+malformed supersede）；② P0-B Provider 稳定实例已证明（零 watch root providers + binding provider，生命周期表/T54）；③ P0-C Companion 切换策略冻结（方案 A 终止，不恢复；companionRendering 第五常驻字段）；④ P0-D 启动确认与 P0-E 双消息丢失策略冻结（baseline/suspect 查询/3s 上限；Reconciliation 2s/500ms）；⑤ P1-A 非法请求与 fallback 语义冻结（malformed 清旧再抛错，Native 统一 fallback 覆盖旧）；⑥ 专项 12 项与 §7.6–§7.15 无矛盾；⑦ **T49–T56 及全部新增测试已纳入 S3–S10 正确阶段**（不得全部推到最后验收）；⑧ P0-1..P0-6/P1-1..P1-4 原关闭状态保持；⑨ 批准 U1+U2+U3（U4 可选）且无未批冻结改动；⑩ S1–S14 顺序/文件边界一致 | S3–S14 | 不进入编码；若 U1/U2 被拒 → 方案终止于审计，Stage4 保持挂起；缺任何一项不得签 G1 |
| **G2 — Dart 身份/协议/Runtime/Provider** | S3–S5 单测 + 全量 442 + analyze 0 errors/0 warnings 全绿；T21/T22/T33–T36/T39/T43/T44/T46/T47/T49/T52/T53/T54/T55 Dart 侧通过；无幽灵 active（超时/TTL/fallback/并发）；旧 op 零写入；Provider identity 稳定/订阅唯一/dispose 后零回写；无 `PetState/Mood/Signals` 写入或冻结文件修改 | S6 | 修复/回滚 S3–S5；不得先写 Native |
| **G3 — Native 入口/生命周期/Companion** | S6–S7 Kotlin 283+新增全绿；T25/T26/T34–T36/T42/T48/T51/T53 JVM 侧通过；所有异常回复统一 fallback 且不二次播放；tokenless/N1–N38 全回归；无 Channel 新增/无 TIMEOUT/reactionToken；Companion 接管终止不恢复不事件 | S8 | 回退 S6/S7；若需改 OverlayPolicy/Visibility/Service/CompanionFloat* → 停下申请 |
| **G4 — 五字段时钟/启动确认/预算/Reconciliation** | S8–S9 真值表/T12–T15/T27/T37/T38/T40/T41/T50/T52/T55/T56 全通过；one-shot=true、drag=false、Companion=true/false 状态与清状态有 JVM+Dart 证据；启动确认有界（1s 查询/3s 上限、不无限停留）；Reconciliation 有界且无 Ghost；同版本异内容拒收；溢出无回绕；暂停不误清；无 600ms；无 Channel 出站；无 timer/subscription 泄漏 | S10 | 回退 S8/S9；重新评审时钟/预算/启动确认，不硬写假信号 |
| **G5 — 跨端自动化** | S10 P01–P28 双端样本一致、T01–T56 适用项通过或诚实未执行；T49–T56 全部有对应层级证据；双 Engine instrumentation（有设备则跑，无设备编译并标注未执行）；Fake/JVM 不冒充设备验收 | S11 | 修复或注明未执行；不得跳过/删除测试 |
| **G6 — 真机验收** | S11 设备矩阵全部有 logcat/录屏/延迟记录；同 packId reload、暂停/still、权限、窗口重建、快速点击、drag 计数、**Companion 进入/持续/退出**、双 Engine（若可）通过；未执行项明确标注 | S12–S14 | 回 S6–S9 修复后重走 S10/S11；门槛不降 |
| **G7 — 回归/文档/交付** | S12 全量回归 + 冻结 diff 仅批准文件 + clean；S13 文档/协议/风险一致（含 Rev.4.1 已取代表述修正）；S14 提交链完整/独立/证据齐全 | 结项 | 不交付“通过”结论 |
| **G8 — 最终状态口径** | 仅 G0–G7 全满足可称「E3 Dart 阶段 4 通过」；否则保持挂起/有条件/未通过；E3 全链路仅在 X9–X12+设备证据齐全后可称闭环 | 结项 | 如实标注未完成/阻塞项 |

---

## 15. 回滚策略

1. **阶段独立提交：** S3–S13 每阶段独立提交；`git revert <sha>` 回退；不改历史、不 reset/rebase/amend、不 push。
2. **协议天然降级：**
   - 只回退 Dart runtime/协议扩展：新 Native 调 `requestClip` 无合法 grant → 立即/150ms fallback tokenless；`onClipDone` 旧 Dart/default 仅在无 grant 时不发生；旧行为保持。
   - 只回退 Native：旧 Native 不调 `requestClip`，不要求新 status 字段；新 Dart `hasClipStatusFields=false`，无 active；旧视图保持。
3. **字段/方法新增向后兼容：** `requestClip`/`onClipRequestSettled` 为新方法；status **五字段**为新增可选字段；`onClipDone` 三键不变；回退不破坏旧版（旧 Dart 忽略未知 status 字段；旧 Native 缺字段由新 Dart 拒绝 grant/清状态）。
4. **局部回滚边界：**
   - Companion 方案 A 可单独 revert（S7）→ 回到旧冻结 Companion 行为，但此时必须同步回退 S8 中 `companionRendering` 清理依赖与 S5 状态测试（按依赖顺序回退 S8→S7）。
   - 并发 requestSerial（S5）可单独 revert 但不得保留 T49 通过声明；回退后视为 P0-A 未关闭、不得发布。
   - 启动确认/Reconciliation（S9）回退后 Provisional TTL 旧行为会产生 P0-D/P0-E 风险，必须保持未通过状态。
5. **缺陷修复：** S10/S11 发现缺陷回对应阶段单独修复提交，不混入测试/文档阶段；失败提交不保留。
6. **回滚触发：** 冻结越界、旧回归失败、协议不一致、幽灵 active/重复事件、并发旧 op 写入、Provider 重建、Companion 残留、启动确认悬空、Reconciliation 泄漏、设备项失败、拒绝 U1/U2 → 停止并回退相关阶段。
7. **无数据迁移：** 无新磁盘格式/存储键，回滚无数据兼容问题。

---

## 16. 最终验收标准

只有同时满足才可将 **E3 Dart 阶段 4** 标为**通过**：

1. **G0–G8 全部通过**；B1–B8 与 Rev.4.1 的 P0-1..P0-6/P1-1..P1-4/P0-A..P0-E/P1-A 按批准方案实施，无未审计偏离。
2. **协议（P0-2/P0-3/P1-A）：** `onClipDone` 三键冻结；`requestClip` 精确四键/严格类型/kind 白名单/animation 归属/durationMs 双端一致；grant 精确三键或 `{accept:false}`；settle 精确 `{requestId,outcome}`；requestId 单调/MAX 不回绕/当前 pending 关联/重复与迟到 grant 无效；异常回复统一 fallback；malformed 清旧先于抛错；Native fallback tokenless 覆盖旧 clip（0 cancelled）；无第二 Channel/无 TIMEOUT 事件/无 `reactionToken`/无 `presentationRevision`。
3. **并发与 Provider（P0-A/P0-B）：** requestSerial + 每个 await 后校验 + early settle + dispose 失效；旧 op 零写入；Authority/Runtime 零动态 watch、root 非 autoDispose、identity 稳定；binding Provider `ref.listen` 唯一订阅；pack listener 清状态；Container dispose 全清且不依赖顺序；dispose 后迟到回调零写入。
4. **身份（P0-6）：** Dart 独占创建；RunInstanceKey 规范化/attemptId 优先/since 来源/快照稳定/缺失降级/饱和 fail-closed；token overflow fail-closed；R04 保留且不宣称解决。
5. **Companion（P0-C）：** 方案 A 接管即静默终止 tokenized（broker.reset+endReaction 丢弃+clips.reset+publishStatus）；`activeClipToken=null/clipClockRunning=false/companionRendering=true`；退出不恢复旧 clip；`companionRendering` 为第五常驻字段参与 statusVersion，查询/事件同源，缺失旧 Native 拒绝 grant；T51 通过。
6. **启动确认与双消息丢失（P0-D/P0-E）：** Active 携带 baseline/confirmed/截止；新版本匹配确认；新版本不匹配经查询确认后清或 3s 上限清；不无限等待；Reconciliation 2s/500ms 查询，可 adopt/absent/done/expired，无 Ghost Active、不耗预算、不阻塞新请求、资源有界；T50/T56 通过；R60 保持中风险披露。
7. **时钟与预算（P0-1/P0-5）：** 五字段语义/命名统一；`clipClockRunning` 显式含 `windowAttached && alive(ticket)`；one-shot 正常 true；drag loop null/false 不消耗预算；PAUSED/still/dimmed 暂停；HIDDEN/removeWindows/same-packId reload/Companion 经 epoch/token/companion/pack 清理；同版本异内容拒收；低版本先丢弃；statusVersion/windowEpoch 溢出 fail-closed 不回绕；初始 status/查询/事件乱序/静默/显式失败/旧 Native 缺字段按 §7.8/§7.9；预算只在 confirmed clock true 消耗、timer serial 复核、超时仅本地清理不发 Channel。
8. **测试（B7）：** T01–T56 适用项全部在对应层级通过（T49–T56 不得缺项）；Dart 全量 442+新增全绿；Kotlin 283+新增全绿；analyze 0 errors/0 warnings（infos 如实记录）；旧测试不跳过/不删除；协议样本 P01–P28 双端一致；明确区分 JVM/Dart fake/MethodChannel/instrumentation/真机证明边界。
9. **设备：** S11 设备矩阵（单 tap/快速连点/替换/drag 0/1、PAUSED/still/系统动画关闭/HIDDEN/SHOW 恢复、同 packId reload、权限/切包/窗口重建、Companion 进入退出、Engine detach/attach、延迟记录）均有 logcat/录屏证据；**未执行/未通过不得写通过**。
10. **兼容：** 旧 Native+新 Dart、新 Native+旧 Dart、旧包、tokenless、drag、旧 Companion 旧包行为全回归不变；无假 SENT 新路径；成套 APK 升级语义验证。
11. **范围：** 仅 U1/U2/U3（及可选 U4）批准文件变化；冻结区 0 diff；工作区 clean；每阶段独立提交、父链清晰；无 push/merge；未启动 Phase 0/1。
12. **文档：** 三份主文档与代码/测试/风险一致；B8 历史冲突已标记/更新；Rev.4 的旧 Companion/非法请求/R60 表述已修正；报告含实际命令/退出码/数量/设备证据/未完成项。

**状态口径：** E3 Native 阶段 1–3 沿用「有条件通过」；E3 Dart 阶段 4 当前仍「未实施/挂起」；E3 全链路未闭环；Phase 0/1 门禁不变；远端未推送。

---

## 17. 尚未解决的问题与明确责任方

| # | 问题 | 状态 | 影响 | 责任方/路径 |
|---|---|---|---|---|
| O1 | 上游无可靠 `attemptId`（R04）：同会话无间隙重试 generation 不变 | 已知限制；保留 | 极端快速重试同 gen；由 token 兜底；不得宣称解决 | Host/Session 协议所有者（未来立项，需审批冻结业务协议） |
| O2 | WebView Companion surface 未接入 E3 身份 | 明确 out of scope；Rev.4.1 方案 A 仅清理旧 sprite clip | Companion 页面自身仍无 clipToken/onClipDone；其内部交互外部不可见 | iOS/Web Companion 负责人（未来独立协议） |
| O3 | Phase 1 Renderer / 统一 visual presentation | 冻结，不引入 PetPresentationController/Adapter | 未来跨 surface 统一视觉呈现需新设计 | Phase 1 架构负责人（解冻后立项） |
| O4 | 真机设备与 CI 自动化缺口 | `adb devices` 空；CI 不触发本分支/无 instrumented job | S11 与部分 S10 当前环境无法执行；不能写 CI/设备通过 | QA/发布负责人（提供设备/审批 CI 解冻） |
| O5 | U1/U2/U3 解冻批准 | **未批准（默认）**；待 Rev.4.1 下一轮复核签署 | 未批则不得进入 S3/不改 Native/不改 Dart | 架构审批人/ChatGPT；本报告仅提交审计结果 |
| O6 | requestClip 往返延迟 p95 未在真机测得 | 待 S11；150ms 为失败上限；启动查询/Reconcile 查询增加 IPC | 低端机主线程繁忙可能增加 fallback/迟滞/查询延迟 | S11 Native+Dart+QA；超阈值回 S2 重新评估 |
| O7 | 多宠物/多 Overlay 实例 | 当前单实例，未支持 | 单 lane 不适用多实例 | 产品/架构负责人（未来 surface-key 化） |
| O8 | `pet_visual.dart:7` 注释与历史文档冲突 | 已识别未改（只读） | 文档准确性 | U4/U3 批准人；S13 处理 |
| O9 | Android instrumentation 依赖/风格 | 现有 `android.test` 风格、无新依赖；无 pet 设备测试 | S10 instrumentation 受设备限制 | Android 构建负责人+QA；禁新依赖除非批准 |
| O10 | 进程/Overlay Service 被系统回收后的状态恢复 | 设计依赖重启新 runtime/Native 重初始化/不重放 | 极端场景仅能靠 status/TTL/Reconcile/epoch 清理 | Android 平台负责人（S7/S11 验证，R40） |
| O11 | status 五字段与 Companion 字段为协议新增（需 U1/U2 同步发布） | 纳入 U1/U2 批准 | 新 Dart+旧 Native 缺字段只能拒绝 grant/tokenless；已设计 | 审批人/发布负责人；S2 明确 |
| O12 | 初始 status 查询失败/极慢设备下的 tap 回退体验 | ensureStatus 80ms 失败→tokenless；未实测失败率；启动查询 1s/3s 增加 IPC | 低端机首次 tap 可能回退旧行为（无事件但视觉正常） | S11 QA/性能负责人；若不可接受回 S2 评估预取/超时，不擅改协议 |
| O13 | 双消息丢失后通道持续失效的残留（R60） | 有限 Reconciliation 只能覆盖通道可恢复的窗口；通道持续断时 Native 仍可能播放至自然结束 | Dart 无 Active/预算/暂停跟踪；Native clip 有限时长后自行结束；无幽灵 Active；R60 保持中风险 | Native+Dart+S11；评估设备断连场景；不得宣称已彻底消除 |
| O14 | Companion 真实 WebView 生命周期与方案 A 的设备验证 | JVM 只能测状态派生/调用顺序；真实 WebView 启动/崩溃/reload/退出需 S11 | 若真实设备 startCompanion 顺序与假设不一致可能残留 status/token | Android/Companion 负责人 + QA（S11 T51 设备证据） |
| O15 | Provider 零 watch 架构的 lint/团队约定与测试约束 | Rev.4.1 仅设计；需 S3/S5 测试锁定 identity/订阅唯一 | 后续开发者误加 watch 会导致重建（R62 回归） | Dart 负责人（S3/S5 测试 + 文档）；Code Review 检查 |
| O16 | Kotlin/Dart 数值边界仅在 JVM/Dart 单测验证 | 平台 codec 证据已采集；真机跨端往返（Long.MAX 等）仍需 S10 集成 | 极端数值在真实平台编码路径若有差异需发现 | Native+Dart+S10；不得用假设替代 |

> **P0/P1 关闭状态：** Rev.4.1 新增 P0-A..P0-E/P1-A 与专项 12 项在设计中均已给出唯一裁决并落到协议/状态机/测试；剩余 O1–O16 为上游增强、设备/CI 证据、批准/文档/性能/真实 Companion 与 codec 验证类，不阻塞 Rev.4.1 架构复核，但在 G1 获批前不得进入编码；U1/U2/U3 **默认未批准**。

---

## 18. 最终审批建议与四部分交付摘要

### 18.1 最终架构审批建议

**建议：先进行 Rev.4.1 针对性复核；在复核确认 §0.2 关闭状态与 G1 十项条件后，再决定是否批准 U1/U2/U3 与进入 S3。当前默认状态：未批准。**

**明确回答任务书五问：**

1. **Rev.4 的哪些内容可以原样保留？**
   - 核心架构：Native 执行、Dart 授权、`requestClip → grant → tokenized playback`、失败回退 tokenless、独立 `OverlayClipRuntime` 不接 `PetStage`、`RunInstanceKey + RunGenerationAuthority` 组合身份、活动时钟驱动 Dart 预算、无第二 Channel/TIMEOUT/`reactionToken`/`presentationRevision`、S1–S14 顺序与独立提交原则。
   - 协议基础与既有结论：`onClipDone` 三键、`requestClip` 4 键 schema、grant 3 键/`{accept:false}`、`onClipRequestSettled` 2 键、requestId 单调/当前 pending 关联、Provisional+settle+TTL 思路、旧版本成套 APK 兼容、P0-1 四字段定义（本版扩为五字段）、P0-2/P0-3/P0-4/P0-5/P0-6 的既有正确规则、P1-1/P1-2/P1-3 既有主体、T01–T48 原有场景。
   - B8 历史冲突清单、U1–U4 解冻框架、G0/G5–G8 主体、回滚与证明分层原则。
2. **哪些内容必须修改（已在 Rev.4.1 完成）？**
   - P0-A 并发：新增 requestSerial/op/每 await 校验/early settle/malformed supersede/dispose；P0-B：Authority/Runtime 改为零 watch + binding Provider + 完整场景表；P0-C：Companion 改方案 A + `companionRendering` 常驻第五字段；P0-D：启动确认状态机（baseline/confirmed/suspect/查询/3s）；P0-E：TTL 后 Reconciliation（2s/500ms）；P1-A：malformed 先清旧再抛错、Native 所有异常回复统一 fallback 覆盖旧 clip、P01–P20 重写双状态并新增 P21–P28；status 专项：同版本冲突拒收、低版本先丢弃、windowAttached 仅在接受版本后生效、clock 显式含 windowAttached/alive、五字段同源、溢出 fail-closed、requestId MAX、codec 证据、pack/duration/reload 竞争、Broker 相位与播放分离、timer serial；测试扩至 T01–T56；风险/门禁/阶段/文件清单/验收/未决项同步更新。
3. **是否还有未闭合的并发或生命周期问题？**
   - 在设计层：**无未裁决的 P0/P1 并发或生命周期矛盾**；所有 race 均有明确状态机、边界与断言（T49–T56 覆盖）。
   - 仍存在**实现/设备层未验证**与**明确残留**：R60 通道持续失效下 Native 可自行播放至结束（Reconciliation 2000ms 有限、无 Ghost Active）；R04 同会话无间隙重试 generation 不变（token 兜底）；真实 Companion WebView/Choreographer/双 Engine/真机未执行；这些不阻塞架构签署，但阻塞「阶段4 通过」结论。
4. **S1–S14 是否具备完整执行条件？**
   - **设计上具备：** 每阶段已有前置依赖、允许/禁止文件、实施步骤、必须新增测试（含 T49–T56 落位）、命令、通过条件、失败处理、回滚、独立提交边界；所需源码事实与证据已收集（§2.7/证据包）。
   - **前置仍缺：** G1（人工/ChatGPT 复核批准 Rev.4.1 + U1/U2/U3）与真实设备/CI 条件（S10 instrumentation/S11 真机）；在这些满足前不具备开工 S3 条件。
5. **是否可以进入 G1 签署？是否可以批准 U1/U2/U3？**
   - **可以提交进入下一轮 G1 针对性复核**（本报告与证据包即复核材料）；**但本报告不自行批准 U1/U2/U3**，默认未批准。
   - G1 签署前应核对：P0-A..P0-E/P1-A 关闭表；五字段 status 精确语义与 companion 方案 A；requestSerial/early settle/malformed 规则；启动确认与 Reconciliation 定时/上限；Provider 场景矩阵与零 watch 约束；P01–P28 双状态样本；T01–T56 落位；U1/U2 文件清单与冻结边界。核对通过后由审批人明确签署；未签署前保持「不启动 S3、不改 Native、不改 Dart、不开始生产实现」。

**不建议的选项：** 跳过 U1 仅做机制层（无法真实产生 tokenized 事件）；把 PetStage 接入为消费者；恢复历史 P1–P7 presentation/`presentationRevision`；用固定 wall timeout 代替 activity clock；保留 Rev.4 的 Companion 暂停语义或“非法请求保留旧 active”；把 R60 继续标低风险而不做 Reconciliation；在 Runtime/Authority Provider 中 `watch` 动态业务状态。

### 18.2 交付摘要（四部分）

1. **做了什么：** 基于 Rev.4 完整原文逐项核对本次 P0-A..P0-E/P1-A 与 status 专项 12 项，并重新读取仓库源码（`PetOverlay.kt` Companion/evaluate/status/removeWindows/reload/onPoke；`FrameClock.kt` setState/endReaction/react；`CompanionFloatPolicy.kt`；`overlay_channel.dart`/`pet_overlay_bridge.dart`/`pet_signals.dart`/`pet_pack.dart`；Riverpod 3.4.3 源码；Flutter StandardMessageCodec）与重跑基线（Dart 442、analyze 0/0/19、Kotlin 26 类 283）。在保持核心架构与 S1–S14 顺序不变前提下，形成完整 `E3_DART_STAGE4_ARCHITECTURE_AND_FULL_IMPLEMENTATION_PLAN_REV4_1.md`：P0-A requestSerial/after-await/early settle；P0-B 零 watch root + binding Provider；P0-C Companion 方案 A + 第五常驻字段；P0-D 启动确认状态机；P0-E Reconciliation；P1-A malformed 清旧+统一 fallback；status 专项冻结；P01–P28 样本；T01–T56 矩阵；R53/R60 重评 + R61–R68；G0–G8 与 S1–S14/文件清单/验收/未决项更新；证据包与 SHA-256。
2. **结果如何：** 六个新问题（P0-A..E、P1-A）与 status 专项 12 项在**设计层全部关闭**（§0.2、§7、§8、§12）；源码事实有路径/行号/证据文件；T49–T56 覆盖并发、启动确认、Companion、同版本冲突、非法请求一致性、Provider 稳定、溢出与双消息丢失；基线测试全部通过；本轮未修改仓库（clean，HEAD 未变）、未创建提交/推送/合并、未启动 Phase 0/1 或 S3、未解冻 U1/U2/U3。
3. **遗留什么：** U1/U2/U3 尚未批准（默认未批准）；P0-A..E/P1-A 与专项均为设计关闭、待 S3–S10 实现与 S10/S11 设备验证；R60 双消息丢失在通道持续失效时保留中风险残差；R04 上游 attemptId 未解决；真实 Companion WebView/Choreographer/WindowManager/双 Engine/双端 Long.MAX 编码路径/延迟 p95 无真机证据（`adb devices` 空、CI 不触发本分支）；文档/历史引用需 S13 在 U3 后更新；`pet_visual.dart:7` 仅 U4 可选；多宠物/多实例不在范围；接口/UI 层面未实施任何代码。
4. **下一步：** ① 审批人按 §18.1 对 Rev.4.1 做针对性复核（重点：P0-A 并发规则、P0-B 零 watch/binding、P0-C 方案 A 与五字段、P0-D 启动确认、P0-E Reconciliation、P1-A fallback 一致性、P01–P28、T49–T56、G1 十条件）；② 复核通过并明确签署批准 U1/U2/U3 后，由编码 AI 从 S1 开始严格按 §10/§14 每阶段独立提交与门禁执行，禁止跳阶段/合提交/越界；③ S10/S11 准备设备/CI 证据；④ 全部 G0–G8 通过后再评估 Stage4 通过与 E3 全链路闭环；未获批前保持「不启动 S3、不改 Native、不开始生产实现」。

---

## 附录 A：Rev.1 → Rev.2 → Rev.3 → Rev.4 → Rev.4.1 差异摘要

- **Rev.1：** 初版预审；确认 Stage4 未实现、B1–B3 阻塞、600ms 不成立、初步测试矩阵。
- **Rev.2：** 修正 ahead/behind 为 ahead 10/behind 0；B1 仅机制层/阻塞、B2 无消费者架构阻塞、B3-A Authority、固定 wall timeout、D0–D6。
- **Rev.3：** 定案 Request-Grant、独立 `OverlayClipRuntime`（PetStage 不接入）、组合 RunInstanceKey/Authority、Native `clipClockRunning` 活动预算、应答表/32 项矩阵、S1–S14、U1–U4。
- **Rev.4：** P0-1 四字段时钟与真值表；P0-2 协议/样本 P01–P20；P0-3 Provisional+Settle+TTL；P0-4 root Container 所有权；P0-5 初始 status/版本/静默/失败；P0-6 RunInstanceKey/溢出；P1-1..P1-4；T01–T48；R35–R60。
- **Rev.4.1（本文）：**
  1. **P0-A：** Dart `requestSerial`/`_RequestOp`/每个 `await` 后与写前复核/同步 supersede/early settle/dispose 失效；四类并发时序（§6.4/§7.12）；T49。
  2. **P0-B：** 源码证明 Riverpod 非 autoDispose 仍随 watch 依赖重建；Authority/Runtime 改**零 watch** root Provider，新增 `overlayClipBindingProvider` 以 `ref.listen`/`ref.read` 观察；完整场景表与 identity/订阅/dispose 测试（§8.4/§7.1）；T54。
  3. **P0-C：** 源码核实 Companion 真实链；**方案 A 接管即静默终止 tokenized**（broker.reset+endReaction 丢弃+clips.reset+publishStatus），退出不恢复；`companionRendering` 提升为**第五常驻必填字段**参与版本、查询/事件同源；T51。
  4. **P0-D：** Active 启动确认状态机（baselineStatusVersion、startConfirmed/suspect、1s 查询/500ms 重试/3s fail-closed、新版本 mismatch 需查询确认）；T50。
  5. **P0-E：** Provisional TTL 后有限期 **Reconciliation**（2s/500ms 查询；adopt/absent/done/expired；非 Active、不耗预算、有界）；R60 重评中风险；T56。
  6. **P1-A：** malformed `requestClip` 先清旧状态再抛错；stale 不改状态；Native 对 error/notImpl/null/非Map/错Map/异常/超时统一 `finishFallback` tokenless 覆盖旧 clip（0 cancelled）；P01–P20 重写双状态并新增 P21–P28；T53。
  7. **status 专项：** 同版本异内容协议违规拒收；低版本先丢弃（windowAttached=false 不再绕过版本）；`clipClockRunning` 显式含 `windowAttached && alive(ticket)`；五字段同源/版本；`statusVersion/windowEpoch/requestId` 不溢出 fail-closed；codec Integer/Long 证据；pack/duration/reload 竞争（pack listener+grant 复验+packGeneration）；Broker 相位与播放分离；timer serial/identity；T52/T55。
  8. 测试矩阵扩至 **T01–T56** 并逐项标注目标/前置输入时序/双端预期/断言/层级/S 阶段/不能证明；S1–S14 落位；文件清单增 `overlay_clip_binding.dart`、`ClipStatusPolicy.kt` 及测试；风险新增 R61–R68 并标注阻塞性；G1 增十项硬条件；验收/回滚/未决项（O13–O16）/审批建议同步更新。

## 附录 B：证据包 SHA-256

见 `/workspace/e3-dart-stage4-rev4-1-evidence/SHA256SUMS.txt` 与 `REPORT_SHA256.txt`。本轮未执行设备测试、未修改仓库、未提交/推送；所有“已解决”均为设计层结论，代码/测试实现待批准后按 S1–S14 执行。
