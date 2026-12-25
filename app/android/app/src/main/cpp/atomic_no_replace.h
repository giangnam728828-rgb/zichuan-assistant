#pragma once

#include <cstdint>
#include <string>
#include <sys/stat.h>
#include <sys/types.h>

namespace za::atomic_publish {

// Structured result: err == 0 && stage == "ok" is the only success condition.
// On any failure the original kernel/library errno is preserved in `err`.
// `renamed` is true only after renameat2(RENAME_NOREPLACE) succeeded (e.g. directory fsync failure).
struct PublishResult {
    int err;
    std::string stage;
    bool renamed;
    std::string detail;
};

// Syscall / VFS operation table. Production uses default_ops(); Host tests may pass
// instrumented wrappers to simulate kernel errnos or fsync faults while still calling
// the exact same validation, hashing and state-machine code.
struct Ops {
    int (*open_root)(void);
    int (*openat_ro_dir)(int dirfd, const char* path);
    int (*openat_ro_nofollow)(int dirfd, const char* path);
    int (*close_fd)(int fd);
    int (*fsync_fd)(int fd);
    int (*fstat_fd)(int fd, struct stat* out);
    int (*fstatat_nofollow)(int dirfd, const char* path, struct stat* out);
    long (*rename_noreplace)(int old_dirfd, const char* old_name, int new_dirfd, const char* new_name);
    ssize_t (*pread_fd)(int fd, void* buf, size_t count, off_t offset);
    // FIX-003 extensions (appended so existing copy-and-override Ops callers stay source-compatible):
    int (*openat_excl_creat)(int dirfd, const char* path);        // O_RDWR|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC 0600
    int (*unlinkat)(int dirfd, const char* path, int flags);      // unlinkat (used ONLY inside private quarantine)
    int (*mkdirat)(int dirfd, const char* path, mode_t mode);
    int (*fchmod_fd)(int fd, mode_t mode);
    ssize_t (*write_fd)(int fd, const void* buf, size_t count);
};

const Ops& default_ops();
bool is_valid_basename(const std::string& name);
std::string errno_name(int err);
std::string sha256_fd_hex(int fd, const Ops& ops, int64_t* out_bytes_read, int* out_errno);

PublishResult publish_no_replace(
    const std::string& parent_dir,
    const std::string& source_name,
    const std::string& target_name,
    int64_t expected_size,
    const std::string& expected_sha256,
    const Ops& ops = default_ops()
);

// FIX-003-D: journal-bound identity + post-rename foreign-inode restoration protocol.
// If renameat2(RENAME_NOREPLACE) moved an inode different from the opened & verified source
// fd inode into target_name, we NEVER leave the foreign inode published and NEVER delete or
// overwrite anything. We attempt a single compensating renameat2(RENAME_NOREPLACE) back to the
// vacant original source_name (no plain rename/move, no hard link, no overwrite). If that
// atomic no-replace restoration itself fails, both files are left completely untouched and
// the exact paths/inodes are reported in detail (fail closed, zero deletion).
PublishResult publish_no_replace_bound(
    const std::string& parent_dir,
    const std::string& source_name,
    const std::string& target_name,
    int64_t expected_size,
    const std::string& expected_sha256,
    uint64_t expected_dev,
    uint64_t expected_ino,
    bool verify_expected_inode,
    const Ops& ops = default_ops()
);

struct FdStatInfo {
    int err = 0;          // 0 on success, else positive errno
    mode_t mode = 0;
    uint64_t nlink = 0;
    int64_t size = 0;
    uint64_t dev = 0;
    uint64_t ino = 0;
};

FdStatInfo fstat_fd_info(int fd, const Ops& ops);

struct CreateFdResult {
    int fd = -1;          // >=0 on success; caller owns and must close via ops.close_fd
    int err = 0;          // positive errno on failure
    uint64_t dev = 0;
    uint64_t ino = 0;
};

// O_CREAT|O_EXCL then immediate fstat() on THAT exact returned fd (no path re-stat window).
CreateFdResult create_part_exclusive_fd(
    const std::string& parent_dir,
    const std::string& name,
    const Ops& ops = default_ops()
);

// Safe retirement result codes (distinct from errno):
//   0 = RETIRE_OK: owned inode quarantined, verified against held open fd + size/SHA, unlinked ONLY in quarantine.
//   1 = RETIRE_FAILED_NO_TOUCH: fail closed; nothing unlinked, journal record must be kept.
//   2 = RETIRE_ABSENT_NO_FILE_TOUCHED: part path absent at open (ENOENT); touched zero files, metadata-only prune allowed.
//   3 = RETIRE_FOREIGN_RESTORED_NO_DELETE: foreign inode was claimed by quarantine rename then atomically restored via
//       renameat2(RENAME_NOREPLACE) to original part path; nothing deleted; journal record must be kept.
//   4 = RETIRE_FOREIGN_PRESERVED_IN_QUARANTINE: foreign inode claimed but restore back hit occupied path; foreign inode
//       left UNTOUCHED at quarantine path (never deleted/overwritten); journal record must be kept.
enum RetireStatus : int {
    RETIRE_OK = 0,
    RETIRE_FAILED_NO_TOUCH = 1,
    RETIRE_ABSENT_NO_FILE_TOUCHED = 2,
    RETIRE_FOREIGN_RESTORED_NO_DELETE = 3,
    RETIRE_FOREIGN_PRESERVED_IN_QUARANTINE = 4,
};

struct RetireResult {
    int status = 1;
    int err = 0;
    std::string stage;
    bool quarantined = false;
    bool restored = false;
    std::string detail;
};

// NOTE on POSIX limits: Linux has no inode-conditional unlink syscall; unlinkat() operates on
// whatever dentry occupies a name at syscall instant. This protocol therefore NEVER unlinks the
// public part_name path. It moves the dentry via renameat2(RENAME_NOREPLACE) into a dedicated
// quarantine child directory, verifies the quarantined inode equals the inode of an fd opened
// BEFORE the rename (plus optional size/SHA-256 on the quarantined open fd) and unlinks ONLY that
// freshly-created quarantine entry. If a foreign inode was claimed instead, it is never unlinked:
// it is restored via renameat2(RENAME_NOREPLACE) or preserved untouched at its quarantine path.
RetireResult retire_owned_part_quarantine(
    const std::string& parent_dir,
    const std::string& part_name,
    const std::string& quarantine_dir_name,
    const std::string& quarantine_token,
    uint64_t expected_dev,
    uint64_t expected_ino,
    int64_t expected_size,               // < 0 skips size cross-check
    const std::string& expected_sha256,  // empty skips SHA-256 cross-check
    const Ops& ops = default_ops()
);

}  // namespace za::atomic_publish
