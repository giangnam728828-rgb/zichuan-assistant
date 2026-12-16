# 桌宠工程：非素材工程任务界定书

**文档性质：** 本轮施工授权范围与验收口径
**上位文件：** `DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN.md`（06 号）
**基线：** `ui-chuan-shui@98fe46b8`
**素材状态：** 静态图部分、动态图未完成、来源与授权未确认 → **Phase 0 正式素材门禁保持关闭**
**原则：** 不改变 06 号阶段顺序；不重做已完成审计；不提前启用未通过素材门禁的正式功能。

---

## 0. 为什么可以先做，以及做的是什么

06 号方案把 Phase 0 定为"资源规范化"，但桌宠的**工程骨架**并不依赖正式素材：

- 协议字段的解析规则可以在没有美术的情况下冻结并测试。
- 三布局的几何换算（canvas / anchor / baseline / contentBox / hitBox）是纯数学，与画的是猫还是人无关。
- 动画播放器的片段生命周期（`clipToken`）与素材内容无关。
- 资源导入的安全边界与素材内容无关。
- CI 门禁与构建取证与素材内容无关。

因此本轮把上述部分定义为 **"骨架施工"**：它是 Phase 0/1/2 的工程前置，**不是**这些 Phase 的正式交付，**不产生**任何用户可见的新桌宠外观。

> **一句话口径：可以做"能不能正确算、能不能正确传、能不能正确拒"，不能做"好不好看"。**

---

## 1. 本轮授权任务（E1–E6）

### E1｜协议与共享 Fixtures，双端解析一致性

**对应风险：** R27（已从理论升级为实证）

**已确认缺陷（必须在 E1 修复）：**

| 位置 | Dart | Kotlin | 后果 |
|---|---|---|---|
| `startMs` | `_int()` 用 `.round()` | `.toInt()` 截断 | `400.7` → 401 / 400 |
| `canvas.w/h` | `_num()` 保留 `640.6` | `.toInt()` → 640 | 画布尺寸不同，缩放全偏 |
| `anchor.x` | 解析时就 `clamp(0,w)` | 也 `coerceIn` | 时机虽同，但 w 已不同 |
| `ms` | `_int()` round | `.toInt()` | 帧时长偏差累积 |

**任务：**

1. 建立共享 fixture 目录 `app/test/fixtures/pet_visual/`，Dart 与 Kotlin 测试**读取同一批文件**。
2. 冻结数值规则（双端一致）：
   - 坐标、尺寸、时长**一律按 `double` 解析**，保留原始精度。
   - 整数字段（`schemaVersion`、`ms`、`startMs`）必须接受 `400.0`，但**遇非整数一律四舍五入到最近整数**（`round`），双端同规则。
   - 拒绝字符串数字（`"400"` 不接受）。
   - 拒绝 `NaN` / `Infinity`。
   - **解析阶段不 clamp**，clamp 只发生在渲染前换算，且不写回解析结果。
3. 双端各自把解析结果序列化为**规范化 JSON**（字段排序固定、数值统一保留 6 位小数），逐字节比对。
4. 覆盖 10 份 fixture：

| fixture | 目的 |
|---|---|
| `minimal.json` | 仅必需字段 |
| `full_three_layouts.json` | 三布局完整 |
| `missing_optional.json` | 缺 `clips` / `expressions` |
| `unknown_layout.json` | 含未知 layout 键 |
| `unknown_clip.json` | 含未知 clip 名 |
| `string_number.json` | `"320"` 形式 |
| `nan_infinity.json` | 非法数值 |
| `schema_2.json` | 不支持的 schemaVersion |
| `zero_size_box.json` | `w=0` 或 `h=0` |
| `fractional.json` | 全字段带小数，验证 round 一致性 |

**允许修改：**
- `app/lib/pets/pet_visual.dart`
- `app/android/.../pet/PetVisual.kt`
- `app/test/pets/` 下新增测试
- `app/android/app/src/test/.../pet/` 下新增测试
- `app/test/fixtures/pet_visual/`（新增）

**禁止修改：** `pet_pack.dart` / `PetPack.kt` 的既有字段语义；`PetLibrary` 导入流程。

**验收：**
- 10 份 fixture 双端规范化输出**完全一致**。
- `fractional.json` 中 `400.7 → 401`（双端同值）。
- `string_number.json` 双端均拒绝该字段并回退默认。
- 旧包（无 `visual`）解析结果**逐字段不变**（用回归快照比对）。

---

### E2｜三布局渲染基础（几何层）

**对应风险：** R08 的工程部分、R26 的前置

**任务：**

1. Dart 侧新增 `LayoutGeometry`：给定 `PetLayoutSpec` + 目标高度（dp）+ DPR，输出：
   - 缩放比
   - 画布绘制矩形
   - contentBox 屏幕矩形
   - hitBox 屏幕矩形
   - anchor 脚点屏幕坐标
