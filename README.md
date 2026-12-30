# ZA-P0-PR5-STAGE2-INDEPENDENT-VERIFY-003｜B 阶段恢复验证报告

**执行时间：** 2026-12-30 17:00–17:52 Asia/Taipei（UTC+8）  
**仓库：** `giangnam728828-rgb/zichuan-assistant`  
**固定 PR5 Head：** `5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22`  
**固定 PR5 Base：** `f567728ac489115953ed7f110d2c3c39caaea68f`  
**实际候选：** 独立副本 `/root/za-b-recovery.sg722y/candidate/`，等于固定 Head + FIX-001 两个本地未暂存修改；不是远端 PR 更新。  
**执行角色：** 本地只读/证据执行；**不签发 PR5、Phase 0 或任何 Stage 3 通过结论。**

> **先看结论：** Stage 2 本地合同、133 组原口径语义账、460 标签/822 边/DAG、35 项合同测试、真实 Route Guard 92/0 均有本轮本地证据。**Runtime Model W 的 434 个文件未完整跑完**（85 个文件报告失败、8 个运行中断、261 个未执行、80 个未报告；运行中 2 个测试零 CPU 静默挂起后由操作者停止）；**Flutter 同环境 Base/Head 对照 NOT_RUN**（本机无 Flutter/Dart SDK，四份 Push 原始 shard ZIP 字节不在本机）；**外部输入 0/7 READY**，`market_modules` 也无实物，`linux-guest-mounts` 真实 preflight 因 `unshare -Urm: Operation not permitted` 失败。详见下文分层矩阵与原始证据。

---

## 1. 固定对象与禁止项核对

- 实时 GitHub 只读（本次连接器，HTTP 200）：PR #5 **open / draft=true / merged=false**，5 个变更文件；Head `5b2a7e0f...`，配置 Base commit `f567728ac...`，Base 分支实际 tip 是 PR#4 的 `2e7f4fe807c172395c43503135e7789500e84e48`。`git merge-base` 本地核得 `f567728ac...`。已知 `f567728 → d76a9b2 → 2e7f4fe` 两笔堆叠差，违背自动改写；本次未改 PR5 Base、未 rebase/cherry-pick/force push。
- 三份封存树核对：`base` = `f567728...`、`before` = `5b2a7e0...`，两树干净；`fixed` = 同 Head + 两处未暂存；独立候选副本同样是同 Head + 两处未暂存。三树结束时均保持原状态，未写入封存目录。候选两文件 SHA-256：
  - `tooling/ohos/run-gates.py` `dd3e78db3372582cc3244e8e54f05cf755d929b063059cbf44564e35e91a1320`
  - `tooling/ohos/tests/run-gates.test.py` `5ae5a96d165f526ac99c590bfcd97efa439c0b42a6b5757d07662bd7555a27fd`
  - FIX 完整 diff `8428fb3cc86b9b7e70838fdc2220ec9e729e8a4d666e9086171355a111bbbac8`（只读自封存 FIX，未重现提交/推送）
- PR #5 Base/Head 5 文件范围复核：`source/base-head-compare.json`；实际 diff 仅 3 个 Workflow + `tooling/ohos/run-gates.py` + `tooling/ohos/tests/run-gates.test.py`；未发现新增堆叠漂移、未修改 `app/**`、`runtime/**` 产品、锁、Workflow、golden、断言或测试发现规则。
- 本轮**没有** commit/push/改 PR、没有合并/转 Ready/Release/Tag/APK、没有改 Branch Protection/Rulesets/Required Checks、没有启动 Stage 3；远端写入为 NONE。所有运行均在独立候选副本/仓库外临时输出中完成，完成后候选副本只保留两处本地 FIX 修改。

## 2. 分层结果矩阵

