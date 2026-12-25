# ZA-B1-IMPLEMENT-001-FIX-001｜原子 no-replace 发布 `.part` 生命周期与所有权记录修正报告

- **任务编号**：ZA-B1-IMPLEMENT-001-FIX-001
- **执行角色**：编码 AI｜**独立复核**：ChatGPT（编码 AI **不自行宣布通过**）
- **仓库**：`giangnam728828-rgb/zichuan-assistant`
- **修正分支**：`coding/za-b1-atomic-publish-001`（沿用原隔离分支，**未新建主线分支、未合并任何其他分支**）
- **修正前 HEAD（本任务基线）**：`a0ae9ce4d0692a9800b4516298f99a9748683e84`
- **主线基线分支**：`feat/pet-integration-prep` = `3dc250e2abb0c6b29a8ffed32ac80727773f7411`（未改动）；`main` 未改动
- **新 commit SHA / branch HEAD / push 后远端 HEAD**：本报告随本次提交入库，为避免自引用哈希循环，精确提交 SHA、远端 `git ls-remote` 与 GitHub API compare/Actions 核验写入随附交付消息与 `ZA-B1-IMPLEMENT-001-FIX-001-delivery_receipt.json`。
- **边界声明**：本次为对 `a0ae9ce` 的局部增量修正，**未重新实施 Native 方案**（C++ `.cpp/.h`、`AtomicNoReplacePublisher.kt`、CMakeLists 零改动），未引入 `Files.createLink()`，未合并 FIX-002 分支。**0 次真机连接、0 次真实 ADB、0 次 APK 安装、0 次设备 Probe、0 次真实公共 Download 操作、0 次合并主线、0 次发布、0 次 force push**。构建的 Debug APK 仅在 Host 上做静态包内检查。设备 Probe 未授权，B1 A–G 全部关闭（NOT RUN），B1 继续阻断，FIX-003 整体不视为已验收。

---

## 一、做了什么

本次相对 `a0ae9ce` 仅修改 **2 个既有代码/测试文件**，其余新增内容全部位于证据目录 `docs/za-b1-implement-001-fix-001/`：

| 文件 | 变更性质 | 说明 |
|---|---|---|
| `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigration.kt` | 修改 | 删除无条件 `part.delete()`；新增私有 `PendingPartJournal` 与 `OwnedPartRecord`；收紧 EEXIST 重试条件；支持重启按所有权记录恢复 `.part`；TTL 仅清理 journal 证明归属的过期 `.part` |
| `app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigrationTest.kt` | 修改 | 原基线 10 个测试 0 删除行保留；更新首轮自增测试以验证新保留语义；新增 4 个测试方法（25 → 29）；加入逐场景 JSON 证据采集 |
| `docs/za-b1-implement-001-fix-001/` | 新增 | 本报告、原始测试/构建/静态检查日志、XML 归档、30 份逐场景失败/状态证据 JSON 与完整性校验、diff 补丁 |

未改动 `AtomicNoReplacePublisher.kt`、`atomic_no_replace.cpp/.h`、`CMakeLists.txt`、`build.gradle.kts`、`FilesPlugin.kt`、`AndroidManifest.xml`、Workflow、minSdk（仍为 26）及任何 Flutter/Dart 文件。逐文件补丁见 `diffs/manifest.json`。

