#!/usr/bin/env bash
# Build the real "old Ubuntu base + new DSH/Node engine" combination and prove
# that the engine runs while the user's system stays byte-identical.
#
#   runtime/tools/compat_smoke.sh --old <2.3.0 rootfs> --new <2.4.1 rootfs> --work <dir>
#   runtime/tools/compat_smoke.sh ... --runner chroot     # CI: run inside the merged rootfs
#   runtime/tools/compat_smoke.sh ... --no-exec          # only merge + digest
#
# The merge is exactly what the installer does: replace ENGINE_PATHS, touch nothing
# else. Commands run inside the merged rootfs through chroot (plus qemu-user binfmt
# when the host cannot execute aarch64 natively); running them from the host would
# resolve /opt/... against the host and prove nothing.
#
# Not a substitute for a phone: it covers loader, Node, npm, pnpm, DSH CLI and
# Python, plus data integrity. Web Host, bridge and native plugins are covered by
# the on-device acceptance run.
set -euo pipefail

HERE="$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RTBUILD="$HERE/../lib/rtbuild.py"
OLD="" NEW="" WORK="" RUNNER="none"

usage() { echo "usage: $0 --old <rootfs> --new <rootfs> --work <dir> [--runner chroot|none]" >&2; exit 2; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --old) OLD="$2"; shift 2 ;;
    --new) NEW="$2"; shift 2 ;;
    --work) WORK="$2"; shift 2 ;;
    --runner) RUNNER="$2"; shift 2 ;;
    --no-exec) RUNNER="none"; shift ;;
    -h|--help) usage ;;
    *) echo "unknown argument: $1" >&2; usage ;;
  esac
done
[[ -n "$OLD" && -n "$NEW" && -n "$WORK" ]] || usage
[[ -d "$OLD" && -d "$NEW" ]] || { echo "rootfs trees missing" >&2; exit 2; }

mapfile -t ENGINE_PATHS < <(python3 -I - "$RTBUILD" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("rtbuild", sys.argv[1])
module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
print("\n".join(module.ENGINE_PATHS))
PY
)

MERGED="$WORK/merged"
rm -rf "$MERGED"
mkdir -p "$MERGED"
echo "[compat] copying the installed system (hard links, nothing written through them)"
cp -al "$OLD/." "$MERGED/"

echo "[compat] replacing only ENGINE_PATHS with the new build"
for path in "${ENGINE_PATHS[@]}"; do
  rm -rf "$MERGED/$path"
  if [[ -e "$NEW/$path" || -L "$NEW/$path" ]]; then
    mkdir -p "$(dirname "$MERGED/$path")"
    cp -a "$NEW/$path" "$MERGED/$path"
  fi
done

exclude_args=()
for path in "${ENGINE_PATHS[@]}"; do exclude_args+=(--exclude "$path"); done
digest() { python3 -I "$HERE/tree_digest.py" "$1" "${exclude_args[@]}"; }

echo "[compat] digesting user-owned subtrees"
before="$(digest "$OLD")"
merged_before="$(digest "$MERGED")"
if [[ "$before" != "$merged_before" ]]; then
  echo "[compat] FAIL: the merge changed user data ($before -> $merged_before)" >&2
  exit 1
fi
echo "[compat] user data unchanged after merge: $merged_before"

if [[ "$RUNNER" == "none" ]]; then
  echo "[compat] no execution requested; merge and data integrity only"
  exit 0
fi
if [[ "$RUNNER" != "chroot" ]]; then
  echo "[compat] unknown runner: $RUNNER" >&2
  exit 2
fi

# The runner is chroot, not proot: proot 5.4 does not translate statx(), so every
# stat()/realpath() inside it lands on the *host* filesystem. Node then reports
# "Cannot find module /opt/node/..." although the file is right there. chroot uses
# the real kernel, and qemu-user binfmt makes the arm64 binaries execute on x86_64.
if [[ "$(uname -m)" != "aarch64" && ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]]; then
  echo "[compat] FAIL: no qemu-aarch64 binfmt handler; install qemu-user-static" >&2
  exit 1
fi
CHROOT="$(command -v chroot || echo /usr/sbin/chroot)"
SUDO=""
if [[ "$(id -u)" != "0" ]]; then
  SUDO="sudo -n"
  $SUDO true 2>/dev/null || { echo "[compat] FAIL: chroot needs root or passwordless sudo" >&2; exit 1; }
fi

run_in_root() {
  # chroot makes the merged tree "/" so the dsh shim's absolute paths are real.
  # Caches are redirected to /tmp and bytecode writing is off so that a run cannot
  # be mistaken for a user-data change: the first python start otherwise drops
  # ~250 __pycache__/*.pyc files under /opt/python. HOME stays /root because that
  # is what the app uses.
  $SUDO "$CHROOT" "$MERGED" /usr/bin/env -i \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    HOME=/root TERM=dumb LANG=C \
    NODE_DISABLE_COMPILE_CACHE=1 PYTHONDONTWRITEBYTECODE=1 \
    npm_config_cache=/tmp/.npm XDG_CACHE_HOME=/tmp/.cache \
    /bin/sh -c "$1"
}

echo "[compat] running inside the merged rootfs (chroot)"
run_in_root 'node --version'
run_in_root 'npm --version'
run_in_root 'pnpm --version'
run_in_root 'dsh --version'
run_in_root 'python3 --version'
run_in_root 'python3 -m pip --version'

after="$(digest "$MERGED")"
if [[ "$after" != "$merged_before" ]]; then
  echo "[compat] FAIL: running the engine changed user data ($merged_before -> $after)" >&2
  exit 1
fi
echo "[compat] user data still unchanged after running: $after"
echo "[compat] PASS: new engine runs on the old base; /usr, /var/lib/dpkg, /opt/python and /root unchanged"
