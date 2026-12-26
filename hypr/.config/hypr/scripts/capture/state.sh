#!/usr/bin/env bash
# =============================================================================
# capture/state.sh — runtime state and recorder liveness, builtins only
#
# Sourced, never executed. Owns the runtime directory path, the pid-versus-/proc
# identity check, and the recorder status the bar, lmenu and the capture menu
# poll. It spawns nothing (no sourced helpers, no mkdir, no cat), so
# `record.sh status` and `capture.sh record status` can source just this file
# and answer without paying for the rest of the capture system. Only a stale
# pidfile costs a spawn: `rm`.
# =============================================================================

# Session state (pidfiles). Never the dotfiles repo, never /tmp.
CAPTURE_RUNTIME="${XDG_RUNTIME_DIR:-/tmp}/hypr-capture"

PIDFILE="$CAPTURE_RUNTIME/record.pid"
RECORDER=gpu-screen-recorder
proc_root=${CAPTURE_PROC_ROOT:-/proc}

capture_process_matches() {
  local pid=$1 executable=$2
  local -a argv=()
  [[ $pid =~ ^[1-9][0-9]*$ && -O $proc_root/$pid ]] || return 1
  mapfile -d '' -t argv 2>/dev/null <"$proc_root/$pid/cmdline" || return 1
  [[ ${argv[0]:-} == "$executable" || ${argv[0]:-} == */"$executable" ]] || return 1
  [[ $executable != mpv || " ${argv[*]} " == *' --title=capture-webcam '* ]]
}

# Prints the live recorder pid, or nothing. Clears a stale pidfile as a side
# effect so the next toggle starts cleanly instead of refusing forever.
record_pid() {
  [ -f "$PIDFILE" ] || return 1
  local pid=""
  # The whole file, minus trailing newlines (what $(cat) gave), without a fork.
  IFS= read -r -d '' pid 2>/dev/null <"$PIDFILE" || true
  pid=${pid%"${pid##*[!$'\n']}"}
  if capture_process_matches "$pid" "$RECORDER"; then
    printf '%s' "$pid"
    return 0
  fi
  rm -f "$PIDFILE"
  return 1
}

record_status() {
  if record_pid >/dev/null; then
    printf 'recording\n'
  else
    printf 'idle\n'
  fi
}