### 1. `.part` 生命周期修正（对应任务书 §1）
- **彻底删除无条件删除**：移除了 `migrateOne()` 中的 `finally { part.delete() }`（原第 369–373 行）。现在 `migrateOne` 函数体内**不存在任何 `.part` 删除调用**（测试 `publicPublishPathHasNoPlainMoveLinkReplaceOrExistsNamePrecheck` 亦校验无 move/link/replace/`.exists()`）。
- **失败一律保留旧源和本次 `.part`**：JNI library load / bridge failure（`errno=-1`）、`ENOSYS(38)`、`EINVAL(22)`、`EPERM(1)`、`EACCES(13)`、`EXDEV(18)`、`EOPNOTSUPP(95)`、其他未知 errno（新增 `ESTALE(116)`、`UNKNOWN_133` 覆盖）以及 **1000 次 EEXIST 耗尽**，均保留旧源（字节、SHA-256、mtime 不变）和 `.part`（内容与源一致，未重试未移动）及对应所有权记录。写入中途 IO 异常同样不做删除，保留现场交 TTL 按归属处理。
- **EEXIST 重试复用同一 `.part`**：重试期间不重新写 `.part`，只更换纯函数候选名（`name` / `name (n)`），`.part` 原路径与 inode 不变。
- **成功后绝不触碰目标**：只有 `result.ok`（内核层已完成 fsync、rename、inode/SHA 复核、目录 fsync）且 Kotlin 复核公开目标为非 symlink 普通文件、size/SHA 匹配，并且确认 `.part` 在原路径已不存在（`!Files.exists(part, NOFOLLOW_LINKS)`）时，才先删除所有权记录（`partJournal.remove(id)`），再写 ledger `copied`。发布成功后 `.part` 原路径已随 rename 消失，无任何后续清理逻辑触碰已发布目标。
- **发布后状态不确定不伪造回滚**：如目录 fsync 失败（`stage="fsync_directory_post_publish"`, `renamed=true`），已发布目标原样保留（字节、SHA、mtime 不动），旧源原样保留，ledger 记 `failed`（带 `_target_retained` 后缀），`listOutputs` 因无 `copied` 证据继续显示旧源；下一轮用既有 `skippedSame` 幂等对账收敛。journal 记录状态标为 `publish_uncertain` 保留现场；因 `.part` 已被 rename 不在原路径，后续 TTL/元数据清理只清理这条“已无对应 `.part` 文件”的元数据记录，绝不触碰已发布目标。

### 2. owned-part 所有权管理（对应任务书 §2）
新增私有所有权记录类 `PendingPartJournal` 与数据类 `OwnedPartRecord`（置于 `DownloadMigration.kt` 内）：

- **存储位置**：私有目录（`ledgerFile` 同级目录）下 `<ledgerFile.name>.owned-parts.json`，不在公共 `Download` 目录内；按 ledger 文件名区分（如并发测试的 `downloads.json` 与 `downloads-second.json` 各自独立，不互相覆盖）。进程内按 journal 规范化路径加锁串行化 read-modify-write。
- **字段**：`id`（随机 UUID）、`relativePath`（相对 storage root、`/` 分隔的相对路径）、`createdAt`（创建时间戳）、`status`（`reserved` → `ready` → `publish_failed` / `publish_uncertain`）。JSON 顶层含 `version=1`。
- **先持久化后建文件**：在 `FileChannel.open(part, CREATE_NEW, WRITE)` 创建任何公开 `.part` **之前**，先以 `CREATE_NEW` 写同目录临时文件、`FileChannel.force(true)` fsync、原子替换（`ATOMIC_MOVE`，不支持时回退普通 replace，仅用于私有元数据）并 best-effort `fsync` 私有目录，将状态 `reserved` 落盘。若预留持久化失败（例如 journal 路径被目录占位不可写），**直接 fail closed，不创建任何 `.part`、不调用 publisher**。
- **状态推进**：`.part` 写入完成、`channel.force(true)` fsync、size/SHA-256 校验通过后更新为 `ready`；Native 非重试失败更新为 `publish_failed`（或 `renamed=true` 时 `publish_uncertain`）并保留 `.part`（若仍存在）和记录。
- **发布成功清理记录的前提**：必须先验证 `result.ok`、目标 size/SHA 匹配、且原 `.part` 路径已不存在，才允许 `partJournal.remove(id)` 清理记录。
- **TTL 清理只依据 journal，绝不扫目录猜前缀**：`cleanupStalePartFiles` 改为**只遍历 `journal.load()` 中的记录**，不再遍历目录按 `PART_PREFIX` 匹配：
  - 仅当记录有效、路径通过词法与物理双重校验、目标为真实非 symlink 普通文件，且 `createdAt` 与文件 `lastModified()` 均早于 cutoff 时，才删除该 `.part`（删除成功后移除 journal 记录；若删除失败则保留记录并停止后续清理）。
  - 若 journal 记录对应的 `.part` 原路径已不存在：只移除孤儿元数据记录，不触碰任何文件。
  - **fail closed 规则**：
    - journal **文件缺失** = 合法空表（全新安装/无预留），清理直接返回，任何同前缀 stale 文件都不会被删除。
    - journal **损坏**（JSON 解析失败、非 `version=1`、缺 `entries`、字段类型/长度/status 非法、id 或 relativePath 重复）、journal 路径是 symlink 或非普通文件、记录 `relativePath` 不在 `Download/<NEW_SUBDIR>/` 下或含 `..` 等非法段：一律 `valid=false`。此时 `cleanupStalePartFiles()` **零删除**（且不覆盖/篡改原损坏 journal 文件），`migrateOne()` 也在创建新 `.part` 前返回 `ownership_journal_invalid` 失败并保留旧源。
    - **物理路径校验失败**（父目录链任一组件为 symlink、父组件非真实目录、`canonicalPath` 逃逸出 `newDir`、basename 不合法或 `.part` 自身为 symlink/非普通文件）：返回 `null`，`cleanupStalePartFiles` 立即中止并返回，**不删除任何文件**。
  - 因此**非本任务创建的同前缀 stale 普通文件、无记录 `.part`、symlink 文件及用户其他文件永远不会被删除**。
