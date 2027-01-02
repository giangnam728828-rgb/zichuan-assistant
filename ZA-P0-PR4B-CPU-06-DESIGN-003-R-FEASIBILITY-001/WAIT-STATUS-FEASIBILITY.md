# T3｜Wait/Reap 证据可行性：能看见回收，能否证明 W 实收？

**ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001 · 编码 AI B · 纯静态分析 · 待 ChatGPT 主管复核**

**`IMPOSSIBLE_UNDER_CURRENT_BOUNDARIES`**。就 T3 而言，现有材料没有证明一种办法，能在冻结条件下独立保全同一 N 的进程终态、唯一合法等待者实际消费的返回及其原始状态。不是说外部绝对看不到回收：合格的进程级 pidfd 可提供很强的回收旁证，某些内核甚至另有退出字段；它们不回答“谁在哪一次 wait 成功取得了什么”。仅这一缺口就足以否定双流与 wait 两项**同时**满足；不依赖双流项的判定。

## 1　要证的是一次具体的成功消费

按[原准入表](<../ZA-P0-PR4B-CPU-06-DESIGN-002/NEXT-RUN-ENTRY-GATE.md#L53-L75>)和[退出矩阵](<../ZA-P0-PR4B-CPU-06-DESIGN-002/PROCESS-EXIT-STATE-MATRIX.md#L19-L38>)，S 为设计中的监管者，等直属 W、C；C 只采样。W 是冻结 Python 包装进程；N 指其直接子进程成功 exec 为 Node 后的阶段。R 指独立、只读、可复核的系统侧来源，不是另一个等待者，也不是已有程序。分开记：

1. **终态**：N 整个进程何时按码退出或因何信号终止，是否有 core 标志。线程结束、发信号成功、请求退出、EOF 均不能代替。
2. **回收事实**：同一对象是否已回收；内核自动清除（可能从未留下可等待的僵尸）、被原父消费、被继任者消费要区分。
3. **实收凭证**：W 对 N 的实际调用与返回由 R 独立记录；含等待者进程及线程、指定对象、接口、flags、调用/返回 `CLOCK_MONOTONIC` 区间与误差界、返回 PID、错误、有效状态原字及 ABI、解码。与独立终态、父子和收养链交叉核对。须绑定运行、启动及命名空间、PID/TID、起点、exec 代次和可排除同 tick 复用的生存期；逐次记录（含未就绪和错误），标缺口和原件摘要。结果数值碰巧一致不补来源。

依据 [POSIX.1-2024 wait/waitpid](https://pubs.opengroup.org/onlinepubs/9799919799/functions/wait.html) 与 [Linux wait(2) 的 RETURN VALUE、NOTES、VERSIONS](https://man7.org/linux/man-pages/man2/wait.2.html)：在本案非跟踪、单一合法 owner 前提下，`waitpid` 或等价 `wait4` 返回本代目标 PID，且有效状态满足 `WIFEXITED` 或 `WIFSIGNALED`，才足以按此口径确认终态消费。分别取 `WEXITSTATUS` 或 `WTERMSIG`，可用时另记 `WCOREDUMP`，不读取转储。函数返回值与输出参数是两份信息；仅见正返回数，不等于读到了原字。停、续不算；带 `WNOHANG` 的 `waitpid` 返回 0 是暂无报告，不是 exit 0；`EINTR` 非成功，`ECHILD` 不指认谁收过。失败不解码残留缓冲。

## 2　W 源码实际承诺到哪一层

**冻结代码事实。** [外层导入](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L12-L17>)在 W 内加载驱动，[只做一次 capture](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L45-L56>)，其后才评估、写结果、打印，走完时 W 的 0/1 是 `int(bool(assessment.get('failed')))`。`dispose-error` [非权限模式](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L29-L34>)、非 cli；[启动链](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L210-L226>)是 `Popen` 创建新会话，chroot → sh → exec Node，双管道。成功创建该子进程不等于已成功进入 Node；须另证 exec。

[W 直接调用](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L250-L255>)在本分支等效于 `child.communicate(input=None, timeout=90)`，**不是**显式 `waitpid`，也不是 `subprocess.run`。`communicate` 返回两路数据，不返回 PID 与 status。后续[落盘字段](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L256-L280>)是 `exit=child.returncode`、`reaped=not Path(...).exists()`、数字进程组信号 0 查询所得 `group_gone` 等；后两者只说明查询时的路径与组查找结果。组可能还有成员或已复用，路径也可能不可见。没有等待调用日志、原字或消费时标。[断言](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L306-L312>)及[自然退出检查](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L393-L399>)还要求无强退、无超时、预期码 1 且恰一次 beforeExit 等；[评估再抄字段](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L458-L464>)不增加独立证人。

**库语义示例，不是旧案系统调用实录。** [旧命令和输入](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L78-L98>)指向 `/usr/local/bin/python3 -IB`、测试提交 `678c626b…`；不锁解释器、标准库及 libc 的实际字节。以下以只读本地 CPython 3.12 POSIX 文本解释可达路径，不把它或旧 T1 版本代入 EXEC。一些 Linux 架构的 libc 通过 `wait4` 实现 `waitpid`，不能从 Python API 猜现场调用名、次数和结果。参见 [Python 官方文档原文，Popen 部分](https://docs.python.org/3.12/_sources/library/subprocess.rst.txt)。 本地参考库 SHA-256：`baa9f9138d8d20df6284f67e7d2e790f847f65e2c5370de322d54cccd737f2d9`。

|分支|本地库与冻结代码允许的路径|实际能判什么|
|---|---|---|
|正常通信|[计时及分派](</usr/lib/python3.12/subprocess.py#L1186-L1230>)走多管道路径；[选择器](</usr/lib/python3.12/subprocess.py#L2097-L2147>)按两路 EOF 注销，继而以剩余预算 `self.wait`。外层 `communicate` 还调 `wait`，正常离开上下文也调。|[wait 包装](</usr/lib/python3.12/subprocess.py#L1259-L1265>)下的[POSIX 实现](</usr/lib/python3.12/subprocess.py#L2008-L2059>)有缓存和锁；未缓存且带时限时循环 `os.waitpid(self.pid, WNOHANG)`，无时限时用 flags 0。多次 Python 调用不等于多次消费；首个有效终态后通常直接返缓存。|
|通信或等待超时|排空阶段或等待循环均可抛 `TimeoutExpired`。冻结 W 捕获该异常才置标志、向 `child.pid` 数字组请求 `SIGKILL`，若请求正常返回，再次 `communicate()`，无显式时限。|N 已死但仍有写端未关，或双路已关但 N 仍活，均可能超时。组信号可能失败或未致死；第二次通信可能不返回。90 s 是 W 首次通信的预算，不是 S 的截止，更不是 N 的实收信号。|
|启动、通信或保存异常|[构造期错误管道](</usr/lib/python3.12/subprocess.py#L1904-L1945>)非空时可先 `waitpid(pid,0)` 再报错，这是启动链，不能冒称 Node。通信或组信号异常若进入[上下文退出](</usr/lib/python3.12/subprocess.py#L1092-L1133>)，常规分支关闭管道后仍可等待；遇 `KeyboardInterrupt` 则可能仅短暂等待，析构也可能轮询。|不能把异常当作未等或已等。等到后拼接、写盘、评估仍可能失败；反之等待可未完成。无结果文件不能定位失败在哪一步。|
|W 早死|强杀不保证执行 Python 清理。可能尚未创建子进程、尚未 exec 到 N、N 仍活或已成僵尸；也可能 W 正在等，或已消费但未保存。|先查原等待事务和独立终态，不能由 W 的死法填 N 的码。已证原消费则不得再等；消费不明且交接不明不能试等。|

**信息在库中已被压缩。** [转换函数绑定](</usr/lib/python3.12/subprocess.py#L102-L110>)及[处理分支](</usr/lib/python3.12/subprocess.py#L1961-L1971>)把常规终态转换成退出码或负信号数，既不保留 core 位，也不保留原始等待事务。尤其是 [ChildProcessError 分支](</usr/lib/python3.12/subprocess.py#L2008-L2018>)会在无实收状态时自行给出 `pid=self.pid, sts=0`。这不是内核成功返回的那一对值。相反，若能锁定此实现并证明结果确由本次正常路径生成，`returncode=1` 不会由该零值兜底产生；它是 W 将子进程解读为常规退出 1 的有力间接证据。即使按某 ABI 能算出相应的惯常编码，推算值仍不是这次等待的原始输出，不能据此补写调用时界、线程和返回值，更不能借此确认业务自然结束。

### 从内核释放到父方实收，中间还隔着一步

即使把旁证加强到“能确定回收已发生”，也不能推出“W 成功取得了原始状态”。以上游 Linux v6.12 的普通、非跟踪子进程为例，区分以下三个事实：

1. [选择终态](<https://github.com/torvalds/linux/blob/v6.12/kernel/exit.c#L1143-L1174>)：`WNOWAIT` 分支取状态后跳到 `out_info`，绕过独占的僵尸状态转换。非窥视路径才争取唯一消费权。
2. [内核处理回收](<https://github.com/torvalds/linux/blob/v6.12/kernel/exit.c#L1233-L1266>)：普通 `EXIT_DEAD` 分支把状态记入 `wo_stat` 并调用 `release_task()`。这一步并不等于状态已经交给用户空间。
3. [wait4 路径完成返回](<https://github.com/torvalds/linux/blob/v6.12/kernel/exit.c#L1845-L1857>)：`do_wait` 返回正值后，若要求交付状态，还要把状态复制到用户空间；复制不成功，最终返回错误而非成功 PID。故仅看到释放或某次调用开始，仍缺调用者、实际成功返回和有效状态字。

这是接口证据的分界，不是说 EXEC-001 发生过复制错误，也不把上游实现认作手机内核实测。反过来，W 即使已成功等到 N，也可能在自身结果持久化前终止；缺文件同样不能证明“肯定没等到”。

## 3　外部途径逐项检验

### 3.1　stat 第 52 项：状态快照，不是消费回执

[proc_pid_stat(5)](https://man7.org/linux/man-pages/man5/proc_pid_stat.5.html) `/proc/<pid>/stat` 第 52 项 `exit_code`（Linux 3.5 起）为 waitpid 形式；第 38 项 `exit_signal` 是通知父方的信号，非死因。须同代、可见、字段有效且进程终态另有根据。受 [procfs 挂载可见性](https://man7.org/linux/man-pages/man5/proc.5.html)与 `[PT]` 权限检查限制；`PTRACE_MODE_READ_FSCREDS | PTRACE_MODE_NOAUDIT` 是内核访问判定名，不是调用 ptrace。检查不通过该字段可显示 0；活体、屏蔽、真正零退出不能凭一个 0 区分。

以 Linux v6.12 为例，[初值与访问判定](<https://github.com/torvalds/linux/blob/v6.12/fs/proc/array.c#L484-L490>)用任务状态；[whole 分支](<https://github.com/torvalds/linux/blob/v6.12/fs/proc/array.c#L528-L531>)在组退出或组停等条件下可改用 `group_exit_code`，[TID 与 TGID 路径不同](<https://github.com/torvalds/linux/blob/v6.12/fs/proc/array.c#L660-L681>)。不能把单线程状态、组停或仅见主线程 Z 升为整个 Node 终态。即使准确读到终止后的状态字，也只旁证该时刻的状态，没有谁来取、是否取到的记录。僵尸窗口可短至两帧间完全错过；失读、路径消失和 PID 重用不作 wait 证据。旧[解析](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L10-L13>)与[帧投影](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L44-L51>)均未保留第 52 项。

### 3.2　waitid：不消费也仍然是等待接口

[POSIX waitid](https://pubs.opengroup.org/onlinepubs/9799919799/functions/waitid.html) 及 [Linux waitid 部分](https://man7.org/linux/man-pages/man2/wait.2.html)：`WEXITED` 选择终止，`WNOWAIT` 让状态仍可等待。成功返回 0，另看有效非零 `si_pid`、`si_code`（`CLD_EXITED`、`CLD_KILLED` 或 `CLD_DUMPED`）与 `si_status`；`WNOHANG` 无报告也可返回 0，不能复用旧结构。停、陷、续不是终态。siginfo 是分类与值，不是 W 的 waitpid 原字。去掉 `WNOWAIT` 可以消费有效终态，但那会改变谁取得它，绝不是旁证原调用。

通常必须是可等待该子进程的父方；Linux 同线程组内其他线程默认亦可能等待，故要记实际 TID。W 在世且仍为 N 的父进程时，外部 S、C、R 都不能因同 UID、祖先、看得见 PID 或持有 pidfd 获权。`P_PIDFD`（Linux 5.4 起）只改选择方式。另派观察者窥视仍是新增等待调用；让 W 自行预读也改了冻结路径，且不证明其后消费成功。 `ECHILD` 既可能出现在非父观察者查询一个尚活的进程时，也可能出现在原父已无可等子进程时；先后两次见到“有状态、无状态”仍不能仅凭后一项证明是哪位等待者成功返回。

### 3.3　pidfd：可有回收旁证，仍缺等待者的返回

按 [pidfd_open(2)](https://man7.org/linux/man-pages/man2/pidfd_open.2.html) 和 [v6.12 poll 实现](<https://github.com/torvalds/linux/blob/v6.12/fs/pidfs.c#L95-L115>)，须有支持的内核、允许的系统接口、可见 PID、及时取得且已绑定同代的描述符。取得之前仍有复用竞态，不能事后凭旧 PID 追认。进程级 pidfd 的 `EPOLLIN` 可见于最后线程退出；`PIDFD_THREAD` 可以仅指一线程。**`EPOLLHUP` 支持对象已被清除的判断**，可和可读位一起出现；不一定先单独看到僵尸。通知被读到的时刻不是精确的终止或 wait 返回时刻。

更强的例子是 v6.16 [UAPI](<https://github.com/torvalds/linux/blob/v6.16/include/uapi/linux/pidfd.h#L23-L30>)：`PIDFD_GET_INFO` 仅在请求 `PIDFD_INFO_EXIT` 且返回 mask 确认有效时才可解释[exit_code 字段](<https://github.com/torvalds/linux/blob/v6.16/include/uapi/linux/pidfd.h#L108-L125>)。还受 [PID 命名空间与退出信息可用性](<https://github.com/torvalds/linux/blob/v6.16/fs/pidfs.c#L282-L316>)约束；[保存的是任务 exit_code](<https://github.com/torvalds/linux/blob/v6.16/fs/pidfs.c#L566-L587>)，不是 W 的 wait 状态输出参数，不能无条件等同多线程进程最终 wait 值。即使有字段且与终态相符，配上 HUP 也仍没有 owner、返回 PID 与消费调用的原件。上述内核版本仅为接口例证，未证目标环境具备或授权使用。

### 3.4　subreaper：继任不是追溯

[Linux subreaper](https://man7.org/linux/man-pages/man2/PR_SET_CHILD_SUBREAPER.2const.html) 只让最近仍在的合格祖先在孤儿改隶后成为父方。[原接管契约](<../ZA-P0-PR4B-CPU-06-DESIGN-002/PROCESS-EXIT-STATE-MATRIX.md#L50-L54>)要求事前获准且登记成功、W 确死、[原 owner 未消费](<../ZA-P0-PR4B-CPU-06-DESIGN-002/NEXT-RUN-ENTRY-GATE.md#L151-L153>)、同代 N 确已改隶 S；活体或尚未回收的僵尸均须逐项实证。只有这时 S 才能继任唯一 owner，记录自己的成功消费并由独立链核对。预注册、一次 PPID 或 S 等到了 W 均不够；改隶别处或消费在途不明则留未知。合法继任也不能补 W 过去的返回、未保存流和评估，更不代表后代全部清空。

## 4　不可区分反例与本案落点

- **同一组派生字段，两种消费事实。** 假定 N 退出 0、组已空、路径消失。一种历史是 W 成功取得原字 0；另一种是父方明确忽略 `SIGCHLD` 或使用 `SA_NOCLDWAIT`，内核自动清除，等待得到 `ECHILD`，上例库走兜底。两者可同见 `exit=0`、两个布尔值为真、pidfd HUP，甚至同一退出字段，但只有前者有成功消费。见 [Linux wait(2) NOTES](https://man7.org/linux/man-pages/man2/wait.2.html)；显式忽略不同于默认处置。这是证明字段不充分的假设，不认定旧案有该配置，也不把 0 当本案期望码。
- **即便 N 确为 exit 1。** W 在成功消费后、保存前死亡，或在消费前死亡而 N 后被其他合法父方收回。仅看 N 终态、最终 HUP、W 死亡和缺件，两种历史可留下相同记录；差别正是缺失的原等待和父链事务。另即使 `returncode` 负值可靠，相同信号、不同 core 标志也可压成同一负数。

旧采集器[创建的是 W](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L55-L63>)，[坏帧可提前跳出](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L82-L89>)，其[回收栏](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L102-L103>)只取 `child.poll() is not None`。[正式记录](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L68-L77>)的 −9、true、超时标签都不能填 N；[补充栈](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/README.zh.md#L29-L35>)只定位退出请求。原案维持 `INVALID_EVIDENCE — RECOVERED_EXIT_TRACE_ATTACHED`。此处的“未知”不是断言 N 未被回收。按[原四轴口径](<../ZA-P0-PR4B-CPU-06-DESIGN-002/NEXT-RUN-ENTRY-GATE.md#L121-L126>)，逐对象保留已证终态，将缺失实收链的回收项记为 `RECLAIM_UNKNOWN`；若已有独立清除旁证则另列，不伪造成功消费。采集器异常或观察截止不触发对 W、N 的额外处置；启动后缺该硬证为 `INVALID_EVIDENCE`，不是重新获得启动机会。

若重议，至少须另签独立系统侧原始等待返回的观测与保全边界，或另签改变冻结等待路径及信任模型；后者仅让 W 自报仍不满足原独立性。继任、异常保全和主机能力核验也须另授权。不得以降级到派生码或 HUP 偷换原要求。此稿不引入程序、第二 waiter 或管道读者，不使用跟踪、注入或现场探测。DESIGN-002 交付完整不代表 R 可执行；CPU-06 正式采集未授权，**BLOCKED_NOT_RUN**。
