# ADR-001 · 桌宠行为事实源（P4 前置）

> 状态：**已接受**（2026-12-08）
> 范围：Flutter 聊天页与 Android App 外悬浮层如何共享 A/B 的行为状态
> 约束：不得让 Dart 与 Kotlin 各自随机决定 A/B 的行为；进程后台/重建/熄屏后不得分叉

---

## 1. 背景

到 P4 为止，行为层在 Dart：

- `MascotRuntime`：唯一状态机，持有 A/B 的位置、目标、行为、冷却、拖拽事务；
- `MascotDirector`：推进决策；
- `MascotBehavior` / `MascotInteractionCoordinator`：候选动作与双人会话；
- `MascotSnapshot` / `MascotSnapshotCodec`：已有版本化快照与编解码。

Android 侧目前只消费旧 `PetState`（单角色、无位置/朝向/动作帧），P5 要显示的 A/B 双 Actor 需要位置、facing、action、frame、hitBounds。

三个候选：

| 方案 | 做法 | 风险 |
| --- | --- | --- |
| A | Flutter Runtime 唯一决策，向 Android 推送版本化 Snapshot / 动作指令 | Flutter 进程被系统杀死后行为停止（只剩最后一帧） |
| B | 行为核心迁移到 Kotlin，Flutter 订阅 | 重写现有 Runtime/Director/Behavior；P3 聊天页也要改订阅；双端一致性测试成本高 |
| C | Dart 与 Kotlin 各自随机 | 直接否决：同一对角色在两个宿主表现不一致，无法调试 |

---

## 2. 决策

**采用方案 A：Flutter `MascotRuntime` 是唯一行为事实源；Android 只渲染。**

具体：

1. `MascotRuntime` 继续在 Flutter engine 内推进，聊天页与悬浮层消费**同一份** `MascotSnapshot`；
2. P5 新增 `dsh/mascot_overlay` 通道，推送版本化 snapshot（复用 `MascotSnapshotCodec`），Android 不持有第二套随机源；
3. 推送频率分层：
   - 位置/朝向变化：最多 10–20 Hz，按帧合并；
   - 动作切换、双人会话 cue、拖拽事务：即时推送；
   - 无变化时不推（心跳只在悬浮层需要保活时发）。
4. Android 收到不兼容版本或资源未就绪时：保留最后可用画面，或回退旧 `PetState`/旧 pack，**不让角色消失**；
5. Flutter engine 由现有 `PetOverlayService` 保活（远程主机场景）；进程被系统杀死后，Android 保持最后一帧，不自行继续决策；
6. 熄屏/暂停/TickerMode 关闭时，Runtime 暂停推进，Android 冻结当前帧，恢复后从同一 snapshot 继续。

---

## 3. 为什么不是 B

- 现有 `MascotRuntime/Director/Behavior/Interaction` 已通过 690 个宠物测试，迁移等于重写；
- P3 聊天页需要逐帧位置、拖拽事务、viewport 重采样，Kotlin 版还要为 Flutter 再做一套订阅桥；
- 双端各自维护决策，最容易出现「聊天页 A 在走、桌面 A 在站」的分叉，与方案 §6 的「一个行为事实源」直接冲突。

**例外**：若将来要求「Flutter 进程不存在时 A/B 仍自主行动」，再单独立项评估 B，不在本轮范围。

---

## 4. 后果

| 影响 | 处理 |
| --- | --- |
| Android 渲染依赖 Flutter 进程 | `PetOverlayService` 保活；进程死亡保持最后一帧，不假装还在决策 |
| snapshot 需要跨通道序列化 | 已有 `MascotSnapshotCodec`，P5 只加通道与方法，不新造格式 |
| 推送频率与功耗 | 位置合并到 10–20 Hz；无变化不推；动作事件即时 |
| 双端一致性测试 | P5 用同一 snapshot fixture 分别喂 Dart 渲染与 Kotlin 解析，断言 actor/action/frame 一致 |
| 旧 `PetState` 兼容 | P5 保留旧 payload 解析，snapshot 不可用时回退 |

---

## 5. 对 P4 的直接要求

- 动画控制器只消费 `MascotPlayCommand`（actor + actionId + facing），不自己决定行为；
- 控制器不持有 Timer，由渲染宿主按帧调用 `advance(nowMs)`；
- 缺动作时交给 fallback（旧 pack），不得用 walk 帧冒充 idle；
- A/B 的播放状态分离，A 换帧不触发 B 重绘；
- dispose / 暂停 / 后台安全停止，不留下未取消的回调。

本轮 `QSequenceAnimationController` 按这些约束实现，但**不接生产渲染**（P3 未开）。
