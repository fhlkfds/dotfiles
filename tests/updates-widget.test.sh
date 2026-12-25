#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
state="$repo_root/quickshell/.config/quickshell/UpdatesState.qml"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

# pollTimer.restart() is called from both onExited handlers. With
# triggeredOnStart the restart fired the timer immediately, so every finished
# check started the next one and the AUR was queried until it returned 429.
# Kept as a text check: a QML Timer property the node fixtures cannot exercise.
! grep -Eq '^\s*triggeredOnStart:\s*true' "$state" ||
  fail 'poll timer fires on start, so restarting it re-runs the check immediately'

node "$repo_root/tests/updates-widget.logic.test.js" "$state"

node "$repo_root/tests/theme-contrast.logic.test.js"

if command -v quickshell >/dev/null; then
  home=$(mktemp -d)
  trap 'rm -rf "$home"' EXIT
  mkdir -p "$home/run"
  output=$(HOME="$home" XDG_RUNTIME_DIR="$home/run" QT_QPA_PLATFORM=offscreen timeout 30 \
    quickshell -p "$repo_root/quickshell/.config/quickshell/UpdatesSmoke.qml" 2>&1) || true
  grep -q 'ok: Updates panel' <<<"$output" && ! grep -q 'FAIL' <<<"$output" ||
    fail "updates smoke: $(grep -E 'ok  |FAIL|ERROR|TypeError' <<<"$output" | head -20)"
else
  printf 'skip: quickshell not installed\n'
fi

# The workspace rule must not capture unrelated applications with this title.
grep -Fq 'class' <<<"$(grep -F 'System Update' "$repo_root/hypr/.config/hypr/conf/window_rules.lua")" ||
  fail 'updater workspace rule matches unrelated application titles'

printf 'updates widget: ok\n'
