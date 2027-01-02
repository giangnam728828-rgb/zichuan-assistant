# 桌宠模块风险登记表

**版本：** v6（R01–R35）
**日期：** 2026-12-16
**适用基线：** `ui-chuan-shui@98fe46b8` + `feat/pet-p1-p7@1988ab5b`
**编号规则：** 按 06 号方案 §10 保留 R01–R26 原始编号，新增 R27；E3 实施前审计新增 R28–R31；E3 Native 收尾审计新增 R32–R34；**不采用** 05 号报告的重编号。

> **条文说明：** R01–R26 的编号与主题按 06 号方案 §10 映射表对齐；条文表述为本次基于代码实测重建。若与 03 号 `DESKTOP_PET_RISK_REGISTER.md` 原文措辞不一致，以 03 号原文为准，编号以本表为准。

> **状态口径：** 写清设计 ≠ 风险解除。本表"已解除"必须同时具备：代码证据 + 自动化测试证据 + （必要的）真机证据 + commit SHA + 测试记录。当前 **已解除 = 0 条**。S8 的自动化证据不能替代真机/设备级验收。

---

## 状态分布

| 状态 | 条数 |
|---|---|
| 阻塞（待人工决策） | 1 |
| 等待实现 | 11 |
| 等待自动化测试 | 4 |
| 等待真机验证 | 6 |
| 部分实现 / 待补完 | 4 |
| 已核实（本机，未流程化） | 1 |
| **已解除** | **0** |

---

## R01｜业务状态与展示状态再次混淆

- **严重程度：** 高
- **阶段：** Phase 2 / 3 / 4
- **风险内容：** 为实现新视觉而在展示层复制一套任务判断，形成第二套 reducer；或让 Adapter 订阅 `HostEvents` / `ChatAlert` / `Session`，导致同一状态两个来源。
- **当前状态：** 设计已明确 / 模型已实现 / **渲染未消费**
- **证据：**
  - `pet_presentation.dart` 为纯投影，无 `ref.watch`、无 `Stream`、无 `Timer`。
  - `grep -n "PetPresentationState" app/lib/ui/pets/pet_stage.dart` → 仅 1 处 `noteTap()`。
- **解决方案：** 唯一链路 `PetSignals → PetMoodController → PetState → PetPresentationAdapter → PetPresentationState → Renderer`。Adapter 只接受前四者作为入参，不持有订阅。
- **验收方法：** 架构测试——`pet_presentation*.dart` 中禁止出现 `HostEvents`、`ChatAlert`、`Session`、`StreamSubscription`；PetStage 只 `watch` presentation，不新增业务监听。
- **残余风险：** 目前 Renderer 未接入，等于"新状态没人用"，风险尚未真正暴露。

---

## R02｜旧动画回调覆盖新片段

- **严重程度：** 高
- **阶段：** Phase 2
- **风险内容：** one-shot 动画（Tap / Success / Error / Sparkle）的结束回调延迟到达，把已经切换的新片段状态改回旧值；或回调直接写业务状态。
- **当前状态：** 设计已明确 / 机制已建 / **等待实现**
- **证据：**
  - `ClipTokenSequence.next()` 与 `ClipTokenSequence.accepts()` 已实现并有单测。
  - `pet_presentation_controller.dart` 的 `endTap(String token)` 已定义，但**唯一调用者是内部 600 ms `_tapTimer`**，不是真实播放结束通知。
  - 历史：Kotlin `PetPlayer` 曾无 token 参数；S6–S8 已接入 `ActiveClip`、Broker、`requestClip`/`onClipRequestSettled`/`onClipDone` 与 Dart `OverlayClipRuntime`（真机未验证，风险未解除）。
- **解决方案：**
  1. Kotlin `PetPlayer.react()` 增加可选 `ActiveClip(clipToken, runGeneration)`；**`setState()` 不增加 token**（主状态不产生结束事件）。
  2. tokenized one-shot 末帧进入 pending，宿主确认显示后经 `dsh/pet_overlay` 回传 `onClipDone {clipToken, runGeneration, reason}`。
  3. 回调**只**更新视觉字段（`overlayClip`、`clipStartedAtMs`），不得触碰 `PetState`。
  4. 600 ms timer 只作为 Dart 本地 TIMEOUT 兜底，不得作为主路径，也不产生 `natural` 语义。
- **验收方法：** T-Success-Interrupt（Success 未播完即开新任务）、T-Stale-Callback（旧 token 延迟到达）、T-Cancel（取消后旧回调到达）。
- **限制：** 在 Kotlin 侧回调未接通前，本风险**不视为已缓解**。

---

## R03｜双宿主同时驱动动画 / producer 交接残留

