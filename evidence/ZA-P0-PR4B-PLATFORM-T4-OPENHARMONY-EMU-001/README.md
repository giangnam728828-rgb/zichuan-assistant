# ZA-P0-PR4B-PLATFORM-T4-OPENHARMONY-EMU-001｜证据说明与执行回执

- **产品源码固定基线：** `2e7f4fe807c172395c43503135e7789500e84e48`（tree `08a6a1f5e8c235c917d0ec209395997e783ae8bd`，所有执行 job 均 detached checkout 该 SHA，构建/检查后 tracked working tree 干净，`changed-files.txt` 为空）。
- **证据分支：** `evidence/za-p0-pr4b-platform-t4-openharmony-emu-001`
- **证据分支起点 / 直接父提交：** `4ce31a7823d535e49346de38d3433d32832ad2d2`
- **提交纪律：** 本分支相对起点只新增 `evidence/ZA-P0-PR4B-PLATFORM-T4-OPENHARMONY-EMU-001/` 一个目录；未修改 PR #4、PR #5、`main`、任何 tag/Release 或正式 CI workflow。
- **PR 基线复核：** PR #4 与 PR #5 全程保持 Open / Draft / Unmerged（`source/pr4-pr5-baseline.json`、`source/remote-refs-baseline.txt`）。
- **最终完整运行状态：** **`BLOCKED_AOT_UNAVAILABLE`**（同时存在 `BLOCKED_SIGNING_PROFILE`）；**实体 OpenHarmony 设备：`T4_PHYSICAL_DEVICE_NOT_RUN`**。
- **已真实完成的子阶段：**
  1. **真正的 Oniro OpenHarmony 7.0 ARM64 模拟器启动并经 HDC 连接成功**：guest `uname -m` = `aarch64`，`const.ohos.apiversion` = `26`，`const.product.software.version` = `OpenHarmony 7.0.0.39`（Oniro 官方预构建 `v7.0.7` ARM64 镜像，非 DevEco HarmonyOS 模拟器、非 Previewer）。
  2. **OpenHarmony API 26 SDK `26.0.0.38` 安装与 ArkTS 静态检查**（含官方 SDK 基础检查、非官方 `--hms-stubs` 检查及去掉 `--werror` 的对照检查）。

---

## 一、按任务书 §7 格式的 12 项回执

### 1. 源码基线：SHA / 是否完全匹配
- 期望与实测均为 `2e7f4fe807c172395c43503135e7789500e84e48`，tree `08a6a1f5e8c235c917d0ec209395997e783ae8bd`。
- ArkTS job 与 Oniro 模拟器 job 均 detached checkout 固定 SHA，检查后 `git status` 干净（`source/source-commit.txt`、`source/git-status.txt`、`source/post-check-git-status.txt` 见 `source/source-commit.txt` 内嵌段落与 `build/base-check/`）。产品源码只读、零修改。

### 2. 云主机：OS、架构、CPU/RAM/磁盘、KVM、QEMU、加速方式
- 本地执行沙箱预检：`environment/executor-sandbox-host-preflight.txt`（Linux x86_64 沙箱，用于 API 检索与本地哈希复核）。
- 实际 Oniro 模拟器运行宿主：GitHub hosted `ubuntu-24.04-arm` runner，Linux **aarch64**（ARM Neoverse-N2，4 vCPU，RAM 15Gi），**无 `/dev/kvm`**，因此 ARM64 guest 通过 QEMU **TCG 软件加速**运行：`-accel tcg,thread=multi -cpu max,pauth-impdef=on`。
- QEMU 版本：Ubuntu apt `qemu-system-aarch64` 8.2.2（`environment/qemu-version.txt`、`environment/oniro-qemu.log`）。

