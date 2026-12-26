#!/usr/bin/env bash
# Fixture test for the recording status the bar, lmenu and capture menu poll:
# `record.sh status` and `capture.sh record status` must agree, validate the
# recorder pid against /proc, clear stale pidfiles, and the status path must not
# need any helper command on PATH unless it has a stale pidfile to remove.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
capture_dir="${RECORD_STATUS_CAPTURE_DIR:-$repo_root/hypr/.config/hypr/scripts/capture}"
test_root=$(mktemp -d -t record-status-test.XXXXXX)
live_pids=()
cleanup() {
  local pid
  for pid in "${live_pids[@]}"; do wait "$pid" 2>/dev/null || true; done
  rm -rf -- "$test_root"
}
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

export XDG_RUNTIME_DIR="$test_root/runtime dir 'q' [*]"
runtime="$XDG_RUNTIME_DIR/hypr-capture"
pidfile="$runtime/record.pid"
export CAPTURE_PROC_ROOT="$test_root/proc"
mkdir -p "$runtime" "$CAPTURE_PROC_ROOT" "$test_root/nobin"
# Every external command the scripts could reach for is a stand-in that fails
# the test, so an unexpected spawn on the status path is caught.
ln -s "$BASH" "$test_root/nobin/bash"
for cmd in cat mkdir dirname notify-send quickshell; do
  printf '#!/bin/sh\necho "%s" >> "%s/spawned"\nexit 1\n' "$cmd" "$test_root" > "$test_root/nobin/$cmd"
  chmod +x "$test_root/nobin/$cmd"
done

proc_fixture() { # <pid> <cmdline arg>...
  local pid=$1
  shift
  mkdir -p "$CAPTURE_PROC_ROOT/$pid"
  printf '%s\0' "$@" > "$CAPTURE_PROC_ROOT/$pid/cmdline"
}

entries=(
  "$capture_dir/record.sh status"
  "$capture_dir/capture.sh record status"
  "$capture_dir/capture.sh rec status"
  "$capture_dir/record.sh status ignored extra args"
)

# expect <label> <idle|recording> <pidfile kept|cleared|none>
expect() {
  local label=$1 want=$2 file=$3 entry out rc
  for entry in "${entries[@]}"; do
    # Re-create the pidfile for every entry point, since a stale one is cleared.
    [[ -n ${PIDFILE_CONTENT+x} ]] && printf '%b' "$PIDFILE_CONTENT" > "$pidfile"
    rc=0
    # shellcheck disable=SC2086 # the entry is a word list on purpose
    out=$(bash $entry 2>"$test_root/err") || rc=$?
    [[ $rc == 0 ]] || fail "$label: '$entry' exited $rc"
    [[ $out == "$want" ]] || fail "$label: '$entry' printed '$out', want '$want'"
    [[ ! -s $test_root/err ]] || fail "$label: '$entry' wrote to stderr: $(<"$test_root/err")"
    case $file in
      kept)    [[ -f $pidfile ]] || fail "$label: '$entry' removed a live pidfile" ;;
      cleared) [[ ! -e $pidfile ]] || fail "$label: '$entry' left a stale pidfile" ;;
      none)    [[ ! -e $pidfile ]] || fail "$label: '$entry' created a pidfile" ;;
    esac
  done
}

# --- no state -----------------------------------------------------------------
rm -rf "$runtime"
unset PIDFILE_CONTENT
expect 'no runtime dir' idle none
mkdir -p "$runtime"
expect 'no pidfile' idle none

# --- live recorder, odd executable paths ---------------------------------------
# $$ is owned by this test, so the fixture passes the owner check.
for exe in gpu-screen-recorder /usr/bin/gpu-screen-recorder '/opt/my dir/gpu-screen-recorder' \
           './gpu-screen-recorder' '/odd [x]*/gpu-screen-recorder'; do
  proc_fixture "$$" "$exe" -w DP-1 -o '/tmp/a b.mp4'
  PIDFILE_CONTENT="$$\n" expect "live: $exe" recording kept
done
proc_fixture "$$" gpu-screen-recorder
PIDFILE_CONTENT="$$" expect 'live: pidfile without newline' recording kept
PIDFILE_CONTENT="$$\n\n\n" expect 'live: trailing newlines' recording kept

# --- identity: reused pid belonging to something else ---------------------------
for exe in unrelated-editor /usr/bin/not-gpu-screen-recorder gpu-screen-recorder-wrapper \
           xgpu-screen-recorder /usr/bin/gpu-screen-recorder/other ''; do
  proc_fixture "$$" "$exe"
  PIDFILE_CONTENT="$$\n" expect "wrong identity: '$exe'" idle cleared
