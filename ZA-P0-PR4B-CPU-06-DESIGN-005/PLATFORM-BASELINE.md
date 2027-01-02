# T1｜平台与内核能力基线

**能定位旧环境的局部视图，不能据此确认当前见证者的权限。** 旧预检、普通直子、正式运行和事后副本是四组不同的证据。尤其是同一 PID、同一起始 tick 的相邻两帧目标记录，前一条还是启动器，后一条才见 Node 命令。单看编号和角色会把两者合并。

范围：CPU-06 DESIGN-005，2027-01-02 UTC，仅审已有材料。文献列上游 Linux v6.12 的机制，版本下限另注；不把它当成历史厂商内核的同源源码或当前配置。下文按**机制与现机分列**：`SUPPORTED_BUT_NOT_VERIFIED` 只认文献语义，`VERSION_OR_CONFIG_DEPENDENT` 指另有配置条件，`REQUIRES_PRIVILEGE` 只指明确的受限操作，`NOT_SUPPORTED` 只否定点名的推断。**每项当前目标、观察者及相互关系均无同代实证，均为 `UNKNOWN`，没有 `SUPPORTED_AND_VERIFIED` 项。**

## 一、哪些事实属于谁

1. **宿主侧旧自检。** [2027-01-01 13:52 UTC 归档](<../ZA-P0-PR4B-CPU-06/RAW/host.json#L2-L31>)记 PID/TID 26953 可见 Ubuntu 24.04.5 LTS、Python 3.12.15、`aarch64`、`6.12.23-android16-5-g04551cdd79a7-abogki459932495-4k`。[生成逻辑](<../ZA-P0-PR4B-CPU-06/TOOLS/preflight.py#L65-L75>)分别取发行版 PRETTY_NAME、解释器、machine 和 release；“Android / Ubuntu PRoot”是固定说明。前者是用户空间及接口所报，后者只是环境描述。都不证 Android 发行版/API、内核配置、补丁集、启动实例或现机版本。[三条自检](<../ZA-P0-PR4B-CPU-06/RAW/preflight.jsonl#L1-L3>)显示 CLK_TCK=100、在线 CPU 0–7；归档另记单调钟标称分辨率 1 ns，不能换算成读时误差。六次全机读取的 user/system/ctxt 为零，自身线程运行计数却增长，[旧复核](<../ZA-P0-PR4B-CPU-06-EXEC-001/T1-REVIEW/revised-gate.json#L4-L18>)已排除全机口径。

2. **输入与实际执行分开。** [正式结果](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L78-L97>)的 manifest、TAR 摘要与[旧归档核验](<../ZA-P0-PR4B-CPU-06/ENVIRONMENT/runtime/README.zh.md#L7-L12>)、[补充指纹](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/frozen.json#L2-L6>)相符。[配置](<../ZA-P0-PR4B-CPU-06/ENVIRONMENT/runtime/result-verified.json#L56-L65>)与[清单及 ELF](<../ZA-P0-PR4B-CPU-06/ENVIRONMENT/runtime/result-verified.json#L104-L126>)支持 `arm64-v8a`、Ubuntu 24.04.5、DSH 0.2.2-rc.1、Node 24.22.1（ELF64 小端、eMachine 183）、PRoot 5.1.107.105 配置值；[旧 W](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L26-L48>)核版本并委托冻结驱动。它们不证明外层实际 PRoot 版本、运行中每个映像或 ABI。[同 TAR 构建清单](</sdcard/zichuan2/evidence/provenance/verified/build/manifest.json#L29-L55>)的[启动模板](</sdcard/zichuan2/evidence/provenance/verified/build/manifest.json#L302-L331>)列有空目录映射到 SELinux 文件系统路径；模板不是挂载实录，即便路径为空也不表示 SELinux 关闭。

3. **谁看见了谁。** [旧普通子进程](<../ZA-P0-PR4B-CPU-06-EXEC-001/PROCFS-PROBE/probe-result.json#L3-L45>)只是 25058 看 sleep 25059 的四帧，读到进程和线程 stat/status 及线程 schedstat；其直接亲缘、线程数和存活窗口不能替代正式多线程目标。[正式角色](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L2-L14>)则是旧采样兼控制方 C 23068 → W 23113 → 启动直子 26157。[外层](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/host-samples.jsonl#L1>)与[H2359–2361](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/host-samples.jsonl#L2359-L2361>)支持该视角下的父号；起点同为 27978443，但 chroot 参数已有 Node 路径，[角色筛选](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L63-L73>)提前命中。N 仅指成功进入 Node 后的阶段，命令快照不能精确确定 exec 时刻。[H3606](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/host-samples.jsonl#L3606>)组长可读，[H3617](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/host-samples.jsonl#L3617>)失读是非主 TID 26427；不能据此确认进程消失或安全拒绝。H 为宿主文件物理行而非帧序号。

4. **权限没有随输入冻结。** [另一预检](</sdcard/zichuan2/evidence/preflight/identity.log#L2-L16>)中相同 Node 文件指纹的 PID 20427 自报 UID/GID 0，[外层同期 status](</sdcard/zichuan2/evidence/preflight/identity.py#L15-L25>)却见非零 UID/GID、CapEff=0、NoNewPrivs=1。这是自报不能授信的反例，不把具体身份移给 EXEC。[权限模式定义](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L28-L34>)和[启动条件](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L210-L226>)表明 dispose-error 未走指定降权分支；不等于有特权。[旧筛选字段](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L5>)只保留状态、进程和线程组编号、父号、线程数及上下文切换次数，未保留 UID、能力、Seccomp 或命名空间编号。不能把筛选掉的字段当作零值。[旧身份布尔量](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L44-L50>)还把父号与自身比较，要求非组长起点与组长相等；前者不能发现改隶，后者会误伤稍后创建的线程。

5. **事后来源与拟议角色。** [HANDOFF-09](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/README.zh.md#L7-L24>)的 7,460 行有[路径及版本佐证](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/README.zh.md#L7-L16>)，无独立 PID、起始 tick 和同钟锚；栈中请求 1 不是 N 的实收，C 的 78 和 W 的 −9 也不是。[003](<../ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001/BOUNDARY-CONCLUSION.md#L3-L7>)限定当时边界；[004](<../ZA-P0-PR4B-CPU-06-DESIGN-004/FINAL-RECOMMENDATION.md#L22-L32>)中的监督接收方 S、准备方 W′、另列采样器和保全域 J 均系候选，R 是能力组合。旧 C 只接 W 外层；按[候选关系](</sdcard/zichuan2/ZA-MASTER-001_PR4B_交接手册.md#L873-L878>)，W′ 与 N 是同级直子而非原父子。旧 C 能枚举到部分 W 后代，不证能从 W′ 找到 N，J 能保存报文也不赋予访问管道或等待的资格。没有可继承的身份、独占权或独立存活证明。

## 二、相同路径和数字为什么不能直接相认

**共用条件。** `/proc/<pid>/ns/*` 链接在同一运行实例、同类、对象仍有效的前提下，以所指对象的设备号和 inode 比较。链接可见、可读与有权加入不是一回事；读链接或跟随须过 `PTRACE_MODE_READ_FSCREDS`，另受进程可见性约束。配置裁剪、对象退出、路径遮蔽或拒读都能留下缺口，旧 C 的[枚举](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L29-L43>)还会吞掉异常。未发现不等于不存在。此处比较规则 `SUPPORTED_BUT_NOT_VERIFIED`，接口暴露 `VERSION_OR_CONFIG_DEPENDENT`（P01、P08、P16、P17）。

|维度与文献|可见事实及所需条件|缺口与 CPU-06 后果（各项现机 `UNKNOWN`）|
|---|---|---|
|PID（P01–P03、P08–P09）|`CONFIG_PID_NS`；`ns/pid` 自 3.8，`pid_for_children` 自 4.12，二者可异。status 的 NStgid、NSpid 自 4.1 分列进程与线程号，从 procfs 挂载者所在 PID 域向内排列。|系统调用按调用方 PID 域解号，procfs 可属于另一视角。单个 PPid、Pid 或单列编号不能证明同域、同代或合法等待者。旧证无域间对应表；跨视角拼接可能把 CPU 记给别的任务。|
|mount（P01、P04–P05、P08）|`ns/mnt` 自 3.8；可读的 mountinfo 反映目标挂载视图。原生 chroot(2) 需所在用户域的 CAP_SYS_CHROOT（`REQUIRES_PRIVILEGE`），改变路径解析的根。|仅由 chroot 推出新挂载域：`NOT_SUPPORTED`。命令名也不证原生调用成功。无实录证明内外 `/proc`、同名归档路径或管道别名对应同一对象。|
|user（P01、P03、P06、P08–P09）|`CONFIG_USER_NS`；`ns/user` 自 3.8，uid_map/gid_map 自 3.5。映射解释受打开方用户域影响，非初始同域时第二列对应父域；status 身份字段也经用户域转换。|无映射、凭据全组、能力作用域或目标可转储属性。UID 0 不保证对另一域有权限，同 UID 也不能保证可查对方管端。|
|time（P01、P07–P11、P16）|自 5.6、`CONFIG_TIME_NS`；`ns/time` 与 `time_for_children` 可不同。MONOTONIC、BOOTTIME 对初始域可各有偏移；REALTIME 不由该机制虚拟化。|无各方实际时间域、偏移与事件原点。共享主机不等于共享时基；即便同域也不能消除事件与记录之间的延迟。|

**时间反例。** 上游 v6.12 的 `proc_timens_show_offsets` 调用 `timens_for_children_get`（P11），故仅读 `timens_offsets` 可能得到子代域而非该进程当前域。反过来，`stat` 的 starttime 是目标 `start_boottime` 加**执行读取者**当前时间域的 boottime 偏移再转 tick（P09–P10）。同一目标可因读者不同而值异；同值也不排除同 tick 复用。二者均不能单独校准退出日志。

## 三、cgroup：成员、控制器与约束是三件事

`VERSION_OR_CONFIG_DEPENDENT`（P01、P12–P16）。`CONFIG_CGROUPS` 下，成员文件自 2.6.24 使用“层级号:控制器:路径”；v2 自 4.5 正式提供，成员记录为 `0::路径`。v1 与 v2 可以共存，同一控制器不能同时在两边生效。自 4.6 的 cgroup 命名空间还会使路径相对于读取者的层级根。

旧[宿主分类](<../ZA-P0-PR4B-CPU-06/RAW/host.json#L23-L35>)显示 cpu、cpuset 为 `/top-app`，另有 memory、blkio、net_prio 和 unified。[分类函数](<../ZA-P0-PR4B-CPU-06/TOOLS/preflight.py#L38-L44>)丢掉层级号，把空控制器栏改名 unified，除两种路径外一律写 nested。**与混合层级相容，不是原始挂载表。** 只说明旧自检当时能读自身分类，不证明 N 或候选各方所在层级、成员迁移、实际版本及控制器可用性；这些均 `UNKNOWN`。同样的 `/top-app` 字样在不同层级中可以指向不同组，不能用目录名把 cpu 和 cpuset 合为一份资源记录，也不能把当时的路径标签外推到完整关停区间。

即使可读成员文件，控制文件仍取决于挂载、父级启用、目录和文件权限。v1 普通调度组的 `cpu.cfs_quota_us`、`cpu.cfs_period_us` 与 `cpu.stat` 分别给出配额、周期与节流统计；v2 的 `cgroup.controllers` 列可用项，`cgroup.subtree_control` 才列对子级启用项。`cpu.stat` 可在 CPU 控制器未启用时仍有用量，不能据此认定有限流；`cpu.max` 是组带宽，`cpuset.cpus.effective` 是实际获配的在线 CPU。祖先限额或组内其他任务均会影响解读。以组累计值独证某一 TID 在清理期间受限：`NOT_SUPPORTED`。

## 四、安全与资源边界

下列均按上游 v6.12。除点名的受限条件外，实际策略生效与否为 `VERSION_OR_CONFIG_DEPENDENT`；旧档无当时完整配置、主体域与客体标签、授权决定、过滤规则或额度。**现机逐项 `UNKNOWN`**，拒读与业务失败不可混判。模块被编入、在本次启动中活跃、对特定主体和对象执行某条规则，是三件事（P18）。同样，读取身份信息、独立见证内核事务和保全返回值是三种不同权限与证据要求，前一项成立不推出后两项。

|接口与依据|权限条件、可见范围及失败方式|对 CPU-06 的影响|
|---|---|---|
|进程与管端元数据（P01、P16–P18、P24）|procfs 的 hidepid 及例外组、普通文件权限、LSM 均可能影响能见度。`fdinfo` 有读模式检查；自 4.5 的 FSCREDS 涉及文件系统身份、目标真实/有效/保存身份、dumpable 与能力集。跨线程组凭据不匹配时，相关检查要求目标用户域中的 CAP_SYS_PTRACE（`REQUIRES_PRIVILEGE`），仍须过 LSM。|隐藏可表现为 ENOENT，拒读可为 EACCES/EPERM。Yama 的 ptrace_scope 针对 ATTACH 类与 TRACEME，不等于禁止所有 READ。可见 status 不保读管端信息，更不提供管内原字节。|
|调度与管道（P16、P18–P20、P25）|任务 schedstat 受 CONFIG_SCHED_INFO 与 procfs 可见性限制，三列为 CPU 运行时间（ns）、运行队列等待时间（ns）和已运行时间片数。普通 read/write 经文件安全检查，SELinux 等可依策略限制访问。无相应豁免能力时，管道用户页软限可缩小新管容量，硬限可使创建失败（ENFILE 也不能反推唯一原因）。|历史读通不等于持续覆盖；运行队列延迟不是管道阻塞时长，缺帧不能填零。容量变化可改变背压，未证本案曾触限。没有针对这些主体的策略原件，不能用 Android 标签断言允许或拒绝。|
|等待（P21–P22）|普通指定 PID 的等待受实际亲子、线程组和选项约束。不合资格可得 ECHILD；若有 seccomp，等待系统调用还可能在执行前被拦截。|看得见 PID 不授等待权。旧 C 是 W 的父方，不能把它的返回当作 W 对 N 的返回，更不证明候选 S 独占消费。|
|调用过滤与时钟（P03、P22–P23）|`CONFIG_SECCOMP_FILTER` 下，过滤可跨获准的 fork/exec 保留，可拒绝调用并返 errno、触发 SIGSYS 或终止。status 的 Seccomp 是模式，不是规则；NoNewPrivs=1 也不等于开启过滤。aarch64 的 vDSO 有 `__kernel_clock_gettime`，完全在用户态完成的读取不经系统调用过滤。|管道读写、等待和走系统调用的取时均可能受限。无调用记录不代表未读钟；取时成功也不证其他调用获准、时钟误差有界或记录已独立保全。|

## 外部来源

访问日期：2027-01-02 UTC。手册按页脚版次及日期；内核文件按上游 tag，所引章节或函数均核正文。P14 与 P17 的网页响应有长度限制，引用仅限已返回段落。

| 编号 | 正式标题 | 版次或标签 | 章节、函数与用途 |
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