### 3. OpenHarmony Emulator：发行版/镜像、API、guest 架构、HDC target
- 工具与镜像：Oniro App Builder CLI `@oniroproject/oniro-app` `0.23.0`；预构建 Oniro ARM64 模拟器 release **`v7.0.7`**，URL `https://github.com/eclipse-oniro4openharmony/device_board_oniro/releases/download/v7.0.7/oniro_emulator_arm64.zip`，ZIP 大小 `951605156` bytes，SHA-256 `8f7b373fc3068bb37ab3cc09fa1b2661bee9434503c5e53afba47fcabecafcb3`（与 GitHub release asset digest 及包内 `SHA256SUMS` 双重核对一致，见 `environment/oniro-emulator-version.txt` 和 `environment/image-internal-sha256-check.txt`）。
- 启动命令（`environment/launch-command.txt`）：`run.sh --headless --gpu off --audio none -a tcg -q /usr/bin/qemu-system-aarch64 -s 4 -m 4096M <IMG_DIR>`。
- 真实 guest 事实（run `52688625198`，`environment/emulator-device-facts.txt`、`environment/emulator-verification.json`）：
  - `hdc list targets`：`127.0.0.1:55555`（`environment/hdc-targets.txt`）
  - `hdc shell uname -m`：`aarch64`
  - `hdc shell uname -a`：`Linux localhost 6.6.101 #8 SMP PREEMPT_DYNAMIC Tue Dec 22 21:57:36 CST 2026 aarch64 Toybox`
  - `hdc shell param get const.ohos.apiversion`：`26`
  - `hdc shell param get const.product.software.version`：`OpenHarmony 7.0.0.39`
  - `hdc shell param get const.ohos.fullname`：`OpenHarmony-7.0.0.39`
  - `hdc shell param get const.product.cpu.abilist`：`arm64-v8a`
  - 不存在或空值 param 原始报错保留未篡改：`bootevent.boot.completed`、`const.product.cpu.abi`、`const.product.arch` 均返回 `Get parameter "..." fail! errNum is:106!`；`const.product.devicetype` 为 `default`（详见 `environment/emulator-summary-notes.txt`）。
- **模拟器系统截图**（仅证明 Oniro 系统正常显示，**不是产品 UI**）：
  - 锁屏 VNC 抓图（时间 `05:39`、`30 Dec Wed`、底部手势条清晰可见）：`runtime/screenshots/oniro-lockscreen-emulator-system-run52686794271-vnc.png`（同一 `v7.0.7` 镜像、相同启动参数在 run `52686794271` 的稳定锁屏画面；说明见 `runtime/screenshots/README.txt`）。
  - 权威 run `52688625198` 的 VNC 与 `snapshot_display` + `hdc file recv` 抓图：`runtime/screenshots/oniro-vnc-1.png`、`runtime/screenshots/oniro-hdc-snapshot.jpeg`（采集时屏幕处于空闲息屏/屏保态）。
- HDC 工具链可复现细节：官方 `toolchains-linux-x64-26.0.0.38-Release.zip`（内层 zip SHA-256 `50b8c27dbba4d9ee34840613b08f988cd164e30d46dadaa149883b6f14fd83b7`）中的 `hdc Ver: 3.2.0f` 为 x86_64 ELF。在 aarch64 宿主上通过 `qemu-x86_64` + Ubuntu noble x86_64 sysroot（SHA-256 经官方 `Packages.xz` 校验）运行，并**预先手动启动常驻 `hdc -m` server**（避免 aarch64 内核无 binfmt_misc 时子进程 `execve` x86_64 server 失败），再用 wrapper 执行客户端命令。全过程日志见 `environment/hdc-binary.txt` 与 `environment/hdc-server.log`。

