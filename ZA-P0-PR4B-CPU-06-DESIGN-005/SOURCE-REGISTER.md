# 来源登记｜DESIGN-005

`ZA-P0-PR4B-CPU-06-DESIGN-005` · 知川助手 · 编码 AI B · 原件及文献查阅日均为 **2027-01-02 UTC**。

## 读法与材料等级

- **先查判定所指的对象。** [矩阵](<CAPABILITY-MATRIX.md>)按待证事实给出状态。P 为平台，W 为写侧，K 为观察接口，R 为读侧，A 为等待，C 为时钟与生灭，D 为持久化，V 为跨版本复核。编号是引文，不是独立证人的数量。
- 外部登记共 **179 个引用编号、138 个不同表内 URL**。相同原文可在不同问题下重复列出，保留各自章节；不是 179 份互相独立的证明。每行沿用上面的统一访问日。网络资料使用正文而非搜索摘要。手册的 6.20 是 man-pages 版次，不是内核版本；日期取所读条目页脚。链接随项目更新时以记录版次为限。
- 正式规范说明它承诺的语义；上游固定标签和 AOSP 固定提交只解释该实现。构建选项、输出字段、默认模式并不等于当前挂载、策略或受信交付。Gitiles 的纯文本响应与表中可读链接为同一对象。长页有截断时只采用实际返回且足以核对的段落（含 P14、P17、W23、W25、W27、K02、K09、K14、K17、R19、C24），不以缺页作否定证据。
- 本机旧档仅证明该档的内容及归属。历史模板、同版代码、单次旧观察、事后保全与当前实际授权严格分列。未保全旧解释器实物；CPython v3.12.15 是对照版本。无当前目标实验或探测结果。

## 仓库与历史实物

