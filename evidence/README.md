# ZA-P0-PR5-STAGE2-RECOVERY-004｜方案 1 复核报告

2026-12-30（Asia/Taipei） · ZA-MASTER-001 / Phase 0 / PR5 Stage 2 · 编码 AI 交付，待 ChatGPT 独立复核

**限定结论：七项直接依赖的阻断行为在本地受控条件下已实证。云端验证仍未运行。没有申请 RUNTIME_NODE_TESTS_PASS，没有签收 B、PR5 或 Phase 0。**

按用户本轮追加决定：只用现有入口，GitHub 只读，源码及规划结论标记 `STATIC_VERIFIED`，云端专属实验标记 `CLOUD_NOT_RUN`，缺少所需原件的输入标记 `BLOCKED_INPUT_MISSING`。下表中“实测”不指 Ubuntu 实跑。本包是本地证据，不是新 GitHub 分支或 CI artifact。

|事项|本次实际做了什么|尚不能成立的结论|
|---|---|---|
|七项依赖|7 个标签、14 条直接边、每边 2 次，共 28 次；全部消费者 `BLOCKED_NOT_RUN`，哨兵触发 0|不是 7 个产品负载通过；没有运行真实产物构建|
|Runtime|锁、目标集、跟踪文件静态核对：154 项、434 文件|`CLOUD_NOT_RUN`，无云端身份、prefix、链接、进程、原始流或退出码|
|Flutter|Base / Head 原 Python 规划器各 4 份规划相同：每侧 1,297 个文件、163 个目标|`CLOUD_NOT_RUN`，真正分片各 0/4；未配对 ID、堆栈或 golden|
|Guest Mounts|静态核对 15 项参数检查、9 项 namespace 检查及 CLI 差异|`CLOUD_NOT_RUN`，preflight 和 24 项均未执行，不认定云端拒绝|
|外部输入|7 项均做来源核验；5 份原始材料已取得并验字节；2 项缺合格交付；另缺 market|无实际配置，已配置 READY 0/7。原件存在、格式和云端可用是三件不同的事|

## 1. 基线与远端

