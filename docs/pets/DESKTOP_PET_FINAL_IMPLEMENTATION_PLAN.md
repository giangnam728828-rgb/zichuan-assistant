# 知川助手 Android 桌宠模块：最终完整实施总方案

**仓库：** `giangnam728828-rgb/zichuan-assistant`

**实际集成主线：** `ui-chuan-shui`

**已核验主线基线：** `98fe46b8b27aa2e634f5ef85910771089fe243e8`

**功能来源分支：** `feat/pet-p1-p7`

**已核验功能分支 tip：** `1988ab5bbc64496dbdb82dec653c6b5ffd560c68`

**设计依据：**
- DESKTOP_PET_REPOSITORY_AUDIT.md
- DESKTOP_PET_INTEGRATION_PLAN.md
- DESKTOP_PET_RISK_REGISTER.md
- DESKTOP_PET_IMPLEMENTATION_ROADMAP.md
- DESKTOP_PET_AUDIT_ADDENDUM.md

**方案性质：** 完整实施计划，不代表已经执行任何代码修改。

**S8 现状修订（2026-12-16）：** 本文档中的基线/“clipToken 未进入播放器、Dart 未接线”等描述属于历史审计时点。当前工作分支 `feat/pet-integration-prep` 已在 S3–S8 实现并接线：Dart `clip_identity.dart` / `run_generation.dart` / `clip_done.dart` / `clip_protocol.dart` / `overlay_channel.dart` / `overlay_clip_runtime.dart` / `overlay_clip_binding.dart` / `pet_overlay_bridge.dart`，Native `ClipRequestBroker.kt` / `PetOverlayPlugin.kt` / typed `requestClip` / `onClipRequestSettled` / `WindowEpoch` / `NativeStatusSnapshot.kt` / 六键 status 与 tokenized 时钟。S8 修复了 Native 缺六键导致 Dart fail-closed 授权阻塞的真实生产缺口。仍未接入新 `PetPresentationController`/新 Presentation/Renderer；真机、双 Engine、Companion WebView、Android instrumentation 未验证。**不得据此宣布 Phase 0/1、Phase 2/4 或 E3 全链路完成。**

---

# 0. 总目标和现状判断

## 0.1 最终目标

在原有桌宠模块基础上，完成一套真正可用、可持续扩展、兼容旧宠物包的新视觉系统。

最终必须具备：

1. Standing、Clipboard、Typing 三种真实布局。
2. Flutter App 内和 Android Overlay 两个宿主的独立渲染能力。
3. 一套权威业务状态来源，避免两端分别解释任务状态。
4. 新展示协议能够真正控制布局、表情、动画片段和动画生命周期。
5. `clipToken`、`runGeneration`、`presentationRevision`、`producerToken` 各自职责明确。
6. 新角色 App 内 perch 位置和 Overlay floating 位置正常。
7. 气泡、问一句和菜单能够根据自由位置选择合适的方向。
8. 旧宠物包继续使用原来的渲染、漫游、吸边和互动行为。
9. 资源导入、验证、缓存、替换和删除安全。
10. 两端视觉回归、自动化测试、CI 和真机验收全部具备证据。
11. 最终 APK 可下载、可校验、可安装和升级。
12. 每个阶段均有独立验收和回滚方案。

## 0.2 当前已经确认的事实

`feat/pet-p1-p7` 相比 `ui-chuan-shui` 有六个提交，但尚未进入实际主线。

目前功能分支已经具备部分：
- PetPresentation 与 PetPresentationAdapter。
- PetVisual 解析模型。
- PetPosition 位置模型。
- PresentationRevisionTracker。
- ClipTokenSequence。
- PresentationGate。
- producer ownership。
- 新旧位置迁移的基础实现。
- 对应的单元测试。

历史审计时点（S1/S8 前）尚未形成生产闭环的部分：

- Flutter PetStage 仍然通过旧 PetState、PetPack.animFor() 和 PetSprite 绘制（新 Renderer 仍未接入）。
- Android PetOverlay.retarget() 仍然通过旧 state/tier 和 PetAnimation 选择动画。
- 新 layout 没有真正控制两个宿主的绘制画布、anchor 和 hitBox。
- 历史：clipToken 曾未进入播放器实例及完成/取消回调；S6–S8 已接入 `ActiveClip`、Broker、Dart `OverlayClipRuntime` 与六键状态，但真机未验证。
- 历史：runGeneration 曾未参与过期回调判断；S3/S5 已实现 `RunGenerationAuthority` 并对接。
- mood 尚未成为 Android 端完整的展示输入。
- 自由位置已经接入角色窗口，但气泡、问一句和菜单仍残留 dock.side 方向依赖。

因此，不得将 P1–P7 的模型、解析器或 CI 成功描述为新桌宠已经完成；S8 只关闭 Native 六键状态与 tokenized 时钟/授权阻塞的自动化缺口，不关闭真机与新展示层。

