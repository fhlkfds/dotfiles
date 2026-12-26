#!/usr/bin/env bash
# The bar's REC pill must not launch `capture.sh record status` every 30 s while
# nothing is recording. Idle ticks check that the pidfile exists first and skip
# the helper when it does not. Runs the real RecordState.qml with its 30 s tick
# shortened, against a fake helper that logs every call, and a throwaway
# XDG_RUNTIME_DIR. Never touches the live shell, HOME or recorder.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
qs_root="$repo_root/quickshell/.config/quickshell"
test_root=$(mktemp -d -t record-polling-test.XXXXXX)
qs_pid=
cleanup() {
  [[ -z $qs_pid ]] || kill "$qs_pid" 2>/dev/null || true
  rm -rf -- "$test_root"
}
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  printf 'helper calls: %s\n' "$(tr '\n' ',' <"$calls" 2>/dev/null)" >&2
  [[ ! -f $test_root/shell.log ]] || sed -n '1,60p' "$test_root/shell.log" >&2
  exit 1
}

command -v quickshell >/dev/null 2>&1 || {
  printf 'skip: quickshell is not installed\n'
  exit 0
}

tick_ms=150
home=$test_root/home
run=$test_root/run
calls=$test_root/calls
states=$test_root/states
pidfile=$run/hypr-capture/record.pid
mkdir -p "$home/.config/hypr/scripts/capture" "$run/hypr-capture" "$test_root/shell"
chmod 700 "$run"
: >"$calls"
: >"$states"

# Fake helper: a pidfile holding "live" means recording; any other content is a
# stale pid, which the real helper deletes while answering idle.
helper=$home/.config/hypr/scripts/capture/capture.sh
cat >"$helper" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$RECORD_CALLS"
pidfile=$XDG_RUNTIME_DIR/hypr-capture/record.pid
case "$*" in
  'record status')
    if [[ -f $pidfile && $(<"$pidfile") == live ]]; then
      printf 'recording\n'
    else
      rm -f "$pidfile"
      printf 'idle\n'
    fi ;;
  'record stop') rm -f "$pidfile" ;;
esac
SH
chmod +x "$helper"

# The shipped singleton with only the 30 s tick shortened.
sed "s/interval: 30000/interval: $tick_ms/" "$qs_root/RecordState.qml" >"$test_root/shell/RecordState.qml"
grep -Fq "interval: $tick_ms" "$test_root/shell/RecordState.qml" || fail 'RecordState.qml has no 30 s tick to shorten'
printf 'singleton RecordState 1.0 RecordState.qml\n' >"$test_root/shell/qmldir"
cat >"$test_root/shell/shell.qml" <<'QML'
import Quickshell
import Quickshell.Io
import QtQuick
import "."

ShellRoot {
  Connections {
    target: RecordState
    function onRecordingChanged() { console.log("recording=" + RecordState.recording) }
  }
  IpcHandler {
    target: "record"
    function refresh(): void { RecordState.refresh() }
    function stop(): void { RecordState.stop() }
  }
  Component.onCompleted: console.log("ready")
}
QML

HOME=$home XDG_RUNTIME_DIR=$run RECORD_CALLS=$calls QT_QPA_PLATFORM=offscreen \
  quickshell -p "$test_root/shell/shell.qml" >"$test_root/shell.log" 2>&1 &
qs_pid=$!

wait_for() { # description, command...
  local what=$1 i
  shift
  for ((i = 0; i < 100; i++)); do
    "$@" && return 0
    sleep 0.1
  done
  fail "timed out waiting for $what"
}
count() { grep -c -- "^$1\$" "$calls" || true; }
recording_is() { [[ $(grep -o 'recording=.*' "$test_root/shell.log" | tail -n1) == "recording=$1" ]]; }
calls_at_least() { [[ $(count 'record status') -ge $1 ]]; }
ipc() { HOME=$home XDG_RUNTIME_DIR=$run QT_QPA_PLATFORM=offscreen quickshell -p "$test_root/shell/shell.qml" ipc call record "$1" >/dev/null; }
# Ticks pass; the helper count must not move.
no_new_calls() {
  local before
  before=$(count 'record status')
  sleep "$(awk "BEGIN { print $tick_ms * 5 / 1000 }")"
  [[ $(count 'record status') == "$before" ]] || fail "$1 (helper ran $(( $(count 'record status') - before )) more times)"
}

wait_for 'the shell to start' grep -Fq ready "$test_root/shell.log"

# Idle with no pidfile: exactly the startup probe, then silence across ticks.
wait_for 'the startup probe' calls_at_least 1
no_new_calls 'idle ticks with no pidfile still run the helper'
[[ $(count 'record status') == 1 ]] || fail 'startup did not run the helper exactly once'

# A recording started outside the IPC path is found by the next idle tick.
printf 'live\n' >"$pidfile"
wait_for 'an external recording to be detected' recording_is true

# While recording, every tick still asks the helper (crash detection).
before=$(count 'record status')
wait_for 'active crash checks' calls_at_least $((before + 2))

# The pidfile vanishing under a live pill is noticed and goes quiet again.
rm -f "$pidfile"
wait_for 'the pill to clear after the pidfile vanished' recording_is false
no_new_calls 'idle ticks still run the helper after the pidfile vanished'

# A stale pidfile is cleaned up by the helper, once.
before=$(count 'record status')
printf '4194304\n' >"$pidfile"
wait_for 'the stale pidfile to be cleaned up' calls_at_least $((before + 1))
wait_for 'the helper to delete the stale pidfile' test ! -e "$pidfile"
recording_is false || fail 'a stale pid showed as recording'
no_new_calls 'idle ticks still run the helper after stale cleanup'

# IPC refresh answers at once, without waiting for a tick.
printf 'live\n' >"$pidfile"
ipc refresh
wait_for 'the IPC refresh to show recording' recording_is true

# Stop runs the helper's stop, then re-reads status.
ipc stop
wait_for 'stop to be called' grep -Fxq 'record stop' "$calls"
wait_for 'the pill to clear after stop' recording_is false
no_new_calls 'idle ticks still run the helper after stop'

printf 'ok: record state skips the helper while idle\n'
