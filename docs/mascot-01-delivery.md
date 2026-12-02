# MASCOT-01 · 双角色桌宠：旧框架审查与行为架构重构 · 交付记录

分支 `ui-chuan-shui`。本阶段目标：查清旧框架、查明悬浮透明问题、建立**数据层面分开的
双角色架构**，并用占位资源验证。不是美术交付；逐帧/骨骼素材是第二阶段的事。

## 1. 仓库基线（M1-1）

- 仓库 `giangnam728828-rgb/zichuan-assistant`，分支 `ui-chuan-shui`，
  基线 HEAD `a37e8080`（= `origin/ui-chuan-shui`，工作区干净）。
本次提交：`e05d936f`（透明修复）、`6b546910`(架构原型)、本提交（交付记录）。
- 基线 CI：Android CI run 46845085865（#115）全 22 步 success。
- 本地无 Android SDK；本地安装 Flutter 3.50.1（与 CI 完全同版本）执行
  analyze 与全部桌宠测试；Kotlin 仅由 CI 编译验证。

## 2. 旧框架依赖地图（M1-2，双端全量审计）

```
应用内链路
  chat_screen(PetStage) → PetLayerState ──┬─ PetSprite → PetSheets(LRU) → assets/pets/<id>/*.png
   (composer/activity_strip/dock 挂点)    ├─ PetMood(reducer) ← pet_signals(全部 host 的
                                           │   hostEvents/审批/提问) ← notify_state
                                           └─ PetPrefs(SharedPreferences)
悬浮链路（Android）
  petStateProvider → pet_overlay_bridge → MethodChannel "dsh/pet_overlay" → PetOverlayPlugin
   → PetOverlay(单例编排) → OverlayMachine(可见性策略) → OverlayWindowOwner(5 类窗口)
   → PetView(软件绘制单格图集) ← PetFrames(几何) ← PetSprites(ARGB_8888 解码+LRU)
   → EdgeSnap(吸边/拖动) / FrameClock+IdleRhythm(原生侧闲置微动作) / PetMenuView/Bubble/AskBar
  Android → Dart 回调：status / openSettings / askTarget / ask / answer / transcribe /
   switchHost / stop / voiceFallback
另一渲染器（与桌宠平行的既有系统，本阶段未动）
  CompanionFloatController → CompanionServer(回环) → CompanionFloatView(WebView+Live2D)
```

### A 类：确认可靠、保留复用（未改动）

`OverlayWindowOwner`/`OverlayRemoval`/`OverlayProducerOwner`（窗口槽位与代次守卫）、
`OverlayAccess`（权限真探）、`EdgeSnap`（吸边几何）、`FrameClock`/`IdleRhythm`/`PetPlayer`
（帧调度）、`PetPack`/`PetFrames`/`PetSprites`（包解析/几何/解码）、`PetView` 外壳、
`ResultSilence`、`PetScreenshot`、Flutter 侧 `pet_mood`/`pet_signals`/`pet_prefs`/
`pet_pack`/`pet_sheets`/`overlay_channel` 全链。审计确认：像素路径无法产生黑底窗口。

### B 类：必须替换的旧业务逻辑（新架构规避，本阶段不拆线）

- **单实体假设贯穿全链**：一个 `packId`、一个全局气泡、`PerchRegistry.occupied` 单槽位、
  `PetSheets` 单 LRU、一个悬浮窗、一个 `_AskOffer`。
- **行为逻辑住在 Widget 层**：`PetLayerState`（pet_stage.dart:629–747）自带 Timer/随机池。
- **双脑随机**：Flutter Widget 与 Kotlin `FrameClock+IdleRhythm` 各自用随机数决定动作，
  违反"内外同一份行为状态"。
- **zichuan-duo 是"两个角色共用一个 GIF 控制器"**：双人同框单格图集、单一位置单一朝向，
  正是方案禁止的形态。

### C 类：确认废弃/待清理（本阶段只记录不删除，见 §7 遗留）

- `assets/pets/deepy-whale/`（21 文件）、`assets/pets/whale-girl/`（23 文件）、
  `assets/star/star_whale.webp`：git 仍跟踪、**未进 pubspec**（不随 APK 发行）；
  仅 `test/pets/support.dart` 的磁盘包测试和 `pet_picker` 死表项引用。
  ASSETS.md「已删除上述路径」与仓库实际不符。
- `petOverlaySettingsRequestsProvider`（overlay_channel.dart:379）无引用。
- `PetOverlayBridge` widget 生产环境从不挂载（仅 dev 探针挂）→
  生产 `voiceFallback` 恒为 null（行为以"问一句"回落 App 文案为准，待确认）。
- `companion_chrome.dart:792` 的 `petPackProvider('whale-girl')` 恒失败走 BrandMark 回退。
- `pet_adapter.dart`：空 protocols 的骨架，永不可渲染。

## 3. 黑屏/透明链路结论（M1-3）

**逐项核查结果**（全部基于代码与逐像素检测，非猜测）：

