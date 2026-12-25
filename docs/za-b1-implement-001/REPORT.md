# ZA-B1-IMPLEMENT-001｜Android 共享存储原子 no-replace 发布实现候选交付报告

- **总任务**：ZA-MASTER-001｜**专项关联**：ZA-B1-VERIFY-FIX-003（Host-only 研究阶段已结束，本轮不重复 r9/r9.1 审计）
- **执行角色**：编码 AI｜**独立审计与最终复核**：ChatGPT
- **仓库**：`giangnam728828-rgb/zichuan-assistant`
- **基线分支**：`feat/pet-integration-prep`
- **基线 HEAD（开工前 `git ls-remote` 复核一致）**：`3dc250e2abb0c6b29a8ffed32ac80727773f7411`
- **目标工作分支**：`coding/za-b1-atomic-publish-001`
- **工作分支起点 SHA**：`3dc250e2abb0c6b29a8ffed32ac80727773f7411`
- **分支 commit SHA / push 后远端 HEAD**：本文件随代码提交进入同一提交，为避免自引用哈希循环，精确 commit SHA、branch HEAD 与 push 后 `git ls-remote` 远端 HEAD 记录在交付消息及仓库外的 `delivery_receipt.json`（分支 HEAD 也可通过 `git rev-parse coding/za-b1-atomic-publish-001` 直接读取）。
- **性质声明**：本交付是**隔离分支上的生产候选实现与 Host/构建验证**，**不等于 FIX-003 整体验收通过、不等于 vivo/OriginOS 真机通过，也不构成合并或发布授权**。编码 AI 不自行宣布通过，最终由 ChatGPT 直接复核。
- **严格状态**：设备 Probe **未授权**；B1 A–G **全部关闭（NOT RUN）**；B1 **阻断**；本分支及其构建 APK **禁止用于真实迁移或安装到任何设备**。

---

## 一、做了什么

### 1. 基线与边界核对
- 开工前 `git ls-remote origin refs/heads/feat/pet-integration-prep` 返回 `3dc250e2abb0c6b29a8ffed32ac80727773f7411`，与任务书一致；远端当时不存在 `coding/za-b1-atomic-publish-001`。
- 核对三个关键文件 git blob SHA：`DownloadMigration.kt` = `dfabe87c8e594a2298a7001e1b7506b1b7645031`、`DownloadMigrationTest.kt` = `780db0f58cd7b90c925cb935e006a368aa9bd2d9`、`FilesPlugin.kt` = `2674fb672566c9416066ce1efb9f32d82eb4d08f`，均与任务书 §1 一致。
- 直接从该 HEAD 新建 `coding/za-b1-atomic-publish-001`，**未基于或合并** `coding/za-b1-verify-fix-002`，**未使用** `Files.createLink()` / `link(2)`。
- 未修改 `FilesPlugin.kt`、`AndroidManifest.xml`、生产 `minSdk`（仍为 26）、Flutter UI/Dart、iOS/HarmonyOS、权限逻辑或 Workflow。`FilesPlugin.kt` 对 `DownloadMigration(...)` 的既有调用因构造函数新增带默认值的 `publisher` 参数而**源码兼容、零改动**。
- 全程 **0 次真实 ADB、0 次连接设备、0 次 APK 安装、0 次设备 Probe**。构建出的两个 Debug APK 仅在本机做文件/ZIP/`readelf`/`aapt dump badging` 静态检查，从未安装到任何模拟器或手机。

### 2. 修改文件清单与逐文件 diff
仅修改/新增了以下 9 个代码/构建/测试文件，外加 `docs/za-b1-implement-001/` 下的报告、日志与 diff 归档（全部位于任务书 §2 白名单内）：

| 变更类型 | 文件 | 行数 (+/-) | 逐文件 diff（相对基线提交，见 `diffs/`） |
|---|---|---|---|
| modified | `app/android/app/build.gradle.kts` | +40 / -0 | `diffs/app__android__app__build.gradle.kts.patch` |
| modified | `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigration.kt` | +90 / -28 | `diffs/app__android__app__src__main__kotlin__io__github__ccch1mneyyy__dsh_app__files__DownloadMigration.kt.patch` |
| added | `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/files/AtomicNoReplacePublisher.kt` | +152 / -0 | `diffs/app__android__app__src__main__kotlin__io__github__ccch1mneyyy__dsh_app__files__AtomicNoReplacePublisher.kt.patch` |
| added | `app/android/app/src/main/cpp/atomic_no_replace.h` | +49 / -0 | `diffs/app__android__app__src__main__cpp__atomic_no_replace.h.patch` |
| added | `app/android/app/src/main/cpp/atomic_no_replace.cpp` | +498 / -0 | `diffs/app__android__app__src__main__cpp__atomic_no_replace.cpp.patch` |
| added | `app/android/app/src/main/cpp/CMakeLists.txt` | +10 / -0 | `diffs/app__android__app__src__main__cpp__CMakeLists.txt.patch` |
| added | `app/android/app/src/main/cpp/tests/atomic_no_replace_host_test.cpp` | +448 / -0 | `diffs/app__android__app__src__main__cpp__tests__atomic_no_replace_host_test.cpp.patch` |
| modified | `app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigrationTest.kt` | +540 / -0 | `diffs/app__android__app__src__test__kotlin__io__github__ccch1mneyyy__dsh_app__files__DownloadMigrationTest.kt.patch` |
| added | `app/android/app/src/androidTest/kotlin/io/github/ccch1mneyyy/dsh_app/files/AtomicNoReplaceInstrumentedTest.kt` | +63 / -0 | `diffs/app__android__app__src__androidTest__kotlin__io__github__ccch1mneyyy__dsh_app__files__AtomicNoReplaceInstrumentedTest.kt.patch` |

