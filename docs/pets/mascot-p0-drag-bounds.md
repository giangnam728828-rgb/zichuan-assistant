# P0-DRAG-BOUNDS-1 — 拖动性能与边界修复（实施记录）

> 分支 `ui-chuan-shui`，基线 `70ade9e`。本文件记录**根因、修复与验证方式**；
> 数值化的真机结论只写在 CI / Profile 录制结果里，不写在本文件里。

## 1. 五个根因（全部实测，行号基于基线）

| 编号 | 根因 | 位置 | 现象 |
|---|---|---|---|
| R1 | 同一帧内视觉 pass 执行 2～3 次 | `mascot_stage.dart` `_onSnapshot` + `_onTick` + `_pumpStageFrame` | 拖动掉帧、notifier 重复派发 |
| R2 | `Rect.contains` 右/下边排除被当作「合法区域」判定 | `mascot_director.dart` `_validateDragPath`、`mascot_world.dart` `accepts` / `acceptsSegment` | 沿输入框顶边（活动带底边）拖动被整段拒绝 → 突然停住 / 追不上手指 |
| R3 | 用 `Offset(0, -1)` 补偿 R2 | `mascot_stage.dart` `_onController` | 初始站位被抬 1px，且存在第二套几何规则 |
| R4 | 松手时 flush → dragEnd → pump，三次发布 | `mascot_stage.dart` `_endDrag` | 松手瞬间卡顿，trace 里 `snapshot.publish` 虚高 |
| R5 | 缺少「每帧采样合并数 / 快照数 / 拒绝数 / 输入→渲染延迟」汇总 | `mascot_stage.dart` | 无法证明退化，也无法定位下一次退化 |

## 2. 修复

### D1 · 视觉派发单点化（R1）

- `_onSnapshot()` 只做：记录快照、`_frameSnapshots++`、`_syncAnimationClock()`；Ticker 未运行时兜底渲染一次。
- `_onTick()` 才是唯一视觉 pass：`_flushDrag()` → 取快照 → `_renderFrame()`。
- 手势路径（drag start/end/cancel、tap、长按）不再调用 `_pumpStageFrame()`；画面在下一 vsync 出现。

不变式：**任意一帧内 `_applyAnimationFrame` + `_publishVisuals` 对同一 `nowMs` 最多各一次**，
由 `MascotStageState.visualPasses`（`@visibleForTesting`）锁死。

### D2 · 松手只发布一次（R4）

`_endDrag()` 取 `_pendingDragSurface` 里最新坐标（否则 `_lastDragSurface`）直接交给
`handleDragEnd()`：后者用同一个 `_validateDragPath` 校验终点，并从 `lastAcceptedPosition`
扫过整段，校验结果与「先 flush 再 end」等价，但只发布一次。

### D3 · 边界语义统一为闭区间（R2 / R3）

- `kMascotGeometryEps`（`mascot_viewport.dart`）作为唯一的边界容差。
- `MascotWorld`：foot-point 模式下 `bounds` 改**闭区间**（新增 `_inClosedBounds`）；
  `_footBlocked` 仍是「严格内部」——它们已按一个身体预扩张，贴边＝不重叠。
  `acceptsSegment` 与 `accepts` 同语义（`_segmentHits(..., strictAllEdges: true)`）。
- `MascotDirector._validateDragPath`：`physicalBounds.contains(swept.*)` 换成闭区间盒判定。
- 删除 `_onController` 里的 `const lift = Offset(0, -1)`。

### D4 · 几何术语（唯一权威）

| 术语 | 定义 |
|---|---|
| foot anchor | 画布 `(anchor.x, baseline)`＝脚下沿中点；基线以下的画布行是透明留白，不属于身体 |
| body box | `MascotViewport.actorRectAt()`：`drawWidthPx × drawHeightPx`，**底边压在脚点上** |
| activity band | `physicalBounds`：聊天页底边＝perch（输入框/插件行）顶边；**闭区间** |
| legal foot region | `legalFootBounds`：活动带左/右内缩半身宽、上边内缩身高、底边不变；四边都含 |
| avoid zone | `registry.avoids()` 的精确 Rect，经 `forbiddenLogical()` 预扩张；贴边合法 |

### D5 · 可观测性（R5）

每帧一条 `stage.frame`：

```text
dragSamples   本帧消费的拖动采样数（每 actor 最多 1）
dragMerged    本帧被合并掉的指针事件数
dragRejected  本帧被导演层拒绝的采样数（seq 未前进）
snapshots     自上一帧以来的快照数
visualUpdates 本帧真正写 notifier 的 actor 数（≤2）
latencyMs     本帧最早指针采样 → 视觉 pass 的毫秒数（最坏值，不是均值）
```

拒绝原因沿用既有字典：`noViewport / bounds / forbidden / segment / otherActor`。

## 3. 测试

- 新增 `test/pets/mascot_drag_bounds_test.dart`：贴地合法性、整段横扫、越过底边仍被拒、
  视口底边映射、贴禁区边的路径与 `accepts()` 同语义。
- 既有 `mascot_stage_motion_test.dart` 的「突发采样只消费一次」等 5 条保持绿，
  并新增「一帧一次视觉 pass」。

## 4. 回滚

单提交，仅动 4 个实现文件 + 1 个新测试 + 本文件。`git revert <sha>` 即整批撤销；
不动资源、不动 manifest、不动原生层，覆盖安装不受影响。
