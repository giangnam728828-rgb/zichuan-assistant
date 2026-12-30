# ZA-P0-PR4B-RUNTIME-FIX-001｜主管复核入口

**本地修复和正式回归结束，待独立验收。** 此分支只有复核材料；两笔产品提交都未推送，PR 仍为草稿。

[直接阅读主管复核报告](<主管复核报告.md>)　·　[下载单个证据 ZIP](https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/refs/heads/evidence/za-p0-pr4b-runtime-fix-001-review/evidence/ZA-P0-PR4B-RUNTIME-FIX-001/ZA-P0-PR4B-RUNTIME-FIX-001.zip)　·　[离线 HTML（解压后打开）](<离线复核.html>)

| 核对项 | 实测 |
|---|---|
| 真实 Profile | 24 个场景，705 项断言无失败；另有 dump 和 CLI |
| 生命周期 | 73,420 次清理均结束，含故意注入错误；正式矩阵无强退 |
| 双轮 pair | 5,536/5,536，释放约 711 / 3,240 ms，5 秒限制未上调 |
| 归档 | 比较 58,794 项，仅两项 JS 和精确复算的生成元数据有变化 |

## 复核建议

1. [提交身份](<final/09-freeze/commit.json>) → [本轮 8 文件差异](<final/09-freeze/local.diff>) → [相对远端的累计差异](<final/09-freeze/cumulative.diff>)。本地 `2e7f4fe…` ← `d76a9b2…` ← 远端 `f567728…`。
2. [正式矩阵](<final/08-matrix/matrix.json>) · [交叉核验](<final/08-matrix-audit/summary.json>) · [双轮记录](<final/08-matrix/pair/assessment.json>) · [保留的校准强退](<final/pilot2/pair/stderr>)。计时探针有开销，不能声称它是先前强退的唯一原因。
3. [原校验退出 1](<final/07-verify.log>)：漏算生成元数据。保留[核验器差异](<final/07-auditor.diff>)、[整包比较](<final/07-tar-comparison.json>)、[指纹复算](<final/07-metadata/verified.json>)、[补充核验日志](<final/07-strict.log>)和[补丁来源链](<final/07-chain/chain.json>)。补充核验退出 0 不抹去初始失败。

## 下载范围和完整性

原件 908 项。单个 ZIP 包含可公开的复核证据、源代码差异、日志、失败记录、离线页及清单；唯一不附的本地原件为 554,307,872 B 的 [ARM64 运行时归档](<EXCLUDED-runtime-archive.json>)，超过 GitHub 普通仓库单文件上限。保留[构建清单](<fixture/manifest.json>)和 SHA-256，不能仅凭此包启动运行时。

[脱敏映射说明](<redactions.json>) · [本地原清单](<LOCAL-DELIVERY-SHA256SUMS.txt>) · [公开清单](<SHA256SUMS.txt>)。GitHub 可直接看报告；较大的逐项日志请下载 ZIP。解压进入 `ZA-P0-PR4B-RUNTIME-FIX-001` 后执行 `sha256sum -c SHA256SUMS.txt`。目录外层 ZIP 的校验值在同级 `ZA-P0-PR4B-RUNTIME-FIX-001.zip.sha256`，不将 ZIP 放入自身。