---

# 1. 实施总原则与冻结边界

## 1.1 主线原则

所有最终生产改动必须以：

`ui-chuan-shui`

为基线。

`feat/pet-p1-p7` 只作为功能实现和设计来源。

禁止：
- 将整个功能分支直接合入主线。
- 直接切换到 main 继续桌宠开发。
- 把功能分支的文件存在误认为 UI 主线已经有对应接口。
- 在未核对最新 HEAD 前继续使用旧基线。
- 未检查本地工作区状态就覆盖或重置代码。

## 1.2 集成原则

六个功能提交必须逐个审核，形成以下判定：

- 原样可保留。
- 部分修改后可保留。
- 需要重新实现。
- 与主线现有实现冲突。
- 不应该进入主线。
- 需要单独授权。

不得机械地 cherry-pick 六个提交，也不得一次性合并整个功能分支。

## 1.3 冻结模块

以下功能继续冻结：

- AI 执行引擎与 Host 业务语义。
- Session 的业务生命周期。
- PetMoodController 的原有业务语义。
- PetSignals 的既有事件来源及含义。
- 宠物包导入、核心验证、安装和删除流程。
- AndroidManifest。
- 悬浮窗权限申请流程。
- Overlay Service 类型和现有生命周期基础设施。
- WindowManager flags。
- 旧宠物包资源和兼容路径。
- 无关的聊天、导航、主题和 runtime。

如实现过程中证明某个冻结模块确实需要修改，必须先提交影响分析：
1. 为什么必须修改。
2. 哪些现有行为会受到影响。
3. 是否有不修改的替代方式。
4. 旧用户数据如何保护。
5. 回滚方式。

没有单独批准，不得越过冻结边界。

## 1.4 统一技术原则

- 业务状态只有一个权威来源。
- 不新建第二套任务状态机。
- Adapter 只负责纯展示映射，不负责订阅业务事件。
- Dart 与 Kotlin 使用一致的协议规则。
- 新旧宠物包必须有明确分流。
- 用户位置与动画位移必须分离。
- 布局变化不能偷偷覆盖用户位置。
- 动画结束不得反向修改业务状态。
- 旧回调不能覆盖新任务、新片段或新宿主。
- 缓存必须有明确上限和生命周期。
- 用户可见行为必须有自动化回归和真实验收。

---

# 2. 集成前置阶段：完整基线确认与 P1–P7 取舍

本节不属于 Phase 0–6，不新增官方 Phase 编号。

本阶段只完成集成准备，不接入用户可见的新桌宠功能。

## 2.1 基线与工作区确认

执行前必须记录：

- 远端 UI 主线 HEAD。
- 远端功能分支 HEAD。
- 六个提交 SHA。
- 共同祖先。
- UI 主线新增提交。
- 当前编码环境的本地分支。
- 本地 HEAD。
- git status。
- ahead/behind。
- 未提交和未推送改动。

GitHub 远端状态不能代替本地 git status。

若本地有改动，先建立备份或形成可恢复的 patch，不允许直接 reset、clean 或覆盖。

## 2.2 六个提交逐项审查

必须逐个形成集成记录：

| 提交 | 内容 | 审查重点 |
|---|---|---|
| 8e5ca335 | Phase -1 设计文档 | 设计结论是否仍符合当前主线 |
| 7117684b | P1/P7 展示投影和三布局协议 | 生产消费者是否真实存在 |
| 22e85e6f | P2/P3/P4 执行实例、版本、生产者门控 | Token 生命周期和宿主竞态 |
| d10e8762 | P5/P6 位置模型、关闭漫游、拖动取消 | 新旧位置和手势兼容 |
| 5d98c4cf | CI 兼容基线调整 | CI 门禁是否被意外削弱 |
| 1988ab5b | Overlay 自由停留和旧 dock 迁移 | 自由位置、旧包兼容和外围面板定位 |

每个提交都必须核对：
- 父提交和变更内容。
- UI 主线对应文件。
- 是否有后续提交覆盖或修正。
- 单元测试是否只证明模型，而没有覆盖生产使用。
- 是否引入新的依赖和兼容问题。
- 是否能拆成更小的逻辑改动。

最终生成一份文件级迁移清单。

## 2.3 必须先冻结的协议设计

正式实施前必须确认：

### Visual 协议
- schemaVersion。
- layout 命名。
- canvas。
- anchor。
- baseline。
- contentBox。
- hitBox。
- clip。
- mood。
- stateMapping。
- startMs。
- roam。
- 默认值和错误降级规则。

### Token 职责

| 标识 | 唯一职责 |
|---|---|
| runGeneration | 识别可观察到的任务执行实例变化 |
| presentationRevision | 过滤过期展示快照 |
| clipToken | 识别某一次具体动画片段实例 |
| producerToken | 确定原生当前有效的 Engine / Producer |

不得混用。

Dart 的 producerId 不得被当作 Android producerToken。

