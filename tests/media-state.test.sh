#!/usr/bin/env bash
# MediaState must choose its player from list and playback-state changes (also
# for non-active players), without a polling timer, and a debounced seek must
# reach only the player and track it was aimed at. Runs MediaStateSmoke.qml
# against fake QML players.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
qs_root="$repo_root/quickshell/.config/quickshell"
test_root=$(mktemp -d -t media-state-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

command -v quickshell >/dev/null 2>&1 || {
  printf 'skip: quickshell is not installed\n'
  exit 0
}

log=$test_root/smoke.log
HOME=$test_root QT_QPA_PLATFORM=offscreen \
  timeout 30 quickshell -p "$qs_root/MediaStateSmoke.qml" >"$log" 2>&1 || true
if grep -Eq '(^|[[:space:]])FAIL' "$log" || ! grep -Fq 'ok: media state smoke' "$log"; then
  sed -n '1,80p' "$log" >&2
  fail 'MediaStateSmoke.qml did not pass'
fi

! grep -Fq 'interval: 1000' "$qs_root/MediaState.qml" || fail 'MediaState still has a 1 s timer'

printf 'ok: media state is event-driven\n'