- **严重程度：** 高
- **阶段：** Phase 4
- **风险内容：** App 内 `PetStage` 与 Overlay `PetView` 同时推进帧，导致 CPU 翻倍、状态抖动；或旧 Engine detach 后仍能推送。
- **当前状态：** 部分实现 / 等待真机
- **证据：**
  - `PresentationGate.owns(token)` 已在 `PetOverlay.push()` 中生效，`PetOverlayPlugin` 的 `push` 分支亦校验 `producerToken`。
  - `attach()` / `detach()` 会重置 `producer`、`lastRevision`、`hasRevision`。
  - **未验证**：两台宿主同时可见时的帧推进归属。
- **解决方案：**
  1. 沿用现有 `OverlayMachine` / `OverlayProducerOwner` / `PetOverlayPlugin`，不新建 Engine。
  2. 规则：同一只桌宠同一时刻只有一个活动可见宿主推进动画。
  3. 不可见宿主立即 `FrameClock.stop()`。
  4. 旧宿主 detach → token 失效 → 迟到推送被 `owns()` 拒绝。
- **验收方法：** 前后台切换 30 次无双重帧推进；旧 Engine 推送返回 `overlay_detached`；`dumpsys SurfaceFlinger` / 帧计数对比。
- **真机依赖：** 必须真机，单测无法证明。

---

## R04｜同会话快速重试缺乏权威 attemptId

- **严重程度：** 高
- **阶段：** Phase 2 / 5
- **风险内容：** 同一会话内两次执行无间隙衔接，`runGeneration` 不变，导致第二次执行沿用第一次的"已成功/已失败"视觉。
- **当前状态：** 设计已明确（带限制）
- **证据：** `PetSignals → PetMood` 链路无 `attemptId`、无执行序号。`runGeneration = hash(host|sessionId|runStartedAtMs)`，只能在观察到 `running: false→true` 边时变化。
- **解决方案：**
  1. **不伪造** `taskId` / `attemptId`。
  2. 无 `running` 边时不产生新 generation，保持 0 或沿用原值。
  3. 兜底由 `presentationRevision`（乱序快照）、`clipToken`（片段实例）、`producerToken`（宿主所有权）三层独立门控承担；**`onClipDone` 不带 revision**。
  4. 若确需精确识别，向上游提 `attemptId` 需求——属冻结模块，须单独立项。
- **验收方法：** T-NoRunningEdge（无 running 边不得虚构实例）；T-Retry（可观测的重试产生新 generation）。
- **禁止：** 对外声称"同会话重试已彻底解决"。

---

## R05｜`attention` 生产者语义漂移

- **严重程度：** 高
- **阶段：** Phase 2
- **风险内容：** `attention` 当前唯一生产者是 done 事件，故可映射 Success。若未来新增第二个生产者（例如普通提示），会误报成功。
- **当前状态：** 已实现 / 等待自动化测试（架构不变量）
- **证据：** `pet_mood.dart` 中 `attention` 仅由 done 分支产生（基线核查结论）。`pet_presentation.dart` 对 `attention` 设了守卫。
- **解决方案：**
  1. 保留 `attention → success` 的**生产者守卫**，不按名字推断。
  2. 守卫条件无法满足时回退 `working + legacyAnim`，不报 Success。
  3. 新增架构测试：`attention` 生产者集合必须恰为 `{done}`。
- **验收方法：** 架构不变量测试 + 人为注入第二生产者的失败用例。
- **残余风险：** 若上游语义变化而无人更新测试，仍可能漏报。

---

## R06｜Error 粘滞与清除条件不闭环

- **严重程度：** 高
- **阶段：** Phase 2 / 4
- **风险内容：** 短暂错误提示被当成永久失败（过度粘滞），或真实失败被动画结束回调自动清除（粘滞不足）。
- **当前状态：** 部分实现
- **证据：** Adapter 使用 `unseen[failed]` 判定粘滞，而非延长 4.8 s flash；但"用户查看 / 失败卡片清理 / 重试 / 会话切换"四条业务解除路径**未全部验证**。
- **解决方案：** 粘滞只由**真实 failed 语义**支撑；视觉结束不得清除；四条业务路径逐一列明并测试。
- **验收方法：** T-Error-Sticky（真实失败持续展示）、T-Error-Clear（四条路径各自清除）、T-Error-Flash（短暂提示不得粘滞）。

---

## R07｜新旧协议交错 / revision 乱序

- **严重程度：** 高
- **阶段：** Phase 2 / 4
- **风险内容：** 旧 Dart 侧发 `push(PetState)`、新侧发 `pushPresentation()`，两类消息交错；或 revision 乱序覆盖新状态。
- **当前状态：** 已实现 / 等待自动化测试扩展
- **证据：**
  - `PresentationGate.accept()`：`revision == null` 仅在 `!hasRevision` 时通过（向后兼容旧发送方）。
  - `revision <= lastRevision` → 丢弃。
  - `PetPush` 对 `schemaVersion != 1` 整体忽略新块，仍读 `state`。
