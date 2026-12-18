#!/usr/bin/env bash
set -euo pipefail

# mic-toggle.sh: the Forward-button microphone toggle. Stub wpctl and
# notify-send check the commands and the card; a private D-Bus session then
# runs the real Quickshell notification service to prove one card replaces the
# last, leaves after about 1.5 s and stays out of history.

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
script="$repo_root/hypr/.config/hypr/scripts/mic-toggle.sh"
test_root=$(mktemp -d -t mic-toggle-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

bash -n "$script"
[[ -x "$script" ]] || fail "mic-toggle.sh is not executable"

mkdir -p "$test_root/bin"
# wpctl keeps one mute flag per target in $FIXTURE_DIR and logs every call.
cat >"$test_root/bin/wpctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FIXTURE_DIR/wpctl.log"
[[ ${FIXTURE_NO_SOURCE:-0} == 1 ]] && { printf 'Object not found\n' >&2; exit 1; }
flag="$FIXTURE_DIR/muted-${2//[^A-Z_]/}"
case "$1 ${3:-}" in
  'set-mute toggle') if [[ -e $flag ]]; then rm -f "$flag"; else : >"$flag"; fi ;;
  'get-volume ') if [[ -e $flag ]]; then printf 'Volume: 0.67 [MUTED]\n'; else printf 'Volume: 0.67\n'; fi ;;
  *) printf 'unexpected: %s\n' "$*" >&2; exit 3 ;;
esac
STUB
cat >"$test_root/bin/notify-send" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FIXTURE_DIR/notify.log"
[[ ${FIXTURE_NOTIFY_FAIL:-0} == 1 ]] && exit 1
printf '%s\n' "${FIXTURE_NOTIFY_ID:-41}"
STUB
# busctl answers as one notification daemon on one bus; the fixture can swap
# either to fake a restart, or take the daemon away.
cat >"$test_root/bin/busctl" <<'STUB'
#!/usr/bin/env bash
[[ ${FIXTURE_NO_BUS:-0} == 1 ]] && { printf 'Call failed\n' >&2; exit 1; }
case "${*: -1}" in
  GetId) printf 's "%s"\n' "${FIXTURE_BUS_ID:-0123456789abcdef0123456789abcdef}" ;;
  org.freedesktop.Notifications) printf 's "%s"\n' "${FIXTURE_OWNER:-:1.7}" ;;
  *) printf 'unexpected: %s\n' "$*" >&2; exit 3 ;;
esac
STUB
chmod +x "$test_root/bin/"*
daemon=0123456789abcdef0123456789abcdef/:1.7

run_case() {
  local name=$1; shift
  export FIXTURE_DIR="$test_root/$name"
  mkdir -p "$FIXTURE_DIR"
  env PATH="$test_root/bin:$PATH" XDG_STATE_HOME="$FIXTURE_DIR/state" "$@"
}
state_file_of() { printf '%s/%s/state/hyprland-desktop/mic-toggle-notification-id' "$test_root" "$1"; }

# 1. First press mutes the source, not the sink, and sends a short transient card.
run_case press "$script" || fail "first press exited non-zero"
[[ $(cat "$test_root/press/wpctl.log") == $'set-mute @DEFAULT_AUDIO_SOURCE@ toggle\nget-volume @DEFAULT_AUDIO_SOURCE@' ]] ||
  fail "toggle did not run exactly set-mute then get-volume on the default source"
grep -q SINK "$test_root/press/wpctl.log" && fail "toggle touched the speaker sink"
card=$(cat "$test_root/press/notify.log")
for want in '-a Microphone' '-u low' '-t 1500' '-p' 'boolean:transient:true' \
            'boolean:desktop-bypass-dnd:true' 'Microphone muted'; do
  [[ "$card" == *"$want"* ]] || fail "first card lacks '$want': $card"
done
[[ "$card" == *' -r '* ]] && fail "first card replaced an id it never had"
[[ $(cat "$(state_file_of press)") == "41 $daemon" ]] || fail "card id and daemon were not saved: $(cat "$(state_file_of press)")"

# 2. Second press unmutes and replaces the saved card.
FIXTURE_NOTIFY_ID=41 run_case press "$script" toggle
last=$(tail -n 1 "$test_root/press/notify.log")
[[ "$last" == *'-r 41'* && "$last" == *'Microphone live' ]] || fail "second press did not replace card 41 with 'live': $last"

# 3. A corrupt saved id is ignored, not passed to notify-send.
mkdir -p "$test_root/corrupt/state/hyprland-desktop"
printf '1; rm -rf ~ %s\n' "$daemon" >"$(state_file_of corrupt)"
run_case corrupt "$script"
[[ $(cat "$test_root/corrupt/notify.log") == *' -r '* ]] && fail "corrupt id reached notify-send"

