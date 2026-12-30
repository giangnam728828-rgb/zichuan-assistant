#!/usr/bin/env bash
# T3 orchestrator on disposable GitHub-hosted runner. Product checkout is fixed SHA and read-only.
set -uo pipefail

MODE="${1:?arm64 or x64}"
SOURCE_SHA="2e7f4fe807c172395c43503135e7789500e84e48"
EXPECTED_TREE="08a6a1f5e8c235c917d0ec209395997e783ae8bd"
export SOURCE_SHA
ROOT="$GITHUB_WORKSPACE/product"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
DRIVERS="$RUNNER_TEMP/drivers"
E="$RUNNER_TEMP/za-t3-evidence"
mkdir -p "$E"/{source,environment,build,static,runtime/screenshots,runtime/ui-snapshots,scripts}
cp "$DRIVERS"/*.py "$DRIVERS"/*.sh "$E/scripts/"

if [[ "$MODE" == arm64 ]]; then
  ABI="arm64-v8a"; FLAVOR="arm64"; APK_REL="app/build/app/outputs/flutter-apk/app-arm64-release.apk"
  IMG1="system-images;android-36;google_apis_ps16k;arm64-v8a"
  IMG2="system-images;android-35;google_apis_ps16k;arm64-v8a"
  EXPECT_GUEST_ABI="arm64-v8a"
  SCOPE_NOTE="Primary ARM64 product target (guest must report arm64-v8a and PAGE_SIZE=16384)."
else
  ABI="x86_64"; FLAVOR="x64"; APK_REL="app/build/app/outputs/flutter-apk/app-x64-release.apk"
  IMG1="system-images;android-36;google_apis_ps16k;x86_64"
  IMG2=""
  EXPECT_GUEST_ABI="x86_64"
  SCOPE_NOTE="Supplementary x86_64 ABI evidence only; never substitutes for ARM64 product conclusion."
fi
export E ABI MODE

{
  echo "=== source precheck ==="
  cd "$ROOT"
  echo "expected=$SOURCE_SHA"
  echo "actual=$(git rev-parse HEAD)"
  echo "tree=$(git rev-parse 'HEAD^{tree}')"
  echo "expected_tree=$EXPECTED_TREE"
  git status
  git status --porcelain=v1 --untracked-files=all
} > "$E/source/source-commit.txt" 2>&1
(cd "$ROOT" && git status) > "$E/source/git-status.txt" 2>&1
(cd "$ROOT" && git diff --name-only && git ls-files -m) > "$E/source/changed-files.txt" 2>&1

if [[ "$(cd "$ROOT" && git rev-parse HEAD)" != "$SOURCE_SHA" ]]; then
  echo "Source SHA mismatch; aborting before build." >&2
  exit 2
fi

# Grant disposable runner user access to existing /dev/kvm (environment permission only).
if [[ -e /dev/kvm ]]; then
  sudo chmod 666 /dev/kvm || true
fi

# Pin NDK used by tawcroot and Gradle to 28.2.13676358 exactly as android.yml does.
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"
export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"

# Seed exact SHA-256-pinned proot package recovered from Termux official CI into ignored cache (if present).
mkdir -p "$ROOT/runtime/.cache/termux"
if [[ -f "$RUNNER_TEMP/drivers-cache/proot_5.1.107.105_x86_64.deb" ]]; then
  PSHA=$(sha256sum "$RUNNER_TEMP/drivers-cache/proot_5.1.107.105_x86_64.deb" | awk '{print $1}')
  if [[ "$PSHA" == "34ffe5451db21351365202c4932b0713d668628c34aad4a04046fe2dacc9e388" ]]; then
    cp "$RUNNER_TEMP/drivers-cache/proot_5.1.107.105_x86_64.deb" "$ROOT/runtime/.cache/termux/proot_5.1.107.105_x86_64.deb"
    cp "$RUNNER_TEMP/drivers-cache/provenance.json" "$E/build/input-provenance-termux-proot.json" 2>/dev/null || true
  else
    echo "Seeded proot hash mismatch: $PSHA" > "$E/build/proot-seed-error.txt"
  fi
fi

# Preflight saved earlier by workflow step; append emulator acceleration capability after permission fix.
{
  echo "=== KVM device permissions after chmod ==="; ls -la /dev/kvm 2>&1 || true; id 2>&1 || true
  echo "=== adb version (PATH fixed) ==="; adb version 2>&1 || true
  echo "=== emulator -version ==="; "$ANDROID_HOME/emulator/emulator" -version 2>&1 || true
  echo "=== emulator -accel-check (if emulator present) ==="
  if [[ -x "$ANDROID_HOME/emulator/emulator" ]]; then "$ANDROID_HOME/emulator/emulator" -accel-check 2>&1 || true; fi
  echo "=== sdkmanager path ==="
  echo "$SDKMANAGER_BIN"
} >> "$E/environment/host-preflight.txt"

SDKVER="$E/environment/android-sdk-versions.txt"
{
  date -u
  echo "ANDROID_HOME=$ANDROID_HOME"
  echo "JAVA_HOME=$JAVA_HOME"
  java -version 2>&1
  flutter --version 2>&1 || true
  "$SDKMANAGER_BIN/sdkmanager" --version 2>&1 || true
  ls -la "$ANDROID_HOME"
  ls -d "$ANDROID_HOME"/build-tools/* "$ANDROID_HOME"/platforms/* "$ANDROID_HOME"/ndk/* 2>&1 || true
} > "$SDKVER" 2>&1

cat > "$E/build/build-command.txt" <<EOF
# Executed inside $ROOT (fixed source $SOURCE_SHA)
bash runtime/build-runtime.sh $ABI
bash tooling/build-apk.sh --no-companion --release -f $FLAVOR
# Static audit commands (exact argv also logged in reports)
zipalign -c -P 16 -v 4 <final APK>
apksigner verify --verbose <final APK>
# Emulator launch
emulator -avd <AVD> -no-window -no-audio -no-boot-anim -wipe-data -no-snapshot -gpu swiftshader_indirect -memory 4096 -cores 4
EOF

# Prefetch verified CAS inputs (environment cache only; recipe and locks unchanged).
{
  echo "prefetch command: python3 $DRIVERS/prefetch.py $ABI"
  python3 "$DRIVERS/prefetch.py" "$ABI" "$E/build/prefetch.jsonl"
  echo "PREFETCH_EXIT=$?"
} > "$E/build/prefetch.log" 2>&1
PREFETCH_RC=$(grep -E '^PREFETCH_EXIT=' "$E/build/prefetch.log" | tail -1 | cut -d= -f2 || echo 0)
if [[ "$PREFETCH_RC" == "0" ]]; then
  export RUNTIME_INPUT_STORE_URL="file://$ROOT/runtime/.cache/input-store"
fi
printf 'RUNTIME_INPUT_STORE_URL=%s\nPREFETCH_RC=%s\n' "${RUNTIME_INPUT_STORE_URL:-}" "$PREFETCH_RC" > "$E/build/prefetch-env.txt"

cd "$ROOT"
RT_RC=0
APK_RC=0
{ echo "=== bash runtime/build-runtime.sh $ABI ==="; bash runtime/build-runtime.sh "$ABI"; echo "RUNTIME_EXIT=$?"; } > "$E/build/runtime-build.log" 2>&1 || true
RT_RC=$(grep -E '^RUNTIME_EXIT=' "$E/build/runtime-build.log" | tail -1 | cut -d= -f2 || echo 1)
tail -n 20 "$E/build/runtime-build.log"

if [[ "$RT_RC" == "0" ]]; then
  { echo "=== bash tooling/build-apk.sh --no-companion --release -f $FLAVOR ==="; bash tooling/build-apk.sh --no-companion --release -f "$FLAVOR"; echo "APK_BUILD_EXIT=$?"; } > "$E/build/apk-build.log" 2>&1 || true
  APK_RC=$(grep -E '^APK_BUILD_EXIT=' "$E/build/apk-build.log" | tail -1 | cut -d= -f2 || echo 1)
  tail -n 25 "$E/build/apk-build.log"
fi

{
  cat "$E/build/runtime-build.log"
  if [[ -f "$E/build/apk-build.log" ]]; then cat "$E/build/apk-build.log"; fi
} > "$E/build/build.log"

# Record post-build tracked-file state (ignored build outputs never modify tracked sources).
(cd "$ROOT" && git status --short --untracked-files=no && echo "--- porcelain all (untracked included) ---" && git status --short --untracked-files=all | head -80 && echo "--- git diff --stat ---" && git diff --stat) > "$E/source/post-build-git-status.txt" 2>&1
(cd "$ROOT" && git diff --name-only && git ls-files -m) > "$E/source/changed-files-after-build.txt" 2>&1

SDKMGR="$SDKMANAGER_BIN/sdkmanager"
AVDMGR="$SDKMANAGER_BIN/avdmanager"
NDK_PREBUILT="$ANDROID_HOME/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64"

if [[ "$APK_RC" != "0" || ! -f "$ROOT/$APK_REL" ]]; then
  echo "APK build failed or missing expected APK; static/runtime NOT_RUN." > "$E/static/STATIC_NOT_RUN.txt"
  python3 - "$E" "$RT_RC" "$APK_RC" <<'PY'
import csv, datetime, pathlib, sys
e=pathlib.Path(sys.argv[1]); now=datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
cases=[('A','冷启动'),('B','页面导航'),('C','本地 Runtime'),('D','前后台'),('E','进程重启'),('F','持续运行')]
with open(e/'runtime/test-matrix.csv','w',newline='') as f:
    w=csv.writer(f); w.writerow(['case','name','start','end','expected','actual','result','evidence','notes'])
    for cid,name in cases:
        w.writerow([cid,name,now,now,'full smoke','Runtime/APK build failed','NOT_RUN','build/build.log',f'runtime rc={sys.argv[2]} apk rc={sys.argv[3]}'])
PY
  echo "no emulator run: APK build not successful" > "$E/environment/emulator-device-facts.txt"
  echo "NOT_RUN: APK build failed" > "$E/environment/page-size.txt"
  python3 - "$E" "$RT_RC" "$APK_RC" <<'PY'
import json, sys, pathlib
e=pathlib.Path(sys.argv[1])
(e/'summary.json').write_text(json.dumps(dict(mode=__import__('os').environ['MODE'], build_runtime_rc=int(sys.argv[2]), build_apk_rc=int(sys.argv[3]), final='BUILD_FAIL'), indent=2)+'\n')
PY
  exit 0
fi

APK="$ROOT/$APK_REL"
python3 "$DRIVERS/audit_apk.py" --apk "$APK" --abi "$ABI" --evidence "$E" --ndk "$NDK_PREBUILT" > "$E/static/audit-driver.log" 2>&1 || true
cat "$E/static/audit-driver.log" | tail -n 40

{
  echo "=== Java ==="; java -version 2>&1
  echo "=== Flutter ==="; flutter --version 2>&1
  echo "=== NDK ==="; cat "$ANDROID_HOME/ndk/28.2.13676358/source.properties"
  echo "=== AGP / Kotlin (settings.gradle.kts) ==="; grep -E 'com.android.application|org.jetbrains.kotlin.android' "$ROOT/app/android/settings.gradle.kts"
  echo "=== Gradle wrapper ==="; (cd "$ROOT/app/android" && ./gradlew --version 2>&1 || true)
} > "$E/build/toolchain-versions.txt" 2>&1

# Add tool versions to sdk versions file.
{
  echo "NDK source.properties:"; cat "$NDK_PREBUILT"/../../../../source.properties 2>/dev/null || cat "$ANDROID_HOME/ndk/28.2.13676358/source.properties" 2>/dev/null || true
  echo "zipalign version:"; ZA=$(ls "$ANDROID_HOME/build-tools"/*/zipalign | sort -V | tail -1); echo "zipalign=$ZA"; "$ZA" -version 2>&1 || true
  echo "avdmanager/sdkmanager:"; "$SDKMANAGER_BIN/sdkmanager" --version 2>&1 || true
  echo "emulator version:"; "$ANDROID_HOME/emulator/emulator" -version 2>&1 || true
} >> "$SDKVER" 2>&1

