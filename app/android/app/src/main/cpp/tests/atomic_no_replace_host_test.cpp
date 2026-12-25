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
};

std::vector<CaseRecord> records;
std::mutex records_mu;

void record_case(const std::string& id, bool passed, const std::string& detail = "") {
    std::lock_guard<std::mutex> lk(records_mu);
    records.push_back({id, passed, detail});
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
    try {
        body(tmp.path, err);
        record_case(id, err.empty(), err);
    } catch (const std::exception& e) {
        record_case(id, false, std::string("exception: ") + e.what());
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
           << ", \"detail\": \"" << esc(records[i].detail) << "\"}" << (i + 1 < records.size() ? "," : "") << "\n";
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