### 位置设计

确认 App 内 perch 与 Android Overlay floating 是两个独立 surface：

- App 内使用 `pet.position.v2`。
- Android Overlay 使用 `positionV2`。
- 两端不是同一份坐标存储。
- App 内主要保存横向位置，Y 由 perch 派生。
- Overlay 保存自由二维位置。

不强制进行两端坐标同步。

### 同会话重试边界

目前没有权威 attemptId。

不得用时间戳或随机数伪造真实执行实例。

建议保守处理：
- 能观察到新的执行生命周期时，才产生新的 generation。
- 没有足够证据区分两次执行时，不伪造新实例。
- 旧回调仍必须通过 clipToken、producer ownership、revision 等独立门控。
- 需要真正识别同会话快速重试时，再提出上游 attemptId 需求；不得擅自修改 Host/AI 执行协议。

## 2.4 前置阶段交付物

1. 最新基线记录。
2. 六提交集成矩阵。
3. 文件级迁移清单。
4. 最终协议草案。
5. Token 生命周期设计。
6. 新旧包兼容策略。
7. 冻结模块清单。
8. 各阶段测试清单。
9. 风险登记表修订版。
10. 回滚和停止条件。

没有这些结果，不得启动 Phase 0 的生产改造。

---

# 3. Phase 0：资源规范化

**目标：** 建立真正可用、可追溯、可校验的正式桌宠资源包。

**原则：** 不修改桌宠运行时。

## 3.1 资源现状

**历史基线（2027-01-02 补注）**：以下“`builtInPets` 为空 / 默认没有内置宠物”是本计划形成时的资源审计快照，不是当前入口规则。现行唯一内置项为知川桌宠（Zichuan Mascot），不恢复 Deepy、鲸娘等上游受限美术。见[宠物规格](../design/pets.md)和[设置首页](../design/settings-ia.md)。

目前：
- `builtInPets` 为空。
- 默认没有内置宠物。
- 当前 APK 没有正式 Standing、Clipboard、Typing 三布局宠物包。
- 测试夹具和合成图集不属于正式美术交付。

不能把仓库中的源素材目录或测试资源视为已经完成的发行包。

## 3.2 必须先确认资源交付方式

需要明确正式资源采用哪一种方式：

- 随 APK 内置。
- 通过现有 PetLibrary 导入。
- 其他经过明确设计的资源交付方案。

必须确认：
- 首次使用时是否默认存在一只宠物。
- 用户导入的宠物与内置宠物如何共存。
- 正式素材来源和逐项授权。
- 资源更新和版本迁移。
- APK 体积影响。

不能由编码 AI 擅自决定素材来源、授权和发行方式。

## 3.3 三布局资源

至少准备：

1. Standing。
2. Clipboard。
3. Typing。

每种布局必须独立定义：

- canvas。
- anchor。
- baseline。
- contentBox。
- hitBox。

还必须准备：
- idleBreath。
- blink。
- tap。
- clipboardLoop。
- typingScene。
- successEntry。
- errorEntry。
- 其他正式确定的片段。

每个片段必须明确：
- 对应动画。
- 布局。
- 帧数量。
- 帧率或帧时长。
- loop 或 one-shot。
- 是否 overlay。
- 退出与切换规则。

不得擅自把 Typing 场景混入 Standing 图集。

## 3.4 资源文件组织

建议延续既有规范：

`artwork/pets/<character>/`

资源包括：

- pack.json。
- 扁平命名的 PNG。
- pet_visual_manifest.json。
- 资源预览。
- SHA-256 清单。
- 来源和授权信息。
- 离线资源校验报告。

`pack.json.visual` 是运行时视觉协议入口。

构建期 manifest 不应擅自成为新的导入依赖。不能因为增加素材而改变 PetLibrary 当前对 ZIP 内容的筛选和安装约束。

## 3.5 双端协议统一规则

Phase 0 必须冻结 Dart/Kotlin 共用解析规则。

建议：

- schemaVersion 必须明确为整数 1。
- canvas.w/h 必须是正整数。
- anchor、contentBox、hitBox 的坐标和尺寸必须是有限数值。
- box 的 w/h 必须大于零。
- clip.ms 和 startMs 必须是正整数。
- 不允许一端 round、一端 truncate。
- 不接受字符串形式的数字。
- 未知 layout、未知 clip、非法 schema 必须执行相同的拒绝或降级规则。
- 非法 visual 整体回退旧渲染器。
- 无 visual 的旧包完全保留原解析路径。

PetPosition 同样必须统一：
- schemaVersion。
- normalizedCenterX/Y。
- restWidthDp/restHeightDp。
- safeAreaVersion。
- surface。
- ySource。
- origin。
- migrationState。

所有坐标和尺寸必须有限；位置尺寸必须大于零；未知枚举及损坏 JSON 的恢复策略必须一致。

使用同一组 JSON fixtures 驱动 Dart 和 Kotlin 测试。

