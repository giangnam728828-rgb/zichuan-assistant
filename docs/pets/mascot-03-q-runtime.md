# MASCOT-03 · Q 版双角色正式动画接入

> 阶段：MASCOT-03（App 内双角色舞台）
> 基线：`de0fc65b5da40c54ae4a8eff83af3dc1d90e60d0`（P2 正式资源导入）
> 分支：`ui-chuan-shui`

本阶段把 P2 导入的 A/B 逐帧 PNG 接到聊天页的 `MascotStage`，替换占位色块。
不涉及 Android 原生悬浮窗，不改变正式版默认开关。

---

## 1. 数据流（唯一行为源不变）

```
MascotRuntime（行为/位置/facing）
    ↓ MascotSnapshot
MascotStage（生命周期、Ticker、输入）
    ↓ QActionProjector（确定性过渡，只读 snapshot）
QSequenceAnimationController（命令 → 当前帧）
    ↓ QAnimationLibrary（manifest 解析，一次）
QMascotActorRenderer（640×720 PNG）
```

- 投影层不产生随机行为、不创建 Timer；起停/转向只是同一状态的表现过渡。
- 控制器不创建 Timer/Ticker；舞台每帧调用 `advance(nowMs)`。
- A/B 各有独立的 `_Playback`，A 换帧不会重置 B。

## 2. 动作映射（本轮固定）

| 运行时语义 | Q 动作 | 说明 |
| --- | --- | --- |
| 正常待机（含 `idle_sit` / `idle_look_around`） | `idle_breathe` | 无专属资源的待机变体回退到基础待机 |
| 明确眨眼 | `idle_blink` | 一次性；当前 Runtime 不主动产生 |
| 起步（新朝向） | `turn` → `start_walk` | turn 是 `front_left` / `front_right` |
| 起步（同朝向） | `start_walk` | 不重复转身 |
| 移动中 | `walk` | **冻结 walk-v2**，不自动切 walk-v3 |
| 停止 | `stop_walk` | 一次性，回到 idle |
| 点击 | `tap` | 真实 `onTap`；移动中不打断步态 |
| 长按/抚摸 | `touch` | 真实 `onLongPress` |
| 拖动开始 | `drag_lift` | Runtime 接受 DragToken 后才发 |
| 松手 | `drag_land` | 正常 dragEnd |
| 取消拖动 | 直接回基础动作 | 不播放落地动作 |
| work / error / react / pair / sleep | `idle_breathe` | 安全基础姿态；绝不伪装成 tap/wave/walk |

`QMascotActionCommand.fallbackFrom` 记录被回退的 canonical action，便于测试与日志。

## 3. 方向解析

Manifest 的三个方向空间严格分开，不互相回退：

| 动作 | 方向 |
| --- | --- |
| `walk` / `walk_v3` / `start_walk` / `stop_walk` | `left` / `right` |
| `turn` | `front_left` / `front_right`（正面 → 左/右） |
| `idle_*` / `tap` / `touch` / `drag_*` / `wave` | `front` |

`QDirection` 同时保留 `requestedFacing`（运行时来源）与 `kind`（方向空间）。
`QFrameSnapshot.requestedFacing` / `direction` 可在测试与调试面板中核对。

## 4. 画布、尺寸与命中

- 画布 640×720，`anchor = (320, 712)`，`baseline` 距底 8 px（透明）。
- 舞台显示高度 `kQMascotCanvasHeight = 72dp`，等比宽度 `64dp`（不是旧的 56×72）。
- `MascotViewport` 的 draw box 就是这张画布：碰撞、边界、禁区都按 64×72 预留；
  A/B 的图片始终保持 640:720，不拉伸。
- `hitBounds` 是 manifest 的稳定命中框（idle 帧并集内缩），**不是**显示尺寸：
  - 渲染时按 `scale = 画布宽 / 640` 转换到本地坐标；
  - 命中框之外（画布透明角）`hitTest` 返回 false，事件穿透到聊天页；
  - A/B 各自独立，点击一个不会误触另一个。
- 首次绑定用 `MascotViewport.chatPairPlacement()` 把两人放在输入框上沿；
  之后 viewport 重绑只做合法 clamp，不回到逻辑中心（身份与位置保持）。

## 5. 暂停 / 后台 / 不可见

`MascotStage` 在以下任一条件不满足时停止 Ticker，并冻结控制器与投影层的时间线：

- `MascotStageMode.duoReady`；
- `MascotRuntime.isRunning`；
- `TickerMode.valuesOf(context).enabled`；
- App 生命周期为 `resumed`。

恢复时 `resume(nowMs)` 把播放基准平移到当前时刻，不跳帧、不重播已完成的一次性动作。
一次性动作完成后会离开活跃播放集合，但末帧继续显示，直到新命令替换。

## 6. walk-v3 内部入口

`walk` 默认仍指向冻结 walk-v2。内部预览页（`--dart-define=qWalkPreview=true`）新增
`walk-v2 / walk-v3` 切换，仅用于真机对比，不改变 `QActionProjector` 的默认映射。

## 7. 回退

- manifest 加载失败：保留旧占位绘制，角色不消失。
- 单张 PNG 缺失：`Image.errorBuilder` 回退到占位绘制。
- 动作没有 Q 资源：回退到 `idle_breathe` 基础姿态，不借用 walk 帧。
- `hitBounds` 缺失：使用整张画布作为命中区（安全但保守）。

## 8. 测试

- `test/pets/q_sequence_animation_test.dart`：方向、一次性完成、loop 权威、暂停、A/B 独立、stop/dispose。
- `test/pets/q_action_projection_test.dart`：映射表、turn/start/stop 时序、tap/touch/drag cue、回退、去重。
- `test/pets/q_mascot_actor_renderer_test.dart`：真实 PNG、比例、anchor/baseline、hitBounds、穿透、A/B 独立、缺失资源。
- `test/pets/mascot_stage_q_test.dart`：真实角色接入、idle 推进、点击命中、拖动不重置 B、暂停/恢复、Ticker 释放、viewport 重绑、release 门控。
- 原有 `mascot_stage_test.dart` 继续覆盖三态、拖动事务与生命周期。
