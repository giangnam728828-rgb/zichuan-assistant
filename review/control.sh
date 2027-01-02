#!/usr/bin/env bash
# Isolated same-host control. Only the five unchanged Golden cases are executed.
set -euo pipefail
D=$(realpath "$(dirname "$0")")
SRC=${1:?supply local object repository}
B=f567728ac489115953ed7f110d2c3c39caaea68f
H=e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654
export GIT_OPTIONAL_LOCKS=0 GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL=''
export PATH=/root/r003/flutter/bin:$PATH PUB_CACHE=/root/r003/pub DSH_TEST_FONT_DIR=/root/r003/deps/usr/share/fonts/opentype/noto CI=true FLUTTER_SUPPRESS_ANALYTICS=true LC_ALL=C.UTF-8 TZ=Asia/Taipei
unset DSH_TEST_LANG DSH_TEST_GOLDEN_OUT
[[ "$(git -C "$SRC" rev-parse "$B^{tree}")" == 61890f8a25789af7945d33fb63429a642f7f6590 ]]
[[ "$(git -C "$SRC" rev-parse "$H^{tree}")" == ace490904ce9c9852f8cd7a3c2d4706988436721 ]]
paths=(app/lib app/test app/pubspec.yaml app/pubspec.lock app/analysis_options.yaml app/l10n.yaml app/assets app/shaders packages)
for part in app/test/chat/chat_golden_test.dart app/test/pets/pet_parts_test.dart app/test/chat/goldens app/test/pets/goldens app/pubspec.lock app/test/support/test_fonts.dart; do
  a=$(git -C "$SRC" rev-parse "$B:$part")
  [[ $a == "$(git -C "$SRC" rev-parse "$H:$part")" ]]
  echo "B=H $a $part"
done
mkdir "$D/base" "$D/base/tree"
git -C "$SRC" archive "$B" "${paths[@]}" | tar xf - -C "$D/base/tree"
git -C "$SRC" ls-tree -rz "$B" -- "${paths[@]}" | python3 -c '
from pathlib import Path
import sys, hashlib
root=Path(sys.argv[1]); n=0
for ent in sys.stdin.buffer.read().split(b"\0"):
    if not ent: continue
    header,name=ent.split(b"\t",1); mode,kind,oid=header.split(); path=root/name.decode()
    assert mode in [b"100644",b"100755"] and kind==b"blob" and not path.is_symlink(), name
    body=path.read_bytes()
    assert hashlib.sha1(b"blob %d\0" % len(body)+body).hexdigest()==oid.decode(), name
    n+=1
print("B verified Git blobs:",n)
' "$D/base/tree"
(
  cd "$D/base/tree/app"
  date -Is
  exec 8>"$D/flutter.lock"
  flock 8
  sha256sum -c "$D/before/lock.sha256"
  sha256sum -c "$D/before/references.sha256"
  flutter pub get --offline --enforce-lockfile
  cmd=(flutter test --no-pub --concurrency=1 --reporter expanded --name '^(auto-approve mode \((dark|light)\)|宠物设置 golden \((dark|light|en)\))$' test/chat/chat_golden_test.dart test/pets/pet_parts_test.dart)
  printf 'command: '; printf '%q ' "${cmd[@]}"; printf '\n'
  rc=0; "${cmd[@]}" || rc=$?
  echo "base_flutter_exit=$rc"; date -Is
  sha256sum -c "$D/before/lock.sha256"
  sha256sum -c "$D/before/references.sha256"
  for name in pets chat; do
    if [[ -d test/$name/failures ]]; then cp -a "test/$name/failures" "$D/base/$name"; fi
  done
  exit "$rc"
)
