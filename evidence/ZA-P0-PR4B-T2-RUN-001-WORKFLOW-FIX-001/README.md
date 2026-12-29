# ZA-P0-PR4B-T2-RUN-001-WORKFLOW-FIX-001｜主管复核交付

**[下载本轮合并 ZIP](<https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/refs/heads/evidence/za-p0-pr4b-t2-run-001-review-52574032342/evidence/ZA-P0-PR4B-T2-RUN-001-WORKFLOW-FIX-001/ZA-P0-PR4B-T2-RUN-001-WORKFLOW-FIX-001-52574032342.zip>)** · [ZIP 摘要](<https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/refs/heads/evidence/za-p0-pr4b-t2-run-001-review-52574032342/evidence/ZA-P0-PR4B-T2-RUN-001-WORKFLOW-FIX-001/ZA-P0-PR4B-T2-RUN-001-WORKFLOW-FIX-001-52574032342.zip.sha256>) · [逐项比较](<evidence/run-pair/comparison/comparison.csv>) · [人工复核原文](<evidence/run-pair/comparison/review.json>) · [新增用例第 150 行](<evidence/run-pair/candidate/out/discovery.stderr#L150>)

> **供 ChatGPT 主管独立复核。** Head 140/140、Candidate 141/141，两个测试退出码均为 0。比较脚本退出 1，唯一人工项为新增用例的 `details` 差异。这里是独立交付分支，不是执行分支，也没有触发新的测试。公开副本遮蔽了临时主机名与随机目录名，未变更测试名、行号、统计或退出码。

**执行已完成；Actions = `failure`，T2 = `NOT_GRANTED`。** 原事件校验已修复，唯一重执行已用完。两侧 unittest 均完整退出 0。原辅助脚本在比较阶段因 1 条人工复核项退出 1；不是环境失败，也不是测试失败。未修改脚本来消除人工项。以下为编码 AI 的执行记录，不代替主管裁决。

## 1. 两笔提交和远端回读

仓库 [giangnam728828-rgb/zichuan-assistant](<https://github.com/giangnam728828-rgb/zichuan-assistant>)，分支 [evidence/za-p0-pr4b-t2-run-001](<https://github.com/giangnam728828-rgb/zichuan-assistant/tree/evidence/za-p0-pr4b-t2-run-001>)。以下时间均为 Asia/Taipei（UTC+8），2026-12-30。

- 开工基线 `c3a0a07e74102c8cd97588577c1e931f066ed5b2`。此前 [Run 52567948380](<https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52567948380>) 在事件校验失败，未启动测试，未复用旧结果。
- 01:21:20 [Commit 1](<https://github.com/giangnam728828-rgb/zichuan-assistant/commit/960a747bb050307e82f503dbc30b64a4bfc81f9a>) `960a747bb050307e82f503dbc30b64a4bfc81f9a`，唯一父 `c3a0a07e74102c8cd97588577c1e931f066ed5b2`。仅 M [专用工作流](<https://github.com/giangnam728828-rgb/zichuan-assistant/blob/960a747bb050307e82f503dbc30b64a4bfc81f9a/.github/workflows/za-p0-pr4b-t2-run-001.yml>)、M [执行说明](<https://github.com/giangnam728828-rgb/zichuan-assistant/blob/960a747bb050307e82f503dbc30b64a4bfc81f9a/evidence/ZA-P0-PR4B-T2-RUN-001/README.md>)，0 A/D。01:21:51 前完成远端 ref、独立 fetch、原始字节回读；该 SHA 的 Actions Run 数为 0，父树无标记。
- 01:23:03 [Commit 2](<https://github.com/giangnam728828-rgb/zichuan-assistant/commit/20e1412bf6412cc9c45da85f4cf8d492bf21dae0>) `20e1412bf6412cc9c45da85f4cf8d492bf21dae0`，唯一父 `960a747bb050307e82f503dbc30b64a4bfc81f9a`。仅 A [EXECUTE-RUN-001-RETRY-001.txt](<https://github.com/giangnam728828-rgb/zichuan-assistant/blob/20e1412bf6412cc9c45da85f4cf8d492bf21dae0/evidence/ZA-P0-PR4B-T2-RUN-001/EXECUTE-RUN-001-RETRY-001.txt>)，0 M/D。远端 HEAD = Commit 2；01:28:21 再读相同。两次均为独立普通快进，27 个远端分支的三次采样仅指定分支改变。未操作 main、PR、其他 CI 或发布。
- [远端核验回执](<commits.json>)记录父链、路径、blob 与 6 次原始字节回读。[Runner Git 核验](<evidence/preflight/trigger.json>)核实实际触发 SHA、before、两层单父、逐路径差异和归档。C1 前的本地检查仅为 actionlint、8 个 shell、6 个 Python 块、触发与证据场景模拟；C2 推前只对本地真实 Git 对象做事件门禁检查，不在手机运行产品测试。

## 2. 输入与主机

- [原包](<https://github.com/giangnam728828-rgb/zichuan-assistant/blob/c3a0a07e74102c8cd97588577c1e931f066ed5b2/evidence/za-p0-pr4b-t2-run-001-inputs/T2-RUN-INPUTS.tar.gz>) 42,409 B，Git blob `20ffe881b3aa30dc41aec2fc47d55350a250f29e`。基线、两笔提交和 VM 工作区 SHA-256 均为 `fe9729bfebbeba0015e2a39950fa3974ce549af5126e5d38320e8f8c2fb95332`。无重传、重打包或替换。[六成员逐项长度与 SHA-256](<evidence/logs/packet.log#L1-L8>)。
- 被测 Head `f567728ac489115953ed7f110d2c3c39caaea68f`，不是执行分支 HEAD。Candidate 在相同 Head 上顺序应用原包 `00/head-to-v3.diff` 和 `00/v3-to-postfix-tests.diff`。全量清单：Head 8,888 文件，SHA-256 `e1e9a4a1baa880eac332d3c1929a2cd3530dcc127ecdaa05c314b44a031f5585`；Candidate 8,903 文件，`7d815443f1d4e5077f27ace279f14d85c0d1c249c079509fafd580c5b07c8758`。预检与运行两侧的清单及 Git 状态逐字节相同。见[清单日志](<evidence/logs/manifests.log>)。
- [原始锁、npm SRI 和 JS 记录](<evidence/preflight/original-js.json>)：锁整体 SHA-256 `9809a7a64fd5d40df441a30fb4407c037802162d75e8a8e39dc0ef2569bec2ab`；按锁定地址下载 30,916 B npm 包，先通过 SHA-512 integrity，后提取唯一原始 JS 48,449 B，SHA-256 `d6d3115d4584a236746929d654ede98a0bc365fa4247567ba110971657fd7f90`。
- [Run 52574032342](<https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52574032342>)，push / attempt 1，01:23:05–01:25:15；[Job 162673325225](<https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52574032342/job/162673325225>)。第 1–10 步成功，第 11 步 failure，12/13 取证和上传成功。24/25 的 post-action skipped 不是 unittest 的 skip。[Run 摘要](<run.json>) · [Job API 记录](<job.json>) · [执行阶段、逐步骤 outcome/conclusion](<evidence/status.json>)。
- **GitHub-hosted VM**：GitHub Actions 1000003478，Hosted Compute Agent，AWS us-east-1（Job 第 1 步），Runner 2.338.2；ubuntu-24.04 标准 x64，Ubuntu 24.04.5 LTS，镜像 `20261129.29.1`，Linux `7.0.0-1018-aws` x86_64，UID/EUID 1001/1001。Python 3.12.15，Node v24.22.1，npm 11.19.1。bash、GNU timeout、git、curl、xz、zstd、file、patch 等工具可用。见[主机日志](<evidence/preflight/host-provenance.txt#L1-L34>)和[结构化环境](<evidence/preflight/environment.json>)。工作流保留 4 个固定 Action SHA、只读 contents、不持久化凭据、不接入仓库 Secrets。未用 sudo 运行测试或安装软件，直接门禁检查镜像预装工具。省略固定版本 setup-python 的可选缓存管理器参数以关闭缓存。

## 3. 测试结果与日志（公开副本）

| 侧别 | discovery / wrapper 退出码 | 总数 | ok | 失败 | 错误 | 跳过 | 耗时 |
|---|---:|---:|---:|---:|---:|---:|---:|
| [Head](<evidence/run-pair/head/out/discovery.stderr#L182-L184>) | 0 / 0 | 140 | 140 | 0 | 0 | 0 | 10.810 s |
| [Candidate](<evidence/run-pair/candidate/out/discovery.stderr#L183-L185>) | 0 / 0 | 141 | 141 | 0 | 0 | 0 | 9.251 s |

[Head 包装记录](<evidence/run-pair/head/out/wrapper.json>)和[Candidate 包装记录](<evidence/run-pair/candidate/out/wrapper.json>)均为原始 `python3 -B -m unittest discover -s runtime/tests -p 'test_*.py' -v`，原脚本外层 `timeout -k 10 3600`，未修改内部 15 秒限制。两侧无异常签名、无记录到的 subTest 事件、无 `subprocess.TimeoutExpired:`；不推断未被 unittest 单列的成功 subTest 数。两侧日志各有 13 条 `ResourceWarning: unclosed file`（不含 tracemalloc 提示），警告和行号均保留，临时目录名已脱敏，非断言失败；未处理产品告警。

**新增用例原始证据**：[Candidate 第 150 行](<evidence/run-pair/candidate/out/discovery.stderr#L150>)，Head 不存在。对应[逐项 CSV 第 112 行](<evidence/run-pair/comparison/comparison.csv#L112>)。

```text
test_app_plugin_entry_is_nonempty_regular_file_before_archive (test_runtime_layers.LayerPackaging.test_app_plugin_entry_is_nonempty_regular_file_before_archive) ... ok
```

## 4. 为什么整个 Run 仍然是 failure

[对比结果](<evidence/run-pair/comparison/comparison.json>)：140 项原有用例均 `ok → ok`，唯一新增项 `ABSENT → ok`。没有缺失原用例、没有新增失败或跳过。[复核文件](<evidence/run-pair/comparison/review.json#L1-L14>)为 `blockers=[]`、`signature_review={}`、`manual_review` 仅含上述新增项，`acceptance=NOT_GRANTED`。原始 `root_causes` 提示按原文保留。

原包中 `04-python/run-pair.py` 第 63 行还会比较两侧 `details`。该用例在 Head 不存在，读取为 `None`，而 Candidate 为 `[]`，两者不相等。第 65 行的新增用例要求本身已满足，但第 67 行遇到非空人工复核表会退出 1。对实际两侧 JSON 复算，`details` 不同的集合正好是这唯一一项。见[原包中的脚本](<https://github.com/giangnam728828-rgb/zichuan-assistant/blob/20e1412bf6412cc9c45da85f4cf8d492bf21dae0/evidence/za-p0-pr4b-t2-run-001-inputs/T2-RUN-INPUTS.tar.gz>)（04-python/run-pair.py，第 60–67 行）、[标准输出](<evidence/pair.stdout>)、[错误输出](<evidence/pair.stderr>)、[辅助脚本退出码](<evidence/preflight/run-pair.exit>)。**这不是 T2 自动通过或授权继续重跑。**

## 5. 原始产物与本轮交付包是两个不同的文件

- [GitHub 原始 Artifact 18167207753](<https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52574032342/artifacts/18167207753>) · [元数据](<artifacts.json>) · [原件验包记录](<verification.json>) · [原始 42 项哈希](<original-artifact.sha256>)。原 ZIP 为 1,687,388 字节，SHA-256 `a007a1012fd4f3d6209eeb25100f8db18548d62973d262a658b183c2072fb676`。原件已核 GitHub 摘要、CRC、完整集合及 42/42 成员；平台保留至 2027-01-12 17:25:11 UTC，下载可能需登录。平台步骤完整控制台见 [Job](<https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52574032342/job/162673325225>)。
- 本轮合并包与 GitHub 展开版包含原产物全部 42 项的公开副本，另附报告、提交回执、API 记录、清单和本机检查日志。不嵌套未脱敏 ZIP，不含产品树、原始输入归档或手机工作区。38 项字节一致，另 4 项仅遮蔽两处临时主机名及两份测试日志中的随机临时目录名，见[哈希对照](<redactions.json>)。原件未被改写；本报告已将手机内的私有链接换成 GitHub 入口。
- [全部公开证据](<evidence/>) · [公开证据 42 项清单](<evidence/SHA256SUMS.txt>) · [全包文件清单](<SHA256SUMS.txt>) · [C1 推送](<local-checks/c1-push.log>) · [C2 推送](<local-checks/c2-push.log>) · [静态检查及模拟场景](<local-checks/static-verification.log>)。模拟输出不是 GitHub 测试结果。

解压后进入本报告所在目录，再执行：

```sh
sha256sum -c SHA256SUMS.txt
(cd evidence && sha256sum -c SHA256SUMS.txt)
```

原始摘要只校验原始文件；公开副本使用上述两层清单。验包成功不代替主管验收。唯一重执行已用完，不应再次触发。
