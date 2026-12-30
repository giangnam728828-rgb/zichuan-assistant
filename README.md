# ZA-P0-PR5-STAGE2-RECOVERY-004 ｜ 方案 1 证据归档

2026-12-30 · Phase 0 / PR5 Stage 2 · **仅证据，等待主管复核。** 本分支不承载产品或 CI 工作流，不改变 PR #4、PR #5 或默认分支。以下材料对应本轮本地交付，不能据此签收 B、PR5 或 Phase 0。

**[在线阅读完整报告](evidence/README.md)** · **[下载完整 ZIP](https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/refs/heads/evidence/za-p0-pr5-stage2-recovery-004-20261230/ZA-P0-PR5-STAGE2-RECOVERY-004-20261230.zip)** · [外部 SHA-256](ZA-P0-PR5-STAGE2-RECOVERY-004-20261230.zip.sha256)

|证据|范围和结论|
|---|---|
|[七项依赖逐边实测](evidence/chains/live/matrix.csv) · [注册与预览](evidence/chains/live/registrations.json)|14 条边，FAIL / 缺记录共 28 次；消费者全部 `BLOCKED_NOT_RUN`，哨兵 0。非产品负载通过。|
|[七项外部输入](evidence/inputs/readiness.csv) · [原始来源](evidence/inputs/origins/)|5 份原件已核字节；配置 READY 0/7。未打包第三方安装包。|
|[Runtime 434](evidence/runtime/inventory-static.csv) · [Flutter 配对规划](evidence/flutter/pair.json) · [Guest Mounts](evidence/guest/scope.json)|仅静态清点和本地 Python 规划，真实 Ubuntu 24.04 项目均为 `CLOUD_NOT_RUN`。|
|[基线和只读 API 选录](evidence/baseline/github-selected.json) · [完整校验清单](evidence/SHA256SUMS.txt)|保留历史失败、取消及堆叠漂移；283 项载荷摘要加清单本身共 284 个条目。|

[证据目录](evidence/) 是原 ZIP 直接展开的逐字节副本。请使用上方完整 ZIP，而非 GitHub 自动生成的分支源码压缩包。原包大小 936,396 字节，SHA-256：

```
951321eb3c9a2a098c6b2aa92be72099c91f1071c5e0286f7514052586a2ba12
```
