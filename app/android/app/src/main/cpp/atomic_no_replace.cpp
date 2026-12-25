#include "atomic_no_replace.h"

#include <jni.h>

#include <array>
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <limits.h>
#include <sstream>
#include <vector>
#include <unistd.h>
#include <sys/syscall.h>

#ifndef RENAME_NOREPLACE
#define RENAME_NOREPLACE (1 << 0)
#endif

namespace za::atomic_publish {
namespace {

int real_open_root(void) {
    return open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
}

int real_openat_ro_dir(int dirfd, const char* path) {
    return openat(dirfd, path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
}

int real_openat_ro_nofollow(int dirfd, const char* path) {
    // O_NONBLOCK prevents blocking if a non-regular node is swapped in; S_ISREG check rejects it.
    return openat(dirfd, path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
}

int real_close_fd(int fd) { return close(fd); }

int real_fsync_fd(int fd) { return fsync(fd); }

int real_fstat_fd(int fd, struct stat* out) { return fstat(fd, out); }

int real_fstatat_nofollow(int dirfd, const char* path, struct stat* out) {
    return fstatat(dirfd, path, out, AT_SYMLINK_NOFOLLOW);
}

long real_rename_noreplace(int old_dirfd, const char* old_name, int new_dirfd, const char* new_name) {
#ifdef SYS_renameat2
    // Direct kernel syscall via SYS_renameat2 from NDK <sys/syscall.h>: no static dependency on
    // Bionic's API-30 renameat2() symbol, so loading on API 26-29 never fails to resolve it.
    return syscall(SYS_renameat2, old_dirfd, old_name, new_dirfd, new_name, RENAME_NOREPLACE);
#else
    errno = ENOSYS;
    return -1;
#endif
}

ssize_t real_pread_fd(int fd, void* buf, size_t count, off_t offset) {
    return pread(fd, buf, count, offset);
}

int real_openat_excl_creat(int dirfd, const char* path) {
    // O_RDWR (not O_WRONLY) so the SAME open fd supports both write() and pread() fd-bound SHA-256 verification.
    return openat(dirfd, path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
}

int real_unlinkat(int dirfd, const char* path, int flags) {
    return unlinkat(dirfd, path, flags);
}

int real_mkdirat(int dirfd, const char* path, mode_t mode) {
    return mkdirat(dirfd, path, mode);
}

int real_fchmod_fd(int fd, mode_t mode) {
    return fchmod(fd, mode);
}

ssize_t real_write_fd(int fd, const void* buf, size_t count) {
    return write(fd, buf, count);
}

struct FdGuard {
    int fd;
    const Ops& ops;

    FdGuard(int f, const Ops& o) : fd(f), ops(o) {}
    ~FdGuard() {
        if (fd >= 0) ops.close_fd(fd);
    }
    FdGuard(const FdGuard&) = delete;
    FdGuard& operator=(const FdGuard&) = delete;
};

// Self-contained SHA-256 (FIPS 180-4) to avoid any OpenSSL/BoringSSL link or version dependency.
struct Sha256 {
    uint32_t state[8] = {
        0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
        0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u,
    };
    uint8_t buffer[64]{};
    uint64_t total_bytes = 0;
    size_t buffered = 0;

    static uint32_t rotr(uint32_t x, unsigned n) { return (x >> n) | (x << (32 - n)); }

    void compress(const uint8_t* p) {
        static constexpr uint32_t k[64] = {
            0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u, 0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
            0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u, 0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
            0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu, 0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
            0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u, 0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
            0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u, 0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
            0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u, 0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
            0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u, 0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
            0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u, 0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u,
        };
        uint32_t w[64];
        for (int i = 0; i < 16; ++i) {
            w[i] = (uint32_t(p[i * 4]) << 24) | (uint32_t(p[i * 4 + 1]) << 16) |
                   (uint32_t(p[i * 4 + 2]) << 8) | uint32_t(p[i * 4 + 3]);
        }
        for (int i = 16; i < 64; ++i) {
            uint32_t s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
            uint32_t s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
        }
        uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
        uint32_t e = state[4], f = state[5], g = state[6], h = state[7];
        for (int i = 0; i < 64; ++i) {
            uint32_t s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
            uint32_t ch = (e & f) ^ ((~e) & g);
            uint32_t t1 = h + s1 + ch + k[i] + w[i];
            uint32_t s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
            uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
            uint32_t t2 = s0 + maj;
            h = g; g = f; f = e; e = d + t1;
            d = c; c = b; b = a; a = t1 + t2;
        }
        state[0] += a; state[1] += b; state[2] += c; state[3] += d;
        state[4] += e; state[5] += f; state[6] += g; state[7] += h;
    }

    void update(const uint8_t* data, size_t len) {
        total_bytes += len;
        while (len > 0) {
            size_t take = 64 - buffered;
            if (take > len) take = len;
            std::memcpy(buffer + buffered, data, take);
            buffered += take;
            data += take;
            len -= take;
            if (buffered == 64) {
                compress(buffer);
                buffered = 0;
            }
        }
    }

    std::string finish_hex() {
        uint64_t bit_len = total_bytes * 8u;
        uint8_t pad = 0x80;
        update(&pad, 1);
        uint8_t zero = 0x00;
        while (buffered != 56) update(&zero, 1);
        uint8_t length_bytes[8];
        for (int i = 0; i < 8; ++i) length_bytes[i] = uint8_t((bit_len >> (56 - i * 8)) & 0xffu);
        // Append raw length without advancing total_bytes meaningfully (total_bytes is never used afterwards).
        std::memcpy(buffer + 56, length_bytes, 8);
        compress(buffer);
        buffered = 0;

        static constexpr char hex[] = "0123456789abcdef";
        std::string out;
        out.reserve(64);
        for (uint32_t s : state) {
            for (int shift = 28; shift >= 0; shift -= 4) {
                out.push_back(hex[(s >> shift) & 0xfu]);
            }
        }
        return out;
    }
};

bool is_lower_hex_64(const std::string& s) {
    if (s.size() != 64) return false;
    for (char c : s) {
        bool ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
        if (!ok) return false;
    }
    return true;
}

PublishResult fail(int err, const std::string& stage, const std::string& detail, bool renamed = false) {
    return PublishResult{err, stage, renamed, detail};
}

// Walk absolute path one component at a time with O_NOFOLLOW|O_DIRECTORY.
// Returns owned dirfd (>=0) or -1 with errno set; never follows a symlink component.
int open_dir_chain(const std::string& path, const Ops& ops, int& out_err, std::string& out_detail) {
    int cur = ops.open_root();
    if (cur < 0) {
        out_err = errno > 0 ? errno : EIO;
        out_detail = "cannot open filesystem root";
        return -1;
    }
    size_t pos = 1;  // leading '/' verified by caller
    while (pos <= path.size()) {
        size_t slash = path.find('/', pos);
        std::string comp = path.substr(pos, slash == std::string::npos ? std::string::npos : slash - pos);
        if (comp.empty()) {
            if (slash == std::string::npos) break;
            pos = slash + 1;
            continue;
        }
        if (comp == "." || comp == "..") {
            out_err = EINVAL;
            out_detail = "dot or dot-dot component in parent directory path";
            ops.close_fd(cur);
            return -1;
        }
        int next = ops.openat_ro_dir(cur, comp.c_str());
        int saved = errno;
        ops.close_fd(cur);
        if (next < 0) {
            out_err = saved > 0 ? saved : EIO;
            out_detail = "openat(O_NOFOLLOW|O_DIRECTORY) failed on component: " + comp;
            return -1;
        }
        cur = next;
        if (slash == std::string::npos) break;
        pos = slash + 1;
    }
    return cur;
}

}  // namespace

const Ops& default_ops() {
    static const Ops kOps = {
        real_open_root,
        real_openat_ro_dir,
        real_openat_ro_nofollow,
        real_close_fd,
        real_fsync_fd,
        real_fstat_fd,
        real_fstatat_nofollow,
        real_rename_noreplace,
        real_pread_fd,
        real_openat_excl_creat,
        real_unlinkat,
        real_mkdirat,
        real_fchmod_fd,
        real_write_fd,
    };
    return kOps;
}

bool is_valid_basename(const std::string& name) {
    if (name.empty() || name.size() > 255) return false;
    if (name == "." || name == "..") return false;
    const uint8_t* p = reinterpret_cast<const uint8_t*>(name.data());
    for (size_t i = 0; i < name.size(); ++i) {
        uint8_t c = p[i];
        if (c == 0 || c == '/' || c == '\\' || c < 0x20 || c == 0x7f) return false;
        // Reject modified-UTF-8 encoded NUL (0xC0 0x80) as well.
        if (c == 0xc0 && i + 1 < name.size() && p[i + 1] == 0x80) return false;
    }
    return true;
}

std::string errno_name(int err) {
    switch (err) {
        case 0: return "OK";
        case EEXIST: return "EEXIST";
        case EINVAL: return "EINVAL";
        case ENOSYS: return "ENOSYS";
        case EPERM: return "EPERM";
        case EACCES: return "EACCES";
        case EXDEV: return "EXDEV";
        case EOPNOTSUPP: return "EOPNOTSUPP";
        case ENAMETOOLONG: return "ENAMETOOLONG";
        case ELOOP: return "ELOOP";
        case ENOENT: return "ENOENT";
        case ENOTDIR: return "ENOTDIR";
        case EISDIR: return "EISDIR";
        case EROFS: return "EROFS";
        case ENOSPC: return "ENOSPC";
        case EIO: return "EIO";
        case EMFILE: return "EMFILE";
        case ENFILE: return "ENFILE";
        case EBUSY: return "EBUSY";
        case EMLINK: return "EMLINK";
        case EFAULT: return "EFAULT";
        case EINTR: return "EINTR";
        case ENOMEM: return "ENOMEM";
        case EBADF: return "EBADF";
        case ENODEV: return "ENODEV";
        case ENXIO: return "ENXIO";
        case ETXTBSY: return "ETXTBSY";
        case ESTALE: return "ESTALE";
        case EFBIG: return "EFBIG";
        case EPIPE: return "EPIPE";
        case EAGAIN: return "EAGAIN";
        default: return "ERRNO_" + std::to_string(err);
    }
}

std::string sha256_fd_hex(int fd, const Ops& ops, int64_t* out_bytes_read, int* out_errno) {
    Sha256 sha;
    std::array<uint8_t, 64 * 1024> buf{};
    int64_t total = 0;
    off_t offset = 0;
    for (;;) {
        ssize_t n = ops.pread_fd(fd, buf.data(), buf.size(), offset);
        if (n < 0) {
            if (out_errno) *out_errno = errno > 0 ? errno : EIO;
            return "";
        }
        if (n == 0) break;
        sha.update(buf.data(), static_cast<size_t>(n));
        total += n;
        offset += n;
    }
    if (out_bytes_read) *out_bytes_read = total;
    if (out_errno) *out_errno = 0;
    return sha.finish_hex();
}

PublishResult publish_no_replace(
    const std::string& parent_dir,
    const std::string& source_name,
    const std::string& target_name,
    int64_t expected_size,
    const std::string& expected_sha256,
    const Ops& ops
) {
    return publish_no_replace_bound(
        parent_dir, source_name, target_name, expected_size, expected_sha256, 0, 0, false, ops);
}

PublishResult publish_no_replace_bound(
    const std::string& parent_dir,
    const std::string& source_name,
    const std::string& target_name,
    int64_t expected_size,
    const std::string& expected_sha256,
    uint64_t expected_dev,
    uint64_t expected_ino,
    bool verify_expected_inode,
    const Ops& ops
) {
    // 1. Strict parameter and basename validation before any filesystem mutation.
    if (parent_dir.empty() || parent_dir[0] != '/' || parent_dir.size() >= PATH_MAX ||
        parent_dir.find('\0') != std::string::npos) {
        return fail(EINVAL, "validate_parent_dir", "parent directory must be an absolute canonical path");
    }
    if (!is_valid_basename(source_name)) {
        int err = source_name.size() > 255 ? ENAMETOOLONG : EINVAL;
        return fail(err, "validate_source_name", "invalid source basename");
    }
    if (!is_valid_basename(target_name)) {
        int err = target_name.size() > 255 ? ENAMETOOLONG : EINVAL;
        return fail(err, "validate_target_name", "invalid target basename");
    }
    if (source_name == target_name) {
        return fail(EINVAL, "validate_names_distinct", "source and target basenames must differ");
    }
    if (expected_size < 0 || !is_lower_hex_64(expected_sha256)) {
        return fail(EINVAL, "validate_params", "invalid expected size or sha256 format");
    }

    // 2. Open target parent directory via component-by-component O_NOFOLLOW|O_DIRECTORY chain.
    int dir_err = 0;
    std::string dir_detail;
    int raw_dirfd = open_dir_chain(parent_dir, ops, dir_err, dir_detail);
    if (raw_dirfd < 0) return fail(dir_err, "open_parent_walk", dir_detail);
    FdGuard dir_guard(raw_dirfd, ops);
    int dirfd = dir_guard.fd;

    // 3. Open and verify the .part source is a regular non-symlink file in this exact directory.
    int raw_srcfd = ops.openat_ro_nofollow(dirfd, source_name.c_str());
    if (raw_srcfd < 0) {
        int err = errno > 0 ? errno : EIO;
        return fail(err, "open_source", "cannot open source with O_NOFOLLOW");
    }
    FdGuard src_guard(raw_srcfd, ops);
    int srcfd = src_guard.fd;

    struct stat st_src{};
    if (ops.fstat_fd(srcfd, &st_src) != 0) {
        int err = errno > 0 ? errno : EIO;
        return fail(err, "fstat_source", "fstat failed on opened source");
    }
    if (!S_ISREG(st_src.st_mode)) {
        return fail(EINVAL, "verify_source_type", "source is not a regular file");
    }
    struct stat st_src_entry{};
    if (ops.fstatat_nofollow(dirfd, source_name.c_str(), &st_src_entry) != 0) {
        int err = errno > 0 ? errno : EIO;
        return fail(err, "fstatat_source_entry", "fstatat on source name failed");
    }
    if (st_src_entry.st_ino != st_src.st_ino || st_src_entry.st_dev != st_src.st_dev) {
        return fail(EIO, "verify_source_identity", "source directory entry no longer matches opened inode");
    }
    if (verify_expected_inode &&
        (static_cast<uint64_t>(st_src.st_dev) != expected_dev || static_cast<uint64_t>(st_src.st_ino) != expected_ino)) {
        return fail(EIO, "verify_source_journal_identity",
                    "opened source inode differs from journal-persisted owned identity");
    }

    // 4. fsync .part BEFORE size and SHA-256 verification.
    if (ops.fsync_fd(srcfd) != 0) {
        int err = errno > 0 ? errno : EIO;
        return fail(err, "fsync_source", "fsync on source .part failed");
    }
    int64_t read_bytes = 0;
    int hash_err = 0;
    std::string computed = sha256_fd_hex(srcfd, ops, &read_bytes, &hash_err);
    if (hash_err != 0) return fail(hash_err, "hash_source", "pread on source failed");
    if (read_bytes != expected_size) {
        return fail(EIO, "verify_source_size", "source size mismatch before publish");
    }
    if (computed != expected_sha256) {
        return fail(EIO, "verify_source_sha256", "source sha256 mismatch before publish");
    }

    // 5. Narrow pre-syscall recheck (documented as mitigation ONLY, never claimed as atomicity proof)
    // then single atomic kernel no-replace rename in the same directory (same dirfd for both names).
    // Linux has no rename-by-fd syscall: renameat2 operates on directory entry names. We therefore
    // detect foreign-inode capture in step 6 and compensate via renameat2(RENAME_NOREPLACE) back to
    // the vacant source_name (never plain rename, never overwrite, never hard-link, never delete).
    struct stat st_pre{};
    if (ops.fstatat_nofollow(dirfd, source_name.c_str(), &st_pre) != 0 ||
        st_pre.st_ino != st_src.st_ino || st_pre.st_dev != st_src.st_dev) {
        return fail(EIO, "pre_rename_source_entry_mismatch", "source directory entry replaced before rename; refused syscall");
    }
    long rc = ops.rename_noreplace(dirfd, source_name.c_str(), dirfd, target_name.c_str());
    if (rc != 0) {
        int err = errno;
        if (err <= 0) err = EIO;
        // Raw errno is passed through untouched: EEXIST stays EEXIST, unknown errors stay unknown.
        return fail(err, "renameat2_noreplace", "renameat2(RENAME_NOREPLACE) rejected");
    }

    // 6. Verify published target is the exact regular-file inode with identical size and SHA-256.
    struct stat st_target{};
    if (ops.fstatat_nofollow(dirfd, target_name.c_str(), &st_target) != 0) {
        int err = errno > 0 ? errno : EIO;
        return fail(err, "verify_target_stat", "published target missing on fstatat", true);
    }
    if (!S_ISREG(st_target.st_mode)) {
        return fail(EIO, "verify_target_type", "published target is not a regular file", true);
    }
    if (st_target.st_ino != st_src.st_ino || st_target.st_dev != st_src.st_dev) {
        // A foreign inode B was moved to target_name by renameat2 (source entry swapped inside the
        // rename window). Do NOT leave B published and NEVER unlink or overwrite it. Restore B to
        // its exact original source entry with renameat2(RENAME_NOREPLACE) (never overwrites).
        long rrc = ops.rename_noreplace(dirfd, target_name.c_str(), dirfd, source_name.c_str());
        if (rrc == 0) {
            struct stat st_back{};
            struct stat st_tgt_after{};
            bool back_ok = ops.fstatat_nofollow(dirfd, source_name.c_str(), &st_back) == 0 &&
                           st_back.st_ino == st_target.st_ino && st_back.st_dev == st_target.st_dev;
            bool target_vacant = ops.fstatat_nofollow(dirfd, target_name.c_str(), &st_tgt_after) != 0 && errno == ENOENT;
            ops.fsync_fd(dirfd);
            if (back_ok && target_vacant) {
                std::ostringstream oss;
                oss << "source entry was replaced before rename; foreign inode (" << st_target.st_dev
                    << "," << st_target.st_ino << ") restored via renameat2(RENAME_NOREPLACE) to original source path; target name vacant; zero overwrite/delete";
                return fail(EIO, "verify_target_identity_foreign_restored", oss.str(), true);
            }
            return fail(EIO, "verify_target_identity_restore_unconfirmed",
                        "compensating no-replace restore returned success but post-verification was not conclusive; retained untouched", true);
        }
        int restore_err = errno > 0 ? errno : EIO;
        std::ostringstream oss;
        oss << "source entry was replaced before rename; foreign inode (" << st_target.st_dev
            << "," << st_target.st_ino << ") landed at target; no-replace restore to original source failed (errno="
            << restore_err << "); foreign file left untouched without delete/overwrite/plain-move";
        return fail(EIO, "verify_target_identity_foreign_preserved_no_delete", oss.str(), true);
    }
    int raw_tfd = ops.openat_ro_nofollow(dirfd, target_name.c_str());
    if (raw_tfd < 0) {
        int err = errno > 0 ? errno : EIO;
        return fail(err, "open_target_verify", "cannot open published target with O_NOFOLLOW", true);
    }
    FdGuard target_guard(raw_tfd, ops);
    int64_t target_bytes = 0;
    int t_hash_err = 0;
    std::string target_sha = sha256_fd_hex(target_guard.fd, ops, &target_bytes, &t_hash_err);
    if (t_hash_err != 0) return fail(t_hash_err, "hash_target", "pread on published target failed", true);
    if (target_bytes != expected_size || target_sha != expected_sha256) {
        return fail(EIO, "verify_target_integrity", "published target size or sha256 mismatch", true);
    }

    // 7. Persist directory entry before caller writes ledger. Never delete target on failure.
    if (ops.fsync_fd(dirfd) != 0) {
        int err = errno > 0 ? errno : EIO;
        return fail(err, "fsync_directory_post_publish",
                    "published target verified and retained; directory fsync failed", true);
    }
    return PublishResult{0, "ok", true, ""};
}

FdStatInfo fstat_fd_info(int fd, const Ops& ops) {
    FdStatInfo info{};
    struct stat st{};
    if (fd < 0 || ops.fstat_fd(fd, &st) != 0) {
        info.err = (errno > 0 ? errno : EBADF);
        return info;
    }
    info.err = 0;
    info.mode = st.st_mode;
    info.nlink = static_cast<uint64_t>(st.st_nlink);
    info.size = static_cast<int64_t>(st.st_size);
    info.dev = static_cast<uint64_t>(st.st_dev);
    info.ino = static_cast<uint64_t>(st.st_ino);
    return info;
}

CreateFdResult create_part_exclusive_fd(
    const std::string& parent_dir,
    const std::string& name,
    const Ops& ops
) {
    CreateFdResult out{};
    if (parent_dir.empty() || parent_dir[0] != '/' || !is_valid_basename(name)) {
        out.err = EINVAL;
        return out;
    }
    int dir_err = 0;
    std::string dir_detail;
    int dirfd = open_dir_chain(parent_dir, ops, dir_err, dir_detail);
    if (dirfd < 0) {
        out.err = dir_err > 0 ? dir_err : EIO;
        return out;
    }
    FdGuard dir_guard(dirfd, ops);
    int fd = ops.openat_excl_creat(dirfd, name.c_str());
    if (fd < 0) {
        out.err = errno > 0 ? errno : EIO;
        return out;
    }
    // Immediately bind identity to the ACTUAL fd returned by O_CREAT|O_EXCL via fstat(fd).
    FdStatInfo st = fstat_fd_info(fd, ops);
    if (st.err != 0 || (st.mode & S_IFMT) != S_IFREG) {
        int close_err = ops.close_fd(fd);
        (void)close_err;
        out.fd = -1;
        out.err = st.err != 0 ? st.err : EIO;
        return out;
    }
    out.fd = fd;
    out.dev = st.dev;
    out.ino = st.ino;
    out.err = 0;
    return out;
}

RetireResult retire_owned_part_quarantine(
    const std::string& parent_dir,
    const std::string& part_name,
    const std::string& quarantine_dir_name,
    const std::string& quarantine_token,
    uint64_t expected_dev,
    uint64_t expected_ino,
    int64_t expected_size,
    const std::string& expected_sha256,
    const Ops& ops
) {
    auto rfail = [](int status, int err, const std::string& stage, const std::string& detail,
                    bool quarantined = false, bool restored = false) {
        return RetireResult{status, err, stage, quarantined, restored, detail};
    };
    if (parent_dir.empty() || parent_dir[0] != '/' ||
        !is_valid_basename(part_name) || !is_valid_basename(quarantine_dir_name) ||
        !is_valid_basename(quarantine_token)) {
        return rfail(RETIRE_FAILED_NO_TOUCH, EINVAL, "retire_validate_params", "invalid parent/name/token");
    }
    for (char c : quarantine_token) {
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-')) {
            return rfail(RETIRE_FAILED_NO_TOUCH, EINVAL, "retire_validate_token", "token must be alphanumeric or dash");
        }
    }
    if (!expected_sha256.empty() && !is_lower_hex_64(expected_sha256)) {
        return rfail(RETIRE_FAILED_NO_TOUCH, EINVAL, "retire_validate_sha", "expected sha256 must be 64 lowercase hex or empty");
    }
    const std::string qentry = ".q-" + quarantine_token;
    if (!is_valid_basename(qentry)) {
        return rfail(RETIRE_FAILED_NO_TOUCH, EINVAL, "retire_validate_qentry", "quarantine entry name invalid");
    }

    int dir_err = 0;
    std::string dir_detail;
    int raw_dirfd = open_dir_chain(parent_dir, ops, dir_err, dir_detail);
    if (raw_dirfd < 0) return rfail(RETIRE_FAILED_NO_TOUCH, dir_err, "open_parent_walk", dir_detail);
    FdGuard dir_guard(raw_dirfd, ops);
    int dirfd = dir_guard.fd;

    // 1. Open source with O_NOFOLLOW and bind fstat to THIS fd; keep fd open throughout.
    int raw_srcfd = ops.openat_ro_nofollow(dirfd, part_name.c_str());
    if (raw_srcfd < 0) {
        int err = errno > 0 ? errno : EIO;
        if (err == ENOENT) {
            return rfail(RETIRE_ABSENT_NO_FILE_TOUCHED, ENOENT, "retire_source_absent_enoent",
                         "source .part absent at open; zero files moved or unlinked");
        }
        return rfail(RETIRE_FAILED_NO_TOUCH, err, "retire_source_open_failed", "openat(O_NOFOLLOW) failed");
    }
    FdGuard src_guard(raw_srcfd, ops);
    int srcfd = src_guard.fd;

    FdStatInfo st_src = fstat_fd_info(srcfd, ops);
    if (st_src.err != 0) {
        return rfail(RETIRE_FAILED_NO_TOUCH, st_src.err, "retire_source_fstat_failed", "fstat on opened source failed");
    }
    if (!S_ISREG(st_src.mode) || st_src.dev != expected_dev || st_src.ino != expected_ino) {
        std::ostringstream oss;
        oss << "opened .part identity (" << st_src.dev << "," << st_src.ino
            << ") != journal expected (" << expected_dev << "," << expected_ino << "); zero move/delete";
        return rfail(RETIRE_FAILED_NO_TOUCH, 0, "retire_open_inode_mismatch", oss.str());
    }
    // Pre-claim content binding on the OPEN fd (defends inode-number collisions with zero move):
    if (expected_size >= 0 && st_src.size != expected_size) {
        return rfail(RETIRE_FAILED_NO_TOUCH, 0, "retire_open_size_collision_refused",
                     "numeric dev/ino match but open-fd size differs from recorded owned size; zero move/delete");
    }
    if (!expected_sha256.empty()) {
        int64_t pre_bytes = 0;
        int pre_err = 0;
        std::string pre_sha = sha256_fd_hex(srcfd, ops, &pre_bytes, &pre_err);
        if (pre_err != 0 || pre_sha != expected_sha256) {
            return rfail(RETIRE_FAILED_NO_TOUCH, pre_err, "retire_open_sha_collision_refused",
                         "numeric dev/ino match but open-fd SHA-256 differs from recorded owned content; zero move/delete");
        }
    }

    // 2. Prepare dedicated quarantine child directory on the SAME filesystem (child of dirfd -> same mount).
    if (ops.mkdirat(dirfd, quarantine_dir_name.c_str(), 0700) != 0 && errno != EEXIST) {
        return rfail(RETIRE_FAILED_NO_TOUCH, errno > 0 ? errno : EIO, "retire_quarantine_mkdir_failed",
                     "cannot create quarantine child directory; zero file touch");
    }
    int raw_qdirfd = ops.openat_ro_dir(dirfd, quarantine_dir_name.c_str());
    if (raw_qdirfd < 0) {
        return rfail(RETIRE_FAILED_NO_TOUCH, errno > 0 ? errno : EIO, "retire_quarantine_open_dir_failed",
                     "quarantine directory not openable with O_DIRECTORY|O_NOFOLLOW; zero file move/delete");
    }
    FdGuard qdir_guard(raw_qdirfd, ops);
    int qdirfd = qdir_guard.fd;
    ops.fchmod_fd(qdirfd, 0700);  // best effort; on FUSE mode bits may be synthetic (documented, not sole barrier)

    struct stat st_qpre{};
    if (ops.fstatat_nofollow(qdirfd, qentry.c_str(), &st_qpre) == 0) {
        return rfail(RETIRE_FAILED_NO_TOUCH, EEXIST, "retire_quarantine_name_already_exists",
                     "fresh quarantine entry name unexpectedly already exists; refuse claim");
    }

    // 3. Atomic no-replace claim rename from public name into quarantine entry (never overwrites).
    long rc = ops.rename_noreplace(dirfd, part_name.c_str(), qdirfd, qentry.c_str());
    if (rc != 0) {
        int err = errno > 0 ? errno : EIO;
        if (err == ENOENT) {
            struct stat st_now{};
            if (ops.fstatat_nofollow(dirfd, part_name.c_str(), &st_now) != 0 && errno == ENOENT) {
                return rfail(RETIRE_ABSENT_NO_FILE_TOUCHED, ENOENT, "retire_source_absent_at_claim",
                             "source path vanished before claim rename; zero files moved or unlinked");
            }
        }
        return rfail(RETIRE_FAILED_NO_TOUCH, err, "retire_quarantine_rename_failed",
                     "quarantine renameat2(RENAME_NOREPLACE) failed; left untouched");
    }

    // 4. Identify what we moved. Never unlink public part_name; only inspect quarantine entry.
    struct stat st_q{};
    if (ops.fstatat_nofollow(qdirfd, qentry.c_str(), &st_q) != 0 || !S_ISREG(st_q.st_mode)) {
        return rfail(RETIRE_FAILED_NO_TOUCH, EIO, "retire_quarantine_entry_stat_failed",
                     "quarantine entry missing or non-regular after rename; preserved, not unlinked", true, false);
    }
    bool inode_matches_owned = (st_q.st_dev == st_src.dev && st_q.st_ino == st_src.ino &&
                                static_cast<uint64_t>(st_q.st_dev) == expected_dev &&
                                static_cast<uint64_t>(st_q.st_ino) == expected_ino);

    if (!inode_matches_owned) {
        // Foreign inode B was claimed into quarantine. NEVER delete B. Atomically restore B back to
        // its exact original public path via renameat2(RENAME_NOREPLACE) (never overwrites anything).
        long rrc = ops.rename_noreplace(qdirfd, qentry.c_str(), dirfd, part_name.c_str());
        if (rrc == 0) {
            struct stat st_back{};
            struct stat st_qafter{};
            bool back_ok = ops.fstatat_nofollow(dirfd, part_name.c_str(), &st_back) == 0 &&
                           st_back.st_dev == st_q.st_dev && st_back.st_ino == st_q.st_ino;
            bool qentry_gone = ops.fstatat_nofollow(qdirfd, qentry.c_str(), &st_qafter) != 0 && errno == ENOENT;
            ops.fsync_fd(dirfd);
            ops.fsync_fd(qdirfd);
            if (back_ok && qentry_gone) {
                // Best-effort removal of empty quarantine dir only: AT_REMOVEDIR refuses if non-empty.
                ops.unlinkat(dirfd, quarantine_dir_name.c_str(), AT_REMOVEDIR);
                std::ostringstream oss;
                oss << "foreign inode (" << st_q.st_dev << "," << st_q.st_ino
                    << ") atomically restored to original .part path via renameat2(RENAME_NOREPLACE); bytes/mtime/inode preserved; zero delete";
                return rfail(RETIRE_FOREIGN_RESTORED_NO_DELETE, 0, "retire_foreign_restored_no_replace",
                             oss.str(), true, true);
            }
            return rfail(RETIRE_FOREIGN_RESTORED_NO_DELETE, EIO, "retire_foreign_restore_unconfirmed",
                         "restore returned ok but verification not conclusive; nothing unlinked", true, true);
        }
        int restore_err = errno > 0 ? errno : EIO;
        ops.fsync_fd(qdirfd);
        std::ostringstream oss;
        oss << "foreign inode (" << st_q.st_dev << "," << st_q.st_ino
            << ") claimed into quarantine; restore to original path failed (errno=" << restore_err
            << "); foreign file PRESERVED untouched at quarantine entry " << quarantine_dir_name << "/" << qentry
            << " (zero delete/overwrite)";
        return rfail(RETIRE_FOREIGN_PRESERVED_IN_QUARANTINE, restore_err, "retire_foreign_preserved_in_quarantine",
                     oss.str(), true, false);
    }

    // 5. Owned inode confirmed in quarantine. Re-bind via open fd on quarantine entry + size/SHA check
    // (defends against inode-number collision with different content) BEFORE unlinking quarantine entry.
    int raw_qfd = ops.openat_ro_nofollow(qdirfd, qentry.c_str());
    if (raw_qfd < 0) {
        return rfail(RETIRE_FAILED_NO_TOUCH, errno > 0 ? errno : EIO, "retire_quarantine_open_fd_failed",
                     "owned inode claimed in quarantine but could not reopen fd; retained in quarantine, zero public unlink",
                     true, false);
    }
    FdGuard qfd_guard(raw_qfd, ops);
    FdStatInfo st_qfd = fstat_fd_info(qfd_guard.fd, ops);
    if (st_qfd.err != 0 || st_qfd.ino != st_src.ino || st_qfd.dev != st_src.dev) {
        return rfail(RETIRE_FAILED_NO_TOUCH, EIO, "retire_quarantine_fd_identity_mismatch",
                     "quarantine fd inode mismatch; retained in quarantine, zero unlink", true, false);
    }
    if (expected_size >= 0 && st_qfd.size != expected_size) {
        return rfail(RETIRE_FAILED_NO_TOUCH, 0, "retire_content_size_collision_refused",
                     "inode matched but size differs from recorded owned content; refuse to treat as ours", true, false);
    }
    if (!expected_sha256.empty()) {
        int64_t hbytes = 0;
        int herr = 0;
        std::string h = sha256_fd_hex(qfd_guard.fd, ops, &hbytes, &herr);
        if (herr != 0 || h != expected_sha256) {
            return rfail(RETIRE_FAILED_NO_TOUCH, herr, "retire_content_sha_collision_refused",
                         "inode matched but SHA-256 differs from recorded owned content; refuse deletion despite numeric identity collision",
                         true, false);
        }
    }
    ops.close_fd(raw_qfd);
    qfd_guard.fd = -1;  // closed explicitly before unlink; FdGuard now owns nothing

    // Unlink ONLY the isolated quarantine entry (NEVER unlink public part_name). Any file an adversary
    // places at public part_name after our atomic quarantine rename is therefore never deleted by us.
    if (ops.unlinkat(qdirfd, qentry.c_str(), 0) != 0) {
        return rfail(RETIRE_FAILED_NO_TOUCH, errno > 0 ? errno : EIO, "retire_quarantine_unlink_failed",
                     "unlink inside quarantine failed; owned file retained in quarantine, nothing else touched",
                     true, false);
    }
    struct stat st_check{};
    if (ops.fstatat_nofollow(qdirfd, qentry.c_str(), &st_check) == 0) {
        return rfail(RETIRE_FAILED_NO_TOUCH, EIO, "retire_quarantine_still_present_after_unlink",
                     "quarantine entry still present after unlinkat; check audit", true, false);
    }
    ops.fsync_fd(qdirfd);
    // Best-effort removal of empty quarantine dir only (AT_REMOVEDIR never unlinks non-empty contents).
    ops.unlinkat(dirfd, quarantine_dir_name.c_str(), AT_REMOVEDIR);
    ops.fsync_fd(dirfd);
    return rfail(RETIRE_OK, 0, "retire_quarantined_verified_unlinked",
                 "owned inode verified by held fd + size/SHA and unlinked only inside quarantine; public path never unlinked",
                 true, false);
}

namespace {

jobjectArray make_jni_result(JNIEnv* env, const PublishResult& r) {
    jclass string_cls = env->FindClass("java/lang/String");
    jobjectArray arr = env->NewObjectArray(5, string_cls, nullptr);
    if (!arr) return nullptr;
    const std::string values[5] = {
        std::to_string(r.err),
        errno_name(r.err),
        r.stage,
        r.renamed ? "1" : "0",
        r.detail,
    };
    for (int i = 0; i < 5; ++i) {
        jstring js = env->NewStringUTF(values[i].c_str());
        if (!js) return nullptr;
        env->SetObjectArrayElement(arr, i, js);
        env->DeleteLocalRef(js);
    }
    env->DeleteLocalRef(string_cls);
    return arr;
}

struct JBytes {
    JNIEnv* env;
    jbyteArray arr;
    jbyte* data;
    jsize len;

    JBytes(JNIEnv* e, jbyteArray a) : env(e), arr(a), data(nullptr), len(0) {
        if (a != nullptr) {
            len = env->GetArrayLength(a);
            data = env->GetByteArrayElements(a, nullptr);
        }
    }
    ~JBytes() {
        if (data != nullptr) env->ReleaseByteArrayElements(arr, data, JNI_ABORT);
    }
    bool ok() const { return data != nullptr || len == 0; }
    std::string value() const {
        if (data == nullptr || len <= 0) return std::string();
        return std::string(reinterpret_cast<const char*>(data), static_cast<size_t>(len));
    }
};

jobjectArray make_string_list_jni(JNIEnv* env, const std::vector<std::string>& values) {
    jclass string_cls = env->FindClass("java/lang/String");
    jobjectArray arr = env->NewObjectArray(static_cast<jsize>(values.size()), string_cls, nullptr);
    if (!arr) {
        if (string_cls) env->DeleteLocalRef(string_cls);
        return nullptr;
    }
    for (size_t i = 0; i < values.size(); ++i) {
        jstring js = env->NewStringUTF(values[i].c_str());
        if (!js) { env->DeleteLocalRef(string_cls); return nullptr; }
        env->SetObjectArrayElement(arr, static_cast<jsize>(i), js);
        env->DeleteLocalRef(js);
    }
    env->DeleteLocalRef(string_cls);
    return arr;
}

}  // namespace
}  // namespace za::atomic_publish

extern "C" JNIEXPORT jobjectArray JNICALL
Java_io_github_ccch1mneyyy_dsh_1app_files_NativeAtomicPublishBridge_renameNoReplace(
    JNIEnv* env,
    jclass /* clazz */,
    jbyteArray parent_dir_utf8,
    jbyteArray source_name_utf8,
    jbyteArray target_name_utf8,
    jlong expected_size,
    jbyteArray expected_sha256_ascii
) {
    // Byte arrays carry exact standard UTF-8 filesystem bytes (never JNI modified-UTF-8
    // where supplementary characters become 6 bytes) and preserve embedded NUL positions.
    za::atomic_publish::JBytes u_parent(env, parent_dir_utf8);
    za::atomic_publish::JBytes u_src(env, source_name_utf8);
    za::atomic_publish::JBytes u_dst(env, target_name_utf8);
    za::atomic_publish::JBytes u_sha(env, expected_sha256_ascii);
    if (u_parent.arr == nullptr || u_src.arr == nullptr || u_dst.arr == nullptr || u_sha.arr == nullptr ||
        u_parent.data == nullptr || u_src.data == nullptr || u_dst.data == nullptr || u_sha.data == nullptr) {
        if (env->ExceptionCheck()) env->ExceptionClear();
        return za::atomic_publish::make_jni_result(
            env, za::atomic_publish::PublishResult{EFAULT, "jni_bytes_conversion", false, "byte array conversion failed"});
    }
    za::atomic_publish::PublishResult r = za::atomic_publish::publish_no_replace(
        u_parent.value(), u_src.value(), u_dst.value(),
        static_cast<int64_t>(expected_size), u_sha.value());
    return za::atomic_publish::make_jni_result(env, r);
}

extern "C" JNIEXPORT jlongArray JNICALL
Java_io_github_ccch1mneyyy_dsh_1app_files_NativeAtomicPublishBridge_openExclusivePartFd(
    JNIEnv* env, jclass, jbyteArray parent_dir_utf8, jbyteArray name_utf8
) {
    za::atomic_publish::JBytes u_dir(env, parent_dir_utf8);
    za::atomic_publish::JBytes u_name(env, name_utf8);
    if (u_dir.arr == nullptr || u_name.arr == nullptr || u_dir.data == nullptr || u_name.data == nullptr) {
        if (env->ExceptionCheck()) env->ExceptionClear();
        jlong buf[4] = {-1, 0, 0, EFAULT};
        jlongArray out = env->NewLongArray(4);
        if (out) env->SetLongArrayRegion(out, 0, 4, buf);
        return out;
    }
    za::atomic_publish::CreateFdResult r = za::atomic_publish::create_part_exclusive_fd(u_dir.value(), u_name.value());
    jlong buf[4] = {static_cast<jlong>(r.fd), static_cast<jlong>(r.dev), static_cast<jlong>(r.ino), static_cast<jlong>(r.err)};
    jlongArray out = env->NewLongArray(4);
    if (out) env->SetLongArrayRegion(out, 0, 4, buf);
    return out;
}

namespace za::atomic_publish {
namespace {

// Opens parent via O_NOFOLLOW directory chain, opens name via O_NOFOLLOW, fstat() on that fd,
// verifies S_ISREG, closes fds, and returns (dev, ino). Returns false with positive errno on any failure.
bool read_fstat_identity_by_fd(const std::string& parent_dir, const std::string& name,
                               uint64_t& out_dev, uint64_t& out_ino, int& out_err) {
    const Ops& ops = default_ops();
    if (parent_dir.empty() || parent_dir[0] != '/' || !is_valid_basename(name)) {
        out_err = EINVAL;
        return false;
    }
    int dir_err = 0;
    std::string dir_detail;
    int dirfd = open_dir_chain(parent_dir, ops, dir_err, dir_detail);
    if (dirfd < 0) {
        out_err = dir_err > 0 ? dir_err : EIO;
        return false;
    }
    FdGuard dir_guard(dirfd, ops);
    int fd = ops.openat_ro_nofollow(dirfd, name.c_str());
    if (fd < 0) {
        out_err = errno > 0 ? errno : EIO;
        return false;
    }
    FdGuard fd_guard(fd, ops);
    FdStatInfo info = fstat_fd_info(fd, ops);
    if (info.err != 0) {
        out_err = info.err;
        return false;
    }
    if (!S_ISREG(info.mode)) {
        out_err = EINVAL;
        return false;
    }
    out_dev = info.dev;
    out_ino = info.ino;
    out_err = 0;
    return true;
}

}  // namespace
}  // namespace za::atomic_publish

extern "C" JNIEXPORT jlongArray JNICALL
Java_io_github_ccch1mneyyy_dsh_1app_files_NativeAtomicPublishBridge_readFdIdentityAtPath(
    JNIEnv* env, jclass, jbyteArray parent_dir_utf8, jbyteArray name_utf8
) {
    za::atomic_publish::JBytes u_dir(env, parent_dir_utf8);
    za::atomic_publish::JBytes u_name(env, name_utf8);
    uint64_t dev = 0, ino = 0;
    int err = EFAULT;
    if (u_dir.arr != nullptr && u_name.arr != nullptr && u_dir.data != nullptr && u_name.data != nullptr) {
        za::atomic_publish::read_fstat_identity_by_fd(u_dir.value(), u_name.value(), dev, ino, err);
    } else if (env->ExceptionCheck()) {
        env->ExceptionClear();
    }
    // code = 0 on success else positive errno: {code, dev, ino, err}
    jlong buf[4] = {static_cast<jlong>(err), static_cast<jlong>(dev), static_cast<jlong>(ino), static_cast<jlong>(err)};
    jlongArray out = env->NewLongArray(4);
    if (out) env->SetLongArrayRegion(out, 0, 4, buf);
    return out;
}

extern "C" JNIEXPORT jlongArray JNICALL
Java_io_github_ccch1mneyyy_dsh_1app_files_NativeAtomicPublishBridge_fstatOpenFd(
    JNIEnv* env, jclass, jint fd
) {
    za::atomic_publish::FdStatInfo st = za::atomic_publish::fstat_fd_info(fd, za::atomic_publish::default_ops());
    jlong buf[6];
    if (st.err != 0) {
        jlong init[6] = {static_cast<jlong>(st.err), 0, 0, 0, 0, 0};
        for (int i = 0; i < 6; ++i) buf[i] = init[i];
    } else {
        buf[0] = 0;
        buf[1] = static_cast<jlong>(st.dev);
        buf[2] = static_cast<jlong>(st.ino);
        buf[3] = static_cast<jlong>(st.mode);
        buf[4] = static_cast<jlong>(st.nlink);
        buf[5] = static_cast<jlong>(st.size);
    }
    jlongArray out = env->NewLongArray(6);
    if (out) env->SetLongArrayRegion(out, 0, 6, buf);
    return out;
}

extern "C" JNIEXPORT jint JNICALL
Java_io_github_ccch1mneyyy_dsh_1app_files_NativeAtomicPublishBridge_writeOpenFdFully(
    JNIEnv* env, jclass, jint fd, jbyteArray data, jint offset, jint length
) {
    if (fd < 0 || data == nullptr || offset < 0 || length < 0) return EINVAL;
    jbyte* elems = env->GetByteArrayElements(data, nullptr);
    if (elems == nullptr) return EFAULT;
    const char* base = reinterpret_cast<const char*>(elems) + offset;
    size_t left = static_cast<size_t>(length);
    size_t done = 0;
    int err = 0;
    while (done < left) {
        ssize_t n = za::atomic_publish::default_ops().write_fd(fd, base + done, left - done);
        if (n < 0) {
            if (errno == EINTR) continue;
            err = errno > 0 ? errno : EIO;
            break;
        }
        if (n == 0) { err = EIO; break; }
        done += static_cast<size_t>(n);
    }
    env->ReleaseByteArrayElements(data, elems, JNI_ABORT);
    return static_cast<jint>(err);
}

extern "C" JNIEXPORT jint JNICALL
Java_io_github_ccch1mneyyy_dsh_1app_files_NativeAtomicPublishBridge_fsyncOpenFd(
    JNIEnv* /* env */, jclass, jint fd
) {
    if (fd < 0) return EBADF;
    if (za::atomic_publish::default_ops().fsync_fd(fd) != 0) return errno > 0 ? errno : EIO;
    return 0;
}

extern "C" JNIEXPORT jint JNICALL
Java_io_github_ccch1mneyyy_dsh_1app_files_NativeAtomicPublishBridge_closeOpenFd(
    JNIEnv* /* env */, jclass, jint fd
) {
    if (fd < 0) return EBADF;
    if (za::atomic_publish::default_ops().close_fd(fd) != 0) return errno > 0 ? errno : EIO;
    return 0;
}

extern "C" JNIEXPORT jstring JNICALL
Java_io_github_ccch1mneyyy_dsh_1app_files_NativeAtomicPublishBridge_sha256OpenFdHex(
    JNIEnv* env, jclass, jint fd
) {
    if (fd < 0) return env->NewStringUTF("");
    int64_t bytes = 0;
    int err = 0;
    std::string hex = za::atomic_publish::sha256_fd_hex(fd, za::atomic_publish::default_ops(), &bytes, &err);
    return env->NewStringUTF(err == 0 ? hex.c_str() : "");
}

extern "C" JNIEXPORT jobjectArray JNICALL
Java_io_github_ccch1mneyyy_dsh_1app_files_NativeAtomicPublishBridge_renameNoReplaceBound(
    JNIEnv* env,
    jclass,
    jbyteArray parent_dir_utf8,
    jbyteArray source_name_utf8,
    jbyteArray target_name_utf8,
    jlong expected_size,
    jbyteArray expected_sha256_ascii,
    jlong expected_dev,
    jlong expected_ino
) {
    za::atomic_publish::JBytes u_parent(env, parent_dir_utf8);
    za::atomic_publish::JBytes u_src(env, source_name_utf8);
    za::atomic_publish::JBytes u_dst(env, target_name_utf8);
    za::atomic_publish::JBytes u_sha(env, expected_sha256_ascii);
    if (u_parent.arr == nullptr || u_src.arr == nullptr || u_dst.arr == nullptr || u_sha.arr == nullptr ||
        u_parent.data == nullptr || u_src.data == nullptr || u_dst.data == nullptr || u_sha.data == nullptr) {
        if (env->ExceptionCheck()) env->ExceptionClear();
        return za::atomic_publish::make_jni_result(
            env, za::atomic_publish::PublishResult{EFAULT, "jni_bytes_conversion", false, "byte array conversion failed"});
    }
    za::atomic_publish::PublishResult r = za::atomic_publish::publish_no_replace_bound(
        u_parent.value(), u_src.value(), u_dst.value(),
        static_cast<int64_t>(expected_size), u_sha.value(),
        static_cast<uint64_t>(expected_dev), static_cast<uint64_t>(expected_ino), true);
    return za::atomic_publish::make_jni_result(env, r);
}

extern "C" JNIEXPORT jobjectArray JNICALL
Java_io_github_ccch1mneyyy_dsh_1app_files_NativeAtomicPublishBridge_retireOwnedPartQuarantine(
    JNIEnv* env,
    jclass,
    jbyteArray parent_dir_utf8,
    jbyteArray part_name_utf8,
    jbyteArray quarantine_dir_name_utf8,
    jbyteArray token_utf8,
    jlong expected_dev,
    jlong expected_ino,
    jlong expected_size,
    jbyteArray expected_sha256_ascii
) {
    za::atomic_publish::JBytes u_parent(env, parent_dir_utf8);
    za::atomic_publish::JBytes u_part(env, part_name_utf8);
    za::atomic_publish::JBytes u_qdir(env, quarantine_dir_name_utf8);
    za::atomic_publish::JBytes u_tok(env, token_utf8);
    za::atomic_publish::JBytes u_sha(env, expected_sha256_ascii);
    if (u_parent.arr == nullptr || u_part.arr == nullptr || u_qdir.arr == nullptr || u_tok.arr == nullptr ||
        u_sha.arr == nullptr || u_parent.data == nullptr || u_part.data == nullptr || u_qdir.data == nullptr ||
        u_tok.data == nullptr || u_sha.data == nullptr) {
        if (env->ExceptionCheck()) env->ExceptionClear();
        return za::atomic_publish::make_string_list_jni(env, {
            std::to_string(za::atomic_publish::RETIRE_FAILED_NO_TOUCH), std::to_string(EFAULT),
            "jni_bytes_conversion", "0", "0", "byte array conversion failed"});
    }
    za::atomic_publish::RetireResult r = za::atomic_publish::retire_owned_part_quarantine(
        u_parent.value(), u_part.value(), u_qdir.value(), u_tok.value(),
        static_cast<uint64_t>(expected_dev), static_cast<uint64_t>(expected_ino),
        static_cast<int64_t>(expected_size), u_sha.value());
    return za::atomic_publish::make_string_list_jni(env, {
        std::to_string(r.status), std::to_string(r.err), r.stage,
        r.quarantined ? "1" : "0", r.restored ? "1" : "0", r.detail});
}