| B 项 | 结果 | 关键事实 |
|---|---|---|
| B-1 原 133 组语义账 | **PASS（静态源码语义复核）** | `133` distinct：**34 KEEP / 99 REMOVE / 0 UNRESOLVED**；120 组收到 common 目标 env 注入、13 组为 argv 路径；99 组闭包内 0 目标读取；额外 20 个 `STAGE2_EXTRA_PREFIX_READERS` 单列且与原 133 不重叠。 |
| B-2 六项 Artifact + `rg-inputs` | **静态已核；live NOT_RUN；每项 live 失败阻断 NOT_RUN** | 6 行 `STAGE2_ARTIFACT_CONSUMER_GROUPS` + 1 行 `rg-inputs → android-targets`；6 个 consumer 真实读取 target artifact，grep 五模式另读 `rg-inputs` 产物；direct needs 已对固定计划核对；**每项 live 失败链未实跑，不用通用负例替代七项**。 |
| B-3 注册计划/完整图/合同 | **PASS（本地）** | 三份计划各 460 唯一标签（437 formal + 23 internal）；边 **761→802→822**，目标直接边 **73→114→134**；无重复、缺依赖、自环、环、非前置；固定实际直接边集合与声明对称差 0；原 99 非消费者 0 误加。合同脚本 **35/35**（含 10 项 Stage2）exit 0；py_compile exit 0；`git diff --check` exit 0。 |
| B-4 模型 W 434 `.test.mjs` | **NOT_COMPLETED** | 434 发现并作为 `node --test --test-concurrency=2` 参数传入；85 个文件完成并报告失败，8 个 `Interrupted while running`，261 个终止时 pending flush（未执行，不算失败），80 个未报告/未启动；0 个文件成功。操作者在约 13 分 27 秒停止（两个静默进程占用并发槽；非 90 分钟 Workflow 超时）。 |
| B-5 真实 Route Guard | **PASS（本地 arm64 host）** | 原脚本 `run-guard-tests.sh <dsh-prefix> --guard patched` exit 0；`route guard: 92 passed, 0 failed`；title-cache stat regression 8 项通过；host bind `127.0.0.1:38181` 观察到，临时树运行中存在、退出后清理为 0；stderr 0 字节。 |
| B-6 Flutter Base/Head 同环境配对 | **NOT_RUN / UNRESOLVED** | 本机无 `flutter`/`dart`；bounded search 未找到 Flutter 3.50.1/Dart SDK；四份 Push shard ZIP 仅 API 元数据、无本地字节；Base 0/4、Head 0/4，配对测试 0；不宣称任何 baseline 分类或 Flutter 全绿。 |
| B-4/5 环境准备 | **完成本地工具链** | 新鲜 `npm ci`（594 包，exit 0，锁 SHA `9809a7a6...`）与 `patch-dsh`（154 个补丁，exit 0）在独立 `dsh-prefix`；Node `v24.22.1`（arm64）。 |
| B-7 外部输入/既有阻断 | **BLOCKED** | `gate-inputs.json` 无实物；7 项外部输入 0/7 READY；`market_modules` 缺失；`linux-guest-mounts` 实测 exit 1 / 24 项中 9 项 namespace 失败，`unshare -Urm` 返回 `Operation not permitted`；`Gates.internal()` 同步无超时/隔离与 `market-inputs` 父目录静态阻断保留。 |
| B-8 交付/分类 | **已交付本地证据** | 原始日志、计划/边集、合同日志、Runtime 日志/逐文件分类、Route Guard host 脱敏日志、Flutter/输入阻断证据、CI artifact 元数据对账与本清单。 |

**明确未签发的标签/状态：** `PR5_WORKFLOW_RUNTIME_NODE_PASS` 未达成；`PR5_FLUTTER_BASELINE_CLASSIFIED` 未达成；`PR5_AGGREGATE_NOT_PASS` 仍成立；`BLOCKED_STACKED_BASE_DRIFT` 仍成立。本地 Stage 2 合同/语义账可标 `PR5_STAGE2_CONTRACT_PASS`（仅指本报告已列合同与静态语义层，含 B-2 live failure NOT_RUN 的明示限制）；**B 整体、PR5、Phase 0 不宣布通过。**

---

## 3. B-1｜原 133 组依赖追踪与语义复核

主交付：

