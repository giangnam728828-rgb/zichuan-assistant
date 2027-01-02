#!/usr/bin/env bash
# Run from the PR app/ directory. Never rewrites Golden references.
set -euo pipefail
D=$(realpath "$(dirname "$0")")
export PUB_CACHE=/root/r003/pub PATH=/root/r003/flutter/bin:$PATH DSH_TEST_FONT_DIR=/root/r003/deps/usr/share/fonts/opentype/noto CI=true FLUTTER_SUPPRESS_ANALYTICS=true LC_ALL=C.UTF-8 TZ=Asia/Taipei
unset DSH_TEST_LANG DSH_TEST_GOLDEN_OUT
[[ $(git rev-parse HEAD) == 797964772d3dd0628dd99c409a7743ccefe50eb3 ]]
exec 8>"$D/flutter.lock"
flock 8
run() {
  local stem=$1 rc=0; shift
  local log="$D/logs/$stem.log"
  [[ ! -e $log ]] || { echo "Will not overwrite $log"; exit 2; }
  {
    date -Is; printf 'command: '; printf '%q ' "$@"; printf '\n'
    "$@" || rc=$?
    printf 'exit=%s end=%s\n' "$rc" "$(date -Is)"
  } > "$log" 2>&1
  echo "$stem exit=$rc"
  return "$rc"
}
sha256sum -c "$D/before/lock.sha256"
sha256sum -c "$D/before/references.sha256"
case "${1:?stage}" in
  golden)
    # Archive only this invocation's freshly written failure images.
    stamp=$(date +%s); rc=0
    run golden flutter test --no-pub --concurrency=1 --reporter expanded --file-reporter "json:$D/logs/golden.jsonl" --name '^auto-approve mode \((dark|light)\)$' test/chat/chat_golden_test.dart || rc=$?
    mkdir "$D/after/chat"
    for f in test/chat/failures/auto_approve_{dark,light}_*.png; do
      if [[ -f "$f" && $(stat -c %Y "$f") -ge $stamp ]]; then cp -p "$f" "$D/after/chat/"; fi
    done;;
  main)
    stamp=$(date +%s); rc=0
    run main flutter test --no-pub --concurrency=1 --reporter expanded --file-reporter "json:$D/logs/main.jsonl" \
      test/collab/shared_viewport_test.dart test/chat/chat_top_boundary_test.dart test/chat/jump_hysteresis_test.dart \
      test/chat/scroll_settle_test.dart test/chat/dock/dock_chat_screen_test.dart test/chat/auto_approve_test.dart \
      test/pets/builtin_pet_test.dart test/pets/pet_parts_test.dart test/chat/auto_approve_viewport_test.dart \
      test/pets/pet_import_test.dart test/settings/settings_hub_geometry_test.dart || rc=$?
    mkdir "$D/after/pets"
    for f in test/pets/failures/{pet_settings_dark,pet_settings_light,en_pet_settings_light}_*.png; do
      if [[ -f "$f" && $(stat -c %Y "$f") -ge $stamp ]]; then cp -p "$f" "$D/after/pets/"; fi
    done;;
  analyze)
    rc=0
    run analyze dart analyze lib/ui/pets/pet_menu.dart lib/ui/pets/pet_settings_page.dart test/chat/scroll_settle_test.dart \
      test/chat/auto_approve_viewport_test.dart test/pets/builtin_pet_test.dart test/pets/pet_parts_test.dart test/pets/support.dart || rc=$?;;
  *) exit 2;;
esac
sha256sum -c "$D/before/lock.sha256"
sha256sum -c "$D/before/references.sha256"
exit "$rc"