done
proc_fixture "$$" mpv --title=capture-webcam
PIDFILE_CONTENT="$$\n" expect 'webcam mpv is not the recorder' idle cleared

# --- garbage pidfiles ------------------------------------------------------------
proc_fixture "$$" gpu-screen-recorder
# Entries that would pass the owner and name checks if the pid were not
# validated as a plain positive number first.
proc_fixture "0$$" gpu-screen-recorder
mkdir -p "$test_root/$$"
printf 'gpu-screen-recorder\0' > "$test_root/$$/cmdline"
for junk in '' '\n' 'abc\n' '0\n' '-1\n' '01\n' "../$$\n" "0$$\n" "$$ $$\n" " $$\n" "$$ \n" "$$\n$$\n" \
            "$$x\n" '99999999999999999999\n'; do
  PIDFILE_CONTENT=$junk expect "garbage pidfile: $junk" idle cleared
done

# --- NUL bytes: dropped from the pid, as $(cat) did, never a truncation -----------------------
# "<pid>\0junk" is "<pid>junk" (not a pid); "<pid>\0" and "\0<pid>" are the pid.
proc_fixture "$$" gpu-screen-recorder
PIDFILE_CONTENT="$$\x00junk\n" expect 'NUL then junk' idle cleared
PIDFILE_CONTENT="$$\x00" expect 'trailing NUL' recording kept
PIDFILE_CONTENT="$$\x00\x00\n" expect 'trailing NULs' recording kept
PIDFILE_CONTENT="\x00$$\n" expect 'leading NUL' recording kept
PIDFILE_CONTENT="1\x002\n" expect 'NUL inside digits' idle cleared
PIDFILE_CONTENT="$$\n\x00\n$$\n" expect 'NUL between lines' idle cleared
PIDFILE_CONTENT="\x00" expect 'only NUL' idle cleared
# stop must not treat a NUL-truncated pid as the recorder (no signal is sent:
# the file is rejected, so there is nothing to kill).
for content in "$$\x00junk\n" "1\x002\n"; do
  printf '%b' "$content" > "$pidfile"
  rc=0
  bash "$capture_dir/record.sh" stop >/dev/null 2>&1 </dev/null || rc=$?
  [[ $rc != 0 ]] || fail 'NUL pidfile: stop succeeded'
  [[ ! -e $pidfile ]] || fail 'NUL pidfile: stop left the pidfile'
done

# --- lost process ------------------------------------------------------------------
unset PIDFILE_CONTENT
rm -rf "$CAPTURE_PROC_ROOT"
mkdir -p "$CAPTURE_PROC_ROOT"
PIDFILE_CONTENT="424242\n" expect 'dead pid' idle cleared
mkdir -p "$CAPTURE_PROC_ROOT/$$"                  # process dir but cmdline vanished
PIDFILE_CONTENT="$$\n" expect 'cmdline vanished' idle cleared
: > "$CAPTURE_PROC_ROOT/$$/cmdline"               # zombie: empty cmdline
PIDFILE_CONTENT="$$\n" expect 'empty cmdline' idle cleared

# --- pidfile that is not a regular readable file ---------------------------------------
unset PIDFILE_CONTENT
rm -f "$pidfile"
mkdir "$pidfile"
for entry in "${entries[@]}"; do
  # shellcheck disable=SC2086
  [[ $(bash $entry) == idle ]] || fail "pidfile directory: '$entry' is not idle"
  [[ -d $pidfile ]] || fail "pidfile directory: '$entry' removed it"
done
rmdir "$pidfile"
proc_fixture "$$" gpu-screen-recorder
if [[ $(id -u) != 0 ]]; then
  for entry in "${entries[@]}"; do
    printf '%s\n' "$$" > "$pidfile"
    chmod 000 "$pidfile"
    # shellcheck disable=SC2086
    [[ $(bash $entry 2>&1) == idle ]] || fail "unreadable pidfile: '$entry' is not idle"
    [[ ! -e $pidfile ]] || fail "unreadable pidfile: '$entry' left it"
  done
fi

