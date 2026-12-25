# ZA-B1-IMPLEMENT-001-FIX-003｜共享 Download 目录文件身份绑定与 TOCTOU 安全修复报告

- **任务编号**：ZA-B1-IMPLEMENT-001-FIX-003（所属总项目 `ZA-MASTER-001`）
- **执行角色**：编码 AI｜**独立复核**：ChatGPT（编码 AI **不自行宣布验收通过**）
- **仓库**：`giangnam728828-rgb/zichuan-assistant`
- **实施分支**：`coding/za-b1-atomic-publish-001`（只在原隔离分支实施，未新建分支）
- **实施基线（父提交）**：`903923d5df138824e7579903c502cf965c6b72a2`（FIX-002 交付提交）
- **新 commit SHA / 本地 HEAD / push 后远端 HEAD**：本报告随新提交入库以避免自引用哈希循环；精确 40 位 SHA、远端 `ls-remote`、GitHub API compare 与一致性核验结果随附于交付回执 JSON 与交付消息。
- **主线基线**：`feat/pet-integration-prep` 保持 `3dc250e2abb0c6b29a8ffed32ac80727773f7411`，`main` 保持 `18774439e3e7fb8132a4f7df41b5918fb47fb9fb`。
- **边界声明**：本次是**生产源码安全修复**（修改了 Kotlin 生产代码与 Native C++ 生产代码及对应测试），非文档/纯测试补丁。未合并主线、未合并任何其他 FIX 分支、未引入 hard-link 降级、未 force push、未建 PR/tag/release、**0 真机连接、0 ADB、0 APK 安装、0 设备 Probe、0 真实 Download 操作**。APK 只构建并在 Host 做静态检查，从未安装。设备 Probe 未授权，B1 A–G 全部关闭（NOT RUN），B1 继续阻断。

---

## 一、做了什么（相对基线 `903923d5` 的生产代码与测试变更）

修改文件共 **6 个**，全部位于任务书 §四允许清单内，未触碰任何其他业务模块，未改 `build.gradle.kts` 或 CMake 构建配置（沿用了既有 `buildHostAtomicPublishLib` 把生产 `atomic_no_replace.cpp` 编译为 Host JNI `.so` 的机制，因此 Host JVM 测试与真机走**完全相同的 C++ 生产代码**）：

| 文件 | 相对 `903923d5` 增/删行 | 性质 |
|---|---|---|
| `app/android/app/src/main/cpp/atomic_no_replace.h` | +94 / -0 | `Ops` 末尾追加新 syscall 接缝（向后兼容既有 `default_ops()` 拷贝覆写）；声明 `publish_no_replace_bound`、`create_part_exclusive_fd`、`retire_owned_part_quarantine`、`fstat_fd_info` 等 |
| `app/android/app/src/main/cpp/atomic_no_replace.cpp` | +588 / -2 | Native 生产实现与 JNI 导出（C++ 函数通过 `Ops` 表调用 `openat`/`fstat`/`pread`/`write`/`fsync`/`renameat2(RENAME_NOREPLACE)`/`unlinkat`） |
| `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/files/AtomicNoReplacePublisher.kt` | +98 / -13 | JNI 方法声明（保留原 `renameNoReplace` 兼容）；`NativeRenameNoReplacePublisher` 增加 `publishBound(..., journalDeviceId, journalInode)` 并向 C++ 传递 journal 身份 |
| `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigration.kt` | +244 / -62 | 移除 `fileKey()` 解析；`OwnedPartRecord` 增加 `partSize`/`partSha256`；`PendingPartJournal.withExclusiveLock`（进程 monitor + 跨进程 `FileLock`）；TTL 与 EEXIST 清理改为 Native 隔离退休；创建改为 fd 绑定 |
| `app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/files/DownloadMigrationTest.kt` | **+545 / -0** | **0 行删除/修改**：38 个既有测试一字未动，新增 11 个测试方法（总计 **49**）与 `recordFix003Evidence` 快照函数 |
| `app/android/app/src/main/cpp/tests/atomic_no_replace_host_test.cpp` | +242 / -5（5 行删改均为 `CaseRecord`/`record_case`/`run_test`/JSON 输出框架行扩展 `evidence` 字段） | 原 20 个 Native Host 测试全部原样保留通过，新增 6 个确定性竞争测试（总计 **26**），含结构化 `evidence` 字段 |

逐文件补丁见 `diffs/manifest.json` 与 `diffs/*.patch`。

---

## 二、FIX-003-A～F 的技术方案与诚实边界

### FIX-003-A：创建文件时的身份绑定（绑定到真实文件描述符）

- 废弃原先 `FileChannel.open(CREATE_NEW)` 后按路径调用 `identityReader(part)` 的取身份方式。
- 新增 Native 原语 `create_part_exclusive_fd`（JNI `openExclusivePartFd`）：在同一个 native 函数内执行
  `openat(dirfd, name, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600)`，**立即对返回的那个 `fd` 执行 `fstat(fd)`**，把该 fd 的 `st_dev`、`st_ino` 作为 `ExclusiveFdHandle(fd, dev, ino)` 交回 Kotlin。`O_RDWR` 使同一 fd 既能 `write` 又能 `pread` 计算哈希。
