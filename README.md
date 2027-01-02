# FIX-002 · PR #5 双版本诊断

[**下载本轮完整交付 ZIP**](https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/refs/heads/evidence/za-p0-pr5-diag-003-fix-002/ZA-P0-PR5-DIAG-003-FIX-002-DELIVERY.zip) · [GitHub 文件页](ZA-P0-PR5-DIAG-003-FIX-002-DELIVERY.zip) · 22,010,878 字节

**40/40 条正式命令证据完整，0 个命令级超时，0 个证据问题。** 本次只是诊断，不是 PR 验收。运行结论 `success`，官方状态 `EVIDENCE_COLLECTED`。

| 核对项 | 实际观察 |
|---|---|
| 工作流 | [53133190166 / 1](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/53133190166) · 10 个作业全部 success |
| 原始工件 | 34/34 回读通过，853,758,875 B；精简包不含完整原档 |
| 正式命令 | 40 条全部证据完整：5 条退出 0、35 条退出 1，无外层 TIMEOUT |
| 独立验真 | `VERIFIED_COMPLETE`，40 条重放全部通过；全原档重放 15 项输出零差异 |
| Base/HEAD 配对 | 8/8 主机配对 MATCH |
| PR 判定 | `NOT_EVALUATED`，PR #5 仍 Draft、未合并 |

## 旧阻塞如何解决

FIX-001 中 Base 分片 1 三轮都在 #522 十分钟超时后，只记录到 #523 的开始事件。分析显示：三轮各先串行消耗三次约 600 秒的框架超时，到 #523 启动时外层 2200 秒最多只剩 248–268 秒，不够一次十分钟期限。旧记录无法定位到具体 await，因此不臆测。

修正：不删测试、不降框架时限，只按分片重算外层预算。分片 1 的 Base 每轮 4400 秒、HEAD 每轮 1500 秒，步骤上限 240/95 分钟，配对 Job 355 分钟；其余分片保持 2200 秒。

本次三轮结果：

| 侧/轮 | 用时 / 上限 | 原 #523 同名例 |
|---|---:|---|
| base/repeat1 | 3810.7s / 4400s | FAIL，600.006s 框架超时 |
| base/repeat2 | 3778.0s / 4400s | FAIL，600.005s |
| base/repeat3 | 3780.5s / 4400s | FAIL，600.005s |
| head/repeat1 | 166.4s / 1500s | PASS，0.315s |
| head/repeat2 | 132.8s / 1500s | PASS，0.296s |
| head/repeat3 | 130.8s / 1500s | PASS，0.307s |

Base 每轮 428/428、HEAD 每轮 429/429 全部闭合；原断点后五例两侧三轮共 36/36 闭合。

## 测试结果（证据完整 ≠ 全部通过）

- 首跑：Base 499 FAIL / 14486 PASS / 310 SKIP；HEAD 268 FAIL / 14754 PASS / 310 SKIP。
- 观察失败分类：基线失败 259、HEAD 修复 230、不稳定 9、HEAD 回归 3、仅 Base 2；未解决 0。
- 原 #523 同名例本次 Base 首跑与三轮 Repeat 均完整报 FAIL，HEAD 全部 PASS，比较器分类 `HEAD_FIXED`。

## 包内阅读顺序

1. `FIX-002-正式诊断报告.md` — 正式交付报告。
2. `01-根因与预算依据.md`、`02-本地验证.md` — 根因分析与本地负例验证。
3. `verification/formal-commands.csv`、`53133190166-1/comparison/base-head-summary.json` — 40 条命令与官方比较器结果。
4. `53133190166-1/raw/` — 各分片原始命令、事件流、日志、统计与目标清单。
5. `local/commit/changes.patch` — 修正补丁；`events/` — 三轮事件全序重建。

**版本**：应用 Base `f567728a`，应用 HEAD `e1b0e21c`，SDK `a5fa6738`，工具 [7979647](https://github.com/giangnam728828-rgb/zichuan-assistant/commit/797964772d3dd0628dd99c409a7743ccefe50eb3)。

## 如何复核

解压后从 `FIX-002-正式诊断报告.md` 或 `01-根因与预算依据.md` 开始。完整原档另附 `FIX-002-ORIGINALS.zip`（289,962,253 B，SHA-256 `8625a69a149ebeb616daa822baaea5469bcb37d16c44008503cfdac8620f0b3d`），不在本精简包内。

ZIP SHA-256：`667e12f83375b798ad9746eef42193c184d22d279712c3954a54b66db3f7dcab`

解压后可在包根目录用 `sha256sum -c SHA256SUMS` 校验 1,155 项。
