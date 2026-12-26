#!/usr/bin/env bash
# The clock dashboard: what it shows, that opening it starts no program, and
# that it costs nothing while it is closed.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
qs="$repo_root/quickshell/.config/quickshell"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

# Kept: colours must come from Theme so a palette switch repaints the dashboard.
if grep -nE '"#[0-9a-fA-F]{3,8}"' "$qs"/Dashboard*.qml; then
  fail 'dashboard QML hardcodes a colour instead of reading Theme roles'
fi

if command -v node >/dev/null 2>&1; then
  node "$repo_root/tests/dashboard-holidays.logic.test.js" "$qs/Holidays.js"
  node "$repo_root/tests/dashboard-state.logic.test.js"
else
  printf 'skip: node is not installed, dashboard logic not run\n'
fi

if ! command -v quickshell >/dev/null 2>&1; then
  printf 'skip: quickshell not installed, dashboard view not run\n'
  exit 0
fi

test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT

run_smoke() {
  local log="$test_root/$1.log"
  QT_QPA_PLATFORM=offscreen timeout 30 quickshell -p "$qs/$1.qml" >"$log" 2>&1 || true
  if grep -Fq 'FAIL' "$log" || ! grep -Fq "$2" "$log"; then
    sed -n '1,80p' "$log" >&2
    fail "$3"
  fi
}

run_smoke DashboardSmoke 'ok: clock dashboard view' 'the clock dashboard shows or sends the wrong thing'

# Every program SysState can start is a stand-in that records itself. Only the
# startup disk reading may appear, and opening must not add to it.
mkdir "$test_root/bin"
export FIXTURE_CALLS="$test_root/calls"
: >"$FIXTURE_CALLS"
for program in df nvidia-smi lspci curl; do
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s" >>"$FIXTURE_CALLS"\n' "$program" >"$test_root/bin/$program"
  chmod +x "$test_root/bin/$program"
done
PATH="$test_root/bin:$PATH" run_smoke SysSmoke 'ok: system readings' 'the system readings are wrong'
[[ $(<"$FIXTURE_CALLS") == df ]] || fail "opening the dashboard started: $(<"$FIXTURE_CALLS")"

printf 'ok: clock dashboard\n'
