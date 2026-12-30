# ZA-P0-PR4B-PLATFORM-T3-ANDROID-16K-001｜证据说明与执行回执

- **产品源码固定基线：** `2e7f4fe807c172395c43503135e7789500e84e48`（tree `08a6a1f5e8c235c917d0ec209395997e783ae8bd`）
- **证据分支：** `evidence/za-p0-pr4b-platform-t3-android16k-001`
- **证据分支起点 / 直接父提交：** `4ce31a7823d535e49346de38d3433d32832ad2d2`
- **提交纪律：** 相对起点仅新增 `evidence/ZA-P0-PR4B-PLATFORM-T3-ANDROID-16K-001/` 目录；未修改 PR #4、PR #5、`main`、tag/Release 或任何现有 CI workflow。PR #4 与 PR #5 保持 Open / Draft / Unmerged（`source/pr4-pr5-baseline.json`）。
- **最终状态（任务书 §6 第 10 项枚举）：** **`T3_ARM64_APK_STATIC_PASS`**
  - ARM64 APK 16KB 静态审计：**PASS**（并在第二台不同宿主平台 macOS ARM64 上用固定 NDK `28.2.13676358` 独立复核 PASS）。
  - ARM64 16KB 模拟器运行：**`NOT_RUN`**（云端可达宿主均无法把 ARM64 16KB guest 启动到可验证 `getconf PAGE_SIZE=16384`；未用 4KB 镜像或 x86_64 模拟器冒充，详见第 5–7 项）。
  - x86_64 16KB 补充路径结论标签：**`PARTIAL_SUPPLEMENT_X64_16K_SMOKE (非官方 PASS 标签)`**（ABI `x86_64` 补充证据，严格与 ARM64 分开）。
  - 真实 Android 16KB 实体设备：**`PHYSICAL_DEVICE_NOT_RUN`**。

---

## 一、按任务书 §6 格式的 10 项交付回执

### 1. 源码基线：SHA / 是否完全匹配
- 完全匹配：`2e7f4fe807c172395c43503135e7789500e84e48`。
- 构建机 checkout 实测 `actual=2e7f4fe807c172395c43503135e7789500e84e48`、`tree=08a6a1f5e8c235c917d0ec209395997e783ae8bd`，构建前 `nothing to commit, working tree clean`，构建后 tracked 文件无改动（`source/source-commit.txt`、`source/git-status.txt`、`source/post-build-git-status.txt`、`source/changed-files-after-build.txt`）。

### 2. 云主机：OS、架构、CPU/RAM/磁盘、KVM/加速方式
- **APK 与 Runtime 实际构建宿主**（Actions run [52673344643](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52673344643)，`ubuntu-latest` 分配 x86_64 机器）：
  - Linux x86_64（`Intel(R) Xeon(R) 6975P-C`），`/dev/kvm` 存在，经权限修正后 `crw-rw-rw-` 并加载 `kvm_intel`（构建在 x86_64 交叉编译 `arm64-v8a` flavor，APK ABI 由 `build-apk.sh -f arm64` 决定，与宿主架构无关）。
  - 原始预检：`environment/host-preflight.txt`；执行沙箱本地预检：`environment/executor-sandbox-host-preflight.txt`。
- **ARM64 16KB 模拟器尝试宿主：**
  - Linux x86_64 KVM 宿主（run `52673344643`）：尝试 `arm64-v8a` 16KB image，模拟器拒绝跨宿主架构运行。
  - 原生 ARM64 Linux `ubuntu-24.04-arm`（Neoverse-N2，4 核 / 15Gi RAM，无 `/dev/kvm`）：Google 官方 SDK `repository2-1.xml` 不提供 `linux_aarch64` 模拟器二进制（只有 linux x86_64、macosx、windows 包），无原生 Linux ARM64 宿主模拟器可装。
  - macOS `macos-14` label（run `52676522615`）：排队即取消（`runner_id=0`），GitHub check-run annotation 原文 `"The configuration 'macos-14-arm64-us-default' is not supported"`（`environment/macos-14-label-annotation.json`）。
  - macOS `macos-15` Apple Silicon 宿主（可用，`arm64`、Apple M1 (Virtual)、macOS `15.8.3`、3 vCPU、7.5GB RAM，Hypervisor.Framework 被上报支持）：系统镜像安装与 AVD 配置成功，但嵌套 HVF 实际初始化失败 `HVF error: HV_UNSUPPORTED`（`environment/host-preflight.txt` 为最近一次 ARM64 尝试的宿主预检，完整三次 macOS 尝试原始目录见 `arm64-emulator-attempts/`）。