- 随后数据写入、哈希校验**全部在这同一个打开的 fd 上执行**：
  - 通过 `writeOpenFdFully`（C++ `write` 循环）写入字节；
  - `fsyncOpenFd`（`fsync(fd)`）；
  - `sha256OpenFdHex`（`sha256_fd_hex` 用 `pread` 在该 fd 上读取）校验字节数与 SHA-256 等于 legacy 源；
  - 调 `partJournal.attachIdentity(newId, fdBoundId, written, fdSha)` 把**创建 fd 的 `fstat` 身份**连同 `partSize`、`partSha256` 原子持久化（走既有的严格 temp fsync + `ATOMIC_MOVE` + 目录 fsync）；
  - 再次 `fstatOpenFd` 校验 fd 身份未变，并用 `identityReader`（本身也是打开 fd 后 `fstat`）核对当前路径仍指向同一 inode；只有全部一致才 `updateStatus(READY)`。
- **窗口行为**：若 `afterCreateNewBeforeIdentityHook` 在 `CREATE_NEW` 后、身份保存前把路径换成外来文件 B（原 inode A 被移走），代码持久化到 journal 的身份仍是**打开 fd 上 `fstat` 得到的 A 的 `(st_dev, st_ino)`**，绝不认领 B；随后在 READY 前的路径身份一致性检查失败，停止发布（publisher 调用 0 次），记录保持非 READY（`reserved`），B 原地不动、A 也不被任务删除。身份不可用（含旧测试注入 `identityReader = { null }`）或 journal 更新失败同样立即停止，不删除任何身份不明文件。

### FIX-003-B：TTL 清理的身份竞争（不再“先查路径再删路径”）

**关键内核事实（不编造原子性）**：Linux/POSIX **不存在按 inode 条件删除的 `unlink` 系统调用**——`unlink`/`unlinkat`/`File.delete`/`Files.delete` 在 syscall 执行时删除的是该**路径名当前指向的目录项**，任何用户态“先 `fstatat` 再 `unlink`”之间都存在窗口。

因此本次修复采取保守协议：
1. **彻底取消对公共 `.part` 路径名的 `unlink`**：`cleanupStalePartFiles` 中没有任何 `File.delete()`/`Files.delete()`（去注释后的代码级静态审计已确认，见 `source_protocol_static_audit.json`）。
2. **Native 隔离退休协议 `retire_owned_part_quarantine`**（JNI `retireOwnedPartQuarantine`）：
   - 用 `O_NOFOLLOW` 打开 `.part` 得到 `srcfd` 并**全程保持打开**（内核持续钉住原 inode A 的文件描述符，即使路径被删/移走，`fstat(srcfd)` 仍报告 A 的 inode），先核对 `fstat(srcfd)` 的 `(st_dev, st_ino)` 与 journal 完全相等；随后**在打开 fd 上用 `pread` 核对 `partSize` 与 `partSha256`**（防 inode 数值碰撞），任一不符即返回 `RETIRE_FAILED_NO_TOUCH`，**零移动、零删除**。
   - 在 `dirfd` 下准备子目录 `.zichuan-retire-quarantine`（`mkdirat(0700)` + `openat(O_DIRECTORY|O_NOFOLLOW)` 拒绝 symlink/非目录，best-effort `fchmod`），生成**本次全新随机 token 的隔离文件名 `.q-<token>`** 并预检不存在。
   - 调 `ops.rename_noreplace(dirfd, part_name, qdirfd, qentry)` 做**原子 no-replace 认领移动**（绝不覆盖隔离区已有文件）。若源路径此时已不存在（`ENOENT`）返回 `RETIRE_ABSENT_NO_FILE_TOUCHED`，调用方仅在确认路径仍不存在时做**纯元数据清理**（不碰文件）。
   - 认领移动完成后，**用隔离前一直保持打开的 `srcfd` 的 `fstat` 身份**与隔离项 `fstatat` 结果对比：
     - **不匹配（外来 inode B 被认领进了隔离区）**：**绝不删除 B**。立即用一次补偿性的 `ops.rename_noreplace(qdirfd, qentry, dirfd, part_name)`（仍是 `renameat2(RENAME_NOREPLACE)`，**绝不覆盖、普通 rename 不用、硬链接不用、删除不用**）把 B 移回原来的 `.part` 路径并复核 B 的 inode/原路径非覆盖：
       - 恢复成功 → 返回 `RETIRE_FOREIGN_RESTORED_NO_DELETE`，B 回到原路径且字节/SHA/mtime/inode 完全不变；任务不动 journal 所有权记录、不清理任何文件。
       - 恢复时原路径已被第三者 C 再次占用（`EEXIST`）→ **绝不覆盖或删除任何一方**，把外来 B **原封不动保留在隔离区路径**（`fsync(qdirfd)`），返回 `RETIRE_FOREIGN_PRESERVED_IN_QUARANTINE`（status 4），在 `detail` 中给出精确保留位置，journal 记录保留、任务失败关闭。宁可保留现场，也不做危险清理。
     - **匹配（确为本任务拥有的 inode A）**：再次 `openat(O_NOFOLLOW)` 打开隔离项并 `fstat` 核对 inode，且在隔离 fd 上用 `pread` 核对 `size`/`sha256` 与记录一致后，**只对隔离区内的这个隔离项执行 `ops.unlinkat(qdirfd, qentry, 0)`**。隔离项名是刚生成的随机 token 且经 `RENAME_NOREPLACE` 保证未预占，因此只有本次认领移动能把它放到该位置。完成后用 `AT_REMOVEDIR` 仅清理空隔离目录（非空时内核返回 `ENOTEMPTY` 拒绝，绝不强删）。最后 `partJournal.remove(record.id)`。
   - **隔离后公共路径再次落盘的新文件免疫**：因为退休流程**从不按公共路径名 `part_name` 执行 `unlink`**，即使外部程序在我们隔离认领刚完成的瞬间往公共 `.part` 原路径又放了一个新文件 C，我们也绝不会删掉 C（Host C++ 测试 `FIX003_B_retire_ok_never_unlinks_file_created_at_public_path_after_claim` 在 `rename_noreplace` 包装器里、原子移动成功后立刻在公共 `.part` 路径创建 C，实测 C 的 inode/mtime/bytes 完全未变，而 A 被正常清理）。
   - 同步清理/恢复仍受进程互斥锁、`activeIds` 与跨进程 `FileLock` 协调，但如 FIX-003-F 所述，**绝不拿这些锁当成阻挡外部进程换路径的安全证明**。
   - 确定性负例覆盖（详见测试与证据）：通过 `cleanupBeforeDeleteHook` 在最终 FS 操作前替换为**不同内容**文件、替换为**同 SHA 同 mtime 不同 inode** 文件、替换为**符号链接**（外部 victim 文件与 symlink 本身均未被跟随/删除），以及通过 C++ `Ops` 在 `rename` syscall 包装器内部换路径。全部通过，替换文件字节/SHA/mtime/inode 均原样保留。

