# ZA-P0-PR4B T2 RUN-001 — 一次性双基线执行

- 专项分支：`evidence/za-p0-pr4b-t2-run-001`
- 创建起点：`4cbe292e90aca3eb858d6bd1702a3968eb762786`
- 原始 Head：`f567728ac489115953ed7f110d2c3c39caaea68f`
- 执行入口：`.github/workflows/za-p0-pr4b-t2-run-001.yml`
- 当前状态：工作流已建立，尚未启动测试。

## 输入归档

只需把本任务提供的原始辅助输入包上传为：

`evidence/za-p0-pr4b-t2-run-001-inputs/T2-RUN-INPUTS.tar.gz`

固定 SHA-256：

`fe9729bfebbeba0015e2a39950fa3974ce549af5126e5d38320e8f8c2fb95332`

该归档只含原始包中六个文件：两份原始差分、原始 `run-pair.py`、`check_python.py`、`parse_discovery.py` 和其 README。工作流会逐文件核验成员集合、字节数与 SHA-256，然后解包到 Runner 临时目录。它不包含产品构建产物。

**重要：上传归档必须单独形成一个 commit，且该 commit 只能新增上述一个文件。** 工作流只监听此专用分支上的该路径首次新增 push；工作流文件自身、README 及其他提交不会触发。若路径此前已经存在，或该 commit 同时改动其他文件，工作流会 fail-closed。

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

成功触发后，Actions Run 会绑定输入归档新增 commit 的 SHA。若环境门禁、输入身份、清单哈希、差分应用、npm 完整性或任一测试/比较条件失败，原始失败必须保留并交主管复核。工作流结束不等于 T2 PASS。
