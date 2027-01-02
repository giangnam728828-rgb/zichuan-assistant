# T1｜R 能力矩阵：谁看到了哪一层证据？

**ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001** · 编码 AI B 静态审查稿 · 主管 ChatGPT 独立复核

**`IMPOSSIBLE_UNDER_CURRENT_BOUNDARIES`**。 在给定冻结源码、旧证据和获准观察路径中，未找到能同时独立保全 Node 原始双流、见证合法等待者实收终态及回收的已证明机制。即使 W 顺利结束，这两条链仍各有缺口；W 中途死亡时连事后副本也可能没有。此结论不外推到所有系统，也不是因本轮禁止测试就推定不可行。

**分稿索引**　①–③ [T2 原始管道](<RAW-PIPE-CAPTURE-FEASIBILITY.md>) · ④–⑤ [T3 等待与回收](<WAIT-STATUS-FEASIBILITY.md>) · ⑥–⑦ [T4 生灭与时钟](<LIFECYCLE-CLOCK-SOURCE-MATRIX.md>) · ⑧及合取结论 [T5–T6 边界与另授权项](<BOUNDARY-CONCLUSION.md>)。

## 1　判定口径与真实连接

矩阵中“能”只指有具体来源且能在约束内取得该项所需证据；“不能”指完整能力未证，保留同格写明的局部事实。**能读到文件、能在内存中处理、能在对象失效后独立复核，是三种不同能力。** 权限栏区分既有主体的权限与独立观察所缺权限，不授予任何新访问权。本表仅据封存材料和接口语义分析，未查询实时进程。

