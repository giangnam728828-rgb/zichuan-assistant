# T6｜平台能力判定矩阵

`ZA-P0-PR4B-CPU-06-DESIGN-005` · 知川助手 · 编码 AI B · 2027-01-02 UTC

**审查对象是独立证据，不是程序能不能调用接口。** 逐项判断见下。当前没有一项完整见证得到同一目标的可信实证。旧预检、旧执行、通用规范和上游源码不相互替代。见[主管结论](<FINAL-PLATFORM-VERDICT.md>)、[来源登记](<SOURCE-REGISTER.md>)。

适用场景见 [004 §2](<../ZA-P0-PR4B-CPU-06-DESIGN-004/FINAL-RECOMMENDATION.md#L24-L51>)：W 是旧包装进程；N 指内层启动链成功切换到 Node 的阶段。S 是方案 B 拟议的唯一读者和等待方，W′ 负责准备与评估，J 表示独立保全域。没有把这些角色当成已经存在的实现。即使 S 可信地自报，仍要问：**删去 S 的自报，第三方凭什么证明发生过那次交付？**

## 一、候选平台的六项要求

|独立能力|平台判定|关键缺口及交叉证据|
|---|---|---|
|1. stdout、stderr 原始写入|`UNKNOWN`|[T2](<PIPE-WRITE-WITNESS-CAPABILITY.md>) W01–W09、K04–K08：两管各自的真实写者、映像、不可变字节与实际接收片段序无法从请求及返回量恢复。没有另一条独立提交记录。|
|2. stdout、stderr 原始读取|`UNKNOWN`|[T3](<PIPE-READ-WITNESS-CAPABILITY.md>) R01–R14、V06–V08：没有唯一性、每次实返的内容和长度、EOF 与异常关闭前未读尾段的连续独立原件。|
|3. 唯一等待者实收终态|`UNKNOWN`|[T4](<WAIT-REAP-WITNESS-CAPABILITY.md>) A01–A14、V03–V09：没有合法线程、同代对象、原始终止结果与消费及实际返回交付的对应证据。|
|4. 进程、线程、exec 与生命周期|`UNKNOWN`|[T1](<PLATFORM-BASELINE.md>) P01–P11、[T5](<CLOCK-LIFECYCLE-PERSISTENCE-CAPABILITY.md>) C03–C18：缺同次出生、切换、父属、线程生灭与退出连续记录，存在标错阶段和失读反例。|
|5. 统一时钟和可量化误差|`UNKNOWN`|[T5](<CLOCK-LIFECYCLE-PERSISTENCE-CAPABILITY.md>) C01–C02、C19–C29：无发射线程、原点、时域、速率和采样延迟的逐点误差界。接收时间不等于事件发生时间。|
|6. 独立持久化与故障保全|`UNKNOWN`|[T5 §6](<CLOCK-LIFECYCLE-PERSISTENCE-CAPABILITY.md#L60>) D01–D15：无各方死亡前已独立落稳的范围、故障域、恢复与容量保证。|

判断单位为表中**完整能力**。`UNKNOWN` 表示在已审材料中未获证明；并不把局部接口的明确局限降格为未知，也不据此排除其他平台能力。下表的机制判定只针对第一列点名的事实。引用编号对应[登记表](<SOURCE-REGISTER.md>)及各专题同号原文；权限和失效条件详见同一专题。

## 二、局部机制能支持的最窄命题

- `SUPPORTED_AND_VERIFIED`：须有当前目标与相应角色、权限、构建和故障范围的可信证据。**本次 0 项**。
- `SUPPORTED_BUT_NOT_VERIFIED`：文献支持列明的局部语义；未证目标可用。
- `VERSION_OR_CONFIG_DEPENDENT`：有明确版本、选项、挂载、后端或策略分支。`REQUIRES_PRIVILEGE`：所列特定操作另需受限能力或相应授权；没有推定已获许。
- `NOT_SUPPORTED`：仅指**指定信息源本身**没有这一语义或存在同观测反例。实际部署及授权缺证一律 `UNKNOWN`。多种限制同时成立时，按行内最具体的待判命题分别列出。

|层次和能力（未另注时为 Linux v6.12 参照）|判定|能看到的事实、权限与失败边界 → CPU-06 影响|依据|
|---|---|---|---|
|平台实际构建、身份及安保策略|`UNKNOWN`|旧自检只见当时 Ubuntu 用户空间与 Android 内核字符串；无当前 S、N、J 凭据、过滤与 LSM 决定，不得外推授权。|T1 §一、四；V01、V10–V13|
|PID、mount、user、time 视图及 cgroup 控制|`VERSION_OR_CONFIG_DEPENDENT`|依赖配置、procfs 和挂载可见性、授权。跨域号码、根路径和时钟偏移可异；归档的 unified 不含原层级号。|P01–P18|
|异凭据跨任务的特权访问路径|`REQUIRES_PRIVILEGE`|普通匹配条件不成立时，相关检查要求目标用户域内的 CAP_SYS_PTRACE，仍可被拒。能读 status 不等于能查管端。|P17–P18、P24、W25|
|普通管道、FIFO、write/writev 成功量|`SUPPORTED_BUT_NOT_VERIFIED`|有效写端，FIFO 还需路径准入。看正返回，不按请求计；大写可分段交织，EAGAIN 或断读端不可补写。|W01–W09、V02|
|从单方调用序、成功量、普通流恢复写者与偏移|`NOT_SUPPORTED`|成功量相同仍可不同内容或交织；跨路没有共同偏移。包模式亦非原始调用账。|W03、W05、W08–W14、K04–K08|
|fd、fdinfo、io、FIONREAD 状态作为逐次记录|`NOT_SUPPORTED`|受可见性、引用和读权限制；即使快照正确，也可错过继承、复用与中间读写。|W14–W19、R01、R13|
|KCMP_FILE（3.5 起）、pidfd_getfd（5.6 起）|`VERSION_OR_CONFIG_DEPENDENT`|前者受构建及双侧 READ_REALCREDS 检查，比较两个打开文件描述；后者须过 ATTACH_REALCREDS，增持引用可能延长端点寿命。均非历史日志。|V14–V15、W14、W25、W32|
|系统调用事件、调度事件及 perf 样本|`VERSION_OR_CONFIG_DEPENDENT`|需对应事件、范围许可及存储空间；参数槽、结果、执行点或计数并非完整载荷，过滤、丢失和跨 CPU 排序均有风险。|W20–W24、K01–K12、V04、V09|
|加载特权 eBPF 跟踪程序|`REQUIRES_PRIVILEGE`|能力或合法委派、校验器与安全策略；用户地址取样可失败，环可丢失。文献边界，不是项目授权。|W27–W28、W33、K13–K16|
|ptrace 停点及 strace 解码|`VERSION_OR_CONFIG_DEPENDENT`|受跟踪许可、版本和线程覆盖约束；停点、截断及缺少出口限制解释，未获准介入。|W25–W26、K17–K18|
|从出入口事件或两次用户缓冲快照证明提交和实收|`NOT_SUPPORTED`|中间可修改，内核出口还早于返回用户态；没有同一交付的独立字节证明。|K04–K08、R14–R17、V04、V06–V08|
|read/readv 实返前缀与普通匿名管 EOF|`SUPPORTED_BUT_NOT_VERIFIED`|有效读端；短正数不是 EOF。无写引用、积压排空后正长读实返零；EAGAIN、零请求或 HUP 均不能替代。|R01–R06、R11–R13、V02|
|第二读者、tee、splice、vmsplice 充当读回历史|`NOT_SUPPORTED`|第二读者分走数据；tee 只看当前前缀，可重可漏；从管向外搬移会消费。即使有合法端点也不出具原读者回执。|R05、R07–R12|
|仅由读后文件、摘要或 EOF 证明空流和未读尾段|`NOT_SUPPORTED`|同一前缀可来自未读或读后未存，替换和聚合还会丢原件或分界。|T3 §4–5、R18、V16–V17|
|waitpid / wait4（含可选 rusage）、waitid（2.6.9 起）|`SUPPORTED_BUT_NOT_VERIFIED`|须具合法等待关系。正 PID 仍要验状态类别，waitid 的 0 须验有效输出；WNOWAIT 可获报告而不消费。资源账不是原字。|T4；V03、V18–V19|
|通知、pidfd 或 stat 单证唯一实收|`NOT_SUPPORTED`|SIGCHLD 可合并；pidfd 可能晚绑；stat 的 52 字段可被屏蔽。即使看见内核清除也不能代替同一等待者实际取得状态。|V03、V05、V18、V22–V23、C04、C16–C17、A12–A14|
|同组线程等待、subreaper（3.4 起）继任|`SUPPORTED_BUT_NOT_VERIFIED`|资格来自实际亲缘、同组与选项或合法改隶；不是拥有某个 fd 或固定权限就能继任。可遭竞争或自动回收。|V03、V18、V20–V23|
|pidfd 绑定进程（5.3）或特定线程（6.9）|`SUPPORTED_BUT_NOT_VERIFIED`|要求 PID 可见并成功绑定正确代；进程与线程就绪范围不同。稳定引用不包含 exec 序列。上游 v6.18 可另有退出字段，仍无等待回执。|C16–C17、C30、A12–A14|
|starttime、任务名册独证连续生命周期|`NOT_SUPPORTED`|tick 量化、视角差异、线程瞬生瞬灭及非组长 exec 交接使同号同起点仍可换执行者。|C03–C09、C14、V05|
|proc connector、sched 生灭事件|`VERSION_OR_CONFIG_DEPENDENT`|依赖配置、域及许可；有不同的内核记录时点和丢报可能。单任务退出不证末写端释放、全组退出或交付。|C10–C15、K07–K08、V03、V09|
|MONOTONIC / BOOTTIME / REALTIME 读值|`SUPPORTED_BUT_NOT_VERIFIED`|常规读无需调时特权；挂起、校时、命名空间偏移须分列。跨重启无同一单调原点。|C01–C02、P07、P10–P11|
|只凭分辨率、读后时间或单位换算给事件定界|`NOT_SUPPORTED`|1 ns 分辨率不是误差。相对 ms 缺同代原点，读后、批写或落盘可任意迟。|C01、C19–C29；T5 §1–2、5|
|普通文件写、同步、改名|`SUPPORTED_BUT_NOT_VERIFIED`|需有效权限与支持同步的后端；短写、迟报错误、目录项仍未同步均可留下不全证据。|D01–D04|
|由 close、rename 或一次文件同步独证全案抗故障|`NOT_SUPPORTED`|可见性、对象身份、原件真实性、目录持久性和多件一致性互不替代。|D01–D04、D07–D08|
|pstore/ramoops/块后端抗特定重启|`VERSION_OR_CONFIG_DEPENDENT`|依赖配置、介质、原因筛选、配额和访问权，可覆盖或截尾；不为用户态双流及 wait 自动出具独立回执。|D05–D12、D14–D15|

## 三、把接口与当前构建分开复核

1. **同版本号不等于同一内核。** [历史自检](<../ZA-P0-PR4B-CPU-06/RAW/host.json#L2-L11>)只给 `6.12.23-android16-5-g04551cdd79a7-abogki459932495-4k` 和 `aarch64`。以 Linux stable v6.12.23 对照上游 v6.12，所读 `fs/pipe.c`、`kernel/exit.c` 和两份事件头的文本相同（V01–V04、V09，W09、K04、K07–K08）；`fs/proc/array.c`、arm64 的 `ptrace.c` 不以整文件相同作前提，只按函数核（V05、V07）。均不是该设备镜像。
2. **同 Android 分支名也不等于同一构建。** [AOSP kernel/common 固定参照](https://android.googlesource.com/kernel/common/+/e7bfa0cef142bfc8d0d7da32134301e3d6f80098/Makefile) 的版本为 6.12.122。其 arm64 `gki_defconfig` 明列 `CONFIG_BPF_SYSCALL`、`CONFIG_CGROUPS`、`CONFIG_SECURITY_SELINUX`，只证明此配置文本列有这些选项；不是历史设备最终配置、启动态策略或当前 S 获准证明（V10–V11）。该提交的系统调用事件同样只有参数槽或结果，普通 wait4 路径也保留先消费、再向非空状态地址复制的次序（V12–V13）。没有把 AOSP、上游或历史身份当作当前发行设备实证。
3. **内核事件的名字不定义交付。** stable v6.12.23 的 `sched_process_wait` 位于加入等待队列及检查对象之前；`sched_process_exit` 位于 `exit_files` 与 `exit_notify` 之前。arm64 的 `el0_svc` 在 `do_el0_svc` 之后才走 `exit_to_user_mode`，仍可能处理信号。故开始等待、线程正在退出、系统调用出口三张记录即便齐全，也不证明唯一等待者已执行返回后的接收动作（V03–V04、V06–V09）。
4. **高层数值还能来自不同路径。** CPython v3.12.15 POSIX 实现中，`_try_wait` 捕获 `ChildProcessError` 时可用目标 PID 和 `sts=0` 返回；正常退出 0 也可得到相同的高层值。`_communicate` 将分次读取拼为两串。故高层零值不能证明曾取得有效原始状态，整串也没有读取分界（V16–V17）。这只是一条官方版本反例，非断言旧 W 使用该解释器构建或走过该分支。

本表不以子项数量、覆盖比例或多个相互依赖的转述推定整体成立。旧现场究竟发生了哪一种历史，仍按[补充勘误](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/README.zh.md#L3-L24>)保留未知。