- **解决方案：** 保持上述三条规则；补 Dart↔Kotlin 交错序列测试。
- **验收方法：** 按 `1 → 2 → 2 → 1` 推送，结果应为"接受 1、接受 2、丢弃重复 2、丢弃回退 1"；旧协议无 revision 消息在新协议之后应被拒。

---

## R08｜正式素材缺失，Visual 未成为两端绘制输入

- **严重程度：** 高
- **阶段：** Phase 0 / 1
- **历史快照（2027-01-02 补注）**：R08 的空列表和缺包证据来自当时的资源审计。现行唯一内置项为知川桌宠（Zichuan Mascot），不恢复 Deepy、鲸娘等上游受限美术；这不代表 R08 的其他风险已解除。见[宠物规格](../design/pets.md)和[设置首页](../design/settings-ia.md)。
- **风险内容：** 无 Standing / Clipboard / Typing 正式资源，新协议解析出来却无人绘制，最终"做了协议没做桌宠"。
- **当前状态：** **阻塞（待人工决策）**
- **证据：**
  - `builtInPets = <String>[]`（`pet_prefs.dart:17`）。
  - 全仓无正式 `pack.json`（仅 `android/app/src/test/resources/pets/test-pet-{a,b}`）。
  - `artwork/pets/zichuan-q|zichuan-duo` 只有源素材与构建设计文件，无发行包。
  - 无 `android_desktop_pet_assets.zip`（全仓 0 个 zip）。
  - `PetVisual` 在两端均无 Renderer 消费者（见 R01 证据）。
- **解决方案：** 需先确认四件事——素材来源、授权范围、是否内置、首启是否默认有宠物。之后按 Phase 0 规范化为 `pack.json.visual` + 扁平常量命名 PNG。
- **验收方法：** 三布局齐全、clip 引用有效、SHA-256 清单完整、双端 fixtures 一致。
- **阻塞说明：** 06 号方案 §3.2 禁止编码 AI 自行决定素材来源与授权。**此项不解除，Phase 0 不得启动。**

---

## R09｜floating 迁移与旧 dock 兼容

- **严重程度：** 高
- **阶段：** Phase 4
- **风险内容：** 迁移丢失用户原有位置；或旧包被误迁移，破坏吸边行为。
- **当前状态：** 已实现 / 等待真机
- **证据：** `PetPositionResolver.migrate()` 有单测；`adoptPosition()` 仅在 `pack.visual != null` 时执行，旧包 `freePositioning = false` 且不写 `positionV2`。
- **解决方案：** 一次性迁移、旧键只读、`migrationState` 记录状态、损坏值回退默认。
- **验收方法：** 迁移前后位置偏差在阈值内；旧包升级后仍吸边；删除 `positionV2` 可回滚。
- **遗留：** 宠物删除时 `positionV2` **未清理**（待 Phase 4 补）。

---

## R10｜perch 与 floating 混用同一坐标

- **严重程度：** 中高
- **阶段：** Phase 3 / 4
- **风险内容：** 把两个 surface 当成同一份坐标同步，导致 App 内角色跳位或 Overlay 位置被覆盖。
- **当前状态：** 设计已明确
- **证据：** Dart 用 `pet.position.v2`（`surface: perch`，`ySource: derived`）；Kotlin 用 SharedPreferences `positionV2`（`surface: floating`）。两套存储互不相通。
- **解决方案：** 明确"不同步"，各自独立映射；只在协议字段层共用结构。
- **验收方法：** App 内拖动后 Overlay 位置不变，反之亦然。

---

## R11｜手势取消 / Tap / DragEnd 语义不完整

- **严重程度：** 中高
- **阶段：** Phase 3
- **风险内容：** CANCEL 误提交位置；拖后 UP 误触发 Tap；多指/失焦/系统抢占未覆盖。
- **当前状态：** 部分实现
- **证据：**
  - Flutter：`Listener(onPointerCancel)` 标记 + `addPostFrameCallback` 延迟一帧提交，已有 1 条测试通过。
  - Kotlin：原本即"取消回退"，未改动。
  - **未覆盖**：多指、失焦、系统手势抢占。
- **解决方案：** 保留现方案为兜底；补充多指与失焦测试；Flutter 不新增双击。
- **验收方法：** 单击 / 双击 / 长按 / 拖动 / CANCEL / 拖后 UP 六项两端各自测试；阈值各自独立（Flutter 6 px 与 Android `ScaledTouchSlop` 不要求相同）。

---

## R12｜透明区域与触摸穿透

- **严重程度：** 高
- **阶段：** Phase 4 / 5
- **风险内容：** 角色透明区拦截其他应用触摸；或本体点不到。
- **当前状态：** 等待真机验证
- **证据：** `PetView` 有 `getChildAt(0)?.layout(-box.left, ...)` 的 hitBox 处理（`PetView.kt:164`），但新 layout 的 hitBox 尚未接入。
- **解决方案：** hitBox 由 layout 规格驱动；**不擅自改** `WindowManager` flags。
- **验收方法：** 真机点击本体、气泡、菜单；滑动其他应用验证透明区穿透。