> 机器可读清单见 `diffs/manifest.json`。完整 git diff（含 `docs/`）可由 `git diff 3dc250e2abb0c6b29a8ffed32ac80727773f7411..coding/za-b1-atomic-publish-001` 直接查看。

### 3. Native 原语与 Android API 26–29 兼容实现
新增 `app/android/app/src/main/cpp/atomic_no_replace.h` 与 `atomic_no_replace.cpp`：

- **系统调用方案（不猜 syscall number、不动态链接 API 30 包装函数）**：
  - 使用 `#include <sys/syscall.h>` 提供的 `SYS_renameat2` 宏，调用 `syscall(SYS_renameat2, dirfd, src, dirfd, dst, RENAME_NOREPLACE)`。flags 恒为 `RENAME_NOREPLACE`（`1 << 0`），绝不使用 `RENAME_EXCHANGE` 或 `flags=0`。
  - **实测 NDK 28.2.13676358 sysroot**：`<sys/syscall.h>` 包含 `<asm/unistd.h>` 与 `<bits/glibc-syscalls.h>`；aarch64 `__NR_renameat2=276`，x86_64 `__NR_renameat2=316`（由头文件按 ABI 选择，代码不写死数字）。若编译目标无 `SYS_renameat2` 宏，编译期 `#else` 分支返回 `ENOSYS`。
  - **实测 NDK `libc.so` 链接存根**（`sysroot/usr/lib/<abi>/<api>/libc.so`）：API 26 与 API 29 的 `libc.so` **没有 `renameat2` 符号**，API 30 才有 `renameat2@@LIBC_R`；而 API 26/29/30 均有 `syscall@@LIBC`。因此不引用 Bionic `renameat2()` 符号即消除了 API 26–29 动态库加载期 `UnsatisfiedLinkError`。
  - 开工探测以 `aarch64-linux-android26` 与 `x86_64-linux-android26` 目标最小编译链接，产物 `UND` 中仅有 `syscall` 等基础符号、无 `renameat2`。
- **API 26–29 与 API 30+ 行为**：两条版本路径统一走内核 syscall；API 26–29 不触碰 Bionic 新符号，若内核不支持（`ENOSYS`/`EINVAL`/`EOPNOTSUPP`）则保留原 errno fail closed，绝不回退普通 move。API 30+ 使用同一 syscall 路径。
- **目录安全遍历（Native 不削弱路径保护）**：父目录必须为非空绝对路径且长度 `< PATH_MAX`。从 `/` 开始逐组件 `openat(prev, comp, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)` 打开；`.`、`..` 组件直接拒绝；任一组件为 symlink 时内核拒绝（Host 实测 `O_NOFOLLOW|O_DIRECTORY` 返回 `ELOOP` 或 `ENOTDIR`，两者均 fail-closed，不跟随 symlink）。
- **basename 严格校验（Kotlin 与 C++ 双层）**：拒绝空串、`.`、`..`、`/`、反斜杠、NUL（含 MUTF-8 重编码 NUL `0xC0 0x80`）、`0x00–0x1F` 控制字符、`0x7F` DEL；UTF-8 字节长度 > 255 以 `ENAMETOOLONG` 拒绝。源与目标 basename 不得相同。非法 basename **在 syscall 之前拒绝**（Host 测试通过计数钩子确认 `rename_noreplace` 调用次数为 **0**）。
- **源 `.part` 验证与 fsync**：
  - 通过父 `dirfd` 以 `openat(dirfd, src, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)` 打开（不创建、不截断），`fstat` 要求 `S_ISREG`，再用 `fstatat(..., AT_SYMLINK_NOFOLLOW)` 核对目录项 `st_dev`/`st_ino` 与已打开 fd 完全一致。
  - 先对打开的源 fd 执行 `fsync(srcfd)`，再以 `pread` 全量计算字节数与自包含 SHA-256（FIPS 180-4，无 OpenSSL 依赖），同时核对 `expected_size` 与 64 位小写 hex `expected_sha256`；任何尺寸/哈希不符立即失败且不发起 syscall。