AVD_NAME="ZA_T3_${MODE}_16K"
SELECTED_IMG=""
WINNER_TAG=""
WINNER_PAGE_SIZE=""
WINNER_GUEST_ABI=""

try_image() {
  local IMG="$1" TAG="$2"
  echo "=== Attempting image $IMG ==="
  "$SDKMGR" "$IMG" > "$E/environment/sdkmanager-$TAG.log" 2>&1 || { echo "sdkmanager failed for $IMG" >> "$E/environment/sdkmanager-$TAG.log"; return 1; }
  # Clean previous AVD/emulator before fresh instance.
  adb start-server >/dev/null 2>&1 || true
  adb emu kill >/dev/null 2>&1 || true
  pkill -f "emulator.*$AVD_NAME" >/dev/null 2>&1 || true
  sleep 5
  "$AVDMGR" list device > "$E/environment/avdmanager-devices-$TAG.log" 2>&1 || true
  local DEV_ID
  DEV_ID=$(python3 - "$E/environment/avdmanager-devices-$TAG.log" <<'PY'
import re, sys
txt=open(sys.argv[1], errors='replace').read()
ids=re.findall(r'id:\s*\d+\s+or\s+"([^"]+)"', txt)
pref=[x for x in ids if x in ('pixel_6','pixel_7','pixel','pixel_5','pixel_4a')]
print(pref[0] if pref else (next((x for x in ids if 'pixel' in x), ids[0] if ids else '')))
PY
)
  echo "AVDMGR selected device id=$DEV_ID for $TAG" > "$E/environment/avd-create-$TAG.log"
  yes no 2>/dev/null | timeout 180 "$AVDMGR" create avd --force -n "$AVD_NAME" -k "$IMG" ${DEV_ID:+-d "$DEV_ID"} -c 8192M >> "$E/environment/avd-create-$TAG.log" 2>&1 || true
  local CFG="$HOME/.android/avd/$AVD_NAME.avd/config.ini"
  local INI="$HOME/.android/avd/$AVD_NAME.ini"
  local SYSREL="system-images/${IMG#system-images;}" # package tail (not exact path; computed below properly)
  # Compute exact system-image directory inside ANDROID_HOME from package id.
  local IMG_PATH
  IMG_PATH=$(python3 - "$ANDROID_HOME" "$IMG" <<'PY'
import sys
sdk, pkg = sys.argv[1:]
_, rest = pkg.split(';', 1)
parts = rest.split(';')
p = sdk + '/system-images/' + '/'.join(parts)
print(p)
PY
)
  if [[ ! -f "$CFG" || ! -f "$INI" ]]; then
    echo "avdmanager did not create AVD files; creating explicit standard AVD config for disposable run (avdmanager logs retained)." >> "$E/environment/avd-create-$TAG.log"
    mkdir -p "$HOME/.android/avd/$AVD_NAME.avd"
    printf 'avd.ini.encoding=UTF-8\npath=%s\npath.rel=avd/%s.avd\ntarget=android-%s\n' \
      "$HOME/.android/avd/$AVD_NAME.avd" "$AVD_NAME" "$(echo "$IMG" | cut -d';' -f2 | sed 's/android-//')" > "$INI"
    cat > "$CFG" <<EOF
AvdId=$AVD_NAME
avd.ini.encoding=UTF-8
abi.type=$EXPECT_GUEST_ABI
hw.cpu.arch=$([[ "$MODE" == arm64 ]] && echo arm64 || echo x86_64)
hw.cpu.ncore=4
hw.ramSize=4096
disk.dataPartition.size=8192
hw.lcd.width=1080
hw.lcd.height=2400
hw.lcd.density=420
image.sysdir.1=${IMG_PATH#"$ANDROID_HOME"/}/
tag.id=google_apis_ps16k
tag.display=Google APIs
PlayStore.enabled=false
fastboot.chosenSnapshotFile=
EOF
  fi
  # Ensure resource settings without touching product configuration.
  python3 - "$CFG" "$IMG_PATH" <<'PY'
import pathlib, sys
p=pathlib.Path(sys.argv[1]); imgp=pathlib.Path(sys.argv[2])
kv={}; order=[]
for ln in p.read_text().splitlines():
    if '=' in ln:
        k,v=ln.split('=',1); k=k.strip(); order.append(k); kv[k]=v.strip()
kv.update({'hw.ramSize':'4096','disk.dataPartition.size':'8192','hw.cpu.ncore':'4'})
if imgp.is_dir():
    # Store relative path with trailing slash as AVD manager convention.
    kv['image.sysdir.1']=str(imgp.relative_to(pathlib.Path(__import__('os').environ['ANDROID_HOME']))) + '/'
p.write_text('\n'.join(f'{k}={kv[k]}' for k in dict.fromkeys(order))+'\n')
PY
  cp "$CFG" "$E/environment/config-$TAG.ini" 2>/dev/null || true
  cp "$INI" "$E/environment/avd-$TAG.ini" 2>/dev/null || true
  "$ANDROID_HOME/emulator/emulator" -list-avds > "$E/environment/avd-list-$TAG.txt" 2>&1 || true
  (cd "$ROOT" && exec "$ANDROID_HOME/emulator/emulator" -avd "$AVD_NAME" -no-window -no-audio -no-boot-anim -wipe-data -no-snapshot -no-snapshot-save -gpu swiftshader_indirect -memory 4096 -cores 4 < /dev/null) > "$E/environment/emulator-$TAG.log" 2>&1 &
  local EMU_PID=$!
  echo "$EMU_PID" > "$RUNNER_TEMP/emulator-$TAG.pid"
  echo "emulator pid=$EMU_PID launch at $(date -u +%FT%TZ)" > "$E/environment/boot-progress-$TAG.log"
  local ok=0
  for i in $(seq 1 135); do
    sleep 20
    local state bc
    state=$(adb devices 2>/dev/null | awk 'NR>1 && $1 ~ /^emulator-/ {print $2; exit}' | tr -d '\r')
    bc=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n' || true)
    echo "poll=$i t=$((i*20))s state=$state boot_completed=$bc emu_alive=$(kill -0 $EMU_PID 2>/dev/null && echo yes || echo no)" >> "$E/environment/boot-progress-$TAG.log"
    if ! kill -0 "$EMU_PID" 2>/dev/null; then
      echo "emulator process exited" >> "$E/environment/boot-progress-$TAG.log"
      ok=2; break
    fi
    if [[ "$state" == "device" && "$bc" == "1" ]]; then
      ok=1; break
    fi
  done
  local facts="$E/environment/facts-$TAG.txt"
  {
    echo "=== facts for $IMG ($TAG) at $(date -u +%FT%TZ) ==="
    echo "IMAGE_PACKAGE=$IMG"
    echo "BOOT_OK_FLAG=$ok"
    echo "=== adb devices -l ==="; adb devices -l 2>&1 || true
    echo "=== adb shell uname -a ==="; adb shell uname -a 2>&1 || true
    echo "=== adb shell getconf PAGE_SIZE ==="; adb shell getconf PAGE_SIZE 2>&1 || true
    echo "=== adb shell getprop ro.build.version.sdk ==="; adb shell getprop ro.build.version.sdk 2>&1 || true
    echo "=== adb shell getprop ro.build.fingerprint ==="; adb shell getprop ro.build.fingerprint 2>&1 || true
    echo "=== additional ABI / accel props ==="
    for pr in ro.product.cpu.abi ro.product.cpu.abilist ro.product.cpu.abilist64 ro.boot.hardware ro.kernel.qemu ro.hardware; do
      printf '%s=' "$pr"; adb shell getprop "$pr" 2>/dev/null | tr -d '\r\n'; echo
    done
    echo "=== host acceleration check ==="; "$ANDROID_HOME/emulator/emulator" -accel-check 2>&1 || true
  } > "$facts" 2>&1
  if [[ "$ok" == "1" ]]; then
    adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
    adb exec-out screencap -p > "$E/runtime/screenshots/00-boot-$TAG.png" 2>/dev/null || true
  fi
  local ps val
  ps=$(adb shell getconf PAGE_SIZE 2>/dev/null | tr -d '\r\n' || true)
  val=$(adb shell getprop ro.product.cpu.abi 2>/dev/null | tr -d '\r\n' || true)
  echo "CAPTURED_PAGE_SIZE=$ps GUEST_ABI=$val" >> "$facts"
  if [[ "$ok" == "1" && "$ps" == "16384" ]]; then
    SELECTED_IMG="$IMG"
    WINNER_TAG="$TAG"
    WINNER_PAGE_SIZE="$ps"
    WINNER_GUEST_ABI="$val"
    return 0
  fi
  return 2
}

try_image "$IMG1" primary || RC1=$?
RC1=${RC1:-0}
if [[ "$RC1" != "0" && -n "$IMG2" ]]; then
  echo "Primary image did not produce a verified 16KB boot; trying fallback $IMG2 (all logs retained)." >> "$E/environment/boot-attempts.log"
  try_image "$IMG2" fallback || true
fi

{
  echo "SCOPE_NOTE=$SCOPE_NOTE"
  for t in primary fallback; do
    if [[ -f "$E/environment/facts-$t.txt" ]]; then cat "$E/environment/facts-$t.txt"; fi
  done
} > "$E/environment/emulator-device-facts.txt"
{
  echo "SELECTED_IMAGE_PACKAGE=${SELECTED_IMG:-NONE}"
  for t in primary fallback; do
    if [[ -f "$E/environment/facts-$t.txt" ]]; then grep 'CAPTURED_PAGE_SIZE=' "$E/environment/facts-$t.txt" | sed "s/^/$t: /"; fi
  done
} > "$E/environment/page-size.txt"
{
  echo "SELECTED_IMAGE_PACKAGE=${SELECTED_IMG:-NONE}"
  echo "WINNER_TAG=${WINNER_TAG:-NONE}"
  echo "GUEST_ABI_AT_GATE=${WINNER_GUEST_ABI:-UNKNOWN}"
  echo "HOST_UNAME_M=$(uname -m)"
  echo "AVD_NAME=$AVD_NAME"
  echo "LAUNCH_FLAGS=-no-window -no-audio -no-boot-anim -wipe-data -no-snapshot -gpu swiftshader_indirect -memory 4096 -cores 4"
  echo "ACCEL_CHECK:"
  "$ANDROID_HOME/emulator/emulator" -accel-check 2>&1 || true
} > "$E/environment/emulator-config.txt"

if [[ -n "$SELECTED_IMG" ]]; then
  python3 "$DRIVERS/smoke.py" --apk "$APK" --abi "$ABI" --evidence "$E" --image-package "$SELECTED_IMG" --avd-name "$AVD_NAME" > "$E/runtime/smoke-driver.log" 2>&1 || true
  tail -n 60 "$E/runtime/smoke-driver.log"
else
  python3 - "$E" <<'PY'
import csv, datetime, pathlib, sys
e=pathlib.Path(sys.argv[1]); now=datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
cases=[('A','冷启动'),('B','页面导航'),('C','本地 Runtime'),('D','前后台'),('E','进程重启'),('F','持续运行')]
with open(e/'runtime/test-matrix.csv','w',newline='') as f:
    w=csv.writer(f); w.writerow(['case','name','start','end','expected','actual','result','evidence','notes'])
    for cid,name in cases:
        w.writerow([cid,name,now,now,'16KB emulator smoke','No verified 16KB emulator boot','NOT_RUN','environment/emulator-device-facts.txt','T3_EMULATOR_NOT_16K or guest failed to boot (see logs)'])
PY
  echo "No verified 16KB emulator boot; runtime cases NOT_RUN. See environment/emulator-*.log and boot-progress-*.log" > "$E/runtime/sanitized-logcat.txt"
fi

# Keep emulator stderr/stdout logs inside environment (already there), kill emulator cleanly at end.
adb emu kill >/dev/null 2>&1 || true

python3 - "$E" "$RT_RC" "$APK_RC" <<'PY'
import json, pathlib, sys
e = pathlib.Path(sys.argv[1])
static = json.loads((e/'static/static-summary.json').read_text()) if (e/'static/static-summary.json').is_file() else {}
auto = json.loads((e/'runtime/auto-summary.json').read_text()) if (e/'runtime/auto-summary.json').is_file() else {}
summary = dict(
    mode=__import__('os').environ['MODE'], source_sha=__import__('os').environ['SOURCE_SHA'],
    build_runtime_rc=int(sys.argv[2]), build_apk_rc=int(sys.argv[3]),
    static=static, runtime_auto=auto,
    selected_image=next((ln.split('=',1)[1] for ln in (e/'environment/page-size.txt').read_text().splitlines() if ln.startswith('SELECTED_IMAGE_PACKAGE=')), 'NONE'),
)
(e/'summary.json').write_text(json.dumps(summary, indent=2, ensure_ascii=False)+'\n')
PY

# Deterministic self-verifying manifest (excludes itself; scripts and logs included).
(cd "$E" && find . -type f ! -name SHA256SUMS.txt -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS.txt && sha256sum -c --quiet SHA256SUMS.txt)
echo "Evidence directory complete: $(du -sh "$E" | cut -f1), files=$(find "$E" -type f | wc -l)"
exit 0