## 3.6 导入安全测试

现有导入链路和验证逻辑保持冻结。

优先补充恶意样本测试：
- ZIP 解压量上限。
- 压缩炸弹。
- 重复 entry。
- ZIP CRC 错误。
- symlink 和特殊文件。
- JSON 最大深度。
- 重复 JSON key。
- 超大 PNG。
- 解码内存压力。
- 磁盘空间不足。
- 安装或替换中断。
- staging 和旧目录恢复。

除非这些测试发现真实实现缺陷，否则不修改 PetLibrary、PetArchive 和 Validator 的既有业务流程。

## 3.7 Phase 0 验收

- 正式资源存在。
- 授权和来源可追溯。
- 三布局完整。
- 每个 clip 引用有效。
- SHA-256 清单齐全。
- 视觉协议类型规则冻结。
- Dart/Kotlin fixture 结果一致。
- 旧包不受影响。
- 导入安全测试通过。
- 资源交付方式确认。

**回滚：** 移除新增资源和离线工具，不改旧宠物包和用户数据。

Phase 0 未通过，不得进入 Phase 1 的正式视觉实现。

---

# 4. Phase 1：Flutter 与 Kotlin 基础渲染

**目标：** 两个宿主独立地真实显示 Standing、Clipboard、Typing。

**不接入任务状态。**

## 4.1 Flutter 渲染器

在既有 PetStage / PetSprite 体系上扩展，不另建并行的桌宠系统。

要求：
- 读取正式 visual。
- 根据 layout 选择正确画布。
- 正确处理 anchor/baseline。
- 正确使用 contentBox/hitBox。
- 根据 clip 播放对应动画资源。
- 透明区域不扩大点击范围。
- 资源加载失败有安全回退。
- layout 切换保持脚点稳定。

## 4.2 Kotlin 渲染器

扩展既有：
- PetView。
- PetFrames。
- PetSprites。
- PetPlayer。
- FrameClock。

不得另建第二套 Overlay Service 或第二个 Flutter Engine。

要求与 Flutter 端遵守完全相同的几何协议。

布局变化不得造成：
- 错误缩放。
- 角色跳位。
- hitBox 不匹配。
- 空白画面。
- 动画帧错位。

## 4.3 缓存和资源生命周期

缓存 key 必须考虑资源包、布局、尺寸和必要的动画资源版本。

明确：
- 何时解码。
- 何时复用。
- 何时释放。
- 角色切换如何清理。
- Renderer 销毁如何释放。
- 低内存如何降级。

保持已有缓存预算约束，不用简单扩大缓存掩盖资源管理问题。

## 4.4 自动化验收

Flutter：
- 三布局 golden。
- anchor 和 canvas 几何。
- hitBox 边界。
- layout 切换。
- 不同 DPR。
- alpha/透明区域。
- 解码失败回退。

Kotlin：
- 三布局 geometry tests。
- anchor/baseline。
- hitBox。
- layout 切换。
- 缩放和边界。
- 资源解码失败。
- Bitmap 生命周期。

使用真实正式素材生成 Golden，不能用纯色测试图集代替正式视觉验收。

## 4.5 Phase 1 验收

- Flutter 三布局真实显示。
- Kotlin 三布局真实显示。
- 画布和锚点正确。
- 命中框正确。
- 旧包继续旧渲染路径。
- Golden 和几何测试硬性通过。
- 没有资源释放和缓存增长问题。

**回滚：** 关闭新 Visual Renderer 入口，恢复旧 PetSprite / PetView 渲染路径。

---

# 5. Phase 2：展示状态与动画控制

**目标：** 将业务状态安全地映射成展示状态，并让两个渲染器真正消费这些状态。

## 5.1 Adapter

使用唯一的 PetPresentationAdapter。

输入沿用既有：
- PetState。
- PetMood。
- PetSignals。
- PetPack。

输出：
- displayState。
- layout。
- mood。
- overlayClip。
- taskIdentity。
- runGeneration。

Adapter 必须保持纯函数式投影，不另行订阅业务事件。

## 5.2 状态优先级和错误语义

必须验证：
- Idle。
- Waiting。
- Start。
- Working。
- Success。
- Error。

特别检查：
- attention 只有在 reducer 的唯一业务含义确认为 done 时，才能映射 Success。
- 非任务成功的 attention 不得误显示 Success。
- Error 不得因动画结束回调而自动清除。
- 用户查看、失败卡片清理、重试和会话切换都要有明确的业务解除条件。
- 工作状态的不同 phase 不得互相误映射。
- Tap 只改变视觉片段，不得改变任务结果。

如果未来 attention 增加第二个生产者，必须通过架构测试阻止误映射。

## 5.3 动画片段生命周期

必须建立明确流程：

`创建 clip → 播放 → 替换 / 取消 / 完成 → 校验回调 → 更新当前展示状态`

每个动画片段使用独立 clipToken。