### FIX-003-C：EEXIST 同内容清理竞争

- `migrateOne` 的 EEXIST 收敛分支（仍严格限定 `errno == 17 && stage == "renameat2_noreplace" && !renamed`）确认竞争目标内容与源一致后，**目标 SHA 相同绝不直接构成删除 `.part` 的权限**：删除授权只来自 journal 所有权记录和 Native 隔离退休协议对 `.part` fd 身份与 `partSha256` 内容的核验。
- 在调用 Native 退休前支持确定性测试接缝 `beforeEexistCleanupHook`（模拟“EEXIST 目标确认后、清理自有 `.part` 前替换路径”）。替换发生后退休失败（`status != 0`）时：**保留 `.part` 与 journal 原状态、移除记录不做、绝不返回 `skippedSame`**，而是记 ledger `failed`（`eexist_part_retire_refused_...`）并返回 `MigrateOutcome.FAILED`。
- 只有在 Native 确认自有 inode 已在隔离区核验并 unlink（`status == 0`）后，才移除 journal 记录、写 ledger `skippedSame` 并返回 `SAME`（保留 FIX-002 的正向收敛测试 `eexistCompetitor...` 通过）。

### FIX-003-D：Native rename 的源路径竞争（重新设计 + 如实说明内核限制）

重点审视了 `atomic_no_replace.cpp` 的 `publish_no_replace`（现在主实现为 `publish_no_replace_bound`）：

1. **内核/系统调用限制（如实陈述，绝不虚构）**：Linux 的 `renameat2`（含 `RENAME_NOREPLACE`）按**目录项名称**操作；内核没有 `rename_fd(fd, newdirfd, newname)` 这类把打开 fd 的 inode 原子改名到目标路径的系统调用（`linkat(AT_FDCWD...)`/硬链接已被任务明确禁止作为绕过手段）。因此，在公共可被外部写入的目录中，**无法从纯 syscall 组合上绝对禁止内核 rename 把 syscall 瞬间占据源名的外来 inode 移动走**。
2. **我们实现的可验证系统调用级防线与补偿协议**：
   - 打开源用 `openat(dirfd, source_name, O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC)`，`fstat(srcfd)` 绑定到 fd 身份；与目录项 `fstatat(AT_SYMLINK_NOFOLLOW)` 一致后，再核对 **`fstat(srcfd)` 的 `(dev, ino)` 等于调用方传入的 journal 身份 `expected_dev/expected_ino`**（生产 `NativeRenameNoReplacePublisher.publishBound` 从 `migrateOne` 直接传 journal 的 `deviceId`/`inode`，不再在调用前临时读路径 inode 当期望值）；随后 `fsync(srcfd)` 并在该 fd 上用 `pread` 核对 size/SHA-256。
   - 调用 `renameat2(RENAME_NOREPLACE)` 前做一次 `fstatat` 复核（明确仅作为缩小窗口的辅助，**不宣称它提供原子保证**；若已不符直接返回 `pre_rename_source_entry_mismatch`，`renamed=false`）。
   - **rename 之后的目标身份核对与外来文件补偿恢复**：`renameat2` 返回成功后，立即 `fstatat(target)` 并 `openat` 目标 fd，若发现 `target` 的 `(st_dev, st_ino)` **不等于我们打开的 `srcfd` 的 inode**（即换路径的外来 inode B 被移动到了公开目标）：
     - 立即执行**一次**补偿性 `ops.rename_noreplace(dirfd, target_name, dirfd, source_name)`（`renameat2(RENAME_NOREPLACE)` 回到原本空出的源路径名——不是普通 `rename`、不是 `Files.move`、不是覆盖、不是硬链接、不是删除）。
     - 恢复成功且复核确认 `source_name` 处确为 B 的原 inode、且 `target_name` 已不存在（`ENOENT`）→ 返回失败结果 `err=EIO, stage="verify_target_identity_foreign_restored", renamed=true`。最终文件系统状态：公开目标名干净无外来文件，外来文件 B 完整回到原源路径（字节/SHA/mtime/inode 不变），原文件 A 仍在其被测试夹具/对手移动的位置完整保留（原打开 fd `srcfd` 也始终钉住 A 未丢）。
     - 若恢复因原路径被第三次竞争写入 C（`EEXIST`）而失败 → **绝不覆盖 C、绝不删除 B、绝不动 A**，返回 `err=EIO, stage="verify_target_identity_foreign_preserved_no_delete", renamed=true`，B 原样留在 `target` 路径、`detail` 记录全部身份与错误码。Kotlin 侧因 `renamed=true` 会把 journal 状态置为 `PUBLISH_UNCERTAIN`——该状态在清理和恢复中均被严格跳过（永不移动/删除/认领该路径），现场和证据完整保留供审计。
   - 非 EEXIST 或 `stage != "renameat2_noreplace"` 的失败 errno 原样透传；只有严格合法 EEXIST 才进入重试分支，而上述恢复/保留失败返回的是 `EIO`（`5`），绝不会触发 EEXIST 重试把外来文件再推一次。
