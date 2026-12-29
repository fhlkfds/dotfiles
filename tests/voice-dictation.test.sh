#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
script=${VOICE_DICTATION_SCRIPT:-"$repo_root/hypr/.config/hypr/scripts/voice-dictation"}
menu="$repo_root/menu/.config/lmenu/menu.jsonc"
lua="$repo_root/hypr/.config/hypr/conf/keybindings.lua"
daemon="$repo_root/systemd/.local/bin/voice-captions"
test_root=$(mktemp -d -t voice-dictation-test.XXXXXX)
daemon_pid=
cleanup() {
  [[ -z $daemon_pid ]] || kill "$daemon_pid" 2>/dev/null || true
  wait 2>/dev/null || true
  rm -rf "$test_root"
}
trap cleanup EXIT

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

mkdir -p "$test_root/bin" "$test_root/hyprvoice"
cat >"$test_root/bin/wpctl" <<'SH'
#!/usr/bin/env bash
[[ $1 == inspect ]] || exit 2
case $2 in
  @DEFAULT_AUDIO_SINK@)
    printf 'id 103, type PipeWire:Interface:Node\n  * device.id = "%s"\n' \
      "${VOICE_DICTATION_SINK_DEVICE_ID:-102}"
    ;;
  @DEFAULT_AUDIO_SOURCE@)
    cat <<'OUT'
id 50, type PipeWire:Interface:Node
  * node.name = "alsa_input.webcam"
OUT
    ;;
  *) exit 2 ;;
esac
SH
cat >"$test_root/bin/pw-dump" <<'SH'
#!/usr/bin/env bash
cat <<'JSON'
[{"type":"PipeWire:Interface:Node","info":{"props":{"media.class":"Audio/Source","node.name":"alsa_input.webcam","node.description":"Webcam","device.id":"50"}}},{"type":"PipeWire:Interface:Node","info":{"props":{"media.class":"Audio/Source","node.name":"bluez_input.airpods","node.description":"AirPods Pro","device.id":"102"}}}]
JSON
SH
# Toggling starts listening, then follows an optional delayed typing sequence.
cat >"$test_root/bin/hyprvoice" <<'SH'
#!/usr/bin/env bash
state=$(cat "$HYPRVOICE_STATE" 2>/dev/null || printf idle)
case $1 in
  status)
    [[ -z ${HYPRVOICE_HOLD:-} || $state == transcribing ]] || state=$HYPRVOICE_HOLD
    if [[ -s "${HYPRVOICE_SEQUENCE:-}" ]]; then
      state=$(head -n1 "$HYPRVOICE_SEQUENCE")
      tail -n +2 "$HYPRVOICE_SEQUENCE" >"$HYPRVOICE_SEQUENCE.tmp"
      mv "$HYPRVOICE_SEQUENCE.tmp" "$HYPRVOICE_SEQUENCE"
      printf '%s\n' "$state" >>"$VOICE_DICTATION_CALLS"
    fi
    [[ $state != status-error ]] || exit 1
    printf 'STATUS status=%s\n' "$state" ;;
  toggle)
    printf 'toggle\n' >>"$VOICE_DICTATION_CALLS"
    if [[ ${HYPRVOICE_TOGGLE_FAIL:-0} != 0 ]]; then
      [[ -z ${HYPRVOICE_FAILURE_STATE:-} ]] || printf '%s' "$HYPRVOICE_FAILURE_STATE" >"$HYPRVOICE_STATE"
      exit 1
    fi
    [[ $state == idle ]] && printf transcribing >"$HYPRVOICE_STATE" || printf idle >"$HYPRVOICE_STATE"
    [[ ${HYPRVOICE_INTERRUPT:-0} == 0 ]] || kill -TERM "$PPID"
    if [[ $state != idle && -n ${HYPRVOICE_STAGES:-} ]]; then
      printf '%s\n' "$HYPRVOICE_STAGES" >"$HYPRVOICE_SEQUENCE"
    fi
    [[ -z ${HYPRVOICE_READY:-} ]] || touch "$HYPRVOICE_READY"
    ;;
esac
SH
cat >"$test_root/bin/hyprctl" <<'SH'
#!/usr/bin/env bash
# HYPR_ACTIVE_FILE holds the focused window when a focus dispatch must move it.
case "$*" in
  '-j activewindow')
    [[ -z ${HYPR_ACTIVE_FILE:-} ]] || HYPR_ACTIVE=$(<"$HYPR_ACTIVE_FILE")
    printf '{"address":"%s"}\n' "${HYPR_ACTIVE:-}" ;;
  '-j clients')
    if [[ -n ${HYPR_CLIENTS:-} ]]; then printf '%s\n' "$HYPR_CLIENTS";
    else printf '[{"address":"0xaaa"},{"address":"0xbbb"}]\n'; fi ;;
  'getoption input:follow_mouse -j') printf '{"int":%s}\n' "${HYPR_FOLLOW:-1}" ;;
  'getoption cursor:no_warps -j')
    if [[ -n ${HYPR_WARPS_JSON:-} ]]; then printf '%s\n' "$HYPR_WARPS_JSON";
    else printf '{"bool":false}\n'; fi ;;
  --batch\ *)
    # The caption daemon's keys: Hyprland answers ok for each command. An
    # erase takes HYPR_ERASE_DELAY_FILE's seconds, waited with a builtin so a
    # killed stub leaves no child holding its output open.
    if [[ $2 == *BackSpace* && -s ${HYPR_ERASE_DELAY_FILE:-/nonexistent} ]]; then
      read -r delay <"$HYPR_ERASE_DELAY_FILE"
      read -r -t "$delay" _ <>"$HYPR_ERASE_DELAY_FILE.fifo" || true
    fi
    printf '%s\n' "$*" >>"$VOICE_DICTATION_CALLS"
    IFS=';' read -ra commands <<<"$2"
    printf 'ok\n\n\n%.0s' "${commands[@]}" ;;
  -q\ *)
    shift
    printf '%s\n' "$*" >>"$VOICE_DICTATION_CALLS"
    [[ -z ${HYPR_FAIL_MATCH:-} || $* != *"$HYPR_FAIL_MATCH"* ]] || exit 1
    [[ -z ${HYPR_ACTIVE_FILE:-} || ! $* =~ ^dispatch\ hl\.dsp\.focus.*address:(0x[0-9a-f]+) ]] ||
      printf '%s' "${BASH_REMATCH[1]}" >"$HYPR_ACTIVE_FILE"
    ;;
  *) exit 1 ;;
esac
SH
cat >"$test_root/bin/notify-send" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$VOICE_DICTATION_NOTIFICATIONS"
SH
# Players come from MEDIA_STATUS lines ("Playing spotify"); none by default.
cat >"$test_root/bin/playerctl" <<'SH'
#!/usr/bin/env bash
if [[ $* == '-a -i playerctld -f {{status}} {{playerInstance}} status' ]]; then
  [[ -n ${MEDIA_STATUS:-} ]] || { printf 'No players found\n' >&2; exit 1; }
  printf '%s\n' "$MEDIA_STATUS"
