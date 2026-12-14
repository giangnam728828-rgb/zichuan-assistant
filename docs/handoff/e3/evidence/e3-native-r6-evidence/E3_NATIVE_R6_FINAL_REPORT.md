# E3 Native 阶段 1–3 收尾整改最终报告（R1–R6）

**日期：** 2026-12-14
**分支：** `feat/pet-integration-prep`
**整改基线：** `eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5`
**最终 HEAD：** `cea558f3d535c6cc0acec1d42f69675fd4e1ee2e`
**远端：** 未推送（仍为 `cd9ef203…`）
**证据目录：** `/workspace/e3-native-r6-evidence/`（压缩包 `/workspace/e3-native-r6-evidence.zip`）

---

## 1. 做了什么（逐项）

### R1 — 迟到 sheet 回调绑定请求时 Ticket

**提交：** `5ad9ec39e4382ca6a1c7b0e7d20b473320c2a26b`
`fix(pet): E3 收尾 R1 迟到 sheet 回调绑定请求时 Ticket`

- 新增 `SheetRequestGate.kt`：持有请求时的 `OverlayWindowOwner.Ticket?` 与 `Loaded` 引用；`accepts()` 校验 `owns(currentTicket) && owns(ticket) && loaded === currentLoaded`。
- `PetOverlay.requestSheet` 在发起请求时捕获 `petTicket` 并创建 gate；回调改为 `gate.accepts(windows, petTicket, loaded)`。
- 未改 `Host` 接口、未改 `OverlayWindowOwner`、未新增请求 ID。
- 新增 `SheetRequestGateTest.kt` 5 例（真实 `OverlayWindowOwner.begin/claim/install/retire`）：同窗口通过、teardown 拒绝、新窗口同 Loaded 拒绝、current null 拒绝、新 Ticket 通过。
- 阶段结果：`SheetRequestGateTest` 5/5 通过，Gradle 退出 0。

### R2 — Clip 身份与 generation 严格校验

**提交：** `4c21ebee2eef9c2d7dac5c5720470f33ce2fd273`
`fix(pet): E3 收尾 R2 严格校验 clip 身份与 runGeneration`

- `ClipEnd.kt`：新增 `ActiveClip.isValidToken(token) = !token.isNullOrBlank()`；`ActiveClip.of` 改用该规则；有效 token 原值保留（不 trim/lowercase/归一化）。
- `ClipEventForwarder.validate`：
  - token 共用 `ActiveClip.isValidToken`；
  - generation 只接受 `Byte`/`Short`/`Int`/`Long`，拒绝 `Float`/`Double`（含 `7.0`、`3.5`、`20.9`、NaN、±Infinity）、`BigInteger`、`String`、`Boolean`、null、0、负数；`Long.MAX_VALUE` 可接受；
  - 精确三键校验，额外键返回 `shape`；
  - reason 仍仅 `natural` / `cancelled`，payload 仍三键。
- 新增 `ClipIdentityBoundaryTest.kt` 7 例，覆盖空白 token（含 NBSP）、原值保留、非正 generation、整数类型、浮点/非有限/字符串/布尔/BigInteger/null、多余键、reason。
- 阶段结果：`ClipIdentityBoundaryTest` 7/7、`ClipEventForwarderTest` 9/9、`ClipLifecycleTest` 21/21，共 37 通过，退出 0。

### R3 — Coordinator base 帧失败恢复与生命周期

**提交：** `95457ec04612ae2f364d5577f3dac1f2d13ef658`
`fix(pet): E3 收尾 R3 补 base 帧有限重试与生命周期边界`