# 3b. An id from another daemon is not reused: after a restart the new daemon
# may have given that number to another app's card. Covers a restarted daemon,
# a new bus (reboot or re-login), an old-format file, and no daemon to ask.
for stale in "FIXTURE_OWNER=:1.8" "FIXTURE_BUS_ID=fedcba9876543210fedcba9876543210" \
             "FIXTURE_OLD_FORMAT=1" "FIXTURE_NO_BUS=1"; do
  rm -rf "$test_root/stale"
  mkdir -p "$test_root/stale/state/hyprland-desktop"
  saved="41 $daemon"
  [[ $stale == FIXTURE_OLD_FORMAT=1 ]] && saved="41 $EPOCHSECONDS"
  printf '%s\n' "$saved" >"$(state_file_of stale)"
  run_case stale env "$stale" "$script"
  [[ $(cat "$test_root/stale/notify.log") == *' -r '* ]] && fail "id from another daemon was reused ($stale)"
done
# The same daemon keeps replacing however long the card has been up (a hovered
# card can outlive its 1.5 s).
rm -rf "$test_root/same"
mkdir -p "$test_root/same/state/hyprland-desktop"
printf '41 %s\n' "$daemon" >"$(state_file_of same)"
touch -d '1 hour ago' "$(state_file_of same)"
run_case same "$script"
[[ $(cat "$test_root/same/notify.log") == *'-r 41'* ]] || fail "same daemon's card was not replaced"

# 4. No notification daemon: the toggle still succeeds.
FIXTURE_NOTIFY_FAIL=1 run_case nodaemon "$script" || fail "a failed notify-send failed the toggle"
[[ -e "$test_root/nodaemon/muted-DEFAULT_AUDIO_SOURCE" ]] || fail "toggle did not happen without a daemon"

# 5. No microphone: report it and exit non-zero.
if FIXTURE_NO_SOURCE=1 run_case nosource "$script" 2>/dev/null; then fail "missing source exited 0"; fi
[[ $(cat "$test_root/nosource/notify.log") == *'No microphone found' ]] || fail "missing source was not reported"

# 6. --dry-run changes nothing and sends nothing.
out=$(run_case dry "$script" --dry-run)
grep -q 'set-mute' "$test_root/dry/wpctl.log" && fail "--dry-run toggled the microphone"
[[ -e "$test_root/dry/notify.log" ]] && fail "--dry-run sent a notification"
[[ "$out" == *'set-mute @DEFAULT_AUDIO_SOURCE@ toggle'* && "$out" == *'-t 1500'* ]] || fail "--dry-run did not print its plan: $out"
# The source starts live, so the plan is the muted card the real press would send.
[[ "$out" == *'Microphone\ muted'* ]] || fail "--dry-run planned the pre-toggle state: $out"
: >"$test_root/dry/muted-DEFAULT_AUDIO_SOURCE"
out=$(run_case dry "$script" --dry-run)
[[ "$out" == *'Microphone\ live'* ]] || fail "--dry-run on a muted source did not plan 'live': $out"

# 6b. A press stuck in wpctl or D-Bus holds the lock; a later press gives up
# after about 2 s instead of queueing forever.
mkdir -p "$test_root/stuck/state/hyprland-desktop"
lock="$(state_file_of stuck).lock"
flock "$lock" sleep 5 &
holder=$!
sleep 0.2
started=$EPOCHREALTIME
if run_case stuck "$script" 2>/dev/null; then fail "press ran while an earlier one held the lock"; fi
waited=$(( (${EPOCHREALTIME/./} - ${started/./}) / 1000 ))
kill "$holder" 2>/dev/null || true
wait "$holder" 2>/dev/null || true
(( waited >= 1500 && waited <= 3500 )) || fail "blocked press waited ${waited} ms, want about 2000"
[[ -e "$test_root/stuck/wpctl.log" ]] && fail "blocked press still toggled the microphone"

# 7. Bad arguments exit 2.
set +e; "$script" --bogus 2>/dev/null; status=$?; set -e
[[ $status == 2 ]] || fail "bad argument exited $status, want 2"
printf 'ok: toggles only the default source, sends one replaceable 1.5 s card, survives a missing daemon\n'

# 8. Keybinding: one press-only mouse:277 bind that runs the script.
binds=$(grep -v '^ *--' "$repo_root/hypr/.config/hypr/conf/keybindings.lua" | grep 'mouse:277')
[[ $(grep -c . <<<"$binds") == 1 ]] || fail "want exactly one mouse:277 binding: $binds"
[[ "$binds" == *'exec("mouse:277", "toggle microphone", cfg.scripts_dir .. "/mic-toggle.sh")'* ]] ||
  fail "mouse:277 is not a plain press bind to mic-toggle.sh: $binds"
printf 'ok: mouse:277 is bound once, on press, to mic-toggle.sh\n'

# 9. End to end with the real notification service on a private bus.
for tool in quickshell dbus-run-session notify-send busctl; do
  command -v "$tool" >/dev/null 2>&1 || { printf 'skip: %s not installed; end-to-end check not run\n' "$tool"; exit 0; }