elif [[ $# == 3 && $1 == -p && $3 =~ ^(pause|play)$ ]]; then
  printf '%s %s\n' "$2" "$3" >>"$VOICE_DICTATION_CALLS"
  [[ $3 != pause || $2 != "${MEDIA_PAUSE_FAIL:-}" ]] || exit 1
  if [[ $3 == pause ]]; then state=Paused; else state=Playing; fi
  printf '%s %s\n' "$state" "$2" >"$MEDIA_STATE_DIR/$2"
  [[ $3 != pause || $2 != "${MEDIA_INTERRUPT:-}" ]] || kill -TERM "$PPID"
elif [[ $# == 5 && $1 == -p && $3 == -f && $4 == '{{status}} {{playerInstance}}' && $5 == status ]]; then
  if [[ -f $MEDIA_STATE_DIR/$2 ]]; then
    cat "$MEDIA_STATE_DIR/$2"
  else
    printf '%s\n' "${MEDIA_STATUS:-}" | awk -v player="$2" '$2 == player'
  fi
else
  exit 2
fi
SH
cat >"$test_root/bin/journalctl" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$JOURNAL_CALLS"
reads=$(wc -l <"$JOURNAL_CALLS")
(( reads > ${JOURNAL_LAG:-0} )) || exit 0
if [[ -n ${JOURNAL_LATER:-} ]] && (( reads > 2 )); then
  cat "$JOURNAL_LATER"
elif [[ -n ${JOURNAL_FIXTURE:-} ]]; then
  cat "$JOURNAL_FIXTURE"
else
  printf '2026/11/20 10:00:05 Pipeline: Final transcription text: default\n'
  printf '2026/11/20 10:00:06 Config reloaded, restarting pipeline\n'
  [[ -n ${HYPRVOICE_RELOAD_PENDING:-} ]] ||
    printf '2026/11/20 10:00:06 Config manager: configuration successfully reloaded\n'
fi
SH
chmod +x "$test_root/bin/wpctl" "$test_root/bin/pw-dump" "$test_root/bin/hyprvoice" \
  "$test_root/bin/notify-send" "$test_root/bin/hyprctl" "$test_root/bin/playerctl" \
  "$test_root/bin/journalctl"

config="$test_root/voice-dictation.json"
hyprvoice_config="$test_root/hyprvoice/config.toml"
calls="$test_root/calls"
notifications="$test_root/notifications"
cat >"$hyprvoice_config" <<'TOML'
[recording]
  device = "old-primary"
  sample_rate = 16000
  device = "old-duplicate"
TOML
export PATH="$test_root/bin:$PATH" VOICE_DICTATION_CONFIG="$config"
export HYPRVOICE_CONFIG="$hyprvoice_config" VOICE_DICTATION_CALLS="$calls"
export VOICE_DICTATION_NOTIFICATIONS="$notifications"
export HYPRVOICE_STATE="$test_root/hyprvoice-state" VOICE_DICTATION_TARGET="$test_root/target"
export HYPRVOICE_SEQUENCE="$test_root/sequence"
export MEDIA_STATE_DIR="$test_root/media"
# Never toggle a voice-test installed on this machine.
export VOICE_DICTATION_VOICE_TEST="$test_root/no-voice-test"
# Never write to a live voice-captions daemon's FIFO.
export VOICE_CAPTIONS_CONTROL="$test_root/no-captions"
export JOURNAL_CALLS="$test_root/journal-calls" VOICE_DICTATION_LAST="$test_root/state/voice-dictation/last.txt"
mkdir -p "$MEDIA_STATE_DIR"

"$script" use-default-output
[[ $("$script" resolve-source) == bluez_input.airpods ]] || fail 'default output does not resolve to its matching source'
: >"$JOURNAL_CALLS"
"$script" toggle
grep -Fq 'hyprvoice --since' "$JOURNAL_CALLS" || fail 'recording started before Hyprvoice reloaded the changed config'
[[ $(<"$calls") == toggle ]] || fail 'toggle did not invoke hyprvoice'
grep -Fq 'device = "bluez_input.airpods"' "$hyprvoice_config" || fail 'resolved source was not written to Hyprvoice recording config'
[[ $(grep -c '^[[:space:]]*device[[:space:]]*=' "$hyprvoice_config") == 1 ]] || fail 'Hyprvoice config has duplicate device keys'
[[ ! -e $notifications ]] || fail 'paired microphone selection produced a fallback notification'
python3 - "$hyprvoice_config" <<'PY' || fail 'Hyprvoice config is invalid or keeps the clipboard backend'
import sys
import tomllib

with open(sys.argv[1], 'rb') as config:
    loaded = tomllib.load(config)
    assert loaded['recording']['device'] == 'bluez_input.airpods'
    assert loaded['recording']['sample_rate'] == 16000
    assert loaded['injection']['backends'] == ['ydotool', 'wtype']
PY

for backends in '["ydotool","wtype","clipboard"]' $'[\n  "clipboard",\n  "wtype",\n]  # fallback order'; do
  cat >"$hyprvoice_config" <<TOML
[recording]
device = "bluez_input.airpods"

[injection]
ydotool_timeout = "5s"
backends = $backends
wtype_timeout = "5s"

[transcription]
provider = "openai"
TOML
  printf idle >"$HYPRVOICE_STATE"
  "$script" use-default-output
  "$script" toggle
  python3 - "$hyprvoice_config" <<'PY' || fail 'clipboard backend was not removed cleanly'
import sys
import tomllib

with open(sys.argv[1], 'rb') as config:
    loaded = tomllib.load(config)
assert loaded['injection'] == {
    'ydotool_timeout': '5s', 'backends': ['ydotool', 'wtype'], 'wtype_timeout': '5s'}, loaded
assert loaded['transcription'] == {'provider': 'openai'}, loaded
assert loaded['recording'] == {'device': 'bluez_input.airpods'}, loaded
PY
  enforced=$(<"$hyprvoice_config")
  config_inode=$(stat -c %i "$hyprvoice_config")
  printf idle >"$HYPRVOICE_STATE"
  "$script" toggle
  [[ $(<"$hyprvoice_config") == "$enforced" && $(stat -c %i "$hyprvoice_config") == "$config_inode" ]] ||
    fail 'enforcing typing-only backends is not idempotent'
done

config_inode=$(stat -c %i "$hyprvoice_config")
"$script" toggle
[[ $(stat -c %i "$hyprvoice_config") == "$config_inode" ]] || fail 'unchanged microphone rewrote the watched Hyprvoice config'

# A chosen clipboard mode survives the typing-only enforcement at start.
printf '[recording]\ndevice = "old"\n\n[injection]\nbackends = [\n  "clipboard",\n]\n' >"$hyprvoice_config"
printf idle >"$HYPRVOICE_STATE"
"$script" toggle
"$script" toggle
[[ $("$script" delivery) == clipboard ]] || fail 'starting dictation undid clipboard mode'
python3 - "$hyprvoice_config" <<'PY' || fail 'clipboard mode was rewritten at start'
import sys
import tomllib

with open(sys.argv[1], 'rb') as config:
    loaded = tomllib.load(config)
assert loaded['injection'] == {'backends': ['clipboard']}, loaded
assert loaded['recording'] == {'device': 'bluez_input.airpods'}, loaded
PY

VOICE_DICTATION_SINK_DEVICE_ID=999 "$script" toggle
grep -Fq 'device = "alsa_input.webcam"' "$hyprvoice_config" || fail 'missing paired microphone did not fall back to the default source'
grep -Fq 'Using Webcam microphone' "$notifications" || fail 'fallback microphone was not named in a notification'

"$script" use-source alsa_input.webcam
[[ $("$script" resolve-source) == alsa_input.webcam ]] || fail 'explicit source selection was not retained'
dry_run_calls=$(<"$calls")
MEDIA_STATUS='Playing spotify' "$script" toggle --dry-run >"$test_root/dry-run"
grep -Fq 'action=would-toggle device=alsa_input.webcam' "$test_root/dry-run" || fail 'dry-run does not report the selected source'
[[ $(<"$calls") == "$dry_run_calls" ]] || fail 'dry-run controlled Hyprvoice, Hyprland, or media'

# Start in window 0xaaa, stop from 0xbbb: the text must land in 0xaaa, with
# mouse focus held off while it types, then focus and settings come back.
: >"$calls"; printf idle >"$HYPRVOICE_STATE"
HYPR_ACTIVE=0xaaa "$script" toggle
[[ $(<"$test_root/target") == 0xaaa ]] || fail 'start did not remember the focused window'
HYPR_ACTIVE=0xbbb "$script" toggle
expected='toggle
eval hl.config({ input = { follow_mouse = 0 }, cursor = { no_warps = true } })
dispatch hl.dsp.focus({ window = "address:0xaaa" })
toggle
dispatch hl.dsp.focus({ window = "address:0xbbb" })
eval hl.config({ input = { follow_mouse = 1 }, cursor = { no_warps = false } })'
[[ $(<"$calls") == "$expected" ]] || { cat "$calls" >&2; fail 'stop did not type into the remembered window'; }
[[ ! -e $test_root/target ]] || fail 'remembered window outlived the dictation'

# A remembered window that has since closed leaves focus alone.
: >"$calls"
HYPR_ACTIVE=0xdead "$script" toggle
HYPR_ACTIVE=0xbbb "$script" toggle
[[ $(<"$calls") == $'toggle\ntoggle' ]] || fail 'closed window still changed focus'

restored=$'dispatch hl.dsp.focus({ window = "address:0xbbb" })\neval hl.config({ input = { follow_mouse = 1 }, cursor = { no_warps = false } })'

# Do not hand focus back until asynchronous processing and typing finish.
: >"$calls"; printf idle >"$HYPRVOICE_STATE"
HYPR_ACTIVE=0xaaa "$script" toggle
HYPR_ACTIVE=0xbbb HYPRVOICE_STAGES=$'transcribing\ninjecting\nprocessing\ninjecting\nidle' "$script" toggle
delayed=${expected/$'toggle\ndispatch hl.dsp.focus({ window = "address:0xbbb" })'/$'toggle\ntranscribing\ninjecting\nprocessing\ninjecting\nidle\ndispatch hl.dsp.focus({ window = "address:0xbbb" })'}
[[ $(<"$calls") == "$delayed" ]] || fail 'focus returned before processing and injection finished'

# Every failure after changing settings restores focus and configuration.
for failure in toggle focus config; do
  printf idle >"$HYPRVOICE_STATE"
  HYPR_ACTIVE=0xaaa "$script" toggle
  : >"$calls"
  failure_env=()
  case $failure in
    toggle) failure_env=(HYPRVOICE_TOGGLE_FAIL=1) ;;
    focus) failure_env=('HYPR_FAIL_MATCH=window = "address:0xaaa"') ;;
    config) failure_env=('HYPR_FAIL_MATCH=follow_mouse = 0') ;;
  esac
  if env "${failure_env[@]}" HYPR_ACTIVE=0xbbb "$script" toggle; then
    fail "$failure failure reported success"
  fi
  [[ $(tail -n2 "$calls") == "$restored" ]] || fail "$failure failure left focus or configuration changed"
done

# Preserve nondefault values, including Boolean true and older integer JSON.
for warps_json in '{"bool":true}' '{"int":1}'; do
  printf idle >"$HYPRVOICE_STATE"
  HYPR_ACTIVE=0xaaa "$script" toggle
  : >"$calls"
  HYPR_ACTIVE=0xbbb HYPR_FOLLOW=2 HYPR_WARPS_JSON="$warps_json" "$script" toggle
  if [[ $warps_json == *bool* ]]; then warps=true; else warps=1; fi
  [[ $(tail -n1 "$calls") == "eval hl.config({ input = { follow_mouse = 2 }, cursor = { no_warps = $warps } })" ]] ||
    fail 'nondefault configuration was not restored'
done

# An unreadable option falls back; a lost status restores the transaction.
printf idle >"$HYPRVOICE_STATE"
HYPR_ACTIVE=0xaaa "$script" toggle
: >"$calls"
HYPR_ACTIVE=0xbbb HYPR_WARPS_JSON='{}' "$script" toggle
[[ $(<"$calls") == toggle ]] || fail 'unreadable option still mutated focus'
printf idle >"$HYPRVOICE_STATE"
HYPR_ACTIVE=0xaaa "$script" toggle
: >"$calls"
HYPR_ACTIVE=0xbbb HYPRVOICE_STAGES=status-error "$script" toggle
[[ $(tail -n2 "$calls") == "$restored" ]] || fail 'lost status left settings changed'

# A repeat press during a transaction is ignored.
: >"$calls"
exec 8>"$VOICE_DICTATION_TARGET.lock"
flock -x 8
"$script" toggle
[[ ! -s $calls ]] || fail 'overlapping invocation toggled dictation'
flock -u 8
exec 8>&-

# A busy daemon can outlive the wrapper (closed target, timeout, interruption).
# Repeated presses must not send another injection action in either stage.
for state in processing injecting; do
  printf '%s' "$state" >"$HYPRVOICE_STATE"
  : >"$calls"
  "$script" toggle
  [[ ! -s $calls ]] || fail "repeat press toggled Hyprvoice during $state"
done

# TERM during delayed typing runs the same restoration trap.
printf idle >"$HYPRVOICE_STATE"
HYPR_ACTIVE=0xaaa "$script" toggle
: >"$calls"
HYPR_ACTIVE=0xbbb HYPRVOICE_HOLD=processing HYPRVOICE_READY="$test_root/ready" "$script" toggle &
dictation_pid=$!
for _ in {1..100}; do
  [[ ! -e $test_root/ready ]] || break
  sleep 0.01
done
kill -TERM "$dictation_pid"
if wait "$dictation_pid"; then fail 'interrupted dictation reported success'; fi
[[ $(tail -n2 "$calls") == "$restored" ]] || fail 'TERM left settings changed'

# Playing media pauses before listening starts and only those players resume
# once listening stops, without waiting for the text to be typed.
playing=$'Playing spotify\nPaused firefox.instance_1_2\nPlaying chromium.instance42'
printf idle >"$HYPRVOICE_STATE"
: >"$calls"
HYPR_ACTIVE=0xaaa MEDIA_STATUS="$playing" "$script" toggle
[[ $(<"$calls") == $'spotify pause\nchromium.instance42 pause\ntoggle' ]] ||
  { cat "$calls" >&2; fail 'start did not pause playing media first'; }
: >"$calls"
HYPR_ACTIVE=0xbbb HYPRVOICE_STAGES=$'injecting\nidle' "$script" toggle
expected='eval hl.config({ input = { follow_mouse = 0 }, cursor = { no_warps = true } })
dispatch hl.dsp.focus({ window = "address:0xaaa" })
toggle
spotify play
chromium.instance42 play
injecting
idle
dispatch hl.dsp.focus({ window = "address:0xbbb" })
eval hl.config({ input = { follow_mouse = 1 }, cursor = { no_warps = false } })'
[[ $(<"$calls") == "$expected" ]] || { cat "$calls" >&2; fail 'stop did not resume only the paused media'; }
[[ ! -e $VOICE_DICTATION_TARGET.media ]] || fail 'paused media list outlived the dictation'

# Media resumes on fallback stop and failed start. A failed stop that leaves
# Hyprvoice listening keeps media paused and the target available for retry.
for case in fallback start-fail; do
  printf idle >"$HYPRVOICE_STATE"
  start_env=() stop_env=(HYPR_ACTIVE=0xbbb)
  case $case in
    fallback) start_env=(HYPR_ACTIVE=0xdead) ;;
    start-fail) start_env=(HYPRVOICE_TOGGLE_FAIL=1) ;;
  esac
  : >"$calls"
  if env HYPR_ACTIVE=0xaaa MEDIA_STATUS='Playing spotify' "${start_env[@]}" "$script" toggle; then
    [[ $case != start-fail ]] || fail 'failed start reported success'
    env "${stop_env[@]}" "$script" toggle || fail 'fallback stop failed'
  fi
  grep -Fxq 'spotify play' "$calls" || fail "$case did not resume media"
  [[ $case != fallback ]] || ! grep -Fq dispatch "$calls" || fail 'fallback stop changed focus'
  [[ ! -e $VOICE_DICTATION_TARGET.media ]] || fail "$case left the paused media list behind"