3. **必须新增的 Host Native 确定性竞争测试（已通过，见证据）**：使用 `Ops`/`HookScope` 在第一次 `rename_noreplace` 包装器内部（所有预检之后、真实 syscall 之前）替换 source 目录项，继续执行真实 C++ 状态机并调用真实 `renameat2`：
   - `FIX003_D_rename_window_swap_foreign_restored_no_replace_not_published`：断言外来 B 最终未留在 `target.txt`、B 以原 inode/原字节/原 SHA 回到原 `.part` 路径、原 A 在 `A_saved_by_adversary` 字节与 inode 不变、目录恰好 2 个条目无多余产物。
   - `FIX003_D_rename_swap_restore_blocked_never_overwrites_or_deletes_any_file`：在恢复前再注入第三者文件 C 占据源路径，断言恢复 `RENAME_NOREPLACE` 以 `EEXIST` 拒绝覆盖，B/C/A 三个文件的字节、SHA 和 inode 全部原样保留、零删除零覆盖。
   - **限制再声明**：在单次源路径替换的窗口下，外部文件 B 会被内核 syscall 短暂移动到 target 名称后由我们的 no-replace 补偿原子恢复原位；在极端连续两次目录项竞争（原路径被 C 再次抢占）下，B 会原封不动保留在 target 路径（`PUBLISH_UNCERTAIN` 隔离保护，绝不被清理/覆盖/删除）。这是 POSIX 无 fd-rename 原语条件下的**保守零数据损失协议**，而不是编造“rename 天然等于 fd”。

### FIX-003-E：`fileKey` 与 inode 复用风险

1. **API 契约 vs AOSP 实现细节 vs 我们的实现（严格区分）**：
   - **API 契约**：`java.nio.file.attribute.BasicFileAttributes.fileKey()` 只承诺返回“一个在当前文件系统提供者内唯一标识该文件的对象”，其 `equals/hashCode` 语义供对象比较用；**其字符串 `toString()` 格式不属于公开 API 契约**。
   - **AOSP / libcore 实现细节**：Android 的 NIO 由 libcore 提供，`UnixFileKey` 内部保存 dev/ino，字符串表示是实现细节，不同 Android 版本格式可能不同，不应用于跨进程持久化凭据解析。
   - **Host 验证与 Android/FUSE 实测区分**：Host Linux 上实测旧版 `fileKey().toString()` 与 native `fstat` 结果（证据见测试断言 `readPartFileIdentityUsesNativeFstatDecimalDevInoNotFileKeyString`：新 `readPartFileIdentity` 返回十进制字符串且与 Linux `unix:dev`/`unix:ino` 精确相等）。Android FUSE 上 `st_dev`/`st_ino` 由 MediaProvider FUSE 上报，未做真机实测（列入待验证项）。
   - **本次生产改动**：`readPartFileIdentity` **完全删除**了 `BasicFileAttributes.fileKey().toString()` 正则解析，改为 native 打开 `O_NOFOLLOW` fd 后 `fstat` 返回真实 `st_dev`/`st_ino`（十进制字符串 `deviceId`/`inode`）。原生库加载失败或 `fstat` 失败一律返回 `null`（fail closed，绝不回退 `fileKey()`）。代码审计确认 `DownloadMigration.kt` 可执行代码中 `fileKey(` 与 `BasicFileAttributes` 出现次数均为 **0**。
