# ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001｜编码 AI 自测与只读回归

**判定：严格位置回归 FAIL（exit 1），不能签收。** 原始 159 个补丁按历史行为可重现 220/220 次转换，但其中 19 个补丁、19 步、9 个目标的 43 个 hunk 并未作用于头部声明的行。不能既保持原始补丁不变，又声称所有声明位置正确。这里没有校正头部、豁免偏移或把历史回放当成严格应用。主管 ChatGPT 尚未独立审计。

- 仓库 `giangnam728828-rgb/zichuan-assistant`；分支 `evidence/za-p0-pr4b-t2-pins-auditor-fix-001`。基线 `46bde715dc738ced59d62bfab12fa8d117aa71c8`，父证据 `431f86b811e060bfb91e8fc8b103a0e5d53af64d`。
- [完整修正版](04-build-and-transform/verify-raw.py) 是新目录下的独立脚本。旧目录的[原验证器](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/verify-raw.py) 是 ZIP 清单覆盖的导出原件，故保留不覆盖；[逐行差异](results/verify-raw.before-after.diff) 含把旧顶层逻辑移入 main 的缩进变化。旧 SHA-256 `a62897ef478125dbbcfccdc52be8d05a29d25c209414ecf03305d4dad5f91dcb`，新 `9f556ee9e37a4ffe4790ec2ee674550a45841115e652df866e55cfe58dbeb2c1`。
- 原 ZIP：16,254,941 B，SHA-256 `68550207434a9fdc5ea7786d62e2b107531c52dfee21c1b43dd558a6d2754d53`。检查 CRC、616 成员、固定内部清单 SHA-256 `b15033d97a6fd4fec9dc3d77feeaaae4621bf0700156356c7dfb9c5317e08394` 及其 615 项。原 ZIP、旧可读证据、Runtime、补丁、Pins、依赖、锁、构建、CI 与 PR 均未修改。

## 1. 为什么与原字节链不矛盾

