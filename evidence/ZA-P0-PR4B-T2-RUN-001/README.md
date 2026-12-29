# ZA-P0-PR4B T2 RUN-001 — 一次性双基线执行

- 专项分支：`evidence/za-p0-pr4b-t2-run-001`
- 创建起点：`4cbe292e90aca3eb858d6bd1702a3968eb762786`
- 原始 Head：`f567728ac489115953ed7f110d2c3c39caaea68f`
- 执行入口：`.github/workflows/za-p0-pr4b-t2-run-001.yml`
- 任务：`ZA-P0-PR4B-T2-RUN-001-WORKFLOW-FIX-001`。原 Run `52567948380` 在事件校验时退出，未启动测试。本修复不代表验收。

## 输入归档

原件已在 `c3a0a07e74102c8cd97588577c1e931f066ed5b2` 中，禁止重传、覆盖或重打包：

`evidence/za-p0-pr4b-t2-run-001-inputs/T2-RUN-INPUTS.tar.gz`

固定 SHA-256：

`fe9729bfebbeba0015e2a39950fa3974ce549af5126e5d38320e8f8c2fb95332`

该归档只含原始包中六个文件：两份原始差分、原始 `run-pair.py`、`check_python.py`、`parse_discovery.py` 和其 README。工作流会逐文件核验成员集合、字节数与 SHA-256，然后解包到 Runner 临时目录。它不包含产品构建产物。

## 仅一次的受控触发

1. 先在原件提交上只修改本说明和专用工作流，单独快进推送并回读；此步不触发执行。
2. 确认上一笔没有启动 Run、父树无标记，才可单独新增 `evidence/ZA-P0-PR4B-T2-RUN-001/EXECUTE-RUN-001-RETRY-001.txt`，以任务 ID 为第一行。仅此路径在专项分支上的 push 匹配触发器。
3. 只允许 attempt 1。以事件 before / after、本地 HEAD、两层单父关系、无重命名的完整 Git 差异和归档 blob、SHA-256 核验授权。不依赖事件中的变更文件数组。拒绝重跑、修改标记、删除后重加、夹带文件和任意后续提交。失败仅留证，不追加执行。

## 执行环境

- GitHub-hosted `ubuntu-24.04` 标准 x64 VM，不使用 `ubuntu-slim`。
- Python `3.12.15`，Node `24.22.1`。
- 普通用户；运行前独立检查 Linux、X64、UID/EUID、Runner 元数据及容器标记。
- 原始 JS 从固定 Head 的锁文件 URL 下载，校验 npm SHA-512 integrity，再校验 JS SHA-256。
- 仅执行原始 `04-python/run-pair.py`；不修改测试、差分、Runtime、产品代码或现有 CI。
- `GITHUB_TOKEN` 仅授予 `contents: read`；测试子进程采用 helper 脚本限定环境，不注入 token 或 secrets。
- 原始输出与 SHA256 清单作为短期 Actions artifact 上传，保留 14 天。之后由 ChatGPT 主管独立审计，不自动授予 T2。

## 禁止范围

不修改 `main`、产品分支、PR #4/#5 或任何现有工作流；不创建 PR、不合并、不发布。不要手动编辑这个工作流去改变测试条件。不要把 ARM64/PRoot 或其他模拟环境结果替代本次双基线。

## 触发结果

Run 绑定标记提交。核对 GitHub 提供的 artifact SHA-256 后解压，在根目录执行 `sha256sum -c SHA256SUMS.txt`。`status.json` 记录触发信息、步骤结果、运行阶段和两侧 discovery 的实际状态。`logs/`、`preflight/` 为工作流执行日志及门禁材料；平台自带步骤（如 checkout 和 setup）的完整控制台日志由对应 Actions Run 提供。

若已执行，核对 `pair.stdout`、`pair.stderr`、`run-pair/{head,candidate}/out/` 的原始输出、退出码和测试行，以及 `run-pair/comparison/`。未启动写 `NOT_RUN`；只有重定向文件且无启动证据写 `UNCONFIRMED`；解析结束不表示测试通过。单侧结果、比较失败、同名失败、跳过和人工复核项不得当作双基线通过。最终由 ChatGPT 主管裁决。