仓库 [giangnam728828-rgb/zichuan-assistant](https://github.com/giangnam728828-rgb/zichuan-assistant)。PR 及 ref 由 GitHub 连接器只读查询；结果不是平台运行证据。下列固定提交用于标识资料，不是授权切换分支。历史绝对链接依赖原工作区，相对旧档链接依赖同级目录；未把旧现场复制进交付。

|代号|原件与版本|取证位置、用途和局限|
|---|---|---|
|B01|[PR #4](https://github.com/giangnam728828-rgb/zichuan-assistant/pull/4) / [PR #5](https://github.com/giangnam728828-rgb/zichuan-assistant/pull/5)，均 OPEN、Draft、未合并。|#4 `cc8ffdb4590871360a15ef2fcd072ff8103840cc` → `2e7f4fe807c172395c43503135e7789500e84e48`；#5 的比较 Base 仍为 `f567728ac489115953ed7f110d2c3c39caaea68f`，Head `797964772d3dd0628dd99c409a7743ccefe50eb3`。冻结，不自行对齐。|
|B02|[旧基线](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/baseline.json#L12-L85>)、[交接 §26.4–5](</sdcard/zichuan2/ZA-MASTER-001_PR4B_交接手册.md#L891-L913>)。|旧证据 ref `d6c066e111d170361df1a537fc8a4107e58df1a3`。本次重查原四 ref、003 两条及 004 一条交付 ref、固定树父，另核本地副本与两份已存完整差异。不是旧诊断许可的延续。|
|B03|[DESIGN-003 固定正文](https://github.com/giangnam728828-rgb/zichuan-assistant/tree/70b919feb62a41084e0eee7517e090a39d2ba446/ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001) `70b919feb62a41084e0eee7517e090a39d2ba446`。|[结论与证据定义](<../ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001/BOUNDARY-CONCLUSION.md#L1-L19>)；双流、等待和时钟稿见各专题内链。只含 ZIP 的 `d2edb8c77c0604d6fefee0e94582a2257a84eb29` 不是本文使用的文本树。|
|B04|[DESIGN-004 固定目录](https://github.com/giangnam728828-rgb/zichuan-assistant/tree/634a3d3e8f1d5a7f41b817bc19afa8075c7006e8/ZA-P0-PR4B-CPU-06-DESIGN-004) `634a3d3e8f1d5a7f41b817bc19afa8075c7006e8`，父为 003 正文。|[主管入口 §2](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/634a3d3e8f1d5a7f41b817bc19afa8075c7006e8/ZA-P0-PR4B-CPU-06-DESIGN-004/FINAL-RECOMMENDATION.md#L30-L51)、[双流](<../ZA-P0-PR4B-CPU-06-DESIGN-004/RAW-STREAM-PRESERVATION-DESIGN.md#L19-L40>)、[实收](<../ZA-P0-PR4B-CPU-06-DESIGN-004/WAIT-REAP-EVIDENCE-DESIGN.md#L23-L45>)、[时钟与生灭](<../ZA-P0-PR4B-CPU-06-DESIGN-004/CLOCK-AND-LIFECYCLE-DESIGN.md#L24-L47>)。004 子树 `1fb35dc88b748066c12ea9aa42e7cac6ea0fcbbe`；003 六件、004 八件逐一比对 Git 对象标识。是要求，不是平台承诺。|
|B05|本地测试父提交 `678c626bc4c67cf68b214b00606b6ae424161979`；[历史来源说明](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/README.zh.md#L12-L16>)。|[管道与通信](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L198-L279>)、[TRACE](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L48-L54>)、[退出写出](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L111-L118>)三件 Git blob 对上该父对象；不是诊断子提交 `7076083a2bf466e960203fe1340ad758182c3233` 的变体。|
|B06|旧 T1 自检 2027-01-01，[宿主记录](<../ZA-P0-PR4B-CPU-06/RAW/host.json#L2-L35>)、[分组压缩](<../ZA-P0-PR4B-CPU-06/TOOLS/preflight.py#L38-L44>)、[版本与角色](<../ZA-P0-PR4B-CPU-06/ENVIRONMENT/environment.json#L12-L23>)。|PID 26953，不是目标。[旧全局与直子门禁](<../ZA-P0-PR4B-CPU-06-EXEC-001/T1-REVIEW/revised-gate.json#L4-L39>)的普通子对象也不同。另案 [身份反例](</sdcard/zichuan2/evidence/preflight/identity.log#L2-L16>)不能赋权给本案。|
|B07|EXEC-001（2027-01-01），[外层采样与 W 返回](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L55-L104>)、[包装调用](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L26-L53>)。|[原结果](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L66-L99>)与[角色误标帧](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/host-samples.jsonl#L2359-L2363>)：外层返回非 N；无独立终态交付。见 [旧文件索引](<../ZA-P0-PR4B-CPU-06-EXEC-001/SHA256SUMS#L15-L22>)。|
|B08|[HANDOFF-09 补充说明](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/README.zh.md#L3-L24>)、[时距条件](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/link.json#L3-L20>)。|独立另存 7,460 行，不改 EXEC-001 旧判；无同钟锚。另次 [替换摘要样本](</sdcard/zichuan2/evidence/attempt01/dispose-error/command.json#L36-L46>)仅作派生物反例。|

各专题内另外就近给出本机原件的精确行号。下列登记只列所用外部文献，分组保留原正文编号。

## P · [T1 平台与安全策略](<PLATFORM-BASELINE.md>)

|编号|标题与原文|版本|相关章节、函数或行号|
|---|---|---|---|
| P01 | [namespaces(7) - Linux manual page](https://man7.org/linux/man-pages/man7/namespaces.7.html) | Linux man-pages 6.20，2026-02-08 | /proc/pid/ns：链接版本、设备号和 inode、读权限 |
| P02 | [pid_namespaces(7) - Linux manual page](https://man7.org/linux/man-pages/man7/pid_namespaces.7.html) | Linux man-pages 6.20，2026-05-13 | Nesting PID namespaces 与 /proc：可见性和编号 |
| P03 | [proc_pid_status(5) - Linux manual page](https://man7.org/linux/man-pages/man5/proc_pid_status.5.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION：身份、NStgid/NSpid、能力与过滤字段 |
| P04 | [mount_namespaces(7) - Linux manual page](https://man7.org/linux/man-pages/man7/mount_namespaces.7.html) | Linux man-pages 6.20，2026-10-10 | DESCRIPTION：挂载视图与 mountinfo |
| P05 | [chroot(2) - Linux manual page](https://man7.org/linux/man-pages/man2/chroot.2.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION：路径解析和 CAP_SYS_CHROOT |
| P06 | [user_namespaces(7) - Linux manual page](https://man7.org/linux/man-pages/man7/user_namespaces.7.html) | Linux man-pages 6.20，2026-02-08 | Capabilities、User and group ID mappings：能力作用域及映射视角 |
| P07 | [time_namespaces(7) - Linux manual page](https://man7.org/linux/man-pages/man7/time_namespaces.7.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION、timens_offsets、NOTES：虚拟化范围和偏移 |
| P08 | [Linux — fs/proc/namespaces.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/proc/namespaces.c) | Linux v6.12 | ns_entries、proc_ns_readlink：配置开关和访问检查 |
| P09 | [Linux — fs/proc/array.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/proc/array.c) | Linux v6.12 | task_state、do_task_stat：ID 映射、凭据和 starttime |
| P10 | [Linux — include/linux/time_namespace.h](https://raw.githubusercontent.com/torvalds/linux/v6.12/include/linux/time_namespace.h) | Linux v6.12 | timens_add_boottime_ns：current 的 boottime 偏移 |
| P11 | [Linux — kernel/time/namespace.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/kernel/time/namespace.c) | Linux v6.12 | proc_timens_show_offsets、timens_for_children_get：偏移所属对象 |
| P12 | [cgroups(7) - Linux manual page](https://man7.org/linux/man-pages/man7/cgroups.7.html) | Linux man-pages 6.20，2026-09-09 | CGROUPS VERSION 1/2、/proc files：并存及成员记录格式 |
| P13 | [cgroup_namespaces(7) - Linux manual page](https://man7.org/linux/man-pages/man7/cgroup_namespaces.7.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION：层级相对路径 |
| P14 | [Control Group v2](https://raw.githubusercontent.com/torvalds/linux/v6.12/Documentation/admin-guide/cgroup-v2.rst) | Linux v6.12 | Mounting、cgroup.controllers、cpu.stat、cpu.max、cpuset.cpus.effective：挂载和可用性 |
| P15 | [CFS Bandwidth Control](https://raw.githubusercontent.com/torvalds/linux/v6.12/Documentation/scheduler/sched-bwc.rst) | Linux v6.12 | Management、Statistics、Hierarchical considerations：v1 的配额和组节流 |
| P16 | [Linux — fs/proc/base.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/proc/base.c) | Linux v6.12 | has_pid_permissions、proc_pid_permission、proc_fd_access_allowed、proc_pid_schedstat、timens_offsets_show：可见性和字段 |
| P17 | [ptrace(2) - Linux manual page](https://man7.org/linux/man-pages/man2/ptrace.2.html) | Linux man-pages 6.20，2026-06-05 | Ptrace access mode checking、ptrace_scope：凭据、dumpable、LSM 和 Yama |
| P18 | [Linux Security Module Usage](https://raw.githubusercontent.com/torvalds/linux/v6.12/Documentation/admin-guide/LSM/index.rst) | Linux v6.12 | LSM 与 MAC：模块配置、活动列表和进程属性 |
| P19 | [Linux — fs/read_write.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/read_write.c) | Linux v6.12 | vfs_read、vfs_write、rw_verify_area：文件安全检查 |
| P20 | [Linux — fs/pipe.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/pipe.c) | Linux v6.12 | pipe_is_unprivileged_user、alloc_pipe_info、create_pipe_files：按用户页额与创建失败 |
| P21 | [Linux — kernel/exit.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/kernel/exit.c) | Linux v6.12 | is_effectively_child、do_wait_pid、eligible_child、__do_wait：等待资格与 ECHILD |
| P22 | [seccomp(2) - Linux manual page](https://man7.org/linux/man-pages/man2/seccomp.2.html) | Linux man-pages 6.20，2026-06-05 | SECCOMP_SET_MODE_FILTER 与返回动作：作用对象、继承和拦截 |
| P23 | [vDSO(7) - Linux manual page](https://man7.org/linux/man-pages/man7/vdso.7.html) | Linux man-pages 6.20，2025-12-25 | strace(1), seccomp(2), and the vDSO、aarch64 functions：时钟接口可见性 |
| P24 | [Linux — fs/proc/fd.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/proc/fd.c) | Linux v6.12 | proc_fdinfo_permission：描述符信息访问检查 |
| P25 | [Scheduler Statistics](https://raw.githubusercontent.com/torvalds/linux/v6.12/Documentation/scheduler/sched-stats.rst) | Linux v6.12 | /proc/pid/schedstat：运行时间、排队时间和时间片计数 |

## W · [T2 写入及管端状态](<PIPE-WRITE-WITNESS-CAPABILITY.md>)

|编号|标题与原文|版本|相关章节、函数或行号|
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

## K · [T2 内核事件和观察边界](<PIPE-WRITE-WITNESS-CAPABILITY.md>)

|编号|标题与原文|版本|相关章节、函数或行号|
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

## R · [T3 原始读回](<PIPE-READ-WITNESS-CAPABILITY.md>)

|编号|标题与原文|版本|相关章节、函数或行号|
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

## A · [T4 等待和消费](<WAIT-REAP-WITNESS-CAPABILITY.md>)

|编号|标题与原文|版本|相关章节、函数或行号|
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

## C · [T5 时钟、身份和生灭](<CLOCK-LIFECYCLE-PERSISTENCE-CAPABILITY.md>)

|编号|标题与原文|版本|相关章节、函数或行号|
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

## D · [T5 持久化与故障](<CLOCK-LIFECYCLE-PERSISTENCE-CAPABILITY.md>)

|编号|标题与原文|版本|相关章节、函数或行号|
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

## 版本交叉核查（V）

核读日期 2027-01-02 UTC。下列是另外核对过的具体版本，不是候选设备配置。仓库源文件以项目、路径为标题。Linux stable 的 v6.12.23 采用维护者发布的 Git 标签；Android 采用 [AOSP kernel/common 分支元数据](https://android.googlesource.com/kernel/common/+/refs/heads/android16-6.12?format=JSON) 在查阅时指向的固定提交 `e7bfa0cef142bfc8d0d7da32134301e3d6f80098`，下表 V10–V13 均用该提交（正文以 Gitiles 同路径 `?format=TEXT` 读取）。

|编号|标题与原文|版本|相关章节、函数或行号|
|---|---|---|---|
| V01 | [Linux stable · Makefile](https://raw.githubusercontent.com/gregkh/linux/v6.12.23/Makefile) | Linux v6.12.23 | L1–6，VERSION/PATCHLEVEL/SUBLEVEL；只核数字版本 |
| V02 | [Linux stable · fs/pipe.c](https://raw.githubusercontent.com/gregkh/linux/v6.12.23/fs/pipe.c) | Linux v6.12.23 | pipe_read L251–399，pipe_write L428–613，pipe_ioctl / pipe_release；队列操作与末引用 |
| V03 | [Linux stable · kernel/exit.c](https://raw.githubusercontent.com/gregkh/linux/v6.12.23/kernel/exit.c) | Linux v6.12.23 | do_exit L901–960；wait_task_zombie L1143–1252；do_wait L1680–1694；waitid、kernel_wait4 L1784–1884，消费与复制 |
| V04 | [Linux stable · include/trace/events/syscalls.h](https://raw.githubusercontent.com/gregkh/linux/v6.12.23/include/trace/events/syscalls.h) | Linux v6.12.23 | CONFIG_HAVE_SYSCALL_TRACEPOINTS；raw_syscalls 的 sys_enter / sys_exit 参数槽与 ret |
| V05 | [Linux stable · fs/proc/array.c](https://raw.githubusercontent.com/gregkh/linux/v6.12.23/fs/proc/array.c) | Linux v6.12.23 | do_task_stat L484–491、528–531、585–587、660–663：检查、tick 输出及屏蔽 |
| V06 | [Linux stable · arch/arm64/kernel/entry-common.c](https://raw.githubusercontent.com/gregkh/linux/v6.12.23/arch/arm64/kernel/entry-common.c) | Linux v6.12.23 | el0_svc L706–714，exit_to_user_mode / do_notify_resume L130–181，离开内核前仍有待办 |
| V07 | [Linux stable · arch/arm64/kernel/ptrace.c](https://raw.githubusercontent.com/gregkh/linux/v6.12.23/arch/arm64/kernel/ptrace.c) | Linux v6.12.23 | syscall_trace_exit L2308–2318：条件上报与调用返回位置 |
| V08 | [Linux stable · arch/arm64/kernel/syscall.c](https://raw.githubusercontent.com/gregkh/linux/v6.12.23/arch/arm64/kernel/syscall.c) | Linux v6.12.23 | el0_svc_common / do_el0_svc L73–152：系统调用及退出分支 |
| V09 | [Linux stable · include/trace/events/sched.h](https://raw.githubusercontent.com/gregkh/linux/v6.12.23/include/trace/events/sched.h) | Linux v6.12.23 | sched_process_exit、wait、fork、exec、sched_prepare_exec，L305–453 |
| V10 | [AOSP kernel/common · Makefile](https://android.googlesource.com/kernel/common/+/e7bfa0cef142bfc8d0d7da32134301e3d6f80098/Makefile) | ACK android16-6.12，见本节固定提交 | L1–6，6.12.122，非旧设备 6.12.23 |
| V11 | [AOSP kernel/common · arch/arm64/configs/gki_defconfig](https://android.googlesource.com/kernel/common/+/e7bfa0cef142bfc8d0d7da32134301e3d6f80098/arch/arm64/configs/gki_defconfig) | ACK 同提交，arm64 | L1–10、31–44、797–804：默认配置 BPF_SYSCALL、CGROUPS、SECURITY_SELINUX；不证启用或放行 |
| V12 | [AOSP kernel/common · include/trace/events/syscalls.h](https://android.googlesource.com/kernel/common/+/e7bfa0cef142bfc8d0d7da32134301e3d6f80098/include/trace/events/syscalls.h) | ACK 同提交 | sys_enter / sys_exit 专属字段，无管道原文 |
| V13 | [AOSP kernel/common · kernel/exit.c](https://android.googlesource.com/kernel/common/+/e7bfa0cef142bfc8d0d7da32134301e3d6f80098/kernel/exit.c) | ACK 同提交 | do_exit L952–974，wait_task_zombie L1185、1266，do_wait L1700，kernel_wait4 L1869–1870 |
| V14 | [kcmp(2) - Linux manual page](https://man7.org/linux/man-pages/man2/kcmp.2.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION、HISTORY、ERRORS；KCMP_FILE、权限与构建条件 |
| V15 | [Linux · init/Kconfig](https://raw.githubusercontent.com/torvalds/linux/v6.12/init/Kconfig) | Linux v6.12 | CHECKPOINT_RESTORE、KCMP，L1325、1760–1765 |
| V16 | [subprocess — Subprocess management](https://raw.githubusercontent.com/python/cpython/v3.12.15/Doc/library/subprocess.rst) | CPython v3.12.15 | Popen.communicate L820–850、Popen.returncode L942–952；高层语义 |
| V17 | [CPython · Lib/subprocess.py](https://raw.githubusercontent.com/python/cpython/v3.12.15/Lib/subprocess.py) | CPython v3.12.15 | POSIX 分支 _handle_exitstatus、_try_wait、_wait L1961–2057；_communicate L2134–2147；合并与异常路径 |
| V18 | [wait(2) — wait, waitpid, waitid](https://man7.org/linux/man-pages/man2/wait.2.html) | Linux man-pages 6.20，2026-06-05 | DESCRIPTION、RETURN VALUE、ERRORS、NOTES；WNOHANG、WNOWAIT、线程组、自动回收 |
| V19 | [wait4(2) — wait3, wait4](https://man7.org/linux/man-pages/man2/wait4.2.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION、RETURN VALUE；rusage 与 waitpid 的差别 |
| V20 | [PR_SET_CHILD_SUBREAPER(2const)](https://man7.org/linux/man-pages/man2/PR_SET_CHILD_SUBREAPER.2const.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION、HISTORY；孤儿归属与 exec |
| V21 | [Linux · kernel/sys.c](https://raw.githubusercontent.com/torvalds/linux/v6.12/kernel/sys.c) | Linux v6.12 | prctl 的 PR_SET_CHILD_SUBREAPER 分支 L2608–2614，不附加专用 capability 检查 |
| V22 | [signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html) | Linux man-pages 6.20，2026-02-08 | Standard signals：SIGCHLD 与标准信号不排队 |
| V23 | [sigaction(2)](https://man7.org/linux/man-pages/man2/sigaction.2.html) | Linux man-pages 6.20，2026-02-08 | DESCRIPTION：SA_NOCLDWAIT 下信号与僵尸分离 |
