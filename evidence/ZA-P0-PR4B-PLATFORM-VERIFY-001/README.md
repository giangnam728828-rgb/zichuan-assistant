# ZA-P0-PR4B-PLATFORM-VERIFY-001 · Runtime 平台验证

**平台证据未收口。** 2026-12-30 01:02:48–01:09:06 UTC，唯一一次 GitHub Actions Job 结束，Run 与 Job 均为 `completed / failure`。原生 ARM64 构建和归档哈希校验成功，但 `dir-permission` 未按预期拒绝，且全量 ELF 静态检查未通过。两份 Artifact 上传成功。没有重跑、剔除场景、改写结论或修改产品。

```text
T1_ARM64_RUNTIME_PROFILE = FAIL
T2_ELF_16K_STATIC = FAIL
T3_ANDROID_16K_DEVICE = NOT_RUN
T4_OHOS_DEVICE = NOT_RUN
```

| 项目 | 结果和未完成事项 |
|---|---|
| T1 | 两个控制项通过；执行 24/24，23 PASS、1 FAIL、0 跳过。保留目录权限负例的 4 条失败断言，根因待另行裁决。 |
| T2 | 1,223 个 rootfs ELF + 4 个 JNI，1,152 STATIC_PASS、75 FAIL。尚未满足全量静态条件。 |
| T3 | 未验证 APK ZIP 对齐或 Android 16 KiB 设备运行。 |
| T4 | 未验证 OpenHarmony SDK、HAP、ABI 或实机生命周期。 |

## 来源与执行边界