- 仓库 `giangnam728828-rgb/zichuan-assistant`。PR5 固定 Base `f567728ac489115953ed7f110d2c3c39caaea68f`；Head `5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22`；Head 唯一父提交 `c07328807fd9217733b3e2975b607874b5db0c2d` 不是 Base。
- GitHub 连接器 REST 和 GraphQL **query** 核实：PR4 / PR5 均 OPEN、Draft、未合并，15 / 5 个文件。PR5 API 的比较点仍是固定 Base，但其目标分支 tip 是 PR4 `2e7f4fe807c172395c43503135e7789500e84e48`，经 `d76a9b2…` 比比较点多两笔，`BLOCKED_STACKED_BASE_DRIFT` 保留。复查 main、保护中的 refs 和旧证据分支未见变化。没有触发、新建或编辑 Workflow，未推送、未改 PR、未改保护、未发布。
- 历史 Push [52063489946](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52063489946)＝FAILURE；PR [52063494760](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52063494760)＝CANCELLED；两次 Runtime 均 CANCELLED、Flutter 0 取消 1–3 失败、aggregate 均 FAILURE。`PR5_AGGREGATE_NOT_PASS` 不变。以上来自本次只读复查的历史 check suites，不是本次跑次。003 的历史 artifact 清单仅是元数据，未取得或认证历史原始 ZIP/失败日志字节。
- 003 证据分支 `evidence/za-p0-pr5-stage2-recovery-003-20261230` 仍指向 `7fa7189a7f703c0d21033f9c4f327a09262d14b5`；旧本地 ZIP 摘要 `8ca2ff80e14bec70e37fcb2a926b5b5cbd95b225e3ef4e73b9b527455804344f`，未覆盖。003 的手动中断、旧手机上的 unshare 失败均非本次结论。
- FIX-001 只在独立候选。核对 8,889 份跟踪文件，除两处外逐一对上 Head blob；两处分别为 `dd3e78db3372582cc3244e8e54f05cf755d929b063059cbf44564e35e91a1320` 和 `5ae5a96d165f526ac99c590bfcd97efa439c0b42a6b5757d07662bd7555a27fd`；完整 `--full-index --binary` diff 摘要 `8428fb3cc86b9b7e70838fdc2220ec9e729e8a4d666e9086171355a111bbbac8`。独立副本目录 0555、文件 0444/0555，前后全量清单一致；这是权限位和哈希复核，不声称有内核只读沙箱。
- 证据：[API 选录](baseline/github-selected.json)、[复查](baseline/final-refs.json)、[补充对象](inputs/additional-api-objects.json)、[执行前](baseline/before.json)、[执行后](baseline/after.json)、[候选全清单](baseline/candidate.sha256)、[完整候选差异](reference/fix001.full-index.diff)。连接器字段为选录，非原始 HTTP 抓包；无匿名访问额度时沿用现有 GitHub 连接器，不读取任何凭据。可按 [Head 树](https://github.com/giangnam728828-rgb/zichuan-assistant/tree/5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22) 对照。

## 2. 云端入口与 Runtime 434

[本机记录](cloud/local-only.json) 是 Android 16 内核 aarch64，虽本地 Node 为 24.22.1，也不是合规 Runner。连接器显示目标仓库当前账号 Codespaces 为 0；无已提供的可控云端 Shell。Actions 中 ID 468824031 有登记，但固定 Base 与默认分支查询不到 PR5 工作流文件。即使在 Head 查看，[原 Workflow](cloud/original-workflow.txt) 第 12–21、146–215 行也只有同 ref 的 dispatch、事件 SHA checkout 和固定步骤，不提供任意脚本或 Base SHA 输入。用户决定沿用现有入口只读核验，因此未发调度或重跑请求。不能把此限制说成所有云端均无权限。

原 Workflow 使用 `ubuntu-24.04`、Node 24.22.1、两份固定锁、`npm ci --prefix`、`patch-dsh --target android`、`GITHUB_ENV` 和根链接。固定锁 SHA-256 `9809a7a64fd5d40df441a30fb4407c037802162d75e8a8e39dc0ef2569bec2ab`，锁内 DSH 0.2.2-rc.1。Android 154 个选项唯一，顺序与 series 筛选一致。对所有跟踪文件逐个核实普通文件类型，再以路径及后缀选取、按字节排序，得到静态 434 项；不等于完成 prefix 后的文件系统发现。原第 192 行仅断言大于 0，第 194 行合并两流；没有本轮要求的四项显式链接检查、两次 node 打印、等于 434 的强断言及逐进程采样。

[状态及锁](runtime/scope.json) · [154 项顺序/摘要](runtime/android-patch-order.csv) · [434 项逐文件未跑表](runtime/inventory-static.csv)。两份旧停滞文件 `lifecycle-independent-activity.test.mjs`、`linux-activity.test.mjs` 仅标 WATCH，无新 PID、CPU、等待状态、开始或退出时间。没有启动或提前中止 Node 测试，未知退出码为空，未创建冒充原始流的空文件。

**模型 W 与模型 G 不等价。** W 直接发现 `.test.mjs`，G 使用 `android-targets` 产出的 OHOS 前缀、专用 env 与 mode。固定 W 步骤没有显式给出 `DSH_OUTPUT_COLLECTOR_TEST_MODULE`、对应摘要或 `M6_DESCRIPTION_MODE` 等；相关现有测试在加载阶段即有要求。这是执行风险，不是本次失败记录，也不建议通过更改发现规则或断言消除。

## 3. 七项阻断实验

[逐项矩阵](chains/live/matrix.csv) · [逐边源码](chains/source-edges.csv) · [注册回调和独立 argv 预览](chains/live/registrations.json) · [受控实验摘要](chains/live/summary.json) · [原脚本](tools/edges.py) · [入口 stdout](chains/live.stdout.log) · [stderr](chains/live.stderr.log) · [退出码](chains/live.exit)。每一格两个状态是对两条直接边分别注入，每次只有一个 producer 出问题。

|消费者|直接依赖|FAIL 注入|缺记录注入|
|---|---|---:|---:|
|output-utf8|android-targets、prepared-inputs|2|2|
|grep-description-jit|android-targets、rg-inputs|2|2|
|grep-description-strict|android-targets、rg-inputs|2|2|
|grep-description-android-old-env|android-targets、rg-inputs|2|2|
|grep-description-linux-old-env|android-targets、rg-inputs|2|2|
|grep-description-openharmony-no-marker|android-targets、rg-inputs|2|2|
|rg-inputs|android-targets、prepared-inputs|2|2|

**方法和边界。** 净化环境，Python `-I -B`，使用真实 `main()` 到最后一项目标注册；记录子类只替代重型初始化及注册分发，不执行整套门禁，不改文件。本次没有手抄 `needs` 替代真实注册。原 `node_tests()` 生成真实闭包；每例单独捕获，直接调用原始 `Gates.run`（24 次）或 `Gates.internal`（4 次）。其他那条依赖仅置 PASS 以隔离，不是工作负载成功。FAIL 注入按 producer 的类型：7 次通过原 run 启动受控 Python 子进程退出 7，7 次通过原 internal 抛受控异常；另外 14 次缺记录，字典键和结果文件都不存在。没有运行真实 producer 负载或伪造外部输入。

消费阶段记录结果表的每次 get、原函数行轨迹；对真实 argv/env/action 回调入口设 trace 哨兵，独立拦截 Popen。要求准确命中 298–300 或 394–396 的依赖分支、原因只含该 producer、结果文件和 progress 一致、消费者无启动文件、无子进程日志/命令/退出码。**28/28 均为 `BLOCKED_NOT_RUN`，所有哨兵为 0**。测试器 exit 0 仅表示上述断言成立。消费者实际 argv 是 null；独立注册的预览不在阻断用例中构造。internal 没有外部 argv，保留未执行的内部命令模板。每例目录为 `chains/live/<consumer>/<producer>/<FAIL或MISSING>/`，同级保留两流；目录内有 audit、原 progress、result，以及确有子进程的 producer 日志。示例：[grep 严格模式](chains/live/grep-description-strict/rg-inputs/FAIL/audit.json) · [内部缺记录](chains/live/rg-inputs/prepared-inputs/MISSING/audit.json)。

**产物链 STATIC_VERIFIED。** [候选入口](reference/candidate/tooling/ohos/run-gates.py) 606–628 准备输入与链接；629 交给 [真实 producer](reference/candidate/runtime/tests/ohos/current-android-targets.py) 144–151、181–191 生成 `targets/ohos-prefix`。696 指向 `dsh-subprocess-local/lib/output.js`，由 [UTF-8 测试](reference/candidate/runtime/tests/ohos/output-utf8.test.mjs) 11–17 验绝对路径和 SHA，再导入。708–741 的 `rg-inputs` 校验 native rg、拷贝 `dsh-tool-fs-search/lib/index.js`，按 OHOS pins 逆序撤销 lifecycle、description 两处，逐步核前后 SHA；743–749 把 before/after/prefix 和 5 个模式交给 [grep 测试](reference/candidate/runtime/tests/ohos/process-rg-description.test.mjs) 7–28、44–50 做真实注册比较。`prepared-inputs` 是声明依赖，不把它说成 `rg_inputs` 明确读取的另一个文件。两文件 Android/OHOS 末端摘要均不同，[固定补丁链](chains/patch-flow.json) 仅为预期值。既有 [合同测试](reference/candidate/tooling/ohos/tests/run-gates.test.py) 652、698–702、731、838–858 与实测分开；没有用两个通用例子代替实测。

## 4. Flutter 与 Guest Mounts

[分片对照](flutter/pair.json) · [Base 规划](flutter/Base/members.json) · [Head 规划](flutter/Head/members.json)。两端 app 树均 `924360e17bf4cf70cdee21e795a0db1ab3761c9d`。在干净两树只读执行 `plan()`，使用独立临时测试目录、文件级只读访问链接和原始 `--shard 0/4` 至 `3/4` 规划器；生成目录均在应用树外。每端 136 个 bundle、27 个 solo；4 份目标数 41/41/41/40，覆盖 326/352/329/290 个成员，未发现重复或漏项。目标顺序、成员和生成文件摘要一致，附 8 份规划的 stdout/stderr 与规划退出码。**这是 Python 规划，不是 Flutter 测试。** 没有云端 Flutter 3.50.1、Noto CJK、locale/timezone 的实测一致性；没有测试 ID、初始失败、重试、堆栈、golden 结果或测试退出码。四分类均为 null，非“均通过”。

[Guest 清单及参数](guest/scope.json) · [原脚本](reference/candidate/tooling/ohos/tests/guest-mounts.test.py)。第 123 行要求 `--source`，130–131 要求父入口 `--output`。任务书裸命令会在解析阶段失败；此为静态发现，不记实际 exit。原门禁 407–408、685 使用 `python3 -I -B tooling/ohos/tests/guest-mounts.test.py --source runtime/ohos/linux/guest-agent.py --output <全新外部目录>` 的等价绝对路径。未来需主管确认实跑命令，并在真实 Ubuntu 非特权用户先做 `unshare -Urm /usr/bin/true`。只有实际被策略拒绝才标 `BLOCKED_ENV_CAPABILITY`。此次没有以手机结果或特权模式替代。

## 5. 外部输入

[逐项清单 CSV](inputs/readiness.csv) · [JSON](inputs/readiness.json) · [有界搜索](inputs/bounded-search.json) · [原件路径、字节数与摘要](inputs/local-originals.json)。配置中的相对路径基于 **实际配置文件的父目录**，示例不证明生产路径。未获真实 `gate-inputs.json`，没有更改、安装、构建或映射任何门禁输入。较大范围的两处搜索超时，不作为不存在的证据；仅就明确目录和项目固定来源得出结论。下表路径以示例的 `../gate-inputs/` 为前缀，完整路径、角色、格式、准确摘要见清单。职责是交付角色建议，不是对已知个人或现有权限的推断。

|键和示例尾路径|来源核验与剩余条件|
|---|---|
|android_baseline · android-baseline|[三树静态目录对账](inputs/android-catalog.json)一致；固定 PR Base 可作待确认候选，未找到明确指定为本轮外部输入的配置或收据。`BLOCKED_INPUT_MISSING` 指指定输入缺位，不指 Base 源码不存在。|
|fetch_node · node-with-fixed-builtin-fetch|[O5 记录](reference/candidate/docs/design/harmonyos/O5-fetch-closure.md) 80–87 给出 Linux x64 验证件、配置和内建 bundle 摘要；缺原二进制及构建收据，`BLOCKED_INPUT_MISSING`。没有以本机 Node 替代。|
|embedding_har · embedding-har|[官方分发](inputs/origins/embedding-official-distribution.json) 验外层 ZIP、HAR、3 个前像及 [2 个消费者](inputs/har-consumers.json)。初次拒绝跨域重定向的 [未核记录](inputs/origins/embedding.json) 保留；核对原下载器 136–141、155–158 采用 `curl -L` 后只跟随固定 AtomGit 发布端返回的 HTTPS 分发跳转，未指定第三方镜像。|
|lifecycle_before_route · lifecycle-before-route|[530 原件](inputs/origins/route-530.json)：项目历史链接指向公开上游，固定提交和路径由 GitHub API 确认，原始字节还原 Git blob 与 API 一致。9,683 字节，SHA-256 `6eeeab79edcba99c2b6fb017ec04fcb74c5b3d96be3110bc2b4c533dd21518d5`，与现行路由不同。530 整包额外探测超过 170,000,000 B 上限，未认证 ZIP；历史文档的 index tree 与 API commit tree 不同，未解释为同树，不影响对 Git 单文件身份的独立复核。|
|node_source · node-source|[官方校验表](inputs/origins/official-SHASUMS256.txt)与[原始归档](inputs/origins/node-archive.json)匹配，[归档内 241 项](inputs/node-members.json)含两份固定 N-API 头。归档不能直接当源码目录；未配置。|
|path_provider_source · path-provider-source|[固定 tag、commit 和 ETS](inputs/origins/path-provider.json) 三重核对，非重新编写。|
|tinyemu_source_archive · tinyemu-2019-12-21.tar.gz|[Bellard 原始归档](inputs/origins/tinyemu.json)与项目 source-lock 一致，不含额外 guest 输入。|
|market_modules · market-node-modules|七项之外。缺 market 源码、原锁、独立安装树，`BLOCKED_INPUT_MISSING`。未借用未指定市场源。|

五份原始材料保留在本机隔离根 `verified-originals/`，原件未作为产品或依赖发布；归档收录摘要、来源、关键成员及只读取证脚本，不再分发第三方安装包。能从项目指明的公开源取得原件，不等于已获云端访问权限、具备安装或再分发许可。无可用 Shell，云端的网络可达性、实际路径及合规导入均未验证。

## 6. 未修复事项与复核入口

1. `Gates.internal()` 389–405 在进程内同步执行 action，无独立超时和进程隔离。此次只验证依赖不满足时不会进入 action，不证明运行后有隔离。
2. `market-inputs` 1709–1712 在 `market/` 父目录缺失情况下直接链接 `market/node_modules`。实际输入缺失和父目录缺陷单列，未触发或修复。
3. [校验工具](tools/verify.py) 可离线校验本包清单、28 个实际结果和未运行字段。`reference/candidate/` 仅是关键源码快照，不是完整仓库。完整原树与新根仍在本机；脚本以当时独立目录为前提，不能在旧根就地重跑覆盖记录。总清单覆盖除自身外的所有文件，ZIP 另有外部 SHA-256。没有生成虚假 GitHub digest。

**交付即停止。** 主管可独立复核本次 28 例、5 份原件证据、基底指定缺口及 Guest 参数差异，再决定是否另给合规云端入口。本次不自动启用其他方案，不启动 Stage 3 或 Phase 1。
