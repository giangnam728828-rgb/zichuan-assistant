# ZA-P0-PR5-RECOVERY-001｜本轮证据包

- 生成时间：2026-12-31（Asia/Taipei）
- 仓库：`giangnam728828-rgb/zichuan-assistant`
- PR：#5，OPEN / 未合并
- 工作分支：`ai/phase0-pr5-complete-ci-gates`
- 固定起点 Head：`956733dce1615de4fc8ff1c631c00eec9b2e1953`
- 当前 Head：`30fad6016f3261030875131c7f1005771d96b53a`
- 比较 Base：`f567728ac489115953ed7f110d2c3c39caaea68f`

## 本轮提交

| 提交 | 父提交 | 内容 |
|---|---|---|
| `ad546b213177a2dd3cda28298ab71c886aa2d4f0` | `956733dce1615de4fc8ff1c631c00eec9b2e1953` | App 修复：五处 `Icons.*` 改用已有 `AppIcons` 角色；Composer 在可用高度不足 160dp 时保留 1 行，但不降低 ChatList 的 32dp 断言；compact 手机横屏显示历史菜单入口；两条过时品牌断言对齐“知川助手”。 |
| `30fad6016f3261030875131c7f1005771d96b53a` | `ad546b213177a2dd3cda28298ab71c886aa2d4f0` | 恢复现有 PR5 Workflow 中独立的 Runtime Runner 合同、Stage 2 输入预检/规范矩阵、Route Guard，并将这些项目纳入 Aggregate；未新增 Workflow。 |

完整 diff 见 `round/changes.patch`，修改文件快照见 `round/changed-files/`，提交父链见 `round/commits.tsv`。

## 已取得的验证事实

- 本地 `python3 -I -B tooling/ohos/tests/run-gates.test.py`：**35/35 OK**，原始输出见 `round/runner-contract-baseline.log`。
- 本地 `git diff --check` 通过；Workflow YAML 可解析；新增 shell 脚本通过 `bash -n`。
- 当前 PR5 自动运行（PR event）[run 52879444209](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52879444209)，attempt 1，Head `30fad6016f3261030875131c7f1005771d96b53a`。快照见 `round/ci-snapshot.json`（2026-12-31T09:43:51+08:00）：
  - Runner contract：**SUCCESS**
  - DSH Suite security：**SUCCESS**
  - Runtime Node tests and route guard：**SUCCESS**
  - Android JVM and debug build smoke：**SUCCESS**
  - Stage 2 input preflight：**FAIL**（当前 Head 没有真实 `tooling/ohos/gate-inputs.json`；36 项输入未配置，必须保持 fail-closed）
  - Stage 2 full matrix：**FAIL**（未取得 READY 输入，不能视为 PASS）
  - Flutter shard 1/2/3：**FAIL**；Flutter shard 0：快照时 **in_progress**
  - Aggregate：快照时尚未出现在 job 列表
- 本机没有 Flutter/Dart SDK，App 的编译和四分片结果只以 GitHub 实际运行为准；本包不把静态检查或旧证据当成 Flutter 通过。

## 包内文件

- `README.md`：本说明。
- `round/changes.patch`：相对固定起点 `956733d…` 到当前 Head `30fad60…` 的完整 diff。
- `round/changes.stat`：diff 统计。
- `round/commits.tsv`：本轮两个提交的 SHA、父 SHA、标题。
- `round/changed-files/`：9 个修改文件的当前快照。
- `round/runner-contract-baseline.log`：本地 35 项 Runner 合同原始输出。
- `round/ci-snapshot.json`：上述 PR5 run 的 job 状态快照。
- `before/`：本轮开始时下载并校验的 14 个 956733d… 基线 artifact 原始 ZIP，以及展开的日志、JSONL、统计和 API 快照（Push run 52749124117 / PR run 52749131363）。

## 明确未包含与未宣称

- 本包不包含工作区内部备忘录、交接手册、用户文件、凭据、签名材料或 Secrets。
- 本轮仍未完成 A1 的固定 Base/原 Head 同环境四分片配对；A5 的其余 Flutter 失败和 Golden 目视核对未完成；A6 四片全绿未完成。
- Stage 2 的真实 7+1 输入仍不可用；不得把本包的 Runner 合同成功或 Route Guard 成功当作完整 Stage 2 PASS。
- 本包不宣称 PR #5、Stage 2 或 Phase 0 已验收，也没有合并 PR 或修改 Base。

运行入口：<https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52879444209>