要求：
- 新片段生成新 token。
- 替换片段使旧 token 失效。
- 取消片段使旧 token 失效。
- 结束回调必须携带 token。
- 旧 token 回调不得改变新片段。
- loop 片段不能错误触发 one-shot 结束。
- 页面销毁必须释放计时器和回调。
- Timer 只作为必要的安全回退，不能绕过 Token 校验。

当前 endTap() 只有定义，没有完整宿主回调路径。必须设计并接通真正的播放完成/取消通知，不能将 Controller 内部 600ms timer 当成完整的动画生命周期。

## 5.4 执行实例与竞态

runGeneration 必须参与过期任务回调判断。

但是没有权威 attemptId 时，不得宣称已完整解决同会话快速重试。

测试必须覆盖：
- 新任务使旧片段失效。
- 旧任务延迟回调。
- 同会话可观测的结束与重新开始。
- 没有 running false→true 边时的安全行为。
- 切换 Session。
- 切换 Host。
- 快速前后台切换。

## 5.5 Producer 与 Host 所有权

保留现有 producerToken、PresentationGate 和 revision gate。

明确：
- 旧 Producer detach 后失去写入资格。
- 新 Producer attach 后获取新令牌。
- 旧消息不允许改变新宿主状态。
- 重连时重新取得权威快照。
- 不能补播过期 one-shot。
- 同时存在 Stage 与 Overlay 时，明确当前哪个宿主负责动画推进。
- Host 交接不能产生双重动画驱动器。

App Stage 的 focus/global scope 与 Overlay 的 global scope 必须分别定义；共用协议和 Adapter 规则，不代表错误地把不同 scope 的业务快照强行合并成同一份数据。

## 5.6 Phase 2 自动化测试

至少覆盖：
- 状态优先级。
- attention 生产者不变量。
- Error 粘滞。
- Start Timer。
- clipToken 创建、替换、取消、完成。
- runGeneration 失效。
- presentationRevision 重复和乱序。
- producerToken attach/detach。
- 旧、新协议交错。
- Host 交接。
- 旧回调不覆盖新状态。
- Timer dispose。

Dart/Kotlin 必须使用同一份协议样本进行双端测试。

## 5.7 Phase 2 验收

- Adapter 是唯一展示映射来源。
- 两端实际渲染使用新 presentation。
- clipToken 进入真实播放器。
- runGeneration 参与失效判断。
- producer 和 revision 门控有效。
- 没有第二套业务事件订阅。
- 所有错误状态都有确定清除规则。

**回滚：** 禁用新 presentation 路径，继续使用原 PetState 状态推送和旧动画路径。

---

# 6. Phase 3：App 内 PetStage 接入

**目标：** 让 App 内桌宠真正使用新展示协议。

## 6.1 接入要求

- PetStage 必须 watch 正确 scope 的 PetPresentationState。
- 不再仅通过 noteTap() 偶然通知 Controller。
- layout 决定真实显示布局。
- clip 决定播放动作。
- mood 决定视觉表达。
- anchor、baseline、contentBox、hitBox 必须来自对应布局规格。
- 保留页面原有聊天布局。
- 保留 perch 定位。

## 6.2 位置策略

App 内继续使用 perch surface。

- 不改成自由二维舞台。
- 用户拖动只保存 X。
- Y 由 perch 派生。
- 用户位置与动画偏移分离。
- 窗口和布局变化只重新映射显示，不偷偷写回用户位置。
- 新角色关闭自动漫游。
- 旧包保留原漫游行为。

## 6.3 手势要求

- 点击只播放视觉反馈，不改变任务结果。
- 拖动过程中不误触 Tap。
- Drag End 保存位置。
- Pointer Cancel 不提交位置。
- Dragging 后 UP 不得重复触发 Tap。
- 多指触摸、失焦和系统手势抢占需要覆盖。
- 长按菜单保持旧业务语义。

## 6.4 Phase 3 验收

- App 内三布局正常。
- 状态切换正确。
- 拖动稳定。
- CANCEL 不保存位置。
- 点击、连击、长按语义正常。
- 新角色不漫游。
- 旧包原行为正常。
- 聊天布局和滚动交互没有回归。

**回滚：** 关闭新 PetStage 渲染，恢复旧 PetSprite 和位置读取方式，保留旧位置键。

---

# 7. Phase 4：Android Overlay 接入

**目标：** 让现有 PetOverlay 真正使用新展示协议、新 Renderer 和自由位置。

这是整个桌宠模块最需要严格处理生命周期、系统窗口和触摸行为的阶段。

## 7.1 Overlay Renderer

既有 PetOverlay 继续作为唯一 Overlay 宿主。

新协议真正进入：
- PetOverlay.retarget()。
- PetPlayer。
- FrameClock。
- PetSprites。
- PetFrames。
- PetView。

