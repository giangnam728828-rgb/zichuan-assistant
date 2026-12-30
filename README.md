# PR #5 Stage 2 · FIX-001 远端落地证据

**[在线查看完整报告](evidence/README.md)** · **[下载本轮 ZIP](ZA-P0-PR5-STAGE2-FIX-001-REMOTE-LAND-001-20261230.zip?raw=true)** · [ZIP 校验值](ZA-P0-PR5-STAGE2-FIX-001-REMOTE-LAND-001-20261230.zip.sha256)

对应 [PR #5](https://github.com/giangnam728828-rgb/zichuan-assistant/pull/5) 的[单次快进提交 956733d](https://github.com/giangnam728828-rgb/zichuan-assistant/commit/956733dce1615de4fc8ff1c631c00eec9b2e1953)。这是独立证据分支，不是产品分支。只记录本次修复，不签收整个 PR 或 Phase 0。

- [20 项消费者核验表](evidence/readers.md) · [完整差异](evidence/fix001.full-index.diff) · [依赖图变化](evidence/graph-summary.json)
- [全部命令与输出索引](evidence/commands.md) · [35 项合同测试结果](evidence/raw/23-contract/stderr) · [负例标准输出](evidence/raw/23-contract/stdout) · [执行环境与退出码](evidence/raw/23-contract/result.json)
- [修改前快照](evidence/before.json) · [推送前后快照](evidence/remote.json) · [Actions 历史快照](evidence/actions.json)
- PR-5 自动运行的实时状态：[Push 52749124117](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52749124117) / [PR 52749131363](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52749131363)。原报告保留当时状态；云端运行不代替 Python 合同测试。

## 校验

压缩包 300,534 字节，包含 314 个产物和一份[内层校验清单](evidence/SHA256SUMS)。[展开目录](evidence/)与 ZIP 内条目逐字节相同。ZIP 的 SHA-256：

```text
e87a2abac594b751c60c8e2f97bdfb4388ab3ec5b9d702e4e860fe15275c4ca3
```

可将 ZIP 与 `.sha256` 下载到同一目录，执行以下命令：

```sh
sha256sum -c ZA-P0-PR5-STAGE2-FIX-001-REMOTE-LAND-001-20261230.zip.sha256
unzip ZA-P0-PR5-STAGE2-FIX-001-REMOTE-LAND-001-20261230.zip -d review
(cd review && sha256sum -c SHA256SUMS)
```
