# ZA-B1-IMPLEMENT-001-FIX-002｜owned-part 文件身份证明、journal 持久性、EEXIST 去重与清理恢复互斥修正报告

- **任务编号**：ZA-B1-IMPLEMENT-001-FIX-002
- **执行角色**：编码 AI｜**独立复核**：ChatGPT（编码 AI **不自行宣布验收通过**）
- **仓库**：`giangnam728828-rgb/zichuan-assistant`
- **修正分支**：`coding/za-b1-atomic-publish-001`（沿用当前隔离分支，未新建任何分支）
- **当前基线（本任务父提交）**：`a9f010dfec9d4f14bc2df56e50f43305a169b00c`
- **主线基线未动**：`feat/pet-integration-prep` 保持 `3dc250e2abb0c6b29a8ffed32ac80727773f7411`；`main` 保持 `18774439e3e7fb8132a4f7df41b5918fb47fb9fb`
- **新 commit SHA / 本地 branch HEAD / push 后远端 HEAD**：本报告随该提交入库（避免自引用哈希循环），精确 SHA、远端 `ls-remote`、GitHub API compare 与 Actions 核验结果随附于交付消息与交付回执 JSON。
- **边界声明**：本次是 FIX-001 的局部定点修正。**未推翻或修改 Native `renameat2(RENAME_NOREPLACE)` 方案**（`atomic_no_replace.cpp/.h`、`AtomicNoReplacePublisher.kt`、`CMakeLists.txt` 零字节改动，构建出的 `.so` SHA-256 与 FIX-001 完全一致），未引入 `Files.createLink()`，未合并 FIX-002 参考分支或任何其他分支，未合并主线。**0 真机连接、0 真实 ADB、0 APK 安装、0 设备 Probe、0 真实 Download 操作、0 发布、0 force push、0 用户数据删除**。构建出的 Debug APK 仅在 Host 静态核验，从未安装到设备。设备 Probe 未授权，B1 A–G 全部关闭（NOT RUN），B1 继续阻断。

---

## 一、做了什么

相对基线 `a9f010df` 仅修改 **2 个既有 Kotlin 文件**，新增内容全部位于证据目录 `docs/za-b1-implement-001-fix-002/`：

| 文件 | 相对 `a9f010df` 变更行数 | 说明 |
|---|---|---|
| `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigration.kt` | +392 / -150 | 文件身份凭据、严格 journal 持久化与故障注入钩子、EEXIST 同内容去重与编号目标预检、共享互斥与身份约束清理/恢复 |
| `app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigrationTest.kt` | +861 / -2 | 29 个既有测试全保留（仅 2 行手工构造 `OwnedPartRecord` 的 fixture 改为附带真实 `deviceId`/`inode`，**0 行断言删除/修改**），新增 9 个测试方法（总计 **38**），所有负例输出含身份凭据的快照 JSON |
| `docs/za-b1-implement-001-fix-002/` | 新增 | 本报告、原始测试与构建日志、JUnit XML、XML zip 归档、19 份逐场景证据 JSON 与完整性校验、场景矩阵、逐文件 diff 补丁 |

逐文件补丁见 `diffs/manifest.json` 与 `diffs/*.patch`。

### 1. owned-part 文件身份证明（对应任务 §1）
- **身份凭据**：新增 `PartFileIdentity(deviceId, inode)`，由顶层函数 `readPartFileIdentity(file)` 通过 `Files.readAttributes(..., BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)` 读取 `BasicFileAttributes.fileKey()`，解析出 `dev`（内核/设备号十六进制串）与 `ino`（inode 串）。非普通文件、符号链接或 `fileKey` 不可用/格式异常一律返回 `null`（视为身份不可用，fail closed）。**绝不使用 mtime、size 或 SHA-256 代替文件身份**。
- **journal 字段**：`OwnedPartRecord` 增加 `deviceId: String?`、`inode: String?` 并序列化到 JSON（缺失写为 `JSONObject.NULL`，解析后为空/null 表示“无身份凭据”）。`hasValidIdentity()` 要求两者均非空。
- **生命周期严格执行顺序**：
  1. 先在锁内持久化 `STATUS_RESERVED` 记录（此时 `deviceId=null, inode=null`），**预留 fsync + 原子替换 + 目录 fsync 全部成功之前绝不执行 `CREATE_NEW`**。
  2. `FileChannel.open(part, CREATE_NEW, WRITE)` 创建成功后**立即**读取 `identityReader(part)` 取得 `(deviceId, inode)`，调用 `partJournal.attachIdentity(id, ident)` 持久化身份（同样走完整严格 fsync + 原子替换 + 目录 fsync）；身份为 null 或持久化失败时立即中止，不写内容、不发布、也不删除刚创建的隐藏文件。
  3. 写入数据、`channel.force(true)`、size 与 SHA-256 校验后，再次核验当前磁盘身份与 journal 中已持久化身份一致，然后 `updateStatus(STATUS_READY)` 推进状态。`updateStatus` 强制校验 `ready` / `publish_failed` / `publish_uncertain` 必须具有有效 `deviceId`/`inode`（`IDENTITY_REQUIRED_STATUSES`），否则抛出 `IOException`。