- **重启识别与恢复**：`migrateOne` 在新建 `.part` 前查询 journal 中同目标目录下状态为 `ready` 或 `publish_failed` 的有效记录，若其 `.part` 是真实普通文件且 size 与 SHA-256 和当前源完全一致，则**直接采用该 `.part` 与原记录 id**（复用原 inode，不重写、不改 `.part` 字节），更新状态为 `ready` 后进入原子发布；成功后清理记录并写 ledger。`STATUS_RESERVED`（崩溃于写入/fsync/校验中途）不会被直接复用发布，保留至过期后由 TTL 按归属清理。

### 3. 收紧 EEXIST 重试（对应任务书 §3）
`migrateOne` 中唯一允许 `continue` 重试的条件为：

```kotlin
val retryableCollision = result.errno == DownloadOutputs.ERRNO_EEXIST &&
    result.stage == "renameat2_noreplace" && !result.renamed
```

即必须同时满足 `errno == EEXIST(17)`、`stage == "renameat2_noreplace"`、`renamed == false`（且 `.part` 仍存在）。其他任何 stage（`validate_target_name`、`fsync_source`、`native_bridge_call`、`precheck_same_directory` 等）的 EEXIST，或者 `stage == "renameat2_noreplace"` 但 `renamed == true`、或 post-publish `fsync_directory_post_publish` 阶段报告 EEXIST，均**只调用 1 次即停止，不当作名称冲突重试**，也不删除/覆盖任何文件。

### 4. 测试修正与保留说明（对应任务书 §4）
- **原基线 10 个测试**：相对原始基线提交 `3dc250e` 的 `DownloadMigrationTest.kt` diff **删除行 = 0**（`logs/test_preservation_proof.json` 机器核验），全部原测试名、原代码行与断言逐字保留。
  - 唯一需要在原测试中**纯插入** setup 的位置：`interruptionAndResumeContinueFromTheLedgerAndCleanPartialFiles` 中手工创建的孤儿 `.part` 原先没有所有权记录，并断言其被清理；这与新规“无所有权记录不得凭文件名前缀删除”天然互斥。为**既不修改也不删除任何原断言**又符合新规，仅在 orphan 文件创建之后插入一段调用生产类 `PendingPartJournal.put(...)` 为该 orphan 写入真实过期所有权记录的代码，使其成为“本迁移任务创建并证明归属的已中断 `.part`”。原测试后续 `assertFalse(orphan.exists())`、`out.listFiles().size == 3` 等所有原行一字未改、测试通过。同时由新增测试验证：**没有这条记录时**同前缀 stale 文件必然保留。