- `ClipFrameCoordinator` 新增 base 帧独立状态：`baseAnim / baseAttempts / baseSheetRequested / baseExhausted / baseRetryScheduled / baseRetryToken`。
- `BASE_RETRY_MS = 100`、`BASE_RETRY_LIMIT = 20`（最多 20 次失败 show 尝试，含首次）。
- 规则落地：
  - base 失败进入恢复状态；`schedule=true` 排有限重试；`sheet` 请求保留为加速路径且每 base 动画一次；
  - `drawStill`（`schedule=false`）不自动排程，保持一次性语义；
  - 单一有效重试调度（`baseRetryScheduled` + token 门控），sheet 回调与定时器同时触发不会重复排队；
  - `reset()` 清 pending/base 计数、标记并取消调度；
  - base 动画身份变化重置计数与请求状态（`pendingShowFailed` 新 pending 也清 base 状态）；
  - 超限写 `clip_base_abandoned attempts=20`，停止自动调度，不产生第二条 `ClipEnd`；
  - 明确恢复入口：外部 `tick()`/`drawStill()`（清 `baseExhausted` 重新计数）、sheet 回调触发的重绘、base 动画变化；恢复后可继续绘制并重新调度；
  - 宿主失效后 `isAlive()` 守卫阻止绘制/事件/调度。
- 测试：`ClipFrameCoordinatorTest` 由 7 例扩展到 20 例：
  - 新增 N29（reset 清 pending/base 计数）、N29b、N30（reset 取消调度）、N30b（连续 reset 无残留）、N31（pending 切动画）、N32（宿主死亡）、N33（base 20 次后停止 + 恢复入口）、N33b（sheet 回调恢复）、N34（资源恢复）、N35（drawStill 不调度）、N36（迟到 tick）、N37（回调/定时竞争）、N38（base 动画切换重置计数）。
- 阶段结果：20/20 通过，退出 0。

### R4 — MethodChannel 与 Producer 所有权测试

**提交：** `650cfe695f42890909ec9bf823c76521803a2536`
`test(pet): E3 收尾 R4 补 Plugin/MethodChannel 转发验证`

- 新增 `ClipChannelSender.kt`：把 `sendClipDone` 抽为独立发送器（仍走 `dsh/pet_overlay` / `onClipDone`；`SENT`/`NOT_IMPLEMENTED`/`ERROR`/异常只诊断、不重试）。
- `PetOverlayPlugin` 只负责组装发送器与 Producer 所有权；未改 attach/detach 规则、未新增通道。
- 新增 `ClipChannelSenderTest.kt` 7 例：真实 `MethodChannel` + `StandardMethodCodec` + 假 `BinaryMessenger`，覆盖通道名/方法名/三键 payload、natural、cancelled、NOT_IMPLEMENTED、ERROR envelope、发送异常与不重试。
- `ClipEventForwarderTest` 增补 3 例（engine switch 旧 forwarder 不发送/新可发送、detach 后不发送、新 attach 后旧 Engine 迟到事件丢弃）→ 12 例。
- 阶段结果：`ClipChannelSenderTest` 7/7 + `ClipEventForwarderTest` 12/12 通过，退出 0。
- **未完成补证：** Plugin 真实 Engine A→B attach/detach 的 instrumentation/模拟器测试未执行（本环境无设备）；JVM 测试只证明发送层与所有权逻辑，**不证明 Dart 消费**。

### R5 — 拖拽取消顺序

**提交：** `d8bd9f84fdf9274db5d3e7eb36dd9ce5aae05a62`
`test(pet): E3 收尾 R5 锁定拖拽取消顺序与窗口销毁行为`

- 新增 `DragReactionSequence.kt`：`begin()` 固定 `cancelAndPublish() → startDragReaction()`；`end()` / `cancel()` 走同一取消路径。
- `PetOverlay` 接线：字段 `dragReactions`；`onDragStart()` 使用 `dragReactions.begin()`；`onDragEnd()` / `onDragCancel()` 使用 `end()` / `cancel()`；`removeWindows()` 仍直接丢弃 `player.endReaction()` 返回值，不走该序列。
- 新增 `DragReactionSequenceTest.kt` 6 例：begin 顺序、无旧 reaction 不发事件、end 一次、cancel 一次、快速连续 begin 不重复 CANCELLED、销毁静默丢弃。
- Tokenless 边界：生产 `react("drag", clip = null)` 不变；旧 tokenized reaction 被打断仅一次 CANCELLED；drag 自身不产生 `onClipDone`。
- 阶段结果：6/6 通过，退出 0。

### R6 — 文档、风险与测试基线

**提交：** `cea558f3d535c6cc0acec1d42f69675fd4e1ee2e`
`docs(pets): E3 收尾 R6 同步 guard/重试/验收状态与风险登记`

