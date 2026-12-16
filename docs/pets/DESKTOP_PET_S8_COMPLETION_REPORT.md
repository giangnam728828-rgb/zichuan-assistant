# 知川助手桌宠 S8 完工报告：Native 六键状态快照与 Clip 时钟同步

**日期：** 2026-12-16
**分支：** `feat/pet-integration-prep`
**S8 基线（S7 最终）：** `b6ffd9936e8d196a859691321c6e0dd552341e6c`
**S8 代码提交：**
- S8.1 `5c2aecffb356115642293edc3bd4fe02300f56cc` — `feat(pet): S8 native six-key status snapshot`
- S8.2 `c90df5a800865ab4aa52dd347365dcd3d7b27063` — `fix(pet): S8 synchronize tokenized clip clock`
- S8.3 `afde891a219286b9b1526f580d8389ee048d27b8` — `test(pet): S8 verify native dart status authorization`
- S8.4（本报告所在提交）— `docs(pet): record S8 status contract and lifecycle`

## 1. 目标与实现

S8 修复真实生产缺口：此前 Native `PetOverlay.status()` 未输出 `statusVersion` / `windowEpoch` / `activeClipToken` / `clipClockRunning`，且 `companionRendering` 仅在配置 Companion endpoint 时输出；Dart `PetOverlayStatus.fromMap()` 对六键严格解析，导致真实 `requestClip` 必然 fail-closed → Reject → tokenless fallback，tokenized 授权路径实际不可用。

### 1.1 状态快照权威（S8.1）

- 新增 `NativeStatusSnapshot.kt`（纯 Kotlin）：
  - `statusVersion` 初值 0，首次快照记录完整内容，内容不变不递增；
  - 版本计算基于不含 `statusVersion` 的完整内容 Map；任一旧字段或六键字段变化均单调递增；
  - `Long.MAX_VALUE` 为终止哨兵，不溢出、不回绕；
  - 生产 `PetOverlay.status()` 直接调用该组件，`status()` 查询与 `publishStatus()` 共用同一版本来源；`attachProducer()` / `detachProducer()` 不重置计数。
- `PetOverlay.status()` 无条件输出六键：`statusVersion`（Long）、`windowEpoch`（S7 `WindowEpoch`）、`activeClipToken`（String?，键始终存在）、`clipClockRunning`（Boolean）、`companionRendering`（真实 `companionView != null`，无 endpoint 时也输出 false）、`windowAttached`（真实 PET window attachment）。

### 1.2 Player 身份与动画时钟（S8.2）

- `PetPlayer.activeClipToken` 直接读取当前 reaction 的真实 `ActiveClip.clipToken`；tokenless、自然结束、取消、替换后为 null；pending 末帧等待确认期间保留 token。
- `PetPlayer.clipClockRunning(now)`：仅 tokenized one-shot 正常推进且未到总时长时为 true；无 tokenized、tokenless、still/暂停、elapsed 到达总时长、pending 等待确认、结束/取消均为 false。
- 新增 `PetPlayer.updateClock(stillNow, now)`：`stopLoop()` 在准确单调时钟点冻结 tokenized elapsed；`startLoop()`/`tick()` 按真实状态恢复或冻结；重复 still 更新不重复冻结；恢复不跳跃；pending 期间不可确认，退出 still 后可重新显示并确认；tokenless 旧路径计时不变。
- 状态发布时机补齐：Grant 播放/fallback、NATURAL/CANCELLED 结束、`removeWindows()`、Producer attach 后均走同一 `status()` 快照路径；`onStatus` 仍经既有 `dsh/pet_overlay` 通道，不新增 Channel。

### 1.3 协议与生产接线验证（S8.3）

- 新增共享样本 `app/test/fixtures/native_status_sample.json`，Kotlin `S8NativeStatusWiringTest` 读取该文件并验证生产 `NativeStatusSnapshot` + `WindowEpoch` + `PetPlayer` 投影输出与样本逐字段完全相等；Dart `s8_native_status_test.dart` 读取同一文件验证 `PetOverlayStatus.fromMap()` 完整解析、缺任一键 fail-closed、错误类型 fail-closed。
- Dart `overlay_clip_runtime_test.dart` 新增 S8 组：共享样本值驱动真实 `OverlayClipRuntime` 授权 Grant；完整六键 status 授权 → settle started → status 确认 Active → `onClipDone` 清理；同版本异内容拒绝；版本/epoch 回退拒绝；windowEpoch 前进清除旧 Active 且旧 token 不重新授权；更高版本无 active token 清除 Active；statusVersion/windowEpoch MAX 触发终止哨兵并拒绝 Grant。

## 2. 文件变更