---

## R13｜ZIP / JSON / PNG 导入安全

- **严重程度：** 高
- **阶段：** Phase 0
- **风险内容：** 压缩炸弹、超大解压量、重复 entry、CRC 错误、symlink、JSON 深嵌套、超大 PNG 解码。
- **当前状态：** 等待自动化测试
- **证据：** `PetLibrary` / `PetArchive` / `PetPackValidator` 已有基础校验，但**未针对上述恶意样本建立测试集**。
- **解决方案：** 只补测试，**不改**导入业务流程。发现真实缺陷再单独立项。
- **验收方法：** 12 类恶意样本各一条用例，全部应被拒绝且不留残留目录。

---

## R14｜双端 Bitmap 缓存与内存峰值

- **严重程度：** 中高
- **阶段：** Phase 1 / 5
- **风险内容：** 三布局资源使 Bitmap 内存成倍增长；缓存 key 不含布局导致串图。
- **当前状态：** 等待真机验证
- **证据：** 现有 LRU 与 budget 是**代码预算**，非实测数据。
- **解决方案：** 缓存 key 含 `packId + layout + size + resourceVersion`；不可见即释放；低内存降级。
- **验收方法：** 分别记录 Java / Native / Graphics 三类内存；连续切换 30 次无单调上升。

---

## R15｜Service / Engine 生命周期与重建

- **严重程度：** 高
- **阶段：** Phase 4 / 5
- **风险内容：** Service 重建后沿用旧快照；Engine detach 后残留窗口；权限撤销后状态不一致。
- **当前状态：** 等待真机验证
- **证据：** `attachProducer()` → `PresentationGate.attach()` 会重置 revision 状态，逻辑正确；**真机未验证**。
- **解决方案：** 重建时清空快照、等待新推送、one-shot 不补播、位置从权威存储重读。
- **验收方法：** 强杀进程后重启、`am force-stop`、权限撤销再授予、分屏切换。

---

## R16｜CI 与真机交付证据差距

- **严重程度：** 中高
- **阶段：** Phase 5
- **风险内容：** 用 CI success 声称功能可用；golden 被排除；`continue-on-error` 掩盖失败；只报 BUILD SUCCESSFUL 无数量。
- **当前状态：** 设计已明确 / 等待实现
- **证据：**
  - 现有 `android.yml` 的 `Pet module analyze and tests` 曾排除 golden。
  - 桌宠相关步骤**未见** hard gate 声明。
- **解决方案：** 明确"硬门槛 / 非阻塞 / 跳过 / 真机"四类；Kotlin 数量必须从 XML 统计；golden 必须在硬门槛内。
- **验收方法：** 阶段报告附 CI run URL + XML 统计截图/输出。

---

## R17｜tag 专属兼容性检查被削弱

- **严重程度：** 中
- **阶段：** 前置 / Phase 5
- **风险内容：** `5d98c4cf` 把兼容基线检查从 `tag || workflow_dispatch` 改为仅 `tag`，手动构建失去全部兼容性校验入口。
- **当前状态：** 需重做
- **证据：**
  ```diff
  - if: startsWith(github.ref, 'refs/tags/v') || github.event_name == 'workflow_dispatch'
  + if: startsWith(github.ref, 'refs/tags/v')
  ```
- **解决方案：** `workflow_dispatch` 增加 `inputs.compat_check`（默认 `false`），条件改为 `tag || inputs.compat_check`。tag 仍强制。
- **验收方法：** tag 构建必跑；手动构建默认不跑、勾选后跑。

---

## R18｜Gradle / AGP / Kotlin 版本证据矛盾

- **严重程度：** 中
- **阶段：** Phase 5
- **风险内容：** `settings.gradle.kts` 声明 Kotlin 2.4.0，CI 诊断日志显示 2.4.10。真实生效版本不明。
- **当前状态：** 待取证
- **证据：** 两处声明不一致，尚未用 `gradle buildEnvironment` 取证。
- **解决方案：** 取证后再判断；**不得猜测或直接改版本掩盖**。版本升级与桌宠改造分开进行。
- **验收方法：** `./gradlew buildEnvironment` 输出 + CI 日志双向确认。

---

## R19｜气泡、问一句、菜单依赖 `dock.side`

- **严重程度：** 高
- **阶段：** Phase 4
- **风险内容：** 新角色自由停在屏幕任意位置，三个面板仍按 `dock.side`（默认右）展开，可能越界或被遮挡。
- **当前状态：** 等待实现
- **证据：**
  ```
  PetOverlay.kt:1506  气泡     dock.side
  PetOverlay.kt:1679  菜单     dock.side
  PetOverlay.kt:1894  AskPlace.width(pet, dock.side, ...)
  PetOverlay.kt:1896  AskPlace.beside(pet, dock.side, ...)
  ```
