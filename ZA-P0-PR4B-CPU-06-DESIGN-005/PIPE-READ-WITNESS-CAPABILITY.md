# T3｜谁真正读到了哪一段管道字节？

ZA-P0-PR4B-CPU-06-DESIGN-005 · 2027-01-02 UTC · 仅静态文献及封存材料审查

**读者能拿到字节，不代表第三方能证明这次交付。** [004 的双账定义](<../ZA-P0-PR4B-CPU-06-DESIGN-004/RAW-STREAM-PRESERVATION-DESIGN.md#L19-L40>)把成功入管 `Lw`、唯一读者实收 `Lr`、独立保全 `Ej` 分开。即使给出完整 `Lw`，也不能补出 `Lr`。所查接口各自不能独立给出全程读账（`NOT_SUPPORTED`，见下列字段及反例）；当前候选平台有无其他可信完整来源为 `UNKNOWN`。就 T3 而言，CPU-06 仍缺读侧准入证据。

**下文共用口径。** 各项均无本次目标实证。Linux 语义参照上游 v6.12 与表列手册，非候选 Android 内核同源或配置证明。除另注，文献描述的局部功能为 `SUPPORTED_BUT_NOT_VERIFIED`，只对各接口要求的有效描述符、合法缓冲和系统策略允许的调用成立；未获增持端点、旁读、追踪、改动或运行授权。`NOT_SUPPORTED` 只否定指定接口能提供的证据，不表示平台没有该接口。

## 1　先确定哪一对管道、哪一个读者

[外层启动](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L54-L61>)接的是包装进程 W。W [本进程加载驱动](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L12-L17>)并[调用一次场景](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L45-L53>)，在 [capture 内另建 stdout、stderr 两管](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L210-L251>)。启动链经 chroot、sh，成功 exec 后才是 Node 映像 N。W 是内层预期读者；[004 的 S](<../ZA-P0-PR4B-CPU-06-DESIGN-004/RAW-STREAM-PRESERVATION-DESIGN.md#L11-L17>)只是假设替代者。[三件版本对照](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/README.zh.md#L12-L16>)不是找回现场 Python。

**唯一性。** `/proc/<pid>/fd` 可见时，管端链接只给时点上的 fd 与 `pipe:[inode]` 关系；读链接受 `PTRACE_MODE_READ_FSCREDS` 检查，重开还受 inode 权限限制。主线程结束可能使目录不可见；`dup` 可使多个号码指向同一打开文件描述，`close` 后号码可复用 [R11–R13]。仅凭快照证明全程唯一实际读者为 `NOT_SUPPORTED`：同一进程内另一线程的读取、短暂继承或传递后关闭都可能漏掉。一个持有者不等于一次读，多个号码也不等于多次读。缺同次运行、两管各自代次和方向、端点引用连续性、进程及线程生存期和映像代次、各消费路径的对应关系，便不能把量记给 W 或 S。

## 2　一次成功读取的界线

**普通 `read` / `readv` [R01–R03、R05]。** 调用者得到实际返回量和对应缓冲的有效前缀。`readv` 按向量次序填充，末段可不满；不能按请求总长或事后整个缓冲计。短正数算成功，不等于读尽。用户接口失败返回 −1 并置 `errno`，如 `EINTR`、`EAGAIN`、`EBADF`、`EFAULT`；失败没有可入读账的正量，不从缓冲残值推算。v6.12 `pipe_read` 327–335 行中，本片复制不足即跳出：此前已有正量可仍返此前量，否则可报 `EFAULT`。复制动作、队列推进和最终实返不是同一事实。

普通管道是字节流，无消息边界、不可回卷。即使写不交织，**也没有每次写对应一个读的保证**。在同代、无其他消费或丢弃、顺序确证时，两流分别从 0 起算，每次成功实返 n 字节占 `[r,r+n)`；错误、零量、EOF 不推进。例：写 `AB`、`C`，读 `A`、`BC`，读区间为 `[0,1)`、`[1,3)`，与写区间按交集核字节。块号、行号、请求长、内核槽偏移都不能替代累计位置；并发调用若缺消费次序，不能凭开始或返回先后补序。两流间没有共同偏移，接收或保存顺序不能补写序与 CPU 时间。

**返回值的证据上限 [R14、R15、R16、R17、R19、R20]。** 上游 `raw_syscalls` 事件依配置与启用状态（`VERSION_OR_CONFIG_DEPENDENT`）；经 tracefs 访问控制或输出文件须授权，默认根目录模式 0700（默认无委派的普通非属主访问 `REQUIRES_PRIVILEGE`，属主和模式可配置）。入口专有字段是调用号、六个参数槽；缓冲地址不是内容。退出专有字段是调用号和内核返回值；即使正确配对也只多一个执行结果。arm64 走退出事件分支时，`syscall_trace_exit` 在 `do_el0_svc` 内，之后 `exit_to_user_mode` 仍可处理信号。故即使内核已有正量，也不证同一读者已越过返回点，更不证其不可替换的实收原件。环缓冲还可能覆盖或丢事件；覆盖计数可说明丢失量，不能指明缺的是哪次读；无记录不等于没有读。仅靠这些事件核实每次实返、字节和连续顺序为 `NOT_SUPPORTED`。

**还缺哪些区分事实？** 按 [004 的实收界线](<../ZA-P0-PR4B-CPU-06-DESIGN-004/RAW-STREAM-PRESERVATION-DESIGN.md#L25-L33>)，同一调用的请求、内核复制和移出量、读者真正拿到的返回量与有效字节、这些原件何时在读者之外可回读，是四个问题。只有请求不能说成功；只有数值不能指定字节；只有事后的读者自报，不能排除错配、漏报、复用或改写。即使前两步都有独立旁证，读者在返回前失效与返回后失效仍须由交付边界的证据区分。缺这条边，不能把一次执行结果计作受保护的实际接收。

## 3　第二读者、复制与搬移不是同一种操作

|接口及文献适用范围|实际作用、权限与失效|为何不能独立核实原读者（均 `NOT_SUPPORTED`）|
|---|---|---|
|第二个 `read`，含 `dup` 后读取 [R01、R05、R12]|有效可读端从同一队列消费。若队列为 `AB`，旁路读者取 `A`，此时只给 W 留下 `B`；也可能反过来，或阻塞、暂不可读。|没有各自游标。仅多持读端也可能推迟写者的 `SIGPIPE/EPIPE`，多持写端可能推迟 EOF。|
|`tee(2)`，Linux 2.6.17 起 [R07、R09]|源管可读、不同目的管可写。只复制至多请求量，不消费源；实际可共享页引用。目的管满可阻塞或 `EAGAIN`，无读者可触发 `SIGPIPE/EPIPE`。|`link_pipe` 从源管当下首个待读槽（`tail`）起，对源只推进局部遍历位置。W 未读时两次可复制同一前缀；W 先读则前缀已失。没有历史重放、持续订阅或 W 接收回执；副管也非持久副本。|
|`splice(2)`，Linux 2.6.17 起，双管自 2.6.31 [R08、R09]|可读源、可写目的，至少一端是管，管端偏移参数须为空。可短传、阻塞、`EAGAIN`，不支持的目的可 `EINVAL`。|以原管为源会移走数据；整槽传输推进源 `tail`，部分则改源偏移与余量。免用户态拷贝不等于不消费。反向写入更不是读回。|
|`vmsplice(2)`，Linux 2.6.17 起 [R09、R10]|写端方向把用户页映入管；读端方向复制到用户向量，可能 `EAGAIN` 或 `EBADF`。|读方向经 `vmsplice_to_user` 到 `splice_from_pipe_feed`，按成功量扣减源长度。只查 `read` 调用也不足以排除其他消费。|

**零返回要看接口。** [R07、R08] 的无输入说明不能移植成 W 的 EOF；[R09] 中零长度 `splice`、合法标志下零长度 `tee` 均可直接返 0。即便副管有完整 `ABC`，W 在读取前退出与读完尚未保全即退出仍可留下同样副本。

还要区分**复制成功的时点**和**原读者进度**。[R09] 中源可读与目的有空间分开检查，实际链接时再看两个队列；此前的就绪不锁定某个前缀。若只知道两次各复制一个 `A`，可能是同一个字节被引用两次，也可能是 W 已取走第一个、第二个同值字节成为队首。既不能按内容去重，也不能把复制量相加当作实读偏移。把原流改接到用户态分流者则改变了谁在消费，不再是对冻结读取的旁证。

## 4　何时能封口，何时只能说尾段不明

**普通匿名管 [R01、R02、R05、R06、R11]。** 对每路分别区分：有写者但暂空，阻塞读可等，非阻塞读报 `EAGAIN`；最后有效写引用已尽但仍有积压，读仍可返正量；积压排尽且无写者，正长度读实返 0 才是本路读者见到 EOF。零请求也可返 0。子进程退出不排除继承写端；另一个线程关闭 fd 后，阻塞 I/O 仍可能持引用并成功完成。FIFO 还可再次有写者，不能把一段无写者直接外推到永久封口。

`poll` 需有效受监视端，超时或 `POLLNVAL` 均非 EOF。`POLLIN` 与 `POLLHUP` 可同现：手册 FIFO 例在两次同时出现这两个标志后分别读到 10 和 6 字节；最后仅 HUP 即关闭，并没有见证一次读返 0。`FIONREAD` 在任一有效端只数当时未读量，0 既可能暂空也可能已排尽。靠两者单独判读者 EOF 或完整空流均 `NOT_SUPPORTED`。证明空流还须证明全程无损、无成功提交、两账零长且空串摘要一致。

**包模式例外 [R04、R05]。** `pipe2(O_DIRECT)` 从 Linux 3.4 支持 packet，4.5 起可经 `fcntl` 改标志，旧内核可能 `EINVAL`；实际模式为 `VERSION_OR_CONFIG_DEPENDENT`，本案没有逐时标志证据。手册规定超过 `PIPE_BUF` 的写会拆包；v6.12 新槽可带 `PIPE_BUF_FLAG_PACKET`，读后该包余长清零。一包 `ABC` 用 2 字节接收仅得 `AB`，`C` 被丢弃，不在下次读中；普通流则仍可读 `C`。此时即使随后实见 EOF，也不能以读总量重建写位置。包尾丢弃不是仍在队内的尾段，不能据此假定冻结管道启用了该模式。

**异常关闭 [R05、R11]。** `pipe_release` 递减相应端计数；不是一关读 fd 就销毁。最后文件引用消失时 `put_pipe_info` 才进入 `free_pipe_info` 释放残留缓冲，不提供尾段档案。设已证提交 `ABC`，独立保全只到 `AB`：[相同前缀反例](<../ZA-P0-PR4B-CPU-06-DESIGN-004/FAILURE-MODE-AND-COUNTEREXAMPLE-MATRIX.md#L69-L74>)既容许 `C` 从未读出，也容许 `C` 已实返却未保存。只有连续证据排除了其他消费、丢弃、在途和后续读取，且确认终止点，才能判尾段确已提交未读；仅有关闭、读者死亡或最后存量，实收为 `UNKNOWN`，不能补 EOF。

## 5　回到冻结输出

[场景集合](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L30-L34>)和[通信分支](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L224-L262>)表明 `dispose-error` 不走权限或 CLI 预读。W 初次 `communicate` 设置 90 秒超时；若超时则请求组信号，再通信未另限时。[R18] 仅为版本参照：默认二进制，两路在内存聚合，正常返回前读至 EOF 并等待；超时续调不应把已有前缀再加一遍。该接口给合法持管调用者的是两串结果，不给第三方逐次记录。W 先死或内存不足时不能假定已返回。

[落盘与评估](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L256-L287>)先按字节替换，再存副本，另记两种摘要，随后文本分行。[历史另一次](</sdcard/zichuan2/evidence/attempt01/dispose-error/command.json#L36-L46>) stdout 替换一次、摘要不同；stderr 零替换且摘要相同。长度相同可为不同内容；摘要不是原文；即使原文和摘要相同，一次读 `ABC` 与分读 `A`、`BC`，中间还可有未留痕错误，文件均不能区分。靠这些派生物还原实读过程为 `NOT_SUPPORTED`，与 [003 的实物界线](<../ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001/RAW-PIPE-CAPTURE-FEASIBILITY.md#L32-L47>)一致。

旧 EXEC-001 [事件数 0、W 为 −9](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L66-L77>)，[外层空日志和内层缺件](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/provenance/README.md#L14-L16>)及[另存处置记录](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/README.zh.md#L3-L9>)均不能确定内层两路读者实收、EOF 或尾段。不能以历史记录补当前验证。

## 外部文献

访问日期统一为 2027-01-02 UTC。手册日期取正文页脚；源码行号只对应所列 tag。

|编号|正式标题及链接|版次或 tag|相关章节、函数与用途|
|---|---|---|---|
| R01 | [pipe(7) - Linux manual page](https://man7.org/linux/man-pages/man7/pipe.7.html) | Linux man-pages 6.20 2026-07-10 | DESCRIPTION：字节流、无 seek、关闭语义、FIONREAD 与 PIPE_BUF |
| R02 | [read(2) - Linux manual page](https://man7.org/linux/man-pages/man2/read.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、RETURN VALUE、ERRORS：零请求、短读与错误 |
| R03 | [readv(2) - Linux manual page](https://man7.org/linux/man-pages/man2/readv.2.html) | Linux man-pages 6.20 2026-02-22 | DESCRIPTION、RETURN VALUE：向量填充次序、成功量 |
| R04 | [pipe(2) - Linux manual page](https://man7.org/linux/man-pages/man2/pipe.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION：pipe2、O_DIRECT、包尾丢弃及版本 |
| R05 | [Linux — fs/pipe.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/pipe.c) | Linux v6.12 | pipe_read 250–359；is_packetized 411–414、pipe_write 521–545；pipe_ioctl、pipe_poll、put_pipe_info、pipe_release 615–744；free_pipe_info 839–862：消费、包标记、就绪与释放 |
| R06 | [poll(2) - Linux manual page](https://man7.org/linux/man-pages/man2/poll.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、EXAMPLES：POLLIN 与 POLLHUP 同现 |
| R07 | [tee(2) - Linux manual page](https://man7.org/linux/man-pages/man2/tee.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、RETURN VALUE、ERRORS、NOTES：复制量和引用 |
| R08 | [splice(2) - Linux manual page](https://man7.org/linux/man-pages/man2/splice.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、ERRORS、HISTORY：移动、管端限制和版本 |
| R09 | [Linux — fs/splice.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/splice.c) | Linux v6.12 | splice_from_pipe_feed 445–487、__splice_from_pipe 601–615、vmsplice_to_user 1506–1529；入口 1598–1653；ipipe_prep、opipe_prep、splice_pipe_to_pipe、link_pipe、do_tee 1665–2025：消费与复制分界 |
| R10 | [vmsplice(2) - Linux manual page](https://man7.org/linux/man-pages/man2/vmsplice.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、NOTES：管到用户的复制 |
| R11 | [close(2) - Linux manual page](https://man7.org/linux/man-pages/man2/close.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION、CAVEATS：fd 复用及阻塞 I/O 引用 |
| R12 | [dup(2) - Linux manual page](https://man7.org/linux/man-pages/man2/dup.2.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION：共享打开文件描述，不复制队列 |
| R13 | [proc_pid_fd(5) - Linux manual page](https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html) | Linux man-pages 6.20 2026-02-08 | DESCRIPTION：管道标识及访问检查 |
| R14 | [Linux — include/trace/events/syscalls.h](https://raw.githubusercontent.com/torvalds/linux/v6.12/include/trace/events/syscalls.h) | Linux v6.12 | sys_enter、sys_exit 16–68：配置与原始字段 |
| R15 | [Linux — arch/arm64/kernel/entry-common.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/arch/arm64/kernel/entry-common.c) | Linux v6.12 | el0_svc 706–714、exit_to_user_mode、do_notify_resume 130–181：返回前信号处理 |
| R16 | [Linux — arch/arm64/kernel/syscall.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/arch/arm64/kernel/syscall.c) | Linux v6.12 | do_el0_svc、el0_svc_common 122–152：退出分支 |
| R17 | [Linux — arch/arm64/kernel/ptrace.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/arch/arm64/kernel/ptrace.c) | Linux v6.12 | syscall_trace_exit 2300–2313：条件事件与返回值 |
| R18 | [subprocess — Subprocess management](https://raw.githubusercontent.com/python/cpython/v3.12.15/Doc/library/subprocess.rst) | CPython v3.12.15 | Popen 662–666、Popen.communicate 820–856：默认二进制、EOF、超时、内存缓冲 |
| R19 | [ftrace - Function Tracer](https://raw.githubusercontent.com/torvalds/linux/v6.12/Documentation/trace/ftrace.rst) | Linux v6.12 | The File System 46–53、per_cpu/cpu0/stats 763–793：控制权及丢失计数 |
| R20 | [Linux — fs/tracefs/inode.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/tracefs/inode.c) | Linux v6.12 | TRACEFS_DEFAULT_MODE 26、tracefs_apply_options 333–356、tracefs_init_fs_context 509–522：默认权限与选项 |
