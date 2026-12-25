#!/usr/bin/env bash
# The Desktop modes menu: what it shows for each state, and that a click sends
# the right desktop-mode command. Opening the menu must start nothing.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
qs_root="$repo_root/quickshell/.config/quickshell"

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

if ! command -v quickshell >/dev/null 2>&1; then
  printf 'skip: quickshell not installed\n'
  exit 0
fi

test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT
mkdir -p "$test_root/.local/bin"
export FIXTURE_CALLS="$test_root/calls"
: >"$FIXTURE_CALLS"
cat >"$test_root/.local/bin/desktop-mode" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FIXTURE_CALLS"
[[ $1 != watch ]] || exec sleep 30
SH
chmod +x "$test_root/.local/bin/desktop-mode"

log="$test_root/smoke.log"
HOME="$test_root" QT_QPA_PLATFORM=offscreen \
  timeout 30 quickshell -p "$qs_root/ModesSmoke.qml" >"$log" 2>&1 || true
if grep -Fq 'FAIL' "$log" || ! grep -Fq 'ok: Desktop modes menu' "$log"; then
  sed -n '1,80p' "$log" >&2
  fail 'the Desktop modes menu shows or sends the wrong thing'
fi

# `status` follows each action; anything before the first one came from opening.
expected='watch
enable stay-awake --for 30m
status --json
enable stay-awake --for 45m
status --json'
[[ $(<"$FIXTURE_CALLS") == "$expected" ]] \
  || fail "unexpected desktop-mode calls: $(<"$FIXTURE_CALLS")"

printf 'modes panel: ok\n'