done
for tool in notify-send busctl; do
  real=$(command -v "$tool")
  rm -f "$test_root/bin/$tool"
  ln -s "$real" "$test_root/bin/$tool"
done
# Quickshell only imports modules inside the config folder, so copy the repo's
# config and run a harness that shows the real card stack, which owns expiry.
cp -R "$repo_root/quickshell/.config/quickshell" "$test_root/qs"
# The service stores cards through $HOME/.local/bin/notificationctl; use the
# repo's copy, not whatever is deployed (CI has none).
mkdir -p "$test_root/home/.local/bin"
ln -s "$repo_root/hypr/.local/bin/notificationctl" "$test_root/home/.local/bin/notificationctl"
cat >"$test_root/qs/MicToggleHarness.qml" <<'QML'
import Quickshell
import QtQuick
import "notifications" as N

// Logs the card list whenever it changes, then quits.
Scope {
  id: harness
  readonly property var service: N.NotificationService
  property real start: Date.now()
  property int maxCards: 0
  function log(what) {
    const m = service.popupModel
    const rows = []
    for (let i = 0; i < m.count; i++) rows.push(m.get(i).summary)
    maxCards = Math.max(maxCards, m.count)
    console.log("STATE " + what + " t=" + Math.round(Date.now() - start) + " cards=" + m.count +
                " max=" + maxCards + " history=" + service.historyCount + " [" + rows.join("|") + "]")
  }
  FloatingWindow {
    visible: true
    implicitWidth: 500
    implicitHeight: 600
    // Offscreen, the pointer sits at the window corner and hovering pauses
    // the countdown, so keep the card clear of it.
    N.NotificationStack { x: 250; y: 400; ownerScreen: harness.service.screenFor("") }
  }
  Connections {
    target: harness.service.popupModel
    function onCountChanged() { harness.log("count") }
    function onDataChanged() { harness.log("data") }
  }
  Timer { interval: 300; running: true; onTriggered: console.log("READY") }
  Timer { interval: 4000; running: true; onTriggered: { harness.log("end"); Qt.quit() } }
}
QML
cat >"$test_root/e2e.sh" <<'E2E'
set -euo pipefail
timeout 10 quickshell -p "$HARNESS" >"$FIXTURE_DIR/qs.log" 2>&1 &
for _ in $(seq 50); do grep -q READY "$FIXTURE_DIR/qs.log" 2>/dev/null && break; sleep 0.1; done
"$SCRIPT"
"$SCRIPT"
date +%s%3N >"$FIXTURE_DIR/pressed"
wait
E2E
export FIXTURE_DIR="$test_root/e2e"
mkdir -p "$FIXTURE_DIR"
env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE PATH="$test_root/bin:$PATH" HOME="$test_root/home" \
  XDG_STATE_HOME="$FIXTURE_DIR/state" XDG_RUNTIME_DIR="$FIXTURE_DIR" QT_QPA_PLATFORM=offscreen \
  HARNESS="$test_root/qs/MicToggleHarness.qml" SCRIPT="$script" \
  dbus-run-session -- bash "$test_root/e2e.sh"
states=$(grep -o 'STATE.*' "$FIXTURE_DIR/qs.log" || true)
[[ -n "$states" ]] || fail "harness logged nothing: $(tail -n 20 "$FIXTURE_DIR/qs.log")"
if ! grep -q 'max=1 ' <<<"$states" || grep -q 'max=[2-9]' <<<"$states"; then fail "cards stacked: $states"; fi
grep -q '\[Microphone live\]' <<<"$states" || fail "second press did not replace the card with 'live': $states"
gone=$(grep -m1 'STATE count t=[0-9]* cards=0' <<<"$states" || true)
gone=$(sed -E 's/.* t=([0-9]+) .*/\1/' <<<"$gone")
shown=$(grep -m1 'cards=1' <<<"$states" || true)
shown=$(sed -E 's/.* t=([0-9]+) .*/\1/' <<<"$shown")
[[ -n "$gone" && -n "$shown" ]] || fail "card never left: $states"
lifetime=$((gone - shown))
# The replacement resets the 1.5 s deadline; both presses land within ~100 ms.
(( lifetime >= 1400 && lifetime <= 2300 )) || fail "card lived ${lifetime} ms, want about 1500: $states"
[[ $(grep "STATE end" <<<"$states") == *history=0* ]] || fail "transient card reached history: $states"
active_dir="$FIXTURE_DIR/state/hyprland-desktop/notifications/active"
[[ -d "$active_dir" ]] || fail "notification service never wrote $active_dir"
leftover=$(find "$active_dir" -type f)
[[ -z "$leftover" ]] || fail "closed transient card left active state behind: $leftover"
printf 'ok: real notification service shows one card, replaces it, dismisses it after %s ms, keeps it out of history and active state\n' "$lifetime"
