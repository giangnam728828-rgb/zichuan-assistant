# CPU-06 DESIGN-003｜R 可行性裁决依据 · T5 / T6 主管入口

**`IMPOSSIBLE_UNDER_CURRENT_BOUNDARIES`**

冻结包装进程（W，含驱动）是内层两根管道的唯一读者，通常也只有它作为父进程有权消费 Node 子代（N）的终态。W 没有向外提供可独立核验的原始双流读写记录，也没有交出成功消费终态的原始系统返回。外层采集器接到的是 W 自己的输出和状态。现有获准材料未证明有独立来源或来源组合能在不改动冻结链、不增加第二个读者或等待者、不改变管道寿命、无追踪与注入的条件下同时补齐两处。因此，按本任务的证据标准，**不存在满足全部条件的已证明机制**。这不是对所有主机或未来技术的普遍否定。

任务 `ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001` · 2027-01-02 UTC · 编码 AI B · 主管 ChatGPT 独立复核。仅做只读源码审查与静态可行性分析；不自验收，不发运行许可。

|主管需区分的对象|保持的状态|
|---|---|
|[EXEC-001 原判](<../ZA-P0-PR4B-CPU-06-EXEC-001/RESULT/verdict.json#L2-L23>) 与 [HANDOFF-09 勘误](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/README.zh.md#L3-L24>)|`INVALID_EVIDENCE — RECOVERED_EXIT_TRACE_ATTACHED`。一次正式机会已用；找回的是独立处置记录及退出栈，不是内层实收状态，不回填旧件。|
|[DESIGN-002 交接](</sdcard/zichuan2/ZA-MASTER-001_PR4B_交接手册.md#L642-L666>)|据用户带回的主管复核，文档交付完整、可归档；R 的可执行性尚未通过。设计要求不是现存设施。|
|DESIGN-003 与下一次 CPU-06 正式采集|本件只判当前边界下的可行性。**正式采集未授权，`BLOCKED_NOT_RUN`**；无新测试、退出码、根因或技术放行。|

**复核索引。** 先看下文 §1 的两个独立缺口，§2 核动作边界，§3–4 决定是否另签。文末附六案实物对照与归档指纹。要逐项追问来源、权限和限制，查 [T1 能力矩阵](<R-CAPABILITY-MATRIX.md>)；追问“原字节在哪儿”，查 [T2 双流](<RAW-PIPE-CAPTURE-FEASIBILITY.md>)；追问“谁等到了谁”，查 [T3 等待与回收](<WAIT-STATUS-FEASIBILITY.md>)；追问“何时、哪一代线程”，查 [T4 生命周期与时钟](<LIFECYCLE-CLOCK-SOURCE-MATRIX.md>)。前置基准是 [DESIGN-002 准入条件](<../ZA-P0-PR4B-CPU-06-DESIGN-002/NEXT-RUN-ENTRY-GATE.md#L53-L75>)。

## 1 · T6 判定依据：两个独立缺口

**判别标准。** N 是 W 启动的子代成功切到 Node 映像后的阶段；S、C 分别是设计中的独立监管与只读采样角色。R 是须先证明的受信记录能力，不是另一名管道读者、waiter 或本次新增的程序。按[原始双账与唯一等待者契约](<../ZA-P0-PR4B-CPU-06-DESIGN-002/PROCESS-EXIT-STATE-MATRIX.md#L17-L48>)，至少要在**同一尝试、同一代 N** 上同时证明 A 和 B；只要任一项无已证来源，主管的核心问题就已得到否定答案。以下两项分别缺证，不依赖历史执行恰好失败这一事实。

### A · 哪些字节由 N 写入，哪些被 W 读到？

1. [W 在本进程加载驱动](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L12-L17>)，[先 capture、再评估并输出整包 JSON](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L45-L53>)。[冻结驱动](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L210-L226>) 给子代另开会话、分别接 stdout 和 stderr。外层旧采集器[自己接的两路](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L57-L61>)属于 W；完整排空它们也不是在读 N。
2. 即使 W 顺利走到[通信返回与保存](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L250-L263>)，内存中的两串字节、替换后的磁盘字节、替换前摘要、[再解码的文本](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L283-L286>)也须分开。没有替换时，保存件可能与该次 W 收到的字节相同；这不保证两流都如此，更不证明写者、提交顺序、连续偏移、读回和 EOF。替换发生后，原摘要是核对项，不是丢失的原文。参见[更早的合成对照](</sdcard/zichuan2/evidence/attempt01/dispose-error/command.json#L36-L46>)：stdout 一处替换、两摘要不同；stderr 未替换、两摘要相同。该记录不属于 EXEC-001。
3. 还缺两根管道各自的对象与端点代次、按实际成功入队的原字节及写者、W 实际读回的原字节与偏移、最后写端关闭、读到 EOF 和无丢失证明。只见写事件或长度不等于看到载荷，更不能证明 W 读到了它；两路不能凭接收先后制造跨流全序。W 若在落盘前失效，不能依赖其内存仍在，也不能把可能未读的尾部记为空。第二读者可能分走字节，额外端点可能延迟 EOF 或改变写端行为；旁读、复制持端、tee、中转均非本题答案。

### B · 哪个合法等待者实际消费了哪份终态？

1. [冻结结果字段](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L267-L280>)中 `exit` 来自 `child.returncode`，`reaped` 来自 PID 路径不存在，`group_gone` 来自进程组查询。高层 `communicate` 含等待语义，不等于外部已取得某次系统调用及其原始返回；[旧命令](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L78-L81>)也不能锁定解释器版本或实际等待分支。这里判的是无独立实收证据，并非断言 W 没有等待。
2. 要把[独立终止记录与实际消费记录](<../ZA-P0-PR4B-CPU-06-DESIGN-002/PROCESS-EXIT-STATE-MATRIX.md#L29-L38>)相互核对：同代 N、当时具资格的等待者及线程、接口与选项、实际返回对象、原始状态字与 ABI、已退出或被信号终止、非窥视成功消费及时间界。即使能读到 `/proc/<pid>/stat` 的退出字段，也没有读到 W 的返回。`waitid(..., WNOWAIT)` 仍要求等待资格且保留状态；不是独立回收见证。再等一次既不重放先前返回，也不能用失败反证谁曾收走。
3. **反例（纸面，不指认旧现场）：** W 已成功回收 N、来不及存盘，或 W 未收走、N 后由合法继任者收走。事后都可能只剩路径消失、W 结果缺失；两者的实际等待者不同。仅在另签、S 事前登记、W 已死、原状态未被消费且同代 N 确已改隶 S 时，S 才可能成为继任的唯一等待者；其成功返回只证明自己的回收，不还原 W 的返回或丢失的输出。见[先死分叉](<../ZA-P0-PR4B-CPU-06-DESIGN-002/PROCESS-EXIT-STATE-MATRIX.md#L50-L54>)。

### 即便 A、B 都补上，也还不是完整的 CPU-06 证据

- [末帧非主线程失读](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/threads/README.md#L7-L14>)不是进程退出。采样快照无法排除帧间生灭或同 tick 复用。需另证出生、exec、成员归属、退出与回收的连续代次，以及命名空间映射。
- [常规 TRACE](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L48-L54>) 有 hrtime，[earlyExit](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L137-L145>) 缺常规序号和时间；处置记录取 [performance.now](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L14-L16>)，到[退出监听才批写](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L111-L118>)。须把每个必需源事件绑定到发射线程及 CPU 读点的同代生存期，用主钟 `CLOCK_MONOTONIC` 的[源侧时间界或已证误差的映射](<../ZA-P0-PR4B-CPU-06-DESIGN-002/CLOCK-CORRELATION-SPEC.md#L24-L37>)；换算单位、文件时间或读到字节的时刻都不能代替。
- [旧循环](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L79-L103>)可因坏帧退出，继而仅凭 W 尚待就挂 100 s 标签。[原结果](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L66-L77>)与[归属复核](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/provenance/README.md#L13-L16>)只支持外层捕获为空、采样无效等局部事实：−9 属 W，78 属旧采集器；[请求 1 的栈与未结截面](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/README.zh.md#L11-L15>)也不是 N 的最终状态。采集故障、各自到期、目标退出、回收与业务判定必须独立记证。

## 2 · T5 冻结检查表

本表记录本轮静态审查的操作范围，不是整机审计。只读核对 GitHub 基线、本地 Git 对象和差异、封存材料、参考库与公开上游源码；文档和摘要校对不属于场景执行。历史事实、接口可能性和已授权能力分别判定。

|边界|本轮核对结果|
|---|---|
|启动与探测|未启动 Node、任何测试、普通子进程探测、自检或正式采集；未运行原 ENVIRONMENT / PROCFS-PROBE 或任何旧程序，未新增运行程序。资料核对限静态内容，不读实时 procfs，不进入残留来宾根。|
|观测手段|未用 eBPF、ptrace、strace 或其他 tracer，未注入、预载或挂钩；未增管道读者、tee、额外管端或 waiter，未改变流寿命、等待权、信号与回收安排。|
|冻结实现|未改 W、原样三件、Runtime、Loader、产品、依赖、命令、夹具、任何断言或 timeout。依据[冻结输入锁](<../ZA-P0-PR4B-CPU-06-DESIGN-002/NEXT-RUN-ENTRY-GATE.md#L176-L190>)，三件取 `678c626bc4c67cf68b214b00606b6ae424161979` 对应材料，非 `7076083a…`。|
|预算与判据|不改 5 s watchdog、2 s 竞争、W 的 90 s 通信或外层时限；[各守卫](<../ZA-P0-PR4B-CPU-06-DESIGN-002/PROCESS-EXIT-STATE-MATRIX.md#L56-L65>)不互推。不降[自然退出 1、一次 beforeExit 等条件](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L393-L399>)或[清理与释放断言](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L428-L450>)。|
|资料与远端|新建五份文稿和一份独立清单；工作区仅续记备忘录、交接手册，同步工作区外清单两项。不读凭据，不回填旧日志，不修改旧包及其清单、PR #4、PR #5 或旧证据分支；无推送、建 PR、上传、对外发送项目材料或其他远端写入。|

## 3 · 哪些观测边界必须改变，哪些只是备选

若维持全部证据要求，必须让以下事实从“仅内部可见或未留存”变为“有权独立核验且能保全”。这是对证据的必要条件，不是说必须放宽每一项禁令，更不是要求启用某种特权工具。

|所缺的独立事实|保留原目标时须新增或证明的可见范围|即使另签也仍不够的单项变化|
|---|---|---|
|A 两流|从端点建立前到最后封口，独立取得分流原始写入和实际读回，含片段顺序、身份、短读写、未读尾和丢失账；W 先死仍能保住已提交段。|只改 W 在返回后存原文，最多补已读内容；补不了未读、早死、写者和独立性。只存完整写账也不能替 W 证明读回。|
|B 终止与回收|对同代目标，独立保留进程终止事件和唯一合法消费者实际成功返回的原件；覆盖异常交接及失败返回。|只看退出事件、改报派生码、登记收养或提高快照频率均不补原始消费记录。W 自报原值仍须独立见证。|
|身份、同钟与故障分离|覆盖父子、线程与端点生灭及源侧标记；给出可核误差界、无缺口范围、S/C 独立状态和异常保全。|只换主机、提权、加外层监管、缩短采样间隔或只记系统写入时间，都不自动绑定 JS 发射点。|

**备选之间的关系。** 可先请主管索取已有受信平台的静态能力证明与访问依据；若确有原边界内现成来源，连同限制、版本和见证样本重新审查，不必预设要改 W。若没有，则只能另案讨论扩展独立系统侧观测范围，或改变 W／事件源的留证接口并重新评估信任与可比性。两者可按缺口互补；一处接口改变不替代另外两行。修改冻结链后不再是原样方案。若改为只认 W 自报、派生文本或终态通知，则是**降低证据标准**，不能按本题通过。

## 4 · 主管可另签的层级与停点

当前可直接维持阻断。若拟继续，各级须明确任务号、主机与责任人、范围、输入和版本、允许动作、次数、停止条件、异常保全、保密与留存责任。下列均是主管决策选项，**没有一项由本件授权**。

1. **资料与边界审查。** 请先提供具体平台及版本、授权范围、原有接口源码或规格、可核的脱敏示例和丢失说明。首先核对两个问题：W 在落盘前终止，哪份独立记录仍保有管道中已提交的片段？若 W 已回收 N，哪份记录能给出同代返回 PID、状态原字和消费时界？两者均有答案后再查生灭和时钟。缺权限、能力未证或来源不可核，止于纸面。
2. **实现或改变观测方式。** 单独签工具、代码、主机、信任边界和可接受扰动。新增 S/C/R、修改 W 或源事件接口、改变管道或等待拓扑、收养及异常处置均不默认允许。系统特权、追踪、注入等仍禁；即便另案重新审议，也不保证无损、低扰动或符合原题。不得默认取得未脱敏内容、跨进程数据、外发或长期留存权；受控合成环境、最小范围和原件隔离另审。
3. **非目标资格验证。** 实现许可不含运行。另签非目标自检的对象、开销上限和停止条件；分别证明完整性、丢失可检、时间界、异常保全与资源余量。不能用正式目标验证设施，不能把旧普通子进程结果算作新资格。
4. **正式采集。** 即使能力与自检获认可，仍须另签正式次数及操作边界，逐项复核[原 G0–G10](<../ZA-P0-PR4B-CPU-06-DESIGN-002/NEXT-RUN-ENTRY-GATE.md#L133-L147>)。准入缺证即不启动；已进入正式启动链后缺硬证则保留失败，不退次数、不自动重试，按[原判定边界](<../ZA-P0-PR4B-CPU-06-DESIGN-002/DESIGN-002-READONLY-REVIEW.md#L84-L93>)分列证据、超时、业务、回收与时间缺口。

**本次停点：** 本地交付静态分析，待主管独立复核。不以“继续”、收件、归档、审稿或某一级签字替代下一级许可；不改产品、测试、PR、证据分支或发布状态。

## 复核附表｜同一组导出字段，不能替代两份原始证据

这是[旧案对照表](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/comparison/README.zh.md#L7-L24>)中的六次 `dispose-error`，**没有**把 `pair` 或本案 N=26157 混进来。点 PID 看各案命令结果，点最后一列看当次评估。逐流列为“替换次数 / `raw_sha256` 与落盘 `sha256` 是否相同”；末列是原 `failed` 与 `checks` 数组长度，不增减断言。

|历史 PID|stdout|stderr|beforeExit 次数|失败 / 检查|
|---|---|---|---:|---:|
|[16848](</sdcard/zichuan2/evidence/attempt01/dispose-error/command.json#L31-L51>)|1 / 不同|0 / 相同|0|[14 / 34](</sdcard/zichuan2/evidence/attempt01/dispose-error/assessment.json#L72-L95>)|
|[8068](</sdcard/zichuan2/evidence/repeat01/dispose-error/command.json#L31-L51>)|1 / 不同|0 / 相同|1|[0 / 37](</sdcard/zichuan2/evidence/repeat01/dispose-error/assessment.json#L177-L186>)|
|[9069](</sdcard/zichuan2/evidence/repeat02/dispose-error/command.json#L31-L51>)|1 / 不同|0 / 相同|1|[0 / 37](</sdcard/zichuan2/evidence/repeat02/dispose-error/assessment.json#L177-L186>)|
|[29262](</sdcard/zichuan2/followup-01/fresh/dispose-error/command.json#L31-L51>)|1 / 不同|0 / 相同|0|[14 / 34](</sdcard/zichuan2/followup-01/fresh/dispose-error/assessment.json#L72-L95>)|
|[32249](</sdcard/zichuan2/recovery-001/runs/a0/dispose-error/command.json#L31-L51>)|1 / 不同|0 / 相同|1|[0 / 37](</sdcard/zichuan2/recovery-001/runs/a0/dispose-error/assessment.json#L177-L186>)|
|[27439](</sdcard/zichuan2/recovery-001/runs/a1/dispose-error/command.json#L31-L51>)|1 / 不同|0 / 相同|1|[0 / 37](</sdcard/zichuan2/recovery-001/runs/a1/dispose-error/assessment.json#L177-L186>)|

- **字节侧**：12 个落盘摘要与已校验的[工作区清单](</sdcard/zichuan2/SHA256SUMS#L138-L148>)对应项逐一相符（另见[两次复查](</sdcard/zichuan2/SHA256SUMS#L520-L541>)、[新根](</sdcard/zichuan2/SHA256SUMS#L614-L624>)、[两次原样对照](</sdcard/zichuan2/SHA256SUMS#L1178-L1208>)）。这能核实保存件；原始摘要是旧驱动记载，不能反向补出已替换的字节。即使某一路可与 W 的接收串核同，也未证明逐次写入、写者、错误、EOF 或 W 中断时的独立保全。
- **状态侧**：六份都记 `exit=1, timeout=false, group_gone=true, reaped=true`，却分成两类结局。业务还要核[自然退出与关停](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L393-L399>)、[处置配对及其余断言](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L404-L464>)。这组对照说明**字段不能判业务**；原始等待返回缺失则由 [T3](<WAIT-STATUS-FEASIBILITY.md>) 的调用链另证。两条论证不混用。
- **本案更少**：[原封存清单](<../ZA-P0-PR4B-CPU-06-EXEC-001/SHA256SUMS#L15-L22>)缺同类内层结果；[旧探测源码](<../ZA-P0-PR4B-CPU-06-EXEC-001/PROCFS-PROBE/probe.py#L51-L64>)的 `child_reaped=True` 只是探测器对它自己的普通子进程执行 `wait` 后设置的字段，不是 W 等 N 的证据。

## 核验范围与原目录关系

版本从 [HANDOFF-09 固定点](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/baseline.json#L12-L85>)复核。GitHub 只读核对 #4 和 #5 的状态、四个 ref 及 #4 Head、证据提交的树与父，均与该表相符；#5 仅观察。本地专用副本 `7076083a…` 无变更，两份完整索引差异与留档相同。三件脚本对应父提交 `678c626bc4c67cf68b214b00606b6ae424161979` 的 Git 对象，SHA-256 与 [DESIGN-002 输入表](<../ZA-P0-PR4B-CPU-06-DESIGN-002/NEXT-RUN-ENTRY-GATE.md#L180-L190>)一致。原 W 入口另据 [EXEC 清单](<../ZA-P0-PR4B-CPU-06-EXEC-001/SHA256SUMS#L5-L9>)。这证明审查版本；[原临时 Python 源未保留](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/README.zh.md#L12-L16>)，不能当作重新取得现场映像。

下列目录与本目录同级；数字为清单内条数，摘要指**各目录清单自身**，不是 ZIP。只读核对，不覆盖、合并或回填。

|材料|条数|清单 SHA-256|
|---|---:|---|
|[旧 T1](<../ZA-P0-PR4B-CPU-06/SHA256SUMS>)|33|`a21d3e82c5752e420181a1237a30b1f93b5903dea10b080eb2f31c66dd96db60`|
|[EXEC-001](<../ZA-P0-PR4B-CPU-06-EXEC-001/SHA256SUMS>)|27|`63ab8e40e16066497669650056ab7981fe229696d27046cca2c67b0d83834faa`|
|[HANDOFF-09](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/SHA256SUMS>)|25|`8a614c5a3620993e2a1b442767ad140da58a11f5ef8f6977e2e6a7899e4f2e5b`|
|[DESIGN-002](<../ZA-P0-PR4B-CPU-06-DESIGN-002/SHA256SUMS>)|6|`d9ef0d4317fe880261717d61a09389d913646fefb90f0cb0c1170cea831af63e`|

[DESIGN-002 ZIP](<../ZA-P0-PR4B-CPU-06-DESIGN-002.zip>) 摘要 `c8e5fa6d789369c98188c5e5c2972ec5e8d9fdd85c5c1cd939fcb18bd83542ef` 与主管报告一致。此次不重打包。[本轮清单](<SHA256SUMS>)只列五篇新稿，不含自身。单独携带这六件可读结论，但外引不随件复制：相对路径依赖原同级目录，工作区绝对链接依赖本机第二编码区，系统库路径仅作本机参考；没有原件时按摘要和引用段定位，不把链接失效当成原始证据不存在。