- **原子发布与发布后验证**：调用同一个 `dirfd` 上两个 basename 的 `renameat2(RENAME_NOREPLACE)`（同目录同挂载，不拼完整目标路径跨目录操作）。成功后用 `fstatat(AT_SYMLINK_NOFOLLOW)` 核对目标为普通文件且 `st_dev/st_ino` 与源 `.part` inode 一致，再以 `openat(O_NOFOLLOW)` 重开目标核对字节数和 SHA-256，最后执行 `fsync(dirfd)` 目录持久化后才返回 `ok`。
- **发布后目录 fsync 失败**：返回原 fsync errno，`stage="fsync_directory_post_publish"`，`renamed=true`；**绝不删除或覆盖已发布目标**，也不回退。
- **errno 原样返回**：syscall 返回非 0 后第一时间读取并保存 `errno`，原样写入结果数组（`errno` 十进制、`errno_name`、`stage`、`renamed`、`detail`），**绝不把未知 errno 伪装成 EEXIST**。
- **标准 UTF-8 JNI 字节传输（实测修复的真实问题）**：首版 JNI 使用 `jstring`/`GetStringUTFChars` 时，单元测试 `boundsUtf8NamesAndEmojiWithoutSplittingCodePoints` 捕获到 emoji 代理对被编码成 6 字节 MUTF-8 而非 4 字节标准 UTF-8，导致 252 字节文件名变成 376 字节并误报 `ENAMETOOLONG`、若传给 syscall 也会写错文件名。已改为 Kotlin 传 `ByteArray`（`.toByteArray(Charsets.UTF_8)`）、C++ 用 `GetByteArrayElements` + 精确 `GetArrayLength` 构造 `std::string(ptr, len)`，同时天然支持内嵌 NUL 检测。修复后含 62 个 emoji 与 83 个汉字的长文件名测试通过。

### 4. Kotlin bridge 与 `DownloadMigration` 发布接线
- 新增 `AtomicNoReplacePublisher.kt`：
  - `AtomicNoReplacePublisher`（`fun interface`）：统一可测试发布抽象。
  - `NativeRenameNoReplacePublisher`（**生产默认**）：先做 basename/类型/同目录 canonical 预检查，再经 `AtomicPublishNativeLoader` 懒加载 JNI 库（设备上 `System.loadLibrary("za_atomic_publish")`；JVM Host 测试可通过系统属性指定桌面 JNI `.so`）。
  - **加载失败/链接异常 fail closed**：库加载抛错（`UnsatisfiedLinkError` 等任何 `Throwable`）或 JNI 调用异常/返回结构异常时，捕获并返回 `errno = -1`（`BRIDGE_ERRNO`，区别于任何正内核 errno）、`stage = "native_bridge_load"`（或 `native_bridge_call`/`native_bridge_parse`）、`ok = false`。不让 App 崩溃，也不切换旧 move。加载仅在首次实际发布时懒触发，不在 `Application` 启动路径执行。
- 修改 `DownloadMigration.kt`：
  - 构造函数新增 `private val publisher: AtomicNoReplacePublisher = NativeRenameNoReplacePublisher()`，默认实例即为真实 Native publisher。
  - **写 `.part` 与预发布校验**：以 `FileChannel.open(..., CREATE_NEW, WRITE)` 独占创建本轮 `.zichuan-migrate-<UUID>.part`，写完调用 `channel.force(true)`（fsync），再核对 `written == sourceSize` 与 `sha256(part) == sourceHash`。Native publisher 内部还会对打开的 fd 再做一次 `fsync` + 尺寸/SHA-256 校验后才发 syscall。
  - **候选名无 `exists()` 预检查**：移除原 `uniqueName()`（`exists()`/`isSymbolicLink` 检查后普通 move 的 TOCTOU 模式）。改为纯函数 `candidateNameFor(name, attempt)` 生成第 1 个（`boundedName(name, "")`）与第 n 个（`" (n)"` 后缀，保持原有命名习惯如 `doc (2).txt`）候选名，直接把“必须不存在”交给单次原子内核 syscall。
  - **EEXIST 有限重试、其他全部 fail closed**：只有 `errno == 17 (EEXIST)` 进入下一候选名重试，**复用同一个 `.part`**，最多 `MAX_PUBLISH_ATTEMPTS = 1000` 次；1000 次仍冲突则记失败，无 fallback。其他一切结果第一次失败即停止，**绝不回退普通 move/link/REPLACE_EXISTING**。
  - **成功后与失败后的 ledger / listOutputs 语义**：`result.ok` 后 Kotlin 再次核对公开目标 `isRealFile`（`NOFOLLOW_LINKS` 且非 symlink）、size 与 SHA-256 一致才 `record("copied", ...)`，并在 `runBatch` 中写私有 ledger。所有非成功路径记 `"failed"` 并把原始 `errno`、错误名、`stage` 写入 `lastError`。私有 `DownloadLedger.save` 保持原有原子替换实现（`ATOMIC_MOVE`/`REPLACE_EXISTING` 仅存在于私有 ledger，任务书 §4 明确允许）。私有 ledger 写入失败时源文件不删、已发布目标不删；因 ledger 无 `copied` 证据，`listOutputs` 按既有 `isAlreadyMigrated` 策略继续显示旧源，下一轮通过内容一致的 `skippedSame` 幂等对账收敛。
  - `.part` 生命周期：每次 `migrateOne` 仅清理自己创建且尚未发布出去的同名 `.part`（发布成功后 `.part` 路径已被 rename 为目标，`part.delete()` 为空操作，绝不触碰目标）；崩溃遗留 `.part` 继续由既有 `cleanupStalePartFiles` 按 `PART_TTL_MS`（10 分钟）与 `PART_PREFIX` 管理，跳过 symlink 与非本前缀文件。