2. Kotlin 侧新增同语义 `LayoutGeometry.kt`，**与 Dart 使用同一套公式**。
3. 三布局各自独立锚点，**不得共用**。
4. 布局切换时以脚点（anchor + baseline）为不变量，验证切换前后脚点位移为 0。

**占位素材规则（硬性）：**

- 占位素材必须带显式标记：`pack.json` 中 `"placeholder": true`，且 packId 以 `placeholder-` 开头。
- 占位素材**只能**用于几何单测与开发预览，**不得**进入 golden 基线，**不得**随 APK 发布。
- 代码中若检测到 `placeholder: true` 且为非 debug 构建，应在加载处打日志拒绝（仅日志，不影响旧包）。

**允许修改：**
- 新增 `app/lib/pets/pet_layout_geometry.dart`
- 新增 `app/android/.../pet/LayoutGeometry.kt`
- 新增对应测试

**禁止修改：**
- `PetStage` / `PetView` 的现有绘制逻辑（E2 只交付几何函数，不接线）
- `PetSheets` / `PetSprites` 的加载逻辑

**验收：**
- 12 条几何用例（3 布局 × 4 DPR）双端结果一致（误差 < 0.01）。
- 脚点不变量测试通过。
- 未修改任何既有渲染文件（`git diff --name-only` 可证）。

---

### E3｜原生动画生命周期与 clipToken 机制（v3-final）

**对应风险：** R02、R28、R29、R30、R31、R32、R33、R34

**裁决（历史 v3-final；S8 状态修订见下）：**

- **B1-a**：只建立机制，token 可空，本轮不新增生产调用事件。
- **B2-a**：本轮只做原生阶段 1–3；Dart 阶段 4 挂起。
- **B3**：无身份旧路径完全保持原有时序。

**S8 状态修订（2026-12-16，`feat/pet-integration-prep`）：** 上述 B2-a“Dart 阶段挂起/不存在”已被后续阶段取代：S3 建立 `clip_identity.dart`/`run_generation.dart`；S4 建立 `clip_done.dart`/`clip_protocol.dart` 与严格六键 status 解析；S5 建立 `OverlayClipRuntime`/`overlay_clip_binding.dart`/`pet_overlay_bridge.dart`；S6 建立 Native `ClipRequestBroker`、typed `requestClip` 与 `onClipRequestSettled`；S7 加入 `windowEpoch` 与 Companion 接管保护；S8 补齐 Native 六键状态快照（`NativeStatusSnapshot.kt`、`activeClipToken`/`clipClockRunning` 来自真实 `PetPlayer`、`windowEpoch` 来自 S7）并修复此前缺六键导致 Dart fail-closed、真实 `requestClip` 只能 tokenless fallback 的阻塞。自动化含 Kotlin 状态/时钟/接线测试、Dart 严格解析与 runtime 授权回归，以及共享 `app/test/fixtures/native_status_sample.json`。仍未接入新 `PetPresentationController`/Presentation/Renderer；真机、双 Engine、Companion WebView、Android instrumentation 未验证；E3 全链路、Phase 2/4 不得宣布完成。

**任务（E3-Native，本轮实施）：**

1. `ActiveClip(clipToken, runGeneration)` 纯 Kotlin 身份对象；原生不生成 token；token 用 `isNullOrBlank()` 拒绝 null/空串/纯空白并保留原值；generation 严格接受 `Byte`/`Short`/`Int`/`Long` 且 `> 0`，拒绝浮点/NaN/Infinity/String/Boolean/BigInteger。
2. `PetPlayer.react()` 增加可选 `ActiveClip?`；`setState()` 签名与语义不变。
3. tokenized one-shot 到末帧返回 `Frame.pending`，宿主 `show()` 成功且窗口有效后调用 `confirmShown()`，才产生一次 `ClipEnd(NATURAL)`。
4. `endReaction(): ClipEnd?` 返回取消事件；无身份返回 null，由调用方决定是否发送。
5. `ClipFrameCoordinator` 统一 `tick()` / `drawStill()` 的显示、确认、补帧、重试与调度；pending 与 base 帧各自 100 ms 间隔、最多 20 次总尝试（含首次失败），超限写诊断（`clip_pending_abandoned` / `clip_base_abandoned`）并停止自动调度；base 帧另有外部 tick/drawStill、sheet 回调、动画变化等恢复入口，不产生第二条 ClipEnd。
6. `startLoop()` 在 `looping == true` 且无有效回调时补一次调度，保证唯一 Choreographer 回调。
7. 拖拽顺序由 `DragReactionSequence` 固定：begin 先 cancelAndPublish 再 startDragReaction；end/cancel 走同一序列；`removeWindows()` / detach 静默丢弃取消事件；drag 保持 tokenless。
8. `PetOverlayPlugin` 经 `dsh/pet_overlay` 发送 `onClipDone {clipToken, runGeneration, reason}`；仅 `ownsProducer(token)` 时发送；发送职责在 `ClipChannelSender`（失败只诊断、不重试）。异步 sheet 回调经 `SheetRequestGate` 绑定请求时 Ticket 与 Loaded。