2. **inode 复用与身份碰撞风险**：`(st_dev, st_ino)` 在文件被删除后可能被文件系统分配给新文件。即使 fd `fstat` 可靠，单凭数值 dev/ino 也无法排除“号码复用”。为此：
   - `OwnedPartRecord` 新增持久化的 `partSize` 与 `partSha256`（在我们自己的创建 fd 上写入并 `fsync` 后通过 `pread` 哈希得到）。**明确不把它们单独当所有权证明**，而是叠加在 `(dev, ino)` 之上的内容密码学绑定。
   - 退休协议在**任何移动前**先在打开的 `srcfd` 上核对 size/SHA，并在**隔离区 unlink 前**再次在隔离项打开 fd 上核对 size/SHA。
   - **身份碰撞负例（已通过）**：
     - Kotlin Case A：注入 `identityReader` 对替换文件谎报原记录的 `deviceId/inode` → Native `fstat` 真实 inode 不符，拒绝清理，替换文件不动。
     - Kotlin Case B：直接把 journal JSON 里的 `deviceId`/`inode` 篡改为替换文件的真实 dev/ino（制造“数值完全相同”的碰撞），仅 `partSha256`/`partSize` 仍是原内容 → Native 内容绑定核验拒绝，**零移动零删除**。
     - Native Host `FIX003_E_same_dev_ino_collision_different_content_refused_zero_move`：对同一 inode **原地覆写不同内容**（真实现 `st_dev/st_ino` 100% 相同），退休返回 `RETIRE_FAILED_NO_TOUCH`（`retire_open_sha_collision_refused`），原路径文件字节/inode/mtime 完全未动。

### FIX-003-F：并发锁适用范围

- **应用多进程审计结果（源码核实）**：源 `AndroidManifest.xml` 中唯一的非默认 `android:process` 是第 220 行的 `:input_probe`，承载 `BackgroundProbeActivity`（受 `android.permission.INJECT_EVENTS` 保护的纯 UI 惰性 Activity，源码只处理窗口/触控事件，不引用 `DownloadMigration`、`FilesPlugin`、Download 或 ledger）。`DownloadMigration` 仅由主进程 `FilesPlugin.listOutputs()` 中的后台守护线程 `dsh-files-migrate` 调用 `runBatch()`（外层有 `AtomicBoolean migrating` CAS 限流），以及调用 `listOutputs` 读取列表。
- **本次实现的协调机制**：`PendingPartJournal.withExclusiveLock` 同时持有
  1. 按 journal `canonicalPath` 共享的进程内 `synchronized(lockMonitor())`（跨实例、跨线程）；
  2. journal 私有目录下的 `.downloads.json.lock` 文件上的 Java NIO `FileChannel.lock()`（Linux 底层为 `fcntl` POSIX 记录锁，可协调**同一 UID 下多个进程**对本应用私有 journal 的访问；释放经 `try/finally` 保证）。
  外层进程内 monitor 串行化同进程线程，避免了同进程内 `OverlappingFileLockException` 问题。`cleanupStalePartFiles` 与 `migrateOne` 的关键段统一使用该排他锁。多实例 6 线程并发测试 `concurrentCleanupRecoveryAndPublishMultipleInstancesKeepAllDataSafe` 已验证数据安全。
- **明确不做夸大的声明**：进程内 `synchronized` 与跨进程 `FileLock` **都不能阻止文件管理器、其他应用、MTP/USB 主机或未参与本锁协议的进程替换公共 Download 目录里的条目**。本次防御外部换路径靠的是上面的 fd 绑定身份、隔离 no-replace 认领、绝不按公共路径 `unlink` 以及 `partSha256` 内容绑定，而不是锁。跨进程锁仅用于协调本应用自身可能存在的多进程访问（本次源码审计未发现其他进程访问该 journal）。

---

## 三、结果如何（全部真实执行，原始证据在 `docs/za-b1-implement-001-fix-003/`）

### 3.1 验收测试、构建与静态检查汇总

