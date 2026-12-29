# T2-CLOSE-001｜环境阻断与 Runtime Pins 分层对账

**BLOCKED / NOT_GRANTED。** 当前环境不能执行原生双基线。Head、Candidate 和新增用例都没有运行，没有可比较的失败签名。本次交付只有环境阻断证据、输入身份及独立 Pins 对账，不能申请 T2 验收。

任务：ZA-P0-PR4B-POSTFIX-RECOVERY-001-T2-CLOSE-001。仓库：giangnam728828-rgb/zichuan-assistant。编码 AI 取证，ChatGPT 主管独立审计。采集日期 2026-12-29，时间均为 Asia/Taipei（UTC+8）。

## 1. 主机硬门禁

23:42:40.567 在 `uname -m` 即阻断 Python 双基线，随后只完成主机记录和独立证据处理。来源是手机上的 DSH 本地非交互 Ubuntu PRoot，不是已证明的原生 x86_64 普通用户主机。这里的 UID 是会话内报告的身份，不代表手机已取得系统 root。

| 原始探针 | 实测 | 退出码 |
|---|---|---|
| 01–05：uname -a / -m、id、id -u、uname -s | Linux Android 6.12.23，aarch64；UID / EUID 0；架构和身份均不合格 | 各 0 |
| 06–08：Python 版本、command -v、平台 | CPython 3.12.15，/usr/local/bin/python3 → /opt/python/bin/python3.12；Ubuntu 24.04.5 LTS | 各 0 |
| 09–11：pwd -P、df -PT、stat -f | /sdcard/Download/zichuan，工作区 fuse，隔离区 /root/workspace，文件系统字段见原流 | 各 0 |
| 12–16：node、npm、bash、timeout、git | v24.22.1、11.19.1、5.2.21、GNU 9.4、2.43.0 | 各 0 |
| 17、19、20：curl、zstd、file | 当前 PATH 找不到；未安装或修改环境 | 各 127 |
| 18、21：xz、patch | 5.4.5、GNU 2.7.6 | 各 0 |

[21 个命令及原流哈希](gate/environment.json)；[阻断时刻](gate/STOP.txt)；[内核原文](gate/01.stdout)；[身份](gate/03.stdout)；[Python 平台](gate/08.stdout)；[文件系统](gate/10.stdout)。每个编号分别保存 `.stdout`、`.stderr`、`.code`，包括零字节原流。探针自身执行成功不表示门禁满足。主机条件已失败，无法证明合规主机上的全部依赖与输入可用。未启用仿真、切换身份、安装依赖或调整系统。

## 2. 已核对象与未执行项

已重新读取同任务 18:10:26 的原十节任务书、18:18:02 的分项决定及本次新任务。原文摘要见[范围记录](boundary.json)，不附私人对话。原恢复依据包 SHA-256 `918bc18f8ff7f9e2bb76c0d6f0f55d1d1017b34010a11a799fae2c560108aa1c`，485 成员、484 项内清单。下表是既有输入身份，不是本轮检出或执行记录。

| 对象 | 原任务固定身份 | 本轮状态 |
|---|---|---|
| Head | PR #4，ai/phase0-pr4a-dsh-suite-security，`f567728ac489115953ed7f110d2c3c39caaea68f` | NOT_RUN，退出码不存在 |
| Candidate | 同一 Head 按下列顺序加两份原差分；原任务没有独立 Candidate commit | NOT_RUN，退出码不存在 |
| 新增用例 | test_app_plugin_entry_is_nonempty_regular_file_before_archive | NOT_RUN，无原始测试行 |
| 签名与回归 | 阶段、异常类型、关键信息、位置、退出码、调用链、重复性 | NOT_COMPARABLE / UNRESOLVED |

1. `00/head-to-v3.diff`：`671ea044d1c3328263083a98704a3c882688bbba2cf1a6020f3dc8dad7c699e5`。
2. `00/v3-to-postfix-tests.diff`：`664df7012d7ea24212717590ae668327fbef0a2c71bbd42319f3edf60e532641`。