- **TTL 清理身份门槛**：`cleanupStalePartFiles` 只在以下条件**全部**满足时才删除文件：journal 有效、路径词法与物理非 symlink 校验通过、记录不在活跃发布集合、状态非 `publish_uncertain`、`deviceId`/`inode` 非空、当前磁盘 `(deviceId, inode)` 与 journal **完全相等**、文件为非 symlink 普通文件、`createdAt` 与文件 mtime 均早于 cutoff，并在删除前二次复核身份一致。删除成功后确认原路径已消失才 `partJournal.remove(id)`。
  - `RESERVED` 无身份记录（例如进程中断于“预留持久化之后、`CREATE_NEW` 之前”）：只要原路径上存在任何文件，**一律不删文件、不删记录**（宁留隐藏文件或遗留元数据，绝不误删用户文件）；仅当原路径**不存在文件**时，允许纯元数据清理孤儿记录（不触碰任何磁盘文件）。
- **恢复身份门槛**：`migrateOne` 只考虑 `ready` / `publish_failed` 状态且路径父目录匹配的 `.part`。若原路径上存在文件，必须非 symlink 普通文件且当前 `(deviceId, inode)` 与 journal 完全匹配；**只要身份缺失或不匹配，立即返回 `part_identity_mismatch_or_missing_no_touch`（publisher 调用 0 次，不移动、不删除、不发布该文件，也不为其绕开新建目标）**，source 与 `.part` 和 journal 原状保留。即便替换后的文件 SHA-256 和 mtime 与原 `.part` 完全相同，也因 inode 不同被拒绝（专项测试已覆盖）。
- **`CREATE_NEW` 冲突补偿**：捕获 `FileAlreadyExistsException` 后**绝不删除或改写原路径上已存在的文件**，仅尽力 `partJournal.remove(newId)` 移除未建立的预留记录；若补偿持久化也失败，磁盘上留下的 `reserved` 记录因无 `deviceId`/`inode` 永远无法授权删除或认领该已有文件。

### 2. journal 持久性修复（对应任务 §2）
重写 `PendingPartJournal.persist`（私有 journal 文件的私有元数据写，不涉及公共 `.part` 移动）：
- 删除原先的 `catch (AtomicMoveNotSupportedException) { Files.move(..., REPLACE_EXISTING) }` **静默非原子回退**（也删除了 `fsyncDirectoryQuietly` 吞异常方法）。
- 新流程严格三步、每步异常均包装为 `IOException` **向上抛出**（`asIo` 保留 cause）：
  1. 私有临时文件 `CREATE_NEW` 写入后 `channel.force(true)`（或测试注入 hook）——**fsync 失败即失败**；
  2. `Files.move(temp, journalFile, ATOMIC_MOVE, REPLACE_EXISTING)`（或测试注入 `moveAtomic` hook）——**只执行这一次原子替换调用，任何 `AtomicMoveNotSupportedException` / `IOException` / `EOPNOTSUPP` 直接失败关闭，绝不回退普通 `REPLACE_EXISTING`**；
  3. `defaultFsyncDirectory(parent)`（`FileChannel.open(dir, READ).use { it.force(true) }` 或测试注入 `fsyncDirectory` hook）——**目录 fsync 异常不再捕获吞掉，直接向上传递**。
