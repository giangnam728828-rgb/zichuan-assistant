// 模型调用的并发闸门（V5.0 · 第四部分 · P0）。
//
// 「议会成员依次回答」「团队任务图逐个执行」不能只是 UI 上把气泡排成一条：
// 真正要保证的是**同一时刻只有一个模型请求在飞**，否则两位成员会同时烧钱、
// 消息按完成顺序插队，看起来串行、实际并行。
//
// 上限只有这一个来源：议会 `_eachSeat` 的 worker 数、团队 `TeamRunScheduler`
// 的通道、`TeamOrchestrator.maxConcurrency` 的默认值都读它。要改并发策略，
// 改这里一处，不要在各页面各写一份数字。

/// 模型调用闸门。
abstract final class ModelCallGate {
  /// 同时在飞的模型调用上限：**恒为 1**。
  ///
  /// 调大它不是「调优」，是改产品语义：议会/团队的串行呈现、进度由消息状态
  /// 体现、取消后「没开始的席位不再启动」都建立在这个 1 上。验收里
  /// `maxConcurrentModelCalls == 1` 卡的就是它。
  static const int maxConcurrentModelCalls = 1;

  /// 一条通道上同时跑几个调用者（`Future.wait` 的 worker 数）。
  static const int workersPerChannel = maxConcurrentModelCalls;

  /// 一个团队同时允许几条模型通道。
  static const int channelsPerTeam = maxConcurrentModelCalls;
}