### 5. Gradle / CMake 接线说明（`app/android/app/build.gradle.kts`）
- 在 `android.defaultConfig` 增加 `externalNativeBuild { cmake { arguments("-DANDROID_STL=c++_static") } }` 和 `android` 级 `externalNativeBuild { cmake { path = file("src/main/cpp/CMakeLists.txt"); version = "3.22.1" } }`。
- 不改 `productFlavors`：复用现有 `arm64` flavor 的 `ndk { abiFilters += "arm64-v8a" }` 与 `x64` flavor 的 `ndk { abiFilters += "x86_64" }`。因此 `:app:assembleArm64Debug` 只编 `arm64-v8a`，`:app:assembleX64Debug` 只编 `x86_64`。
- 选用 `c++_static` 是为了不额外引入 `libc++_shared.so`（避免与项目运行时 jniLibs 中的同名库冲突）；实测构建 `.so` 的 `NEEDED` 只有 `libm.so`、`libdl.so`、`libc.so`。
- 新增 `buildHostAtomicPublishLib`（`Exec`）供本地 JVM 单元测试使用：用 Host `g++ -shared -fPIC` 把**同一个生产源文件** `src/main/cpp/atomic_no_replace.cpp` 编译为桌面 `libza_atomic_publish_host.so`（仅放在 gitignored 的 `build/host-jni/` 下），并在各 `UnitTest` 任务设置 `za.atomicpublish.hostLibPath`。这样 JVM 单测里的默认 `DownloadMigration` 无需注入 mock 就能走**真实 JNI + 真实 C++ `publish_no_replace` + 真实 Host 内核 `renameat2`**；Android APK 中经核验**不包含** `libza_atomic_publish_host.so`。

---

## 二、结果如何

### 1. 执行环境
见 `logs/environment.txt`（摘要）：Linux x86_64（内核 `6.6.69-cube.guest`），Host 文件系统为 `overlayfs`（实测支持真实 `renameat2(RENAME_NOREPLACE)`：空目标返回 `0`，已存在目标返回 `-1`/`EEXIST=17`）；OpenJDK `21.0.13.1`；Gradle `9.3.1`；Flutter `3.50.1`；AGP `9.1.1`；Kotlin `2.4.0`；NDK `28.2.13676358`；Android CMake `3.22.1`；Host g++ `13.3.0`；clang/clang-tidy `18.1.3`。`local.properties` 为本机 gitignored 文件（未提交），`app/pubspec.lock` 在本地解析后已还原（未提交任何改动）。

### 2. 测试与构建结果汇总（全部来自实测退出码与 XML/JSON，非源码推演）

| 项目 | 命令（工作目录 / 说明） | 退出码 | 总数 / 通过 / 失败 | 原始日志与证据路径（均在 `docs/za-b1-implement-001/`） |
|---|---|---|---|---|
| Native Host C++ 构建与测试（Host 实测，非 Android FUSE） | `g++ -std=c++17 -O2 -Wall -Wextra -Werror -I$JAVA_HOME/include -I$JAVA_HOME/include/linux atomic_no_replace.cpp tests/atomic_no_replace_host_test.cpp -pthread` 后运行二进制 | build `0` / test `0` | 20 / 20 / 0 | `logs/native_host_build_and_run.log`、`logs/native_host_summary.json` |
| Kotlin 主代码与 androidTest 双 ABI 编译 | `gradle -p app/android :app:compileArm64DebugKotlin :app:compileX64DebugKotlin :app:compileArm64DebugAndroidTestKotlin :app:compileX64DebugAndroidTestKotlin` | `0` | 4 个编译任务通过 | `logs/kotlin_and_androidtest_compile.log` |
| `DownloadMigrationTest` 全量 | 包含在下方 `files.*` 运行中（单测报告 XML 单独保存） | `0` | 25 / 25 / 0（原 10 + 新增 15） | `logs/files_suite.log`、`logs/TEST-io.github.ccch1mneyyy.dsh_app.files.DownloadMigrationTest.xml` |
| Android `files.*` 单元测试套件 | `gradle -p app/android :app:cleanTestArm64DebugUnitTest :app:testArm64DebugUnitTest --tests 'io.github.ccch1mneyyy.dsh_app.files.*'` | `0` | 59 通过 / 0 失败（基线该套件为 44 = 34 其他 + 10 原迁移测试；本轮 59 = 34 + 25） | `logs/files_suite.log`、`logs/files_suite_summary.json`、`logs/xml/files_suite_xml.zip` |
| **Android full JVM selector（按 CI 实际入口原样）** | `gradle -p app/android :app:cleanTestArm64DebugUnitTest :app:testArm64DebugUnitTest --tests 'io.github.ccch1mneyyy.dsh_app.runtime.RuntimeUpgrade*' --tests 'io.github.ccch1mneyyy.dsh_app.runtime.RuntimeInstallerRecoveryTest' --tests 'io.github.ccch1mneyyy.dsh_app.runtime.ActiveWorkLedgerTest' --tests 'io.github.ccch1mneyyy.dsh_app.pet.*' --tests 'io.github.ccch1mneyyy.dsh_app.launch.*'` | `0` | 453 / 453 / 0（47 个 XML 测试类；按 XML 实数统计） | `logs/ci_jvm_selector_suite.log`、`logs/ci_jvm_selector_suite_summary.json`、`logs/xml/ci_jvm_selector_suite_xml.zip` |
| Android 未过滤全量 JVM（额外对照基线） | `gradle -p app/android :app:cleanTestArm64DebugUnitTest :app:testArm64DebugUnitTest`（无 `--tests` 过滤） | `1`（因基线既有 5 个红项） | 2634 总 / 失败 5 / errors 0 / skipped 8；**新增失败 = 0** | `logs/full_jvm_unfiltered_suite.log`、`logs/full_jvm_unfiltered_suite_summary.json`、`logs/xml/full_jvm_unfiltered_suite_xml.zip`、`logs/full_jvm_vs_baseline_comparison.json` |
| 独立 NDK CMake configure + build（arm64 / x64） | `cmake -S app/android/app/src/main/cpp -B ... -DCMAKE_TOOLCHAIN_FILE=$NDK/build/cmake/android.toolchain.cmake -DANDROID_ABI=arm64-v8a\|x86_64 -DANDROID_PLATFORM=android-26 -DANDROID_STL=c++_static` + `cmake --build` | configure `0` / build `0`（两 ABI 均如此） | 两 ABI 均生成 ELF64 `.so` 并导出 JNI 符号 | `logs/cmake_ndk_arm64_standalone.log`、`logs/cmake_ndk_x64_standalone.log` |
| Android Debug APK 双 ABI 构建（仅构建） | `gradle -p app/android :app:assembleArm64Debug :app:assembleX64Debug` | `0` | `BUILD SUCCESSFUL in 4m 1s`；`:app:buildCMakeDebug[arm64-v8a]` 与 `[x86_64]` 均执行成功 | `logs/assemble_dual_abi_debug.log`、`logs/apk_and_native_verification.json` |
| 原测试保留机器证明 | `git diff 3dc250e -- DownloadMigrationTest.kt` 的 `-` 行 | — | 测试文件 diff **删除行 = 0**；原 10 个测试全部逐字节保留；新增 15 个测试 | `logs/test_preservation_proof.json` |
| C++ `clang++ --analyze` 静态分析 | `clang++ --analyze -std=c++17 -Wall -Wextra`（附 libstdc++ `-isystem` 路径） | `0` | 0 诊断 | `logs/clang_static_analyze.log`、`logs/meta/clang_analyze_meta.txt` |
| C++ `clang-tidy` | `clang-tidy atomic_no_replace.cpp -- -std=c++17`（附 libstdc++ `-isystem` 路径） | `0` | 0 告警 | `logs/clang_tidy.log`、`logs/meta/clang_tidy_meta.txt` |
| `git diff --check` | `git diff --check`（提交前亦跑 `git diff --cached --check`） | `0` | 无空白错误 | `logs/static_boundary_audit.txt` |
| Flutter analyze（按 CI 入口） | `cd app && flutter analyze --no-fatal-infos lib/ui/engine lib/state/app_info.dart` | `0` | 0 error；8 条 info（CI 注释已说明的 `material.dart` 弃用提示，与本次改动无关） | `logs/flutter_analyze_ci_engine.log` |
| Android instrumented 测试设备执行 | 仅编译（见上），**未安装、未执行** | **NOT RUN** | 0 次设备运行 | 源码 `AtomicNoReplaceInstrumentedTest.kt`；严格遵守无设备/无安装边界 |