- `finally` 仅 `Files.deleteIfExists(temp)` 清理**本次自己创建的私有 `.tmp` 临时文件**（绝不触碰公共目录或用户文件）。
- **状态更新持久化失败现场保护**：`attachIdentity` 或 `updateStatus(READY/PUBLISH_FAILED/...)` 持久化失败时，`migrateOne` 保留旧源、已创建 `.part` 与已有 journal 内容，绝不通过删除源或公开目标伪造回滚；发布前也会再次核对 journal 身份与磁盘 `.part` 身份，身份未确认前绝不调用 `publisher.publish`。
- **故障注入**：新增 `JournalPersistHooks(moveAtomic, fsyncTempFile, fsyncDirectory)` 接缝（默认 `null` 走上述严格真实系统调用），测试可精确模拟“原子替换不支持/IO 错误”“目录 fsync 失败”“第几次调用失败”（默认真实实现 `PendingPartJournal.defaultAtomicMove` / `defaultFsyncDirectory` 供部分通过测试复用）。

### 3. 并发重复发布修复（对应任务 §3）
- **严格 EEXIST 重试条件保持不变**：仍只有 `errno == EEXIST(17) && stage == "renameat2_noreplace" && !renamed` 进入重试分支。
- **EEXIST 命中时的内容已存在收敛**：进入重试分支后先检查当前候选目标 `File(targetDir, candidate)`（`candidate` 通过严格 basename 校验）：
  - 若是非 symlink 普通文件且 `size`、`SHA-256` 与当前源完全一致 → 认定内容已存在（竞争者刚发布相同内容）：
    - **清理临时文件前验证本任务 `.part` 身份**：重新读取 journal 中本记录 `(deviceId, inode)` 与磁盘 `.part` 当前身份，必须非空且完全相等且 `.part` 为普通文件；不一致或凭据缺失则**拒绝清理任何文件和 journal 记录**，返回失败（`eexist_part_identity_unverified_no_cleanup`），不继续生成第二份。
    - 身份确认后 `Files.delete(part)` 仅删除本任务 `.part`，确认 `.part` 原路径已不存在后才 `partJournal.remove(partId)`；绝不触碰已存在的公开目标（保留竞争者 inode/mtime/字节）和旧源。
    - 写入 ledger `migrationStatus="skippedSame"`、`targetPath` 指向该已存在目标、`targetSize/targetMtime` 为实际目标值并返回 `MigrateOutcome.SAME`（`runBatch` 计 `skippedSame`，`listOutputs` 通过 `isAlreadyMigrated` 隐藏 legacy 重复项，内容只显示一份且旧源仍保留在磁盘）。
  - 若候选目标不存在或内容不同：校验本 `.part` 身份仍匹配记录后继续下一候选名重试。
- **重启编号目标预检**：`migrateOne` 在分配或恢复新 `.part` **之前**，除原同名 `sameName` 预检外，按纯函数 `candidateNameFor(source.name, attempt)`（`attempt=2..1000`）扫描已存在的编号目标，凡非 symlink 普通文件且 size 与 SHA-256 与源一致即直接认定 `skippedSame` 返回，**不再创建 `.part`，也不再发布 `doc (3).txt`**。原 29 个测试中的冲突候选断言（如 `["doc.txt", "doc (2).txt", "doc (3).txt"]` 内容互不相同的场景）不受影响。

### 4. 清理与恢复并发互斥（对应任务 §4）
- **共享互斥锁**：`PendingPartJournal.lockMonitor()` 返回按 journal `canonicalPath` 在进程内共享的 monitor（与 journal `load/put/updateStatus/remove` 内部 `synchronized` 同一把锁，可重入无死锁）。
  - `cleanupStalePartFiles` **全程持有该互斥锁**（load → 路径校验 → 身份校验 → 过期判定 → 删除前 hook/二次身份复核 → 删除 → 删除记录）。
  - `migrateOne` 从读取 journal、恢复判定、`RESERVED` 预留、`.part` 创建与身份持久化直到整个 publish 循环和所有权记录清理**全程持有同一把互斥锁**。
