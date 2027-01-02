# T4｜谁实际取得了哪一代子进程的终止状态？

`ZA-P0-PR4B-CPU-06-DESIGN-005` · 2027-01-02 UTC · 只读文献及封存材料

**有理由相信目标已被回收，仍可能没有任何证据证明等待者收到了状态。** [003 的问题](<../ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001/WAIT-STATUS-FEASIBILITY.md#L5-L14>)和[004 的实收要求](<../ZA-P0-PR4B-CPU-06-DESIGN-004/WAIT-REAP-EVIDENCE-DESIGN.md#L23-L45>)都针对同一代目标、同一个合法等待线程、同一次实际返回，而非“某处出现过相同数值”。下列局部接口按上游 Linux v6.12 与 man-pages 6.20 解释；各项当前授权、配置及同代实证均缺，完整独立见证为 `UNKNOWN`。

## 一、五个命题，不能相互替代

|命题|能支持的事实|仍可能发生的反例|
|---|---|---|
|① 目标进程已经终止|对应进程整体结束，不只是一个线程退出。|子进程已成僵尸，父方尚未等待。单个任务退出事件更早，甚至不保证整组结束。A01、A07–A08。|
|② 等待接口收到通知|某次等待发生符合条件的唤醒，至多说明应重新检查；向进程发信号、pidfd 就绪还不能单独证明该唤醒。|另一个线程先取走报告。反过来，已可等待的子进程可在首次检查就命中，不必先睡眠再被唤醒。A01、A07。|
|③ 等待接口成功返回|用户调用实际返回，按该接口的规则检查返回值、选项和输出。|`waitid` 非阻塞无报告也返 0；`waitpid` 可报告停止、继续，或成功返回终止子 PID 却因空状态指针未交出状态字。A01–A02、A07。|
|④ 唯一等待者实际取得同代目标终止状态|需绑定合法关系、唯一等待线程、目标代次和本次有效终态输出；只见线程组或返回码不够。|唯一等待者可经 `waitid` 带 `WNOWAIT` 得到真实终态分类与值，而该调用并未消费。即使实收，返回后也可能来不及独立保全。A01、A07。|
|⑤ 等待状态已被消费|普通非窥视终态路径中，某次等待取得排他的清除资格，报告不能原样再取。|消费后向用户区复制失败，等待调用报错；另有自动清除路径，连是哪位等待者消费都不能由路径消失推出。A01、A07、A10。|

④说的是能证明收到**该接口实际给的输出**，不表示已满足 004 对消费和原始状态字的附加要求。⑤也不是文件已独立落盘。表中是文献推论，未执行任何等待或复现。

## 二、接口分界与失败路径

**普通父子等待：`SUPPORTED_BUT_NOT_VERIFIED`（A01–A02、A07）。** 对普通可等待子进程，资格来自实际子关系、线程组及选择条件，非任意可见 PID 或普遍的 root 权限。调用还受策略约束，输出区须有效可写。`waitpid` 的正选择值指定子 PID，0 选择调用者当前进程组，−1 为任一子代，小于 −1 指定进程组。广选即便成功也可能等到另一个孩子。库函数名不保证同名 syscall；有架构经 `wait4` 提供 `waitpid` 语义。

|接口与版本|如何读一次报告|不能推出什么|
|---|---|---|
|`waitpid`，Linux v6.12 所述语义|正常报告返回子 PID。仅在状态输出有效时，`WIFEXITED` 成立才读 `WEXITSTATUS`（低 8 位）；`WIFSIGNALED` 成立才读 `WTERMSIG`，可用时另看 `WCOREDUMP`。|`WUNTRACED`、`WCONTINUED` 等可报告非终态。`WNOHANG` 返 0 是这次没有报告，不是退出 0，也不是仍活证明。|
|`wait4`，BSD 扩展，Linux v6.12|同选择与返回语义，另可把子代资源用量写入非空 `rusage` 区；`wait3` 对应任一子代的版本。|资源统计不是状态字或父方回执，也不能给出关停阶段逐线程 CPU 时间序列。|
|`waitid`，Linux 2.6.9 起|`P_PID`、`P_PGID`、`P_ALL` 或 `P_PIDFD` 选对象。`WEXITED` 选终态。成功返 0；核本次有效 `siginfo_t` 的非零、匹配的 `si_pid`，按 `CLD_EXITED`、`CLD_KILLED`、`CLD_DUMPED` 解 `si_status`。|`CLD_STOPPED`、`CLD_TRAPPED`、`CLD_CONTINUED` 不是退出。`WNOHANG` 无报告亦返 0；预清 `si_pid` 并核输出是手册的可移植区分，不能沿用旧缓冲。库接口四参，原始 Linux syscall 另有第五个资源用量指针。|

**`WNOWAIT` 是 waitid 选项。** 其报告保留可等待性，不为调用者预留下一次消费，别人仍可能先取。普通终态报告不用该标志可消费，但直接由 `waitid` 提供 `waitpid` 的原始 `int` 字节为 `NOT_SUPPORTED`。类别和值可以解释，不能倒造某次未发生的返回。不能用一次额外等待核实另一次。`EINTR`、`ECHILD`、`EAGAIN` 或其他错误要按真实调用及选项分辨；无有效成功输出时不解码旧值，更不能从错误直接反推未消费。

### 内核已消费，为什么调用还会失败？

上游 v6.12 的普通、未跟踪、可等待僵尸路径（A07；[同数字稳定版对照](<CAPABILITY-MATRIX.md>) V03）：

1. `wait_task_zombie` L1143–1174：`WNOWAIT` 分支不夺取消费权；另一路以原子比较交换争取 `EXIT_ZOMBIE → EXIT_DEAD`。跟踪改隶另有 `EXIT_TRACE`，不能把一条分支推广到所有退出。
2. L1231–1266：形成内核状态，`EXIT_DEAD` 路径可先 `release_task`。`kernel_wait4` L1851–1856 随后才向非空状态指针 `put_user`；L1877–1885 还可能另行复制资源统计。`waitid` L1783–1814 也有独立的资源及字段写回步骤。
3. **写回失败走错误返回，不是同时成功。** 状态写回失败可得 `EFAULT`；状态字已写出但后续资源复制失败，整次调用也可失败。只见内核清除或内存片段，不能签成成功返回。即便有正常内核出口事件，arm64 仍有回到用户态前的处理，见 [T3 §2](<PIPE-READ-WITNESS-CAPABILITY.md#L15-L23>) R14–R17。

这说明“唯一消费成功者”与“全程只有一名等待者”不同：内核竞争只有一个胜者，并不证明没有竞争。独立核实还缺同次请求与返回、线程及父属、接口和标志、PID 映射、ABI 和有效输出原件，以及谁在何时把它保全的证据。

## 三、通知、对象与父属

**等待唤醒与 SIGCHLD（A01、A03、A07、A10）。** `do_wait` L1680–1703 在加入等待队列及检查状态**前**发出 `sched_process_wait`；不是唤醒，更不是完成。`child_wait_callback`、`__wake_up_parent` L1563–1591 与后续状态检查是分开的。`SIGCHLD` 也可与停止、继续有关，标准信号在挂起时可合并；送达处理线程不是等待线程取得报告。默认处置虽写忽略，不等于显式 `SIG_IGN`。现代 Linux（2.6 起）显式忽略或 `SA_NOCLDWAIT` 可让终止子不成僵尸，最终无可等子时可得 `ECHILD`。Linux 设处理器并带 `SA_NOCLDWAIT` 时甚至仍可发 `SIGCHLD`。仅靠通知证明消费为 `NOT_SUPPORTED`。

**合法等待者（A01、A05、A07、A11）。** Linux 2.4 起同组线程默认可等彼此子代；`__WNOTHREAD` 限制该调用的范围，不约束其他调用者。轮询、库内等待及信号处理等路径是否另有消费，现机 `UNKNOWN`。v6.12 `find_new_reaper` L618–658 优先考虑原父线程组存活成员，再在相应 PID 域内寻找最近合格的存活祖先 subreaper，否则由相应 child reaper 承接。`PR_SET_CHILD_SUBREAPER` 自 3.4 起；属性不由 fork/clone 创建的子进程继承，跨 exec 保留。该设定分支本身无专门特权检查，不保证策略放行，也不在父方仍在时授予祖先通用等待权。改隶后实收只属于合法继任者，不回填原父。

**pidfd（A01、A04、A08）。** `pidfd_open` 自 5.3 起，须能看见且及时绑定正确对象；迟绑可取到复用后的 PID，或报 `ESRCH`、`EMFILE` 等。`P_PIDFD` 自 5.4 起只换选择器，不授等待权。`PIDFD_NONBLOCK` 自 5.10 起可导致未就绪时报 `EAGAIN`。`PIDFD_THREAD` 自 6.9 起按特定线程退出就绪，默认按整组；v6.12 `pidfd_poll` 查不到所绑任务时可同时报 IN 和 HUP。特性及策略 `VERSION_OR_CONFIG_DEPENDENT`。就绪不含谁等待、如何消费、原字或回执；该版 pidfd 不是可读出状态字的数据流。

**较新版本能多证明什么？** 仅作同一 Linux 机制的版本对照，不推定设备具备。上游 v6.12 的 `pidfd_ioctl`（A08，L117–213）没有下述查询分支。上游 v6.18 的 `PIDFD_GET_INFO` 在已有适当 pidfd 引用、退出信息已保存、PID 在调用者可见层级且接口获准等条件下，可按请求返回 `PIDFD_INFO_EXIT` 及 `exit_code`，对象已回收后也可能保留。须以返回掩码确认有效，不能把未填值当零退出。无保留信息、视图不符、结构不合或复制失败均会限制取证（A12–A14）。这是 `VERSION_OR_CONFIG_DEPENDENT` 的终态旁证，不是等待回执：`release_task` 中的 `pidfs_exit` 保存任务值，不记录哪位等待者后来成功收到了哪个输出。旧 Android 构建有无相应回移为 `UNKNOWN`。

## 四、`/proc/<pid>/stat` 与本案实物

**可见性 `VERSION_OR_CONFIG_DEPENDENT`（A06、A09；[T1](<PLATFORM-BASELINE.md>) P02、P16–P18）。** 字段 38 `exit_signal`（2.1.22 起）是终止时给父方的信号设置，不是致死信号或送达证明。字段 52 `exit_code`（3.5 起，`[PT]`）为 waitpid 形式的状态快照。`do_task_stat` L484–490、528–531、641、660–663：可按整组视图及标志改取组状态，`PTRACE_MODE_READ_FSCREDS` 加 `PTRACE_MODE_NOAUDIT` 检查不通过则字段 52 输出零。零可能是屏蔽、未终止或值为零，不能径判退出 0。还可能因 hidepid、命名空间或释放而根本读不到。仅靠字段或失读证明交付为 `NOT_SUPPORTED`。

[旧控制方](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L58-L104>)虽扫描 W 的后代，但 `child.poll()`、`child.returncode` 指向自己启动的 W。[旧结果](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L66-L78>)中 −9 和 `child_reaped=true` 不属于 N；[失读](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/host-samples.jsonl#L3606-L3617>)的是非主线程。内层[冻结驱动](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L250-L279>)的 `reaped` 又是路径不存在判定，不是原始等待返回。删去自报后，未见当前平台能独立核实唯一合法线程实收同代 N 状态并保全的原件，CPU-06 不具备本项放行依据。

## 外部来源（访问日期：2027-01-02 UTC）

|编号|标题及链接|版次或标签|相关章节、函数与用途|
|---|---|---|---|
| A01 | [wait(2) — wait, waitpid, waitid](https://man7.org/linux/man-pages/man2/wait.2.html) | Linux man-pages 6.20，2026-06-05 | DESCRIPTION、RETURN VALUE、ERRORS、NOTES、VERSIONS：选择、有效输出、同组、自动清除、库与内核 |
| A02 | [wait4(2) — wait3, wait4](https://man7.org/linux/man-pages/man2/wait4.2.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION、RETURN VALUE、STANDARDS：waitpid 等价与资源使用量 |
| A03 | [signal(7) — overview of signals](https://man7.org/linux/man-pages/man7/signal.7.html) | Linux man-pages 6.20，2026-02-08 | Standard signals：SIGCHLD、标准信号不排队 |
| A04 | [pidfd_open(2) — obtain a file descriptor that refers to a task](https://man7.org/linux/man-pages/man2/pidfd_open.2.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION、ERRORS、NOTES：绑定、EPOLLIN/HUP、PIDFD_THREAD、等待资格 |
| A05 | [PR_SET_CHILD_SUBREAPER(2const)](https://man7.org/linux/man-pages/man2/PR_SET_CHILD_SUBREAPER.2const.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION、HISTORY：最近子收割者、继承与 exec |
| A06 | [proc_pid_stat(5) — status information](https://man7.org/linux/man-pages/man5/proc_pid_stat.5.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION：字段 3、22、38、52；[PT] 权限屏蔽 |
| A07 | [Linux · kernel/exit.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/kernel/exit.c) | Linux v6.12 | find_new_reaper、do_exit、wait_task_zombie、child_wait_callback、do_wait、kernel_waitid、kernel_wait4 与调用出口 |
| A08 | [Linux · fs/pidfs.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/pidfs.c) | Linux v6.12 | pidfd_poll L95–114：线程组、对象已移除与同时返回多个就绪位 |
| A09 | [Linux · fs/proc/array.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/proc/array.c) | Linux v6.12 | do_task_stat L484–490、528–531、641、660–663：组状态、权限与输出 |
| A10 | [sigaction(2)](https://man7.org/linux/man-pages/man2/sigaction.2.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION：SA_NOCLDWAIT、SA_NOCLDSTOP、SIGCHLD 的 si_code |
| A11 | [Linux · kernel/sys.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/kernel/sys.c) | Linux v6.12 | prctl 的 PR_SET_CHILD_SUBREAPER 分支 L2608–2614：设定属性与传播 |
| A12 | [Linux · include/uapi/linux/pidfd.h](https://raw.githubusercontent.com/torvalds/linux/v6.18/include/uapi/linux/pidfd.h) | Linux v6.18 | PIDFD_INFO_EXIT、struct pidfd_info 的 mask 与 exit_code、PIDFD_GET_INFO（L24–30、55–95、110） |
| A13 | [Linux · fs/pidfs.c](https://raw.githubusercontent.com/torvalds/linux/v6.18/fs/pidfs.c) | Linux v6.18 | pidfd_info L296–352、pidfs_exit L605–649；PID 视图、已回收路径与保留条件 |
| A14 | [Linux · kernel/exit.c](https://raw.githubusercontent.com/torvalds/linux/v6.18/kernel/exit.c) | Linux v6.18 | release_task L247–285；pidfs_exit 调用和组长状态处理 |