| 验收项 | 命令 / 范围 | 退出码 | 实测结果 | 归档文件（均位于 `logs/`） |
|---|---|---|---|---|
| Native Host C++ 全量测试 | `cd app/android/app/src/main/cpp && g++ -std=c++17 -O2 -Wall -Wextra -Werror -I$JAVA_HOME/include -I$JAVA_HOME/include/linux atomic_no_replace.cpp tests/atomic_no_replace_host_test.cpp -pthread` 后运行 | build `0` / run `0` | **26 / 26 通过**（原 20 + 新 6 FIX003 竞争测试），全部含结构化 `evidence` | `native_host_build_and_run.log`、`native_host_summary.json` |
| `DownloadMigrationTest` | `:app:cleanTestArm64DebugUnitTest :app:testArm64DebugUnitTest --tests 'io.github.ccch1mneyyy.dsh_app.files.DownloadMigrationTest'` | `0` | **49 / 49 通过**（38 既有 + 11 新增），skipped 0 | `download_migration_test.log`、`download_migration_test_summary.json`、`TEST-...DownloadMigrationTest.xml`、`xml/download_migration_test_xml.zip` |
| `files.*` 套件 | `--tests 'io.github.ccch1mneyyy.dsh_app.files.*'` | `0` | **83 / 83 通过**（34 其他 + 49 DownloadMigrationTest） | `files_suite.log`、`files_suite_summary.json`、`xml/files_suite_xml.zip` |
| **CI 原样 JVM selector** | CI 完全一致的 5 个 `--tests` 通配参数 | `0` | **453 / 453 通过**（47 个测试类 XML），skipped 0 | `ci_jvm_selector_suite.log`、`ci_jvm_selector_suite_summary.json`、`xml/ci_jvm_selector_suite_xml.zip` |
| 未过滤全量 JVM（额外对照） | 无过滤 `:app:testArm64DebugUnitTest` | `1`（基线既有红项） | **2,658** 例（基线 `903923d5` 的 2,647 + 11 新增），失败 **5** 与基线 `903923d5` **完全一致**，`new_failures=[]`、baseline 修复数 0，skipped 8 | `full_jvm_unfiltered_suite.log`、`full_jvm_unfiltered_suite_summary.json`、`full_jvm_vs_baseline_comparison.json`、`xml/full_jvm_unfiltered_suite_xml.zip` |
| 双 ABI Kotlin + androidTest 编译 | `:app:compileArm64DebugKotlin :app:compileX64DebugKotlin :app:compileArm64DebugAndroidTestKotlin :app:compileX64DebugAndroidTestKotlin` | `0` | `BUILD SUCCESSFUL`，4 个编译任务全成功 | `kotlin_and_androidtest_compile.log` |
| 独立 NDK CMake 双 ABI（android-26, `c++_static`） | `cmake -S app/android/app/src/main/cpp -B ... -DANDROID_ABI=arm64-v8a/x86_64 -DANDROID_PLATFORM=android-26 -DANDROID_STL=c++_static` | configure `0` / build `0` / standalone check `0`（两 ABI） | ELF64 AArch64 与 X86-64 `.so` 正常产出 | `cmake_ndk_arm64_standalone.log`、`cmake_ndk_x64_standalone.log` |
| arm64 / x86_64 Debug APK **只构建** | `:app:assembleArm64Debug :app:assembleX64Debug` | `0` | `BUILD SUCCESSFUL in 1m 26s`；**从未安装** | `assemble_dual_abi_debug.log`、`meta/assemble_dual_abi_exit_code.txt` |
| APK / `.so` 静态核验 | `aapt dump badging`、包内 `.so` 抽取、`llvm-readelf`、API 26 sysroot 强符号核验、10 个 JNI 符号导出核验 | — | `all_native_checks_pass=true`、`all_apk_checks_pass=true`（详见下） | `apk_and_native_verification.json`、`apk_verification_run.log` |
| `clang++ --analyze` / `clang-tidy` | 与上轮一致参数 + JDK include | analyze `0` / tidy `0` | 0 告警 | `clang_static_analyze.log`、`clang_tidy.log`、`meta/clang_checks_exit_codes.txt` |
| `git diff --check` | 工作区 diff 空白检查 | `0`（修复测试文件末尾空行后重跑归档，提交前另跑 `--cached`） | 无空白错误 | `git_diff_check.log`、`meta/git_diff_check_exit_code.txt` |
| CI Flutter analyze 原入口 | `cd app && flutter analyze --no-fatal-infos lib/ui/engine lib/state/app_info.dart` | `0` | 8 条既有 info（`pubspec.lock` 已还原至 HEAD） | `flutter_analyze_ci_engine.log` |
| 统一退出码汇总 | 汇总全部退出码 | — | `exit_codes_summary.json`（注明全量 JVM `1` 仅因 5 个基线既有失败） | `exit_codes_summary.json` |
| 测试与证据保留/完整性 | 见 §3.3 / §3.4 | `0` | 全部通过 | `test_preservation_proof.json`、`evidence_integrity_check.json`、`source_protocol_static_audit.json` |

### 3.2 APK 与 `.so` 静态核验（APK 只构建不安装；`.so` 因 C++ 生产代码按 FIX-003 要求修改，哈希较 FIX-002 合理变化）

- **arm64-v8a stripped `.so`**：大小 `940,192` B，SHA-256 `1ec7c5c4ce7c49f65b9984930e4801d43956d7bf2c5152998305d9e983d66b07`；AArch64 ELF64，**全部 10 个 JNI 方法符号均导出**（`renameNoReplace` 旧入口兼容保留 + `renameNoReplaceBound` + 7 个 fd 原语 + `retireOwnedPartQuarantine`），无 Bionic `renameat2` 未定义引用（走 raw syscall `SYS_renameat2`），API 26 sysroot 强未定义符号缺失 `[]`。
- **x86_64 stripped `.so`**：大小 `927,056` B，SHA-256 `cbdb1d445a21d8ee851a7cad0b8ab3c97b9d5047a8e0bbe4c60e8788be16542d`；X86-64 ELF64，10 个 JNI 符号全部导出，API 26 强符号缺失 `[]`。
- **arm64 Debug APK**（`app/build/app/outputs/apk/arm64/debug/app-arm64-debug.apk`）：大小 `193,517,743` B，SHA-256 `bc2a7c7827ca0c1cc2663e28d019804b9b1585dc18135bc14c63922b6c27fdfa`；`sdkVersion:'26'`，`native-code` 匹配，仅含目标 ABI 的 `libza_atomic_publish.so`（不含 host 测试库），包内抽取的 `.so` 通过全部静态检查。**从未安装**。
- **x86_64 Debug APK**（`app/build/app/outputs/apk/x64/debug/app-x64-debug.apk`）：大小 `192,480,286` B，SHA-256 `135b6aa768772ad99b656e1e57cd211b408caff88aff58312d9b9d580829c77c`；`sdkVersion:'26'`，包内 `.so` 检查全过。**从未安装**。

