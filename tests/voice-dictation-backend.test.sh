#!/usr/bin/env bash
# SUPER+R must reach the dictation app this machine uses, and say so on screen
# when that app is down: Hyprland discards a keybind's output and exit status.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
script="$repo_root/hypr/.config/hypr/scripts/voice-dictation"
test_root=$(mktemp -d -t voice-dictation-backend.XXXXXX)
trap 'rm -rf "$test_root"' EXIT

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

mkdir -p "$test_root/bin" "$test_root/home/.local/bin"
calls="$test_root/calls"
notifications="$test_root/notifications"

cat >"$test_root/home/.local/bin/voice-test" <<'SH'
#!/usr/bin/env bash
printf 'voice-test %s\n' "$*" >>"$CALLS"
[[ -z ${VOICE_TEST_DOWN:-} ]] || { printf 'voice-test: not running. Start voice-test first\n' >&2; exit 1; }
printf 'listening\n'
SH
# Like the real client, this exits 0 when it cannot reach its daemon.
cat >"$test_root/bin/hyprvoice" <<'SH'
#!/usr/bin/env bash
printf 'hyprvoice %s\n' "$*" >>"$CALLS"
printf 'Error: failed to connect to daemon\n' >&2
SH
cat >"$test_root/bin/notify-send" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$NOTIFICATIONS"
SH
chmod +x "$test_root/home/.local/bin/voice-test" "$test_root/bin/"*

# A clean environment, so nothing here can reach the live dictation app.
dictation() {
  : >"$calls"; : >"$notifications"
  env -i PATH="$test_root/bin:/usr/bin" HOME="$test_root/home" XDG_RUNTIME_DIR="$test_root" \
    CALLS="$calls" NOTIFICATIONS="$notifications" "${extra[@]}" "$script" "$@"
}

extra=()
dictation toggle >/dev/null || fail 'toggle failed with voice-test running'
[[ $(<"$calls") == 'voice-test toggle' ]] || fail "SUPER+R did not go to voice-test alone: $(<"$calls")"
[[ ! -s $notifications ]] || fail 'a working toggle raised a notification'

[[ $(dictation toggle --dry-run) == 'action=would-toggle backend=voice-test' ]] ||
  fail 'dry-run does not name voice-test'
[[ ! -s $calls ]] || fail 'dry-run toggled dictation'

# The small client is quicker, so it is used where it is installed.
sed 's/voice-test %s/voice-test-toggle %s/' "$test_root/home/.local/bin/voice-test" \
  >"$test_root/home/.local/bin/voice-test-toggle"
chmod +x "$test_root/home/.local/bin/voice-test-toggle"
dictation toggle >/dev/null || fail 'toggle failed with the small client'
[[ $(<"$calls") == 'voice-test-toggle toggle' ]] || fail "the small client was not used alone: $(<"$calls")"

extra=(VOICE_TEST_DOWN=1)
! dictation toggle >/dev/null 2>&1 || fail 'a stopped voice-test reported success'
grep -Fq 'voice-test: not running' "$notifications" || fail 'a stopped voice-test failed silently'

extra=(VOICE_DICTATION_VOICE_TEST="$test_root/missing")
! dictation toggle >/dev/null 2>&1 || fail 'a stopped Hyprvoice reported success'
[[ $(<"$calls") == 'hyprvoice status' ]] || fail "expected only a Hyprvoice status check: $(<"$calls")"
grep -Fq 'Hyprvoice is not running' "$notifications" || fail 'a stopped Hyprvoice failed silently'

printf 'voice dictation backend: ok\n'