- [common-env-closure.csv](evidence/stage2/common-env-closure.csv) — 133 行、133 distinct；每行含 Base/原 Head/候选 needs、增删边、mode/kind/site、入口、闭包文件数、注入的目标 env、有效目标 env、argv、消费点、verdict、理由、证据文件与 SHA-256。
- [common-env-closure.md](evidence/stage2/common-env-closure.md) — 同账本可读版（34 KEEP 逐行消费点 + 99 REMOVE 逐行闭包）。
- [common-env-closure-summary.json](evidence/stage2/common-env-closure-summary.json) — 计数与声明名单摘要。
- [registration-133.json](evidence/stage2/registration-133.json) — 从新计划抽取的 133 组完整注册字段。
- 133 个逐组证据文件：`evidence/stage2/witnesses/keep-*.json`（34 个）与 `removal-*.json`（99 个）；每个包含入口/闭包列表、目标读取命中、消费点、source SHA-256。
- 扫描原始输出与索引：`scan_semantic4.stdout/stderr`、`semantic-scan4.json`、`target-ref-files.txt`。

**方法口径与结果：**

1. 只取原 `declared-133-REGISTRATION-ONLY.csv` 的 133 个 label；**不把额外 20 个混入**。20 个已由 FIX 审结的消费者在 [extra-20-disjoint.json](evidence/stage2/extra-20-disjoint.json) 单列，均 `in_original_133=false`。
2. 原 133 中 **120 组**由 `common()` 注入 `OHOS_TEST_POCESS_PREFIX` / `OHOS_TEST_DSH_PREFIX` / `DSH_TEST_PREFIX` / `DSH_LIFECYCLE_TEST_PREFIX` 等目标值（其中 `OHOS_TEST_BASE_PREFIX` 明确指向 `<IN>/android_pristine`，未用来判 KEEP）；另 **13 组**是 argv 目标路径组（8 个 `git-*`、`host-startup`、两个 `publication-fuse-*`、`publication-kill`、`publication-scanners`），不在 common 注入上做消费推断。
3. 对每组扫描：注册入口 test/script、静态 import 闭包、以及扫描到的路径/字符串引用脚本，匹配**实际合并后的有效目标 env key** 与 literal `targets/ohos-prefix`；`OHOS_TEST_BASE_PREFIX` 不计。
4. **34 KEEP** 均有 path:line 消费点，例如：
   - `git-*`：`run-git-tests.py:30/42` 真实解析 `args.prefix` 并构造 child env；oracle/worker 子测试在 `git.test.mjs:20`、`process-git-integration.test.mjs:17` 从目标前缀 require；
   - `host-startup`：`host-startup.py:38/45/46` 读取 `--dsh-prefix` 构造目标 DSH bin 入口；
   - lifecycle 组：`lifecycle-budget.test.mjs:10`、`lifecycle-engine-fixture.mjs:11`、`lifecycle-host-http.test.mjs:16`、`lifecycle-transport.test.mjs:14` 等直接读取目标 env 并 require/import；
   - `net-test-*`、`process-test*`：shell 先读取目标 env，再运行实际读取 `OHOS_TEST_DSH_PREFIX`/`OHOS_TEST_POCESS_PREFIX` 的子测试；
   - `publication-installed-*`：`load-internals.mjs:10` + test 调用链；`publication-fuse-*`/`kill`/`scanners`：脚本直接读取 `--prefix`/`arg.prefix` 的目标产物。
5. **99 REMOVE**：所有 99 组在其入口/静态 import/匹配路径闭包内，对有效目标 env key 和 `targets/ohos-prefix` 的命中数均为 **0**，且无 argv 目标；因此是 `REMOVE`，不是把 common 注入当消费。每组有 `removal-*.json` 闭包清单与 SHA-256；闭包最小 1、最大 155，无缺失入口文件。
6. 从 CSV 重新解析得到 **KEEP 34 / REMOVE 99 / UNRESOLVED 0**，与从原名单逐行算出的原口径一致；不把 20 个额外消费者混入原 133。`extra-20` 断言 `STAGE2_EXTRA_PREFIX_READERS` 与原 133/6 清单互斥（见 [graph-independent.json](evidence/stage2/graph-independent.json) 的 `orig133`/`direct` 字段）。

