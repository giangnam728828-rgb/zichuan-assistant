# 43 个 hunk：为什么历史字节一致，严格位置仍然 FAIL

**历史构建器问的是“整段旧文本能否唯一替换，结果是否命中 pin”；FIX-001 还问“补丁声明的位置是否就是替换位置”。** 同一段文字可以只在第 3111 行出现，却被写成从第 3106 行起。前一个问题可以答“是”，后一个必须答“否”。以下只解释固定基线 `fef76e6ce507ed0a6d1a8f7b36070d174a7b8cd8` 的原始证据，不修补输入或放宽判定。

## A. 历史构建器的实际应用契约

证据取自原始 ZIP 的 `runtime/lib/rtbuild.py`（SHA-256 `098d327d75265aa8b2c1544f6ca60eef8672ff1929923d79920dac313bc59e8e`），不是仓库当前产品源码。原启动器[定义 Python 入口](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/runtime/build-runtime.sh#L43)，[调用 `patch-dsh --target android`](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/runtime/build-runtime.sh#L477-L481)，不带 `--record`。不是 `git apply` 或系统 `patch`。

1. [parse_unified_diff()，353–407 行](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/runtime/lib/rtbuild.py#L353-L407) 从 `+++` 取目标路径。对 `@@ -a,b +c,d @@`，只提取两侧行数 `b,d`（省略时为 1），按计数消费正文。上下文进两侧，删除行进旧侧，新增行进新侧。返回的是按文件分组的 `(old, new)` 文本对，**不保留或使用 `a,c` 定位**。校验行数不等于校验起点。
2. [apply_hunks()，410–418 行](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/runtime/lib/rtbuild.py#L410-L418) 依次在**已经应用前面各块的当前文本**中检查 `data.count(old) == 1`（Python 非重叠计数）。零次或多次都终止；唯一时执行 `data.replace(old, new, 1)`。原注释 `no fuzz, any offset` 分两层理解：`no fuzz` 指解析后的整段旧文本（上下文和删除行）必须精确匹配，不能舍弃上下文或近似匹配。`any offset` 指命中可在任意位置；没有以声明行为中心的搜索窗口，更没有行号相等要求。
3. [路径和 pin 链](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/runtime/lib/rtbuild.py#L496-L526)及[实际应用的前后 SHA-256](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/runtime/lib/rtbuild.py#L556-L582)约束文件内容。已处在允许的后续状态时存在跳过分支；本批 220 条是 `patched` 记录。文件摘要覆盖文件字节，不验证 diff 头的行号。

## B. FIX-001 另加的严格位置标准

[严格应用](../ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001/04-build-and-transform/verify-raw.py#L182-L211)以**该步该文件的输入与输出**为坐标系，不是最初 npm 文件，也不是整个补丁序列的末态。旧块须从声明位置匹配不可变输入；按序复制未变间隔，计入同文件前序块的净行差后，输出边界也须命中新起点。禁止重叠、倒序和重新选址。唯一旧块和正确 after pin 不能豁免坐标错误。

默认严格模式遇首错即停。[诊断模式](../ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001/04-build-and-transform/verify-raw.py#L350-L386)才沿历史字节状态前进，对每步历史输入另作严格检查；[实测位置](../ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001/04-build-and-transform/verify-raw.py#L214-L252)来自唯一命中并反扣前序增量，不是原构建日志直接打印的行号。诊断走完仍 [exit 1](../ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001/results/diagnose.exit)。

## 首错 H194：行数增量与位置偏差是两件事

第 85 次转换，P049 `node_modules/@deepseek-ai/dsh-plugin-manager/lib/index.js`。[原补丁第 32 行](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/runtime/patches/zzzzzzzzz-plugin-manager-metadata-inventory.diff#L32) 为 `@@ -3106,7 +3119,7 @@`。同文件 H192 从 6 行变 19 行，H193 从 7 行变 7 行，故 `prior_delta = +13`。

| 坐标（1 起算） | 输入旧块 | 输出新块 | 新 − 旧 |
|---|---:|---:|---:|
| 声明起点 | 3106 | 3119 | +13 |
| 历史回放实测起点 | 3111 | 3124 | +13 |
| 实测 − 声明 | **+5** | **+5** | 0 |

两侧都已计入 +13，不能再用 +13 解释剩下的 +5。历史逻辑替换了唯一旧块，[第 85 行记录](../ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001/results/transitions-220.jsonl#L85)中 `result=BYTE_CHAIN_MATCH` 且 `strict=FAIL`；[默认严格首错](../ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001/results/strict.stderr.txt#L1)是声明旧位置正文不符，进程退出 **1**。

## 统计口径与结论

[原始转换表](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/index/transitions-220.csv)与[诊断摘要](../ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001/results/diagnose.stderr.txt#L10-L11)分开看：159 个补丁对 107 个目标形成 220 次文件转换，历史字节回放 220/220 一致。逐步独立比对时，201/220 步位置一致，512/555 个 hunk 位置一致。**不是默认严格链连续通过 201 步。**

[43 条原始偏差](../ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001/results/position-mismatches.csv)按补丁名、转换序号、目标路径分别去重为 **19 个补丁、19 次转换、9 个目标文件**。按目标计：P049 16、P001 12、P074 5、P058 3、P014 和 P107 各 2、P010 / P065 / P082 各 1。旧、新两侧偏差相等，按块计一次。28 个旧块在更早状态的声明行出现过，其余 15 个未找到这样的状态；这不足以认定作者基线或偏差成因。所有偏差仍计入严格失败，不是例外清单。