- **进程内活跃集合双保险**：同一 canonical journal 路径共享 `activeIds()` 集合，进入发布循环前加入本 `partId`（`finally` 移除），`cleanupStalePartFiles` 跳过任何 `id in activeIds()` 的记录。即使后续将锁粒度细化，`activeIds` 与删除前二次身份复核也共同保证清理绝不删除正在使用或正在发布的 `.part`。
- **确定性并发测试（无随机 sleep 猜测，用 `CountDownLatch` 精确编排）**：
  - 场景 A：预先构造**已过期**（`createdAt` 与文件 mtime 均过期）的 owned `.part`；恢复线程进入 `migrateOne`（绕过 `runBatch` 起始清理，直接通过反射调用私有 `migrateOne`）恢复该 `.part` 并在 publisher 内通过 latch 暂停——此时 publisher 在系统调用前特意把 `.part` mtime 再次设为过期时间；并发启动清理线程执行 `cleanupStalePartFiles()`。在等待 500ms 窗口内断言 `.part` **始终存在且 inode 不变**（清理被互斥锁/活跃集合拦住），随后放行真实 `renameat2` 发布。最终断言公开非隐藏文件**恰好 1 个**（`doc.txt`，无 `doc (2).txt`）、内容/SHA 与源一致、同目录额外放置的无记录同前缀 stale 文件（字节/SHA/mtime/inode）完全未动、journal 记录清空、旧源不变；再跑一轮 `runBatch` 幂等收敛为 `skippedSame`。
  - 场景 B：反向顺序——清理线程先进入互斥锁并在删除前 hook（锁内）暂停，同时启动恢复线程，断言暂停期间 `publishCalls == 0`（恢复被串行化在互斥锁外）；放行后清理先完成其对过期 `.part` 的清理，恢复随后安全新建 `.part`（新身份记录）并真实原子发布一次。最终同样只有 1 个公开目标，旧源字节/SHA/mtime 不变，线程全部限时正常退出。

### 5. 测试修改与保留证明（对应任务 §5）
- **现有 29 个测试全部保留**：相对 `a9f010df` **删除的测试方法名为 `[]`，删除的 `assert*` 断言行数为 0**。测试文件相对 `a9f010df` 的 diff 中仅删除了 2 行代码，它们是单行 fixture 构造语句（`stalePartCleanupKeepsForeignSymlinkAndFreshParts` 中两处 `journal.put(OwnedPartRecord(...))`），现改写为附带 `staleOwnedId.deviceId/inode` 与 `ownedFreshId.deviceId/inode` 的多行构造，使测试夹具满足“有身份凭据的 owned 文件才能 TTL 清理”的新规则，原有断言一字未动。原 `interruptionAndResume...` 中原有断言也全部原样保留（仅对我们 FIX-001 插入的 `OwnedPartRecord` setup 块新增 3 行身份参数）。相对最初基线 `3dc250e` 原测试文件**删除行数为 0**。机器证明见 `logs/test_preservation_proof.json`。
- **新增 9 个测试方法（覆盖 §5 要求的全部 10 条测试点，总测试数 38）**：
  1. `ttlAndRecoveryRefuseToTouchReplacedFileAtRegisteredPath`（已登记路径文件被替换 TTL 不删，含“不同字节不同 inode”与“**相同字节、相同 mtime 但不同 inode**”两组）
  2. `createNewCollisionAndInterruptedReservedNeverMisownExistingFile`（`CREATE_NEW` 遇 `FileAlreadyExistsException` 正常补偿删记录；补偿也失败/中断遗留无身份 `reserved` 过期后仍零删除）
  3. `missingIdentityCredentialAfterCreationFailsClosedWithZeroDeletion`（创建后 journal 身份字段被丢失；`CREATE_NEW` 后 `identityReader` 返回 null 身份不可用）
  4. `inodeOrDeviceMismatchInJournalRejectsRecoveryAndPublish`（`inode` 不匹配、`deviceId` 不匹配分别恢复拒绝）
  5. `journalAtomicReplaceFailureNeverCreatesPartAndNeverFallsBackToPlainReplace`（原子替换不支持/抛 IO 错误时不创建 `.part`、**绝不回退普通 `REPLACE_EXISTING`**、已有旧 journal 字节与 mtime 不被破坏）
  6. `journalDirectoryFsyncFailurePropagatesAndBlocksUnprovenPartPublish`（预留目录 fsync 失败时不创建公开 `.part`；READY 目录 fsync 失败时不发布，后续重启凭已持久化身份安全恢复原 `.part` inode）
  7. `eexistCompetitorSameContentConvergesToSingleCopyAndCleansVerifiedPartOnly`（真实 `renameat2` EEXIST 竞争者同内容收敛为 1 份、`skippedSame`、ledger 与 `listOutputs` 收敛、竞争者目标 inode/mtime 不动；以及竞争者同内容但本 `.part` 被换 inode 时**拒绝清理 `.part` 和记录**的负例）
  8. `numberedTargetAfterPostPublishUncertainFailureRestartNeverCreatesThirdCopy`（`doc (2).txt` 已真实 rename 但目录 fsync 报告失败 → 重启全新默认 Native publisher 实例不再生成 `doc (3).txt`，收敛 `skippedSame`）
  9. `cleanupAndRecoveryConcurrentlyNeverDeleteInUsePartOrCreateDuplicateTarget`（上述确定性正反顺序并发两组测试）