- **解决方案：** 新建"方向决策器"：输入角色窗口矩形、hitBox、安全区、面板测量尺寸、IME 高度；输出左/右/上/下候选及 clamp 后位置；优先空间充足、遮挡少、不压角色。旧包继续走 `dock.side`。
- **验收方法：** 角色置于四角与中央，逐个验证气泡尾向、输入框展开方向、菜单扇形方向；含键盘弹出场景。

---

## R20｜APK / Artifact / SHA-256 完整性

- **严重程度：** 中
- **阶段：** Phase 5
- **风险内容：** 把 Artifact ZIP digest 当作 APK SHA-256；或用旧 APK 冒充新构建。
- **当前状态：** 已验证一次（人工）/ 未流程化
- **证据：** 前次构建已记录 APK `5cc7098c…ea86`、ZIP `31c620a3…dac7`，二者不同——确认是两个不同对象。
- **解决方案：** 每次交付都下载 APK、独立算 SHA-256、验 ZIP CRC、验签名、验证书指纹、真机安装升级。
- **验收方法：** 阶段报告附完整校验命令与输出。

---

## R21｜本地工作区状态未知

- **严重程度：** 中
- **阶段：** 全程
- **风险内容：** 远端状态被当作本地状态；未提交改动被覆盖。
- **当前状态：** 已核实（本机）/ 未流程化
- **证据：** 本次检查：`/root/work/base` 在 `feat/pet-p1-p7`，HEAD `1988ab5b`，`git status --short` 为空，ahead/behind `0/6`，无未推送、无未跟踪。
- **解决方案：** 每个阶段开始前执行并记录 §1.1 的十条命令；发现改动先备份为 patch，不 reset / 不 clean。
- **验收方法：** 阶段报告附带命令输出。

---

## R22｜多任务并发与展示优先级

- **严重程度：** 中高
- **阶段：** Phase 2 / 5
- **风险内容：** 多会话同时运行，`PetState` 优先级（error > attention > working > …）在多任务下抖动；一个任务成功覆盖另一个失败。
- **当前状态：** 等待实现
- **证据：** `pet_mood.dart` 有 `petPriority` 排序，但**未针对多会话并发**建立测试。
- **解决方案：** 明确"Error 优先于 Success"，"当前 focus 会话优先于后台会话"；Adapter 只读取既有优先级结果，不自行重排。
- **验收方法：** 两会话并发（一成一败）下展示态稳定；切会话不闪烁。

---

## R23｜多宠物资源缓存乘数

- **严重程度：** 中
- **阶段：** Phase 1 / 5
- **风险内容：** 用户安装多个新角色包，每包三布局，缓存总量按包数线性放大。
- **当前状态：** 等待实现
- **证据：** 现有 LRU 按单包预算设计，未考虑多包三布局。
- **解决方案：** 全局预算 + 单包预算双层；非当前角色只留元数据不留 Bitmap；切换角色时主动释放弃用包。
- **验收方法：** 安装 5 个包并轮换，Java/Native 内存不随切换次数增长。

---

## R24｜折叠屏 / 多显示器 / `displayId`

- **严重程度：** 中
- **阶段：** Phase 5
- **风险内容：** 折叠态展开、外接显示器时坐标参考系变化，位置漂移或越界。
- **当前状态：** 等待真机验证
- **证据：** `PetPosition` 含 `displayId` 字段但**未参与重映射逻辑**。
- **解决方案：** 至少保证单显示器安全 clamp；`displayId` 变化时按比例重映射，异常回中。
- **验收方法：** 折叠屏展开/合拢、投屏切换各一次。

---

## R25｜动态字体与气泡布局

- **严重程度：** 低中
- **阶段：** Phase 4
- **风险内容：** 系统字体放大后气泡/菜单尺寸变化，导致越界或压住角色。
- **当前状态：** 等待实现
- **证据：** `AskPlace.width()` 有 `ASK_MIN_DP` / `ASK_MAX_DP` 约束，未在大字体下验证。
- **解决方案：** 面板按实测尺寸参与方向决策（与 R19 同一决策器）。
- **验收方法：** 字体缩放 1.0 / 1.3 / 1.5 各测气泡与输入框。

---

## R26｜稳定视觉回归基线缺失

- **严重程度：** 中高
- **阶段：** Phase 1 / 5
- **风险内容：** 没有 golden，视觉回归无法证明；用纯色测试图集冒充正式验收。
- **当前状态：** 等待实现
- **证据：** 仓库无 `test/pets/golden/`；CI 未跑 golden。
- **解决方案：** 用**正式素材**生成三布局 golden；stable 渲染环境（固定字体、固定 DPR）；golden 纳入硬门槛。
- **验收方法：** PR 改动导致像素变化时 CI 失败并可人工确认。

---

## R27｜Dart / Kotlin 协议解析不等价

- **严重程度：** 高
- **阶段：** Phase 0 / 1 / 4
- **风险内容：** 同一份 `visual` JSON 在两端解析出不同几何，导致 Flutter 与 Overlay 显示不一致。

