#!/usr/bin/env bash
# Mute or unmute the default microphone from one button (the MX Master 3
# Forward button, mouse:277) in any app or workspace, and say which state it
# ended in. The card reads the state back from PipeWire after the toggle, so
# it shows what really happened, and each press replaces the previous card
# instead of stacking a new one. Speaker audio is never touched.
set -euo pipefail

state_home=${XDG_STATE_HOME:-$HOME/.local/state}
state_file=${MIC_TOGGLE_STATE_FILE:-$state_home/hyprland-desktop/mic-toggle-notification-id}
wpctl_command=${MIC_TOGGLE_WPCTL:-wpctl}
notify_command=${MIC_TOGGLE_NOTIFY_SEND:-notify-send}
busctl_command=${MIC_TOGGLE_BUSCTL:-busctl}
source_target=@DEFAULT_AUDIO_SOURCE@
timeout_ms=1500
# A press waits this long for an earlier one that is still running, then gives
# up, so a stuck wpctl or D-Bus call can't queue up every later click.
lock_wait_seconds=2
dry_run=0

usage() {
  printf 'usage: %s [--dry-run] [toggle]\n' "${0##*/}"
}

for argument in "$@"; do
  case "$argument" in
    --dry-run) dry_run=1 ;;
    toggle) ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

# Card ids count up from 1 again whenever the notification daemon or the
# session bus restarts, so a saved id is only safe to replace while the same
# daemon runs. Name that daemon by the bus's random per-instance id plus the
# daemon's unique bus name, which a bus never hands out twice.
daemon_key() {
  local dbus=(--user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus)
  local bus owner
  bus=$("$busctl_command" "${dbus[@]}" GetId 2>/dev/null) || return 1
  owner=$("$busctl_command" "${dbus[@]}" GetNameOwner s org.freedesktop.Notifications 2>/dev/null) || return 1
  bus=${bus#s \"} bus=${bus%\"} owner=${owner#s \"} owner=${owner%\"}
  [[ "$bus" =~ ^[0-9a-f]{32}$ && "$owner" =~ ^:[0-9]+\.[0-9]+$ ]] || return 1
  printf '%s/%s' "$bus" "$owner"
}

# The card id from the last press, saved as "<id> <daemon key>". notify-send
# -r with an id this daemon has already closed just opens a new card.
previous_id() {
  local key=$1 id="" saved_key=""
  [[ -n "$key" && -r "$state_file" ]] && read -r id saved_key <"$state_file" || true
  [[ "$id" =~ ^[0-9]{1,10}$ && "$saved_key" == "$key" ]] || return 1
  printf '%s' "$id"
}

notify() {
  local summary=$1 glyph=$2 id key
  local args=(-a Microphone -u low -t "$timeout_ms" -p
    -h boolean:transient:true
    -h boolean:desktop-bypass-dnd:true
    -h "string:desktop-glyph:$glyph")
  key=$(daemon_key) || key=""
  id=$(previous_id "$key") || true
  [[ -n "$id" ]] && args+=(-r "$id")

  if [[ "$dry_run" -eq 1 ]]; then
    printf '+ %s %s %q\n' "$notify_command" "${args[*]}" "$summary"
    return
  fi
  # A missing notification daemon must not turn a done toggle into an error.
  id=$("$notify_command" "${args[@]}" "$summary" 2>/dev/null) || return 0
  [[ "$id" =~ ^[0-9]+$ && -n "$key" ]] || return 0
  mkdir -p -- "${state_file%/*}"
  printf '%s %s\n' "$id" "$key" >"$state_file.tmp.$$"
  mv -f -- "$state_file.tmp.$$" "$state_file"
}

toggle() {
  local volume
  if [[ "$dry_run" -eq 1 ]]; then
    printf '+ %s set-mute %s toggle\n' "$wpctl_command" "$source_target"
  elif ! "$wpctl_command" set-mute "$source_target" toggle; then
    notify "No microphone found" "󰍭"
    return 1
  fi

  volume=$("$wpctl_command" get-volume "$source_target" 2>/dev/null) || {
    notify "No microphone found" "󰍭"
    return 1
  }
  local muted=0
  [[ "$volume" == *"[MUTED]"* ]] && muted=1
  # A dry run reads the state before a toggle that never happened, so the
  # card it plans is the opposite of what it read.
  [[ "$dry_run" -eq 1 ]] && muted=$((1 - muted))
  if [[ "$muted" -eq 1 ]]; then
    notify "Microphone muted" "󰍭"
  else
    notify "Microphone live" "󰍬"
  fi
}

# Two quick presses start two copies; the lock keeps their cards in press
# order and lets the second one replace the first.
if [[ "$dry_run" -eq 0 ]]; then
  mkdir -p -- "${state_file%/*}"
  exec 9>"$state_file.lock"
  if ! flock -w "$lock_wait_seconds" 9; then
    printf '%s: an earlier press is still running; skipped this one\n' "${0##*/}" >&2
    exit 1
  fi
fi
toggle