# --- recovery: stale -> live -> lost -> live ------------------------------------------------
rm -f "$pidfile"
unset PIDFILE_CONTENT
printf '424242\n' > "$pidfile"
[[ $(bash "$capture_dir/capture.sh" record status) == idle ]] || fail 'recovery: stale not idle'
[[ ! -e $pidfile ]] || fail 'recovery: stale pidfile kept'
proc_fixture "$$" gpu-screen-recorder
printf '%s\n' "$$" > "$pidfile"
[[ $(bash "$capture_dir/record.sh" status) == recording ]] || fail 'recovery: live not recording'
rm -rf "${CAPTURE_PROC_ROOT:?}/$$"
[[ $(bash "$capture_dir/record.sh" status) == idle ]] || fail 'recovery: lost not idle'
[[ ! -e $pidfile ]] || fail 'recovery: lost pidfile kept'
proc_fixture "$$" gpu-screen-recorder
printf '%s\n' "$$" > "$pidfile"
[[ $(bash "$capture_dir/capture.sh" record status) == recording ]] || fail 'recovery: live again not recording'

# --- wrong owner: the real /proc, pid 1 belongs to root ----------------------------------------
if [[ $(id -u) != 0 ]]; then
  (
    unset CAPTURE_PROC_ROOT
    printf '1\n' > "$pidfile"
    [[ $(bash "$capture_dir/record.sh" status) == idle ]] || fail 'wrong owner: pid 1 not idle'
    [[ ! -e $pidfile ]] || fail 'wrong owner: pidfile kept'
  )
fi

# --- a real process under the real /proc, then it exits ------------------------------------------
(
  unset CAPTURE_PROC_ROOT
  bash -c 'exec -a gpu-screen-recorder sleep 2' &
  child=$!
  live_pids+=("$child")
  printf '%s\n' "$child" > "$pidfile"
  for _ in {1..50}; do
    [[ $(tr '\0' ' ' < "/proc/$child/cmdline") == 'gpu-screen-recorder 2 ' ]] && break
    sleep 0.02
  done
  [[ $(bash "$capture_dir/capture.sh" record status) == recording ]] || fail 'real process: not recording'
  [[ -f $pidfile ]] || fail 'real process: live pidfile removed'
  wait "$child"
  [[ $(bash "$capture_dir/capture.sh" record status) == idle ]] || fail 'real process: exited but not idle'
  [[ ! -e $pidfile ]] || fail 'real process: stale pidfile kept'
)

# --- no helper commands needed on the status path ------------------------------------------------
# PATH holds only stand-ins that record a call and fail. Live and idle answers
# must not need any of them.
proc_fixture "$$" gpu-screen-recorder
for entry in "${entries[@]}"; do
  printf '%s\n' "$$" > "$pidfile"
  # shellcheck disable=SC2086
  out=$(env PATH="$test_root/nobin" "$BASH" $entry 2>&1) || fail "no-spawn: '$entry' failed: $out"
  [[ $out == recording ]] || fail "no-spawn live: '$entry' printed '$out'"
  rm -f "$pidfile"
  # shellcheck disable=SC2086
  out=$(env PATH="$test_root/nobin" "$BASH" $entry 2>&1) || fail "no-spawn idle: '$entry' failed: $out"
  [[ $out == idle ]] || fail "no-spawn idle: '$entry' printed '$out'"
done
[[ ! -e $test_root/spawned ]] || fail "status path ran: $(tr '\n' ' ' < "$test_root/spawned")"

# --- usage and other actions keep working --------------------------------------------------------------
rc=0
out=$(bash "$capture_dir/record.sh" bogus 2>&1) || rc=$?
[[ $rc == 2 && $out == 'record.sh: unknown action: bogus' ]] || fail "record.sh bogus: rc=$rc out=$out"
rc=0
out=$(bash "$capture_dir/capture.sh" record bogus 2>&1) || rc=$?
[[ $rc == 2 && $out == 'record.sh: unknown action: bogus' ]] || fail "capture.sh record bogus: rc=$rc out=$out"
rc=0
out=$(bash "$capture_dir/capture.sh" bogus 2>&1) || rc=$?
[[ $rc == 2 && $out == 'capture.sh: unknown subcommand: bogus' ]] || fail "capture.sh bogus: rc=$rc out=$out"
rc=0
out=$(bash "$capture_dir/record.sh" webcam-size sideways 2>&1) || rc=$?
[[ $rc == 2 ]] || fail "webcam-size usage: rc=$rc"
rc=0
out=$(bash "$capture_dir/record.sh" stop 2>&1 </dev/null) || rc=$?
[[ $rc != 0 ]] || fail 'stop with no recorder should fail'

printf 'ok: record status fixtures\n'