### 3. APK：路径、ABI、applicationId、version、size、SHA-256、签名验证
- 构建相对路径：`app/build/app/outputs/flutter-apk/app-arm64-release.apk`（固定基线 checkout 下；CI 绝对路径记录于 `build/apk-metadata.txt`）。
- ABI：`arm64-v8a`（`abiFilters` 对应 flavor `arm64`，APK 内 20 个 `.so` 全部位于 `lib/arm64-v8a/`，无非目标 ABI `.so`，见 `static/apk-native-inventory.csv` 和 `static/apk-zip-listing.txt`）。
- `applicationId` / `versionName` / `versionCode`：包名 `app.zichuan.assistant`，`versionName='2.6.0'`，`versionCode='12301152'`（`build/apk-metadata.txt` 的 `aapt2` badging 原始输出）；`minSdk=26`、`targetSdkVersion:'28'`（未修改任何产品配置）。
- 文件大小：`662277418` bytes。
- SHA-256：`e29e4801a80b28a372140eca17327af95e56bb7224b1fec0d44850cacb3a1a5b`（`build/APK_SHA256.txt`、`static/static-summary.json`、`build/apk-artifact-verification.json` 三处一致）。
- 签名验证：`apksigner verify --verbose` exit 0，v2 签名校验通过（debug signing，无正式 release key 使用；任务允许隔离构建用 debug 签名），公开证书 SHA-256 指纹 `686c0c3174dc3061d31c604389b130c08ac17796af8bec2c0f05e820a26e2415`（仅公钥指纹，无私钥/密码，`static/apksigner-report.txt`）。
- 构建工具链版本（`environment/android-sdk-versions.txt`、`environment/toolchain-versions.txt`）：Flutter `3.50.1`（stable，`ae9b586f34`）、Dart `3.14.0`、Temurin JDK `21.0.13.1`、NDK `28.2.13676358`（另 SDK 内存在其他预装版本但构建脚本固定 NDK 路径）、Build Tools `36.0.0`（`zipalign`/`aapt2`）与 `37.0.0`（`apksigner` 记录于报告中）。Gradle/AGP 版本见 `build/apk-build.log`。
- 大文件 APK 不入 git（662MB 超过 git 单文件限制），以 Actions artifact 保存并验证字节一致：
  - ARM64 APK artifact ID **`18209219355`**（名称 `za-t3-apk-arm64-52673344643`），API `size_in_bytes` `662277574`，API digest `sha256:4cd28d5fdd2c97753239bbc2c32a769da5807b7c6b63dd9d4d12ab7197c46a78`，过期时间 `2027-01-29T04:04:05Z`（见 `build/artifact-metadata.json`）。
  - 下载 ZIP 的 SHA-256 与 GitHub API digest 完全一致；解压出的 APK SHA-256 与 CI 静态审计 SHA-256 完全一致，且在 macOS 16KB 尝试 job 中从同一 artifact 下载后再次字节一致并完成二次静态审计（`build/apk-artifact-verification.json`）。

### 4. APK 静态检查：Native 库数量、ELF PASS/FAIL、RELRO、zipalign
- 对**最终安装同一 APK 文件**检查（canonical 报告在 `static/`，macOS ARM64 宿主独立复核报告在 `static-macos-arm64-recheck/`）：
  - 目标 ABI `arm64-v8a` Native 库数量：**20**；非目标 ABI `.so`：**0**。
  - ELF `PT_LOAD` 对齐：**20/20 PASS**（`p_align` 均为 `0x4000` 或 `0x10000`，均 >= `0x4000` / 16KB；全部 `ELF64` / `AArch64`，`p_align_dec` 最小 `16384`）。每个库同时记录 SHA-256、`llvm-readelf -W -l` 与 `llvm-objdump -p` 原始输出，并校验解析出的 `PT_LOAD` 数量与 `llvm-readelf` 行数一致（`static/elf-16kb-report.txt`、`static/apk-native-inventory.csv`）。
  - GNU_RELRO：**20/20 PASS**（含 GNU_RELRO 的库终止位置均为 16KB 边界 `relro_end_mod_0x4000=0` 或符合官方共享 RW 页规则的 `RELRO_END_16K_ALIGNED`；无 RELRO 的库标 `NO_GNU_RELRO` PASS，未把非 16KB 倍数一律误判 FAIL；逐行规则列见 CSV `relro_rule`）。
  - ZIP 对齐：`zipalign -c -P 16 -v 4 app-arm64-release.apk` **exit 0，`Verification successful`**（`static/zipalign-report.txt`）。
  - 签名可验证性：`apksigner verify --verbose` **exit 0**（`static/apksigner-report.txt`）。
  - `static/static-summary.json`：`elf_pass=20`、`relro_pass=20`、`elf_static_pass=true`、`relro_static_pass=true`、`static_pass=true`、`zipalign_pass=true`、`apksigner_pass=true`。
  - macOS ARM64 宿主复核（`static-macos-arm64-recheck/static-summary.json`，同一 SHA-256 APK、NDK `28.2.13676358`）：同样 20/20 ELF PASS、RELRO PASS、`static_pass=true`、证书指纹相同，证明静态结论跨宿主可复现。
  - 过程透明说明：早期 round 2（run `52668549366`）执行器自写 Python ELF 解析器曾把 header 索引写错导致误报 `p_align=0`；发现后用 NDK `llvm-readelf` 交叉核对并在 round 3 修正后重新出具 canonical `static/`，原始过程说明保留于 `attempt-history/`。产品源码从未因此改动。