- **首轮 `IMPLEMENT-001` 自增测试的调整**（全部不属于基线原 10 个测试，所有断言只加强不弱化）：
  - `nativeLibraryLoadFailure...`：原先断言“失败不留 `.part`”改为断言 `.part` 保留且字节/SHA 与源一致、既有 `existing.txt` 字节/SHA/mtime 不变、journal 有 1 条 `publish_failed` 记录、旧源可见于 `listOutputs`。
  - `nonEexistErrnoMatrix...`：原先断言“失败不留 `.part`”改为对 13 种 errno/stage 组合逐一断言旧源字节/SHA/mtime 不变、`.part` 保留且 SHA 等于源、既有目标 `fixed.txt` 字节/SHA/mtime 不变、journal 有 1 条记录、`lastError` 保留原 errno/名称/stage。
  - `alwaysEexistStopsAt1000AttemptsWithoutFallbackMove`：保留恰好 1000 次调用断言，新增保留 `.part`（字节/SHA 等于源）、目标 `hot.txt` 字节/SHA/mtime 不变、journal `publish_failed` 记录保留断言。
  - `stalePartCleanupKeepsForeignSymlinkAndFreshParts`：改为用真实 journal 记录构造 owned stale 与 owned fresh，并新增“无 journal 记录的 stale 同前缀普通文件 `foreignStale` 不得删除”的字节/SHA/mtime 断言。
  - `directoryFsyncFailure...` 与 `ledgerSaveFailure...`：补充 journal 状态、目标 mtime 不变、`.part` 路径消失等断言。其中 ledger 保存失败测试原先通过把整个 `private` 目录写成普通文件来阻塞所有私有写入——这也会连带阻塞同一私有目录下的 journal 文件。为只阻塞 ledger 保存而保留 journal 可写，改为在 ledger 路径放一个**非空目录**（`ATOMIC_MOVE` replace 与 `file.delete()` 回退均真实失败，`save()` 内部捕获 IO 异常），该测试为 `a0ae9ce` 自增测试，所有“目标/源保留、`listOutputs` 显示旧源、下轮 `skippedSame` 恢复”原断言全部保留。
- **新增 4 个测试方法**（总数 25 → 29）：
  1. `eexistOutsideRenameStageOrRenamedTrueNeverRetries`：覆盖 5 种非重试 EEXIST 组合（含 `renamed=true` 但 stage 为 `renameat2_noreplace` 的不一致返回），以及真实 rename 后 post-publish stage 返回 EEXIST 的场景，全部断言调用次数严格为 1、源与目标/`.part` 保留。
  2. `restartRecoversRetainedPartByOwnershipJournalAndReusesSameInode`：先用失败 publisher 留下 `.part` 和 `publish_failed` 记录；用全新 `DownloadMigration` 实例（时钟前进 60s 仍在 TTL 内）模拟重启，先验证 TTL 不误删未过期 owned `.part`，再验证恢复时 publisher 收到的 `.part` 文件名就是原文件、公开目标 `fileKey`（inode）与原 `.part` 完全相同、`.part` 原路径消失、journal 记录清空。
  3. `corruptMissingOrUnsafeOwnershipJournalFailsClosedAndDeletesNothing`：覆盖 A 损坏 JSON（清理零删除、`runBatch` 在 `.part` 创建前 fail closed 报 `ownership_journal_invalid`、损坏 journal 字节与 mtime 不变）、B journal 缺失（同前缀 stale 文件原样保留）、C 合法 JSON 语法但越界/错误子树相对路径（journal 判 invalid，零删除）、D 词法路径在 `NEW_SUBDIR` 下但父组件是 symlink（物理校验拦截，symlink 指向的外部文件零触碰）。
  4. `journalReservationPersistedBeforePartCreationAndFailureBlocksPartCreation`：在真实 publisher 发起 JNI 调用前一刻读取磁盘 journal，断言已存在该 `.part` 的 `ready` 记录；以及 journal 路径被目录占位导致预留无法持久化时，断言 `runBatch` 失败、`.part` 零创建、publisher 调用 0 次、旧源不变。

---

## 二、结果如何

### 1. 测试与构建结果汇总（全部实测退出码与 XML 实数统计）