- [前置设计的 R 定义](<../ZA-P0-PR4B-CPU-06-DESIGN-002/DESIGN-002-READONLY-REVIEW.md#L71-L82>)：R 是受信、只读、独立存活的证据来源，需从 W 创建前覆盖至合法等待和封口；未证现有设备具备此能力。W 是冻结包装进程，S 是拟议独立监管，C 是拟议只读采集器。下文 **旧 C** 指兼任采样与控制的旧程序，不把它当成已分离的 S/C。N 专指 W 直接子进程进入 Node 映像后的阶段。
- [正式输入记录](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L78-L96>)与[三件对应关系](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/README.zh.md#L12-L16>)指向 `678c626bc4c67cf68b214b00606b6ae424161979`，不是后继 `7076083a…`。以下用工作区同版三件；未把对应版本说成找回了原临时 Python 源，也不从解释器路径认定具体版本。H、D 分指旧宿主样本、事后找回的处置日志物理行，不是帧号或共用序号。

|连接与持有人|实际数据路径|边界|
|---|---|---|
|旧 C → W（外层）|[旧 C 创建 W](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L55-L65>)，拿到 W 的 stdout、stderr 管道和 W 的 Popen；[循环后才排空](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L86-L104>)，按行首查 TRACE，另查复制目的地。|[W 在自身进程导入驱动](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L12-L17>)；[完整路径](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L45-L53>)在 capture、评估及存盘后打印整体 JSON，按失败项返回 0/1。不是逐条转发 N；延后排空有反压风险，未证实际阻塞。|
|W → 启动链 → N（内层）|[冻结命令和管道](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L210-L226>)：chroot → sh → exec，另建会话和两条 PIPE。W 持读端与子对象。[本案不属权限模式](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L28-L34>)，亦非 CLI，走 [90 s communicate](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L225-L257>)。|内外四条流、两段父子关系；没有一条管道贯穿 N 与旧 C。两层都设新会话；不能把针对 W 组的动作当作已送达 N。处置日志是另一个文件，不经这四条流。|

## 2　R 能力逐项判定

### ①–③　原始双流与顺序

按[双账条件](<../ZA-P0-PR4B-CPU-06-DESIGN-002/PROCESS-EXIT-STATE-MATRIX.md#L40-L48>)分开成功提交和 W 成功读回。逐流绑定端点、写者与映像代次，保留原字节、偏移、错误、长度、摘要、丢失计数和封口；不能把 W 未读尾部算作已读。空流也要全程无损、无成功提交、读写总长为零、最后写端关闭且正长度读请求返回 0。

|能力|数据源与取得路径|权限需求|可见片段、真实性缺口与判定|
|---|---|---|---|
|① Node stdout 原始字节|[普通 TRACE](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L48-L54>)经控制台；[earlyExit](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L136-L145>)在条件成立时直写 fd 1。W 取得内层字节后才[替换、写盘、计算原始及副本摘要](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L256-L262>)。|唯一读者 W；审查者可读已交副本。R 需有获准的独立无损留存与受控原件访问，不能增读端、tee 或改 W。|**不能。** W 可暂持字节；外部至多见处理后字节及摘要。[评估读文本再拆行](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L283-L287>)又是派生层。替换后摘要不能补原文；整管道内容未经写者绑定也不能全归 N。|
|② Node stderr 原始字节|[报错路径](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/frozen.json#L57-L89>)与[看门狗路径](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/frozen.json#L146-L152>)分别有 stderr 写调用；经独立 PIPE 到 W，同样替换后写副本。|W 独读第二管道；R 也须独立覆盖此流并有受控保全权限。无权从目标内存取回、增加读者或延长端点寿命。|**不能。** 调用点和退出栈不证具体错误文本、成功写入量、抵达 W 或 EOF。外层 stderr 为空不能证明 N 未作输出。即便某次未替换也不是跨故障保全能力。|
|③a 单流写入顺序与偏移|应取实际入队片段与读返回；W [只对两份聚合结果逐一处理](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L250-L262>)。|需不消费数据的独立管道对象、引用变更及成功提交记录权；旧路径未给。不得复制端点、中转或更改寿命。|**不能。** 完整返回至多给各流读出串的字节顺序；无逐写边界、并发交织、短写成功前缀、逐读偏移和缺口账。替换可能改变后续位置，不能直接套用文件偏移。|
|③b 两流之间的顺序|可见[局部 seq](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L48-L54>)的生成逻辑、[W 保存次序](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L258-L262>)和外层接收路径；无同钟写入见证。|须有两流源侧时界、身份和因果记录读取权；现有文件权限不提供，禁止 tracer 或注入。|**不能。** 先存 stdout 再存 stderr 是处理次序。外部即使见写请求也非成功入队、内容或读回证明。分流记偏移；只认有证的先后，不新增跨流全序要求。|

**可核的对照，不是本次补件。** [另一次同版命令记录](</sdcard/zichuan2/evidence/attempt01/dispose-error/command.json#L36-L46>)的 stdout 替换 1 次、两摘要不同；stderr 替换 0 次、两摘要相同。后者在信任该次 W 和副本完整性的条件下，可旁核副本与 W 读到的串一致；不能推及未读字节、逐写归属或其他次。正式 EXEC 的[原清单](<../ZA-P0-PR4B-CPU-06-EXEC-001/SHA256SUMS#L15-L22>)中，外层两流与事件文件均为空，目标输出仅列 fixture 与变体记录，连这类内层对照数据也没有。

### ④–⑤　终态与消费是两个事实

|能力|数据源与取得路径|权限需求|可见片段、真实性缺口与判定|
|---|---|---|---|
|④ Node 实际 wait 状态|应取 W 对同代 N 的真实等待接口、返回 PID、原始 status 及 ABI、标志、错误和时界，并核独立进程终止事件。[W 保存的是 child.returncode](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L267-L280>)。|通常仅直接父 W 等 N；R 需有对这次返回的非消费式独立见证权。旧 C 持有的 Popen 只对应 W，未证有权等 N。|**不能。** 归一值与超时布尔量不保留原始状态字、core 位等；不从 API 调用推定底层接口或成功返回。旧 C 的 [stat 解析](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L10-L14>)不含字段 52；即使某刻可读该字段也非 W 的返回。|
|⑤ wait/reap 完成证明|取同代终态被合法 owner 实际消费的返回，核对亲子及收养链。[W 的 group_gone 和 reaped](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L267-L276>)来自组信号 0 检查与 PID 路径不存在。|不得增加第二个 waiter。S 仅为设计：预先登记并确认 subreaper、W 已死、确证同代 N 已改隶 S 且终态未被消费后才谈接管；本案无此证明。|**不能。** 路径消失、僵尸或组查询不证明谁消费；`waitid` 的 `WNOWAIT` 既不赋权也不消费。W 死前已消费但未落盘、未消费后改隶，两种情况不能凭外层结果区分。|

[等待条件](<../ZA-P0-PR4B-CPU-06-DESIGN-002/PROCESS-EXIT-STATE-MATRIX.md#L32-L38>)和[接管限制](<../ZA-P0-PR4B-CPU-06-DESIGN-002/PROCESS-EXIT-STATE-MATRIX.md#L50-L54>)要求独立见证唯一消费，而非再等一次。即便已证进程终态，缺消费证据仍须单列原等待者实收未知；反之，成功回收直子也不能证明全部后代消失。

### ⑥–⑧　代次、时钟与异常分轴

|能力|数据源与取得路径|权限需求|可见片段、真实性缺口与判定|
|---|---|---|---|
|⑥a PID 生命周期|旧 C [按父号枚举、读分时快照](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L27-L50>)，再[按名称或参数判角色](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L65-L78>)。|历史读取只说明当时若干条目可见；完整链需获准读取隔离域内无缺口的出生、exec、父属变更与终止事件，未见该来源。|**不能。** [H2358–2361](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/host-samples.jsonl#L2358-L2361>)可见 23068 → 23113 → 26157；起点同为 27978443 的 26157 在 H2359 仍是 chroot，却已被标 node，H2361 才见 Node 首词。无精确 exec 界、全寿命或同 tick 复用排除证据。|
|⑥b TID 生命周期|旧 C 枚举 task，分读 stat、status、schedstat；[线程复核](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/threads/README.md#L7-L14>)另按 Tgid、Pid、起点对核归属。|需逐任务可见性及独立线程出生、退出、复用和缺失记录；旧静态件不授予实时读取权。|**不能。** [H3606–3607](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/host-samples.jsonl#L3606-L3607>)组长成功，另一 TID 起点不同仍属同组；PPID 自比和强求同起点不可靠。[H3617](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/host-samples.jsonl#L3616-L3617>)仅 26427 失读，无起点；不是该线程或 N 已退出的证据。|
|⑦ 统一单调时钟|[旧 C 帧界](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L63-L81>)用 monotonic_ns；普通 TRACE 用 hrtime.bigint，earlyExit 无常规 seq/ns；[处置记录](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L5-L16>)用 performance.now，[退出监听才批写](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L108-L118>)。|需有可信同一时间域及逐源、逐代、逐发射线程的源侧读钟或有界映射见证权；既有日志可读，未证有此记录。|**不能。** 本地先后或跨度可核；无共用原点、速率与误差保证。[D59–67](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/disposals.jsonl#L59-L67>)中的 [start](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/frozen.json#L128-L138>) 与 [ms](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L56-L58>) 分别对应阶段起点和订阅回调记录，不是跨钟锚。换单位、接收时刻、mtime 均不能给关停阶段分配 CPU。|
|⑧ 采集器异常与目标退出的区分|查旧 C 的 [坏帧、跳出及处置](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L81-L89>)、分主体结果和 D 栈；下节逐轴反证。|读旧日志足以区分字段主体；完整裁决还须不依赖 C 存活的监管、各自等待权及 R 的独立保全。旧 C 不能代理 N。|**能区分已记异常属于谁；不能独立闭合双方终态。** C 停不代表 N 退；W 退不等于 N 退。采样、到期、业务及回收分记，证据不足不互填。|

身份与对时按[前置同源约束](<../ZA-P0-PR4B-CPU-06-DESIGN-002/CLOCK-CORRELATION-SPEC.md#L24-L35>)核对运行标识、boot_id、PID 与时间命名空间、进程及线程生存期、映像代次与发射点。各源须能映射到同域 `CLOCK_MONOTONIC` 整数 ns 并给出误差界。末次文件写者不一定是各事件发射者；[D33](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/disposals.jsonl#L33>)可佐证 Loader 调用栈，不替代同代 TID 和时钟证明。

## 3　⑧ 的反证：同一旧案为什么必须分轴

1. **证据轴。** [旧 C 退出 78](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collector.exit#L1>)对应采集无效。[正式结果](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L66-L77>)同时记失读和外层超时；[结果生成式](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L100-L104>)以角色帧代替 Loader，以有帧且无 bad 判 valid。静态反例：即使 assessment 缺失，也有落入 COMPLETED 的代码路径，不是本案实际落判。
2. **期限轴。** 旧 C 因坏帧 break 后，仅凭 W 的 poll 仍为 None 即标 100 s 并向 W 组请求 SIGKILL，未复核截止。[旧时标复核](<../ZA-P0-PR4B-CPU-06-DESIGN-002/DESIGN-002-READONLY-REVIEW.md#L68-L69>)的帧包络仅 51.519674112 s，不是 W 寿命或信号时刻。W 的 90 s 从首次通信计时起，与外层不同；[D25](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/disposals.jsonl#L25>)仅注册，不能证明 5 s 回调，也不能证明另一路 2 s 竞争由计时器获胜。
3. **业务轴。** [D7454–7460](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/disposals.jsonl#L7454-L7460>)可定位至上述报错路径的 `proc.exit(1)` 请求；[同样有 29 个调用、14 个 Fiber 区间未闭合的截面](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/comparison/README.zh.md#L5-L16>)在其他负例中也曾随后闭合。自然负例须实收 1、[一次 beforeExit 及关闭条件](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L393-L399>)和全部冻结断言；[正式评估缺失](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L97-L99>)，不补判失败复现、通过或根因。
4. **回收轴。** 旧 C 所记 `child_exit_code=-9`、`child_reaped=true` 均指 W，后者只是 poll 非空；不转写为 N 的实收码、致死信号或成功回收。N 终态、等待者实际返回及残留均待证；不得用 W 先死的假设填补先后关系。

**边界结论。** 若要补证，须先另案明确允许的无损原件保全位置与访问、唯一等待者返回见证、独立生命周期与同钟来源、监管失效托管及其验证权限。改 W、改变管道或等待拓扑、增加运行程序或系统观测方式都不是本案可用能力；即使单项获准也不自动满足其余条件。原 EXEC-001 保持 `INVALID_EVIDENCE — RECOVERED_EXIT_TRACE_ATTACHED`；DESIGN-002 是完整文稿而非 R 实装证明；CPU-06 正式采集未授权，`BLOCKED_NOT_RUN`。本稿不构成实现、自检、复跑或验收许可。