**边界：** 这是静态源码语义与注册 argv/env 复核，不是 133 组运行通过证明；所有真实未执行测试仍按 B-4/5/6 单列。

## 4. B-2｜六项 Artifact 依赖与 `rg-inputs` 直接依赖

- 数据表：[artifact-dependencies.csv](evidence/stage2/artifact-dependencies.csv)（6 行 `ARTIFACT_6_CONSUMER` + 1 行 `RG_INPUTS_DIRECT`）。
- 6 个 consumer：`output-utf8`、`grep-description-jit`、`grep-description-strict`、`grep-description-android-old-env`、`grep-description-linux-old-env`、`grep-description-openharmony-no-marker`。
- 真实生产者/写读链：
  - `android-targets`（`run-gates.py:629`）调用 `current-android-targets.py`，经 `:144-151` 克隆 pristine 到 `targets/ohos-prefix`、`:181-187` 运行 OH patch，写出目标前缀。
  - `output-utf8`（`run-gates.py:696`）把 `<OUT>/targets/.../@deepseek-ai/dsh-subprocess-local/lib/output.js` 作为 `DSH_OUTPUT_COLLECTOR_TEST_MODULE`，测试在 `output-utf8.test.mjs:11-17` 读取路径、SHA 并 import。
  - 五个 `grep-description-*`（`run-gates.py:744-749`）把目标前缀 `M6_PROVIDER_PREFIX`、目标后像 `M6_DESCRIPTION_AFTER` 和 `rg-inputs` 产物 `M6_DESCRIPTION_BEFORE` 交给 `process-rg-description.test.mjs`；测试在 `:20-28` createRequire/import 注册、`:45-46` 读取两文件。
  - `rg-inputs`（`run-gates.py:708-741`）从 `prefix()/relative` 复制目标文件到 `grep-description-before` 并逐层反打补丁（`:718` copy2，`:727/:734` SHA 边界检查）；它的 `needs` 为 `android-targets;prepared-inputs`。
- 固定计划实际直接边：`output-utf8` = `android-targets;prepared-inputs`；五个 greps = `android-targets;rg-inputs`；`rg-inputs` = `android-targets;prepared-inputs`；Base→原 Head 新增 6 个 artifact consumer 的 `android-targets` 边 + `rg-inputs` 一条（与 `34+6+1=41` 吻合）。
- **失败阻断：** 代码层在 `tooling/ohos/run-gates.py:298-300`（`Gates.run`）和 `:394-396`（`Gates.internal`）检查每个 declared need 必须为 `PASS`；失败或缺失在构造命令/`Popen` 前抛 `Blocked`，状态为 `BLOCKED_NOT_RUN`、`exitCode=None`。**未声称七项逐项 live failure 已运行**：表中明确 `NOT_RUN_STATIC_BASIS_ONLY`；合同测试中的两个通用负例已跑（`test_producer_failure...` / `test_missing_producer_record...`），但**不替代七项逐条失败链**。这是 B-2 的明确未完成限制。

## 5. B-3｜固定候选注册、完整边集、DAG 与合同