先查[原启动脚本 43、477–481 行](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/runtime/build-runtime.sh#L477-L481)，不是 git apply 或系统 patch。原启动器为 `runtime/build-runtime.sh arm64-v8a`，内部执行的命令如下（这里只引用，不执行）：

```sh
python3 -I "$HERE/lib/rtbuild.py" patch-dsh --prefix "$prefix" \
  --dsh-version "$DSH_VERSION" --target android --patches "$HERE/patches" \
  --out "$work/dsh-patches.json" --target-report "$work/dsh-patch-target.json" >&2
```

`DSH_VERSION=0.2.2-rc.1`，没有 `--record`。原 [rtbuild.py:353–418](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/runtime/lib/rtbuild.py#L353-L418) 读取行数但不校验起点，旧块按当前文件唯一出现替换，明确 `no fuzz, any offset`；[496、556–582 行](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/runtime/lib/rtbuild.py#L556-L582) 核路径与前后 pin，可复用已补丁树。本证据从原 npm 字节开始，220 条都是实际 patched 日志，无 already patched 跳过。原补丁器的源码哈希 `098d327d75265aa8b2c1544f6ca60eef8672ff1929923d79920dac313bc59e8e`。

**修复前**：旧验证器 87–105、159–160 行也只取 count 和唯一替换，正确的最终哈希不证明行号。**修复后**：

1. 按 LF 读取原字节，解析成对路径、可选 Git 前导、完整双范围、上下文/删除/新增；缺省 count=1。拒绝非法路径、重复文件、错误符号、截断、多余正文与失配的 EOF 标记。只支持本审计范围内已有 `node_modules/` 文件的普通 unified diff，不支持重命名或二进制差异。
2. 每个文件的坐标以本次转换的不可变输入和结果为准，不是整条链最初的 npm 文件。非空起点转为 `start-1`，零行范围为第 `start` 行之后的边界；同一文件按原顺序不重叠。未改间隙先复制，已输出行数必须等于新起点边界，自然计入此前所有行数变化。原位置逐行比对，新内容按 count 和完整 after pin 核对。默认模式不搜索替代位置。历史唯一性是额外约束，不代替坐标验证。
3. 保留 CRLF 字节，`\ No newline at end of file` 去掉前一条所涉一侧或两侧的补丁 LF，检查 EOF。历史工具跳过标记而非实现该语义；159 个实物没有此标记、零侧范围或 CRLF 补丁。零侧插删、无末尾换行和 CRLF 由单独夹具验证，不冒称原构建实际执行过它们。历史工具对非空文件中空旧串没有唯一匹配；通用位置函数可以按边界处理插入，不改写历史行为。
4. **默认严格模式**遇首个位置错误即 exit 1，不推进。**仅显式 `--diagnose`** 从相同原字节按历史方式测量每个匹配，反扣同文件先前 hunk 的行/字节差，逐块复查不可变旧输入与完成后新输出、顺序、行边界和 pin。每一步都从该步历史输入单独调用严格函数；若存在偏移仍 exit 1。它不是一条成功的严格链。未命中、非唯一、内容错误、计数错误或 pin 校验失败不可忽略。

## 2. 真实反例与回归

- [H001 层级对照](results/probe.stdout.txt)：原头 `@@ -470,12 +470,26 @@` 正常通过。在内存只改旧起点、只改新起点或两者同时改成 471，正文和 after pin 不变。原解析函数配原替换循环三次均接受，修正版三次均拒绝。没有改磁盘补丁。这里隔离了 hunk 校验层，**不**表示旧 CLI 会放过未经同步的 ZIP 清单或补丁 SHA 变动。
- [用例原始输出](results/cases.stdout.txt)：49 个独立子进程，18 正例 exit 0，31 负例 exit 1 且拒绝原因相符。覆盖起点、上下文、误删、误增、顺序、重叠、相邻增长/缩短、多文件、零侧、重复文本、换行与路径。测试套件 exit 0 仅代表预期相符。
- [严格首错](results/strict.stderr.txt)：step 85 / P049 / H194，[原补丁第 32 行](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/runtime/patches/zzzzzzzzz-plugin-manager-metadata-inventory.diff#L32) 声明 `-3106,7 +3119,7`，历史位置 `-3111,7 +3124,7`。本文件前序增量 +13 已计入；两端仍相差 +5。
- [完整 220 步 JSONL](results/transitions-220.jsonl) 每行保留原转换字段和字节判定 `result`，另列 `strict` 与 `positions`：H 编号、补丁行、两端声明和实测起点、行数、之前行差、两个零基字节偏移及旧新正文 SHA-256。**555 个正文匹配；512 个位置一致，43 个不一致；201 步单步位置一致，19 步不一致。** [偏移明细 CSV](results/position-mismatches.csv) 中 `offset=实测−声明`，末列为声明旧行曾有相同旧块的更早状态（npm 或步号）。28 个可找到更早状态，15 个找不到；不据此推断作者采用的基线或声称篡改。
- [回放原始摘要](results/diagnose.stderr.txt)：88 个 tarball SHA-512/lock，107 个原始目标，159 个选中补丁，220 步前后 pin 与日志，107 个装配末态逐字节一致。原三份索引重算逐字节相同（220 行 CSV SHA-256 `e0cca0deae4e0b7fd42fed28e3e813e9c9d4793d06927dd03604cd3f28036819`）。另给原 XZ，SHA-256 `43d279dcee8a551d908fcb293c6c9b9cd57acf8b06e8f518e5e71b76d29aa7b1`，解压全流、58,794 条路径/头部、载荷摘要与选定字节一致。100 项归档原哈希不变。P037/P039/P041/P043/P044/P094/P095 仍 `EXPECTED_PRUNED`。历史 Pins 首检 `exit 1 / NOT_SATISFIED` 与本轮位置失败是两件事；23 条 ELF、D1 HMR 两条告警（15/16）保留。
- [报告一致性自测](results/report-check.stderr.txt) 不导入修正版，不按正文搜索。它用旧 555 项索引和报告字节偏移从右至左逐段拼接，复查输入/输出块、行号、220 条记录和 107 个末态。exit 0 只表示报告与实物一致。

### P041：保留原 UNAVAILABLE，限定证据域

旧 U09 和 [expected-pruned-proof.csv](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/expected-pruned-proof.csv#L4) 不改。P041 的 `.d.ts` 被裁剪；对应保留 JS 在 `archive/members` 专栏仍 **UNAVAILABLE**。但“整个 ZIP 都缺该 JS”与实物冲突：[成员表第 108 行](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/00-original-archive/archive-members.csv#L108)、[第 220 行](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/00-original-archive/archive-members.csv#L220) 分别是 `archive/support/opt/dsh/node_modules/@deepseek-ai/dsh-llm/lib/types/types.js` 与 `assembly-support/node_modules/@deepseek-ai/dsh-llm/lib/types/types.js`，均为原 ZIP 实存 284 字节，SHA-256 `14106d660103de2db746964fbb5be90c5eb2a7ff736779e2501e9faff956cbf5`。没有生成替代字节，也不把辅助件计入 100 个目标。交主管判断旧说明的处理方式。

## 3. 复跑与退出码

在本目录运行。实测 Python 3.12.15、Linux aarch64 / Android PRoot、uid 0；仅用 Python 标准库，禁用 `-O`。`ROOTFS` 指外部原 XZ，不随 Git 交付。省略 `--rootfs` 仍核对头部、索引和选定载荷，但不重算整份 XZ/TAR。不要向已交付目录重定向输出。

```sh
set -- ../*RAW-EVIDENCE-SUPPLEMENT-001/*.zip
raw=$1
python3 -IB tests/test_auditor.py
python3 -IB tests/header_probe.py
python3 -IB 04-build-and-transform/verify-raw.py "$raw"
python3 -IB 04-build-and-transform/verify-raw.py "$raw" --diagnose --rootfs "$ROOTFS"
python3 -IB tests/check_report.py
sha256sum -c SHA256SUMS.txt
```

上述命令逐条运行，每条可立即 `echo $?`。`results/` 下 `cases`、`probe`、`strict` 分别保留 stdout/stderr 和 `.exit`；`diagnose` 的 stdout 原样为 `transitions-220.jsonl`，`report-check` 的 stdout 为 `position-mismatches.csv`，另存 stderr 与 `.exit`。五个脚本调用的实测退出码依次为 **0 / 0 / 1 / 1 / 0**。[测试源码](tests/test_auditor.py)、[原版对照](tests/header_probe.py)、[偏移重算](tests/check_report.py)。可向最后一个脚本传入另存的诊断 JSONL 路径。

只提交本次验证器、测试和审计说明/输出。没有运行构建、安装、产品测试、Python 双基线、HMR 或设备验收。T2-CLOSE 仍 BLOCKED / NOT_GRANTED，PR-4B、PR-5、Phase 0、父任务不签收。停止并交主管裁决，不能用 220 项字节一致替代 555 项声明位置一致。