### 5. Emulator：image/package、系统版本、ABI、PAGE_SIZE 实测值
- 目标 16KB ARM64 系统映像包名：`system-images;android-36;google_apis_ps16k;arm64-v8a`（官方 `sdkmanager --list` 确认在 Android 36 / `google_apis_ps16k` 下提供；`sdkmanager` 实际下载并解压成功，`environment/sdk-list-16k.txt`、`arm64-emulator-attempts/*/environment/sdkmanager*.log`）。
- 预期 ABI：`arm64-v8a`。
- **实测 `getconf PAGE_SIZE`：未获得（guest 未启动到 ADB 可用）**，因此 `PAGE_SIZE=16384` **未验证通过**（`environment/page-size.txt` 明确 `PAGE_SIZE_16384_VERIFIED=false`）。按任务规则本阶段不能标记 16KB 运行 PASS，T3-4 ARM64 运行用例全部记 `NOT_RUN`（环境/平台能力阻断，不记为产品 FAIL）。
- 各平台尝试的精确失败原因与原始日志位置：
  1. **Linux x86_64 宿主 + ARM64 16KB image**：`FATAL | Avd's CPU Architecture 'arm64' is not supported by the QEMU2 emulator on x86_64 host. System image must match the host architecture.`（Google Emulator 37.3.10.0 在 x86_64 宿主不支持 ARM64 guest；见 `arm64-emulator-attempts/linux-x64-host-run-52673344643/environment/emulator-primary.log`）。
  2. **Linux ARM64 (`ubuntu-24.04-arm`) 宿主**：Google 官方 SDK 仓库不提供 Linux `arm64`/`aarch64` 模拟器宿主包（`repository2-1.xml` 只发布 linux x86_64 归档），因此无法在该 runner 安装原生模拟器。
  3. **`macos-14` 标签**：runner 配置被仓库运行环境拒绝（`The configuration 'macos-14-arm64-us-default' is not supported`），未分配机器。
  4. **`macos-15` Apple Silicon 宿主**（`arm64` 原生匹配 ARM64 guest 镜像）：
     - run `52687973217`（默认 HVF 加速）：`HVF error: HV_UNSUPPORTED` / `qemu-system-aarch64-headless: failed to initialize HVF: Invalid argument`。
     - run `52688620425`（`-accel off`）：模拟器提示软件 CPU 仿真需显式 `ANDROID_I_WANT_MY_TCG=yes`，该次未启动。
     - run `52690018586`（设 `ANDROID_I_WANT_MY_TCG=yes` + `-accel off`、2 核 / 3072MB）：模拟器仍选择 HVF 并再次报 `HVF error: HV_UNSUPPORTED`（原始日志 `environment/emulator.log` 与 `arm64-emulator-attempts/macos-run-52690018586/`）。
     - 根因：`macos-15` runner 本身是虚拟化客户机（`Apple M1 (Virtual)`），未开放嵌套 Hypervisor.framework 硬件加速，而 Android Emulator 37.3.10.0 在 macOS ARM64 构建上不进入可用 TCG guest 执行。
- AVD 配置、镜像路径与加速检查记录：`environment/config.ini`、`environment/emulator-config.txt`、`environment/accel-check.txt`、`arm64-emulator-attempts/`。

### 6. 运行用例：逐项 PASS/FAIL/NOT_RUN + 证据路径
**ARM64 16KB 目标路径（canonical `runtime/test-matrix.csv`）：**

