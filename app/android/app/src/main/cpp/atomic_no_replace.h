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

}  // namespace za::atomic_publish