确保：
- layout 控制真实画布。
- anchor 控制窗口对齐。
- contentBox 控制实际绘制区域。
- hitBox 控制触摸区域。
- overlayClip 控制实际动画。
- clipToken 控制片段实例。
- runGeneration 控制任务实例回调。
- presentationRevision 控制消息新旧。
- producerToken 控制宿主所有权。

不能停留在 PetPush.fromMap() 解析字段这一层。

## 7.2 自由位置

继续使用 floating surface。

新角色：
- 松手后自由停留。
- 不自动 EdgeSnap。
- 不使用旧 dock 自动吸边。
- 旋转和窗口重建时从权威位置重新映射。
- SafeArea 变化只做显示 clamp，不写回用户位置。
- 损坏位置使用安全迁移和默认值。

旧宠物包：
- 继续 EdgeSnap。
- 保留 dockSide/dockY。
- 旧交互行为不变。

位置键和迁移必须可回滚。

## 7.3 气泡、问一句和菜单统一定位

新角色的三个面板不能继续把 `dock.side` 当作方向权威。

需要重构或扩展现有几何计算，使其根据以下条件决定位置：

1. 宠物实际窗口位置。
2. 宠物当前 body 和 art 区域。
3. 当前 hitBox。
4. 安全显示区域。
5. 面板实际测量尺寸。
6. 系统栏和 cutout。
7. IME / 键盘可用区域。
8. 面板与宠物的间距。
9. 边界和重叠程度。

为左、右、上、下计算候选位置，优先选择安全空间充足、遮挡少、不与角色冲突的方向，再进行 clamp。

必须统一处理：
- 气泡尾部方向。
- 问一句输入框方向。
- 菜单扇形方向。

旧包继续沿用旧 dock 方向策略。

## 7.4 Overlay 生命周期

必须验证：
- App 前后台快速切换。
- Flutter Engine attach/detach。
- Service destroy/restart。
- 进程回收。
- 权限撤销和恢复。
- Window remove/add。
- 宠物切换。
- 当前 Renderer 替换。
- 回调延迟。
- 多窗口同时存在。

任何时候都不能让旧窗口或旧 Producer 留下有效写入资格。

## 7.5 透明区域和触摸穿透

必须在实际 Android 设备验证：
- 角色本体可以点击。
- 气泡可以操作。
- 菜单可以操作。
- 透明区域不拦截其他应用触摸。
- 系统导航手势正常。
- 窗口边缘没有异常触摸阻挡。

未经独立影响评估，不得随意更改 WindowManager flags。

## 7.6 Phase 4 验收

- 新角色自由停留。
- 旧角色继续吸边。
- 三布局正常。
- Host 交接安全。
- 旧回调无效。
- 气泡、问一句和菜单方向正确。
- 透明触摸区域穿透。
- Service 重建不残留窗口。
- 权限撤销后状态正确。
- 菜单、审批、语音和问一句入口没有回归。

**回滚：** 关闭新 Visual Renderer 和自由定位入口，恢复旧 PetOverlay 状态与 dock 路径。

---

# 8. Phase 5：性能、兼容性与真机验收

**目标：** 用实际设备证明模块可交付。

不能使用 CI success 代替真机验收。

## 8.1 CI 硬门槛

桌宠相关 CI 必须明确区分：
- 硬门槛。
- 非阻塞步骤。
- 跳过步骤。
- 真机测试。
- 发布兼容测试。

Phase 5 的正式验收不接受以下情况：
- Golden 被排除。
- Pet Renderer 测试被排除。
- 桌宠核心测试设置 continue-on-error。
- Kotlin 测试只报告 BUILD SUCCESSFUL，却没有可核对数量。
- 兼容性测试跳过，却称完整发布验证通过。

需要：
- Flutter analyze。
- Dart 桌宠测试。
- Flutter Golden。
- Kotlin JVM 测试。
- 双端协议 fixtures。
- Overlay 生命周期测试。
- Android 构建。
- 签名验证。
- 资源包完整性验证。

Kotlin 测试数量必须从 CI 测试报告或 XML 中明确统计。

Flutter engine widget tests 可以保留独立步骤，但桌宠功能门禁不能依赖 continue-on-error。

## 8.2 工具版本核对

现有审计发现：
- `settings.gradle.kts` 声明 Kotlin 插件 2.4.0。
- CI Flutter 诊断日志显示 2.4.10。

必须先查清真实生效版本。

这属于构建配置证据矛盾，不能猜测或直接改版本掩盖。

Gradle、AGP、Kotlin 的正常升级维护继续单独管理，不与桌宠功能改造混合进行。必要的兼容性修复另行进行影响分析。

## 8.3 真机矩阵

至少覆盖：

- 主力设备。
- 低内存设备。
- 不同 Android API 版本。
- 至少一种国产 ROM。