| 文件 | 类型 | 说明 |
|---|---|---|
| `app/android/.../pet/NativeStatusSnapshot.kt` | 新增 | 状态版本与六键投影权威组件 |
| `app/android/.../pet/FrameClock.kt` | 修改 | `activeClipToken`、`clipClockRunning`、`updateClock` |
| `app/android/.../pet/PetOverlay.kt` | 修改 | `status()` 六键投影接入；`stopLoop`/`startLoop`/`tick` 时钟同步；状态发布时机；`removeWindows`/attach 后发布 |
| `app/android/.../pet/NativeStatusSnapshotTest.kt` | 新增 | 版本/六键/MAX/生产投影测试 |
| `app/android/.../pet/ClipClockSyncTest.kt` | 新增 | token/clock/冻结恢复/pending/取消/tokenless 兼容测试 |
| `app/android/.../pet/S8NativeStatusWiringTest.kt` | 新增 | 共享 fixture 与生产投影一致性测试 |
| `app/test/fixtures/native_status_sample.json` | 新增 | Kotlin 与 Dart 共用的六键状态样本 |
| `app/test/pets/overlay/s8_native_status_test.dart` | 新增 | 共享样本解析/缺键/类型严格测试 |
| `app/test/pets/overlay/overlay_clip_runtime_test.dart` | 修改 | 新增 S8 授权/版本/epoch/MAX/onClipDone 回归组 |
| `docs/pets/DESKTOP_PET_E3_CLIP_LIFECYCLE_DESIGN.md` | 修改 | 修正“生产调用不传 ActiveClip / Dart 阶段挂起”过期表述，记录 S8 时钟与状态 |
| `docs/pets/DESKTOP_PET_RISK_REGISTER.md` | 修改 | v6：更新 R02/R31，新增 R35（六键缺失授权阻塞） |
| `docs/pets/DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md` | 修改 | S8 现状修订与历史口径纠正 |
| `docs/pets/DESKTOP_PET_ENGINEERING_SCOPE.md` | 修改 | E3 范围 S8 现状修订 |
| `docs/pets/DESKTOP_PET_S8_COMPLETION_REPORT.md` | 新增 | 本报告 |

## 3. 测试命令与实际结果（本地）

| 项目 | 命令 | 基线（S7） | S8 新增 | S8 总数 | 失败 |
|---|---|---:|---:|---:|---:|
| Kotlin JVM（CI 筛选：pet + Runtime Upgrade + Launch） | `./gradlew :app:testArm64DebugUnitTest --tests 'io.github.ccch1mneyyy.dsh_app.pet.*' --tests 'io.github.ccch1mneyyy.dsh_app.runtime.RuntimeUpgrade*' --tests 'io.github.ccch1mneyyy.dsh_app.runtime.RuntimeInstallerRecoveryTest' --tests 'io.github.ccch1mneyyy.dsh_app.runtime.ActiveWorkLedgerTest' --tests 'io.github.ccch1mneyyy.dsh_app.launch.*'` | 414 / 42 classes | +18 | **432 / 45 classes** | 0（XML 实际读取） |
| Dart Pet 全量 | `flutter test test/pets` | 578 | +10 | **588 passed** | 0 |
| Flutter analyze | `flutter analyze --no-fatal-infos lib/pets lib/ui/pets test/pets` | 19 infos | 0 | **19 issues（0 errors / 0 warnings）** | — |
| 新增 Kotlin 测试 | 上述筛选集 | — | +18 | 7 + 8 + 3 | 0 |
| 新增 Dart 测试 | `flutter test test/pets/overlay/s8_native_status_test.dart test/pets/overlay/overlay_clip_runtime_test.dart` | — | +10 | 55（两文件） | 0 |

说明：Dart 本地全量 588 含 `pet_golden_test.dart`；CI Pet 门为既有口径（排除 golden），其 S8 后预期为 567（557 + 10），以 CI 实际日志为准。

## 4. GitHub Actions CI

- Workflow：Android CI，`workflow_dispatch`，`ref=feat/pet-integration-prep`，`publish_preview=false`，**`compat_check=true`**（兼容基线检查必须实际执行）。
- CI Run：待 S8 文档提交推送后执行；实际 Run ID、Job ID、`head_sha` 与步骤结果记录在最终交付响应与 GitHub Actions 页面，不以本地测试冒充 CI。
- 兼容基线检查与旧 Base + 新 Engine 检查必须实际运行且成功；若失败/跳过则 S8 不得标记通过。

## 5. 未完成事项与边界

- **真机/设备级验证未完成**：Android instrumentation、真实 WindowManager/Choreographer 生命周期、Companion WebView 实际创建/显示/触摸/崩溃恢复、双 Engine attach/detach、真实手势与长时间运行切换均未执行；JVM/APK 构建不能替代真机验证。
- 新 `PetPresentationController` / 新 Presentation 状态机 / 新 Renderer 仍未接入；Dart Overlay Clip 运行时只负责授权与 overlay 生命周期。
- E3 全链路、Phase 2/4 不因 S8 自动化通过而关闭；仍待 S11 真机验收与后续展示层接入。
- 未修改冻结边界：`PetState`/`PetMood`/`PetSignals` 业务语义、`OverlayMachine` 转移、`PetPack`/`PetSprites`/`PetView` 导入解析绘制、Manifest/Service/WindowManager flags、MethodChannel 名称与冻结协议、Dart ClipToken 生成职责、CI 工作流、Gradle、依赖、main/其他分支。
