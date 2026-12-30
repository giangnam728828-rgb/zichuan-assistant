#!/usr/bin/env bash
# T4-1 real Oniro ARM64 OpenHarmony Emulator on native ARM64 Linux runner (ubuntu-24.04-arm).
# Uses a pre-started persistent x86_64 hdc server under qemu-x86_64 so client commands never
# rely on execve spawning (which fails on aarch64 hosts without binfmt_misc).
set -uo pipefail

SOURCE_SHA="2e7f4fe807c172395c43503135e7789500e84e48"
ROOT="$GITHUB_WORKSPACE/product"
DRIVERS="$RUNNER_TEMP/drivers"
E="$RUNNER_TEMP/za-t4-emulator-evidence"
IMG_URL="https://github.com/eclipse-oniro4openharmony/device_board_oniro/releases/download/v7.0.7/oniro_emulator_arm64.zip"
IMG_SHA256="8f7b373fc3068bb37ab3cc09fa1b2661bee9434503c5e53afba47fcabecafcb3"
IMG_BYTES="951605156"
SDK_URL="https://repo.huaweicloud.com/openharmony/os/7.0-Release/ohos-sdk-windows_linux-public_20260829.tar.gz"
SDK_SHA256="6bf6ae1efe8de0e8bd15ddbd7fac58bcb54d9620262a541b9b219439317a4c42"