### 4. SDK/toolchain：OpenHarmony SDK API/version、Java、Hvigor、Node headers
- 安装方式：`oniro-app sdk install 7.0`（exit 0），解析目录 `/home/runner/setup-ohos-sdk/linux/26.0.0`，官方 tarball `ohos-sdk-windows_linux-public_20260829.tar.gz`（`3671263766` bytes），SHA-256 `6bf6ae1efe8de0e8bd15ddbd7fac58bcb54d9620262a541b9b219439317a4c42`（与官方 `.sha256` 一致，见 `inputs/sdk-version.txt` 和 `inputs/sdk-tarball-provenance.txt`）。
- SDK 布局：`ets/`、`js/`、`native/`、`toolchains/` 齐备（`inputs/sdk-layout.txt`）；`ets/oh-uni-package.json`：`apiVersion=26`、`version=26.0.0.38`（与仓库脚本 pin `SDK_API=26` / `SDK_TESTED=26.0.0.38` 完全一致）。
- Java / Hvigor：Temurin JDK `17.0.21`；Hvigor `6.26.9`；embedding `1.0.0-e034e7a293 (release)`；forks `1`（`build/diagnostics.txt` 首行、`build/build-identity.json`）。
- Node headers：`node-v24.22.1.tar.xz`（`57669336` bytes，SHA-256 `4f5379796280cdaeb0c2f358fd04b6a16cc4fb7dfa83b5a8c91a9d963b435231`，与 Node 官方 `SHASUMS256` 及仓库 `BUILD.md` pin 一致，`VERIFIED=1`），`src` 文件 459 个（`inputs/node-headers-version.txt`、`inputs/node-headers-sha256.txt`）。

### 5. AOT：来源 SHA、artifact ID/URL、内部文件清单、SHA-256；若缺失说明阻断原因
- 目标 artifact：`ohos-aot-2e7f4fe807c172395c43503135e7789500e84e48`。
- 检索结论：**不存在**（`BLOCKED_AOT_UNAVAILABLE`）。详情与原始 API JSON 见 `inputs/aot-provenance.txt` 及 `inputs/aot-evidence/`：
  - 打包前最新 Actions artifacts 全量快照共 `284` 个，名称含 `ohos`/`aot`/`hap` 的 **0** 个，精确目标名匹配 **0** 个。
  - 固定 SHA `2e7f4fe...` 作为 workflow `head_sha` 的产物仅 3 个，全部是本次任务自己为 T3 构建的 Android APK artifact，不含 `arm64-v8a/app.so` 或 `flutter_assets/AssetManifest.bin`。
  - 固定提交 `.github/workflows/` 无 `ohos-compile.yml`（仅 5 个既有 workflow）；GitHub 提交历史查询 `.github/workflows/ohos-compile.yml` 返回 `[]`。
  - 执行机本地缓存无任何 `ohos-aot*` 或 `dsh-runtime-rawfile.zip`。
  - 本机无现成授权的 macOS ARM64 `oh-flutter 3.47.9-ohos` AOT 构建环境及华为登录门控的 Command Line Tools、OHOS libnode/Runtime 输入。按 T4-0B 硬性 Gate，完整 HAP 构建及后续运行阶段判为 `BLOCKED_AOT_UNAVAILABLE`。

### 6. Native/Runtime inputs：各自来源、版本、文件数、大小、SHA-256
- OHOS native libs（`libnode.so`、`libdsh_flock.so`、`libdsh_require_builtin.so` 等）：`NOT_RUN`，受 AOT Gate 阻断，未从 Android 产物冒充（`inputs/native-libs-manifest.txt`）。
- Runtime rawfile（`dsh-runtime-rawfile.zip`）：`NOT_RUN`，受 AOT Gate 阻断（`inputs/runtime-manifest.txt`）。
- 固定源码构建/检查脚本 SHA-256 来源哈希：`inputs/script-sha256.txt`。

### 7. HAP：构建命令、runtimeOS/compileSdkType、ABI、文件大小、SHA-256
- **完整产品 OpenHarmony HAP：`NOT_RUN`（`BLOCKED_AOT_UNAVAILABLE`）。** 因此无产品 HAP 大小/SHA-256，`build/HAP_SHA256.txt` 明确记录 `NOT_RUN`，`compileSdkType` 未在最终 HAP 上产生（任务要求的 `compileSdkType` 在最终 HAP 上无法核验，绝不伪造）。
- `build/` 下 canonical 文件属于任务 T4-2 要求的 ArkTS 静态检查（`check-arkts.sh` 不带 `--full`），其临时项目配置（仅临时副本，不回写产品源）已核验转换为目标 OS：
  - `build/base-check/temp-config/build-profile.json5`：`"runtimeOS": "OpenHarmony"`，`"compileSdkVersion": "26.0.0"`，`"compatibleSdkVersion": "26.0.0"`
  - `build/base-check/temp-config/entry__build-profile.json5`：`"runtimeOS": "OpenHarmony"`
  - `build/build-identity.json`：`verified` 字段记录临时配置身份核验通过。