### 3.3 测试保留证明（`logs/test_preservation_proof.json`）

- `DownloadMigrationTest` 当前 **49** 个测试；基线 `903923d5` 的 **38** 个测试名**删除数为 0**，相对原始基线 `3dc250e` 的 29 个原始测试名**删除数也为 0**。
- 测试文件相对 `903923d5` 的 diff 为 **+545 行 / -0 行删除**（即整个 diff 没有任何一行以 `-` 开头的删除），断言被删除或修改行数为 **0**。
- Native Host 原有 **20** 个测试用例 ID 在 26 个通过项中全部保留并通过（脚本核验 `native_host_prior_20_all_present=true`）。

### 3.4 文件安全场景证据与离线完整性校验（`evidence_integrity_check.json`）

- **11 份 Kotlin/JVM 场景证据**：`logs/fix003_failure_scenarios_evidence.json`（原始单场景 JSON 亦归档在 `logs/kotlin_scenarios_raw/`），每份均包含：旧源（字节 Base64、SHA-256、size、mtime、`deviceId`、`inode`）、所有 `.part` 快照、目标目录全部文件条目的完整快照 `allEntriesInOutSnapshot`、journal 解析记录（含 `partSize`/`partSha256`）与 `rawJson` 原文、ledger 条目和场景参数 `extra`。
- **6 份 Native Host 竞争场景证据**：随 `native_host_summary.json` 的 `cases[].evidence` 输出结构化 JSON 字符串（含原 inode、替换 inode、SHA-256、`nlink` 观察、原路径/目标路径存在性结果），并由校验脚本解析为 JSON 对象逐一验证。
- `evidence_integrity_check.json`：**11/11 Kotlin 场景与 6/6 Native Host 场景全部通过，`all_passed=true`**；逐项核对 Base64 解码后重算 SHA/长度、十进制 dev/ino 格式、mtime、journal `rawJson` 与记录数一致性，以及关键场景不变量（例如 EEXIST 替换场景必须 `failed=1, skippedSame=0` 且 journal 未认领替换 inode、CREATE_NEW 窗口场景 journal 记 A 的 inode 而非 B、碰撞 Case B 记录 SHA 与替换文件不同但文件仍存在等）。

---

## 四、按任务书 §六要求的六级证据分类声明

### 1. 已由源码证明（可读代码直接核查）
- 生产 `DownloadMigration.kt` 可执行代码中：`cleanupStalePartFiles` 与 EEXIST 分支**不含 `Files.delete` / `unlink` / `.delete()`**；对公共 `.part` 或用户目标/源文件**不含 `Files.move`/`renameTo`**（生产代码中仅有的 4 处 `Files.move`/`renameTo` 全部在私有目录的 ledger/journal JSON 临时元数据原子替换器中，未改动）；`createLink`/硬链接为 0；`fileKey(`/`BasicFileAttributes` 为 0（审计结果见 `source_protocol_static_audit.json`）。
- `NativeRenameNoReplacePublisher` 默认仍为 `migrateOne` 的默认 `publisher` 字段类型（既有源码守卫测试与反射测试 49/49 通过证明）。
- `PendingPartJournal.persist` 严格 temp fsync + `ATOMIC_MOVE`（无普通 `REPLACE_EXISTING` 静默回退）+ 目录 fsync 上抛异常的逻辑保持不变。

### 2. 已由 Host/JVM 测试证明（Linux Host ext4/overlayfs 环境 + 真实 JNI `renameat2`/`fstat`/`unlinkat`）
- 38 个 FIX-002 测试与 11 个新增 FIX-003 Kotlin 测试全部通过；Native Host 26 个测试（20 原 + 6 新）全部通过。
- `Ops` 层在真实 `renameat2` syscall 包装器内部换源目录项后：单次替换能被检测并经 `renameat2(RENAME_NOREPLACE)` 恢复原路径，外来文件最终未留在 target、原文件与替换文件字节/SHA/mtime/inode 完整；二次替换阻断恢复时三份文件零覆盖零删除全部保留。
- Native 隔离退休协议在正常无干扰时能清理过期 owned `.part`（既有断言 `!staleOwned.exists()` 满足），在路径竞争或新文件后落公共路径时绝不误删公共路径上的文件，在 dev/ino 数值碰撞且内容不同时拒绝删除。

### 3. 已由构建验证
- 双 ABI（arm64、x64）Kotlin 主源码与 `androidTest` 编译全部成功。
- 独立 NDK CMake 在 `android-26` 下对两个 ABI 构建成功。
- 双 ABI Debug APK 构建成功（未安装），包内 `.so` 与独立 stripped `.so` 均满足 10 个 JNI 导出、minSdk 26、无 Bionic `renameat2` 依赖、API 26 强符号零缺失。
- `clang++ --analyze`、`clang-tidy`、`git diff --check`、CI `flutter analyze` 入口全部退出码 0。