- `DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md`：
  - §1.1 token 非空白/原值、generation 严格整数类型；
  - §3 payload 三键约束与严格类型；
  - §5 六个 → **七个 guard**（逐条列出）；
  - §7.3 pending 20 次总尝试措辞 + base 帧重试/恢复/单调度/exhausted 语义；
  - §7.5 drag 序列与 tokenless 边界；新增 §7.7 `SheetRequestGate`；
  - §8.5 `ClipChannelSender` 与发送成功≠Dart 消费；§8.6 生产行为；
  - §11 增加 N29–N38；§12 E3-Native 状态改为“有条件通过”；§13 允许文件补新类；顶部加收尾修订说明。
- `DESKTOP_PET_ENGINEERING_SCOPE.md`：对应风险补 R32–R34；任务 1/5/7/8 更新；允许文件与验收基线更新（N1–N38、Kotlin 283、Dart 442、analyze 0/38/1395）。
- `DESKTOP_PET_RISK_REGISTER.md`：版本 v4 → **v5（R01–R34）**；R28 七条件；R29 扩展 base 帧；R30 补 Channel/Producer 测试与设备级未完成说明；新增 **R32/R33/R34**；阶段表加入 R32–R34；变更记录 v5。
- 测试基线口径：本轮**重新执行**同一环境同一命令，baseline 与 final 均为 `0 errors / 38 warnings / 1395 infos`（`flutter analyze` 退出 1，因存在 1433 条既有 lint 非零）；此前报告的“12 infos”属不同分析范围/缓存，本轮不混用、不冒充本轮结果。

---

## 2. 结果如何

### 2.1 阶段测试汇总

| 阶段 | 测试类 | 结果 | 退出码 |
|---|---|---|---|
| 基线 | Kotlin pet 22 类 242 tests；Dart pets 442；analyze 0/38/1395 (exit 1) | 全部通过 | 0 / 0 / 1 |
| R1 | SheetRequestGateTest 5 | 5 pass，0 fail/err/skip | 0 |
| R2 | ClipIdentityBoundaryTest 7 + ClipEventForwarderTest 9 + ClipLifecycleTest 21 | 37 pass | 0 |
| R3 | ClipFrameCoordinatorTest 20（原 7 + 新 13） | 20 pass | 0 |
| R4 | ClipChannelSenderTest 7 + ClipEventForwarderTest 12 | 19 pass | 0 |
| R5 | DragReactionSequenceTest 6 | 6 pass | 0 |
| 全量 Kotlin pet | 26 类 283 tests | **283 pass，0 fail/error/skip** | 0 |

### 2.2 全量回归

| 检查项 | 实际结果 |
|---|---|
| 分支 | `feat/pet-integration-prep` |
| 基线 | `eb2a10b84081d12654ff9f3a7db9ebdf202d0bc5` |
| 新提交 | R1–R6 六个独立提交（见 §1） |
| 工作区 | clean（`git status --porcelain` 空） |
| 冻结文件 | 无非授权改动（`git diff --name-only eb2a10b..HEAD -- <冻结清单>` 空） |
| Kotlin 测试 | 26 类 283 tests，0 failures / 0 errors / 0 skipped，退出 0 |
| Dart 测试 | `flutter test test/pets`：442 passed，退出 0 |
| Analyze | `flutter analyze`：0 errors / 38 warnings / 1395 infos（1433 issues），退出 1（既有 lint 非零，非编译错误） |
| Instrumentation | **未执行**：`adb devices` 无设备/模拟器 |
| 真机 | **未执行** |
| 远端 | 未推送；本地领先 `origin/feat/pet-integration-prep` 10 个提交（原 4 + 本轮 6） |

### 2.3 生命周期证据边界

- **JVM 已证明：**
  - 迟到 sheet 回调在 teardown / 新窗口同 Loaded / current null 下拒绝，新 Ticket 接受；
  - 空白 token / 非整数 generation 全拒绝；
  - base 帧 20 次失败停止、无第二条 ClipEnd、有外部 tick / sheet 回调恢复入口；
  - reset 清计数/调度、单调度不重复、动画切换重置计数；
  - Channel 方法名/三键 payload/reason/错误路径/不重试；
  - 拖拽顺序 cancel→drag、CANCELLED 一次、tokenless drag 零事件、销毁静默。