- 身份：Base `f567728...` / tree `61890f8a...`；原 Head `5b2a7e0...` / tree `4eb8e88d...`；固定候选同 Head + 两处未暂存。计划源 SHA-256记录在 `evidence/plans/*.json` 的 `sha256` 字段；新采集原始输出与退出码 `evidence/plans/*.exit` / `*.stderr`。
- 独立脚本 `audit_plan.py` 结果（[graph-independent.json](evidence/stage2/graph-independent.json)）：
  - 三份计划都 **460 rows = 460 unique labels**（437 formal + 23 internal）。
  - 边集：Base **761**、原 Head **802**、固定候选 **822**；新增/删除/不变：Base→原 Head `+41/-0/761`，原 Head→候选 `+20/-0/802`，Base→候选 `+61/-0/761`。
  - `android-targets` 直接边：Base **73**、原 Head **114**、固定候选 **134**。固定候选与声明集合（73 原边 + 34 prefix + 6 artifact + `rg-inputs` + 20 额外）对称差 **0**；原 99 非消费者误加 **0**；20 额外与 34/99/6 及 `rg-inputs` 互斥。
  - 无重复标签、重复边、缺依赖、自环、环、非前置；Kahn 拓扑覆盖 460。
  - 边集与差异文件：`stage2/old-edges.csv`、`new-edges.csv`、`head-before-fix-edges.csv`、`edge-diff.csv`、`edge-diff-base-to-before.csv`、`edge-diff-before-to-fixed.csv`；旧/新计划 `old-registration-plan.json` / `new-registration-plan.json`（另有 `head-before-fix-registration-plan.json`）。
- 合同测试（独立候选副本，raw 输出 `evidence/validation/run-1/`）：
  - `python3 -m py_compile tooling/ohos/run-gates.py` → exit 0，stdout/stderr 0 B。
  - 指定模块入口 `python3 -m unittes tooling/ohos/tests/run-gates.test.py -v` → exit 1，`ModuleNotFoundError: No module named tooling.ohos.tests.run-gates`；仅保留为入口限制，**不是合同执行**。
  - 仓库标准入口 `python3 tooling/ohos/tests/run-gates.test.py -v` → **35 tests OK, exit 0, 0 fail/error/skipped**；其中 `Stage2DependencyClosureContract` **10 项**（34 原合同 + FIX 1 项回归）。raw 日志 [contract-tests.log](evidence/stage2/contract-tests.log)、stdout [contract-tests.stdout.log](evidence/stage2/contract-tests.stdout.log)、摘要 [contract-test-summary.json](evidence/stage2/contract-test-summary.json)。
  - 两项负例通过且 stdout 显示 `BLOCKED_NOT_RUN prefix-consumer`：`test_producer_failure_blocks_consumer_without_executing_it`（producer FAIL；consumer 未执行；marker 不存在；exitCode None），`test_missing_producer_record_is_blocked_not_pass`（无 producer 记录时 BLOCKED；无 stdout 文件）。合同测试内含断言，不是仅捕获异常。
  - `git diff --check`（候选副本）exit 0；`git diff --check` 源树/交付外记录见 `stage2/git-diff-check.json`。

## 6. B-4｜模型 W：Runtime 434 个 `.test.mjs`

- Workflow 发现规则只读核对：`find runtime/tests -type f -name '*.test.mjs' -print0 | sort -z`，完整 434 列表（SHA-256 在 `evidence/runtime-node/test-discovery.sha256`；root 198 + OHOS 231 + direct 5 的只读计数可用该项核对）。本轮与 Workflow 一致，未改测试集合/断言/发现规则。
- 固定工具链（[node-toolchain.json](evidence/runtime-node/node-toolchain.json)）：
  - Node `/opt/node/bin/node` **v24.22.1**，SHA-256 `c8c57216...`；
  - 新鲜 `npm ci --prefix evidence/runtime-node/dsh-prefix` 使用固定 `runtime/locks/dsh-0.2.2-rc.1/package.js`+`package-lock.json`，加 594 包，exit 0；`patch-dsh` 应用 154 补丁，exit 0；锁 SHA `9809a7a6...`，`cordis-plugin-loader` SHA `2d41405f...`。
