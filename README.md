# FIX-001 · PR #5 双版本诊断

[**下载本轮精简 ZIP**](https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/refs/heads/evidence/za-p0-pr5-diag-003-fix-001/ZA-P0-PR5-DIAG-003-FIX-001-REVIEW.zip) · [GitHub 文件页](ZA-P0-PR5-DIAG-003-FIX-001-REVIEW.zip) · 463,813 字节

**原目标已有完整记录，三轮仍然超时。** 本次只是诊断，不是 PR 验收。运行结果 `failure`，官方状态 `INCOMPLETE_EVIDENCE`。

| 核对项 | 实际观察 |
|---|---|
| 工作流 | [53103137543 / 1](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/53103137543) · 10 个作业，8 成功、2 失败 |
| 原始工件 | 完整交付已回读 34/34，摘要一致；精简包不含全部原档 |
| 正式命令 | 40 条中 37 条证据完整：5 条成功、32 条正常返回失败；另 3 条外层超时 |
| Base 分片 1 | 三轮各 423 次启动、422 次结束，缺少全局结束事件 |
| HEAD 分片 1 | 三轮各 429 次启动、429 次结束；命令均返回 1，不是测试全绿 |

## 2200 秒解决了什么？

原先 1700 秒的限制会中断目标测试。调至 2200 秒后，Base 三轮都记录到目标 #522 的十分钟 `TimeoutException` 和 `testDone(error)`。接下来的 #523（远端主机保留自己的目录）只有开始事件；随后五例未见启动。这六例不能补记为失败。

| Base 分片 1 | 目标测试用时 | 中断位置 |
|---|---:|---|
| repeat1 | 600.004 秒 | #523，事件流第 1305 行 |
| repeat2 | 600.005 秒 | #523，事件流第 1305 行 |
| repeat3 | 600.005 秒 | #523，事件流第 1305 行 |

[Base 测量步骤](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/53103137543/job/164467669836)实际用了 6608 秒，比 7500 秒上限少 892 秒。先到期的是各条命令自己的限时。[比较作业](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/53103137543/job/164505916048)报告 19 条证据问题，不等于 19 个独立故障。下一步需一起评估单轮限时和单侧总预算；尚未做失败归因或 Golden 设计验收。

**版本**：应用 Base `f567728a`，应用 HEAD `e1b0e21c`，工具 [563a243a](https://github.com/giangnam728828-rgb/zichuan-assistant/commit/563a243a7146e549e6b881dfbb452df3320abcbc)。

## 如何复核

解压后从 `README.md` 或 `FIX-001-Review.md` 开始。精简版包含分片 1 两侧三轮的原始记录、正式命令和覆盖表、官方比较结果、补丁、SDK 与工件校验记录。省去大体积原档、图像和其余分片的原始日志。

ZIP SHA-256：`4042aa54df39496fe5981d3a3ef6695e94f8ab3cda8bf15edc450d056d97838a`

解压后的 61 项可在包根目录用 `sha256sum -c SHA256SUMS.txt` 校验。