| 用例 | 结果 | 证据路径与原因 |
|---|---|---|
| A 冷启动 | `NOT_RUN` | `environment/page-size.txt`、`environment/emulator.log`、`arm64-emulator-attempts/`；ARM64 16KB guest 未启动，`PAGE_SIZE=16384` 未验证，按规则不进入安装/运行用例 |
| B 页面导航 | `NOT_RUN` | 同上（环境阻断，非产品缺陷 FAIL） |
| C 本地 Runtime | `NOT_RUN` | 同上（从未在 ARM64 16KB guest 上执行任何命令） |
| D 前后台 | `NOT_RUN` | 同上 |
| E 进程重启 | `NOT_RUN` | 同上 |
| F 持续运行 | `NOT_RUN` | 同上 |

**x86_64 16KB 补充路径（独立 ABI 证据，不覆盖 ARM64 NOT_RUN）：**


所有 x86_64 子目录测试的 APK 均为固定 SHA `2e7f4fe...` 构建的 x64 flavor 产物 `app-x64-release.apk`（ABI `x86_64`）：
- APK size: `701764367` bytes，SHA-256: `05633a8fb3dcb3530660d6dc4faf7036af844da8c5d8c20b3fac47e401ba217c`
- 来源 Actions run `52673344643`，artifact ID `18212200329`，API digest `sha256:a4015c4de24b11e248f2df45e292a4135fb7fbca7fc274fea9e4eb8ae7e8e3c3`（详见 `../build/apk-artifact-verification.json`）。
- r3 x64 APK 静态审计 20/20 `x86_64` `.so` ELF `p_align` >= `0x4000`、RELRO PASS、`zipalign -P 16` PASS、`apksigner` PASS（见 `run-52673344643/static/static-summary.json`）。

