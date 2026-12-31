# ZA-P0-PR5-BASE-HEAD-DIAG-001-FIX-001｜交付报告

**编码 AI 状态：PASS_FIX。** 限于诊断工具与 V01–V15。V01–V14 的 32 个自动化测试通过，交付补丁独立重建后再跑 32/32。V15 取回原 Run 的相关日志，已区分用例超时与命令截断。没有执行新的正式双版本诊断，未改应用或签收 PR。以下相对路径以解压后的同名文件夹为准。

## 1. Git 与边界

- 仓库 [giangnam728828-rgb/zichuan-assistant](https://github.com/giangnam728828-rgb/zichuan-assistant)，`ai/phase0-pr5-complete-ci-gates`。[PR #5](https://github.com/giangnam728828-rgb/zichuan-assistant/pull/5) 仍为 open / draft / 未合并；目标 `ai/phase0-pr4a-dsh-suite-security` 未变。PR 整体路径 84→88，本提交只涉及下列 7 个文件。
- 开工及推前远端 `9619e830a8122e3233dacc333d394be7b837a5ad`；唯一父提交相同。一次普通快进至 [c31da96861675703bdc87f08d05d416a39c68932](https://github.com/giangnam728828-rgb/zichuan-assistant/commit/c31da96861675703bdc87f08d05d416a39c68932)，tree `a1e301f58d6e85e3900978019562a68e33c80ed0`。推后远端分支、PR Head、本地 HEAD 均为该 SHA，工作树干净。沿用历史 ZA Coding AI 自动化署名，未改全局或签名配置。
- 双侧受测点保持 Base `f567728ac489115953ed7f110d2c3c39caaea68f`（tree `61890f8a25789af7945d33fb63429a642f7f6590`）、应用 HEAD `e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654`（tree `ace490904ce9c9852f8cd7a3c2d4706988436721`）。不使用实际基分支 tip `2e7f4fe807c172395c43503135e7789500e84e48`、工具提交或本次修复代替受测 SHA。
- 依据：`test-results/preflight.json`、`commit.json`、`github-files.json`、`github-readback.json`。GitHub GET ref/commit、`ls-remote`、PR API、GitHub Raw 7/7 HTTP 200，和被测文件逐字节及 SHA-256 一致。`git diff --check` 成功。`source-diff/` 含完整增量补丁、逐文件及总统计。`test-results/patch-replay.log` 记录将补丁应用于起点 3 个已有文件、还原 7 个文件并隔离复跑。
- 2027-01-01 05:35:45 +08 快照：诊断工作流 475839758 仍只有 [原 Run 52999032805](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52999032805) / attempt 1。普通 push 带动既有 push / pull_request 自动 CI 各 3 次（含主门禁 [53042045310](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/53042045310)、[53042051812](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/53042051812)）。它们不是本次专项或新正式诊断，快照时尚未终结，未以其状态作本任务结论。
- 无强推、改写、合并、发布、签名/Secrets、更改 PR 目标、删除原证据或工件。没有改动 Flutter/Dart、Golden 基准、产品测试、正式 CI 主门禁、Runtime Full Matrix、锁文件或用户数据。项目工作区的交接记录不进 Git。

## 2. 本次差异：7 文件，+1,484 / −257

|文件|增 / 删|修改原因|
|---|---:|---|
|`.github/workflows/phase0-pr5-flutter-base-head-triage.yml`|96 / 35|只允许手动调度；两阶段各 4 个 shard Job。每个 Job 准备两份精确检出，生成一次配对 ID，依次测 Base、上传，再测 HEAD、上传。分开目录和收据，Base 失败不遮掉 HEAD；下载失败后仍构造不完整报告。|
|`tooling/ci/pr5_flutter_base_head_triage.py`|337 / 167|接入回执、独立指纹、全成员分配与失败选择；Compare 校验摘要、来源与覆盖，逐片/逐命令收集问题，保留可回放观察，禁止证据不完整时作产品归因。|
|`tooling/ci/pr5_flutter_command.py`|89 / 0|文件直写保留部分输出，显式处理 TimeoutExpired，清理独立进程组，finally 原子写入命令回执并支持重验。|
|`tooling/ci/pr5_flutter_events.py`|198 / 55|按测试 ID 和错误边界提取 Golden 多行、多项、尺寸及原文；坏行、未闭合、迟到错误与加载阻断不再产生虚假成功。|
|`tooling/ci/pr5_flutter_pairing.py`|156 / 0|Host 与 Subject Source 分开计算；按两侧真实 bundle 共有成员组成连通分量，整体分配给同一 shard。|
|`tooling/ci/test_pr5_diagnostic.py`|364 / 0|真实 Python 子进程；构造 16 份独立归档并启动实际 Compare CLI，含缺件、坏件、不同 Host、错误配对、缺测试和空输入反例。|
|`tooling/ci/test_pr5_golden.py`|244 / 0|Golden、无法解析、流中断、迟到错误和加载失败专项；可直接复核指定 COMPACT 内 3,052 组事件摘录。|

### 判定规则

- 超时记录含 argv、起止 UTC、timeout、timed_out、status、日志字节及摘要、JSONL 字节及摘要、完整性与未闭合名称。`exit=null` 表示没有正常退出码，`termination_returncode` 只记录强制停止进程的结果。流未闭合时不计 PASS。`stream_complete` 与 `evidence_complete` 分离：完成的流仍可能有加载中断、未执行成员、解析缺项等。
- Flutter 首跑 4,800 秒、每轮隔离 1,700 秒、focused 600 秒不变。原来每 Job 单侧，现改为每 Job 串行两侧，外层各测量步骤 125 分钟、Job 280 分钟，留出双份测量和上传时间；没有取消或调大 Flutter 测试命令时限。主机突然失效或整个 Job 被取消，Python 不能保证执行 finally，此时缺件必须阻断。
- Host：OS/版本、Image/版本、内核、架构及可取 CPU 型号、Flutter、Dart、JDK、Python、CJK 字体文件摘要、locale、时区、系统库版本等。取不到写 `unavailable`；关键项缺失阻断。Source：commit、tree、lock、planner、helper，单独摘要。不是比较不同 shard 的任意两台主机，而是比较每个 phase/shard 的同一 Job 配对 ID 和 Host。正常源码变化不算环境漂移。
- 原有 planner 只负责生成完整原始 bundle，不拆包、不删测试。逐成员复核覆盖与复跑并集。下载、回执、命令、事件、图像索引、执行计数、环境或配对有缺口，报告 `evidence_complete=false`、`attribution_blocked=true`，结构化问题在 `incomplete-evidence.json`；CLI 受控 exit 2，保留报告且不伪造绿灯。完整采集时 CLI exit 0 也不表示测试全过。`pr_verdict=NOT_EVALUATED`。

## 3. 专项实测

`test-results/unit.log` 为 Python 3.12.15 终测，32/32，6.917 s，exit 0；`patch-replay.log` 还原补丁复跑 32/32，6.669 s，exit 0。`diagnostic-samples/` 是真实子进程输出或 **合成输入** 经真实 CLI 生成的样本；V11、V13 特意保留一个虚构单侧失败用于验证归因开关，不是产品结论。`environment-fingerprints/fixture-*` 同样是配对控制样本；`local-probe.json` 是本机真实探测，非 Actions，Flutter/Dart、Runner Image 等未获取，不用于冒充同机正式测量。

|项目|实际输出或核验结果|
|---|---|
|V01|真实子进程 exit 0，SUCCESS，回执与日志匹配。|
|V02|真实 exit 17，FAILED，stderr 保留。|
|V03|0.3 s 超时回执，另用 1 s 写入器验证完整 invocation：有 TIMEOUT、stats、未闭合测试及 Golden 索引，未伪造 exit。|
|V04|保留 8 B 日志和 242 B 截断 JSONL，逐字节和摘要一致；独立 stdout 亦保留。|
|V05|缺 done 即使 exit 0 仍不完整；坏尾行、重复/错误 ID、迟到错误、无效类型、加载阻断均有反例。|
|V06|实际移除合成 `repeat-base-0/repeat1-command.json`，收据也不列该文件。Compare 正常产出 exit 2、false、问题定位及 21/22 次回放记录（含同片另两轮），无回归分类。|
|V07|同行路径、名称、1.59% / 15,300 px、原文正确。|
|V08|跨行、跨 print 和多行测试名通过；原包 16/16 条旧缺值错误命中，含 1.74% / 16,714 px。|
|V09|同输出多 Golden 与重复路径独立记录；真实摘录中有 16 组多错误。|
|V10|缺百分比、像素、路径、截断、未知比较器等为 PARSER_INCOMPLETE；真实 390×2100 对 728×120 识别为尺寸差，不编造像素比例。普通标签 warning 不误报。|
|V11|合成 8 对同 Job 同 Host、不同 Job 可不同内核；22/22 次回放，exit 0，可比较。|
|V12|内核/Job ID 改变为 ENV_MISMATCH；关键字段 unavailable 或包版本空为 INSUFFICIENT_EVIDENCE，exit 2，禁止归因。|
|V13|改变源码指纹不产生 Host 差异；另对两棵真实树执行 planner，原 883 个跨分片成员降至 0，1,297/1,297 成员同片。|
|V14|坏 JSON、空命令、损坏日志、丢失索引、错误 stats/环境/inventory/结果、缺用例及完全无输入均受控阻断。|
|V15|原 Run 四个工件的 21 个成员、8 个完整 JSONL 文件经长度、CRC、SHA 验证；三份文件是原本未闭合的流。见下节。|

- 历史回放：`test-results/golden-replay.json` 校验指定包，3,052 组原文摘录，1,981 个像素错误、4 个尺寸错误。额外旧 Push 52950960489 的 8 份流只做兼容检查，8 份流结构闭合，其中 2 份因加载阻断证据不完整。`golden-replay.compatibility.json` 记录该辅助检查的限制。旧错误解析成功不等于 Golden 测试成功。
- 配片和 YAML：`test-results/paired-inventory.log`、`environment-fingerprints/member-placement.csv`、`original-run-replay.json`、`test-results/workflow.log`。分别验证 163 / 162 原目标的完整成员，双方各片文件数 314/342/352/289。YAML 结构和失败后继续条件通过；缓存版本 actionlint 1.7.7 不支持原工作流别名，使用 PyYAML 6.0.3 展开并验证等价后 lint exit 0，不宣称该旧版直接支持别名。未在 GitHub 重新调度验证。
- 开发中曾因摘要未写入 `attribution_blocked` 发生 15 个测试错误，另发现历史 `golden` 标签警告误识别；两处均已修复并纳入最终复跑。未通过跳过测试或改产品处理。

## 4. V15 定位与遗留

目标 `a new conversation with no workspace selected lists that never arrive still let the conversation start`。详见 `test-results/V15/README.md`、`audit.log`、`event-excerpts.log`、`base-repeat-step.log`、`source-anchors.json`；已离线复核摘录。

- Base 首跑目标在 testStart 后 600,004 ms 抛 TimeoutException，600,006 ms testDone(error)，已进入测试执行。三轮复跑每轮 241 starts / 240 ends，目标 ID 289 只有开始；前两项同套件各耗约 600 秒，目标剩余命令时间上界仅 404.288 / 433.759 / 433.102 秒，外层 1,700 秒先到。不能把复跑说成目标又报了 3 次 600 秒异常。
- 应用 HEAD 同例首跑 352 ms，三轮 320 / 340 / 350 ms，均完成且非跳过。只针对这个用例；相关闭合命令本身仍 exit 1。原有四个 Job 并非同 Job 顺序测量，不能归因。
- Base 同组 6 例均超时，含不调用 create 的对照。优先检查 `pumpOn → sessionsProvider.future → collabSessionBookProvider.ready` 的恢复和等待顺序。内存 carrier 未显示实际远端网络等待；测试中的 3 秒是模拟时间。未证实特定 await、资源争抢或跨轮污染，也未证明不存在。若另行获准，建议同机单例/同组对照并记录各 await 到达点。没有改产品或该测试。

## 5. 证据和复核入口

- [指定 COMPACT](https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/ddd11267f63367f8d4d8422e86038d406f85d84f/ZA-P0-PR5-BASE-HEAD-DIAG-001-COMPACT.zip) 873,931 B，SHA-256 `e6d93dfa0f0d88a395f732d7c7e15cd6a8bacbe9365d12a218a5d4dc9f65fba5`，不重复打入本包。[官方比较工件 18353776439](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52999032805/artifacts/18353776439) 为另一对象，GitHub 元数据 1,080 B，SHA-256 `2d0d133ba574cb41b851b01ed2336fa6e32abbd8be3f6b167d766dba24576ad1`。原结论 FAIL_DIAGNOSTIC，不是 507 个已证实产品回归；原 Stage 2 为 BLOCKED_NOT_RUN，不是测试失败。
- `manifest.json` 列交付有效载荷、字节数和 SHA-256，`SHA256SUMS` 再覆盖 manifest 和全部有效载荷，不包含自身。ZIP 自身摘要在包外交付。未上传本包到远端。
- 复核命令：在解压目录运行 `sha256sum -c SHA256SUMS` 和 `python3 -B test-results/V15/check_excerpts.py`。在固定修复提交的检出目录执行下列命令，环境 Python 3.12，单元测试仅标准库；使用新输出目录。`BUNDLE` 指解压目录，`COMPACT` 为指定原包，`OBJECTS` 为含两棵受测树的 Git 库。`CACHE` 可按 V15 说明定点获取；省略最后参数仅复算分片。YAML 复验另需 PyYAML 和 actionlint。

```sh
PR5_DIAGNOSTIC_SAMPLES="$OUT" python3 -B -m unittest discover -s tooling/ci -p 'test_pr5_*.py' -v
python3 -B tooling/ci/test_pr5_golden.py --replay "$COMPACT"
python3 -B "$BUNDLE/tests/pairing_check.py" "$PWD" "$OBJECTS" "$PAIR_OUT" "$CACHE"
python3 -B "$BUNDLE/tests/check_workflow.py" "$PWD" "$ACTIONLINT"
```

**交接**：请用户将此包及包外校验值转交 ChatGPT 独立复核。未授权新的正式执行；后续是否重新调度由主管复核后另行决定。

## 6. 包外校验（手机交付副本追加）

文件 `ZA-P0-PR5-BASE-HEAD-DIAG-001-FIX-001.zip`，189,005 B。SHA-256 `c5b01d63add1be877a196ba70c8c5bb6d5b9dfcf66b7636d6b854d2ef7aacaa1`。手机落盘回读：CRC 77/77；SHA256SUMS 76/76；manifest 有效载荷 75/75。