[对象与清单摘要](inventory/identity.json)；历史包原字节：[Head 8,888 项](inventory/historical-input-lists/head.source.sha256)、[Candidate 8,903 项](inventory/historical-input-lists/candidate.source.sha256)。只核对历史清单、差分与输入包，没有新建两棵测试树，没有应用差分，不声称复验过新的 inode、HOME、TMPDIR 或 OUT 隔离。未用当前分支 HEAD 或任一证据提交替代测试对象。

原锁 `@deepseek-ai/dsh-fs-local` 的 npm 原件在 RAW 中按锁定 SHA-512 校验；未打补丁的 `package/lib/index.js` 实算 SHA-256 `d6d3115d4584a236746929d654ede98a0bc365fa4247567ba110971657fd7f90`。这是静态证据核对，不是向目标主机供应测试输入。

旧入口 `04-python/run-pair.py` 会 clone 并为 Candidate 应用两份差分；本次禁止重建，没有调用、传递原生确认标志或运行 discovery。原要求为完整 `test_*.py`、内部 15 秒、外层 3600 秒、无用例过滤；这些仅是将来的原约束。本轮两侧没有起止、测试环境变量、stdout/stderr、退出码或 traceback，未制作占位日志。不能判断同源、异源、单侧通过、新增失败、消失或跳过。未来须先取得合规主机，并由主管明确如何在禁重建与旧入口建树之间执行，不能自行改脚本或复用旧树顶替。

## 3. 四个原始提交与输入链

| 证据 | 固定提交 | 该层新增文件 |
|---|---|---:|
| RAW | `431f86b811e060bfb91e8fc8b103a0e5d53af64d` | 1 |
| 可读 | `46bde715dc738ced59d62bfab12fa8d117aa71c8` | 681 |
| FIX-001 | `fef76e6ce507ed0a6d1a8f7b36070d174a7b8cd8` | 22 |
| FIX-002 | `af8c6a64b59b6b49a5bf7117ea185bd25b2f3aae` | 5 |

从固定 Head 到四层均为唯一父提交，逐层只新增，旧证据子树未改。首次在浅克隆查询 Head 返回 128（缺对象，不是测试失败），随后以另一份本地原对象库补足读取，按以上 SHA 而非浮动引用核验。RAW ZIP 16,254,941 B，SHA-256 `68550207434a9fdc5ea7786d62e2b107531c52dfee21c1b43dd558a6d2754d53`。616 个成员读取和 CRC 校验、615 项内清单、616 个可读导出逐字节对齐。FIX-001 与 FIX-002 是审计和说明证据，不证明原构建或 Pins 成功。

[输入 SHA-256 索引](inventory/inputs.csv)共 1,813 条：四提交 709 个增量文件、RAW 616 成员、恢复包 485 成员、恢复 ZIP 与外置原 XZ 和 ABI manifest 3 件。不同证据域保留重复字节。所用工具、门禁记录、对账表、原样留存的历史资料及报告见[交付哈希清单](SHA256SUMS.txt)，清单自身另由交付回执覆盖。输入索引不是重新发放所有输入；原 XZ、私有运行目录和完整恢复包未嵌入。

## 4. 分层对账结果

| 层 | 对账结果 | 完整逐项表 |
|---|---|---|
| 源码装配 | 107/107 字节匹配，7,385,027 B，缺失 0、哈希冲突 0、字节链断裂 0 | [源码 107](pins/source-107.csv) |
| 成品实存 | 100/100 各出现一次并匹配，7,299,527 B，未解释缺失 0 | [成品 100](pins/product-100.csv) |
| 声明裁剪 | 7 项在装配存在、成品出现 0 次，共 85,500 B，逐项保留 EXPECTED_PRUNED | [裁剪 7](pins/pruned-7.csv) |
| 原始严格 Pins | **exit 1 / NOT_SATISFIED**；原来要求成品实存全部 107 项 | [原首检](pins/history/initial-discrepancy.json)、[原状态](pins/history/identity.json) |

