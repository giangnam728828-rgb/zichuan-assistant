# M3.2-A Mascot Lab — 实机基线与动作测试台

本轮（M3.2-A）只测量、建测试台，不修体验。Lab 是内部预览构建里的一个
页面：挂真实 `MascotStage`、真实 `MascotRuntime`，只记录、不决策。所有
M3.2-B/C 的改动建议，都必须等用户审阅本轮的基线报告后才启动。

## 入口

- 只在 `--dart-define=mascotDuoPreview=true` 的包里出现：设置页 → Mascot Lab
  （内部）。正式 Release 默认关闭，无设置入口。
- 打开 Lab 时，聊天页的 `MascotStage` 会卸载（`mascotLabActiveProvider`），
  由 Lab 的舞台独占 runtime；关闭 Lab 后聊天页重新挂载。runtime 在 stop/start
  之间保持角色状态，不重置。
- CI：手动 dispatch，勾选 `mascot_lab_profile`，产出 Profile APK（artifact
  `zichuan-assistant-mascot-lab-profile`），`publish_preview=false`，不建
  prerelease。Profile 构建用 `--dart-define=MASCOT_LAB_GIT_SHA=<sha>` 把 Git SHA
  烧进导出文件；APK 本身须过签名指纹核对（与正式签名一致，可覆盖安装）。

## 测什么（对应任务书 §4–§5）

| 问题 | 证据来源 |
| --- | --- |
| 松手/停靠那一瞬间为什么卡 | Trace：`drag.end`（Stage，总结束，含 `pendingExisted`）+ `drag.end.runtime`（Runtime 内部）分开统计，Stage 自身耗时 = Stage span − 嵌套的 Runtime span，两者不相加；+ 500 ms 窗口内全部事件 + 帧时间 P50/P95/P99 |
| 为什么 A 比 B 更卡 | A-only / B-only / A+B 三组对照：帧时间、warmup 请求/完成、缓存命中、RSS。**仅渲染层对照**：A-only / B-only 只隐藏另一方的渲染层，隐藏角色仍在 Runtime 与 Q 控制器里推进，不是完整角色运行成本的隔离（见下）。隔离的是渲染层（解码、光栅、控件重建）；**不隔离**的是 Runtime tick、Director 校验、Q 控制器推进、状态计算、Snapshot 发布与 Trace 记录——这些在 A-only / B-only 里两边照常跑 |
| 卡顿来自输入、校验、发布、渲染、解码还是动作切换 | 分段耗时：`pointer.sample` → `drag.flush` → `drag.update.runtime` → `drag.validate` → `snapshot.publish` → `stage.animation` → `clip.firstFrame.presented` |
| M3.1 的逐帧插值与 vsync 合并是否按预期工作 | `pointer.sample` 数量 vs `drag.flush` 数量（应 ≤1/帧）、`pendingDragUpdates` 不堆积、视觉位置与逻辑位置的差 |

## Trace 事件（单调时钟，一律不用墙钟算耗时）

- `pointer.sample`：指针事件到达并写入 pending（actor、generation、pendingActors）。
- `drag.flush`：一次 vsync 消费的样本数。
- `drag.update.runtime`：**Runtime 层一次拖动更新的完整耗时**——Director 校验 + 状态更新 + 随后一次 force 发布的 `snapshot.publish`（发布嵌套在本 span 内，不是之后）。是否接受（`accepted`）；被拒时只记校验、不发布。Director 校验本身是嵌套的 `drag.validate` span（phase=update），两者不要混用：`drag.validate` 是校验，`drag.update.runtime` 是完整 Runtime 更新。
- `drag.end`：**Stage 层**总结束耗时（actor、generation、`pendingExisted`、`outcome` = ended / cancelled / noToken）。Stage span 包住整个结束流程，包括同步调用的 Runtime 结束；Lab 摘要里 Stage 自身耗时 = 该 span 时长 − 嵌套的 `drag.end.runtime` 时长，两者分别统计、不相加，墙钟时长另列。
- `drag.end.runtime`：**Runtime 层**内部结束耗时（generation、`sessionMatched`）。与 Stage 的 `drag.end` 同名冲突已在复核后改名；两者 generation 相同、时间上 Runtime span 嵌套在 Stage span 内。**本 span 包含完整的 Snapshot 发布**（`snapshot.publish` 嵌套在内，不是之后）：Runtime 内部耗时 = Director 结束 + force 发布；发布成本算 Runtime，不算 Stage。
- `drag.validate`：Director 层校验耗时（phase=update/end）+ 是否接受；
  `drag.validate.rejected`：拒绝类别（bounds / forbidden / segment / otherActor / noViewport）。
