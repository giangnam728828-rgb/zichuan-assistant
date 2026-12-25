// ZA-B1-IMPLEMENT-001 Native Host tests.
// Executes the real C++ publish_no_replace() implementation. Real filesystem tests
// run renameat2(RENAME_NOREPLACE) on host /tmp; fault-injection tests wrap default_ops()
// only to inject kernel errnos/fsync failures. This is HOST evidence, not Android FUSE proof.

#include "../atomic_no_replace.h"

#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iostream>
#include <map>
#include <mutex>
#include <set>
#include <sstream>
#include <string>
#include <thread>
#include <vector>
#include <fcntl.h>
#include <unistd.h>

namespace fs = std::filesystem;
using za::atomic_publish::Ops;
using za::atomic_publish::PublishResult;
using za::atomic_publish::default_ops;

namespace {

struct CaseRecord {
    std::string id;
    bool passed;
    std::string detail;
    std::string evidence;
};
thread_local std::string g_current_evidence;

std::vector<CaseRecord> records;
std::mutex records_mu;

void record_case(const std::string& id, bool passed, const std::string& detail = "", const std::string& evidence = "") {
    std::lock_guard<std::mutex> lk(records_mu);
    records.push_back({id, passed, detail, evidence});
    if (!passed) std::cerr << "FAIL " << id << ": " << detail << std::endl;
}

bool write_file(const fs::path& p, const std::string& bytes) {
    int fd = open(p.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (fd < 0) return false;
    size_t off = 0;
    while (off < bytes.size()) {
        ssize_t n = write(fd, bytes.data() + off, bytes.size() - off);
        if (n <= 0) { close(fd); return false; }
        off += static_cast<size_t>(n);
    }
    fsync(fd);
    close(fd);
    return true;
}

std::string read_file(const fs::path& p) {
    std::ifstream in(p, std::ios::binary);
    std::ostringstream ss;
    ss << in.rdbuf();
    return ss.str();
}

std::string sha256_path(const fs::path& p) {
    int fd = open(p.c_str(), O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return "OPEN_FAILED";
    int64_t bytes = 0;
    int err = 0;
    std::string hex = za::atomic_publish::sha256_fd_hex(fd, default_ops(), &bytes, &err);
    close(fd);
    return err == 0 ? hex : "HASH_ERR";
}

struct TempDir {
    fs::path path;
    TempDir() {
        char tmpl[] = "/tmp/za-b1-host-native-XXXXXX";
        char* p = mkdtemp(tmpl);
        if (!p) throw std::runtime_error("mkdtemp failed");
        path = fs::path(p);
    }
    ~TempDir() {
        std::error_code ec;
        std::filesystem::remove_all(path, ec);
    }
};

// Helper wrapper around default_ops() with optional intercepts (single-threaded per scope).
struct Hooks {
    std::function<long(int, const char*, int, const char*)> on_rename;
    std::function<int(int)> on_fsync;
    std::function<int(int, const char*)> on_openat_file;
    std::function<int(int, const char*)> on_openat_dir;
};

thread_local const Hooks* g_hooks = nullptr;

long hooked_rename(int olddir, const char* oldn, int newdir, const char* newn) {
    if (g_hooks && g_hooks->on_rename) return g_hooks->on_rename(olddir, oldn, newdir, newn);
    return default_ops().rename_noreplace(olddir, oldn, newdir, newn);
}

int hooked_fsync(int fd) {
    if (g_hooks && g_hooks->on_fsync) return g_hooks->on_fsync(fd);
    return default_ops().fsync_fd(fd);
}

int hooked_open_file(int dirfd, const char* path) {
    if (g_hooks && g_hooks->on_openat_file) return g_hooks->on_openat_file(dirfd, path);
    return default_ops().openat_ro_nofollow(dirfd, path);
}

int hooked_open_dir(int dirfd, const char* path) {
    if (g_hooks && g_hooks->on_openat_dir) return g_hooks->on_openat_dir(dirfd, path);
    return default_ops().openat_ro_dir(dirfd, path);
}

Ops hooked_ops() {
    Ops o = default_ops();
    o.rename_noreplace = hooked_rename;
    o.fsync_fd = hooked_fsync;
    o.openat_ro_nofollow = hooked_open_file;
    o.openat_ro_dir = hooked_open_dir;
    return o;
}

struct HookScope {
    Hooks h;
    Ops ops;
    HookScope() {
        ops = hooked_ops();
        g_hooks = &h;
    }
    ~HookScope() { g_hooks = nullptr; }
};

void run_test(const std::string& id, std::function<void(const fs::path&, std::string&)> body) {
    TempDir tmp;
    std::string err;
    g_current_evidence.clear();
    try {
        body(tmp.path, err);
        record_case(id, err.empty(), err, g_current_evidence);
    } catch (const std::exception& e) {
        record_case(id, false, std::string("exception: ") + e.what(), g_current_evidence);
        g_current_evidence.clear();
    }
}

std::string hex_of(const std::string& s) {
    // Compute sha256 of string via a tiny temp file (only for expected setup values).
    static std::atomic<int> seq{0};
    TempDir tmp;
    fs::path p = tmp.path / ("h" + std::to_string(seq.fetch_add(1)));
    write_file(p, s);
    return sha256_path(p);
}

void test_sha256_vector() {
    TempDir tmp;
    fs::path p = tmp.path / "empty.part";
    write_file(p, "");
    int fd = open(p.c_str(), O_RDONLY);
    int64_t n = -1;
    int err = 0;
    std::string got = za::atomic_publish::sha256_fd_hex(fd, default_ops(), &n, &err);
    close(fd);
    bool ok = got == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" && n == 0 && err == 0;
    fs::path p2 = tmp.path / "abc.part";
    write_file(p2, "abc");
    fd = open(p2.c_str(), O_RDONLY);
    got = za::atomic_publish::sha256_fd_hex(fd, default_ops(), &n, &err);
    close(fd);
    ok = ok && got == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
    record_case("A_native_sha256_known_vectors", ok, got);
}

}  // namespace

int main(int argc, char** argv) {
    if (argc != 2) {
        std::cerr << "usage: " << argv[0] << " <summary-json-path>\n";
        return 2;
    }

    test_sha256_vector();

    run_test("A_1_target_absent_succeeds_bytes_match", [](const fs::path& d, std::string& err) {
        write_file(d / ".part", "hello-no-replace");
        PublishResult r = za::atomic_publish::publish_no_replace(
            d.string(), ".part", "out.txt", 16, hex_of("hello-no-replace"));
        if (r.err != 0 || r.stage != "ok" || !r.renamed) { err = "unexpected result errno=" + std::to_string(r.err) + " stage=" + r.stage; return; }
        if (read_file(d / "out.txt") != "hello-no-replace" || fs::exists(d / ".part")) err = "target bytes mismatch or part remained";
    });

    run_test("A_2_target_exists_returns_eexist_target_and_part_unchanged", [](const fs::path& d, std::string& err) {
        write_file(d / "target.txt", "winner-bytes");
        std::string before_sha = sha256_path(d / "target.txt");
        write_file(d / ".part", "loser-bytes");
        PublishResult r = za::atomic_publish::publish_no_replace(
            d.string(), ".part", "target.txt", 11, hex_of("loser-bytes"));
        if (r.err != EEXIST || r.stage != "renameat2_noreplace" || r.renamed) { err = "expected EEXIST got " + std::to_string(r.err) + " " + r.stage; return; }
        if (read_file(d / "target.txt") != "winner-bytes" || sha256_path(d / "target.txt") != before_sha) { err = "target modified"; return; }
        if (!fs::exists(d / ".part") || read_file(d / ".part") != "loser-bytes") { err = "part missing or modified"; return; }
        // .part is reusable for a next candidate name.
        PublishResult r2 = za::atomic_publish::publish_no_replace(
            d.string(), ".part", "target (2).txt", 11, hex_of("loser-bytes"));
        if (r2.err != 0 || read_file(d / "target (2).txt") != "loser-bytes" || read_file(d / "target.txt") != "winner-bytes") {
            err = "reuse of .part for next candidate failed";
        }
    });

    run_test("A_3_A_4_concurrent_competition_loser_retries_unique_both_preserved", [](const fs::path& d, std::string& err) {
        for (int round = 0; round < 40; ++round) {
            std::string c1 = "alpha-content-" + std::to_string(round);
            std::string c2 = "beta-content-" + std::to_string(round);
            write_file(d / "p1.part", c1);
            write_file(d / "p2.part", c2);
            std::atomic<int> ready{0};
            std::atomic<bool> go{false};
            PublishResult r1{}, r2{};
            std::thread t1([&] {
                ready.fetch_add(1); while (!go.load()) {}
                r1 = za::atomic_publish::publish_no_replace(d.string(), "p1.part", "shared.bin", c1.size(), hex_of(c1));
            });
            std::thread t2([&] {
                ready.fetch_add(1); while (!go.load()) {}
                r2 = za::atomic_publish::publish_no_replace(d.string(), "p2.part", "shared.bin", c2.size(), hex_of(c2));
            });
            while (ready.load() < 2) {}
            go.store(true);
            t1.join(); t2.join();
            int ok_count = (r1.err == 0 ? 1 : 0) + (r2.err == 0 ? 1 : 0);
            int eexist_count = (r1.err == EEXIST ? 1 : 0) + (r2.err == EEXIST ? 1 : 0);
            if (ok_count != 1 || eexist_count != 1) { err = "expected exactly 1 success and 1 EEXIST per round"; return; }
            // Loser retries a fresh candidate with its retained .part and succeeds.
            const std::string& loser_content = (r1.err == EEXIST) ? c1 : c2;
            fs::path loser_part = d / ((r1.err == EEXIST) ? "p1.part" : "p2.part");
            PublishResult rr = za::atomic_publish::publish_no_replace(
                d.string(), loser_part.filename().string(), "loser-" + std::to_string(round) + ".bin",
                loser_content.size(), hex_of(loser_content));
            if (rr.err != 0) { err = "loser retry failed errno=" + std::to_string(rr.err); return; }
            std::string shared = read_file(d / "shared.bin");
            std::string loser_final = read_file(d / ("loser-" + std::to_string(round) + ".bin"));
            bool pair_ok = (shared == c1 && loser_final == c2) || (shared == c2 && loser_final == c1);
            if (!pair_ok) { err = "final two files content mismatch with respective sources"; return; }
            std::filesystem::remove(d / "shared.bin");
        }
    });

    run_test("A_5_target_symlink_or_directory_not_followed_or_overwritten", [](const fs::path& d, std::string& err) {
        fs::path outside = d / "outside_secret.txt";
        write_file(outside, "outside-secret");
        std::string outside_sha = sha256_path(outside);
        fs::create_directory(d / "real_target_dir");
        std::filesystem::create_symlink(outside, d / "sym_target");

        write_file(d / ".part", "candidate");
        PublishResult rs = za::atomic_publish::publish_no_replace(
            d.string(), ".part", "sym_target", 9, hex_of("candidate"));
        if (rs.err != EEXIST) { err = "symlink target expected EEXIST got " + std::to_string(rs.err); return; }
        if (!std::filesystem::is_symlink(fs::symlink_status(d / "sym_target")) || read_file(outside) != "outside-secret" ||
            sha256_path(outside) != outside_sha) {
            err = "symlink followed or outside target modified"; return;
        }
        PublishResult rd = za::atomic_publish::publish_no_replace(
            d.string(), ".part", "real_target_dir", 9, hex_of("candidate"));
        if (rd.err == 0 || !fs::is_directory(d / "real_target_dir") || read_file(d / ".part") != "candidate") {
            err = "directory target modified or part missing (errno=" + std::to_string(rd.err) + ")"; return;
        }
    });

    run_test("A_6_invalid_basenames_rejected_before_syscall", [](const fs::path& d, std::string& err) {
        write_file(d / ".part", "payload");
        std::vector<std::string> bad = {"", ".", "..", "a/b", "../x", "sub\\x", "a\nb", "a\tb", "a\x01z", std::string("a\0b", 3), std::string(256, 'x')};
        int rename_calls = 0;
        for (const auto& name : bad) {
            rename_calls = 0;
            // Use scoped ops wrapper via HookScope local inside iteration
            HookScope hs;
            hs.h.on_rename = [&rename_calls](int a, const char* b, int c, const char* e) {
                (void)a; (void)b; (void)c; (void)e; rename_calls++; errno = EPERM; return -1L;
            };
            PublishResult r = za::atomic_publish::publish_no_replace(d.string(), ".part", name, 7, hex_of("payload"), hs.ops);
            if (r.err == 0 || r.stage.rfind("validate_", 0) != 0 || rename_calls != 0) {
                err = "invalid name not rejected pre-syscall stage=" + r.stage + " calls=" + std::to_string(rename_calls); return;
            }
            // Also invalid source basename (e.g. contains slash)
        }
        for (const std::string& bsrc : std::vector<std::string>{"sub/.part", "..", ""}) {
            rename_calls = 0;
            HookScope hs;
            hs.h.on_rename = [&rename_calls](int, const char*, int, const char*) { rename_calls++; return -1L; };
            PublishResult r = za::atomic_publish::publish_no_replace(d.string(), bsrc, "ok.txt", 7, hex_of("payload"), hs.ops);
            if (r.err == 0 || rename_calls != 0) { err = "invalid source basename reached syscall"; return; }
        }
        if (!fs::exists(d / ".part") || fs::exists(d / "ok.txt")) err = "filesystem state changed on invalid basename";
    });

    run_test("A_7_parent_symlink_component_and_traversal_fail_closed", [](const fs::path& d, std::string& err) {
        fs::create_directory(d / "real_dir");
        write_file(d / "real_dir/.part", "data");
        std::filesystem::create_symlink(d / "real_dir", d / "link_dir");
        HookScope hs;
        int calls = 0;
        hs.h.on_rename = [&](int, const char*, int, const char*) { calls++; return -1L; };
        PublishResult r1 = za::atomic_publish::publish_no_replace(
            (d / "link_dir").string(), ".part", "out.txt", 4, hex_of("data"), hs.ops);
        if ((r1.err != ELOOP && r1.err != ENOTDIR) || r1.stage != "open_parent_walk" || calls != 0 || fs::exists(d / "real_dir/out.txt")) {
            err = "symlink parent accepted or wrong errno: " + std::to_string(r1.err) + " stage=" + r1.stage; return;
        }
        PublishResult r2 = za::atomic_publish::publish_no_replace(
            (d / "real_dir/../real_dir").string(), ".part", "out.txt", 4, hex_of("data"), hs.ops);
        if (r2.err == 0 || calls != 0) { err = "dot-dot parent path accepted"; return; }
    });

    run_test("A_source_symlink_or_nonregular_part_rejected", [](const fs::path& d, std::string& err) {
        write_file(d / "secret.txt", "secret");
        std::filesystem::create_symlink(d / "secret.txt", d / "sym.part");
        PublishResult r = za::atomic_publish::publish_no_replace(d.string(), "sym.part", "out", 6, hex_of("secret"));
        if (r.err != ELOOP || fs::exists(d / "out") || read_file(d / "secret.txt") != "secret") {
            err = "symlink .part not rejected with ELOOP: " + std::to_string(r.err); return;
        }
        fs::create_directory(d / "dir.part");
        PublishResult r2 = za::atomic_publish::publish_no_replace(d.string(), "dir.part", "out2", 0, hex_of(""));
        if (r2.err == 0 || fs::exists(d / "out2")) { err = "directory .part accepted"; }
    });

    // Fault-injection matrix for syscall / filesystem / permission / unsupported / unknown errnos.
    struct ErrnoCase { const char* name; int err; };
    std::vector<ErrnoCase> err_cases = {
        {"ENOSYS", ENOSYS}, {"EINVAL", EINVAL}, {"EPERM", EPERM}, {"EACCES", EACCES},
        {"EXDEV", EXDEV}, {"EOPNOTSUPP", EOPNOTSUPP}, {"EIO_unknown", EIO}, {"ENOTTY_unknown", ENOTTY}, {"ESTALE_unknown", ESTALE},
    };
    for (const auto& ec : err_cases) {
        run_test(std::string("A_errno_") + ec.name + "_preserved_fail_closed", [ec](const fs::path& d, std::string& err) {
            write_file(d / "keep_target.txt", "existing");
            write_file(d / ".part", "part-bytes");
            HookScope hs;
            hs.h.on_rename = [ec](int, const char*, int, const char*) -> long { errno = ec.err; return -1L; };
            PublishResult r = za::atomic_publish::publish_no_replace(d.string(), ".part", "keep_target.txt", 10, hex_of("part-bytes"), hs.ops);
            PublishResult r_new = za::atomic_publish::publish_no_replace(d.string(), ".part", "new_target.txt", 10, hex_of("part-bytes"), hs.ops);
            if (r.err != ec.err || r_new.err != ec.err || r.stage != "renameat2_noreplace" || r_new.renamed) {
                err = "errno not preserved: got " + std::to_string(r.err); return;
            }
            if (read_file(d / "keep_target.txt") != "existing" || fs::exists(d / "new_target.txt") ||
                read_file(d / ".part") != "part-bytes") {
                err = "data changed on injected errno";
            }
        });
    }

    run_test("A_fsync_source_failure_blocks_publish", [](const fs::path& d, std::string& err) {
        write_file(d / ".part", "data");
        HookScope hs;
        int src_fd = -1;
        hs.h.on_openat_file = [&](int dirfd, const char* p) -> int {
            int fd = default_ops().openat_ro_nofollow(dirfd, p);
            if (std::string(p) == ".part") src_fd = fd;
            return fd;
        };
        hs.h.on_fsync = [&](int fd) -> int {
            if (fd == src_fd) { errno = EIO; return -1; }
            return default_ops().fsync_fd(fd);
        };
        PublishResult r = za::atomic_publish::publish_no_replace(d.string(), ".part", "out.txt", 4, hex_of("data"), hs.ops);
        if (r.err != EIO || r.stage != "fsync_source" || r.renamed || fs::exists(d / "out.txt") || read_file(d / ".part") != "data") {
            err = "source fsync failure not handled correctly stage=" + r.stage;
        }
    });

    run_test("A_size_and_hash_mismatch_never_publish", [](const fs::path& d, std::string& err) {
        write_file(d / ".part", "data");
        HookScope hs;
        int calls = 0;
        hs.h.on_rename = [&](int, const char*, int, const char*) { calls++; return -1L; };
        PublishResult r1 = za::atomic_publish::publish_no_replace(d.string(), ".part", "out1", 999, hex_of("data"), hs.ops);
        PublishResult r2 = za::atomic_publish::publish_no_replace(d.string(), ".part", "out2", 4, std::string(64, '0'), hs.ops);
        if (r1.err == 0 || r1.stage != "verify_source_size" || r2.err == 0 || r2.stage != "verify_source_sha256" || calls != 0 ||
            fs::exists(d / "out1") || fs::exists(d / "out2") || read_file(d / ".part") != "data") {
            err = "size/hash mismatch failed to block publication";
        }
    });

    run_test("A_post_publish_dir_fsync_failure_retains_target_uncertain", [](const fs::path& d, std::string& err) {
        write_file(d / ".part", "durable-bytes");
        HookScope hs;
        int dir_fd = -1;
        hs.h.on_openat_dir = [&](int parent, const char* p) -> int {
            int fd = default_ops().openat_ro_dir(parent, p);
            dir_fd = fd;  // last dir opened is the target directory itself
            return fd;
        };
        hs.h.on_fsync = [&](int fd) -> int {
            if (fd == dir_fd) { errno = EIO; return -1; }
            return default_ops().fsync_fd(fd);
        };
        // open_parent_walk keeps the final target directory fd open until publish_no_replace returns.
        PublishResult r = za::atomic_publish::publish_no_replace(d.string(), ".part", "out.txt", 13, hex_of("durable-bytes"), hs.ops);
        if (r.stage != "fsync_directory_post_publish" || !r.renamed || r.err != EIO) {
            err = "unexpected failure stage=" + r.stage + " err=" + std::to_string(r.err); return;
        }
        if (read_file(d / "out.txt") != "durable-bytes" || fs::exists(d / ".part")) {
            err = "published target was deleted or .part not renamed";
        }
    });


    // -------------------------------------------------------------------------
    // ZA-B1-IMPLEMENT-001-FIX-003 deterministic TOCTOU / identity-binding tests
    // -------------------------------------------------------------------------

    run_test("FIX003_D_rename_window_swap_foreign_restored_no_replace_not_published", [](const fs::path& d, std::string& err) {
        const std::string a_bytes = "original-A-payload";
        const std::string b_bytes = "foreign-B-content-different";
        write_file(d / ".part", a_bytes);
        struct stat sta{};
        if (::stat((d / ".part").c_str(), &sta) != 0) { err = "stat A failed"; return; }
        HookScope hs;
        int rename_calls = 0;
        uint64_t b_ino = 0, b_dev = 0;
        hs.h.on_rename = [&](int olddir, const char* oldn, int newdir, const char* newn) -> long {
            rename_calls++;
            if (rename_calls == 1) {
                std::error_code ec;
                fs::rename(d / ".part", d / "A_saved_by_adversary", ec);
                if (ec) { err = "adversary rename A failed"; return -1L; }
                write_file(d / ".part", b_bytes);
                struct stat stb{};
                ::stat((d / ".part").c_str(), &stb);
                b_dev = static_cast<uint64_t>(stb.st_dev);
                b_ino = static_cast<uint64_t>(stb.st_ino);
            }
            return default_ops().rename_noreplace(olddir, oldn, newdir, newn);
        };
        PublishResult r = za::atomic_publish::publish_no_replace(
            d.string(), ".part", "target.txt", static_cast<int64_t>(a_bytes.size()), hex_of(a_bytes), hs.ops);
        if (r.err == 0 || r.stage != "verify_target_identity_foreign_restored" || !r.renamed || rename_calls != 2) {
            err = "expected foreign-restored fail result; got stage=" + r.stage + " err=" + std::to_string(r.err) + " calls=" + std::to_string(rename_calls);
            return;
        }
        if (fs::exists(d / "target.txt")) { err = "foreign inode remained published at target.txt"; return; }
        struct stat st_now_b{}, st_now_a{};
        if (::stat((d / ".part").c_str(), &st_now_b) != 0 || static_cast<uint64_t>(st_now_b.st_ino) != b_ino ||
            static_cast<uint64_t>(st_now_b.st_dev) != b_dev) {
            err = "foreign B not back at original source path with original inode"; return;
        }
        if (read_file(d / ".part") != b_bytes || sha256_path(d / ".part") != hex_of(b_bytes)) {
            err = "foreign B bytes/SHA changed"; return;
        }
        if (::stat((d / "A_saved_by_adversary").c_str(), &st_now_a) != 0 ||
            static_cast<uint64_t>(st_now_a.st_ino) != static_cast<uint64_t>(sta.st_ino) ||
            read_file(d / "A_saved_by_adversary") != a_bytes) {
            err = "original A lost, moved or content-changed"; return;
        }
        int entries = 0;
        for (const auto& e : fs::directory_iterator(d)) { (void)e; entries++; }
        if (entries != 2) { err = "unexpected extra filesystem entries: " + std::to_string(entries); return; }
        g_current_evidence = "{\"a_inode\":" + std::to_string(sta.st_ino) + ",\"a_sha256\":\"" + hex_of(a_bytes) +
            "\",\"b_inode\":" + std::to_string(b_ino) + ",\"b_restored_at_original_source\":true,\"target_vacant\":true,\"b_sha256\":\"" + hex_of(b_bytes) + "\"}";
    });

    run_test("FIX003_D_rename_swap_restore_blocked_never_overwrites_or_deletes_any_file", [](const fs::path& d, std::string& err) {
        const std::string a_bytes = "orig-A-data";
        const std::string b_bytes = "foreign-B-preserved";
        const std::string c_bytes = "third-C-at-source";
        write_file(d / ".part", a_bytes);
        HookScope hs;
        int rename_calls = 0;
        uint64_t b_ino = 0, c_ino = 0;
        hs.h.on_rename = [&](int olddir, const char* oldn, int newdir, const char* newn) -> long {
            rename_calls++;
            if (rename_calls == 1) {
                std::error_code ec;
                fs::rename(d / ".part", d / "A_saved", ec);
                write_file(d / ".part", b_bytes);
                struct stat stb{}; ::stat((d / ".part").c_str(), &stb);
                b_ino = static_cast<uint64_t>(stb.st_ino);
            } else if (rename_calls == 2) {
                write_file(d / ".part", c_bytes);
                struct stat stc{}; ::stat((d / ".part").c_str(), &stc);
                c_ino = static_cast<uint64_t>(stc.st_ino);
            }
            return default_ops().rename_noreplace(olddir, oldn, newdir, newn);
        };
        PublishResult r = za::atomic_publish::publish_no_replace(
            d.string(), ".part", "target.txt", static_cast<int64_t>(a_bytes.size()), hex_of(a_bytes), hs.ops);
        if (r.stage != "verify_target_identity_foreign_preserved_no_delete" || r.err != EIO || !r.renamed || rename_calls != 2) {
            err = "unexpected stage/err on blocked restore: " + r.stage + " err=" + std::to_string(r.err);
            return;
        }
        struct stat sb{}, sc{}, sa{};
        ::stat((d / "target.txt").c_str(), &sb);
        ::stat((d / ".part").c_str(), &sc);
        ::stat((d / "A_saved").c_str(), &sa);
        if (static_cast<uint64_t>(sb.st_ino) != b_ino || read_file(d / "target.txt") != b_bytes) {
            err = "foreign B deleted, overwritten or modified"; return;
        }
        if (static_cast<uint64_t>(sc.st_ino) != c_ino || read_file(d / ".part") != c_bytes) {
            err = "third file C overwritten by restore"; return;
        }
        if (read_file(d / "A_saved") != a_bytes || sa.st_size != static_cast<off_t>(a_bytes.size())) {
            err = "original A lost or modified"; return;
        }
        g_current_evidence = "{\"b_preserved_at_target\":true,\"b_ino\":" + std::to_string(b_ino) +
            ",\"c_preserved_at_source\":true,\"c_ino\":" + std::to_string(c_ino) + ",\"a_preserved_aside\":true,\"b_sha256\":\"" + hex_of(b_bytes) +
            "\",\"c_sha256\":\"" + hex_of(c_bytes) + "\"}";
    });

    run_test("FIX003_A_exclusive_create_fstat_binds_open_fd_not_swapped_path", [](const fs::path& d, std::string& err) {
        za::atomic_publish::CreateFdResult cr = za::atomic_publish::create_part_exclusive_fd(d.string(), ".part");
        if (cr.fd < 0) { err = "exclusive create failed"; return; }
        struct stat orig_path_st{};
        ::stat((d / ".part").c_str(), &orig_path_st);
        if (cr.dev != (uint64_t)orig_path_st.st_dev || cr.ino != (uint64_t)orig_path_st.st_ino) {
            default_ops().close_fd(cr.fd); err = "create fstat not matching created inode"; return;
        }
        ::unlink((d / ".part").c_str());
        write_file(d / ".part", "foreign-B-at-same-path");
        za::atomic_publish::FdStatInfo fd_st = za::atomic_publish::fstat_fd_info(cr.fd, default_ops());
        za::atomic_publish::CreateFdResult second = za::atomic_publish::create_part_exclusive_fd(d.string(), ".part");
        const std::string tag = "fd-written-A";
        ssize_t wn = default_ops().write_fd(cr.fd, tag.data(), tag.size());
        std::string rbuf(64, '\0');
        ssize_t rn = wn == static_cast<ssize_t>(tag.size()) ? default_ops().pread_fd(cr.fd, rbuf.data(), tag.size(), 0) : -1;
        bool fd_write_ok = (wn == static_cast<ssize_t>(tag.size()) && rn == wn && rbuf.compare(0, tag.size(), tag) == 0);
        default_ops().close_fd(cr.fd);
        default_ops().close_fd(second.fd);
        if (!fd_write_ok) { err = "write/pread on held original fd failed"; return; }
        if (fd_st.dev != cr.dev || fd_st.ino != cr.ino || fd_st.nlink != 0) {
            err = "open fd fstat did not stay bound to original inode (nlink expected 0 on host FS)"; return;
        }
        if (second.fd != -1 || second.err != EEXIST) { err = "second exclusive create did not fail EEXIST"; return; }
        if (read_file(d / ".part") != "foreign-B-at-same-path") { err = "foreign B at path modified"; return; }
        g_current_evidence = "{\"original_fd_dev\":" + std::to_string(cr.dev) + ",\"original_fd_ino\":" + std::to_string(cr.ino) +
            ",\"original_fd_nlink_after_unlink\":" + std::to_string(fd_st.nlink) + ",\"second_excl_errno\":" + std::to_string(second.err) +
            ",\"foreign_b_unmodified\":true}";
    });

    run_test("FIX003_B_retire_swap_inside_claim_rename_restores_foreign_no_delete", [](const fs::path& d, std::string& err) {
        const std::string a_bytes = "owned-A-payload-123";
        const std::string b_bytes = "foreign-B-bytes-replacement";
        write_file(d / ".part", a_bytes);
        struct stat sa{}; ::stat((d / ".part").c_str(), &sa);
        std::string asha = sha256_path(d / ".part");
        HookScope hs;
        int rename_calls = 0;
        uint64_t b_ino = 0; time_t b_mtime = 0;
        hs.h.on_rename = [&](int olddir, const char* oldn, int newdir, const char* newn) -> long {
            rename_calls++;
            if (rename_calls == 1) {
                std::error_code ec;
                fs::rename(d / ".part", d / "A_moved_by_adversary", ec);
                write_file(d / ".part", b_bytes);
                struct stat sb{}; ::stat((d / ".part").c_str(), &sb);
                b_ino = static_cast<uint64_t>(sb.st_ino);
                b_mtime = sb.st_mtime;
            }
            return default_ops().rename_noreplace(olddir, oldn, newdir, newn);
        };
        za::atomic_publish::RetireResult res = za::atomic_publish::retire_owned_part_quarantine(
            d.string(), ".part", ".zichuan-retire-quarantine", "tok001",
            static_cast<uint64_t>(sa.st_dev), static_cast<uint64_t>(sa.st_ino), sa.st_size, asha, hs.ops);
        struct stat sb_now{}; ::stat((d / ".part").c_str(), &sb_now);
        if (res.status != za::atomic_publish::RETIRE_FOREIGN_RESTORED_NO_DELETE || !res.restored || rename_calls != 2) {
            err = "expected foreign restored status, got status=" + std::to_string(res.status) + " stage=" + res.stage; return;
        }
        if (static_cast<uint64_t>(sb_now.st_ino) != b_ino || static_cast<time_t>(sb_now.st_mtime) != b_mtime ||
            read_file(d / ".part") != b_bytes || sha256_path(d / ".part") != hex_of(b_bytes)) {
            err = "foreign replacement at original path changed inode/mtime/bytes/SHA"; return;
        }
        if (!fs::exists(d / "A_moved_by_adversary") || read_file(d / "A_moved_by_adversary") != a_bytes) {
            err = "original A not preserved"; return;
        }
        if (fs::exists(d / ".zichuan-retire-quarantine")) { err = "empty quarantine dir should be removed"; return; }
        g_current_evidence = "{\"b_ino\":" + std::to_string(b_ino) + ",\"b_restored_at_original_part\":true,\"b_mtime_preserved\":true,\"b_sha256\":\"" +
            hex_of(b_bytes) + "\",\"a_preserved_aside\":true,\"nothing_deleted\":true}";
    });

    run_test("FIX003_B_retire_ok_never_unlinks_file_created_at_public_path_after_claim", [](const fs::path& d, std::string& err) {
        const std::string a_bytes = "owned-cleanable-A";
        write_file(d / ".part", a_bytes);
        write_file(d / "foreign.part", "unrelated-foreign-stale-part");
        struct stat sa{}; ::stat((d / ".part").c_str(), &sa);
        std::string asha = sha256_path(d / ".part");
        HookScope hs;
        uint64_t c_ino = 0; time_t c_mtime = 0;
        hs.h.on_rename = [&](int olddir, const char* oldn, int newdir, const char* newn) -> long {
            long rc = default_ops().rename_noreplace(olddir, oldn, newdir, newn);
            if (rc == 0) {
                write_file(d / ".part", "brand-new-C-created-after-quarantine-claim");
                struct stat sc{}; ::stat((d / ".part").c_str(), &sc);
                c_ino = static_cast<uint64_t>(sc.st_ino);
                c_mtime = sc.st_mtime;
            }
            return rc;
        };
        za::atomic_publish::RetireResult res = za::atomic_publish::retire_owned_part_quarantine(
            d.string(), ".part", ".zichuan-retire-quarantine", "tok002",
            static_cast<uint64_t>(sa.st_dev), static_cast<uint64_t>(sa.st_ino), sa.st_size, asha, hs.ops);
        struct stat sc_now{}; ::stat((d / ".part").c_str(), &sc_now);
        if (res.status != za::atomic_publish::RETIRE_OK) {
            err = "expected RETIRE_OK, got status=" + std::to_string(res.status); return;
        }
        if (static_cast<uint64_t>(sc_now.st_ino) != c_ino || static_cast<time_t>(sc_now.st_mtime) != c_mtime ||
            read_file(d / ".part") != "brand-new-C-created-after-quarantine-claim") {
            err = "public file C created after claim was unlinked or modified (public path unlink bug)"; return;
        }
        if (read_file(d / "foreign.part") != "unrelated-foreign-stale-part") { err = "foreign .part touched"; return; }
        if (fs::exists(d / ".zichuan-retire-quarantine")) { err = "empty quarantine dir left behind"; return; }
        g_current_evidence = "{\"retire_status\":" + std::to_string(res.status) + ",\"c_inode_at_public_part\":" + std::to_string(c_ino) +
            ",\"c_preserved_untouched\":true,\"foreign_part_untouched\":true,\"public_path_never_unlinked\":true}";
    });

    run_test("FIX003_E_same_dev_ino_collision_different_content_refused_zero_move", [](const fs::path& d, std::string& err) {
        const std::string a_bytes = "owned-A-fixed-length-000";
        const std::string b_bytes = "replaced-B-fixed-length";
        write_file(d / ".part", a_bytes);
        struct stat sa{}; ::stat((d / ".part").c_str(), &sa);
        std::string asha = sha256_path(d / ".part");
        write_file(d / ".part", b_bytes);
        struct stat sb{}; ::stat((d / ".part").c_str(), &sb);
        if (sb.st_dev != sa.st_dev || sb.st_ino != sa.st_ino) { err = "setup failed: in-place overwrite changed inode"; return; }
        time_t b_mtime = sb.st_mtime;
        za::atomic_publish::RetireResult res = za::atomic_publish::retire_owned_part_quarantine(
            d.string(), ".part", ".zichuan-retire-quarantine", "tok003",
            static_cast<uint64_t>(sb.st_dev), static_cast<uint64_t>(sb.st_ino), sa.st_size, asha, default_ops());
        struct stat sb_after{}; ::stat((d / ".part").c_str(), &sb_after);
        if (res.status != za::atomic_publish::RETIRE_FAILED_NO_TOUCH) {
            err = "retire wrongly succeeded on dev/ino collision with different SHA; status=" + std::to_string(res.status); return;
        }
        if (read_file(d / ".part") != b_bytes || sha256_path(d / ".part") != hex_of(b_bytes) ||
            static_cast<uint64_t>(sb_after.st_ino) != static_cast<uint64_t>(sb.st_ino) || sb_after.st_mtime != b_mtime) {
            err = "replacement B bytes/inode/mtime changed after refused retire"; return;
        }
        if (fs::exists(d / ".zichuan-retire-quarantine")) { err = "zero-move expected: quarantine dir should not exist"; return; }
        g_current_evidence = "{\"same_dev_ino\":true,\"b_ino\":" + std::to_string(sb.st_ino) +
            ",\"b_preserved_at_original_part\":true,\"b_sha256\":\"" + hex_of(b_bytes) + "\",\"refused_status\":" + std::to_string(res.status) + "}";
    });

    // Emit summary JSON with O_EXCL-like exclusive creation.
    int outfd = open(argv[1], O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (outfd < 0) {
        std::cerr << "cannot create summary exclusively: " << argv[1] << std::endl;
        return 3;
    }
    int passed = 0;
    for (const auto& r : records) if (r.passed) passed++;
    std::ostringstream js;
    js << "{\n  \"schema_version\": \"za-b1-native-host-1\",\n  \"evidence_level\": \"Host C++ syscall and fault-injection tests (not Android FUSE)\",\n"
       << "  \"total\": " << records.size() << ",\n  \"passed\": " << passed << ",\n  \"failed\": " << (records.size() - passed)
       << ",\n  \"all_passed\": " << (passed == static_cast<int>(records.size()) ? "true" : "false") << ",\n  \"cases\": [\n";
    for (size_t i = 0; i < records.size(); ++i) {
        auto esc = [](const std::string& s) {
            std::string o;
            for (char c : s) {
                if (c == '"' || c == '\\') { o.push_back('\\'); o.push_back(c); }
                else if (static_cast<unsigned char>(c) < 0x20) { o += ' '; }
                else o.push_back(c);
            }
            return o;
        };
        js << "    {\"id\": \"" << esc(records[i].id) << "\", \"passed\": " << (records[i].passed ? "true" : "false")
           << ", \"detail\": \"" << esc(records[i].detail) << "\", \"evidence\": \"" << esc(records[i].evidence) << "\"}" << (i + 1 < records.size() ? "," : "") << "\n";
    }
    js << "  ]\n}\n";
    std::string out_str = js.str();
    size_t woff = 0;
    while (woff < out_str.size()) {
        ssize_t wn = write(outfd, out_str.data() + woff, out_str.size() - woff);
        if (wn <= 0) { close(outfd); std::cerr << "summary write failed\n"; return 3; }
        woff += static_cast<size_t>(wn);
    }
    close(outfd);

    std::cout << "NATIVE HOST TESTS: " << passed << "/" << records.size() << " passed\n";
    return passed == static_cast<int>(records.size()) ? 0 : 1;
}
