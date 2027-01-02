# T4｜生命周期与时钟来源矩阵

**任务：`ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001`** · 编码 AI B · 静态只读审查 · 主管 ChatGPT 独立复核

## 结论摘要

**`IMPOSSIBLE_UNDER_CURRENT_BOUNDARIES`**。封存材料能说明若干时刻谁可见，不能给出从出生到退出、覆盖全部线程并能识别遗漏的事件链。Linux 存在候选接口，但未证明当前主机有已获准、已部署且可将这些事件与 CPU 和 JS 源记录可靠绑定的来源或组合。这里不是说底层时钟必定不同。

N 为 W 的子进程进入 Node 映像后的阶段。旧 C 为旧采集器，非设计中的独立监管 S。下文 H 指宿主样本的物理行，D 指事后找回的处置日志行，T 指 TRACE。仅作源码与旧证据审查，未访问实时进程。原 EXEC-001 仍为 `INVALID_EVIDENCE — RECOVERED_EXIT_TRACE_ATTACHED`。

## 1. 四类时标：取时点、记录点和保存点

|来源|源码/原件与可见字段|精度及源侧关联误差|代次、同 tick、漏事件判定|当前结论|
|---|---|---|---|---|
|T：Node TRACE|冻结 [suite-profile.mjs](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L48-L54>) 在事件构造时取 `process.hrtime.bigint()`，写十进制 ns、`seq/cycle/type`；[earlyExit](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L136-L145>) 另走同步 fd 1 写出。|单位是 ns，不等于 1 ns 精度；没有宿主同次取时、发射 TID、时间命名空间或读点包络。earlyExit 没有通常的 `seq/ns`，不能复制邻近时间。|[start](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L143-L145>) 显式记录 PID，但这不是逐条身份凭证；事件写出者、实际业务线程、Node exec 代次未由此绑定。进程异常时内存 events 可全丢。|只能作 Node 内局部有序记录，不能单独接到 C 或 D。|
|D：处置/Loader|观察器以 `performance.now()` 记录 `{ms,kind,...}`，[构造及 begin/end](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L5-L38>)；只在退出监听中批量写文件[第111–118行](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L111-L118>)。|相对 ms 无宿主原点；记录时刻、调用栈时刻和退出批写时刻不是同一点。批写前崩溃会丢内存记录。|对象 key 是观察器 WeakMap/Map 的局部编号，不是内核 PID/TID 或独立生存 token；D 无独立 pid、tid、start tick、timeOrigin。|可描述本地事件及局部顺序，不能证明源侧发射身份、同 tick 内的代次或跨域时刻。|
|W：冻结 capture|W 在[创建子进程并持两根 PIPE](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L210-L226>) 后以 `communicate()` 等待；[90 s 分支](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L250-L257>)返回后才[脱敏、写 stdout/stderr、算摘要](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L258-L262>)，再用[PID 路径消失定义 reaped](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L267-L279>)。|`time.time()` 的 `start/end` 是墙钟，不是单调锚；文件写入与管道接收没有事件发生界。正常通信语义不等于实收原件齐全。|`child.pid` 标识 W 的直接子进程；`reaped` 取自 PID 路径不存在，不是 wait 返回。N 的退出、W 的 wait 和后代残留没有独立生存账。|W 是唯一实际内层管道读者和潜在 waiter；外部不能从其派生文件恢复原始事件时序。|
|旧 C：宿主帧|C 在[启动 W、建立 100 s deadline](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L52-L65>)后以 `time.monotonic_ns()` 给帧起点；按 PID/TID 顺序逐次读 `/proc`，[帧末才写 `monotonic_end_ns`](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L69-L84>)。|帧戳是 C 自己的单调域；各 stat/status/schedstat 读取并非原子，单帧内每个字段只有一个共享起点和一个末包络。读区间、调度和写盘成本没有逐源界。|PID/TID 仅凭当帧可见、PPID、start ticks 和名称归属；同格生灭、PID 复用、失读和事件迟到不能由枚举补回。坏 Node 行即[break/kill 路径](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L81-L89>)，会把 C 错误与 N 状态混在外层判词。|能产生局部宿主帧，不能成为全生命周期源，也没有无漏事件承诺。|