done

# Regressions found while reviewing the PR. Each can run independently against
# the original implementation via VOICE_DICTATION_REVIEW_CASES.
for review_case in ${VOICE_DICTATION_REVIEW_CASES:-config failed-pause changed-player retry-stop failed-daemon missing-microphone interrupted-start interrupted-listening missing-playerctl media-symlink media-directory}; do
  printf idle >"$HYPRVOICE_STATE"
  rm -f -- "$VOICE_DICTATION_TARGET" "$VOICE_DICTATION_TARGET.media" "${MEDIA_STATE_DIR:?}"/*
  : >"$calls"
  case $review_case in
    config)
      for input in '' '   ' 'null' '[]' '"bad"' '{broken'; do
        printf '%s' "$input" >"$config"
        "$script" use-source alsa_input.webcam
        [[ $(jq -r .source "$config") == alsa_input.webcam ]] || fail 'empty or invalid config lost the microphone selection'
      done
      printf '{"pause_media":false,"custom":{"keep":1}}\n' >"$config"
      "$script" use-default-output
      jq -e '.pause_media == false and .custom.keep == 1' "$config" >/dev/null || fail 'microphone selection lost other settings'
      printf '{}\n' >"$config"
      ;;
    failed-pause)
      MEDIA_STATUS="$playing" MEDIA_PAUSE_FAIL=spotify HYPR_ACTIVE=0xaaa "$script" toggle
      [[ $(<"$VOICE_DICTATION_TARGET.media") == chromium.instance42 ]] || fail 'unsuccessful pause was recorded for resume'
      HYPR_ACTIVE=0xbbb "$script" toggle
      ! grep -Fxq 'spotify play' "$calls" || fail 'unsuccessfully paused player received play'
      grep -Fxq 'chromium.instance42 play' "$calls" || fail 'successful pause was not resumed'
      ;;
    changed-player)
      MEDIA_STATUS="$playing" HYPR_ACTIVE=0xaaa "$script" toggle
      printf 'Stopped spotify\n' >"$MEDIA_STATE_DIR/spotify"
      printf 'Paused chromium.instance99\n' >"$MEDIA_STATE_DIR/chromium.instance42"
      HYPR_ACTIVE=0xbbb "$script" toggle
      ! grep -Eq ' play$' "$calls" || fail 'stopped or replaced player received play'
      printf idle >"$HYPRVOICE_STATE"
      rm -f -- "${MEDIA_STATE_DIR:?}"/*
      MEDIA_STATUS="$playing" HYPR_ACTIVE=0xaaa "$script" toggle
      printf 'Playing spotify\n' >"$MEDIA_STATE_DIR/spotify"
      : >"$MEDIA_STATE_DIR/chromium.instance42"
      : >"$calls"
      HYPR_ACTIVE=0xbbb "$script" toggle
      ! grep -Eq ' play$' "$calls" || fail 'playing or disappeared player received play'
      ;;
    retry-stop)
      for failure in toggle focus config; do
        printf idle >"$HYPRVOICE_STATE"
        rm -f -- "${MEDIA_STATE_DIR:?}"/*
        : >"$calls"
        MEDIA_STATUS='Playing spotify' HYPR_ACTIVE=0xaaa "$script" toggle
        failure_env=()
        case $failure in
          toggle) failure_env=(HYPRVOICE_TOGGLE_FAIL=1) ;;
          focus) failure_env=('HYPR_FAIL_MATCH=window = "address:0xaaa"') ;;
          config) failure_env=('HYPR_FAIL_MATCH=follow_mouse = 0') ;;
        esac
        if env "${failure_env[@]}" HYPR_ACTIVE=0xbbb "$script" toggle; then fail "$failure failure reported success"; fi
        [[ -f $VOICE_DICTATION_TARGET && $(<"$VOICE_DICTATION_TARGET") == 0xaaa ]] || fail "$failure failure lost the target needed for retry"
        [[ -s $VOICE_DICTATION_TARGET.media ]] || fail "$failure failure forgot paused media while still listening"
        ! grep -Fxq 'spotify play' "$calls" || fail "$failure failure resumed media while still listening"
        HYPR_ACTIVE=0xbbb "$script" toggle
        grep -Fxq 'spotify play' "$calls" || fail "$failure retry did not resume media"
        [[ ! -e $VOICE_DICTATION_TARGET && ! -e $VOICE_DICTATION_TARGET.media ]] || fail "$failure retry left session files"
      done
      ;;
    failed-daemon)
      MEDIA_STATUS='Playing spotify' HYPR_ACTIVE=0xaaa "$script" toggle
      if HYPRVOICE_TOGGLE_FAIL=1 HYPRVOICE_FAILURE_STATE=status-error HYPR_ACTIVE=0xbbb "$script" toggle; then
        fail 'failed daemon reported success'
      fi
      grep -Fxq 'spotify play' "$calls" || fail 'unavailable daemon left media paused'
      [[ ! -e $VOICE_DICTATION_TARGET && ! -e $VOICE_DICTATION_TARGET.media ]] || fail 'failed daemon left session files'
      ;;
    missing-microphone)
      MEDIA_STATUS='Playing spotify' HYPR_ACTIVE=0xaaa "$script" toggle
      printf '{"mode":"source","source":"unplugged.microphone"}\n' >"$config"
      HYPR_ACTIVE=0xbbb "$script" toggle
      grep -Fxq 'spotify play' "$calls" || fail 'unplugged microphone prevented stop and resume'
      "$script" use-source alsa_input.webcam
      ;;
    interrupted-start)
      if MEDIA_STATUS='Playing spotify' MEDIA_INTERRUPT=spotify HYPR_ACTIVE=0xaaa "$script" toggle; then
        fail 'interrupted start reported success'
      fi
      grep -Fxq 'spotify play' "$calls" || fail 'interrupted start left media paused'
      ! grep -Fxq toggle "$calls" || fail 'interrupted start still began listening'
      [[ ! -e $VOICE_DICTATION_TARGET.media ]] || fail 'interrupted start left media state'
      ;;
    missing-playerctl)
      PLAYERCTL="$test_root/not-installed" HYPR_ACTIVE=0xaaa "$script" toggle
      PLAYERCTL="$test_root/not-installed" HYPR_ACTIVE=0xbbb "$script" toggle
      ! grep -Eq ' (pause|play)$' "$calls" || fail 'missing playerctl prevented ordinary dictation'
      ;;
    interrupted-listening)
      if MEDIA_STATUS='Playing spotify' HYPRVOICE_INTERRUPT=1 HYPR_ACTIVE=0xaaa "$script" toggle; then
        fail 'interrupted start reported success'
      fi
      ! grep -Fxq 'spotify play' "$calls" || fail 'interrupted successful toggle resumed media while still listening'
      [[ -s $VOICE_DICTATION_TARGET.media && -f $VOICE_DICTATION_TARGET ]] || fail 'interrupted listening session lost retry state'
      HYPR_ACTIVE=0xbbb "$script" toggle
      grep -Fxq 'spotify play' "$calls" || fail 'interrupted listening session did not resume on stop'
      ;;
    media-symlink)
      printf 'keep media victim\n' >"$test_root/media-victim"
      ln -s "$test_root/media-victim" "$VOICE_DICTATION_TARGET.media"
      MEDIA_STATUS='Playing spotify' HYPR_ACTIVE=0xaaa "$script" toggle
      [[ $(<"$test_root/media-victim") == 'keep media victim' && ! -L $VOICE_DICTATION_TARGET.media ]] || fail 'media write followed a symlink'
      HYPR_ACTIVE=0xbbb "$script" toggle
      MEDIA_STATUS='Playing spotify' HYPR_ACTIVE=0xaaa "$script" toggle
      rm -- "$VOICE_DICTATION_TARGET.media"
      printf 'spotify\n' >"$test_root/media-list-victim"
      ln -s "$test_root/media-list-victim" "$VOICE_DICTATION_TARGET.media"
      : >"$calls"
      HYPR_ACTIVE=0xbbb "$script" toggle
      ! grep -Eq ' play$' "$calls" || fail 'resume followed a media-state symlink'
      [[ $(<"$test_root/media-list-victim") == spotify ]] || fail 'resume changed the symlink destination'
      ;;
    media-directory)
      mkdir "$VOICE_DICTATION_TARGET.media"
      printf 'keep directory victim\n' >"$VOICE_DICTATION_TARGET.media/victim"
      MEDIA_STATUS='Playing spotify' HYPR_ACTIVE=0xaaa "$script" toggle
      HYPR_ACTIVE=0xbbb "$script" toggle
      [[ $(<"$VOICE_DICTATION_TARGET.media/victim") == 'keep directory victim' ]] || fail 'media tracking overwrote an existing directory'
      ! grep -Eq ' (pause|play)$' "$calls" || fail 'failed media storage still controlled players'
      rm -- "$VOICE_DICTATION_TARGET.media/victim"
      rmdir "$VOICE_DICTATION_TARGET.media"
      ;;
    *) fail "unknown review case: $review_case" ;;
  esac
done

# A list left by an interrupted dictation never resumes stale players.
printf 'stale-player\n' >"$VOICE_DICTATION_TARGET.media"
printf idle >"$HYPRVOICE_STATE"
: >"$calls"
HYPR_ACTIVE=0xaaa "$script" toggle
HYPR_ACTIVE=0xbbb "$script" toggle
! grep -Fq stale-player "$calls" || fail 'stale paused media was resumed'

# "pause_media": false leaves media alone and survives choosing a microphone.
jq '. + {pause_media: false}' "$config" >"$config.tmp" && mv "$config.tmp" "$config"
"$script" use-default-output
[[ $(jq -r .pause_media "$config") == false ]] || fail 'choosing a microphone dropped pause_media'
printf idle >"$HYPRVOICE_STATE"
: >"$calls"
HYPR_ACTIVE=0xaaa MEDIA_STATUS="$playing" "$script" toggle
HYPR_ACTIVE=0xbbb "$script" toggle
! grep -Eq ' (pause|play)$' "$calls" || fail 'pause_media=false still controlled media'
"$script" use-source alsa_input.webcam

# Atomic writes replace a target symlink without touching its destination.
printf 'keep me\n' >"$test_root/victim"
ln -s "$test_root/victim" "$VOICE_DICTATION_TARGET"
printf idle >"$HYPRVOICE_STATE"
HYPR_ACTIVE=0xaaa "$script" toggle
[[ $(<"$test_root/victim") == 'keep me' && ! -L $VOICE_DICTATION_TARGET ]] || fail 'target write followed a symlink'

last=$VOICE_DICTATION_LAST
journal="$test_root/journal"
dictate() {
  printf '%s' "$1" >"$journal"
  printf idle >"$HYPRVOICE_STATE"
  : >"$JOURNAL_CALLS"
  started=$EPOCHREALTIME
  HYPR_ACTIVE=${2:-0xaaa} "$script" toggle
  JOURNAL_FIXTURE="$journal" HYPR_ACTIVE=0xbbb "$script" toggle
}
log() { printf '2026/11/20 10:00:0%s Pipeline: %s\n' "$1" "$2"; }
rm -f -- "$last"
dictate "$(log 1 'Starting recording'; log 5 'Final transcription text: hello world'; log 6 'Text injection completed successfully')"
[[ $(<"$last") == 'hello world' ]] || fail 'raw transcript was not saved'
[[ $(stat -c %a "$last") == 600 ]] || fail 'saved transcript is not private'
read -r -a args <"$JOURNAL_CALLS"
[[ ${args[*]:0:4} == '--user -u hyprvoice --since' && ${args[4]} =~ ^@[0-9]+\.[0-9]{6}$ && ${args[*]:5} == '-o cat -a --no-pager' ]] ||
  fail "journal read uses unexpected arguments: ${args[*]}"
awk -v since="${args[4]#@}" -v started="${started/,/.}" 'BEGIN { exit !(since >= started) }' ||
  fail 'journal read does not start at the dictation start'
[[ ! -e $VOICE_DICTATION_TARGET.started ]] || fail 'dictation start marker outlived the dictation'

dictate "$(log 5 'Final transcription text: um so hello'; log 6 'LLM post-processing enabled, processing text'; log 7 'LLM processed text: So, hello.')"
[[ $(<"$last") == 'So, hello.' ]] || fail 'LLM result did not replace the raw transcript'

printf '%s' "$(log 5 'Final transcription text: um raw'; log 6 'LLM post-processing enabled, processing text'; log 7 'LLM processed text: Cleaned.'; log 8 'Text injection completed successfully')" >"$test_root/journal-later"
JOURNAL_LATER="$test_root/journal-later" dictate "$(log 5 'Final transcription text: um raw'; log 6 'LLM post-processing enabled, processing text')"
[[ $(<"$last") == 'Cleaned.' ]] || fail 'raw transcript was saved before the LLM result reached the journal'

dictate "$(log 1 'LLM processed text: earlier cleanup'; log 5 'Final transcription text: newer raw')"
[[ $(<"$last") == 'newer raw' ]] || fail 'an earlier LLM result replaced a newer raw transcript'

dictate "$(log 5 $'Final transcription text: first line\nsecond line\n\nthird\xe2\x80\xa8fourth\vfifth'; log 6 'Text injection completed successfully')"
[[ $(<"$last") == 'first line second line  third fourth fifth' ]] ||
  { cat "$last" >&2; fail 'wrapped transcript was not joined the way Hyprvoice types it'; }

JOURNAL_LAG=3 dictate "$(log 5 'Final transcription text: late journal')"
[[ $(<"$last") == 'late journal' ]] || fail 'transcript logged after idle was not retried'

: >"$calls"
dictate "$(log 5 'Final transcription text: no target')" 0xdead
[[ $(<"$last") == 'no target' ]] || fail 'finish without a target window did not save the transcript'
! grep -Fq dispatch "$calls" || fail 'finish without a target window changed focus'

for unusable in "$(log 5 'Final transcription text: ')" "$(log 5 'Final transcription text:    ')" \
  "$(log 1 'LLM processed text: earlier cleanup')" \
  "$(log 1 'Starting recording'; log 2 'Recording error: no device')"; do
  printf '%s' 'previous dictation' >"$last"
  dictate "$unusable"
  [[ $(<"$last") == 'previous dictation' ]] || fail "unusable journal replaced the saved transcript: $unusable"
done
[[ $(wc -l <"$JOURNAL_CALLS") == 10 ]] || fail 'missing transcript was not retried a bounded number of times'

sed -i 's/^\([[:space:]]*device = \).*/\1"stale-device"/' "$hyprvoice_config"
printf idle >"$HYPRVOICE_STATE"
: >"$calls"
status=0
HYPRVOICE_RELOAD_PENDING=1 HYPR_ACTIVE=0xaaa "$script" toggle 2>/dev/null || status=$?
[[ $status != 0 ]] && ! grep -Fxq toggle "$calls" || fail 'recording started while Hyprvoice was still reloading'