| 分歧点 | Dart 默认行为 | Kotlin 默认行为 | 风险 |
|---|---|---|---|
| 数值类型 | `num.toDouble()` | `toDoubleOrNull()` | 字符串数字被静默接受 |
| 取整 | 无 | `toInt()` 截断 | 320.7 → 320 vs 321 |
| 未知 clip | `null` | `null` | 需一致降级 |
| 缺 `anchor` | 继承顶层 | 继承顶层 | 需确认实现一致 |
| `canvas` 缺失 | layout 不可用 | layout 不可用 | 需一致 |
| clamp 时机 | 渲染前 | 渲染前 | 不得写回解析结果 |

- **当前状态：** 等待实现
- **证据：** 两端各自有测试，但**没有共用同一份 JSON fixture 做逐字段比对**。
- **解决方案：**
  1. 建立 `test/fixtures/pet_visual/*.json` 共享目录。
  2. Dart 与 Kotlin 各自解析后输出规范化 JSON（字段名 + 数值），逐字节比对。
  3. 数值一律 `double`，禁止 `toInt()` 截断；字符串数字必须拒绝。
- **验收方法：** 至少 8 份 fixture（正常 / 缺字段 / 未知枚举 / 字符串数字 / NaN / 越界 / 空 layouts / schema 非 1），双端输出完全一致。

---

## R28｜末帧确认缺失导致停帧或重复结束

- **严重程度：** 高
- **阶段：** Phase 2（E3-Native 阶段 1）
- **风险内容：** one-shot 到末帧后直接清除或直接上报，无法区分"已显示末帧"与"尚未显示"；重试/补帧时可能重复发送 NATURAL。
- **当前状态：** E3-Native 实现完成；JVM 测试通过（2026-12-14，26 类 283 tests，0 失败）；待流程归档，未解除
- **证据：** `FrameClock.kt` 原实现 `reaction = null` 无外部信号；`Frame` 无 pending 字段。
- **解决方案：** `Frame.pending` + `confirmShown()` **七条件**校验（reaction 存在、非 still、reactionClip 匹配、reactionPending 匹配、非 loop、anim 同对象、末帧索引）；确认后清除身份，同一实例再次确认返回 null。
- **验收方法：** N1–N3、N10–N15、N23、N31 全部通过。

---

## R29｜show 失败无回调导致角色永久停在末帧

- **严重程度：** 高
- **阶段：** Phase 2（E3-Native 阶段 2）
- **风险内容：** `PetSprites.Loaded.request()` 在 sheet 已缓存或解码失败时不保证回调，pending 帧 show 失败后无人再调度。
- **当前状态：** E3-Native 实现完成；JVM 测试通过（2026-12-14，26 类 283 tests，0 失败）；设备级调度/窗口证据未完成，未解除
- **证据：** `PetSprites.kt:65-82` 的提前 return；`PetOverlay.tick()` 失败分支仅依赖 `request` 回调；审计发现 pending 确认后的 base 帧同样可永久停滞。
- **解决方案：** 协调器自行 100 ms 间隔重试：pending 与 base 帧各自**最多 20 次总尝试（含首次失败，约 1.9 s）**；超限写 `clip_pending_abandoned` / `clip_base_abandoned` 并停止自动调度，不伪造任何结束事件；base 帧保留外部 tick/drawStill、sheet 回调、动画变化等恢复入口；reset 清理计数与调度；同一时刻仅一个有效重试调度。
- **验收方法：** N24、N25、N33、N34、N35、N37、N38 通过；失败路径无第二条 `ClipEnd`；恢复入口可重绘。

---

## R30｜旧 Producer / 销毁路径污染结束事件

- **严重程度：** 高
- **阶段：** Phase 2/3（E3-Native 阶段 2–3）
- **风险内容：** 旧 Engine 的回调可能把事件送进新 Engine；`removeWindows()` 调用 `endReaction()` 可能把销毁误报成用户取消。
- **当前状态：** E3-Native 实现完成；JVM 测试通过（2026-12-14，含 `ClipChannelSenderTest`、`ClipEventForwarderTest`、`OverlayWindowOwnerTest`）；Plugin 双 Engine 设备级验证未完成，未解除
- **证据：** `PetOverlayPlugin.kt` 现有 `onStatus`/`call` 有 producer 门控，但无 `onClipDone`；`PetOverlay.removeWindows()` 丢弃返回值。
- **解决方案：** `onClipDone` 先查 `ownsProducer(token)`；发送层在 `ClipChannelSender`（NOT_IMPLEMENTED/ERROR/异常只诊断、不重试）；销毁/Detach 路径明确丢弃 `ClipEnd`；协调器 tick 前校验 ticket；异步 sheet 回调经 `SheetRequestGate` 绑定请求时 Ticket。
- **验收方法：** N26、N27 与事件转发/Channel/Producer 测试通过；销毁路径零事件；Plugin attach/detach 仍需设备级补证。

