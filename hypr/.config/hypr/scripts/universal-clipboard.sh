#!/usr/bin/env bash
# Omarchy-style universal clipboard dispatch for Hyprland.
#
# Super+C / Super+X / Super+V are bound to this script, which looks at the
# focused window and sends the copy/cut/paste chord that window actually expects.
#
# Ctrl+C is never bound and never sent to a terminal: terminals get
# Ctrl+Shift+C, so a shell interrupt keeps working exactly as before.
#
# Dispatch uses Hyprland's native `sendshortcut` dispatcher. It names keys by
# keysym (so it does not depend on scancodes or the active layout), it targets a
# specific window by address, and it works for both native Wayland and XWayland
# surfaces -- so no external key-injection tool (wtype/ydotool) is needed.

set -uo pipefail

# Find lib/ with parameter expansion only: `cd`, `dirname` and a subshell cost a
# fork and an exec on every keypress. A leading "-" would read as an option to
# `source`, so a relative directory always starts with "./".
src=${BASH_SOURCE[0]}
case $src in
  */*) scripts_dir=${src%/*}; scripts_dir=${scripts_dir:-/} ;;
  *) scripts_dir=. ;;
esac
[[ $scripts_dir == /* ]] || scripts_dir=./$scripts_dir
# shellcheck source=lib/terminals.sh
source "$scripts_dir/lib/terminals.sh"

action=${1:-}
case "$action" in
  copy|cut|paste|info) ;;
  *)
    echo "usage: $(basename "$0") <copy|cut|paste|info>" >&2
    exit 2
    ;;
esac

win=$(hyprctl -j activewindow 2>/dev/null)

# No focused window: nothing to send a chord to.
if [[ -z $win || $win == "{}" ]]; then
  exit 0
fi

# One jq for every field: a spawn costs ~4 ms and this ran three times. Each value
# is followed by an explicit NUL (`jq -j` works on every jq, unlike the 1.7-only
# --raw-output0), so empty ones, spaces, tabs and newlines survive. A press needs a
# jq that exited 0 AND exactly four fields: a NUL byte inside a string adds a field
# (and four fields can still be the wrong four), and a jq that fails may have
# printed anything, so neither may leave a terminal looking like an app with an
# empty class. `wait $!` is the status of the process substitution (bash 4.4+).
mapfile -d '' -t fields < <(jq -j \
  '((.address // ""), (.class // ""), (.initialClass // ""), (.xwayland // false)) | ., "\u0000"' <<<"$win")
wait $! || exit 0
((${#fields[@]} == 4)) || exit 0
addr=${fields[0]} class=${fields[1]} initial=${fields[2]} xwayland=${fields[3]}

# `$(jq -r ...)` used to drop trailing newlines from each value; keep doing so.
chomp() { local v=${!1}; printf -v "$1" %s "${v%"${v##*[!$'\n']}"}"; }
chomp addr; chomp class; chomp initial; chomp xwayland

[[ -z $addr ]] && exit 0

is_terminal() {
  is_terminal_class "$class" "$initial"
}

send() {
  # Target the window by address from the same activewindow query, so a focus
  # change between query and dispatch cannot deliver keys to the wrong app.
  local shortcut="$1"
  local mods="${shortcut%%,*}"
  local key="${shortcut#*,}"
  hyprctl dispatch \
    "hl.dsp.send_shortcut({ mods = \"$mods\", key = \"$key\", window = \"address:$addr\" })" \
    >/dev/null
}

# `info` reports the classification without dispatching anything -- handy when
# adding a new terminal or debugging an app that behaves oddly.
if [[ $action == info ]]; then
  if is_terminal; then verdict=terminal; else verdict=gui; fi
  printf 'class=%s initialClass=%s xwayland=%s -> %s\n' \
    "${class:-<none>}" "${initial:-<none>}" \
    "$xwayland" "$verdict"
  exit 0
fi

if is_terminal; then
  case "$action" in
    copy)  send "CTRL SHIFT,c" ;;
    paste) send "CTRL SHIFT,v" ;;
    # Deliberately inert: there is no safe "cut" in a shell or TUI, and sending
    # anything here risks disturbing the running program.
    cut)   exit 0 ;;
  esac
else
  # Unknown apps land here too. Plain Ctrl+C/X/V is what any ordinary GUI app
  # expects, so this is the safe fallback.
  case "$action" in
    copy)  send "CTRL,c" ;;
    cut)   send "CTRL,x" ;;
    paste) send "CTRL,v" ;;
  esac
fi
