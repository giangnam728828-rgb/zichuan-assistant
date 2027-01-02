# 平台独立见证能力｜主管复核入口

**`PLATFORM_WITNESS_NOT_ESTABLISHED`**

**现有材料尚不能证明当前候选平台具备方案 B 所需的独立见证能力。** Linux 有管道、等待、进程引用、时钟和文件同步接口，但能完成操作，不等于能让第三方核实谁在何时真正收到了什么。尤其缺少两种原件：管道实际接受的每段字节，以及属于唯一读者或等待线程的真实返回凭据。

|项目|本次范围|
|---|---|
|知川助手 · 编码 AI B|`ZA-P0-PR4B-CPU-06-DESIGN-005` · 2027-01-02 UTC · 只读资料审查，待 ChatGPT 主管独立复核|
|前置依据|[DESIGN-003 正文](https://github.com/giangnam728828-rgb/zichuan-assistant/tree/70b919feb62a41084e0eee7517e090a39d2ba446/ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001)；[DESIGN-004 固定提交](https://github.com/giangnam728828-rgb/zichuan-assistant/tree/634a3d3e8f1d5a7f41b817bc19afa8075c7006e8/ZA-P0-PR4B-CPU-06-DESIGN-004) `634a3d3e8f1d5a7f41b817bc19afa8075c7006e8`。方案 B 是待证条件，不是现成实现。|
|当前实证|[六项逐项判定](<CAPABILITY-MATRIX.md#L9-L20>)均为 `UNKNOWN`；没有达到 `SUPPORTED_AND_VERIFIED` 的项目。[来源登记](<SOURCE-REGISTER.md>)逐项给出版次、位置与查阅日。|

## 决定结论的三个反例

1. **写成多少，不等于知道写在哪里。** 两个线程各写一字节，入口 A 先、出口 B 先，两次都成功。A 可能在入队前被暂停，也可能入队后才被暂停，队列分别可以是 BA 或 AB。即便另有一份读回文件，也不能从中核出每个写者及每次提交边界。两路流必须分别判断。见 [T2 §2](<PIPE-WRITE-WITNESS-CAPABILITY.md#L17-L33>)、[§5](<PIPE-WRITE-WITNESS-CAPABILITY.md#L60-L86>)（W01–W09、K04–K08）。
2. **少了一个字节，不能猜它在哪一步丢了。** 假设已证提交 ABC，独立材料只有 AB。C 可能还没读到，也可能已交给读者、但记录者先死。旁路 `read` 会分走字节；`tee` 只复制当时尚在队内的前缀，不签收原读者的返回。即使读到 EOF，也不能证明此前没丢记录。见 [T3 §3–4](<PIPE-READ-WITNESS-CAPABILITY.md#L25-L46>)（R01、R05–R12）。
3. **清除成功，不等于交付成功。** 普通僵尸路径可先清除，再因状态写回失败而使等待调用返回错误。反过来，`waitid` 带 `WNOWAIT` 可以交出终态信息而不消费。退出、通知、调用返回、唯一等待者实收和消费必须逐项辨认。见 [T4 五命题和源码次序](<WAIT-REAP-WITNESS-CAPABILITY.md#L7-L39>)（A01–A02、A07）。即使[较新内核能够另查退出字段](<WAIT-REAP-WITNESS-CAPABILITY.md#L49>)，它也不指认谁已成功收到状态。

三者都是由规范、固定版本源码与证据要求推得的可能情形，**不是在目标上观察到的故障**。在 004 假设中，把旧包装进程 W 的读、等职责交给监督方 S，最多改变谁掌握原件。删掉 S 的报告以后，若只剩保全方 J 的收件证明，仍不能核实 S 报告的内容确实来自那次操作。

## 平台、时钟和保全还有哪些缺口

- **平台。** [T1](<PLATFORM-BASELINE.md#L7-L38>) 中 Ubuntu 24.04.5 LTS、aarch64 和 `6.12.23-android16-…` 来自旧预检。它不是本次角色的配置或权限证明。[上游同数字版本与 AOSP 对照](<CAPABILITY-MATRIX.md#L57-L63>)只证明各自版本的代码；缺少当前内核、PID/mount/user/time 视图、cgroup 可用性、主体权限及实际安全策略的可信对应。
- **身份与钟。** [T5 §1–5](<CLOCK-LIFECYCLE-PERSISTENCE-CAPABILITY.md#L7-L58>)：同号同 tick 也可能换过映像或执行线程。旧帧曾把 chroot 提前标成 Node。归档中的 1 ns 是标称分辨率；没有同代事件原点和误差上界，不能拿批写、接收时刻或文件时间给关停 CPU 定位。
- **独立保全。** [T5 §6](<CLOCK-LIFECYCLE-PERSISTENCE-CAPABILITY.md#L60-L92>)：`write`、`close`、`fsync` 和 `rename` 能证明的事实不同。未证明记录者被杀、磁盘满、重启或采样失效时，哪些不可替代的原件已在故障发生前独立落盘、还能按代次取回。

## 为什么停在“尚未确立”

局部 API 的正式支持是正面资料，但没有一条完整独立见证在本目标得到核实，不能据此判为部分可行。本文也没有穷尽厂商可能提供的受支持能力；指定接口不提供某项证明，不能推出整个平台绝对不可能。现有材料足以拒绝放行，不足以作永久否定。

能改变判定的首先是**已有、可核验的平台资料**：与候选构建对应的正式能力及授权说明；直接区分成功提交、真正交付、状态消费与故障前持久范围的同代证据；覆盖进程与线程生灭、源时钟和误差的可追溯依据。缺任何一项仍须保留缺口。本稿不提出新采集器，也不建议以试跑补证。

## 交付和停线

- `CPU-06 = BLOCKED_NOT_RUN`。
- `EXEC-001 = INVALID_EVIDENCE — RECOVERED_EXIT_TRACE_ATTACHED`。旧唯一机会已用。[旧结果](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L66-L99>)及[找回的 7,460 行说明](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/README.zh.md#L3-L24>)中，控制方 78、W 的 −9、栈中请求 1 都不是 N 的实收。未填补旧案缺口。
- `PR #4 = FROZEN`；`PR #5 = FROZEN`。没有启动 Node、探测器、测试或采集器，没有读取目标管道、执行等待实验、追踪或注入；未改冻结代码和历史原件，未提交、推送、建 PR、合并或发布。

本地九件中，[SHA256SUMS](<SHA256SUMS>)覆盖其余八篇 Markdown，按原字节、相对文件名复算，不自哈希。校验只证明交付字节一致，不证明现场能力。**下一步仅交主管独立复核。** 复核本身不解除阻断；平台能力可信证明、单独批准边界改变及新正式执行授权均不可省略。
