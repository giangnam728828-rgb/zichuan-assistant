# CPU-06 DESIGN-005｜T5 时钟、生命周期与独立保全能力

**能读出纳秒，不等于知道哪个线程在哪一刻做了什么。** 判断同一次 `dispose-error` 关停的 CPU，至少要能把源事件、发射线程的一生、当时执行的映像与相邻计数读窗一一对应。三类断点可以各自发生：时钟原点未知、数字身份延续但线程已换、记录者收到时事件早已结束。

本篇逐项区分上游所给的事实、接口本身不提供的证明和本机实际资格。下列各项均未在当前目标验证；本机策略、版本差异、实际可读性和端到端完整性无原证处均为 `UNKNOWN`。[旧 T1 环境](<../ZA-P0-PR4B-CPU-06/ENVIRONMENT/environment.json#L16-L22>)记载 6.12.23-android16 系列内核与单调钟分辨率 1 ns，不是上游 v6.12 同源证明，也不是本次时差实测。沿用[003 的源分类](<../ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001/LIFECYCLE-CLOCK-SOURCE-MATRIX.md#L13-L20>)和[004 的时间与代次要求](<../ZA-P0-PR4B-CPU-06-DESIGN-004/CLOCK-AND-LIFECYCLE-DESIGN.md#L40-L45>)，不把设计条件当平台能力。

## 1　时钟读数和事件误差

Linux `clock_gettime` / `clock_getres`（Linux 2.6 起；下列三种固定钟的读值语义均 `SUPPORTED_BUT_NOT_VERIFIED`，C01、C15）。通常读取不要求调时特权；实现可能通过 vDSO。无效钟号或非法地址可报 `EINVAL`、`EFAULT`，失败没有有效读点。

| 接口 | 能读到什么 | 失配与 CPU-06 影响 |
|---|---|---|
| `CLOCK_MONOTONIC`（M） | 本次启动以来的单调时间；不随墙钟跳变，可受调频影响，挂起不计。连续值允许相等。 | 同值不能严格排序；不是线程消耗的 CPU，也不能跨重启相减。 |
| `CLOCK_BOOTTIME`（Linux 2.6.39 起） | 与 M 类似，但含系统挂起。 | 两读间若挂起，BOOTTIME−M 会改变；不能把一次偏移沿用到整段。 |
| `CLOCK_REALTIME` | Unix 纪元墙钟；设置需权限，可因人工调时跳变，也受校时调频影响。 | 可作日历标记；墙钟差不能单独裁定单调期限是否届满。 |

**同名也未必同域。** Linux v6.12 时间命名空间 `VERSION_OR_CONFIG_DEPENDENT`：依赖 `CONFIG_TIME_NS`；M 和 BOOTTIME 可有各自相对初始域的偏移，REALTIME 不被它虚拟化。写偏移 `REQUIRES_PRIVILEGE`（所属用户命名空间的 `CAP_SYS_TIME`，且受首个成员进入等时机限制）；这不是普通读钟前提。缺启动实例、读者与事件源的域和偏移关系，内核时间也不能原样当目标进程时间（C02、C08、C15）。

**从分辨率直接推出事件误差上限：`NOT_SUPPORTED`。** C01 只把 `clock_getres` 定义为取 “resolution (precision)”；纳秒格式、分辨率、准确度、调用跨度及事件到取时的延迟是不同量。对同一条消息，即使可靠地知道同域接收时刻为 R，单凭延迟非负也只能推出事件不晚于 R，不能限定到某个 CPU 格；若另证延迟在 `[l,h]`、同域接收界 `[a,b]`，才可收窄至 `[a−h,b−l]`。接收、复制、持久化不是发射。

旧材料未给逐点实际误差，量级为 `UNKNOWN`。[既有误差判据](<../ZA-P0-PR4B-CPU-06-DESIGN-002/CLOCK-CORRELATION-SPEC.md#L33-L49>)区分同次源取时的直接双界与间接换算：后者除同代原点外还受全段速率、漂移、量化、浮点和序列化误差约束；两端相合不排除中间偏离。抢占或批处理引入的延迟无界时，不能从标记倒推业务动作。两时界相触或重叠且无因果证据，不判严格先后；跳变、跨启动、域变化或挂起破坏换算保证时不能跨段。

## 2　谁取了这个时间

[冻结归档校验](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L25-L29>)限定 Node.js v24.22.1 等版本，不证明实际链接及调用路径。该版两个进程内 JS 读钟接口均 `SUPPORTED_BUT_NOT_VERIFIED`，不要求跨进程读取权；外部主体能否独立核实各次调用、记录对应及发射 TID 为 `UNKNOWN`。

- **T：TRACE。** [常规 emit](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L48-L54>)构造对象时取 `process.hrtime.bigint()`，以十进制 ns 表示，随后入列、打印。[watch 与 boot.Loader](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L89-L104>)的登记与语句命中不同，命中也不是 await 完成。[closing、closed、beforeExit](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L192-L221>)不是 OS 终态。[earlyExit](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L136-L145>)仅在退出监听且 pending 时另写 fd 1；该格式自身还原常规 seq/ns 为 `NOT_SUPPORTED`，不能借邻行时间。
- **D：处置。** [log 与 begin/end](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L5-L38>)在入内存时取 `performance.now()` 相对 ms；duration 另取两次读数，不能代替 log 的边界。[release](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L56-L58>)标的是订阅回调；[Loader、watchdog 和退出批写](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L97-L118>)区分语句点、登记和文件写出。批写前中止可整批丢失。局部调用 id、末尾写文件者、实际异步工作线程均不能替代逐条发射身份；对象展开覆盖、缺序或截断也会破坏一一对应。
- **同源仍差原点。** T（v10.7.0 起）经 JS 绑定取 `uv_hrtime()` 整数；D（v8.5.0 起）为 `double(uv_hrtime()−P)/10⁶`，P 是 Node 初始化时另取的 `performance_process_start`；公开 `timeOrigin` 是 Unix 毫秒语义，不能直接填作 P（C19、C20、C21、C24、C25、C26、C27、C28、C29）。内置 libuv 的 Linux 正常精确路径取 M 而非 COARSE，底层读钟失败分支返回 0，不能视作可信锚（C22、C23）。换算 D 的单位并不恢复 P；同一组相对 ms 在不同 P 下能落进不同 CPU 格。
- **W（包装器）与宿主。** [冻结启动段](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L210-L226>)及[通信后处理](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L250-L279>)用 `time.time()` 记首尾，90 s 通信另有分支；[外包装器](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L45-L53>)在捕获后评估。[旧宿主帧](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L58-L85>)则用 `time.monotonic_ns()` 包住顺序读取。不论 W、监管方或采样器，凭接收时间恢复 JS 发生点均为 `NOT_SUPPORTED`；换父进程也不改变源端取时。

## 3　同号未必同代，同代未必同映像

**快照与起点：`VERSION_OR_CONFIG_DEPENDENT`（C03、C04、C05、C07、C08、C14、C18）。** `/proc/<pid>/stat` 字段 22 `starttime` 在 Linux 2.6 起为启动后时钟 tick，除以 `sysconf(_SC_CLK_TCK)` 的返回值才是秒；不像字段 52，它没有标 `[PT]`。但必须有可见且可读的 procfs；挂载者的 PID 命名空间决定号码视图，调用者系统调用另按自己的域解释，同一任务可有不同号码。`hidepid`、身份及组例外影响可见性；拒绝、短读和目录消失均不能解释为零。

上游 v6.12 的 `copy_process` 在任务对外可见前分别记起点；`do_task_stat` 实际输出的是 `nsec_to_clock_t(timens_add_boottime_ns(task->start_boottime))`。有时间命名空间时此处偏移来自 **生成该内容的 current**，普通读取即读者，不是自动采用被读者的偏移。故该值不是 M、Node 原点或精确出生时刻。两个视图偏移不同可令同一任务起点不同；同 tick 内同号复用又可令不同任务的起点相同。

`/proc/<pid>/task/<tid>`（2.6.0 起）按线程分列；主线程若已终止，任务目录内容可能不可得。组级与任务级 stat 的 utime/stime 走不同累计路径；线程起点与自己比，不能强求等于组长。两帧名册完全相同仍容许短命线程在中间完成生灭。仅由快照证明全员、连续性或退出时点为 `NOT_SUPPORTED`；不能跨疑似换代求 CPU 差或把组账再加线程账。

**exec 替换：`SUPPORTED_BUT_NOT_VERIFIED`（C06、C09）。** `execve` 受路径搜索、文件执行权及 noexec 等约束，可报 `EACCES`；失败通常返回旧映像，越过不可回退点后失败则可能被内核终止。成功时进程 PID 不变，除调用者外的线程被销毁。更强反例是 v6.12 `de_thread`：非组长发起时可交换 TID，接手组长号和组长的 `start_time`、`start_boottime`。因此连“组长号＋起点”都未变，执行线程也可能已换。命令字符串、请求或首见帧都不证成功切入指定 Node 映像。[旧启动串](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L212-L226>)依次涉及 chroot、sh 及目标程序，只有与对象版本匹配的成功替换才进入目标阶段；跨 exec 的累计差不能全算 Node。

**对象引用：`SUPPORTED_BUT_NOT_VERIFIED`（C14、C16、C17、C30）。** `pidfd_open`（5.3 起）在可见 PID 域取得特定对象引用，普通模式须指向组长，`PIDFD_THREAD`（6.9 起）可指具体线程。须能打开并持有该描述符，受策略及资源限额约束；可遇 `ESRCH`、`EMFILE`。已正确绑定可避免仅随数字复用；若旧代已回收、同号已重建，迟绑可能直接拿到新代。线程级可先报可读，默认要等整组退出；v6.12 查不到所绑任务时可同时报 IN 与 HUP。就绪可作终止或回收侧旁证，但仅凭它还原退出时间、exec 序列、状态字或谁实收，均 `NOT_SUPPORTED`。

## 4　内核生灭事件能补到哪里

**proc connector（上游 v6.12）：`VERSION_OR_CONFIG_DEPENDENT`。** `PROC_EVENTS` 依赖 `CONNECTOR=y`；内核端在初始网络域，监听控制检查初始 user 与 PID 域。`cn_bind` 对 `CN_IDX_PROC` 有非 root 例外，不能笼统写成必需 `CAP_NET_ADMIN`，更不代表本机策略放行或能隔离到授权对象（C10、C11、C12）。

- `FORK` 带父子任务号和组号，`EXEC` 带替换后任务号和组号，`EXIT` 有任务的 `exit_code`、`exit_signal` 等，后者不等同于致死信号。时间戳是制作消息时的内核 `ktime_get_ns()`，非采样器收件时间；也不等于 JS 事件取时。出生消息在起点赋值后取时，成功 exec 通知不带旧 TID 或映像内容证明，不能自动接回旧线程（C09、C10、C14、C15）。
- `do_exit` 在判断最后活线程后还有释放资源等步骤。`exit_notify` 可改隶子代、进入僵尸态乃至自动清除，然后才到 `proc_exit_connector`；消息中父号还以 `pid_alive` 为填充条件。**退出消息的时间戳甚至可能晚于自动清除。** 单线程退出不等于整组终止，父号不构成连续改隶史，最后收到通知不证明唯一等待者实际得到状态（C10、C13）。
- `send_msg`（C10）序号按 CPU 产生，并明确 “If cn_netlink_send() fails, the data is not sent.” 无监听者、发送失败、跨 CPU 乱序或首尾缺段时，只凭所收消息证明全程无漏为 `NOT_SUPPORTED`。未收到退出与仍存活不可画等号。

按[既有同代判据](<../ZA-P0-PR4B-CPU-06-DESIGN-002/CLOCK-CORRELATION-SPEC.md#L26-L29>)，同一启动与任务代次内还要区分映像、组与线程。即使某一事件可读，从出生、成功换像、父属变化、每个线程生灭到同代退出与回收的完整重建仍为 `UNKNOWN`。缺任一关键边，旧线程继续、同号重建、通知迟到三种历史就可能不可区分。重启后即使号码及 tick 重现也不是原对象；缺同代生存区间和可逆视图关系，不把旧读窗接到新任务。

## 5　旧实物的三个交叉检验

1. **标错阶段。** [H2359–2363](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/host-samples.jsonl#L2359-L2363>)中 PID 26157 与起点 27978443 ticks 相同，角色栏已标 node，H2359 的 comm 却还是 chroot，H2361 才是 node。[H3606](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/host-samples.jsonl#L3606>)组长可读；[H3617](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/host-samples.jsonl#L3617>)失读的是另一 TID 26427 的 stat，`ENOENT` 没给退出原因或时刻。
2. **间隔不合。** 对读界 `[a,b]`、`[c,d]`，[004 的相邻格条件](<../ZA-P0-PR4B-CPU-06-DESIGN-004/CLOCK-AND-LIFECYCLE-DESIGN.md#L43-L47>)要求整个 `[c−b,d−a]` 落入 50–150 ms。H2361 与 H2363 仅按旧整帧戳包络算得 13.572736–32.205952 ms，上界也不足；整帧更不是逐计数器读界。[旧循环](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L81-L89>)坏帧退出后未复查截止，[结果中的 100 s 标签及 −9](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L66-L77>)不能裁定 Node 到期或终态。
3. **时距排斥，不是校准。** 事后另存的 [处置记录第 1 行](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/disposals.jsonl#L1>) 至 [第 59 行](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/disposals.jsonl#L59>) 差 8087.684224 ms。在同次、首条处置记录不早于角色帧首、两钟等速无断点的假设下，这段时距已超过[含 chroot 的整段 3335.904 ms](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/link.json#L3-L20>)；不能借此反求偏移。[处置记录第 25 行](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/disposals.jsonl#L25>) 是 point 登记，非 watchdog 命中。[补件说明](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/README.zh.md#L3-L15>)中的退出请求 1 也不是 OS 实收。无法据此将关停 CPU 归到某一回调、调度原因或完整生命周期。

## 6　独立持久化与故障保全

**记录进程死亡时，能证明哪些证据已经独立落盘？** 只能认定在死亡前已有独立凭据、能对应同一次运行和同一对象、覆盖指定故障的那部分。死亡后文件可读，不足以倒推出死亡前就已落稳。以下据 Linux man-pages 6.20 与上游 Linux v6.12 分析，不假设候选 Android 内核、挂载或设备与上游相同。各项均无当前平台实测。

### 文件写入、名字可见与掉电保留

- **普通文件写入与关闭：`SUPPORTED_BUT_NOT_VERIFIED` [D01、D04]。** `write` 需可写描述符，成功只报此次接受的字节数；空间不足时可能短写，下次才报错。`close` 需有效描述符，成功也不保证已存盘，失败可能反映先前的写错。Linux 会提前释放描述符号，重复关闭可能误关已复用的另一个对象。仅靠这两个返回证明持久化：`NOT_SUPPORTED`。对 CPU-06，一路写足不代表另一路、索引或等待凭据同时落稳。
- **文件与目录同步：`SUPPORTED_BUT_NOT_VERIFIED` [D02]。** 需有权取得相应有效描述符且对象支持同步。`fsync` 同步文件数据和关联元数据，阻塞至设备报告完成，成功返 0；`fdatasync` 只要求连带同步随后取数所需的元数据，如文件大小，而非所有时间戳。手册明说文件同步 “does not necessarily ensure” 包含它的目录项也已落盘。新建或改名后，名字可恢复还涉及相应目录自身同步；跨目录涉及两边。管道或 FIFO 不支持这种同步；对读后文件同步不能把管道变成独立写账。
- **名称替换：`SUPPORTED_BUT_NOT_VERIFIED` [D03、D02]。** 同一挂载内 `rename` 成功替换已有目标名，其他查找者不会看到目标名中间消失，但两名可暂指同一文件。需相关目录写权及路径搜索权，受粘滞位等限制；可报 `EACCES`、`EROFS`，跨挂载报 `EXDEV`。单凭改名保证崩溃后新名和内容都在，或多件原子提交：`NOT_SUPPORTED`。即使已看见新清单，也不能据此签收两路原件。
- **抗掉电能力：`VERSION_OR_CONFIG_DEPENDENT` [D02、D07、D08]。** 易失写缓存可提前报告普通 I/O 完成；块层 `REQ_PREFLUSH` 约束先前写入，`REQ_FUA` 约束本次写入完成。需文件系统、驱动、映射层与介质共同兑现，普通写权限不授予底层控制权。反例是 tmpfs：进程死后别的进程仍可读，甚至可能有换出页，但卸载即失。路径名不能证明实际后端。

**时间和对象也须对得上。** 即使确有一次成功同步，若不知它对应哪个文件代次、涵盖哪些写入，或同步返回与死亡的可能时间区间相交，也不能把后来读到的全部内容算作死亡前的持久前缀。文件名相同不保证对象相同。对方自述“已收”、存储方已接收、设备已报告持久完成、复核者仍能取回原件，是四个不同事实。

### 同一份残件可以对应哪些故障？

|故障|可核范围与 CPU-06 影响|
|---|---|
|记录者被杀，或保全方失效|`SIGKILL` 不能捕获、阻塞或忽略 [D13]，不能依赖退出回调补记。甲已落稳但确认丢失，乙只收到数据就死亡，发送者都看不到确认。若没有独立原件和有时界的提交凭据，死亡时的持久进度 `UNKNOWN`；未确认不等于未读、未等或从未落盘。|
|满盘、配额耗尽或回写故障|`ENOSPC`、`EDQUOT`、`EIO` 可迟至同步或关闭时出现；同步也可能 `EINTR`。自 Linux 4.13，回写错误可报给可能参与写入的多个描述符，不能只归咎最后一条 [D01、D02、D04]。同盘的失败标记也可能写不出。只认可独立证实的连续区间，不把缺尾当 EOF、缺号当零事件。|
|系统崩溃、重启或断电|另一进程不是另一台主机，另一目录未必是另一介质。进程隔离不涵盖共同的内核、存储或电源故障 [D05、D07、D08]。重启后幸存片段不能证明上次已完整封口；缺代次不能跨启动拼接，恢复时间不是源事件时间。|
|采样器失效|[旧控制路径](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L80-L99>)坏帧跳出后，若 W 仍未返回就标超时并请求杀 W 组。[原结果](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L66-L77>)记采样无效、目标事件 0；[事后另存](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/README.zh.md#L5-L9>)却有 7,460 行处置记录。采样停不证目标退出，找回文件也不补 CPU 缺格、同钟关系或目标等待实收。|

**容量不能由旧文件大小反推。** [004 容量口径](<../ZA-P0-PR4B-CPU-06-DESIGN-004/RAW-STREAM-PRESERVATION-DESIGN.md#L59-L63>)中，若双流合计成功入队 B 字节且全被读回，两账各独存一份未压缩原文，仅载荷就有 2B；零字节事件仍占记录空间，另有索引、封口、在途积压。同步可能阻塞 [D02]，即使最终存全也不能证明未扰动排空和采样时序。没有容量、积压及阻塞上界，不能由某次未报错推出故障期无损。

[同版驱动](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L250-L279>)在通信返回后才替换双流内容、写副本和复制处置件。[另次对照](</sdcard/zichuan2/evidence/attempt01/dispose-error/command.json#L36-L46>)中 stdout 替换一次，两摘要不同；stderr 未替换、摘要相同。两者都不能证明逐次入队、实读与故障时的持久进度。[处置源](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L111-L118>)又是在退出监听中批写；发现这一文件，与持有内层管道原文并非同一事实。

### 内核持久日志是否就是独立存证？

**pstore 后端：`VERSION_OR_CONFIG_DEPENDENT` [D05、D06]。** ramoops 依赖重启后保持内容的预留 RAM；按原因筛选内核转储，重启后计数重置，新转储可覆盖旧记录。能跨某种复位不保证断电保持。反过来，没见转储也可能是记录原因被过滤、空间被覆盖或访问被拒，并不能排除故障。pstore/blk 的 oops/panic 块用尽会覆盖最旧块；可选 pmsg 是用户提交的消息，不是内核独立观察所得。用户进程被杀不等于内核 panic。

**权限与反例。** 另行挂载属 `REQUIRES_PRIVILEGE`，需适用的 `CAP_SYS_ADMIN` [D15]；读已有挂载另受路径与安全策略限制。上游根目录模式 0750、记录 0444，pmsg 设备建议模式 0220 [D14、D09]，不是现机授权证明。v6.12 的块后端经 zone 注册；在 pmsg 区有效、用户复制成功的普通写路径上，超过区容量的记录只保留末段，`psz_record_write` 仍可返 0，兼容层向写者返回原长度 [D09–D12]。**即使返回全长也可能缺前缀。** 靠这些日志自然生成双流原字节、唯一读者或等待者实返凭据：`NOT_SUPPORTED`。

[003 的来源区分](<../ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001/R-CAPABILITY-MATRIX.md#L9-L13>)和[004 的故障边界](<../ZA-P0-PR4B-CPU-06-DESIGN-004/FINAL-RECOMMENDATION.md#L39-L51>)仍适用：独立存下某方的陈述，不等于独立证明陈述属实。当前平台是否有获准、具容量与时延保证、覆盖上述故障的独立保全能力：`UNKNOWN`。尚无据把旧案残件判为故障前已完整落稳。

## 时钟及生灭来源（C）

访问日期：2027-01-02 UTC。手册取页脚版次和条目日期；源码取上游固定标签。

| 编号 | 正式标题 | 文档版次或标签 | 相关章节、函数与用途 |
|---|---|---|---|
| C01 | [clock_getres(2) — clock and time functions](https://man7.org/linux/man-pages/man2/clock_gettime.2.html) | Linux man-pages 6.20 / 2026-03-07 | DESCRIPTION、ERRORS、HISTORY：三钟、分辨率、失败 |
| C02 | [time_namespaces(7) — overview of Linux time namespaces](https://man7.org/linux/man-pages/man7/time_namespaces.7.html) | Linux man-pages 6.20 / 2026-02-08 | DESCRIPTION、timens_offsets、NOTES：虚拟化、权限 |
| C03 | [pid_namespaces(7) — overview of Linux PID namespaces](https://man7.org/linux/man-pages/man7/pid_namespaces.7.html) | Linux man-pages 6.20 / 2026-05-13 | 嵌套、/proc and PID namespaces：调用者与挂载者视图 |
| C04 | [proc_pid_stat(5)](https://man7.org/linux/man-pages/man5/proc_pid_stat.5.html) | Linux man-pages 6.20 / 2026-02-08 | DESCRIPTION：14、15、22、52 与 [PT] |
| C05 | [proc_pid_task(5)](https://man7.org/linux/man-pages/man5/proc_pid_task.5.html) | Linux man-pages 6.20 / 2026-02-08 | DESCRIPTION：任务目录、主线程退出 |
| C06 | [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html) | Linux man-pages 6.20 / 2026-02-08 | DESCRIPTION、ERRORS、NOTES：替换、多线程及失败 |
| C07 | [Linux · fs/proc/array.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/proc/array.c) | Linux v6.12 | do_task_stat、proc_tid_stat：组账、任务账和起点折算 |
| C08 | [Linux · include/linux/time_namespace.h](https://raw.githubusercontent.com/torvalds/linux/v6.12/include/linux/time_namespace.h) | Linux v6.12 | timens_add_boottime_ns：current 偏移及未配置分支 |
| C09 | [Linux · fs/exec.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/exec.c) | Linux v6.12 | de_thread、begin_new_exec、exec_binprm：接号、继承起点、成功事件 |
| C10 | [Linux · drivers/connector/cn_proc.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/drivers/connector/cn_proc.c) | Linux v6.12 | send_msg、proc_fork/exec/exit_connector、cn_proc_mcast_ctl：事件字段、序号、损失、域 |
| C11 | [Linux · drivers/connector/connector.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/drivers/connector/connector.c) | Linux v6.12 | cn_bind、cn_init：组例外、初始网络域 |
| C12 | [Linux · drivers/connector/Kconfig](https://raw.githubusercontent.com/torvalds/linux/v6.12/drivers/connector/Kconfig) | Linux v6.12 | CONNECTOR、PROC_EVENTS：构建依赖 |
| C13 | [Linux · kernel/exit.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/kernel/exit.c) | Linux v6.12 | find_new_reaper、forget_original_parent、exit_notify、do_exit：改隶及退出顺序 |
| C14 | [Linux · kernel/fork.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/kernel/fork.c) | Linux v6.12 | pidfd_prepare、copy_process、kernel_clone：对象类型、起点及可见性 |
| C15 | [ktime accessors](https://raw.githubusercontent.com/torvalds/linux/v6.12/Documentation/core-api/timekeeping.rst) | Linux v6.12 | Basic ktime_t based interfaces、nanosecond 输出：内核时间域 |
| C16 | [Linux · fs/pidfs.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/pidfs.c) | Linux v6.12 | pidfd_poll：任务、线程组与失联条件 |
| C17 | [pidfd_open(2)](https://man7.org/linux/man-pages/man2/pidfd_open.2.html) | Linux man-pages 6.20 / 2026-02-08 | DESCRIPTION、ERRORS、HISTORY、NOTES：版本、复用、就绪和回收 |
| C18 | [proc(5)](https://man7.org/linux/man-pages/man5/proc.5.html) | Linux man-pages 6.20 / 2026-09-09 | Mount options：hidepid、gid 及可见性 |
| C19 | [Node.js · src/node_process_methods.cc](https://raw.githubusercontent.com/nodejs/node/v24.22.1/src/node_process_methods.cc) | Node.js v24.22.1 | HrtimeBigIntImpl：原始整数 ns |
| C20 | [Node.js · src/node_perf.cc](https://raw.githubusercontent.com/nodejs/node/v24.22.1/src/node_perf.cc) | Node.js v24.22.1 | performance_process_start、PerformanceNowImpl：相减后浮点换算 |
| C21 | [Node.js · src/node_perf_common.h](https://raw.githubusercontent.com/nodejs/node/v24.22.1/src/node_perf_common.h) | Node.js v24.22.1 | PERFORMANCE_NOW：进程原点读钟 |
| C22 | [Node.js · deps/uv/src/unix/core.c](https://raw.githubusercontent.com/nodejs/node/v24.22.1/deps/uv/src/unix/core.c) | Node.js v24.22.1 | uv_hrtime：UV_CLOCK_PRECISE |
| C23 | [Node.js · deps/uv/src/unix/linux.c](https://raw.githubusercontent.com/nodejs/node/v24.22.1/deps/uv/src/unix/linux.c) | Node.js v24.22.1 | uv__hrtime：精确钟与失败返零 |
| C24 | [Node.js · Process](https://raw.githubusercontent.com/nodejs/node/v24.22.1/doc/api/process.md) | Node.js v24.22.1 | process.hrtime、process.hrtime.bigint：相对基准与单位 |
| C25 | [Node.js · Performance measurement APIs](https://raw.githubusercontent.com/nodejs/node/v24.22.1/doc/api/perf_hooks.md) | Node.js v24.22.1 | performance.now、performance.timeOrigin：相对毫秒和 Unix 原点 |
| C26 | [Node.js · lib/internal/process/per_thread.js](https://raw.githubusercontent.com/nodejs/node/v24.22.1/lib/internal/process/per_thread.js) | Node.js v24.22.1 | hrtimeBigInt：读取原生缓冲 |
| C27 | [Node.js · lib/internal/bootstrap/node.js](https://raw.githubusercontent.com/nodejs/node/v24.22.1/lib/internal/bootstrap/node.js) | Node.js v24.22.1 | process.hrtime.bigint 绑定 |
| C28 | [Node.js · lib/internal/perf/performance.js](https://raw.githubusercontent.com/nodejs/node/v24.22.1/lib/internal/perf/performance.js) | Node.js v24.22.1 | Performance.now：转调 utils.now |
| C29 | [Node.js · lib/internal/perf/utils.js](https://raw.githubusercontent.com/nodejs/node/v24.22.1/lib/internal/perf/utils.js) | Node.js v24.22.1 | internalBinding：now 来源 |
| C30 | [Linux · kernel/pid.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/kernel/pid.c) | Linux v6.12 | find_get_pid、pidfd_open：数字查找及失效 |

## 持久化文献（D）

访问日期：2027-01-02 UTC。

|编号|正式标题|版次或日期|相关章节、函数与用途|
|---|---|---|---|
| D01 | [write(2) - Linux manual page](https://man7.org/linux/man-pages/man2/write.2.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION、RETURN VALUE、ERRORS、NOTES：短写与延迟错误 |
| D02 | [fsync(2) - Linux manual page](https://man7.org/linux/man-pages/man2/fsync.2.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION、ERRORS：数据、目录与回写 |
| D03 | [rename(2) - Linux manual page](https://man7.org/linux/man-pages/man2/rename.2.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION、ERRORS：原子替换及权限 |
| D04 | [close(2) - Linux manual page](https://man7.org/linux/man-pages/man2/close.2.html) | Linux man-pages 6.20，2026-02-08 | ERRORS、CAVEATS：关闭与落盘 |
| D05 | [Ramoops oops/panic logger](https://docs.kernel.org/6.12/admin-guide/ramoops.html) | Linux v6.12 | Introduction、Ramoops concepts：重启保留和覆盖 |
| D06 | [pstore block oops/panic logger](https://docs.kernel.org/6.12/admin-guide/pstore-blk.html) | Linux v6.12 | Configurations for user：kmsg、pmsg 容量 |
| D07 | [Explicit volatile write back cache control](https://docs.kernel.org/6.12/block/writeback_cache_control.html) | Linux v6.12 | Explicit cache flushes、Forced Unit Access：持久边界 |
| D08 | [Tmpfs](https://docs.kernel.org/6.12/filesystems/tmpfs.html) | Linux v6.12 | Tmpfs：卸载与换出 |
| D09 | [Linux — fs/pstore/pmsg.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/pstore/pmsg.c) | Linux v6.12 | write_pmsg、pmsg_devnode：提交与默认模式 |
| D10 | [Linux — fs/pstore/zone.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/pstore/zone.c) | Linux v6.12 | psz_pstore_write、psz_record_write、psz_zone_write：截尾、回写 |
| D11 | [Linux — fs/pstore/platform.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/pstore/platform.c) | Linux v6.12 | pstore_register、pstore_write_user_compat：返回长度 |
| D12 | [Linux — fs/pstore/blk.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/pstore/blk.c) | Linux v6.12 | __register_pstore_device：块后端注册 |
| D13 | [signal(7) - Linux manual page](https://man7.org/linux/man-pages/man7/signal.7.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION：Standard signals，SIGKILL |
| D14 | [Linux — fs/pstore/inode.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/pstore/inode.c) | Linux v6.12 | pstore_mkfile、pstore_fill_super：访问权限 |
| D15 | [mount(2) - Linux manual page](https://man7.org/linux/man-pages/man2/mount.2.html) | Linux man-pages 6.20，2026-10-10 | DESCRIPTION：挂载权限 |