- **未证明（不得冒充）：** 真实 Plugin attach/detach 双 Engine、真实触摸手势/窗口移动、Choreographer/WindowManager 生命周期、Dart 端消费 `onClipDone`、E3 端到端业务。

---

## 3. 遗留什么

1. **Plugin 设备测试未完成：** 无 Android 设备，未执行 Engine A attach → Engine B attach → A 返回 `overlay_detached` / B 成功的 instrumentation 测试；`ClipChannelSenderTest` 不替代此项。
2. **真实拖拽验证未完成：** 真实 `MotionEvent`/`PetView` 手势、悬浮窗移动、`showTarget/hideTarget`、`onDragEnd` dock/snooze 需真机；JVM 只锁定抽取序列语义。
3. **Choreographer / WindowManager 生命周期未完成：** `startLoop/stopLoop` 单回调、真实 `scheduleFrame` 取消、窗口销毁/重建 ticket 需真机/模拟器。
4. **Dart 阶段 4 未接入：** `onClipDone` 接收、专用 Stream、`runGeneration`/`clipToken` 校验、TIMEOUT 兜底均未实施；不得宣称全链路闭环。
5. **生产无 tokenized reaction 调用点：** 现状未改（B1-a 有意策略），真实生产不发出 `onClipDone`；不得把本轮测试写成端到端业务完成。
6. **未执行项：** instrumentation、真机录屏/logcat 无；`adb devices` 为空。

---

## 4. 下一步

1. 在具备模拟器/真机的环境执行并归档：Plugin 双 Engine 测试、真实拖拽手势、窗口销毁/重建、Choreographer 单回调测试。
2. 在阶段 4 单独立项审计前，保持 E3 Native “有条件通过”、E3 Dart 挂起、Phase 0/1 门禁冻结。
3. 仅在设备证据补齐后，再评估是否将 E3 Native 阶段 1–3 从“有条件通过”升级为“通过”。

---

## 5. 附加材料索引

**证据目录：** `/workspace/e3-native-r6-evidence/`
**压缩包：** `/workspace/e3-native-r6-evidence.zip`

| 材料 | 路径 |
|---|---|
| 六个提交 SHA / 日志 | `e3-native-r6-evidence/git-log.txt` |
| 每阶段 diff stat | `e3-native-r6-evidence/commit-stats.txt` |
| 总 diff stat | `e3-native-r6-evidence/total-diff-stat.txt` |
| 冻结文件 diff 检查 | `e3-native-r6-evidence/frozen-diff.txt`（0 行） |
| 最终 git status | `e3-native-r6-evidence/git-status.txt`（0 行） |
| 各阶段原始日志 | `logs/baseline_*.log`、`logs/r1_test.log`、`logs/r2_test.log`、`logs/r3_test2.log`、`logs/r4_final.log`、`logs/r5_test.log`、`logs/final_kotlin.log`、`logs/final_dart.log`、`logs/final_analyze.log` |
| 新增/全量测试 XML | `test-results-xml/`（26 个 `TEST-*pet*.xml`，283 tests） |
| 设备状态 | `adb-devices.txt`（无设备） |
| 真机录屏/logcat | **未执行，无材料** |

**六提交 SHA 一览：**

```text
5ad9ec39e4382ca6a1c7b0e7d20b473320c2a26b  R1
4c21ebee2eef9c2d7dac5c5720470f33ce2fd273  R2
95457ec04612ae2f364d5577f3dac1f2d13ef658  R3
650cfe695f42890909ec9bf823c76521803a2536  R4
d8bd9f84fdf9274db5d3e7eb36dd9ce5aae05a62  R5
cea558f3d535c6cc0acec1d42f69675fd4e1ee2e  R6
```

**总 diff：** 17 文件，+982 / −96；冻结文件 0 改动；工作区 clean。

**最终状态：** E3 Native 阶段 1–3 = 有条件通过（自动化整改完成，设备级/Plugin 集成与真实手势待补证）；E3 Dart 阶段 4 = 挂起；E3 全链路 = 未闭环；Phase 0/1 门禁不变；远端未推送。