| 环节 | 结论 | 证据 |
|---|---|---|
| Android Window | 正确：全家窗口 `PixelFormat.TRANSLUCENT`，无 `dimAmount`，`FLAG_LAYOUT_NO_LIMITS`+SHORT_EDGES | PetOverlay.kt baseParams(855–874) |
| 绘制路径 | 正确：软件渲染、ARGB_8888、预乘默认、画布不清空、无背景填充 | PetView.kt:170–191；PetSprites.kt:242–245 |
| 解码 | 正确：`inPreferredConfig=ARGB_8888`，不关预乘 | PetSprites.kt |
| 变暗 | 正确：View alpha 0.6，非黑幕 | PetOverlay.kt:1057–1068 |
| Companion(Live2D) 路径 | 已知厂商风险：GL/WebView 合成不透明或 `floatBounds` 超时；已有检测+一次重试+像素回退 | CompanionFloatView.kt:103–111 |
| **素材** | **发现缺陷并修复**：8 张运行时图集中 alpha=0 的像素残留非零 RGB（GIF 调色板残留，如 `#29476e`）。straight-alpha 消费者（`image` 包解码、导出管线、部分厂商 GL 上传）会把残留色混进角色边缘——浅色壁纸上的黑边/暗晕来源之一 | 逐像素检测 + 本次修复 |
| 不透明素材 | 02/03 源 GIF 全帧不透明（`a=0:0.0%`），若进透明窗即是整块"底板"。A1 已将其排除出运行时包，本阶段新增测试锁定 | mascot_transparency_test.dart |

**修复内容**：8 张图集 alpha=0 像素 RGB 全部归零（可见像素零变化，不透明像素计数
逐张比对一致）；生成器 `make_zichuan_duo_pack.py` 同步加入归零步骤；新增
`mascot_transparency_test.dart` 永久锁定（真实 alpha + 归零 + 尺寸 + 02/03 不得进包）。

**复现矩阵（§3.1）如实记录**：本阶段无真机/模拟器环境，黑/白/彩色壁纸 × Android
版本 × 厂商的实机复现**未执行**，不以模拟器截图冒充。真机最小验证原型已就绪：
debug 构建用 `PetOverlayProbe`（adb 广播 `io.github.ccch1mneyyy.dsh_app.PET_PROBE`）
可直推任意状态到真实悬浮窗；按 companion-floating.md「真机上要看的」清单执行即可。
若真机仍有整块黑幕，唯一剩余候选是 Companion WebView 路径的厂商 GL 合成（已有回退）。

## 4. 新双角色架构（M1-4，`lib/pets/mascot/`，纯 Dart 无第三方依赖）

| 模块 | 职责 | 关键决策 |
|---|---|---|
| `mascot_ids.dart` | ActorId(A/B)、性格常量（gentle/lively 全套行为数值）、动作 ID 注册表（§6.2 规范 17 个）、动作→现图集占位桥 | 性格是数据不是文案；注册表封闭，拼写在测试暴露 |
| `mascot_actor.dart` | 单角色不可变状态：位置/目标/朝向/动作/状态/速度/偏好/lastActionMs | copyWith 哨兵语义；性格随 id 固定 |
| `mascot_world.dart` | 世界边界、禁区、目标提议、会面点位（含小表面拒绝）、应用内/悬浮层两种构造 | 目标提议拒绝而非钳制；`meetingSpots` 摆不下时返回 null 绝不重叠 |
| `mascot_behavior.dart` | 纯函数决策：忙碌守卫/冷却/去重/性格权重/暂停门/四偏好 + `MascotPlanner` 可注入接缝 | 工作状态禁止闲置行为并 `clearTarget` 停走；A/B 冷却均值 110s/70s |
| `mascot_interaction.dart` | 互动会话：双方参与者/双目标位/相向朝向/approaching→performing→done|cancelled | 单会话；approach 用 walk、到齐才切 pair 动作；被打断原地恢复 |
| `mascot_director.dart` | 唯一大脑：移动积分、互动推进、决策执行、序列防污染、暂停、快照生产 | 同一 snapshot 供 N 个表面；时间与随机全部注入 |
| `mascot_snapshot.dart` | 不可变快照 + `MascotSnapshotCodec`（v1 wire 协议）+ `MascotSurfaceAdapter` 接口 | 坏载荷显式 FormatException；悬浮层本阶段经 `push` 附带 `duo` 键 ride-along |
| `mascot_animation.dart` | `MascotAnimationController` 统一接口（§6）+ Recording 实现 + 占位桥 | 换引擎只换控制器实现，行为层不动 |

### 职责分工（Flutter ↔ Android）

- 决策只在一处（Director/行为核心）。Android 本阶段的 `FrameClock/IdleRhythm`
  属旧单宠引擎，保留运行旧包；MASCOT-02 悬浮层切到消费 `duo` 快照后移除其自主随机。
- 快照协议已前向兼容：`PetPush.fromMap` 忽略未知键（新增 JVM 测试
  `duoSnapshotRidesAlongUnparsed` 锁定）；Android 真正渲染双人 = MASCOT-02。