mkdir -p "$E"/{source,environment,inputs,build,signing,runtime/screenshots,scripts}
cp "$DRIVERS"/*.py "$DRIVERS"/*.sh "$E/scripts/" 2>/dev/null || true

NOW0=$(date -u +%FT%TZ)
{
  echo "=== start time UTC ==="; echo "$NOW0"
  echo "=== uname -a ==="; uname -a
  echo "=== uname -m ==="; uname -m
  echo "=== lscpu ==="; lscpu
  echo "=== free -h ==="; free -h
  echo "=== df -h ==="; df -h
  echo "=== java -version ==="; java -version 2>&1 || true
  echo "=== python3 --version ==="; python3 --version
  echo "=== node --version ==="; node --version 2>&1 || true
  echo "=== qemu-system-aarch64 --version ==="; qemu-system-aarch64 --version 2>/dev/null || true
  echo "=== ls -l /dev/kvm ==="; ls -l /dev/kvm 2>&1 || true
} > "$E/environment/host-preflight.txt" 2>&1

(cd "$ROOT" && echo "expected=$SOURCE_SHA actual=$(git rev-parse HEAD) tree=$(git rev-parse 'HEAD^{tree}')" && git status) > "$E/source/source-commit.txt" 2>&1
(cd "$ROOT" && git status) > "$E/source/git-status.txt" 2>&1
(cd "$ROOT" && git diff --name-only) > "$E/source/changed-files.txt" 2>&1

sudo apt-get update > "$E/environment/apt-update.log" 2>&1 || true
sudo apt-get install -y --no-install-recommends qemu-system-arm qemu-user file unzip curl python3 net-tools > "$E/environment/apt-install.log" 2>&1 || true
QEMU_AARCH64=$(command -v qemu-system-aarch64 || true)
QEMU_X86_64=$(command -v qemu-x86_64 || find /usr -type f -name qemu-x86_64 2>/dev/null | head -1)
if [[ -z "$QEMU_AARCH64" || ! -x "$QEMU_AARCH64" || -z "$QEMU_X86_64" ]]; then
  echo "Required QEMU binary missing; see apt logs." > "$E/environment/QEMU_INSTALL_FAIL.txt"
  exit 4
fi
{
  "$QEMU_AARCH64" --version 2>&1 || true
  "$QEMU_X86_64" --version 2>&1 || true
  ls -l /dev/kvm 2>&1 || true
} > "$E/environment/qemu-version.txt"

npm install -g @oniroproject/oniro-app@latest > "$E/environment/npm-oniro-app-install.log" 2>&1 || true
{
  echo "oniro-app --version:"; timeout 30 oniro-app --version 2>&1 || true
  echo "Oniro prebuilt release tag: v7.0.7"
  echo "Asset URL: $IMG_URL"
  echo "Expected asset sha256: sha256:$IMG_SHA256"
  echo "Expected asset size: $IMG_BYTES"
} > "$E/environment/oniro-emulator-version.txt" 2>&1

DL="$RUNNER_TEMP/oniro-download"
mkdir -p "$DL"
curl -fL --retry 5 --retry-all-errors --retry-delay 5 -o "$DL/oniro_emulator_arm64.zip" "$IMG_URL" || exit 2
SHA_GOT=$(sha256sum "$DL/oniro_emulator_arm64.zip" | awk '{print $1}')
SIZE_GOT=$(stat -c %s "$DL/oniro_emulator_arm64.zip")
echo "Downloaded image bytes=$SIZE_GOT sha256=$SHA_GOT" | tee -a "$E/environment/oniro-emulator-version.txt"
if [[ "$SHA_GOT" != "$IMG_SHA256" ]]; then
  echo "Image SHA-256 mismatch; refusing to boot unverified image." >> "$E/environment/oniro-emulator-version.txt"
  exit 2
fi
unzip -l "$DL/oniro_emulator_arm64.zip" > "$E/environment/oniro-zip-listing.txt"
EX="$DL/extracted"
mkdir -p "$EX"
unzip -q "$DL/oniro_emulator_arm64.zip" -d "$EX"
RUN_SH=$(find "$EX" -name run.sh -type f | head -1)
IMG_DIR=$(dirname "$(find "$EX" -name Image -type f | head -1)")
chmod +x "$RUN_SH"
cp "$RUN_SH" "$E/environment/run.sh"
(cd "$IMG_DIR" && sha256sum -c SHA256SUMS) > "$E/environment/image-internal-sha256-check.txt" 2>&1 || true
{
  echo "RUN_SH=$RUN_SH"
  echo "IMG_DIR=$IMG_DIR"
  ls -la "$IMG_DIR"
} > "$E/environment/emulator-config.txt"
for f in Image ramdisk.img vendor.img system.img run.sh; do
  if [[ -f "$IMG_DIR/$f" ]]; then sha256sum "$IMG_DIR/$f" >> "$E/environment/emulator-config.txt"; fi
done

# Official OpenHarmony API 26 SDK tar -> extract only linux toolchains (contains hdc + toolchains manifest).
TC="$RUNNER_TEMP/tc-sdk"
mkdir -p "$TC"
curl -fsSL --retry 5 --retry-all-errors --retry-delay 5 -o "$TC/ohos-sdk.tar.gz" "$SDK_URL" || exit 3
curl -fsSL --retry 4 -o "$TC/ohos-sdk.tar.gz.sha256" "$SDK_URL.sha256" || true
TC_SHA=$(sha256sum "$TC/ohos-sdk.tar.gz" | awk '{print $1}')
{
  echo "SDK tarball URL=$SDK_URL"
  echo "Official .sha256=$(cat "$TC/ohos-sdk.tar.gz.sha256" 2>/dev/null || echo unavailable)"
  echo "Downloaded bytes=$(stat -c %s "$TC/ohos-sdk.tar.gz") sha256=$TC_SHA"
} > "$E/inputs/sdk-tarball-provenance.txt"
if [[ "$TC_SHA" != "$SDK_SHA256" ]]; then
  echo "SDK tarball SHA-256 mismatch ($TC_SHA != $SDK_SHA256)" | tee -a "$E/inputs/sdk-tarball-provenance.txt"
  exit 3
fi
python3 "$DRIVERS/fetch_toolchains.py" --tar "$TC/ohos-sdk.tar.gz" --out "$TC/inner" > "$E/inputs/toolchains-extract.json" 2>&1 || true
rm -f "$TC/ohos-sdk.tar.gz"
cp "$TC/inner/unpacked/toolchains/oh-uni-package.json" "$E/inputs/toolchains-oh-uni-package.json" 2>/dev/null || true

REAL_HDC=$(find "$TC/inner/unpacked" -type f -name hdc 2>/dev/null | head -1)
HDC_DIR=$(dirname "$REAL_HDC")
WRAP_DIR="$RUNNER_TEMP/hdc-bin"
SYSROOT="$RUNNER_TEMP/x86_64-sysroot"
mkdir -p "$WRAP_DIR" "$SYSROOT"

# Build minimal x86_64 sysroot (glibc/libstdc++/libgcc/libatomic) verified by Packages.xz SHA256.
SYSROOT_OK=0
python3 - "$SYSROOT" > "$SYSROOT/pkg-downloads.txt" 2>&1 <<'PYSYS'
import hashlib, lzma, os, pathlib, subprocess, sys, urllib.request
root=pathlib.Path(sys.argv[1])
(root/'debs').mkdir(parents=True, exist_ok=True)
(root/'root').mkdir(parents=True, exist_ok=True)
bases=['https://archive.ubuntu.com/ubuntu','https://security.ubuntu.com/ubuntu']
suites=['dists/noble-updates/main/binary-amd64/Packages.xz','dists/noble-security/main/binary-amd64/Packages.xz','dists/noble/main/binary-amd64/Packages.xz']
pkgs={}
want_names={'libc6','libstdc++6','libgcc-s1','libatomic1'}
for base in bases:
    for s in suites:
        u=f'{base}/{s}'
        try:
            with urllib.request.urlopen(u, timeout=60) as r:
                raw=r.read()
            txt=lzma.decompress(raw).decode('utf-8', errors='replace')
            for block in txt.split('\n\n'):
                d={}
                for ln in block.splitlines():
                    if ln.startswith(('Package: ','Architecture: ','Filename: ','Size: ','SHA256: ')):
                        k,v=ln.split(': ',1); d[k]=v
                if d.get('Package') in want_names and d.get('Architecture')=='amd64':
                    pkgs[d['Package']]={**d, 'base':base}
            print('INDEX OK', u, len(raw), flush=True)
        except Exception as e:
            print('INDEX FAIL', u, repr(e), flush=True)
for name in sorted(want_names):
    d=pkgs.get(name)
    if not d:
        print(name, 'NOT FOUND', flush=True)
        continue
    url=d['base']+'/'+d['Filename']
    dest=root/'debs'/pathlib.Path(d['Filename']).name
    subprocess.run(['curl','-fL','--silent','--show-error','--retry','5','--retry-all-errors','-o',str(dest),url],check=True)
    got=hashlib.sha256(dest.read_bytes()).hexdigest()
    if got != d['SHA256'] or dest.stat().st_size != int(d['Size']):
        raise RuntimeError(f'Hash/size mismatch for {name}')
    subprocess.run(['dpkg-deb','-x',str(dest),str(root/'root')],check=True)
    print('EXTRACTED OK', name, flush=True)
ld_files=[p for p in (root/'root').rglob('ld-linux-x86-64.so.2') if p.exists()]
import shutil
ld64=root/'root/lib64'
ld64.mkdir(parents=True, exist_ok=True)
target=ld64/'ld-linux-x86-64.so.2'
if target.exists() or target.is_symlink(): target.unlink()
if ld_files:
    shutil.copy2(ld_files[0].resolve(), target)
real_lib_ld=[p for p in (root/'root/usr/lib/x86_64-linux-gnu').glob('ld-linux-x86-64.so.2')]
if real_lib_ld:
    tgt2=real_lib_ld[0]
    if tgt2.is_symlink():
        rb=tgt2.resolve()
        tgt2.unlink()
        shutil.copy2(rb, tgt2)
print('ld-linux regular file exists=', target.is_file(), flush=True)
PYSYS
if [[ -f "$SYSROOT/root/lib64/ld-linux-x86-64.so.2" ]]; then SYSROOT_OK=1; fi

cat > "$WRAP_DIR/hdc" <<EOF
#!/usr/bin/env bash
exec "$QEMU_X86_64" -L "$SYSROOT/root" -E "LD_LIBRARY_PATH=$HDC_DIR:$HDC_DIR/lib:$SYSROOT/root/usr/lib/x86_64-linux-gnu:$SYSROOT/root/lib/x86_64-linux-gnu" "$REAL_HDC" "\$@"
EOF
chmod +x "$WRAP_DIR/hdc"
export PATH="$WRAP_DIR:$PATH"

{
  echo "SYSROOT_OK=$SYSROOT_OK"
  cat "$SYSROOT/pkg-downloads.txt" 2>/dev/null || true
  echo "Wrapper content:"; cat "$WRAP_DIR/hdc"
} > "$E/environment/hdc-binary.txt"

# Pre-start persistent x86_64 hdc server under qemu-x86_64 (avoids guest-arch execve spawn).
HDC_SERVER_OK=0
HDC_SERVER_PID=""
if [[ "$SYSROOT_OK" == "1" ]]; then
  pkill -x qemu-x86_64 2>/dev/null || true
  rm -f /tmp/.HDCServer.pid
  setsid "$QEMU_X86_64" -L "$SYSROOT/root" -E "LD_LIBRARY_PATH=$HDC_DIR:$HDC_DIR/lib:$SYSROOT/root/usr/lib/x86_64-linux-gnu:$SYSROOT/root/lib/x86_64-linux-gnu" "$REAL_HDC" -m -s ::ffff:127.0.0.1:8710 > "$E/environment/hdc-server.log" 2>&1 < /dev/null &
  HDC_SERVER_PID=$!
  echo "hdc server wrapper pid=$HDC_SERVER_PID" >> "$E/environment/hdc-binary.txt"
  for w in $(seq 1 10); do
    sleep 2
    timeout -k 2 10 "$WRAP_DIR/hdc" list targets > "$RUNNER_TEMP/hdc-pretest.txt" 2>&1 || true
    BODY=$(cat "$RUNNER_TEMP/hdc-pretest.txt" 2>/dev/null || true)
    echo "pretest=$w body=$BODY" >> "$E/environment/hdc-binary.txt"
    if [[ "$BODY" == *"[Empty]"* || "$BODY" == *"127.0.0.1:"* ]] && [[ "$BODY" != *"Could not open"* && "$BODY" != *"Connect server failed"* ]]; then
      HDC_SERVER_OK=1
      break
    fi
  done
fi

hdc_q() {
  local secs="$1"; shift
  timeout -k 2 "$secs" hdc "$@" > "$RUNNER_TEMP/hdc-cmd-last.txt" 2>&1 || true
  cat "$RUNNER_TEMP/hdc-cmd-last.txt" 2>/dev/null || true
}

# Launch real Oniro ARM64 emulator via official run.sh.
SER_PID=""
EMU_PID=""
echo "$RUN_SH --headless --gpu off --audio none -a tcg -q $QEMU_AARCH64 -s 4 -m 4096M $IMG_DIR" > "$E/environment/launch-command.txt"
if [[ "$HDC_SERVER_OK" == "1" ]]; then
  python3 "$DRIVERS/serial_capture.py" --port 4444 --out "$E/environment/serial-console.log" --seconds 1500 > "$RUNNER_TEMP/serial-capture.log" 2>&1 &
  SER_PID=$!
  nohup "$RUN_SH" --headless --gpu off --audio none -a tcg -q "$QEMU_AARCH64" -s 4 -m 4096M "$IMG_DIR" < /dev/null > "$E/environment/oniro-qemu.log" 2>&1 &
  EMU_PID=$!
  echo "run.sh pid=$EMU_PID started at $(date -u +%FT%TZ)" >> "$E/environment/launch-command.txt"
else
  echo "HDC server pretest did not become ready; emulator launch skipped for clean failure evidence." >> "$E/environment/launch-command.txt"
fi

: > "$E/environment/hdc-poll.log"
CONNECTED=0
ARM_STREAK=0
if [[ -n "$EMU_PID" ]]; then
  for i in $(seq 1 30); do
    sleep 12
    TS=$(date -u +%FT%TZ)
    QLIVE=$(pgrep -f "qemu-system-aarch64" >/dev/null 2>&1 && echo yes || echo no)
    TC_OUT=$(hdc_q 15 tconn 127.0.0.1:55555 | tr '\n' ' ')
    LT_OUT=$(hdc_q 15 list targets | tr '\n' ' ')
    UM_OUT=$(hdc_q 15 shell uname -m | tr -d '\r\n')
    BC_OUT=$(hdc_q 15 shell param get bootevent.boot.completed | tr -d '\r\n ')
    echo "[$TS] poll=$i qemu_alive=$QLIVE tconn=$TC_OUT targets=$LT_OUT uname_m=$UM_OUT boot_completed=$BC_OUT" >> "$E/environment/hdc-poll.log"
    if [[ "$UM_OUT" == *"aarch64"* || "$UM_OUT" == *"arm64"* ]]; then
      CONNECTED=1
      ARM_STREAK=$((ARM_STREAK + 1))
      if [[ "$BC_OUT" == "1" ]]; then
        break
      fi
      if [[ "$ARM_STREAK" -ge 8 ]]; then
        break
      fi
    else
      ARM_STREAK=0
    fi
    if [[ "$QLIVE" == "no" ]]; then
      echo "[$TS] QEMU process not found; stopping poll early" >> "$E/environment/hdc-poll.log"
      break
    fi
  done
fi

{
  echo "=== hdc version ==="; hdc_q 15 -v
  echo "=== hdc list targets ==="; hdc_q 15 list targets
  echo "=== hdc shell uname -a ==="; hdc_q 20 shell uname -a
  echo "=== hdc shell uname -m ==="; hdc_q 20 shell uname -m
  echo "=== hdc shell param get const.ohos.apiversion ==="; hdc_q 20 shell param get const.ohos.apiversion
  echo "=== hdc shell param get const.product.software.version ==="; hdc_q 20 shell param get const.product.software.version
  echo "=== hdc shell param get const.product.devicetype ==="; hdc_q 20 shell param get const.product.devicetype
  echo "=== additional params ==="
  for k in const.ohos.fullname const.product.model const.product.brand bootevent.boot.completed const.product.cpu.abi const.product.arch const.product.cpu.abilist; do
    printf '%s=' "$k"; hdc_q 20 shell param get "$k" | tr -d '\r\n'; echo
  done
} > "$E/environment/emulator-device-facts.txt" 2>&1
hdc_q 15 list targets > "$E/environment/hdc-targets.txt" 2>&1

PARAMS_JSON=$(python3 - "$E/environment/emulator-device-facts.txt" <<'PY'
import json, sys
txt=open(sys.argv[1], errors='replace').read()
def grab(marker):
    if marker not in txt: return ''
    s=txt.split(marker,1)[1]
    if '\n===' in s: s=s.split('\n===',1)[0]
    return s.strip()
api_raw=grab('=== hdc shell param get const.ohos.apiversion ===\n').splitlines()[0].strip() if grab('=== hdc shell param get const.ohos.apiversion ===\n') else ''
uname_a=grab('=== hdc shell uname -a ===\n').splitlines()[0].strip() if grab('=== hdc shell uname -a ===\n') else ''
um=grab('=== hdc shell uname -m ===\n').splitlines()[0].strip() if grab('=== hdc shell uname -m ===\n') else ''
bc=''
for ln in txt.splitlines():
    if ln.startswith('bootevent.boot.completed='): bc=ln.split('=',1)[1].strip()
try: api=int(api_raw)
except Exception: api=None
print(json.dumps(dict(api_level=api, api_raw=api_raw, uname_m=um, uname_a=uname_a, boot_completed=bc,
    guest_aarch64=('aarch64' in um or 'arm64' in um), api_ge_26=(api is not None and api>=26))))
PY
)

# Screenshots: VNC (verified RFB client) and HDC snapshot if HDC connected.
timeout -k 3 50 python3 "$DRIVERS/vnc_capture.py" --port 5900 --out "$E/runtime/screenshots/oniro-vnc-1.png" --out-after "$E/runtime/screenshots/oniro-vnc-2.png" > "$E/runtime/screenshots/vnc-capture.log" 2>&1 || true
if [[ "$CONNECTED" == "1" ]]; then
  timeout -k 3 30 hdc shell snapshot_display -f /data/local/tmp/za_screen.jpeg > "$E/runtime/screenshots/hdc-snapshot.log" 2>&1 || true
  timeout -k 3 30 hdc file recv /data/local/tmp/za_screen.jpeg "$E/runtime/screenshots/oniro-hdc-snapshot.jpeg" >> "$E/runtime/screenshots/hdc-snapshot.log" 2>&1 || true
  timeout -k 2 25 hdc hilog > "$RUNNER_TEMP/hilog-raw.txt" 2>&1 || true
  python3 - "$RUNNER_TEMP/hilog-raw.txt" "$E/runtime/sanitized-hilog.txt" <<'PY'
import pathlib, re, sys
src=pathlib.Path(sys.argv[1]); dst=pathlib.Path(sys.argv[2])
raw=src.read_bytes()[:4*1024*1024].decode('utf-8', errors='replace').splitlines()
out=[]; total=0
secret=re.compile(r'(token|password|secret|authkey|access[_-]?key)(["\'\s:=]+)([^\s,"\'}]{6,})', re.I)
hexid=re.compile(r'\b[0-9a-fA-F]{32,64}\b')
for ln in raw:
    ln=secret.sub(r'\1\2<REDACTED>', ln)
    ln=hexid.sub('<HEXID_REDACTED>', ln)
    total += len(ln)+1
    if total > 2*1024*1024: break
    out.append(ln)
dst.write_text('\n'.join(out)+'\n')
print(f'hilog lines total={len(raw)} kept={len(out)} raw_bytes_capped=4194304 out_bytes={total}')
PY
else
  echo "HDC not connected; hilog collection NOT_RUN." > "$E/runtime/sanitized-hilog.txt"
fi

{
  echo "=== bm dump -n ccchimneyyy.dsh.go (expected not installed because HAP NOT_RUN) ==="
  if [[ "$CONNECTED" == "1" ]]; then hdc_q 20 shell bm dump -n ccchimneyyy.dsh.go; else echo "HDC not connected"; fi
} > "$E/signing/install-result.txt" 2>&1
cat > "$E/signing/signing-method.txt" <<'EOF'
Signing NOT_RUN: BLOCKED_AOT_UNAVAILABLE (no fixed-SHA OHOS AOT and no macOS ARM64 oh-flutter 3.47.9-ohos AOT environment) and BLOCKED_SIGNING_PROFILE (no authorized keystore/.p12/.p7b/.cer profile present in environment, repo secrets, or Actions artifacts).
EOF
cat > "$E/signing/public-certificate-fingerprint.txt" <<'EOF'
NOT_AVAILABLE: no product HAP was built, signed, or installed; no private key or password is read, printed, or stored.
EOF

python3 - "$E" "$CONNECTED" "$PARAMS_JSON" <<'PY'
import csv, datetime, json, pathlib, sys
e=pathlib.Path(sys.argv[1])
connected=int(sys.argv[2])==1
pj=json.loads(sys.argv[3])
now=datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
emu_evidence='environment/emulator-device-facts.txt; environment/hdc-targets.txt; environment/hdc-poll.log'
ver=dict(
    connected=connected,
    boot_completed=pj.get('boot_completed'),
    uname_m=pj.get('uname_m'),
    uname_a=pj.get('uname_a'),
    api_raw=pj.get('api_raw'),
    api_level=pj.get('api_level'),
    guest_aarch64=bool(pj.get('guest_aarch64')),
    api_ge_26=bool(pj.get('api_ge_26')),
    hdc_target='see environment/hdc-targets.txt',
)
(e/'environment/emulator-verification.json').write_text(json.dumps(ver, indent=2)+'\n')
reasons='BLOCKED_AOT_UNAVAILABLE; BLOCKED_SIGNING_PROFILE'
actual_install='HAP not built (BLOCKED_AOT_UNAVAILABLE) and no authorized signing profile (BLOCKED_SIGNING_PROFILE); emulator itself '+('connected via HDC (aarch64, API '+str(pj.get('api_level'))+')' if connected else 'HDC not connected within poll window')
rows=[
 ('A','安装','全新 emulator userdata 上安装本次 HAP；安装工具报告成功且 bundle 为 ccchimneyyy.dsh.go',actual_install,'NOT_RUN','signing/install-result.txt; '+emu_evidence,reasons),
 ('B','EntryAbility 启动','启动 EntryAbility，主 UI 正常呈现，无 Ability/ArkTS/Native fatal','HAP 未构建/未安装；仅验证模拟器系统自身启动状态（见 environment/emulator-device-facts.txt）','NOT_RUN',emu_evidence,reasons),
 ('C','页面导航','打开聊天、设置等基础页面后返回','产品 HAP 未安装','NOT_RUN','runtime/screenshots/ (仅模拟器系统画面); '+emu_evidence,reasons),
 ('D','Native host / 本机 Runtime','NativeHost/libnode 初始化并执行 echo ZA_T4_OHOS','产品 HAP 未安装','NOT_RUN',emu_evidence,reasons),
 ('E','生命周期','后台/前台与 force stop 重启恢复正常','产品 HAP 未安装','NOT_RUN',emu_evidence,reasons),
 ('F','文件权限','系统选择器授权读写临时测试文件','产品 HAP 未安装','NOT_RUN',emu_evidence,reasons),
 ('G','产品应用 hilog','启动/Runtime/生命周期关键 hilog 无未解释 fatal','产品 HAP 未安装；采集了模拟器系统 hilog 样本（非产品运行日志）','NOT_RUN','runtime/sanitized-hilog.txt',reasons),
]
with open(e/'runtime/test-matrix.csv','w',newline='') as f:
    w=csv.writer(f); w.writerow(['case','name','start','end','expected','actual','result','evidence','notes'])
    for cid,name,exp,act,res,ev,nt in rows:
        w.writerow([cid,name,now,now,exp,act,res,ev,nt])
summary=dict(
    source_sha='2e7f4fe807c172395c43503135e7789500e84e48',
    emulator_connected=connected,
    guest_aarch64=bool(pj.get('guest_aarch64')),
    api_level=pj.get('api_level'),
    api_ge_26=bool(pj.get('api_ge_26')),
    boot_completed=pj.get('boot_completed'),
    product_hap_built=False,
    product_cases_result='NOT_RUN',
    final_status='BLOCKED_AOT_UNAVAILABLE',
    additional_blockers=['BLOCKED_SIGNING_PROFILE'],
    physical_device_status='T4_PHYSICAL_DEVICE_NOT_RUN',
)
(e/'summary.json').write_text(json.dumps(summary, indent=2, ensure_ascii=False)+'\n')
PY

# Graceful shutdown of disposable emulator and helper processes.
if [[ -n "$EMU_PID" ]]; then
  kill "$EMU_PID" >/dev/null 2>&1 || true
fi
pkill -f "qemu-system-aarch64" 2>/dev/null || true
pkill -f "serial_capture.py" 2>/dev/null || true
if [[ -n "$HDC_SERVER_PID" ]]; then
  timeout -k 2 10 "$WRAP_DIR/hdc" kill >/dev/null 2>&1 || true
  kill "$HDC_SERVER_PID" >/dev/null 2>&1 || true
fi
sleep 2
(cd "$ROOT" && git status --short && git rev-parse HEAD) >> "$E/source/git-status.txt" 2>&1
{
  echo "end time UTC: $(date -u +%FT%TZ)"
  echo "=== df -h ==="; df -h
} >> "$E/environment/host-preflight.txt"
python3 - "$E" <<'PY'
import hashlib, pathlib, sys
root=pathlib.Path(sys.argv[1]); mf=root/'SHA256SUMS.txt'
files=sorted(p for p in root.rglob('*') if p.is_file() and p!=mf)
mf.write_text(''.join(f'{hashlib.sha256(f.read_bytes()).hexdigest()}  {f.relative_to(root).as_posix()}\n' for f in files))
PY
echo "T4 Oniro r5 driver finished at $(date -u +%FT%TZ)"
exit 0