# Without a session runtime directory, use private per-user cache storage.
jq '.pause_media = true' "$config" >"$config.tmp" && mv "$config.tmp" "$config"
printf idle >"$HYPRVOICE_STATE"
env -u VOICE_DICTATION_TARGET -u XDG_RUNTIME_DIR XDG_CACHE_HOME="$test_root/cache" \
  HYPR_ACTIVE=0xaaa MEDIA_STATUS='Playing spotify' "$script" toggle
[[ $(<"$test_root/cache/voice-dictation-target") == 0xaaa ]] || fail 'runtime fallback does not use user cache'
[[ $(stat -c %a "$test_root/cache/voice-dictation-target") == 600 ]] || fail 'target file is not private'
[[ $(stat -c %a "$test_root/cache/voice-dictation-target.media") == 600 ]] || fail 'media file is not private'
[[ $(stat -c %a "$test_root/cache/voice-dictation-target.lock") == 600 ]] || fail 'lock file is not private'

if "$script" use-source 'bad;source' >/dev/null 2>&1; then
  fail 'unsafe source name was accepted'
fi

# Delivery: clipboard or typing. Only the edited lines may change.
delivery_config="$test_root/hyprvoice/delivery.toml"
cat >"$delivery_config" <<'TOML'
[recording]
  device = "mic"
  sample_rate = 16000