**任务（E3-Dart，本轮挂起）：**

9. `onClipDone` 显式分发到专用 Stream，不进入 `_actions`；`runGeneration` 优先、`clipToken` 次之校验；只清理视觉字段，不修改 `PetState`。
10. TIMEOUT 只由 Dart 本地定时器产生，不发送 MethodChannel 事件。

**允许修改（本轮）：**
- `app/android/.../pet/FrameClock.kt`、`FrameClockTest.kt`
- `app/android/.../pet/PetOverlay.kt`
- `app/android/.../pet/PetOverlayPlugin.kt`
- 新增纯 Kotlin `ClipEnd.kt`、`ClipFrameCoordinator.kt`、`ClipEventForwarder.kt`、`SheetRequestGate.kt`、`DragReactionSequence.kt`、`ClipChannelSender.kt`
- 对应 JVM 测试（`SheetRequestGateTest`、`ClipIdentityBoundaryTest`、`ClipChannelSenderTest`、`DragReactionSequenceTest` 及扩展的协调器/转发器测试）
- E3 设计、工程范围、风险登记文档

**禁止修改（本轮）：**
- `PetState` / `PetMood` / `PetSignals`
- `OverlayMachine` 的状态转移语义
- `PetSprites.kt` / `PetView.kt`
- Flutter 展示层及 Bridge（阶段 4 挂起）
- 第二阶段正式素材与 Phase 0/1 Renderer

**验收：**
- N1–N21（播放器）、N22–N38（协调器）全部通过；tokenless 时序测试语义不变。
- 事件字段严格符合冻结协议（三键、正整数、仅 natural/cancelled）；旧 Producer 无法向新 Engine 发送。
- JVM 证据：Channel 发送层与 Producer 所有权测试通过；Plugin attach/detach 双 Engine、真实手势、Choreographer/WindowManager 生命周期属于设备级补证，未完成时保持未通过状态。
- 测试基线（2026-12-14 收尾）：Kotlin pet 26 类 283 tests；Dart `test/pets` 442 passed；`flutter analyze` 0 errors / 38 warnings / 1395 infos。
- E3-Native 保持“有条件通过”；不宣布 E3 全链路完成；D11–D15 / X9–X12 的历史“未实施”状态已由 S3–S8 自动化覆盖（真机未验证）；S8 六键状态/时钟与 Native→Dart 授权自动化通过，但设备级与真机验收仍未完成。

---

### E4｜资源导入安全测试

**对应风险：** R13

**任务：** 只补测试，不改业务流程。12 类样本：

1. 解压总量超限
2. 压缩炸弹（高压缩比）
3. 重复 entry 同名
4. ZIP CRC 错误
5. symlink entry
6. 特殊文件（FIFO / device）
7. JSON 嵌套 > 64 层
8. 重复 JSON key
9. 单张 PNG 超尺寸
10. 单包 PNG 总量超限
11. 磁盘空间不足（mock）
12. 安装中断后 staging 残留恢复

**允许修改：** 仅 `app/test/pets/` 与 `app/android/app/src/test/.../pet/` 下新增测试文件。
**禁止修改：** `pet_library.dart`、`pet_archive.dart`、`pet_pack_validator.dart`、`PetPack.kt` 的校验逻辑。

**验收：** 12 条用例全部按预期拒绝/恢复，且临时目录无残留。若某条发现真实缺陷，**停止该项并单独报告**，不自行修业务代码。

---

### E5｜CI 治理

**对应风险：** R17、R16

**任务：**

1. `workflow_dispatch` 增加 `inputs.compat_check`（`boolean`，默认 `false`）。
2. 兼容基线步骤条件改为 `startsWith(github.ref, 'refs/tags/v') || inputs.compat_check`。
3. 桌宠测试步骤明确标注为硬门槛；`continue-on-error` 逐个核查并移除（除非有书面理由）。
4. Kotlin 测试数量从 XML 统计并输出到日志。

**允许修改：** `.github/workflows/android.yml`
**禁止修改：** 构建产物路径、签名配置、发布流程。

**验收：** tag 构建必跑兼容检查；手动构建默认跳过、勾选后执行；日志含 `pet tests: N passed`。

---

### E6｜构建版本取证

**对应风险：** R18

**任务：** 执行 `gradle buildEnvironment` 与 `gradle :app:dependencies` 关键片段，记录 Kotlin 插件**真实生效版本**，写入报告。
**禁止：** 修改任何版本号。若发现 2.4.0/2.4.10 矛盾，只记录，不修。