- **负例证据**：新增 `recordFix002Evidence` 与扩展后的 `jsonFileSnapshot`（每个文件条目均含 `size`、`sha256`、`mtime`、`bytesBase64`、`deviceId`、`inode`），所有上述负例/边界场景均保存到 `logs/failure_scenarios_evidence.json`（共 **19** 份快照，含旧源、全部 `.part`、目标文件的完整字节/SHA/mtime/身份凭据、journal 解析记录与 `rawJson` 原文、ledger 条目与场景上下文）。离线重算校验 `logs/evidence_integrity_check.json`：**`all_passed = true`，`19/19` 通过**。

---

## 二、结果如何

### 1. 验收实测汇总（全部真实执行，工作目录 `repo`）

| 验收项 | 命令 / 范围 | 退出码 | 实测结果 | 归档证据（均在 `docs/za-b1-implement-001-fix-002/logs/`） |
|---|---|---|---|---|
| Native Host C++ 完整测试 | `g++ -std=c++17 -O2 -Wall -Wextra -Werror ... atomic_no_replace.cpp tests/atomic_no_replace_host_test.cpp -pthread` 后运行 | build `0` / run `0` | **20 / 20 通过**（C++ 未改，回归确认） | `native_host_build_and_run.log`、`native_host_summary.json` |
| `DownloadMigrationTest` | `:app:cleanTestArm64DebugUnitTest :app:testArm64DebugUnitTest --tests 'io.github.ccch1mneyyy.dsh_app.files.DownloadMigrationTest'` | `0` | **38 / 38 通过**（29 既有 + 9 新增），skipped 0 | `download_migration_test.log`、`download_migration_test_summary.json`、`TEST-...DownloadMigrationTest.xml`、`xml/download_migration_test_xml.zip` |
| `files.*` 套件 | `--tests 'io.github.ccch1mneyyy.dsh_app.files.*'` | `0` | **72 / 72 通过**（34 其他 + 38 DownloadMigrationTest），skipped 0 | `files_suite.log`、`files_suite_summary.json`、`xml/files_suite_xml.zip` |
| **项目 CI 原样 JVM selector** | 与 CI 完全相同的 5 个 `--tests` 通配参数（`RuntimeUpgrade*`、`RuntimeInstallerRecoveryTest`、`ActiveWorkLedgerTest`、`pet.*`、`launch.*`） | `0` | **453 / 453 通过**（47 个测试类 XML），skipped 0 | `ci_jvm_selector_suite.log`、`ci_jvm_selector_suite_summary.json`、`xml/ci_jvm_selector_suite_xml.zip` |
| 未过滤全量 JVM（额外对照） | 无过滤 `:app:testArm64DebugUnitTest` | `1`（基线既有红项） | **2,647** 例（基线 `a9f010df` 2,638 + 净增 9），失败 **5**（与基线 `a9f010df` **完全相同的 5 个**，新增失败 `[]`），skipped 8 | `full_jvm_unfiltered_suite.log`、`full_jvm_vs_baseline_comparison.json`、`xml/full_jvm_unfiltered_suite_xml.zip` |
| 双 ABI Kotlin + androidTest 编译 | `:app:compileArm64DebugKotlin :app:compileX64DebugKotlin :app:compileArm64DebugAndroidTestKotlin :app:compileX64DebugAndroidTestKotlin` | `0`（`BUILD SUCCESSFUL in 20s`） | 4 个编译任务全部成功 | `kotlin_and_androidtest_compile.log` |
| 独立 NDK CMake 双 ABI Native 编译 | NDK 28.2.13676358，`android-26`，`c++_static`，ABI=`arm64-v8a` / `x86_64` | configure `0` / build `0` / lib check `0`（两 ABI） | 产出 AArch64 与 X86-64 ELF64 `.so`，导出 JNI 符号 | `cmake_ndk_arm64_standalone.log`、`cmake_ndk_x64_standalone.log` |
| arm64 / x86_64 Debug APK **仅构建** | `:app:assembleArm64Debug :app:assembleX64Debug` | `0` | `BUILD SUCCESSFUL in 1m 6s`；从未安装 | `assemble_dual_abi_debug.log`、`meta/assemble_dual_abi_exit_code.txt` |
| APK / `.so` 静态核验 | `aapt dump badging`、`llvm-readelf`、`zipfile` 包内 `.so` 复核、NDK API 26 sysroot 符号比对 | — | `all_native_checks_pass=True`、`all_apk_checks_pass=True`（见下表） | `apk_and_native_verification.json`、`apk_verification_run.log` |
| `clang++ --analyze` | `-std=c++17 -Wall -Wextra`（附 libstdc++ `-isystem`） | `0` | 0 告警 | `clang_static_analyze.log`、`meta/clang_checks_exit_codes.txt` |
| `clang-tidy` | `-- -std=c++17`（附 libstdc++ `-isystem`） | `0` | 0 告警 | `clang_tidy.log`、`meta/clang_checks_exit_codes.txt` |
| `git diff --check` | 源码工作区 `git diff --check`（提交前另跑 `git diff --cached --check`） | `0` | 无空白错误 | `git_diff_check.log`、`meta/git_diff_check_exit_code.txt` |
| CI Flutter analyze 原入口 | `cd app && flutter analyze --no-fatal-infos lib/ui/engine lib/state/app_info.dart` | `0` | 8 条既有 info（本次无 Dart 改动；`pubspec.lock` 已还原至 HEAD） | `flutter_analyze_ci_engine.log` |
| 测试保留证明 | `git diff` 测试名与删除行机器统计 | — | 29 个既有测试名 0 删除，断言 0 删除/修改；相对 `3dc250e` 0 删除行 | `test_preservation_proof.json` |
| 场景证据离线完整性 | Base64 解码重算 SHA/长度/mtime/身份字段/journal `rawJson` 自洽性 | — | **19 / 19 `all_passed=true`** | `failure_scenarios_evidence.json`、`evidence_integrity_check.json`、`evidence_scenario_matrix.json` |
| Instrumented 测试设备执行 | 仅编译通过，未安装未运行 | **NOT RUN** | 0 设备执行 | 严格遵守禁令 |