| 验收项 | 命令 / 范围（工作目录 `repo`） | 退出码 | 实测结果 | 原始证据（均在 `docs/za-b1-implement-001-fix-001/logs/`） |
|---|---|---|---|---|
| Native Host C++ 完整测试 | `g++ -std=c++17 -O2 -Wall -Wextra -Werror ... atomic_no_replace.cpp tests/atomic_no_replace_host_test.cpp -pthread` 后运行并输出 summary | build `0` / run `0` | **20 / 20 通过**（Host overlayfs 真实 syscall + errno/fsync 注入） | `native_host_build_and_run.log`、`native_host_summary.json` |
| Kotlin 主代码与 androidTest 双 ABI 编译 | `gradle -p app/android :app:compileArm64DebugKotlin :app:compileX64DebugKotlin :app:compileArm64DebugAndroidTestKotlin :app:compileX64DebugAndroidTestKotlin` | `0` | 4 个编译任务 `BUILD SUCCESSFUL` | `kotlin_and_androidtest_compile.log` |
| `DownloadMigrationTest` 全量 | `:app:testArm64DebugUnitTest --tests 'io.github.ccch1mneyyy.dsh_app.files.DownloadMigrationTest'`（前置 `:app:cleanTestArm64DebugUnitTest`） | `0` | **29 / 29 通过**（原 10 + 首轮 15 + FIX 新增 4），skipped 0 | `download_migration_test.log`、`download_migration_test_summary.json`、`TEST-io.github.ccch1mneyyy.dsh_app.files.DownloadMigrationTest.xml`、`xml/download_migration_test_xml.zip` |
| `files.*` 套件 | `--tests 'io.github.ccch1mneyyy.dsh_app.files.*'` | `0` | **63 / 63 通过**（34 其他 + 29 DownloadMigrationTest），skipped 0 | `files_suite.log`、`files_suite_summary.json`、`xml/files_suite_xml.zip` |
| **项目 CI 原样 JVM selector** | `--tests '...RuntimeUpgrade*' --tests '...RuntimeInstallerRecoveryTest' --tests '...ActiveWorkLedgerTest' --tests '...pet.*' --tests '...launch.*'` | `0` | **453 / 453 通过**（47 个测试类 XML），skipped 0 | `ci_jvm_selector_suite.log`、`ci_jvm_selector_suite_summary.json`、`xml/ci_jvm_selector_suite_xml.zip` |
| 未过滤全量 JVM（额外对照） | 无 `--tests` 过滤的 `:app:testArm64DebugUnitTest` | `1`（基线既有红项） | 总 **2,638** 例（基线 2,619 + 净增 19），失败 5（与基线未改代码时**完全相同的 5 个**，新增失败 `[]`），skipped 8 | `full_jvm_unfiltered_suite.log`、`full_jvm_vs_baseline_comparison.json`、`xml/full_jvm_unfiltered_suite_xml.zip` |
| 独立 NDK CMake 双 ABI | CMake toolchain NDK 28.2.13676358、`android-26`、`c++_static`，ABI=`arm64-v8a` / `x86_64` | configure `0` / build `0`（两 ABI） | 均生成 ELF64 `.so` 并导出 `Java_..._renameNoReplace` | `cmake_ndk_arm64_standalone.log`、`cmake_ndk_x64_standalone.log` |
| arm64 / x86_64 Debug APK **仅构建** | `:app:assembleArm64Debug :app:assembleX64Debug` | `0` | `BUILD SUCCESSFUL in 1m 57s`，两 flavor CMake 任务均执行 | `assemble_dual_abi_debug.log`、`apk_and_native_verification.json` |
| APK / `.so` 静态核验 | `aapt dump badging`、`readelf`、ZIP 内嵌 `.so` 复核 | — | `all_native_checks_pass=True`、`all_apk_checks_pass=True`（见下表） | `apk_and_native_verification.json` |
| `clang++ --analyze` | `-std=c++17 -Wall -Wextra`（附 libstdc++ `-isystem` 路径） | `0` | 0 诊断（日志为 0 字节空文件） | `clang_static_analyze.log`、`meta/clang_checks_exit_codes.txt` |
| `clang-tidy` | `-- -std=c++17`（附 libstdc++ `-isystem` 路径） | `0` | 0 告警（日志为 0 字节空文件） | `clang_tidy.log`、`meta/clang_checks_exit_codes.txt` |
| `git diff --check` | 工作区源码 `git diff --check`（暂存前另跑 `git diff --cached --check`） | `0` | 无空白错误（0 字节输出） | `git_diff_check.log`、`meta/git_diff_check_exit_code.txt` |
| Flutter analyze（CI 原入口） | `cd app && flutter analyze --no-fatal-infos lib/ui/engine lib/state/app_info.dart` | `0` | 8 条既有 info（与首轮一致，本次无 Dart 改动；`pubspec.lock` 已还原） | `flutter_analyze_ci_engine.log` |
| 原测试保留证明 | 相对 `3dc250e` 的 `git diff` 删除行统计 + 测试名集合差集 | — | 相对 `3dc250e` **0 删除行**；相对 `a0ae9ce` 和 `3dc250e` **删除测试名均为 `[]`**；`IMPLEMENT-001` 的 25 个测试全部仍在 | `test_preservation_proof.json` |
| Instrumented 测试设备执行 | 仅编译通过，**未安装、未运行** | **NOT RUN** | 0 设备执行 | 严格遵守边界 |