[transcription]
provider = "whisper-cpp"
model = "small.en"
threads = 6

[injection]
  backends = ["ydotool", "wtype", "clipboard"]
clipboard_timeout = "3s"
backends = ["wtype"]

[notifications]
enabled = true
type = "desktop"
TOML
chmod 600 "$delivery_config"
export HYPRVOICE_CONFIG=$delivery_config
[[ $("$script" delivery) == typing ]] || fail 'the default delivery is not typing'
[[ $(HYPRVOICE_CONFIG="$test_root/hyprvoice/missing.toml" "$script" delivery) == typing ]] || fail 'a missing config is not typing'
"$script" use-clipboard
[[ $("$script" delivery) == clipboard ]] || fail 'use-clipboard did not select clipboard delivery'
cat >"$test_root/expected.toml" <<'TOML'
[recording]
  device = "mic"
  sample_rate = 16000

[transcription]
provider = "whisper-cpp"
model = "small.en"
threads = 6

[injection]
  backends = ["clipboard"]
clipboard_timeout = "3s"

[notifications]
enabled = true
type = "desktop"

[notifications.messages.transcribing]
body = "Transcribing…"
TOML
cmp -s "$test_root/expected.toml" "$delivery_config" || {
  diff "$test_root/expected.toml" "$delivery_config" >&2
  fail 'use-clipboard changed more than the backend list and the transcribing label'
}
[[ $(stat -c %a "$delivery_config") == 600 ]] || fail 'editing the config changed its permissions'
python3 - "$delivery_config" <<'PY' || fail 'clipboard config does not read back'
import sys
import tomllib

