# T2｜W 已经读走的两路原始字节，外部还能取得吗？

**ZA-P0-PR4B-CPU-06-DESIGN-003-R-FEASIBILITY-001 · 编码 AI B · 静态审查，交 ChatGPT 主管独立复核**

**`IMPOSSIBLE_UNDER_CURRENT_BOUNDARIES`**。冻结 W 能在本进程得到两个原始 `bytes` 值；现有链却没有把它们无条件、逐流、独立地交给 R 的出口。若一次运行完整落盘且某路未经替换，可以有条件地核对该路内容；这不保证另一路、不覆盖 W 先死，也不证明每一次写、读和 EOF。即使暂不要求 wait 证据，双流这一必要条件也未满足。这里判的是**现有边界内没有已证明的完整机制**，不是任何系统永远做不到。

## 1　先分清谁读了谁

W 是包装进程（含加载进来的冻结 Python 测试器），N 是其子进程成功 exec 后的 Node 映像。[前置双账要求](<../ZA-P0-PR4B-CPU-06-DESIGN-002/PROCESS-EXIT-STATE-MATRIX.md#L40-L48>)把 N 实际交入管道的字节、W 实际取出的字节分开；R 是要求独立见证这两件事的能力，不是已部署的程序。

冻结点采用 [678c626b… 与三件锁值](<../ZA-P0-PR4B-CPU-06-DESIGN-002/NEXT-RUN-ENTRY-GATE.md#L180-L189>)、[工作区同字节对照说明](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/README.zh.md#L12-L16>)及[摘要](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/link.json#L68-L75>)，不取 7076083a… 的变体。原临时 Python 源未找回；[正式结果](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L78-L98>)中的 runner 摘要指包装入口，tester_commit 是[采集器字面量](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L102-L104>)，不单独证明现场三件或解释器小版本。

|通道|实际生产者 → 消费者|读者能得到什么|
|---|---|---|
|内层 stdout、stderr|启动链及继承写端者 → W|[包装入口](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L12-L17>)在 W 内加载测试器，[只调用一次场景 capture](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/run-dispose-once.py#L43-L53>)，不是又启动一层读者。W [新建会话及两根 PIPE](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L206-L226>)；管道先于 chroot → sh → exec Node，不能自动把全部片段算给 Node 映像 N。|
|外层 stdout、stderr|W → 旧采集器|[外侧另建两根 PIPE](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L54-L63>)。W 正常走完才打印含 result 和 assessment 的整包 JSON，异常诊断也属 W；没有逐字节转发。采集器[循环后才排空、保存并解析](<../ZA-P0-PR4B-CPU-06-EXEC-001/ENVIRONMENT/collect-and-run.py#L82-L103>)，存在反压可能，未证本案实际堵塞。|
|处置文件|N 中观察器 → 来宾文件 → W 可选复制|[独占打开、内存累积](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L5-L16>)，退出监听[一次拼接写入](</sdcard/zichuan2/evidence/attempt01/profile-disposals.mjs#L108-L118>)，未核返回字节数。不是两根管道的镜像，事件的 `ms` 也不是写管或读管时刻。|

### 源事件不是一次成功写

- [常规 TRACE](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L47-L54>)先取 `seq/cycle/hrtime` 并把对象放入 `events`，再序列化交给 `console.log`；[内存数组用于筛 resolver](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L127-L135>)，不是字节备份。[关停、错误及 beforeExit](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L192-L222>)走 emit；[earlyExit](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L136-L142>)只在 pending 时同步写 fd 1，不带同种 `seq/ns`，也未核写长。另两处 fd 1 直写[仅属权限场景](</sdcard/zichuan2/evidence/attempt01/suite-profile.mjs#L26-L41>)。
- [故障变体的两个普通控制台标记](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L83-L93>)不以 TRACE 开头，却参与[场景断言](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L350-L353>)。stderr 另有 [installFailLoud 的错误标签和对象](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/frozen.json#L57-L88>)、[watchdog 的报错调用](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/frozen.json#L146-L152>)。见到分支、字符串模板或退出栈，均不能还原实际错误正文或证明已写全。[Node 24 控制台契约](https://nodejs.org/docs/latest-v24.x/api/console.html)不保证一律同步；未刷、短写与写失败均不能按已交付计。

## 2　W 保留了哪一层，在哪一步会丢

1. **读入。** [模式集合](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L25-L34>)和[分支](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L215-L251>)表明 `dispose-error` 既非权限模式也非 cli。两路前缀都是空字节；4096 的预读和 65536 的就绪循环都不走，不能引用为此场景读块或偏移。未设文本、编码、错误模式；按 [Python 3.12 Popen](https://docs.python.org/3.12/library/subprocess.html#subprocess.Popen) 与 [communicate 契约](https://docs.python.org/3.12/library/subprocess.html#subprocess.Popen.communicate)，默认二进制，无换行变换，输出缓存在内存，正常返回读至 EOF、等待后给两个 `bytes`。这是 API 语义，不是本次系统调用实录；无依据指定内部块长、调用顺序或一次写对应一次读。
2. **中断。** [90 s 通信及异常分支](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L250-L257>)遇 `TimeoutExpired` 才置位、请求对该子进程组发 SIGKILL，再通信且未另设 timeout。成功重入按契约不丢先前输出；代码没有另存异常携带的片段，不能重复相加。请求失败、再通信悬待、其他异常、内存不足或 W 被终止，都没有独立的分块保存承诺。即使 N 已退出，继承写端未关也可能延迟 EOF。
3. **字节替换。** [拼接和逐流落盘](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L256-L262>)先得 `data`，按 stdout 再 stderr 分别做字节正则 `subn`。匹配问号或 & 引导的四类指定查询键，保留键和等号，将非空值段替为 `[REDACTED]`；空白、单双引号、& 或 ESC 截断值段。写出的是 `safe`，不是先解码的文本；计数是匹配替换次数，不是字节数，也不是完备脱敏保证。`raw_sha256` 对内存 data 求，`sha256` 对已写文件[重新二进制读取](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L40-L48>)求。未保存原长度、替换区间、各次读取或 EOF 记录。
4. **延迟公布。** [后续流程](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L263-L280>)还要复制配置、检查进程组等、按存在性复制处置文件，才保存命令结果。没有二路与元数据整体提交保证。可能仅第一路落盘、只留部分文件，甚至双文件在而摘要记录不在；不能把不存在当作 0 B。
5. **文本和事件。** W [再以默认文本方式打开](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L283-L288>)，只解析 stdout 行首 `TRACE ` 的 JSON；[处置和评估](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L428-L464>)又做筛选、计数。这里没有指定 UTF-8 替错；子环境 LANG 不证明 W 的默认解码。按 [read_text](https://docs.python.org/3.12/library/pathlib.html#pathlib.Path.read_text) 和 [文本换行](https://docs.python.org/3.12/library/io.html#io.TextIOWrapper)，CR、CRLF、LF 可归一，再分行丢分隔；解码或 JSON 错误可中断评估。相反，旧采集器对**外层** stdout 用 UTF-8 替错分行，不扫 stderr、不下钻包装 JSON，另扫处置副本，解析错误也可入列。该派生路径会合并不同非法字节的表示，不改此前写出的外层文件。

## 3　实物对照与纸面不可区分例

**同源不同次。** 历史首轮的[入口](</sdcard/zichuan2/evidence/execute.py#L15-L27>)同源加载、复制三件并调 `run()`，其[场景循环](</sdcard/zichuan2/evidence/attempt01/run-suite-profile.py#L478-L502>)同样经 variant 和 capture。[当时三件摘要](</sdcard/zichuan2/evidence/attempt01.log#L4-L9>)与上述冻结值逐项相同；[同案记录](</sdcard/zichuan2/evidence/attempt01/dispose-error/command.json#L31-L51>)列 PID 16848 及两件 JS 摘要，[历史清单](</sdcard/zichuan2/evidence/SHA256SUMS.txt#L64-L74>)对应命令记录和两份落盘文件。这是冻结变换的实际例子，不是 EXEC-001 的输出。

|历史 PID 16848|替换数|W 原摘要 → 文件摘要（前 12 位）|严格能说的事|
|---|---:|---|---|
|stdout|1|`65b4240b7d3b` → `d864aa3de34b`|摘要不同，文件不是 W 收到的原串；[两条普通标记和 earlyExit](</sdcard/zichuan2/evidence/attempt01/dispose-error/stdout#L64-L66>)仍可读。|
|stderr|0|`e2aef977ab5a` → `e2aef977ab5a`|按冻结逻辑未替换，文件与该路内存串等值的判断有记录支持；[可见报错](</sdcard/zichuan2/evidence/attempt01/dispose-error/stderr#L1-L5>)不等于独立读写账。|

**原正式案。** [原包清单](<../ZA-P0-PR4B-CPU-06-EXEC-001/SHA256SUMS#L15-L22>)与[来源复核](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/provenance/README.md#L11-L16>)显示外层两份 test 日志和事件文件都是 0 B，场景仅留变体及变更信息，内层两文件和命令结果均缺。[结果](<../ZA-P0-PR4B-CPU-06-EXEC-001/RAW/formal-result.json#L66-L77>)的 0 事件和 W 的 −9 不说明 N 两路的字节数。旧采集器坏帧也会跳出，随后只查 W 是否仍待；不能由标签认定 100 s 已满。事后[另存的 7,460 行](<../ZA-P0-PR4B-CPU-06-EXEC-001-HANDOFF-09/recovered/README.zh.md#L3-L16>)缺独立 PID 及宿主钟锚，不能填补双流。

**三个纸面反例（仅示意，非现场数据）。**

- 相同前缀及匹配键后，值段为 1 个或 3 个普通字节，后接同一空白和尾串。safe 与替换数相同，原尾偏移却差 2；仅靠副本无法逆转。原摘要可能区分两候选，但不是值段或偏移表；此例**不**主张摘要相同。即使有摘要，也没有交付可核原件。
- 即使两个原串和所有内容摘要都相同：甲在 stdout 一次写 `AB`，后在 stderr 写 `X`；乙在 stdout 写 `A`、stderr 写 `X`、stdout 写 `B`。若 W 在此后分别读出 `AB` 和 `X`，则文件、计数、摘要、整串都不能区分逐写边界与跨流顺序；同样的 `AB` 还可能由两次短读拼成。
- 假定 W 在保存任一路前中止：甲已读走一个字节，乙尚未读。两者都能留下相同的空外层、无内层文件和无摘要；换成 W 读走不同的同长度内容再中止也一样。这里只证明这些可见字段不足以辨别；不替正式案指定中断点或读量。

## 4　为什么换一个外部观察点仍不够

[Linux 管道](https://man7.org/linux/man-pages/man7/pipe.7.html)是不可回卷的字节流，无消息边界。每路偏移是从本代管道开端按**实际成功量**累计的逻辑字节位置，不是文件位置、字符数或行号。[写](https://man7.org/linux/man-pages/man2/write.2.html)只认接受的部分，失败另记；不超过 `PIPE_BUF` 的原子写保证不提供写者标签，超过它的写入可与其他写者交织。调用开始、返回和片段入队不能混作同一种顺序。两根管道无共同偏移轴；只有时界可比且互不重叠，或另有因果依据，才给跨流先后，其余未知。

例如某路先提交 3 B、后提交 2 B，W 却可能分 1 B、4 B 读出。写侧区间为 `[0,3)`、`[3,5)`，读侧为 `[0,1)`、`[1,5)`。两账对同一坐标核字节，不要求块界相同。另一条流从自己的 0 开始；W 先保存 stdout 不能证明 N 先写 stdout。若先交入的是启动器字节，还要保留该范围而不是平移冒充 Node 从零开始。

|候选及访问前提|能看见什么，为什么不合格|
|---|---|
|现存普通文件、外层监管、文件变化通知，须有相应访问权|能旁核完整且未变换的各路，或确认保存步骤。文件变化不是数据入管事件；即使让外层提前排空，也只影响外层压力。终端、系统日志、归档没有获证的内层镜像。|
|[fd 链接](https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html)、[fdinfo](https://man7.org/linux/man-pages/man5/proc_pid_fdinfo.5.html)、[进程 I/O](https://man7.org/linux/man-pages/man5/proc_pid_io.5.html)，须满足可见性、属主或访问检查|只给时点关联、标志或混合累计量；inode、fd 数字与 pos 不是逐流字节历史。即便能查 `FIONREAD`，也只数当时未读量；零可为暂空或已读尽。|
|重开或复制端点、旁读、搬移、重定向、代理或伪终端|读同一队列会分走字节，额外引用即使不读也可能推迟 EOF 或 SIGPIPE/EPIPE。改接文件、合流或改成终端改变拓扑和缓冲语义。均不符合冻结边界。|
|[内核 tee](https://man7.org/linux/man-pages/man2/tee.2.html) 或用户态分流|前者可不消费地复制当前可用段，但追不回已读部分，与 W 竞速不能保连续；后者须接管转发。两者均明确禁止。|
|W 的私有缓冲、进程快照或转储|没有获批读取入口，跨进程[内存读取](https://man7.org/linux/man-pages/man2/process_vm_readv.2.html)还受访问检查且无原子保证。任意快照不能确保覆盖短寿对象、已释放前缀或关联到真实读返回；还可能越过保密范围。|
|现有审计、写入通知或假想系统旁证|即使有写者、fd、时间、请求或返回量，也未必有完整载荷、提交次序、W 实收及丢失证明。没有给出满足全部项的授权来源；tracer（含 eBPF、ptrace、strace）、注入和改写 W 均排除。|

**封口必须独立判。** 两路各需连续绑定管道、读写端、创建至最后释放、继承及重定向、写者和 exec 代次；分别存提交与读回的二进制片段、序号、半开偏移区间、时间界、错误及丢失计数。最后写端关闭、积压耗尽且 W 对正长度请求[读返回 0](https://man7.org/linux/man-pages/man2/read.2.html)才有该路读端 EOF；短读、中断、暂不可读、[HUP](https://man7.org/linux/man-pages/man2/poll.2.html) 和进程退出都不能替代。要求两账逐字节相符、长度与摘要相符、无缺口；只有全程覆盖且两账总量均零、空串摘要吻合并有 EOF 才证空流，仍不排除曾尝试输出。W 先死时应区分已提交、已读、未读和未知尾，不虚构 EOF 或 wait。

### 为什么管道可读和文件可校验仍不够

[pipe(7)](<https://man7.org/linux/man-pages/man7/pipe.7.html>) 规定普通管道是字节流。上游 Linux v6.12 还能具体看到三个不同的动作：

- [入队](<https://github.com/torvalds/linux/blob/v6.12/fs/pipe.c#L463-L494>)：条件满足时，小写入可合并到上个缓冲区。写入不交织的原子性不是“读者能辨认写边界”。
- [取走](<https://github.com/torvalds/linux/blob/v6.12/fs/pipe.c#L305-L355>)：普通读取可只消费一个缓冲区的一部分，或跨缓冲区继续取；实际消耗会推进偏移、扣减剩余长度，旧片段不会作为历史供重读。这里的缓冲区偏移也不是一条流从创建开始的字节编号。
- [就绪](<https://github.com/torvalds/linux/blob/v6.12/fs/pipe.c#L681-L691>)：队列非空与写端已尽可以同时成立，所以 HUP 可与可读同时出现。它不证明 W 排完余量并读到 EOF，更不是实际的写入账。

再向下游查，[早期索引](</sdcard/zichuan2/evidence/index_results.py#L18-L28>)、[独立复核](</sdcard/zichuan2/followup-01/independent/audit.py#L139-L147>)、[恢复核对](</sdcard/zichuan2/recovery-001/oracle/verify.py#L180-L192>)、[交付 04 核对](</sdcard/zichuan2/delivery-04/lineage/verify_lineage.py#L368-L379>)在相关位置都消费既有结果或校验摘要。它们没有从写端向外导出第二份原始字节。以上为版本源码和历史工具的静态语义，不是本机缓冲行为实测。

## 5　缺口与授权界线

若坚持冻结，需主管另案指定并证明已有的独立系统侧来源：不增读者或持端，不依赖 W 存活，覆盖两账与中断保全，绑定身份、同钟和完整性；原件仅限隔离合成环境、受控存储，派生脱敏另列。更换主机、开放观测权限、引入记录程序、能力验证和正式运行均须另签。若改为允许唯一读者 W 在替换前留原件，也须解除驱动冻结并另审扰动和隐私；这只改善读侧，不自动覆盖写侧、W 先死或真实回收。降低要求为事后副本核对属于更改证据标准，不是本题的可行机制。

原 EXEC-001 保持 `INVALID_EVIDENCE — RECOVERED_EXIT_TRACE_ATTACHED`；DESIGN-002 是设计交付，不是能力证明；CPU-06 正式采集未授权，`BLOCKED_NOT_RUN`。本次未执行测试、目标程序或现场探测，不作验收。