### 2. APK 与 Native `.so` 静态核验（仅构建与包内检查，从未安装）

| 产物 | 大小 (B) | SHA-256 | 核验结果 |
|---|---:|---|---|
| arm64 打包 stripped `libza_atomic_publish.so` | 357,456 | `69dd1053c11466c47919e865f92b268bcd6ca0a59914258e8ee88e1776a77a4f` | AArch64 ELF64；JNI 符号导出；含 `syscall` 引用；无 Bionic `renameat2` 未定义引用；API 26 `libc/libm/libdl` 缺失强符号 = `[]` |
| x86_64 打包 stripped `libza_atomic_publish.so` | 351,768 | `f47fdede7d52a47d7bf04c5c761954713f7c899154223b4763b197a4ba0016ba` | X86-64 ELF64；JNI 符号导出；API 26 强未定义符号缺失 = `[]`；无 Bionic `renameat2` 引用 |
| arm64 Debug APK | 193,315,883 | `80c11ed477c5e6141020a42bad96f6280cffb601e08488c483607384b28d76f5` | `sdkVersion:'26'`，`native-code: 'arm64-v8a'`，含 `lib/arm64-v8a/libza_atomic_publish.so` 且包内 `.so` 复核通过，不含 host 测试库 |
| x64 Debug APK | 192,268,142 | `bf306cdf95bfec07dca081d2624abc1ed9651c3e1ba5d5809cf86933a23351bc` | `sdkVersion:'26'`，`native-code: 'x86_64'`，含 `lib/x86_64/libza_atomic_publish.so` 且包内 `.so` 复核通过，不含 host 测试库 |

### 3. 失败与边界场景完整状态表（任务书 §1–§4）

