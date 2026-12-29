# ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-002｜证据解释与分类更正

**严格位置仍为 FAIL（exit 1）。历史 Pins 首检仍为 exit 1 / NOT_SATISFIED。** 两者是不同检查。本次只追加说明与只读校验，不改原补丁、Pins、转换、证据或历史输出。

- 仓库 `giangnam728828-rgb/zichuan-assistant`，分支 `evidence/za-p0-pr4b-t2-pins-auditor-fix-002`，固定基线 [fef76e6ce507ed0a6d1a8f7b36070d174a7b8cd8](https://github.com/giangnam728828-rgb/zichuan-assistant/commit/fef76e6ce507ed0a6d1a8f7b36070d174a7b8cd8)。
- [A｜43 处偏差与历史构建契约](position-semantics.md)：精确唯一文本匹配允许任意偏移，严格坐标不允许。首错 step 85 / H194。原 43 条偏差全部保留。
- [B｜P041 专项证据](p041-u09.md)及 [U09 分类更正记录](u09-correction.json)：`UNAVAILABLE` → `PARTIALLY_AVAILABLE / SUPPORT_COPY_PRESENT`。只确认原 ZIP 内两份 JS 辅助副本，不是直接目标导出，也不是本次独立验证完整 rootfs XZ。

## 复核方式

在本目录分别执行（Python 3.11+ 标准库，不开优化，不重定向到历史结果）。

```sh
python3 -IB check-evidence.py
```

[只读检查](check-evidence.py)核对固定摘要、220 条转换、555 个块与 43 行差异、旧 U09 双表、辅助成员及两份索引、历史首检。退出 0 仅表示记录一致，不执行严格审计，不表示 Pins 通过。原首检见 [exit 字段](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/records/06-artifacts/initial-discrepancy.json#L3)和 [strict_all_pins](../ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/records/06-artifacts/identity.json#L3)。

```sh
python3 -IB ../ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001/04-build-and-transform/verify-raw.py \
  ../ZA-P0-PR4B-POSTFIX-RECOVERY-001-T2-PINS-RAW-EVIDENCE-SUPPLEMENT-001/*.zip
```

这是**未修改的 FIX-001 默认严格模式**。本次实跑在第 85 步原补丁第 32 行因旧块不在声明行而退出 **1**；stdout 和 stderr 与原 [stdout](../ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001/results/strict.stdout.txt)、[stderr](../ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001/results/strict.stderr.txt) 逐字节一致。其余步骤的统计来自原诊断记录，不是默认严格模式继续执行的结果。

编码 AI 交 ChatGPT 独立复审。不是 Pins PASS，不解锁 T2-CLOSE-001，不代表 PR-4B、PR-5 或 Phase 0 验收。