### 2. APK 与 `.so` 静态核验明细（仅构建，从未安装）
- **arm64 Debug APK**（`app/build/app/outputs/apk/arm64/debug/app-arm64-debug.apk`）：
  - 大小 `193,324,851` B；SHA-256 `98752b8fcf231a42ad1a4798d0b9ab991c4371450512469b71891627f8fc5620`
  - `sdkVersion:'26'`，`native-code: 'arm64-v8a'`，包内仅含 `lib/arm64-v8a/libza_atomic_publish.so`（无 host 测试库）；包内 `.so` 静态核验全部通过。
- **x86_64 Debug APK**（`app/build/app/outputs/apk/x64/debug/app-x64-debug.apk`）：
  - 大小 `192,277,066` B；SHA-256 `afaada0db58001fb7481c62375510916314014c1f9c7aeef8fbd251aff2e38f1`
  - `sdkVersion:'26'`，`native-code: 'x86_64'`，包内仅含 `lib/x86_64/libza_atomic_publish.so`（无 host 测试库）；包内 `.so` 静态核验全部通过。
- **打包 stripped `.so`（证明 Native 方案未动）**：
  - `arm64-v8a`：大小 `357,456` B，SHA-256 `69dd1053c11466c47919e865f92b268bcd6ca0a59914258e8ee88e1776a77a4f`（与 FIX-001 完全相同）；AArch64 ELF64，JNI 符号 `Java_io_github_ccch1mneyyy_dsh_1app_files_NativeAtomicPublishBridge_renameNoReplace` 导出，走 raw syscall 而非 Bionic `renameat2` 未定义引用，API 26 强未定义符号缺失 `[]`。
  - `x86_64`：大小 `351,768` B，SHA-256 `f47fdede7d52a47d7bf04c5c761954713f7c899154223b4763b197a4ba0016ba`（与 FIX-001 完全相同）；X86-64 ELF64，API 26 强未定义符号缺失 `[]`，无 Bionic `renameat2` 引用。