- 执行命令：`node --test --test-concurrency=2 <434 files>`；执行目录独立候选副本；记录开始/结束 UTC、原始 exit 1 及完整 stdout/stderr 合本 [full-node.log](evidence/runtime-node/full-node.log)（337,838 B）。
- **真实分类**（[test-results.json](evidence/runtime-node/test-results.json) + [test-results-files.csv](evidence/runtime-node/test-results-files.csv) + [failure-summary.csv](evidence/runtime-node/failure-summary.csv)）：
  - **COMPLETED_FAIL = 85**：有 file-level 计时摘要并完成的失败文件；失败原因码统计（含 8 个 interrupted 行，合计 93 条摘要）：`ERR_INVALID_ARG_TYPE` 43、`ERR_ASSERTION` 23、`ERR_MODULE_NOT_FOUND` 8、`ERR_INVALID_MODULE` 1、`ERR_OHOS_LIFECYCLE_PROTOCOL` 1、无 code 17（以上合计 93 条失败/中断摘要，逐行见 failure-summary.csv）。
  - **CANCELLED_OR_INTERUPTED_WHILE_RUNNING = 8**：Node 日志的 `Interrupted while running` 8 文件：`lifecycle-independent-activity`、`lifecycle-jobs-retirement`、`lifecycle-journal`、`lifecycle-native-reader`、`lifecycle-platform`、`lifecycle-tool-budgets`、`lifecycle-transport`、`linux-activity`。其中 `lifecycle-independent-activity` 和 `linux-activity` 子进程零 CPU 静默约 13 分钟；操作者在 `2026-12-30T09:40:04Z` 向已核实的测试进程发送 SIGTERM 后停止（不是 Workflow 90 分钟 timeout；这两个停滞文件和 6 个已中断文件均保留原样，不伪造通过）。
  - **NOT_EXECUTED_PENDING_FLUSH_PRINTED_FAIL = 261**：终止时 Node 打印的无计时 `✖` pending 刷出行（`Promise resolution is still pending...`）；这些**不是已执行测试的失败**，列入未执行。
  - **NOT_STARTED_NO_REPORTED = 80**：434 发现列表中完全没有 file-level 报告的文件（未启动/未报告）。
  - 合计 85+8+261+80 = **434**；成功文件 **0**。因此不能标记 `PR5_WORKFLOW_RUNTIME_NODE_PASS`；旧 CI/旧 428 覆盖不作为本次 Model W 证据。

**可复核入口：** `evidence/runtime-node/test-results.json`、`test-results-files.csv`、`failure-summary.csv`、`full-node.log`、`test-discovery.txt`、`test-discovery.sha256`、`node-toolchain.json`、`dsh-pathes.json`/`dsh-patch-target.json`、`npm-ci.log`、`dsh-prefix-inventory.tsv`。

## 7. B-5｜真实 Route Guard

- 执行命令：`bash runtime/tests/run-guard-tests.sh evidence/runtime-node/dsh-prefix --guard patched`（在独立候选副本；真实 DSH web host，未改脚本/断言/Workflow）。
- 主运行 `evidence/runtime-node/route-guard/`：start `2026-12-30T09:33:09Z`，end `09:33:28Z`，**exit 0**；`== route guard: 92 passed, 0 failed`；`title-cache-stat-regression` 8 项通过；最终 `PASS patched`；stderr 0；包含实际 HTTP 正/负路由、Cookie/Origin/Host 拒绝与 101 WebSocket 等输出。
- 补采 `evidence/runtime-node/route-guard-3/`：同脚本同参数，exit 0；host 日志脱敏首行 `dsh web: http://127.0.0.1:38181/?token=<REDACTED>`，观测到 `127.0.0.1:38181` 绑定；运行中临时树存在，退出后 `temp_dirs_remaining_after_exit=0`；stderr 0；92 passed / 0 failed；`PASS patched`。
- 另保留 `route-guard-2/`：仅观察包装器自身在临时文件 race 下退出，项目 Route Guard stdout 仍为 92/0/PASS patched；不作为启动/清理证据，临时 token 已脱敏/移除。完整总结见 [route-guard-summary.json](evidence/runtime-node/route-guard-summary.json)。
- **范围：** 这是本机 arm64 host + 固定修补 DSH prefix 的 Route Guard；不是 Android/PRoot/vivo 真机验收，不改变 `ANDROID_RUNTIME_NOT_RUN`。

## 8. B-6｜Flutter Base 与 Head 同环境对照