with open(sys.argv[1], 'rb') as config:
    data = tomllib.load(config)
assert data['injection']['backends'] == ['clipboard']
assert data['notifications']['messages']['transcribing']['body'] == 'Transcribing…'
assert data['recording']['device'] == 'mic' and data['transcription']['threads'] == 6
assert data['transcription']['model'] == 'small.en' and data['injection']['clipboard_timeout'] == '3s'
PY

config_inode=$(stat -c %i "$delivery_config")
"$script" use-clipboard
[[ $(stat -c %i "$delivery_config") == "$config_inode" ]] || fail 'repeating use-clipboard rewrote the watched config'

"$script" use-typing
[[ $("$script" delivery) == typing ]] || fail 'use-typing did not select typing delivery'
grep -Fxq '  backends = ["ydotool", "wtype"]' "$delivery_config" || fail 'use-typing did not select typing-only backends'
grep -Fq 'body = "Transcribing…"' "$delivery_config" || fail 'use-typing dropped the transcribing label'
[[ $(grep -c 'backends' "$delivery_config") == 1 ]] || fail 'duplicate backends keys were not collapsed'
"$script" use-clipboard
[[ $("$script" delivery) == clipboard ]] || fail 'clipboard delivery did not return after typing'

# Other spellings of clipboard-only still count; mixed lists do not.
for value in "['clipboard']" '["clipboard"] # only' '[ "clipboard" ]'; do
  printf '[injection]\nbackends = %s\n' "$value" >"$test_root/hyprvoice/spelling.toml"
  [[ $(HYPRVOICE_CONFIG="$test_root/hyprvoice/spelling.toml" "$script" delivery) == clipboard ]] || fail "delivery missed $value"
done
printf '[injection]\nbackends = ["wtype", "clipboard"]\n[other]\nbackends = ["clipboard"]\n' >"$test_root/hyprvoice/spelling.toml"
[[ $(HYPRVOICE_CONFIG="$test_root/hyprvoice/spelling.toml" "$script" delivery) == typing ]] || fail 'delivery read another section'

# A config that is already broken is refused and left alone.
printf '[injection]\nbackends = ["wtype"]\n\n[transcription]\nmodel =\n' >"$test_root/hyprvoice/broken.toml"
cp "$test_root/hyprvoice/broken.toml" "$test_root/hyprvoice/broken.before"
status=0
HYPRVOICE_CONFIG="$test_root/hyprvoice/broken.toml" "$script" use-clipboard >/dev/null 2>"$test_root/err" || status=$?
[[ $status != 0 ]] || fail 'an unparseable result was written'
grep -Fq 'voice-dictation:' "$test_root/err" || fail 'the refusal was not explained'
cmp -s "$test_root/hyprvoice/broken.before" "$test_root/hyprvoice/broken.toml" || fail 'the refused edit changed the file'
[[ ! -e $test_root/hyprvoice/broken.toml.tmp ]] || fail 'the refused edit left a temporary file'

if HYPRVOICE_CONFIG="$test_root/hyprvoice/missing.toml" "$script" use-clipboard 2>"$test_root/err"; then
  fail 'use-clipboard worked without a Hyprvoice config'
fi
grep -Fq 'Hyprvoice is not configured' "$test_root/err" || fail 'a missing config was not explained'
for bad in 'use-clipboard x' 'use-typing x' 'delivery x'; do
  status=0
  # shellcheck disable=SC2086
  "$script" $bad >/dev/null 2>&1 || status=$?
  [[ $status == 2 ]] || fail "'$bad' did not exit 2"
done

# The menu entries tick from the real guard.
mkdir -p "$test_root/home/.config/hypr/scripts" "$test_root/home/menu"
ln -s "$script" "$test_root/home/.config/hypr/scripts/voice-dictation"
python3 - "$repo_root/menu/.config/lmenu" "$test_root/home/menu/menu.jsonc" <<'PY'
import importlib.util
import json
import sys
from pathlib import Path

directory = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location('lmenu_parse', directory / 'lmenu-parse.py')
parser = importlib.util.module_from_spec(spec)
spec.loader.exec_module(parser)
ids = {'setup', 'setup.voice-dictation', 'setup.voice-dictation.clipboard', 'setup.voice-dictation.typing'}
entries = [entry for entry in parser.load_jsonc(directory / 'menu.jsonc') if entry['id'] in ids]
assert {entry['id'] for entry in entries} == ids, 'the voice dictation menu entries are missing'
Path(sys.argv[2]).write_text(json.dumps(entries))
PY
ticked() {
  HOME="$test_root/home" LMENU_MENU="$test_root/home/menu/menu.jsonc" LMENU_EXTENSIONS=/nonexistent \
    python3 "$repo_root/menu/.config/lmenu/lmenu-parse.py" dump |
    jq -r '.entries[] | select(.id | endswith(".clipboard") or endswith(".typing")) | "\(.id | split(".")[-1])=\(.checked)"' | sort | paste -sd' '
}
"$script" use-clipboard
[[ $(ticked) == 'clipboard=true typing=false' ]] || fail "menu ticks are wrong in clipboard mode: $(ticked)"
"$script" use-typing
[[ $(ticked) == 'clipboard=false typing=true' ]] || fail "menu ticks are wrong in typing mode: $(ticked)"
HOME="$test_root/home" LMENU_MENU="$test_root/home/menu/menu.jsonc" LMENU_EXTENSIONS=/nonexistent \
  python3 "$repo_root/menu/.config/lmenu/lmenu-parse.py" dump |
  jq -e '[.entries[] | select(.id | endswith(".clipboard") or endswith(".typing")) | .payload] == [
    "~/.config/hypr/scripts/voice-dictation use-clipboard", "~/.config/hypr/scripts/voice-dictation use-typing"]' >/dev/null ||
  fail 'the menu entries call the wrong subcommands'
