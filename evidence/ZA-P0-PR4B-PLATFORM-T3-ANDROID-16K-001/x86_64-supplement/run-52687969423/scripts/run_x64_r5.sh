#!/usr/bin/env bash
# T3-3 / T3-4 / T3-5 x86_64 16KB supplementary emulator smoke on exact verified APK artifact 18212200329.
set -uo pipefail

SOURCE_SHA="2e7f4fe807c172395c43503135e7789500e84e48"
APK_SHA_EXPECTED="05633a8fb3dcb3530660d6dc4faf7036af844da8c5d8c20b3fac47e401ba217c"
IMG="system-images;android-36;google_apis_ps16k;x86_64"
AVD_NAME="ZA_T3_x64_16K"
E="$RUNNER_TEMP/za-t3-evidence"
DRIVERS="$RUNNER_TEMP/drivers"
ROOT="$RUNNER_TEMP/x64-r5-work"
mkdir -p "$E"/{source,environment,build,static,runtime/screenshots,scripts} "$ROOT"
cp "$DRIVERS"/smoke_r5.py "$DRIVERS"/run_x64_r5.sh "$E/scripts/"

{
  echo "=== date -u ==="; date -u
  echo "=== uname -a ==="; uname -a
  echo "=== uname -m ==="; uname -m
  echo "=== lscpu ==="; lscpu
  echo "=== free -h ==="; free -h
  echo "=== df -h ==="; df -h
  echo "=== java -version ==="; java -version 2>&1 || true
  echo "=== python3 --version ==="; python3 --version
  echo "=== adb version ==="; "$ANDROID_HOME/platform-tools/adb" version 2>&1 || true
  echo "=== emulator -version ==="; "$ANDROID_HOME/emulator/emulator" -version 2>&1 || true
  echo "=== ls -l /dev/kvm ==="; ls -l /dev/kvm 2>&1 || true
  echo "=== KVM chmod + accel-check ==="
  sudo chmod 666 /dev/kvm 2>/dev/null || true
  ls -la /dev/kvm 2>&1 || true
  "$ANDROID_HOME/emulator/emulator" -accel-check 2>&1 || true
} > "$E/environment/host-preflight.txt" 2>&1

export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
SDKMGR=$(find "$ANDROID_HOME/cmdline-tools" -name sdkmanager -type f | sort -V | tail -1)
AVDMGR=$(find "$ANDROID_HOME/cmdline-tools" -name avdmanager -type f | sort -V | tail -1)

# Download exact APK built and audited in run 52673344643 (artifact id 18212200329).
GH_TOKEN_ENV="${GITHUB_TOKEN:-}"
curl -fL --retry 5 --retry-all-errors --retry-delay 5 -H "Authorization: Bearer $GH_TOKEN_ENV" \
  -o "$ROOT/artifact-18212200329.zip" "https://api.github.com/repos/giangnam728828-rgb/zichuan-assistant/actions/artifacts/18212200329/zip" || {
  echo "Artifact download failed" > "$E/build/download-failure.txt"; exit 2;
}
echo "artifact_zip_sha256=$(sha256sum "$ROOT/artifact-18212200329.zip" | awk '{print $1}') (API digest sha256:a4015c4de24b11e248f2df45e292a4135fb7fbca7fc274fea9e4eb8ae7e8e3c3)" > "$E/build/APK_SHA256.txt"
unzip -q -o "$ROOT/artifact-18212200329.zip" -d "$ROOT/apk"
APK="$ROOT/apk/app-x64-release.apk"
APK_SHA_GOT=$(sha256sum "$APK" | awk '{print $1}')
echo "APK_PATH=$APK" >> "$E/build/APK_SHA256.txt"
echo "APK_SIZE_BYTES=$(stat -c %s "$APK")" >> "$E/build/APK_SHA256.txt"
echo "APK_SHA256=$APK_SHA_GOT" >> "$E/build/APK_SHA256.txt"
echo "APK_SHA256_EXPECTED=$APK_SHA_EXPECTED" >> "$E/build/APK_SHA256.txt"
if [[ "$APK_SHA_GOT" != "$APK_SHA_EXPECTED" ]]; then
  echo "APK SHA-256 mismatch; refusing to install different APK." >> "$E/build/APK_SHA256.txt"
  exit 3
fi

BT_DIR=$(find "$ANDROID_HOME/build-tools" -maxdepth 1 -mindepth 1 -type d | sort -V | tail -1)
{
  echo "zipalign: $BT_DIR/zipalign"
  "$BT_DIR/zipalign" -c -P 16 -v 4 "$APK" > "$E/static/zipalign-report.txt" 2>&1
  echo "ZIPALIGN_EXIT=$?" | tee -a "$E/static/zipalign-report.txt"
  echo "apksigner: $BT_DIR/apksigner"
  "$BT_DIR/apksigner" verify --verbose --print-certs "$APK" > "$E/static/apksigner-report.txt" 2>&1
  echo "APKSIGNER_EXIT=$?" >> "$E/static/apksigner-report.txt"
  echo "aapt2 badging:"
  "$BT_DIR/aapt2" dump badging "$APK" 2>&1 | head -8 > "$E/build/apk-metadata.txt"
  cat "$E/build/APK_SHA256.txt" >> "$E/build/apk-metadata.txt"
} > "$E/build/tool-check.log" 2>&1