- [fluter/status.json](evidence/flutter/status.json)：`NOT_RUN_UNRESOLVED`；Base 0/4、Head 0/4、paired test IDs 0；classification `UNRESOLVED_NOT_RUN`。
- [comparison.csv](evidence/flutter/comparison.csv)：没有 test ID 行，只有 `__ALL_TESTS__` 的 NOT_RUN/UNRESOLVED 行；未伪造 filenames。`fluter/base/status.json` 与 `fluter/head/status.json` 记录两侧。
- 环境实测：PATH 无 `flutter`/`dart`；bounded search `/sdcard/Download`、`/root/workspace`、`/opt`、`/usr/local` maxdepth 5 未找到 SDK；四份 Push shard ZIP 只有 API 元数据（ids `17961425923`、`17957209193`、`17957707303`、`17957472420`），本机无原始 ZIP 字节（详见 `ci/original-run-artifact-integrity.json`）。
- 原 PR5 Workflow/CI 的 Push `52063489946` failure、PR `52063494760` cancelled（Flutter 1/2/3 failure、0/4 cancelled）；这是历史 CI 元数据，不是 Base/Head 同环境实验。旧“Base 91 failures”不当作本轮配对结果；不改 `app/**`、golden、断言或 Workflow。`PR5_FLUTTER_BASELINE_CLASSIFIED` **未达成**。

## 9. B-7｜外部输入、market_modules 与既有阻断

- [inputs/readiness.json](evidence/inputs/readiness.json)：`BLOCKED_NO_GATE_CONFIG_NO_ACTUAL_INPUTS`；bounded search `inputs/readiness-search.txt` 未发现实际 `gate-inputs.json` 或实际输入目录。
- 7 项（`android_baseline`、`fetch_node`、`embedding_har`、`lifecycle_before_route`、`node_source`、`path_provider_source`、`tinyemu_source_archive`）均为 **NOT_READY / BLOCKED_NO_ACTUAL_INPUT**；没有构建或伪造缺失输入；`gate-inputs.example.json` 只作名称定义，不作实物证据。`0/7 READY` 是本轮真实检索结果，不是照抄历史。
- `market_modules` 为独立输入；实际缺失/未 READY，不并入 7 项计数。
- `linux-guest-mounts` 真实测试：`python3 -B tooling/ohos/tests/guest-mounts.test.py --source runtime/ohos/linux/guest-agent.py --output ...`；exit **1**；15 项 validation 通过，9 项 namespace 失败，child stderr `unshare: unshare failed: Operation not permitted`；直接 `unshare -Urm /usr/bin/true` 也 exit 1 同码。证据 `inputs/linux-guest-mounts/**`。不声称 userns/mount 可用。
- 既有静态阻断保留：
  - `Gates.internal()` 同步直接调用 action（`run-gates.py:389-405`），无 timeout/进程隔离；本轮不扩大修改。
  - `market-inputs`（`run-gates.py:1709-1712`）直接 symlink `s/market/node_modules`，候选无 `market` 目录，父目录/输入缺失但保留原代码，未实跑该组、未顺手修。
  - `OHOS_TEST_BASE_PREFIX` 指向 `<IN>/android_pristine`，不是目标前缀；不据它加 `android-targets`（B-1 已验证）。

## 10. B-8｜CI 工件、历史运行与禁止边界

- 当前 GitHub 只读：PR #5 Open / Draft / Unmerged；Head `5b2a7e0...`；Base commit `f567728...`；PR #4 tip `2e7f4fe...` 比 Base 多数两笔；已知 `BLOCKED_STACKED_BASE_DRIFT`，未改基线或 rebase。
- 两套历史 run（不是本次 B 重跑）：Push `52063489946` = completed/failure；PR `52063494760` = completed/cancelled；DSH Suite 与 Android smoke success；Flutter shards 1/2/3 failure、0/4 cancelled；Runtime Node cancelled、route-guard skipped；aggregate failure。历史 job 详情在 `ci/original-checks.json`（来自旧 GraphQL 转述，不冒充当前新执行）。
- 本次当前 API artifact 元数据对账：Push 7 项 + PR 7 项均已核实名称/大小/digest/expired=false；但**原始 ZIP 字节未取得**（不把元数据当字节核验）：[original-run-artifact-integrity.json](evidence/ci/original-run-artifact-integrity.json)、[run-refresh.json](evidence/ci/run-refresh.json)。四份 Push shard（0/1/2/3）ID 和 digests 已记录；raw ZIP 未验证。
- 未执行任何远端写入；未修改产品、测试、Workflow、锁、外部输入、Branch Protection/Rulesets/Required Checks；未合并/Ready/Release/APK；未启动 Stage 3。Secret 扫描见 [secret-scan-report.json](evidence/secret-scan-report.json)（hits 0；route-guard token 已脱敏）。

