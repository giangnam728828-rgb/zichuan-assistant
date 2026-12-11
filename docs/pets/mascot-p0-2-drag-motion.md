# P0-2 — Q 版双角色自然拖动与碰撞响应

基线：`ui-chuan-shui` @ `a3b2e0415cf287133436b3e6e4a73f6e3bb5f366`（P0-DRAG-BOUNDS-1 之后）。
实施分支：`p0-2-drag-motion`。本次只改拖动响应与碰撞处理：不动素材、不动 Kotlin、不动旧单宠
`pet_stage.dart` 的业务行为、不引入新引擎。

## 1. 为什么要换内核（真机证据）

P0 的全量 Trace（`mascot-lab-2026-12-12T000335_546538.json`，华为 PLR-AL50 / 60 Hz）：
685 次拖动刷新里 **357 次被整段拒绝（52%）**，`otherActor` 198、`bounds` 159，
最长连续拒绝 **91 帧 / 2765 ms**。用户感知就是"拖不动 / 卡住"。

根因不是帧率，而是校验模型：`MascotDirector._validateDragPath()` 把 from→to 合并成
**一个大矩形**做一次全有或全无判定——任一轴非法，另一轴也一起被否决。贴住输入框顶边
同时往下+往右推时，横向的位移永远兑现不了。

## 2. 新内核（D1）

`mascot_drag_resolver.dart`：swept-AABB / TOI 的受约束解析，纯几何、无时钟、无 Timer。

1. 目标先夹进合法脚区（闭区间）——这一步就给出"撞墙停、沿墙滑"；
2. 沿期望位移求**最早接触**（点 vs 扩展矩形，slab 法，不是采样）；
3. 先走到接触点，把法向分量去掉，**只保留切向分量**继续；
4. 接触对象是另一个角色时先尝试**软推动**，推不动才滑动；
5. 迭代上限 4 次（角落/双禁区不会死循环）；
6. 出口再做一次 `_isClear` 复核，数值擦边就往回走，绝不交付半个非法姿势。

合法性权威仍然是 `MascotWorld.accepts()`：解析结果若与逻辑内核不一致，向起点二分回退。
禁区用 `Rect.contains` 语义与 `accepts()` 对齐（含上/左边缘），另一个角色用
`MascotViewport.rectsClear` 的等价谓词（开区间，恰好 2px 间隙合法）。

## 3. 插件区 / 输入框几何（D2）

`MascotStage._forbiddenRects()`：禁区 = `registry.avoids()` ∪ **除当前站立 perch 之外的
所有真实 perch 矩形**。此前只喂了 avoids，`PerchKind.plugin` 的胶囊行虽然注册成 perch，
却不是禁区，角色可以整块压过去。现在：

- 矩形直接来自 live RenderBox，坐标同为舞台坐标，**不重复乘 DPR**；
- 判定用完整身体矩形（禁区 = 控件矩形按角色画框扩张后的脚点域），不是只看脚点；
- `registry` 监听 + `didChangeMetrics()` + build 里的尺寸对比，三处保证键盘/横竖屏/
  插件栏布局变化后重新采样；几何变化仍走 `bindViewport` 的唯一受控路径，不留旧绑定。

## 4. 双角色软推动（D3）

接触另一个角色时：

1. 先算"本样本剩余位移"需要的推开距离，取 `min(需要, maxPushPx=72px)`；
2. 该距离若越界/压到控件/被外部权威（`world.accepts`）否决 → 确定性折半最多 6 次；
3. 仍不合法 → 不推，改为沿接触面切向滑动（**不冻结拖动角色**）；
4. 被推动角色若有 `MascotMovementSpec`，按"剩余时间 + 原目标 + 新起点"重建，下一 tick
   从被推位置继续，**不会跳回旧轨迹**；工作状态/动作/朝向一律不动；
5. 两个位置的提交在同一个 `_resolveDragMove` 内完成，一次快照发布，**不存在一帧穿透**。

## 5. 松手与甩动（D4）

`DragEndDetails.velocity` → Stage → `Runtime.handleDragEnd(velocityPxPerSec:)` → Director。
速度以**舞台像素/秒**判定（`kMascotFlingMinSpeedPxPerSec = 900`），位移在 surface px 里
计算后再经 `Viewport` 转回逻辑坐标——压缩比变化不会改变手感。

- 低于阈值：普通落地，立即 `drag_land`；
- 达到阈值：位移 = `min(速度 × 0.14s, 180px)`，在**首个接触处截断**（墙/控件/另一个角色），
  变成一个 `MascotMovementSpec`（绝对时间，90–420 ms），随后到点落地；
- 甩动期间 `QActionProjector` 保持 `drag_lift`（`cueFlingStart`），惯性结束才发一次
  `cueFlingEnd → drag_land`；`dragCancel` 仍然不播落地；
- 不新增 Timer、不新增动画循环。

## 6. 诊断（D6）

Trace 新增/扩充（只在录制时构造 Map）：

- `drag.validate`（span）→ `phase/accepted/blocked/slidBounds/slidForbidden/slidOther/pushed/`
  `iterations/requestedDx..appliedDy`；
- `drag.fling.start`（速度、实际位移、时长、是否被截断）；
- `drag.fling.end`（Stage 观察到惯性结束）；
- 原有 `drag.update.runtime` / `drag.end.runtime` / `snapshot.publish` / `stage.frame` 不变，
  一帧一次视觉 pass 的计数与语义保持不变。

## 7. 验收

确定性测试：

| 文件 | 覆盖 |
|---|---|
| `mascot_drag_resolver_test.dart` | 边界滑、禁区滑、软推动、推不动、迭代上限、确定性、fling 截断 |
| `mascot_drag_motion_test.dart` | 底边斜拖（关键验收）、左右边界上下、身体不越界、插件栏/输入框、几何变化、A 推 B、B 无空间、对角接触、被推者不跳回、轻放/甩动/取消/失效 token |
| `mascot_stage_drag_test.dart` | 真实 `PerchRegistry` + `PetPerch`（composer + plugin）几何：输入框上沿横拖、插件栏附近横拖、贴底斜拖、AB 接触、轻放 vs 甩动 |
| `q_action_projection_test.dart` | fling 生命周期：保持 drag_lift、结束只落地一次、甩动中取消不落地 |

真机验收仍需在聊天页用 Profile 包复测（本次不替代表现验收）。