# Install 16KB x86_64 system image.
yes | "$SDKMGR" --licenses >/dev/null 2>&1 || true
"$SDKMGR" "$IMG" > "$E/environment/sdkmanager.log" 2>&1
ls -la "$ANDROID_HOME/system-images/android-36/google_apis_ps16k/x86_64/" > "$E/environment/system-image-files.txt" 2>&1 || true
cat "$ANDROID_HOME/system-images/android-36/google_apis_ps16k/x86_64/package.xml" 2>/dev/null | head -30 >> "$E/environment/system-image-files.txt" || true

{
  echo "image=$IMG"
  echo "host=$(uname -m)"
  echo "accel=kvm (see host-preflight.txt accel-check)"
} > "$E/environment/emulator-config.txt"

echo no | "$AVDMGR" create avd --force -n "$AVD_NAME" -k "$IMG" -c 8192M > "$E/environment/avdmanager-create.log" 2>&1 || true
mkdir -p "$HOME/.android/avd/$AVD_NAME.avd"
CFG="$HOME/.android/avd/$AVD_NAME.avd/config.ini"
cat > "$CFG" <<EOF
AvdId=$AVD_NAME
avd.ini.encoding=UTF-8
abi.type=x86_64
hw.cpu.arch=x86_64
hw.cpu.ncore=4
hw.ramSize=4096
disk.dataPartition.size=8192
hw.lcd.width=1080
hw.lcd.height=2400
hw.lcd.density=420
image.sysdir.1=system-images/android-36/google_apis_ps16k/x86_64/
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
cat "$CFG" >> "$E/environment/emulator-config.txt"
cp "$CFG" "$E/environment/config.ini"

(cd "$RUNNER_TEMP" && exec "$ANDROID_HOME/emulator/emulator" -avd "$AVD_NAME" -no-window -no-audio -no-boot-anim -wipe-data -no-snapshot -no-snapshot-save -gpu swiftshader_indirect -memory 4096 -cores 4 < /dev/null) > "$E/environment/emulator.log" 2>&1 &
EMU_PID=$!
echo "emulator pid=$EMU_PID launched $(date -u +%FT%TZ)" > "$E/environment/boot-progress.log"

OK=0
for i in $(seq 1 40); do
  sleep 15
  ST=$(adb devices 2>/dev/null | awk 'NR>1 && $1 ~ /^emulator-/ {print $2; exit}' | tr -d '\r')
  BC=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n' || true)
  echo "poll=$i t=$((i*15))s state=$ST boot_completed=$BC alive=$(kill -0 $EMU_PID 2>/dev/null && echo yes || echo no)" >> "$E/environment/boot-progress.log"
  if ! kill -0 "$EMU_PID" 2>/dev/null; then break; fi
  if [[ "$ST" == "device" && "$BC" == "1" ]]; then OK=1; break; fi
done

{
  echo "=== adb devices -l ==="; adb devices -l 2>&1
  echo "=== uname -a ==="; adb shell uname -a 2>&1
  echo "=== getconf PAGE_SIZE ==="; adb shell getconf PAGE_SIZE 2>&1
  echo "=== getprop ro.build.version.sdk ==="; adb shell getprop ro.build.version.sdk 2>&1
  echo "=== getprop ro.build.fingerprint ==="; adb shell getprop ro.build.fingerprint 2>&1
  echo "=== getprop ro.product.cpu.abi ==="; adb shell getprop ro.product.cpu.abi 2>&1
  echo "=== getprop ro.build.version.release ==="; adb shell getprop ro.build.version.release 2>&1
  echo "=== free -m (guest) ==="; adb shell free -m 2>&1
  echo "=== df -h (guest) ==="; adb shell df -h 2>&1
} > "$E/environment/emulator-device-facts.txt" 2>&1

if [[ "$OK" != "1" ]]; then
  python3 - "$E" <<'PY'
import csv, datetime, pathlib, sys
e=pathlib.Path(sys.argv[1]); now=datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
with open(e/'runtime/test-matrix.csv','w',newline='') as f:
    w=csv.writer(f); w.writerow(['case','name','start','end','expected','actual','result','evidence','notes'])
    for cid,nm in [('A','冷启动'),('B','页面导航'),('C','本地 Runtime'),('D','前后台'),('E','进程重启'),('F','持续运行')]:
        w.writerow([cid,nm,now,now,'boot completed + PAGE_SIZE=16384','16KB emulator failed to boot','NOT_RUN','environment/boot-progress.log; environment/emulator.log','Guest did not boot'])
PY
  echo "Emulator did not boot within window" >> "$E/environment/boot-progress.log"
  exit 0
fi

(cd "$ROOT" && PYTHONPATH= python3 "$DRIVERS/smoke_r5.py" --evidence "$E" --apk "$APK" --abi x86_64) > "$E/runtime/smoke-driver.log" 2>&1 || true
cat "$E/runtime/smoke-driver.log"
(cd "$E" && python3 - <<'PY'
import hashlib, pathlib
root=pathlib.Path('.')
mf=root/'SHA256SUMS.txt'
files=sorted(p for p in root.rglob('*') if p.is_file() and p!=mf)
mf.write_text(''.join(f'{hashlib.sha256(f.read_bytes()).hexdigest()}  {p.as_posix()}\n' for f in files))
PY
)
exit 0