- `snapshot.publish`：force 发布耗时 + 发布前后 snapshotSeq（证明是否真的发布了）。
- `stage.tick` / `stage.pump` / `stage.snapshot` / `stage.animation`：帧内各段耗时。
- `stage.visuals`：notifier 实际变化的角色数（0 = 发布了但视觉没变，回答“是否重复发布了未改变的 Snapshot”）。
- `clip.play` / `clip.play.missing` / `clip.frame`：clip 切换与帧索引变化。
- `clip.warmup.request` / `clip.warmup.complete`：预取帧数、缓存命中数、请求→完成耗时。
- `clip.firstFrame.request` / `clip.firstFrame.presented`：新 clip 首帧请求与实际绘制（post-frame 回调，诚实标注为近似值）。
- `move.arrived`：到达 ETA 的瞬间（500 ms 窗口的锚点）。

每条事件带 session ID、actor、generation（DragToken 的代数，不含敏感内容）、
单调时间戳、帧时间戳、序号。环形缓冲固定 8192 条，默认关闭；不记录聊天正文、
文件名、密钥、账号信息。

### 环形缓冲区的丢失可观测性（复核后补）

容量 8192，满了会覆盖最早事件——但丢失不再是沉默的。每次录制都记：

- `totalEvents`：本次录制共写入的事件数（含已被覆盖的）
- `retainedEvents`：环里当前保留的事件数
- `droppedEvents`：被覆盖丢掉的事件数（0 = 本次录制完整，无丢失）
- `firstRetainedSeq` / `lastRetainedSeq`：保留下来的最早 / 最新事件序号
- `bufferOverflow`：是否发生过覆盖（`droppedEvents > 0`）

导出 JSON 的顶层 `buffer` 字段原样带这组计数，`overflow` 明确写 true/false。
读导出文件时先看 `buffer.overflow`：true 说明最早的事件已被覆盖，500 ms
窗口的起点可能不完整。容量是上限，不是目标——**不通过无限扩容解决丢历史**，
丢了就计数、就明说。

### 容量估算：30 秒、120 Hz 下环一定会满（第二轮复核后补）

舞台每帧固定写 3 条事件（`stage.tick`、`stage.animation`、`stage.visuals`），
与帧率成正比：

- 120 Hz：3 × 120 = 360 条/秒 → 8192 / 360 ≈ **22.7 秒**就写满。30 秒录制光
  舞台就要约 10,800 条，**一定溢出**；最早约 2,600 条事件会被覆盖，录制起点
  与拖动开始可能已经不在环里。读 30 秒 / 120 Hz 的导出时，先看
  `buffer.overflow` 与 `droppedEvents`，再从 `firstRetainedSeq` 判断窗口从哪
  开始。
- 60 Hz：3 × 60 = 180 条/秒 → 8192 / 180 ≈ **45 秒**。30 秒录制约 5,400 条，
  正常能装下，拖动密集时仍可能溢出。

以上只算了舞台的 3 条/帧；`clip.frame`（clip 帧变化时才记，约每角色
8–12 条/秒）、`runtime.tick`（不定期，见下）、拖动与发布事件是额外开销。
结论：**8192 条在 120 Hz 下撑不满一次 30 秒录制**，这是设计上限、不是
“够用”的保证；要完整窗口就缩短录制，不要扩容。

### 事件字典（复核后补）