### 3. FIX-002 规则行为状态表

| 场景 | `.part` 处理 | 公开目标 | 旧源（字节/SHA/mtime） | journal 所有权记录 | 外部可观察结果（ledger / `listOutputs`） |
|---|---|---|---|---|---|
| 正常原子发布成功 | 先持久化 `reserved`（无身份）→ `CREATE_NEW` 立即读取 dev/inode 持久化 → 写/fsync/SHA → `ready`；rename 成功后确认 `.part` 原路径消失才删记录 | 新建成功（inode 即 `.part`），size/SHA 复核一致 | 不变 | 确认 `.part` 原路径消失后删除 | `copied`，`listOutputs` 隐藏 legacy 重复项 |
| 预留原子替换不支持/IO 错误 | **从不创建 `.part`**（0 个） | 不创建；既有目标不动 | 不变 | 不生成新持久化 journal（旧 journal 字节/mtime 不变） | `failed`（`journal_reserved_persist_failed`），publisher 0 次调用 |
| 预留目录 fsync 失败 | **从不创建 `.part`**（即使 rename 已改私有元数据，未 fsync 成功即上抛异常阻断 `.part` 创建） | 不创建 | 不变 | 无身份 `reserved` 元数据不被用于任何文件删除 | `failed`，publisher 0 次调用 |
| 创建后身份不可用或身份持久化失败 | 已建隐藏文件**保留不删**，但不写入/不发布；无持久化身份 | 不创建 | 不变 | 停留为无身份 `reserved`（永不授权删除/认领） | `failed`，publisher 0 次调用；即便过 TTL 文件也不删 |
| `CREATE_NEW` 遇 `FileAlreadyExistsException` | **原路径已存在文件绝不删除/改写**（inode/字节/SHA/mtime 原样）；尽力移除无身份预留记录 | 不创建 | 不变 | 补偿删除成功则记录清空；补偿失败则残留**无身份** `reserved`（仍永不删文件） | `failed`（`part_create_new_collision_no_touch`），publisher 0 次调用 |
| `ready` 状态目录 fsync 失败 | 已建 `.part` 保留不删，publisher 0 次调用 | 不创建 | 不变 | 磁盘保留含已 fsync 身份的记录；重启后经身份校验安全复用同一 inode 恢复 | 首次 `failed`，重启后 `copied` 一次（inode 复用验证通过） |
| 文件被替换（inode 不同，即使 SHA/mtime 相同） | **TTL 不删、恢复不碰、不移动不发布** | 不创建新目标 | 不变 | 不匹配记录保留，不静默改写身份 | 恢复拒绝（`part_identity_mismatch_or_missing_no_touch`），publisher 0 次 |
| journal 身份字段丢失/为 null | **TTL 不删、恢复拒绝** | 不创建新目标 | 不变 | 原样保留（不覆盖篡改后的 journal） | `failed`、publisher 0 次调用 |
| EEXIST（合法重试三条件）且候选目标已是源相同内容 | **确认本 `.part` 身份与记录匹配后**才 `delete` `.part` 并确认原路径消失，再删记录；若身份不匹配则什么都不删 | **仅保留已存在那一份**，不创建编号新副本、不覆盖竞争者目标 inode/mtime | 不变（保留在公共 legacy 目录） | 身份确认后删除记录；身份不符则保留记录 | ledger `skippedSame` 指向已存在目标，`skippedSame` 计数 +1，`listOutputs` 只显示一份 |
| EEXIST（合法重试三条件）候选目标内容不同或不存在 | 复用同一 `.part` 继续下一候选名，重试前确认身份未变 | 最终只发布一份到不冲突候选名 | 不变 | 复用同记录，成功发布确认后清理 | 最多 1000 次；耗尽则保留 `.part` 与 `publish_failed` 记录 |
| 重启发现 `doc (2).txt` 已含相同内容（此前 post-publish 目录 fsync 不确定） | 原 `.part` 已被 rename 不在原路径，仅清理孤儿元数据记录，不触碰目标 | **保留 `doc (2).txt`，绝不生成 `doc (3).txt`** | 不变 | `publish_uncertain` 孤儿元数据记录清理 | 重启 `skippedSame` 指向 `doc (2).txt`，`listOutputs` 无重复显示 |
| 并发 cleanup 与 recovery（正反两序） | 互斥锁 + `activeIds` + 身份复核保护，正在恢复/发布的 `.part` 绝不被清理删除 | **同一文件最多 1 个有效公开目标** | 不变 | 记录清理与状态推进有序 | 确定性 latch 测试验证无竞态、无重复目标 |

