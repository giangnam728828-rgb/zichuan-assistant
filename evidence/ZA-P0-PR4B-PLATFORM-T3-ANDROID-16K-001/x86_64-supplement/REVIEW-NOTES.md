# x86_64 补充运行结果交叉复核说明（不改写原始 test-matrix.csv）

本文件是对 `x86_64-supplement/` 下原始驱动输出的复核解释。所有原始 CSV、logcat、UI XML 与截图原样保留；下文指出的驱动判分口径问题均有对应文件/行可直接核验。

## 1. `run-52673344643`（T3 第 3 轮 x64 job）
- 在 `system-images;android-36;google_apis_ps16k;x86_64` 上实测 `getconf PAGE_SIZE=16384`、`ro.product.cpu.abi=x86_64`，与 x64 APK（`lib/x86_64` 20 个库）匹配。
- 原始矩阵：A/B/D/E/F PASS，C `NOT_RUN`（终端本地 Runtime 命令未通过自动化执行验证），驱动记录 `fatal_total_logcat=0`。因此该轮没有覆盖用例 C，不能单独判 `T3_X64_16K_EMULATOR_PASS`。

## 2. `run-52687969423`（改进引导后的 x64 复跑，同一 APK SHA-256 `05633a8f...`）
- 页大小 Gate 实测通过：`CAPTURED_PAGE_SIZE=16384`、`GUEST_ABI=x86_64`（`environment/page-size.txt`），APK `adb install -r` 返回 `Success`（`install_ok=true`）。
- 原始驱动 CSV 结果：`A FAIL / B FAIL / C NOT_RUN / D PASS / E PASS / F FAIL`。复核发现以下口径细节，必须如实说明而不能简单当作 3 个产品崩溃 FAIL 或全部改成 PASS：
  1. **A 与 F 判 FAIL 的唯一 fatal 计数来自系统应用 Velvet，而非被测应用**：
     `runtime/fatal-linker-summary.txt` 唯一命中行是 `12-30 05:41:09.836 3705 3788 D nativeloader: ... dlopen failed: library "libgeller_jni_lib_split.so" not found (caller=/product/priv-app/Velvet/Velvet.apk...)`。
     该行 PID `3705` 是系统 `Velvet.apk`（Google Search），而 `runtime/commands.log` 中 `pidof app.zichuan.assistant` 在 Case A 为 `4133`。这是驱动未按 PID/包名过滤 logcat 导致的系统应用日志误计。被测应用自身在已采集日志中未见 `SIGBUS`/`SIGSEGV`/自身 `dlopen failed`/`FATAL EXCEPTION`。
  2. **B 的 `home_after_onboarding=False` 是脚本主页判定启发式漏判**：
     直接查看截图 `runtime/screenshots/b2-chat-page.png`、`b3-tools-page.png`、`e1-after-force-stop-restart.png` 可见应用已进入主聊天页，底部四个标签 `对话 / 任务 / 工具 / 设置` 均已渲染，输入框占位文案为 `Connect to the engine to send`。但 B 中点击设置标签未切到设置页（`b1-settings-page.png` 仍为对话页，`settings_ok=False`），所以页面导航 B 只能算部分验证（聊天主页已渲染、设置页切换未验证成功），不应判完整 B PASS。
  3. **本机 Runtime 引擎连接状态未就绪（用例 C 未通过的真实原因）**：
     截图 `b1-settings-page.png` / `b2-chat-page.png` 顶部卡片显示 **`Android stopped the engine`（`Likely low memory or battery restrictions`，时间 `Today 05:43`）** 与 `Engine not connected` / `Not connected`。
     - `runtime/native-processes.txt` 中没有正在运行的本应用 proot/node 常驻引擎进程（主应用进程 `4133` 在运行）。
     - 用例 C 记录 `terminal_opened=False`、`commands_typed=False`、`runtime_specific=0`，因此 C 为 `NOT_RUN`（终端命令未执行，绝不伪造 `echo ZA_T3_16K` 回显）。
     - 但在 force-stop 后重启阶段（`05:58:06`），logcat SELinux audit 记录到本应用 `DshService` FGS 启动，且 `libproot.so` / `libproot-loader` 子进程（PID `8522` / `8532`）实际执行了 `/data/user/0/app.zichuan.assistant/files/runtime/rootfs/usr/bin/env` 和 `ld-linux-x86-64.so.2`（`avc: granted { execute }`，见 `runtime/logcat-filtered-E.txt`），说明 proot 原生加载器二进制能在 16KB x86_64 内核上执行；只是完整本地引擎会话/连接未建立（`Engine not connected`），引擎在 05:43 曾被 Android 停止一次，根因（低内存策略 vs 16KB 下子进程退出）仅凭现有日志无法进一步归因，未读取应用内 `View logs` 详情，故如实记录现象。
  4. **D、E 与 F 存活事实**：D、E 驱动判 PASS；F 在 16KB guest 上持续运行 `elapsed=614.8s`（>=600s，20 次 30s tick 全部存活、`dead=False`，主应用 UI 进程未死），F 的原始 `FAIL` 仅由上述 Velvet 日志计数造成。
- 综合：x86_64 补充证据验证了 16KB 镜像（`PAGE_SIZE=16384`）下 APK 安装、主 UI 渲染、前后台/force-stop 重启存活与 10 分钟主 UI 进程存活；但**本地 Runtime 引擎会话连接与终端命令执行未 PASS**，故不判 `T3_X64_16K_EMULATOR_PASS`。