| 场景 | `.part`（未 rename 的原路径） | 公开目标 | 旧源（字节/SHA/mtime） | 所有权 journal 记录 | `listOutputs` / 后续收敛 |
|---|---|---|---|---|---|
| 正常原子发布成功 | rename 后原路径不存在；确认后才清理记录 | 新建成功（inode 即原 `.part`），size/SHA 复核一致 | 保留不变 | **先确认 `.part` 不在原路径**，再删除该记录 | ledger 记 `copied`，旧源不再重复显示 |
| JNI library load / bridge failure（`errno=-1`，stage `native_bridge_load`/`native_bridge_call`/`native_bridge_parse`） | **保留**（字节/SHA 与源一致） | 不生成；既有目标字节/SHA/mtime 不变 | **完整保留** | 保留，`status=publish_failed` | ledger `failed`，`listOutputs` 显示旧源 |
| `ENOSYS` / `EINVAL` / `EPERM` / `EACCES` / `EXDEV` / `EOPNOTSUPP` / `EIO` / 未知 errno（`ENOTTY`、`EFAULT`、`ESTALE`、自定义 133） | **保留** | 不生成；既有目标完全不变 | **完整保留** | 保留，`status=publish_failed` | 各 1 次调用即 fail closed，不重试、不回退 move/link |
| `EEXIST` 且 `stage=renameat2_noreplace` 且 `renamed=false` | 重试期间与后续尝试**复用同一 `.part` 与同一 inode** | 仅某候选名成功后生成 | 完整保留 | 复用同一记录，成功后确认 `.part` 消失才清理 | 最多 1000 次尝试，全在 `renameat2_noreplace` 上原子重试 |
| 1000 次 EEXIST 耗尽 | **保留** | 无新增目标（第 1001 个候选名也不生成）；既有目标不变 | **完整保留** | 保留，`status=publish_failed` | `lastError` 含 `too_many_atomic_collisions:1000:part_retained` |
| 其他 stage 的 `EEXIST`，或 `renamed=true` 的 `EEXIST` | `renamed=false` 时保留；若真实已 rename 则原路径已消失 | `renamed=false` 时不触碰既有目标；真实已 rename 时保留已发布目标 | **完整保留** | 按 `renamed` 记 `publish_failed` 或 `publish_uncertain` 保留 | 调用次数严格为 1，绝不当作名称冲突重试 |
| 发布后目录 fsync 失败（`renamed=true` 状态不确定） | 已被 rename 走，原路径不存在（不做假回滚） | **已发布目标保留**，字节/SHA/mtime 不动 | **完整保留** | 失败当下保留 `status=publish_uncertain` 记录；后续元数据清理只移除无 `.part` 的记录 | ledger `failed`（`_target_retained`），旧源仍显示；下一轮 `skippedSame` 幂等对账，不重复生成目标 |
| 发布成功但私有 ledger 保存失败 | 已被 rename 走，原路径不存在 | **已发布目标保留**，mtime 不变 | **完整保留** | 因真实发布成功且 `.part` 已消失，journal 记录正常清理（0 条） | 磁盘 ledger 无 `copied` 证据，`listOutputs` 显示旧源；恢复 ledger 写入后下轮 `skippedSame` 收敛 |
| 重启后存在未过期 owned `.part`（状态 `ready`/`publish_failed`，size/SHA 匹配源） | **识别并直接复用**（原 inode 发布为目标） | 成功发布到公开名（或冲突时换名重试） | 完整保留 | 恢复时更新 `ready`，发布确认后清理 | 新实例 `runBatch()` 恢复成功，不重新写 `.part` |
| TTL 清理（记录过期） | 仅删除 **journal 记录明确归属且路径校验通过**的过期普通 `.part` | 不触碰任何公开目标 | 不触碰任何源文件 | 删除成功后移除记录；孤儿记录（`.part` 已不在）仅清元数据 | 过期判定同时要求记录 `createdAt` 与文件 `mtime` 均早于 cutoff |
| 非本任务创建的同前缀 stale `.part`（无 journal 记录或 journal 缺失） | **绝不删除**（字节/SHA/mtime 原样保留） | 不触碰 | 不触碰 | 不为其新建/伪造记录 | 不依赖文件名前缀推断归属 |
| journal 损坏 / 字段非法 / 重复 id 或路径 / 路径越界 / 父目录 symlink / `.part` 为 symlink | **一律不删除任何文件** | 不触碰 | 不触碰（`runBatch` 也在 `.part` 创建前失败） | 损坏文件保持原样，不覆盖不改写 | fail closed（`ownership_journal_invalid`） |
| journal 预留持久化失败（在 `.part` 创建之前） | **从未创建**（目录中 0 个 `.part`） | 不生成 | 完整保留 | journal 原状态不被破坏 | publisher 调用次数为 0，直接 `failed` |

### 4. 逐场景字节 / SHA-256 / mtime / journal 证据索引
- 汇总文件：`logs/failure_scenarios_evidence.json`（共 **30** 份独立场景快照，来源为测试运行时实时落盘的 30 个 JSON，位于 `app/android/app/build/za-b1-fix001-evidence/` 生成后汇总归档）。
- 每份快照包含：
  - `source`：`exists`、`isSymlink`、`size`、`sha256`、`mtime`、`bytesBase64`（完整字节，可离线重算 SHA）；
  - `parts`：当前所有 `.part` 文件的上述完整快照列表（含大小、mtime、Base64 字节）及 `partCount`；
  - `target`：对应既有目标或已发布目标的 `exists/size/sha256/mtime/bytesBase64`（未生成时 `exists=false`）；
  - `ownershipJournal`：journal 文件路径、`exists`、`valid`、`error`、解析后的全部 `records`（含 `id/relativePath/createdAt/status`）与磁盘 `rawJson` 原文；
  - `ledgerEntries` 与 `extra`（注入的 errno/stage/renamed/callCount/记录 mtime 等场景上下文）。