| 项目 | 可复核定位 |
|---|---|
| 固定源码 | [PR #4](https://github.com/giangnam728828-rgb/zichuan-assistant/pull/4) · `ai/phase0-pr4a-dsh-suite-security` · [`2e7f4fe807c172395c43503135e7789500e84e48`](https://github.com/giangnam728828-rgb/zichuan-assistant/commit/2e7f4fe807c172395c43503135e7789500e84e48) |
| 交付分支 | [`evidence/za-p0-pr4b-platform-verify-001`](https://github.com/giangnam728828-rgb/zichuan-assistant/tree/evidence/za-p0-pr4b-platform-verify-001) |
| C1 · 执行提交 | [`aecbbf8c0daf0ef2db42d74124fb32a22a03bcdf`](https://github.com/giangnam728828-rgb/zichuan-assistant/commit/aecbbf8c0daf0ef2db42d74124fb32a22a03bcdf)，唯一父为上列固定源码，仅增加 [workflow](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/aecbbf8c0daf0ef2db42d74124fb32a22a03bcdf/.github/workflows/za-pr4b-runtime-platform-evidence.yml) |
| C2 · 交付提交 | 仅增加本 README，父为 C1；见[分支提交记录](https://github.com/giangnam728828-rgb/zichuan-assistant/commits/evidence/za-p0-pr4b-platform-verify-001)。提交不能把自身 SHA 写进自身内容；精确 C2 SHA 见独立交付回执或下列命令。 |
| GitHub Actions | [Run 52651078366](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52651078366) · [Job 162936223788](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52651078366/job/162936223788) · `push` · attempt 1 · `ubuntu-24.04-arm` |

```bash
git log -1 --format='%H %P' -- evidence/ZA-P0-PR4B-PLATFORM-VERIFY-001/README.md
git diff --name-status 2e7f4fe807c172395c43503135e7789500e84e48..HEAD
```

在证据分支上执行。工作流只监听指定分支上的工作流文件变更；报告提交不应重新执行测试。Actions 的 `head_sha` 是 **C1**，构建和测试的 checkout 是 **固定 PR4 SHA**，两者不能混用。`source/run.txt`、`source/parents.txt`、`source/changes.tsv`、`source/baseline.sha256` 记录证据链。工作流只授予 `contents: read`，不持久化 checkout 凭据，不引用仓库 Secrets，未向 PR4、PR5 写入或发布应用。

## GitHub Actions 原始证据

| Artifact（点击下载；GitHub 可能要求登录） | 字节数 | GitHub 到期时间 UTC |
|---|---:|---|
| [za-pr4b-platform-52651078366-1 · 18199571925](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52651078366/artifacts/18199571925) | 4,597,228 | 2027-01-29 01:09:00 |
| [za-pr4b-rootfs-52651078366-1 · 18200215701](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52651078366/artifacts/18200215701) | 555,238,968 | 2027-01-06 01:09:01 |

[官方 Artifact 列表及 digest](https://api.github.com/repos/giangnam728828-rgb/zichuan-assistant/actions/runs/52651078366/artifacts) · [Job 日志及各步骤](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52651078366/job/162936223788)。步骤 6、7 构建与哈希通过；8、9 原驱动和复核失败；10 静态失败；11–13 收集和上传成功；14 最终检查如实失败。大文件不在 Git 内。请在到期前保存两份原件。

公开下载回读：诊断 ZIP 与 GitHub API 的大小及 SHA-256 相符，314 个成员 CRC 正常，除清单自身外 313/313 文件哈希全部吻合，无额外文件或缺项。Runtime ZIP 与官方大小及 SHA-256 相符，11 个成员的 CRC、SHA-256 均与 `build/output.sha256` 和诊断副本一致；包内 XZ 的 SHA-256 及独立解压 2,467,287,040 字节 TAR 的 SHA-256 均与 manifest、`verified.json` 一致。源码清单 260/260 项在固定源码树上校验通过，工作流副本与 C1 逐字节相同。

### 如何复核

使用下方所列 GitHub 原始文件，不要把外层 Artifact ZIP 的摘要当成内部 XZ 或 TAR 的摘要。原始命令、退出码和每项判定分开保存。以下路径均相对**诊断 Artifact 解压根目录**：

| 要检查什么 | 原始位置 |
|---|---|
| 环境与基线 | `host/{os-release,runner.log,packages.tsv,node.log}`；`source/{run.txt,parents.txt,changes.tsv,workflow.yml,baseline.sha256,pins.json,series}` |
| 输入及构建 | `build/{prefetch.jsonl,prefetch.stderr,command.txt,stdout,stderr,exit,manifest.json,build-report.json,verified.json,output.sha256}`；`build/{dsh-patches.json,dsh-patch-target.json,jnilibs.json,jniLibs/}` |
| T1 命令与总判定 | `t1/{command.txt,stdout,stderr,exit,result.json,assessment.log}`，`t1/profile/{matrix.json,dsh-web.patch.yml}` |
| T1 单项 | `t1/profile/<场景>/{command.json,stdout,stderr,mutation.json,assessment.json,disposals.jsonl}`。每次实际执行的参数、退出码、进程回收、脱敏次数与流哈希在 `command.json`。`dump` 与 `cli` 按原驱动只有控制记录，不要求场景评估和处置跟踪。 |
| T2 逐文件 | `t2/elf.jsonl` 每行一个实体，`t2/readelf.txt` 为原始工具输出；`t2/{result.json,failures.json,build-report-delta.json,symlinks.json,scan.log,scan.stderr}` |
| T3、T4 与总状态 | `host/device-scope.txt`、`source/ohos-simulation.md`、`summary.json`、`SHA256SUMS.txt` |

把诊断包与原始构建包分别解压到 `diagnostics/` 和 `runtime/`，不需要执行归档内的任何二进制文件：

```bash
(cd diagnostics && sha256sum -c SHA256SUMS.txt)
(cd runtime && sha256sum -c ../diagnostics/build/output.sha256)
A=runtime/arm64-v8a/assets/runtime
sha256sum "$A/rootfs-arm64-v8a.tar.xz"
set -o pipefail
xz -dc "$A/rootfs-arm64-v8a.tar.xz" | sha256sum
jq '{runtimeVersion,rootfsSha256,tarSha256}' "$A/manifest.json"
jq '{passed,controls,cases}' diagnostics/t1/result.json
jq -c 'select(.status == "FAIL") | {path,machine,elfClass,ptLoadCount,p_align,errors}' diagnostics/t2/elf.jsonl
```

完整清单 `SHA256SUMS.txt` 不包含自身；`build/output.sha256` 以原始构建包根为基准。`source/baseline.sha256` 在固定 PR4 源码树中复查，不是在诊断包内执行。

## T1 · 原生 ARM64 构建与真实 Profile

在 GitHub 托管的 Linux ARM64 上检查实际架构、系统及 chroot，按源码 pins、锁与 SRI 核准同字节下载缓存。缓存命中不代替构建。构建使用基线脚本、生产补丁及锁文件；没有用预制 rootfs 替换输出。执行入口如下，分步命令和环境以工作流及原始日志为准：

```bash
export COMPRESS=xz
export RUNTIME_LAYERS=0
export RUNTIME_OUT="$RUNNER_TEMP/za-runtime-evidence"
bash runtime/build-runtime.sh arm64-v8a
xz -dc "$RUNTIME_OUT/arm64-v8a/assets/runtime/rootfs-arm64-v8a.tar.xz" > "$RUNNER_TEMP/za-rootfs.tar"
# 在压缩包、TAR、manifest、build-report 的 SHA 和固定版本全部核对后：
sudo python3 runtime/tests/run-suite-profile.py \
  "$RUNNER_TEMP/za-rootfs.tar" \
  "$RUNNER_TEMP/za-runtime-evidence/arm64-v8a/assets/runtime/manifest.json" \
  "$RUNNER_TEMP/za-profile-evidence"
```

- Runner：`ubuntu24-arm64` / `20261213.212.1`，Ubuntu 24.04.5 LTS，Linux `7.0.0-1020-azure`，`aarch64` / `arm64`，4 核 Neoverse-V3，`getconf PAGE_SIZE=4096`。Python 3.12.3（普通与 sudo）、GNU chroot 9.4 实测成功，binutils 2.42、Node 24.22.1、npm 11.19.1。其余版本见 `host/packages.tsv`。
- 预取 855 个已固定对象，含 661 个 npm、187 个 Ubuntu deb、3 个 JNI deb 和其余 4 个原件。使用基线 `input_store.py` 核验一致字节后填入 Runner 本地缓存；`RUNTIME_INPUT_STORE_URL` 是 Runner 本地 `file://` 目录，不是新的锁或版本源。逐项来源和请求错误见 `build/prefetch.jsonl`。
- 构建退出码 **0**。`arm64-v8a`，DSH `0.2.2-rc.1`，Node `24.22.1`，Runtime `r16-dsh0.2.2-rc.1-node24.22.1-ubuntu24.04.5-0726c96870d9`。
- XZ SHA-256：`91f7e1c77aa54eb50bedd0a6865da39f91761fd628e3965a18159d666d2288be`；manifest 的 `tarSha256` 和 Runner 实际解压 TAR SHA-256 一致，均为 `21e7e54157136e398c43495691246a8cb8a8c1e06944ec656378ad654811c9f3`。完整 manifest 及 build-report 见上表。哈希校验不等于 Profile 通过。
- 原驱动退出码 **1**；`dump`、`cli` 各退出 0。24 个场景共执行 **709** 条检查，4 条失败，全在下表的 `dir-permission`。逐项复读矩阵、评估、命令和处置事件：73,442 次 begin 与 73,442 次 end 按 ID 配对（含故意失败的处置）；无 pending 残留、watchdog、超时或提前退出。26 个子进程及进程组均已回收。52 份 stdout/stderr 的保存字节摘要逐一核对成功；基线驱动对输出执行了 27 处脱敏，保留 `raw_sha256` 及保存摘要，并非声称能还原脱敏前的原文。

`dump` 与 `cli` 是两个独立控制项，不计入 24 个场景。负例按[原始驱动](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/2e7f4fe807c172395c43503135e7789500e84e48/runtime/tests/run-suite-profile.py#L252-L461)的预期拒绝和清理断言判断，子进程非零退出不自动等于场景失败。驱动的总退出码、超时、watchdog、缺项与失败断言另行核对。未对失败场景做筛选或重试。

| 场景 | 判定 | 子进程 exit | 检查数 | 处置完成/开始 |
|---|---|---:|---:|---:|
| positive | PASS | 0 | 40 | 5536/5536 |
| pair | PASS | 0 | 39 | 5536/5536 |
| second | PASS | 0 | 36 | 2768/2768 |
| restart | PASS | 0 | 38 | 2785/2785 |
| missing | PASS | 1 | 25 | 2746/2746 |
| dependency | PASS | 1 | 25 | 2746/2746 |
| tools-missing | PASS | 1 | 26 | 1767/1767 |
| invalid | PASS | 1 | 26 | 2746/2746 |
| throw | PASS | 0 | 27 | 2755/2755 |
| duplicate | PASS | 0 | 26 | 2753/2753 |
| wrong-name | PASS | 1 | 26 | 2746/2746 |
| wrong-version | PASS | 1 | 26 | 2746/2746 |
| permission | PASS | 1 | 26 | 2746/2746 |
| dir-permission | FAIL | 0 | 29 | 2768/2768 |
| syntax | PASS | 1 | 25 | 2746/2746 |
| recovery | PASS | 0 | 36 | 2768/2768 |
| metadata-missing | PASS | 1 | 26 | 2746/2746 |
| metadata-escape | PASS | 1 | 26 | 2746/2746 |
| metadata-read-error | PASS | 1 | 27 | 2746/2746 |
| metadata-malformed | PASS | 1 | 26 | 2746/2746 |
| metadata-nested | PASS | 1 | 26 | 2746/2746 |
| entry-escape | PASS | 1 | 26 | 2746/2746 |
| dispose-error | PASS | 1 | 37 | 2772/2772 |
| overlap | PASS | 0 | 39 | 5536/5536 |

### 失败现场：`dir-permission`

`mutation.json` 记录将 `/opt/dsh/node_modules/zichuan-suite/lib` 目录权限设为 `0o0`，入口内容哈希未变。预期 `reject before registration`；实际 `command.json` 记录退出 0、未超时。`assessment.json` 显示 `errors=[]`，`state=2`、`listening=true`，2 个工具、3 条路由和 1 个区段可见；计数 `registry.plugin=1`、`apply=0`、`closed=1`。进程正常退出和清理配对不能抵消负例失败。4 条原始失败断言为：

```text
no registration attempt
explicit failure
real empty activation state at audit and after rejection
no half-active plugin
```

原始记录：`t1/stdout:14`，`t1/profile/dir-permission/{mutation.json,command.json,assessment.json,stdout,stderr,disposals.jsonl}`，详见 `assessment.json:132–211`。本次按指定 `sudo` / `chroot` 运行，没有为该负例变更执行身份。权限语义与断言预期的差异需要独立复核；本次没有对照实验证明唯一根因，也没有将失败改判为环境豁免。

## T2 · 所有 ELF 与 Android JNI 的 16 KiB 静态检查

逐一读取 TAR 普通文件的 ELF 魔数，不依赖扩展名或原构建报告的筛选。符号链接单列，不冒充额外 ELF 实体。核对构建扫描清单和所有产出的 JNI `.so`、源树中已有的 Android 库；基线 Git 没有跟踪 `.so`、`.aar`、`.apk` 或 `.aab`，未构建 APK，不能推断其他构建阶段或未来 APK 的库也已覆盖。

以 ELF 头和程序头解析结果对照 `readelf -W -h -l`。每条记录包含路径、SHA-256、ELF class、machine、文件类型、全部 `PT_LOAD` 索引与 `p_align`、最小值和判定。`STATIC_PASS` 仅表示该文件的静态检查通过。无 `PT_LOAD` 时最小值为 `null`，按任务书计 **FAIL**；这不同于实际测到 `p_align < 16384`，也不等于证明该文件会在设备上加载失败。架构不符或解析异常同样保留失败记录。

[基线的 `is_go_arch_object`](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/2e7f4fe807c172395c43503135e7789500e84e48/runtime/lib/rtbuild.py#L1086-L1088) 匹配整个 `usr/share/go-` 前缀，[构建期检查](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/2e7f4fe807c172395c43503135e7789500e84e48/runtime/lib/rtbuild.py#L1725-L1765) 会先跳过该类路径。T2 不沿用这一排除规则：交叉编译输入和测试样本照样逐文件判定，但不将它们误称作 Android 实际加载的库。`build-report-delta.json` 的 `additional` 表示 T2 比构建报告多查到的路径，`missing` 才是原报告中有而 T2 未覆盖的路径。

原始 TAR 共 58,794 项，含 49,268 个普通文件、2,100 个符号链接；文件头扫描找到 **1,223** 个 rootfs ELF。原构建报告列出 1,171 个，T2 缺失 0、另查出 52 个，全部在 `usr/share/go-1.22/`。`coverageErrors` 的原始清单差异保留。另检查 4 个 Android JNI `.so`。按路径核对 1,227 条独立记录及其 `p_align` 数组，没有重复或丢失的原报告项。

| 文件来源 | 数量 | STATIC_PASS | FAIL |
|---|---:|---:|---:|
| 构建报告中的 rootfs ELF | 1,171 | 1,148 | 23 |
| 额外识别的 Go 交叉编译输入与测试文件 | 52 | 0 | 52 |
| Android JNI | 4 | 4 | 0 |
| 合计 | 1,227 | 1,152 | 75 |

75 个失败文件按以下优先级**只计一次**：

1. **58** 个 `ET_REL` 没有 `PT_LOAD`，无法给出最小对齐值。其中 AArch64 26 个、其他架构 32 个；包含原构建器的 23 个无 `PT_LOAD` 告警。
2. **8** 个带 LOAD 的非 AArch64 样本实测小于 16,384：6 个最小值为 4,096，2 个为 2。后两项同时有 `readelf` 诊断，保留为失败，未跳过。
3. **9** 个其余样本有 LOAD 且最小值达标，但架构不符合 AArch64 要求。

上述三组中合计 49 个非 AArch64，不应再加 49 次失败。**没有发现带 `PT_LOAD` 的 AArch64 文件数值低于 16,384；这不等于 T2 通过**。完整文件和各段原值在 `t2/elf.jsonl`，75 项失败原文在 `t2/failures.json`，含错误诊断的两个样本为 `usr/share/go-1.22/src/debug/elf/testdata/` 下的 `go-relocation-test-gcc930-ranges-no-rela-x86-64` 和 `go-relocation-test-gcc930-ranges-with-rela-x86-64`。

| 构建产出 `arm64-v8a/jniLibs/arm64-v8a/` | ELF | 每个 `PT_LOAD.p_align`（字节） | 结论 |
|---|---|---|---|
| `libandroid-shmem.so` | ELF64 AArch64 | 16384, 16384, 16384 | STATIC_PASS |
| `libproot-loader.so` | ELF64 AArch64 | 16384, 16384 | STATIC_PASS |
| `libproot.so` | ELF64 AArch64 | 16384, 16384, 16384 | STATIC_PASS |
| `libtalloc.so` | ELF64 AArch64 | 16384, 16384, 16384 | STATIC_PASS |

## T3 · Android 16 KiB 实机 / 模拟器

`ANDROID_16K_DEVICE_RUNTIME=NOT_RUN`。没有可用且经确认的 Android 16 KiB 环境。执行侧仅在本地 Ubuntu 用户空间观察到 `getconf PAGE_SIZE` 为 `4096`，无可用 adb 或 emulator；这不是 Android 设备验证。未采集设备型号、Android 版本、fingerprint、ABI 或 16 KiB 页大小实测，也没有本次 APK 哈希、未压缩 `.so` 的 ZIP 偏移检查、兼容模式状态、应用/Runtime 启动、插件加载、资源释放、设备日志或截图。没有修改设备数据、权限或设置。**ELF、APK ZIP 和设备生命周期是三项不同检查。**

## T4 · OpenHarmony

`OHOS_DEVICE_VALIDATION=NOT_RUN`。无已确认的官方 SDK、hdc 工具链或真实目标设备；未验证 SDK 编译、目标 ABI、HAP 构建、真实设备生命周期、Runtime 加载及关闭。未将 Linux 仿真当作替代运行。

[Linux Simulation 文档第 3 行](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/2e7f4fe807c172395c43503135e7789500e84e48/runtime/ohos/sim/README.md#L3)记录的是 DSH `0.2.1-rc.4`、Node `24.22.1`；[PR4 Android 构建脚本](https://github.com/giangnam728828-rgb/zichuan-assistant/blob/2e7f4fe807c172395c43503135e7789500e84e48/runtime/build-runtime.sh#L46-L50)固定 DSH `0.2.2-rc.1`、Node `24.22.1`。DSH 版本不同，旧仿真结果不能复用为本次证据；即便版本一致，Linux 也不能替代 OpenHarmony SDK 与实机。见 `source/ohos-simulation.md`、`host/device-scope.txt`。

## SHA-256 清单

完整逐文件清单见诊断包内 `SHA256SUMS.txt`、`build/output.sha256` 和 `source/baseline.sha256`。以下为官方 ZIP 摘要与可直接用于复核的关键哈希：

```text
1a523afd96e2d27d5e96385d4fec3ec48fc73f9aecf0a1ef8eb3372adad01f02  18199571925.zip
7a862a54baffc2318482eb79dfe978b78def8aca998547d32741bcf3f8f2ff7c  18200215701.zip
01be07b0af109643f9987713375f4537500f7f59d3bc9fd6f877e53eaef47444  SHA256SUMS.txt
27139290c873ca6fbe689a2ba1ea7ddc84e91b65a95e6725e9eb72b54736c8f3  build/output.sha256
cf2da06bf74f44d3859daaab4e487a009321f4a50004a4750e26d71b89869f1e  source/baseline.sha256
4fa2031770424c8d09ea63500c7bccd3fd7f1c4126c018688427138659c4f03a  source/workflow.yml
097eb7a59f9e547dab36be2b2241f0920686489287f20b9db1b0e3e68e7ca199  build/manifest.json
bf5e5d67067674b991f8e876b666ac84639d43100671670d60818afdf83dd40a  build/build-report.json
4932b442328dfca3102842ef11d27dad85977a897884f43df78985235c722f8e  t1/profile/matrix.json
89c522336f79a15e2eb4bd9a0107a46d2b5b23f7d451515bc4755c8239f108ac  t1/profile/dir-permission/assessment.json
b329a2551fe857f30dcb2bce92a49c1f690b6adcbf397fee46a10b4a7932b97f  t1/profile/dsh-web.patch.yml
c102099336c1406ca1c295cc4d6f363893ceae863e120341f2710e5ceca9e73e  t2/elf.jsonl
539183cc0630eb70515fe58d0ea3f1f0ad198966be7787dc677c7bc2d2758ee7  t2/failures.json
0875b4f1d7aac3cec95a9c48dbbcbd85c3f80d337be69780c6f7c766af24a3a9  summary.json
```

## 交付边界

此报告由编码方提交，供 ChatGPT 直接独立复核；不代表 PR4 或 PR5 已验收、可合并或可发布，也不证明任一目标设备已兼容。两个 PR 继续保持 Open / Draft / 未合并。