## 5. 引擎选型（§6.1，基于仓库真实依赖）

| 方案 | Flutter | 原生悬浮 | 结论 |
|---|---|---|---|
| 序列帧图集（现状） | 已验证 | 已验证（PetSprites） | **本阶段唯一方案**；接口已与引擎解耦 |
| Rive | 官方包 | rive-android 可行 | 有状态机优势，但**源素材尚不存在**；引入即双引擎并存，违反禁令 §10.7 |
| Spine | 社区包 | 需付费 runtime 许可 | 无许可，排除 |
| Live2D | 仓库已有（Companion/WebView） | 不适用像素窗 | 专有 Core 许可；单模型无双人互动语义；只留给伙伴小屋 |
| 骨骼自研 | — | — | 无素材、无必要 |

结论：**动画方案维持序列帧一套**；`MascotAnimationController` 已把"做什么"与"怎么画"
分开，待第二阶段确认生产素材形态后再定 Rive/分层序列帧，届时零行为层改动。

## 6. 最小原型与强制测试（M1-5，本地实测）

新增测试 8 个文件 **74 例全部通过**（Flutter 3.50.1 / Windows 本地）：

- `mascot_actor_test`（9）：独立性（位置/动作/朝向互不污染）、性格固定、速度、解析。
- `mascot_world_test`（9）：边界/禁区/提议全程合法/会面点间距朝向/小表面拒绝/两表面构造差异。
- `mascot_behavior_test`（13）：忙碌守卫、通知/错误/庆祝/睡眠、暂停零决策、冷却、
  500 轮去重、A/B 性格频次差、四偏好各自生效、对方睡觉不发起。
- `mascot_interaction_test`（8）：参与者与双目标齐全、非法发起拒绝、
  approach→performing、时长门、中断后可重新发起。
- `mascot_director_test`（13）：M1-5 验收 1–6 全覆盖（各自位置/朝向/动作、一人移动
  另一人不变、互动双方+目标位、两表面消费同一 snapshot）、旧序列拒绝、忙碌打断、暂停冻结。
- `mascot_snapshot_codec_test`（12）：往返一致、坏载荷 5 类拒绝、两表面各自解码相等。
- `mascot_transparency_test`（10）：8 图集真实 alpha + RGB 归零 + 尺寸、02/03 不得进包。
- `mascot_duo_stage_test`（3）：占位 Widget 全状态渲染冒烟。

原型页：`flutter run -t lib/dev/mascot_probe_main.dart`（占位人形驱动 Director，
30s 轮换工作相位演示互动中断）。**占位图形刻意抽象，不是裁切概念图**（§10.8）。

回归证据：CI 口径全量桌宠测试本地 487 例 = 479 过 / 8 败；8 例失败在**基线提交
`a37e8080` 上同样失败**（golden 平台敏感 ×5、symlink/rules-bytes ×3，Windows 本地
环境差异），非本次回归。CI（Linux）为准。

## 7. 遗留与风险

1. 旧单宠体系未替换：`PetLayerState` Widget 层随机、Kotlin `IdleRhythm` 双脑随机仍在
   运行（MASCOT-02 接线后移除）；聊天页仍渲染旧单实体双子。
2. 双人同框素材无法拆出单人立绘——独立移动在原型里用占位人形表达；正式单人素材
   到位前，真实画面仍是双人帧（如实，不用裁切冒充）。
3. 真机验收未执行（无设备）：透明复现矩阵、悬浮手感、通知动作、耗电。
4. C 类清理（旧包资源/死代码）未执行——删除待 MASCOT-02 审计确认测试引用后进行。
5. Kotlin 侧本阶段仅 CI 编译验证（本地无 Android SDK）。

## 8. 进入 MASCOT-02 的条件

已满足：双角色数据模型独立、互动协调完整、双表面同源状态、动画接口预留、
透明素材缺陷修复并锁定。待补：聊天页接入 Director（替换 PetLayer 行为段）、
悬浮层消费 `duo` 快照的双窗渲染、生产素材启动、真机验收。

## 9. 修复迭代记录（CI 发现）

- run 46863560081 attempt 1：runner 在 checkout 后卡死于 free-disk-space 步骤
  （基础设施故障，日志归档缺失），与代码无关，重跑。
- attempt 2：构建/JVM/analyze 走到 `Runtime upgrade JVM tests` 时
  PetFramesTest 两例 `ArrayIndexOutOfBoundsException`——修复工具用
  `ImageIO.createImageOutputStream` 覆写**已存在的更长文件时不截断**，
  8 张图集变成「新前缀 + 旧文件尾部残留」的损坏 PNG；Dart `image` 解码器
  宽容忽略尾部（本地测试未发现），Kotlin 手写解码器遍历到 IEND 之后越界。
  已改为**先删除再写入**重新生成全部 8 张，并用三重校验锁定：块遍历恰在
  IEND 处等于文件大小、Kotlin 风格解码全量解压一致、alpha 审计计数与
  修复前逐张相同。教训：写二进制产物必须显式截断/先删后写。