**验收：** 报告附命令输出原文。

---

## 2. 冻结范围（本轮不碰）

沿用 06 号 §1.3，并补充本轮特有：

| 冻结项 | 说明 |
|---|---|
| `pet_signals.dart` / `pet_mood.dart` | 业务语义，一行不改 |
| `PetMoodController` 优先级 | 不改 |
| `pet_library.dart` / `pet_archive.dart` / `pet_pack_validator.dart` | 校验逻辑不改，只加测试 |
| `AndroidManifest.xml` | 不改 |
| `WindowManager` flags | 不改 |
| 悬浮窗权限流程 | 不改 |
| Overlay Service 类型与生命周期基础设施 | 不改 |
| `PetStage` / `PetView` 现有绘制与手势 | E1–E6 不接线，只交付可被调用的纯函数/接口 |
| `pack.json` 既有字段语义 | 只增可选键 |
| 旧宠物包资源与行为 | 零改动 |
| `pubspec.yaml` 依赖 | 不新增依赖 |
| 素材文件 | 不创建、不替换、不内置正式素材 |

---

## 3. 占位素材与正式素材的接口关系

这是本轮最关键的设计约束：**占位素材与正式素材必须走同一条代码路径，只换数据不换逻辑。**

```
                    ┌─────────────────────────┐
                    │  pack.json.visual        │  ← 同一 schema
                    └───────────┬─────────────┘
                                │
              ┌─────────────────┴─────────────────┐
              │                                   │
   placeholder: true                    placeholder 缺省/false
   packId: placeholder-*                packId: 正式 id
              │                                   │
              ▼                                   ▼
   ┌──────────────────┐              ┌────────────────────────┐
   │ 几何单测 / 开发预览 │              │ 正式渲染 + golden 基线   │
   │ 不进 golden        │              │ 随 APK 发布             │
   │ 不随 APK 发布      │              │                        │
   └──────────────────┘              └────────────────────────┘
              │                                   │
              └─────────────┬─────────────────────┘
                            ▼
                  同一套 LayoutGeometry
                  同一套 clipToken 生命周期
                  同一套 解析规则
```

**结论：** Phase 0 正式素材到位后，接入动作仅为：

1. 把正式素材按 `pack.json.visual` 规范打包。
2. 移除 `placeholder` 标记。
3. 用正式素材重新生成 golden。
4. 重跑 Phase 1 验收。

**不需要**改协议、不需要改几何代码、不需要改播放器。这是本轮"骨架施工"的核心价值。

---

## 4. 与 06 号阶段顺序的关系

| 06 号 Phase | 本轮覆盖的部分 | 本轮**不**覆盖的部分 |
|---|---|---|
| Phase 0 | 协议冻结（E1）、导入安全测试（E4） | 正式素材、授权、发行方式、三布局真实资源 |
| Phase 1 | 几何函数（E2） | 真实渲染接线、正式 golden |
| Phase 2 | clipToken 生命周期（E3） | 状态优先级完整回归（依赖 E2 接线） |
| Phase 3 | — | 全部 |
| Phase 4 | — | 全部 |
| Phase 5 | CI 门禁（E5）、版本取证（E6） | 真机、内存、APK 最终验收 |

**因此：** 本轮的完成**不等于**任何 Phase 的完成。Phase 0 正式门禁仍关闭，Phase 1 的 golden 验收仍无法进行。每份交付报告必须写明这句话。

---

## 5. 本轮验收总口径

一轮任务只有在下列全部成立时才可报"完成"：

1. 每项任务有独立提交，提交信息标明 E 编号。
2. 每项任务有可复现的测试输出（命令 + 数量）。
3. `git diff --name-only` 与"允许修改"清单完全吻合，无越界文件。
4. 冻结文件逐字节未变（用 `git diff` 证明）。
5. 旧包回归通过（无 `visual` 的 pack 解析结果不变）。
6. 未新增依赖、未改 Manifest、未改 Gradle。
7. 明确写出"本轮不等于 Phase 0/1 完成"。

**遇到以下情况立即停止该项并报告：**
- 需修改冻结模块。
- 测试发现真实业务缺陷（如导入校验真有漏洞）。
- 双端公式无法在不改冻结文件的前提下对齐。

---

## 6. 本轮提交计划

| 批次 | 内容 | 预计提交 |
|---|---|---|
| 第 1 批 | E1 双端解析一致性 + E5 CI 治理 + E6 版本取证 | 3 个提交 |
| 第 2 批 | E2 三布局几何 | 1 个提交 |
| 第 3 批 | E3 clipToken 生命周期 | 1–2 个提交 |
| 第 4 批 | E4 导入安全测试 | 1 个提交 |

每批完成后单独报告，不合并批次提交。