**源码层。** 只读 Candidate 清单、DSH 0.2.2-rc.1 锁、series、pins、目标报告、实际顺序、原日志和原 ABI manifest。Android 从 201 项选中 159 项。88 份 npm 原包先验 SHA-512，再对 107 个原始成员验字节。按 FIX-001 已记录的实际字节偏移在内存核对每个块及逐步前后摘要，复核 220 条转换、113 处衔接、所有末态和历史构建 stderr 第 8–227 行。日志只含前 12 位，完整摘要由字节计算。未执行构建器或写出替代文件。表中 `steps` 对照[原始 220 条记录](pins/history/transitions-220.jsonl)，`strict_position_deviations` 另记位置问题；字节一致不代表位置合格。

**成品层。** 逐条核 `final-pins.json`、RAW 实际成员、装配末态及外置原 XZ。目标字节数来自装配实物，声明 SHA 来自末次 after pin；成品表保留 RAW 成员 ID、实际哈希及 tar 数据偏移与序号。[完整流核对摘要与实物定位](stream/scan.json)。不是用辅助副本推定全包。外置原 ABI manifest SHA-256 `21656d7739e6c4a692fa88ba327bc2d628e29548b8101bed7f7bbedd3e5b3a5b`。

- 外置原 `rootfs-arm64-v8a.tar.xz`：554,325,164 B，实算 SHA-256 `43d279dcee8a551d908fcb293c6c9b9cd57acf8b06e8f518e5e71b76d29aa7b1`。
- 全部解压 tar 流：2,467,297,280 B，实算 SHA-256 `fbf7a4010e8cfcdfb772090c635421092ae8c9d2cbe7258ba327ae408418e5be`。逐一比较 58,794 个唯一路径的类型、偏移等字段及全部 49,268 个普通文件内容哈希；另有 7,426 目录、2,100 符号链接。未落盘解包。

**裁剪层。** P037、P039、P041、P043、P044、P094、P095 的原严格记录为 ABSENT_IN_ARCHIVE；已有分层分类为 EXPECTED_PRUNED。逐项核过声明原文与行号、类型索引（如适用）、包 exports 的 types/default 分流、实际保留 JS、成品缺失和默认规则。七项均属 `/typescript/` 之外的 `.d.ts`，不是运行时 JS，分类无新增冲突。裁剪表内的 ABSENT 表示不存在，不是空文件摘要。

- 原启动器 38、41 行记录并传递同一 env；原 start 记录没有 `PRUNE_DEV_METADATA` 键。`runtime/build-runtime.sh:63,515,517–521` 默认 1 并传 `--prune-dev-metadata`；`runtime/lib/rtbuild.py:945–947,1675–1678,1693` 把这些文件归入 dev-metadata 并跳过。原报告该类合计 79,510,109 B，不是这七项的总量。
- **缺证限制：** 明文环境赋值和构建时逐文件裁剪日志均不可用。原因是按现存启动器、默认规则、原字节和全量成品扫描交叉推导，不把推导写成历史观察。

## 5. P041 / U09：三个证据域

1. 声明 `opt/dsh/node_modules/@deepseek-ai/dsh-llm/lib/types/types.d.ts`：装配 25,463 B，SHA-256 `29ea5d2268eee5da763bd324be45b661bd5bb0b41b78d76a44b902a231ce9510`，归档没有该声明，仍为 EXPECTED_PRUNED。
2. 同目录运行时 `types.js`：原 ZIP 的 `archive/members/` 直接导出不存在。`archive/support/` M0107 与 `assembly-support/` M0219 各 284 B，字节一致。旧 U09 的 UNAVAILABLE 原文不改，按 [FIX-002 更正原件](pins/history/u09-correction.json)保留 **PARTIALLY_AVAILABLE / SUPPORT_COPY_PRESENT**。不额外计入 100 个目标。
3. 本次另读的外置 XZ 在第 7265 项实测该 JS，数据偏移 84,461,568，SHA-256 `14106d660103de2db746964fbb5be90c5eb2a7ff736779e2501e9faff956cbf5`。这是本次独立扫描结果，不将其倒填为 RAW 直接导出；FIX-002 当时未重验完整 XZ 的记录仍为 false。

## 6. 必须保留的失败和告警

