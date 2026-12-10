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
| 松手/停靠那一瞬间为什么卡 | Trace：`drag.end`（含 `pendingExisted`）+ 500 ms 窗口内全部事件 + 帧时间 P50/P95/P99 |
| 为什么 A 比 B 更卡 | A-only / B-only / A+B 三组对照：帧时间、warmup 请求/完成、缓存命中、RSS |
| 卡顿来自输入、校验、发布、渲染、解码还是动作切换 | 分段耗时：`pointer.sample` → `drag.flush` → `drag.update` → `drag.validate` → `snapshot.publish` → `stage.animation` → `clip.firstFrame.presented` |
| M3.1 的逐帧插值与 vsync 合并是否按预期工作 | `pointer.sample` 数量 vs `drag.flush` 数量（应 ≤1/帧）、`pendingDragUpdates` 不堆积、视觉位置与逻辑位置的差 |

## Trace 事件（单调时钟，一律不用墙钟算耗时）

- `pointer.sample`：指针事件到达并写入 pending（actor、generation、pendingActors）。
- `drag.flush`：一次 vsync 消费的样本数。
- `drag.update` / `drag.end`：runtime 层耗时 + 是否接受。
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
- 内存用 `ProcessInfo.currentRss` 每 250 ms 采样，输出开始/结束/峰值（进程 RSS
  代理值，非 DevTools 精确值）。
- 对照：开关“对照：关闭 trace 事件，只记帧时间”，同一场景跑两次，对比埋点
  本身的开销。诊断面板本身 10 Hz 刷新（setState + 叠加线重绘），也在对照里。

## 导出

- JSON / CSV，经系统分享。文件含：Git SHA（CI 烧入）、appVersion、设备
  maker/model/SDK/ROM（`dsh/usage` 原生桥读 `Build.MODEL`，非插件）、
  `Platform.operatingSystemVersion`、现场刷新率、模式、场景、日期、帧统计、
  摘要与全部事件。

## 已知限制（进报告，不粉饰）

- 没有 DevTools 时间线：UI/Raster 用 `FrameTiming` 代替；GPU/光栅细节以外的
  结论以此为准。
- 首帧绘制时间是 post-frame 回调的近似值，不是像素级时间。
- RSS 是进程级代理值，不是分 actor 的精确内存。
- 自动移动场景依赖自主规划器：30 秒内无移动即报告“未观察到”，不伪造。
- B 的 walk_v3 字节数与 walk 完全相同（3,576,898），疑似同一批文件，待核对。
- Profile APK 的签名：CI 里核对指纹与正式签名一致；若指纹不符，步骤直接失败。