重要场景：
1. 首次启用桌宠。
2. App 内三布局切换。
3. Overlay 三布局切换。
4. App 与 Overlay 快速切换。
5. 连续任务成功、失败、取消。
6. 多会话切换。
7. 同会话重试边界。
8. 宠物导入和替换。
9. 宠物删除。
10. 横屏。
11. 屏幕旋转。
12. 分屏。
13. 权限撤销和恢复。
14. Service 被系统回收。
15. 强制停止后重启。
16. 菜单、审批和问一句。
17. 键盘打开和关闭。
18. 长时间待机。
19. 低内存压力。
20. 透明区域触摸穿透。

折叠屏和外接显示器可保留为扩展兼容性工作，但至少要保证普通单显示器的安全 clamp。

## 8.4 性能指标

分别记录：

- Flutter/Dart Heap。
- Kotlin/Java Heap。
- Native Heap。
- Graphics/Bitmap。
- CPU 空闲占用。
- 动画帧时间。
- 宠物切换峰值内存。
- 连续切换内存趋势。
- Overlay 长时间运行内存。
- 后台耗电。

已有 LRU 和 Bitmap budget 是代码预算，不是实际性能数据。

## 8.5 APK 最终验收

最终候选 APK 必须：

1. 确认来自最终主线集成提交。
2. 记录完整 commit SHA。
3. 下载 APK 到本地。
4. 独立计算 SHA-256。
5. 验证 ZIP CRC。
6. 验证 APK 签名。
7. 确认签名证书与发布预期一致。
8. 安装到真实设备。
9. 完成覆盖安装和升级测试。
10. 保留构建日志和校验记录。

CI Artifact ZIP digest 不等于 APK 本体 SHA-256。

594MB APK 必须按真实文件处理，不能把 Artifact 大小与单 APK 大小混为一谈。

## 8.6 Phase 5 验收

- 桌宠 CI 硬门槛通过。
- Golden 通过。
- Kotlin 和 Dart 测试数量可核验。
- 真机矩阵通过。
- 生命周期稳定。
- 内存趋势符合预期。
- 触摸穿透正常。
- APK 下载和哈希独立验证。
- 签名和安装升级成功。
- 回滚路径验证通过。

Phase 5 没有通过，不得宣布正式交付。

**回滚：** 关闭新桌宠协议入口，恢复旧包运行路径；保护旧位置和用户资源。

---

# 9. Phase 6：可选美术增强

**目标：** 在核心功能和性能稳定后，进行额外美术增强。

可增加：
- 更多表情。
- 待机动作。
- 特殊互动。
- FX。
- 过渡动画。
- 多角色互动视觉。

禁止：
- 重新设计任务状态机。
- 替换 Overlay 生命周期。
- 更改业务状态语义。
- 用额外动画掩盖布局错位。
- 破坏旧包兼容。

新增任何资源都必须重新经过 Phase 0 校验，并回跑 Phase 1 Golden 和 Phase 5 对应真机测试。

**回滚：** 只回退资源包版本，不改业务状态和宿主架构。

---

# 10. 风险登记表统一规则

保留 03 号报告原始 R01–R26 编号，不得按 05 号报告重新分配已有编号。

按风险实际内容合并新增发现：

| 原风险编号 | 应补充的内容 |
|---|---|
| R03 | 双宿主动画所有权、producer 交接和旧驱动器失效 |
| R04 | 同会话重试缺乏权威 attemptId 的边界 |
| R05 | attention 唯一生产者的不变量测试 |
| R06 | Error 粘滞和业务清除条件 |
| R07 | 旧新协议交错与 revision 门控 |
| R08 | 正式素材缺失、Visual 未真正成为两端绘制输入 |
| R09 | floating 迁移、旧 dock 兼容和位置持久化 |
| R10 | perch 与 floating 独立 surface/store，不要求同坐标同步 |
| R11 | 手势取消、Tap、Drag End 的完整测试 |
| R12 | 透明触摸区域与 WindowManager 穿透 |
| R13 | ZIP/JSON/PNG 导入安全和恶意样本测试 |
| R14 | 双端 Bitmap 缓存和内存峰值 |
| R15 | Service/Engine 生命周期与重建 |
| R16 | CI 与真机交付证据差距，增加 Golden 和测试硬门槛 |
| R17 | tag 专属兼容性检查的发布门禁 |
| R18 | Gradle / AGP / Kotlin 版本支持及实际生效版本矛盾 |
| R19 | 气泡、问一句和菜单仍依赖旧 dock.side |
| R20 | APK、Artifact、SHA-256 和 ZIP 完整性 |
| R21 | 本地工作区状态未知 |
| R22 | 多任务并发和展示优先级 |
| R23 | 多宠物资源缓存乘数效应 |
| R24 | 折叠屏、多显示器和 displayId |
| R25 | 动态字体和气泡布局 |
| R26 | 稳定视觉回归基线 |

新增独立风险：

**R27｜Dart/Kotlin 协议解析不等价**