缺少把这些来源拼成事件轴的证据：[时钟规范](../ZA-P0-PR4B-CPU-06-DESIGN-002/CLOCK-CORRELATION-SPEC.md#L13-L22)逐项列出 T/D/W 的取时位置及止点；[D1→D59/D67 的跨度反证](../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/README.zh.md#L16-L18)只说明在附加假设下放不进 C 帧窗，不是校时。旧 C 的 124 个纯 Node 间隔全部低于 50 ms，且失读只出现在另一 TID，[交接表](../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/README.zh.md#L20-L24)不能给出退出时刻。

### 即使两种 JS 时间来自同一底层钟，仍缺什么？

查到的最强正面证据是 **Node v24.22.1 上游 Linux 默认实现**，不是由名称或单位猜测。它给出一条有条件的关联路径：

- `process.hrtime.bigint()` 从 [JS 绑定](<https://github.com/nodejs/node/blob/v24.22.1/lib/internal/bootstrap/node.js#L204-L205>)经 [per_thread](<https://github.com/nodejs/node/blob/v24.22.1/lib/internal/process/per_thread.js#L99-L102>) 到 [HrtimeBigIntImpl](<https://github.com/nodejs/node/blob/v24.22.1/src/node_process_methods.cc#L708-L720>)，取得 `uv_hrtime()` 的整数纳秒。
- `performance.now()` 通过 [Performance.now](<https://github.com/nodejs/node/blob/v24.22.1/lib/internal/perf/performance.js#L137-L140>) 和 [performance 绑定](<https://github.com/nodejs/node/blob/v24.22.1/lib/internal/perf/utils.js#L3-L10>)，按 [PerformanceNowImpl](<https://github.com/nodejs/node/blob/v24.22.1/src/node_perf.cc#L323-L334>) 计算 `double(uv_hrtime() − P) / 1e6`。其中 [P = performance_process_start](<https://github.com/nodejs/node/blob/v24.22.1/src/node_perf.cc#L33-L40>) 在进程初始化时由 [PERFORMANCE_NOW](<https://github.com/nodejs/node/blob/v24.22.1/src/node_perf_common.h#L17-L23>) 取得；它不是某帧的首读时间，也不是 chroot 的进程起始 tick。
- 该版内置 [libuv](<https://github.com/nodejs/node/blob/v24.22.1/deps/uv/src/unix/core.c#L154-L156>) 取 `UV_CLOCK_PRECISE`；在 [Linux 实现](<https://github.com/nodejs/node/blob/v24.22.1/deps/uv/src/unix/linux.c#L1603-L1637>) 正常成功路径使用 `CLOCK_MONOTONIC`，并非 FAST 路径的粗粒度优化。

因此，**若**实际二进制、链接库、调用路径、启动代次、时间命名空间与主钟坐标都经证明一致，常规 TRACE 的整数值才有直接比对的依据。处置记录还要知道同代 P 的有界值，并计入取时、浮点和序列化误差；仅把 `ms` 乘一百万仍少一个平移量。P 变动而保留相同的相对时距，就能把同一段处置记录移到不同采样格。没有独立锚不能择一。

[时间命名空间](<https://man7.org/linux/man-pages/man7/time_namespaces.7.html>)能改变单调钟视图；[上游进程起点](<https://github.com/torvalds/linux/blob/v6.12/fs/proc/array.c#L585-L587>)则按 boottime 加命名空间偏移后量化为 ticks。版本字符串和上述代码不足以证明旧产物的实际链接、P 或每条事件的发射 TID；也不能给缺时间戳的 `earlyExit` 补时。没有用上游实现替旧案算任何绝对时刻。

## 2. 生命周期、代次与同 tick：`/proc` 只能给快照，不能给完整链

[旧 C 的 stat 解析](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L10-L25>)取 PID、状态、PPID、utime/stime、线程数、RSS 和 start 字段，没有保留字段 52 或出生、exec、退出事件序列。[父号扫描与任务枚举](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L27-L50>)还会略过异常。旧文件能说明某次读取的结果，不授权重新订阅、扫描全机或查看其他进程。

字段 22 `starttime` 是启动以来的 tick 值，不是无碰撞的生存期标识。按 [proc_pid_stat(5)](https://man7.org/linux/man-pages/man5/proc_pid_stat.5.html)，字段 52 `exit_code` 为 waitpid 形式并标 `[PT]`，**字段 22 并未标 `[PT]`**；二者都还要满足 procfs 可见性。退出字段的访问屏蔽、任务与进程区别见 [T3](<WAIT-STATUS-FEASIBILITY.md>)。

实物反例：H2359 的 PID 26157 仍显示 chroot，H2361 才首见 Node 命令；两行同报进程/线程起点 27978443 ticks，但映像阶段已变，[来源复核](../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/README.zh.md#L5-L10)。同一 PID、同一 start ticks 只能缩小候选，不能证明 exec epoch；同 tick 复用又没有独立出生事件时不能排除。H3617 只有 TID 26427 的 stat ENOENT，没有起点或退出事件，[旧矩阵](../ZA-P0-PR4B-CPU-06-DESIGN-002/SAMPLER-DESIGN.md#L20-L28)因此把它列为失读/未知，而不是线程已退出。

## 3. 非 tracer Linux 机制：有局部能力，不构成当前可绑定方案

### 3.1 proc connector / `cn_proc`

上游 v6.12 的 `cn_proc` 在 fork/exec/exit 事件生成 `timestamp_ns=ktime_get_ns()`，exit 事件还带 `process_pid/process_tgid`、`exit_code`、`exit_signal`（通知父方的信号，不能当死亡原因；[cn_proc.c#L117-L168](https://github.com/torvalds/linux/blob/v6.12/drivers/connector/cn_proc.c#L117-L168)、[cn_proc.c#L330-L341](https://github.com/torvalds/linux/blob/v6.12/drivers/connector/cn_proc.c#L330-L341)）。这使它成为**可能的内核事件源**，可支持 fork/exec/exit 的粗粒度生灭关联；但它没有 W 的 wait 调用/返回或 reap 事件，也不记录 Node stdout/stderr 字节、写入偏移、每个 JS 事件的发射 TID，不能单独完成 T4。

它还有三个硬边界。第一，内核源码明写 `cn_netlink_send()` 失败时数据不发送（[cn_proc.c#L97-L112](https://github.com/torvalds/linux/blob/v6.12/drivers/connector/cn_proc.c#L97-L112)）；所以“没收到 exit”不能反证“没有 exit”，[序号按 CPU 产生](<https://github.com/torvalds/linux/blob/v6.12/drivers/connector/cn_proc.c#L88-L101>)，不是全局无缺口序列，不能恢复丢包。第二，请求者须在 initial user namespace 且 initial PID namespace，否则监听控制直接返回（[cn_proc.c#L404-L411](https://github.com/torvalds/linux/blob/v6.12/drivers/connector/cn_proc.c#L404-L411)）。第三，`cn_bind` 对 CN_IDX_PROC 有非 root 例外，不应误写成必需 `CAP_NET_ADMIN`；源码允许该组非 root bind，不能把它推广到其他组（[connector.c#L168-L183](https://github.com/torvalds/linux/blob/v6.12/drivers/connector/connector.c#L168-L183)），且内核代码设置了非 root 接收标志（[connector.c#L274-L285](https://github.com/torvalds/linux/blob/v6.12/drivers/connector/connector.c#L274-L285)）。这只说明绑定有非特权例外，绝不证明当前手机/PRoot 已启用、监听成功、命名空间吻合或无损保全。

若另案考虑此来源，须先证明内核编译选项、命名空间、访问策略及仅限获准合成对象的隔离范围；不能为本案擅自收集无关进程数据。还须证明监听早于 W、终止晚于相关事件，处理跨 CPU 排序、首尾缺口和丢失；`ktime_get_ns()` 对应的是内核记录该事件的时刻，不是 C 收包时刻，也不是 JS 发射时刻。

### 3.2 pidfd、poll/epoll 与 `waitid(P_PIDFD)`

及时绑定正确代次的 pidfd 是稳定的对象引用，优点是避免单凭数字 PID 跟随复用；v6.12 `pidfd_poll` 对进程级引用在退出且线程组已无其他成员时给 `EPOLLIN`，任务被移除后还给 `EPOLLHUP`；[PIDFD_THREAD](<https://man7.org/linux/man-pages/man2/pidfd_open.2.html>) 则可以只指向一个线程（[pidfs.c#L92-L115](https://github.com/torvalds/linux/blob/v6.12/fs/pidfs.c#L92-L115)）。因此不能说 pidfd 没有回收侧意义：**观察到针对同一 pidfd 的 EPOLLHUP 是“已回收状态”的有用旁证**。但该 poll 接口本身没有退出码载荷，`read()` 也不能把它读成原始 wait status；它不说明是哪一个 waiter 消费，也不证明 W 的真实 wait 调用/返回。

`waitid(P_PIDFD)` 可以让**有权等待该子进程的一方**取 `siginfo`；`WNOWAIT` 只留下可等待状态供后续 wait，故意不回收（[waitid(2)](https://man7.org/linux/man-pages/man2/wait.2.html)，P_PIDFD/WNOWAIT 段）。外部观察者若不是 N 的合法父进程或继任收养者，不能凭 pidfd 获得 W 的 wait 权；本任务也禁止新增等待者。即使外部只看 EPOLLIN/EPOLLHUP，也只能增加终止/回收状态旁证，不能见证 W 消费的原始 status。旧设计对此要求明确分成“终态”与“唯一 owner 实际消费返回”，[退出矩阵](../ZA-P0-PR4B-CPU-06-DESIGN-002/PROCESS-EXIT-STATE-MATRIX.md#L32-L38)；W 的 `reaped` 只查 PID 路径，而[旧 C 的 `child_reaped`](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L102-L103>) 是 W 的 `poll` 非空，[W 源码](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L267-L279>)没有 pidfd 或 wait 原始记录。

较新的上游 v6.16 [PIDFD_INFO_EXIT](<https://github.com/torvalds/linux/blob/v6.16/include/uapi/linux/pidfd.h#L23-L30>) 在[对应返回位有效](<https://github.com/torvalds/linux/blob/v6.16/fs/pidfs.c#L289-L298>)时可给出任务的退出字段。旧 T1 曾记录[安卓内核版本及本地时钟](<../ZA-P0-PR4B-CPU-06/ENVIRONMENT/environment.json#L12-L23>)，不是 EXEC 的接口资格证明；不能据版本推断厂商实现或回移情况。纵使字段可得，也不包含 W 的调用与返回、双流 EOF 或成功 exec 代次。

### 3.3 taskstats

taskstats 通过 Generic Netlink 提供 PID/TGID 资源统计，也可在[任务退出时向已登记的监听者发送记录](<https://github.com/torvalds/linux/blob/v6.12/kernel/taskstats.c#L630-L664>)。[TASKSTATS_CMD_GET](<https://github.com/torvalds/linux/blob/v6.12/kernel/taskstats.c#L666-L674>) 标记为 `GENL_ADMIN_PERM`，需满足[管理权限检查 `CAP_NET_ADMIN`](<https://github.com/torvalds/linux/blob/v6.12/net/netlink/genetlink.c#L1183-L1185>)，还要有内核支持、合规的订阅范围和可靠送达。这里没有相应证明。[接口定义](<https://docs.kernel.org/accounting/taskstats.html>)允许补充退出时的资源统计，不提供完整的出生和 exec 序列、W 实收状态、原始管道字节或 JS 发射线程及其同钟时刻。

## 4. 同钟关联、精度与漏事件：能否把局部证据绑定到 N？

1. **时钟命名空间。** 旧设计要求 S/C/受信系统证据使用同一 `CLOCK_MONOTONIC`、记录 `boot_id` 和 `time_ns_id`；T、D、W 各自取时并不自动满足。可由主钟直接包住同次源侧取时；若用间接换算，须另证原点或锚点、连续段、速率/漂移及误差界，不能以首尾线性拟合或“都叫单调”代替，[CLOCK-CORRELATION-SPEC](../ZA-P0-PR4B-CPU-06-DESIGN-002/CLOCK-CORRELATION-SPEC.md#L24-L51)。当前旧件没有这些桥；因此 D 的 `performance.now()` 与 C 的 `monotonic_ns` 只能各自在本域排序。
2. **读点包络。** 旧 C 在整帧起止各读一次钟，中间顺序读取多个文件，不能把同一帧戳当作每个计数器的读点。根据[采样设计](<../ZA-P0-PR4B-CPU-06-DESIGN-002/SAMPLER-DESIGN.md#L55-L67>)，若相邻两次读点分别在 `[a,b]` 和 `[c,d]`，则应检查整个 `[c−b,d−a]` 是否落入 `[50,150] ms`，还要检查实际帧首间隔。旧案[纯 Node 命令的 124 段](<../ZA-P0-PR4B-CPU-06-DESIGN-002/SAMPLER-DESIGN.md#L20>)即使取相邻帧最宽边界，最大也只有 46.853504 ms。
3. **代次键。** 合格键至少包括 `run_id/boot_id/pid_ns/time_ns_id/pid/process_start_ticks/exec_epoch/tid/thread_start_ticks`，还要有独立出生至终止链以排除同 tick 复用；这是旧设计的准入要求，[采样设计](../ZA-P0-PR4B-CPU-06-DESIGN-002/SAMPLER-DESIGN.md#L40-L50)。proc connector 的 PID/TGID 事件可作为候选生灭源，pidfd 可稳定指向对象，二者仍须绑定到同一 W→N→Node exec 链，不能用数字 PID、文件路径或命令字符串嫁接。
4. **漏事件。** `/proc` 枚举的空、ENOENT 或权限拒绝不是退出；proc connector 明示发送失败可丢包；taskstats 的退出推送依赖已注册的监听器；pidfd 只对已取得的稳定引用提供状态边。任何缺口都不能用下一帧、mtime、文件长度、D 行号或“当前树空”补齐。旧设计要求保留缺序、短读、EINTR/EAGAIN、溢出、解析坏和 C 崩溃，并在第一硬缺口锁存无效，[采样设计](../ZA-P0-PR4B-CPU-06-DESIGN-002/SAMPLER-DESIGN.md#L82-L95)。

## 5. 可用事件源和绑定判定

|机制|历史可见或接口可能提供的局部事实|能否绑定本次 N 的完整生命周期与时钟|当前状态|
|---|---|---|---|
|冻结 T/D/W|Node 内局部 seq/ns、D 内 ms、W 的内层通信路径 与墙钟|不能；缺共同原点、发射 TID、原始双流、wait 原始返回和生存期|源码已证存在，但只能局部使用|
|旧 C `/proc`|某次读到的 PID/TID stat/status/schedstat 和 C 帧边界|不能；快照非事件源，字段非原子，失读/同 tick/复用无独立解释|旧原件存在，历史能力不足|
|proc connector|fork/exec/exit 候选事件、内核生成的 `timestamp_ns`、exit_code/signal|理论上可做候选事件账；当前未证启用、权限、init namespace、无丢包、时钟桥，且无 reap|上游可能机制，`UNVERIFIED`|
|pidfd + poll|稳定对象引用；退出就绪及回收侧通知|可作回收状态旁证；不能证明 W 消费、原始 status、双流或 exec epoch；新 `PIDFD_INFO_EXIT` 未证|上游/较新主线能力，`UNVERIFIED`|
|taskstats|退出时会计统计/CPU 类字段（需 listener）|不能给事件全序、原始流、wait/reap 或 JS 源侧同钟；GENL_ADMIN_PERM 等权限未证|上游可选会计源，`UNVERIFIED`|

**当前未证明有获准且合格的完整事件源。** 上述接口是候选，不要求全部启用，也不等于它们相加便能达到条件。即使有完整任务事件流，也仍须独立证明 CPU 读点、JS 发射点和记录之间的映射，不能由某个文件的最终写者反认所有事件的发射线程。

## 6. 三个纸面反例与停点

- **两帧给出相同名册。** 中间可能从未有其他线程，也可能有一条短命线程完整地出生并退出。即使两个快照绝对准确，仍无法从名册区分两种历史。若同号在同 tick 复用，起点量化还可能掩盖代次切换。
- **时钟错配反例：** D1→D59 为 8087.684224 ms，而旧角色帧包络（含 chroot）只有 3335.904000 ms；即使假设同一次执行、D1 不早于 chroot 帧首且两钟等速无跳变，D59 仍无法落入这个窗口，[link.json](../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/link.json#L3-L20)。这只能拒绝对齐，不能估计偏移。
- **相同通知，等待方不同。** 唯一父方先成功消费、或原父先死后由合法继任者消费，同一进程级 pidfd 最后都可能报 HUP。缺返回与父链记录时，不能据通知给 W 签回收。

维持 CPU-06 正式采集 `BLOCKED_NOT_RUN`。变更主机、访问权限、独立记录源或冻结接口都需另签；实机验证和正式运行分别授权。不得据本稿使用跟踪、注入、额外管道读者或第二等待者。见[边界与选项](<BOUNDARY-CONCLUSION.md>)。