- `drag.start`：**触发**：Stage 的手势检测收到拖动开始（每次 `onPanStart` 都记一次，无论成功与否）。**字段**：actor（角色 wire id）、generation（成功时是 DragToken 代数，被拒时为 null）、data.`result`（`DragStartResult` 的类型名：`DragStarted` / `DragRejectedRuntimeStopped` / `DragRejectedDisposed` / `DragRejectedViewportUnbound` / `DragRejectedAlreadyDragging` / `DragRejectedPaused`）。
- `drag.cancel`：**触发**：两处。一是 Stage `_cancelDrag`（用户主动取消手势）；二是 Runtime `handleDragCancel`（Stage 在 `_endDrag` 里发现没有有效落点表面时调用）。**字段**：Stage 的那条带 actor + generation；Runtime 的那条只带 generation（runtime 层没有 actor 概念）。同名不同源，读的时候以有没有 actor 区分。
- `drag.update.rejected`：**触发**：Director `dragUpdate` 收到更新时没有拖动会话，或 generation 与当前会话不符。**字段**：generation、data.`reason`（`noSession` / `generationMismatch`）。注意：此时 Runtime 的 `drag.update.runtime` span 仍会记录（`accepted=false`），只是不 force 发布；`drag.update.rejected` 是 Director 层额外记的拒绝原因。
- `drag.end.rejected`：**触发**：Director `dragEnd` 收到结束时没有拖动会话，或 generation 与当前会话不符。**字段**：generation、data.`reason`（`noSession` / `generationMismatch`）。此时 Runtime 的 `drag.end.runtime` span 仍会记录（`sessionMatched=false`），Runtime 仍会 force 发布一次；Director 返回 false 并保留最后接受位置。
- `runtime.tick`：**触发**：Runtime 每次 `tickNow`。**不是 Flutter 逐帧 Ticker**：它是 Runtime 自己的截止时间驱动的单次 `dart:async Timer`（经 `MascotRuntimeClock`），每次按最近的截止时间重设（移动 ETA、规划器下次检查、交互截止、信号到期）。空闲无待办时可能几秒才触发一次；忙时也只在截止点触发，不跟 vsync、不按帧率跑。逐帧跑的是**舞台**的 Flutter `Ticker`（每帧 `stage.tick` / `stage.animation` / `stage.visuals`），两者不要混用。**字段**：结束时 data.`published`（bool，本次 tick 是否让 snapshotSeq 变了，即决策内容是否真的变了）。

## 场景（全部用合成指针事件走真实手势路径，16 ms 间隔）

- A/B 慢速拖动 5 秒、快速拖动 5 秒（合法宽度往返两遍）、连续变向 5 秒、
  拖到合法边缘后松手、带 pending 松手（H1 的关键条件：最后一次 move 与松手
  在同一帧）、A/B 自动移动并停靠（等下一次自主移动，30 秒内无移动则如实报告）、
  A 拖动 + B 同时活动。
- 每次拖动结束静止 1 秒（任务书协议）。
- 页面滚动：Lab 舞台固定在页首，滚动下方控制区时舞台不动，位置应不变；
  Lab 内无输入框，键盘场景不适用（见报告）。

## 帧时间与内存

- 录制期间注册 `SchedulerBinding.addTimingsCallback`，收 `FrameTiming`
  （build / raster / total），按设备实际刷新率（`Display.refreshRate`，现场读，
  不从型号假定）算预算，输出 P50/P95/P99 与超预算帧数/占比。
- **容量上限（复核后补）**：帧时间列表是定长环形缓冲，上限 16384 帧
  （120 Hz 下约 2.3 分钟；一个 5 秒场景约 600 帧，正常录制到不了上限）。
  满了会丢最老帧并计数（`droppedFrames`），**不通过扩容解决**；摘要里
  `capacity` / `droppedFrames` 两个字段说明窗口是否完整。