---

## R31｜E3 全链路未闭环（Dart Clip 运行时已接入，真机与展示层未完成）

- **严重程度：** 高
- **阶段：** Phase 2/4
- **风险内容：** 若把 Native/Dart 自动化通过表述为 E3 全链路或 Phase 2/4 完成，会掩盖真机验证与新展示层缺失。
- **当前状态：** **部分缓解，未解除**（S3–S8 已实现并接线；真机/S11、新 Presentation/Renderer 未完成）
- **证据（2026-12-16，`feat/pet-integration-prep`）：**
  - 已存在并接线：`clip_identity.dart`、`run_generation.dart`、`clip_done.dart`、`clip_protocol.dart`、`overlay_channel.dart`、`overlay_clip_runtime.dart`、`overlay_clip_binding.dart`、`pet_overlay_bridge.dart`；Native `ClipRequestBroker.kt`、`PetOverlayPlugin.kt`、`PetOverlay.kt`、`NativeStatusSnapshot.kt`。
  - 仍不存在/未接入：`PetPresentationController`、新 Presentation 状态机与新 Renderer；`app/lib/pets/` 无 `*presentation*` 文件。
  - 真机、双 Engine attach/detach、Companion WebView、Android instrumentation 均未执行。
- **解决方案：** 保持唯一 token 生产者（Dart）、权威 runGeneration、专用事件 Stream、不修改 `PetState`；六键状态与窗口/时钟身份继续作为 Native 状态权威；后续阶段按计划接入新展示层并完成真机验收。
- **验收方法：** D11–D15、X9–X12 自动化已有对应测试；仍必须完成 S11 真机/设备级验收并确认新 Presentation/Renderer 接入后，才可考虑解除。

---

## R32｜窗口切换后迟到的 sheet 回调污染新宿主

- **严重程度：** 高
- **阶段：** Phase 2（E3-Native 阶段 2）
- **风险内容：** `PetOverlay.requestSheet` 的异步回调原先在执行时读取当前 `petTicket`；旧窗口请求在旧窗口销毁、新窗口建立后返回时，会通过新窗口的存活检查并触发 `redraw()/restartLoop()`。`loaded` 在窗口重建时复用，`loaded === l` 不能阻断。
- **当前状态：** 已修复（R1）：`SheetRequestGate` 捕获请求时 Ticket 与 Loaded；JVM `SheetRequestGateTest` 5 例通过；设备级窗口切换证据未完成，未解除
- **证据：** 原 `PetOverlay.kt:217` 使用 `alive(petTicket)`；`OverlayWindowOwner.owns()` 校验 generation/entry；`removeWindows()` 不清 `loaded`。
- **解决方案：** 请求发起时捕获 `petTicket`；回调只在 `owns(currentTicket) && owns(requestTicket) && requestLoaded === currentLoaded` 时执行；不新增请求 ID、不改 `Host` 接口。
- **验收方法：** 同窗口通过；teardown 后旧 Ticket 拒绝；新窗口同 Loaded 下旧 Ticket 拒绝；当前 Ticket null 拒绝；新 Ticket 通过。

---

## R33｜pending 确认后 base 帧显示失败导致协调器永久停滞

- **严重程度：** 高
- **阶段：** Phase 2（E3-Native 阶段 2）
- **风险内容：** pending 末帧确认成功后，base 帧 `show` 失败只调用 `requestSheet` 且不排重试；`PetSprites.request()` 解码失败不回调，导致 `looping=true, frame=null` 永久停帧。
- **当前状态：** 已修复（R3）：base 帧独立有限重试与恢复入口；JVM N29–N38 通过；设备级调度证据未完成，未解除
- **证据：** 原 `ClipFrameCoordinator.kt:86-91`；`PetSprites.kt:64-82`。
- **解决方案：** `BASE_RETRY_MS=100`、`BASE_RETRY_LIMIT=20`（最多 20 次失败尝试，含首次）；保留 `requestSheet` 加速；`schedule=false` 不自动重试；超限写 `clip_base_abandoned attempts=20` 并停止自动调度；外部 tick/drawStill、sheet 回调、base 动画变化可恢复；reset 清理计数与调度；单调度门控。
- **验收方法：** N29–N38 通过；base 失败 20 次诊断一条、无第二条 ClipEnd、无遗留自动调度、恢复入口可重绘。

---

## R34｜Clip Token 与 runGeneration 协议边界校验不严