- 非 `--full` 模式产出的静态检查半成品包（不含 native libs 与 Dart AOT）**不是产品 HAP**，仅其哈希列在 `build/partial-static-hap-notes.txt` 供审计区分。

### 8. HAP audit：逐项检查结果
- `audit-hap.py` 对完整产品 HAP 的审计：`NOT_RUN`（完整 HAP 未构建）。`python3 tooling/ohos/audit-hap.py --help` 已实际执行，输出保存在 `build/audit-hap-help.txt`；说明见 `build/hap-audit-report.txt`。未用占位参数运行。

### 9. 签名/安装：签名结果、公开证书指纹、安装输出；不得泄露签名秘密
- 签名与 `device.sh install`：`NOT_RUN` / **`BLOCKED_SIGNING_PROFILE`**（`signing/signing-method.txt`、`signing/public-certificate-fingerprint.txt`）。
  - 仓库外默认路径 `~/keys/dsh-ohos` 不存在，`DSH_OHOS_SIGN*` 环境变量均未设置。
  - 仓库 Actions Secrets 名称列表只有 4 个 Android release keystore 名称（从未读取其值，且任务规则禁止用于本任务）；无任何 OpenHarmony 签名 Secret（`signing/repo-actions-secrets-names-only.json`）。
  - 未运行 `keygen` 伪造私钥/CSR，未使用自签包或未验证包。
- 在真实连接的 Oniro ARM64 guest 上通过 `hdc shell bm dump -n ccchimneyyy.dsh.go` 实测确认目标 bundle **未安装**：返回 `error: failed to get information and the parameters may be wrong.`（`signing/install-result.txt`）。证据目录中没有任何 `.p12`/`.p7b`/`.cer`/私钥或密码文件。

### 10. 运行用例：逐项 PASS/FAIL/NOT_RUN + 日志/截图
详见 `runtime/test-matrix.csv`（9 列含开始/结束时间、预期、实际、结果、证据路径、说明）：

| 用例 | 结果 | 说明 |
|---|---|---|
| A 安装 | `NOT_RUN` | 受 `BLOCKED_AOT_UNAVAILABLE` 与 `BLOCKED_SIGNING_PROFILE` 阻断；`bm dump` 实测 bundle 未安装 |
| B EntryAbility 启动 | `NOT_RUN` | 产品未安装；Oniro 系统自身已启动并显示锁屏（系统截图与 `uname` 证据已归档） |
| C 页面导航 | `NOT_RUN` | 产品未安装 |
| D Native host / 本机 Runtime | `NOT_RUN` | 产品未安装 |
| E 生命周期 | `NOT_RUN` | 产品未安装 |
| F 文件权限 | `NOT_RUN` | 产品未安装 |
| G 产品应用 hilog | `NOT_RUN` | 产品未安装；`runtime/sanitized-hilog.txt` 为 Oniro 模拟器**系统 hilog** 样本（12,156 行，已截断至 2MB 内并脱敏 32+ 位 hex 标识与 token/password 模式），不冒充产品日志 |

