# M3.1 · 运动与渲染基础修复

> 分支：`ui-chuan-shui`　基线：`bc052981`（MASCOT-03 + 预览开关）
> 范围：只改渲染/时间/输入消费，不改行为决策。

## 1. 移动不再瞬移

问题：`MascotStage` 用的是 `actor.position`——那是 director 上一次 tick 的采样值，而 tick 可能是几秒一次（绝对时间移动 + 稀疏调度）。角色会站着不动，到达时瞬移。

修复：

- 新增 `mascot/mascot_visual_position.dart`：`mascotVisualPosition(actor, nowMs)`。
  - 有 `movement` 时返回 `movement.positionAt(nowMs)`（运行时路径校验用的同一函数）；
  - 无移动时返回已解析位置；
  - 到达后精确返回目标，不越界、不回跳。
- 舞台 Ticker 每帧用**唯一时钟** `_clock()` 计算 A/B 各自的显示位置，推给各自的 notifier。
- PNG 帧时钟与移动时钟独立，但共用同一个 `nowMs`。
- 拖动开始时抓取偏移按**当前显示位置**的脚点计算，不是 director 的旧采样。
- 行为层仍然是唯一事实源：这里只插值 director 已经提交的 `MascotMovementSpec`。

对应测试：`mascot_visual_position_test.dart`、`mascot_stage_motion_test.dart`
（中途位置、到达精确、五秒内不倒退、抓取不回跳）。

## 2. 拖动按 vsync 消费

问题：`onPanUpdate` 每个 pointer 事件直接 `handleDragUpdate`，而后者强制发布 snapshot；120Hz 采样 + 60Hz 刷新会把过期事件排队逐个播放，角色落后手指。

修复：

- `_updateDrag` 只写 `_pendingDragSurface[actor]`（覆盖式，永远保留最新）。
- `_onTick` 每帧最多消费一次（`_flushDrag`），旧样本直接丢弃。
- `_endDrag` 先 flush 最后一个有效位置，再提交 `handleDragEnd`。
- `_cancelDrag` 清空 pending，不播放落地动作。
- 继续使用 `DragToken` 与 runtime 的路径校验；拖动不会碰 B 的 token、clip 或时间线。

对应测试：五秒拖动（120Hz 采样 / 60Hz 帧）中 `pendingDragUpdates <= 1`，A 与 B 始终保持间距。

## 3. 局部重建与资源

- 每个 actor 一个 `ValueNotifier<_QMascotVisual>` + `_QActorLayer`：
  - 位置或帧变化只重建该角色的 `Positioned`/`QMascotActorRenderer`；
  - A 换帧、A 移动都不会重建 B，也不会触发 `MascotStage` 的父级。
- `MascotStage` 只在首次出现、viewport/mode 变化时 `setState`；快照到达不再整页 rebuild。
- Manifest 只解析一次；每帧不读 JSON。
- `QMascotActorRenderer` 继续用 `gaplessPlayback` + 按 clip 预热，只保留当前动作的帧，不一次性解码 167 张。
- 拖动中帧/clip 不变时不重新解码图片。

## 4. 仍待真机确认

- Profile 构建下 60Hz/120Hz 的 UI/Raster 帧时间；
- 连续拖动 5 秒、A/B 同时动画时的内存曲线；
- 目标 vivo 设备上的手感与脚底对齐。

自动化只能证明「时间与几何一致、样本不排队、局部重建」，不能替代真机 Profile。

## 5. 测试入口

```bash
cd app
flutter test test/pets/mascot_visual_position_test.dart \
  test/pets/mascot_stage_motion_test.dart \
  test/pets/mascot_stage_test.dart \
  test/pets/mascot_stage_q_test.dart
```