#### x86_64 子目录 `x86_64-supplement/run-52673344643/`（run [52673344643](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52673344643)）
- 实装镜像/页大小：`SELECTED_IMAGE_PACKAGE=system-images;android-36;google_apis_ps16k;x86_64 | primary: CAPTURED_PAGE_SIZE=16384 GUEST_ABI=x86_64 |  | --- smoke.py gate re-verification --- | getconf PAGE_SIZE=16384 | ro.product.cpu.abi=x86_64 | expected APK ABI=x86_64 | `
| 用例 | 名称 | 结果 | 实际摘要 |
|---|---|---|---|
| A | 冷启动 | **PASS** | install=Success; initial_pid=5289; current_pid=5289; initial_ui_nodes=13; reached_home_shell=False; fatal_matches=0 |
| B | 页面导航 | **PASS** | pid_after=5289; subpage_opened=False; returned_to_chat_tab=True; fatal_matches=0; top=topResumedActivity=ActivityRecord{181944530 u0 app.zichuan.assistant/io.github.ccch1mneyyy.dsh_app.LauncherMist t8 |
| C | 本地 Runtime | **NOT_RUN** | terminal page not confirmed opened; Terminal UI entry not confirmed opened by automation; see UI XML and screenshots (not counted as product pass). |
| D | 前后台 | **PASS** | pid_before=5289 pid_bg=5289 pid_resumed=5289 same_pid_survived=True fatal_matches=0 top=topResumedActivity=ActivityRecord{181944530 u0 app.zichuan.assistant/io.github.ccch1mneyyy.dsh_app.LauncherMist  |
| E | 进程重启 | **PASS** | pid_before=5289 after_force_stop=none after_relaunch=11591 ui_nodes=15 fatal_matches=0 top=topResumedActivity=ActivityRecord{130533955 u0 app.zichuan.assistant/io.github.ccch1mneyyy.dsh_app.LauncherMi |
| F | 持续运行 | **PASS** | duration_s=601.9 iterations=30 process_alive_every_check=True initial_pid=11591 final_pid=11591 fatal_matches=0 |

#### x86_64 子目录 `x86_64-supplement/run-52687969423/`（run [52687969423](https://github.com/giangnam728828-rgb/zichuan-assistant/actions/runs/52687969423)）
- 实装镜像/页大小：`SELECTED_IMAGE_PACKAGE=system-images;android-36;google_apis_ps16k;x86_64 | CAPTURED_PAGE_SIZE=16384 | GUEST_ABI=x86_64 | EXPECTED_ABI=x86_64 | GATE_PASS=True | `
| 用例 | 名称 | 结果 | 实际摘要 |
|---|---|---|---|
| A | 冷启动 | **FAIL** | install_ok=True; pid=['4133']; fatal_patterns=1; 首屏可见文案: Allow 知川助手 to send you notifications? / Allow / Don’t allow |
| B | 页面导航 | **FAIL** | home_after_onboarding=False (onboarding 914.4s); settings_ok=False; chat_ok=True; pid=['4133']; fatal=0 |
| C | 本地 Runtime | **NOT_RUN** | native_runtime_process_lines=15; terminal_opened=False; commands_typed=False; fatal=0 |
| D | 前后台 | **PASS** | pid_before=['4133'] pid_after=['4133']; fatal=0 |
| E | 进程重启 | **PASS** | pid_after_force_stop=[]; pid_after_restart=['8424']; ui_nodes=27; fatal=0 |
| F | 持续运行 | **FAIL** | elapsed=614.8s (target>=600); ticks=20; dead=False; fatal_or_linker_hits=1 |



### 7. 日志：崩溃/linker/native 结论与脱敏说明
- ARM64 16KB guest：guest 从未启动到可安装应用阶段，故无产品进程在 ARM64 16KB guest 上运行；`runtime/sanitized-logcat.txt` 明确写明 `NOT_RUN`，绝不伪造或用 x86_64 logcat 替代。
- x86_64 补充路径的 logcat / 过滤日志与 `fatal-linker-summary.txt` 均保存在各自 `x86_64-supplement/<run>/runtime/` 下（过滤关键字覆盖 crash/linker/native/runtime/Flutter/proot 等，长 hex ID 与 token/password 模式已脱敏）。
- 全证据包经过秘密扫描（`secret-scan-report.json`）：不含 keystore/私钥文件、无密码文件、无 GitHub token 或 Bearer token 泄漏。

### 8. 证据分支：分支名、parent、最终 HEAD、远端回读结果
- 分支名：`evidence/za-p0-pr4b-platform-t3-android16k-001`
- Parent / 起点：`4ce31a7823d535e49346de38d3433d32832ad2d2`（唯一 1 个提交，直接父提交即起点）。
- 最终 HEAD：远端该分支 HEAD（本次提交自身 SHA，自引用无法写入文件内，精确 SHA 与远端回读布尔结果在最终交付回执中完整给出）。
- 远端回读核验内容（全部通过才报告通过）：独立临时目录无凭据公共 `git fetch`、GitHub Refs API branch SHA 与 `FETCH_HEAD` 一致、`merge-base` / `parent` 等于 `4ce31a7...`、`git diff --name-only <base> <head>` 全部位于本证据目录、从远端提交 `git archive` 解包后 `sha256sum -c SHA256SUMS.txt` 全通过；并再次通过 GitHub Artifacts API 核对 artifact ID 的 `digest` 与 `size_in_bytes` 与本地记录一致且未过期。

### 9. 遗留项：特别说明 ARM64 或 x64 未覆盖项
- **ARM64 16KB 模拟器运行未覆盖（核心缺口）**：虽然 ARM64 APK 从固定 SHA 完整构建、20/20 原生库 ELF/RELRO/zipalign/apksigner 静态全 PASS，但 ARM64 16KB guest 在 Linux x86_64、Linux aarch64、macOS 14 label、macOS 15 虚拟化 Apple M1 上均未能启动运行，故 ARM64 安装、冷启动、页面、本机 Runtime、前后台、force-stop 重启、10 分钟持续运行均 **未在 16KB 环境实测**（`NOT_RUN`）。后续要补齐 `T3_ARM64_16K_EMULATOR_PASS`，需要**裸机或非嵌套的 ARM64 Android 设备 / 支持 HVF 的非嵌套 Apple Silicon Mac / 提供 ARM64 宿主原生模拟器的云实例**。
- **x86_64 补充覆盖与缺口**：见 `x86_64-supplement/README.md` 各子目录逐用例矩阵（不同轮次如实并列保留，未删改任何失败或中断记录；`T3_X64_16K_EMULATOR_PASS` 仅在该目录某轮全部用例 PASS 时才在标签中出现）。
- **实体设备**：`PHYSICAL_DEVICE_NOT_RUN`。任何模拟器 PASS 也不等于所有 Android 厂商 16KB 真机兼容签字。

### 10. 最终状态
- **最终状态：`T3_ARM64_APK_STATIC_PASS`**（单独允许判定的静态通过状态；不代表 ARM64 16KB 模拟器运行通过）。
- x86_64 补充路径标签：`PARTIAL_SUPPLEMENT_X64_16K_SMOKE (非官方 PASS 标签)`。
- 真实 Android 16KB 实体设备：`PHYSICAL_DEVICE_NOT_RUN`。
