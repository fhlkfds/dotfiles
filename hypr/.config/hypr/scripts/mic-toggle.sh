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
source_target=@DEFAULT_AUDIO_SOURCE@
timeout_ms=1500
# Reuse the last card id only this long. A daemon restart or a reboot resets
# its id counter, and an old id could then name someone else's card.
reuse_seconds=10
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

# The card id from a recent press, saved as "<id> <epoch seconds>". notify-send
# -r with an id the server has already closed just opens a new card.
previous_id() {
  local id="" stamp=""
  [[ -r "$state_file" ]] && read -r id stamp <"$state_file" || true
  [[ "$id" =~ ^[0-9]{1,10}$ && "$stamp" =~ ^[0-9]{1,12}$ ]] || return 1
  local age=$((EPOCHSECONDS - 10#$stamp))
  (( age >= 0 && age <= reuse_seconds )) || return 1
  printf '%s' "$id"
}

notify() {
  local summary=$1 glyph=$2 id
  local args=(-a Microphone -u low -t "$timeout_ms" -p
    -h boolean:transient:true
    -h boolean:desktop-bypass-dnd:true
    -h "string:desktop-glyph:$glyph")
  id=$(previous_id) || true
  [[ -n "$id" ]] && args+=(-r "$id")

  if [[ "$dry_run" -eq 1 ]]; then
    printf '+ %s %s %q\n' "$notify_command" "${args[*]}" "$summary"
    return
  fi
  # A missing notification daemon must not turn a done toggle into an error.
  id=$("$notify_command" "${args[@]}" "$summary" 2>/dev/null) || return 0
  [[ "$id" =~ ^[0-9]+$ ]] || return 0
  mkdir -p -- "${state_file%/*}"
  printf '%s %s\n' "$id" "$EPOCHSECONDS" >"$state_file.tmp.$$"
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
  flock 9
fi
toggle