- 历史 Pins 首检 exit 1，首个缺失为 dsh-mcp-client/lib/types/index.d.ts。它和严格位置检查的 exit 1 是两次不同的失败，都未重跑或覆盖。
- 历史默认严格位置检查 FAIL / exit 1，诊断 exit 1。555 块中 512 位置吻合、43 不符，涉及 19 个补丁、19 步、9 个目标；201 步只是按各自历史输入独立匹配，不是连续通过。首错 step 85 / P049 / H194，前序 +13 已计入，声明 3106/3119，实测 3111/3124，仍各偏 +5。未确认作者基线或偏移根因，未修改或豁免。[43 行原报告](pins/history/position-mismatches.csv)、[原严格错误流](pins/history/strict.stderr.txt)、[诊断原流](pins/history/diagnose.stderr.txt)、[汇总](pins/summary.json)。
- [23 条 ELF LOAD 16 KiB 告警](pins/history/warnings.json)和 [T6 D1 的 2 条 HMR 告警](pins/history/stdout.log)原样保留。后者是原包中已有回环地址遮蔽的转交流，第 22、23 行为事件 15、16，本次不再改写。原 ARM64 chroot smoke 不等于 Android 真机安装验收。构建、HMR、T5、T6、repeat 等均未新运行。

## 7. 取证命令、边界与停止点

本轮三条命令只处理固定材料；退出 0 表示记录核对完成，而非历史严格门禁通过。开始、结束、原 stdout、stderr 与退出码在 `checks/` 下按同名前缀保存。21 条探针记录单列于第 1 节。没有双基线测试退出码。

| 核验 | 时间 | 真实退出码 | 程序与输出 |
|---|---|---|---|
| inventory | 23:46:30–23:46:34 | 0 | [程序](tools/inventory.py) / [原流](checks/inventory.stdout) |
| stream | 23:47:27–23:48:31 | 0 | [程序](tools/stream.py) / [原流](checks/stream.stdout) |
| reconcile | 23:51:43–23:51:44 | 0 | [程序](tools/reconcile.py) / [原流](checks/reconcile.stdout) |

复核时从交付目录运行下列等价命令。`REPO` 是持有固定 Head 和四个提交全部对象的仓库，`RECOVERY` 是上列原恢复 ZIP，`ASSETS` 指原构建输出 arm64-v8a/assets/runtime（必须另持原 XZ 与 manifest），`NEW` 为另外新建的空目录，不能指向既有证据。无需在任何产品树运行代码。

```sh
sha256sum -c SHA256SUMS.txt
python3 -IB tools/inventory.py "$REPO" "$RECOVERY" "$ASSETS" "$NEW/inventory"
python3 -IB tools/stream.py "$REPO" "$ASSETS/rootfs-arm64-v8a.tar.xz" "$NEW/stream"
python3 -IB tools/reconcile.py "$REPO" "$ASSETS/manifest.json" "$NEW/inventory" "$NEW/stream/scan.json" "$NEW/pins"
```

23:44:20 与 23:53:07 对 GitHub 做匿名 ls-remote，[取证前](refs-before.txt)与[取证后](refs-after.txt)九条引用一致：五个证据分支、PR #4/#5 对应分支及两个 pull head。只代表这两个时点的引用，不证明未查询的页面或 CI 状态。旧共享审计树的三个既有 M、文件 SHA、暂存区与历史状态一致；默认 diff 与历史摘要曾不同，实核仅 index 行缩写为 8 位而非 7 位，用 7 位可复现历史值，详见[边界核对](boundary.json)。该树不作为基线。

本次只向独立本地 evidence-only 分支 `evidence/za-p0-pr4b-t2-close-001-ro-20261229` 新增本目录；未向 GitHub 上传。未改产品、Runtime、159 原补丁、107 Pins、锁、依赖、构建参数、CI、历史报告、原 ZIP 或原证据分支；未改 PR、建 PR、合并、发布或推进后续门禁。本地工作区交接记录不进入证据分支。

**停止点：** 环境与签名比较仍阻断，43 处位置问题待主管裁决，两项历史失败和告警保留。只提交上述证据给主管独立复核，不签收 Pins、T2、PR-4B、PR-5、Phase 0 或父任务。