export HYPRVOICE_CONFIG=$hyprvoice_config

# Caption reports: the FIFO is held open here the way the daemon holds it.
"$script" use-source alsa_input.webcam
captions=$test_root/captions
mkfifo "$captions"
export VOICE_DICTATION_FDFLAGS=${VOICE_DICTATION_FDFLAGS:-/usr/lib/bash/fdflags}
if ! bash -c 'enable -f "$1" fdflags' _ "$VOICE_DICTATION_FDFLAGS" 2>/dev/null; then
  printf 'skip: bash fdflags loadable not installed, caption reports not checked\n'
else
exec 7<>"$captions"
reports() {
  local line
  report_lines=()
  while read -r -t 0 -u 7; do
    IFS= read -r -u 7 line
    report_lines+=("$line")
  done
  printf '%s\n' "${report_lines[@]}"
}
for out in with without; do
  printf idle >"$HYPRVOICE_STATE"
  : >"$calls"
  if [[ $out == with ]]; then control=$captions; else control=$test_root/no-captions; fi
  VOICE_CAPTIONS_CONTROL=$control HYPR_ACTIVE=0xaaa "$script" toggle >"$test_root/$out.start.out" 2>&1
  if [[ $out == with ]]; then
    started_id=$(<"$VOICE_DICTATION_TARGET.started")
    start_reports=$(reports)
  fi
  VOICE_CAPTIONS_CONTROL=$control HYPR_ACTIVE=0xbbb "$script" toggle >"$test_root/$out.stop.out" 2>&1
  [[ $out != with ]] || stop_reports=$(reports)
  cat "$calls" >>"$test_root/$out.stop.out"
done
id_pattern='^[0-9]+\.[0-9]{6}$'
[[ $started_id =~ $id_pattern ]] || fail "the dictation start time is not a caption id: $started_id"
[[ $start_reports == "$started_id armed"$'\n'"$started_id listening alsa_input.webcam 0xaaa" ]] ||
  fail "start did not report armed, then listening with the window to type into: $start_reports"
stop_pattern="^${started_id//./\\.} typing [0-9]+\.[0-9]{6}"$'\n'"${started_id//./\\.} idle\$"
[[ $stop_reports =~ $stop_pattern ]] || fail "stop did not report typing with its send time, then idle: $stop_reports"
for half in start stop; do
  cmp -s "$test_root/with.$half.out" "$test_root/without.$half.out" ||
    fail "captions changed what dictation $half does or prints"
done

printf idle >"$HYPRVOICE_STATE"
if VOICE_CAPTIONS_CONTROL=$captions HYPRVOICE_TOGGLE_FAIL=1 HYPR_ACTIVE=0xaaa "$script" toggle 2>/dev/null; then
  fail 'failed start reported success'
fi
failed=$(reports)
[[ $failed =~ ^([0-9.]+)\ armed$'\n'([0-9.]+)\ idle$ && ${BASH_REMATCH[1]} == "${BASH_REMATCH[2]}" ]] ||
  fail "failed start did not report armed then idle: $failed"

printf '{"mode":"source","source":"unplugged.microphone"}\n' >"$config"
printf idle >"$HYPRVOICE_STATE"
if VOICE_CAPTIONS_CONTROL=$captions "$script" toggle 2>/dev/null; then fail 'missing microphone started dictation'; fi
[[ $(reports) =~ ^[0-9.]+\ armed$'\n'[0-9.]+\ idle$ ]] || fail 'a start that died resolving the microphone left the caption armed'
"$script" use-source alsa_input.webcam

printf transcribing >"$HYPRVOICE_STATE"
printf '%s\n' 42.5 >"$VOICE_DICTATION_TARGET.started"
if VOICE_CAPTIONS_CONTROL=$captions HYPRVOICE_TOGGLE_FAIL=1 HYPRVOICE_FAILURE_STATE=status-error "$script" toggle 2>/dev/null; then
  fail 'failed stop reported success'
fi
[[ $(reports) =~ ^42\.5\ typing\ [0-9]+\.[0-9]{6}$'\n'42\.5\ idle$ ]] ||
  fail 'a stop whose Hyprvoice failed did not report typing then idle'
printf transcribing >"$HYPRVOICE_STATE"
printf '%s\n' 43.5 >"$VOICE_DICTATION_TARGET.started"
VOICE_CAPTIONS_CONTROL=$captions HYPRVOICE_TOGGLE_FAIL=1 "$script" toggle 2>/dev/null || true
[[ $(reports) =~ ^43\.5\ typing\ [0-9]+\.[0-9]{6}$ ]] || fail 'a stop that left Hyprvoice listening reported more than typing'

# The stop waits for the daemon to say the live words are erased: not at all
# with no reply FIFO, until the answer for this dictation, and 1.5 s at most.
journal_done=$test_root/journal-done
printf '%s\n' '2026/11/20 10:00:05 Pipeline: Final transcription text: done' \
  '2026/11/20 10:00:06 Pipeline: Text injection completed successfully' >"$journal_done"
stop_ms() {
  local started
  printf transcribing >"$HYPRVOICE_STATE"
  printf '%s\n' "$1" >"$VOICE_DICTATION_TARGET.started"
  : >"$calls"
  started=${EPOCHREALTIME/[.,]/}
  VOICE_CAPTIONS_CONTROL=$captions JOURNAL_FIXTURE=$journal_done "$script" toggle >/dev/null 2>&1
  printf '%s\n' $(((${EPOCHREALTIME/[.,]/} - started) / 1000))
}
plain=$(stop_ms 44.5)
mkfifo "$test_root/reply"
exec 6<>"$test_root/reply"
printf '45.5 erased\n' >&6
answered=$(stop_ms 45.5)
((answered - plain < 700)) || fail "an answered stop took $answered ms, against $plain ms with no reply FIFO"
printf '1.5 erased\n' >&6
unanswered=$(stop_ms 46.5)
((unanswered - plain >= 1300 && unanswered - plain < 2300)) ||
  fail "an unanswered stop took $unanswered ms, against $plain ms: the wait is not 1.5 s"
grep -Fxq toggle "$calls" || fail 'an unanswered stop did not stop Hyprvoice'
[[ $(reports | grep -cE ' typing [0-9]+\.[0-9]{6}$') == 3 ]] || fail 'a stop did not report typing before it waited'
exec 6>&-
rm -f -- "$test_root/reply"

# A daemon that stops reading lets the FIFO fill; reports are then dropped
# instead of blocking the keypress.
python3 -c '
import fcntl, os
fcntl.fcntl(7, fcntl.F_SETFL, os.O_NONBLOCK)
try:
    while True: os.write(7, b"x" * 4096)
except BlockingIOError:
    pass
'
printf idle >"$HYPRVOICE_STATE"
status=0
VOICE_CAPTIONS_CONTROL=$captions HYPR_ACTIVE=0xaaa timeout 5 "$script" toggle >"$test_root/full.out" 2>&1 || status=$?
[[ $status == 0 ]] || fail "dictation with a full captions FIFO exited $status (124 means it hung)"
cmp -s "$test_root/full.out" "$test_root/with.start.out" || fail 'a full captions FIFO changed what dictation prints'
exec 7>&-

# Live words, with the real daemon: sent as keys to the window dictation
# started in, erased there once the script has focused it again, and only then
# does Hyprvoice get the toggle that makes it type. The daemon never runs
# wtype, whose keys Hyprland would run as keybinds while SUPER is held.
live=$test_root/live
mkdir -p "$live"
cat >"$test_root/bin/live-recorder" <<'SH'
#!/usr/bin/env bash
exec python3 -c '
import sys, time
while True:
    sys.stdout.buffer.write(b"\x00\x10" * 1600)
    sys.stdout.buffer.flush()
    time.sleep(0.05)