## 11. 失败 / 取消 / 跳过 / 未执行分类总表

| 对象 | 状态 | 数量/说明 |
|---|---|---:|---|
| Stage 2 原 133 语义账 | PASS（静态） | 34 KEEP / 99 REMOVE / 0 UNRESOLVED；20 extra 单列 |
| Stage 2 合同测试 | PASS | 35/35（含 10 项 Stage2）；2 个通用负例 PASS；模块入口 exit1 单独记录 |
| 三计划/DAG/精确集 | PASS | 460 unique；761/802/822；73/114/134 direct；0 缺/环/自环/非前置；0 非消费者误加 |
| 6 Artifact + rg-inputs live failure | **NOT_RUN** | 仅静态代码链与 direct needs；不替代七项 |
| Runtime 434 模型 W | **NOT_COMPLETED** | 85 完成失败 + 8 中断 + 261 pending 未执行 + 80 未报告；0 成功；operator SIGTERM at 13m27s |
| Route Guard（host） | PASS | 92/0 + title-cache-stat 8；exit 0；bind/cleanup 已采 |
| Flutter Base | NOT_RUN | 0/4；SDK 缺失；无 ZIP 字节 |
| Flutter Head | NOT_RUN | 0/4；同上；paired 0 |
| 外部输入 7 项 | BLOCKED | 0/7 READY；无 gate config |
| market_modules | BLOCKED | 独立输入缺失 |
| linux-guest-mounts preflight | FAIL | exit 1；unshare Operation not permitted；9/24 namespace fail |
| Gates.internal timeout/isolation | BLOCKED | 既有阻断未改；属 Stage 2 范围外 |
| stacked base drift | BLOCKED | 已知两笔；未自动消除 |
| aggregate required gates | NEVER PASS | `PR5_AGGREGATE_NOT_PASS` + 历史 run aggregates failure |

## 12. 未完成/未知（保留原状态，不代填）

1. B-2 七项（6 artifact + rg-inputs）的**逐项 live producer-failure/missing-record** 未运行；仅静态 `Gates.run/internal` 前置阻断链 + generic contract negatives 已运行。
2. B-4 模型 W 未完成：85 个完成失败、8 个中断、261 个 pending 未执行、80 个未报告；不能以 85 或 428 当 434 全量结果；没有单文件通过证据。
3. B-5 只覆盖 host arm64 Route Guard；Android/PRoot/vivo 真机仍 `NOT_RUN`。
4. B-6 Flutter 同环境 Base/Head 对照未执行（无 Flutter 3.50.1/Dart SDK、无四份原始 shard ZIP 字节）；`UNRESOLVED_NOT_RUN`。
5. B-7 七项外部输入与 market_modules 无 gate 配置/实物；`linux-guest-mounts` preflight 失败；环境/输入阻断未解决。
6. PR #5 stacked Base 仍落后 PR #4 两 commits；未 rebase/未改 Base、未合并；`PR5_AGGREGATE_NOT_PASS`。Stage 3/Phase 1 未启动；Phase 0 不关闭。

## 13. 停止与交接

本报告和全部本地证据已提交；SHA-256 清单见交付根 `SHA256SUMS.txt`。**等待 ChatGPT 主管独立审计；不自行宣布 PR5 通过、B 整体通过、Flutter 分类完成或 Phase 0 完成。** 所有真实未完成项按上节保留原状态，禁止把本报告中的本地 PASS 层次改写成完整 CI/PR5/设备通过。
