# 知川双子桌宠（v2.6 大更新）

用户确认形象 v1.1 的双角色 2D 动漫桌宠：应用内陪伴 + App 外全局悬浮 + 真实工作状态联动。
本文件是实施与验收记录；通用桌宠架构见 `pets.md`，悬浮窗见 `phone-overlay.md`。

## 1. 架构决策：复用既有桌宠系统

仓库已有一套完整桌宠基础设施（`lib/pets/`、`lib/ui/pets/`、原生 `pet/` 包），
本次更新**不另建平行系统**：

| 方案要求 | 既有实现 | 本次改动 |
|---|---|---|
| MascotAssetCatalog | 无 | `lib/pets/mascot_asset_catalog.dart`（生成）+ `assets/mascot/animation/catalog.json` |
| 动画资源包 | `pet_pack.dart`（schema 1） | 内置 `assets/pets/zichuan-duo/`，`tool/make_zichuan_duo_pack.py` 生成 |
| MascotController | `pet_mood.dart` reducer + `pet_signals.dart` | 状态映射到双子动画（§3） |
| MascotStage | `pet_stage.dart` + `pet_perch.dart` | 宽幅双人画布适配测试 |
| 全局悬浮 | `PetOverlayService.kt` 等 | 复用（A4 核验） |
| 设置 | `pet_settings_page.dart` + `pet_prefs.dart` | 默认包/默认尺寸 |

## 2. 素材管线（A1）

- 源：`Zichuan_Dual_Companion_Visual_Assets_v1.1.zip` → `app/assets/mascot/`
  （reference / concept / animation / preview；**不进 APK**）。
- 逐帧核验真实 alpha：01/04/05/06/07/08/09/10 透明；**02/03 不透明，仅动作参考**。
- 源 GIF 是 **9 姿势拼版**而非平滑循环。生成器按动作语义选帧重组为 15 段动画
  （慢速姿势交替 1.2–3.6s），杜绝整段快放的幻灯片观感。
- 运行时图集：8 张 3×3 平铺 PNG（每边 ≤ 4096，解码缓冲 ≤ 16MiB，合计 ≤ 48MiB）。
- 平滑逐帧/骨骼动画是第二阶段生产素材的事；当前为姿势交替原型。

## 3. 业务状态映射（A3）

信号源：`pet_signals.dart` 订阅**所有已连接 host**（本机 / SSH / Relay）的
`hostEvents`。团队（`lib/team/`）与议会（`lib/council/`）的队友会话、子代理
会话都走同一 `DshClient`，因此天然覆盖，无需平行事件总线。

| 知川助手真实事件 | 心情状态 | 双子动画 |
|---|---|---|
| 用户发送消息 / 模型开始响应 / 重试 / 压缩 | `thinking` | `think`（托腮思考） |
| 工具执行 / 流式回复 | `working` | `work`（并肩看笔记本） |
| 团队/议会多子代理并行 | `juggling` | `work` |
| 等待确认 / 提问 | `notification` | `ask`（双人 "?" 张望） |
| 正常完成（1.5s 内无新一轮） | `attention` | `cheer`（双臂欢呼） |
| 任务失败 | `error` | `confused`（困惑 "?"） |
| 任务取消 / 引擎重启 | `stopped` → `idle` | `idle` |
| 长时间无任务 | `sleeping` | `sleep`（靠肩睡着） |
| 闲置随机互动 | `idle` + idlePool | 聊天/伸懒腰/摸头/趴腿/拥抱/轻吻 |

优先级：`error > notification > sweeping > attention > carrying = juggling >
working > thinking > idle > sleeping`（`pet_mood.dart`）。忙碌中不会被随机
互动打断；一次性提示（cheer/confused）播完按真实会话状态回落。

### 事件模型与防污染

方案要求的字段在既有模型中的落点：

