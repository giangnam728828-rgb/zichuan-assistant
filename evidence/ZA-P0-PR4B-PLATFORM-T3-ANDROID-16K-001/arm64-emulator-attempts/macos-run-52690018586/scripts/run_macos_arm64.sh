#!/usr/bin/env bash
# T3-1/2/3/4 ARM64 16KB full path on native Apple Silicon (macos-15) using exact verified ARM64 APK.
# APK artifact 18209219355 comes from run 52673344643, built from fixed SHA 2e7f4fe and audited PASS.
set -uo pipefail

SOURCE_SHA="2e7f4fe807c172395c43503135e7789500e84e48"
APK_SHA_EXPECTED="e29e4801a80b28a372140eca17327af95e56bb7224b1fec0d44850cacb3a1a5b"
APK_ZIP_SHA_EXPECTED="4cd28d5fdd2c97753239bbc2c32a769da5807b7c6b63dd9d4d12ab7197c46a78"
IMG="system-images;android-36;google_apis_ps16k;arm64-v8a"
AVD_NAME="ZA_T3_arm64_16K_mac"

export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/Users/runner/Library/Android/sdk}}"
export ANDROID_I_WANT_MY_TCG=yes
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"

DRIVERS="$RUNNER_TEMP/drivers"
E="$RUNNER_TEMP/za-t3-arm64-macos-evidence"
WORK="$RUNNER_TEMP/arm64-mac-work"
mkdir -p "$E"/{source,environment,build,static,runtime/screenshots,scripts} "$WORK"
cp "$DRIVERS"/*.py "$DRIVERS"/*.sh "$E/scripts/" 2>/dev/null || true

SDKMGR=$(find "$ANDROID_HOME/cmdline-tools" -name sdkmanager -type f 2>/dev/null | sort | tail -1)
AVDMGR=$(find "$ANDROID_HOME/cmdline-tools" -name avdmanager -type f 2>/dev/null | sort | tail -1)
if [[ -z "$SDKMGR" ]]; then
  SDKMGR=$(find /Users/runner /usr/local /opt -name sdkmanager -type f 2>/dev/null | head -1)
  AVDMGR=$(dirname "$SDKMGR")/avdmanager
  export ANDROID_HOME=$(cd "$(dirname "$SDKMGR")/../../.." && pwd)
  export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
fi

{
  echo "=== date -u ==="; date -u
  echo "=== uname -a ==="; uname -a
  echo "=== uname -m ==="; uname -m
  echo "=== sysctl machdep.cpu.brand_string ==="; sysctl -n machdep.cpu.brand_string 2>&1 || true
  echo "=== sysctl hw.memsize / hw.ncpu ==="; sysctl -n hw.memsize hw.ncpu 2>&1 || true
  echo "=== sw_vers ==="; sw_vers 2>&1 || true
  echo "=== df -h ==="; df -h
  echo "=== java -version ==="; java -version 2>&1 || true
  echo "=== python3 --version ==="; python3 --version 2>&1 || true
  echo "=== ANDROID_HOME ==="; echo "$ANDROID_HOME"
  echo "=== adb version ==="; "$ANDROID_HOME/platform-tools/adb" version 2>&1 || true
  echo "=== emulator -accel-check (before install) ==="; "$ANDROID_HOME/emulator/emulator" -accel-check 2>&1 || true
} > "$E/environment/host-preflight.txt" 2>&1
cat "$E/environment/host-preflight.txt"

# JDK 21 for apksigner if runner default java is missing/corrupt; apksigner works with JDK 17/21.
yes | "$SDKMGR" --licenses > "$E/environment/sdk-licenses.log" 2>&1 || true
"$SDKMGR" "platform-tools" "build-tools;36.0.0" "emulator" "ndk;28.2.13676358" "$IMG" > "$E/environment/sdkmanager-install.log" 2>&1 || true
"$SDKMGR" --list > "$E/environment/sdkmanager-list-after.log" 2>&1 || true
grep -i "ps16k\|16 KB\|16KB" "$E/environment/sdkmanager-list-after.log" > "$E/environment/sdk-list-16k.txt" || true

"$ANDROID_HOME/emulator/emulator" -version > "$E/environment/android-sdk-versions.txt" 2>&1 || true
"$ANDROID_HOME/platform-tools/adb" version >> "$E/environment/android-sdk-versions.txt" 2>&1 || true
ls -d "$ANDROID_HOME"/build-tools/* "$ANDROID_HOME"/ndk/* "$ANDROID_HOME"/platforms/* >> "$E/environment/android-sdk-versions.txt" 2>&1 || true
"$ANDROID_HOME/emulator/emulator" -accel-check > "$E/environment/accel-check.txt" 2>&1 || true
cat "$E/environment/accel-check.txt" >> "$E/environment/android-sdk-versions.txt"

# Download exact ARM64 APK artifact from build/static run 52673344643.
curl -fL --retry 5 --retry-all-errors --retry-delay 5 -H "Authorization: Bearer $GITHUB_TOKEN" \
  -o "$WORK/artifact-18209219355.zip" "https://api.github.com/repos/giangnam728828-rgb/zichuan-assistant/actions/artifacts/18209219355/zip" || {
  echo "APK artifact download failed" > "$E/build/download-failure.txt"; exit 2;
}
ZIP_SHA=$(shasum -a 256 "$WORK/artifact-18209219355.zip" | awk '{print $1}')
mkdir -p "$WORK/apk"
unzip -q -o "$WORK/artifact-18209219355.zip" -d "$WORK/apk"
APK="$WORK/apk/app-arm64-release.apk"
APK_SHA=$(shasum -a 256 "$APK" | awk '{print $1}')
APK_SIZE=$(stat -f %z "$APK")
{
  echo "artifact_id=18209219355"
  echo "artifact_zip_sha256=$ZIP_SHA expected=$APK_ZIP_SHA_EXPECTED"
  echo "APK_PATH=$APK"
  echo "APK_ABI=arm64-v8a"
  echo "APK_SIZE_BYTES=$APK_SIZE"
  echo "APK_SHA256=$APK_SHA"
  echo "APK_SHA256_EXPECTED=$APK_SHA_EXPECTED"
} | tee "$E/build/APK_SHA256.txt"
if [[ "$APK_SHA" != "$APK_SHA_EXPECTED" || "$ZIP_SHA" != "$APK_ZIP_SHA_EXPECTED" ]]; then
  echo "Hash mismatch on verified APK; refusing to run." | tee -a "$E/build/APK_SHA256.txt"
  exit 3
fi

# Run independent static audit on this exact APK file on this host (NDK llvm-readelf/objdump + build-tools).
BT_DIR=$(python3 -c "import glob; print(sorted(glob.glob('$ANDROID_HOME/build-tools/*'), key=lambda s: [int(x) if x.isdigit() else 0 for x in s.rsplit('/',1)[-1].split('.')])[-1])")
NDK_PREBUILT="$ANDROID_HOME/ndk/28.2.13676358/toolchains/llvm/prebuilt/$(uname -m | sed 's/arm64/aarch64/')"; if [[ ! -x "$NDK_PREBUILT/bin/llvm-readelf" ]]; then NDK_PREBUILT=$(python3 -c "import glob; ps=sorted(glob.glob('$ANDROID_HOME/ndk/28.2.13676358/toolchains/llvm/prebuilt/*')); print(ps[0] if ps else '')"); fi
echo "BT_DIR=$BT_DIR NDK_PREBUILT=$NDK_PREBUILT" > "$E/static/tool-paths.txt"
"$BT_DIR/aapt2" dump badging "$APK" 2>&1 | head -12 > "$E/build/aapt2-badging.txt"
python3 "$DRIVERS/audit_apk.py" --apk "$APK" --abi arm64-v8a --evidence "$E" --ndk "$NDK_PREBUILT" > "$E/static/audit-driver.log" 2>&1 || true
cat "$E/static/static-summary.json" 2>/dev/null || cat "$E/static/audit-driver.log"

# Record source provenance (this job downloads the verified APK artifact built from fixed SHA; also checkout fixed source for reference metadata).
echo "ARM64 APK built from product commit $SOURCE_SHA (tree 08a6a1f5e8c235c917d0ec209395997e783ae8bd) in workflow run 52673344643; byte-identical artifact verified by SHA-256 above and re-audited on this macOS ARM64 host." > "$E/source/source-commit.txt"
echo "Product source was not modified in this job (APK reused byte-identically from fixed-SHA build job). Local evidence directory only." > "$E/source/git-status.txt"
: > "$E/source/changed-files.txt"
cp "$DRIVERS"/*.py "$DRIVERS"/*.sh "$E/scripts/" 2>/dev/null || true

# Write explicit AVD .ini + config.ini directly (avdmanager on minimal profiles sometimes omits top-level .ini).
mkdir -p "$HOME/.android/avd/$AVD_NAME.avd"
CFG="$HOME/.android/avd/$AVD_NAME.avd/config.ini"
write_avd_cfg() {
  cat > "$CFG" <<EOF
AvdId=$AVD_NAME
avd.ini.encoding=UTF-8
abi.type=arm64-v8a
hw.cpu.arch=arm64
hw.cpu.ncore=4
hw.ramSize=3072
disk.dataPartition.size=8192
hw.lcd.width=1080
hw.lcd.height=2400
hw.lcd.density=420
image.sysdir.1=system-images/android-36/google_apis_ps16k/arm64-v8a/
tag.id=google_apis_ps16k
tag.display=Google APIs
PlayStore.enabled=false
EOF
  cat > "$HOME/.android/avd/$AVD_NAME.ini" <<EOF
avd.ini.encoding=UTF-8
path=$HOME/.android/avd/$AVD_NAME.avd
path.rel=avd/$AVD_NAME.avd
target=android-36
EOF
}
write_avd_cfg
ls -la "$HOME/.android/avd/" > "$E/environment/avdmanager-create.log" 2>&1
echo no | "$AVDMGR" create avd --force -n "$AVD_NAME" -k "$IMG" -d "pixel_6" >> "$E/environment/avdmanager-create.log" 2>&1 || true
write_avd_cfg
cp "$CFG" "$E/environment/config.ini"
cp "$HOME/.android/avd/$AVD_NAME.ini" "$E/environment/avd-top-level.ini"
{
  echo "IMAGE=$IMG"
  echo "AVD_NAME=$AVD_NAME"
  cat "$CFG"
  echo "=== accel-check ==="
  cat "$E/environment/accel-check.txt"
} > "$E/environment/emulator-config.txt"

boot_attempt() {
  local TAG="$1" GPU="$2" EXTRA_ACCEL="${3:-}"
  write_avd_cfg
  (cd "$WORK" && exec "$ANDROID_HOME/emulator/emulator" -avd "$AVD_NAME" -no-window -no-audio -no-boot-anim -wipe-data -no-snapshot -no-snapshot-save -accel off -gpu "$GPU" -memory 3072 -cores 2 -accel off $EXTRA_ACCEL < /dev/null) > "$E/environment/emulator-$TAG.log" 2>&1 &
  local PID=$!
  echo "$PID" > "$WORK/emulator-$TAG.pid"
  echo "[$TAG] pid=$PID gpu=$GPU start=$(date -u +%FT%TZ)" > "$E/environment/boot-progress-$TAG.log"
  for i in $(seq 1 120); do
    sleep 20
    local ST BC
    ST=$(adb devices 2>/dev/null | awk 'NR>1 && $1 ~ /^emulator-/ {print $2; exit}' | tr -d '\r')
    BC=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n' || true)
    echo "poll=$i t=$((i*15))s state=$ST boot_completed=$BC alive=$(kill -0 $PID 2>/dev/null && echo yes || echo no)" >> "$E/environment/boot-progress-$TAG.log"
    if ! kill -0 "$PID" 2>/dev/null; then break; fi
    if [[ "$ST" == "device" && "$BC" == "1" ]]; then
      echo "$TAG" > "$WORK/selected-tag.txt"
      return 0
    fi
  done
  adb emu kill >/dev/null 2>&1 || true
  kill "$PID" >/dev/null 2>&1 || true
  sleep 5
  return 1
}

BOOTED=0
# Save emulator help accel lines as evidence of supported flags.
"$ANDROID_HOME/emulator/emulator" -help 2>&1 | grep -i -A2 -E 'accel|no-accel' > "$E/environment/emulator-help-accel.txt" || true
# HVF failed with HV_UNSUPPORTED on this virtualized Apple M1 runner (run 52687973217); run software TCG (-accel off).
boot_attempt primary swiftshader_indirect && BOOTED=1
if [[ "$BOOTED" != "1" ]]; then
  boot_attempt fallback swiftshader_indirect -no-accel && BOOTED=1
fi

SEL_TAG=$(cat "$WORK/selected-tag.txt" 2>/dev/null || echo primary)
cp "$E/environment/emulator-$SEL_TAG.log" "$E/environment/emulator.log"
cp "$E/environment/boot-progress-$SEL_TAG.log" "$E/environment/boot-progress.log"

{
  echo "=== adb devices -l ==="; adb devices -l 2>&1
  echo "=== uname -a ==="; adb shell uname -a 2>&1
  echo "=== getconf PAGE_SIZE ==="; adb shell getconf PAGE_SIZE 2>&1
  echo "=== getprop ro.build.version.sdk ==="; adb shell getprop ro.build.version.sdk 2>&1
  echo "=== getprop ro.build.fingerprint ==="; adb shell getprop ro.build.fingerprint 2>&1
  echo "=== getprop ro.product.cpu.abi ==="; adb shell getprop ro.product.cpu.abi 2>&1
  echo "=== getprop ro.product.cpu.abilist ==="; adb shell getprop ro.product.cpu.abilist 2>&1
  echo "=== getprop ro.build.version.release ==="; adb shell getprop ro.build.version.release 2>&1
} > "$E/environment/emulator-device-facts.txt" 2>&1
cat "$E/environment/emulator-device-facts.txt"

if [[ "$BOOTED" == "1" ]]; then
  python3 "$DRIVERS/smoke_arm64.py" --evidence "$E" --apk "$APK" --abi arm64-v8a --mode arm64 --image "$IMG" > "$E/runtime/smoke-driver.log" 2>&1 || true
  cat "$E/runtime/smoke-driver.log"
else
  python3 - "$E" <<'PY'
import csv, datetime, pathlib, sys
e=pathlib.Path(sys.argv[1]); now=datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
with open(e/'runtime/test-matrix.csv','w',newline='') as f:
    w=csv.writer(f); w.writerow(['case','name','start','end','expected','actual','result','evidence','notes'])
    for cid,nm in [('A','冷启动'),('B','页面导航'),('C','本地 Runtime'),('D','前后台'),('E','进程重启'),('F','持续运行')]:
        w.writerow([cid,nm,now,now,'boot completed + PAGE_SIZE=16384','16KB ARM64 emulator failed to boot on macos-15','NOT_RUN','environment/boot-progress.log; environment/emulator.log','Guest did not boot'])
PY
fi

adb emu kill >/dev/null 2>&1 || true
(cd "$E" && python3 - <<'PY'
import hashlib, pathlib
root=pathlib.Path('.')
mf=root/'SHA256SUMS.txt'
files=sorted(p for p in root.rglob('*') if p.is_file() and p!=mf)
mf.write_text(''.join(f'{hashlib.sha256(f.read_bytes()).hexdigest()}  {p.as_posix()}\n' for f in files))
PY
)
echo "macOS ARM64 16KB driver finished at $(date -u +%FT%TZ)"
exit 0