**未过滤全量 JVM 的 5 个失败与基线完全相同**（基线未改代码前实测也是这 5 个失败；基线总用例 2,619，本轮 2,634 = 2,619 + 15 个新增测试，算术一致；`new_failures_on_branch_not_on_baseline = []`）：

- `io.github.ccch1mneyyy.dsh_app.icons.LauncherManifestTest#thePhoneShowsTheAppAsDshGo`
- `io.github.ccch1mneyyy.dsh_app.icons.PictureShortcutsTest#anEmptyNameIsTheApps`
- `io.github.ccch1mneyyy.dsh_app.runtime.L2sMigrationTest#anUnreadablePlaceholderOnTheWayToABindKeepsEveryStoredFile`
- `io.github.ccch1mneyyy.dsh_app.runtime.L2sMigrationTest#anyOtherUnreadableDirectoryStillStopsTheMigrationAndChangesNothing`
- `io.github.ccch1mneyyy.dsh_app.runtime.L2sMigrationTest#permissionBitsAndModificationTimeCarryOverToEveryName`

（这些失败在基线 `3dc250e` 上即可复现，属于沙箱 Host/root 环境与 Android 资源相关的既有失败，与本次修改的 `files` 包无关；本轮未修改、未跳过、未弱化它们。）

### 3. 双 ABI APK / `.so` 产物核验（仅静态/包内检查，从未安装）

| 产物 | 大小 (B) | SHA-256 | 核验结论 |
|---|---:|---|---|
| `arm64-v8a` 打包用 stripped `.so` | 357456 | `69dd1053c11466c47919e865f92b268bcd6ca0a59914258e8ee88e1776a77a4f` | ELF64 AArch64；导出 JNI 符号；无 `renameat2` 未定义符号；含 `syscall`；API 26 `libc/libm/libdl` 强未定义符号缺失数 **0**；`NEEDED` 仅 `libm.so, libdl.so, libc.so` |
| `x86_64` 打包用 stripped `.so` | 351768 | `f47fdede7d52a47d7bf04c5c761954713f7c899154223b4763b197a4ba0016ba` | ELF64 X86-64；JNI 符号已导出；无 `renameat2` 未定义符号；API 26 强未定义符号缺失数 **0**；`NEEDED` 同上（无弱未定义符号） |
| arm64 Debug APK（`app/build/app/outputs/apk/arm64/debug/app-arm64-debug.apk`） | 193306055 | `8a2bba1c28d8c9bd2da404deaeb985f35ee20c9e6482d082606b6378dd576391` | `sdkVersion:'26'`，`native-code: 'arm64-v8a'`，包含 `lib/arm64-v8a/libza_atomic_publish.so` 且包内 `.so` JNI 导出与 API 26 强符号核验通过；不含 host 测试库 |
| x64 Debug APK（`app/build/app/outputs/apk/x64/debug/app-x64-debug.apk`） | 192258298 | `4f2de11cf11d8aa082263dcffcd8531e7b86132d5592cc7e59e01ffe00134fc3` | `sdkVersion:'26'`，`native-code: 'x86_64'`，包含 `lib/x86_64/libza_atomic_publish.so` 且包内 `.so` JNI 导出与 API 26 强符号核验通过；不含 host 测试库 |