'
SH
cat >"$test_root/bin/wtype" <<'SH'
#!/usr/bin/env bash
printf 'wtype %s\n' "$*" >>"$VOICE_DICTATION_CALLS"
SH
chmod +x "$test_root/bin/live-recorder" "$test_root/bin/wtype"
export HYPR_ACTIVE_FILE=$test_root/active
printf 0xaaa >"$HYPR_ACTIVE_FILE"
export HYPR_ERASE_DELAY_FILE=$live/erase-delay
: >"$HYPR_ERASE_DELAY_FILE"
mkfifo "$HYPR_ERASE_DELAY_FILE.fifo"
VOICE_CAPTIONS_CONTROL=$live/control VOICE_CAPTIONS_EVENTS=$live/events.sock VOICE_CAPTIONS_ENGINE=fake \
  VOICE_CAPTIONS_RECORDER=$test_root/bin/live-recorder VOICE_CAPTIONS_HYPRCTL=$test_root/bin/hyprctl \
  PYTHONDONTWRITEBYTECODE=1 python3 "$daemon" serve 2>"$live/log" &
daemon_pid=$!
for _ in {1..400}; do
  grep -q 'listening on' "$live/log" && break
  kill -0 "$daemon_pid" 2>/dev/null || fail "the caption daemon exited: $(<"$live/log")"
  sleep 0.025
done
[[ -p $live/control && -p $live/reply ]] || fail 'the caption daemon made no control or reply FIFO'
captions=$live/control
printf idle >"$HYPRVOICE_STATE"
"$script" use-source alsa_input.webcam
: >"$calls"
VOICE_CAPTIONS_CONTROL=$captions "$script" toggle >/dev/null 2>&1
# The fake engine says "wörd3 "; the US key table has no ö.
third_word='key = "d", window = "address:0xaaa" }) ; dispatch hl.dsp.send_shortcut({ mods = "", key = "3", '
for _ in {1..400}; do
  grep -Fq -- "$third_word" "$calls" && break
  sleep 0.025
done
grep -Fq -- "$third_word" "$calls" || fail "live words were not sent to the window: $(<"$calls")"
printf 0xbbb >"$HYPR_ACTIVE_FILE"
VOICE_CAPTIONS_CONTROL=$captions JOURNAL_FIXTURE=$journal_done "$script" toggle >/dev/null 2>&1
python3 - "$calls" <<'PY' || fail "the live words were not erased before Hyprvoice typed: $(<"$calls")"
import re, sys
calls = open(sys.argv[1], encoding="utf-8").read().splitlines()
assert not any(call.startswith("wtype") for call in calls), "wtype ran"
start, stop = (i for i, call in enumerate(calls) if call == "toggle")
focus = calls.index('dispatch hl.dsp.focus({ window = "address:0xaaa" })')
command = re.compile(r'dispatch hl\.dsp\.send_shortcut\(\{ mods = "", key = "(\w+)", window = "address:0xaaa" \}\)')
batches = {i: call.removeprefix("--batch ").split(" ; ") for i, call in enumerate(calls) if call.startswith("--batch ")}
*typing, erase = batches
assert start < focus < erase < stop, "the order is not focus, erase, toggle"
keys = [command.fullmatch(key)[1] for i in typing for key in batches[i]]
text = "".join(" " if key == "space" else key for key in keys)
assert re.fullmatch(r"(wrd\d+ )+", text), text
assert [command.fullmatch(key)[1] for key in batches[erase]] == ["BackSpace"] * len(keys), (batches[erase], text)
PY

# An erase slower than the script's 1.5 s wait but quicker than the daemon's
# helper timeout: the daemon gives up at its stop budget, so no BackSpace
# lands after Hyprvoice was told to type.
printf 1.8 >"$HYPR_ERASE_DELAY_FILE"
printf 0xaaa >"$HYPR_ACTIVE_FILE"
: >"$calls"
VOICE_CAPTIONS_CONTROL=$captions "$script" toggle >/dev/null 2>&1
for _ in {1..400}; do
  grep -Fq -- "$third_word" "$calls" && break
  sleep 0.025
done
grep -Fq -- "$third_word" "$calls" || fail "live words were not sent before the slow erase: $(<"$calls")"
printf 0xbbb >"$HYPR_ACTIVE_FILE"
stop_started=${EPOCHREALTIME/[.,]/}
VOICE_CAPTIONS_CONTROL=$captions JOURNAL_FIXTURE=$journal_done "$script" toggle >/dev/null 2>&1
grep -qx toggle "$calls" || fail 'the slow erase kept Hyprvoice from typing'
while (( ${EPOCHREALTIME/[.,]/} - stop_started < 2500000 )); do sleep 0.05; done
! grep -Fq BackSpace "$calls" || fail "a BackSpace landed after Hyprvoice typed: $(<"$calls")"
grep -Fq 'stop budget spent' "$live/log" || grep -Fq 'Hyprland took 0 of' "$live/log" ||
  fail "the daemon did not give up the slow erase: $(<"$live/log")"
: >"$HYPR_ERASE_DELAY_FILE"

# A daemon paused through the whole stop reads the typing report only after
# the script gave up waiting and let Hyprvoice type. The report says when it
# was sent, so the resumed daemon finds its budget spent and sends no keys.
printf 0xaaa >"$HYPR_ACTIVE_FILE"
: >"$calls"
VOICE_CAPTIONS_CONTROL=$captions "$script" toggle >/dev/null 2>&1
for _ in {1..400}; do
  grep -Fq -- "$third_word" "$calls" && break
  sleep 0.025
done
grep -Fq -- "$third_word" "$calls" || fail "live words were not sent before the pause: $(<"$calls")"
printf 0xbbb >"$HYPR_ACTIVE_FILE"
kill -STOP "$daemon_pid"
VOICE_CAPTIONS_CONTROL=$captions JOURNAL_FIXTURE=$journal_done "$script" toggle >/dev/null 2>&1
grep -qx toggle "$calls" || fail 'a paused daemon kept Hyprvoice from typing'
kill -CONT "$daemon_pid"
resumed=${EPOCHREALTIME/[.,]/}
for _ in {1..400}; do
  grep -Fq 'stop budget spent' "$live/log" && break
  sleep 0.025
done
while (( ${EPOCHREALTIME/[.,]/} - resumed < 1000000 )); do sleep 0.05; done
! grep -Fq BackSpace "$calls" || fail "a resumed daemon erased after Hyprvoice typed: $(<"$calls")"
unset HYPR_ACTIVE_FILE HYPR_ERASE_DELAY_FILE
kill -TERM "$daemon_pid"
wait "$daemon_pid" || fail 'the caption daemon did not exit cleanly'
daemon_pid=
captions=$test_root/captions
fi

[[ $(VOICE_CAPTIONS_CONTROL=$captions "$script" toggle --dry-run | tail -n1) == captions=on ]] ||
  fail 'dry-run does not say captions are on'
[[ $("$script" toggle --dry-run | tail -n1) == captions=off ]] || fail 'dry-run does not say captions are off'

for step in start stop; do
  status=0
  VOICE_CAPTIONS_CONTROL=$captions HYPR_ACTIVE=0xaaa timeout 2 "$script" toggle >/dev/null 2>&1 || status=$?
  [[ $status == 0 ]] || fail "$step with an orphan captions FIFO exited $status"
done

grep -Fq 'cfg.scripts_dir .. "/voice-dictation toggle"' "$lua" || fail 'Lua binding bypasses microphone resolution'
grep -Fq 'setup.voice-dictation' "$menu" || fail 'Setup menu lacks voice dictation settings'

printf 'voice dictation: ok\n'