ArkTS 静态检查单独如实记录（run `52668551398`）：
- 官方 SDK 基础命令 `check-arkts.sh --sdk ... --with-forks --werror`：**exit 1**，`CompileArkTS` 失败，41 个编译错误，全部指向公开 OpenHarmony SDK 中不存在的 HMS kit（如 `@kit.ShareKit`、`@kit.ScanKit`）；own warnings 522、dependency warnings 594（`build/diagnostics.txt`、`build/base-check/`）。
- 加 `--hms-stubs`（**非官方最小 HMS declarations**，HMS API 本身未编译、未做设备验证）且带 `--werror`：hvigor 本身 `exit 0`、编译错误 **0**，但包装脚本因 `--werror` 警告策略 exit 1（`build/hms-stubs/result-summary.json`）。
- 加 `--hms-stubs` 去掉 `--werror`：**脚本 exit 0、hvigor exit 0、0 编译错误**（own warnings 522 / dependency warnings 593）。因此 ArkTS 源码在非官方 HMS stubs 降级路径下能通过编译检查，但这不是完整产品 HAP、不是 HarmonyOS/HMS 真机能力验证、也不是 OpenHarmony 模拟器运行通过。

### 11. 证据分支：分支名、parent、最终 HEAD、远端回读结果
- 分支：`evidence/za-p0-pr4b-platform-t4-openharmony-emu-001`
- Parent（起点）：`4ce31a7823d535e49346de38d3433d32832ad2d2`
- 最终 HEAD：远端该分支当前指向的提交（本次为起点之上**唯一 1 个提交**，所以直接 parent 即起点 `4ce31a7`）。远端回读通过独立全新 `git fetch`、GitHub Refs API SHA 比对、`git diff --name-only <base> <head>` 路径白名单检查、以及从远端树解包后 `sha256sum -c SHA256SUMS.txt` 核验执行；具体 HEAD SHA 与回读布尔结果见交付回执与 PR 外回传总结。

### 12. 最终状态
- **完整运行最终状态：`BLOCKED_AOT_UNAVAILABLE`**（同时叠加 `BLOCKED_SIGNING_PROFILE`）。
- **ArkTS 静态阶段**：官方基础 `--with-forks --werror` 未通过（41 个 HMS kit 缺失错误）；使用非官方 `--hms-stubs` 且不带 `--werror` 时 0 编译错误通过（仅部分静态检查意义，不作为完整 `T4_OPENHARMONY_ARM64_EMULATOR_PASS`，亦不夸大）。
- **实体 OpenHarmony 设备：** `T4_PHYSICAL_DEVICE_NOT_RUN`。

---

## 二、证据完整性、artifact 下载哈希与来源 run

- 每个文件哈希均登记在本目录根部 `SHA256SUMS.txt`（不含 `SHA256SUMS.txt` 自身），可用 `sha256sum -c SHA256SUMS.txt` 复核。
- 已执行秘密扫描：`secret-scan-report.json`（无 `.p12`/`.p7b` 文件、无私钥 PEM、无 GitHub PAT / Bearer token 泄漏）。
- 原始 Actions artifact（30 天保留，解压后内层 `SHA256SUMS.txt` 亦核对通过）：

| 用途 | Workflow run | Artifact ID / 名称 | 过期时间 (UTC) |
|---|---|---|---|
| ArkTS 静态检查（含 SDK/Node headers 证明） | [52668551398](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52668551398) | 详见 `source/build-provenance-runs.json` 中 `artifact_download_records_for_run`（含 `api_digest`、下载 ZIP SHA-256 与字节数、下载后解压核验） | 见 JSON `expires_at` |
| Oniro ARM64 模拟器 + HDC 设备事实（权威） | [52688625198](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52688625198) | 同上，见 `oniro_emulator_authoritative_run` | 见 JSON `expires_at` |
| Oniro 锁屏 VNC 清晰截图来源 run | [52686794271](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52686794271) | run artifacts 中的 `za-t4-emulator-evidence-52686794271` | 2027-01-29（约 30 天保留） |

临时驱动分支（`ci/za-t4-ohos-temp`、`ci/za-t3-*` 等）仅用于在不触碰正式分支和现有 CI workflow 的前提下执行临时验证，证据分支推送与远端核验完成后将清理删除；原始 Actions artifacts 与远端证据分支长期保留可复核。