- 覆盖场景包括：`native_load_failure`、13 组 `errno_matrix_*`、`eexist_1000_exhausted`、5 组非重试 EEXIST + 1 组真实 rename 后 post-publish EEXIST、重启恢复前后两阶段（`restart_recovery_phase1/phase2`）、目录 fsync 不确定**失败当下快照**（`*_at_failure`，可见 `publish_uncertain` 记录）与对账后快照、ledger 保存失败恢复快照、损坏 journal fail closed 快照、3 组越界路径 fail closed 快照，以及正常保留恢复成功对照快照。
- 离线机器复核：`logs/evidence_integrity_check.json` 对 30 份快照逐一重新解码 Base64、重算 SHA-256、核对字节长度与 mtime、核对场景预期的 `.part` 保留/目标保留/journal 记录保留或清理状态，结果 **`all_passed = true`、`failures = []`**。

---

## 三、遗留什么

1. **公共 FUSE 与真机运行时仍未验证**：本次 Host 测试仍运行于 Linux `overlayfs`，`renameat2(RENAME_NOREPLACE)` 在 vivo/OriginOS 公共存储 MediaProvider FUSE 上的端到端行为未证明；`renameat2` 在 FUSE 不支持时本实现会保留 `.part`、journal 记录和旧源 fail closed，而不是自动迁移成功。
2. **设备/模拟器测试仍为 NOT RUN**：`AtomicNoReplaceInstrumentedTest.kt` 只编译未执行；API 26–29 仍为链接存根与符号级兼容证明（APK 与 `.so` 静态检查全过），未在 Android 运行时加载实测。0 ADB、0 安装、0 Probe。
3. **私有 journal 的已知边界语义**：
   - 若应用被清除私有数据（journal 随之丢失），公共目录里遗留的 owned `.part` 会变成“无所有权记录文件”，按安全规则**永远不会被自动删除**（宁留勿误删）。这是 fail closed 的设计取舍。
   - `skippedSame` 预检快速路径（目标同名且 size/SHA 已一致）在创建 `.part` 之前直接返回，不会为遗留孤儿 journal 记录单独写新 `.part`；孤儿元数据记录由 `cleanupStalePartFiles` 在无对应 `.part` 文件时清理。
   - 私有 ledger 与 journal 是两次独立的原子文件写：已保证“`.part` 删除（若曾存在）/原路径确认消失”先于 journal 记录清理，但 ledger 自身写失败仍遵循既有的“保留源与目标、`listOutputs` 显示旧源、下轮 `skippedSame` 对账”语义。
4. **未过滤全量 JVM 仍有基线既有的 5 个失败**（与 `3dc250e` 完全一致，新增失败 0）；CI 自身使用 selector 入口（453/453 通过）。

---

## 四、下一步

1. **交 ChatGPT 独立代码复核**：请直接检查远端分支 `coding/za-b1-atomic-publish-001` 的新提交（增量对比 `a0ae9ce4d0692a9800b4516298f99a9748683e84`，或累计对比 `3dc250e2abb0c6b29a8ffed32ac80727773f7411`），审阅 `FIX_REPORT.md`、`DownloadMigration.kt` diff、`failure_scenarios_evidence.json` 与原始日志，并独立复跑测试。
2. **不合并、不发布、不装包、不申请 Probe**：在 ChatGPT 给出明确复核结论前，保持不合并到 `feat/pet-integration-prep` 或 `main`、不建 PR/tag/release、不触发安装或真机 Probe。设备 Probe 未授权，B1 A–G 全部关闭（NOT RUN），B1 继续阻断。
3. **回滚方式**：
   - 本次修正只是隔离分支上的一个新提交，回滚只需在隔离分支执行 `git revert <新commit_sha>`（禁止 force push）；或在对分支的处理上直接不合并/关闭分支。
   - 回滚代码**绝不执行任何用户数据清理**：不删除公共目录文件、不清空 `.part`、不删除 ledger 或所有权 journal、不卸载 App、不执行 `pm clear`。回滚代码后旧源仍完整保留。

> 本报告由编码 AI 提交，仅陈述实测事实，**不自行宣布验收通过**；最终判定与后续授权归 ChatGPT。