- 内存用 `ProcessInfo.currentRss` 每 250 ms 采样，输出开始/结束/峰值（进程 RSS
  代理值，非 DevTools 精确值）。采样列表上限 4096 条（约 17 分钟），满了丢最老
  并计数（`rssBytes.droppedSamples`）；开始值单独记，不因丢最老而变。**峰值
  也是单独维护的运行最大值**（每次采样都更新，只升不降）：旧样本被覆盖不会
  拉低峰值，峰值反映的是完整录制期间的最高值，不是保留窗口内的最大值；只
  有 `end` 是最新一次采样的值。
- 对照：开关“对照：关闭 trace 事件，只记帧时间”，同一场景跑两次，对比埋点
  本身的开销。诊断面板本身 10 Hz 刷新（只重建诊断卡片 + 叠加线重绘，不重建
  整页），也在对照里。
- **关闭 Trace 时的成本（复核后更正）**：每个埋点调用点是一次布尔判断；
  `begin` 返回共享的 no-op Span（不分配 Span 对象）；埋点数据以闭包形式传入
  （`data: () => {...}`），Map 只在录制时才构造。但闭包本身仍是一次小对象分配，
  所以“关闭后绝对只有一次布尔判断”是错的——准确说法是：关闭时 trace 机制本身
  是一次布尔判断 + 一个闭包分配，不写事件、不建 Map、不碰 ring。热路径的真实
  开销以“对照”两次运行的帧时间为准，不要凭这段描述下结论。

## 导出

- JSON / CSV，经系统分享。文件含：Git SHA（CI 烧入）、appVersion、设备
  maker/model/SDK/ROM（`dsh/usage` 原生桥读 `Build.MODEL`，非插件）、
  `Platform.operatingSystemVersion`、现场刷新率、模式、场景、日期、帧统计、
  摘要与全部事件。
- JSON 顶层 `buffer` 字段：环形缓冲区的计数（capacity / totalEvents /
  retainedEvents / droppedEvents / firstRetainedSeq / lastRetainedSeq /
  overflow），先看 `overflow` 再读事件。
- 模式与对照：导出里 `mode` 是 A 单独 / B 单独 / A+B，`comparison` 一律是
  `render-only`——**A-only / B-only 只隐藏另一方的渲染层**，隐藏角色仍在
  Runtime、Q 控制器推进与状态计算里。读这份导出时，不得把 A-only / B-only
  当成“完整角色运行成本已隔离”的对照；它只隔离了渲染层（解码、光栅、重建）。
  Runtime tick、Director 校验、Q 控制器推进、状态计算、Snapshot 发布与 Trace
  记录在 A-only / B-only 里两边照常跑，不参与对照。

## 已知限制（进报告，不粉饰）

- 没有 DevTools 时间线：UI/Raster 用 `FrameTiming` 代替；GPU/光栅细节以外的
  结论以此为准。
- 首帧绘制时间是 post-frame 回调的近似值，不是像素级时间。
- RSS 是进程级代理值，不是分 actor 的精确内存。
- 自动移动场景依赖自主规划器：30 秒内无移动即报告“未观察到”，不伪造。
- B 的 walk_v3 字节数与 walk 完全相同（3,576,898），疑似同一批文件，待核对。
- Profile APK 的签名：CI 里核对指纹与正式签名一致；若指纹不符，步骤直接失败。
- **A-only / B-only 不是完整隔离**：只隐藏另一方的渲染层，隐藏角色仍在
  Runtime、Q 控制器推进与状态计算里。A/B 对照结论只能说渲染层成本，不能说
  “A 角色本身比 B 贵/便宜”——后者需要把隐藏角色彻底停掉才能测，本轮不做。
- **Trace 关闭成本**：见“帧时间与内存”一节的准确描述——一次布尔判断 + 一个
  闭包分配，不写事件、不建 Map。不要再写“关闭后只有一次布尔判断”。
- **录制容量**：Trace 环 8192 条、帧时间 16384 帧、RSS 4096 条，都是硬上限；
  超了会丢最老的并计数（`droppedEvents` / `droppedFrames` /
  `rssBytes.droppedSamples`），读导出时先看这三个数。