- **严重程度：** 中
- **阶段：** Phase 2（E3-Native 阶段 1/3）
- **风险内容：** `ActiveClip.of` 用 `isNullOrEmpty` 接受纯空白 token；`ClipEventForwarder.validate` 用 `Number.toLong()` 将 `3.5→3`、`Infinity→Long.MAX_VALUE` 接受。
- **当前状态：** 已修复（R2）：`isNullOrBlank` + 严格整数类型；JVM `ClipIdentityBoundaryTest` 7 例通过；无设备依赖，待流程归档，未解除
- **证据：** `ClipEnd.kt:14-16`；`ClipEventForwarder.kt:52-53`。
- **解决方案：** token 统一 `!isNullOrBlank()` 且保留原值；generation 只接受 `Byte`/`Short`/`Int`/`Long` 且 `>0`，拒绝 Float/Double（含 7.0/3.5/NaN/±Infinity）、BigInteger、String、Boolean、null；payload 精确三键。
- **验收方法：** `ClipIdentityBoundaryTest` 全部边界值与现有 `ClipEventForwarderTest` 通过；`Long.MAX_VALUE` 可接受。

---

## R35｜Native 状态缺少六键导致 Dart fail-closed 授权阻塞

- **严重程度：** 高
- **阶段：** S5–S8（E3-Dart/跨端）
- **风险内容：** Dart `PetOverlayStatus.fromMap()` 要求六键全部存在且类型严格；S8 前 Native `PetOverlay.status()` 未输出 `statusVersion`/`windowEpoch`/`activeClipToken`/`clipClockRunning`，`companionRendering` 仅在配置 Companion endpoint 时出现。真实 `requestClip` 因此被 Dart fail-closed 拒绝，Broker 只能走 tokenless fallback，tokenized 授权路径实际不可用。
- **当前状态：** **S8 已修复（代码 + 自动化；待 CI/独立验收与真机，未解除）**
- **证据：**
  - S5 `OverlayClipRuntime.applyStatus/handleRequest` 严格检查六键、`windowAttached`、`companionRendering`；缺键即失效授权。
  - S8 新增 `NativeStatusSnapshot`（唯一 `statusVersion` 来源、全内容变化单调递增、MAX 终止哨兵），`PetOverlay.status()` 无条件输出六键；`windowEpoch` 复用 S7 `WindowEpoch`；`activeClipToken`/`clipClockRunning` 来自真实 `PetPlayer`（S8 新增 `updateClock` 冻结/恢复语义，`stopLoop`/`startLoop`/`tick` 已接入）。
  - 自动化证据：`NativeStatusSnapshotTest`、`ClipClockSyncTest`、`S8NativeStatusWiringTest`（生产投影输出与共享样本逐字段相等）、`s8_native_status_test.dart`（同一 `app/test/fixtures/native_status_sample.json` 严格解析/缺键 fail-closed）、`overlay_clip_runtime_test.dart` S8 组（真实 runtime Grant/版本回退/同版本异内容/windowEpoch/MAX/onClipDone）。
- **解决方案：** 保持六键严格合同不放宽；所有 status 走 `PetOverlay.status()` 单一快照路径；`statusVersion` 不因自身递增、MAX 不回绕；tokenless 旧路径不变；真机/设备级验证留待 S11。
- **验收方法：** S8 Kotlin/Dart 自动化 + GitHub Actions（`compat_check=true`、`publish_preview=false`）通过；真机授权与播放仍需 S11 设备证据。

---

## 风险与阶段对应

| Phase | 必须关闭或降级 | 不得带入下一阶段 |
|---|---|---|
| 0 | R08（需人工）、R13、R27 | R08 未解则 Phase 0 不启动 |
| 1 | R14（初测）、R23（初测）、R26 | 无 golden 不得进 Phase 3 |
| 2 | R01、R02、R04、R05、R06、R07、R22、R28、R29、R30、R32、R33、R34 | 无 clipToken 回传不得进 Phase 4；E3-Dart（R31）未接不宣布全链路完成 |
| 3 | R10、R11 | CANCEL 用例失败不得进 Phase 4 |
| 4 | R03、R09、R12、R15、R19、R25 | 面板方向错误不得进 Phase 5 |
| 5 | R16、R17、R18、R20、R21、R24 | 任一未取证不得宣布交付 |
| 6 | 回跑 R08 / R26 | — |

---

## 变更记录

| 版本 | 日期 | 变更 |
|---|---|---|
| v1 | 2026-12-12 | R01–R16 初版（Phase -1） |
| v2 | 2026-12-12 | 增补 R17–R21 |
| v3 | 2026-12-13 | 按 06 号方案 §10 重排为 R01–R26，新增 R27；状态口径改为"证据驱动"，已解除 0 条 |
| v4 | 2026-12-13 | E3 v3-final 定稿：新增 R28–R31（末帧确认、show 失败、Producer 污染、E3-Dart 未闭环） |
| v5 | 2026-12-14 | E3-Native 收尾 R1–R6：R28 改为七条件；R29 扩展 base 帧重试与恢复；R30 补 Channel/Producer 测试；新增 R32–R34（迟到 sheet 回调、base 帧停滞、协议校验） |
| v6 | 2026-12-16 | S8：修正 R02/R31 过期表述（Dart Clip 运行时已接线）；新增 R35（Native 六键状态缺失导致授权阻塞，S8 修复自动化待真机/验收） |
