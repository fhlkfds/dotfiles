#!/usr/bin/env bash
# =============================================================================
# capture/capture.sh — single entry point for the capture system
#
#   capture.sh screenshot [smart|region|window|monitor] [--copy|--save|--frame|--delay=N|--dry-run]
#                         --frame runs frame.sh: themed gradient, rounding, shadow
#   capture.sh record     [toggle|start|stop|status|menu] [...]
#   capture.sh ocr        [region|smart|window|monitor] [--lang=…] [--psm=…]
#   capture.sh qr         select and decode a QR code to the sensitive clipboard
#   capture.sh color      [--format=hex|rgb]
#   capture.sh menu
#   capture.sh doctor     report which backends are present
#
# Every Hyprland binding goes through here, so the keybindings stay readable and
# the individual backends can be reorganised without touching the config.
# =============================================================================
set -euo pipefail

# Hot path: the bar polls `record status` every 30 s. Answer it from state.sh
# alone, with no subshell, no helper command and no second script start. The
# dispatch below still routes every other record action to record.sh.
if [[ ${1:-} == @(record|rec) && ${2:-} == status ]]; then
  _state_dir=${BASH_SOURCE[0]%/*}
  [[ $_state_dir != "${BASH_SOURCE[0]}" ]] || _state_dir=.
  # shellcheck source=hypr/.config/hypr/scripts/capture/state.sh
  source "$_state_dir/state.sh"
  record_status
  exit 0
fi

_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

SUB="${1:-menu}"
shift || true

case "$SUB" in
  screenshot|shot) exec "$_dir/screenshot.sh" "$@" ;;
  record|rec)      exec "$_dir/record.sh" "$@" ;;
  ocr|text)        exec "$_dir/ocr.sh" "$@" ;;
  qr|qrcode)       exec "$_dir/qr.sh" "$@" ;;
  color|colour)    exec "$_dir/color.sh" "$@" ;;
  menu)            exec "$_dir/menu.sh" "$@" ;;
  select)          exec "$_dir/select.sh" "$@" ;;
  doctor)
    # shellcheck source=common.sh
    source "$_dir/common.sh"
    printf 'Capture dependencies\n\n'
    printf '%-24s %-10s %s\n' TOOL STATUS "USED FOR"
    check() {
      local cmd="$1" role="$2" state="MISSING"
      command -v "$cmd" >/dev/null 2>&1 && state="present"
      printf '%-24s %-10s %s\n' "$cmd" "$state" "$role"
    }
    check grim                "screenshots (required)"
    check slurp               "region selection (required)"
    check wl-copy             "clipboard (required)"
    check jq                  "geometry parsing (required)"
    check hyprctl             "window/monitor geometry (required)"
    check hyprpicker          "screen freeze + colour picker"
    check gpu-screen-recorder "screen recording"
    check ffmpeg              "recording post-process + thumbnails"
    check tesseract           "OCR"
    check zbarimg             "QR code decoding"
    check magick              "OCR preprocessing, colour fallback, screenshot frame"
    check mpv                 "webcam overlay, video playback"
    check rofi                "capture menu"
    check notify-send         "notifications"
    check v4l2-ctl            "webcam detection"
    printf '\nscreenshots -> %s\neditor      -> %s\nrecordings  -> %s\nOCR langs   -> %s\n' \
      "$SCREENSHOT_DIR" "${SCREENSHOT_EDITOR%% *}" "$SCREENRECORD_DIR" "$OCR_LANGS"
    # Hyprland 0.56 and older copy screenshots after the screen shader, so the
    # night-light tint is baked in; upstream PR #15714 (in 0.57) copies first.
    # There is no flicker-free workaround, so report it rather than patch it.
    hypr_version=$(hyprctl version -j 2>/dev/null | jq -r '.version // empty' 2>/dev/null) || true
    if [ -n "$hypr_version" ]; then
      if printf '0.57\n%s\n' "$hypr_version" | sort -V -C; then
        printf 'night light -> screenshots skip the tint (Hyprland %s)\n' "$hypr_version"
      else
        printf 'night light -> screenshots include the tint on Hyprland %s; fixed in 0.57\n' "$hypr_version"
      fi
    fi
    ;;
  *) printf 'capture.sh: unknown subcommand: %s\n' "$SUB" >&2; exit 2 ;;
esac