---

## 三、遗留什么

1. **仍未验证 Android 真机公共 FUSE 行为**：Host 测试运行于 Linux `overlayfs`；vivo Android 16 / OriginOS MediaProvider FUSE 上 `renameat2(RENAME_NOREPLACE)` 与目录 fsync 行为未在设备上实测。若不支持，实现按 fail closed 保留源、`.part`（有身份保护）和 journal，不自动降级为普通 move/link。
2. **设备与模拟器测试继续 NOT RUN**：0 安装、0 ADB、0 真机连接、0 Probe；API 26–29 兼容仅为编译/链接与 API 26 sysroot 强符号静态核验（`fileKey()` 在 Android OpenJDK `UnixFileKey` 中同样提供 `dev/ino` 字符串，若某设备实现不返回该格式则 `readPartFileIdentity` 返回 null → fail closed 不删不发，属于安全退化但需真机确认格式）。
3. **互斥范围为同进程同 canonical journal 路径**：本次并发互斥针对同进程多线程/多 `DownloadMigration` 实例（共享 monitor 与 `activeIds`）实现可靠互斥，未跨 OS 进程加 `flock`。Android 应用主进程内迁移与 TTL 清理均受该互斥保护；若未来引入多进程同时写同一私有 journal，需要额外跨进程文件锁。
4. **fail closed 的安全取舍**：凡身份不可用、身份未持久化成功、journal 损坏或路径校验失败的 `.part` 都会保留在公共目录（隐藏文件）而绝不自动删除，极端情况下可能积累少量隐藏孤儿文件，需后续明确授权的用户态清理手段处理，不能靠放宽归属检查解决。
5. **基线既有 5 个无关 JVM 失败仍在**（`a9f010df` 既有，已比对确认 `new_failures=[]`）；CI 使用 selector 入口（453/453 通过）。

---

## 四、下一步

1. **交 ChatGPT 独立复核**：请直接检查远端分支 `coding/za-b1-atomic-publish-001` 新提交相对 `a9f010dfec9d4f14bc2df56e50f43305a169b00c` 的增量 diff、`FIX_002_REPORT.md`、`logs/failure_scenarios_evidence.json`、`logs/evidence_integrity_check.json`、`logs/test_preservation_proof.json` 与原始测试日志/XML，并独立复跑。
2. **保持禁止事项**：在 ChatGPT 明确复核结论前，不合并 `feat/pet-integration-prep` 或 `main`、不合并任何其他 FIX 分支、不建 PR/tag/release、不装包、不发布、不执行 ADB/真机 Probe、不碰真实 Download。设备 Probe 未授权，B1 A–G 全部关闭（NOT RUN），B1 继续阻断，不自行宣布验收通过。
3. **回滚方式**：
   - 本次修正仅是隔离分支上相对于 `a9f010df` 的一个新提交。回滚只需在隔离分支执行 `git revert <新commit_sha>`（普通提交，禁止 force push）；或在合并层面直接不合并本分支。
   - **回滚绝不执行任何用户数据清理**：不删除公共目录文件、不清空 `.part`、不删除 ledger 或所有权 journal、不卸载 App、不执行 `pm clear`。旧源与已发布目标在回滚后仍原样保留。

> 本报告由编码 AI 提交，仅陈述实测事实，**不自行宣布验收通过**；最终复核判定归 ChatGPT。
