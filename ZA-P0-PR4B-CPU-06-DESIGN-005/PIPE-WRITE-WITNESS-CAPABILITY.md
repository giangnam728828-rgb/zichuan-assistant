# T2｜内层两根管道：谁真正写进了哪些字节？

`ZA-P0-PR4B-CPU-06-DESIGN-005` · 2027-01-02 UTC · 仅静态资料审查。

**看到请求，不等于写成；可信的成功返回能证量，不自带入队原文、片段顺序或写者历史。** 对已绑定本代管道的真实写调用，返回 4096 可以支持“这次写成 4096 B”（W01、W02、W06、W07）；不能仅据此给出“Node 把这些字节连续写在 stdout 的哪一段”。[004 的写账 Lw](<../ZA-P0-PR4B-CPU-06-DESIGN-004/RAW-STREAM-PRESERVATION-DESIGN.md#L21-L31>)问的是后一类事实，且不以包装进程 W 或唯一读者自述为凭。

**共用适用条件。** [旧环境](<../ZA-P0-PR4B-CPU-06/ENVIRONMENT/environment.json#L15-L17>)是 Ubuntu 24.04.5 LTS、aarch64、`6.12.23-android16-5-g04551cdd79a7-abogki459932495-4k`。下文以 POSIX.1-2024、Linux man-pages 6.20 和上游 Linux v6.12 为参照，非该构建的等价证明。各项当前可用性、权限、实际覆盖和无损性均为 `UNKNOWN`，未探测。状态只修饰相邻命题；`NOT_SUPPORTED` 限指定接口本身，不外推整个平台。

## 1　先认对象，再认人

[外层](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L54-L61>)接 W；W [调用场景](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L45-L53>)，在[内层分别建两管](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L212-L226>)。chroot、sh 在前，成功切换才是 Node 映像 N。即使 PID 不变也不能把所有输出算给 N。[TRACE 入数组和控制台调用](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L47-L54>)不是入队，另有 [earlyExit 同步写](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L136-L142>)未核返回量。

**普通 pipe／FIFO 传输：`SUPPORTED_BUT_NOT_VERIFIED`；从流自身恢复写者和分界：`NOT_SUPPORTED`**（W01、W03–W05）。普通 I/O 须持方向正确的有效端点。匿名管道返回读写端，创建会受 fd 或管道内存限额影响；FIFO 须路径准入，非阻塞只写打开且无读者可报 ENXIO。FIFO 的名字不是内容文件。打开后两者通常都是字节流，W03 明言 “there is no concept of message boundaries”。不包括 Linux 3.4 起可选的包模式：大写可拆包，读缓冲太小时余部可丢，不能倒推普通管道有记录边界。

**描述符传承：`SUPPORTED_BUT_NOT_VERIFIED`；用编号证明对象代次：`NOT_SUPPORTED`**（W09、W10、W11、W12、W13、W14）。fork 继承、dup 复制可共指同一打开文件描述；dup2 可替换既有目标；成功 exec 默认保留未置关闭标志的 fd；经获准的 UNIX 套接字传递 SCM_RIGHTS 还可让另一进程持有同一引用。需有有效端点及对应操作权，关闭、复用或传递缺环均会误归属。CPU-06 至少须区分：本次启动及 PID 命名空间内的任务和线程代次、成功 exec 分界、fd 当时解析到的管道代次和方向、该对象与初始 stdout 或 stderr 的关系。持端者未必写过；写入者未必使用 1 或 2。

## 2　成功量、片段序、逻辑偏移是三种事实

**write／writev 正常返回语义：`SUPPORTED_BUT_NOT_VERIFIED`**（W01–W03、W06–W09）。要求有效可写端、有效缓冲及合法向量。入口只有请求；writev 的第三个参数是向量个数，不是字节数。向量按数组顺序写，正返回 n 指合计成功 n 字节，短写可止于某个元素中部。错误须保留原接口含义：用户接口为 −1 与 errno，不能照抄内核负值作成功量。中断前未写可报 EINTR，已有进展可短返；无读者有 SIGPIPE 风险，无进展且调用者能看到失败时可见 EPIPE。失去返回记录不证明零写。

|普通 Linux 管道，假设无其他错误|阻塞|非阻塞|
|---|---|---|
|正请求总量 ≤ PIPE_BUF（4096 B，不是管道容量）|可等待，正常完成全量且不与他写交织|可容纳则全收，否则 EAGAIN、未写|
|请求总量 > PIPE_BUF|可等待，正常完成全量，片段可交织|无进展可 EAGAIN；有进展可短写，片段可交织|

**文献冲突如何取舍。** W07 泛称 writev 写成 “a single block”；W02 则规定 “equivalent to write(), except as described below”，未豁免 W01 的管道专则。Issue 8 的变更史（缺陷 1430）更明确：交织限制也适用于其他线程，不只其他进程。W08 的 `vfs_writev` 导入整个向量，经 `write_iter` 落到 W09 的 `pipe_write`，以总量处理，等空间时可释放管道锁。因此看**请求总量**，不是逐元素长度或事后短返量。零长度非普通文件写不作 POSIX 通则；上游普通管道路径可返 0，不计正量。

**恢复全程提交序和完整原文：仅靠请求、返回或槽位快照均 `NOT_SUPPORTED`**（W08、W09）。`pipe_write` L463–494 可把新字节并入旧槽；L521–547 可先推进 head、置长度为零，复制失败不一定新增有效字节；L553–587 可解锁等待。若另一个执行者可修改共享内存，入口和退出快照即便相同也不保证中途复制的值相同。即便排除修改，一次成功返回仍没有逐片接收时刻。故一个槽不一定是一笔；一次调用也不一定只占一个连续区间。

- **纸面短写。** 非阻塞 writev 请求两段 3000、5192 B，假设返回 4096，则这次只认首段加次段前 1096 B。若此前该流已写 10 B 且本次没有交织，才可标 `[10,4106)`。未收尾部不占位，重试另算。不能用“最后只写成 4096”反推原请求受小写原子性保护。
- **同观测反例。** 两线程各写一个字节 A、B。入口 A 先，退出 B 先，都返 1；A 可在入队前被暂停，也可在入队解锁后、退出前被暂停。两种情形能分别产生 BA、AB。即使知道各自原文和返回值，仍无法分配偏移。反过来，同一读串 AB 也可能来自一次写或两次写。

管道无可寻址文件偏移（W01、W03）。按[逐路核对条件](<../ZA-P0-PR4B-CPU-06-DESIGN-004/RAW-STREAM-PRESERVATION-DESIGN.md#L35-L40>)，只有同一代从零连续的实际入队片段序才支持按前缀成功量 s 给下一段 n 分配 `[s,s+n)`；交织按片段分开，不丢启动器前缀。两路没有共同字节轴，无独立因果或可分离时界就不排跨流先后。

## 3　现有观察点分别能看多远

以下均是文献边界，不是获准使用的方法；未跟踪、未注入、未读取现场。

|接口、状态与来源|权限、能看到的事实|失败与 CPU-06 缺口|
|---|---|---|
|`/proc/PID/fd`、`fdinfo`，`VERSION_OR_CONFIG_DEPENDENT`（W16、W17、W18、W15）|须有 proc 可见性；读链接受 `PTRACE_MODE_READ_FSCREDS` 检查，fdinfo 还受属主等常规许可约束。可见匿名管道当时的 `pipe:[inode]`、标志及挂载号、inode 等。|任务消失、拒读、两次查询间复用均可断链。`pos` 是文件位置，不是流内累计。W18 `seq_show` 本身会暂取再释放文件引用；不能假设对末引用时刻绝无影响。|
|`/proc/PID/io`，Linux 2.6.20 起，`VERSION_OR_CONFIG_DEPENDENT`（W19）|同类 READ_FSCREDS 检查。wchar、syscw 是进程及已等待子进程的混合量，write_bytes 面向存储层。|可能失读，计数无普遍原子保证；不能归到单管、线程或片段。|
|`FIONREAD`、`pipe_poll`，`SUPPORTED_BUT_NOT_VERIFIED`（W03、W09）|需有适当管端；前者数当时未读字节，后者报就绪及挂断条件。|瞬时 0 可能从未写，也可能已读光；可读和 HUP 可并存。不能复原历史或实返 EOF。|
|`raw_syscalls`、调度事件与 ftrace，`VERSION_OR_CONFIG_DEPENDENT`（W20、W21、W22、W23、W24）|依赖 `CONFIG_HAVE_SYSCALL_TRACEPOINTS`（系统调用事件）、事件可用性和访问权，tracefs 默认模式 0700。入口有号和六个参数槽，出口有号和 ret；fork、成功 exec 可见部分父子、文件名和新旧任务号。|指针不是内容，文件名不是映像凭据；唯有任务、对象、调用与正常结果可信配对才可旁证量。环满可覆盖旧记录或丢新记录；事件时间和序号不是管内提交序。|
|ptrace、strace，`VERSION_OR_CONFIG_DEPENDENT`（W25、W26；跨进程附接须获许可，非一律需特权）|跨进程附接须通过 `PTRACE_MODE_ATTACH_REALCREDS` 及安全策略检查。Linux 5.3 起 `PTRACE_GET_SYSCALL_INFO` 在相应停点满足 TRACESYSGOOD 条件时区分入口参数与出口值、错误位；strace v6.12 可显示参数、返回及指定写数据转储。|停顿扰动调度，入口后可缺退出；默认字符串显示有限，即便完整转储也不是提交边界冻结的原件。|
|eBPF 跟踪程序，`REQUIRES_PRIVILEGE`（W27、W28、W33）|上游 v6.12 对 TRACEPOINT 等加载有 CAP_BPF、CAP_PERFMON 相应能力判定，考虑授权令牌与安全检查；可见事实取决于事件字段与程序。|加载可拒绝；环满预留可失败，环的预留序不是管道入队序。仅凭有 BPF 不能认定覆盖全部路径或已独立持久化。|

**边界反例。** 在 W09 中，一次大额写入已有进展后若失去全部读者，仍可能触发 SIGPIPE，且 L497–502 仅在此前进展为零时才赋 −EPIPE。仅凭信号、写者终止或出口缺失不能反推整次请求从未提交。反向也一样：即使 W20 所列每个出口都存在，其中没有写入者的文件对象、流内提交号、原件或最后释放证明；缓冲未报丢失也不能补造未定义的字段。

**仅观察 write／writev 就保证覆盖所有入队：`NOT_SUPPORTED`**（W29、W30、W31）。Linux 2.6.17 起，合法源和可写目标等条件下，splice 可移入、vmsplice 可映入、tee 可从另一管复制到目标管；会有短量或阻塞、错误。它们不是原管历史查询，更不证明本案用过。Linux 5.6 起 pidfd_getfd **复制其他进程端点：`VERSION_OR_CONFIG_DEPENDENT`**，受 `PTRACE_MODE_ATTACH_REALCREDS` 检查；不满足凭据匹配等条件时另涉目标用户域的 `CAP_SYS_PTRACE`（该特权路径为 `REQUIRES_PRIVILEGE`，仍受策略限制，W25）。失败可能因 fd 已失，成功也是复制引用，可能延后末端释放（W32、W14）；不符合无额外持端条件。

## 4　封口不能从写进程退出倒推

**末写端与 EOF 条件：`SUPPORTED_BUT_NOT_VERIFIED`；用一次 close 或 N 退出证明封口：`NOT_SUPPORTED`**（W03、W04、W09–W15）。合法持端者关闭其 fd 后，别名或在途阻塞写仍可能持有引用，甚至随后写成。W15 最终释放可延后，W09 `pipe_release` 才按方向扣减计数。FIFO 还可能迎来新写者。须在本代封闭范围内区分末写引用释放、无在途或重开、积压排空、唯一读者正长度请求实际返回 0。短读、EAGAIN、HUP 和零长请求返 0 都不能代替；最后读端丢失反会影响写者。

**同一末端快照，两种历史。** 一条管道从未有成功提交；另一条已写一个字节并被唯一读者取走。此后写端都已释放，余量同为 0，下一次正长度读都可返 0。可见即便 EOF 属实，仍不能证明原流为空；反之若最后写端关闭时尚有积压，读者还可先收到正量。只有写入与实际读回双账全程连续，逐字节、总长和摘要相符并独立封口，才能判断原流完整；两账长度还须同时为零，才能证空。

**历史交叉核对。** W 在[通信后才替换存盘](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L250-L262>)；[另案实物](</sdcard/zichuan2/evidence/attempt01/dispose-error/command.json#L36-L46>)中 stdout 替换一次、摘要改变，stderr 未替换也不证逐写。[旧 EXEC 外层空日志](<../ZA-P0-PR4B-CPU-06-EXEC-001/SHA256SUMS#L15-L22>)和[事件数 0](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L66-L77>)不能证明内层空流，亦无法区分读者已读未存与根本未读，参见 [003 反例](<../ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001/RAW-PIPE-CAPTURE-FEASIBILITY.md#L41-L47>)。对本题，平台能否在读者先死时仍独立给出原字节、同代归属、提交序和无缺尾证据，仍为 `UNKNOWN`。

## 5　观察接口的证据上限

下列文献所述字段最高为 `SUPPORTED_BUT_NOT_VERIFIED`。本机能否看全、是否有权限、记录能否独立留存均为 `UNKNOWN`。同一事件经不同接口转述，不能按多份独立原件计。

### tracepoint：出口仍在内核侧

**事件可见性 `VERSION_OR_CONFIG_DEPENDENT`**（K01–K05、K19）。ftrace 系统调用追踪选项依赖架构支持；tracefs 还需挂载可见及相应控制、读取许可。具体字段以该事件格式为准，过滤会排除记录；分 CPU 缓冲可覆盖旧事件或丢新事件，局部时钟未必跨 CPU 同步。`raw_syscalls` 的六个入口参数槽没有展开缓冲或向量；对 `writev` 仅由第三参和 `ret` 甚至不能判短写。arm64 的 `syscall_trace_exit` 在产生退出事件后仍可能报告调试停点。内核结果、返回交付与用户逻辑取得结果不是同一时刻。

**从上述事件独证原文、归属和偏移：`NOT_SUPPORTED`**（K04、K06–K08）。§2 的交织反例即使有全部出入口时间也成立。另须留意 `pipe_write` 末尾有条件分支：已有正计数、取得写保护且 `file_update_time` 报错时，错误会替代返回计数。此分支在旧匿名管能否触发为 `UNKNOWN`；不是对本案的解释，也不否定明确保证未写的错误条件。

`sched_process_exec` 给文件名、PID 和旧 PID，`sched_switch` 给切换双方任务及前任务状态，均不记录管端所有权。`sched_process_exit` 在该版只给任务名、号和优先级等，不带进程终止状态字；`do_exit` 在 `exit_files` 之前发出，且不限最后一个线程。不能靠它确定末写引用释放、全组终止或死因（K07、K08）。

### perf 与 eBPF：记录本身也会丢失

**perf 事件 `VERSION_OR_CONFIG_DEPENDENT`**（K04、K09–K12）。`perf_event_open` 的 tracepoint 计数不含逐次载荷；样本可含 TID、时间、CPU 和事件原始数据。`PERF_SAMPLE_RAW` 的“原始”指事件格式，不会把前述指针展开为管道原文（`NOT_SUPPORTED`）。范围受 `perf_event_paranoid`、`CAP_PERFMON` 等约束；按任务且事件带 `TRACE_EVENT_FL_CAP_ANY` 时存在局部豁免，不是全部权限放行。超长记录或递归上下文不足会使分配失败。非覆盖缓冲须后续有空间才报告 `PERF_RECORD_LOST`，覆盖模式不报。因此无丢失通知不能证明两路记录完整。

**eBPF 事件追踪 `REQUIRES_PRIVILEGE`**（K03、K13–K16、W27）。该版 `BPF_EVENTS` 依赖 `BPF_SYSCALL`、`PERF_EVENTS` 及相应探针配置。加载追踪程序涉及 `CAP_BPF` 与 `CAP_PERFMON`，另有 `CAP_SYS_ADMIN` 兼容路径；仍受授权与安全检查限制。上下文和助手可用性受程序类型及校验器限制。`bpf_probe_read_user_common` 可取指定范围的用户内存，失败会清零目的区并返回错误，不能认作原串全零。

即使入口、出口均读出 A，另一线程可在两次取样间把共享字节改为 B，管道复制 B 后又改回 A，成功量仍为 1。两张快照独证提交内容为 `NOT_SUPPORTED`。BPF 环按预留顺序呈交，不是管道提交顺序；空间不足、不可屏蔽中断中取锁失败均可漏记。其他内部事件能否覆盖全部实际片段与未读尾部为 `UNKNOWN`（K06、K14、K16）。

### ptrace、strace 与 T3/T4 的共同边界

**调试停点与解码 `VERSION_OR_CONFIG_DEPENDENT`**（K17、K18，另对照 W25、W26）。`ptrace` 逐线程。跨进程附接须获许可，受真实凭据、目标可转储性、目标用户命名空间中的 `CAP_SYS_PTRACE` 及安全模块约束；非一律要求特权，同 UID 也可能被拒。Linux 5.3 起 `PTRACE_GET_SYSCALL_INFO` 在普通出入停点缺少事先的 `PTRACE_O_TRACESYSGOOD` 标志时只给 `NONE` 类型，强杀可无出口停点。停顿及调试等待会影响调度与通知，不能预设对 CPU-06 无扰动。

`strace` 的附接须满足上述许可。K18 版能显示调用、结果与信号，默认字符串只显示前 32 字节，另有按 fd 完整转储语义；W26 为另一版手册。即使显示完整，也不是队列接受处原件。并发调用可分为未完成和恢复两行，打印顺序不证片段偏移，计时受观测开销影响（K06、K17、K18）。

**仅凭上述停点与事件字段证明实收：`NOT_SUPPORTED`**（K05–K08、K17）。T3 中，读缓冲快照不证明谁实际收到什么；写者退出也不能替代 §4 的三项 EOF 事实。T4 中，`sched_process_wait` 在检查可等对象前发出，PID 字段来自选择条件；普通僵尸消费路径可先 `release_task`，再因状态复制失败使 `wait4` 报错。退出、开始等待、消费、返回交付与独立保全不能合并，参见 [004 的交付界线](<../ZA-P0-PR4B-CPU-06-DESIGN-004/WAIT-REAP-EVIDENCE-DESIGN.md#L29-L38>)。

## 本专题外部文献

访问日期统一为 2027-01-02 UTC。仅据列明的正文、章节或函数；W23、W25、W27 的长页返回截断，所引段均在已读范围内。W05、W07 为系统调用别名页，标题按实际返回页。

| 编号 | 正式标题 | 版次或标签 | 正文章节、函数及用途 |
|---|---|---|---|
| W01 | [pwrite, write — write on a file](https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html) | The Open Group Issue 8，IEEE Std 1003.1-2024 | DESCRIPTION、CHANGE HISTORY，追加、阈值、中断、缺陷 1430 |
| W02 | [writev — write a vector](https://pubs.opengroup.org/onlinepubs/9799919799/functions/writev.html) | The Open Group Issue 8，IEEE Std 1003.1-2024 | DESCRIPTION、RETURN VALUE，向量顺序及成功量 |
| W03 | [pipe(7) - Linux manual page](https://man7.org/linux/man-pages/man7/pipe.7.html) | Linux man-pages 6.20 2026-07-10 | I/O、Pipe capacity、PIPE_BUF，字节流、FIONREAD 及四种写入条件 |
| W04 | [fifo(7) - Linux manual page](https://man7.org/linux/man-pages/man7/fifo.7.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION，名称与打开者、ENXIO |
| W05 | [pipe(2) - Linux manual page](https://man7.org/linux/man-pages/man2/pipe2.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、ERRORS，建管、包模式及资源上限 |
| W06 | [write(2) - Linux manual page](https://man7.org/linux/man-pages/man2/write.2.html) | Linux man-pages 6.20 2026-02-08 | RETURN VALUE、ERRORS、NOTES，短写及信号 |
| W07 | [readv(2) - Linux manual page](https://man7.org/linux/man-pages/man2/writev.2.html) | Linux man-pages 6.20 2026-02-22 | DESCRIPTION、RETURN VALUE，writev 的通则与原子措辞 |
| W08 | [Linux · fs/read_write.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/read_write.c) | Linux v6.12 | new_sync_write、vfs_writev、do_iter_readv_writev，分派和向量总量 |
| W09 | [Linux · fs/pipe.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/pipe.c) | Linux v6.12 | pipefifo_fops、pipe_write L427–613、pipe_read、pipe_ioctl、pipe_poll、pipe_release、fifo_open，入队、计数、末端与 EOF |
| W10 | [fork(2) - Linux manual page](https://man7.org/linux/man-pages/man2/fork.2.html) | Linux man-pages 6.20 2026-06-05 | DESCRIPTION，继承与共享打开文件描述 |
| W11 | [dup(2) - Linux manual page](https://man7.org/linux/man-pages/man2/dup.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION，dup2 替换与别名 |
| W12 | [execve(2) - Linux manual page](https://man7.org/linux/man-pages/man2/execve.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、NOTES，保留端点、替换映像而非换 PID |
| W13 | [unix(7) - Linux manual page](https://man7.org/linux/man-pages/man7/unix.7.html) | Linux man-pages 6.20 2026-02-08 | Ancillary messages，SCM_RIGHTS 转移引用 |
| W14 | [close(2) - Linux manual page](https://man7.org/linux/man-pages/man2/close.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、CAVEATS，在途 I/O 与编号复用 |
| W15 | [Linux · fs/file_table.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/file_table.c) | Linux v6.12 | fput、__fput，末引用到 release 可延后 |
| W16 | [proc_pid_fd(5) - Linux manual page](https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION，标准流、管道 inode、访问限制 |
| W17 | [proc_pid_fdinfo(5) - Linux manual page](https://man7.org/linux/man-pages/man5/proc_pid_fdinfo.5.html) | Linux man-pages 6.20 2026-07-18 | DESCRIPTION，pos、flags、mnt_id、ino |
| W18 | [Linux · fs/proc/fd.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/proc/fd.c) | Linux v6.12 | seq_show、proc_fdinfo_permission，临时引用与访问检查 |
| W19 | [proc_pid_io(5) - Linux manual page](https://man7.org/linux/man-pages/man5/proc_pid_io.5.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、CAVEATS，wchar、syscw、存储层与非原子统计 |
| W20 | [Linux · include/trace/events/syscalls.h](https://raw.githubusercontent.com/torvalds/linux/v6.12/include/trace/events/syscalls.h) | Linux v6.12 | raw_syscalls，sys_enter 和 sys_exit 字段及编译条件 |
| W21 | [Linux · include/trace/events/sched.h](https://raw.githubusercontent.com/torvalds/linux/v6.12/include/trace/events/sched.h) | Linux v6.12 | sched_process_fork、sched_process_exec 与 sched_prepare_exec 注释，身份切换 |
| W22 | [Event Tracing](https://raw.githubusercontent.com/torvalds/linux/v6.12/Documentation/trace/events.rst) | Linux v6.12 | §1、§2.1、§4，事件可见性及字段定义 |
| W23 | [ftrace - Function Tracer](https://raw.githubusercontent.com/torvalds/linux/v6.12/Documentation/trace/ftrace.rst) | Linux v6.12 | Introduction、per_cpu/cpu0/stats、overwrite，事件环丢失 |
| W24 | [Linux · fs/tracefs/inode.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/tracefs/inode.c) | Linux v6.12 | TRACEFS_DEFAULT_MODE、tracefs_init_fs_context，默认模式 |
| W25 | [ptrace(2) - Linux manual page](https://man7.org/linux/man-pages/man2/ptrace.2.html) | Linux man-pages 6.20 2026-06-05 | PTRACE_GET_SYSCALL_INFO、Syscall-stops、访问检查，停点和缺返 |
| W26 | [strace(1) — trace system calls and signals](https://raw.githubusercontent.com/strace/strace/v6.12/doc/strace.1.in) | strace v6.12 | DESCRIPTION、字符串限制、写数据转储及状态筛选，区别打印与提交 |
| W27 | [Linux · kernel/bpf/syscall.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/kernel/bpf/syscall.c) | Linux v6.12 | is_perfmon_prog_type、bpf_prog_load，跟踪加载权限及安全检查 |
| W28 | [BPF ring buffer](https://raw.githubusercontent.com/torvalds/linux/v6.12/Documentation/bpf/ringbuf.rst) | Linux v6.12 | 预留失败 L72–78，预留序与可见序 L178–183 |
| W29 | [splice(2) - Linux manual page](https://man7.org/linux/man-pages/man2/splice.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、RETURN VALUE，移动入管 |
| W30 | [vmsplice(2) - Linux manual page](https://man7.org/linux/man-pages/man2/vmsplice.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、RETURN VALUE，内存映入管道 |
| W31 | [tee(2) - Linux manual page](https://man7.org/linux/man-pages/man2/tee.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、RETURN VALUE，复制到另一管道 |
| W32 | [pidfd_getfd(2) - Linux manual page](https://man7.org/linux/man-pages/man2/pidfd_getfd.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、HISTORY，复制权限与额外引用 |
| W33 | [bpf(2) - Linux manual page](https://man7.org/linux/man-pages/man2/bpf.2.html) | Linux man-pages 6.20 2026-02-10 | BPF_PROG_LOAD、程序类型、ERRORS，加载和拒绝；权限以 W27 为准 |

### §5 补充文献（K）

访问日期：2027-01-02 UTC。K02、K09、K14、K17 返回的长页有截断，仅据已读段落；Gitiles 源码列同标签可读链接。

| 编号 | 正式标题 | 版次或标签 | 正文章节、函数及用途 |
|---|---|---|---|
| K01 | [Event Tracing](https://docs.kernel.org/6.12/trace/events.html) | Linux 6.12.0 文档 | §2、4、5；可用事件、字段与过滤 |
| K02 | [ftrace - Function Tracer](https://docs.kernel.org/6.12/trace/ftrace.html) | Linux 6.12.0 文档 | The File System；trace_clock、per_cpu 统计与丢失 |
| K03 | [kernel/trace/Kconfig](https://kernel.googlesource.com/pub/scm/linux/kernel/git/torvalds/linux/+/refs/tags/v6.12/kernel/trace/Kconfig) | Linux v6.12 | FTRACE_SYSCALLS、BPF_EVENTS 依赖 |
| K04 | [include/trace/events/syscalls.h](https://raw.githubusercontent.com/torvalds/linux/v6.12/include/trace/events/syscalls.h) | Linux v6.12 | raw_syscalls 事件字段、CAP_ANY 标志 |
| K05 | [arch/arm64/kernel/ptrace.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/arch/arm64/kernel/ptrace.c) | Linux v6.12 | syscall_trace_exit；系统调用退出后的处理 |
| K06 | [fs/pipe.c](https://kernel.googlesource.com/pub/scm/linux/kernel/git/torvalds/linux/+/refs/tags/v6.12/fs/pipe.c) | Linux v6.12 | pipe_write、pipe_release、pipe_read；复制、计数、释放及空读 |
| K07 | [include/trace/events/sched.h](https://raw.githubusercontent.com/torvalds/linux/v6.12/include/trace/events/sched.h) | Linux v6.12 | sched_process_exec、exit、wait 与 sched_switch 字段 |
| K08 | [kernel/exit.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/kernel/exit.c) | Linux v6.12 | do_exit、do_wait、wait_task_zombie、kernel_wait4；事件与交付时序 |
| K09 | [include/uapi/linux/perf_event.h](https://kernel.googlesource.com/pub/scm/linux/kernel/git/torvalds/linux/+/refs/tags/v6.12/include/uapi/linux/perf_event.h) | Linux v6.12 | perf_type_id、perf_event_sample_format；样本选项 |
| K10 | [Perf events and tool security](https://docs.kernel.org/6.12/admin-guide/perf-security.html) | Linux 6.12.0 文档 | Unprivileged users；范围及权限 |
| K11 | [kernel/trace/trace_event_perf.c](https://kernel.googlesource.com/pub/scm/linux/kernel/git/torvalds/linux/+/refs/tags/v6.12/kernel/trace/trace_event_perf.c) | Linux v6.12 | perf_trace_event_perm、perf_trace_buf_alloc；分支与失败 |
| K12 | [Perf ring buffer](https://docs.kernel.org/6.12/userspace-api/perf_ring_buffer.html) | Linux 6.12.0 文档 | §2.3.2–3；两种缓冲的丢失通知 |
| K13 | [include/uapi/linux/capability.h](https://kernel.googlesource.com/pub/scm/linux/kernel/git/torvalds/linux/+/refs/tags/v6.12/include/uapi/linux/capability.h) | Linux v6.12 | CAP_BPF、CAP_PERFMON 与兼容权限 |
| K14 | [kernel/trace/bpf_trace.c](https://kernel.googlesource.com/pub/scm/linux/kernel/git/torvalds/linux/+/refs/tags/v6.12/kernel/trace/bpf_trace.c) | Linux v6.12 | tp_prog_is_valid_access、bpf_probe_read_user_common；取样与失败 |
| K15 | [eBPF verifier](https://docs.kernel.org/6.12/bpf/verifier.html) | Linux 6.12.0 文档 | is_valid_access、get_func_proto；上下文与助手限制 |
| K16 | [BPF ring buffer](https://docs.kernel.org/6.12/bpf/ringbuf.html) | Linux 6.12.0 文档 | Semantics and APIs、Design and Implementation；预留失败与顺序 |
| K17 | [ptrace(2)](https://man7.org/linux/man-pages/man2/ptrace.2.html) | Linux man-pages 6.20，2026-06-05 | PTRACE_GET_SYSCALL_INFO、Syscall-stops、访问检查 |
| K18 | [strace(1)](https://man7.org/linux/man-pages/man1/strace.1.html) | strace 7.3.0.147.8b1f6，2026-11-02 | DESCRIPTION、OPTIONS；显示上限、数据转储与计时开销 |
| K19 | [fs/read_write.c](https://kernel.googlesource.com/pub/scm/linux/kernel/git/torvalds/linux/+/refs/tags/v6.12/fs/read_write.c) | Linux v6.12 | write、writev、vfs_writev；请求参数及向量总长 |