- 严重程度：High。
- 阶段：Phase 0 / Phase 1 / Phase 4。
- 内容：数值 round/truncate、double/int、未知 clip、字符串数值、未知枚举、clamp 时机。
- 验收：共用 fixtures，双端逐字段实际解析结果完全一致。

新增发现如属于上述已有风险，优先扩展原条目，不得重复创建风险。

风险关闭必须有：
- 代码证据。
- 自动化测试证据。
- 必要的真机证据。
- 对应 commit SHA。
- 测试运行记录。

设计说明写清楚，不等于风险已经解除。

---

# 11. 文档同步和版本管理

四份设计文档当前只存在于功能分支，UI 主线没有对应版本。

集成完成后必须整理唯一的主线文档基线：

- DESKTOP_PET_IMPLEMENTATION_ROADMAP.md。
- DESKTOP_PET_INTEGRATION_PLAN.md。
- DESKTOP_PET_RISK_REGISTER.md。
- DESKTOP_PET_VISUAL_PROTOCOL.md。

同步前先更新文档内容，使其符合真正实施后的代码和测试事实。

不能简单复制旧文档后就宣称文档同步完成。

要求：
- 标记设计版本。
- 标记适用 commit。
- 标记已实现与未实现。
- 标记测试证据。
- 标记已关闭和开放风险。
- 保留历史变更记录。

`DESKTOP_PET_AUDIT_ADDENDUM.md` 可作为审计附件纳入项目文档，但需明确它是审计证据，而不是新的运行时设计规范。

---

# 12. 每阶段统一交付要求

每个 Phase 完成后都必须交付一份阶段报告，包含：

1. 做了什么。
2. 改动文件和关键代码路径。
3. 改动前后行为。
4. 测试项目和真实结果。
5. CI run URL。
6. 对应 commit SHA。
7. APK 信息（若本阶段有构建）。
8. 未解决风险。
9. 兼容性结论。
10. 回滚方式。

编码 AI 不得只报告“已完成”“全部测试通过”。

报告中的测试数量必须能由真实输出验证。

每个阶段必须：
- 控制变更范围。
- 保留独立提交。
- 遵守冻结清单。
- 不覆盖无关本地改动。
- 测试失败立即停留在当前阶段，不得跳过门禁继续下一阶段。

审计 AI 在阶段完成后独立核查：
- 变更是否超范围。
- 生产调用链是否真正接通。
- 测试是否覆盖真实消费者。
- 旧包是否回归。
- 风险是否有证据关闭。

---

# 13. 最终完成定义

以下条件全部满足，才能宣布桌宠模块最终交付：

1. P1–P7 的有效改动已经经过逐提交审查并集成到 UI 主线。
2. 主线有唯一且准确的文档版本。
3. Phase 0 正式素材和授权齐全。
4. Phase 1 两端三布局真实渲染。
5. Phase 2 展示状态和动画生命周期闭环。
6. 新旧协议兼容。
7. 旧任务回调无法覆盖新任务。
8. 新动画回调无法覆盖新片段。
9. 两个宿主没有双重动画驱动器。
10. App perch 与 Overlay floating 语义正确。
11. 新角色自由停留。
12. 旧角色 dock 和漫游行为不回归。
13. 气泡、问一句和菜单定位正确。
14. 透明区域触摸穿透正常。
15. Service 和 Engine 重建安全。
16. 资源导入与验证安全。
17. Flutter Golden 和 Kotlin 几何测试通过。
18. CI 核心桌宠测试为硬门槛并通过。
19. 真机性能和兼容性达标。
20. APK 下载后哈希、签名和安装升级验证通过。
21. 回滚方案真实验证。
22. 最终本地 HEAD、远端 HEAD、工作区状态和所有 commit SHA 可追溯。

任何一项没有证据，都不能将模块标记为最终交付完成。

---

# 14. 给编码 AI 的执行指令

本文件是整个桌宠模块的总实施方案，不是让编码 AI 一次性修改所有模块。

执行方式：

1. 先完成集成前置阶段，形成逐提交取舍清单。
2. 之后严格按 Phase 0 → Phase 1 → Phase 2 → Phase 3 → Phase 4 → Phase 5 → Phase 6 实施。
3. 每个 Phase 只执行本阶段范围内的工作。
4. 每个阶段必须有明确验收、回滚和证据。
5. 阶段门禁未通过，不得进入下一阶段。
6. 不得擅自扩大冻结范围。
7. 不得用模型测试代替真实 Renderer 测试。
8. 不得用 CI success 代替真机验收。
9. 不得因为实现困难而擅自删减最终完成定义。
10. 不得将未验证事项写成已完成。

如果发现方案和真实代码之间有无法预见的冲突，先提交具体影响分析和最小修正方案，不允许边写边改变总体架构。

**最终目标不是让六个提交成功合并，而是在正确的 UI 主线基础上，交付一套真正能显示、能交互、能稳定运行、兼容旧宠物包，并有完整自动化和真机证据的新桌宠系统。**