- `eventId` → `PetEvent.key` / `PetFocus.waitingKey`（审批/提问的事件 ID）。
- `sequence` → `PetRun.since`（最近活跃优先）+ mux generation + `_readyEpoch`
  （重连/重列期间的事件按代次丢弃，晚到的旧列表不覆盖新结果）。
- `taskId` → `PetRun.sessionId` / `root`（子代理归并到顶层会话）。
- `phase` → `ActivityKind` → `PetActivity`（`petActivityOf`）。
- `timestamp` → `PetEvent.at` / `petClockProvider`。

完成去抖：`doneHold` 1.5s 内新一轮开始则不庆祝（旧 done 不污染新任务）。
失败一次性提示结束后回到当前真实运行状态。
测试：`test/pets/zichuan_duo_signals_test.dart`。

**隐私边界**：悬浮层只收到状态与动画 ID（`overlay_channel.dart`），
不传模型推理文本、工具参数或用户消息内容。

## 4. 随机互动频率（A5）

`idlePool.everyMs`：mean 90s / min 45s / max 150s，仅闲置触发。
权重：聊天 3 / 伸懒腰 2 / 摸头 2 / 趴腿 2 / 拥抱 1 / 轻吻 1（最低频）。
安静模式（`pet_prefs.quiet`）与性能策略（`performance_policy.petEnabled`）
可整体关闭；随机种子 `PetLayer.random` 可在测试中固定。

## 5. A4 全局悬浮增强（暂停 / 锁定 / 通知动作）

原生悬浮层（`PetOverlayService` + `PetOverlay` + `OverlayMachine`）原已覆盖
权限流、前台服务、dimmed 停帧、屏幕关闭暂停、拖动与长按菜单。A4 增量：

- `OverlayMachine.userPaused`：用户主动暂停 → 强制 dimmed（窗口保留、停帧），
  与系统 dimmed / 屏幕关闭（`Visibility.PAUSED`）互不混淆；恢复即回原状态。
- `OverlayMachine.positionLocked`：锁定后拖动守卫直接丢弃 MOVE，点按 / 长按照常。
- 长按菜单新增 暂停↔继续 / 锁定↔解锁 两项（`PetMenuItem.PAUSE/LOCK`）。
- 服务通知新增 暂停↔继续 / 关闭桌宠 动作；进程未初始化时收到动作仅 `stopSelf`。
- 状态键用 `userPaused` / `positionLocked`（`paused` 已被 iOS PiP 的
  `taskPaused` 语义占用）；通知动作经 `publishStatus → statusChanges` 自动
  同步回 Dart，设置页两个新开关与原生同一份状态，不显示虚假状态。
- Dart：`PetOverlayStatus.paused/locked` + `setPaused/setPositionLocked`
  通道与控制器方法；设置页「App 外显示」展开区新增两开关；中英 l10n 各 4 键。

测试：Kotlin `OverlayMachineTest`（暂停强制 dimmed、菜单含 PAUSE/LOCK）进
CI gradle 门槛（`--tests '...pet.*'`，同时编译验证全部 pet Kotlin）；Dart
overlay 通道 / 设置测试进 CI 桌宠门槛。本地 400/400 过（含 overlay 子目录）。
顺带修复分支原有缺陷：引导页测试仍期望旧名「DSH」，已随改名更新为「知川助手」；
overlay 设置 golden 随新开关重生成。真机项（通知动作、拖动锁定手感）待真机。

## 6. 已知限制（如实记录）

- 姿势交替原型，非平滑逐帧动画；独立角色 A/B 立绘与分层部件待第二阶段素材。
  因此「仅显示角色 A / 仅显示角色 B」暂不可用（现有素材均为双人同框）。
- 无真机环境：A4/A7 的真机验收项标注「待真机」，不以模拟器或单测冒充。
- targetSdk 28 为项目有意选择（rootfs 执行限制，见 architecture.md）；
  Android 12+ 前台服务新约束按实际 target 生效情况处理，不承诺永久保活。