- 机器核验结果：`logs/apk_and_native_verification.json` 中 `all_native_checks_pass = True`、`all_apk_checks_pass = True`。JNI 导出符号全名：`Java_io_github_ccch1mneyyy_dsh_1app_files_NativeAtomicPublishBridge_renameNoReplace`。
- 弱符号说明：仅 `arm64-v8a` `.so` 含一个 `WEAK UND` 符号 `memfd_create`（来自 NDK 静态 `libc++` 的可选弱引用；Bionic `memfd_create` 自 API 30 提供，弱引用在 API 26–29 上不会导致加载失败），已单独列出区分于所有强 `UND` 符号。APK 在仓库 build 目录下（被 gitignore），不提交大二进制进 git。

### 4. 各 errno / 状态完整行为表（任务书 §3.3 + 扩展状态）

| Native 结果 / 场景 | `errno` / `stage` | Kotlin `DownloadMigration` 处理 | 是否回退普通 move/link？ | 覆盖测试证据 |
|---|---|---|---|---|
| 成功（fsync `.part`、尺寸/SHA 匹配、原子 rename、inode/尺寸/SHA 复核、目录 fsync 成功） | `0` / `"ok"`，`renamed=true` | Kotlin 再核对目标 regular/size/SHA 后写 `copied` ledger；源保留 | 否（原子发布本身） | Host `A_1`；JVM `nativePublisherRealJniPublishAndEexistKeepsPartReusable`、`defaultMigrationWiringUsesRealNativePublisherViaJni` |
| `EEXIST`（并发 winner 已占名或目标已存在普通文件/symlink/目录） | `17` / `"renameat2_noreplace"`，`renamed=false` | **仅**此 errno 重试候选名（纯函数 `" (n)"` 生成，无 `exists()`），复用同一 `.part`，最多 1000 次 | 否（重试仍是 `renameat2(RENAME_NOREPLACE)`） | Host `A_2`、并发 40 轮；JVM `atomicCollisionSequenceUsesKernelEexistAndRetriesSamePart`、`eexistThenSuccessRetriesSamePartAndCopiesOnlyOnce` |
| 1000 次仍 `EEXIST` | 上限耗尽 | 停止重试，ledger 记 `failed` + `too_many_atomic_collisions:1000`，源/目标不变 | 否 | JVM `alwaysEexistStopsAt1000AttemptsWithoutFallbackMove`（断言恰好调用 1000 次） |
| `EINVAL`（原语/内核/fs 不支持 no-replace） | `22` / `"renameat2_noreplace"` | 第一次即 fail closed，`atomic_no_replace_unsupported`，保留旧源 | 否 | Host `A_errno_EINVAL...`；JVM errno matrix |
| `ENOSYS`（内核无 syscall） | `38` | fail closed，`atomic_no_replace_unsupported` | 否 | Host `A_errno_ENOSYS...`；JVM errno matrix |
| `EPERM` / `EACCES` | `1` / `13` | fail closed，`atomic_no_replace_permission_or_platform_denied` | 否 | Host `A_errno_EPERM/EACCES...`；JVM errno matrix |
| `EXDEV` | `18` | fail closed，`atomic_no_replace_cross_mount` | 否 | Host `A_errno_EXDEV...`；JVM errno matrix；另测跨目录 part 拒绝 |
| `EOPNOTSUPP` / `ENOTSUP`（Linux 同值 `95`） | `95` | fail closed，`atomic_no_replace_unsupported` | 否 | Host `A_errno_EOPNOTSUPP...`；JVM errno matrix |
| 其他未知/IO errno（`EIO=5`、`ENOTTY=25`、`EFAULT=14`、`ESTALE=116`、`ENAMETOOLONG=36` 等） | 原 errno 原样透传 | fail closed，`atomic_no_replace_failed:errno=<原值>(<名字>)@<阶段>`；**绝不映射为 17 重试** | 否 | Host `A_errno_EIO/ENOTTY/ESTALE...`；JVM matrix 注入 5/25/14 各 1 次调用 |
| 非法 basename / NUL / `/` / `\` / `.`/`..` / 控制字符 / 超长 | `EINVAL(22)` 或 `ENAMETOOLONG(36)`，`validate_*` | 不发 syscall 即失败 | 否 | Host `A_6`（计数器证明 syscall 调用 0 次）；JVM `nativePublisherRejectsSymlinkDir...` |
| 父目录组件为 symlink / 路径含 `..` | `ELOOP(40)` 或 `ENOTDIR(20)`（或 `EINVAL`），`open_parent_walk` | fail closed，不进目录、不发 rename | 否 | Host `A_7`；JVM `nativePublisherPerComponentO_NOFOLLOWBlocksSymlinkParentDirectory` |
| 源 `.part` 为 symlink 或非普通文件 | `ELOOP(40)` 或 `EINVAL(22)`，`open_source`/`verify_source_type` | fail closed，不跟随、不发布 | 否 | Host `A_source_symlink...`；JVM symlink source 用例 |
| 源 `.part` fsync 失败 | 原 fsync errno，`fsync_source`，`renamed=false` | 不发布，保留源与目标 | 否 | Host `A_fsync_source_failure_blocks_publish` |
| `.part` 写入后 size / SHA-256 不符 | `EIO(5)`，`verify_source_size` / `verify_source_sha256`（或 Kotlin `checksum_mismatch`） | 不发起 rename，不生成公开目标；源保留 | 否 | Host `A_size_and_hash_mismatch_never_publish` |
| 发布成功但目录 `fsync` 失败（状态不确定） | 原 fsync errno，`fsync_directory_post_publish`，`renamed=true` | **保留已发布目标、不删除目标**；不记 `copied`，ledger 记 `failed`；`listOutputs` 显示旧源；下一轮以 `skippedSame` 幂等对账 | 否 | Host `A_post_publish_dir_fsync_failure...`（真实 rename 后注入目录 fsync 失败）；JVM `directoryFsyncFailureAfterRealRenameRetainsTargetAndSourceAndRecovers` |
| 私有 ledger 保存失败（在真实发布成功之后） | ledger `save()` 捕获 IO 异常，无目标侧回滚 | **保留源、保留已发布目标**；磁盘 ledger 未更新使 `listOutputs` 显示旧源；下一轮 `skippedSame` 收敛且不覆盖目标 | 否 | JVM `ledgerSaveFailureAfterRealPublishKeepsTargetSourceAndListShowsLegacyUntilRecovered` |
| JNI library load 失败 / bridge 调用异常 | 负哨兵 `errno = -1`（非内核 errno），`native_bridge_load` / `native_bridge_call` | App 不崩溃（捕获 `Throwable`），fail closed，保留 legacy source，迁移记明确不可用 `lastError` | 否 | JVM `nativeLibraryLoadFailureFailsClosedWithoutCrashOrFallback` |

### 5. 源文件不变、目标不覆盖、并发与重启证据要点
- **源文件四要素断言**：所有失败/冲突/并发测试中的旧源均通过 `assertSourceUnchanged` 断言：文件仍存在且非 symlink、字节数组与初始完全相同、`sha256` 与初始相同、`lastModified()` 与初始设置值完全相同。源从不 delete/move/rename/truncate（仅以 `FileInputStream` 只读复制进 `.part`）。
- **目标字节与 inode 身份**：JVM `nativePublisherRealJniPublishAndEexistKeepsPartReusable` 通过 `BasicFileAttributes.fileKey()` 证明发布后的目标 `fileKey` == 重命名前 `.part` 的 `fileKey`（证明是原子 rename 而非 copy-then-expose 或覆盖新建）；Native `publish_no_replace` 内部也强制核对 `st_target.st_ino/st_dev == st_src.st_ino/st_dev`。既有目标及 symlink 的外部指向文件在冲突测试中字节与 SHA 完全不变。
- **真实并发**：C++ Host 40 轮双线程同步起跑抢同一目标，每轮严格 `1 成功 + 1 EEXIST`，loser 用保留 `.part` 重试唯一名后两份内容各自等于源字节；JVM 层也执行 20 轮不同字节的双 publisher 并发竞争，以及两个 `DownloadMigration` 实例同步首发的竞争测试。
- **Host root 环境说明**：本沙箱以 `root` 运行，POSIX `chmod` 不能阻断 root 写入，因此 `EPERM/EACCES` 采用代码路径上的 `Ops`/publisher errno 注入验证；ledger 保存失败测试用“普通文件占用 ledger 父目录路径”制造真实的 `Not a directory` IO 异常，在 root 下也 100% 触发真实失败。

### 6. 回滚方式
- 本交付只在独立分支 `coding/za-b1-atomic-publish-001`，**未合并**到 `feat/pet-integration-prep` 或 `main`。
- 代码层面回滚仅需 revert 本分支提交（或在未合并时直接不使用/关闭该隔离分支）：
  - 未合并到基线分支：不合并即无影响；或在隔离分支执行 `git revert <commit_sha>` 生成标准 revert 提交（禁止 force push）。
  - 未来经授权合并后如需撤回：对引入提交做 `git revert`，不进行任何用户数据清理。
- **用户数据零清理原则**：回滚代码绝不清理公共 Download 目录、不清空私有 ledger、不卸载 App、不执行 `pm clear`。源文件从未被删除，回滚后旧源完整可用。

---

## 三、遗留什么

1. **vivo/OriginOS 16 公共共享存储 FUSE 端到端语义仍未证明**（任务书 §0 既定边界）：
   - 本次 Host 真实 `renameat2` 跑在 Linux `overlayfs` 上，不等于 Android MediaProvider FUSE 挂载、厂商内核/VFS 锁行为或未排除的外部写入者。D1 平台研究已指出的 FUSE flag 传递与底层存储差异仍需后续单独授权的设备取证验证。
   - 若目标 vivo 的 FUSE/内核对 `renameat2(RENAME_NOREPLACE)` 返回 `EINVAL`/`EOPNOTSUPP`/`EPERM`/`ENOSYS` 等，本实现按设计 fail closed 并保留旧源，不会自动迁移成功，也不会回退旧 move。
2. **真机/设备运行时未执行（按任务书强制边界）**：
   - `AtomicNoReplaceInstrumentedTest.kt` 只通过 `compileArm64DebugAndroidTestKotlin` / `compileX64DebugAndroidTestKotlin` 编译，设备上**一次也未运行（NOT RUN）**。
   - API 26–29 加载兼容性通过 NDK API 26 链接存根、`.so` 强未定义符号与 API 26 `libc/libm/libdl` 导出集合零缺失（含打包进 APK 的 `.so`）来证明；**未在 API 26–29 模拟器或真机上实际加载 `.so`（模拟器运行也为 NOT RUN）**。
3. **Flutter analyze 仅按 CI 入口**：CI 原入口 `flutter analyze --no-fatal-infos lib/ui/engine lib/state/app_info.dart` 退出码 `0`（8 条既有 info）；本次无 Dart 改动，未额外运行无关 Flutter widget 测试。
4. **未过滤 JVM 套件存在基线既有的 5 个失败**：已证明与本分支改动前基线完全一致（`new_failures = []`）；CI 原入口 selector 为 **453/453 通过**、`files.*` 为 **59/59 通过**。
5. **提交自引用哈希**：本报告包含在提交内，报告内不硬写本提交自身的 commit SHA；精确 commit SHA、branch HEAD、push 后远端 `git ls-remote` 结果与 GitHub Actions 未触发核验随最终交付消息及外部 `delivery_receipt.json` 给出。

---

## 四、下一步

1. **交 ChatGPT 直接独立代码复核**：请 ChatGPT 检查隔离分支 `coding/za-b1-atomic-publish-001`（与基线 `3dc250e2abb0c6b29a8ffed32ac80727773f7411` 对比 diff）、本报告与 `docs/za-b1-implement-001/` 原始日志/diff，并独立复跑测试与双 ABI 构建。
2. **不自动合并、不申请真机 Probe**：在 ChatGPT 代码审计形成明确结论与下一步授权方案前：
   - 不将 `coding/za-b1-atomic-publish-001` 合并到 `feat/pet-integration-prep` 或 `main`；
   - 不安装任何 APK、不触发 release/tag/发布 workflow；
   - 不申请或执行设备 Probe；B1 A–G 继续保持全部关闭（NOT RUN），B1 继续阻断；FIX-002 APK 与本分支 Debug APK 均禁止用于真实用户数据迁移或真机迁移验收。
3. 若 ChatGPT 复核发现代码问题，仅在收到明确指示后于本隔离分支继续修正（不使用 force push）。

---

## 附：交付报告四段摘要

- **做了什么**：在 `feat/pet-integration-prep@3dc250e2abb0c6b29a8ffed32ac80727773f7411` 新建隔离分支 `coding/za-b1-atomic-publish-001`，实现 `syscall(SYS_renameat2, ..., RENAME_NOREPLACE)` Native 原语 + JNI bridge + 默认 `NativeRenameNoReplacePublisher`，将 `DownloadMigration` 公开目标发布从 `uniqueName`/`exists()` + `Files.move` 改为同目录 `dirfd` 原子 no-replace（仅 EEXIST 最多 1000 次重试复用 `.part`，其余全部 fail closed 保留旧源）。代码改动严格限于白名单 9 个文件，证据集中在 `docs/za-b1-implement-001/`；`FilesPlugin.kt`、Manifest、minSdk(26)、Workflow 未改；0 设备/ADB/APK 安装。
- **结果如何**：Native Host 测试 20/20 通过（真实 syscall 与 errno/fsync 故障注入）；`DownloadMigrationTest` 25/25 通过（原 10 个测试零删改 + 15 新增，默认接线真实走 JNI renameat2）；`files.*` 59/59 通过；CI 原样 JVM selector 453/453 通过；未过滤全量 JVM 2,634 例仅 5 个与基线完全相同的既有失败（新增失败 0）；双 ABI Kotlin 与 androidTest Kotlin 编译通过；arm64 与 x64 Debug APK 构建成功且核验 minSdk=26、内嵌 `.so` JNI 符号导出、无 Bionic `renameat2` 依赖、API 26 强未定义符号 100% 可解析；`clang --analyze`/`clang-tidy`/`git diff --check` 通过；Flutter analyze CI 入口 rc=0。全程未安装 APK。
- **遗留什么**：未在 vivo/OriginOS 真机或任何模拟器运行，未证明公共 FUSE 上 `renameat2(RENAME_NOREPLACE)` 端到端可用；API 26–29 完成编译/链接/符号级兼容证明但未做设备运行时加载实测；基线既有 5 个无关 JVM 失败仍在（非本次引入）。设备 Probe 未授权，B1 A–G 关闭，B1 阻断，不宣称真机或整体验收通过。
- **下一步**：由 ChatGPT 对本隔离分支做独立代码审计与复跑验证，再决定是否批准后续真机/设备取证授权方案；在此之前不合并、不发布、不装 APK、不碰设备。

> 本报告由编码 AI 提交，**不自行宣布验收通过**，最终判定权归 ChatGPT。
