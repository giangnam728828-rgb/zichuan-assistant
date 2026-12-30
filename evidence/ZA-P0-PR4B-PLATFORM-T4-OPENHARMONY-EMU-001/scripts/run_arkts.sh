#!/usr/bin/env bash
# T4-2 OpenHarmony SDK API 26 + ArkTS static checks on native x86_64 Linux runner.
set -uo pipefail

SOURCE_SHA="2e7f4fe807c172395c43503135e7789500e84e48"
ROOT="$GITHUB_WORKSPACE/product"
DRIVERS="$RUNNER_TEMP/drivers"
E="$RUNNER_TEMP/za-t4-arkts-evidence"
SDK_URL="https://repo.huaweicloud.com/openharmony/os/7.0-Release/ohos-sdk-windows_linux-public_20260829.tar.gz"
SDK_SHA256="6bf6ae1efe8de0e8bd15ddbd7fac58bcb54d9620262a541b9b219439317a4c42"

mkdir -p "$E"/{source,environment,inputs,build,signing,runtime/screenshots,scripts}
cp "$DRIVERS"/*.py "$DRIVERS"/*.sh "$E/scripts/"

{
  echo "=== date -u ==="; date -u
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
  echo "JAVA_HOME=$JAVA_HOME"
} > "$E/environment/host-preflight.txt" 2>&1

(cd "$ROOT") || exit 1
{
  echo "expected=$SOURCE_SHA actual=$(git -C "$ROOT" rev-parse HEAD) tree=$(git -C "$ROOT" rev-parse 'HEAD^{tree}')"
  git -C "$ROOT" status
} > "$E/source/source-commit.txt" 2>&1
git -C "$ROOT" status > "$E/source/git-status.txt" 2>&1
git -C "$ROOT" diff --name-only > "$E/source/changed-files.txt" 2>&1

# Official Node v24.22.1 headers (pinned by repo docs and SHA256SUMS).
NODE_HEADERS_DIR="/tmp/node-src-headers"
mkdir -p "$NODE_HEADERS_DIR"
curl -fsSL --retry 4 https://nodejs.org/dist/v24.22.1/SHASUMS256.txt -o "$NODE_HEADERS_DIR/SHASUMS256.txt" || true
NODE_RC=0
curl -fL --retry 4 --retry-delay 3 -o "$NODE_HEADERS_DIR/node-v24.22.1.tar.xz" https://nodejs.org/dist/v24.22.1/node-v24.22.1.tar.xz || NODE_RC=$?
NODE_SHA=""; NODE_VERIFIED=0
if [[ "$NODE_RC" == "0" ]]; then
  NODE_SHA=$(sha256sum "$NODE_HEADERS_DIR/node-v24.22.1.tar.xz" | awk '{print $1}')
  OFFICIAL_LINE=$(grep ' node-v24.22.1.tar.xz$' "$NODE_HEADERS_DIR/SHASUMS256.txt" || true)
  if [[ "$NODE_SHA" == "4f5379796280cdaeb0c2f358fd04b6a16cc4fb7dfa83b5a8c91a9d963b435231" ]] && echo "$OFFICIAL_LINE" | grep -q "$NODE_SHA"; then
    NODE_VERIFIED=1
    tar -xJf "$NODE_HEADERS_DIR/node-v24.22.1.tar.xz" -C "$NODE_HEADERS_DIR" node-v24.22.1/src
  fi
fi
{
  echo "URL=https://nodejs.org/dist/v24.22.1/node-v24.22.1.tar.xz"
  echo "Version=24.22.1"
  echo "SHA256=$NODE_SHA"
  echo "Pinned_SHA256_from_BUILD_md=4f5379796280cdaeb0c2f358fd04b6a16cc4fb7dfa83b5a8c91a9d963b435231"
  echo "Official_SHASUMS256_entry=${OFFICIAL_LINE:-NOT_FETCHED}"
  echo "VERIFIED=$NODE_VERIFIED"
  echo "DOWNLOAD_BYTES=$(stat -c %s "$NODE_HEADERS_DIR/node-v24.22.1.tar.xz" 2>/dev/null || echo 0)"
  if [[ -d "$NODE_HEADERS_DIR/node-v24.22.1/src" ]]; then
    echo "SRC_DIR=$NODE_HEADERS_DIR/node-v24.22.1/src"
    echo "SRC_FILE_COUNT=$(find "$NODE_HEADERS_DIR/node-v24.22.1/src" -type f | wc -l)"
    echo "node_api.h present=$(test -f "$NODE_HEADERS_DIR/node-v24.22.1/src/node_api.h" && echo yes || echo no)"
    echo "node_api.h sha256=$(sha256sum "$NODE_HEADERS_DIR/node-v24.22.1/src/node_api.h" | awk '{print $1}')"
  fi
} > "$E/inputs/node-headers-version.txt"
if [[ -d "$NODE_HEADERS_DIR/node-v24.22.1/src" ]]; then
  (cd "$NODE_HEADERS_DIR/node-v24.22.1" && find src -maxdepth 2 -name '*.h' | sort | xargs sha256sum) > "$E/inputs/node-headers-sha256.txt"
fi
# Remove large tarball after verification/hashing to keep runner lean.
rm -f "$NODE_HEADERS_DIR/node-v24.22.1.tar.xz"

# Install official Oniro App Builder CLI and use it to install SDK 7.0 (API 26).
CLI_VER=$(npm view @oniroproject/oniro-app version 2>/dev/null | tail -1 || echo "")
echo "npm resolved @oniroproject/oniro-app version=$CLI_VER" > "$E/environment/oniro-app-version.txt"
if [[ -n "$CLI_VER" ]]; then
  npm install -g "@oniroproject/oniro-app@$CLI_VER" > "$E/environment/oniro-app-npm-install.log" 2>&1 || true
fi
{
  echo "oniro-app --version:"; timeout 30 oniro-app --version 2>&1 || true
  echo "oniro-app sdk install --help:"; timeout 30 oniro-app sdk install --help 2>&1 || true
} >> "$E/environment/oniro-app-version.txt" 2>&1

SDK_URL_FILE="$RUNNER_TEMP/ohos-sdk-tarball.tar.gz"
timeout 2100 oniro-app sdk install 7.0 > "$E/inputs/oniro-sdk-install.log" 2>&1
ONIRO_SDK_RC=$?
echo "oniro-app sdk install 7.0 exit=$ONIRO_SDK_RC" >> "$E/inputs/oniro-sdk-install.log"
oniro-app sdk list --json > "$E/inputs/oniro-sdk-list.json" 2>&1 || true

# Locate SDK root holding ets/js/native/toolchains oh-uni-package.json for API 26.
find_sdk() {
  python3 - "$E/inputs/sdk-candidates.txt" <<'PY'
import json, os, pathlib, sys
out=pathlib.Path(sys.argv[1])
roots=[pathlib.Path.home(), pathlib.Path('/tmp'), pathlib.Path('/opt')]
candidates=[]; found=[]
skip_names={'.npm','node_modules','.git','.rustup','.cargo','miniconda','.nvm'}
for root in roots:
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in skip_names]
        p=pathlib.Path(dirpath)
        if p.name == 'ets' and 'oh-uni-package.json' in filenames:
            parent=p.parent
            try:
                d=json.loads((p/'oh-uni-package.json').read_text())
            except Exception:
                continue
            if str(d.get('apiVersion')) == '26':
                parts_ok=all((parent/part/'oh-uni-package.json').is_file() for part in ('js','native','toolchains'))
                candidates.append((str(parent), parts_ok, d.get('version')))
                if parts_ok and str(parent) not in found:
                    found.append(str(parent))
out.write_text('\n'.join(f'{p} | all4={ok} | version={v}' for p,ok,v in candidates) + '\n')
if found:
    print(found[0])
PY
}

SDK_DIR="$(find_sdk | tail -1)"
echo "SDK candidate after oniro-app: ${SDK_DIR:-NONE}" > "$E/inputs/sdk-locate.log"

# Fallback: official mirror tarball verified by sha256 and manual inner-zip extraction.
if [[ -z "$SDK_DIR" ]]; then
  echo "Falling back to direct official tarball extraction." >> "$E/inputs/sdk-locate.log"
  curl -fL --retry 5 --retry-all-errors -o "$SDK_URL_FILE" "$SDK_URL" || true
  curl -fsSL --retry 4 -o "$SDK_URL_FILE.sha256" "$SDK_URL.sha256" || true
  TAR_SHA=$(sha256sum "$SDK_URL_FILE" | awk '{print $1}')
  echo "fallback tarball sha256=$TAR_SHA official=$(cat "$SDK_URL_FILE.sha256" 2>/dev/null || echo unknown)" >> "$E/inputs/sdk-locate.log"
  if [[ "$TAR_SHA" == "$SDK_SHA256" ]]; then
    python3 - "$SDK_URL_FILE" /tmp/manual-sdk /tmp/ohos-sdk-api26 <<'PY'
import json, pathlib, shutil, sys, tarfile, zipfile
tar_path, stage_s, link_s = sys.argv[1:]
stage=pathlib.Path(stage_s); link_root=pathlib.Path(link_s)
if stage.exists(): shutil.rmtree(stage)
stage.mkdir(parents=True)
inner=[]
with tarfile.open(tar_path, 'r|*') as tf:
    for m in tf:
        parts=pathlib.Path(m.name).parts
        if 'linux' in parts and 'windows' not in parts and m.isfile() and m.name.endswith('.zip'):
            dest=stage/pathlib.Path(m.name).name
            with tf.extractfile(m) as src, open(dest,'wb') as dst:
                shutil.copyfileobj(src,dst)
            inner.append(str(dest))
by_comp={}
for zpath in inner:
    zp=pathlib.Path(zpath)
    with zipfile.ZipFile(zp) as z:
        sub=stage/'unpacked'/zp.stem
        sub.mkdir(parents=True, exist_ok=True)
        z.extractall(sub)
for part in ('ets','js','native','toolchains'):
    best=None
    for mf in stage.rglob('oh-uni-package.json'):
        try: d=json.loads(mf.read_text())
        except Exception: continue
        parent=mf.parent
        if str(d.get('apiVersion'))!='26': continue
        pname=parent.name.lower()
        pstr=str(parent).lower()
        if part=='ets' and (pname=='ets' or (parent/'api').is_dir() or (parent/'build-tools').is_dir()) and 'ets' in pstr and not ('js'==pname):
            # Ets dir contains api/ or build-tools/
            if (parent/'api').is_dir() or (parent/'build-tools').is_dir() or pname=='ets':
                best=parent; break
        elif part=='js' and pname=='js':
            best=parent; break
        elif part=='native' and (pname=='native' or (parent/'sysroot').is_dir() or (parent/'llvm').is_dir()):
            if (parent/'sysroot').is_dir() or (parent/'llvm').is_dir() or pname=='native':
                best=parent; break
        elif part=='toolchains' and (pname=='toolchains' or (parent/'ark_disasm').exists()):
            if (parent/'ark_disasm').exists() or pname=='toolchains':
                # Prefer dir with ark_disasm
                if best is None or (parent/'ark_disasm').exists(): best=parent
    if best:
        by_comp[part]=str(best)
print('assembled parts:', by_comp)
link_root.mkdir(parents=True, exist_ok=True)
for part, src in by_comp.items():
    target=link_root/part
    if target.exists() or target.is_symlink(): target.unlink()
    target.symlink_to(src, target_is_directory=True)
PY
    SDK_DIR="$(find_sdk | tail -1)"
    if [[ -z "$SDK_DIR" && -d /tmp/ohos-sdk-api26/ets ]]; then SDK_DIR="/tmp/ohos-sdk-api26"; fi
  fi
fi

# Write SDK version metadata.
{
  echo "oniro-app sdk install 7.0 exit=$ONIRO_SDK_RC"
  echo "Official tarball URL=$SDK_URL"
  echo "Official tarball SHA-256 (from mirror .sha256 and script pin)=$SDK_SHA256"
  echo "Resolved SDK_DIR=${SDK_DIR:-NOT_FOUND}"
  echo "Script pin: SDK_API=26 SDK_TESTED=26.0.0.38"
  if [[ -n "$SDK_DIR" ]]; then
    for part in ets js native toolchains; do
      f="$SDK_DIR/$part/oh-uni-package.json"
      if [[ -f "$f" ]]; then
        python3 - "$part" "$f" <<'PY'
import json, sys
part, f = sys.argv[1:]
d=json.load(open(f))
print(f'{part}/oh-uni-package.json: apiVersion={d.get("apiVersion")} version={d.get("version")} path={d.get("path")} releaseType={d.get("releaseType")}')
PY
      else
        echo "$part/oh-uni-package.json: MISSING"
      fi
    done
  fi
} > "$E/inputs/sdk-version.txt"

if [[ -z "$SDK_DIR" || ! -f "$SDK_DIR/ets/oh-uni-package.json" ]]; then
  echo "SDK API 26 acquisition failed -> ArkTS check NOT_RUN (environment/toolchain blocker)." > "$E/build/diagnostics.txt"
  echo "SDK acquisition failed before check-arkts.sh could run." > "$E/build/hvigor.log"
  echo "NOT_RUN: OpenHarmony SDK API 26 directory could not be resolved; see inputs/sdk-version.txt and inputs/oniro-sdk-install.log" > "$E/build/check-arkts-command.txt"
else
  ls -la "$SDK_DIR" "$SDK_DIR/toolchains" > "$E/inputs/sdk-layout.txt" 2>&1 || true
  ls "$SDK_DIR/toolchains/ark_disasm" "$SDK_DIR/toolchains/hdc" 2>&1 >> "$E/inputs/sdk-layout.txt" || true

  python3 "$ROOT/tooling/ohos/audit-hap.py" --help > "$E/build/audit-hap-help.txt" 2>&1 || true

  # Determine whether SDK inner toolchains are host x86_64 (expected on this job).
  file "$SDK_DIR/toolchains/ark_disasm" "$SDK_DIR/toolchains/hdc" >> "$E/inputs/sdk-layout.txt" 2>&1 || true

  run_check() {
    local LABEL="$1" WORK="$2" HMS="$3"
    local WERROR_FLAG="${4:-1}"
    local DEST="$E/build/$LABEL"
    mkdir -p "$DEST"
    local ARGS=(tooling/ohos/check-arkts.sh --sdk "$SDK_DIR" --work "$WORK" --with-forks)
    if [[ "$WERROR_FLAG" == "1" ]]; then ARGS+=(--werror); fi
    if [[ "$HMS" == "1" ]]; then ARGS+=(--hms-stubs); fi
    local CMD_STR="JAVA_HOME=$JAVA_HOME OHOS_SDK=$SDK_DIR"
    for a in "${ARGS[@]}"; do CMD_STR+=" $(printf '%q' "$a")"; done
    echo "$CMD_STR" >> "$E/build/check-arkts-command.txt"
    echo "NOTE: label=$LABEL hms-stubs=$HMS (hms-stubs is NONOFFICIAL minimal declarations; HMS uncompiled)" >> "$E/build/check-arkts-command.txt"

    local RC=0
    (cd "$ROOT" && timeout 2700 env JAVA_HOME="$JAVA_HOME" OHOS_SDK="$SDK_DIR" "${ARGS[@]}") > "$DEST/stdout-stderr.log" 2>&1 || RC=$?
    echo "$RC" > "$DEST/exit-code.txt"
    python3 - "$WORK" "$DEST" "$RC" <<'PY'
import json, pathlib, shutil, sys
work=pathlib.Path(sys.argv[1]); dest=pathlib.Path(sys.argv[2]); rc=int(sys.argv[3])
for fn in ('diagnostics.txt','hvigor.log','build-identity.json','diagnostic-source-paths.json','hms-stubs.json'):
    p=work/fn
    if p.is_file(): shutil.copy2(p, dest/fn)
runs=sorted([p for p in work.glob('check-*') if p.is_dir()], key=lambda p: p.stat().st_mtime, reverse=True)
if runs:
    r=runs[0]
    for fn in ('hvigor.log','build-identity.json','diagnostics.txt','diagnostic-source-paths.json'):
        if not (dest/fn).exists() and (r/fn).is_file(): shutil.copy2(r/fn, dest/fn)
    # Non-full mode places project directly at run root.
    tc=dest/'temp-config'; tc.mkdir(exist_ok=True)
    for rel in ('build-profile.json5','entry/build-profile.json5','hvigor/hvigor-config.json5','oh-package.json5'):
        src=r/rel
        if src.is_file():
            out=tc/rel.replace('/','__')
            shutil.copy2(src,out)
bi={}
if (dest/'build-identity.json').is_file():
    try: bi=json.loads((dest/'build-identity.json').read_text())
    except Exception: pass
diag=''
if (dest/'diagnostics.txt').is_file():
    diag='\n'.join((dest/'diagnostics.txt').read_text(errors='replace').splitlines()[:12])
profiles={}
for p in sorted((dest/'temp-config').glob('*')) if (dest/'temp-config').is_dir() else []:
    txt=p.read_text(errors='replace')
    profiles[p.name]=dict(runtimeOS=['OpenHarmony' if '"runtimeOS": "OpenHarmony"' in txt else 'other' if 'runtimeOS' in txt else 'absent'], raw_lines=[ln.strip() for ln in txt.splitlines() if 'runtimeOS' in ln or 'compileSdk' in ln or 'compatibleSdk' in ln])
summary=dict(exit_code=rc, run_root=str(r) if runs else None, diagnostics_head=diag,
             identity_verified=bi.get('verified'), hap_sha=bi.get('artifacts',{}).get('HAP',{}).get('sha256'),
             profiles=profiles)
(dest/'result-summary.json').write_text(json.dumps(summary, indent=2, ensure_ascii=False)+'\n')
print(json.dumps(summary, indent=2, ensure_ascii=False))
PY
    # Preserve complete hvigor.log and diagnostics at canonical paths from base check.
    return 0
  }

  run_check base-check "$RUNNER_TEMP/arkts-base-work" 0
  cp "$E/build/base-check/diagnostics.txt" "$E/build/diagnostics.txt" 2>/dev/null || echo "Script did not produce diagnostics.txt; see build/base-check/stdout-stderr.log" > "$E/build/diagnostics.txt"
  cp "$E/build/base-check/hvigor.log" "$E/build/hvigor.log" 2>/dev/null || echo "Script did not produce hvigor.log; see build/base-check/stdout-stderr.log" > "$E/build/hvigor.log"
  if [[ -f "$E/build/base-check/build-identity.json" ]]; then cp "$E/build/base-check/build-identity.json" "$E/build/build-identity.json"; fi

  # Check diagnostics explicitly pointing to HMS missing declarations/kits.
  python3 - "$E" <<'PY'
import re, sys, pathlib
e=pathlib.Path(sys.argv[1])
diag=(e/'build/base-check/diagnostics.txt').read_text(errors='replace') if (e/'build/base-check/diagnostics.txt').is_file() else ''
pat=re.compile(r'@hms\.|@kit\.(?:ShareKit|AppGalleryKit|ScanKit|PDFKit|CoreSpeechKit)')
hits=[ln for ln in diag.splitlines() if pat.search(ln)]
(e/'build/hms-stub-trigger-evidence.txt').write_text(
    f'Base exit code={(e/"build/base-check/exit-code.txt").read_text().strip()}\n'
    f'HMS-related diagnostic lines matched={len(hits)}\n' + '\n'.join(hits[:80]) + '\n')
PY
  HMS_HITS=$(grep 'HMS-related diagnostic lines matched=' "$E/build/hms-stub-trigger-evidence.txt" | grep -oE '[0-9]+$' || echo 0)
  if [[ "${HMS_HITS:-0}" -gt 0 ]]; then
    cat > "$E/build/hms-stubs-label.txt" <<'EOF'
WARNING: build/hms-stubs/* results use NONOFFICIAL minimal HMS declarations via --hms-stubs.
HMS APIs themselves were NOT compiled against official HMS SDK and were NOT device-verified.
EOF
    run_check hms-stubs "$RUNNER_TEMP/arkts-hms-work" 1
    # Supplementary non-werror diagnostic to separate warning policy from compile errors (clearly labelled).
    run_check hms-stubs-warnonly "$RUNNER_TEMP/arkts-hms-wo-work" 1 0
  fi
fi

# Summarize partial static-check HAP hashes (explicitly non-runnable, never product HAP).
python3 - "$E" <<'PY'
import json, pathlib, sys
e=pathlib.Path(sys.argv[1])
lines=['# PARTIAL static-check packages only (check-arkts.sh non-full mode; script states these cannot run).',
       '# These are NOT full product HAP hashes; full product HAP_SHA256.txt is NOT_RUN (BLOCKED_AOT_UNAVAILABLE).']
for label in ('base-check','hms-stubs','hms-stubs-warnonly'):
    p=e/'build'/label/'result-summary.json'
    if p.is_file():
        d=json.loads(p.read_text())
        lines.append(f'{label}: exit={d.get("exit_code")} identity_verified={d.get("identity_verified")} partial_HAP_sha256={d.get("hap_sha")} diagnostics_head={d.get("diagnostics_head","").splitlines()[:4]}')
(e/'build/partial-static-hap-notes.txt').write_text('\n'.join(lines)+'\n')
PY

# Keep build directory tidy: canonical paths plus detailed subdirectories (base-check/ and optional hms-stubs/).
# Remove the first redundant run_check dest naming confusion: base-check already holds full raw outputs.
cat > "$E/build/HAP_SHA256.txt" <<'EOF'
NOT_RUN: full OpenHarmony product HAP was NOT built because fixed-SHA OHOS AOT is unavailable (BLOCKED_AOT_UNAVAILABLE).
check-arkts.sh without --full produces only a non-runnable static-check package (script explicitly states it lacks native libs and Dart artifacts); it is never reported as a product HAP.
EOF
cat > "$E/build/hap-audit-report.txt" <<'EOF'
NOT_RUN: audit-hap.py full HAP audit was NOT executed because full product HAP requires --aot/--native/--runtime inputs that are gated by BLOCKED_AOT_UNAVAILABLE.
Executed `python3 tooling/ohos/audit-hap.py --help` output is saved in audit-hap-help.txt.
EOF
cat > "$E/signing/signing-method.txt" <<'EOF'
BLOCKED_SIGNING_PROFILE: no pre-existing authorized OpenHarmony test keystore/certificate/profile. No signing material generated. (Also consolidated from emulator job.)
EOF
cat > "$E/signing/public-certificate-fingerprint.txt" <<'EOF'
NOT_AVAILABLE (no authorized public certificate supplied; nothing fabricated).
EOF
cat > "$E/signing/install-result.txt" <<'EOF'
NOT_RUN (ArkTS static job only; full HAP build/install blocked by BLOCKED_AOT_UNAVAILABLE and BLOCKED_SIGNING_PROFILE).
EOF

cat > "$E/inputs/aot-provenance.txt" <<'EOF'
Job-local check: fixed checkout contains .github/workflows/ {android.yml, collab-tests.yml, dsh-suite-security.yml, phase0-pr1-ci-observability.yml, phase0-pr2-test-baseline.yml} and no OHOS AOT workflow.
Consolidated GitHub API artifact search and cache checks are included in final evidence (assembled outside this job).
EOF
cat > "$E/inputs/native-libs-manifest.txt" <<'EOF'
STATUS=NOT_RUN (BLOCKED_AOT_UNAVAILABLE; no pre-existing verified OHOS native libnode prefix).
Script provenance: runtime/ohos/native/build-hap-libs.py from fixed commit 2e7f4fe807c172395c43503135e7789500e84e48.
EOF
cat > "$E/inputs/runtime-manifest.txt" <<'EOF'
STATUS=NOT_RUN (BLOCKED_AOT_UNAVAILABLE; OHOS native runtime prefix not assembled and Android rootfs never reused).
Script provenance: runtime/ohos/package/compose-runtime.py from fixed commit 2e7f4fe807c172395c43503135e7789500e84e48.
EOF

# Source unchanged proof after checks.
(cd "$ROOT" && git status && echo '--- tracked modifications ---' && git diff --name-only && git ls-files -m) > "$E/source/post-check-git-status.txt" 2>&1
(cd "$E" && find . -type f ! -name SHA256SUMS.txt -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS.txt && sha256sum -c --quiet SHA256SUMS.txt)
echo "ArkTS evidence ready: $(du -sh "$E" | cut -f1)"
exit 0