### 4. 未运行（明确 NOT RUN）
- Instrumented（`androidTest`）测试设备执行：仅完成 Kotlin 编译验证，**0 设备安装、0 设备运行**。
- Debug APK 安装、真机连接、ADB、设备 Probe、对真实 `/sdcard/Download/知川助手` 或任何用户 Download 目录的操作：**全部 0 次，未运行**。

### 5. 需要真机/FUSE 后续验证（未在本次授权范围内验证）
- Android `/sdcard/Download` MediaProvider FUSE 上 `renameat2(RENAME_NOREPLACE)` 的支持与行为（若返回 `ENOSYS`/`EOPNOTSUPP`/`EINVAL` 当前 fail closed 保留文件）、FUSE 上 `renameat2` 后 inode 可见性与目录 `fsync` 语义。
- FUSE 对隔离子目录 `fchmod(0700)` 模式位的处理（FUSE 上模式位可能由 MediaProvider 合成而非真实 Linux DAC 0700 强制隔离，见下节残余风险）。
- Android 各版本 FUSE 上报的 `st_dev`/`st_ino` 数值稳定性、文件删除后 FUSE 是否如实返回 `st_nlink=0`、私有内部存储目录（`/data/data/<pkg>/files`）上 `FileChannel.lock()` 的多进程语义。设备 Probe 未授权，B1 A–G 全部关闭，B1 继续阻断。

### 6. 受操作系统或文件系统限制、当前无法证明的能力（如实报告，不做虚假保证）
- **无法提供“按 inode 条件原子 unlink”或“按 fd 原子 rename”**：Linux 内核没有这两个系统调用（不使用 `CAP_DAC_READ_SEARCH` 的 `name_to_handle_at`/`open_by_handle_at` 且其本身也不提供按 handle unlink；硬链接已被约束禁止）。因此：
  1. 退休协议通过“绝不 unlink 公共路径名 + 随机隔离名 `RENAME_NOREPLACE` 认领 + 隔离项 inode/size/SHA 复核后仅在隔离区 unlink”消除了**公共 `.part` 路径上的误删**；但如果一个具备对隔离目录写权限的本地对手在极短窗口内猜中/监视随机隔离名并在隔离区内部换入诱饵文件（在 `0700` 私有 DAC 目录下其他非 root UID 被内核权限拒绝，但外部 FUSE 上 `0700` 不一定强制），隔离区内部的最后 unlink 窗口在理论上不能靠纯 POSIX 彻底归零。我们不宣称消除了内核级的最后窗口，只消除了公共路径按名删除和跨路径误删。
  2. Native rename 在单次源路径竞争下，外来 inode 可能被内核 `renameat2` 瞬间移入 target 名称，然后由补偿 `renameat2(RENAME_NOREPLACE)` 原子恢复原位（最终状态目标为空、外来文件回到原源路径）。**这是补偿性恢复保证最终状态安全，不是“rename 在 syscall 内锁定 inode”的原子证明**。
  3. 若竞争者在补偿恢复前**再次**把原路径占上第三者文件 C（连续两次竞争），恢复因 `RENAME_NOREPLACE` 拒绝覆盖而中止：此时外来 B 会被**原样保留在 target 路径**（绝不删除/覆盖 B 或 C），journal 记录被置为 `PUBLISH_UNCERTAIN` 永久 fail closed（不被后续清理或恢复触碰），并在 `detail` 与账本错误中明确暴露。我们选择保留可见现场而不是执行任何违规清理；任务完成判定第 2 条要求“没有未处理的窗口”，我们的回答是：该窗口已被显式处理（零覆盖、零删除、状态不确定隔离与完整证据），但其在极端双竞争下的**保留位置 residual** 属于上述内核原语限制的一部分，必须交 ChatGPT 明确判断是否可接受进入下一阶段。
- 无法防御 root/内核态攻击者或具有相同 UID 且绕过文件权限的非协作恶意进程修改 `/data` 内部 journal 或锁文件的攻击；此类威胁模型超出普通 Android 沙箱隔离范围。

---

## 五、遗留问题与下一步、回滚方式

1. **待 ChatGPT 独立复核裁决**：请重点审查 Native rename 在“恢复被第二次竞争阻断”时把外来文件保留在 target 路径（`PUBLISH_UNCERTAIN`）的处理是否符合你的安全判定阈值，以及外部 FUSE 上 `0700` 隔离目录限制的接受度。编码 AI 不自行宣布验收通过。
2. **设备 Probe 未授权**：不装包、不 ADB、不连真机、不碰真实 Download；B1 A–G 全部关闭，B1 继续阻断。
3. **回滚方式**：在 `coding/za-b1-atomic-publish-001` 上执行普通 `git revert <本次新commit SHA>`（禁止 force push），或在合并层面直接不合并本分支。**回滚绝不执行任何用户数据清理**：不删除公共 `.part`、不清空隔离目录、不删 journal/ledger、不卸载应用、不 `pm clear`。
